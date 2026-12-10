-- The UUID namespace for each kind of resource. Resource ids are version 5
-- UUIDs of a MIMIC-IV key within one of these namespaces, which are themselves
-- derived from the namespace of the name 'MIMIC-IV' within the OID namespace.
CREATE OR REPLACE TABLE fhir_etl.uuid_namespace AS
SELECT name, uuid_v5(uuid_v5(uuid_ns_oid(), 'MIMIC-IV'), name) AS uuid
FROM (VALUES
    ('Condition'),
    ('ConditionED'),
    ('Encounter'),
    ('EncounterED'),
    ('EncounterICU'),
    ('Location'),
    ('Medication'),
    ('MedicationMix'),
    ('MedicationPrescriptions'),
    ('MedicationAdministration'),
    ('MedicationAdministrationICU'),
    ('MedicationDispense'),
    ('MedicationDispenseED'),
    ('MedicationRequest'),
    ('MedicationStatementED'),
    ('ObservationMicroOrg'),
    ('ObservationMicroSusc'),
    ('ObservationMicroTest'),
    ('ObservationChartevents'),
    ('ObservationDatetimeevents'),
    ('ObservationED'),
    ('ObservationLabevents'),
    ('ObservationOutputevents'),
    ('ObservationVitalSigns'),
    ('Organization'),
    ('Patient'),
    ('Procedure'),
    ('ProcedureED'),
    ('ProcedureICU'),
    ('SpecimenLab'),
    ('SpecimenMicro')
) AS t(name);
