-- Admission type CodeSystem
-- Codes will need to be mapped to match US Core Encounter Type -http://hl7.org/fhir/ValueSet/encounter-type

CREATE OR REPLACE TABLE fhir_trm.cs_admission_type(code) AS
SELECT DISTINCT admission_type 
FROM mimiciv_hosp.admissions 
WHERE admission_type != '';
