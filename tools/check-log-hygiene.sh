#!/bin/bash
# Fails if app code could write dictated text somewhere shared or unredacted (issue #15).
#   tools/check-log-hygiene.sh
cd "$(dirname "$0")/.."
fail=0
# 1. Nothing in Sources may write under /tmp (Log.swift only names it to delete the old log).
bad=$(grep -n '"/tmp' Sources/*.swift | grep -v 'Sources/Log.swift')
[ -n "$bad" ] && { echo "FAIL: /tmp path in Sources:"; echo "$bad"; fail=1; }
# 2. Log calls must not interpolate transcript-bearing values without Log.redacted / Log.text.
bad=$(grep -n -E '(slog|debugLog|moonLog|Log\.write|[^a-zA-Z.]log)\(.*\\\((sm\.)?(recognizedText|transcript|finalText|text|clipboardText|raw)\b' Sources/*.swift \
      | grep -v -E 'Log\.redacted|Log\.text|private func|(recognizedText|transcript|finalText|text|clipboardText|raw)\.count\)')
[ -n "$bad" ] && { echo "FAIL: transcript-like value logged unredacted:"; echo "$bad"; fail=1; }
[ $fail = 0 ] && echo "log hygiene: PASS"
exit $fail
