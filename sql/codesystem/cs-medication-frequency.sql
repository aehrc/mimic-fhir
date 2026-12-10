-- Medication Frequency CodeSystem
-- Map the frequency values to http://hl7.org/fhir/ValueSet/timing-abbreviation

CREATE OR REPLACE TABLE fhir_trm.cs_medication_frequency(code) AS
SELECT DISTINCT TRIM(REGEXP_REPLACE(frequency, '\s+', ' ', 'g')) AS code 
FROM mimiciv_hosp.pharmacy p 
WHERE frequency IS NOT NULL;
