#!/bin/bash
# android/test/emulator.sh API [PORT]    start an emulator without a window and wait for it.
# Its system image has to be there: sdkmanager "emulator" "system-images;android-API;default;ARCH"
set -euo pipefail
cd "$(dirname "$0")/../.."
. android/env.sh
API=${1:?usage: emulator.sh API [PORT]} PORT=${2:-5580}
case $(uname -m) in arm64|aarch64) ARCH=arm64-v8a;; *) ARCH=x86_64;; esac
export ANDROID_AVD_HOME=$PWD/build/android/avd
mkdir -p "$ANDROID_AVD_HOME"
PATH=$PATH:$SDK/cmdline-tools/latest/bin
echo no | avdmanager create avd --force -n "frame$API-$PORT" -k "system-images;android-$API;default;$ARCH" >/dev/null 2>&1 || { echo "no system image for Android API $API here" >&2; exit 2; }
printf 'hw.ramSize=2048\nhw.lcd.width=800\nhw.lcd.height=1280\nhw.lcd.density=160\ndisk.dataPartition.size=6G\n' >> "$ANDROID_AVD_HOME/frame$API-$PORT.avd/config.ini"
nohup emulator -avd "frame$API-$PORT" -port "$PORT" -no-window -no-audio -no-snapshot -no-boot-anim -gpu swiftshader_indirect > build/android/emulator-$PORT.log 2>&1 &
echo $! > build/android/emulator-$PORT.pid
for _ in $(seq 150); do
	r=0     # now and then adb hangs for ever while Android starts
	up=$(perl -e 'alarm 10; exec @ARGV' adb -s emulator-$PORT shell getprop sys.boot_completed 2>/dev/null </dev/null | tr -d '\r') || r=$?
	[ "$up" = 1 ] && { echo "ready: emulator-$PORT"; exit; }
	[ $r != 142 ] || perl -e 'alarm 10; exec @ARGV' adb -s emulator-$PORT reconnect >/dev/null 2>&1 || true
	sleep 2
done
tail -20 build/android/emulator-$PORT.log >&2; exit 1
