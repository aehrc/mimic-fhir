"""Tests for the SQL that writes resources as NDJSON and Parquet on FHIR.

Author: John Grimes
"""

import datetime
import json
from decimal import Decimal
from pathlib import Path

import duckdb
import pytest

from mimic_fhir.render import json_expression, parquet_columns

MACROS = Path(__file__).parent.parent / "sql" / "macros.sql"


@pytest.fixture
def con():
    """A connection with the macros loaded and the time zone that the build uses."""
    connection = duckdb.connect()
    connection.execute("SET TimeZone = 'UTC'")
    connection.execute(MACROS.read_text())
    return connection


def render_json(con, select: str):
    """Evaluates a struct expression and returns it as parsed JSON, with its text."""
    relation = con.sql(f"SELECT {select} AS fhir")
    text = con.execute(
        f"SELECT {json_expression('fhir', relation.types[0])} FROM relation"
    ).fetchone()[0]
    return json.loads(text), text


def write_parquet(con, tmp_path, select: str) -> str:
    """Writes a resource struct expression as a Parquet on FHIR file."""
    relation = con.sql(f"SELECT {select} AS fhir")
    path = str(tmp_path / "out.parquet")
    columns = ", ".join(parquet_columns(relation.types[0]))
    con.execute(f"COPY (SELECT {columns} FROM relation) TO '{path}' (FORMAT parquet)")
    return path


# --- NDJSON ---


def test_json_omits_null_fields_and_null_structs(con):
    # A null field and a null struct are both left out, as FHIR JSON has no nulls.
    parsed, _ = render_json(
        con, "{'id': 'a', 'gender': NULL::VARCHAR, 'period': NULL::STRUCT(\"start\" VARCHAR)}"
    )
    assert parsed == {"id": "a"}


def test_json_keeps_struct_whose_fields_are_all_null(con):
    # This matches jsonb_strip_nulls in the PostgreSQL implementation, which
    # removed null fields but kept the object that contained them.
    parsed, _ = render_json(con, "{'id': 'a', 'code': {'text': NULL::VARCHAR}}")
    assert parsed == {"id": "a", "code": {}}


def test_json_removes_nulls_inside_lists_of_structs(con):
    parsed, _ = render_json(con, "{'coding': [{'code': 'x', 'display': NULL::VARCHAR}]}")
    assert parsed == {"coding": [{"code": "x"}]}


def test_json_writes_null_list_items_and_empty_lists(con):
    parsed, _ = render_json(con, "{'given': ['a', NULL], 'prefix': []::VARCHAR[]}")
    assert parsed == {"given": ["a", None], "prefix": []}


def test_json_escapes_strings(con):
    # Quotes, backslashes and control characters must be escaped exactly once
    # (kind-lab/mimic-fhir#91).
    value = '150-150-200-"300" \\ \n\t #,'
    con.execute("CREATE TABLE t AS SELECT ? AS s", [value])
    dtype = con.sql("SELECT {'text': s} AS fhir FROM t").types[0]
    text = con.execute(
        f"SELECT {json_expression('fhir', dtype)} FROM (SELECT {{'text': s}} AS fhir FROM t)"
    ).fetchone()[0]
    assert "\n" not in text
    assert json.loads(text) == {"text": value}


def test_json_writes_decimals_as_numbers_with_their_precision(con):
    _, text = render_json(con, "{'value': fhir_decimal('7.40'), 'low': fhir_decimal(NULL)}")
    assert text == '{"value":7.40}'


def test_json_writes_booleans_and_integers(con):
    _, text = render_json(con, "{'active': true, 'rank': 2::INTEGER}")
    assert text == '{"active":true,"rank":2}'


def test_json_writes_dates_and_times(con):
    parsed, _ = render_json(
        con,
        "{'birthDate': DATE '2083-04-10', 'issued': TIMESTAMP '2180-08-10 12:53:00', "
        "'precise': TIMESTAMP '2180-08-10 12:53:00.25'}",
    )
    # Times are the MIMIC-IV wall-clock time with a UTC offset (kind-lab/mimic-fhir#124).
    assert parsed == {
        "birthDate": "2083-04-10",
        "issued": "2180-08-10T12:53:00+00:00",
        "precise": "2180-08-10T12:53:00.25+00:00",
    }


@pytest.mark.parametrize("expr", ["1.5::DOUBLE", "1.5::DECIMAL(4, 1)", "1::BIGINT", "uuid()"])
def test_json_rejects_types_with_no_fhir_representation(con, expr):
    relation = con.sql(f"SELECT {{'value': {expr}}} AS fhir")
    with pytest.raises(TypeError, match="fhir.value"):
        json_expression("fhir", relation.types[0])


# --- Macros ---


@pytest.mark.parametrize(
    ("text", "expected"),
    [
        ("7.40", "7.40"),
        ("-0.5", "-0.5"),
        ("100", "100"),
        ("1e-05", "1e-05"),
        ("+5", "5"),
        (".5", "0.5"),
        ("-.5", "-0.5"),
        ("5.", "5"),
        ("007.10", "7.10"),
        (" 12 ", "12"),
        ("0.0", "0.0"),
    ],
)
def test_decimal_text_is_valid_json(con, text, expected):
    result = con.execute("SELECT fhir_decimal_text(?)", [text]).fetchone()[0]
    assert result == expected
    json.loads(result)


def test_decimal_text_rejects_text_that_is_not_a_number(con):
    with pytest.raises(duckdb.Error, match="Not a decimal: q12h"):
        con.execute("SELECT fhir_decimal_text('q12h')").fetchone()


def test_decimal_accepts_numeric_types(con):
    row = con.execute(
        "SELECT fhir_decimal(100::INTEGER), fhir_decimal(2.50::DECIMAL(5, 2))"
    ).fetchone()
    assert row == ({"__decimal": "100"}, {"__decimal": "2.50"})


def test_uuid_v5_matches_the_python_implementation(con):
    import uuid

    namespace = uuid.uuid5(uuid.uuid5(uuid.NAMESPACE_OID, "MIMIC-IV"), "Patient")
    for name in ["10007795", "", "é"]:
        result = con.execute("SELECT uuid_v5(?, ?)", [str(namespace), name]).fetchone()[0]
        assert result == str(uuid.uuid5(namespace, name))
    assert con.execute("SELECT uuid_v5(uuid_ns_oid(), 'MIMIC-IV')").fetchone()[0] == str(
        uuid.uuid5(uuid.NAMESPACE_OID, "MIMIC-IV")
    )
    assert con.execute("SELECT uuid_v5(uuid_ns_oid(), NULL)").fetchone()[0] is None


# --- Parquet on FHIR ---

RESOURCE = """{
    'resourceType': 'Observation',
    'id': 'obs-' || i,
    'meta': {'profile': ['http://example.org/profile']},
    'effectiveDateTime': TIMESTAMP '2180-08-10 12:53:00',
    'valueQuantity': {'value': fhir_decimal('7.40'), 'unit': 'mg'},
    'component': [{'valueQuantity': {'value': fhir_decimal('0.000000005')}}]
}"""


def write_observations(con, tmp_path) -> str:
    con.execute("CREATE TABLE numbers AS SELECT range AS i FROM range(3)")
    relation = con.sql(f"SELECT {RESOURCE} AS fhir FROM numbers")
    path = str(tmp_path / "out.parquet")
    columns = ", ".join(parquet_columns(relation.types[0]))
    con.execute(f"COPY (SELECT {columns} FROM relation) TO '{path}' (FORMAT parquet)")
    return path


def test_parquet_schema_complies_with_parquet_on_fhir(con, tmp_path):
    path = write_observations(con, tmp_path)
    schema = con.sql(
        f"SELECT name, type, repetition_type, logical_type FROM parquet_schema('{path}')"
    ).fetchall()
    fields = {name: (ptype, repetition, logical) for name, ptype, repetition, logical in schema}

    # The layout column is an optional boolean with no logical type.
    assert fields["__pof_v1"] == ("BOOLEAN", "OPTIONAL", None)
    assert fields["resourceType"][0] == "BYTE_ARRAY"
    # Every field other than resourceType and the schema root is optional, or is
    # the repeated group of a list.
    for name, _, repetition, _ in schema[1:]:
        if name == "resourceType":
            continue
        assert repetition == ("REPEATED" if name == "list" else "OPTIONAL"), name
    # Annotations have the types that the specification gives them.
    assert fields["__start"][0] == "INT64"
    assert "isAdjustedToUTC=1" in fields["__start"][2] and "MICROS" in fields["__start"][2]
    assert fields["__numeric"][0] == "FIXED_LEN_BYTE_ARRAY"
    assert fields["__numeric"][2] == "DecimalType(scale=8, precision=38)"


def test_parquet_values_and_annotations(con, tmp_path):
    path = write_observations(con, tmp_path)
    row = con.sql(f"SELECT * FROM '{path}' WHERE id = 'obs-0'").fetchall()[0]
    columns = con.sql(f"SELECT * FROM '{path}'").columns
    record = dict(zip(columns, row, strict=True))
    utc = datetime.UTC

    assert record["resourceType"] == "Observation"
    assert record["__pof_v1"] is None
    # Times are strings, with the range of instants that they cover beside them.
    assert record["effectiveDateTime"] == "2180-08-10T12:53:00+00:00"
    start = record["_effectiveDateTime"]["__start"]
    end = record["_effectiveDateTime"]["__end"]
    assert start.astimezone(utc) == datetime.datetime(2180, 8, 10, 12, 53, 0, tzinfo=utc)
    assert end.astimezone(utc) == datetime.datetime(2180, 8, 10, 12, 53, 0, 999999, tzinfo=utc)
    # Decimals are strings that keep their precision, with a numeric form beside them.
    assert record["valueQuantity"]["value"] == "7.40"
    assert record["valueQuantity"]["_value"]["__numeric"] == Decimal("7.4")
    # The numeric form is rounded to eight places, half away from zero.
    component = record["component"][0]["valueQuantity"]
    assert component["value"] == "0.000000005"
    assert component["_value"]["__numeric"] == Decimal("0.00000001")


def test_parquet_date_range_covers_the_whole_day(con, tmp_path):
    path = write_parquet(
        con, tmp_path, "{'resourceType': 'Patient', 'id': 'a', 'birthDate': DATE '2083-04-10'}"
    )
    birth_date, annotations = con.execute(f"SELECT birthDate, _birthDate FROM '{path}'").fetchone()
    utc = datetime.UTC
    assert birth_date == "2083-04-10"
    assert annotations["__start"].astimezone(utc) == datetime.datetime(2083, 4, 10, tzinfo=utc)
    assert annotations["__end"].astimezone(utc) == datetime.datetime(
        2083, 4, 10, 23, 59, 59, 999999, tzinfo=utc
    )


def test_parquet_keeps_null_structs_null(con, tmp_path):
    path = write_parquet(
        con,
        tmp_path,
        "{'resourceType': 'Patient', 'id': 'a', 'period': NULL::STRUCT(\"start\" TIMESTAMP)}",
    )
    assert con.execute(f"SELECT period FROM '{path}'").fetchone()[0] is None


def test_parquet_requires_resource_type_and_id(con):
    relation = con.sql("SELECT {'id': 'a'} AS fhir")
    with pytest.raises(TypeError, match="resourceType and id"):
        parquet_columns(relation.types[0])
