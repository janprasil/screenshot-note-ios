#!/bin/sh
# Takes App Store screenshots of the demo, in Czech and English.
# Usage: scripts/app-store-screenshots.sh [simulator] (default iPhone 17 Pro Max, 6.9").
set -eu
cd "$(dirname "$0")/.."
SIM="${1:-iPhone 17 Pro Max}"
OUT="${OUT:-build/app-store-screenshots}"
BUNDLE=cz.janprasil.screenshotnote.ios
DERIVED=build/derived

UDID=$(xcrun simctl list devices available | grep -F "    $SIM (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
[ -n "$UDID" ] || { echo "Simulator $SIM not found" >&2; exit 1; }

xcodegen generate -q
xcodebuild -scheme ScreenshotNote -destination "id=$UDID" \
  -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO build -quiet
APP="$DERIVED/Build/Products/Debug-iphonesimulator/Screenshot Note.app"
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null
# Clean status bar like on Apple's website.
xcrun simctl status_bar "$UDID" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3
trap 'xcrun simctl status_bar "$UDID" clear' EXIT
xcrun simctl install "$UDID" "$APP"

shoot() { # language, locale, name, arguments
  lang=$1 locale=$2 name=$3
  shift 3
  xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
  xcrun simctl launch "$UDID" "$BUNDLE" -AppleLanguages "($lang)" -AppleLocale "$locale" "$@" >/dev/null
  sleep "${SLEEP:-4}"
  mkdir -p "$OUT/$lang"
  xcrun simctl io "$UDID" screenshot "$OUT/$lang/$name.png" >/dev/null
}

for lang in cs en; do
  if [ "$lang" = cs ]; then locale=cs_CZ; else locale=en_US; fi
  shoot "$lang" "$locale" 1-home -SNDemo
  shoot "$lang" "$locale" 2-remote -SNDemo -SNScreen remote
  shoot "$lang" "$locale" 3-record -SNDemo -SNScreen record
  shoot "$lang" "$locale" 4-dial -SNPreviewStart
  shoot "$lang" "$locale" 5-settings -SNDemo -SNScreen settings
done
echo "Screenshots: $OUT"
