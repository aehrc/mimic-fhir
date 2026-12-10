-- Observation Category CodeSystem
-- Map values to http://hl7.org/fhir/valueset-observation-category.html

CREATE OR REPLACE TABLE fhir_trm.cs_observation_category(code) AS
SELECT DISTINCT di.category
FROM mimiciv_icu.d_items di;
