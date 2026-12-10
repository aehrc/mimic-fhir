CREATE OR REPLACE TABLE fhir_etl.map_encounter_class AS
SELECT * FROM (VALUES
    ('EU OBSERVATION', 'OBSENC', 'observation encounter'),
    ('URGENT', 'AMB', 'ambulatory'), -- ambulatory captures outpatient
    ('ELECTIVE', 'AMB', 'ambulatory'), -- ambulatory captures outpatient
    ('AMBULATORY OBSERVATION', 'AMB', 'ambulatory'),
    ('SURGICAL SAME DAY ADMISSION', 'SS', 'short stay'),
    ('DIRECT OBSERVATION', 'OBSENC', 'observation encounter'),
    ('DIRECT EMER.', 'EMER', 'emergency'),
    ('OBSERVATION ADMIT', 'OBSENC', 'observation encounter'),
    ('EW EMER.', 'EMER', 'emergency')
) AS t(mimic_class, fhir_class_code, fhir_class_display);
