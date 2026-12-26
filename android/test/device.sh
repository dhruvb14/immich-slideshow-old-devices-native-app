#!/bin/bash
# Tries the app in a running Android emulator, against the fake server.
#   android/test/device.sh            pictures of every screen, compared with
#                                     test/screenshots/android-VERSION, and touch
#   android/test/device.sh update     the same, and accept the new pictures
#   android/test/device.sh staying    crash, hang, kill, home screen, reboot
# It erases the app's settings there, so it refuses anything but an emulator.
set -euo pipefail
cd "$(dirname "$0")/../.."
. android/env.sh
SERIAL=${SERIAL:-$(adb devices | awk '/^emulator-.*device$/ {print $1; exit}')}
[ "${SERIAL#emulator-}" != "$SERIAL" ] || { echo "start an emulator first" >&2; exit 2; }
a() { adb -s "$SERIAL" "$@" < /dev/null; }
sh_() { a shell "$@" | tr -d '\r'; }
PKG=org.immichframe.app
API=$(sh_ getprop ro.build.version.sdk)
OUT=build/android/screens-$API WANT=test/screenshots/android-$API
bad=0
ok() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; bad=1; fi; }

mkdir -p "$OUT"; PF=$(mktemp)
[ "${1:-}" = staying ] || rm -f "${OUT:?}"/*.png "${OUT:?}/changed.txt"
python3 test/server.py 1800 > "$PF" 2>/dev/null & SRV=$!
trap 'kill $SRV 2>/dev/null' EXIT
for _ in $(seq 50); do [ -s "$PF" ] && break; sleep 0.1; done
P=$(cat "$PF"); rm "${PF:?}"
server() { curl -sf "http://127.0.0.1:$P/set?$1" >/dev/null; }
server pictures=1
a root >/dev/null 2>&1 || true; sleep 2; a wait-for-device
a reverse "tcp:$P" "tcp:$P" >/dev/null
sh_ "wm size 800x1280; wm density 160; settings put system accelerometer_rotation 0; settings put system user_rotation 0
settings put secure immersive_mode_confirmations confirmed; settings put system screen_off_timeout 1800000" >/dev/null
a install -r build/android/PhotoFrame.apk 2>&1 | grep -q Success || { echo "install failed" >&2; exit 2; }

open() { sh_ am start -n $PKG/.FrameActivity "$@" >/dev/null; }
config() {      # config LIMIT-MB SECONDS EXTRA: from nothing, and wait for the photos
	sh_ pm clear $PKG >/dev/null
	local u="http://127.0.0.1:$P/frame/?album_id=a1" j i
	j='{"sources":[{"name":"Dogs","url":"'$u'&n='${N:-6}'"},{"name":"Humans","url":"'$u'&n='${N:-4}'"}],"mixes":[{"name":"Everyone","sources":["Dogs","Humans"]}],"shuffle":0,"seconds":'$2',"fade":0,"limitMB":'$1$3'}'
	j=$(printf %s "$j" | base64 | tr -d '\n'); open --ez fixedDates true --es config "$j"
	for i in $(seq 60); do
		[ "$(sh_ "grep -c listed /data/data/$PKG/files/app.log 2>/dev/null")" = 2 ] && { sleep 1; return; }
		# now and then a start right after "pm clear" comes to nothing
		if [ $((i % 10)) = 0 ] && ! sh_ ls /data/data/$PKG 2>/dev/null | grep files >/dev/null; then echo "     it did not start: again"; open --ez fixedDates true --es config "$j"; fi
		sleep 1
	done
	echo "FAIL the photos did not come"; bad=1
}
shot() { sleep "${2:-2}"; a exec-out screencap -p > "$OUT/$1.png"; }
panel() {       # once nothing moves: the scroll bar fades out only after a while
	open --es panel "$1"; shot "$2" 3
	for _ in $(seq 8); do cp "$OUT/$2.png" "$OUT/x.png"; shot "$2" 1; cmp -s "$OUT/$2.png" "$OUT/x.png" && break; done
	open --es panel none
}
same() { java android/test/ShotDiff.java "$OUT/$1.png" "$OUT/$2.png" "$OUT/x.png" >/dev/null; }
# These read all of the output: stopping early is an error to "pipefail".
pid() { { sh_ ps -A 2>/dev/null; sh_ ps; } | awk "/$PKG/ && !p {p = \$2} END {print p}"; }
calm() { ok "no crash so far" "! sh_ cat /data/data/$PKG/files/app.log | grep -A3 crashed"; }
top() { sh_ dumpsys activity activities | grep -E "mFocusedActivity|mResumedActivity|topResumedActivity|ResumedActivity:"; }
# others [TEXT]: no crash but those on purpose, and the ones with TEXT; shows it if there is one
others() { sh_ cat /data/data/$PKG/files/app.log | awk -v but="on purpose${1:+|$1}" '/crashed:/ {n = $0 ~ but ? 0 : 30} n-- > 0 {print; bad = 1} END {exit bad}'; }
front() { top | grep "${1:-$PKG}/" >/dev/null; }
within() { local i; for i in $(seq "$1"); do if front && [ "$(pid)" != "${2:-}" ]; then echo "     ($i s)"; return 0; fi; sleep 1; done; return 1; }
at() {          # at TEXT [switch]: where the last thing is that starts with it, or its switch: the whole row, if it opens nothing
	sh_ "cd /data/local/tmp; rm -f ui.xml; uiautomator dump /data/local/tmp/ui.xml > ui.txt 2>&1; cat ui.xml 2>/dev/null" | python3 -c '
import re, sys, xml.etree.ElementTree as E
try: all = list(E.fromstring(sys.stdin.read()).iter("node"))
except E.ParseError: all = []
on = sys.argv[2:]
at = [i for i, n in enumerate(all) if re.match(sys.argv[1], n.get("content-desc" if on else "text", ""), re.I) and (not on or n.get("checkable") == "true")][-1:]
if at: a, b, c, d = map(int, re.findall(r"\d+", all[at[0]].get("bounds"))); print((a + c) // 2, (b + d) // 2)' "$@"
}
tap() {         # tap TEXT [switch]
	local at
	for _ in 1 2 3 4 5; do
		at=$(at "$@")
		if [ -n "$at" ]; then sh_ input tap "$at"; sleep 2; return; fi
		sleep 1
	done
	echo "FAIL nothing on the screen says: $1"; bad=1
	# what it says instead, and what was opened last
	sh_ "cat /data/local/tmp/ui.txt; grep -o 'text=\"[^\"][^\"]*' /data/local/tmp/ui.xml; logcat -d | grep 'START u0'" | tail -60 || true
}
key() { sh_ input keyevent "$1"; sleep 2; }
pick_home() {   # in the list of Android 10 and newer; before, Home asks, unless it still knows
	if [ "$API" -ge 29 ]; then tap "Photo Frame"
	else key 3; if front android; then tap "(Use )?Photo Frame"; tap Always; fi; fi
	key 3
}
be_home() { open --es panel staying; sleep 2; tap "Be the home screen" switch; pick_home; }     # as a person does it

# After a restart adb can hang for ever (Android 8), or lose the emulator from its list
# (Android 16).  An emulator reports to adb only when it starts, so do that for it.
boot() {
	local r=0
	perl -e 'alarm 10; exec @ARGV' adb -s "$SERIAL" shell cat /proc/sys/kernel/random/boot_id 2>/dev/null < /dev/null | tr -d '\r' || r=$?
	if [ $r = 142 ]; then a reconnect >/dev/null 2>&1 || true
	elif [ $r != 0 ] && ! adb devices | grep "^$SERIAL" >/dev/null; then
		( exec 3<>/dev/tcp/127.0.0.1/5037 && printf '%04xhost:emulator:%s' $((14 + ${#ADBD})) "$ADBD" >&3 ) 2>/dev/null || true
	fi
}
ADBD=$((${SERIAL#emulator-} + 1))
reboot_() {     # and wait until it is another boot, and done
	local was now; was=$(boot); a reboot
	for _ in $(seq 120); do
		sleep 2; now=$(boot)
		if [ -n "$now" ] && [ "$now" != "$was" ] && [ "$(sh_ getprop sys.boot_completed 2>/dev/null || true)" = 1 ]; then
			a root >/dev/null 2>&1 || true; sleep 2; a wait-for-device; return; fi
	done
	echo "it did not start again" >&2; adb devices >&2; exit 2
}

if [ "${1:-}" = staying ]; then
	config 5000 3600 ''
	ok "opens" front
	old=$(pid); open --es panel crash
	if [ "$API" -lt 29 ]; then ok "a crash: opens again" "within 20 $old"; fi
	ok "and the reason is in the log" "sh_ cat /data/data/$PKG/files/app.log | grep 'crashed: java.lang.IllegalStateException: on purpose' >/dev/null"
	if [ "$API" -lt 29 ]; then
		sleep 3; old=$(pid); open --es panel hang
		ok "a hang: opens again after a minute" "within 100 $old"
		sleep 3; old=$(pid); sh_ kill -9 "$old"
		ok "killed without a word: opens again" "within 120 $old"
		reboot_
		ok "a restart: opens" "within 90"
	fi
	if [ "$API" -ge 24 ]; then
		sh_ pm enable $PKG/$PKG.Home >/dev/null; sleep 2; sh_ cmd package set-home-activity $PKG/$PKG.Home >/dev/null
		sh_ am start -a android.settings.SETTINGS >/dev/null; sleep 3; ok "another app in front" "! front"
		sh_ input keyevent 3; ok "home screen: the Home button brings it back" "within 10"
		sh_ input keyevent 4; sleep 2; ok "the Back button does not leave it" front
		old=$(pid); open --es panel crash; ok "a crash: opens again" "within 30 $old"
		sleep 3; old=$(pid); open --es panel hang; ok "a hang: opens again after a minute" "within 100 $old"
		sleep 3; old=$(pid); sh_ kill -9 "$old"; ok "killed without a word: opens again" "within 30 $old"
		ok "no other crash until here" others
		reboot_
		ok "a restart: opens" "within 120"
	fi

	# the other home screens: the device's own, and one more
	sh_ pm disable $PKG/$PKG.Home >/dev/null; key 3
	own=$(top | sed -n '1s|.* u0 \([^/ ]*\)/.*|\1|p'); echo "     its own: $own"
	be_home; ok "switched on and picked: the home screen" front
	open --es panel staying; sleep 2; tap "Go back to Android"; ok "the button goes back to $own" "front $own"
	key 3; ok "and Home, too" "front $own"
	tap_() { open --es panel staying; sleep 2; tap "$1"; }
	waits() { sh_ dumpsys alarm | grep "Alarm{.*$PKG" >/dev/null; }
	be_home; tap_ "Stay away until"; ok "away: gives the home screen back to $own" "front $own"
	key 3; ok "and Home does not open it" "front $own"
	a install -r build/android/PhotoFrame.apk >/dev/null 2>&1; reboot_
	ok "away: an update and a restart do not open it" "! within 60"
	open; sleep 5; ok "its icon does" front
	old=$(pid); open --es panel crash; ok "away: a crash does not" "! within 20 $old"
	open; sleep 5; ok "its icon does, again" front
	if [ "$API" -lt 29 ]; then old=$(pid); open --es panel hang; ok "away, but in use: a hang does" "within 100 $old"; sleep 3; fi
	key 3; ok "left: nothing waits to open it" "! waits"
	tap_ "Bring the frame back"; pick_home; ok "brought back: the home screen again" front
	sh_ pm disable $PKG/$PKG.Home >/dev/null
	if [ "$API" -lt 29 ]; then
		tap_ "Stay away until"; key 3; ok "away, not the home screen: nothing waits to open it" "! waits"
		tap_ "Bring the frame back"; key 3; ok "brought back: not the home screen, as before" "front $own"
		ok "but it opens again later" waits
	fi
	bt=$(ls -d "$SDK"/build-tools/[0-9]* | sort -V | tail -1)
	"$bt/aapt2" link -o "$OUT/x.zip" -I "$(ls "$SDK"/platforms/android-3[4-9]/android.jar | head -1)" --manifest android/test/launcher.xml
	"$bt/zipalign" -f 4 "$OUT/x.zip" "$OUT/x.apk"
	"$bt/apksigner" sign --ks ~/.android/debug.keystore --ks-pass pass:android --min-sdk-version 21 "$OUT/x.apk" 2>/dev/null
	a install -r "$OUT/x.apk" >/dev/null 2>&1; rm -f "$OUT"/x.*
	be_home; open --es panel staying; sleep 2; tap "Open another app"; tap "Other Home"; ok "another one, just once" "front org.example.launcher"
	key 3; ok "and Home is still the frame" front
	open --es panel staying; sleep 2; tap "Go back to Android"; ok "two others: the button goes to the one used before" "front $own"
	# Android 14 ends an app that draws while the device shuts down: its own mistake
	# (Choreographer asks for the time of the next frame, and gets null), so not one of ours
	ok "no other crash" "others 'VsyncEventData.frameTimelinesLength. on a null'"
	be_home; sh_ pm clear $PKG >/dev/null
	open --es panel staying; sleep 2; tap "Go back to Android"; ok "two others, none remembered: Android asks" "front android"
	key 3; sh_ pm uninstall org.example.launcher >/dev/null
	exit $bad
fi

sh_ pm disable $PKG/$PKG.Home >/dev/null       # pm clear leaves it on
config 1000 3600 ',"offlineMinutes":0'         # a limit well below any emulator's free space
shot photo
sh_ input tap 400 600; shot bar 1; ok "a tap shows the bar" "! same photo bar"
sh_ input tap 400 600; shot x 1; ok "a second tap hides the bar" "same photo x"
sh_ input swipe 600 600 200 600 100; shot x; ok "a swipe shows the next photo" "! same photo x"
sh_ input swipe 200 600 600 600 100; shot x; ok "a swipe back the one before" "same photo x"
for p in settings storage mix source albums; do panel $p $p; done
turn() {        # turn 0|1 WIDTHxHEIGHT: a busy emulator now and then stays as it was
	for _ in 1 2 3 4 5; do
		sh_ "settings put system accelerometer_rotation 0; settings put system user_rotation $1" >/dev/null; sleep 2
		if sh_ dumpsys window displays | grep "cur=$2 " >/dev/null; then return; fi
		echo "     not turned to $2: by itself $(sh_ settings get system accelerometer_rotation), to $(sh_ settings get system user_rotation)"
		sh_ settings put system user_rotation 0 >/dev/null; sleep 1
	done
	echo "FAIL the emulator does not turn"; bad=1
}
turn 1 1280x800; shot photo-landscape 4
panel settings settings-landscape
turn 0 800x1280
N=1 config 1000 3600 ',"offlineMinutes":0'     # one photo: which one is next depends on the timing
server down=1; sh_ am force-stop $PKG; open --ez fixedDates true; shot offline 8
# on a busy machine Android 16's task bar is now and then slow to go; one that stays is a changed picture
for _ in 1 2 3 4 5; do java android/test/ShotDiff.java "$WANT/offline.png" "$OUT/offline.png" "$OUT/x.png" >/dev/null 2>&1 && break; shot offline 3; done
calm
server down=0; config 0.4 3600 ''; panel settings streaming; calm
# a server that says its albums; both sources have the same here
server "albums=d1.Rex.0.3_c1.Luna.3.6"; config 5000 3600 ''; panel settings server-albums; panel mix server-albums-mix; calm; server albums=

# the remote control: nothing listens until its switch is tapped
F=$(a forward tcp:0 tcp:8181); api() { local m=$1 p=$2; shift 2; curl -sk -m 15 -X "$m" -H "Authorization: Bearer $T" "https://127.0.0.1:$F/api/$p" "$@"; }
photo() { api GET state | tr -d '\n' | sed -n 's/.*"photo" *: *{\([^}]*\)}.*/\1/p'; }
config 1000 3600 ''; T=none
ok "remote control: off at first" "! api GET state >/dev/null && ! sh_ ls /data/data/$PKG/files | grep remote.json >/dev/null"
open --es panel remote; sleep 3; tap "Control over the network" switch; sleep 4; open --es panel none; panel remote remote; panel broker broker; panel certificate certificate
ok "the tap on its switch is not lost" "sh_ ls /data/data/$PKG/files | grep remote.json >/dev/null"
for _ in $(seq 10); do T=$(sh_ cat /data/data/$PKG/files/remote.json | sed -n 's/.*"token": *"\([^"]*\)".*/\1/p' || true); [ -n "$T" ] && break; sleep 1; done     # adb now and then returns nothing
ok "its token can be read" '[ -n "$T" ]'
for _ in $(seq 20); do was=$(photo || true); [ -n "$was" ] && break; sleep 0.5; done     # none while the first one loads
ok "switched on: tells what is showing" '[ -n "$was" ]'
ok "next" "api POST next | grep '\"ok\"' >/dev/null"; sleep 1
ok "shows another photo" '[ -n "$(photo)" ] && [ "$(photo)" != "$was" ]'
api POST settings -d '{"fade": 2}' >/dev/null; sleep 6; first=$(photo)
for _ in 1 2 3; do api POST next >/dev/null; sleep 4; done; last=$(photo)
for _ in 1 2 3; do api POST previous >/dev/null; done; sleep 8
ok "three quick presses are three photos" '[ -n "$first" ] && [ "$last" != "$first" ] && [ "$(photo)" = "$first" ]'
ok "none before the first" "api POST previous | grep 'no photo before' >/dev/null"
api POST settings -d '{"fade": 0}' >/dev/null; sleep 3
ok "nothing without the token" '[ "$(T=wrong; api GET state | grep -c version)" = 0 ]'
ok "serves the web page" "curl -sk -m 15 https://127.0.0.1:$F/ | cmp -s - web/page.html"
api POST home -d '{"on": true}' >/dev/null; ok "the home screen, switched on from there" "api GET state | tr -d ' \n' | grep '\"home\":{\"on\":true' >/dev/null"
api POST home -d '{"on": false}' >/dev/null; ok "and off" "api GET state | tr -d ' \n' | grep '\"home\":{\"on\":false' >/dev/null"
ok "still on screen" "api GET state | tr -d ' \n' | grep '\"onScreen\":true' >/dev/null"
M=$OUT/mqtt BROKERS=; trap 'kill $SRV $BROKERS 2>/dev/null' EXIT
broker() {      # broker FILE [CERTIFICATE KEY]: starts one, and says its port
	rm -f "$1" "$1".*; python3 test/broker.py "$@" > /dev/null 2>&1 & BROKERS="$BROKERS $!"
	for _ in $(seq 100); do [ -s "$1.port" ] && break; sleep 0.1; done; sleep 0.2
}
heard() { local i; for i in $(seq 40); do grep -E "$1" "$M" >/dev/null 2>&1 && return 0; sleep 0.5; done; return 1; }        # heard PATTERN: soon
connect() { local p; p=$(cat "$1.port"); a reverse "tcp:$p" "tcp:$p" >/dev/null; api POST mqtt -d "{\"on\": true, \"host\": \"127.0.0.1\", \"port\": $p, \"tls\": $2}" >/dev/null; }
broker "$M"; connect "$M" false
ok "Home Assistant: is told of the frame" "heard '^homeassistant/device/photoframe_.*Everyone' && heard '/status online'"
echo "set/album Everyone" > "$M.do"; ok "shows the mix it picks" "heard '/state .*\"album\": *\"Everyone\"'"
echo "set/playing OFF" > "$M.do"; ok "pauses" "heard '/state .*\"playing\": *\"OFF\"'"
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj /CN=127.0.0.1 -keyout "$OUT/mqtt.key" -out "$OUT/mqtt.crt" 2>/dev/null
broker "$OUT/mqtts" "$OUT/mqtt.crt" "$OUT/mqtt.key"; connect "$OUT/mqtts" true; sleep 5
ok "removed from the first broker" "heard '^homeassistant/device/photoframe_[0-9a-f]*/config $'"
ok "one with a certificate of its own is refused" "api GET mqtt | grep 'not trusted by this device' >/dev/null && [ ! -s '$OUT/mqtts' ]"
P1=$(openssl x509 -in "$OUT/mqtt.crt" -noout -fingerprint -sha256 | sed 's/.*=//')
ok "and shown, to compare" 'api GET mqtt | grep -i "\"fingerprint\": *\"$(echo "$P1" | tr -d :)\"" >/dev/null'
open --es panel certificate; sleep 3; tap "Trust this certificate"; sleep 5; open --es panel none     # it shows an invented one
ok "accepts the one on the screen, not the one the broker shows" "api GET mqtt | grep '\"accepted\": *\"0123456789abcdef' >/dev/null && api GET mqtt | grep 'has changed' >/dev/null && [ ! -s '$OUT/mqtts' ]"
api POST mqtt -d "{\"accepted\": \"$P1\"}" >/dev/null; M=$OUT/mqtts
ok "accepted: connects" "heard '/status online' && api GET mqtt | grep '\"trusted\": *\"accepted\"' >/dev/null"
api POST mqtt -d '{"accepted": null}' >/dev/null; sleep 5
ok "forgotten: refused again" "api GET mqtt | grep 'not trusted by this device' >/dev/null"
api POST mqtt -d '{"on": false}' >/dev/null; rm -f "$OUT"/mqtt*
be_home; open --es panel staying; sleep 2; tap "Stay away until"; open --es panel none; sleep 5; old=$(pid)
ok "opened from its icon after it was the home screen: known to be on screen" '[ -n "$(photo)" ] && api POST next | grep "\"ok\"" >/dev/null'
ok "told to stay away: does not restart, as nothing would open it again" "api POST restart | grep 'told to stay away' >/dev/null && sleep 3 && [ '$old' = \"\$(pid)\" ]"
open --es panel staying; sleep 2; tap "Bring the frame back"; pick_home; sh_ pm disable $PKG/$PKG.Home >/dev/null
open --es panel remote; sleep 3; tap "Control over the network" switch; sleep 2; open --es panel none
ok "switched off: nothing listens" "! api GET state >/dev/null"
a forward --remove "tcp:$F" >/dev/null; calm
# the list is drawn again while it looks for new photos: not under a finger
open --es panel storage; sleep 3; now=$(at "Check now") it=$(at Shuffle switch) lost=0
shuffle() { sh_ "grep -o '\"shuffle\":[^,}]*' /data/data/$PKG/files/config.json"; }
for i in $(seq 15); do
	was=$(shuffle); sh_ "input tap $now; sleep 0.$((i % 5 + 1)); input swipe $it $it 80; sleep 0.6"
	[ "$(shuffle)" != "$was" ] || lost=$((lost + 1))
done
ok "quick taps in Settings: none of 15 is lost ($lost)" "[ $lost = 0 ]"; open --es panel none; calm

N=1 config 1000 3600 ''; panel staying staying; be_home; panel staying home
open --es panel staying; sleep 2; tap "Stay away until"
open --es panel none; sleep 8           # opened again, it looks for new photos first
open --es panel bar; shot away 1; panel staying staying-away; calm; sh_ pm disable $PKG/$PKG.Home >/dev/null
rm -f "$OUT"/x*.png

if [ "${1:-}" = update ]; then
	[ $bad = 0 ] || { echo "not updated" >&2; exit 1; }
	mkdir -p "$WANT"; cp "$OUT"/*.png "$WANT/"; echo "updated $WANT"; exit; fi
for f in $( (ls "$OUT"; ls "$WANT" 2>/dev/null) | grep '\.png$' | sort -u); do
	printf '%-26s ' "$f"
	if [ ! -f "$WANT/$f" ]; then echo new
	elif [ ! -f "$OUT/$f" ]; then echo missing
	else java android/test/ShotDiff.java "$WANT/$f" "$OUT/$f" "$OUT/${f%.png}.diff.png" && continue; fi
	echo "$f" >> "$OUT/changed.txt"
done
[ $bad = 0 ] || exit 1
[ ! -f "$OUT/changed.txt" ] || exit 3    # only pictures changed
