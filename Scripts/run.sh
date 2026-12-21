#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/MeoLaunch.app"
SUDO_PASS="${SUDO_PASS:-dddd}"
export SUDO_PASS

if [[ ! -x "$APP/Contents/MacOS/MeoLaunch" ]]; then
  echo "App not built. Running build.sh ..."
  "$ROOT/Scripts/build.sh"
fi

# Prefer stable local identity so Accessibility survives rebuilds.
xattr -cr "$APP" 2>/dev/null || true
IDENTITY=""
if IDENTITY="$("$ROOT/Scripts/ensure_codesign_identity.sh" 2>/dev/null)"; then
  codesign --force --deep --sign "$IDENTITY" "$APP" 2>/dev/null || \
    codesign --force --deep --sign - "$APP" 2>/dev/null || true
else
  codesign --force --deep --sign - "$APP" 2>/dev/null || true
fi

"$ROOT/Scripts/grant_accessibility.sh" "$APP" 2>/dev/null || \
  echo "[run] Accessibility auto-grant skipped (enable once in System Settings; stable sign keeps it)"

open "$APP"
echo "[run] opened $APP"
