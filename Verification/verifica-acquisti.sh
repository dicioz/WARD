#!/bin/bash
set -euo pipefail

# Controlla l’import degli acquisti online. Gli argomenti facoltativi sono indirizzi di pagine pubbliche da provare.
cd "$(dirname "$0")/.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/WARD-acquisti.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -parse-as-library -module-cache-path "$scratch/modules" \
    Ward/Fields.swift Ward/Foreground.swift Ward/ForegroundMatte.swift Ward/Receipt.swift Ward/Purchase.swift Ward/PurchaseScan.swift Ward/OrderMail.swift \
    Verification/AcquistiChecks.swift -o "$scratch/verifica-acquisti"
"$scratch/verifica-acquisti" "$@"
