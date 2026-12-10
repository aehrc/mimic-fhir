-- Medication Route Codesystem
-- Could map to SNOMED routes - http://hl7.org/fhir/valueset-route-codes.html

CREATE OR REPLACE TABLE fhir_trm.cs_medication_route(code) AS
WITH med_routes AS (
    SELECT DISTINCT TRIM(route) AS route FROM mimiciv_hosp.emar_detail 
    UNION
    SELECT DISTINCT TRIM(route) AS route FROM mimiciv_hosp.pharmacy
)
SELECT route
FROM med_routes
WHERE route IS NOT NULL;
