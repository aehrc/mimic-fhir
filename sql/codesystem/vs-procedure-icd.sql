-- Procedure ICD Valueset
-- Combine the ICD9 and ICD10 codesystems into one Valueset

CREATE OR REPLACE TABLE fhir_trm.vs_procedure_icd(system, code) AS
VALUES
    ('http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-procedure-icd9', '*')
    , ('http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-procedure-icd10', '*');
