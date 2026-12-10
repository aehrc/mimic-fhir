-- Medication formulary drug codes CodeSystem
-- Codes will need to be mapped in future to a standard medication system (ie using rxnorm)

CREATE OR REPLACE TABLE fhir_trm.cs_medication_formulary_drug_cd(code) AS
WITH formulary_drug_cd AS (
    SELECT DISTINCT formulary_drug_cd AS code FROM mimiciv_hosp.prescriptions p     
    UNION    
    SELECT DISTINCT product_code AS  code FROM mimiciv_hosp.emar_detail ed 
)
SELECT code
FROM formulary_drug_cd
WHERE 
    code IS NOT NULL 
    AND code != '';
