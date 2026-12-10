-- Purpose: Generate a FHIR Location resource for each distinct careunit in transfers
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

CREATE OR REPLACE TABLE mimic_fhir.location AS
WITH fhir_location AS (
    SELECT DISTINCT
        careunit AS tfr_CAREUNIT
        , uuid_v5(ns_location.uuid, careunit) AS uuid_CAREUNIT
        , uuid_v5(ns_organization.uuid, 'http://hl7.org/fhir/sid/us-npi/1194052720') AS bidmc_UUID
    FROM
        mimiciv_hosp.transfers tfr
        LEFT JOIN fhir_etl.uuid_namespace ns_location
            ON ns_location.name = 'Location'
        LEFT JOIN fhir_etl.uuid_namespace ns_organization
            ON ns_organization.name = 'Organization'
    WHERE careunit IS NOT NULL
)
SELECT
    {
        'resourceType': 'Location'
        , 'id': uuid_CAREUNIT
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-location'
            ]
        }
        , 'name': tfr_CAREUNIT
        , 'physicalType': {
            'coding': [{
                'system': 'http://terminology.hl7.org/CodeSystem/location-physical-type'
                , 'code': 'wa'
                , 'display': 'Ward'
            }]
        }
        , 'status': 'active'
        , 'managingOrganization': {'reference': 'Organization/' || bidmc_UUID}
    } AS fhir
FROM
    fhir_location;
