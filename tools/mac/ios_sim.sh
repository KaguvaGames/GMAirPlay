#!/bin/bash
# Builds the GMAirPlay demo (Autotest config) for the iOS SIMULATOR and runs its autotest there, with a second screen: the
# simulator's virtual external display (no window, nothing to see on this Mac). Never touches a real device: it uses its own simulator
# "gmairplay_autotest_sim".
#     bash tools/mac/ios_sim.sh [work folder]
# Where ~/tools/heavy.sh and ~/tools/simlock.sh exist (a Mac shared by several jobs), the build and the simulator each wait
# for their turn: call this script directly, not through them. The simulator is shut down at the end, also after an error.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="${1:-/tmp/gmairplay_x/sim}"
OUT="$WORK/out"; SIM_NAME="gmairplay_autotest_sim"; BUNDLE="com.kaguva.gmairplay"
turn() { local T="$HOME/tools/$1"; shift; if [ -f "$T" ]; then bash "$T" "$@"; else "$@"; fi; }
if [ -z "${GMAIRPLAY_SIM_TURN:-}" ]; then
    CONFIG=Autotest TARGETS=iphonesimulator turn heavy.sh bash "$ROOT/tools/mac/ios_build.sh" "$WORK" || exit 1
    GMAIRPLAY_SIM_TURN=1 turn simlock.sh bash "$0" "$WORK"
    exit $?
fi
APP="$WORK/dd/Build/Products/Release-iphonesimulator/GMAirPlay.app"

# An app linked with the iOS 27 SDK must use UIKit scenes, and GameMaker 2024.14's does not: iOS 27 stops it at start.
# For this simulator test only, mark the program as linked with the iOS 18 SDK and sign it again (ad hoc).
lipo -thin arm64 "$APP/GMAirPlay" -output "$APP/thin" 2>/dev/null && mv "$APP/thin" "$APP/GMAirPlay"
vtool -set-build-version 7 15.0 18.0 -replace -output "$APP/tmp" "$APP/GMAirPlay" 2>/dev/null && mv "$APP/tmp" "$APP/GMAirPlay"
codesign -f -s - --deep "$APP" 2>/dev/null

UDID=$(xcrun simctl list devices | grep " $SIM_NAME (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
if [ -z "$UDID" ]; then
    RUNTIME=$(xcrun simctl list runtimes | grep -E "^iOS " | grep -v unavailable | tail -1 | sed -E 's/.* - (com\.apple\.[^ ]+).*/\1/')
    TYPE=$(xcrun simctl list devicetypes | grep -E "^iPhone 17 \(" | head -1 | sed -E 's/.*\((com\.apple\.[^)]+)\).*/\1/')
    UDID=$(xcrun simctl create "$SIM_NAME" "$TYPE" "$RUNTIME"); echo "created $SIM_NAME $UDID"
fi
SERVER=""; LPID=""
finish() { xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null; xcrun simctl shutdown "$UDID" 2>/dev/null; kill $SERVER $LPID 2>/dev/null; }
trap finish EXIT
trap 'exit 1' INT TERM HUP
xcrun simctl boot "$UDID" 2>/dev/null
xcrun simctl bootstatus "$UDID" -b > /dev/null 2>&1
# the second screen
xcrun simctl io "$UDID" screenConfig --display=external power on
xcrun simctl io "$UDID" screenConfig --display=external geometry 1280x720
sleep 3
xcrun simctl uninstall "$UDID" "$BUNDLE" 2>/dev/null
xcrun simctl install "$UDID" "$APP" || { echo "INSTALL FAILED"; exit 1; }
DATA=$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)
perl "$ROOT/tools/mac/media_server.pl" "$OUT/url.txt" 900 & SERVER=$!
sleep 1
for D in "$DATA/Documents" "$DATA/Library/Application Support" "$DATA/Library"; do mkdir -p "$D"; cp "$OUT/url.txt" "$D/gmairplay_autotest_media.txt"; done
xcrun simctl launch --console-pty "$UDID" "$BUNDLE" > "$OUT/console.log" 2>&1 & LPID=$!
LOG=""; SECS=0
while [ $SECS -lt 300 ]; do
    sleep 1; SECS=$((SECS + 1))
    LOG=$(find "$DATA" -name gmairplay_autotest_log.txt 2>/dev/null | head -1)
    [ -n "$LOG" ] && grep -q "GameMaker draws as before" "$LOG" && [ ! -f "$OUT/second.png" ] && xcrun simctl io "$UDID" screenshot --display=external "$OUT/second.png" > /dev/null 2>&1
    [ -n "$LOG" ] && grep -q "RESULT" "$LOG" && { sleep 5; xcrun simctl io "$UDID" screenshot "$OUT/phone.png" > /dev/null 2>&1; break; }
    grep -q "ERROR in action" "$OUT/console.log" && break
done
[ -n "$LOG" ] && { cp "$LOG" "$OUT/"; cat "$LOG"; } || { echo "NO LOG after $SECS s"; tail -20 "$OUT/console.log"; }
echo "output: $OUT"
