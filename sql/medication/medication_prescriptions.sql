-- Create Medication resources from the prescriptions table. 
-- The code has a coding for each code recorded for the medication, in this order
-- (kind-lab/mimic-fhir#131):
--    1) NDC: the hyphenated 10-digit form with the system http://hl7.org/fhir/sid/ndc
--       when fhir_etl.map_ndc has it, otherwise the 11-digit form under mimic-medication-ndc
--    2) formulary_drug_cd
--    3) each GSN, in ascending order
--    4) drug
-- The text is the drug name as recorded.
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

-- Build the medication codings: one for each of ndc, formulary_drug_cd, the GSNs and drug
-- that is present. ndc10 is the hyphenated form of ndc, or NULL when it is not known.
CREATE OR REPLACE MACRO fhir_etl.fn_prescriptions_medication_code(ndc, ndc10, formulary_drug_cd, gsns, drug) AS
    list_concat(
        list_filter([
            CASE 
                WHEN ndc10 IS NOT NULL THEN
                    {
                        'system': 'http://hl7.org/fhir/sid/ndc'
                        , 'code': ndc10
                    }
                WHEN ndc IS NOT NULL AND ndc != '0' AND ndc != '' THEN
                    {
                        'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-ndc'
                        , 'code': ndc
                    }
            END
            , CASE WHEN formulary_drug_cd IS NOT NULL AND formulary_drug_cd != '' THEN
                {
                    'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-formulary-drug-cd'
                    , 'code': TRIM(REGEXP_REPLACE(formulary_drug_cd, '\s+', ' ', 'g'))
                }
            END
        ], lambda v: v IS NOT NULL)
        , list_transform(gsns, lambda gsn: {
            'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-gsn'
            , 'code': gsn
        })
        , list_filter([
            {
                'system': 'http://mimic.mit.edu/fhir/mimic/CodeSystem/mimic-medication-name'
                , 'code': NULLIF(TRIM(REGEXP_REPLACE(drug, '\s+', ' ', 'g')), '')
            }
        ], lambda v: v.code IS NOT NULL)
    );

CREATE OR REPLACE TABLE mimic_fhir.medication AS
WITH prescriptions_med AS (
    SELECT 
        CASE WHEN pr.ndc ='' OR pr.ndc ='0' THEN NULL ELSE pr.ndc END AS pr_NDC
        , pr.drug AS pr_DRUG
        , CASE WHEN pr.formulary_drug_cd = '' THEN NULL 
               ELSE pr.formulary_drug_cd 
        END AS pr_FORMULARY_DRUG_CD    
        -- The distinct GSNs of all of the rows, split on whitespace. Empty values and '0' are not GSNs.
        , list_sort(list_distinct(flatten(COALESCE(
            list(
                list_filter(
                    string_split_regex(TRIM(pr.gsn), '\s+')
                    , lambda gsn: gsn != '' AND gsn != '0'
                )
            ) FILTER (WHERE pr.gsn IS NOT NULL)
            , []
        )))) AS pr_GSNS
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
    GROUP BY pr_NDC, pr_DRUG, pr_FORMULARY_DRUG_CD, med_UUID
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
            'coding': fhir_etl.fn_prescriptions_medication_code(
                pr_NDC, ndc.ndc10, pr_FORMULARY_DRUG_CD, pr_GSNS, pr_DRUG
            )
            , 'text': TRIM(pr_DRUG)
        }   
    } AS fhir 
FROM
    prescriptions_med
    LEFT JOIN fhir_etl.map_ndc ndc
        ON pr_NDC = ndc.ndc11;
