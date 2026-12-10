-- Purpose: Generate a FHIR Observation resource for each row in outputevents
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

CREATE OR REPLACE TABLE mimic_fhir.observation_outputevents AS
WITH fhir_observation_oe AS (
    SELECT
        CAST(oe.itemid AS VARCHAR) AS oe_ITEMID
        , oe.charttime AS oe_CHARTTIME
        , oe.storetime AS oe_STORETIME
        , oe.valueuom AS oe_VALUEUOM
        , oe.value AS oe_VALUE
        , di.label AS di_LABEL
        , di.category AS di_CATEGORY
  
        -- reference uuids
        , uuid_v5(ns_observation_oe.uuid, oe.stay_id || '-' || oe.charttime || '-' || oe.itemid) as uuid_OUTPUTEVENT
        , uuid_v5(ns_patient.uuid, CAST(oe.subject_id AS VARCHAR)) AS uuid_SUBJECT_ID
        , uuid_v5(ns_encounter_icu.uuid, CAST(oe.stay_id AS VARCHAR)) AS uuid_STAY_ID
    FROM
        mimiciv_icu.outputevents oe
        LEFT JOIN mimiciv_icu.d_items di
            ON oe.itemid = di.itemid
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter_icu
            ON ns_encounter_icu.name = 'EncounterICU'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_observation_oe
            ON ns_observation_oe.name = 'ObservationOutputevents'
)
SELECT
    {
        'resourceType': 'Observation'
        , 'id': uuid_OUTPUTEVENT
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-observation-outputevents'
            ]
        }
        , 'status': 'final'
        , 'category': [{
            'coding': [{
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-observation-category'
                , 'code': di_CATEGORY
            }]
        }]
        -- Item code for outputevent
        , 'code': {
            'coding': [{
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-d-items'
                , 'code': oe_ITEMID
                , 'display': di_LABEL
            }]
        }
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'encounter': {'reference': 'Encounter/' || uuid_STAY_ID}
        , 'effectiveDateTime': oe_CHARTTIME
        , 'issued': oe_STORETIME
        , 'valueQuantity':
            {
                'value': fhir_decimal(oe_VALUE)
                , 'unit': oe_VALUEUOM
                , 'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-units'
                , 'code': oe_VALUEUOM
            }
    } AS fhir
FROM
    fhir_observation_oe;
