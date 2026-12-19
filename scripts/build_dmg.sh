#!/usr/bin/env bash
set -euo pipefail

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )/.." && pwd )"
cd "$DIR"

APP_NAME="iVinyl"
VERSION="${VERSION:-1.0.0}"
BUILD_APP="$DIR/build/$APP_NAME.app"
DMG_NAME="$APP_NAME-$VERSION-macOS.dmg"
DMG_PATH="$DIR/build/$DMG_NAME"
SHA_PATH="$DMG_PATH.sha256"
STAGE_DIR="$DIR/build/dmg_stage"

VERSION="$VERSION" "$DIR/scripts/build_app.sh" --universal

echo "==> Packaging $DMG_NAME..."
rm -rf "$STAGE_DIR" "$DMG_PATH" "$SHA_PATH"
mkdir -p "$STAGE_DIR"

ditto "$BUILD_APP" "$STAGE_DIR/$APP_NAME.app"
xattr -cr "$STAGE_DIR/$APP_NAME.app" 2>/dev/null || true
ln -s /Applications "$STAGE_DIR/Applications"

hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$DMG_PATH" >/dev/null

rm -rf "$STAGE_DIR"

(
    cd "$DIR/build"
    shasum -a 256 "$DMG_NAME" > "$DMG_NAME.sha256"
)

echo "==> DMG ready: $DMG_PATH"
ls -lh "$DMG_PATH" "$SHA_PATH"
cat "$SHA_PATH"
