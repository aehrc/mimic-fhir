-- Generate the microbiology specimen, just maps to base fhir Specimen resource
-- There are overlapping ids used in micro and labs but hold different info (ie with different subjects)
-- To deal with this separate namespaces will be used to differentiate micro and lab ids
CREATE OR REPLACE TABLE mimic_fhir.specimen AS
WITH fhir_specimen AS (
    SELECT
        CAST(mi.micro_specimen_id AS VARCHAR)  AS mi_MICRO_SPECIMEN_ID
        , MAX(mi.charttime) AS mi_CHARTTIME
        , CAST(MAX(spec_itemid) AS VARCHAR) AS mi_SPEC_ITEMID
        , MAX(spec_type_desc) AS mi_SPEC_TYPE_DESC

        , uuid_v5(ns_specimen.uuid, CAST(mi.micro_specimen_id AS VARCHAR)) AS uuid_SPECIMEN
        , uuid_v5(ns_patient.uuid, CAST(MAX(mi.subject_id) AS VARCHAR)) as uuid_SUBJECT_ID
    FROM
        mimiciv_hosp.microbiologyevents mi
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_specimen
            ON ns_specimen.name = 'SpecimenMicro'
    GROUP BY
        micro_specimen_id
        , ns_specimen.uuid
        , ns_patient.uuid
)
SELECT
    {
        'resourceType': 'Specimen'
        , 'id': uuid_SPECIMEN
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-specimen'
            ]
        }
        , 'identifier': [{
            'value': mi_MICRO_SPECIMEN_ID
            , 'system': 'http://mimic.mit.edu/fhir/mimic/identifier/specimen-micro'
        }]
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'collection':
            CASE WHEN mi_CHARTTIME IS NOT NULL
                THEN {'collectedDateTime': mi_CHARTTIME}
            ELSE NULL END
        , 'type': CASE WHEN mi_SPEC_TYPE_DESC IS NOT NULL AND mi_SPEC_TYPE_DESC != '' THEN
            {
                'coding': [{
                    'code': mi_SPEC_ITEMID
                    , 'display': mi_SPEC_TYPE_DESC
                    , 'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-spec-type-desc'
                }]
            }
        ELSE NULL END
    } AS fhir
FROM
    fhir_specimen;
