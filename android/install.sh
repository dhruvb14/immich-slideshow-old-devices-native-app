#!/bin/bash
# android/install.sh [ADDRESS]    install or update the app on an Android device,
#                                 by USB, or at ADDRESS (IP or IP:PORT) by Wi-Fi
# Settings already there are kept; sources.local.json is used only when there are
# none yet.  To remove the app, uninstall it on the device as any other.
set -euo pipefail
cd "$(dirname "$0")/.."
. android/env.sh
command -v adb >/dev/null || { echo "adb is missing: brew install android-platform-tools" >&2; exit 2; }
if [ -n "${1:-}" ]; then
	case $1 in *:*) S=$1;; *) S=$1:5555;; esac
	adb connect "$S" | grep -v "^already" || true
else
	S=$(adb devices | awk '$2 == "device" {print $1}')
	[ -n "$S" ] || { echo "No device. Is USB debugging on, and allowed on the device's screen? 'adb devices' lists what is there." >&2; exit 2; }
	[ "$(echo "$S" | wc -l)" -eq 1 ] || { printf 'Several devices, name one:\n%s\n' "$S" >&2; exit 2; }
fi
[ -f build/android/PhotoFrame.apk ] || android/build.sh
if ! R=$(adb -s "$S" install -r build/android/PhotoFrame.apk 2>&1); then R="$R FAILED"; fi
case $R in
*UPDATE_INCOMPATIBLE*) echo "The app there was built on another computer. Uninstall it on the device first; this removes its settings and photos." >&2; exit 1;;
*FAILED*|*Failure*) echo "$R" >&2; exit 1;;
esac
set -- shell am start -n org.immichframe.app/.FrameActivity
if [ -f sources.local.json ]; then set -- "$@" --es config "$(base64 < sources.local.json | tr -d '\n')"; fi
adb -s "$S" "$@" </dev/null >/dev/null
echo "installed on $S"
if [ "$(adb -s "$S" shell getprop ro.build.version.sdk </dev/null | tr -d '\r')" -ge 29 ]; then
	echo "Now on the device: Settings > Be the home screen, so that it comes back after a restart or a crash."
fi
