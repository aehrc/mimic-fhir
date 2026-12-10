-- Purpose: Generate a FHIR Procedure resource for each procedures_icd row
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

CREATE OR REPLACE TABLE mimic_fhir."procedure" AS
WITH fhir_procedure AS (
    SELECT
        -- Standard code systems, with the codes in their standard format
        -- (kind-lab/mimic-profiles#31)
        CASE WHEN proc.icd_version = 9
            THEN icd9_procedure_code(proc.icd_code)
            ELSE TRIM(proc.icd_code)
        END AS proc_ICD_CODE
        , icd.long_title AS icd_LONG_TITLE
        , CAST(proc.chartdate AS TIMESTAMP) AS proc_CHARTDATE
        , proc.icd_version AS proc_ICD_VERSION
        , CASE WHEN proc.icd_version = 9 
            THEN 'http://hl7.org/fhir/sid/icd-9-cm' 
            ELSE 'http://www.cms.gov/Medicare/Coding/ICD10' 
        END AS proc_ICD_SYSTEM
        , icd10.version AS proc_CODE_SYSTEM_VERSION
  
        -- reference uuids
        , uuid_v5(ns_procedure.uuid, proc.hadm_id || '-' || proc.seq_num || '-' || proc.icd_code) AS uuid_PROCEDURE_ID
        , uuid_v5(ns_patient.uuid, CAST(proc.subject_id AS VARCHAR)) AS uuid_SUBJECT_ID
        , uuid_v5(ns_encounter.uuid, CAST(proc.hadm_id AS VARCHAR)) AS uuid_HADM_ID
    FROM
        mimiciv_hosp.procedures_icd proc
        LEFT JOIN mimiciv_hosp.d_icd_procedures icd
            ON proc.icd_code = icd.icd_code
            AND proc.icd_version = icd.icd_version
        -- the earliest ICD-10-PCS release that contains the code
        LEFT JOIN fhir_etl.map_icd10_version icd10
            ON icd10.system = 'http://www.cms.gov/Medicare/Coding/ICD10'
            AND icd10.code = TRIM(proc.icd_code)
            AND proc.icd_version = 10
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter
            ON ns_encounter.name = 'Encounter'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_procedure
            ON ns_procedure.name = 'Procedure'
)
SELECT 
    {
        'resourceType': 'Procedure'
        , 'id': uuid_PROCEDURE_ID
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-procedure'
            ]
        } 
        , 'status': 'completed' -- All procedures are considered complete
        
        -- ICD code for procedure event
        , 'code': {
            'coding': [{
                'system': proc_ICD_SYSTEM
                , 'version': proc_CODE_SYSTEM_VERSION
                , 'code': proc_ICD_CODE
                , 'display': icd_LONG_TITLE
            }]
        }
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'encounter': {'reference': 'Encounter/' || uuid_HADM_ID} 
        , 'performedDateTime': proc_CHARTDATE
    } AS fhir 
FROM
    fhir_procedure;
