-- Microbiology Interpretation Codesystem

CREATE OR REPLACE TABLE fhir_trm.cs_microbiology_interpretation(code) AS
SELECT DISTINCT interpretation 
FROM mimiciv_hosp.microbiologyevents m 
WHERE interpretation IS NOT NULL;
