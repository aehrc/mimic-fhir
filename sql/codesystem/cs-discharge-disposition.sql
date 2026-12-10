-- Discharge disposition CodeSystem
-- Codes will need to be mapped to match DischargeDisposition- http://hl7.org/fhir/R4/valueset-encounter-discharge-disposition.html

CREATE OR REPLACE TABLE fhir_trm.cs_discharge_disposition(code) AS
WITH mimic_discharge_disposition AS (

    -- Hospital admission sources
    SELECT DISTINCT discharge_location AS code FROM mimiciv_hosp.admissions 
    UNION
    
    -- ED admission sources
    SELECT DISTINCT disposition AS code FROM mimiciv_ed.edstays 
)
SELECT code
FROM mimic_discharge_disposition
WHERE 
    code IS NOT NULL;
