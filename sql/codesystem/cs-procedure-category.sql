-- Procedure Category Codesystem
-- Used primarily in the ICU from MIMIC
-- Need to map out to HL7 procedure-category - http://hl7.org/fhir/R4/valueset-procedure-category.html

CREATE OR REPLACE TABLE fhir_trm.cs_procedure_category(code) AS
SELECT DISTINCT ordercategoryname 
FROM mimiciv_icu.procedureevents p;
