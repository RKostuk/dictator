#!/usr/bin/env bash
# Builds "Слово" (Dictator.app) from the Swift package.
# Requires macOS 14+ on Apple silicon and Xcode 16+ (or its Command Line Tools).
#
#   ./scripts/build-app.sh            # release build into build/Dictator.app
#   ./scripts/build-app.sh --open     # build and launch
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
APP="build/Dictator.app"

# With only Command Line Tools installed, the macOS 27 SDK declares SwiftUI's @State
# as a macro whose plugin (SwiftUIMacros) ships only with Xcode. Fall back to the
# macOS 26 SDK, where @State is still a plain property wrapper.
if [ -z "${SDKROOT:-}" ] && [ "$(xcode-select -p)" = "/Library/Developer/CommandLineTools" ]; then
  for sdk in /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk; do
    if [ -d "$sdk" ]; then export SDKROOT="$sdk"; echo "→ using SDK $sdk"; break; fi
  done
fi

echo "→ swift build ($CONFIG)…"
swift build -c "$CONFIG" --product Dictator
swift build -c "$CONFIG" --product dictator-mcp
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

echo "→ assembling ${APP}…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Dictator" "$APP/Contents/MacOS/Dictator"
cp "$BIN_DIR/dictator-mcp" "$APP/Contents/MacOS/dictator-mcp"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ -f Resources/AppIcon.icns ]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" || true
fi
# SwiftPM resource bundles from dependencies (FluidAudio) must ship next to the binary's resources.
find "$BIN_DIR" -maxdepth 1 -name '*.bundle' -exec cp -R {} "$APP/Contents/Resources/" \;

# macOS ties the Accessibility (paste) and microphone permissions to the signature.
# An ad-hoc signature changes on every build, so a permission granted to one build
# silently stops working for the next. Sign with a real identity when one exists
# (SIGN_IDENTITY overrides; the first valid code-signing identity is used otherwise).
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/^ *[0-9]+\)/ {print $2; exit}')}"
if [ -n "$IDENTITY" ]; then
  echo "→ signing with \"$IDENTITY\"…"
  codesign --force --deep --sign "$IDENTITY" "$APP"
else
  echo "→ signing (ad-hoc; re-grant Accessibility after each build)…"
  codesign --force --deep --sign - "$APP"
fi

echo "✓ Built $(pwd)/$APP"

if [ "${1:-}" = "--open" ]; then
  open "$APP"
fi
