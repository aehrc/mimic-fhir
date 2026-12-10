-- Lab flags CodeSystem
-- Needs to be mapped to Observation Interpretation system - https://build.fhir.org/valueset-observation-interpretation.html

CREATE OR REPLACE TABLE fhir_trm.cs_lab_flags(code) AS
SELECT DISTINCT flag AS code
FROM mimiciv_hosp.labevents  
WHERE flag IS NOT NULL;
