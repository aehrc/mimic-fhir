-- Medication name CodeSystem
-- Medication names from the pharmacy and prescriptions table, used when no other identifier is available

CREATE OR REPLACE TABLE fhir_trm.cs_medication_name(code) AS
WITH medication_name AS (
    -- every Medication created from prescriptions has a coding for its name
    SELECT DISTINCT TRIM(REGEXP_REPLACE(drug, '\s+', ' ', 'g')) AS code 
    FROM mimiciv_hosp.prescriptions
    
    UNION    
    
    SELECT DISTINCT TRIM(REGEXP_REPLACE(medication, '\s+', ' ', 'g')) AS  code 
    FROM mimiciv_hosp.pharmacy
    
    UNION 
    
    SELECT 
        DISTINCT TRIM(REGEXP_REPLACE(medication, '\s+', ' ', 'g')) AS code
    FROM 
        mimiciv_hosp.emar_detail emd 
        LEFT JOIN mimiciv_hosp.emar em
            ON emd.emar_id = em.emar_id
)
SELECT code
FROM medication_name
WHERE 
    code IS NOT NULL 
    AND code != '';
