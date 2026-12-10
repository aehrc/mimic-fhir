-- Medication NDC CodeSystem
-- National Drug Codes are written with the system http://hl7.org/fhir/sid/ndc, in
-- the 10-digit form with hyphens, when that form is known (fhir_etl.map_ndc). This
-- code system holds the remaining codes, in the 11-digit form that MIMIC records.

CREATE OR REPLACE TABLE fhir_trm.cs_medication_ndc(code) AS
WITH mimic_ndc AS (
    SELECT ndc FROM mimiciv_hosp.prescriptions
    UNION
    SELECT ndc FROM mimiciv_ed.medrecon
)
SELECT ndc AS code
FROM mimic_ndc
WHERE
    ndc IS NOT NULL
    AND ndc != ''
    AND ndc != '0'
    AND ndc NOT IN (SELECT ndc11 FROM fhir_etl.map_ndc);
