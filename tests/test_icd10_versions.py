"""Tests for the ICD-10 version lookup builder in scripts/build_icd10_versions.py.

Author: John Grimes
"""

import importlib.util
import sys
import zipfile
from pathlib import Path

import duckdb
import pytest

SCRIPT = Path(__file__).resolve().parent.parent / "scripts" / "build_icd10_versions.py"
_spec = importlib.util.spec_from_file_location("build_icd10_versions", SCRIPT)
icd10 = importlib.util.module_from_spec(_spec)
sys.modules["build_icd10_versions"] = icd10
_spec.loader.exec_module(icd10)

CM = "http://hl7.org/fhir/sid/icd-10-cm"
PCS = "http://www.cms.gov/Medicare/Coding/ICD10"


def order_line(number, code, valid, short, long):
    """Builds one line of a CMS/NCHS order file in its fixed-width layout."""
    return f"{number:05d} {code:<7} {1 if valid else 0} {short:<60} {long}"


CM_SAMPLE = "\r\n".join(
    [
        order_line(1, "A00", False, "Cholera", "Cholera"),
        order_line(
            2,
            "A000",
            True,
            "Cholera due to Vibrio cholerae 01, biovar cholerae",
            "Cholera due to Vibrio cholerae 01, biovar cholerae",
        ),
        order_line(
            3,
            "S72001A",
            True,
            "Fracture of unsp part of neck of right femur, init",
            "Fracture of unspecified part of neck of right femur, initial encounter for closed "
            "fracture",
        ),
    ]
)

PCS_SAMPLE = "\n".join(
    [
        order_line(
            1, "001", False, "Central Nervous System, Bypass", "Central Nervous System, Bypass"
        ),
        order_line(
            2,
            "0016070",
            True,
            "Bypass Cereb Vent to Nasophar with Autol Sub, Open",
            "Bypass Cerebral Ventricle to Nasopharynx with Autologous Tissue Substitute, "
            "Open Approach",
        ),
    ]
)


class TestParseOrderFile:
    def test_parses_valid_and_header_codes_with_long_descriptions(self):
        entries = icd10.parse_order_file(CM_SAMPLE)

        assert entries == {
            "A00": icd10.Entry(valid=False, description="Cholera"),
            "A000": icd10.Entry(
                valid=True, description="Cholera due to Vibrio cholerae 01, biovar cholerae"
            ),
            "S72001A": icd10.Entry(
                valid=True,
                description="Fracture of unspecified part of neck of right femur, initial "
                "encounter for closed fracture",
            ),
        }

    def test_parses_procedure_codes_with_unix_line_endings(self):
        entries = icd10.parse_order_file(PCS_SAMPLE + "\n")

        assert entries["001"].valid is False
        assert entries["0016070"] == icd10.Entry(
            valid=True,
            description="Bypass Cerebral Ventricle to Nasopharynx with Autologous Tissue "
            "Substitute, Open Approach",
        )

    def test_rejects_a_line_outside_the_layout(self):
        with pytest.raises(ValueError, match="line 2"):
            icd10.parse_order_file(order_line(1, "A00", False, "Cholera", "Cholera") + "\nA000")


class TestFindOrderMember:
    @pytest.mark.parametrize(
        "names, expected",
        [
            (
                ["icd10OrderFiles.pdf", "icd10cm_order_2016.txt"],
                "icd10cm_order_2016.txt",
            ),
            (
                [
                    "icd10cm-codes-2023.txt",
                    "icd10cm-order-2023.txt",
                    "icd10cm-order-addenda-2023.txt",
                ],
                "icd10cm-order-2023.txt",
            ),
            (
                [
                    "icd10cm-code-descriptions-2027/",
                    "icd10cm-code-descriptions-2027/icd10cm-order-2027.txt",
                    "icd10cm-code-descriptions-2027/icd10cm-order-addenda-2027.txt",
                ],
                "icd10cm-code-descriptions-2027/icd10cm-order-2027.txt",
            ),
            (
                [
                    "codes_addenda_2016.txt",
                    "icd10pcs_codes_2016.txt",
                    "icd10pcs_order_2016.txt",
                    "order_addenda_2016.txt",
                ],
                "icd10pcs_order_2016.txt",
            ),
            (
                [
                    "Zip File 5 2021 ICD-10-PCS Order File/icd10pcs_order_2021.txt",
                    "Zip File 5 2021 ICD-10-PCS Order File/order_addenda_2021.txt",
                ],
                "Zip File 5 2021 ICD-10-PCS Order File/icd10pcs_order_2021.txt",
            ),
        ],
    )
    def test_selects_the_order_file_from_each_archive_layout(self, names, expected):
        assert icd10.find_order_member(names) == expected

    def test_fails_when_there_is_no_order_file(self):
        with pytest.raises(ValueError, match="order file"):
            icd10.find_order_member(["icd10cm-codes-2024.txt"])


class TestReadReleaseFile:
    def test_reads_a_plain_text_order_file(self, tmp_path):
        path = tmp_path / "cm-2017.txt"
        path.write_bytes(CM_SAMPLE.encode("ascii"))

        assert icd10.read_release_file(path)["A000"].valid is True

    def test_reads_the_order_file_from_a_zip_archive(self, tmp_path):
        path = tmp_path / "pcs-2021.zip"
        with zipfile.ZipFile(path, "w") as archive:
            archive.writestr("Zip File 5/icd10pcsOrderFile.pdf", b"%PDF")
            archive.writestr("Zip File 5/order_addenda_2021.txt", b"not an order file")
            archive.writestr("Zip File 5/icd10pcs_order_2021.txt", PCS_SAMPLE)

        assert set(icd10.read_release_file(path)) == {"001", "0016070"}


def entries(valid=(), header=()):
    """Builds a parsed release from sets of valid and header codes."""
    result = {code: icd10.Entry(valid=True, description=code) for code in valid}
    result |= {code: icd10.Entry(valid=False, description=code) for code in header}
    return result


class TestEarliestVersions:
    def test_assigns_the_earliest_release_where_the_code_is_valid(self):
        releases = {
            2016: entries(valid={"A000"}, header={"E1110"}),
            2017: entries(valid={"A000", "E1110"}),
            2018: entries(valid={"A000", "E1110", "Z23"}),
        }

        assigned, unmatched = icd10.earliest_versions({"A000", "E1110", "Z23"}, releases)

        assert assigned == {"A000": 2016, "E1110": 2017, "Z23": 2018}
        assert unmatched == set()

    def test_keeps_codes_that_were_later_deleted(self):
        releases = {2016: entries(valid={"T7432"}), 2017: entries(valid={"T7432XA"})}

        assigned, _ = icd10.earliest_versions({"T7432"}, releases)

        assert assigned == {"T7432": 2016}

    def test_ignores_release_order_in_the_input(self):
        releases = {2019: entries(valid={"A000"}), 2016: entries(valid={"A000"})}

        assigned, _ = icd10.earliest_versions({"A000"}, releases)

        assert assigned == {"A000": 2016}

    def test_reports_header_and_unknown_codes_as_unmatched(self):
        releases = {2016: entries(valid={"A000"}, header={"A00"})}

        assigned, unmatched = icd10.earliest_versions({"A000", "A00", "XYZ"}, releases)

        assert assigned == {"A000": 2016}
        assert unmatched == {"A00", "XYZ"}


class TestClassifyUnmatched:
    def test_names_header_codes_with_their_releases(self):
        releases = {2016: entries(header={"A00"}), 2017: entries(header={"A00"})}

        assert icd10.classify_unmatched("A00", releases) == "header code (2016-2017)"

    def test_names_codes_that_extend_a_valid_code(self):
        releases = {2016: entries(valid={"S0000XA"})}

        assert (
            icd10.classify_unmatched("S0000XAZ", releases)
            == "valid code with extra characters (S0000XA)"
        )

    def test_names_codes_that_are_prefixes_of_valid_codes(self):
        releases = {2016: entries(valid={"S0000XA"})}

        assert icd10.classify_unmatched("S000", releases) == "truncated valid code"

    def test_names_codes_that_are_in_no_release(self):
        releases = {2016: entries(valid={"A000"})}

        assert icd10.classify_unmatched("XYZ", releases) == "not in any release"


class TestDescriptionChange:
    def test_no_change(self):
        assert icd10.description_change(["Cholera", "Cholera"]) == "unchanged"

    @pytest.mark.parametrize(
        "descriptions",
        [
            [
                "Pressure ulcer of sacral region, stage 1",
                "Pressure ulcer of sacral region, Stage 1",
            ],
            ["Sepsis, unspecified organism", "Sepsis,  unspecified organism"],
            [
                "Type 2 diabetes mellitus without complications",
                "Type 2 diabetes mellitus without complications.",
            ],
            ["Alcohol abuse, in remission", "Alcohol abuse in remission"],
        ],
    )
    def test_case_whitespace_and_punctuation_changes_are_trivial(self, descriptions):
        assert icd10.description_change(descriptions) == "trivial"

    def test_word_changes_are_substantive(self):
        assert (
            icd10.description_change(
                ["Hyperlipidemia, unspecified", "Hyperlipidemia, unspecified", "Lipidemia"]
            )
            == "substantive"
        )


class TestWriteVersions:
    def test_writes_sorted_rows_with_the_fiscal_year_as_version(self, tmp_path):
        output = tmp_path / "icd10_versions.csv"

        icd10.write_versions(output, {PCS: {"0016070": 2016}, CM: {"Z23": 2018, "A000": 2016}})

        assert output.read_text() == (
            f"system,code,version\n{CM},A000,2016\n{CM},Z23,2018\n{PCS},0016070,2016\n"
        )


class TestReadMimicCodes:
    def test_reads_trimmed_distinct_icd10_codes_only(self, tmp_path):
        path = tmp_path / "diagnoses_icd.csv"
        path.write_text(
            "subject_id,hadm_id,seq_num,icd_code,icd_version\n"
            "1,1,1,A000 ,10\n"
            "1,1,2,A000,10\n"
            "1,1,3,4019,9\n"
            "2,2,1, E1110,10\n"
        )

        codes = icd10.read_mimic_codes(duckdb.connect(), [path])

        assert codes == {"A000", "E1110"}
