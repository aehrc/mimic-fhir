-- Purpose: Generate a FHIR MedicatioAdministration resource for each row in emar
-- Methods: uuid_v5 --> requires text input, some inputs cast to text to fit

CREATE OR REPLACE TABLE mimic_fhir.medication_administration AS
-- Generate the drug code for all prescriptions
-- Two sources for medication in emar, with a coding for each that is present
-- (kind-lab/mimic-fhir#131)
--    1) emar_detail.product_code, with its product_description as the text
--    2) emar.medication, which is the text when there is no product description
--    If neither is present then store as Unknown medication
-- poe.order_type is carried in category for IV therapy and TPN orders, which
-- are order types rather than medications (kind-lab/mimic-fhir#130)
WITH prescriptions AS (
    SELECT DISTINCT pharmacy_id 
    FROM mimiciv_hosp.prescriptions 
), emar_detail_unique AS (
    SELECT DISTINCT 
        emar_id
        , parent_field_ordinal
        , MAX(site) AS site
        , MAX(route) AS route
        , MAX(dose_given) AS dose_given
        , MAX(dose_given_unit) AS dose_given_unit
        , MAX(product_amount_given) AS product_amount_given
        , MAX(product_unit) AS product_unit
        , MAX(infusion_rate) AS infusion_rate
        , MAX(infusion_rate_unit) AS infusion_rate_unit
        , MAX(product_code) AS product_code
        , MAX(pharmacy_id) AS pharmacy_id
    FROM
        mimiciv_hosp.emar_detail
    GROUP BY
        emar_id
        , parent_field_ordinal
    HAVING 
        -- Select each individual dose given in the emar_detail row, skipping the summary row
        parent_field_ordinal IS NOT NULL
), emar_detail_product AS (
    -- The description of each product code of each dose, so that the text
    -- comes from a row with the chosen product code
    SELECT 
        emar_id
        , parent_field_ordinal
        , product_code
        , MAX(product_description) AS product_description
    FROM
        mimiciv_hosp.emar_detail
    WHERE
        parent_field_ordinal IS NOT NULL
        AND product_code IS NOT NULL
    GROUP BY
        emar_id
        , parent_field_ordinal
        , product_code
), fhir_medication_administration AS (
    SELECT
        em.charttime AS em_CHARTTIME
  		
        -- FHIR VALIDATOR does NOT accept leading/trailing white spaces, so trim values
        , TRIM(REGEXP_REPLACE(emd.site, '\s+', ' ', 'g')) AS emd_SITE
        , TRIM(emd.route) AS emd_ROUTE
        , TRIM(em.event_txt) AS em_EVENT_TXT 
        
        -- dose given, grab numeric value if present
        , CASE 
            WHEN emd.dose_given IN ('N', 'INI') THEN 
                fhir_decimal(emd.product_amount_given)
            WHEN regexp_matches(emd.dose_given, '^[0-9\.]+$') THEN -- ALL NUMERIC
                fhir_decimal(emd.dose_given)
            ELSE NULL -- accounts FOR 46,000 VALUES WITH FREE text      
        END AS emd_DOSE_GIVEN
        
        -- FHIR VALIDATOR fails IF ANY leading/trailing white space present
        , CASE 
            WHEN emd.dose_given IN ('N', 'INI') THEN 
                TRIM(emd.product_unit)
            WHEN regexp_matches(emd.dose_given, '^[0-9\.]+$') THEN -- ALL NUMERIC
                -- NULLIF to treat blanks strings as NULLs
                NULLIF(TRIM(emd.dose_given_unit), '')
            ELSE NULL -- accounts FOR 46,000 VALUES WITH FREE text      
        END AS emd_DOSE_GIVEN_UNIT
        
        -- store free text dose_given in text
        , CASE 
            WHEN emd.dose_given IN ('N', 'INI') THEN 
                NULL
            WHEN regexp_matches(emd.dose_given, '^[0-9\.]+$') THEN -- ALL NUMERIC
                '1'
            ELSE CONCAT('dose_given: ', emd.dose_given, emd.dose_given_unit) -- accounts FOR 46,000 VALUES WITH FREE text      
        END AS emd_DOSE_GIVEN_TEXT
        
        , emd.infusion_rate AS emd_INFUSION_RATE
        , TRIM(emd.infusion_rate_unit) AS emd_INFUSION_RATE_UNIT -- FHIR VALIDATOR fails IF ANY leading/trailing white space present
  
  		-- reference uuids
        , uuid_v5(
            ns_medication_administration.uuid, 
            emd.emar_id || '-' || emd.parent_field_ordinal
        ) AS uuid_MEDADMIN
        
        , uuid_v5(ns_patient.uuid, CAST(em.subject_id AS VARCHAR)) AS uuid_SUBJECT_ID
        , uuid_v5(ns_encounter.uuid, CAST(em.hadm_id AS VARCHAR)) AS uuid_HADM_ID
        
        , CASE 
            WHEN pr.pharmacy_id IS NOT NULL THEN
                uuid_v5(ns_medication_request.uuid, CAST(pr.pharmacy_id AS VARCHAR))
            ELSE
                uuid_v5(ns_medication_request.uuid, poe.poe_id)
        END AS uuid_MEDICATION_REQUEST
        
        
        , emd.product_code AS emd_PRODUCT_CODE
        , NULLIF(TRIM(REGEXP_REPLACE(em.medication, '\s+', ' ', 'g')), '') AS em_MEDICATION
        , TRIM(COALESCE(emp.product_description, em.medication)) AS emd_MEDICATION_TEXT
        , CASE WHEN poe.order_type IN ('TPN', 'IV therapy') THEN 
            poe.order_type
        END AS poe_ORDER_TYPE
            
        
    FROM
        emar_detail_unique emd
        LEFT JOIN emar_detail_product emp
            ON emd.emar_id = emp.emar_id
            AND emd.parent_field_ordinal = emp.parent_field_ordinal
            AND emd.product_code = emp.product_code
        LEFT JOIN mimiciv_hosp.emar em
            ON emd.emar_id = em.emar_id
        LEFT JOIN mimiciv_hosp.poe poe
            ON em.poe_id = poe.poe_id 
        LEFT JOIN prescriptions pr
            ON emd.pharmacy_id = pr.pharmacy_id
        LEFT JOIN fhir_etl.uuid_namespace ns_encounter
            ON ns_encounter.name = 'Encounter'
        LEFT JOIN fhir_etl.uuid_namespace ns_patient
            ON ns_patient.name = 'Patient'
        LEFT JOIN fhir_etl.uuid_namespace ns_medication_cd
            ON ns_medication_cd.name = 'MedicationFormularyDrugCd'
        LEFT JOIN fhir_etl.uuid_namespace ns_medication_name
            ON ns_medication_name.name = 'MedicationName'
        LEFT JOIN fhir_etl.uuid_namespace ns_medication_poe
            ON ns_medication_poe.name = 'MedicationPoeIv'
        LEFT JOIN fhir_etl.uuid_namespace ns_medication_request
            ON ns_medication_request.name = 'MedicationRequest'
        LEFT JOIN fhir_etl.uuid_namespace ns_medication_administration
            ON ns_medication_administration.name = 'MedicationAdministration'
    WHERE
        (pr.pharmacy_id IS NOT NULL
            OR em.medication IS NOT NULL 
            OR poe.order_type IN ('TPN', 'IV therapy'))
        
        
)
SELECT 
    {
        'resourceType': 'MedicationAdministration'
        , 'id': uuid_MEDADMIN
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-medication-administration'
            ]
        } 
        , 'status': 'completed' -- All medication adminstrations considered complete
        , 'category': CASE WHEN poe_ORDER_TYPE IS NOT NULL THEN {
            'coding': [{
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-poe-iv'
                , 'code': poe_ORDER_TYPE
            }]
        } ELSE NULL END
        , 'medicationCodeableConcept':
            CASE WHEN emd_PRODUCT_CODE IS NOT NULL OR em_MEDICATION IS NOT NULL THEN {
                'coding': list_filter([
                    {
                        'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-formulary-drug-cd'
                        , 'code': emd_PRODUCT_CODE
                        , 'display': CAST(NULL AS VARCHAR)
                    }
                    , {
                        'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-name'
                        , 'code': em_MEDICATION
                        , 'display': CAST(NULL AS VARCHAR)
                    }
                ], lambda v: v.code IS NOT NULL)
                , 'text': emd_MEDICATION_TEXT
            } ELSE {
                'coding': [{
                    'system': 'http://terminology.hl7.org/CodeSystem/v3-NullFlavor'
                    , 'code': 'UNK'
                    , 'display': 'unknown'
                }]
                , 'text': CAST(NULL AS VARCHAR)
            } END
        , 'request':
            CASE WHEN uuid_MEDICATION_REQUEST IS NOT NULL
                THEN  {'reference': 'MedicationRequest/' || uuid_MEDICATION_REQUEST}
            ELSE NULL END
        , 'subject': {'reference': 'Patient/' || uuid_SUBJECT_ID}
        , 'context': 
            CASE WHEN uuid_HADM_ID IS NOT NULL
                THEN {'reference': 'Encounter/' || uuid_HADM_ID} 
            ELSE NULL END
        , 'effectiveDateTime': em_CHARTTIME
        , 'dosage': CASE WHEN emd_DOSE_GIVEN IS NOT NULL OR emd_INFUSION_RATE IS NOT NULL THEN {
            'text': emd_DOSE_GIVEN_TEXT
            , 'site': 
                CASE WHEN emd_SITE IS NOT NULL THEN 
                    {
                        'coding': [{
                            'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-site'  
                            , 'code': emd_SITE
                        }]
                    }
                ELSE NULL END              
            , 'route': 
                CASE WHEN emd_ROUTE IS NOT NULL THEN 
                    {
                        'coding': [{
                            'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-route'  
                            , 'code': emd_ROUTE
                        }]
                    }
                ELSE NULL END
            , 'method': CASE WHEN em_EVENT_TXT IS NOT NULL THEN {
                'coding': [{
                    'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-method'  
                    , 'code': em_EVENT_TXT
                }]
            } ELSE NULL END
            , 'dose': 
                CASE WHEN emd_DOSE_GIVEN IS NOT NULL THEN 
                    {
                        'value': emd_DOSE_GIVEN
                        , 'unit': emd_DOSE_GIVEN_UNIT
                        , 'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-units'
                        , 'code': emd_DOSE_GIVEN_UNIT
                    }
                ELSE NULL END
            , 'rateQuantity': 
                CASE WHEN emd_INFUSION_RATE IS NOT NULL THEN 
                    {
                        'value': fhir_decimal(emd_INFUSION_RATE)
                        , 'unit': emd_INFUSION_RATE_UNIT
                        , 'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-units'
                        , 'code': emd_INFUSION_RATE_UNIT
                    }   
                ELSE NULL END
        }
        ELSE NULL END
    } AS fhir 
FROM
    fhir_medication_administration;
