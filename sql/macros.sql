-- Macros used by the resource queries.
--
-- Author: John Grimes

CREATE SCHEMA IF NOT EXISTS fhir_etl;
CREATE SCHEMA IF NOT EXISTS fhir_trm;
CREATE SCHEMA IF NOT EXISTS mimic_fhir;

-- A version 5 UUID (RFC 4122), as produced by uuid_generate_v5 in PostgreSQL's
-- uuid-ossp extension: the SHA-1 hash of the namespace bytes followed by the
-- name, with the version and variant bits set. Both arguments and the result
-- are VARCHAR. The result is NULL if either argument is NULL.
CREATE OR REPLACE MACRO uuid_v5_format(hash) AS
    substr(hash, 1, 8) || '-' || substr(hash, 9, 4) || '-5' || substr(hash, 14, 3) || '-'
    || format('{:x}', (('0x' || substr(hash, 17, 1))::INTEGER & 3) | 8)
    || substr(hash, 18, 3) || '-' || substr(hash, 21, 12);

CREATE OR REPLACE MACRO uuid_v5(namespace, name) AS
    uuid_v5_format(sha1(from_hex(replace(namespace, '-', '')) || encode(name)));

-- The RFC 4122 namespace for ISO OIDs (uuid_ns_oid in uuid-ossp).
CREATE OR REPLACE MACRO uuid_ns_oid() AS '6ba7b812-9dad-11d1-80b4-00c04fd430c8';

-- The text of a number in the form that FHIR and JSON require. MIMIC-IV numbers
-- are loaded as text so that their precision is kept. Most are already valid
-- (e.g. "7.40"). The forms that PostgreSQL accepted but JSON does not (a
-- leading "+", a missing digit before or after the point, and leading zeros)
-- are rewritten, and anything else is an error.
CREATE OR REPLACE MACRO fhir_decimal_text(x) AS
    CASE
        WHEN regexp_full_match(x, '-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?') THEN x
        WHEN regexp_full_match(x, '\s*[+-]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][+-]?[0-9]+)?\s*') THEN
            regexp_replace(
                regexp_replace(
                    regexp_replace(
                        regexp_replace(trim(x), '^\+', ''),
                        '^(-?)0+([0-9])', '\1\2'),
                    '^(-?)\.', '\10.'),
                '\.([eE]|$)', '\1')
        ELSE error('Not a decimal: ' || x)
    END;

-- A FHIR decimal. The value can be text or any numeric type. Decimal elements
-- are represented as a struct with a single "__decimal" field so that the
-- writers can tell them apart from strings: NDJSON writes the text as a JSON
-- number, and Parquet on FHIR writes it as a string with a numeric annotation.
CREATE OR REPLACE MACRO fhir_decimal(x) AS
    CASE WHEN x IS NULL THEN NULL
    ELSE {'__decimal': fhir_decimal_text(CAST(x AS VARCHAR))} END;

-- Codes of the standard code systems (kind-lab/mimic-profiles#31). MIMIC-IV
-- records ICD codes without the decimal point, and HL7 Terminology requires
-- them with it ("ICD codes SHALL be represented with the period included",
-- https://terminology.hl7.org/ICD.html).

-- A code with a decimal point inserted after the first n characters, with any
-- surrounding spaces removed. A code of n characters or fewer has nothing
-- after the point, so it is left without one.
CREATE OR REPLACE MACRO icd_insert_point(code, n) AS
    CASE WHEN length(trim(code)) > n
        THEN left(trim(code), n) || '.' || substr(trim(code), n + 1)
        ELSE trim(code)
    END;

-- An ICD-9-CM diagnosis code. The point follows the third character (401.9,
-- V46.2), or the fourth in the E codes for external causes (E880.9).
CREATE OR REPLACE MACRO icd9_diagnosis_code(code) AS
    icd_insert_point(code, CASE WHEN starts_with(trim(code), 'E') THEN 4 ELSE 3 END);

-- An ICD-9-CM procedure code (volume 3), in which the point follows the second
-- character (38.93).
CREATE OR REPLACE MACRO icd9_procedure_code(code) AS icd_insert_point(code, 2);

-- An ICD-10-CM code, in which the point follows the third character (A02.1).
-- ICD-10-PCS codes have no point and are used as MIMIC-IV records them.
CREATE OR REPLACE MACRO icd10_cm_code(code) AS icd_insert_point(code, 3);

-- The system of a code in hcpcsevents, which holds both HCPCS Level I (CPT)
-- and HCPCS Level II codes. CPT codes are five digits (Category I), or four
-- digits followed by F (Category II), T (Category III), U (Proprietary
-- Laboratory Analyses) or M (Administrative MAAA), as described in
-- https://terminology.hl7.org/CPT.html. HCPCS Level II codes are a letter
-- followed by four digits, as described in the CMS HCPCS Level II coding
-- procedures. Anything else is an error.
CREATE OR REPLACE MACRO hcpcs_system(code) AS
    CASE
        WHEN code IS NULL THEN NULL
        WHEN regexp_full_match(code, '[0-9]{5}|[0-9]{4}[FTUM]')
            THEN 'http://www.ama-assn.org/go/cpt'
        WHEN regexp_full_match(code, '[A-Z][0-9]{4}')
            THEN 'http://www.cms.gov/Medicare/Coding/HCPCSReleaseCodeSets'
        ELSE error('Not a CPT or HCPCS Level II code: ' || code)
    END;
