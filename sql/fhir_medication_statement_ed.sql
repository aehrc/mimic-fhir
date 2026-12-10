-- Purpose: Generate a FHIR MedicationStatementresource for each row in medrecon 
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

-- The codings of a medication statement: the GSN coding, then the NDC coding
-- if the NDC is not '0', then the ETC codings. There are no codings at all
-- (NULL) when the GSN is '0' or NULL. The NDC has the system
-- http://hl7.org/fhir/sid/ndc and its hyphenated 10-digit form (med_NDC10) when
-- fhir_etl.map_ndc has it, otherwise the 11-digit form under mimic-medication-ndc
-- (kind-lab/mimic-fhir#131).
CREATE OR REPLACE MACRO fhir_etl.fn_med_statement(med_GSN, med_NDC, med_NDC10, med_ETC_CODES) AS
    CASE WHEN med_GSN != '0' THEN
        list_concat(
            [{
                'code': med_GSN
                , 'display': CAST(NULL AS VARCHAR)
                , 'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-gsn'
            }]
            , CASE WHEN med_NDC != '0' THEN
                [{
                    'code': COALESCE(med_NDC10, med_NDC)
                    , 'display': CAST(NULL AS VARCHAR)
                    , 'system': CASE WHEN med_NDC10 IS NOT NULL
                        THEN 'http://hl7.org/fhir/sid/ndc'
                        ELSE 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-ndc'
                    END
                }]
            ELSE [] END
            , COALESCE(med_ETC_CODES, [])
        )
    END;

CREATE OR REPLACE TABLE mimic_fhir.medication_statement_ed AS
WITH fhir_medication_statement_ed AS (
    SELECT 
        -- unique id for medication statement needs name, gsn, and ndc since gsn/ndc = 0 if missing. 
        -- And the same med name can have different gsn/ndc entries 
        gsn AS med_GSN
        , ndc AS med_NDC
        , med.name AS med_NAME
        , list(
            {
                'code': cs_medication_etc.code
                , 'display': cs_medication_etc.display
                , 'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-etc'                
            }
            ORDER BY med.etc_rn, cs_medication_etc.code
        ) FILTER (WHERE cs_medication_etc.code IS NOT NULL) AS med_ETC_CODES
        
        , med.charttime AS med_CHARTTIME
        
        -- reference uuids
        , uuid_v5(ns_medication_statement.uuid, stay_id || '-' || charttime || '-' || med.name || '-' || gsn || '-' || ndc) AS uuid_MEDICATION_STATEMENT
        , uuid_v5(ns_patient.uuid, CAST(MAX(med.subject_id) AS VARCHAR)) AS uuid_SUBJECT_ID
        , uuid_v5(ns_encounter.uuid, CAST(med.stay_id AS VARCHAR)) AS uuid_STAY_ID
    FROM 
        mimiciv_ed.medrecon med
        INNER JOIN mimiciv_hosp.patients pat
            ON med.subject_id = pat.subject_id

        -- code system

        LEFT OUTER JOIN fhir_trm.cs_medication_etc AS cs_medication_etc
            ON TRIM(med.etccode) = cs_medication_etc.code

        -- UUID namespaces
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter
            ON ns_encounter.name = 'EncounterED'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_medication_statement
            ON ns_medication_statement.name = 'MedicationStatementED'
    GROUP BY 
        stay_id
        , charttime
        , med.name
        , gsn
        , ndc
         -- uuid cannot be maxed... so need to GROUP 
        , ns_medication_statement.uuid
        , ns_patient.uuid
        , ns_encounter.uuid
) 
SELECT
    {
        'resourceType': 'MedicationStatement'
        , 'id': uuid_MEDICATION_STATEMENT
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-medication-statement-ed'
            ]
         } 
        , 'status': 'unknown' -- UNKNOWN, NOT stated IN MIMIC
        -- The PostgreSQL version wrote only the text when med_ETC_CODES = '[null]',
        -- which STRING_AGG could never produce, so the coding was always taken
        -- from fn_med_statement.
        , 'medicationCodeableConcept': 
            {
                'text': med_NAME
                , 'coding': fhir_etl.fn_med_statement(med_GSN, med_NDC, ndc.ndc10, med_ETC_CODES)
            }
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'context': {'reference': 'Encounter/' || uuid_STAY_ID} 
        , 'dateAsserted': med_CHARTTIME
    } AS fhir  
FROM 
    fhir_medication_statement_ed
    LEFT JOIN fhir_etl.map_ndc ndc
        ON med_NDC = ndc.ndc11;
