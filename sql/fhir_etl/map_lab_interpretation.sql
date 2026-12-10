CREATE OR REPLACE TABLE fhir_etl.map_lab_interpretation AS
SELECT * FROM (VALUES
    ('A', 'A', 'abnormal')
) AS t(mimic_interpretation, fhir_interpretation_code, fhir_interpretation_display);
