-- Specimen Type Valueset
-- Combine the specimen type codesystems from microbiology and labs

CREATE OR REPLACE TABLE fhir_trm.vs_specimen_type(system, code) AS
VALUES
    ('http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-lab-fluid', '*')
    , ('http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-spec-type-desc', '*');
