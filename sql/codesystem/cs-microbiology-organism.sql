-- Microbiology Organism CodeSystem

CREATE OR REPLACE TABLE fhir_trm.cs_microbiology_organism(code, display) AS
SELECT DISTINCT org_itemid, org_name 
FROM mimiciv_hosp.microbiologyevents m 
WHERE org_itemid IS NOT NULL;
