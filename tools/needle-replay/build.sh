#!/bin/bash
# Builds the Whistle replay harness against the vendored Needle engine.
# Usage after build:
#   ./nt ../../Resources/whistle.cact <take.wav> [lang|-] [keywords.txt|-] [startSec endSec]...
# The WAV must be 16 kHz mono Float32 with a 44-byte header, which is exactly
# what the app saves to ~/Library/Application Support/SimpleDictation/last-take.wav.
set -euo pipefail
cd "$(dirname "$0")"
cc -O2 nt.c -I../../Vendor/Needle -L../../Vendor/Needle -lneedle -lc++ -o nt
echo "built $(pwd)/nt"
