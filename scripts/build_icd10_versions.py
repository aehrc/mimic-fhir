"""Build the lookup from MIMIC ICD-10 codes to the release that first contains them.

Author: John Grimes

MIMIC-IV records ICD-10-CM diagnosis codes (`hosp/diagnoses_icd.csv.gz`,
`ed/diagnosis.csv.gz`) and ICD-10-PCS procedure codes
(`hosp/procedures_icd.csv.gz`), in each case the rows with `icd_version = 10`,
without the decimal point and without the annual release each code came
from. The FHIR output sets `Coding.version` to the earliest release that
contains the code. This script writes that lookup as `system,code,version`
rows sorted by system and code. Codes found in no release are left out, and
are listed in the summary.

Version strings
---------------

HL7 Terminology (THO) 7.5.0, "Using ICD with HL7 Standards"
(https://terminology.hl7.org/ICD.html), says that WHO identifies ICD-10
versions as 'YYYY' (for example '2016'), and that the national variants are
typically published annually, deferring to the documentation of each variant.
The THO identification records for ICD-10-CM
(https://terminology.hl7.org/NamingSystem-icd10CM.html, system
`http://hl7.org/fhir/sid/icd-10-cm`) and ICD-10-PCS
(https://terminology.hl7.org/NamingSystem-icd10PCS.html, system
`http://www.cms.gov/Medicare/Coding/ICD10`) and their metadata records
(https://terminology.hl7.org/ECS_MR-icd10CM.html,
https://terminology.hl7.org/ECS_MR-icd10PCS.html) give no version format.
NCHS and CMS both publish one release per US fiscal year and name it by that
year ("FY 2024 ICD-10-CM", "2024 ICD-10-PCS"). The version is therefore the
four-digit fiscal year of the release, for example `2016` for the release
effective 1 October 2015.

tx.fhir.org reports different values: `2026-04-01` for ICD-10-CM (the
effective date of the update it loaded) and `2.0.1` for ICD-10-PCS (a
resource version rather than a release). This script follows the HL7 written
convention instead.

Release files
-------------

The order files ("Code Descriptions in Tabular Order", "Order File (Long and
Abbreviated Titles)") list every code with a flag that says whether it is
valid for HIPAA-covered transactions (billable) or a header, and its short
and long description. Both publishers use the same fixed-width layout:
order number (columns 1-5), code without the decimal point (7-13), valid
flag (15), short description (17-76) and long description (78 onwards).

ICD-10-CM comes from NCHS
(https://ftp.cdc.gov/pub/Health_Statistics/NCHS/Publications/ICD10CM/) and
ICD-10-PCS from CMS (https://www.cms.gov/medicare/coding-billing/icd-10-codes
and, for 2016 to 2020, the archive at
https://www.cms.gov/medicare/coding-billing/icd-10-codes/icd-10-cm-icd-10-pcs-gem-archive).
The annual releases from FY2016 to FY2027 are used. The mid-year updates
(January 2021, April 2023 onwards) are not, so a code first published in one
would be attributed to the next fiscal year; no MIMIC-IV 2.2 code is affected.

The files are downloaded once into `.cache/icd10/` and reused on later runs.

Description changes
-------------------

For each MIMIC code, the long descriptions in every release where it is valid
are compared, and the summary counts codes whose description never changed,
changed only in case, punctuation or whitespace, or changed in wording.

Usage:

    uv run python scripts/build_icd10_versions.py \\
        --mimic-iv DIR --mimic-iv-ed DIR --output data/icd10_versions.csv
"""

import argparse
import csv
import re
import string
import urllib.request
import zipfile
from collections import Counter, defaultdict
from dataclasses import dataclass
from pathlib import Path

import duckdb

CM = "http://hl7.org/fhir/sid/icd-10-cm"
PCS = "http://www.cms.gov/Medicare/Coding/ICD10"

NCHS = "https://ftp.cdc.gov/pub/Health_Statistics/NCHS/Publications/ICD10CM"
CMS = "https://www.cms.gov"

# The annual release files, keyed by system and fiscal year.
RELEASES: dict[str, dict[int, str]] = {
    CM: {
        2016: f"{NCHS}/2016/ICD10CM_FY2016_code_descriptions.zip",
        2017: f"{NCHS}/2017/icd10cm_order_2017.txt",
        2018: f"{NCHS}/2018/2018-ICD-10-Code-Order-Descriptions.zip",
        2019: f"{NCHS}/2019/icd10cm_order_2019.txt",
        2020: f"{NCHS}/2020/icd10cm_order_2020.txt",
        2021: f"{NCHS}/2021/icd10cm_order_2021.txt",
        2022: f"{NCHS}/2022/icd10cm_order_2022.txt",
        2023: f"{NCHS}/2023/icd10-Order-CodeFiles2023.zip",
        2024: f"{NCHS}/2024/icd10cm-CodesDescriptions-2024.zip",
        2025: f"{NCHS}/2025/ICD10-CM%20Code%20Descriptions%202025.zip",
        2026: f"{NCHS}/2026/icd10cm-Code%20Descriptions-2026.zip",
        2027: f"{NCHS}/2027/icd10cm-code-descriptions-2027.zip",
    },
    PCS: {
        2016: f"{CMS}/medicare/coding/icd10/downloads/2016-pcs-long-abbrev-titles.zip",
        2017: f"{CMS}/medicare/coding/icd10/downloads/2017-pcs-long-abbrev-titles.zip",
        2018: f"{CMS}/medicare/coding/icd10/downloads/2018-icd-10-pcs-order-file.zip",
        2019: f"{CMS}/medicare/coding/icd10/downloads/2019-icd-10-pcs-order-file.zip",
        2020: f"{CMS}/medicare/coding/icd10/downloads/2020-icd-10-pcs-order.zip",
        2021: f"{CMS}/files/zip/2021-icd-10-pcs-order-file-long-and-abbreviated-titles"
        "-updated-december-1-2020.zip",
        2022: f"{CMS}/files/zip/2022-icd-10-pcs-order-file-long-and-abbreviated-titles"
        "-updated-december-1-2021.zip",
        2023: f"{CMS}/files/zip/2023-icd-10-pcs-order-file-long-and-abbreviated-titles"
        "-updated-01/11/2023.zip",
        2024: f"{CMS}/files/zip/2024-icd-10-pcs-order-file-long-and-abbreviated-titles"
        "-updated-12/19/2023.zip",
        2025: f"{CMS}/files/zip/2025-icd-10-pcs-order-file-long-and-abbreviated-titles.zip",
        2026: f"{CMS}/files/zip/2026-icd-10-pcs-order-file-long-and-abbreviated-titles.zip",
        2027: f"{CMS}/files/zip/2027-icd-10-pcs-order-file-long-abbreviated-titles.zip",
    },
}

CACHE_PREFIX = {CM: "cm", PCS: "pcs"}
NAMES = {CM: "ICD-10-CM", PCS: "ICD-10-PCS"}

ORDER_LINE = re.compile(r"^\d{5} ([A-Z0-9 ]{7}) ([01]) .{60} (\S.*)$")
ORDER_MEMBER = re.compile(r"^icd10(?:cm|pcs)[-_]order[-_]\d{4}\.txt$", re.IGNORECASE)
TRIVIAL = str.maketrans("", "", string.punctuation)

USER_AGENT = "mimic-fhir build_icd10_versions.py (https://github.com/kind-lab/mimic-fhir)"


@dataclass(frozen=True)
class Entry:
    """A code in one release: whether it is valid (billable) and its long description."""

    valid: bool
    description: str


def parse_order_file(text: str) -> dict[str, Entry]:
    """Parses an order file into entries keyed by code."""
    result = {}
    for number, line in enumerate(text.splitlines(), start=1):
        if not line:
            continue
        match = ORDER_LINE.match(line)
        if match is None:
            raise ValueError(f"Unexpected order file layout at line {number}: {line!r}")
        code, flag, description = match.groups()
        result[code.strip()] = Entry(valid=flag == "1", description=description.strip())
    return result


def find_order_member(names: list[str]) -> str:
    """Returns the name of the order file within a release archive."""
    matches = [name for name in names if ORDER_MEMBER.match(name.rsplit("/", 1)[-1])]
    if len(matches) != 1:
        raise ValueError(f"Expected one order file in the archive, found {matches}")
    return matches[0]


def read_release_file(path: Path) -> dict[str, Entry]:
    """Reads the order file from a downloaded release, either plain text or a zip archive."""
    if path.suffix == ".zip":
        with zipfile.ZipFile(path) as archive:
            data = archive.read(find_order_member(archive.namelist()))
    else:
        data = path.read_bytes()
    return parse_order_file(data.decode("ascii"))


def earliest_versions(
    codes: set[str], releases: dict[int, dict[str, Entry]]
) -> tuple[dict[str, int], set[str]]:
    """Returns the earliest release where each code is valid, and the codes valid in none."""
    assigned = {}
    for year in sorted(releases):
        entries = releases[year]
        for code in codes - assigned.keys():
            entry = entries.get(code)
            if entry is not None and entry.valid:
                assigned[code] = year
    return assigned, codes - assigned.keys()


def classify_unmatched(code: str, releases: dict[int, dict[str, Entry]]) -> str:
    """Describes why a code is valid in no release."""
    header_years = sorted(year for year, entries in releases.items() if code in entries)
    if header_years:
        return f"header code ({header_years[0]}-{header_years[-1]})"
    valid = {c for entries in releases.values() for c, entry in entries.items() if entry.valid}
    stems = [code[:length] for length in range(len(code) - 1, 2, -1) if code[:length] in valid]
    if stems:
        return f"valid code with extra characters ({stems[0]})"
    if any(c.startswith(code) for c in valid):
        return "truncated valid code"
    return "not in any release"


def normalise(description: str) -> str:
    """Removes case, punctuation and whitespace differences from a description."""
    return " ".join(description.casefold().translate(TRIVIAL).split())


def description_change(descriptions: list[str]) -> str:
    """Classifies the changes in a code's description across releases."""
    if len(set(descriptions)) == 1:
        return "unchanged"
    if len({normalise(description) for description in descriptions}) == 1:
        return "trivial"
    return "substantive"


def write_versions(path: Path, versions: dict[str, dict[str, int]]) -> None:
    """Writes the lookup as system,code,version rows sorted by system and code."""
    rows = sorted(
        (system, code, str(year))
        for system, codes in versions.items()
        for code, year in codes.items()
    )
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="") as file:
        writer = csv.writer(file, lineterminator="\n")
        writer.writerow(["system", "code", "version"])
        writer.writerows(rows)


def read_mimic_codes(con: duckdb.DuckDBPyConnection, paths: list[Path]) -> set[str]:
    """Reads the distinct trimmed ICD-10 codes from MIMIC files with icd_code and icd_version."""
    selects = " UNION ".join(
        "SELECT trim(icd_code) AS code FROM read_csv(?, header = true, all_varchar = true) "
        "WHERE trim(icd_version) = '10'"
        for _ in paths
    )
    rows = con.execute(
        f"SELECT DISTINCT code FROM ({selects}) WHERE code IS NOT NULL AND code <> ''",
        [str(path) for path in paths],
    ).fetchall()
    return {code for (code,) in rows}


def download(url: str, path: Path) -> None:
    """Downloads a file unless it is already in the cache."""
    if path.exists():
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=120) as response:
        data = response.read()
    partial = path.with_suffix(path.suffix + ".part")
    partial.write_bytes(data)
    partial.replace(path)


def load_releases(system: str, cache_dir: Path) -> dict[int, dict[str, Entry]]:
    """Downloads (if needed) and parses every annual release of a code system."""
    releases = {}
    for year, url in RELEASES[system].items():
        suffix = ".zip" if url.lower().endswith(".zip") else ".txt"
        path = cache_dir / f"{CACHE_PREFIX[system]}-{year}{suffix}"
        download(url, path)
        releases[year] = read_release_file(path)
    return releases


def summarise_descriptions(
    assigned: dict[str, int], releases: dict[int, dict[str, Entry]]
) -> tuple[Counter, list[str]]:
    """Counts description changes for assigned codes, with examples of substantive changes."""
    counts: Counter = Counter()
    examples = []
    for code in sorted(assigned):
        history = [
            (year, releases[year][code].description)
            for year in sorted(releases)
            if code in releases[year] and releases[year][code].valid
        ]
        change = description_change([description for _, description in history])
        counts[change] += 1
        if change == "substantive":
            distinct = []
            for year, description in history:
                if not distinct or distinct[-1][1] != description:
                    distinct.append((year, description))
            examples.append(f"{code}: " + " -> ".join(f"[{y}] {d}" for y, d in distinct))
    return counts, examples


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    parser.add_argument("--mimic-iv", type=Path, required=True, help="MIMIC-IV directory")
    parser.add_argument("--mimic-iv-ed", type=Path, required=True, help="MIMIC-IV-ED directory")
    parser.add_argument("--output", type=Path, required=True, help="CSV file to write")
    parser.add_argument(
        "--cache-dir",
        type=Path,
        default=Path(__file__).resolve().parent.parent / ".cache" / "icd10",
        help="directory for downloaded release files",
    )
    args = parser.parse_args()

    sources = {
        CM: [
            args.mimic_iv / "hosp" / "diagnoses_icd.csv.gz",
            args.mimic_iv_ed / "ed" / "diagnosis.csv.gz",
        ],
        PCS: [args.mimic_iv / "hosp" / "procedures_icd.csv.gz"],
    }
    con = duckdb.connect()
    versions = {}
    for system, paths in sources.items():
        releases = load_releases(system, args.cache_dir)
        codes = read_mimic_codes(con, paths)
        assigned, unmatched = earliest_versions(codes, releases)
        versions[system] = assigned

        print(f"{NAMES[system]} ({system})")
        print(f"  distinct MIMIC codes: {len(codes)}")
        per_year = Counter(assigned.values())
        for year in sorted(releases):
            print(f"  first valid in {year}: {per_year[year]}")
        print(f"  in no release: {len(unmatched)}")
        reasons = defaultdict(list)
        for code in sorted(unmatched):
            reasons[re.sub(r" \(.*\)$", "", classify_unmatched(code, releases))].append(code)
        for reason, reason_codes in sorted(reasons.items()):
            shown = ", ".join(
                f"{code} [{classify_unmatched(code, releases)}]" for code in reason_codes[:10]
            )
            print(f"    {reason}: {len(reason_codes)} (e.g. {shown})")

        counts, examples = summarise_descriptions(assigned, releases)
        print("  long description across releases:")
        for change in ("unchanged", "trivial", "substantive"):
            print(f"    {change}: {counts[change]}")
        for example in examples[:10]:
            print(f"      {example}")
        print()

    write_versions(args.output, versions)
    rows = sum(len(codes) for codes in versions.values())
    print(f"Wrote {rows} rows to {args.output}")


if __name__ == "__main__":
    main()
