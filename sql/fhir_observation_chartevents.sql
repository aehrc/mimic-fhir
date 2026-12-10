-- Purpose: Generate a FHIR Observation resource for each chartevents row
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

CREATE OR REPLACE TABLE mimic_fhir.observation_chartevents AS
WITH fhir_observation_ce as (
    SELECT
        CAST(ce.itemid AS VARCHAR) AS ce_ITEMID
        , ce.charttime AS ce_CHARTTIME
        , ce.storetime AS ce_STORETIME
        , ce.valueuom AS ce_VALUEUOM
        , ce.valuenum AS ce_VALUENUM
        , ce.value AS ce_VALUE
        , di.label AS di_LABEL
        , di.category AS di_CATEGORY
        , di.lownormalvalue AS di_LOWNORMALVALUE
        , di.highnormalvalue AS di_HIGHNORMALVALUE
        -- Whether the row has a number and also text that says more than the number.
        -- This is the case when an option was picked from a list: value is the label
        -- of the option and valuenum is the score attached to it. The label can carry
        -- meaning that the score does not. For itemid 223900 (GCS - Verbal Response)
        -- both 'No Response-ETT' and 'No Response' have a score of 1. For a
        -- measurement the text is just the number restated (e.g. '87' for 87).
        , ce.valuenum IS NOT NULL
            AND CASE WHEN regexp_full_match(ce.value, '\s*-?\d+(\.\d+)?\s*')
                     THEN CAST(ce.value AS DOUBLE) IS DISTINCT FROM CAST(ce.valuenum AS DOUBLE)
                     ELSE TRUE END AS ce_HAS_LABEL

        -- reference uuids
        -- chartevents uuid dependent on 'value' to be unique (stay_id and itemid should be enough but a couple cases break this)
        , uuid_v5(ns_observation_ce.uuid, ce.stay_id || '-' || ce.charttime || '-' || ce.itemid || '-' ||ce.value) AS uuid_CHARTEVENTS
        , uuid_v5(ns_patient.uuid, CAST(ce.subject_id AS VARCHAR)) AS uuid_SUBJECT_ID
        , uuid_v5(ns_encounter_icu.uuid, CAST(ce.stay_id AS VARCHAR)) AS uuid_STAY_ID
    FROM
        mimiciv_icu.chartevents ce
        LEFT JOIN mimiciv_icu.d_items di
            ON ce.itemid = di.itemid
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter_icu
            ON ns_encounter_icu.name = 'EncounterICU'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_observation_ce
            ON ns_observation_ce.name = 'ObservationChartevents'
    WHERE
        -- filter out the one duplicate value (one patient at one charttime)
        ((stay_id = 34934165) AND (charttime = '2151-10-03 05:14:00.000')) = FALSE
        AND value IS NOT NULL -- one value in the whole TABLE
)
SELECT
    {
        'resourceType': 'Observation'
        , 'id': uuid_CHARTEVENTS
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-observation-chartevents'
            ]
        }
        , 'status': 'final' -- All observations considered final
        , 'category': [{
            'coding': [{
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-observation-category'
                , 'code': di_CATEGORY
            }]
        }]
        , 'code': {
            'coding': [{
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-chartevents-d-items'
                , 'code': ce_ITEMID
                , 'display': di_LABEL
            }]
        }
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'encounter': {'reference': 'Encounter/' || uuid_STAY_ID}
        , 'effectiveDateTime': ce_CHARTTIME
        , 'issued': ce_STORETIME -- issued element is the instant the observation was available
        , 'valueQuantity':
            CASE WHEN ce_VALUENUM IS NOT NULL AND NOT ce_HAS_LABEL THEN
                {
                    'value': fhir_decimal(ce_VALUENUM)
                    , 'unit': ce_VALUEUOM
                    , 'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-units'
                    , 'code': ce_VALUEUOM
            } ELSE NULL END
        , 'valueString':
            CASE WHEN ce_VALUENUM IS NULL THEN
                ce_VALUE
            ELSE NULL END
        -- A row with both a score and a label has two components, one for each, and
        -- no value of its own. FHIR does not allow an observation to have a value
        -- when a component has the same code as the observation (invariant obs-7).
        , 'component':
            CASE WHEN ce_HAS_LABEL THEN
                [
                    {
                        'code': {
                            'coding': [{
                                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-chartevents-d-items'
                                , 'code': ce_ITEMID
                                , 'display': di_LABEL
                            }]
                        }
                        , 'valueQuantity': {
                            'value': fhir_decimal(ce_VALUENUM)
                            , 'unit': ce_VALUEUOM
                            , 'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-units'
                            , 'code': ce_VALUEUOM
                        }
                    }
                    , {
                        'code': {
                            'coding': [{
                                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-chartevents-d-items'
                                , 'code': ce_ITEMID
                                , 'display': di_LABEL
                            }]
                        }
                        , 'valueString': ce_VALUE
                    }
                ]
            ELSE NULL END
        , 'referenceRange':
            CASE WHEN di_LOWNORMALVALUE IS NOT NULL OR di_HIGHNORMALVALUE IS NOT NULL THEN
                [{
                    'low':
                        CASE WHEN di_LOWNORMALVALUE IS NOT NULL THEN
                            {
                                'value': fhir_decimal(di_LOWNORMALVALUE)
                                , 'unit': ce_VALUEUOM
                                , 'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-units'
                                , 'code': ce_VALUEUOM
                            }
                        ELSE NULL END
                    , 'high':
                        CASE WHEN di_HIGHNORMALVALUE IS NOT NULL THEN
                            {
                                'value': fhir_decimal(di_HIGHNORMALVALUE)
                                , 'unit': ce_VALUEUOM
                                , 'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-units'
                                , 'code': ce_VALUEUOM
                            }
                        ELSE NULL END
        }] ELSE NULL END
    } AS fhir
FROM
    fhir_observation_ce;
