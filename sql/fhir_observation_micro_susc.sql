CREATE OR REPLACE TABLE mimic_fhir.observation_micro_susc AS
WITH fhir_observation_micro_susc AS (
    SELECT
        mi.micro_specimen_id  AS mi_MICRO_SPECIMEN_ID
        , CAST(mi.microevent_id AS VARCHAR) AS id_MICRO_SUSC
        , CAST(mi.ab_itemid AS VARCHAR) AS mi_AB_ITEMID
        , mi.ab_name AS mi_AB_NAME
        , mi.subject_id AS mi_SUBJECT_ID
        , mi.storetime AS mi_STORETIME
        , mi.comments AS mi_COMMENTS
        , interp.fhir_interpretation_code AS interp_FHIR_INTERPRETATION_CODE
        , interp.fhir_interpretation_display AS interp_FHIR_INTERPRETATION_DISPLAY

        -- dilution details
        , mi.dilution_value AS mi_DILUTION_VALUE
        , CASE
            WHEN TRIM(mi.dilution_comparison) = '=>' THEN '>='
            WHEN TRIM(mi.dilution_comparison) = '<=' THEN '<='
            WHEN TRIM(mi.dilution_comparison) = '=' THEN NULL -- In fhir assumed equal if no comparator
            ELSE NULL END
        AS mi_DILUTION_COMPARISON

        -- UUID references
        , uuid_v5(ns_observation_micro_susc.uuid, CAST(mi.microevent_id AS VARCHAR)) AS uuid_MICRO_SUSC
        , uuid_v5(ns_observation_micro_org.uuid, mi.test_itemid || '-' || mi.micro_specimen_id || '-' || mi.org_itemid) AS uuid_MICRO_ORG
        , uuid_v5(ns_patient.uuid, CAST(mi.subject_id AS VARCHAR)) as uuid_SUBJECT_ID
    FROM
        mimiciv_hosp.microbiologyevents mi
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_observation_micro_org
            ON ns_observation_micro_org.name = 'ObservationMicroOrg'
        LEFT JOIN fhir_etl.uuid_namespace ns_observation_micro_susc
            ON ns_observation_micro_susc.name = 'ObservationMicroSusc'
        -- mappings
        LEFT JOIN fhir_etl.map_micro_interpretation interp
            ON mi.interpretation = interp.mimic_interpretation
    WHERE
        mi.ab_itemid IS NOT NULL
)
SELECT
    {
        'resourceType': 'Observation'
        , 'id': uuid_MICRO_SUSC
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-observation-micro-susc'
            ]
        }
        , 'identifier': [{
            'value': id_MICRO_SUSC
            , 'system': 'http://mimic.mit.edu/fhir/mimic/identifier/observation-micro-susc'
        }]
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
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-microbiology-antibiotic'
                , 'code': mi_AB_ITEMID
                , 'display': mi_AB_NAME
            }]
        }
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'effectiveDateTime': mi_STORETIME
        , 'valueCodeableConcept': {
            'coding': [{
                'system': 'http://terminology.hl7.org/CodeSystem/v3-ObservationInterpretation'
                , 'code': interp_FHIR_INTERPRETATION_CODE
                , 'display': interp_FHIR_INTERPRETATION_DISPLAY
            }]
        }
        , 'derivedFrom': [{'reference': 'Observation/' || uuid_MICRO_ORG}]
        , 'note': CASE WHEN mi_COMMENTS IS NOT NULL THEN
            [{
                'text':  mi_COMMENTS
            }]
        ELSE NULL END
        , 'extension': CASE
            WHEN mi_DILUTION_COMPARISON IS NOT NULL THEN
                [{
                    'url': 'http://mimic.mit.edu/fhir/mimic/StructureDefinition/dilution-details'
                    , 'valueQuantity': {
                        'value': fhir_decimal(mi_DILUTION_VALUE)
                        , 'comparator': mi_DILUTION_COMPARISON
                     }
                }]
            -- Comparator is not present or set to '=', which gets omitted in fhir. Just store value
            WHEN mi_DILUTION_VALUE IS NOT NULL THEN
                [{
                    'url': 'http://mimic.mit.edu/fhir/mimic/StructureDefinition/dilution-details'
                    , 'valueQuantity': {
                        'value': fhir_decimal(mi_DILUTION_VALUE)
                        , 'comparator': CAST(NULL AS VARCHAR)
                     }
                }]
            ELSE NULL END
    } AS fhir
FROM
    fhir_observation_micro_susc;
