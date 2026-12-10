-- Identifier Type CodeSystem
-- identifier types are used to differentiate sources of identifiers in MIMIC

CREATE OR REPLACE TABLE fhir_trm.cs_identifier_type(code, display) AS
VALUES  
    ('MEDHOSP', 'Medication Admin in the general hospital')
    , ('MEDICU', 'Medication Admin in the ICU')
    , ('PHID', 'Pharmacy identifier')
    , ('POE', 'Provider Order Entry');
