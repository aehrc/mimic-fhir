CREATE OR REPLACE TABLE fhir_etl.map_status_procedure_icu AS
SELECT * FROM (VALUES
    ('FinishedRunning', 'completed'),
    ('Paused', 'on-hold'),
    ('Stopped', 'stopped')
) AS t(mimic_status, fhir_status);
