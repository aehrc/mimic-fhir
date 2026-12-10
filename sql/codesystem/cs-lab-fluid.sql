-- Lab fluid CodeSystem
-- Codes will need to be mapped to something like the Specimen type example-v2 - http://terminology.hl7.org/ValueSet/v2-0487

CREATE OR REPLACE TABLE fhir_trm.cs_lab_fluid(code) AS
SELECT DISTINCT fluid
FROM mimiciv_hosp.d_labitems;
