-- Purpose: Generate a FHIR Organization resource for BIDMC organization
-- Method:  Organization identifiers from NPI system

-- BIDMC top level organization
CREATE OR REPLACE TABLE mimic_fhir.organization AS
SELECT
    {
        'resourceType': 'Organization'
        , 'id': uuid_v5(ns_organization.uuid, 'http://hl7.org/fhir/sid/us-npi/1194052720')
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-organization'
            ]
        }
        , 'identifier': [{
            'system': 'http://hl7.org/fhir/sid/us-npi'
            , 'value': '1194052720'
        }]
        , 'type': [{
            'coding': [{
                'system': 'http://terminology.hl7.org/CodeSystem/organization-type'
                , 'code': 'prov'
                , 'display': 'Healthcare Provider'
            }]
        }]
        , 'name': 'Beth Israel Deaconess Medical Center'
        , 'active': true
    } AS fhir
FROM fhir_etl.uuid_namespace ns_organization
WHERE name = 'Organization';
