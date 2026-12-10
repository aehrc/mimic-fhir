-- Medication GSN CodeSystem (for MIMIC-ED)
-- Generic Sequence Number Codes will need to be mapped in future to a standard medication system (ie using rxnorm)
-- GSN codes pulled in from mimiciv_ed.medrecon mimiciv_ed.pyxis

CREATE OR REPLACE TABLE fhir_trm.cs_medication_gsn(code) AS
WITH mimic_gsn AS (
    SELECT DISTINCT gsn FROM mimiciv_ed.medrecon
    UNION
    SELECT DISTINCT gsn FROM mimiciv_ed.pyxis
)
SELECT gsn AS code
FROM mimic_gsn
WHERE 
    gsn IS NOT NULL 
    AND gsn != '0';
