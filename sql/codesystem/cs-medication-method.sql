-- Medication method CodeSystem
-- Could map to SNOMED codes - http://hl7.org/fhir/valueset-administration-method-codes.html

CREATE OR REPLACE TABLE fhir_trm.cs_medication_method(code) AS
SELECT DISTINCT TRIM(event_txt) 
FROM mimiciv_hosp.emar  
WHERE event_txt IS NOT NULL;
