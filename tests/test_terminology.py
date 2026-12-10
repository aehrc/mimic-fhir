"""Tests for the export of the CodeSystem and ValueSet resources.

Author: John Grimes
"""

import json

import duckdb
import pytest

from mimic_fhir.terminology import export_terminology

BASE = "http://mimic.mit.edu/fhir/mimic"
DATE = "2024-06-28T13:46:38+10:00"


@pytest.fixture
def con():
    """A connection with a small set of fhir_trm tables."""
    con = duckdb.connect()
    con.execute("CREATE SCHEMA fhir_trm")
    con.execute(
        "CREATE TABLE fhir_trm.cs_descriptions(codesystem, description) AS VALUES "
        "('d_items', 'The item codes for MIMIC'), ('lab_priority', 'The lab priority')"
    )
    # The codes are integers, as they are in the source table, and are not in order.
    con.execute(
        "CREATE TABLE fhir_trm.cs_d_items(code, display) AS VALUES "
        "(220045, 'Heart Rate'), (50, NULL), (1000, ''), (226512, 'Admission Weight (Kg)')"
    )
    con.execute("CREATE TABLE fhir_trm.cs_lab_priority(code) AS VALUES ('STAT'), ('ROUTINE')")
    con.execute(
        "CREATE TABLE fhir_trm.vs_descriptions(valueset, description) AS VALUES "
        "('lab_priority', 'The priority of the lab item'), "
        "('specimen_type', 'The specimen type codes'), "
        "('admission_class', 'The admission class'), "
        "('datetimeevents_d_items', 'The datetime item codes')"
    )
    con.execute(
        "CREATE TABLE fhir_trm.vs_specimen_type(system, code) AS VALUES "
        f"('{BASE}/CodeSystem/mimic-spec-type-desc', '*'), "
        f"('{BASE}/CodeSystem/mimic-lab-fluid', '*')"
    )
    con.execute(
        "CREATE TABLE fhir_trm.vs_admission_class(system, code, display) AS VALUES "
        f"('{BASE}/CodeSystem/mimic-admission-class', '*', '*'), "
        "('http://snomed.info/sct', '308335008', 'Patient encounter procedure'), "
        "('http://snomed.info/sct', '185347001', NULL)"
    )
    con.execute(
        "CREATE TABLE fhir_trm.vs_datetimeevents_d_items(system, code, display) AS VALUES "
        f"('{BASE}/CodeSystem/mimic-d-items', 225755, 'Tube Change'), "
        f"('{BASE}/CodeSystem/mimic-d-items', 224183, 'Last dialysis')"
    )
    return con


def read(path):
    return json.loads(path.read_text())


def test_codesystem_shape(con, tmp_path):
    export_terminology(con, tmp_path, date=DATE, log=lambda message: None)
    path = tmp_path / "CodeSystem-mimic-lab-priority.json"
    resource = read(path)
    # The keys are in the order of the committed resources, which were written by fhir.resources.
    assert list(resource) == [
        "resourceType",
        "id",
        "language",
        "url",
        "version",
        "name",
        "title",
        "status",
        "date",
        "publisher",
        "description",
        "valueSet",
        "content",
        "concept",
    ]
    assert resource == {
        "resourceType": "CodeSystem",
        "id": "mimic-lab-priority",
        "language": "en",
        "url": f"{BASE}/CodeSystem/mimic-lab-priority",
        "version": "2.0",
        "name": "MimicLabPriority",
        "title": "MimicLabPriority",
        "status": "draft",
        "date": DATE,
        "publisher": "KinD Lab",
        "description": "The lab priority",
        "valueSet": f"{BASE}/ValueSet/mimic-lab-priority",
        "content": "complete",
        "concept": [{"code": "ROUTINE"}, {"code": "STAT"}],
    }
    # Indented by four spaces, with no newline at the end, as the committed files are.
    assert path.read_text().startswith('{\n    "resourceType": "CodeSystem",\n')
    assert path.read_text().endswith("]\n}")


def test_codesystem_has_no_value_set_when_the_value_set_adds_other_codes(con, tmp_path):
    # CodeSystem.valueSet names the value set that holds all of the codes of the
    # code system and nothing else. The admission class value set also includes
    # SNOMED CT codes, so the code system must not refer to it.
    con.execute(
        "INSERT INTO fhir_trm.cs_descriptions VALUES ('admission_class', 'The admission class')"
    )
    con.execute("CREATE TABLE fhir_trm.cs_admission_class(code) AS VALUES ('URGENT')")
    export_terminology(con, tmp_path, date=DATE, log=lambda message: None)
    assert "valueSet" not in read(tmp_path / "CodeSystem-mimic-admission-class.json")
    assert "valueSet" in read(tmp_path / "CodeSystem-mimic-lab-priority.json")


def test_codesystem_concepts_are_strings_sorted_by_code_without_empty_displays(con, tmp_path):
    export_terminology(con, tmp_path, date=DATE, log=lambda message: None)
    resource = read(tmp_path / "CodeSystem-mimic-d-items.json")
    assert resource["name"] == "MimicDItems"
    assert resource["concept"] == [
        {"code": "1000"},
        {"code": "220045", "display": "Heart Rate"},
        {"code": "226512", "display": "Admission Weight (Kg)"},
        {"code": "50"},
    ]


def test_non_ascii_characters_are_escaped(con, tmp_path):
    con.execute("INSERT INTO fhir_trm.cs_d_items VALUES (1, 'Temperature °C')")
    export_terminology(con, tmp_path, date=DATE, log=lambda message: None)
    text = (tmp_path / "CodeSystem-mimic-d-items.json").read_text()
    assert '"display": "Temperature \\u00b0C"' in text


def test_uncoded_valueset_includes_its_codesystem(con, tmp_path):
    export_terminology(con, tmp_path, date=DATE, log=lambda message: None)
    resource = read(tmp_path / "ValueSet-mimic-lab-priority.json")
    assert list(resource) == [
        "resourceType",
        "id",
        "language",
        "url",
        "version",
        "name",
        "title",
        "status",
        "date",
        "publisher",
        "description",
        "compose",
    ]
    assert resource == {
        "resourceType": "ValueSet",
        "id": "mimic-lab-priority",
        "language": "en",
        "url": f"{BASE}/ValueSet/mimic-lab-priority",
        "version": "2.0",
        "name": "MimicLabPriority",
        "title": "MimicLabPriority",
        "status": "draft",
        "date": DATE,
        "publisher": "KinD Lab",
        "description": "The priority of the lab item",
        "compose": {"include": [{"system": f"{BASE}/CodeSystem/mimic-lab-priority"}]},
    }


def test_coded_valueset_includes_whole_systems_for_star_rows(con, tmp_path):
    export_terminology(con, tmp_path, date=DATE, log=lambda message: None)
    resource = read(tmp_path / "ValueSet-mimic-specimen-type.json")
    # The systems are included in the order of the rows of the table.
    assert resource["compose"] == {
        "include": [
            {"system": f"{BASE}/CodeSystem/mimic-spec-type-desc"},
            {"system": f"{BASE}/CodeSystem/mimic-lab-fluid"},
        ]
    }


def test_coded_valueset_lists_concepts_sorted_by_code(con, tmp_path):
    export_terminology(con, tmp_path, date=DATE, log=lambda message: None)
    admission_class = read(tmp_path / "ValueSet-mimic-admission-class.json")
    assert admission_class["compose"] == {
        "include": [
            {"system": f"{BASE}/CodeSystem/mimic-admission-class"},
            {
                "system": "http://snomed.info/sct",
                "concept": [
                    {"code": "185347001"},
                    {"code": "308335008", "display": "Patient encounter procedure"},
                ],
            },
        ]
    }
    d_items = read(tmp_path / "ValueSet-mimic-datetimeevents-d-items.json")
    assert d_items["compose"] == {
        "include": [
            {
                "system": f"{BASE}/CodeSystem/mimic-d-items",
                "concept": [
                    {"code": "224183", "display": "Last dialysis"},
                    {"code": "225755", "display": "Tube Change"},
                ],
            }
        ]
    }


@pytest.mark.parametrize("code", ["*", "", None])
def test_invalid_concept_code_in_coded_valueset_is_an_error(con, tmp_path, code):
    con.execute(
        "INSERT INTO fhir_trm.vs_admission_class VALUES ('http://snomed.info/sct', ?, 'Invalid')",
        [code],
    )
    with pytest.raises(ValueError, match="Invalid concept code"):
        export_terminology(con, tmp_path, date=DATE, log=lambda message: None)


@pytest.mark.parametrize("code", ["", None])
def test_invalid_concept_code_in_codesystem_is_an_error(con, tmp_path, code):
    con.execute("INSERT INTO fhir_trm.cs_lab_priority VALUES (?)", [code])
    with pytest.raises(ValueError, match="Invalid concept code"):
        export_terminology(con, tmp_path, date=DATE, log=lambda message: None)


def test_every_description_gets_a_file_and_progress_line(con, tmp_path):
    messages = []
    counts = export_terminology(con, tmp_path, date=DATE, log=messages.append)
    assert sorted(path.name for path in tmp_path.iterdir()) == [
        "CodeSystem-mimic-d-items.json",
        "CodeSystem-mimic-lab-priority.json",
        "ValueSet-mimic-admission-class.json",
        "ValueSet-mimic-datetimeevents-d-items.json",
        "ValueSet-mimic-lab-priority.json",
        "ValueSet-mimic-specimen-type.json",
    ]
    assert counts == {
        "CodeSystem-mimic-d-items": 4,
        "CodeSystem-mimic-lab-priority": 2,
        "ValueSet-mimic-lab-priority": 0,
        "ValueSet-mimic-specimen-type": 0,
        "ValueSet-mimic-admission-class": 2,
        "ValueSet-mimic-datetimeevents-d-items": 2,
    }
    assert len(messages) == len(counts)
    assert "CodeSystem-mimic-d-items: 4 concepts" in messages


def test_output_is_deterministic(con, tmp_path):
    first, second = tmp_path / "first", tmp_path / "second"
    export_terminology(con, first, date=DATE, log=lambda message: None)
    # The same rows in a different physical order give the same files.
    for table in ("cs_d_items", "vs_datetimeevents_d_items"):
        con.execute(
            f"CREATE OR REPLACE TABLE fhir_trm.{table} AS "
            f"SELECT * FROM fhir_trm.{table} ORDER BY code DESC"
        )
    export_terminology(con, second, date=DATE, log=lambda message: None)
    for path in first.iterdir():
        assert path.read_bytes() == (second / path.name).read_bytes()


def test_date_defaults_to_now_with_offset(con, tmp_path):
    export_terminology(con, tmp_path, log=lambda message: None)
    date = read(tmp_path / "CodeSystem-mimic-lab-priority.json")["date"]
    assert len(date) == len("2024-06-28T13:46:38+10:00")
    assert date[10] == "T" and date[19] in "+-"


def test_date_must_be_a_datetime_with_offset(con, tmp_path):
    with pytest.raises(ValueError, match="date"):
        export_terminology(con, tmp_path, date="28 June 2024", log=lambda message: None)
    with pytest.raises(ValueError, match="date"):
        export_terminology(con, tmp_path, date="2024-06-28T13:46:38", log=lambda message: None)
