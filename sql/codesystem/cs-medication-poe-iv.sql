-- Medication Poe IV CodeSystem
-- IV medication requests, originating in POE

CREATE OR REPLACE TABLE fhir_trm.cs_medication_poe_iv(code) AS
SELECT 
    DISTINCT order_type
FROM mimiciv_hosp.poe
WHERE order_type IN ('TPN', 'IV therapy');
