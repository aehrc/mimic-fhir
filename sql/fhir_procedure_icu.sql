-- Purpose: Generate a FHIR Procedure for each row in procedureevents
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

CREATE OR REPLACE TABLE mimic_fhir.procedure_icu AS
WITH fhir_procedure_icu AS (
    SELECT
        pe.ordercategoryname AS pe_ORDERCATEGORYNAME
        , CAST(pe.itemid AS VARCHAR) AS pe_ITEMID
        , pe.starttime AS pe_STARTTIME
        , pe.endtime AS pe_ENDTIME
        , TRIM(REGEXP_REPLACE(pe.location, '\s+', ' ', 'g')) AS pe_LOCATION
        , di.label AS di_LABEL
        , map_status.fhir_status AS fhir_STATUS
  
        -- refernce uuids
        , uuid_v5(ns_procedure_icu.uuid, pe.stay_id || '-' || pe.orderid || '-' || pe.itemid) AS uuid_PROCEDUREEVENT
        , uuid_v5(ns_patient.uuid, CAST(pe.subject_id AS VARCHAR)) AS uuid_SUBJECT_ID
        , uuid_v5(ns_encounter_icu.uuid, CAST(pe.stay_id AS VARCHAR)) AS uuid_STAY_ID
    FROM
        mimiciv_icu.procedureevents pe
        LEFT JOIN mimiciv_icu.d_items di
            ON pe.itemid = di.itemid
        LEFT JOIN fhir_etl.map_status_procedure_icu map_status
            ON pe.statusdescription = map_status.mimic_status
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter_icu
            ON ns_encounter_icu.name = 'EncounterICU'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_procedure_icu
            ON ns_procedure_icu.name = 'ProcedureICU'
)
SELECT 
    {
        'resourceType': 'Procedure'
        , 'id': uuid_PROCEDUREEVENT
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-procedure-icu'
            ]
        }
        , 'status': fhir_STATUS
        , 'category': {
            'coding': [{
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-procedure-category'  
                , 'code': pe_ORDERCATEGORYNAME
            }]
        }
        -- Procedure item codes
        , 'code': {
            'coding': [{
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-d-items'  
                , 'code': pe_ITEMID
                , 'display': di_LABEL
            }]
        }
        -- Body location where procedure was applied  
        , 'bodySite':
            CASE WHEN pe_LOCATION IS NOT NULL THEN
                [{
                    'coding': [{
                        'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-bodysite'
                        , 'code': pe_LOCATION
                    }]
                }]
            ELSE NULL END
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'encounter': {'reference': 'Encounter/' || uuid_STAY_ID}
        , 'performedPeriod': {
            'start': pe_STARTTIME
            , 'end': pe_ENDTIME
        }
    } AS fhir
FROM
    fhir_procedure_icu;
