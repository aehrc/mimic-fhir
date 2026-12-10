CREATE OR REPLACE TABLE fhir_etl.map_medreq_status AS
SELECT * FROM (VALUES
    ('Discontinued via patient discharge', 'completed'),
    ('Inactive (Due to a change order)', 'stopped'),
    ('TPN Order (Acknowledged, Not Pumped)', 'draft'),
    ('U', 'unknown'),
    ('Expired', 'stopped'),
    ('Active', 'active'),
    ('Discontinued', 'completed'),
    ('H', 'unknown'),
    ('Inactive',  'stopped') -- just FOR poe order_status
) AS t(mimic_status, fhir_status);
