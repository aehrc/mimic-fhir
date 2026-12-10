CREATE OR REPLACE TABLE fhir_etl.map_encounter_priority AS
SELECT * FROM (VALUES
    ('EU OBSERVATION', 'R', 'routine'),
    ('URGENT', 'UR', 'urgent'), -- ambulatory captures outpatient
    ('ELECTIVE', 'EL', 'elective'), -- ambulatory captures outpatient
    ('AMBULATORY OBSERVATION', 'R', 'routine'),
    ('SURGICAL SAME DAY ADMISSION', 'R', 'routine'),
    ('DIRECT OBSERVATION', 'R', 'routine'),
    ('DIRECT EMER.', 'EM', 'emergency'),
    ('OBSERVATION ADMIT', 'R', 'routine'),
    ('EW EMER.', 'EM', 'emergency')
) AS t(mimic_priority, fhir_priority_code, fhir_priority_display);
