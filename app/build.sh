#!/bin/bash
# Builds "PoE2 Boost.app" and installs it into /Applications.
# Needs only the Command Line Tools (xcode-select --install); full Xcode is not required.
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="PoE2 Boost"
EXEC="PoE2Boost"
ARCH="$(uname -m)"

echo "▸ Building the app…"
swift build -c release --arch "$ARCH"
BIN="$(swift build -c release --arch "$ARCH" --show-bin-path)/$EXEC"

OUT="build/$APP_NAME.app"
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp "$BIN" "$OUT/Contents/MacOS/$EXEC"
cp Resources/Info.plist "$OUT/Contents/Info.plist"
cp Resources/AppIcon.icns "$OUT/Contents/Resources/AppIcon.icns"

# The setup script and the standalone patch ship inside the app (used by the "Install boost" button).
cp ../poe2-boost-standalone.sh "$OUT/Contents/Resources/"
cp ../patches/standalone.py "$OUT/Contents/Resources/"
chmod +x "$OUT/Contents/Resources/poe2-boost-standalone.sh"

codesign --force --sign - --timestamp=none "$OUT"

if [[ "${1:-}" == "--no-install" ]]; then
  echo "✓ Built: $OUT"
  exit 0
fi

echo "▸ Installing into /Applications"
pkill -x "$EXEC" 2>/dev/null || true
rm -rf "/Applications/$APP_NAME.app"
cp -R "$OUT" /Applications/
touch "/Applications/$APP_NAME.app"
open "/Applications/$APP_NAME.app"
echo "✓ Installed: /Applications/$APP_NAME.app"
