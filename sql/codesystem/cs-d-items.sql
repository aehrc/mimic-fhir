-- Generate codesystem for icu item codes
-- Will be referenced by procedureevents, datetimeevents, and outputevents
-- chartevents too large, an individual codesystem created for it

CREATE OR REPLACE TABLE fhir_trm.cs_d_items(code, display) AS
SELECT 
    DISTINCT itemid AS code
    , label AS display
FROM mimiciv_icu.d_items di 
WHERE linksto IN ('procedureevents', 'datetimeevents', 'outputevents');
