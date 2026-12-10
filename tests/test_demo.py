"""Tests of a build of the open demo dataset.

Author: John Grimes
"""

import gzip
import json
from decimal import Decimal
from pathlib import Path

import duckdb
import pytest

from mimic_fhir.build import RESOURCES, connect
from mimic_fhir.compare import compare_files

from .conftest import REFERENCE

PROFILES = [resource.profile for resource in RESOURCES]
EXPECTED_DIFFERENCES = Path(__file__).parent / "expected_differences"


def read_ndjson(path: Path) -> dict[str, dict]:
    """Reads a gzipped NDJSON file into a dictionary of resources by id."""
    with gzip.open(path, "rt") as file:
        # Decimals are kept as written, so that their precision can be checked.
        resources = [json.loads(line, parse_float=Decimal) for line in file]
    return {resource["id"]: resource for resource in resources}


def from_parquet(value):
    """Converts a value read from a Parquet on FHIR table to its FHIR JSON form.

    This follows the rules of the specification: layout fields (those that begin
    with two underscores) are left out, as are nulls, and a group of annotations
    with no FHIR content is left out. A decimal is identified by its "numeric"
    annotation, and is converted from a string to a number.
    """
    if isinstance(value, list):
        return [from_parquet(item) for item in value]
    if not isinstance(value, dict):
        return value
    result = {}
    for name, child in value.items():
        if name.startswith("__") or child is None:
            continue
        if name.startswith("_"):
            # The annotations of a primitive, which hold no FHIR content here.
            assert all(key.startswith("__") for key in child), name
            continue
        annotations = value.get("_" + name)
        if isinstance(annotations, dict) and "__numeric" in annotations:
            child = Decimal(child)
        result[name] = from_parquet(child)
    return result


@pytest.mark.parametrize("profile", PROFILES)
def test_every_line_is_valid_json(demo_output, profile):
    # kind-lab/mimic-fhir#91: the PostgreSQL export wrote some strings with
    # quotes that were escaped twice.
    with gzip.open(demo_output / "ndjson" / f"{profile}.ndjson.gz", "rt") as file:
        for line in file:
            resource = json.loads(line)
            assert resource["id"] and resource["resourceType"]
            assert resource["meta"]["profile"]


@pytest.mark.parametrize("profile", PROFILES)
def test_parquet_table_complies_with_parquet_on_fhir(demo_output, profile):
    path = demo_output / "parquet" / f"{profile}.parquet"
    con = duckdb.connect()
    schema = con.execute(
        "SELECT name, type, repetition_type, logical_type FROM parquet_schema(?)", [str(path)]
    ).fetchall()
    names = [name for name, _, _, _ in schema]

    # There is exactly one layout column, which is an optional boolean.
    assert [field[1:] for field in schema if field[0].startswith("__pof_v")] == [
        ("BOOLEAN", "OPTIONAL", None)
    ]
    assert con.execute(f"SELECT count(__pof_v1) FROM '{path}'").fetchone()[0] == 0
    # Every row has the same resource type.
    assert len(con.execute(f"SELECT DISTINCT resourceType FROM '{path}'").fetchall()) == 1
    for name, ptype, repetition, logical in schema[1:]:
        if name == "resourceType":
            assert ptype == "BYTE_ARRAY"
            continue
        # All other fields are optional, apart from the repeated group of a list.
        assert repetition == ("REPEATED" if name == "list" else "OPTIONAL"), name
        # Decimals, dates and times are strings, so the only other primitive
        # types are booleans, integers and the types of the annotations.
        if name == "__numeric":
            assert (ptype, logical) == (
                "FIXED_LEN_BYTE_ARRAY",
                "DecimalType(scale=8, precision=38)",
            )
        elif name in ("__start", "__end"):
            assert ptype == "INT64" and "isAdjustedToUTC=1" in logical and "MICROS" in logical
        elif ptype is not None:
            assert ptype in ("BYTE_ARRAY", "BOOLEAN", "INT32"), name
    assert (
        "__start" in names
        or "__numeric" in names
        or profile in ("MimicOrganization", "MimicLocation")
    )


@pytest.mark.parametrize("profile", PROFILES)
def test_parquet_converts_back_to_the_same_resources(demo_output, profile):
    # Parquet on FHIR is a lossless representation, so converting each row back
    # to FHIR JSON gives the resource that was written to the NDJSON file.
    expected = read_ndjson(demo_output / "ndjson" / f"{profile}.ndjson.gz")
    con = connect()
    result = con.execute(f"SELECT * FROM '{demo_output / 'parquet' / f'{profile}.parquet'}'")
    columns = [column[0] for column in result.description]
    count = 0
    while rows := result.fetchmany(10000):
        for row in rows:
            resource = from_parquet(dict(zip(columns, row, strict=True)))
            assert resource == expected[resource["id"]]
            count += 1
    assert count == len(expected)


@pytest.mark.parametrize("profile", PROFILES)
def test_differences_from_the_published_demo_are_the_expected_ones(demo_output, profile):
    # The published MIMIC-IV Clinical Database Demo on FHIR 2.1.0 was generated
    # by the PostgreSQL implementation. Every resource must still be present
    # with the same id, and every element that differs must be listed, with the
    # reason, in tests/expected_differences.
    expected = json.loads((EXPECTED_DIFFERENCES / f"{profile}.json").read_text())
    reference = next(REFERENCE.glob(f"{profile}.ndjson*"))
    report = compare_files(
        connect(), reference, demo_output / "ndjson" / f"{profile}.ndjson.gz", wall_clock=True
    )

    assert report["duplicate_ids"] == 0
    assert (report["only_reference"], report["only_candidate"]) == (
        expected.get("only_reference", 0),
        expected.get("only_candidate", 0),
    )
    for path, entry in expected["paths"].items():
        assert entry.get("reason"), f"{path} has no reason"
    counts = {
        path: {kind: count for kind, count in entry.items() if kind != "reason"}
        for path, entry in expected["paths"].items()
    }
    assert report["paths"] == counts
