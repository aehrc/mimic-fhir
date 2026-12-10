"""Command line interface.

Author: John Grimes
"""

import argparse
import json
import sys
from pathlib import Path

from mimic_fhir.build import FORMATS, RESOURCES, build, connect
from mimic_fhir.compare import compare, format_markdown
from mimic_fhir.terminology import terminology


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="mimic-fhir", description="Converts MIMIC-IV and MIMIC-IV-ED to FHIR using DuckDB."
    )
    commands = parser.add_subparsers(dest="command", required=True)

    build_parser = commands.add_parser(
        "build", help="Write the FHIR resources as NDJSON and Parquet on FHIR."
    )
    build_parser.add_argument(
        "--mimic-iv",
        type=Path,
        required=True,
        help="The MIMIC-IV directory, which contains hosp and icu.",
    )
    build_parser.add_argument(
        "--mimic-iv-ed",
        type=Path,
        required=True,
        help="The MIMIC-IV-ED directory, which contains ed.",
    )
    build_parser.add_argument("--output", type=Path, required=True, help="The output directory.")
    build_parser.add_argument(
        "--format",
        dest="formats",
        action="append",
        choices=FORMATS,
        help="A format to write. Can be repeated. Both formats are written by default.",
    )
    build_parser.add_argument(
        "--only",
        action="append",
        choices=[resource.profile for resource in RESOURCES],
        metavar="PROFILE",
        help="A profile to write (e.g. MimicPatient). Can be repeated. All are written by default.",
    )
    build_parser.add_argument("--threads", type=int, help="The number of threads to use.")
    build_parser.add_argument("--memory-limit", help='The DuckDB memory limit, e.g. "24GB".')
    build_parser.add_argument(
        "--keep-work",
        action="store_true",
        help="Keep the working database in the work directory within the output directory.",
    )

    terminology_parser = commands.add_parser(
        "terminology",
        help="Write the CodeSystem and ValueSet resources of the implementation guide.",
        description="The resources are generated from the terminology tables, which are "
        "created from the source data.",
    )
    terminology_parser.add_argument(
        "--mimic-iv",
        type=Path,
        required=True,
        help="The MIMIC-IV directory, which contains hosp and icu.",
    )
    terminology_parser.add_argument(
        "--mimic-iv-ed",
        type=Path,
        required=True,
        help="The MIMIC-IV-ED directory, which contains ed.",
    )
    terminology_parser.add_argument(
        "--output", type=Path, required=True, help="The output directory."
    )
    terminology_parser.add_argument(
        "--date",
        help="The date of the resources, as an ISO 8601 date and time with an offset from UTC "
        '(e.g. "2024-06-28T13:46:38+10:00"). The current time by default.',
    )
    terminology_parser.add_argument("--threads", type=int, help="The number of threads to use.")
    terminology_parser.add_argument("--memory-limit", help='The DuckDB memory limit, e.g. "24GB".')

    compare_parser = commands.add_parser(
        "compare",
        help="Compare two directories of NDJSON files, resource by resource.",
        description="Resources are matched on their id, and the number of resources that differ "
        "is reported for each element path. Files are paired by profile name.",
    )
    compare_parser.add_argument(
        "--reference", type=Path, required=True, help="The directory that is taken to be correct."
    )
    compare_parser.add_argument(
        "--candidate", type=Path, required=True, help="The directory that is being checked."
    )
    compare_parser.add_argument(
        "--report", type=Path, help="A file to write the report to, as JSON."
    )
    compare_parser.add_argument(
        "--only",
        action="append",
        metavar="PROFILE",
        help="A profile to compare. Can be repeated. All are compared by default.",
    )
    compare_parser.add_argument(
        "--wall-clock",
        action="store_true",
        help="Compare dateTimes by their wall-clock time, ignoring the offset from UTC.",
    )
    compare_parser.add_argument(
        "--examples",
        action="store_true",
        help="Include an example of each difference. Examples contain resource content.",
    )
    compare_parser.add_argument("--threads", type=int, help="The number of threads to use.")
    compare_parser.add_argument("--memory-limit", help='The DuckDB memory limit, e.g. "24GB".')
    compare_parser.add_argument(
        "--work-dir", type=Path, help="A directory for the working database. Memory by default."
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    """Runs the command line interface.

    Args:
        argv: The arguments, or None to use the arguments of the process.

    Returns:
        The exit status.
    """
    args = _parser().parse_args(argv)
    if args.command == "build":
        build(
            mimic_iv=args.mimic_iv,
            mimic_iv_ed=args.mimic_iv_ed,
            output=args.output,
            formats=args.formats or FORMATS,
            only=args.only,
            threads=args.threads,
            memory_limit=args.memory_limit,
            keep_work=args.keep_work,
            log=lambda message: print(message, flush=True),
        )
    if args.command == "terminology":
        terminology(
            mimic_iv=args.mimic_iv,
            mimic_iv_ed=args.mimic_iv_ed,
            output=args.output,
            date=args.date,
            threads=args.threads,
            memory_limit=args.memory_limit,
            log=lambda message: print(message, flush=True),
        )
    if args.command == "compare":
        if args.work_dir:
            args.work_dir.mkdir(parents=True, exist_ok=True)
            (args.work_dir / "compare.duckdb").unlink(missing_ok=True)
        database = args.work_dir / "compare.duckdb" if args.work_dir else None
        con = connect(database, args.threads, args.memory_limit)
        try:
            reports = compare(
                con,
                args.reference,
                args.candidate,
                only=args.only,
                wall_clock=args.wall_clock,
                examples=args.examples,
                log=lambda message: print(message, file=sys.stderr, flush=True),
            )
        finally:
            con.close()
            if database:
                database.unlink(missing_ok=True)
        if args.report:
            args.report.write_text(json.dumps(reports, indent=2) + "\n")
        print(format_markdown(reports))
    return 0


if __name__ == "__main__":
    sys.exit(main())
