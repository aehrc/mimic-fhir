-- Create Medication resources from the prescriptions table. 
-- Set code based on the ordering below
--    1) NDC
--    2) formulary_drug_cd
--    3) drug
-- Grab the code if present, and move on to the next in the list if not
-- Notes:
--    Created distinct medication for every combination of drug, formulary_drug_cd, and ndc 
--    because we want to store the additional information. But we also don't want to assign 
--    values that are not true. Ie a NDC can link to multiple formulary_drug_cd, so can't just create one ndc med

-- Build the medication identifiers: one for each of ndc, formulary_drug_cd and drug that is present
CREATE OR REPLACE MACRO fhir_etl.fn_build_medication_identifier(ndc, formulary_drug_cd, drug) AS
    list_filter([
        CASE WHEN ndc IS NOT NULL AND ndc != '0' AND ndc != ''
            THEN {
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-ndc'
                , 'value': ndc
            }
            ELSE NULL
        END
        , CASE WHEN formulary_drug_cd IS NOT NULL AND formulary_drug_cd != ''
            THEN {
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-formulary-drug-cd'
                , 'value': formulary_drug_cd
            }
            ELSE NULL
        END
        -- drug name is never NULL, so just set the name here
        , CASE WHEN drug != ''
            THEN {
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-name'
                , 'value': drug
            }
            ELSE NULL
        END
    ], lambda v: v IS NOT NULL);

-- Build the medication coding from the first of ndc, formulary_drug_cd and drug that is present
CREATE OR REPLACE MACRO fhir_etl.fn_prescriptions_medication_code(ndc, formulary_drug_cd, drug) AS
    CASE
        WHEN ndc IS NOT NULL AND ndc != '0' AND ndc != '' THEN
            {
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-ndc'
                , 'code': ndc
            }
        WHEN formulary_drug_cd IS NOT NULL AND formulary_drug_cd != '' THEN
            {
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-formulary-drug-cd'
                , 'code': TRIM(REGEXP_REPLACE(formulary_drug_cd, '\s+', ' ', 'g'))
            }
        ELSE
            {
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-name'
                , 'code': TRIM(REGEXP_REPLACE(drug, '\s+', ' ', 'g'))
            }
    END;

CREATE OR REPLACE TABLE mimic_fhir.medication AS
WITH prescriptions_med AS (
    SELECT DISTINCT 
        CASE WHEN pr.ndc ='' OR pr.ndc ='0' THEN NULL ELSE pr.ndc END AS pr_NDC
        , pr.drug AS pr_DRUG
        , CASE WHEN pr.formulary_drug_cd = '' THEN NULL 
               ELSE pr.formulary_drug_cd 
        END AS pr_FORMULARY_DRUG_CD    
        , uuid_v5(ns_medication.uuid, 
            drug
            || CASE WHEN (formulary_drug_cd IS NOT NULL) AND (formulary_drug_cd != '') 
                    THEN '--' || formulary_drug_cd ELSE '' END    
            || CASE WHEN (ndc IS NOT NULL) AND (ndc !='0') AND (ndc != '') 
                    THEN '--' || ndc ELSE '' END            
        ) AS med_UUID        
    FROM 
        mimiciv_hosp.prescriptions pr
        LEFT JOIN fhir_etl.uuid_namespace ns_medication
            ON ns_medication.name = 'MedicationPrescriptions'
)
SELECT 
    {
        'resourceType': 'Medication'
        , 'id': med_UUID
        , 'meta': {
            'profile': [
                'http://mimic.mit.edu/fhir/mimic/StructureDefinition/mimic-medication'
            ]
        } 
        , 'status': 'active'
        , 'identifier': fhir_etl.fn_build_medication_identifier(pr_NDC, pr_FORMULARY_DRUG_CD, pr_DRUG)
        , 'code': {
            'coding': [
                fhir_etl.fn_prescriptions_medication_code(pr_NDC, pr_FORMULARY_DRUG_CD, pr_DRUG)
            ]
        }   
    } AS fhir 
FROM
    prescriptions_med;
