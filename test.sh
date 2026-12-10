#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h}"
BUILD_DIR="$ROOT/build/tests"
SDK="$(xcrun --show-sdk-path)"
TEST_ARCH="$(uname -m)"
export CLANG_MODULE_CACHE_PATH="$ROOT/build/ModuleCache"

mkdir -p "$BUILD_DIR" "$CLANG_MODULE_CACHE_PATH"
xcrun swiftc \
  -swift-version 5 \
  -parse-as-library \
  -D DISKTHINGS_TEST \
  -target "$TEST_ARCH-apple-macos13.0" \
  -sdk "$SDK" \
  -framework SwiftUI \
  -framework AppKit \
  -framework IOKit \
  -framework DiskArbitration \
  "$ROOT"/Sources/*.swift \
  "$ROOT/Tests/SMARTParserTests.swift" \
  -o "$BUILD_DIR/SMARTParserTests"

"$BUILD_DIR/SMARTParserTests"
