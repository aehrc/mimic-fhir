-- Lab priority CodeSystem
-- No mapping for priority in ObservationLab, so this will be bound to an extension

CREATE OR REPLACE TABLE fhir_trm.cs_lab_priority(code) AS
SELECT DISTINCT priority 
FROM mimiciv_hosp.labevents
WHERE priority IS NOT NULL;
