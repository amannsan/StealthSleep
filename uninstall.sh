#!/usr/bin/env bash
set -euo pipefail

echo "==> Stopping StealthSleep if running..."
for cli in "$(command -v stealth-sleep 2>/dev/null || true)" "$HOME/.local/bin/stealth-sleep"; do
  if [[ -n "$cli" && -x "$cli" ]]; then
    "$cli" quit >/dev/null 2>&1 || true
    break
  fi
done

echo "==> Removing app bundles and CLI symlinks..."
rm -rf "$HOME/Applications/StealthSleep.app"
rm -f "$HOME/.local/bin/stealth-sleep"

for candidate in "/opt/homebrew/bin/stealth-sleep" "/usr/local/bin/stealth-sleep"; do
  if [[ -L "$candidate" ]]; then
    rm -f "$candidate"
  fi
done

rm -f "/tmp/stealth-sleep-$(id -u).sock"

echo "==> Uninstall complete."
echo "    Note: If you installed into /Applications/StealthSleep.app, remove it manually."
echo "    You may also remove StealthSleep from System Settings -> Privacy & Security -> Accessibility."
