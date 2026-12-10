#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h}"
APP_NAME="DiskThings"
BUILD_DIR="${BUILD_DIR:-$ROOT/build}"
APP_DIR="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_DIR/Contents"
SDK="$(xcrun --show-sdk-path)"
MIN_MACOS="${MIN_MACOS:-13.0}"
ARCHS="${ARCHS:-arm64 x86_64}"
export CLANG_MODULE_CACHE_PATH="$BUILD_DIR/ModuleCache"

rm -rf "$APP_DIR"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources" "$BUILD_DIR/bin" "$CLANG_MODULE_CACHE_PATH"

BINARIES=()
for ARCH in ${(z)ARCHS}; do
  BINARY="$BUILD_DIR/bin/$APP_NAME-$ARCH"
  xcrun swiftc \
    -swift-version 5 \
    -parse-as-library \
    -target "$ARCH-apple-macos$MIN_MACOS" \
    -sdk "$SDK" \
    -O \
    -framework SwiftUI \
    -framework AppKit \
    -framework IOKit \
    -framework DiskArbitration \
    -o "$BINARY" \
    "$ROOT"/Sources/*.swift
  BINARIES+=("$BINARY")
done

if (( ${#BINARIES[@]} > 1 )); then
  xcrun lipo -create "${BINARIES[@]}" -output "$CONTENTS/MacOS/$APP_NAME"
else
  cp "$BINARIES[1]" "$CONTENTS/MacOS/$APP_NAME"
fi

cp "$ROOT/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$CONTENTS/Resources/AppIcon.icns"

codesign --force --deep --sign - "$APP_DIR"
echo "$APP_DIR"
