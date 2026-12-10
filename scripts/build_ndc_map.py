"""Build the lookup from 11-digit MIMIC NDCs to hyphenated 10-digit NDCs.

Author: John Grimes

MIMIC-IV stores National Drug Codes in the 11-digit HIPAA form without
hyphens (for example `00143176901`). HL7 requires NDCs coded with the system
`http://hl7.org/fhir/sid/ndc` to be in the FDA's 10-digit form with hyphens
(for example `0143-1769-01`), see https://terminology.hl7.org/NDC.html.

The FDA assigns each labeler a code, and the firm assigns the product and
package codes, giving three segments in one of the layouts 4-4-2, 5-3-2 or
5-4-1. The 11-digit form pads one segment with a leading zero to give 5-4-2,
so the hyphen positions cannot always be recovered from the digits alone.

This script reads the distinct NDCs from `hosp/prescriptions.csv.gz` and
`ed/medrecon.csv.gz`, looks each one up with the RxNav getNDCProperties API
(`https://rxnav.nlm.nih.gov/REST/ndcproperties.json?id=<ndc11>&ndcstatus=all`),
and writes `ndc11,ndc10,source` rows sorted by `ndc11`. Values that are not
exactly 11 digits, or are all zeros, are not NDCs and are skipped. NDCs that
are neither known to RxNav nor derivable by the rules below are left out, so
that they stay under the MIMIC code system.

Raw RxNav responses are cached under `.cache/rxnav/`, so a re-run repeats no
requests and an interrupted run resumes where it stopped. Each request takes
about a second to answer, so a few run at once, but a shared limiter starts
no more than 8 per second (the RxNav terms of service allow 20 per second per
IP address). Failed requests are retried with exponential backoff.

For an NDC that RxNav does not know, the 10-digit form is derived only when it
is logically determined:

1. Single candidate (`single`). Each layout has exactly one 11-digit padding:
   4-4-2 gains a leading zero on the labeler, 5-3-2 on the product and 5-4-1
   on the package. Un-padding is therefore possible only when the padded
   position holds a zero: digit 1 for 4-4-2, digit 6 for 5-3-2 and digit 10
   for 5-4-1. Every NDC has one of the three layouts, so when exactly one of
   these positions holds a zero, that layout is the only one that can have
   produced the 11-digit form.

2. Known labeler (`labeler`). The FDA assigns a labeler code to a firm, and
   the code is the first segment of every NDC that firm lists. A labeler code
   has a fixed length: the FDA describes codes 2 to 9999 as 4 digits and codes
   10000 to 99999 as 5 digits
   (https://www.fda.gov/drugs/development-approval-process-drugs/national-drug-code-database-background-information).
   The first five digits of the 11-digit form are the labeler code, padded to
   five digits if it has four, so they identify the labeler. When RxNav gives
   the 10-digit form of other NDCs with the same first five digits, and they
   all agree on the labeler length, the candidates of the unknown NDC that do
   not have that labeler length are ruled out. If exactly one remains, it is
   the answer. A 5-digit labeler still leaves 5-3-2 and 5-4-1 open when both
   digit 6 and digit 10 are zero; such NDCs stay unresolved.

Rule 1 is tried before rule 2. Every written row is checked before the file is
written: the 10-digit form has one of the three layouts, padding it gives back
the 11-digit form, and no 11-digit form appears twice.

Usage:

    uv run python scripts/build_ndc_map.py --mimic-iv DIR --mimic-iv-ed DIR \\
        --output data/ndc.csv

This product uses publicly available data from the U.S. National Library of
Medicine (NLM), National Institutes of Health, Department of Health and Human
Services; NLM is not responsible for the product and does not endorse or
recommend this or any other product.
"""

import argparse
import csv
import json
import re
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import duckdb

RXNAV_URL = "https://rxnav.nlm.nih.gov/REST/ndcproperties.json"
USER_AGENT = (
    "mimic-fhir-ndc-map/1.0 (+https://github.com/kind-lab/mimic-fhir; "
    "builds a static NDC lookup, cached, rate limited)"
)
MIN_INTERVAL = 0.125
WORKERS = 6
MAX_ATTEMPTS = 6

NDC11 = re.compile(r"\d{11}")
NDC10 = re.compile(r"\d{4}-\d{4}-\d{2}|\d{5}-\d{3}-\d{2}|\d{5}-\d{4}-\d")

# Each layout with the 0-based position of the padding zero in the 11-digit
# form, and the segment lengths of the 10-digit form.
LAYOUTS = (
    ((4, 4, 2), 0),
    ((5, 3, 2), 5),
    ((5, 4, 1), 9),
)

SOURCES = (
    ("hosp/prescriptions.csv.gz", "mimic_iv"),
    ("ed/medrecon.csv.gz", "mimic_iv_ed"),
)


def is_ndc11(value: str | None) -> bool:
    """Return whether a value is an 11-digit NDC that is not all zeros."""
    return value is not None and NDC11.fullmatch(value) is not None and value != "00000000000"


def pad(ndc10: str) -> str:
    """Pad a hyphenated 10-digit NDC to the 11-digit 5-4-2 form."""
    if NDC10.fullmatch(ndc10) is None:
        raise ValueError(f"Not a 10-digit NDC: {ndc10!r}")
    labeler, product, package = ndc10.split("-")
    return labeler.zfill(5) + product.zfill(4) + package.zfill(2)


def unpadding_candidates(ndc11: str) -> list[str]:
    """Return the 10-digit forms that pad to an 11-digit NDC.

    Candidates are in layout order: 4-4-2, 5-3-2, 5-4-1.
    """
    candidates = []
    for lengths, zero in LAYOUTS:
        if ndc11[zero] != "0":
            continue
        digits = ndc11[:zero] + ndc11[zero + 1 :]
        a, b, _ = lengths
        candidates.append(f"{digits[:a]}-{digits[a : a + b]}-{digits[a + b :]}")
    return candidates


def parse_ndc_properties(payload: dict, ndc11: str) -> str | None:
    """Return the 10-digit NDC from a getNDCProperties response.

    Only items whose `ndcItem` is the requested NDC are used, and values that
    are not 10-digit NDCs (RxNav reports `UNKNOWN` for items that come from
    RxNorm alone) are ignored. The result is None when no value remains, when
    the values disagree, or when the value does not pad back to the requested
    NDC.
    """
    items = (payload.get("ndcPropertyList") or {}).get("ndcProperty") or []
    values = {
        ndc10
        for item in items
        if item.get("ndcItem") == ndc11
        and (ndc10 := item.get("ndc10")) is not None
        and NDC10.fullmatch(ndc10)
    }
    if len(values) != 1:
        return None
    (ndc10,) = values
    return ndc10 if pad(ndc10) == ndc11 else None


def labeler_lengths(resolved: dict[str, str]) -> dict[str, int]:
    """Return the labeler length for each 5-digit prefix, from known NDCs.

    Prefixes whose known NDCs disagree on the labeler length are left out.
    """
    seen: dict[str, set[int]] = {}
    for ndc11, ndc10 in resolved.items():
        seen.setdefault(ndc11[:5], set()).add(ndc10.index("-"))
    return {prefix: next(iter(s)) for prefix, s in seen.items() if len(s) == 1}


def derive(ndc11: str, labelers: dict[str, int]) -> tuple[str, str] | None:
    """Derive the 10-digit form of an NDC, with the rule that determined it."""
    candidates = unpadding_candidates(ndc11)
    if len(candidates) == 1:
        return candidates[0], "single"
    length = labelers.get(ndc11[:5])
    if length is not None:
        matching = [c for c in candidates if c.index("-") == length]
        if len(matching) == 1:
            return matching[0], "labeler"
    return None


def resolve(
    rxnav: dict[str, str | None],
) -> tuple[list[tuple[str, str, str]], dict[str, int]]:
    """Resolve NDCs from RxNav results, deriving those RxNav does not know.

    `rxnav` maps each 11-digit NDC to its 10-digit form from RxNav, or None.
    Returns the rows sorted by `ndc11` and the count for each outcome.
    """
    known = {k: v for k, v in rxnav.items() if v is not None}
    labelers = labeler_lengths(known)
    counts = {"rxnav": 0, "single": 0, "labeler": 0, "unresolved": 0}
    rows = []
    for ndc11 in sorted(rxnav):
        if ndc11 in known:
            rows.append((ndc11, known[ndc11], "rxnav"))
            counts["rxnav"] += 1
            continue
        derived = derive(ndc11, labelers)
        if derived is None:
            counts["unresolved"] += 1
            continue
        ndc10, rule = derived
        rows.append((ndc11, ndc10, "derived"))
        counts[rule] += 1
    return rows, counts


def check_rows(rows: list[tuple[str, str, str]]) -> None:
    """Assert that every row is a valid, unique mapping."""
    ndc11s = [row[0] for row in rows]
    assert len(ndc11s) == len(set(ndc11s)), "Duplicate ndc11 values"
    for ndc11, ndc10, source in rows:
        assert NDC10.fullmatch(ndc10), f"Invalid ndc10 {ndc10!r}"
        assert pad(ndc10) == ndc11, f"{ndc10!r} does not pad to {ndc11!r}"
        assert source in ("rxnav", "derived"), f"Invalid source {source!r}"


def read_distinct_values(mimic_iv: Path, mimic_iv_ed: Path) -> list[str]:
    """Read the distinct non-empty `ndc` values from the source files."""
    roots = {"mimic_iv": mimic_iv, "mimic_iv_ed": mimic_iv_ed}
    selects = []
    for relative, root in SOURCES:
        path = str(roots[root] / relative).replace("'", "''")
        selects.append(f"SELECT ndc FROM read_csv('{path}', all_varchar = true)")
    query = (
        f"SELECT DISTINCT ndc FROM ({' UNION ALL '.join(selects)}) "
        "WHERE ndc IS NOT NULL AND ndc <> '' ORDER BY ndc"
    )
    return [row[0] for row in duckdb.sql(query).fetchall()]


class RxNav:
    """Fetches getNDCProperties responses, with a cache and a rate limit."""

    def __init__(self, cache_dir: Path):
        self.cache_dir = cache_dir / "ndcproperties"
        self.cache_dir.mkdir(parents=True, exist_ok=True)
        self.lock = threading.Lock()
        self.next_slot = 0.0
        self.requests = 0

    def properties(self, ndc11: str) -> dict:
        path = self.cache_dir / f"{ndc11}.json"
        if path.exists():
            return json.loads(path.read_text())
        body = self._get(ndc11)
        payload = json.loads(body)
        partial = path.with_suffix(".part")
        partial.write_bytes(body)
        partial.replace(path)
        return payload

    def _get(self, ndc11: str) -> bytes:
        query = urllib.parse.urlencode({"id": ndc11, "ndcstatus": "all"})
        request = urllib.request.Request(
            f"{RXNAV_URL}?{query}",
            headers={"User-Agent": USER_AGENT, "Accept": "application/json"},
        )
        for attempt in range(MAX_ATTEMPTS):
            self._throttle()
            try:
                with urllib.request.urlopen(request, timeout=30) as response:
                    return response.read()
            except urllib.error.HTTPError as error:
                if error.code != 429 and error.code < 500:
                    raise
                failure = error
            except (urllib.error.URLError, TimeoutError) as error:
                failure = error
            delay = 2**attempt
            print(f"RxNav {ndc11}: {failure}; retrying in {delay}s", file=sys.stderr)
            time.sleep(delay)
        raise RuntimeError(f"RxNav lookup failed for {ndc11}: {failure}")

    def _throttle(self) -> None:
        """Wait for the next request slot, so starts are MIN_INTERVAL apart."""
        with self.lock:
            now = time.monotonic()
            slot = max(now, self.next_slot)
            self.next_slot = slot + MIN_INTERVAL
            self.requests += 1
        if slot > now:
            time.sleep(slot - now)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--mimic-iv", type=Path, required=True)
    parser.add_argument("--mimic-iv-ed", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--cache-dir", type=Path, default=Path(".cache/rxnav"))
    args = parser.parse_args()

    values = read_distinct_values(args.mimic_iv, args.mimic_iv_ed)
    ndcs = [v for v in values if is_ndc11(v)]

    client = RxNav(args.cache_dir)

    def lookup(ndc11: str) -> str | None:
        return parse_ndc_properties(client.properties(ndc11), ndc11)

    rxnav: dict[str, str | None] = {}
    with ThreadPoolExecutor(max_workers=WORKERS) as pool:
        results = zip(ndcs, pool.map(lookup, ndcs), strict=True)
        for i, (ndc11, ndc10) in enumerate(results, 1):
            rxnav[ndc11] = ndc10
            if i % 500 == 0:
                print(f"Looked up {i} of {len(ndcs)} NDCs", file=sys.stderr)

    rows, counts = resolve(rxnav)
    check_rows(rows)

    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", newline="") as f:
        writer = csv.writer(f, lineterminator="\n")
        writer.writerow(("ndc11", "ndc10", "source"))
        writer.writerows(rows)

    # Checks of the derivation rules against the NDCs RxNav resolved.
    known = {k: v for k, v in rxnav.items() if v is not None}
    single = Counter(
        candidates[0] == ndc10
        for ndc11, ndc10 in known.items()
        if len(candidates := unpadding_candidates(ndc11)) == 1
    )
    prefixes = {k[:5] for k in known}
    conflicting = len(prefixes) - len(labeler_lengths(known))

    print(f"Distinct values:            {len(values)}")
    print(f"Not NDCs:                   {len(values) - len(ndcs)}")
    print(f"Distinct NDCs:              {len(ndcs)}")
    print(f"Resolved by RxNav:          {counts['rxnav']}")
    print(f"Derived, single candidate:  {counts['single']}")
    print(f"Derived, known labeler:     {counts['labeler']}")
    print(f"Unresolved:                 {counts['unresolved']}")
    print(f"Rows written:               {len(rows)}")
    print(f"RxNav requests sent:        {client.requests}")
    print(f"Rule check, single candidate agrees with RxNav: {single[True]} of {single.total()}")
    print(
        f"Rule check, labeler prefixes with conflicting lengths in RxNav: "
        f"{conflicting} of {len(prefixes)}"
    )


if __name__ == "__main__":
    main()
