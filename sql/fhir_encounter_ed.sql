-- Purpose: Generate an FHIR Encounter resource for each row in edstays
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

CREATE OR REPLACE TABLE mimic_fhir.encounter_ed AS
-- Store the careunit transfer history
WITH fhir_encounter_ed AS (
    SELECT
        CAST(ed.stay_id AS VARCHAR) AS ed_STAY_ID
        , ed.intime AS ed_INTIME
        , ed.outtime AS ed_OUTTIME
        , arrival_transport AS ed_ARRIVAL_TRANSPORT
        , disposition AS ed_DISPOSITION

        -- reference uuids
        , uuid_v5(ns_encounter.uuid, CAST(ed.hadm_id AS VARCHAR)) AS uuid_HADM_ID
        , uuid_v5(ns_encounter_ed.uuid, CAST(ed.stay_id AS VARCHAR)) AS uuid_STAY_ID
        , uuid_v5(ns_patient.uuid, CAST(ed.subject_id AS VARCHAR)) AS uuid_SUBJECT_ID
        , uuid_v5(ns_organization.uuid, 'http://hl7.org/fhir/sid/us-npi/1194052720') AS uuid_ORG
    FROM
        mimiciv_ed.edstays ed
        INNER JOIN mimiciv_hosp.patients pat
            ON ed.subject_id = pat.subject_id
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter
            ON ns_encounter.name = 'Encounter'
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter_ed
            ON ns_encounter_ed.name = 'EncounterED'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_organization
            ON ns_organization.name = 'Organization'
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
                'value': ed_STAY_ID
                , 'system': 'http://mimic.mit.edu/fhir/mimic/identifier/encounter-ed'
                , 'use': 'usual'
                , 'assigner': {'reference': 'Organization/' || uuid_ORG}
        }]
        , 'status': 'finished' -- ALL encounters assumed finished
        , 'class': {
            'system': 'http://terminology.hl7.org/CodeSystem/v3-ActCode'
            , 'code': 'EMER'
            , 'display': 'emergency'
        }
        , 'type':
            [{
                'coding': [{
                    'system': 'http://snomed.info/sct'
                    , 'code': '308335008'
                    , 'display': 'Patient encounter procedure'
                }]
            }]
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'period': {
            'start': ed_INTIME
            , 'end': ed_OUTTIME
        }
        , 'partOf':
            CASE WHEN uuid_HADM_ID IS NOT NULL THEN
                {'reference': 'Encounter/' || uuid_HADM_ID}
            ELSE NULL END
        , 'hospitalization': {
            'admitSource':
                CASE WHEN ed_ARRIVAL_TRANSPORT IS NOT NULL
                THEN {
                    'coding': [{
                        'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-admit-source'
                        , 'code': ed_ARRIVAL_TRANSPORT
                    }]
                } ELSE NULL END
        , 'dischargeDisposition':
            CASE WHEN ed_DISPOSITION IS NOT NULL
                THEN {
                    'coding': [{
                        'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-discharge-disposition'
                        , 'code': ed_DISPOSITION
                    }]
                } ELSE NULL END
        }
        , 'serviceProvider': {'reference': 'Organization/' || uuid_ORG}
    } AS fhir
FROM
    fhir_encounter_ed;
