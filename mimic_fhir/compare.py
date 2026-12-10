"""Compares two sets of FHIR NDJSON files, resource by resource.

Resources are matched on their id. For each profile, the report gives the
number of resources on each side and, for every element path, the number of
matched resources in which the values at that path differ. Paths are reported
rather than individual resources, so that a systematic difference appears once
with a count.

Author: John Grimes
"""

import json
from collections.abc import Callable, Iterable
from pathlib import Path

import duckdb
from duckdb.sqltypes import DuckDBPyType

_SUFFIXES = (".ndjson.gz", ".ndjson")
_KINDS = ("added", "removed", "changed", "reordered", "reformatted")

# DuckDB reads a JSON number as a DOUBLE, which loses the way that it was
# written (7.40 becomes 7.4). So that a change in the text of a number can be
# reported, each number is turned into a string before the line is parsed, with
# this character in front of it to mark it as a number.
_NUMBER_MARK = "\x01"
_NUMBER = r"-?[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?"
# A number that follows the colon of a field, or the start or a comma of a list.
# Text within a string can also match this, in which case the quotes that are put
# around the number end the string early and the line is no longer valid JSON.
_FIELD_PATTERN = rf'((?:"\s*:|[\[,])\s*)({_NUMBER})'
_FIELD_REPLACEMENT = r'\1"\\u0001\2"'
# For a line that the pattern above spoils, this slower pattern is used. It
# matches every string and every number, so that a number within a string is
# never matched on its own. The replacement puts a delimiter on each side of the
# number, which leaves two delimiters after a string. A valid line of JSON cannot
# contain the delimiter, as control characters are escaped.
_DELIMITER = "\x02"
_TOKEN_PATTERN = rf'("(?:[^"\\]|\\.)*")|({_NUMBER})'
_TOKEN_REPLACEMENT = rf"\1{_DELIMITER}\2{_DELIMITER}"
_DELIMITED_PATTERN = f"{_DELIMITER}([^{_DELIMITER}]*){_DELIMITER}"
_DELIMITED_REPLACEMENT = r'"\\u0001\1"'
_MAX_LINE_SIZE = 104857600

Path_ = tuple[str, ...]


def _quote(name: str) -> str:
    return '"' + name.replace('"', '""') + '"'


def _leaf_paths(dtype: DuckDBPyType, prefix: Path_ = ()) -> list[Path_]:
    """Returns the path of each primitive value within a type.

    A path is a sequence of field names, with "[]" for the items of a list.
    """
    if dtype.id == "struct":
        return [
            path for name, child in dtype.children for path in _leaf_paths(child, (*prefix, name))
        ]
    if dtype.id == "list":
        return _leaf_paths(dtype.children[0][1], (*prefix, "[]"))
    return [prefix]


def _format_path(path: Path_) -> str:
    """Formats a path for display, e.g. code.coding[].system."""
    text = ""
    for token in path:
        text += "[]" if token == "[]" else ("." if text else "") + token
    return text


def _structure(dtype: DuckDBPyType) -> object:
    """Returns the structure that from_json uses to read a value, with numbers as text."""
    if dtype.id == "struct":
        return {name: _structure(child) for name, child in dtype.children}
    if dtype.id == "list":
        return [_structure(dtype.children[0][1])]
    if dtype.id in ("boolean", "json"):
        return dtype.id.upper()
    return "VARCHAR"


def _leaf_expression(expr: str, path: Path_, wall_clock: bool, depth: int = 0) -> str:
    """Returns an expression for the values at a path, as text.

    A path that passes through lists yields a list of values.
    """
    if not path:
        text = f"CAST({expr} AS VARCHAR)"
        if wall_clock:
            # A dateTime with an offset is 25 characters long with a "T" in the
            # eleventh position. Its first 19 characters are the wall-clock time.
            is_datetime = f"length({text}) = 25 AND {text}[11] = 'T'"
            text = f"CASE WHEN {is_datetime} THEN {text}[:19] ELSE {text} END"
        return text
    token, rest = path[0], path[1:]
    if token == "[]":
        item = f"x{depth}"
        inner = _leaf_expression(item, rest, wall_clock, depth + 1)
        return f"list_transform({expr}, lambda {item}: {inner})"
    return _leaf_expression(f"{expr}.{_quote(token)}", rest, wall_clock, depth)


def _comparable(expr: str, path: Path_) -> str:
    """Flattens a list of values to one level, and treats a list with no values as absent."""
    lists = path.count("[]")
    if lists == 0:
        return expr
    for _ in range(lists - 1):
        expr = f"flatten({expr})"
    return (
        f"CASE WHEN len(list_filter({expr}, lambda v: v IS NOT NULL)) = 0 THEN NULL ELSE {expr} END"
    )


def _by_value(expr: str, is_list: bool) -> str:
    """Returns an expression in which numbers are written in one way, so that 7.40 equals 7.4."""

    def number(value: str) -> str:
        return (
            f"CASE WHEN {value}[1] = chr(1) "
            f"THEN coalesce(chr(1) || CAST(TRY_CAST({value}[2:] AS DOUBLE) AS VARCHAR), {value}) "
            f"ELSE {value} END"
        )

    return f"list_transform({expr}, lambda v: {number('v')})" if is_list else number(expr)


def _read(con: duckdb.DuckDBPyConnection, table: str, path: Path) -> int:
    """Reads an NDJSON file into a table, inferring its structure from every line.

    Every value is read as text, apart from booleans. Numbers have a mark in
    front of them.

    Returns:
        The number of lines that are not valid JSON, or have no id, which are left
        out of the table.
    """
    inferred = con.sql(
        "SELECT * FROM read_json(?, format = 'newline_delimited', sample_size = -1, "
        "dateformat = 'x', timestampformat = 'x', map_inference_threshold = -1, "
        f"maximum_object_size = {_MAX_LINE_SIZE}, ignore_errors = true)",
        params=[str(path)],
    )
    structure = {
        column: _structure(dtype)
        for column, dtype in zip(inferred.columns, inferred.types, strict=True)
    }
    slow = (
        "regexp_replace(replace(regexp_replace(line, $token, $delimit, 'g'), $empty, ''), "
        "$delimited, $mark, 'g')"
    )
    # Each line is read as a single text column, with no quoting or escaping. A
    # line that is not valid JSON becomes a null.
    con.execute(
        f"CREATE OR REPLACE TEMP TABLE {table} AS "
        "SELECT unnest(from_json(CASE WHEN json_valid(fast) THEN fast "
        "WHEN NOT json_valid(line) THEN NULL "
        f"WHEN json_valid({slow}) THEN {slow} "
        "ELSE error('Could not mark the numbers in a line of ' || $path) END, $structure)) "
        "FROM (SELECT line, regexp_replace(line, $field, $quote, 'g') AS fast "
        "FROM read_csv($path, columns = {'line': 'VARCHAR'}, header = false, delim = '\x1f', "
        f"quote = '', escape = '', max_line_size = {_MAX_LINE_SIZE}))",
        {
            "field": _FIELD_PATTERN,
            "quote": _FIELD_REPLACEMENT,
            "token": _TOKEN_PATTERN,
            "delimit": _TOKEN_REPLACEMENT,
            "empty": _DELIMITER * 2,
            "delimited": _DELIMITED_PATTERN,
            "mark": _DELIMITED_REPLACEMENT,
            "structure": json.dumps(structure),
            "path": str(path),
        },
    )
    invalid = con.execute(f"SELECT count(*) FROM {table} WHERE id IS NULL").fetchone()[0]
    con.execute(f"DELETE FROM {table} WHERE id IS NULL")
    return invalid


def _fields(con: duckdb.DuckDBPyConnection, table: str) -> set[Path_]:
    """Returns the leaf paths of a table."""
    relation = con.sql(f"SELECT * FROM {table}")
    return {
        path
        for column, dtype in zip(relation.columns, relation.types, strict=True)
        for path in _leaf_paths(dtype, (column,))
    }


def compare_files(
    con: duckdb.DuckDBPyConnection,
    reference: Path,
    candidate: Path,
    wall_clock: bool = False,
    examples: bool = False,
) -> dict:
    """Compares two NDJSON files that hold resources of the same profile.

    Args:
        con: The connection.
        reference: The file that is taken to be correct.
        candidate: The file that is being checked.
        wall_clock: Whether to compare dateTimes by their wall-clock time only,
            ignoring the offset from UTC.
        examples: Whether to include an example of each difference. Examples
            contain resource content.

    Returns:
        A report with the resource counts, the number of lines on each side
        that are not valid JSON and so were left out, and, in "paths", the number of
        matched resources that differ at each element path. A value is "added"
        if only the candidate has it, "removed" if only the reference has it,
        "changed" if both have it and it differs, "reordered" if it is a list
        with the same values in a different order, and "reformatted" if it is
        the same number written differently (e.g. 7.40 and 7.4). "differing" is
        the number of resources with a value that was added, removed or changed.
    """
    invalid_lines = {
        "reference": _read(con, "reference", reference),
        "candidate": _read(con, "candidate", candidate),
    }
    sides = {"r": _fields(con, "reference"), "c": _fields(con, "candidate")}
    paths = sorted((sides["r"] | sides["c"]) - {("id",)})

    # For each path, the matched table has the values on each side with numbers
    # compared by value (r and c), the values as written (rw and cw), and
    # whether the values as written differ (w).
    selects = []
    for index, path in enumerate(paths):
        is_list = "[]" in path
        written = {}
        for side in sides:
            if path in sides[side]:
                leaf = _leaf_expression(f"{side}.{_quote(path[0])}", path[1:], wall_clock)
                written[side] = _comparable(leaf, path)
            else:
                written[side] = "NULL"
            selects.append(f"{_by_value(written[side], is_list)} AS {side}{index}")
            if examples:
                selects.append(f"{written[side]} AS {side}w{index}")
        selects.append(f"{written['r']} IS DISTINCT FROM {written['c']} AS w{index}")
    con.execute(
        "CREATE OR REPLACE TEMP TABLE matched AS SELECT r.id AS id"
        + "".join(f", {select}" for select in selects)
        + " FROM reference r JOIN candidate c ON r.id = c.id"
    )

    def conditions(index: int, is_list: bool) -> dict[str, str]:
        r, c = f"r{index}", f"c{index}"
        same_items = f"list_sort({r}) IS NOT DISTINCT FROM list_sort({c})" if is_list else "false"
        return {
            "added": f"{r} IS NULL AND {c} IS NOT NULL",
            "removed": f"{r} IS NOT NULL AND {c} IS NULL",
            "changed": f"{r} IS NOT NULL AND {c} IS NOT NULL AND {r} IS DISTINCT FROM {c} "
            f"AND NOT ({same_items})",
            "reordered": f"{r} IS DISTINCT FROM {c} AND ({same_items})",
            "reformatted": f"{r} IS NOT DISTINCT FROM {c} AND w{index}",
        }

    aggregates = ["count(*)"]
    differs = []
    for index, path in enumerate(paths):
        for kind, condition in conditions(index, "[]" in path).items():
            aggregates.append(f"count(*) FILTER (WHERE {condition})")
            if kind not in ("reordered", "reformatted"):
                differs.append(f"({condition})")
    aggregates.append(f"count(*) FILTER (WHERE {' OR '.join(differs) or 'false'})")
    row = con.execute(f"SELECT {', '.join(aggregates)} FROM matched").fetchone()

    def unmark(value: object) -> object:
        """Removes the number mark from an example."""
        if isinstance(value, list):
            return [unmark(item) for item in value]
        return value.replace(_NUMBER_MARK, "") if isinstance(value, str) else value

    report_paths: dict[str, dict] = {}
    size = len(_KINDS)
    for index, path in enumerate(paths):
        counts = dict(zip(_KINDS, row[1 + index * size : 1 + (index + 1) * size], strict=True))
        if not any(counts.values()):
            continue
        entry: dict = {kind: count for kind, count in counts.items() if count}
        if examples:
            where = " OR ".join(f"({c})" for c in conditions(index, "[]" in path).values())
            example = con.execute(
                f"SELECT id, rw{index}, cw{index} FROM matched WHERE {where} ORDER BY id LIMIT 1"
            ).fetchone()
            entry["example"] = {
                "id": example[0],
                "reference": unmark(example[1]),
                "candidate": unmark(example[2]),
            }
        report_paths[_format_path(path)] = entry

    def scalar(sql: str) -> int:
        return con.execute(sql).fetchone()[0]

    report = {
        "reference": scalar("SELECT count(*) FROM reference"),
        "candidate": scalar("SELECT count(*) FROM candidate"),
        "matched": row[0],
        "only_reference": scalar(
            "SELECT count(*) FROM reference r ANTI JOIN candidate c ON r.id = c.id"
        ),
        "only_candidate": scalar(
            "SELECT count(*) FROM candidate c ANTI JOIN reference r ON r.id = c.id"
        ),
        "duplicate_ids": scalar("SELECT count(*) - count(DISTINCT id) FROM reference")
        + scalar("SELECT count(*) - count(DISTINCT id) FROM candidate"),
        "invalid_lines": invalid_lines,
        "differing": row[-1],
        "paths": report_paths,
    }
    for table in ("reference", "candidate", "matched"):
        con.execute(f"DROP TABLE {table}")
    return report


def _profiles(directory: Path) -> dict[str, Path]:
    """Returns the NDJSON files in a directory, by profile name."""
    files = {}
    for path in sorted(directory.iterdir()):
        for suffix in _SUFFIXES:
            if path.name.endswith(suffix):
                files[path.name.removesuffix(suffix)] = path
    return files


def compare(
    con: duckdb.DuckDBPyConnection,
    reference: Path,
    candidate: Path,
    only: Iterable[str] | None = None,
    wall_clock: bool = False,
    examples: bool = False,
    log: Callable[[str], None] = print,
) -> dict[str, dict]:
    """Compares the NDJSON files in two directories.

    Files are paired by profile name, which is the file name without its
    .ndjson or .ndjson.gz suffix.

    Args:
        con: The connection.
        reference: The directory that is taken to be correct.
        candidate: The directory that is being checked.
        only: The names of the profiles to compare, or None for all of them.
        wall_clock: Whether to ignore the offset of each dateTime.
        examples: Whether to include an example of each difference.
        log: A function that reports progress.

    Returns:
        A report for each profile, as returned by compare_files. A profile that
        is only in one directory has a report with a "missing" entry that names
        the directory that lacks it.
    """
    reference_files, candidate_files = _profiles(reference), _profiles(candidate)
    names = sorted(set(reference_files) | set(candidate_files))
    if only:
        names = [name for name in names if name in set(only)]
    reports: dict[str, dict] = {}
    for name in names:
        if name not in reference_files or name not in candidate_files:
            reports[name] = {"missing": "reference" if name not in reference_files else "candidate"}
            log(f"{name}: not in the {reports[name]['missing']} directory")
            continue
        report = compare_files(
            con, reference_files[name], candidate_files[name], wall_clock, examples
        )
        reports[name] = report
        log(
            f"{name}: {report['matched']:,} matched, {report['differing']:,} differ, "
            f"{report['only_reference']:,} only in reference, "
            f"{report['only_candidate']:,} only in candidate"
        )
    return reports


def format_markdown(reports: dict[str, dict]) -> str:
    """Formats a comparison report as Markdown tables.

    Args:
        reports: The reports returned by compare.

    Returns:
        The Markdown text, with a table of resource counts followed by a table
        of the differing paths.
    """
    lines = [
        "| Profile | Reference | Candidate | Matched | Only in reference | Only in candidate "
        "| Differing | Invalid lines in reference | Invalid lines in candidate |",
        "|---|---:|---:|---:|---:|---:|---:|---:|---:|",
    ]
    for name, report in reports.items():
        if "missing" in report:
            lines.append(f"| {name} | not in the {report['missing']} directory | | | | | | | |")
            continue
        lines.append(
            f"| {name} | {report['reference']:,} | {report['candidate']:,} | "
            f"{report['matched']:,} | {report['only_reference']:,} | "
            f"{report['only_candidate']:,} | {report['differing']:,} | "
            f"{report['invalid_lines']['reference']:,} | {report['invalid_lines']['candidate']:,} |"
        )
    lines += [
        "",
        "| Profile | Path | Added | Removed | Changed | Reordered | Reformatted |",
        "|---|---|---:|---:|---:|---:|---:|",
    ]
    for name, report in reports.items():
        for path, counts in report.get("paths", {}).items():
            cells = " | ".join(f"{counts.get(kind, 0):,}" for kind in _KINDS)
            lines.append(f"| {name} | `{path}` | {cells} |")
    return "\n".join(lines) + "\n"
