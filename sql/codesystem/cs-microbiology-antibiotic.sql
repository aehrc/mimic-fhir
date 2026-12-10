-- Microbiology Antibiotic Codesystem

CREATE OR REPLACE TABLE fhir_trm.cs_microbiology_antibiotic(code, display) AS
SELECT DISTINCT 
    ab_itemid AS code
    , ab_name AS display
FROM mimiciv_hosp.microbiologyevents m 
WHERE ab_itemid IS NOT NULL;
