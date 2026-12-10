-- Loads the MIMIC-IV and MIMIC-IV-ED csv.gz files into tables.
--
-- The column names, order and types follow the PostgreSQL DDL in
-- MIT-LCP/mimic-code (mimic-iv/buildmimic/postgres/create.sql and
-- mimic-iv-ed/buildmimic/postgres/create.sql), with one difference: NUMERIC,
-- DOUBLE PRECISION and REAL columns are loaded as VARCHAR. FHIR decimals carry
-- their precision, so the text of each number is kept as it appears in the
-- source file (e.g. "7.40") and is only cast where the SQL does arithmetic.
--
-- The CSV options reproduce PostgreSQL's "CSV HEADER NULL ''" dialect: a doubled
-- quote is a literal quote, an unquoted empty field is NULL and a quoted empty
-- field is an empty string.
--
-- The variables mimic_iv_dir and mimic_iv_ed_dir are set by the build.
--
-- Author: John Grimes

CREATE SCHEMA IF NOT EXISTS mimiciv_hosp;
CREATE SCHEMA IF NOT EXISTS mimiciv_icu;
CREATE SCHEMA IF NOT EXISTS mimiciv_ed;

CREATE OR REPLACE TABLE mimiciv_hosp.admissions AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/admissions.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id           : 'INTEGER',
        hadm_id              : 'INTEGER',
        admittime            : 'TIMESTAMP',
        dischtime            : 'TIMESTAMP',
        deathtime            : 'TIMESTAMP',
        admission_type       : 'VARCHAR',
        admit_provider_id    : 'VARCHAR',
        admission_location   : 'VARCHAR',
        discharge_location   : 'VARCHAR',
        insurance            : 'VARCHAR',
        language             : 'VARCHAR',
        marital_status       : 'VARCHAR',
        race                 : 'VARCHAR',
        edregtime            : 'TIMESTAMP',
        edouttime            : 'TIMESTAMP',
        hospital_expire_flag : 'SMALLINT'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.d_hcpcs AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/d_hcpcs.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        code              : 'VARCHAR',
        category          : 'SMALLINT',
        long_description  : 'VARCHAR',
        short_description : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.diagnoses_icd AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/diagnoses_icd.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id  : 'INTEGER',
        hadm_id     : 'INTEGER',
        seq_num     : 'INTEGER',
        icd_code    : 'VARCHAR',
        icd_version : 'SMALLINT'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.d_icd_diagnoses AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/d_icd_diagnoses.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        icd_code    : 'VARCHAR',
        icd_version : 'SMALLINT',
        long_title  : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.d_icd_procedures AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/d_icd_procedures.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        icd_code    : 'VARCHAR',
        icd_version : 'SMALLINT',
        long_title  : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.d_labitems AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/d_labitems.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        itemid   : 'INTEGER',
        label    : 'VARCHAR',
        fluid    : 'VARCHAR',
        category : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.drgcodes AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/drgcodes.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id    : 'INTEGER',
        hadm_id       : 'INTEGER',
        drg_type      : 'VARCHAR',
        drg_code      : 'VARCHAR',
        description   : 'VARCHAR',
        drg_severity  : 'SMALLINT',
        drg_mortality : 'SMALLINT'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.emar_detail AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/emar_detail.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id                           : 'INTEGER',
        emar_id                              : 'VARCHAR',
        emar_seq                             : 'INTEGER',
        parent_field_ordinal                 : 'VARCHAR',
        administration_type                  : 'VARCHAR',
        pharmacy_id                          : 'INTEGER',
        barcode_type                         : 'VARCHAR',
        reason_for_no_barcode                : 'VARCHAR',
        complete_dose_not_given              : 'VARCHAR',
        dose_due                             : 'VARCHAR',
        dose_due_unit                        : 'VARCHAR',
        dose_given                           : 'VARCHAR',
        dose_given_unit                      : 'VARCHAR',
        will_remainder_of_dose_be_given      : 'VARCHAR',
        product_amount_given                 : 'VARCHAR',
        product_unit                         : 'VARCHAR',
        product_code                         : 'VARCHAR',
        product_description                  : 'VARCHAR',
        product_description_other            : 'VARCHAR',
        prior_infusion_rate                  : 'VARCHAR',
        infusion_rate                        : 'VARCHAR',
        infusion_rate_adjustment             : 'VARCHAR',
        infusion_rate_adjustment_amount      : 'VARCHAR',
        infusion_rate_unit                   : 'VARCHAR',
        route                                : 'VARCHAR',
        infusion_complete                    : 'VARCHAR',
        completion_interval                  : 'VARCHAR',
        new_iv_bag_hung                      : 'VARCHAR',
        continued_infusion_in_other_location : 'VARCHAR',
        restart_interval                     : 'VARCHAR',
        side                                 : 'VARCHAR',
        site                                 : 'VARCHAR',
        non_formulary_visual_verification    : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.emar AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/emar.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id        : 'INTEGER',
        hadm_id           : 'INTEGER',
        emar_id           : 'VARCHAR',
        emar_seq          : 'INTEGER',
        poe_id            : 'VARCHAR',
        pharmacy_id       : 'INTEGER',
        enter_provider_id : 'VARCHAR',
        charttime         : 'TIMESTAMP',
        medication        : 'VARCHAR',
        event_txt         : 'VARCHAR',
        scheduletime      : 'TIMESTAMP',
        storetime         : 'TIMESTAMP'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.hcpcsevents AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/hcpcsevents.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id        : 'INTEGER',
        hadm_id           : 'INTEGER',
        chartdate         : 'DATE',
        hcpcs_cd          : 'VARCHAR',
        seq_num           : 'INTEGER',
        short_description : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.labevents AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/labevents.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        labevent_id       : 'INTEGER',
        subject_id        : 'INTEGER',
        hadm_id           : 'INTEGER',
        specimen_id       : 'INTEGER',
        itemid            : 'INTEGER',
        order_provider_id : 'VARCHAR',
        charttime         : 'TIMESTAMP',
        storetime         : 'TIMESTAMP',
        value             : 'VARCHAR',
        valuenum          : 'VARCHAR',
        valueuom          : 'VARCHAR',
        ref_range_lower   : 'VARCHAR',
        ref_range_upper   : 'VARCHAR',
        flag              : 'VARCHAR',
        priority          : 'VARCHAR',
        comments          : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.microbiologyevents AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/microbiologyevents.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        microevent_id       : 'INTEGER',
        subject_id          : 'INTEGER',
        hadm_id             : 'INTEGER',
        micro_specimen_id   : 'INTEGER',
        order_provider_id   : 'VARCHAR',
        chartdate           : 'TIMESTAMP',
        charttime           : 'TIMESTAMP',
        spec_itemid         : 'INTEGER',
        spec_type_desc      : 'VARCHAR',
        test_seq            : 'INTEGER',
        storedate           : 'TIMESTAMP',
        storetime           : 'TIMESTAMP',
        test_itemid         : 'INTEGER',
        test_name           : 'VARCHAR',
        org_itemid          : 'INTEGER',
        org_name            : 'VARCHAR',
        isolate_num         : 'SMALLINT',
        quantity            : 'VARCHAR',
        ab_itemid           : 'INTEGER',
        ab_name             : 'VARCHAR',
        dilution_text       : 'VARCHAR',
        dilution_comparison : 'VARCHAR',
        dilution_value      : 'VARCHAR',
        interpretation      : 'VARCHAR',
        comments            : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.omr AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/omr.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id   : 'INTEGER',
        chartdate    : 'DATE',
        seq_num      : 'INTEGER',
        result_name  : 'VARCHAR',
        result_value : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.patients AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/patients.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id        : 'INTEGER',
        gender            : 'VARCHAR',
        anchor_age        : 'SMALLINT',
        anchor_year       : 'SMALLINT',
        anchor_year_group : 'VARCHAR',
        dod               : 'DATE'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.pharmacy AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/pharmacy.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id        : 'INTEGER',
        hadm_id           : 'INTEGER',
        pharmacy_id       : 'INTEGER',
        poe_id            : 'VARCHAR',
        starttime         : 'TIMESTAMP',
        stoptime          : 'TIMESTAMP',
        medication        : 'VARCHAR',
        proc_type         : 'VARCHAR',
        status            : 'VARCHAR',
        entertime         : 'TIMESTAMP',
        verifiedtime      : 'TIMESTAMP',
        route             : 'VARCHAR',
        frequency         : 'VARCHAR',
        disp_sched        : 'VARCHAR',
        infusion_type     : 'VARCHAR',
        sliding_scale     : 'VARCHAR',
        lockout_interval  : 'VARCHAR',
        basal_rate        : 'VARCHAR',
        one_hr_max        : 'VARCHAR',
        doses_per_24_hrs  : 'VARCHAR',
        duration          : 'VARCHAR',
        duration_interval : 'VARCHAR',
        expiration_value  : 'INTEGER',
        expiration_unit   : 'VARCHAR',
        expirationdate    : 'TIMESTAMP',
        dispensation      : 'VARCHAR',
        fill_quantity     : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.poe_detail AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/poe_detail.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        poe_id      : 'VARCHAR',
        poe_seq     : 'INTEGER',
        subject_id  : 'INTEGER',
        field_name  : 'VARCHAR',
        field_value : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.poe AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/poe.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        poe_id                 : 'VARCHAR',
        poe_seq                : 'INTEGER',
        subject_id             : 'INTEGER',
        hadm_id                : 'INTEGER',
        ordertime              : 'TIMESTAMP',
        order_type             : 'VARCHAR',
        order_subtype          : 'VARCHAR',
        transaction_type       : 'VARCHAR',
        discontinue_of_poe_id  : 'VARCHAR',
        discontinued_by_poe_id : 'VARCHAR',
        order_provider_id      : 'VARCHAR',
        order_status           : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.prescriptions AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/prescriptions.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id        : 'INTEGER',
        hadm_id           : 'INTEGER',
        pharmacy_id       : 'INTEGER',
        poe_id            : 'VARCHAR',
        poe_seq           : 'INTEGER',
        order_provider_id : 'VARCHAR',
        starttime         : 'TIMESTAMP',
        stoptime          : 'TIMESTAMP',
        drug_type         : 'VARCHAR',
        drug              : 'VARCHAR',
        formulary_drug_cd : 'VARCHAR',
        gsn               : 'VARCHAR',
        ndc               : 'VARCHAR',
        prod_strength     : 'VARCHAR',
        form_rx           : 'VARCHAR',
        dose_val_rx       : 'VARCHAR',
        dose_unit_rx      : 'VARCHAR',
        form_val_disp     : 'VARCHAR',
        form_unit_disp    : 'VARCHAR',
        doses_per_24_hrs  : 'VARCHAR',
        route             : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.procedures_icd AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/procedures_icd.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id  : 'INTEGER',
        hadm_id     : 'INTEGER',
        seq_num     : 'INTEGER',
        chartdate   : 'DATE',
        icd_code    : 'VARCHAR',
        icd_version : 'SMALLINT'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.provider AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/provider.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        provider_id : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.services AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/services.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id   : 'INTEGER',
        hadm_id      : 'INTEGER',
        transfertime : 'TIMESTAMP',
        prev_service : 'VARCHAR',
        curr_service : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_hosp.transfers AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/hosp/transfers.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id  : 'INTEGER',
        hadm_id     : 'INTEGER',
        transfer_id : 'INTEGER',
        eventtype   : 'VARCHAR',
        careunit    : 'VARCHAR',
        intime      : 'TIMESTAMP',
        outtime     : 'TIMESTAMP'
    }
);

CREATE OR REPLACE TABLE mimiciv_icu.caregiver AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/icu/caregiver.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        caregiver_id : 'INTEGER'
    }
);

CREATE OR REPLACE TABLE mimiciv_icu.chartevents AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/icu/chartevents.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id   : 'INTEGER',
        hadm_id      : 'INTEGER',
        stay_id      : 'INTEGER',
        caregiver_id : 'INTEGER',
        charttime    : 'TIMESTAMP',
        storetime    : 'TIMESTAMP',
        itemid       : 'INTEGER',
        value        : 'VARCHAR',
        valuenum     : 'VARCHAR',
        valueuom     : 'VARCHAR',
        warning      : 'SMALLINT'
    }
);

CREATE OR REPLACE TABLE mimiciv_icu.datetimeevents AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/icu/datetimeevents.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id   : 'INTEGER',
        hadm_id      : 'INTEGER',
        stay_id      : 'INTEGER',
        caregiver_id : 'INTEGER',
        charttime    : 'TIMESTAMP',
        storetime    : 'TIMESTAMP',
        itemid       : 'INTEGER',
        value        : 'TIMESTAMP',
        valueuom     : 'VARCHAR',
        warning      : 'SMALLINT'
    }
);

CREATE OR REPLACE TABLE mimiciv_icu.d_items AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/icu/d_items.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        itemid          : 'INTEGER',
        label           : 'VARCHAR',
        abbreviation    : 'VARCHAR',
        linksto         : 'VARCHAR',
        category        : 'VARCHAR',
        unitname        : 'VARCHAR',
        param_type      : 'VARCHAR',
        lownormalvalue  : 'VARCHAR',
        highnormalvalue : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_icu.icustays AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/icu/icustays.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id     : 'INTEGER',
        hadm_id        : 'INTEGER',
        stay_id        : 'INTEGER',
        first_careunit : 'VARCHAR',
        last_careunit  : 'VARCHAR',
        intime         : 'TIMESTAMP',
        outtime        : 'TIMESTAMP',
        los            : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_icu.ingredientevents AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/icu/ingredientevents.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id        : 'INTEGER',
        hadm_id           : 'INTEGER',
        stay_id           : 'INTEGER',
        caregiver_id      : 'INTEGER',
        starttime         : 'TIMESTAMP',
        endtime           : 'TIMESTAMP',
        storetime         : 'TIMESTAMP',
        itemid            : 'INTEGER',
        amount            : 'VARCHAR',
        amountuom         : 'VARCHAR',
        rate              : 'VARCHAR',
        rateuom           : 'VARCHAR',
        orderid           : 'INTEGER',
        linkorderid       : 'INTEGER',
        statusdescription : 'VARCHAR',
        originalamount    : 'VARCHAR',
        originalrate      : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_icu.inputevents AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/icu/inputevents.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id                    : 'INTEGER',
        hadm_id                       : 'INTEGER',
        stay_id                       : 'INTEGER',
        caregiver_id                  : 'INTEGER',
        starttime                     : 'TIMESTAMP',
        endtime                       : 'TIMESTAMP',
        storetime                     : 'TIMESTAMP',
        itemid                        : 'INTEGER',
        amount                        : 'VARCHAR',
        amountuom                     : 'VARCHAR',
        rate                          : 'VARCHAR',
        rateuom                       : 'VARCHAR',
        orderid                       : 'INTEGER',
        linkorderid                   : 'INTEGER',
        ordercategoryname             : 'VARCHAR',
        secondaryordercategoryname    : 'VARCHAR',
        ordercomponenttypedescription : 'VARCHAR',
        ordercategorydescription      : 'VARCHAR',
        patientweight                 : 'VARCHAR',
        totalamount                   : 'VARCHAR',
        totalamountuom                : 'VARCHAR',
        isopenbag                     : 'SMALLINT',
        continueinnextdept            : 'SMALLINT',
        statusdescription             : 'VARCHAR',
        originalamount                : 'VARCHAR',
        originalrate                  : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_icu.outputevents AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/icu/outputevents.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id   : 'INTEGER',
        hadm_id      : 'INTEGER',
        stay_id      : 'INTEGER',
        caregiver_id : 'INTEGER',
        charttime    : 'TIMESTAMP',
        storetime    : 'TIMESTAMP',
        itemid       : 'INTEGER',
        value        : 'VARCHAR',
        valueuom     : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_icu.procedureevents AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_dir') || '/icu/procedureevents.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id               : 'INTEGER',
        hadm_id                  : 'INTEGER',
        stay_id                  : 'INTEGER',
        caregiver_id             : 'INTEGER',
        starttime                : 'TIMESTAMP',
        endtime                  : 'TIMESTAMP',
        storetime                : 'TIMESTAMP',
        itemid                   : 'INTEGER',
        value                    : 'VARCHAR',
        valueuom                 : 'VARCHAR',
        location                 : 'VARCHAR',
        locationcategory         : 'VARCHAR',
        orderid                  : 'INTEGER',
        linkorderid              : 'INTEGER',
        ordercategoryname        : 'VARCHAR',
        ordercategorydescription : 'VARCHAR',
        patientweight            : 'VARCHAR',
        isopenbag                : 'SMALLINT',
        continueinnextdept       : 'SMALLINT',
        statusdescription        : 'VARCHAR',
        originalamount           : 'VARCHAR',
        originalrate             : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_ed.diagnosis AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_ed_dir') || '/ed/diagnosis.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id  : 'INTEGER',
        stay_id     : 'INTEGER',
        seq_num     : 'INTEGER',
        icd_code    : 'VARCHAR',
        icd_version : 'SMALLINT',
        icd_title   : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_ed.edstays AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_ed_dir') || '/ed/edstays.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id        : 'INTEGER',
        hadm_id           : 'INTEGER',
        stay_id           : 'INTEGER',
        intime            : 'TIMESTAMP',
        outtime           : 'TIMESTAMP',
        gender            : 'VARCHAR',
        race              : 'VARCHAR',
        arrival_transport : 'VARCHAR',
        disposition       : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_ed.medrecon AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_ed_dir') || '/ed/medrecon.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id     : 'INTEGER',
        stay_id        : 'INTEGER',
        charttime      : 'TIMESTAMP',
        name           : 'VARCHAR',
        gsn            : 'VARCHAR',
        ndc            : 'VARCHAR',
        etc_rn         : 'SMALLINT',
        etccode        : 'VARCHAR',
        etcdescription : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_ed.pyxis AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_ed_dir') || '/ed/pyxis.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id : 'INTEGER',
        stay_id    : 'INTEGER',
        charttime  : 'TIMESTAMP',
        med_rn     : 'SMALLINT',
        name       : 'VARCHAR',
        gsn_rn     : 'SMALLINT',
        gsn        : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_ed.triage AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_ed_dir') || '/ed/triage.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id     : 'INTEGER',
        stay_id        : 'INTEGER',
        temperature    : 'VARCHAR',
        heartrate      : 'VARCHAR',
        resprate       : 'VARCHAR',
        o2sat          : 'VARCHAR',
        sbp            : 'VARCHAR',
        dbp            : 'VARCHAR',
        pain           : 'VARCHAR',
        acuity         : 'VARCHAR',
        chiefcomplaint : 'VARCHAR'
    }
);

CREATE OR REPLACE TABLE mimiciv_ed.vitalsign AS
SELECT * FROM read_csv(
    getvariable('mimic_iv_ed_dir') || '/ed/vitalsign.csv.gz',
    auto_detect = false, header = true, delim = ',', quote = '"', escape = '"',
    nullstr = '', allow_quoted_nulls = false,
    columns = {
        subject_id  : 'INTEGER',
        stay_id     : 'INTEGER',
        charttime   : 'TIMESTAMP',
        temperature : 'VARCHAR',
        heartrate   : 'VARCHAR',
        resprate    : 'VARCHAR',
        o2sat       : 'VARCHAR',
        sbp         : 'INTEGER',
        dbp         : 'INTEGER',
        rhythm      : 'VARCHAR',
        pain        : 'VARCHAR'
    }
);
