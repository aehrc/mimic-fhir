-- Purpose: Generate a FHIR Patient resource for each row in patients
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

CREATE OR REPLACE TABLE mimic_fhir.patient AS
-- Get the latest admission information/demographics
WITH tb_admissions AS (
    SELECT
        pat.subject_id
        -- MIMIC does not provide a birth date. anchor_age is the age of the patient in
        -- anchor_year, and mimic-code defines age as anchor_age plus the number of
        -- calendar years between anchor_year and the admission. A birth date of 1
        -- January, anchor_age years before anchor_year, reproduces that definition.
        , CAST(make_date(pat.anchor_year, 1, 1) - to_years(pat.anchor_age) AS DATE) AS pat_BIRTH_DATE
        , MIN(adm.marital_status) AS adm_MARITAL_STATUS
        , MIN(adm.race) AS adm_RACE
        , MIN(adm.language) AS adm_LANGUAGE
    FROM
        mimiciv_hosp.patients pat
        -- Grab latest admittime to get the latest demographic info
        LEFT JOIN (SELECT subject_id, MAX(admittime) AS admittime
            FROM mimiciv_hosp.admissions
                GROUP BY subject_id) adm_max
            ON pat.subject_id = adm_max.subject_id
        LEFT JOIN mimiciv_hosp.admissions adm
            ON adm_max.subject_id = adm.subject_id
            AND adm_max.admittime = adm.admittime
    GROUP BY
        pat.subject_id
        , pat.anchor_age
        , pat.anchor_year
), ed_race AS (
    SELECT
        ed.subject_id
        , ed.race
    FROM (
        SELECT
            ed.subject_id,
            MAX(ed.outtime) OVER (PARTITION BY ed.subject_id) max_outtime,
            ROW_NUMBER() OVER (PARTITION BY ed.subject_id ORDER BY ed.outtime DESC) rn,
            race
        FROM mimiciv_ed.edstays ed
    ) AS ed
    WHERE rn = 1
), fhir_patient AS (
    SELECT
        CAST(pat.subject_id AS VARCHAR) AS pat_SUBJECT_ID
        , mg.fhir_gender AS pat_GENDER
        , pat.gender AS pat_BIRTHSEX
        , pat.dod AS pat_DOD
        , 'Patient_' || pat.subject_id as pat_NAME -- generate patient name
        , adm.pat_BIRTH_DATE
        , uuid_v5(ns_patient.uuid, CAST(pat.subject_id AS VARCHAR)) AS UUID_patient

        , mms.fhir_system AS mms_FHIR_SYSTEM
        , mms.fhir_marital_status AS mms_FHIR_MARITAL_STATUS
        , COALESCE(adm.adm_RACE, ed.race) AS adm_RACE
        , CASE WHEN adm.adm_LANGUAGE = 'ENGLISH' THEN 'en'
          ELSE NULL END as adm_LANGUAGE
        , uuid_v5(ns_organization.uuid, 'http://hl7.org/fhir/sid/us-npi/1194052720') AS  UUID_organization
    FROM
        mimiciv_hosp.patients pat
        LEFT JOIN tb_admissions adm
            ON pat.subject_id = adm.subject_id
        LEFT JOIN ed_race ed
            ON pat.subject_id = ed.subject_id
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_organization
            ON ns_organization.name = 'Organization'
        LEFT JOIN fhir_etl.map_gender mg
            ON pat.gender = mg.mimic_gender
        LEFT JOIN fhir_etl.map_marital_status mms
            ON adm.adm_MARITAL_STATUS = mms.mimic_marital_status
            OR adm.adm_MARITAL_STATUS IS NULL AND mms.mimic_marital_status IS NULL
)
SELECT
    {
        'resourceType': 'Patient'
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-patient'
            ]
        }
        , 'gender': pat_GENDER
        , 'name': [{
            'use': 'official'
            , 'family': pat_NAME
        }]
        , 'identifier': [{
            'value': pat_SUBJECT_ID
            , 'system': 'http://mimic.mit.edu/fhir/mimic/identifier/patient'
        }]
        , 'maritalStatus':
            CASE WHEN mms_FHIR_MARITAL_STATUS IS NOT NULL THEN
                {
                    'coding': [{
                        'system': mms_FHIR_SYSTEM
                        , 'code': mms_FHIR_MARITAL_STATUS
                    }]
                }
            ELSE NULL END
        , 'birthDate': pat_BIRTH_DATE
        , 'deceasedDateTime': pat_DOD

        -- The race, ethnicity and birth sex extensions from US Core. The race and
        -- ethnicity are both derived from the MIMIC race. No extensions are
        -- written for a patient whose race is not in the ethnicity map.
        , 'extension':
            CASE WHEN map_eth.mimic_ethnicity IS NOT NULL THEN list_filter([
                {
                    'extension': [
                        {
                            'url': 'ombCategory'
                            , 'valueCoding': {
                                'code': map_race.fhir_race_omb_code
                                , 'display': map_race.fhir_race_omb_display
                                , 'system': map_race.fhir_system
                            }
                        }
                        , {
                            'url': 'text'
                            , 'valueString': map_race.fhir_race_omb_display
                        }
                    ]
                    , 'url': 'http://hl7.org/fhir/us/core/StructureDefinition/us-core-race'
                }
                , CASE WHEN map_eth.fhir_ethnicity_code IS NOT NULL THEN
                    {
                        'extension': [
                            {
                                'url': 'ombCategory'
                                , 'valueCoding': {
                                    'code': map_eth.fhir_ethnicity_code
                                    , 'display': map_eth.fhir_ethnicity_display
                                    , 'system': map_eth.fhir_system
                                }
                            }
                            , {
                                'url': 'text'
                                , 'valueString': map_eth.fhir_ethnicity_display
                            }
                        ]
                        , 'url': 'http://hl7.org/fhir/us/core/StructureDefinition/us-core-ethnicity'
                    }
                ELSE NULL END
                , CASE WHEN pat_BIRTHSEX IS NOT NULL THEN
                    {
                        'valueCode': pat_BIRTHSEX
                        , 'url': 'http://hl7.org/fhir/us/core/StructureDefinition/us-core-birthsex'
                    }
                ELSE NULL END
            ], lambda x: x IS NOT NULL)
            ELSE NULL END

        -- Set preferred language if present
        , 'communication':
            CASE WHEN adm_LANGUAGE IS NOT NULL THEN
                [{
                    'language': {
                        'coding': [{
                            'system': 'urn:ietf:bcp:47'
                            , 'code': adm_LANGUAGE
                        }]
                    }
                }]
            ELSE NULL END
        , 'id': UUID_patient
        , 'managingOrganization': {'reference': 'Organization/' || UUID_organization}
    } AS fhir
FROM
    fhir_patient
    LEFT JOIN fhir_etl.map_ethnicity map_eth
        ON map_eth.mimic_ethnicity = adm_RACE
    LEFT JOIN fhir_etl.map_race_omb map_race
        ON map_race.mimic_race = adm_RACE;
