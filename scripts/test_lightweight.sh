#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="$(mktemp -d /tmp/touchbar-light-check.XXXXXX)"
trap 'rm -rf "$BUILD"' EXIT
export CLANG_MODULE_CACHE_PATH="${TMPDIR:-/tmp}/codex-touchbar-clang-cache"
PACKAGE="${ROOT}/helper/CodexTouchBarHelper"
swiftc -g -parse-as-library \
  "${PACKAGE}"/Sources/CodexTouchBarCore/*.swift \
  "${PACKAGE}/Sources/CodexTouchBarHelper/LogChangeMonitor.swift" \
  "${PACKAGE}/Tests/LightweightHarness.swift" -lsqlite3 -o "${BUILD}/test-lightweight"
"${BUILD}/test-lightweight"
