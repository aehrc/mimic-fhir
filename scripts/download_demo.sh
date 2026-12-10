#!/usr/bin/env bash
# Downloads the open demo datasets that the tests use into tests/data:
#
# - MIMIC-IV Clinical Database Demo 2.2
# - MIMIC-IV-ED Demo 2.2
# - MIMIC-IV Clinical Database Demo on FHIR 2.1.0, which the output is compared with
#
# Author: John Grimes
set -euo pipefail

base="https://physionet.org/static/published-projects"
target="$(cd "$(dirname "$0")/.." && pwd)/tests/data"
mkdir -p "$target"

for archive in \
    mimic-iv-demo/mimic-iv-clinical-database-demo-2.2 \
    mimic-iv-ed-demo/mimic-iv-ed-demo-2.2 \
    mimic-iv-fhir-demo/mimic-iv-clinical-database-demo-on-fhir-2.1.0; do
    name="$(basename "$archive")"
    if [ -d "$target/$name" ]; then
        echo "$name is already present"
        continue
    fi
    echo "Downloading $name"
    curl --fail --location --silent --show-error --output "$target/$name.zip" "$base/$archive.zip"
    unzip -q "$target/$name.zip" -d "$target"
    rm "$target/$name.zip"
done
