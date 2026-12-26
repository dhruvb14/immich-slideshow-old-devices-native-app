#!/bin/bash
# test/all.sh              every test of both apps, as GitHub runs them: before each push
# test/all.sh 21 34        the same, with only these Android versions (API levels)
# What does not depend on each other runs at once.  Each part's output is in build/all/.
set -uo pipefail
cd "$(dirname "$0")/.."
VERSIONS=${*:-$(cat android/test/versions)}
AT_ONCE=${AT_ONCE:-2}                   # emulators; each needs 2 GB
L=build/all; mkdir -p $L; rm -f $L/*.txt $L/*.failed
part() {        # part NAME COMMAND...
	local n=$1 s=$SECONDS; shift
	if "$@" > "$L/$n.txt" 2>&1 </dev/null; then echo "ok   $n ($((SECONDS - s)) s)"
	else echo "FAIL $n ($((SECONDS - s)) s): $L/$n.txt"; touch "$L/$n.failed"; fi
}
scripts() { local f; for f in *.sh test/*.sh android/*.sh android/test/*.sh; do bash -n "$f" || return 1; done; }
android() {     # android API PORT: both kinds, on one emulator
	local r=0
	android/test/emulator.sh "$1" "$2" || return 1
	for what in screens staying; do SERIAL=emulator-$2 android/test/device.sh $what || r=1; done
	local p; p=$(cat "build/android/emulator-$2.pid"); kill "$p"
	for _ in $(seq 30); do kill -0 "$p" 2>/dev/null || break; sleep 1; done
	return $r
}

part scripts scripts
part release test/release.sh &
part ipad-logic test/run.sh &
part ipad-screens test/screens.sh &
part ipad-package ./package.sh &
part android-logic android/test/run.sh &
part android-build android/build.sh
if [ ! -e $L/android-build.failed ]; then
	port=5600       # one for each version: adb loses an emulator on a port just freed
	for ((i = 0; i < AT_ONCE; i++)); do     # each takes every AT_ONCEth version
		( n=0; for v in $VERSIONS; do [ $((n++ % AT_ONCE)) = $i ] && part "android-$v" android "$v" $((port + 2 * v)); done ) &
	done
fi
wait
if ls $L/*.failed >/dev/null 2>&1; then echo "NOT READY TO PUSH"; exit 1; fi
echo "all passed in $((SECONDS / 60)) min"
