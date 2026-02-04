#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="AndroidMTPManager"
BUNDLE_ID="net.gsion.mtp"
BUILD_DIR="$ROOT_DIR/.build/release"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/${APP_NAME}.app"
MACOS_DIR="$APP_DIR/Contents/MacOS"
FRAMEWORKS_DIR="$APP_DIR/Contents/Frameworks"
PLIST_PATH="$APP_DIR/Contents/Info.plist"

mkdir -p "$DIST_DIR"
rm -rf "$APP_DIR"

swift build -c release

mkdir -p "$MACOS_DIR" "$FRAMEWORKS_DIR"
cp "$BUILD_DIR/$APP_NAME" "$MACOS_DIR/$APP_NAME"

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

install_name_tool -add_rpath "@executable_path/../Frameworks" "$MACOS_DIR/$APP_NAME" || true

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
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP_DIR"

echo "Packaged: $APP_DIR"
