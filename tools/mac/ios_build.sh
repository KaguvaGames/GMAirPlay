#!/bin/bash
# Builds GMAirPlay.zip (the iOS xcframework) and links the demo for a real device and for the simulator, without signing.
#     bash tools/mac/ios_build.sh [work folder]
# It proves that everything compiles and links; AirPlay needs a device and a TV (TESTING.md).
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="${1:-/tmp/gmairplay_x/ios}"
export PATH="$HOME/tools/bin:$PATH"
RT=$(ls -d /Users/Shared/GameMakerStudio2/Cache/runtimes/runtime-* | sort -V | tail -1)
IGOR="$RT/bin/igor/osx/arm64/Igor"
UF=$(dirname "$(ls -t "$HOME/Library/Application Support/GameMakerStudio2"/*/licence.plist | head -1)")
OUT="$WORK/out"
rm -rf "$WORK"; mkdir -p "$WORK/proj" "$OUT"

echo "== xcframework"
EXT="$ROOT/source/GMAirPlay_gml/extensions/GMAirPlay/source"
(cd "$EXT" && cmake --preset ios-xcframework-native-release > "$OUT/cmake.log" 2>&1 \
    && cmake --build --preset gmairplay-ios-xcframework-native-release >> "$OUT/cmake.log" 2>&1) \
    || { echo "XCFRAMEWORK BUILD FAILED"; grep -E "error" "$OUT/cmake.log" | head -20; exit 1; }
grep -E "warning:" "$OUT/cmake.log" | grep -v "has no symbols" | sort -u | head -10

echo "== igor ($(basename "$RT"))"
# build a copy of the project, never the repo folder (Igor writes beside it)
cp -R "$ROOT/source/GMAirPlay_gml/." "$WORK/proj/"
rm -rf "$WORK/proj/extensions/GMAirPlay/source"
(cd "$WORK" && "$IGOR" -j=8 "--project=$WORK/proj/GMAirPlay.yyp" --config="${CONFIG:-Default}" "--rp=$RT" "--uf=$UF" \
    "--cache=$WORK/cache" "--temp=$WORK/temp" "--of=$WORK/bin/game.ios" "--tf=$WORK/bin/GMAirPlay.ipa" -r=VM -- ios Package \
    > "$OUT/igor.log" 2>&1)
XP="$WORK/bin/GMAirPlay"
[ -d "$XP/GMAirPlay.xcodeproj" ] || { echo "IGOR MADE NO XCODE PROJECT"; grep -iE "error" "$OUT/igor.log" | head -20; exit 1; }
# Igor leaves Fw/ empty when it runs on the Mac itself (the IDE unzips the framework when it builds remotely)
unzip -q -o "$WORK/proj/extensions/GMAirPlay/iOSSourceFromMac/GMAirPlay.zip" -d "$XP/Fw"

for TARGET in ${TARGETS:-iphoneos iphonesimulator}; do
    echo "== xcodebuild $TARGET (no signing)"
    PLATFORM="iOS"; [ $TARGET = iphonesimulator ] && PLATFORM="iOS Simulator"
    (cd "$XP" && xcodebuild -project GMAirPlay.xcodeproj -scheme GMAirPlay -configuration Release -sdk $TARGET \
        -destination "generic/platform=$PLATFORM" -derivedDataPath "$WORK/dd" CODE_SIGNING_ALLOWED=NO \
        IPHONEOS_DEPLOYMENT_TARGET=15.0 build > "$OUT/xcodebuild_$TARGET.log" 2>&1)
    if ! grep -q "BUILD SUCCEEDED" "$OUT/xcodebuild_$TARGET.log"; then
        echo "FAILED"; grep -E "error:|Undefined symbols|referenced from" "$OUT/xcodebuild_$TARGET.log" | sort -u | head -30; exit 1
    fi
    APP="$WORK/dd/Build/Products/Release-$TARGET/GMAirPlay.app"
    echo "ok: $APP ($(lipo -archs "$APP/GMAirPlay"))"
    plutil -p "$APP/Info.plist" | grep -A3 -E "UIBackgroundModes|MinimumOS|SceneManifest|DTSDKName"
    # without the framework in GMAirPlay.yy the app links too, but has no GMAirPlay in it
    nm "$APP/GMAirPlay" 2>/dev/null | grep -q "OBJC_CLASS_\$_GMAirPlayBridge" || { echo "FAILED: GMAirPlay is not in the app"; exit 1; }
    otool -L "$APP/GMAirPlay" | grep -E "AVKit|AVFoundation|CoreMedia"
done
