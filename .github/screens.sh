#!/bin/bash
# .github/screens.sh DEVICE COMMAND...   runs a test that compares pictures with those in
# test/screenshots/DEVICE.  When only pictures changed (it ends with 3)
# it runs again, because GitHub's machines are slow and now and then one is taken too early:
#   as before in one of the two runs     nothing changed, only a warning
#   changed, and the same in both        taken: in build/changed/DEVICE, named in changed.txt;
#                                        it ends with 3, unless PICTURES is true
#   changed, and different each time     an error
# It also tries once more when the device or simulator did not work (it ends with 2).
set -euo pipefail
device=$1 new=build/changed/$1 r=0; shift
case $device in ios) out=build/screens ;; *) out=build/android/screens-${device#android-} ;; esac
same() { case $device in ios) build/sim/shotdiff "$1" "$2" "$tmp/x.png" ;; *) java android/test/ShotDiff.java "$1" "$2" "$tmp/x.png" ;; esac >/dev/null; }
"$@" || r=$?
if [ $r = 2 ]; then echo "::warning::$device did not work: once more"; r=0; "$@" || r=$?; fi
[ $r = 3 ] || exit $r
tmp=$(mktemp -d); cp -R "$out" "$tmp/first"
echo "=== again: are they the same twice?"
r=0; "$@" || r=$?
[ $r = 0 ] || [ $r = 3 ] || exit $r
touch "$out/changed.txt"; bad=0 n=0
for f in $(sort -u "$tmp/first/changed.txt" "$out/changed.txt"); do
	a=$tmp/first/$f b=$out/$f
	if ! grep -qxF "$f" "$tmp/first/changed.txt" || ! grep -qxF "$f" "$out/changed.txt"; then
		echo "::warning::$device: $f differed in one of two runs only; not changed"
	elif { [ ! -f "$a" ] && [ ! -f "$b" ]; } || { [ -f "$a" ] && [ -f "$b" ] && same "$a" "$b"; }; then
		mkdir -p "$new"; echo "$f" >> "$new/changed.txt"; n=$((n + 1)); [ ! -f "$b" ] || cp "$b" "$new/"
	else echo "::error::$device: $f is different each time"; bad=1; [ ! -f "$a" ] || { mkdir -p "$out/first"; cp "$a" "$out/first/"; }; fi
done
[ $bad = 0 ] || { rm -rf "${new:?}"; exit 1; }
[ $n != 0 ] || exit 0
echo "::warning::$n pictures changed on $device"
[ "${PICTURES:-}" = true ] || exit 3
