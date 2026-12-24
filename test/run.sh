#!/bin/bash
# Runs the syncing and settings code on this Mac against a fake server.
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'kill ${P:-} 2>/dev/null; rm -rf "$T"' EXIT
clang -fobjc-arc -Wall -DCHECK_SPACING=0 -Isrc src/Store.m test/test.m -framework Foundation -framework CoreGraphics -o "$T/test"
python3 test/server.py > "$T/port" & P=$!
for _ in $(seq 50); do [ -s "$T/port" ] && break; sleep 0.1; done
"$T/test" "$(cat "$T/port")" "$T/data"
