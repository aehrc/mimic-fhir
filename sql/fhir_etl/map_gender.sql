CREATE OR REPLACE TABLE fhir_etl.map_gender AS
SELECT * FROM (VALUES
    ('F', 'female'),
    ('M', 'male')
) AS t(mimic_gender, fhir_gender);
