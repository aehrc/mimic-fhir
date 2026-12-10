"""Tests of the standard code systems used for ICD, CPT and HCPCS codes.

Author: John Grimes

kind-lab/mimic-profiles#31: diagnoses, procedures and encounter types are coded
with the standard system URIs and code formats, rather than with copies of the
code systems made from MIMIC-IV.
"""

import csv
import gzip
import json
import re
from pathlib import Path

import duckdb
import pytest

ROOT = Path(__file__).parent.parent
MACROS = ROOT / "sql" / "macros.sql"
ICD10_VERSIONS = ROOT / "data" / "icd10_versions.csv"

ICD9 = "http://hl7.org/fhir/sid/icd-9-cm"
ICD10_CM = "http://hl7.org/fhir/sid/icd-10-cm"
ICD10_PCS = "http://www.cms.gov/Medicare/Coding/ICD10"
CPT = "http://www.ama-assn.org/go/cpt"
HCPCS = "http://www.cms.gov/Medicare/Coding/HCPCSReleaseCodeSets"
MIMIC_SYSTEMS = re.compile(
    r"http://mimic\.mit\.edu/fhir/mimic/CodeSystem/"
    r"(mimic-diagnosis-icd.*|mimic-procedure-icd.*|mimic-hcpcs-cd)"
)
PROFILES = ["MimicCondition", "MimicConditionED", "MimicProcedure", "MimicEncounter"]


@pytest.fixture
def con():
    """A connection with the macros loaded."""
    connection = duckdb.connect()
    connection.execute(MACROS.read_text())
    return connection


def evaluate(con, expression: str, value):
    return con.execute(f"SELECT {expression}", [value]).fetchone()[0]


# --- Macros ---


@pytest.mark.parametrize(
    ("code", "expected"),
    [
        ("4019", "401.9"),
        ("25000", "250.00"),
        ("412", "412"),
        ("V462", "V46.2"),
        ("V08", "V08"),
        ("V5861", "V58.61"),
        # E codes have four characters before the point.
        ("E8809", "E880.9"),
        ("E849", "E849"),
        ("E8497", "E849.7"),
        (" 4019 ", "401.9"),
        ("412  ", "412"),
        (None, None),
    ],
)
def test_icd9_diagnosis_code(con, code, expected):
    assert evaluate(con, "icd9_diagnosis_code(?)", code) == expected


@pytest.mark.parametrize(
    ("code", "expected"),
    [
        ("3893", "38.93"),
        ("009", "00.9"),
        ("5491", "54.91"),
        (" 3893 ", "38.93"),
        (None, None),
    ],
)
def test_icd9_procedure_code(con, code, expected):
    assert evaluate(con, "icd9_procedure_code(?)", code) == expected


@pytest.mark.parametrize(
    ("code", "expected"),
    [
        ("A021", "A02.1"),
        ("I10", "I10"),
        ("S72001A", "S72.001A"),
        ("E119", "E11.9"),
        ("V0001XA", "V00.01XA"),
        (" I10 ", "I10"),
        ("A021 ", "A02.1"),
        (None, None),
    ],
)
def test_icd10_cm_code(con, code, expected):
    assert evaluate(con, "icd10_cm_code(?)", code) == expected


@pytest.mark.parametrize(
    ("code", "expected"),
    [
        ("99219", CPT),
        ("00100", CPT),
        ("0001F", CPT),
        ("0016T", CPT),
        ("0001U", CPT),
        ("0002M", CPT),
        ("G0378", HCPCS),
        ("C9600", HCPCS),
        (None, None),
    ],
)
def test_hcpcs_system(con, code, expected):
    assert evaluate(con, "hcpcs_system(?)", code) == expected


@pytest.mark.parametrize("code", ["A1", "AA   ", "9929", "992190", "0001X", "g0378", "GG378"])
def test_hcpcs_system_rejects_code_that_is_neither_cpt_nor_hcpcs(con, code):
    with pytest.raises(duckdb.Error, match="Not a CPT or HCPCS Level II code"):
        evaluate(con, "hcpcs_system(?)", code)


# --- Demo output ---


def read_resources(demo_output: Path, profile: str) -> list[dict]:
    with gzip.open(demo_output / "ndjson" / f"{profile}.ndjson.gz", "rt") as file:
        return [json.loads(line) for line in file]


def codings(resource: dict):
    """Every coding in the resource, with the profile-specific code elements."""
    if "code" in resource:
        yield from resource["code"]["coding"]
    for concept in resource.get("type", []):
        yield from concept["coding"]


@pytest.fixture(scope="module")
def output(demo_output) -> dict[str, list[dict]]:
    return {profile: read_resources(demo_output, profile) for profile in PROFILES}


@pytest.fixture(scope="module")
def icd10_versions() -> dict[tuple[str, str], str]:
    with ICD10_VERSIONS.open() as file:
        return {(row["system"], row["code"]): row["version"] for row in csv.DictReader(file)}


@pytest.mark.parametrize("profile", PROFILES)
def test_no_mimic_copies_of_standard_code_systems(output, profile):
    systems = {coding["system"] for resource in output[profile] for coding in codings(resource)}
    assert not [system for system in systems if MIMIC_SYSTEMS.fullmatch(system)]


def test_every_diagnosis_and_procedure_has_a_code(output):
    for profile in ("MimicCondition", "MimicConditionED", "MimicProcedure"):
        for resource in output[profile]:
            [coding] = resource["code"]["coding"]
            assert coding.get("code") and coding.get("display"), resource["id"]


@pytest.mark.parametrize(
    ("profile", "pattern"),
    [
        # ICD-9-CM diagnosis codes have the point after the third character, or
        # after the fourth for E codes.
        ("MimicCondition", r"(E[0-9]{3}|[0-9V][0-9]{2})(\.[0-9]{1,2})?"),
        ("MimicConditionED", r"(E[0-9]{3}|[0-9V][0-9]{2})(\.[0-9]{1,2})?"),
        # ICD-9-CM procedure codes have the point after the second character.
        ("MimicProcedure", r"[0-9]{2}\.[0-9]{1,2}"),
    ],
)
def test_icd9_codes_have_the_point_in_the_right_place(output, profile, pattern):
    codes = [
        coding["code"]
        for resource in output[profile]
        for coding in codings(resource)
        if coding["system"] == ICD9
    ]
    assert codes
    assert [code for code in codes if not re.fullmatch(pattern, code)] == []


@pytest.mark.parametrize("profile", ["MimicCondition", "MimicConditionED"])
def test_icd10_cm_codes_have_the_point_after_the_third_character(output, profile):
    codes = [
        coding["code"]
        for resource in output[profile]
        for coding in codings(resource)
        if coding["system"] == ICD10_CM
    ]
    assert codes
    pattern = r"[A-Z][0-9][0-9A-Z](\.[0-9A-Z]{1,4})?"
    assert [code for code in codes if not re.fullmatch(pattern, code)] == []


def test_icd10_pcs_codes_are_seven_characters_without_a_point(output):
    codes = [
        coding["code"]
        for resource in output["MimicProcedure"]
        for coding in codings(resource)
        if coding["system"] == ICD10_PCS
    ]
    assert codes
    assert [code for code in codes if not re.fullmatch(r"[0-9A-HJ-NP-Z]{7}", code)] == []


@pytest.mark.parametrize("profile", PROFILES)
def test_only_icd10_codings_have_a_version(output, icd10_versions, profile):
    for resource in output[profile]:
        for coding in codings(resource):
            if coding["system"] in (ICD10_CM, ICD10_PCS):
                # The lookup holds the codes in the MIMIC form, without the point.
                key = (coding["system"], coding["code"].replace(".", ""))
                assert coding.get("version") == icd10_versions.get(key), coding
            else:
                assert "version" not in coding, coding


def test_encounter_types_use_cpt_or_hcpcs(output):
    types = [coding for resource in output["MimicEncounter"] for coding in codings(resource)]
    cpt = [coding for coding in types if coding["system"] == CPT]
    hcpcs = [coding for coding in types if coding["system"] == HCPCS]
    assert cpt and hcpcs
    # MIMIC-IV describes a CPT code by the name of its section, which is not a
    # display of the code, so CPT codings have none.
    assert [coding for coding in cpt if "display" in coding] == []
    assert all(re.fullmatch(r"[0-9]{5}|[0-9]{4}[FTUM]", coding["code"]) for coding in cpt)
    assert all(re.fullmatch(r"[A-Z][0-9]{4}", coding["code"]) for coding in hcpcs)
    assert all(coding.get("display") for coding in hcpcs)
