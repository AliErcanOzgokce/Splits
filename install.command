#!/bin/bash
# Tests, builds and installs Splits to ~/Applications, then opens it.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
exec > >(tee build/build.log) 2>&1

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Apple Command Line Tools gerekli; kurulum penceresi açılıyor."
  echo "Kurulum bitince bu dosyaya tekrar çift tıkla."
  xcode-select --install || true
  exit 1
fi
sw_vers
swiftc --version
echo "SDK $(xcrun --sdk macosx --show-sdk-version)"

TARGET="$(uname -m)-apple-macos14.0"
echo "== Test"
swiftc -swift-version 5 -target "$TARGET" Sources/WorkLog.swift Tests/main.swift -o build/tests
build/tests

echo "== Derleme"
APP="build/Splits.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -parse-as-library -target "$TARGET" Sources/*.swift -o "$APP/Contents/MacOS/Splits"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"

echo "== Kurulum"
DEST="$HOME/Applications/Splits.app"
if [ -d "$DEST" ] && [ "$(defaults read "$DEST/Contents/Info" CFBundleIdentifier 2>/dev/null)" != "com.aliercan.splits" ]; then
  echo "$DEST başka bir uygulamaya ait; dokunulmadı."
  exit 1
fi
pkill -x Splits || true
sleep 1
DATA="$HOME/Library/Application Support/Splits"
mkdir -p "$DATA" "$HOME/Applications"
# The first two days are added only when there is no history yet.
[ -e "$DATA/days.json" ] || cp Resources/first-days.json "$DATA/days.json"
rm -rf "$DEST"
cp -R "$APP" "$DEST"
open "$DEST"
echo "TAMAM: $DEST"
