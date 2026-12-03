#!/bin/bash
# Builds and runs the take evaluation: rule tests, then every archived take
# replayed through the Whistle engine with and without the app's take handling.
#   ./evaluate.sh        summary
#   ./evaluate.sh -v     also print each take whose transcript the fixes change
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT=tools/takes/evaluate/evaluate
swiftc -O Sources/TakeAudio.swift Sources/TakeFinisher.swift Sources/TranscriptRules.swift Sources/LicenseRules.swift \
  tools/takes/evaluate/main.swift -import-objc-header Vendor/Needle/needle.h \
  -LVendor/Needle -lneedle -lc++ -o "$OUT"
"$OUT" "$(pwd)" "$@"
