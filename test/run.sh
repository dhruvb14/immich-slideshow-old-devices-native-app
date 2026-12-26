#!/bin/bash
# Runs the syncing, settings and remote control code on this Mac against a fake server.
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'kill ${P:-} 2>/dev/null; rm -rf "$T"' EXIT
clang -fobjc-arc -Wall -DCHECK_SPACING=0 -Isrc src/Store.m src/Remote.m src/Mqtt.m src/Cert.m src/Tls.m test/test.m -framework Foundation -framework CoreGraphics -framework Security -o "$T/test"
clang -fobjc-arc -Wall -Isrc src/Store.m src/Remote.m src/Mqtt.m src/Cert.m src/Tls.m test/remote.m -framework Foundation -framework CoreGraphics -framework Security -o "$T/remote"
cp web/page.html "$T/"      # as in the app's folder
python3 test/page.py
python3 test/server.py 1200 > "$T/port" & P=$!
for _ in $(seq 300); do [ -s "$T/port" ] && break; sleep 0.1; done     # GitHub's Macs can be slow
[ -s "$T/port" ] || { echo "the fake server did not start" >&2; exit 2; }
"$T/test" "$(cat "$T/port")" "$T/data"
python3 -B test/remote.py "$(cat "$T/port")" "$T/remote-data" "$T/remote"
python3 -B test/mqtt.py "$(cat "$T/port")" "$T/mqtt-data" "$T/remote"
! security find-certificate -c photo-frame >/dev/null 2>&1 || { echo "FAIL a certificate in the keychain"; exit 1; }
