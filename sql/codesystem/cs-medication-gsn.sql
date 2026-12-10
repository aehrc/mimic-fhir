-- Medication GSN CodeSystem
-- Generic Sequence Number Codes will need to be mapped in future to a standard medication system (ie using rxnorm)
-- GSN codes pulled in from mimiciv_hosp.prescriptions, mimiciv_ed.medrecon and mimiciv_ed.pyxis.
-- A prescriptions row can hold several GSNs separated by spaces.
-- The display is the name that is most often recorded with the code. Where two
-- names are equally frequent, the first in alphabetical order is used.

CREATE OR REPLACE TABLE fhir_trm.cs_medication_gsn(code, display) AS
WITH mimic_gsn AS (
    SELECT unnest(string_split_regex(TRIM(gsn), '\s+')) AS gsn, drug AS name
    FROM mimiciv_hosp.prescriptions
    UNION ALL
    SELECT gsn, name FROM mimiciv_ed.medrecon
    UNION ALL
    SELECT gsn, name FROM mimiciv_ed.pyxis
), names AS (
    SELECT gsn, TRIM(REGEXP_REPLACE(name, '\s+', ' ', 'g')) AS name, count(*) AS occurrences
    FROM mimic_gsn
    WHERE
        gsn IS NOT NULL
        AND gsn != ''
        AND gsn != '0'
    GROUP BY ALL
)
SELECT
    gsn AS code
    , first(name ORDER BY occurrences DESC, name) FILTER (WHERE name IS NOT NULL AND name != '') AS display
FROM names
GROUP BY gsn;
