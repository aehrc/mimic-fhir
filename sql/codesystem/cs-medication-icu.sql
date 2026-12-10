-- Medication ICU CodeSystem
-- Medication used in the ICU, will need to be concept mapped to a standard meds codesystem later

CREATE OR REPLACE TABLE fhir_trm.cs_medication_icu(code, display) AS
SELECT 
    itemid AS code
    , LABEL AS display
FROM mimiciv_icu.d_items 
WHERE linksto='inputevents';
