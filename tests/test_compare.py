"""Tests for the comparison of two sets of NDJSON files.

Author: John Grimes
"""

import gzip
import json

import duckdb
import pytest

from mimic_fhir.compare import compare, compare_files, format_markdown


@pytest.fixture
def con():
    return duckdb.connect()


def write(path, resources, compress=False):
    """Writes resources to an NDJSON file."""
    text = "".join(json.dumps(resource) + "\n" for resource in resources)
    if compress:
        with gzip.open(path, "wt") as file:
            file.write(text)
    else:
        path.write_text(text)
    return path


def run(con, tmp_path, reference, candidate, **options):
    return compare_files(
        con,
        write(tmp_path / "reference.ndjson", reference),
        write(tmp_path / "candidate.ndjson", candidate),
        **options,
    )


def test_identical_files_have_no_differences(con, tmp_path):
    resources = [
        {"id": "a", "status": "final", "code": {"coding": [{"code": "x"}]}},
        {"id": "b", "status": "final", "code": {"coding": [{"code": "y"}]}},
    ]
    # Field order within a resource and resource order within a file are not significant.
    reordered = [dict(reversed(list(r.items()))) for r in reversed(resources)]
    report = run(con, tmp_path, resources, reordered)
    assert report["matched"] == 2
    assert report["differing"] == 0
    assert report["only_reference"] == report["only_candidate"] == 0
    assert report["paths"] == {}


def test_resources_are_matched_on_id(con, tmp_path):
    report = run(con, tmp_path, [{"id": "a"}, {"id": "b"}], [{"id": "b"}, {"id": "c"}, {"id": "d"}])
    assert (report["reference"], report["candidate"], report["matched"]) == (2, 3, 1)
    assert (report["only_reference"], report["only_candidate"]) == (1, 2)


def test_duplicate_ids_are_counted(con, tmp_path):
    report = run(con, tmp_path, [{"id": "a"}, {"id": "a"}], [{"id": "a"}])
    assert report["duplicate_ids"] == 1


def test_differences_are_counted_by_path_and_kind(con, tmp_path):
    reference = [
        {
            "id": "a",
            "status": "final",
            "note": "x",
            "code": {"coding": [{"system": "s1", "code": "1"}]},
        },
        {
            "id": "b",
            "status": "final",
            "note": "y",
            "code": {"coding": [{"system": "s1", "code": "2"}]},
        },
        {"id": "c", "status": "final", "code": {"coding": [{"system": "s1", "code": "3"}]}},
    ]
    candidate = [
        {"id": "a", "status": "amended", "code": {"coding": [{"system": "s2", "code": "1"}]}},
        {
            "id": "b",
            "status": "final",
            "note": "y",
            "code": {"coding": [{"system": "s2", "code": "2"}]},
        },
        {
            "id": "c",
            "status": "final",
            "code": {"coding": [{"system": "s2", "code": "3"}], "text": "t"},
        },
    ]
    report = run(con, tmp_path, reference, candidate)
    assert report["differing"] == 3
    assert report["paths"] == {
        "status": {"changed": 1},
        "note": {"removed": 1},
        "code.coding[].system": {"changed": 3},
        "code.text": {"added": 1},
    }


def test_numbers_are_compared_by_value(con, tmp_path):
    # 7.40 and 7.4 are the same number, as are 100 and 100.0, so they are not changes.
    reference = tmp_path / "reference.ndjson"
    candidate = tmp_path / "candidate.ndjson"
    reference.write_text(
        '{"id": "a", "value": 7.4, "count": 100}\n{"id": "b", "value": 2, "count": 1}\n'
    )
    candidate.write_text(
        '{"id": "a", "value": 7.40, "count": 100.0}\n{"id": "b", "value": 2.5, "count": 1}\n'
    )
    report = compare_files(con, reference, candidate)
    # The numbers that are written differently are reported as such, not as changes.
    assert report["paths"] == {
        "value": {"changed": 1, "reformatted": 1},
        "count": {"reformatted": 1},
    }
    assert report["differing"] == 1


def test_a_change_of_json_type_is_a_difference(con, tmp_path):
    # A string where the other side has a number (kind-lab/mimic-fhir#92).
    report = run(con, tmp_path, [{"id": "a", "value": "q12h"}], [{"id": "a", "value": 12}])
    assert report["paths"] == {"value": {"changed": 1}}


def test_a_change_of_structure_is_reported_under_both_paths(con, tmp_path):
    report = run(
        con,
        tmp_path,
        [{"id": "a", "medication": [{"text": "x"}]}],
        [{"id": "a", "medication": {"text": "x"}}],
    )
    assert report["paths"] == {"medication[].text": {"removed": 1}, "medication.text": {"added": 1}}


def test_list_order_is_reported_separately_from_changes(con, tmp_path):
    reference = [
        {"id": "a", "type": [{"code": "1"}, {"code": "2"}]},
        {"id": "b", "type": [{"code": "1"}, {"code": "2"}]},
    ]
    candidate = [
        {"id": "a", "type": [{"code": "2"}, {"code": "1"}]},
        {"id": "b", "type": [{"code": "1"}, {"code": "3"}]},
    ]
    report = run(con, tmp_path, reference, candidate)
    assert report["paths"] == {"type[].code": {"changed": 1, "reordered": 1}}
    # A resource that only differs in the order of a list is not counted as differing.
    assert report["differing"] == 1


def test_a_field_that_is_absent_equals_one_whose_items_lack_it(con, tmp_path):
    # Only one side has a display on any coding, so the path exists on one side
    # only. A resource with no display on either side does not differ.
    reference = [{"id": "a", "coding": [{"code": "1"}]}, {"id": "b", "coding": [{"code": "2"}]}]
    candidate = [
        {"id": "a", "coding": [{"code": "1"}]},
        {"id": "b", "coding": [{"code": "2", "display": "Two"}]},
    ]
    report = run(con, tmp_path, reference, candidate)
    assert report["paths"] == {"coding[].display": {"added": 1}}


def test_wall_clock_comparison_ignores_the_offset(con, tmp_path):
    reference = [
        {"id": "a", "issued": "2180-08-10T12:53:00-04:00"},
        {"id": "b", "issued": "2116-03-08T03:52:00-04:00"},
    ]
    candidate = [
        {"id": "a", "issued": "2180-08-10T12:53:00+00:00"},
        {"id": "b", "issued": "2116-03-08T02:52:00+00:00"},
    ]
    assert run(con, tmp_path, reference, candidate)["paths"] == {"issued": {"changed": 2}}
    report = run(con, tmp_path, reference, candidate, wall_clock=True)
    assert report["paths"] == {"issued": {"changed": 1}}


def test_examples_are_only_included_on_request(con, tmp_path):
    reference, candidate = [{"id": "a", "status": "final"}], [{"id": "a", "status": "amended"}]
    assert "example" not in run(con, tmp_path, reference, candidate)["paths"]["status"]
    report = run(con, tmp_path, reference, candidate, examples=True)
    assert report["paths"]["status"]["example"] == {
        "id": "a",
        "reference": "final",
        "candidate": "amended",
    }


def test_directories_are_paired_by_profile_name(con, tmp_path):
    reference, candidate = tmp_path / "reference", tmp_path / "candidate"
    reference.mkdir()
    candidate.mkdir()
    # A gzipped file is paired with an uncompressed file of the same profile.
    write(reference / "MimicPatient.ndjson", [{"id": "a", "gender": "female"}])
    write(candidate / "MimicPatient.ndjson.gz", [{"id": "a", "gender": "male"}], compress=True)
    write(reference / "MimicLocation.ndjson", [{"id": "l"}])
    write(candidate / "MimicSpecimen.ndjson", [{"id": "s"}])
    messages = []
    reports = compare(con, reference, candidate, log=messages.append)
    assert reports["MimicPatient"]["paths"] == {"gender": {"changed": 1}}
    assert reports["MimicLocation"] == {"missing": "candidate"}
    assert reports["MimicSpecimen"] == {"missing": "reference"}
    assert len(messages) == 3
    assert list(compare(con, reference, candidate, only=["MimicPatient"], log=messages.append)) == [
        "MimicPatient"
    ]
    markdown = format_markdown(reports)
    assert "| MimicPatient | 1 | 1 | 1 | 0 | 0 | 1 | 0 | 0 |" in markdown
    assert "| MimicPatient | `gender` | 0 | 0 | 1 | 0 |" in markdown
    assert "| MimicLocation | not in the candidate directory |" in markdown


def test_invalid_lines_are_counted_and_left_out(con, tmp_path):
    # The PostgreSQL export wrote some lines that are not valid JSON
    # (kind-lab/mimic-fhir#91). They cannot be compared, so they are counted.
    reference = tmp_path / "reference.ndjson"
    candidate = tmp_path / "candidate.ndjson"
    reference.write_text(
        '{"id": "a", "text": "x"}\n'
        '{"id": "b", "text": "150-\\\\"300\\\\""}\n'
        '{"id": "c", "text": "z"}\n'
    )
    candidate.write_text(
        '{"id": "a", "text": "x"}\n{"id": "b", "text": "150-\\"300\\""}\n{"id": "c", "text": "z"}\n'
    )
    report = compare_files(con, reference, candidate)
    assert report["invalid_lines"] == {"reference": 1, "candidate": 0}
    assert (report["reference"], report["candidate"], report["matched"]) == (2, 3, 2)
    assert (report["only_reference"], report["only_candidate"]) == (0, 1)
    assert report["paths"] == {}


def test_a_number_written_differently_is_reformatted_not_changed(con, tmp_path):
    # FHIR decimals carry their precision, so 18.0000 and 18 are not the same
    # text, although they are the same value.
    reference = tmp_path / "reference.ndjson"
    candidate = tmp_path / "candidate.ndjson"
    reference.write_text(
        '{"id": "a", "valueQuantity": {"value": 18.0000}, "dose": [{"value": 5.000000353902578}]}\n'
        '{"id": "b", "valueQuantity": {"value": 7}, "dose": [{"value": 1}]}\n'
    )
    candidate.write_text(
        '{"id": "a", "valueQuantity": {"value": 18}, "dose": [{"value": 5.0000003539025784}]}\n'
        '{"id": "b", "valueQuantity": {"value": 7}, "dose": [{"value": 2}]}\n'
    )
    report = compare_files(con, reference, candidate, examples=True)
    assert report["differing"] == 1
    assert report["paths"]["valueQuantity.value"] == {
        "reformatted": 1,
        "example": {"id": "a", "reference": "18.0000", "candidate": "18"},
    }
    assert {k: v for k, v in report["paths"]["dose[].value"].items() if k != "example"} == {
        "changed": 1,
        "reformatted": 1,
    }


def test_text_that_looks_like_a_number_is_not_marked(con, tmp_path):
    # Only JSON numbers are compared by value. A string is compared as written.
    report = run(con, tmp_path, [{"id": "a", "code": "7.40"}], [{"id": "a", "code": "7.4"}])
    assert report["paths"] == {"code": {"changed": 1}}


def test_text_that_looks_like_a_json_field_is_left_alone(con, tmp_path):
    # Strings that contain quotes, colons and numbers must not be mistaken for
    # fields with numeric values. Each of these lines is valid JSON.
    resources = [
        {"id": "a", "text": 'a": 5, b'},
        {"id": "b", "key": ": 5, text"},
        {"id": "c", "text": '{"value": 7.40}', "value": 7.40},
        {"id": "d", "text": "ends with a backslash\\", "value": 1},
    ]
    report = run(con, tmp_path, resources, resources)
    assert report["invalid_lines"] == {"reference": 0, "candidate": 0}
    assert report["matched"] == 4
    assert report["paths"] == {}


def test_numbers_in_a_list_are_compared_as_written(con, tmp_path):
    reference = tmp_path / "reference.ndjson"
    candidate = tmp_path / "candidate.ndjson"
    reference.write_text('{"id": "a", "values": [1.50, 2]}\n{"id": "b", "values": [1, 2]}\n')
    candidate.write_text('{"id": "a", "values": [1.5, 2]}\n{"id": "b", "values": [1, 3]}\n')
    report = compare_files(con, reference, candidate)
    assert report["paths"] == {"values[]": {"changed": 1, "reformatted": 1}}


def test_numbers_are_read_the_same_way_beside_text_that_looks_like_a_field(con, tmp_path):
    # A line with awkward text is read by a slower method. Its numbers must be
    # compared in the same way as those of any other line.
    awkward = 'a": 5, b'
    reference = [
        {"id": "a", "text": awkward, "value": 7.5},
        {"id": "b", "text": awkward, "value": 7.5},
        {"id": "c", "text": awkward, "values": [1, 2]},
    ]
    candidate = [
        {"id": "a", "text": "plain", "value": 7.5},
        {"id": "b", "text": awkward, "value": 8},
        {"id": "c", "text": awkward, "values": [1, 2]},
    ]
    report = run(con, tmp_path, reference, candidate)
    assert report["invalid_lines"] == {"reference": 0, "candidate": 0}
    assert report["paths"] == {"text": {"changed": 1}, "value": {"changed": 1}}
