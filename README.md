# mimic-fhir

This repository converts the [MIMIC-IV](https://physionet.org/content/mimiciv/2.2/) and [MIMIC-IV-ED](https://physionet.org/content/mimic-iv-ed/2.2/) databases to [FHIR](https://hl7.org/fhir/R4/) R4. The conversion runs in [DuckDB](https://duckdb.org), directly from the `csv.gz` files that PhysioNet distributes. No database server is needed.

The resources conform to the profiles in the [MIMIC implementation guide](https://github.com/kind-lab/mimic-profiles), and are written in two formats:

- NDJSON, with one gzipped file for each profile.
- [Parquet on FHIR](https://github.com/aehrc/parquet-on-fhir), with one table for each profile.

## Accessing the data

This repository is for those who want to regenerate the data or change the mapping. If you only need the data, it is published on PhysioNet:

- [MIMIC-IV FHIR Demo](https://physionet.org/content/mimic-iv-fhir-demo) - 100 patients, openly available.
- [MIMIC-IV FHIR](https://physionet.org/content/mimic-iv-fhir) - the full dataset, which requires a credentialed PhysioNet account.

## Building

You need [uv](https://docs.astral.sh/uv/), and a copy of MIMIC-IV 2.2 and MIMIC-IV-ED 2.2 as downloaded from PhysioNet. The open demo datasets work in the same way, and `scripts/download_demo.sh` downloads them into `tests/data`.

```sh
git clone --recurse-submodules https://github.com/kind-lab/mimic-fhir.git
cd mimic-fhir
uv run mimic-fhir build \
    --mimic-iv /data/mimic-iv-2.2 \
    --mimic-iv-ed /data/mimic-iv-ed-2.2 \
    --output /data/mimic-iv-fhir
```

`--mimic-iv` is the directory that contains `hosp` and `icu`, and `--mimic-iv-ed` is the directory that contains `ed`. The build loads the source files into a working database in the output directory, runs the query for each profile and writes the results:

```
/data/mimic-iv-fhir/
    ndjson/
        MimicPatient.ndjson.gz
        MimicEncounter.ndjson.gz
        ...
    parquet/
        MimicPatient.parquet
        MimicEncounter.parquet
        ...
```

Progress is reported as each profile is written. The working database is deleted at the end unless you pass `--keep-work`.

Other options:

- `--format ndjson` or `--format parquet` writes one format only.
- `--only MimicPatient` builds one profile. It can be repeated.
- `--threads` and `--memory-limit` (e.g. `24GB`) limit the resources that DuckDB uses. When the data does not fit in memory, DuckDB uses temporary files in the output directory.

The demo dataset builds in under a minute on a laptop.

## Output

### NDJSON

Each line of a file is one resource. Dates and times in MIMIC-IV have no time zone, so a `dateTime` is written as the recorded wall-clock time with an offset of `+00:00`. Decimals are written with the precision that they have in the source files.

### Parquet on FHIR

Each table complies with version 1 of the [Parquet on FHIR](https://github.com/aehrc/parquet-on-fhir) specification, and contains only the elements that the profile populates. The tables hold the same resources as the NDJSON files, and converting a row back to FHIR JSON gives the same resource.

Parquet on FHIR stores decimals, dates and times as strings. Two kinds of annotation are included so that they can be queried without parsing:

- `__numeric` on each decimal, a `DECIMAL(38, 8)`. For example, `valueQuantity.value` is `"7.40"` and `valueQuantity._value.__numeric` is `7.4`.
- `__start` and `__end` on each `date`, `dateTime` and `instant`, the first and last instants that the value covers, as UTC timestamps. For example, `birthDate` is `"2083-01-01"`, `_birthDate.__start` is `2083-01-01 00:00:00` and `_birthDate.__end` is `2083-01-01 23:59:59.999999`.

For example, to find the mean heart rate in DuckDB:

```sql
SELECT avg(valueQuantity._value.__numeric)
FROM 'parquet/MimicObservationChartevents.parquet'
WHERE code.coding[1].code = '220045';
```

## How the mapping is written

The mapping is the SQL in `sql/`:

- `mimic_tables.sql` loads the source files into tables.
- `fhir_etl/` holds the lookup tables that map MIMIC values to FHIR codes.
- `codesystem/` creates the terminology tables, from which the CodeSystem and ValueSet resources of the implementation guide are generated.
- `fhir_*.sql` and `medication/` hold one query for each profile.

Each profile query creates a table with a single column, a `STRUCT` that mirrors the JSON form of the resource. The DuckDB type of each field determines the FHIR type that is written:

| FHIR type | DuckDB type |
|---|---|
| string, code, uri, id and other string types | `VARCHAR` |
| boolean | `BOOLEAN` |
| integer, positiveInt, unsignedInt | `INTEGER` |
| date | `DATE` |
| dateTime, instant | `TIMESTAMP` |
| decimal | `fhir_decimal(x)`, where `x` is text or a number |
| complex and backbone elements | `STRUCT` |
| repeating elements | `LIST` |

A null field is left out of the resource. Any other type stops the build, so a query cannot write a value in a form that FHIR does not allow. Both output formats are generated from the same `STRUCT` (see `mimic_fhir/render.py`).

For example, this is part of the query for `MimicLocation`:

```sql
SELECT
    {
        'resourceType': 'Location'
        , 'id': uuid_CAREUNIT
        , 'name': tfr_CAREUNIT
        , 'status': 'active'
        , 'managingOrganization': {'reference': 'Organization/' || bidmc_UUID}
    } AS fhir
FROM
    fhir_location;
```

Resource ids are version 5 UUIDs derived from the MIMIC-IV keys, so they are the same in every build.

### Lookup files

Two files in `data/` are used by the queries, and the scripts that generate them are in `scripts/`:

- `ndc.csv` gives the 10-digit form with hyphens of each National Drug Code, which HL7 [requires](https://terminology.hl7.org/NDC.html) with the system `http://hl7.org/fhir/sid/ndc`. MIMIC-IV records the 11-digit form without hyphens, from which the position of the hyphens cannot always be worked out. `build_ndc_map.py` looks the codes up using [RxNav](https://lhncbc.nlm.nih.gov/RxNav/). A code with no known hyphenated form is written with the `mimic-medication-ndc` code system instead.
- `icd10_versions.csv` gives the earliest annual release of ICD-10-CM or ICD-10-PCS in which each code is a valid (billable) code, which is written as the version of the coding. A code that is only a heading in every release has no version. MIMIC-IV does not record which release a code came from. `build_icd10_versions.py` builds it from the release files published by NCHS and CMS.

Neither script needs to be run to build the data.

This product uses publicly available data from the U.S. National Library of Medicine (NLM), National Institutes of Health, Department of Health and Human Services; NLM is not responsible for the product and does not endorse or recommend this or any other product.

## Comparing with a previous release

`mimic-fhir compare` compares two directories of NDJSON files. It matches resources on their id and reports, for each element path, the number of resources in which the values differ. A number that has the same value but is written differently (`7.40` and `7.4`) is reported separately from one that has changed, as is a list with the same items in a different order:

```sh
uv run mimic-fhir compare \
    --reference /data/mimic-iv-fhir-2.1/fhir \
    --candidate /data/mimic-iv-fhir/ndjson \
    --wall-clock --report report.json
```

`--wall-clock` ignores the offset of each `dateTime`, which is useful because releases up to 2.1 were written with the offsets of the `America/New_York` time zone. `--examples` adds an example of each difference to the report.

The differences between the output of this repository for the demo dataset and the published MIMIC-IV FHIR Demo 2.1.0 are listed, with the reason for each, in `tests/expected_differences`.

## Generating the terminology

The CodeSystem and ValueSet resources in the implementation guide are generated from the full dataset:

```sh
uv run mimic-fhir terminology \
    --mimic-iv /data/mimic-iv-2.2 \
    --mimic-iv-ed /data/mimic-iv-ed-2.2 \
    --output mimic-profiles/input/resources
```

[mimic-profiles](https://github.com/kind-lab/mimic-profiles) is a submodule of this repository. If you cloned without `--recurse-submodules`, run `git submodule update --init` first.

## Validating

Resources can be validated against the implementation guide with the [FHIR validator](https://confluence.hl7.org/display/FHIR/Using+the+FHIR+Validator), using the package that the IG build writes to `mimic-profiles/output/package.tgz`:

```sh
gunzip -c /data/mimic-iv-fhir/ndjson/MimicPatient.ndjson.gz | head -100 | split -l 1 - patient-
java -jar validator_cli.jar patient-* -version 4.0.1 -ig mimic-profiles/output/package.tgz
```

## Development

```sh
scripts/download_demo.sh
uv run pytest
uv run ruff check .
uv run ruff format .
```

The tests build the demo dataset and check that every line of the NDJSON is valid, that the Parquet tables comply with Parquet on FHIR and convert back to the same resources, and that the output differs from the published demo only in the ways listed in `tests/expected_differences`. When a change to the mapping changes the output, the comparison shows what changed, and the expected differences are updated with the reason.
