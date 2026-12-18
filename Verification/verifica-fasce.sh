#!/bin/bash
set -euo pipefail

# Eseguire dalla cartella del progetto: verifica le regole delle fasce dell’outfit senza simulatore.
cd "$(dirname "$0")/.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/WARD-fasce.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -module-cache-path "$scratch/modules" Ward/OutfitBands.swift Verification/OutfitBandsChecks.swift -o "$scratch/verifica-fasce"
"$scratch/verifica-fasce"
