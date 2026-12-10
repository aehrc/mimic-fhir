"""Writes the CodeSystem and ValueSet resources of the MIMIC implementation guide.

The resources are generated from the fhir_trm tables, which the scripts in
sql/codesystem create. This replaces bin/psql-export-trm.py, and writes the same
JSON: the keys are in the order that fhir.resources used, the files are indented
by four spaces with non-ASCII characters escaped, and there is no newline at the
end. Concepts are sorted by code, so that regenerating the files gives the same
output.

Author: John Grimes
"""

import json
import tempfile
from collections.abc import Callable
from datetime import datetime
from pathlib import Path

import duckdb

from mimic_fhir.build import connect, prepare

BASE_URL = "http://mimic.mit.edu/fhir/mimic"
VERSION = "2.0"
STATUS = "draft"
PUBLISHER = "KinD Lab"
LANGUAGE = "en"

# The ValueSets that are composed from the rows of a fhir_trm.vs_<name> table.
# Every other ValueSet includes the whole of the CodeSystem with the same name.
CODED_VALUESETS = frozenset(
    {
        "admission_class",
        "admission_type",
        "datetimeevents_d_items",
        "medication",
        "outputevents_d_items",
        "procedureevents_d_items",
        "specimen_type",
    }
)


def _check_date(date: str | None) -> str:
    if date is None:
        return datetime.now().astimezone().isoformat(timespec="seconds")
    try:
        parsed = datetime.fromisoformat(date)
    except ValueError as error:
        raise ValueError(f"The date must be an ISO 8601 date and time, not {date!r}") from error
    if parsed.tzinfo is None:
        raise ValueError(f"The date must have an offset from UTC: {date!r}")
    return date


def _concept(code: object, display: object = None) -> dict[str, str]:
    if code is None or code == "" or code == "*":
        raise ValueError(f"Invalid concept code: {code!r}")
    concept = {"code": str(code)}
    if display is not None and display != "":
        concept["display"] = str(display)
    return concept


def _sorted(concepts: list[dict[str, str]]) -> list[dict[str, str]]:
    return sorted(concepts, key=lambda concept: (concept["code"], concept.get("display", "")))


def _rows(con: duckdb.DuckDBPyConnection, table: str) -> list[dict[str, object]]:
    # The rows are read in the order they were inserted, which is the order of
    # the VALUES lists in the ValueSet scripts.
    result = con.execute(f"SELECT * FROM fhir_trm.{table} ORDER BY rowid")
    names = [column[0] for column in result.description]
    return [dict(zip(names, row, strict=True)) for row in result.fetchall()]


def _metadata(resource_type: str, name: str, description: str | None, date: str) -> dict:
    resource_id = "mimic-" + name.replace("_", "-")
    title = "Mimic" + name.title().replace("_", "")
    resource = {
        "resourceType": resource_type,
        "id": resource_id,
        "language": LANGUAGE,
        "url": f"{BASE_URL}/{resource_type}/{resource_id}",
        "version": VERSION,
        "name": title,
        "title": title,
        "status": STATUS,
        "date": date,
        "publisher": PUBLISHER,
    }
    if description is not None:
        resource["description"] = description
    return resource


def _codesystem(
    con: duckdb.DuckDBPyConnection, name: str, description: str | None, date: str
) -> dict:
    resource = _metadata("CodeSystem", name, description, date)
    # The value set of a code system holds all of its codes and nothing else. A
    # value set that is composed from a table can include other codes.
    if name not in CODED_VALUESETS:
        resource["valueSet"] = f"{BASE_URL}/ValueSet/{resource['id']}"
    resource["content"] = "complete"
    resource["concept"] = _sorted(
        [_concept(row["code"], row.get("display")) for row in _rows(con, f"cs_{name}")]
    )
    return resource


def _include(system: str, rows: list[dict[str, object]]) -> dict:
    if len(rows) == 1 and rows[0]["code"] == "*":
        return {"system": system}
    concepts = [_concept(row["code"], row.get("display")) for row in rows]
    return {"system": system, "concept": _sorted(concepts)}


def _valueset(con: duckdb.DuckDBPyConnection, name: str, description: str | None, date: str):
    resource = _metadata("ValueSet", name, description, date)
    if name in CODED_VALUESETS:
        systems: dict[str, list[dict[str, object]]] = {}
        for row in _rows(con, f"vs_{name}"):
            systems.setdefault(row["system"], []).append(row)
        include = [_include(system, rows) for system, rows in systems.items()]
    else:
        include = [{"system": f"{BASE_URL}/CodeSystem/{resource['id']}"}]
    resource["compose"] = {"include": include}
    return resource


def _write(resource: dict, output: Path) -> str:
    stem = f"{resource['resourceType']}-{resource['id']}"
    with (output / f"{stem}.json").open("w") as file:
        json.dump(resource, file, indent=4)
    return stem


def export_terminology(
    con: duckdb.DuckDBPyConnection,
    output: Path,
    date: str | None = None,
    log: Callable[[str], None] = print,
) -> dict[str, int]:
    """Writes a CodeSystem for each row of fhir_trm.cs_descriptions and a
    ValueSet for each row of fhir_trm.vs_descriptions.

    Args:
        con: A connection in which the fhir_trm tables exist.
        output: The directory to write to. It is created if it does not exist.
        date: The date of the resources, as an ISO 8601 date and time with an
            offset from UTC, or None for the current time.
        log: A function that reports progress, called once for each resource.

    Returns:
        The number of concepts in each resource, by file name without the
        extension. A ValueSet that includes whole code systems has none.

    Raises:
        ValueError: If the date is not valid, or a concept has no code, or a
            ValueSet lists "*" alongside other codes of a system.
    """
    date = _check_date(date)
    output.mkdir(parents=True, exist_ok=True)
    counts: dict[str, int] = {}
    descriptions = con.execute(
        "SELECT codesystem, description FROM fhir_trm.cs_descriptions ORDER BY rowid"
    ).fetchall()
    for name, description in descriptions:
        resource = _codesystem(con, name, description, date)
        stem = _write(resource, output)
        counts[stem] = len(resource["concept"])
        log(f"{stem}: {counts[stem]:,} concepts")
    descriptions = con.execute(
        "SELECT valueset, description FROM fhir_trm.vs_descriptions ORDER BY rowid"
    ).fetchall()
    for name, description in descriptions:
        resource = _valueset(con, name, description, date)
        stem = _write(resource, output)
        include = resource["compose"]["include"]
        counts[stem] = sum(len(part.get("concept", ())) for part in include)
        log(f"{stem}: {counts[stem]:,} concepts, {len(include)} included systems")
    return counts


def terminology(
    mimic_iv: Path,
    mimic_iv_ed: Path,
    output: Path,
    date: str | None = None,
    threads: int | None = None,
    memory_limit: str | None = None,
    log: Callable[[str], None] = print,
) -> dict[str, int]:
    """Generates the CodeSystem and ValueSet resources from MIMIC-IV and MIMIC-IV-ED.

    The source tables are loaded into a temporary database, which is deleted
    afterwards.

    Args:
        mimic_iv: The MIMIC-IV directory, which contains hosp and icu.
        mimic_iv_ed: The MIMIC-IV-ED directory, which contains ed.
        output: The directory to write the resources to.
        date: The date of the resources, as an ISO 8601 date and time with an
            offset from UTC, or None for the current time.
        threads: The number of threads to use, or None for all cores.
        memory_limit: The DuckDB memory limit (e.g. "24GB"), or None for the default.
        log: A function that reports progress.

    Returns:
        The number of concepts in each resource, by file name without the extension.
    """
    date = _check_date(date)
    with tempfile.TemporaryDirectory(prefix="mimic-fhir-terminology-") as work:
        con = connect(Path(work) / "mimic.duckdb", threads, memory_limit)
        try:
            prepare(con, mimic_iv, mimic_iv_ed, log)
            counts = export_terminology(con, output, date, log)
        finally:
            con.close()
    log(f"Wrote {len(counts)} resources to {output}")
    return counts
