-- Purpose: Generate a FHIR Condition resource for each row in diagnosis_icd 
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

CREATE OR REPLACE TABLE mimic_fhir.condition AS
WITH fhir_condition AS (
    SELECT
        -- Standard code systems, with the codes in their standard format
        -- (kind-lab/mimic-profiles#31)
        CASE WHEN diag.icd_version = 9
            THEN icd9_diagnosis_code(diag.icd_code)
            ELSE icd10_cm_code(diag.icd_code)
        END AS diag_ICD_CODE
        , icd.long_title AS icd_DISPLAY
        , diag.icd_version AS diag_ICD_VERSION
        , CASE WHEN diag.icd_version = 9 
            THEN 'http://hl7.org/fhir/sid/icd-9-cm' 
            ELSE 'http://hl7.org/fhir/sid/icd-10-cm'
        END AS diag_ICD_SYSTEM
        , icd10.version AS diag_CODE_SYSTEM_VERSION

        -- reference uuids
        , uuid_v5(ns_condition.uuid, diag.hadm_id || '-' || diag.seq_num || '-' || diag.icd_code) as uuid_DIAGNOSIS
        , uuid_v5(ns_patient.uuid, CAST(diag.subject_id AS VARCHAR)) as uuid_SUBJECT_ID
        , uuid_v5(ns_encounter.uuid, CAST(diag.hadm_id AS VARCHAR)) as uuid_HADM_ID
    FROM
        mimiciv_hosp.diagnoses_icd diag
        LEFT JOIN mimiciv_hosp.d_icd_diagnoses icd
            ON diag.icd_code = icd.icd_code
            AND diag.icd_version = icd.icd_version

        -- the earliest ICD-10-CM release that contains the code
        LEFT JOIN fhir_etl.map_icd10_version icd10
            ON icd10.system = 'http://hl7.org/fhir/sid/icd-10-cm'
            AND icd10.code = TRIM(diag.icd_code)
            AND diag.icd_version = 10

        -- UUID namespaces
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter 
            ON ns_encounter.name = 'Encounter'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient 
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_condition
            ON ns_condition.name = 'Condition'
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
                , 'version': diag_CODE_SYSTEM_VERSION
                , 'code': diag_ICD_CODE
                , 'display': icd_DISPLAY
            }]
        }
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'encounter': {'reference': 'Encounter/' || uuid_HADM_ID} 
    } as fhir 
FROM
    fhir_condition;
