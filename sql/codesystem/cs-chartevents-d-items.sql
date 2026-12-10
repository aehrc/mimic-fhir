-- Generate unique item codes for only the chartevents
-- This is pulled from the d-items CodeSystem, map to LOINC codes http://hl7.org/fhir/valueset-observation-codes.html

CREATE OR REPLACE TABLE fhir_trm.cs_chartevents_d_items(code, display) AS
SELECT DISTINCT 
    itemid AS code
    , label AS display
FROM 
    mimiciv_icu.d_items di 
WHERE linksto = 'chartevents';
