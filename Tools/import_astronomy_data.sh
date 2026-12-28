#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Tools/StarCatalog
if [[ ! -f Tools/StarCatalog/constellation_lines_iau.dat ]]; then
    curl --fail --location --connect-timeout 15 --max-time 60 --output Tools/StarCatalog/constellation_lines_iau.dat.part \
        https://raw.githubusercontent.com/dcf21/constellation-stick-figures/master/constellation_lines_iau.dat
    mv Tools/StarCatalog/constellation_lines_iau.dat.part Tools/StarCatalog/constellation_lines_iau.dat
fi
if [[ ! -f Tools/StarCatalog/constellation_lines_supplement.dat ]]; then
    curl --fail --location --connect-timeout 15 --max-time 60 --output Tools/StarCatalog/constellation_lines_supplement.dat.part \
        https://raw.githubusercontent.com/dcf21/constellation-stick-figures/master/constellation_lines_simplified.dat
    mv Tools/StarCatalog/constellation_lines_supplement.dat.part Tools/StarCatalog/constellation_lines_supplement.dat
fi
source_file="${1:-}"
if [[ -z "$source_file" ]]; then
    for candidate in Tools/StarCatalog/hyg_v41.csv Tools/StarCatalog/hyg_v41.csv.gz Tools/StarCatalog/hygdata_v41.csv Tools/StarCatalog/hygdata_v41.csv.gz; do
        if [[ -f "$candidate" ]]; then source_file="$candidate"; break; fi
    done
fi
if [[ -z "$source_file" ]]; then
    source_file=Tools/StarCatalog/hygdata_v41.csv
    if curl --fail --location --connect-timeout 15 --max-time 300 --output "$source_file.part" \
        https://raw.githubusercontent.com/astronexus/HYG-Database/3bf37f4b2d5460e1278286320d1d62fab9b493c1/hyg/CURRENT/hygdata_v41.csv; then
        mv "$source_file.part" "$source_file"
    else
        rm -f "$source_file.part"
        echo 'Official HYG download unavailable; retaining existing bundled catalog.' >&2
        python3 Tools/import_constellations.py
        exit 1
    fi
fi
python3 Tools/import_hyg.py "$source_file"
python3 Tools/import_constellations.py
if command -v xcodegen >/dev/null 2>&1; then
    xcodegen generate --spec project.yml
else
    echo 'Database generated; install XcodeGen and regenerate the project to include stars.sqlite.' >&2
    exit 1
fi
