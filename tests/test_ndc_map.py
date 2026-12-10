"""Tests for the NDC lookup builder in scripts/build_ndc_map.py.

Author: John Grimes
"""

import importlib.util
import sys
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parent.parent / "scripts" / "build_ndc_map.py"
_spec = importlib.util.spec_from_file_location("build_ndc_map", SCRIPT)
ndc_map = importlib.util.module_from_spec(_spec)
sys.modules["build_ndc_map"] = ndc_map
_spec.loader.exec_module(ndc_map)


# A trimmed copy of the response from
# https://rxnav.nlm.nih.gov/REST/ndcproperties.json?id=00143176901&ndcstatus=all
RXNAV_FOUND = {
    "ndcPropertyList": {
        "ndcProperty": [
            {
                "ndcItem": "00143176901",
                "ndc9": "0143-1769",
                "ndc10": "0143-1769-01",
                "rxcui": "314055",
                "splSetIdItem": "f0b9b320-0bf8-4342-b654-135ccb6755c2",
                "packagingList": {"packaging": ["100 TABLET in 1 BOTTLE, PLASTIC (0143-1769-01)"]},
                "source": "Hybrid",
            }
        ]
    }
}

# RxNav returns an empty object for an NDC it does not know.
RXNAV_NOT_FOUND = {}


class TestIsNdc11:
    def test_accepts_eleven_digits(self):
        assert ndc_map.is_ndc11("00143176901")

    @pytest.mark.parametrize(
        "value",
        [
            "0",
            "00000000000",
            "0143-1769-01",
            "0143176901",
            "001431769011",
            "0014317690a",
            " 00143176901",
            "",
            None,
        ],
    )
    def test_rejects_non_ndc_values(self, value):
        assert not ndc_map.is_ndc11(value)


class TestUnpaddingCandidates:
    def test_four_four_two_needs_leading_zero(self):
        assert ndc_map.unpadding_candidates("00143176911") == ["0143-1769-11"]

    def test_five_three_two_needs_zero_in_product(self):
        assert ndc_map.unpadding_candidates("12345067819") == ["12345-678-19"]

    def test_five_four_one_needs_zero_in_package(self):
        assert ndc_map.unpadding_candidates("12345678901") == ["12345-6789-1"]

    def test_all_three_possible(self):
        assert ndc_map.unpadding_candidates("01234056704") == [
            "1234-0567-04",
            "01234-567-04",
            "01234-0567-4",
        ]

    def test_none_possible(self):
        assert ndc_map.unpadding_candidates("12345678912") == []

    @pytest.mark.parametrize(
        "ndc10",
        ["0143-1769-01", "12345-678-19", "12345-6789-1", "99999-0000-0"],
    )
    def test_every_candidate_pads_back(self, ndc10):
        ndc11 = ndc_map.pad(ndc10)
        assert len(ndc11) == 11
        assert ndc10 in ndc_map.unpadding_candidates(ndc11)


class TestPad:
    @pytest.mark.parametrize(
        ("ndc10", "ndc11"),
        [
            ("0143-1769-01", "00143176901"),
            ("12345-678-19", "12345067819"),
            ("12345-6789-1", "12345678901"),
        ],
    )
    def test_pads_to_five_four_two(self, ndc10, ndc11):
        assert ndc_map.pad(ndc10) == ndc11

    @pytest.mark.parametrize("value", ["01431769-01", "0143-17690-1", "1-2-3"])
    def test_rejects_invalid_layouts(self, value):
        with pytest.raises(ValueError):
            ndc_map.pad(value)


class TestParseRxnav:
    def test_returns_ndc10_for_matching_item(self):
        assert ndc_map.parse_ndc_properties(RXNAV_FOUND, "00143176901") == ("0143-1769-01")

    def test_returns_none_for_unknown_ndc(self):
        assert ndc_map.parse_ndc_properties(RXNAV_NOT_FOUND, "99999999999") is None

    def test_ignores_items_for_other_ndcs(self):
        assert ndc_map.parse_ndc_properties(RXNAV_FOUND, "00143176902") is None

    def test_repeated_items_with_same_ndc10(self):
        item = RXNAV_FOUND["ndcPropertyList"]["ndcProperty"][0]
        payload = {"ndcPropertyList": {"ndcProperty": [item, {**item, "rxcui": "1"}]}}
        assert ndc_map.parse_ndc_properties(payload, "00143176901") == ("0143-1769-01")

    def test_conflicting_ndc10_is_not_trusted(self):
        item = RXNAV_FOUND["ndcPropertyList"]["ndcProperty"][0]
        payload = {"ndcPropertyList": {"ndcProperty": [item, {**item, "ndc10": "00143-176-01"}]}}
        assert ndc_map.parse_ndc_properties(payload, "00143176901") is None

    def test_ndc10_that_does_not_pad_back_is_not_trusted(self):
        item = RXNAV_FOUND["ndcPropertyList"]["ndcProperty"][0]
        payload = {"ndcPropertyList": {"ndcProperty": [{**item, "ndc10": "0143-1769-02"}]}}
        assert ndc_map.parse_ndc_properties(payload, "00143176901") is None

    def test_missing_ndc10_is_not_trusted(self):
        item = dict(RXNAV_FOUND["ndcPropertyList"]["ndcProperty"][0])
        del item["ndc10"]
        payload = {"ndcPropertyList": {"ndcProperty": [item]}}
        assert ndc_map.parse_ndc_properties(payload, "00143176901") is None

    def test_unknown_placeholder_is_ignored(self):
        # RxNav reports "UNKNOWN" in ndc10 for items from RxNorm alone.
        item = RXNAV_FOUND["ndcPropertyList"]["ndcProperty"][0]
        unknown = {**item, "ndc10": "UNKNOWN", "source": "RXNORM"}
        payload = {"ndcPropertyList": {"ndcProperty": [unknown, item, unknown]}}
        assert ndc_map.parse_ndc_properties(payload, "00143176901") == ("0143-1769-01")

    def test_only_unknown_placeholders_is_not_resolved(self):
        item = RXNAV_FOUND["ndcPropertyList"]["ndcProperty"][0]
        unknown = {**item, "ndc10": "UNKNOWN", "source": "RXNORM"}
        payload = {"ndcPropertyList": {"ndcProperty": [unknown, unknown]}}
        assert ndc_map.parse_ndc_properties(payload, "00143176901") is None


class TestLabelerLengths:
    def test_learns_lengths_from_resolved_ndcs(self):
        resolved = {
            "00143176901": "0143-1769-01",
            "12345067809": "12345-678-09",
        }
        assert ndc_map.labeler_lengths(resolved) == {"00143": 4, "12345": 5}

    def test_drops_prefixes_with_conflicting_lengths(self):
        resolved = {
            "01234056704": "1234-0567-04",
            "01234567804": "01234-5678-4",
            "00143176901": "0143-1769-01",
        }
        assert ndc_map.labeler_lengths(resolved) == {"00143": 4}


class TestDerive:
    def test_single_candidate_rule(self):
        assert ndc_map.derive("00143176911", {}) == ("0143-1769-11", "single")

    def test_ambiguous_without_labeler_is_unresolved(self):
        assert ndc_map.derive("00143076901", {}) is None

    def test_labeler_rule_for_four_digit_labeler(self):
        # All three layouts are possible from the digits alone.
        assert ndc_map.derive("00143076901", {"00143": 4}) == (
            "0143-0769-01",
            "labeler",
        )

    def test_labeler_rule_for_five_digit_labeler(self):
        # 4-4-2 and 5-4-1 are both possible; a 5-digit labeler leaves 5-4-1.
        assert ndc_map.derive("01234567800", {"01234": 5}) == (
            "01234-5678-0",
            "labeler",
        )

    def test_five_digit_labeler_with_two_layouts_is_unresolved(self):
        assert ndc_map.derive("12345067800", {"12345": 5}) is None

    def test_no_candidates_is_unresolved(self):
        assert ndc_map.derive("12345678912", {"12345": 5}) is None

    def test_single_candidate_takes_precedence_over_labeler(self):
        assert ndc_map.derive("00143176911", {"00143": 4}) == (
            "0143-1769-11",
            "single",
        )


class TestResolve:
    def test_combines_rxnav_and_derived(self):
        rxnav = {
            "00143176901": "0143-1769-01",
            "00143076901": None,
            "12345678901": None,
            "12345067800": None,
        }
        rows, counts = ndc_map.resolve(rxnav)
        assert rows == [
            ("00143076901", "0143-0769-01", "derived"),
            ("00143176901", "0143-1769-01", "rxnav"),
            ("12345678901", "12345-6789-1", "derived"),
        ]
        assert counts == {"rxnav": 1, "single": 1, "labeler": 1, "unresolved": 1}


class TestCheckRows:
    def test_accepts_valid_rows(self):
        ndc_map.check_rows([("00143176901", "0143-1769-01", "rxnav")])

    def test_rejects_rows_that_do_not_pad_back(self):
        with pytest.raises(AssertionError):
            ndc_map.check_rows([("00143176902", "0143-1769-01", "rxnav")])

    def test_rejects_duplicates(self):
        row = ("00143176901", "0143-1769-01", "rxnav")
        with pytest.raises(AssertionError):
            ndc_map.check_rows([row, row])
