#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
STAGING="$PROJECT_DIR/output/shims-staging"

CC="${CROSS_CC:-aarch64-linux-gnu-gcc}"
if ! command -v "$CC" >/dev/null 2>&1; then
    echo "[ERROR] Cross-compiler '$CC' not found." >&2
    exit 1
fi

rm -rf "$STAGING"
mkdir -p "$STAGING/usr/bin" "$STAGING/usr/lib64"

echo "[*] Cross-compiling standalone C helpers with $CC..."
"$CC" -O2 -Wall -o "$STAGING/usr/bin/android-log-catcher" "$PROJECT_DIR/src/android-log-catcher.c"
"$CC" -O2 -Wall -o "$STAGING/usr/bin/rmnet-setup" "$PROJECT_DIR/src/rmnet-setup.c"
"$CC" -O2 -shared -fPIC -Wall -o "$STAGING/usr/lib64/libqrtr-fix.so" "$PROJECT_DIR/src/libqrtr-fix.c"

# libmm-slot-fix.so requires libqmi-glib + glib headers from an aarch64 sysroot
if [ -n "${SYSROOT:-}" ] && pkg-config --version >/dev/null 2>&1; then
    echo "[*] Attempting libmm-slot-fix.so build against SYSROOT=$SYSROOT..."
    PKG_CONFIG_SYSROOT_DIR="$SYSROOT" \
    PKG_CONFIG_PATH="$SYSROOT/usr/lib64/pkgconfig:$SYSROOT/usr/share/pkgconfig" \
    "$CC" --sysroot="$SYSROOT" -O2 -shared -fPIC \
        -o "$STAGING/usr/lib64/libmm-slot-fix.so" \
        "$PROJECT_DIR/src/libmm-slot-fix.c" \
        $(PKG_CONFIG_SYSROOT_DIR="$SYSROOT" PKG_CONFIG_PATH="$SYSROOT/usr/lib64/pkgconfig:$SYSROOT/usr/share/pkgconfig" pkg-config --cflags --libs qmi-glib) -ldl || \
        echo "[!] Skipped libmm-slot-fix.so (install libqmi-devel in rootfs sysroot when bringing up ModemManager)."

    echo "[*] Attempting libmm-netlink-fix.so build against SYSROOT=$SYSROOT..."
    PKG_CONFIG_SYSROOT_DIR="$SYSROOT" \
    PKG_CONFIG_PATH="$SYSROOT/usr/lib64/pkgconfig:$SYSROOT/usr/share/pkgconfig" \
    "$CC" --sysroot="$SYSROOT" -O2 -shared -fPIC \
        -o "$STAGING/usr/lib64/libmm-netlink-fix.so" \
        "$PROJECT_DIR/src/libmm-netlink-fix.c" \
        $(PKG_CONFIG_SYSROOT_DIR="$SYSROOT" PKG_CONFIG_PATH="$SYSROOT/usr/lib64/pkgconfig:$SYSROOT/usr/share/pkgconfig" pkg-config --cflags --libs glib-2.0) -ldl || \
        echo "[!] Skipped libmm-netlink-fix.so (install glib2-devel in rootfs sysroot when bringing up ModemManager)."
else
    echo "[*] Skipping ModemManager shims for CLI stage (no aarch64 sysroot set)."
fi

echo "[+] C shims staged in $STAGING"
