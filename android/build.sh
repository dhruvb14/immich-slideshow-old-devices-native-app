#!/bin/bash
# Builds build/android/PhotoFrame.apk, for Android 5 and newer on any processor.
# Needs Java and the Android SDK (platform 34 or newer, build-tools); no Gradle.
set -euo pipefail
cd "$(dirname "$0")/.."
. android/env.sh
[ -n "$SDK" ] || { echo "Android SDK not found: set ANDROID_HOME" >&2; exit 2; }
BT=$(ls -d "$SDK"/build-tools/[0-9]* | sort -V | tail -1)
JAR=$SDK/platforms/android-34/android.jar
[ -f "$JAR" ] || JAR=$(ls "$SDK"/platforms/android-3[5-9]/android.jar 2>/dev/null | head -1)
[ -f "$JAR" ] || { echo "no Android platform 34: sdkmanager 'platforms;android-34'" >&2; exit 2; }
V=$(cat VERSION); IFS=. read -r MA MI PA <<< "$V"       # 1.2.3 is version code 10203
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT        # everything but the result
mkdir -p build/android "$T"/res/drawable "$T"/gen "$T"/classes "$T"/dex
cp -R android/res/. "$T/res/"; cp pkg/icon@2x.png "$T/res/drawable/icon.png"
"$BT/aapt2" compile --dir "$T/res" -o "$T/res.zip"
"$BT/aapt2" link -o "$T/app.zip" -I "$JAR" --manifest android/AndroidManifest.xml --version-name "$V" --version-code $((MA * 10000 + MI * 100 + PA)) --java "$T/gen" "$T/res.zip"
find android/src "$T/gen" -name '*.java' > "$T/sources"
javac -Xlint:-options -nowarn -source 8 -target 8 -bootclasspath "$JAR:$BT/core-lambda-stubs.jar" -d "$T/classes" @"$T/sources" 2>&1 | { grep -v '^Note:' || true; }
"$BT/d8" --release --min-api 21 --lib "$JAR" --output "$T/dex" $(find "$T/classes" -name '*.class')
(cd "$T/dex" && zip -q ../app.zip classes.dex); zip -qj "$T/app.zip" web/page.html
"$BT/zipalign" -f 4 "$T/app.zip" "$T/aligned.apk"
# The key every Android developer's computer has, or the one of the releases
# (KEYSTORE and KEYSTORE_PASS); an update needs the same one.
K=${KEYSTORE:-$HOME/.android/debug.keystore}
if [ ! -f "$K" ]; then
	mkdir -p "$(dirname "$K")"
	keytool -genkeypair -keystore "$K" -storepass android -keypass android -alias androiddebugkey -dname "CN=Android Debug,O=Android,C=US" -keyalg RSA -keysize 2048 -validity 10000 2>/dev/null
fi
APK=build/android/PhotoFrame.apk
export KEYSTORE_PASS=${KEYSTORE_PASS:-android}
quiet() { "$@" 2> "$T/err" || { cat "$T/err" >&2; return 1; }; }    # warnings of a newer Java
quiet "$BT/apksigner" sign --ks "$K" --ks-pass env:KEYSTORE_PASS --min-sdk-version 21 --out $APK "$T/aligned.apk"
quiet "$BT/apksigner" verify --min-sdk-version 21 $APK
echo "ok: $APK $V, $(wc -c < $APK | tr -d ' ') bytes"
