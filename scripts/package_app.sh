#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="AndroidMTPManager"
BUNDLE_ID="net.gsion.mtp"
BUILD_DIR="$ROOT_DIR/.build/release"
APPLE_BUILD_DIR="$ROOT_DIR/.build/apple/Products/Release"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/${APP_NAME}.app"
MACOS_DIR="$APP_DIR/Contents/MacOS"
FRAMEWORKS_DIR="$APP_DIR/Contents/Frameworks"
RESOURCES_DIR="$APP_DIR/Contents/Resources"
PLIST_PATH="$APP_DIR/Contents/Info.plist"
ICON_SOURCE_PNG="$ROOT_DIR/iCon.png"
ICON_NAME="AppIcon"
UNIVERSAL_BUILD="${UNIVERSAL_BUILD:-1}"

mkdir -p "$DIST_DIR"
rm -rf "$APP_DIR"

if [[ "$UNIVERSAL_BUILD" == "1" ]]; then
    bash "$ROOT_DIR/scripts/prepare_universal_libs.sh"
    swift build -c release --arch arm64 --arch x86_64
else
    swift build -c release
fi

mkdir -p "$MACOS_DIR" "$FRAMEWORKS_DIR" "$RESOURCES_DIR"
if [[ -f "$APPLE_BUILD_DIR/$APP_NAME" ]]; then
    cp "$APPLE_BUILD_DIR/$APP_NAME" "$MACOS_DIR/$APP_NAME"
else
    cp "$BUILD_DIR/$APP_NAME" "$MACOS_DIR/$APP_NAME"
fi

cp "$ROOT_DIR/Vendor/libmtp/lib/libmtp.9.dylib" "$FRAMEWORKS_DIR/libmtp.9.dylib"
cp "$ROOT_DIR/Vendor/libmtp/lib/libusb-1.0.0.dylib" "$FRAMEWORKS_DIR/libusb-1.0.0.dylib"

install_name_tool -id "@rpath/libmtp.9.dylib" "$FRAMEWORKS_DIR/libmtp.9.dylib"
install_name_tool -id "@rpath/libusb-1.0.0.dylib" "$FRAMEWORKS_DIR/libusb-1.0.0.dylib"

install_name_tool -change "/opt/homebrew/opt/libusb/lib/libusb-1.0.0.dylib" "@rpath/libusb-1.0.0.dylib" "$FRAMEWORKS_DIR/libmtp.9.dylib" || true
install_name_tool -change "/usr/local/opt/libusb/lib/libusb-1.0.0.dylib" "@rpath/libusb-1.0.0.dylib" "$FRAMEWORKS_DIR/libmtp.9.dylib" || true

install_name_tool -change "/opt/homebrew/opt/libmtp/lib/libmtp.9.dylib" "@rpath/libmtp.9.dylib" "$MACOS_DIR/$APP_NAME" || true
install_name_tool -change "/usr/local/opt/libmtp/lib/libmtp.9.dylib" "@rpath/libmtp.9.dylib" "$MACOS_DIR/$APP_NAME" || true
install_name_tool -change "/opt/homebrew/opt/libusb/lib/libusb-1.0.0.dylib" "@rpath/libusb-1.0.0.dylib" "$MACOS_DIR/$APP_NAME" || true
install_name_tool -change "/usr/local/opt/libusb/lib/libusb-1.0.0.dylib" "@rpath/libusb-1.0.0.dylib" "$MACOS_DIR/$APP_NAME" || true

# Universal binary may already contain this rpath in one or both slices.
# Keep packaging resilient by ignoring duplicate-rpath errors.
install_name_tool -add_rpath "@executable_path/../Frameworks" "$MACOS_DIR/$APP_NAME" 2>/dev/null || true

if [[ -f "$ICON_SOURCE_PNG" ]]; then
    ICONSET_DIR="$(mktemp -d)/${ICON_NAME}.iconset"
    mkdir -p "$ICONSET_DIR"

    sips -z 16 16     "$ICON_SOURCE_PNG" --out "$ICONSET_DIR/icon_16x16.png" >/dev/null
    sips -z 32 32     "$ICON_SOURCE_PNG" --out "$ICONSET_DIR/icon_16x16@2x.png" >/dev/null
    sips -z 32 32     "$ICON_SOURCE_PNG" --out "$ICONSET_DIR/icon_32x32.png" >/dev/null
    sips -z 64 64     "$ICON_SOURCE_PNG" --out "$ICONSET_DIR/icon_32x32@2x.png" >/dev/null
    sips -z 128 128   "$ICON_SOURCE_PNG" --out "$ICONSET_DIR/icon_128x128.png" >/dev/null
    sips -z 256 256   "$ICON_SOURCE_PNG" --out "$ICONSET_DIR/icon_128x128@2x.png" >/dev/null
    sips -z 256 256   "$ICON_SOURCE_PNG" --out "$ICONSET_DIR/icon_256x256.png" >/dev/null
    sips -z 512 512   "$ICON_SOURCE_PNG" --out "$ICONSET_DIR/icon_256x256@2x.png" >/dev/null
    sips -z 512 512   "$ICON_SOURCE_PNG" --out "$ICONSET_DIR/icon_512x512.png" >/dev/null
    sips -z 1024 1024 "$ICON_SOURCE_PNG" --out "$ICONSET_DIR/icon_512x512@2x.png" >/dev/null

    iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/${ICON_NAME}.icns"
    rm -rf "$(dirname "$ICONSET_DIR")"
fi

cat > "$PLIST_PATH" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleIconFile</key>
    <string>${ICON_NAME}</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>12.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP_DIR"

echo "Packaged: $APP_DIR"
