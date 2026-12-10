CREATE OR REPLACE TABLE fhir_etl.map_micro_interpretation AS
SELECT * FROM (VALUES
    ('I', 'IND', 'Indeterminate'),
    ('P', 'IE', 'Insufficient evidence'), -- ONLY 4 VALUES IN ALL OF microbiologevents
    ('R', 'R', 'Resistant'),
    ('S', 'S', 'Susceptible')
) AS t(mimic_interpretation, fhir_interpretation_code, fhir_interpretation_display);
