-- Purpose: Generate a FHIR Procedure resource for each procedures_icd row
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

CREATE OR REPLACE TABLE mimic_fhir."procedure" AS
WITH fhir_procedure AS (
    SELECT
        TRIM(proc.icd_code) AS proc_ICD_CODE
        , icd.long_title AS icd_LONG_TITLE
        , CAST(proc.chartdate AS TIMESTAMP) AS proc_CHARTDATE
        , proc.icd_version AS proc_ICD_VERSION
        , CASE WHEN proc.icd_version = 9 
            THEN 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-procedure-icd9' 
            ELSE 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-procedure-icd10' 
        END AS proc_ICD_SYSTEM
  
        -- reference uuids
        , uuid_v5(ns_procedure.uuid, proc.hadm_id || '-' || proc.seq_num || '-' || proc.icd_code) AS uuid_PROCEDURE_ID
        , uuid_v5(ns_patient.uuid, CAST(proc.subject_id AS VARCHAR)) AS uuid_SUBJECT_ID
        , uuid_v5(ns_encounter.uuid, CAST(proc.hadm_id AS VARCHAR)) AS uuid_HADM_ID
    FROM
        mimiciv_hosp.procedures_icd proc
        LEFT JOIN mimiciv_hosp.d_icd_procedures icd
            ON proc.icd_code = icd.icd_code
            AND proc.icd_version = icd.icd_version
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
