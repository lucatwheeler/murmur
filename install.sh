#!/bin/bash
# Installs Murmur to ~/Applications and starts it at login.
#
# The app is deliberately installed OUTSIDE the build directory: ./build.sh wipes
# build/Murmur.app on every run, which would kill the running app and invalidate its
# Accessibility grant. The installed copy is stable.
#
# Usage: ./install.sh          install + start at login
#        ./install.sh --uninstall
set -euo pipefail
cd "$(dirname "$0")"

DEST="$HOME/Applications/Murmur.app"
AGENT="$HOME/Library/LaunchAgents/com.ltw.murmur.plist"
LABEL="com.ltw.murmur"

if [ "${1:-}" = "--uninstall" ]; then
  echo "==> Stopping"
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  pkill -x Murmur 2>/dev/null || true
  rm -f "$AGENT"
  rm -rf "$DEST"
  echo "==> Removed. Your vocabulary and history are kept in"
  echo "    ~/Library/Application Support/Murmur"
  exit 0
fi

echo "==> Building"
./build.sh >/dev/null

echo "==> Stopping any running copy"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
pkill -x Murmur 2>/dev/null || true
sleep 1

echo "==> Installing to $DEST"
mkdir -p "$HOME/Applications"
rm -rf "$DEST"
cp -R build/Murmur.app "$DEST"

echo "==> Writing launch agent"
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$DEST/Contents/MacOS/Murmur</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <!-- Restart if it crashes, but respect a deliberate Quit from the menu. -->
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key>
        <false/>
    </dict>
    <key>ProcessType</key>
    <string>Interactive</string>
    <key>StandardErrorPath</key>
    <string>/tmp/murmur.err.log</string>
</dict>
</plist>
PLIST

echo "==> Starting"
launchctl bootstrap "gui/$(id -u)" "$AGENT"
sleep 2

if pgrep -x Murmur >/dev/null; then
  echo "==> Running. It will start automatically at login."
else
  echo "==> Did not start — check /tmp/murmur.err.log"
  exit 1
fi

echo ""
"$DEST/Contents/MacOS/Murmur" --doctor || true
