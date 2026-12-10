-- Medication formulary drug codes CodeSystem
-- Codes will need to be mapped in future to a standard medication system (ie using rxnorm)
-- The display is the name that is most often recorded with the code. The product
-- description in emar_detail is preferred, as it describes the dispensed product,
-- and the drug name in prescriptions is used for codes that have none. Where two
-- names are equally frequent, the first in alphabetical order is used.

CREATE OR REPLACE TABLE fhir_trm.cs_medication_formulary_drug_cd(code, display) AS
WITH formulary_drug_cd AS (
    SELECT formulary_drug_cd AS code, drug AS name, 2 AS preference FROM mimiciv_hosp.prescriptions p
    UNION ALL
    SELECT product_code AS code, product_description AS name, 1 AS preference FROM mimiciv_hosp.emar_detail ed
), names AS (
    SELECT code, TRIM(REGEXP_REPLACE(name, '\s+', ' ', 'g')) AS name, preference, count(*) AS occurrences
    FROM formulary_drug_cd
    WHERE
        code IS NOT NULL
        AND code != ''
    GROUP BY ALL
)
SELECT
    code
    , first(name ORDER BY preference, occurrences DESC, name) FILTER (WHERE name IS NOT NULL AND name != '') AS display
FROM names
GROUP BY code;
