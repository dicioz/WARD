#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
sdk=$(xcrun --sdk iphonesimulator --show-sdk-version)
if (( ${sdk%%.*} < 26 )); then echo "È richiesto un SDK iOS 26 o successivo." >&2; exit 1; fi
runtime=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; print(max((r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and ".iOS-" in r["identifier"] and int(r["version"].split(".")[0])>=26),key=lambda r:tuple(map(int,r["version"].split("."))))["identifier"])')
device=$(xcrun simctl create "WARD verifica" com.apple.CoreSimulator.SimDeviceType.iPhone-17 "$runtime")
trap 'xcrun simctl shutdown "$device" >/dev/null 2>&1 || true; xcrun simctl delete "$device"' EXIT
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl addmedia "$device" Verification/maglia-test.jpg
xcodebuild -project WARD.xcodeproj -scheme WARD -destination "id=$device" -parallel-testing-enabled NO -resultBundlePath "${TMPDIR:-/tmp}/WARD-$(date +%Y%m%d-%H%M%S).xcresult" test
