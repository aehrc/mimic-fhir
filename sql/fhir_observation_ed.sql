-- Purpose: Generate a FHIR Observation resource for each row in triage
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

-- Extra observations coming from vitalsigns (rhythm and pain)
CREATE OR REPLACE TABLE mimic_fhir.observation_ed AS
WITH observation_ed AS (
    SELECT 
        vs.subject_id
        , vs.stay_id
        , vs.charttime
        , x."key"
        , CASE x."key"
            WHEN 'rhythm' THEN vs.rhythm
            WHEN 'pain' THEN vs.pain
        END AS value
    FROM mimiciv_ed.vitalsign vs, (VALUES ('rhythm'), ('pain')) AS x("key")
), fhir_observation_ed AS (
    SELECT
        ed.KEY AS ed_KEY
        , ed.value AS ed_VALUE
        , ed.charttime AS ed_CHARTTIME
        
        -- reference uuids
        , uuid_v5(ns_observation_ed.uuid, ed.stay_id || '-' || ed.charttime || '-' || ed.key) as uuid_OBSERVATION_ED
        , uuid_v5(ns_patient.uuid, CAST(ed.subject_id AS VARCHAR)) AS uuid_SUBJECT_ID
        , uuid_v5(ns_encounter_ed.uuid, CAST(ed.stay_id AS VARCHAR)) AS uuid_STAY_ID
        , uuid_v5(ns_procedure.uuid, ed.stay_id || '-' || ed.charttime) AS uuid_PROCEDURE
    FROM
        observation_ed ed
        INNER JOIN mimiciv_hosp.patients pat
            ON ed.subject_id = pat.subject_id
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter_ed
            ON ns_encounter_ed.name = 'EncounterED'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_observation_ed
            ON ns_observation_ed.name = 'ObservationED'
        LEFT JOIN fhir_etl.uuid_namespace ns_procedure
            ON ns_procedure.name = 'ProcedureED'
)
SELECT
    {
        'resourceType': 'Observation'
        , 'id': uuid_OBSERVATION_ED
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-observation-ed'
            ]
        }
        , 'status': 'final'
        , 'category': [{
            'coding': [{
                'system': 'http://terminology.hl7.org/CodeSystem/observation-category'  
                , 'code': 'exam'
                , 'display': 'Exam'
            }]
        }]
        -- Item code for observation-ed
        , 'code': {
            'coding': [
                CASE 
                    WHEN ed_KEY = 'rhythm' THEN
                        {
                            'system': 'http://loinc.org'
                            , 'code': '8884-9'
                            , 'display': 'Heart rate rhythm'
                        }
                    WHEN ed_KEY = 'pain' THEN
                        {
                            'system': 'http://loinc.org'
                            , 'code': '98137-3'
                            , 'display': 'Pain assessment report'
                        }
                END
            ]
        }
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'encounter': {'reference': 'Encounter/' || uuid_STAY_ID}
        , 'effectiveDateTime': ed_CHARTTIME
        , 'dataAbsentReason':
            CASE WHEN ed_VALUE IS NULL THEN
                {
                    'coding': [{
                        'system': 'http://terminology.hl7.org/CodeSystem/data-absent-reason'  
                        , 'code': 'unknown'
                        , 'display': 'Unknown'
                    }]
                }
            ELSE NULL END
        , 'valueString':
            CASE 
                WHEN ed_VALUE IS NULL THEN NULL
                ELSE ed_VALUE 
            END
        , 'partOf': [{'reference': 'Procedure/' || uuid_PROCEDURE}]
    } AS fhir
FROM 
    fhir_observation_ed;

-- observations coming out of triage
INSERT INTO mimic_fhir.observation_ed
WITH observation_ed AS (
    SELECT 
        tr.subject_id
        , tr.stay_id
        , x."key"
        , CASE x."key"
            WHEN 'pain' THEN tr.pain
            WHEN 'acuity' THEN tr.acuity
            WHEN 'chiefcomplaint' THEN tr.chiefcomplaint
        END AS value
    FROM mimiciv_ed.triage tr, (VALUES ('pain'), ('acuity'), ('chiefcomplaint')) AS x("key")
), fhir_observation_ed AS (
    SELECT
        ed.KEY AS ed_KEY
        , ed.value AS ed_VALUE
        , stay.intime AS stay_INTIME
        
        -- reference uuids
        , uuid_v5(ns_observation_ed.uuid, ed.stay_id || '-' || stay.intime || '-' || ed.KEY || '-triage') as uuid_OBSERVATION_ED
        , uuid_v5(ns_patient.uuid, CAST(ed.subject_id AS VARCHAR)) AS uuid_SUBJECT_ID
        , uuid_v5(ns_encounter_ed.uuid, CAST(ed.stay_id AS VARCHAR)) AS uuid_STAY_ID
        , uuid_v5(ns_procedure.uuid, CAST(ed.stay_id AS VARCHAR)) AS uuid_PROCEDURE
    FROM
        observation_ed ed
        INNER JOIN mimiciv_hosp.patients pat
            ON ed.subject_id = pat.subject_id
        LEFT JOIN mimiciv_ed.edstays stay
            ON ed.stay_id =  stay.stay_id
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter_ed
            ON ns_encounter_ed.name = 'EncounterED'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_observation_ed
            ON ns_observation_ed.name = 'ObservationED'
        LEFT JOIN fhir_etl.uuid_namespace ns_procedure
            ON ns_procedure.name = 'ProcedureED'
)
SELECT
    {
        'resourceType': 'Observation'
        , 'id': uuid_OBSERVATION_ED
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-observation-ed'
            ]
        }
        , 'status': 'final'
        , 'category': [{
            'coding': [{
                'system': 'http://terminology.hl7.org/CodeSystem/observation-category'  
                , 'code': 'survey'
                , 'display': 'Survey'
            }]
        }]
        -- Item code for observation-ed
        , 'code': {
            'coding': [
                CASE 
                    WHEN ed_KEY = 'acuity' THEN
                        {
                            'system': 'http://loinc.org'
                            , 'code': '56839-4'
                            , 'display': 'Acuity assessment Narrative'
                        }
                    WHEN ed_KEY = 'chiefcomplaint' THEN
                        {
                            'system': 'http://loinc.org'
                            , 'code': '8661-1'
                            , 'display': 'Chief complaint - Reported'
                        }
                    WHEN ed_KEY = 'pain' THEN
                        {
                            'system': 'http://loinc.org'
                            , 'code': '98137-3'
                            , 'display': 'Pain assessment report'
                        }
                END
            ]
        }
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'encounter': {'reference': 'Encounter/' || uuid_STAY_ID}
        , 'effectiveDateTime': stay_INTIME
        , 'dataAbsentReason':
            CASE WHEN ed_VALUE IS NULL THEN
                {
                    'coding': [{
                        'system': 'http://terminology.hl7.org/CodeSystem/data-absent-reason'  
                        , 'code': 'unknown'
                        , 'display': 'Unknown'
                    }]
                }
            ELSE NULL END
        , 'valueString':
            CASE 
                WHEN ed_VALUE IS NULL THEN NULL
                ELSE ed_VALUE 
            END
        , 'partOf': [{'reference': 'Procedure/' || uuid_PROCEDURE}]
    } AS fhir
FROM 
    fhir_observation_ed;
