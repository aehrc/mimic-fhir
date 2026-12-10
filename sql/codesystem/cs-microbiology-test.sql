-- Microbiology Test Codesystem

CREATE OR REPLACE TABLE fhir_trm.cs_microbiology_test(code, display) AS
SELECT DISTINCT 
    test_itemid AS code
    , test_name AS display 
FROM mimiciv_hosp.microbiologyevents m 
WHERE test_itemid IS NOT NULL;
