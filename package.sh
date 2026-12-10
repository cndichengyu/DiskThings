#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h}"
VERSION="${VERSION:-1.2.0}"
APP="$ROOT/build/DiskThings.app"
DIST="$ROOT/dist"
ARCHIVE="$DIST/DiskThings-v$VERSION-macos-universal.zip"

"$ROOT/build.sh"
mkdir -p "$DIST"
rm -f "$ARCHIVE"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ARCHIVE"
(
  cd "$DIST"
  shasum -a 256 "${ARCHIVE:t}" > "${ARCHIVE:t}.sha256"
)

echo "$ARCHIVE"
