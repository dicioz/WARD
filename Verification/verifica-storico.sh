#!/bin/bash
set -euo pipefail

# Eseguire dalla cartella del progetto: verifica le regole del diario senza simulatore.
cd "$(dirname "$0")/.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/WARD-storico.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -module-cache-path "$scratch/modules" Ward/WearHistory.swift Verification/WearHistoryChecks.swift -o "$scratch/verifica-storico"
"$scratch/verifica-storico"
