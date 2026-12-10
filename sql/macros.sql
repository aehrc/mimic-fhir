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
