-- Services CodeSystem
-- Codes will need to be mapped to service-type valueset: http://hl7.org/fhir/R4/valueset-service-type.html

CREATE OR REPLACE TABLE fhir_trm.cs_services(code) AS
SELECT DISTINCT curr_service
FROM mimiciv_hosp.services;
