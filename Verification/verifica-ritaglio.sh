#!/bin/bash
set -euo pipefail

# Eseguire dalla cartella del progetto. Gli argomenti dopo la destinazione sono foto da verificare.
cd "$(dirname "$0")/.."
output="${1:-${TMPDIR:-/tmp}/WARD-ritaglio-$(date +%Y%m%d-%H%M%S)}"
if (($#)); then shift; fi
scratch=$(mktemp -d "${TMPDIR:-/tmp}/WARD-ritaglio-swift.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT

mkdir -p "$output"
xcrun swiftc -O -module-cache-path "$scratch/modules" \
    Ward/Foreground.swift Ward/ForegroundMatte.swift Verification/RitaglioChecks.swift \
    -o "$scratch/verifica-ritaglio"
"$scratch/verifica-ritaglio" "$output" "$@" | tee "$output/diagnostica.log"
