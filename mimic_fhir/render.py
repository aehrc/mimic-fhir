"""Generates the SQL that writes a resource as NDJSON and as Parquet on FHIR.

Each resource query produces a single STRUCT column that mirrors the FHIR JSON
representation of the resource. The DuckDB type of each field determines the
FHIR type that is written:

- VARCHAR: any string type (string, code, uri, id, ...).
- BOOLEAN: boolean.
- INTEGER: integer, positiveInt or unsignedInt.
- DATE: date.
- TIMESTAMP: dateTime or instant. MIMIC-IV times have no time zone, so they are
  written as the recorded wall-clock time with an offset of +00:00.
- STRUCT("__decimal" VARCHAR): decimal, as produced by the fhir_decimal macro.
- STRUCT: a complex or backbone element.
- LIST: a repeating element.

Any other type is an error, so that a query cannot silently produce a value in
a form that FHIR does not allow.

Author: John Grimes
"""

from duckdb.sqltypes import DuckDBPyType

DECIMAL_FIELD = "__decimal"
LAYOUT_COLUMN = "__pof_v1"

_DATE_FORMAT = "%Y-%m-%d"
_DATETIME_FORMAT = "%Y-%m-%dT%H:%M:%S"
_OFFSET = "+00:00"
_PASS_THROUGH = {"varchar", "boolean", "integer"}


def _quote(name: str) -> str:
    """Quotes an identifier."""
    return '"' + name.replace('"', '""') + '"'


def _literal(text: str) -> str:
    """Quotes a string literal."""
    return "'" + text.replace("'", "''") + "'"


def _is_decimal(dtype: DuckDBPyType) -> bool:
    """Returns whether a type is the struct that represents a FHIR decimal."""
    return dtype.id == "struct" and [name for name, _ in dtype.children] == [DECIMAL_FIELD]


def _element_type(dtype: DuckDBPyType) -> DuckDBPyType:
    """Returns the type of the items of a list type."""
    return dtype.children[0][1]


def _datetime_text(expr: str) -> str:
    """Returns an expression for the FHIR text of a TIMESTAMP expression."""
    fraction = (
        f"CASE WHEN microsecond({expr}) % 1000000 = 0 THEN '' "
        f"ELSE '.' || rtrim(strftime({expr}, '%f'), '0') END"
    )
    return f"strftime({expr}, '{_DATETIME_FORMAT}') || {fraction} || '{_OFFSET}'"


def _unsupported(dtype: DuckDBPyType, path: str) -> TypeError:
    return TypeError(
        f"{path} has the type {dtype}, which has no FHIR representation. Use VARCHAR, BOOLEAN, "
        "INTEGER, DATE, TIMESTAMP, fhir_decimal(), a STRUCT or a LIST."
    )


def json_expression(expr: str, dtype: DuckDBPyType, path: str = "fhir", depth: int = 0) -> str:
    """Returns an expression for the JSON text of a value.

    Null values are left out, as FHIR JSON requires: a null field of a struct is
    omitted, and a null value yields a null expression. A null item of a list is
    written as a JSON null, which FHIR uses to keep repeating primitives aligned
    with their extensions.

    Args:
        expr: The SQL expression for the value.
        dtype: The DuckDB type of the expression.
        path: The path of the value within the resource, used in error messages.
        depth: The nesting depth of lambda expressions, used to name parameters.

    Returns:
        A SQL expression of type VARCHAR.

    Raises:
        TypeError: If the type has no FHIR representation.
    """
    kind = dtype.id
    if _is_decimal(dtype):
        return f"{expr}.{_quote(DECIMAL_FIELD)}"
    if kind == "struct":
        fields = ", ".join(
            f"{_literal(_json_string(name) + ':')} || "
            + json_expression(f"{expr}.{_quote(name)}", child, f"{path}.{name}", depth)
            for name, child in dtype.children
        )
        return (
            f"CASE WHEN {expr} IS NULL THEN NULL ELSE '{{' || concat_ws(',', {fields}) || '}}' END"
        )
    if kind == "list":
        item = f"x{depth}"
        inner = json_expression(item, _element_type(dtype), f"{path}[]", depth + 1)
        return (
            f"'[' || array_to_string(list_transform({expr}, "
            f"lambda {item}: coalesce({inner}, 'null')), ',') || ']'"
        )
    if kind == "varchar":
        return f"CAST(to_json({expr}) AS VARCHAR)"
    if kind in ("boolean", "integer"):
        return f"CAST({expr} AS VARCHAR)"
    if kind == "date":
        return f"strftime({expr}, '\"{_DATE_FORMAT}\"')"
    if kind == "timestamp":
        return f"'\"' || {_datetime_text(expr)} || '\"'"
    raise _unsupported(dtype, path)


def _json_string(text: str) -> str:
    """Returns a JSON string literal for a field name."""
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def _parquet_value(expr: str, dtype: DuckDBPyType, path: str, depth: int) -> str:
    """Returns an expression for the Parquet on FHIR form of a value."""
    kind = dtype.id
    if _is_decimal(dtype):
        return f"{expr}.{_quote(DECIMAL_FIELD)}"
    if kind == "struct":
        fields = []
        for name, child in dtype.children:
            child_expr = f"{expr}.{_quote(name)}"
            child_path = f"{path}.{name}"
            fields.append(
                f"{_quote(name)} := {_parquet_value(child_expr, child, child_path, depth)}"
            )
            annotations = _parquet_annotations(child_expr, child, depth)
            if annotations:
                fields.append(f"{_quote('_' + name)} := {annotations}")
        return f"CASE WHEN {expr} IS NULL THEN NULL ELSE struct_pack({', '.join(fields)}) END"
    if kind == "list":
        item = f"x{depth}"
        inner = _parquet_value(item, _element_type(dtype), f"{path}[]", depth + 1)
        return f"list_transform({expr}, lambda {item}: {inner})"
    if kind in _PASS_THROUGH:
        return expr
    if kind == "date":
        return f"strftime({expr}, '{_DATE_FORMAT}')"
    if kind == "timestamp":
        return _datetime_text(expr)
    raise _unsupported(dtype, path)


def _parquet_annotations(expr: str, dtype: DuckDBPyType, depth: int) -> str | None:
    """Returns an expression for the annotations of a primitive value, if it has any.

    The result is the group that Parquet on FHIR stores beside a primitive
    element, under the same name prefixed with an underscore. Decimals have a
    "numeric" annotation, and dates and times have "start" and "end" annotations.
    """
    kind = dtype.id
    if _is_decimal(dtype):
        text = f"{expr}.{_quote(DECIMAL_FIELD)}"
        return (
            f"CASE WHEN {expr} IS NULL THEN NULL "
            f"ELSE {{'__numeric': TRY_CAST({text} AS DECIMAL(38, 8))}} END"
        )
    if kind == "date":
        start = f"CAST(CAST({expr} AS TIMESTAMP) AS TIMESTAMPTZ)"
        end = f"{start} + INTERVAL 1 DAY - INTERVAL 1 MICROSECOND"
    elif kind == "timestamp":
        start = f"CAST({expr} AS TIMESTAMPTZ)"
        # A time is precise to the second unless it has a fraction, in which case
        # it is treated as precise to the microsecond.
        end = (
            f"{start} + CASE WHEN microsecond({expr}) % 1000000 = 0 "
            "THEN INTERVAL 999999 MICROSECOND ELSE INTERVAL 0 MICROSECOND END"
        )
    elif kind == "list":
        item = f"x{depth}"
        inner = _parquet_annotations(item, _element_type(dtype), depth + 1)
        return f"list_transform({expr}, lambda {item}: {inner})" if inner else None
    else:
        return None
    return f"CASE WHEN {expr} IS NULL THEN NULL ELSE {{'__start': {start}, '__end': {end}}} END"


def parquet_columns(dtype: DuckDBPyType, column: str = "fhir") -> list[str]:
    """Returns the select list that writes a resource as a Parquet on FHIR table.

    The session time zone must be UTC, as the "start" and "end" annotations are
    cast from the wall-clock times.

    Args:
        dtype: The type of the resource struct.
        column: The name of the column that holds the resource struct.

    Returns:
        A list of SQL select expressions, each with an alias.

    Raises:
        TypeError: If the resource is not a struct with resourceType and id
            fields, or a field has a type with no FHIR representation.
    """
    names = [name for name, _ in dtype.children] if dtype.id == "struct" else []
    if "resourceType" not in names or "id" not in names:
        raise TypeError("A resource must be a STRUCT with resourceType and id fields.")
    source = _quote(column)
    columns = [f"{source}.resourceType AS resourceType", f"NULL::BOOLEAN AS {LAYOUT_COLUMN}"]

    def optional(expr: str) -> str:
        # DuckDB marks a column as required in the Parquet schema when it can
        # prove that it is never null. Parquet on FHIR requires every field
        # other than resourceType to be optional, so each column is made
        # conditional on the resource id.
        return f"CASE WHEN {source}.id IS NOT NULL THEN {expr} END"

    for name, child in dtype.children:
        if name == "resourceType":
            continue
        expr = f"{source}.{_quote(name)}"
        value = _parquet_value(expr, child, f"{column}.{name}", 0)
        columns.append(f"{optional(value)} AS {_quote(name)}")
        annotations = _parquet_annotations(expr, child, 0)
        if annotations:
            columns.append(f"{optional(annotations)} AS {_quote('_' + name)}")
    return columns
