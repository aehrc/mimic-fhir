-- Medication Method ICU CodeSystem
-- Could map to SNOMED codes - http://hl7.org/fhir/valueset-administration-method-codes.html

CREATE OR REPLACE TABLE fhir_trm.cs_medication_method_icu(code) AS
SELECT DISTINCT TRIM(ordercategorydescription)
FROM mimiciv_icu.inputevents;
