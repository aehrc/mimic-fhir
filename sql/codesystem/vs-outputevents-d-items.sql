-- Generate unique itemid and labels for outputevents. 
-- Use values for CodeSystem outputevents-d-items

CREATE OR REPLACE TABLE fhir_trm.vs_outputevents_d_items(system, code, display) AS
SELECT DISTINCT 
    'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-d-items' AS system
    , itemid AS code
    , label AS display
FROM mimiciv_icu.d_items 
WHERE linksto = 'outputevents';
