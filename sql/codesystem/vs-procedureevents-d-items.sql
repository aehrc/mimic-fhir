-- Generate unique item codes for only the procedureevents
-- This is pulled from the d-items CodeSystem

CREATE OR REPLACE TABLE fhir_trm.vs_procedureevents_d_items(system, code, display) AS
SELECT DISTINCT 
    'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-d-items' AS system
    , itemid AS code
    , label AS display
FROM mimiciv_icu.d_items 
WHERE linksto = 'procedureevents';
