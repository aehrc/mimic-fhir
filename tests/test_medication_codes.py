"""Tests of the medication codes in a build of the open demo dataset.

These cover kind-lab/mimic-fhir#131 (every available medication code is
included, and NDCs use http://hl7.org/fhir/sid/ndc where their hyphenated form
is known), kind-lab/mimic-fhir#130 (IV therapy and TPN orders carry their order
type in category rather than in medication[x]) and kind-lab/mimic-fhir#92
(MedicationDispense quantities are numbers).

Expected values are worked out from the source csv.gz files and from
data/ndc.csv, so that the tests do not depend on which NDCs are in the lookup.
The demo has no pharmacy.fill_quantity values, so the test for #92 runs the
MedicationDispense query on the demo with fill quantities added.

Author: John Grimes
"""

import csv
import gzip
import json
import re
import uuid
from collections import Counter, defaultdict
from pathlib import Path

import duckdb
import pytest

from mimic_fhir.build import SETUP_SCRIPTS, connect, load_source_tables, run_script, write_ndjson

from .conftest import MIMIC_IV, MIMIC_IV_ED

NDC_LOOKUP = Path(__file__).resolve().parent.parent / "data" / "ndc.csv"

CS = "http://mimic.mit.edu/fhir/mimic/CodeSystem/"
SID_NDC = "http://hl7.org/fhir/sid/ndc"
MIMIC_NDC = CS + "mimic-medication-ndc"
FORMULARY = CS + "mimic-medication-formulary-drug-cd"
GSN = CS + "mimic-medication-gsn"
NAME = CS + "mimic-medication-name"
POE_IV = CS + "mimic-medication-poe-iv"
NULL_FLAVOR = "http://terminology.hl7.org/CodeSystem/v3-NullFlavor"
IV_ORDER_TYPES = ("TPN", "IV therapy")
UNKNOWN = {"coding": [{"system": NULL_FLAVOR, "code": "UNK", "display": "unknown"}]}

# The namespace of resource ids, as in sql/fhir_etl/uuid_namespace.sql.
MIMIC_NAMESPACE = uuid.uuid5(uuid.NAMESPACE_OID, "MIMIC-IV")


def read_resources(output: Path, profile: str) -> list[dict]:
    """Reads the resources of a profile from the NDJSON output."""
    with gzip.open(output / "ndjson" / f"{profile}.ndjson.gz", "rt") as file:
        return [json.loads(line) for line in file]


def normalise(text: str | None) -> str | None:
    """Collapses runs of whitespace and trims, as the SQL does for codes."""
    return None if text is None else re.sub(r"\s+", " ", text).strip()


def ndc_coding(ndc11: str, lookup: dict[str, str]) -> dict:
    """The coding of an 11-digit MIMIC NDC."""
    if ndc11 in lookup:
        return {"system": SID_NDC, "code": lookup[ndc11]}
    return {"system": MIMIC_NDC, "code": ndc11}


def resource_id(namespace: str, name: str) -> str:
    return str(uuid.uuid5(uuid.uuid5(MIMIC_NAMESPACE, namespace), name))


@pytest.fixture(scope="module")
def ndc_lookup() -> dict[str, str]:
    """The hyphenated 10-digit form of each 11-digit NDC in data/ndc.csv."""
    with NDC_LOOKUP.open(newline="") as file:
        return {row["ndc11"]: row["ndc10"] for row in csv.DictReader(file)}


@pytest.fixture(scope="module")
def source() -> duckdb.DuckDBPyConnection:
    """Views of the source tables, read in the same CSV dialect as the build."""
    con = duckdb.connect()
    tables = {
        "prescriptions": MIMIC_IV / "hosp" / "prescriptions.csv.gz",
        "emar": MIMIC_IV / "hosp" / "emar.csv.gz",
        "emar_detail": MIMIC_IV / "hosp" / "emar_detail.csv.gz",
        "poe": MIMIC_IV / "hosp" / "poe.csv.gz",
        "medrecon": MIMIC_IV_ED / "ed" / "medrecon.csv.gz",
    }
    for name, path in tables.items():
        con.execute(
            f"CREATE TABLE {name} AS SELECT * FROM read_csv('{path}', header = true, "
            "quote = '\"', escape = '\"', nullstr = '', allow_quoted_nulls = false, "
            "all_varchar = true)"
        )
    return con


def gsns(value: str | None) -> list[str]:
    """The GSNs in a prescriptions.gsn value, which may hold several."""
    return [gsn for gsn in (value or "").split() if gsn != "0"]


def is_ndc(value: str | None) -> bool:
    return value not in (None, "", "0")


def medication_key(medication: dict) -> tuple:
    """The source combination of a Medication, from its identifiers."""
    identifiers = {i["system"]: i["value"] for i in medication["identifier"]}
    return (
        identifiers.get(MIMIC_NDC),
        identifiers.get(FORMULARY),
        identifiers.get(NAME, ""),
    )


@pytest.fixture(scope="module")
def prescription_rows(source) -> list[tuple]:
    return source.execute("SELECT ndc, formulary_drug_cd, drug, gsn FROM prescriptions").fetchall()


@pytest.fixture(scope="module")
def medications(demo_output) -> dict[tuple, dict]:
    resources = read_resources(demo_output, "MimicMedication")
    by_key = {medication_key(m): m for m in resources}
    assert len(by_key) == len(resources)
    return by_key


def row_key(ndc, formulary_drug_cd, drug) -> tuple:
    return (ndc if is_ndc(ndc) else None, formulary_drug_cd or None, drug)


def test_every_medication_has_the_drug_name_as_text(prescription_rows, medications):
    # The text is the name as recorded, without leading or trailing spaces.
    names = defaultdict(set)
    for ndc, formulary_drug_cd, drug, _ in prescription_rows:
        names[row_key(ndc, formulary_drug_cd, drug)].add(drug.strip())
    for key, medication in medications.items():
        assert medication["code"]["text"] in names[key]


def test_medication_codings_are_every_code_of_the_source_rows(
    prescription_rows, medications, ndc_lookup
):
    expected_gsns = defaultdict(set)
    for ndc, formulary_drug_cd, drug, gsn in prescription_rows:
        expected_gsns[row_key(ndc, formulary_drug_cd, drug)].update(gsns(gsn))
    assert expected_gsns.keys() == medications.keys()

    for key, medication in medications.items():
        ndc, formulary_drug_cd, drug = key
        expected = []
        if ndc:
            expected.append(ndc_coding(ndc, ndc_lookup))
        if formulary_drug_cd:
            expected.append({"system": FORMULARY, "code": normalise(formulary_drug_cd)})
        expected += [{"system": GSN, "code": gsn} for gsn in sorted(expected_gsns[key])]
        if normalise(drug):
            expected.append({"system": NAME, "code": normalise(drug)})
        assert medication["code"]["coding"] == expected, key


def test_medication_codings_are_in_order_and_not_repeated(medications):
    rank = {SID_NDC: 0, MIMIC_NDC: 0, FORMULARY: 1, GSN: 2, NAME: 3}
    for medication in medications.values():
        codings = medication["code"]["coding"]
        pairs = [(c["system"], c["code"]) for c in codings]
        assert len(set(pairs)) == len(pairs)
        assert [rank[s] for s, _ in pairs] == sorted(rank[s] for s, _ in pairs)
        assert sum(rank[s] == 0 for s, _ in pairs) <= 1
        gsn_codes = [code for system, code in pairs if system == GSN]
        assert gsn_codes == sorted(gsn_codes)


def test_rows_with_ndc_formulary_code_and_gsn_have_all_four_codings(prescription_rows, medications):
    # The issue counts 15,456 of the 18,087 demo prescriptions rows with an
    # NDC, a formulary code and a GSN.
    complete = [row for row in prescription_rows if is_ndc(row[0]) and row[1] and gsns(row[3])]
    assert (len(prescription_rows), len(complete)) == (18087, 15456)
    for ndc, formulary_drug_cd, drug, _ in complete:
        coding = medications[row_key(ndc, formulary_drug_cd, drug)]["code"]["coding"]
        systems = {c["system"] for c in coding}
        assert systems & {SID_NDC, MIMIC_NDC}
        assert {FORMULARY, GSN, NAME} <= systems


def test_a_row_with_several_gsns_has_a_coding_for_each(prescription_rows, medications):
    multiple = [row for row in prescription_rows if len(gsns(row[3])) > 1]
    assert len(multiple) == 5
    for ndc, formulary_drug_cd, drug, gsn in multiple:
        coding = medications[row_key(ndc, formulary_drug_cd, drug)]["code"]["coding"]
        codes = {c["code"] for c in coding if c["system"] == GSN}
        assert set(gsns(gsn)) <= codes


def test_ndc_codings_follow_the_lookup(medications, ndc_lookup):
    for (ndc, _, _), medication in medications.items():
        for coding in medication["code"]["coding"]:
            if coding["system"] == SID_NDC:
                assert coding["code"] == ndc_lookup[ndc]
                assert re.fullmatch(r"\d{4,5}-\d{3,4}-\d{1,2}", coding["code"])
                assert len(coding["code"]) == 12
            elif coding["system"] == MIMIC_NDC:
                assert coding["code"] == ndc
                assert ndc not in ndc_lookup
                assert re.fullmatch(r"\d{11}", coding["code"])


def test_medication_statement_ndc_codings_follow_the_lookup(demo_output, source, ndc_lookup):
    # One statement for each distinct stay, time, name, GSN and NDC. A GSN of
    # '0' means that the statement has no codings at all.
    rows = source.execute(
        "SELECT DISTINCT m.stay_id, m.charttime, m.name, m.gsn, m.ndc FROM medrecon m "
        f"JOIN read_csv('{MIMIC_IV / 'hosp' / 'patients.csv.gz'}', all_varchar = true) p "
        "ON m.subject_id = p.subject_id WHERE m.gsn != '0' AND m.ndc != '0'"
    ).fetchall()
    expected = Counter(
        (coding["system"], coding["code"])
        for coding in (ndc_coding(row[4], ndc_lookup) for row in rows)
    )
    actual = Counter(
        (coding["system"], coding["code"])
        for statement in read_resources(demo_output, "MimicMedicationStatementED")
        for coding in statement["medicationCodeableConcept"].get("coding", [])
        if coding["system"] in (SID_NDC, MIMIC_NDC)
    )
    assert actual == expected


def test_no_medication_is_coded_as_an_order_type(demo_output):
    for path in (demo_output / "ndjson").glob("*.ndjson.gz"):
        with gzip.open(path, "rt") as file:
            for line in file:
                concept = json.loads(line).get("medicationCodeableConcept", {})
                assert all(c["system"] != POE_IV for c in concept.get("coding", [])), path


def test_poe_requests_have_order_type_in_category(demo_output, source):
    # The POE-based requests are those of emar rows whose pharmacy_id is not in
    # prescriptions. In the demo each order has one medication name or none.
    rows = source.execute(
        "SELECT DISTINCT em.poe_id, em.medication, poe.order_type FROM emar em "
        "LEFT JOIN poe ON em.poe_id = poe.poe_id "
        "WHERE (em.pharmacy_id IS NULL OR em.pharmacy_id NOT IN "
        "(SELECT pharmacy_id FROM prescriptions WHERE pharmacy_id IS NOT NULL)) "
        "AND (em.medication IS NOT NULL OR poe.order_type IN ('TPN', 'IV therapy'))"
    ).fetchall()
    orders = {poe_id: (medication, order_type) for poe_id, medication, order_type in rows}
    assert len(orders) == len(rows)

    requests = [
        r
        for r in read_resources(demo_output, "MimicMedicationRequest")
        if r["identifier"][0]["system"].endswith("medication-request-poe")
    ]
    assert requests
    for request in requests:
        medication, order_type = orders[request["identifier"][0]["value"]]
        if order_type in IV_ORDER_TYPES:
            assert request["category"] == [{"coding": [{"system": POE_IV, "code": order_type}]}]
        else:
            assert "category" not in request
        if not normalise(medication):
            assert request["medicationCodeableConcept"] == UNKNOWN
        else:
            assert request["medicationCodeableConcept"]["coding"] == [
                {"system": NAME, "code": normalise(medication)}
            ]


def test_administrations_have_product_and_name_codings_and_category(demo_output, source):
    details = source.execute(
        "SELECT ed.emar_id, ed.parent_field_ordinal, ed.product_code, "
        "ed.product_description, em.medication, poe.order_type FROM emar_detail ed "
        "LEFT JOIN emar em ON ed.emar_id = em.emar_id "
        "LEFT JOIN poe ON em.poe_id = poe.poe_id WHERE ed.parent_field_ordinal IS NOT NULL"
    ).fetchall()
    groups = defaultdict(list)
    for emar_id, ordinal, *rest in details:
        groups[resource_id("MedicationAdministration", f"{emar_id}-{ordinal}")].append(rest)

    administrations = read_resources(demo_output, "MimicMedicationAdministration")
    assert administrations
    for administration in administrations:
        rows = groups[administration["id"]]
        _, _, medication, order_type = rows[0]
        codes = [row[0] for row in rows if row[0] is not None]
        product_code = max(codes) if codes else None
        descriptions = [r[1] for r in rows if r[0] == product_code and r[1] is not None]
        description = max(descriptions) if product_code and descriptions else None

        coding = []
        if product_code:
            coding.append({"system": FORMULARY, "code": product_code})
        if normalise(medication):
            coding.append({"system": NAME, "code": normalise(medication)})
        expected = {"coding": coding} if coding else UNKNOWN
        if coding and (description or medication):
            expected["text"] = (description or medication).strip()
        assert administration["medicationCodeableConcept"] == expected

        if order_type in IV_ORDER_TYPES:
            assert administration["category"] == {
                "coding": [{"system": POE_IV, "code": order_type}]
            }
        else:
            assert "category" not in administration


def test_medication_dispense_quantity_values_are_numbers(tmp_path):
    # kind-lab/mimic-fhir#92: the PostgreSQL version wrote some quantities as
    # strings, such as "q12h". Fill quantities in the forms found in MIMIC-IV
    # are given to the demo pharmacy rows in turn.
    fill_quantities = ["q12h", "#2", "10 ml", "1 'btl'", "2.5", "30", "1/2", None]
    con = connect()
    load_source_tables(con, MIMIC_IV, MIMIC_IV_ED, log=lambda message: None)
    for script in SETUP_SCRIPTS:
        run_script(con, script)
    con.execute(
        "UPDATE mimiciv_hosp.pharmacy SET fill_quantity = (?)[pharmacy_id % ? + 1]",
        [fill_quantities, len(fill_quantities)],
    )
    run_script(con, "fhir_medication_dispense.sql")
    path = tmp_path / "MimicMedicationDispense.ndjson.gz"
    write_ndjson(con, "mimic_fhir.medication_dispense", path)

    with gzip.open(path, "rt") as file:
        dispenses = [json.loads(line) for line in file]
    values = [d["quantity"]["value"] for d in dispenses if "value" in d.get("quantity", {})]
    assert len(values) > len(dispenses) / 2
    assert all(isinstance(v, int | float) and not isinstance(v, bool) for v in values)
    assert set(values) == {2, 10, 1, 2.5, 30}
