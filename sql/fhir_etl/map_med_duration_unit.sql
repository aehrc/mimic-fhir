CREATE OR REPLACE TABLE fhir_etl.map_med_duration_unit AS
SELECT * FROM (VALUES
    ('Doses', NULL),
    ('Hours', 'h'),
    ('Months', 'mo'),
    ('Weeks', 'wk'),
    ('Days', 'd'),
    ('Ongoing', NULL)
) AS t(mimic_unit, fhir_unit);
