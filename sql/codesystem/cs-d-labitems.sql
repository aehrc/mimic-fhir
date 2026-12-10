-- D Lab Items CodeSystem
-- Convert lab items to LOINC in concept mapping step

CREATE OR REPLACE TABLE fhir_trm.cs_d_labitems(code, display) AS
SELECT 
    itemid AS code
    , label AS display
FROM mimiciv_hosp.d_labitems;
