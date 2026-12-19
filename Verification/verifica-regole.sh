#!/bin/bash
set -uo pipefail

# Compila ed esegue sul Mac tutti i controlli che non richiedono un simulatore.
cd "$(dirname "$0")/.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/WARD-regole.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
failed=0

check() {
    local name="$1"; shift
    local sources=()
    for file in "$@"; do sources+=("Ward/$file.swift"); done
    if xcrun swiftc -parse-as-library -module-cache-path "$scratch/modules" "${sources[@]}" "Verification/$name.swift" -o "$scratch/$name" 2>"$scratch/$name.log"; then
        "$scratch/$name" || { echo "ERRORE · $name"; failed=1; }
    else
        grep error: "$scratch/$name.log"; echo "NON COMPILA · $name"; failed=1
    fi
}

outfit="Fields OutfitEngine OutfitQuery WeatherSlot OpenMeteo AskedOutfits OutfitDialogue"
check OutfitChecks $outfit
check AssistantChecks $outfit
check DialogueChecks $outfit LocalOutfitModel
check WeatherChecks $outfit
check ChatChecks $outfit LocalOutfitModel WardrobeChat
check EsempioChecks $outfit SampleWardrobe
check WearHistoryChecks WearHistory
check StyleStatsChecks WearHistory StyleStats
check ScontrinoChecks Fields Receipt
# L’archivio di prova vive nella cartella temporanea, mai in quella dell’utente.
export CFFIXED_USER_HOME="$scratch/home" TMPDIR="$scratch/tmp/"
mkdir -p "$CFFIXED_USER_HOME" "$TMPDIR"
check BackupChecks Fields Receipt WearHistory Archive Backup
exit $failed
