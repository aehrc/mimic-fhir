-- Generate unique item codes for only the datetime events
-- This is pulled from the d-items CodeSystem

CREATE OR REPLACE TABLE fhir_trm.vs_datetimeevents_d_items(system, code, display) AS
SELECT DISTINCT 
    'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-d-items'
    , itemid AS code
    , LABEL AS display
FROM mimiciv_icu.d_items di 
WHERE linksto = 'datetimeevents';
