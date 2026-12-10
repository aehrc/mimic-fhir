-- Encounter Type Valueset
-- Combine the mimic hcpcs-cd codesystem and the default code from http://snomed.info/sct#453701000124103

CREATE OR REPLACE TABLE fhir_trm.vs_encounter_type(system, code, display) AS
VALUES
    ('http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-hcpcs-cd', '*', '*')
    , ('http://snomed.info/sct', '308335008', 'Patient encounter procedure');
