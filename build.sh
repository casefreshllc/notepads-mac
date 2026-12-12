#!/bin/bash
# Builds Notepads.app and installs it into /Applications.
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v swift >/dev/null 2>&1; then
  echo "Swift isn't installed. Run this first, then try again:"
  echo "    xcode-select --install"
  exit 1
fi

echo "Building Notepads (this takes a minute the first time)…"
bash scripts/package.sh

# Quit a running copy so the new one replaces it cleanly (your tabs are saved on quit).
osascript -e 'tell application id "com.steven.notepads-mac" to quit' >/dev/null 2>&1 || true
sleep 1

rm -rf "/Applications/Notepads.app"
cp -R "build/Notepads.app" /Applications/
echo "Installed to /Applications/Notepads.app"
open "/Applications/Notepads.app"
