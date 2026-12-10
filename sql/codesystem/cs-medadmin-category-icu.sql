-- Medadmin Category ICU Codesystem
-- May need to map out to medadmin category - http://hl7.org/fhir/valueset-medication-admin-category.html

CREATE OR REPLACE TABLE fhir_trm.cs_medadmin_category_icu(code) AS
SELECT DISTINCT ordercategoryname 
FROM mimiciv_icu.inputevents;
