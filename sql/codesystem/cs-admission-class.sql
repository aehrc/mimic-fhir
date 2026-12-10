-- Admission class CodeSystem
-- Codes will need to be mapped to match US Core Act Encounter Code - http://terminology.hl7.org/ValueSet/v3-ActEncounterCode

CREATE OR REPLACE TABLE fhir_trm.cs_admission_class(code) AS
SELECT DISTINCT admission_type 
FROM mimiciv_hosp.admissions;
