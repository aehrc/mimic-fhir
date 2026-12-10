-- The earliest annual release of ICD-10-CM or ICD-10-PCS that contains each
-- code, which is used as the version of the coding. MIMIC-IV does not record
-- which release a code came from. The code is in the form that MIMIC-IV
-- records, without the decimal point, and the version is the fiscal year of
-- the release. The file is built by scripts/build_icd10_versions.py. A code
-- that is not in it is not a valid code in any release, and has no version.
--
-- Author: John Grimes
CREATE OR REPLACE TABLE fhir_etl.map_icd10_version AS
SELECT system, code, version
FROM read_csv(
    getvariable('data_dir') || '/icd10_versions.csv',
    header = true, columns = {'system': 'VARCHAR', 'code': 'VARCHAR', 'version': 'VARCHAR'}
);
