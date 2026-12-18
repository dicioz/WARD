#!/bin/bash
set -euo pipefail

# Controlla l’aggiunta automatica dei capi. Gli argomenti facoltativi sono altre foto da provare.
# Serve macOS 27: la prima volta macOS scarica da Apple il modello di segmentazione.
cd "$(dirname "$0")/.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/WARD-capi.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -O -parse-as-library -module-cache-path "$scratch/modules" \
    Ward/Fields.swift Ward/Foreground.swift Ward/ForegroundMatte.swift Ward/GarmentFinder.swift Ward/GarmentLook.swift \
    Verification/CapiChecks.swift -o "$scratch/verifica-capi"
"$scratch/verifica-capi" "$@"
