#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR_LIB_DIR="$ROOT_DIR/Vendor/libmtp/lib"

ARM_LIBMTP="${ARM_LIBMTP:-/opt/homebrew/opt/libmtp/lib/libmtp.9.dylib}"
ARM_LIBUSB="${ARM_LIBUSB:-/opt/homebrew/opt/libusb/lib/libusb-1.0.0.dylib}"
X86_LIBMTP="${X86_LIBMTP:-/usr/local/opt/libmtp/lib/libmtp.9.dylib}"
X86_LIBUSB="${X86_LIBUSB:-/usr/local/opt/libusb/lib/libusb-1.0.0.dylib}"

ensure_file() {
  local path="$1"
  local label="$2"
  if [[ ! -f "$path" ]]; then
    echo "[prepare_universal_libs] Missing ${label}: $path" >&2
    return 1
  fi
  return 0
}

is_universal() {
  local path="$1"
  local info
  info="$(lipo -info "$path" 2>/dev/null || true)"
  [[ "$info" == *"arm64"* && "$info" == *"x86_64"* ]]
}

mkdir -p "$VENDOR_LIB_DIR"

if is_universal "$VENDOR_LIB_DIR/libmtp.9.dylib" && is_universal "$VENDOR_LIB_DIR/libusb-1.0.0.dylib"; then
  echo "[prepare_universal_libs] Vendor dylibs are already universal."
  exit 0
fi

if ! ensure_file "$ARM_LIBMTP" "ARM libmtp" || ! ensure_file "$ARM_LIBUSB" "ARM libusb"; then
  echo "[prepare_universal_libs] Install ARM libs first: brew install libmtp libusb" >&2
  exit 1
fi

if ! ensure_file "$X86_LIBMTP" "x86_64 libmtp" || ! ensure_file "$X86_LIBUSB" "x86_64 libusb"; then
  cat >&2 <<'EOF'
[prepare_universal_libs] Missing x86_64 libs under /usr/local/opt.
Install Intel Homebrew + libs, then rerun:
  arch -x86_64 /usr/local/bin/brew install libusb libmtp
If your Intel brew is elsewhere, set:
  X86_LIBMTP=/path/to/libmtp.9.dylib X86_LIBUSB=/path/to/libusb-1.0.0.dylib
EOF
  exit 1
fi

lipo -create -output "$VENDOR_LIB_DIR/libmtp.9.dylib" "$ARM_LIBMTP" "$X86_LIBMTP"
lipo -create -output "$VENDOR_LIB_DIR/libusb-1.0.0.dylib" "$ARM_LIBUSB" "$X86_LIBUSB"

echo "[prepare_universal_libs] Created universal dylibs:"
lipo -info "$VENDOR_LIB_DIR/libmtp.9.dylib"
lipo -info "$VENDOR_LIB_DIR/libusb-1.0.0.dylib"
