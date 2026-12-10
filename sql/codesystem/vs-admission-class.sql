-- Encounter Admission Class Valueset
-- Combine admission class codes across hosp, ICU, and ED

CREATE OR REPLACE TABLE fhir_trm.vs_admission_class(system, code) AS
VALUES
    ('http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-admission-class', '*') -- used for HSOP
    , ('http://terminology.hl7.org/CodeSystem/v3-ActCode', 'EMER') -- used for ED
    , ('http://terminology.hl7.org/CodeSystem/v3-ActCode', 'ACUTE') -- used for ICU;
