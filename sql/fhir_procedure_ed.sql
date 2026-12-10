-- Purpose: Generate a FHIR Procedure resource for each procedures_icd row
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

CREATE OR REPLACE TABLE mimic_fhir.procedure_ed AS
-- triage information
WITH fhir_procedure_triage AS (
    SELECT
        stay.intime AS stay_INTIME
    
        -- reference uuids
        , uuid_v5(ns_procedure.uuid, CAST(proc.stay_id AS VARCHAR)) AS uuid_PROCEDURE_ID
        , uuid_v5(ns_patient.uuid, CAST(proc.subject_id AS VARCHAR)) AS uuid_SUBJECT_ID
        , uuid_v5(ns_encounter.uuid, CAST(proc.stay_id AS VARCHAR)) AS uuid_STAY_ID
    FROM
        mimiciv_ed.triage proc
        INNER JOIN mimiciv_hosp.patients pat
            ON proc.subject_id = pat.subject_id
        LEFT JOIN mimiciv_ed.edstays stay
            ON proc.stay_id = stay.stay_id
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter
            ON ns_encounter.name = 'EncounterED'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_procedure
            ON ns_procedure.name = 'ProcedureED'
)

-- vitalsign information
, fhir_procedure_vitalsign AS (
    SELECT
        proc.charttime AS proc_CHARTTIME
  
        -- reference uuids
        , uuid_v5(ns_procedure.uuid, proc.stay_id || '-' || proc.charttime) AS uuid_PROCEDURE_ID
        , uuid_v5(ns_patient.uuid, CAST(proc.subject_id AS VARCHAR)) AS uuid_SUBJECT_ID
        , uuid_v5(ns_encounter.uuid, CAST(proc.stay_id AS VARCHAR)) AS uuid_STAY_ID
    FROM
        mimiciv_ed.vitalsign proc
        INNER JOIN mimiciv_hosp.patients pat
            ON proc.subject_id = pat.subject_id
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter
            ON ns_encounter.name = 'EncounterED'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_procedure
            ON ns_procedure.name = 'ProcedureED'
)

SELECT 
    {
        'resourceType': 'Procedure'
        , 'id': uuid_PROCEDURE_ID
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-procedure-ed'
            ]
        }  
        , 'status': 'completed' -- All procedures are considered complete        
        , 'code': {
            'coding': [{
                'system': 'http://snomed.info/sct'
                , 'code': '386478007'
                , 'display': 'Triage: emergency center (procedure)'
            }]
        }
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'encounter': {'reference': 'Encounter/' || uuid_STAY_ID} 
        , 'performedDateTime': stay_INTIME
    } AS fhir 
FROM
    fhir_procedure_triage

UNION ALL

SELECT 
    {
        'resourceType': 'Procedure'
        , 'id': uuid_PROCEDURE_ID
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-procedure-ed'
            ]
        } 
        , 'status': 'completed' -- All procedures are considered complete        
        , 'code': {
            'coding': [{
                'system': 'http://snomed.info/sct'
                , 'code': '410188000'
                , 'display': 'Taking patient vital signs assessment (procedure)'
            }]
        }
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'encounter': {'reference': 'Encounter/' || uuid_STAY_ID} 
        , 'performedDateTime': proc_CHARTTIME

    } AS fhir 
FROM
    fhir_procedure_vitalsign;
