-- Purpose: Generate a FHIR Encounter reosurce for each row in icustays
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

CREATE OR REPLACE TABLE mimic_fhir.encounter_icu AS
WITH transfer_location AS (
    SELECT
        stay_id
        , min(tfr_first.intime) AS first_intime
        , max(tfr_first.outtime) AS first_outtime
        , min(tfr_last.intime) AS last_intime
        , max(tfr_last.outtime) AS last_outtime
        , min(icu.first_careunit) AS first_careunit
        , min(icu.last_careunit) AS last_careunit
    FROM
        mimiciv_icu.icustays icu
        LEFT JOIN mimiciv_hosp.transfers tfr_first
            ON icu.hadm_id = tfr_first.hadm_id
            AND icu.first_careunit = tfr_first.careunit
            AND tfr_first.intime >= icu.intime
            AND tfr_first.outtime <= icu.outtime
        LEFT JOIN mimiciv_hosp.transfers tfr_last
            ON icu.hadm_id = tfr_last.hadm_id
            AND icu.last_careunit = tfr_last.careunit
            AND tfr_last.intime >=  icu.intime
            AND tfr_last.outtime <= icu.outtime
    GROUP BY icu.stay_id
), fhir_encounter_icu AS (
    SELECT
        CAST(icu.stay_id AS VARCHAR) AS icu_STAY_ID
        , icu.intime AS icu_INTIME
        , icu.outtime AS icu_OUTTIME
        , icu.los AS icu_LOS

        -- careunit location and timing
        , uuid_v5(ns_location.uuid, icu.first_careunit) AS uuid_FIRST_CAREUNIT
        , uuid_v5(ns_location.uuid, icu.last_careunit) AS uuid_LAST_CAREUNIT
        , tfr.first_intime AS tfr_FIRST_INTIME
        , tfr.first_outtime AS tfr_FIRST_OUTTIME
        , tfr.last_intime AS tfr_LAST_INTIME
        , tfr.last_outtime AS tfr_LAST_OUTTIME

        -- reference uuids
        , uuid_v5(ns_encounter_icu.uuid, CAST(icu.stay_id AS VARCHAR)) AS uuid_STAY_ID
        , uuid_v5(ns_encounter.uuid, CAST(icu.hadm_id AS VARCHAR)) AS uuid_HADM_ID
        , uuid_v5(ns_patient.uuid, CAST(icu.subject_id AS VARCHAR)) AS uuid_SUBJECT_ID

    FROM
        mimiciv_icu.icustays icu
        -- join transfers to get timing in each careunit
        LEFT JOIN transfer_location tfr
            ON icu.stay_id = tfr.stay_id

        -- uuid namespaces
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter
            ON ns_encounter.name = 'Encounter'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter_icu
            ON ns_encounter_icu.name = 'EncounterICU'
        LEFT JOIN fhir_etl.uuid_namespace ns_location
            ON ns_location.name = 'Location'
)
SELECT
    {
        'resourceType': 'Encounter'
        , 'id': uuid_STAY_ID
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-encounter'
            ]
        }
        , 'identifier': [{
            'value': icu_STAY_ID
            , 'system': 'http://mimic.mit.edu/fhir/mimic/identifier/encounter-icu'
        }]
        , 'status': 'finished' -- ALL encounters considered finished
        -- All ICU encounters in the class ACUTE
        , 'class': {
            'system': 'http://terminology.hl7.org/CodeSystem/v3-ActCode'
            , 'code': 'ACUTE'
        }

        -- Fixed type to in-person encounter, location holds careunit information
        , 'type': [{
            'coding': [{
                'system': 'http://snomed.info/sct'
                , 'code': '308335008'
                , 'display': 'Patient encounter procedure'
            }]
        }]
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'period': {
            'start': icu_INTIME
            , 'end': icu_OUTTIME
        }
        , 'location': list_filter([
            {
                'location': {'reference': 'Location/' || uuid_FIRST_CAREUNIT}
                , 'period': {
                    'start': tfr_FIRST_INTIME
                    , 'end': tfr_FIRST_OUTTIME
                }
            }
            , CASE WHEN uuid_FIRST_CAREUNIT != uuid_LAST_CAREUNIT THEN
                {
                    'location': {'reference': 'Location/' || uuid_LAST_CAREUNIT}
                    , 'period': {
                        'start': tfr_LAST_INTIME
                        , 'end': tfr_LAST_OUTTIME
                    }
                }
            ELSE NULL END
        ], lambda v: v IS NOT NULL)
        , 'partOf': {'reference': 'Encounter/' || uuid_HADM_ID}
    } AS fhir
FROM
    fhir_encounter_icu;
