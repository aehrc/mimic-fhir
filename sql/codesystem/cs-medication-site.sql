-- Medication Site Codesystem
-- Need to map out to SNOMED route codes - http://hl7.org/fhir/valueset-route-codes.html

CREATE OR REPLACE TABLE fhir_trm.cs_medication_site(code) AS
SELECT DISTINCT TRIM(REGEXP_REPLACE(site, '\s+', ' ', 'g')) -- need TO remove ALL whitespaces TO pass fhir validation
FROM mimiciv_hosp.emar_detail
WHERE 
    site IS NOT NULL 
    AND TRIM(REGEXP_REPLACE(site, '\s+', ' ', 'g')) != '';
