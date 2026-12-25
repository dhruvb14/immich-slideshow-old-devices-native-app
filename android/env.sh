# Finds the Android SDK and Java; sourced by the scripts here.
if [ -z "${JAVA_HOME:-}" ] && [ -d /opt/homebrew/opt/openjdk ]; then export JAVA_HOME=/opt/homebrew/opt/openjdk; fi
if [ -n "${JAVA_HOME:-}" ]; then PATH=$JAVA_HOME/bin:$PATH; fi
java -version >/dev/null 2>&1 || { echo "Java is missing (brew install openjdk, or a JDK 11 or newer)" >&2; exit 2; }
for SDK in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}" ~/Library/Android/sdk ~/Android/Sdk /opt/homebrew/share/android-commandlinetools; do
	if [ -n "$SDK" ] && [ -d "$SDK/platforms" ]; then break; fi
	SDK=
done
if [ -n "$SDK" ]; then PATH=$SDK/platform-tools:$SDK/emulator:$PATH; fi
