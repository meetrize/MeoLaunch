#!/usr/bin/env bash
# One-click release build + install MeoLaunch into Applications.
#
# Signs with a stable local identity ("MeoLaunch Dev") so Accessibility TCC
# survives rebuilds. Ad-hoc (`-`) signing is only used as a last resort.
# Also best-effort re-grants Accessibility after install.
#
# Usage:
#   ./Scripts/release_install.sh
#   ./Scripts/release_install.sh --no-open
#   INSTALL_DIR="$HOME/Applications" ./Scripts/release_install.sh
#   SUDO_PASS=… ./Scripts/release_install.sh
#   CODESIGN_IDENTITY="MeoLaunch Dev" ./Scripts/release_install.sh
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_APP="$ROOT/build/MeoLaunch.app"
INSTALL_DIR="${INSTALL_DIR:-/Applications}"
DEST="$INSTALL_DIR/MeoLaunch.app"
OPEN_AFTER=1
# Local-dev convenience (same default as grant_accessibility.sh).
SUDO_PASS="${SUDO_PASS:-dddd}"
export SUDO_PASS

for arg in "$@"; do
  case "$arg" in
    --no-open) OPEN_AFTER=0 ;;
    --help|-h)
      echo "Usage: $0 [--no-open]"
      echo "  INSTALL_DIR=/path           override install location (default: /Applications)"
      echo "  SUDO_PASS=…                 sudo / keychain unlock password (default: dddd)"
      echo "  CODESIGN_IDENTITY=Name      stable local codesign identity (default: MeoLaunch Dev)"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

sign_app() {
  local app="$1"
  xattr -cr "$app" 2>/dev/null || true
  if ! command -v codesign >/dev/null 2>&1; then
    return 0
  fi
  if [[ -n "${SIGN_IDENTITY:-}" && "$SIGN_IDENTITY" != "-" ]]; then
    if codesign --force --deep --sign "$SIGN_IDENTITY" "$app" 2>/dev/null; then
      return 0
    fi
    echo "    codesign with \"$SIGN_IDENTITY\" failed — falling back to ad-hoc" >&2
  fi
  codesign --force --deep --sign - "$app" 2>/dev/null || true
}

echo "==> [1/6] Release build"
"$ROOT/Scripts/build.sh"

if [[ ! -x "$BUILD_APP/Contents/MacOS/MeoLaunch" ]]; then
  echo "Build failed: missing $BUILD_APP" >&2
  exit 1
fi

echo "==> [2/6] Stable local code sign (keeps Accessibility across rebuilds)"
SIGN_IDENTITY=""
if SIGN_IDENTITY="$("$ROOT/Scripts/ensure_codesign_identity.sh")"; then
  :
else
  echo "    (no stable identity — ad-hoc; Accessibility may reset each install)" >&2
  SIGN_IDENTITY="-"
fi
sign_app "$BUILD_APP"
echo "    signed as: $(codesign -dv "$BUILD_APP" 2>&1 | awk -F= '/^Authority=/{print $2; exit} /^Signature=/{print $2; exit}')"

echo "==> [3/6] Quit running MeoLaunch (if any)"
pkill -x MeoLaunch 2>/dev/null || true
sleep 0.4

echo "==> [4/6] Install → $DEST"
mkdir -p "$INSTALL_DIR"

install_copy() {
  local stage="${DEST}.installing"
  rm -rf "$stage"
  if command -v ditto >/dev/null 2>&1; then
    ditto "$BUILD_APP" "$stage"
  else
    cp -R "$BUILD_APP" "$stage"
  fi
  rm -rf "$DEST"
  mv "$stage" "$DEST"
  sign_app "$DEST"
}

if ! install_copy 2>/dev/null; then
  echo "    Direct install failed (permission?). Retrying with sudo…"
  echo "$SUDO_PASS" | sudo -S mkdir -p "$INSTALL_DIR"
  echo "$SUDO_PASS" | sudo -S rm -rf "${DEST}.installing" "$DEST"
  if command -v ditto >/dev/null 2>&1; then
    echo "$SUDO_PASS" | sudo -S ditto "$BUILD_APP" "$DEST"
  else
    echo "$SUDO_PASS" | sudo -S cp -R "$BUILD_APP" "$DEST"
  fi
  # Keep ownership with the installing user so later updates need less sudo.
  echo "$SUDO_PASS" | sudo -S chown -R "$(id -u):$(id -g)" "$DEST" 2>/dev/null || true
  sign_app "$DEST"
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DEST/Contents/Info.plist" 2>/dev/null || echo "?")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$DEST/Contents/Info.plist" 2>/dev/null || echo "?")"

echo "==> [5/6] Auto-grant Accessibility (first install / identity change)"
# With a stable cert, this is usually a no-op after the first successful grant.
# Still rewrite csreq in case this was the first switch away from ad-hoc.
GRANT_OK=1
if ! "$ROOT/Scripts/grant_accessibility.sh" "$DEST"; then
  GRANT_OK=0
fi
if ! "$ROOT/Scripts/grant_accessibility.sh" "$BUILD_APP"; then
  GRANT_OK=0
fi

echo "==> [6/6] Done"
echo "    Installed: $DEST"
echo "    Version:   $VERSION ($BUILD)"
if [[ "$GRANT_OK" -eq 1 ]]; then
  echo "    Accessibility: granted / refreshed."
else
  echo "    Accessibility: auto-grant blocked (Cursor/Terminal needs Full Disk Access to write TCC)."
  echo "    One-time only: enable MeoLaunch in Accessibility, then rebuilds keep the grant"
  echo "    (stable \"MeoLaunch Dev\" signature — no more CDHash resets)."
  open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" 2>/dev/null || true
fi

if [[ "$OPEN_AFTER" -eq 1 ]]; then
  echo "    Opening…"
  open "$DEST"
fi
