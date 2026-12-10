-- Purpose: Generate a FHIR Observation resource for each row in vitalsign
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

--unnest vitalsigns, since each stored as individual fhir resource
CREATE OR REPLACE TABLE mimic_fhir.observation_vital_signs AS
WITH vital_signs AS (
    SELECT 
        vs.subject_id
        , vs.stay_id
        , vs.charttime
        , vs.sbp
        , x."key"
        , CASE x."key"
            WHEN 'dbp' THEN CAST(vs.dbp AS VARCHAR)
            WHEN 'o2sat' THEN vs.o2sat
            WHEN 'resprate' THEN vs.resprate
            WHEN 'heartrate' THEN vs.heartrate
            WHEN 'temperature' THEN vs.temperature
        END AS value
    FROM mimiciv_ed.vitalsign vs, (VALUES ('dbp'), ('o2sat'), ('resprate'), ('heartrate'), ('temperature')) AS x("key") -- rhythm excluded FOR now (stored in MimicObservationED)
), fhir_observation_vs AS (
    SELECT
        vs.charttime AS vs_CHARTTIME
        , vs.KEY AS vs_KEY
        , vs.value AS vs_VALUE
        , vs.sbp AS vs_SBP
  
        -- reference uuids
        , uuid_v5(ns_observation_vs.uuid, vs.stay_id || '-' || vs.charttime || '-' || vs.key) as uuid_VITALSIGN
        , uuid_v5(ns_patient.uuid, CAST(vs.subject_id AS VARCHAR)) AS uuid_SUBJECT_ID
        , uuid_v5(ns_encounter_ed.uuid, CAST(vs.stay_id AS VARCHAR)) AS uuid_STAY_ID
        , uuid_v5(ns_procedure.uuid, vs.stay_id || '-' || vs.charttime) AS uuid_PROCEDURE
    FROM
        vital_signs vs
        INNER JOIN mimiciv_hosp.patients pat
            ON vs.subject_id = pat.subject_id
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter_ed
            ON ns_encounter_ed.name = 'EncounterED'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_observation_vs
            ON ns_observation_vs.name = 'ObservationVitalSigns'
        LEFT JOIN fhir_etl.uuid_namespace ns_procedure
            ON ns_procedure.name = 'ProcedureED'
)
SELECT
    {
        'resourceType': 'Observation'
        , 'id': uuid_VITALSIGN
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-observation-vital-signs'
            ]
        }
        , 'status': 'final'
        , 'category': [{
            'coding': [{
                'system': 'http://terminology.hl7.org/CodeSystem/observation-category'  
                , 'code': 'vital-signs'
                , 'display': 'Vital Signs'
            }]
        }]
        , 'dataAbsentReason':
            CASE WHEN vs_VALUE IS NULL THEN
                {
                    'coding': [{
                        'system': 'http://terminology.hl7.org/CodeSystem/data-absent-reason'  
                        , 'code': 'unknown'
                        , 'display': 'Unknown'
                    }]
                }
            ELSE NULL END
        -- Item code for vitalsigns
        , 'code': {
            'coding': [
                CASE 
                    WHEN vs_KEY = 'temperature' THEN
                        {
                            'system': 'http://loinc.org'
                            , 'code': '8310-5'
                            , 'display': 'Body temperature'
                        }
                    WHEN vs_KEY = 'resprate' THEN
                        {
                            'system': 'http://loinc.org'
                            , 'code': '9279-1'
                            , 'display': 'Respiratory rate'
                        }
                    WHEN vs_KEY = 'heartrate' THEN
                        {
                            'system': 'http://loinc.org'
                            , 'code': '8867-4'
                            , 'display': 'Heart rate'
                        }
                    WHEN vs_KEY = 'o2sat' THEN
                        {
                            'system': 'http://loinc.org'
                            , 'code': '2708-6'
                            , 'display': 'Oxygen saturation in Arterial blood'
                        }
                    WHEN vs_KEY = 'dbp' THEN
                        {
                            'system': 'http://loinc.org'
                            , 'code': '85354-9'
                            , 'display': 'Blood pressure panel with all children optional'
                        }
                END
            ]
        }
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'encounter': {'reference': 'Encounter/' || uuid_STAY_ID}
        , 'partOf': [{'reference': 'Procedure/' || uuid_PROCEDURE}]
        , 'effectiveDateTime': vs_CHARTTIME
        , 'valueQuantity':
            CASE 
                WHEN vs_VALUE IS NULL THEN
                    NULL
                WHEN vs_KEY = 'temperature' THEN
                    {
                        'value': fhir_decimal(vs_VALUE)
                        , 'unit': 'F'
                        , 'system': 'http://unitsofmeasure.org'
                        , 'code': '[degF]'
                    }
                WHEN vs_KEY = 'resprate' THEN
                    {
                        'value': fhir_decimal(vs_VALUE)
                        , 'unit': 'breaths/minute'
                        , 'system': 'http://unitsofmeasure.org'
                        , 'code': '/min'
                    }
                WHEN vs_KEY = 'heartrate' THEN
                    {
                        'value': fhir_decimal(vs_VALUE)
                        , 'unit': 'beats/minute'
                        , 'system': 'http://unitsofmeasure.org'
                        , 'code': '/min'
                    }
                WHEN vs_KEY = 'o2sat' THEN
                    {
                        'value': fhir_decimal(vs_VALUE)
                        , 'unit': '%'
                        , 'system': 'http://unitsofmeasure.org'
                        , 'code': '%'
                    }
                ELSE NULL -- blood pressure stored in components
            END
        , 'component': CASE
            WHEN vs_KEY = 'dbp' THEN
                [
                    {
                        'code': {
                            'coding': [{
                                'system': 'http://loinc.org'
                                , 'code': '8480-6'
                                , 'display': 'Systolic blood pressure'
                            }]
                        }
                        , 'valueQuantity':
                            CASE WHEN vs_SBP IS NOT NULL THEN
                                {
                                    'value': fhir_decimal(vs_SBP)
                                    , 'unit': 'mm[Hg]'
                                    , 'system': 'http://unitsofmeasure.org'
                                    , 'code': 'mm[Hg]'
                                }
                            END
                        , 'dataAbsentReason':
                            CASE WHEN vs_SBP IS NULL THEN
                                {
                                    'coding': [{
                                        'system': 'http://terminology.hl7.org/CodeSystem/data-absent-reason'
                                        , 'code': 'unknown'
                                        , 'display': 'Unknown'
                                    }]
                                }
                            END
                    }
                    , {
                        'code': {
                            'coding': [{
                                'system': 'http://loinc.org'
                                , 'code': '8462-4'
                                , 'display': 'Diastolic blood pressure'
                            }]
                        }
                        , 'valueQuantity':
                            CASE WHEN vs_VALUE IS NOT NULL THEN
                                {
                                    'value': fhir_decimal(vs_VALUE)
                                    , 'unit': 'mm[Hg]'
                                    , 'system': 'http://unitsofmeasure.org'
                                    , 'code': 'mm[Hg]'
                                }
                            END
                        , 'dataAbsentReason':
                            CASE WHEN vs_VALUE IS NULL THEN
                                {
                                    'coding': [{
                                        'system': 'http://terminology.hl7.org/CodeSystem/data-absent-reason'
                                        , 'code': 'unknown'
                                        , 'display': 'Unknown'
                                    }]
                                }
                            END
                    }
                ]
        ELSE NULL END
    } AS fhir
FROM
    fhir_observation_vs;


 --unnest triage vitalsigns, since each stored as individual fhir resource
INSERT INTO mimic_fhir.observation_vital_signs
WITH triage_vital_signs AS (
    SELECT 
        tr.subject_id
        , tr.stay_id
        , tr.sbp
        , x."key"
        , CASE x."key"
            WHEN 'dbp' THEN tr.dbp
            WHEN 'o2sat' THEN tr.o2sat
            WHEN 'resprate' THEN tr.resprate
            WHEN 'heartrate' THEN tr.heartrate
            WHEN 'temperature' THEN tr.temperature
        END AS value
    FROM
        mimiciv_ed.triage tr, (VALUES ('dbp'), ('o2sat'), ('resprate'), ('heartrate'), ('temperature')) AS x("key") -- pain/rhythm excluded FOR now (stored in MimicObservationED)
), fhir_observation_vs AS (
    SELECT
        ed.intime AS ed_INTIME
        , vs.KEY AS vs_KEY
        , vs.value AS vs_VALUE
        , vs.sbp AS vs_SBP
  
        -- reference uuids
        , uuid_v5(ns_observation_vs.uuid, vs.stay_id || '-' || vs.KEY ) as uuid_VITALSIGN -- triage vitals ONLY happen once IN a stay (so no time needed)
        , uuid_v5(ns_patient.uuid, CAST(vs.subject_id AS VARCHAR)) AS uuid_SUBJECT_ID
        , uuid_v5(ns_encounter_ed.uuid, CAST(vs.stay_id AS VARCHAR)) AS uuid_STAY_ID
        , uuid_v5(ns_procedure.uuid, CAST(vs.stay_id AS VARCHAR)) AS uuid_PROCEDURE
    FROM
        triage_vital_signs vs
        INNER JOIN mimiciv_hosp.patients pat
            ON vs.subject_id = pat.subject_id
        LEFT JOIN mimiciv_ed.edstays ed 
            ON vs.stay_id = ed.stay_id
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter_ed
            ON ns_encounter_ed.name = 'EncounterED'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_observation_vs
            ON ns_observation_vs.name = 'ObservationVitalSigns'
        LEFT JOIN fhir_etl.uuid_namespace ns_procedure
            ON ns_procedure.name = 'ProcedureED'
)
SELECT
    {
        'resourceType': 'Observation'
        , 'id': uuid_VITALSIGN
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-observation-vital-signs'
            ]
        }
        , 'status': 'final'
        , 'category': [{
            'coding': [{
                'system': 'http://terminology.hl7.org/CodeSystem/observation-category'  
                , 'code': 'vital-signs'
                , 'display': 'Vital Signs'
            }]
        }]
        , 'dataAbsentReason':
            CASE WHEN vs_VALUE IS NULL THEN
                {
                    'coding': [{
                        'system': 'http://terminology.hl7.org/CodeSystem/data-absent-reason'  
                        , 'code': 'unknown'
                        , 'display': 'Unknown'
                    }]
                }
            ELSE NULL END
        -- Item code for vitalsigns
        , 'code': {
            'coding': [
                CASE 
                    WHEN vs_KEY = 'temperature' THEN
                        {
                            'system': 'http://loinc.org'
                            , 'code': '8310-5'
                            , 'display': 'Body temperature'
                        }
                    WHEN vs_KEY = 'resprate' THEN
                        {
                            'system': 'http://loinc.org'
                            , 'code': '9279-1'
                            , 'display': 'Respiratory rate'
                        }
                    WHEN vs_KEY = 'heartrate' THEN
                        {
                            'system': 'http://loinc.org'
                            , 'code': '8867-4'
                            , 'display': 'Heart rate'
                        }
                    WHEN vs_KEY = 'o2sat' THEN
                        {
                            'system': 'http://loinc.org'
                            , 'code': '2708-6'
                            , 'display': 'Oxygen saturation in Arterial blood'
                        }
                    WHEN vs_KEY = 'dbp' THEN
                        {
                            'system': 'http://loinc.org'
                            , 'code': '85354-9'
                            , 'display': 'Blood pressure panel with all children optional'
                        }
                END
            ]
        }
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'encounter': {'reference': 'Encounter/' || uuid_STAY_ID}
        , 'partOf': [{'reference': 'Procedure/' || uuid_PROCEDURE}]
        , 'effectiveDateTime': ed_INTIME
        , 'valueQuantity':
            CASE 
                WHEN vs_VALUE IS NULL THEN
                    NULL
                WHEN vs_KEY = 'temperature' THEN
                    {
                        'value': fhir_decimal(vs_VALUE)
                        , 'unit': 'F'
                        , 'system': 'http://unitsofmeasure.org'
                        , 'code': '[degF]'
                    }
                WHEN vs_KEY = 'resprate' THEN
                    {
                        'value': fhir_decimal(vs_VALUE)
                        , 'unit': 'breaths/minute'
                        , 'system': 'http://unitsofmeasure.org'
                        , 'code': '/min'
                    }
                WHEN vs_KEY = 'heartrate' THEN
                    {
                        'value': fhir_decimal(vs_VALUE)
                        , 'unit': 'beats/minute'
                        , 'system': 'http://unitsofmeasure.org'
                        , 'code': '/min'
                    }
                WHEN vs_KEY = 'o2sat' THEN
                    {
                        'value': fhir_decimal(vs_VALUE)
                        , 'unit': '%'
                        , 'system': 'http://unitsofmeasure.org'
                        , 'code': '%'
                    }
                ELSE NULL -- blood pressure stored in components
            END
        , 'component': CASE
            WHEN vs_KEY = 'dbp' THEN
                [
                    {
                        'code': {
                            'coding': [{
                                'system': 'http://loinc.org'
                                , 'code': '8480-6'
                                , 'display': 'Systolic blood pressure'
                            }]
                        }
                        , 'valueQuantity':
                            CASE WHEN vs_SBP IS NOT NULL THEN
                                {
                                    'value': fhir_decimal(vs_SBP)
                                    , 'unit': 'mm[Hg]'
                                    , 'system': 'http://unitsofmeasure.org'
                                    , 'code': 'mm[Hg]'
                                }
                            END
                        , 'dataAbsentReason':
                            CASE WHEN vs_SBP IS NULL THEN
                                {
                                    'coding': [{
                                        'system': 'http://terminology.hl7.org/CodeSystem/data-absent-reason'
                                        , 'code': 'unknown'
                                        , 'display': 'Unknown'
                                    }]
                                }
                            END
                    }
                    , {
                        'code': {
                            'coding': [{
                                'system': 'http://loinc.org'
                                , 'code': '8462-4'
                                , 'display': 'Diastolic blood pressure'
                            }]
                        }
                        , 'valueQuantity':
                            CASE WHEN vs_VALUE IS NOT NULL THEN
                                {
                                    'value': fhir_decimal(vs_VALUE)
                                    , 'unit': 'mm[Hg]'
                                    , 'system': 'http://unitsofmeasure.org'
                                    , 'code': 'mm[Hg]'
                                }
                            END
                        , 'dataAbsentReason':
                            CASE WHEN vs_VALUE IS NULL THEN
                                {
                                    'coding': [{
                                        'system': 'http://terminology.hl7.org/CodeSystem/data-absent-reason'
                                        , 'code': 'unknown'
                                        , 'display': 'Unknown'
                                    }]
                                }
                            END
                    }
                ]
        ELSE NULL END
    } AS fhir
FROM
    fhir_observation_vs;
