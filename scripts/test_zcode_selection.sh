#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PACKAGE_DIR="$(cd "$SCRIPT_DIR/../helper/CodexTouchBarHelper" && pwd)"
CORE_DIR="$PACKAGE_DIR/Sources/CodexTouchBarCore"
HELPER_DIR="$PACKAGE_DIR/Sources/CodexTouchBarHelper"
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/zcode-selection-check.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT
export CLANG_MODULE_CACHE_PATH="$BUILD_DIR/clang-module-cache"
export SWIFT_MODULECACHE_PATH="$BUILD_DIR/swift-module-cache"

swiftc \
  -emit-library \
  -emit-module \
  -module-name CodexTouchBarCore \
  -emit-module-path "$BUILD_DIR/CodexTouchBarCore.swiftmodule" \
  -o "$BUILD_DIR/libCodexTouchBarCore.dylib" \
  "$CORE_DIR/ZCodeConfig.swift" \
  "$CORE_DIR/ZCodeModels.swift" \
  "$CORE_DIR/ZCodeModelSelection.swift"

swiftc \
  -I "$BUILD_DIR" \
  -L "$BUILD_DIR" \
  -lCodexTouchBarCore \
  -Xlinker -rpath -Xlinker "$BUILD_DIR" \
  -framework AppKit \
  -framework ApplicationServices \
  -module-name ZCodeSelectionHarness \
  -o "$BUILD_DIR/zcode-selection-check" \
  "$HELPER_DIR/ZCodeModelMonitor.swift" \
  "$PACKAGE_DIR/Tests/ZCodeSelectionHarness.swift"

"$BUILD_DIR/zcode-selection-check" "$@"
