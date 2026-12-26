#!/bin/bash
# Runs the app in an iOS 18 simulator against the fake server, takes a picture of
# every screen and compares it with test/screenshots/ios.
#   test/screens.sh            compare; pictures and differences go to build/screens
#   test/screens.sh update     accept the new pictures
# Needs Xcode.  Catches changes in layout, not what only iOS 9 does.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -z "${DEVELOPER_DIR:-}" ]; then
	DEVELOPER_DIR=$(xcode-select -p)
	[ "$DEVELOPER_DIR" != /Library/Developer/CommandLineTools ] || DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
export DEVELOPER_DIR
WANT=test/screenshots/ios OUT=$PWD/build/screens APP=build/sim/ImmichFrame.app D=$PWD/build/sim/data
rm -rf "$OUT" build/sim; mkdir -p "$OUT" "$APP" "$D"

ARCH=$(uname -m)
xcrun -sdk iphonesimulator clang -target "$ARCH-apple-ios15.0-simulator" -fobjc-arc -fblocks -Os -w -Isrc -DSCREENS -DDATA="@\"$D\"" \
	src/*.m -framework Foundation -framework UIKit -framework CoreGraphics -framework Security -o $APP/ImmichFrame
cp pkg/Info.plist pkg/icon.png pkg/icon@2x.png web/page.html $APP/
codesign -s - $APP
clang -fobjc-arc -w test/shotdiff.m -framework Foundation -framework CoreGraphics -framework ImageIO -o build/sim/shotdiff

RT=$(xcrun simctl list runtimes | sed -n 's/.*\(com.apple.CoreSimulator.SimRuntime.iOS-18-[0-9]*\).*/\1/p' | tail -1)
[ -n "$RT" ] || { echo "no iOS 18 simulator installed" >&2; exit 2; }
SIM=$(xcrun simctl create immichframe-test com.apple.CoreSimulator.SimDeviceType.iPad-9th-generation "$RT")
python3 test/server.py 1800 > build/sim/port 2>/dev/null & SRV=$!
BROKERS=; trap 'kill $SRV $BROKERS 2>/dev/null; xcrun simctl shutdown $SIM; xcrun simctl delete $SIM' EXIT
xcrun simctl bootstatus "$SIM" -b >/dev/null
P=$(cat build/sim/port); curl -sf "http://127.0.0.1:$P/set?pictures=1" >/dev/null
xcrun simctl install "$SIM" $APP

export SIMCTL_CHILD_REMOTE_PORT=$((20000 + RANDOM % 20000))
U="http://127.0.0.1:$P/frame/?album_id=a1"
config() {      # config NAME-OF-DEFAULT EXTRA
	cat > "$D/config.json" <<-J
	{"sources": [{"id": "A", "name": "Dogs", "url": "$U&n=6"}, {"id": "B", "name": "Humans", "url": "$U&n=4"}],
	 "mixes": [{"id": "M", "name": "Everyone", "sources": ["A", "B"]}],
	 "show": "$1", "shuffle": 0, "seconds": 3600, "fade": 0, "limitMB": 5000 $2}
	J
}
start() {       # and wait until both sources were checked and their photos are here
	local n=0
	xcrun simctl terminate "$SIM" org.immichframe.app 2>/dev/null || true
	rm -f "$D/seen.json"        # begin with the first photo, not where it was
	xcrun simctl launch "$SIM" org.immichframe.app >/dev/null
	for _ in $(seq 600); do
		sleep 1; n=$(awk '/ started$/ { n = 0 } / listed, / { n++ } END { print n + 0 }' "$D/app.log" 2>/dev/null || echo 0)
		[ "$n" -lt 2 ] || { sleep 4; return; }
	done
	echo "the photos did not arrive" >&2; cat "$D/app.log" >&2; exit 2
}
shot() {        # shot PANEL FILE
	rm -f "$D/snapshot.png"; echo "$1" > "$D/snapshot-request"
	for _ in $(seq 240); do [ -s "$D/snapshot.png" ] && break; sleep 0.5; done
	mv "$D/snapshot.png" "$OUT/$2.png" || { echo "no picture of $2" >&2; cat "$D/app.log"; exit 2; }
}

config all ''; start
start
shot remote remote-off
echo '{"on": true, "token": "fake-fake-fake-fake-fake-fake-fake"}' > "$D/remote.json"
start; shot screen photo; shot bar bar; shot settings settings
start; shot storage storage         # closing Settings goes on to the next photo: begin again
start; shot mix mix; shot albums albums
SIMCTL_CHILD_LANDSCAPE=1 start
SIMCTL_CHILD_LANDSCAPE=1 shot screen photo-landscape; shot settings settings-landscape
SIMCTL_CHILD_LANDSCAPE=1 start; shot remote remote
SIMCTL_CHILD_LANDSCAPE=1 start; shot broker broker
SIMCTL_CHILD_LANDSCAPE=1 start; shot certificate certificate
state() { local m=$1 p=$2; shift 2; curl -sk -m 10 -X "$m" -H "Authorization: Bearer fake-fake-fake-fake-fake-fake-fake" "https://127.0.0.1:$SIMCTL_CHILD_REMOTE_PORT/api/$p" "$@"; }
photo() { state GET state | tr -d '\n' | sed -n 's/.*"photo" *: *{\([^}]*\)}.*/\1/p'; }
for _ in $(seq 20); do was=$(photo || true); [ -n "$was" ] && break; sleep 0.5; done      # none while the first one loads
[ -n "$was" ] && state POST next | grep '"ok"' >/dev/null && sleep 1 && [ "$(photo)" != "$was" ] || { echo "the remote control does not answer: $(state GET state)" >&2; exit 1; }
state POST settings -d '{"fade": 2}' >/dev/null; sleep 6; first=$(photo)
for _ in 1 2 3; do state POST next >/dev/null; sleep 4; done; last=$(photo)
for _ in 1 2 3; do state POST previous >/dev/null; done; sleep 8
[ -n "$first" ] && [ "$last" != "$first" ] && [ "$(photo)" = "$first" ] && state POST previous | grep 'no photo before' >/dev/null || { echo "quick presses got lost" >&2; exit 1; }
state POST settings -d '{"fade": 0}' >/dev/null; sleep 3
M=$PWD/build/sim/mqtt
broker() {      # broker FILE [CERTIFICATE KEY]: starts one, and says its port
	rm -f "$1" "$1".*; python3 test/broker.py "$@" > /dev/null 2>&1 & BROKERS="$BROKERS $!"
	for _ in $(seq 100); do [ -s "$1.port" ] && break; sleep 0.1; done; sleep 0.2
}
heard() { local i; for i in $(seq 40); do grep -E "$1" "$M" >/dev/null 2>&1 && return 0; sleep 0.5; done; return 1; }        # heard PATTERN: soon
broker "$M"; state POST mqtt -d "{\"on\": true, \"host\": \"127.0.0.1\", \"port\": $(cat "$M.port")}" >/dev/null
heard '^homeassistant/device/photoframe_.*Everyone' && heard '/status online' && echo "set/album Everyone" > "$M.do" && heard '/state .*"album" *: *"Everyone"' \
	&& state POST mqtt -d '{"on": false}' >/dev/null && heard '^homeassistant/device/photoframe_[0-9a-f]*/config $' || { echo "Home Assistant is not told, or not heard" >&2; cat "$D/app.log"; exit 1; }
T=$M; M=$T.tls; openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj /CN=127.0.0.1 -keyout "$T.key" -out "$T.crt" 2>/dev/null
broker "$M" "$T.crt" "$T.key"; state POST mqtt -d "{\"on\": true, \"port\": $(cat "$M.port"), \"tls\": true}" >/dev/null; sleep 5
P1=$(openssl x509 -in "$T.crt" -noout -fingerprint -sha256 | sed 's/.*=//')
state GET mqtt | grep 'not trusted by this device' >/dev/null && [ ! -s "$M" ] && state GET mqtt | grep -i "\"fingerprint\" *: *\"$(echo "$P1" | tr -d :)\"" >/dev/null \
	&& state POST mqtt -d "{\"accepted\": \"$P1\"}" >/dev/null && heard '/status online' && state GET mqtt | grep '"trusted" *: *"accepted"' >/dev/null \
	&& state POST mqtt -d '{"on": false}' >/dev/null || { echo "a broker with a certificate of its own: not refused, or not accepted" >&2; state GET mqtt; exit 1; }
curl -sf "http://127.0.0.1:$P/set?down=1" >/dev/null
config A ', "offlineMinutes": 0'; start
shot screen offline
curl -sf "http://127.0.0.1:$P/set?down=0" >/dev/null
config A ', "offlineMinutes": 0'; sed -i '' 's/"limitMB": 5000/"limitMB": 0.2/' "$D/config.json"; start
shot settings streaming
config A ''; start; start         # the first one gets the photos back that were over the limit
shot staying staying
echo "until switched back on" > "$D/pause-until"; start
shot bar away; shot staying staying-away
rm -f "$D/pause-until"
curl -sf "http://127.0.0.1:$P/set?albums=d1.Rex.0.3_c1.Luna.3.6" >/dev/null     # a server that says its albums
config A ''; start; shot settings server-albums; shot mix server-albums-mix

if [ "${1:-}" = update ]; then mkdir -p $WANT; rm -f $WANT/*.png; cp "$OUT"/*.png $WANT/; echo "updated $WANT"; exit; fi
bad=0
for f in "$OUT"/*.png $WANT/*.png; do basename "$f"; done | sort -u > build/sim/names
while read -r f; do
	printf '%-26s ' "$f"
	if [ ! -f "$WANT/$f" ]; then echo "new"
	elif [ ! -f "$OUT/$f" ]; then echo "missing"
	else build/sim/shotdiff "$WANT/$f" "$OUT/$f" "$OUT/${f%.png}.diff.png" && continue; fi
	bad=3; echo "$f" >> "$OUT/changed.txt"
done < build/sim/names
[ $bad = 0 ] || echo "The screens changed. Meant to? test/screens.sh update, and commit."
exit $bad      # 3: only pictures changed
