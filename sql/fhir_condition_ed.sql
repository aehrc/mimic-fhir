-- Purpose: Generate a FHIR Condition resource for each row in diagnosis row in mimic-ed 
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

CREATE OR REPLACE TABLE mimic_fhir.condition_ed AS
WITH fhir_condition_ed AS (
    SELECT
        CASE WHEN diag.icd_version = 9
            THEN cs_diagnosis_icd9.code
            ELSE cs_diagnosis_icd10.code
        END AS diag_ICD_CODE
        , CASE WHEN diag.icd_version = 9
            THEN cs_diagnosis_icd9.display
            ELSE cs_diagnosis_icd10.display
        END AS diag_ICD_DISPLAY
        , diag.icd_version AS diag_ICD_VERSION
        , CASE WHEN diag.icd_version = 9 
            THEN 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-diagnosis-icd9' 
            ELSE 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-diagnosis-icd10'
        END AS diag_ICD_SYSTEM
        -- reference uuids
        , uuid_v5(ns_condition.uuid, diag.stay_id || '-' || diag.seq_num || '-' || diag.icd_code) as uuid_DIAGNOSIS
        , uuid_v5(ns_patient.uuid, CAST(diag.subject_id AS VARCHAR)) as uuid_SUBJECT_ID
        , uuid_v5(ns_encounter.uuid, CAST(diag.stay_id AS VARCHAR)) as uuid_STAY_ID
    FROM
        mimiciv_ed.diagnosis diag
        INNER JOIN mimiciv_hosp.patients pat
            ON diag.subject_id = pat.subject_id

        -- code systems
        LEFT OUTER JOIN fhir_trm.cs_diagnosis_icd9 AS cs_diagnosis_icd9
            ON TRIM(diag.icd_code) = cs_diagnosis_icd9.code
            AND diag.icd_version = 9

        LEFT OUTER JOIN fhir_trm.cs_diagnosis_icd10 AS cs_diagnosis_icd10
            ON TRIM(diag.icd_code) = cs_diagnosis_icd10.code
            AND diag.icd_version = 10

        -- uuid namespaces

        LEFT JOIN fhir_etl.uuid_namespace ns_encounter 
            ON ns_encounter.name = 'EncounterED'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient 
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_condition
            ON ns_condition.name = 'ConditionED'
)
SELECT 
    {
        'resourceType': 'Condition'
        , 'id': uuid_DIAGNOSIS
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-condition'
            ]
        }           
        -- All diagnoses in MIMIC are considered encounter derived
        , 'category': [{
            'coding': [{
                'system': 'http://terminology.hl7.org/CodeSystem/condition-category'  
                , 'code': 'encounter-diagnosis'
                , 'display': 'Encounter Diagnosis'
            }]
        }]
        , 'code': {
            'coding': [{
                'system': diag_ICD_SYSTEM
                , 'code': TRIM(diag_ICD_CODE)
                , 'display': TRIM(diag_ICD_DISPLAY)
            }]
        }
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'encounter': {'reference': 'Encounter/' || uuid_STAY_ID} 
    } as fhir 
FROM
    fhir_condition_ed;
