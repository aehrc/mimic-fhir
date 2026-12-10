-- The 10-digit form with hyphens of each National Drug Code, by the 11-digit
-- form without hyphens that MIMIC-IV records. HL7 requires the hyphenated form
-- with the system http://hl7.org/fhir/sid/ndc (https://terminology.hl7.org/NDC.html),
-- and the position of the hyphens cannot be worked out from the 11 digits, so
-- it is looked up. The file is built by scripts/build_ndc_map.py. A code that is
-- not in it has no known hyphenated form.
--
-- Author: John Grimes
CREATE OR REPLACE TABLE fhir_etl.map_ndc AS
SELECT ndc11, ndc10
FROM read_csv(
    getvariable('data_dir') || '/ndc.csv',
    header = true, columns = {'ndc11': 'VARCHAR', 'ndc10': 'VARCHAR', 'source': 'VARCHAR'}
);
