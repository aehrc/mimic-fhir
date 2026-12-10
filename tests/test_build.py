"""Tests for the writers of the build.

Author: John Grimes
"""

import gzip
import json

import pytest

from mimic_fhir import build
from mimic_fhir.build import connect, write_ndjson


@pytest.mark.parametrize("rows", [0, 1, 7, 1000])
def test_ndjson_written_in_parts_has_every_row_once(tmp_path, monkeypatch, rows):
    # The rows are divided into ranges that are written concurrently and then
    # joined. Every row must be written exactly once, whatever the number of rows.
    monkeypatch.setattr(build, "_MIN_ROWS_PER_PART", 3)
    con = connect(tmp_path / "test.duckdb", threads=4)
    con.execute("CREATE SCHEMA mimic_fhir")
    con.execute(
        "CREATE TABLE mimic_fhir.thing AS "
        f"SELECT {{'resourceType': 'Basic', 'id': 'r' || range}} AS fhir FROM range({rows})"
    )
    path = tmp_path / "Thing.ndjson.gz"
    write_ndjson(con, "mimic_fhir.thing", path)
    with gzip.open(path, "rt") as file:
        ids = [json.loads(line)["id"] for line in file]
    assert sorted(ids) == sorted(f"r{i}" for i in range(rows))
    assert not path.with_name(path.name + ".parts").exists()
