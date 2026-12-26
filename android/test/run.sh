#!/bin/bash
# Runs the syncing, settings and remote control code on this computer against the fake server.
# Needs only Java, Python, curl and openssl.
set -euo pipefail
cd "$(dirname "$0")/../.."
. android/env.sh
T=$(mktemp -d); trap 'kill ${P:-} 2>/dev/null; rm -rf "$T"' EXIT
S=android/src/org/immichframe/app
javac -Xlint:all,-options -source 8 -target 8 -d "$T/classes" $S/Json.java $S/Bars.java $S/Store.java $S/Identity.java $S/Cert.java $S/Remote.java $S/Mqtt.java android/test/StoreTest.java android/test/RemoteTest.java
cp web/page.html "$T/classes/"
python3 test/page.py
python3 test/server.py 1200 > "$T/port" & P=$!
for _ in $(seq 300); do [ -s "$T/port" ] && break; sleep 0.1; done     # GitHub's Macs can be slow
[ -s "$T/port" ] || { echo "the fake server did not start" >&2; exit 2; }
java -cp "$T/classes" org.immichframe.app.StoreTest "$(cat "$T/port")" "$T/data"
python3 -B test/remote.py "$(cat "$T/port")" "$T/remote-data" java -cp "$T/classes" org.immichframe.app.RemoteTest
python3 -B test/mqtt.py "$(cat "$T/port")" "$T/mqtt-data" java -cp "$T/classes" org.immichframe.app.RemoteTest
