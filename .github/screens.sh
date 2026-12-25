#!/bin/bash
# .github/screens.sh DEVICE COMMAND...   runs a test that compares pictures with those in
# test/screenshots/DEVICE.  When only pictures changed (it ends with 3) and PICTURES is true,
# it takes them, and runs the test again: they have to be the same twice.  The new ones are
# then in build/changed/DEVICE, with their names in changed.txt.
set -euo pipefail
device=$1 want=test/screenshots/$1 new=build/changed/$1 r=0; shift
"$@" || r=$?
[ $r = 3 ] && [ "${PICTURES:-}" = true ] || exit $r
case $device in ios) out=build/screens ;; *) out=build/android/screens-${device#android-} ;; esac
keep=$(mktemp -d); mkdir -p "$want"
cp "$out/changed.txt" "$keep/"
while read -r f; do
	if [ -f "$out/$f" ]; then cp "$out/$f" "$want/"; cp "$out/$f" "$keep/"; else rm -f "${want:?}/$f"; fi
done < "$out/changed.txt"
echo "=== again, with the new pictures: are they the same twice?"
"$@" || { echo "::error::not the same pictures twice, or a test failed"; exit 1; }
mkdir -p "$new"; cp "$keep"/* "$new/"
echo "::warning::$(wc -l < "$new/changed.txt" | tr -d ' ') pictures changed on $device"
