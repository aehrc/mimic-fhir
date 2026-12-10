-- Purpose: Generate a FHIR MedicationDispense resource for each row in pyxis 
--          Add additional information from emar/emar_detail if available
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit


CREATE OR REPLACE TABLE mimic_fhir.medication_dispense_ed AS
WITH fhir_medication_dispense_ed AS (
    SELECT 
        py.gsn AS py_GSN
        , py.name AS py_NAME
        , py.charttime AS py_CHARTTIME
        
        -- reference uuids
        , uuid_v5(ns_medication_dispense.uuid, py.stay_id || '-' || py.med_rn || '-' || py.gsn_rn) AS uuid_MEDICATION_DISPENSE
        , uuid_v5(ns_patient.uuid, CAST(py.subject_id AS VARCHAR)) AS uuid_SUBJECT_ID
        , uuid_v5(ns_encounter.uuid, CAST(py.stay_id AS VARCHAR)) AS uuid_STAY_ID
    FROM 
        mimiciv_ed.pyxis py  
        INNER JOIN mimiciv_hosp.patients pat
            ON py.subject_id = pat.subject_id
        -- UUID namespaces
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter
            ON ns_encounter.name = 'EncounterED'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_medication_dispense
            ON ns_medication_dispense.name = 'MedicationDispenseED'
) 
SELECT
    {
        'resourceType': 'MedicationDispense'
        , 'id': uuid_MEDICATION_DISPENSE
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-medication-dispense-ed'
            ]
         } 
        , 'status': 'unknown' -- assumed all complete dispense in mimic
        , 'medicationCodeableConcept': 
            CASE WHEN py_GSN IS NULL THEN
                {
                    'text': py_NAME
                    , 'coding': CAST(NULL AS STRUCT(code VARCHAR, system VARCHAR)[])
                }
            ELSE              
                {
                    'text': py_NAME
                    , 'coding': [{
                        'code': py_GSN
                        , 'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-gsn'
                    }]
                }
            END
        
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'context': {'reference': 'Encounter/' || uuid_STAY_ID}
        , 'whenHandedOver': py_CHARTTIME
    } AS fhir  
FROM 
    fhir_medication_dispense_ed;
