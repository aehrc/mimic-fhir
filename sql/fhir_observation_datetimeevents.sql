-- Purpose: Generate a FHIR Observation resource for each datetimeevents row 
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

CREATE OR REPLACE TABLE mimic_fhir.observation_datetimeevents AS
WITH fhir_observation_de AS (
    SELECT
        CAST(de.itemid AS VARCHAR) AS de_ITEMID
        , de.charttime AS de_CHARTTIME
        , de.storetime AS de_STORETIME
        , de.value AS de_VALUE
        , di.label AS di_LABEL
        , di.category AS di_CATEGORY
  
        -- reference uuids
        , uuid_v5(ns_observation_de.uuid, de.stay_id || '-' || de.charttime || '-' || de.itemid) as uuid_DATETIMEEVENT
        , uuid_v5(ns_patient.uuid, CAST(de.subject_id AS VARCHAR)) AS uuid_SUBJECT_ID
        , uuid_v5(ns_encounter_icu.uuid, CAST(de.stay_id AS VARCHAR)) AS uuid_STAY_ID
    FROM
        mimiciv_icu.datetimeevents de
        LEFT JOIN mimiciv_icu.d_items di
            ON de.itemid = di.itemid
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter_icu
            ON ns_encounter_icu.name = 'EncounterICU'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_observation_de
            ON ns_observation_de.name = 'ObservationDatetimeevents'
)
SELECT
    {
        'resourceType': 'Observation'
        , 'id': uuid_DATETIMEEVENT
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-observation-datetimeevents'
            ]
        }
        , 'status': 'final'
        , 'category': [{
            'coding': [{
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-observation-category'
                , 'code': di_CATEGORY
            }]
        }]
        , 'code': {
            'coding': [{
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-d-items'
                , 'code': de_ITEMID
                , 'display': di_LABEL
            }]
        }
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'encounter': {'reference': 'Encounter/' || uuid_STAY_ID}
        , 'effectiveDateTime': de_CHARTTIME
        , 'issued': de_STORETIME -- issued element is the instant the observation was available
        , 'valueDateTime': de_VALUE -- Main value of interest from this resource 
    } as fhir 
FROM
    fhir_observation_de;
