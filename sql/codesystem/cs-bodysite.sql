-- Bodysite Codesystem
-- Need to map out to SNOMED codes - http://hl7.org/fhir/R4/valueset-body-site.html

CREATE OR REPLACE TABLE fhir_trm.cs_bodysite(code) AS
-- Need to trim and remove white spaces for codes to pass fhir validation
SELECT DISTINCT TRIM(REGEXP_REPLACE(location, '\s+', ' ', 'g'))
FROM mimiciv_icu.procedureevents p 
WHERE location IS NOT NULL;
