#!/bin/bash
# Builds build/ImmichFrame.app and build/immichframe-keeper for an iPad 2 on
# iOS 9.  Needs only Apple's Command Line Tools: Foundation's headers come from
# the macOS SDK, UIKit's few declarations from src/UIKitMini.h, and symbols are
# looked up on the iPad at run time.  Signing (ldid) happens on the iPad.
set -euo pipefail
cd "$(dirname "$0")"
SDK=$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX15*.sdk 2>/dev/null | head -1)
[ -n "$SDK" ] || SDK=$(xcrun --sdk macosx --show-sdk-path)
T="-target armv7-apple-ios9.0"
CF="$T -isysroot $SDK -marm -Os -Wall -Wno-incompatible-sysroot -Wno-deprecated-declarations"
LD="$T -nostdlib -Wl,-undefined,dynamic_lookup -Wl,-w"
B=build; APP=$B/ImmichFrame.app
rm -rf "$APP" "$B"/*.o "$B"/immichframe-keeper "$B"/*.deb; mkdir -p "$APP"

clang $CF -c src/keeper.c -o $B/keeper.o
clang $LD $B/keeper.o stubs/{libSystem,CoreFoundation}.tbd -o $B/immichframe-keeper 2>/dev/null

OBJS=
for f in src/*.m; do
	o=$B/$(basename "$f" .m).o
	clang $CF -fobjc-arc -fblocks -Isrc -c "$f" -o "$o"
	OBJS="$OBJS $o"
done
clang $LD $OBJS stubs/*.tbd -o $APP/ImmichFrame 2>/dev/null
cp pkg/icon.png pkg/icon@2x.png web/page.html $APP/
sed "s/>VERSION</>$(cat VERSION)</" pkg/Info.plist > $APP/Info.plist
echo "ok: $APP $(stat -f%z $APP/ImmichFrame) bytes"
