-- Medication NDC CodeSystem
-- National Drug Codes will need to be mapped in future to a standard medication system (ie using rxnorm)

CREATE OR REPLACE TABLE fhir_trm.cs_medication_ndc(code) AS
SELECT DISTINCT ndc AS code
FROM mimiciv_hosp.prescriptions 
WHERE 
    ndc IS NOT NULL
    AND ndc != '';
