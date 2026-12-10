-- Encounter Admission Type Valueset
-- Combine admission type codes across hosp, ICU, and ED

CREATE OR REPLACE TABLE fhir_trm.vs_admission_type(system, code) AS
VALUES
    ('http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-admission-type', '*') -- used for HSOP
    , ('http://snomed.info/sct', '308335008') -- Patient encounter procedure -- used for ED/ICU;
