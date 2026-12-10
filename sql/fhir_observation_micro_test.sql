-- Purpose: Generate a FHIR Observation resource for each unique specimen and test
--          found in microbiologyevents
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

CREATE OR REPLACE TABLE mimic_fhir.observation_micro_test AS
-- Group to avoid duplicate organisms showing up for a given specimen's test
WITH distinct_org AS (
    SELECT DISTINCT
        mi.micro_specimen_id  AS mi_MICRO_SPECIMEN_ID
        , CAST(mi.test_itemid AS VARCHAR) AS mi_TEST_ITEMID
        , MAX(mi.test_name) AS mi_TEST_NAME
        , MAX(mi.subject_id) AS mi_SUBJECT_ID
        , MAX(mi.hadm_id) AS mi_HADM_ID
        -- some charttimes are null, so take chartdate when not present
        , MAX(COALESCE(mi.charttime, mi.chartdate)) AS mi_CHARTTIME

        , CASE WHEN MIN(mi.org_itemid) IS NULL THEN NULL
            ELSE
                mi.test_itemid || '-' || mi.micro_specimen_id || '-' || mi.org_itemid
            END as mi_ORGANISM

        -- flag for whether a specimen has at least one organism growth
        , CASE
            WHEN MAX(mi.org_itemid) IS NULL AND MAX(mi.comments) = '___'
                THEN NULL -- deid VALUES ARE captured IN valueCodeableConcept
            WHEN MAX(mi.org_itemid) IS NULL AND MAX(mi.COMMENTS) IS NOT NULL
                THEN MAX(mi.COMMENTS)
            ELSE NULL
        END AS valueString

        -- if no test results and no comments(or deid) then add NullFlavor
        , CASE
            WHEN MAX(mi.org_itemid) IS NULL AND MAX(mi.comments) = '___'
                THEN 'MSK' -- Masked
            WHEN MAX(mi.org_itemid) IS NULL AND MAX(mi.COMMENTS) IS NULL
                THEN 'NI' -- NO Information
            ELSE NULL
        END AS valueCodeableConcept

    FROM
        mimiciv_hosp.microbiologyevents mi
    GROUP BY
        mi.test_itemid
        , mi.micro_specimen_id
        , mi.org_itemid
), grouped_org AS (
    SELECT
        mi_MICRO_SPECIMEN_ID
        , mi_TEST_ITEMID
        , MAX(mi_TEST_NAME) AS mi_TEST_NAME
        , MAX(mi_SUBJECT_ID) AS mi_SUBJECT_ID
        , MAX(mi_HADM_ID) AS mi_HADM_ID
        , MAX(mi_CHARTTIME) AS mi_CHARTTIME
        , MAX(valueString) AS valueString
        , MAX(valueCodeableConcept) AS valueCodeableConcept

        -- only include organism list if specimen had at least one organism growth
        -- and there is at least one non empty mi_ORGANISM value
        , CASE WHEN MAX(valueString) IS NULL AND MAX(mi_ORGANISM) IS NOT NULL THEN
            list(
                {'reference':
                    'Observation/' || uuid_v5(ns_observation_micro_org.uuid, mi_ORGANISM)
                }
                ORDER BY mi_ORGANISM NULLS LAST
            )
        ELSE NULL END AS fhir_ORGANISM
    FROM
        distinct_org
        LEFT JOIN fhir_etl.uuid_namespace ns_observation_micro_org
            ON ns_observation_micro_org.name = 'ObservationMicroOrg'
    GROUP BY
        mi_MICRO_SPECIMEN_ID
        , mi_TEST_ITEMID
        , ns_observation_micro_org.uuid
), fhir_observation_micro_test AS (
    SELECT
        mi_MICRO_SPECIMEN_ID
        , mi_TEST_ITEMID
        , mi_TEST_NAME
        , mi_SUBJECT_ID
        , mi_HADM_ID
        , mi_CHARTTIME
        , valueString
        , valueCodeableConcept
        , fhir_ORGANISM

        -- UUID references
        , uuid_v5(ns_observation_micro_test.uuid, mi_MICRO_SPECIMEN_ID|| '-' || mi_TEST_ITEMID) AS uuid_MICRO_TEST
        , uuid_v5(ns_patient.uuid, CAST(mi_SUBJECT_ID AS VARCHAR)) AS uuid_SUBJECT_ID
        , uuid_v5(ns_encounter.uuid, CAST(mi_HADM_ID AS VARCHAR)) AS uuid_HADM_ID
        , uuid_v5(ns_specimen.uuid, CAST(mi_MICRO_SPECIMEN_ID AS VARCHAR)) AS uuid_SPECIMEN
    FROM
        grouped_org
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter
            ON ns_encounter.name = 'Encounter'
        LEFT JOIN fhir_etl.uuid_namespace ns_observation_micro_test
            ON ns_observation_micro_test.name = 'ObservationMicroTest'
        LEFT JOIN fhir_etl.uuid_namespace ns_specimen
            ON ns_specimen.name = 'SpecimenMicro'
)
SELECT
    {
        'resourceType': 'Observation'
        , 'id': uuid_MICRO_TEST
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-observation-micro-test'
            ]
        }
        , 'status': 'final'
        , 'category': [{
            'coding': [{
                'system': 'http://terminology.hl7.org/CodeSystem/observation-category'
                , 'code': 'laboratory'
                , 'display': 'Laboratory'
            }]
        }]
        , 'code': {
            'coding': [{
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-microbiology-test'
                , 'code': mi_TEST_ITEMID
                , 'display': mi_TEST_NAME
            }]
        }
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'specimen': {'reference': 'Specimen/' || uuid_SPECIMEN}
        , 'encounter':
            CASE WHEN uuid_HADM_ID IS NOT NULL THEN
                {'reference': 'Encounter/' || uuid_HADM_ID}
            ELSE NULL END
        , 'effectiveDateTime': mi_CHARTTIME
        , 'hasMember': fhir_ORGANISM -- reference one to many organisms
        , 'valueString': valueString -- result notes for tests with no organisms associated
        , 'valueCodeableConcept': CASE WHEN valueCodeableConcept IS NOT NULL THEN
            {
                'coding': [{
                    'code': valueCodeableConcept
                    , 'display': CASE WHEN valueCodeableConcept = 'MSK'
                        THEN 'masked' ELSE 'NoInformation' END
                    , 'system': 'http://terminology.hl7.org/CodeSystem/v3-NullFlavor'
                }]
            }
        ELSE NULL END

    } AS fhir
FROM
    fhir_observation_micro_test;
