#!/usr/bin/env bash
set -euo pipefail

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )/.." && pwd )"
cd "$DIR"

APP_NAME="iVinyl"
BUNDLE_ID="com.armank.vinyl"
VERSION="${VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
BUILD_APP="$DIR/build/$APP_NAME.app"
CONTENTS="$BUILD_APP/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

INSTALL_APP=false
UNIVERSAL=false
for arg in "$@"; do
    case "$arg" in
        --install) INSTALL_APP=true ;;
        --universal) UNIVERSAL=true ;;
        *)
            echo "Unknown option: $arg" >&2
            echo "Usage: $0 [--install] [--universal]" >&2
            exit 1
            ;;
    esac
done

echo "==> Rebuilding MediaRemote Perl helper dylib..."
if $UNIVERSAL; then
    clang -arch arm64 -arch x86_64 -shared -fobjc-arc -O2 -framework Foundation -framework AppKit \
        "$DIR/NativeMediaBridge/VinylMediaBridge.m" \
        -o "$DIR/Resources/libVinylMediaBridge.dylib"
else
    clang -shared -fobjc-arc -O2 -framework Foundation -framework AppKit \
        "$DIR/NativeMediaBridge/VinylMediaBridge.m" \
        -o "$DIR/Resources/libVinylMediaBridge.dylib"
fi
codesign --force --sign - "$DIR/Resources/libVinylMediaBridge.dylib"
cp "$DIR/NativeMediaBridge/vinyl_media_bridge.pl" "$DIR/Resources/vinyl_media_bridge.pl"
chmod +x "$DIR/Resources/vinyl_media_bridge.pl"

if $UNIVERSAL; then
    echo "==> Building iVinyl (Universal arm64 + x86_64 Release)..."
    swift build -c release --product iVinyl --arch arm64 --arch x86_64
    BIN_DIR="$(swift build --show-bin-path -c release --arch arm64 --arch x86_64)"
else
    echo "==> Building iVinyl (Release)..."
    swift build -c release --product iVinyl
    BIN_DIR="$(swift build --show-bin-path -c release)"
fi

echo "==> Creating $APP_NAME.app bundle..."
rm -rf "$BUILD_APP"
mkdir -p "$MACOS" "$RESOURCES"

cp "$BIN_DIR/iVinyl" "$MACOS/iVinyl"
chmod +x "$MACOS/iVinyl"

echo "==> Building iVinylWatcher (Low-Power MediaRemote Agent)..."
if $UNIVERSAL; then
    clang -arch arm64 -arch x86_64 -fobjc-arc -O2 \
        -I"$DIR/Sources/CMediaClassifier/include" \
        -framework Foundation \
        "$DIR/NativeMediaBridge/iVinylWatcher.m" \
        "$DIR/Sources/CMediaClassifier/MediaClassifier.c" \
        -o "$MACOS/iVinylWatcher"
else
    clang -fobjc-arc -O2 \
        -I"$DIR/Sources/CMediaClassifier/include" \
        -framework Foundation \
        "$DIR/NativeMediaBridge/iVinylWatcher.m" \
        "$DIR/Sources/CMediaClassifier/MediaClassifier.c" \
        -o "$MACOS/iVinylWatcher"
fi
chmod +x "$MACOS/iVinylWatcher"

cp "$DIR/Resources/libVinylMediaBridge.dylib" "$RESOURCES/libVinylMediaBridge.dylib"
cp "$DIR/Resources/vinyl_media_bridge.pl" "$RESOURCES/vinyl_media_bridge.pl"
cp "$DIR/Resources/botanical_print.jpg" "$RESOURCES/botanical_print.jpg"
cp "$DIR/Resources/AppIcon.icns" "$RESOURCES/AppIcon.icns"
cp "$DIR/Resources/AppIcon.png" "$RESOURCES/AppIcon.png"

cat << 'EOF' > "$CONTENTS/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>iVinyl</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.armank.vinyl</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>iVinyl</string>
    <key>CFBundleDisplayName</key>
    <string>iVinyl</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>__VERSION__</string>
    <key>CFBundleVersion</key>
    <string>__BUILD_NUMBER__</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticTermination</key>
    <false/>
    <key>NSSupportsSuddenTermination</key>
    <false/>
</dict>
</plist>
EOF
sed -i '' "s/__VERSION__/$VERSION/g; s/__BUILD_NUMBER__/$BUILD_NUMBER/g" "$CONTENTS/Info.plist"

echo -n "APPL????" > "$CONTENTS/PkgInfo"

echo "==> Codesigning $APP_NAME.app..."
codesign --force --sign - "$RESOURCES/libVinylMediaBridge.dylib"
codesign --force --sign - "$MACOS/iVinylWatcher"
codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$BUILD_APP"

if $INSTALL_APP; then
    echo "==> Installing to /Applications/$APP_NAME.app..."
    launchctl bootout "gui/$(id -u)/com.armank.vinyl.watcher" 2>/dev/null || true
    for procName in "$APP_NAME" "iVinylWatcher" "Vinyl"; do
        if pgrep -x "$procName" >/dev/null 2>&1; then
            killall "$procName" 2>/dev/null || true
            sleep 0.4
        fi
    done
    rm -rf "/Applications/Vinyl.app"
    rm -rf "/Applications/$APP_NAME.app"
    ditto "$BUILD_APP" "/Applications/$APP_NAME.app"
    xattr -cr "/Applications/$APP_NAME.app" 2>/dev/null || true
    touch "/Applications/$APP_NAME.app"
    echo "==> Installed /Applications/$APP_NAME.app"
fi

echo "==> Done: $BUILD_APP"
