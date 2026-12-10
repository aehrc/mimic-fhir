"""Compares two sets of FHIR NDJSON files, resource by resource.

Resources are matched on their id. For each profile, the report gives the
number of resources on each side and, for every element path, the number of
matched resources in which the values at that path differ. Paths are reported
rather than individual resources, so that a systematic difference appears once
with a count.

Author: John Grimes
"""

from collections.abc import Callable, Iterable
from pathlib import Path

import duckdb
from duckdb.sqltypes import DuckDBPyType

_NUMERIC = {
    "tinyint",
    "smallint",
    "integer",
    "bigint",
    "hugeint",
    "utinyint",
    "usmallint",
    "uinteger",
    "ubigint",
    "uhugeint",
    "float",
    "double",
    "decimal",
}
_SUFFIXES = (".ndjson.gz", ".ndjson")
_KINDS = ("added", "removed", "changed", "reordered")

Path_ = tuple[str, ...]


def _quote(name: str) -> str:
    return '"' + name.replace('"', '""') + '"'


def _leaf_paths(dtype: DuckDBPyType, prefix: Path_ = ()) -> dict[Path_, str]:
    """Returns the path of each primitive value within a type, with its type name.

    A path is a sequence of field names, with "[]" for the items of a list.
    """
    if dtype.id == "struct":
        paths: dict[Path_, str] = {}
        for name, child in dtype.children:
            paths.update(_leaf_paths(child, (*prefix, name)))
        return paths
    if dtype.id == "list":
        return _leaf_paths(dtype.children[0][1], (*prefix, "[]"))
    return {prefix: dtype.id}


def _format_path(path: Path_) -> str:
    """Formats a path for display, e.g. code.coding[].system."""
    text = ""
    for token in path:
        text += "[]" if token == "[]" else ("." if text else "") + token
    return text


def _leaf_expression(
    expr: str, path: Path_, as_number: bool, wall_clock: bool, depth: int = 0
) -> str:
    """Returns an expression for the values at a path, in a comparable form.

    Numbers are compared as DOUBLE, so that 7.40 equals 7.4, and everything else
    as VARCHAR. A path that passes through lists yields a list of values.
    """
    if not path:
        if as_number:
            return f"CAST({expr} AS DOUBLE)"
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
        inner = _leaf_expression(item, rest, as_number, wall_clock, depth + 1)
        return f"list_transform({expr}, lambda {item}: {inner})"
    return _leaf_expression(f"{expr}.{_quote(token)}", rest, as_number, wall_clock, depth)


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


def _read(con: duckdb.DuckDBPyConnection, table: str, path: Path) -> int:
    """Reads an NDJSON file into a table, inferring its structure from every line.

    Returns:
        The number of lines that are not valid JSON, or have no id, which are left
        out of the table.
    """
    # Dates and times are kept as text, as they are compared as written.
    con.execute(
        f"CREATE OR REPLACE TEMP TABLE {table} AS SELECT * FROM read_json(?, "
        "format = 'newline_delimited', sample_size = -1, dateformat = 'x', "
        "timestampformat = 'x', map_inference_threshold = -1, maximum_object_size = 104857600, "
        "ignore_errors = true)",
        [str(path)],
    )
    # A line that is not valid JSON is read as a row of nulls.
    invalid = con.execute(f"SELECT count(*) FROM {table} WHERE id IS NULL").fetchone()[0]
    con.execute(f"DELETE FROM {table} WHERE id IS NULL")
    return invalid


def _fields(con: duckdb.DuckDBPyConnection, table: str) -> dict[Path_, tuple[str, str]]:
    """Returns the leaf paths of a table, each with its type and root column."""
    relation = con.sql(f"SELECT * FROM {table}")
    paths: dict[Path_, tuple[str, str]] = {}
    for column, dtype in zip(relation.columns, relation.types, strict=True):
        for path, kind in _leaf_paths(dtype, (column,)).items():
            paths[path] = (kind, column)
    return paths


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
        "changed" if both have it and it differs, and "reordered" if it is a
        list with the same values in a different order.
    """
    invalid_lines = {
        "reference": _read(con, "reference", reference),
        "candidate": _read(con, "candidate", candidate),
    }
    sides = {"r": _fields(con, "reference"), "c": _fields(con, "candidate")}
    paths = sorted((set(sides["r"]) | set(sides["c"])) - {("id",)})

    selects = []
    for index, path in enumerate(paths):
        kinds = [sides[side][path][0] for side in sides if path in sides[side]]
        as_number = all(kind in _NUMERIC for kind in kinds)
        for side in sides:
            if path in sides[side]:
                leaf = _leaf_expression(
                    f"{side}.{_quote(path[0])}", path[1:], as_number, wall_clock
                )
                selects.append(f"{_comparable(leaf, path)} AS {side}{index}")
            else:
                selects.append(f"NULL AS {side}{index}")
    con.execute(
        "CREATE OR REPLACE TEMP TABLE matched AS SELECT CAST(r.id AS VARCHAR) AS id"
        + "".join(f", {select}" for select in selects)
        + " FROM reference r JOIN candidate c ON CAST(r.id AS VARCHAR) = CAST(c.id AS VARCHAR)"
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
        }

    aggregates = ["count(*)"]
    differs = []
    for index, path in enumerate(paths):
        for kind, condition in conditions(index, "[]" in path).items():
            aggregates.append(f"count(*) FILTER (WHERE {condition})")
            if kind != "reordered":
                differs.append(f"({condition})")
    aggregates.append(f"count(*) FILTER (WHERE {' OR '.join(differs) or 'false'})")
    row = con.execute(f"SELECT {', '.join(aggregates)} FROM matched").fetchone()

    report_paths: dict[str, dict] = {}
    for index, path in enumerate(paths):
        counts = dict(zip(_KINDS, row[1 + index * 4 : 5 + index * 4], strict=True))
        if not any(counts.values()):
            continue
        entry: dict = {kind: count for kind, count in counts.items() if count}
        if examples:
            where = " OR ".join(f"({c})" for c in conditions(index, "[]" in path).values())
            example = con.execute(
                f"SELECT id, r{index}, c{index} FROM matched WHERE {where} ORDER BY id LIMIT 1"
            ).fetchone()
            entry["example"] = {
                "id": example[0],
                "reference": example[1],
                "candidate": example[2],
            }
        report_paths[_format_path(path)] = entry

    def scalar(sql: str) -> int:
        return con.execute(sql).fetchone()[0]

    report = {
        "reference": scalar("SELECT count(*) FROM reference"),
        "candidate": scalar("SELECT count(*) FROM candidate"),
        "matched": row[0],
        "only_reference": scalar(
            "SELECT count(*) FROM reference r ANTI JOIN candidate c "
            "ON CAST(r.id AS VARCHAR) = CAST(c.id AS VARCHAR)"
        ),
        "only_candidate": scalar(
            "SELECT count(*) FROM candidate c ANTI JOIN reference r "
            "ON CAST(r.id AS VARCHAR) = CAST(c.id AS VARCHAR)"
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
        "| Profile | Path | Added | Removed | Changed | Reordered |",
        "|---|---|---:|---:|---:|---:|",
    ]
    for name, report in reports.items():
        for path, counts in report.get("paths", {}).items():
            cells = " | ".join(f"{counts.get(kind, 0):,}" for kind in _KINDS)
            lines.append(f"| {name} | `{path}` | {cells} |")
    return "\n".join(lines) + "\n"
