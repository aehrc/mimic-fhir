"""Fixtures that build the open demo dataset once for the whole test session.

Author: John Grimes
"""

from pathlib import Path

import pytest

from mimic_fhir.build import build

DATA = Path(__file__).parent / "data"
MIMIC_IV = DATA / "mimic-iv-clinical-database-demo-2.2"
MIMIC_IV_ED = DATA / "mimic-iv-ed-demo-2.2"
REFERENCE = DATA / "mimic-iv-clinical-database-demo-on-fhir-2.1.0" / "fhir"


@pytest.fixture(scope="session")
def demo_output(tmp_path_factory) -> Path:
    """The output of a build of the demo dataset, in both formats."""
    for directory in (MIMIC_IV, MIMIC_IV_ED, REFERENCE):
        if not directory.is_dir():
            pytest.fail(f"{directory} is missing. Run scripts/download_demo.sh first.")
    output = tmp_path_factory.mktemp("demo")
    build(MIMIC_IV, MIMIC_IV_ED, output, log=lambda message: None)
    return output
