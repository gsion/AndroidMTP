#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
LIBMTP_PREFIX="${1:-/opt/homebrew/opt/libmtp}"
LIBUSB_PREFIX="${2:-/opt/homebrew/opt/libusb}"

mkdir -p "$ROOT_DIR/Vendor/libmtp/include" "$ROOT_DIR/Vendor/libmtp/lib"

if [[ ! -f "$LIBMTP_PREFIX/lib/libmtp.9.dylib" ]]; then
  echo "libmtp.9.dylib not found under: $LIBMTP_PREFIX/lib"
  exit 1
fi

if [[ ! -f "$LIBUSB_PREFIX/lib/libusb-1.0.0.dylib" ]]; then
  echo "libusb-1.0.0.dylib not found under: $LIBUSB_PREFIX/lib"
  exit 1
fi

if [[ -f "/opt/homebrew/include/libmtp.h" ]]; then
  cp "/opt/homebrew/include/libmtp.h" "$ROOT_DIR/Vendor/libmtp/include/libmtp.h"
elif [[ -f "/usr/local/include/libmtp.h" ]]; then
  cp "/usr/local/include/libmtp.h" "$ROOT_DIR/Vendor/libmtp/include/libmtp.h"
else
  echo "libmtp.h not found in /opt/homebrew/include or /usr/local/include"
  exit 1
fi

cp "$LIBMTP_PREFIX/lib/libmtp.9.dylib" "$ROOT_DIR/Vendor/libmtp/lib/libmtp.9.dylib"
cp "$LIBUSB_PREFIX/lib/libusb-1.0.0.dylib" "$ROOT_DIR/Vendor/libmtp/lib/libusb-1.0.0.dylib"

echo "Vendored libmtp into: $ROOT_DIR/Vendor/libmtp"
