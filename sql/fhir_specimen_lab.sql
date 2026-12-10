-- Lab specimen
CREATE OR REPLACE TABLE mimic_fhir.specimen_lab AS
WITH lab AS (
    SELECT
        lab.specimen_id
        , MAX(lab.itemid) AS itemid
        , MAX(lab.subject_id) AS subject_id
        , MAX(lab.charttime) AS charttime
    FROM
        mimiciv_hosp.labevents lab
    GROUP BY
        specimen_id
)
, fhir_specimen_lab AS (
    SELECT
        CAST(lab.specimen_id AS VARCHAR) AS lab_SPECIMEN_ID
        , lab.charttime AS lab_CHARTTIME
        , dlab.fluid AS dlab_FLUID

        , uuid_v5(ns_specimen.uuid, CAST(lab.specimen_id AS VARCHAR)) AS uuid_SPECIMEN
        , uuid_v5(ns_patient.uuid, CAST(lab.subject_id AS VARCHAR)) as uuid_SUBJECT_ID
    FROM
        lab
        LEFT JOIN mimiciv_hosp.d_labitems dlab
            ON lab.itemid = dlab.itemid
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_specimen
            ON ns_specimen.name = 'SpecimenLab'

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
            'value': lab_SPECIMEN_ID
            , 'system': 'http://mimic.mit.edu/fhir/mimic/identifier/specimen-lab'
        }]
        , 'type': {
            'coding': [{
                'code': dlab_FLUID
                , 'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-lab-fluid'
            }]
        }
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'collection': {
            'collectedDateTime': lab_CHARTTIME
        }
    } AS fhir
FROM
    fhir_specimen_lab;
