-- Purpose: Generate FHIR MedicationAdministration resource for each row in inputevents
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

CREATE OR REPLACE TABLE mimic_fhir.medication_administration_icu AS
WITH fhir_medication_administration_icu AS (
    SELECT
        ie.starttime AS ie_STARTTIME
        , ie.endtime AS ie_ENDTIME
        , ie.ordercategoryname AS ie_ORDERCATEGORYNAME
        , ie.ordercategorydescription AS ie_ORDERCATEGORYDESCRIPTION
        , ie.amount AS ie_AMOUNT
        , TRIM(ie.amountuom) AS ie_AMOUNTUOM -- FHIR VALIDATOR fails IF ANY leading/trailing white space present
        , ie.rate AS ie_RATE
        , TRIM(ie.rateuom) AS ie_RATEUOM -- FHIR VALIDATOR fails IF ANY leading/trailing white space present
        , CAST(di.itemid AS VARCHAR) AS di_ITEMID
        , di.label AS di_LABEL

        -- reference uuids
        , uuid_v5(ns_medication_administration_icu.uuid, ie.stay_id || '-' || ie.orderid || '-' || ie.itemid) AS uuid_INPUTEVENT
        , uuid_v5(ns_patient.uuid, CAST(ie.subject_id AS VARCHAR)) AS uuid_SUBJECT_ID
        , uuid_v5(ns_encounter_icu.uuid, CAST(ie.stay_id AS VARCHAR)) AS uuid_STAY_ID
    FROM
        mimiciv_icu.inputevents ie
        LEFT JOIN mimiciv_icu.d_items di
            ON ie.itemid = di.itemid
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter_icu
            ON ns_encounter_icu.name = 'EncounterICU'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_medication_administration_icu
            ON ns_medication_administration_icu.name = 'MedicationAdministrationICU'
)
SELECT
    {
        'resourceType': 'MedicationAdministration'
        , 'id': uuid_INPUTEVENT
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-medication-administration-icu'
            ]
        }
        , 'status': 'completed'
        , 'medicationCodeableConcept': {
            'coding': [{
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-icu'
                , 'code': di_ITEMID
                , 'display': di_LABEL
            }]
        }
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'context': {'reference': 'Encounter/' || uuid_STAY_ID}
        -- An administration that took place over an interval has a period, whether
        -- or not a rate was recorded. One with the same start and end has a time.
        , 'effectivePeriod':
            CASE WHEN ie_STARTTIME IS DISTINCT FROM ie_ENDTIME THEN
                {
                    'start': ie_STARTTIME
                    , 'end': ie_ENDTIME
                }
            ELSE NULL END
        , 'effectiveDateTime':
            CASE WHEN ie_STARTTIME IS NOT DISTINCT FROM ie_ENDTIME THEN ie_ENDTIME ELSE NULL END

        -- Category represent whether it is an inpatient/outpatient event
        , 'category': {
            'coding': [{
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medadmin-category-icu'
                , 'code': ie_ORDERCATEGORYNAME
            }]
        }
        , 'dosage': {
            'method': {
                'coding': [{
                    'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-method-icu'
                    , 'code': ie_ORDERCATEGORYDESCRIPTION
                }]
            }
            , 'dose': {
                'value': fhir_decimal(ie_AMOUNT)
                , 'unit': ie_AMOUNTUOM
                , 'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-units'
                , 'code': ie_AMOUNTUOM
            }
            , 'rateQuantity':
                CASE WHEN ie_RATE IS NOT NULL THEN
                    {
                        'value': fhir_decimal(ie_RATE)
                        , 'unit': ie_RATEUOM
                        , 'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-units'
                        , 'code': ie_RATEUOM
                    }
                ELSE NULL END
        }
    } AS fhir
FROM
    fhir_medication_administration_icu;
