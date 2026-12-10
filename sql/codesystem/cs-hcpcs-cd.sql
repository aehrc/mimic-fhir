-- HCPCS CodeSystem
-- Codes will need to be mapped to Snomed-CT: http://snomed.info/sct, 
-- based on the US Core Encounter Type valueset: http://hl7.org/fhir/us/core/ValueSet-us-core-encounter-type.html

CREATE OR REPLACE TABLE fhir_trm.cs_hcpcs_cd(code, display) AS
SELECT DISTINCT  
    hcpcs_cd AS code
    , short_description AS display
FROM mimiciv_hosp.hcpcsevents  
WHERE hcpcs_cd IS NOT NULL;
