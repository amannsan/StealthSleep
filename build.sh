#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SRC_DIR="$SCRIPT_DIR/Sources/StealthSleep"
BUNDLE_ID="io.github.amannsan.StealthSleep"

BUILD_ONLY=false
if [[ "${1:-}" == "--build-only" ]]; then
  BUILD_ONLY=true
fi

if $BUILD_ONLY; then
  OUT_BASE="${OUT_DIR:-$SCRIPT_DIR/build}"
  APP_DIR="$OUT_BASE/StealthSleep.app"
else
  INSTALL_DIR="${INSTALL_DIR:-$HOME/Applications}"
  APP_DIR="$INSTALL_DIR/StealthSleep.app"
fi

BIN_PATH="$APP_DIR/Contents/MacOS/StealthSleep"

echo "==> Building StealthSleep..."
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

swiftc \
  -O \
  -framework AppKit \
  -framework Carbon \
  -framework CoreAudio \
  -framework CoreGraphics \
  -framework ApplicationServices \
  -framework IOKit \
  -framework OpenDirectory \
  -framework ServiceManagement \
  "$SRC_DIR/Localization.swift" \
  "$SRC_DIR/HardwareController.swift" \
  "$SRC_DIR/ClamshellController.swift" \
  "$SRC_DIR/KeyTranslator.swift" \
  "$SRC_DIR/PasswordVerifier.swift" \
  "$SRC_DIR/HotKeyManager.swift" \
  "$SRC_DIR/StealthController.swift" \
  "$SRC_DIR/SocketBridge.swift" \
  "$SRC_DIR/MenuBarApp.swift" \
  "$SRC_DIR/main.swift" \
  -o "$BIN_PATH"

cp "$SCRIPT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$SCRIPT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"

echo "==> Code signing app bundle ($BUNDLE_ID)..."
codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

if $BUILD_ONLY; then
  echo "==> Build complete (--build-only): $APP_DIR"
  exit 0
fi

echo "==> Installing CLI symlink..."
mkdir -p "$HOME/.local/bin"
ln -sf "$BIN_PATH" "$HOME/.local/bin/stealth-sleep"

INSTALLED_PATH_BIN=""
for candidate_dir in "/opt/homebrew/bin" "/usr/local/bin"; do
  if [[ -d "$candidate_dir" && -w "$candidate_dir" ]]; then
    ln -sf "$BIN_PATH" "$candidate_dir/stealth-sleep"
    INSTALLED_PATH_BIN="$candidate_dir/stealth-sleep"
    break
  fi
done

echo "==> Build & install complete!"
echo "    App: $APP_DIR"
echo "    CLI: $HOME/.local/bin/stealth-sleep"
if [[ -n "$INSTALLED_PATH_BIN" ]]; then
  echo "    CLI (PATH): $INSTALLED_PATH_BIN"
else
  echo "    Tip: Add \"$HOME/.local/bin\" to your PATH to invoke \`stealth-sleep\` directly."
fi
