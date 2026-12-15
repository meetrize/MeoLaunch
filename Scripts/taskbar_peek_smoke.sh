#!/usr/bin/env bash
# Build and run headless taskbar peek invariant smoke tests.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/taskbar_peek_smoke"
OBJ="$ROOT/build/obj-taskbar-peek-smoke"
mkdir -p "$OBJ"

INC=(
  -I"$ROOT/Sources/App"
  -I"$ROOT/Sources/Core"
  -I"$ROOT/Sources/UI"
  -I"$ROOT/Sources/System"
  -I"$ROOT/Sources/ThirdParty/zstd"
)
CFLAGS_C=(-std=c11 -O2 -Wall -Wextra "${INC[@]}")
CFLAGS_M=(-fobjc-arc -O2 -Wall -Wextra "${INC[@]}")
LIBS=(-lsqlite3 -framework AppKit -framework Foundation -framework ApplicationServices -framework QuartzCore -framework CoreFoundation -framework Carbon -framework UniformTypeIdentifiers)

compile_c() {
  local src="$1"
  local base
  base="$(basename "$src" .c)"
  clang "${CFLAGS_C[@]}" -c "$src" -o "$OBJ/${base}.o"
}

compile_m() {
  local src="$1"
  local base
  base="$(basename "$src" .m)"
  clang "${CFLAGS_M[@]}" -c "$src" -o "$OBJ/${base}.o"
}

UI_SOURCES=(
  "$ROOT/Sources/UI/MLTaskbarController.m"
  "$ROOT/Sources/UI/MLTaskbarController+Peek.m"
  "$ROOT/Sources/UI/MLTaskbarController+Items.m"
  "$ROOT/Sources/UI/MLTaskbarController+Bars.m"
  "$ROOT/Sources/UI/MLTaskbarController+WindowActions.m"
  "$ROOT/Sources/UI/MLTaskbarController+Drag.m"
  "$ROOT/Sources/UI/MLTaskbarView.m"
  "$ROOT/Sources/UI/MLTaskbarScreenBar.m"
  "$ROOT/Sources/UI/MLTaskbarConstants.m"
  "$ROOT/Sources/UI/MLMinimizeInterceptor.m"
  "$ROOT/Sources/UI/MLWorkAreaEnforcer.m"
  "$ROOT/Sources/UI/MLTaskbarCornerIconEditor.m"
  "$ROOT/Sources/UI/MLHotKeyRecorder.m"
)

SYSTEM_SOURCES=(
  "$ROOT/Sources/System/MLRunningAppsMonitor.m"
  "$ROOT/Sources/System/MLRunningAppsMonitor+SnapshotBuilder.m"
  "$ROOT/Sources/System/MLWindowCensus.m"
  "$ROOT/Sources/System/MLAXAppObserverRegistry.m"
  "$ROOT/Sources/System/MLWindowSoftState.m"
  "$ROOT/Sources/System/MLScreenGeometry.m"
  "$ROOT/Sources/System/MLIconCache.m"
  "$ROOT/Sources/System/MLTaskbarPinStore.m"
  "$ROOT/Sources/System/MLTaskbarHideStore.m"
  "$ROOT/Sources/System/MLTaskbarCornerIconStore.m"
  "$ROOT/Sources/System/MLKeyStrokeSimulator.m"
  "$ROOT/Sources/System/MLHotKeyDisplay.m"
  "$ROOT/Sources/System/MLDebouncedSave.m"
  "$ROOT/Sources/System/MLAppLauncher.m"
  "$ROOT/Sources/System/MLAXWindowHelper.m"
  "$ROOT/Sources/System/MLCGSAlpha.m"
  "$ROOT/Sources/System/MLStrings.m"
  "$ROOT/Sources/System/MLAudioProcessSupport.m"
  "$ROOT/Sources/System/MLAudioActivityMonitor.m"
  "$ROOT/Sources/System/MLAppAudioMuteController.m"
  "$ROOT/Sources/System/MLZedActivityMonitor.m"
  "$ROOT/Sources/System/MLCursorActivityMonitor.m"
  "$ROOT/Sources/System/MLZstd.m"
  "$ROOT/Sources/System/MLWindowActivationMRU.m"
)

OBJS=()
for src in "$ROOT"/Sources/ThirdParty/zstd/*.c; do
  [[ -f "$src" ]] || continue
  compile_c "$src"
  OBJS+=("$OBJ/$(basename "$src" .c).o")
done
for src in "${UI_SOURCES[@]}" "${SYSTEM_SOURCES[@]}"; do
  compile_m "$src"
  OBJS+=("$OBJ/$(basename "$src" .m).o")
done

compile_m "$ROOT/Tools/taskbar_peek_smoke.m"
OBJS+=("$OBJ/taskbar_peek_smoke.o")

clang -o "$OUT" "${OBJS[@]}" "${LIBS[@]}" -framework CoreAudio

echo "[taskbar_peek_smoke] running ..."
"$OUT"
