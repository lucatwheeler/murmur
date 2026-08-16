#!/bin/bash
# Builds Murmur.app with swiftc directly — no xcodebuild, no Xcode plugins.
# Usage: ./build.sh [--run]
set -euo pipefail

cd "$(dirname "$0")"

APP="build/Murmur.app"
CONTENTS="$APP/Contents"
SDK="$(xcrun --show-sdk-path --sdk macosx)"
TARGET="arm64-apple-macos26.0"

echo "==> Cleaning"
rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

echo "==> Compiling"
# shellcheck disable=SC2046
xcrun swiftc \
  -target "$TARGET" \
  -sdk "$SDK" \
  -O \
  -swift-version 6 \
  -enable-upcoming-feature StrictConcurrency \
  -default-isolation MainActor \
  -framework AppKit \
  -framework AVFoundation \
  -framework Speech \
  -framework FoundationModels \
  -o "$CONTENTS/MacOS/Murmur" \
  $(find Murmur -name '*.swift')

echo "==> Writing Info.plist"
cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Murmur</string>
    <key>CFBundleDisplayName</key><string>Murmur</string>
    <key>CFBundleExecutable</key><string>Murmur</string>
    <key>CFBundleIdentifier</key><string>com.ltw.murmur</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSUIElement</key><true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Murmur listens to your voice so it can type what you say.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Murmur transcribes your speech on-device to turn it into text.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Murmur needs this to insert text into the app you are using.</string>
</dict>
</plist>
PLIST

echo "==> Signing"
# Accessibility requires a stable code signature; ad-hoc works but the permission must be
# re-granted whenever the signature changes.
IDENTITY="$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')"
if [ -n "$IDENTITY" ]; then
  echo "    identity: $IDENTITY"
  codesign --force --deep --options runtime \
    --entitlements Murmur/Murmur.entitlements \
    --sign "$IDENTITY" "$APP"
else
  echo "    no Developer identity found — signing ad-hoc"
  codesign --force --deep --sign - --entitlements Murmur/Murmur.entitlements "$APP"
fi

echo "==> Built $APP"

if [ "${1:-}" = "--run" ]; then
  echo "==> Launching"
  pkill -x Murmur 2>/dev/null || true
  sleep 0.5
  open "$APP"
fi
