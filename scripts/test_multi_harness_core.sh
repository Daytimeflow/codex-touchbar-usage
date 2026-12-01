#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PACKAGE="$ROOT/helper/CodexTouchBarHelper"
BUILD="$(mktemp -d "${TMPDIR:-/tmp}/multi-harness-core.XXXXXX")"
trap 'rm -rf "$BUILD"' EXIT
export CLANG_MODULE_CACHE_PATH="${TMPDIR:-/tmp}/codex-touchbar-clang-cache"
swiftc -D ZCODE_TESTING -target "$(uname -m)-apple-macosx12.0" -parse-as-library \
  "$PACKAGE"/Sources/CodexTouchBarCore/*.swift \
  "$PACKAGE/Tests/MultiHarnessCoreHarness.swift" -lsqlite3 -o "$BUILD/test-core"
"$BUILD/test-core" "$BUILD/fixtures"
