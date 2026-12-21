#!/usr/bin/env bash
# One-click build + install + auto-grant Accessibility.
# Thin wrapper around release_install.sh (which already grants Accessibility).
#
# Usage:
#   ./Scripts/install.sh
#   ./Scripts/install.sh --no-open
#   INSTALL_DIR="$HOME/Applications" ./Scripts/install.sh
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SUDO_PASS="${SUDO_PASS:-dddd}"
export SUDO_PASS

exec "$ROOT/Scripts/release_install.sh" "$@"
