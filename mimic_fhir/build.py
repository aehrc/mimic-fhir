"""Builds the FHIR resources from the MIMIC-IV source files.

Author: John Grimes
"""

import shutil
import time
from collections.abc import Callable, Iterable
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path

import duckdb

from mimic_fhir.render import json_expression, parquet_columns

SQL_DIR = Path(__file__).parent.parent / "sql"
DATA_DIR = Path(__file__).parent.parent / "data"

FORMATS = ("ndjson", "parquet")

# The smallest number of rows that is worth writing as a separate part of an NDJSON file.
_MIN_ROWS_PER_PART = 100_000


@dataclass(frozen=True)
class Resource:
    """A table of resources that conform to one profile.

    Attributes:
        script: The SQL file that creates the table, relative to the sql directory.
        table: The name of the table within the mimic_fhir schema, which has a
            single STRUCT column named fhir.
        profile: The name of the profile, which is used to name the output files.
    """

    script: str
    table: str
    profile: str


# Scripts that create the macros and lookup tables that the resource queries use.
SETUP_SCRIPTS = (
    "macros.sql",
    "fhir_etl/uuid_namespace.sql",
    "fhir_etl/map_encounter_class.sql",
    "fhir_etl/map_encounter_priority.sql",
    "fhir_etl/map_ethnicity.sql",
    "fhir_etl/map_gender.sql",
    "fhir_etl/map_lab_interpretation.sql",
    "fhir_etl/map_marital_status.sql",
    "fhir_etl/map_med_duration_unit.sql",
    "fhir_etl/map_medreq_status.sql",
    "fhir_etl/map_micro_interpretation.sql",
    "fhir_etl/map_race_omb.sql",
    "fhir_etl/map_status_procedure_icu.sql",
    "fhir_etl/map_ndc.sql",
    "fhir_etl/map_icd10_version.sql",
)

# Scripts that create the terminology tables, from which the CodeSystem and ValueSet
# resources are generated. Some resource queries take displays from them.
TERMINOLOGY_SCRIPTS = (
    "codesystem/cs-admission-class.sql",
    "codesystem/cs-admission-type.sql",
    "codesystem/cs-admit-source.sql",
    "codesystem/cs-discharge-disposition.sql",
    "codesystem/cs-services.sql",
    "codesystem/cs-lab-flags.sql",
    "codesystem/cs-d-labitems.sql",
    "codesystem/cs-lab-fluid.sql",
    "codesystem/cs-lab-priority.sql",
    "codesystem/cs-medication-icu.sql",
    "codesystem/cs-medication-formulary-drug-cd.sql",
    "codesystem/cs-medication-name.sql",
    "codesystem/cs-medication-ndc.sql",
    "codesystem/cs-medication-poe-iv.sql",
    "codesystem/cs-medication-frequency.sql",
    "codesystem/cs-medication-gsn.sql",
    "codesystem/cs-medication-etc.sql",
    "codesystem/cs-medadmin-category-icu.sql",
    "codesystem/cs-medication-method.sql",
    "codesystem/cs-medication-method-icu.sql",
    "codesystem/cs-medication-route.sql",
    "codesystem/cs-medication-site.sql",
    "codesystem/cs-bodysite.sql",
    "codesystem/cs-identifier-type.sql",
    "codesystem/cs-microbiology-antibiotic.sql",
    "codesystem/cs-microbiology-interpretation.sql",
    "codesystem/cs-microbiology-organism.sql",
    "codesystem/cs-microbiology-test.sql",
    "codesystem/cs-spec-type-desc.sql",
    "codesystem/cs-procedure-category.sql",
    "codesystem/cs-d-items.sql",
    "codesystem/cs-chartevents-d-items.sql",
    "codesystem/cs-observation-category.sql",
    "codesystem/cs-units.sql",
    "codesystem/vs-datetimeevents-d-items.sql",
    "codesystem/vs-outputevents-d-items.sql",
    "codesystem/vs-procedureevents-d-items.sql",
    "codesystem/vs-admission-class.sql",
    "codesystem/vs-admission-type.sql",
    "codesystem/vs-medication.sql",
    "codesystem/vs-specimen-type.sql",
    "codesystem/cs-descriptions.sql",
    "codesystem/vs-descriptions.sql",
)

RESOURCES = (
    Resource("fhir_organization.sql", "organization", "MimicOrganization"),
    Resource("fhir_location.sql", "location", "MimicLocation"),
    Resource("fhir_patient.sql", "patient", "MimicPatient"),
    Resource("fhir_encounter.sql", "encounter", "MimicEncounter"),
    Resource("fhir_encounter_ed.sql", "encounter_ed", "MimicEncounterED"),
    Resource("fhir_encounter_icu.sql", "encounter_icu", "MimicEncounterICU"),
    Resource("fhir_condition.sql", "condition", "MimicCondition"),
    Resource("fhir_condition_ed.sql", "condition_ed", "MimicConditionED"),
    Resource("fhir_procedure.sql", "procedure", "MimicProcedure"),
    Resource("fhir_procedure_ed.sql", "procedure_ed", "MimicProcedureED"),
    Resource("fhir_procedure_icu.sql", "procedure_icu", "MimicProcedureICU"),
    Resource("fhir_specimen.sql", "specimen", "MimicSpecimen"),
    Resource("fhir_specimen_lab.sql", "specimen_lab", "MimicSpecimenLab"),
    Resource("medication/medication_prescriptions.sql", "medication", "MimicMedication"),
    Resource("medication/medication_mix.sql", "medication_mix", "MimicMedicationMix"),
    Resource("fhir_medication_request.sql", "medication_request", "MimicMedicationRequest"),
    Resource("fhir_medication_dispense.sql", "medication_dispense", "MimicMedicationDispense"),
    Resource(
        "fhir_medication_dispense_ed.sql", "medication_dispense_ed", "MimicMedicationDispenseED"
    ),
    Resource(
        "fhir_medication_administration.sql",
        "medication_administration",
        "MimicMedicationAdministration",
    ),
    Resource(
        "fhir_medication_administration_icu.sql",
        "medication_administration_icu",
        "MimicMedicationAdministrationICU",
    ),
    Resource(
        "fhir_medication_statement_ed.sql", "medication_statement_ed", "MimicMedicationStatementED"
    ),
    Resource(
        "fhir_observation_labevents.sql", "observation_labevents", "MimicObservationLabevents"
    ),
    Resource(
        "fhir_observation_micro_test.sql", "observation_micro_test", "MimicObservationMicroTest"
    ),
    Resource("fhir_observation_micro_org.sql", "observation_micro_org", "MimicObservationMicroOrg"),
    Resource(
        "fhir_observation_micro_susc.sql", "observation_micro_susc", "MimicObservationMicroSusc"
    ),
    Resource(
        "fhir_observation_chartevents.sql", "observation_chartevents", "MimicObservationChartevents"
    ),
    Resource(
        "fhir_observation_datetimeevents.sql",
        "observation_datetimeevents",
        "MimicObservationDatetimeevents",
    ),
    Resource(
        "fhir_observation_outputevents.sql",
        "observation_outputevents",
        "MimicObservationOutputevents",
    ),
    Resource("fhir_observation_ed.sql", "observation_ed", "MimicObservationED"),
    Resource(
        "fhir_observation_vitalsigns.sql", "observation_vital_signs", "MimicObservationVitalSignsED"
    ),
)


def connect(
    database: Path | None = None, threads: int | None = None, memory_limit: str | None = None
) -> duckdb.DuckDBPyConnection:
    """Opens a DuckDB connection with the settings that the build relies on.

    Args:
        database: The database file, or None for an in-memory database.
        threads: The number of threads to use, or None for all cores.
        memory_limit: The DuckDB memory limit (e.g. "24GB"), or None for the default.

    Returns:
        The connection.
    """
    con = duckdb.connect(str(database) if database else ":memory:")
    # The "start" and "end" annotations are cast from wall-clock times, which
    # are taken to be UTC.
    con.execute("SET TimeZone = 'UTC'")
    # Resources are independent of each other, so their order does not need to
    # be kept. This lets DuckDB write in parallel and use less memory.
    con.execute("SET preserve_insertion_order = false")
    if threads:
        con.execute(f"SET threads = {int(threads)}")
    if memory_limit:
        con.execute("SET memory_limit = ?", [memory_limit])
    if database:
        con.execute("SET temp_directory = ?", [str(database.parent / "tmp")])
    return con


def run_script(con: duckdb.DuckDBPyConnection, script: str) -> None:
    """Runs a SQL file from the sql directory.

    Args:
        con: The connection.
        script: The path of the file, relative to the sql directory.
    """
    # Scripts that read the lookup files refer to the data directory by this variable.
    con.execute("SET VARIABLE data_dir = ?", [str(DATA_DIR)])
    con.execute((SQL_DIR / script).read_text())


def load_source_tables(
    con: duckdb.DuckDBPyConnection, mimic_iv: Path, mimic_iv_ed: Path, log: Callable[[str], None]
) -> None:
    """Loads the MIMIC-IV and MIMIC-IV-ED csv.gz files into tables.

    A gzip file can only be read by one thread, so the tables are loaded
    concurrently.

    Args:
        con: The connection.
        mimic_iv: The MIMIC-IV directory, which contains hosp and icu.
        mimic_iv_ed: The MIMIC-IV-ED directory, which contains ed.
        log: A function that reports progress.

    Raises:
        FileNotFoundError: If either directory lacks its module directories.
    """
    for directory, modules in ((mimic_iv, ("hosp", "icu")), (mimic_iv_ed, ("ed",))):
        for module in modules:
            if not (directory / module).is_dir():
                raise FileNotFoundError(f"{directory} has no {module} directory")
    con.execute("SET VARIABLE mimic_iv_dir = ?", [str(mimic_iv)])
    con.execute("SET VARIABLE mimic_iv_ed_dir = ?", [str(mimic_iv_ed)])
    statements = duckdb.extract_statements((SQL_DIR / "mimic_tables.sql").read_text())
    schemas = [s for s in statements if "CREATE SCHEMA" in s.query]
    tables = [s for s in statements if s not in schemas]
    for statement in schemas:
        con.execute(statement)

    def load(statement: duckdb.Statement) -> None:
        cursor = con.cursor()
        cursor.execute("SET VARIABLE mimic_iv_dir = ?", [str(mimic_iv)])
        cursor.execute("SET VARIABLE mimic_iv_ed_dir = ?", [str(mimic_iv_ed)])
        cursor.execute(statement)

    started = time.monotonic()
    with ThreadPoolExecutor(max_workers=len(tables)) as pool:
        list(pool.map(load, tables))
    log(f"Loaded {len(tables)} source tables in {time.monotonic() - started:.1f}s")


def prepare(
    con: duckdb.DuckDBPyConnection, mimic_iv: Path, mimic_iv_ed: Path, log: Callable[[str], None]
) -> None:
    """Loads the source tables and creates the lookup and terminology tables.

    Args:
        con: The connection.
        mimic_iv: The MIMIC-IV directory, which contains hosp and icu.
        mimic_iv_ed: The MIMIC-IV-ED directory, which contains ed.
        log: A function that reports progress.

    Raises:
        FileNotFoundError: If either directory lacks its module directories.
    """
    load_source_tables(con, mimic_iv, mimic_iv_ed, log)
    started = time.monotonic()
    for script in SETUP_SCRIPTS + TERMINOLOGY_SCRIPTS:
        run_script(con, script)
    log(f"Created the lookup and terminology tables in {time.monotonic() - started:.1f}s")


def write_ndjson(con: duckdb.DuckDBPyConnection, table: str, path: Path) -> None:
    """Writes a table of resources as a gzipped NDJSON file.

    DuckDB compresses an output file on one thread, so the rows are divided
    into ranges that are written concurrently, each to its own file, and the
    files are then joined. A gzip file can contain several members, so the
    result is a valid gzip file. Each range is written as a stream, which keeps
    the memory that is used small. (The PER_THREAD_OUTPUT option of COPY also
    writes in parallel, but it uses far more memory than the size of the data.)

    Args:
        con: The connection.
        table: The qualified name of the table, which has a STRUCT column named fhir.
        path: The file to write.
    """
    dtype = con.sql(f"SELECT fhir FROM {table}").types[0]
    rows = con.execute(f"SELECT coalesce(max(rowid) + 1, 0) FROM {table}").fetchone()[0]
    threads = con.execute("SELECT current_setting('threads')").fetchone()[0]
    count = max(1, min(threads, -(-rows // _MIN_ROWS_PER_PART)))
    size = -(-rows // count)
    parts = path.with_name(path.name + ".parts")
    shutil.rmtree(parts, ignore_errors=True)
    parts.mkdir()

    def write_part(index: int) -> Path:
        part = parts / f"{index:04d}.gz"
        # Each row is one line of JSON text, written as it is. The CSV writer
        # is used with quoting and escaping turned off.
        con.cursor().execute(
            f"COPY (SELECT {json_expression('fhir', dtype)} FROM {table} "
            f"WHERE rowid >= {index * size} AND rowid < {(index + 1) * size}) TO '{part}' "
            "(FORMAT csv, HEADER false, QUOTE '', ESCAPE '', DELIMITER '\x1f', COMPRESSION gzip)"
        )
        return part

    with ThreadPoolExecutor(max_workers=count) as pool:
        written = list(pool.map(write_part, range(count)))
    with path.open("wb") as output:
        for part in written:
            with part.open("rb") as source:
                shutil.copyfileobj(source, output)
    shutil.rmtree(parts)


def write_parquet(con: duckdb.DuckDBPyConnection, table: str, path: Path) -> None:
    """Writes a table of resources as a Parquet on FHIR file.

    Args:
        con: The connection.
        table: The qualified name of the table, which has a STRUCT column named fhir.
        path: The file to write.

    Raises:
        RuntimeError: If the file that was written has a field, other than
            resourceType, that is not optional.
    """
    dtype = con.sql(f"SELECT fhir FROM {table}").types[0]
    columns = ", ".join(parquet_columns(dtype))
    con.execute(
        f"COPY (SELECT {columns} FROM {table}) TO '{path}' (FORMAT parquet, COMPRESSION zstd)"
    )
    required = con.execute(
        "SELECT name FROM parquet_schema(?) WHERE repetition_type = 'REQUIRED' "
        "AND name != 'resourceType' AND type IS NOT NULL",
        [str(path)],
    ).fetchall()
    # Groups have no type. A group is only allowed to be required at the root.
    required_groups = con.execute(
        "SELECT name FROM (SELECT *, row_number() OVER () AS position FROM parquet_schema(?)) "
        "WHERE repetition_type = 'REQUIRED' AND type IS NULL AND position > 1",
        [str(path)],
    ).fetchall()
    if required or required_groups:
        names = sorted({name for (name,) in required + required_groups})
        raise RuntimeError(f"{path} has required fields, which Parquet on FHIR forbids: {names}")


def build(
    mimic_iv: Path,
    mimic_iv_ed: Path,
    output: Path,
    formats: Iterable[str] = FORMATS,
    only: Iterable[str] | None = None,
    threads: int | None = None,
    memory_limit: str | None = None,
    keep_work: bool = False,
    log: Callable[[str], None] = print,
) -> dict[str, int]:
    """Converts MIMIC-IV and MIMIC-IV-ED to FHIR.

    NDJSON files are written to the ndjson directory within the output
    directory, and Parquet on FHIR files to the parquet directory. Each profile
    has one file in each.

    Args:
        mimic_iv: The MIMIC-IV directory, which contains hosp and icu.
        mimic_iv_ed: The MIMIC-IV-ED directory, which contains ed.
        output: The directory to write to.
        formats: The formats to write: "ndjson", "parquet" or both.
        only: The names of the profiles to build, or None for all of them.
        threads: The number of threads to use, or None for all cores.
        memory_limit: The DuckDB memory limit (e.g. "24GB"), or None for the default.
        keep_work: Whether to keep the working database, which holds the source
            tables and the resources, in the work directory within the output
            directory.
        log: A function that reports progress.

    Returns:
        The number of resources that were written for each profile.

    Raises:
        ValueError: If a format or profile name is not recognised.
        FileNotFoundError: If a source directory lacks its module directories.
    """
    formats = tuple(formats)
    unknown = set(formats) - set(FORMATS)
    if unknown or not formats:
        raise ValueError(f"The formats must be one or more of {FORMATS}, not {sorted(unknown)}")
    only = set(only) if only else None
    if only and only - {r.profile for r in RESOURCES}:
        raise ValueError(f"Unknown profiles: {sorted(only - {r.profile for r in RESOURCES})}")

    work = output / "work"
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    for name in formats:
        (output / name).mkdir(exist_ok=True)

    counts: dict[str, int] = {}
    con = connect(work / "mimic.duckdb", threads, memory_limit)
    try:
        prepare(con, mimic_iv, mimic_iv_ed, log)
        for resource in RESOURCES:
            if only and resource.profile not in only:
                continue
            started = time.monotonic()
            run_script(con, resource.script)
            table = f"mimic_fhir.{resource.table}"
            counts[resource.profile] = con.execute(f"SELECT count(*) FROM {table}").fetchone()[0]
            if "ndjson" in formats:
                write_ndjson(con, table, output / "ndjson" / f"{resource.profile}.ndjson.gz")
            if "parquet" in formats:
                write_parquet(con, table, output / "parquet" / f"{resource.profile}.parquet")
            log(
                f"{resource.profile}: {counts[resource.profile]:,} resources "
                f"in {time.monotonic() - started:.1f}s"
            )
    finally:
        con.close()
        if not keep_work:
            shutil.rmtree(work, ignore_errors=True)
    log(f"Wrote {sum(counts.values()):,} resources to {output}")
    return counts
