#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

STAGING="$PROJECT_DIR/output/initramfs-root"
OUT_CPIO="$PROJECT_DIR/output/initramfs.cpio.gz"

BUSYBOX_BIN="${BUSYBOX_BIN:-}"
for cand in \
    "$PROJECT_DIR/output/busybox-aarch64" \
    "$PROJECT_DIR/tools/bin/busybox-aarch64" \
    "$PROJECT_DIR/output/rootfs/usr/bin/busybox-static" \
    "$PROJECT_DIR/output/rootfs/usr/bin/busybox"; do
    if [ -x "$cand" ]; then
        BUSYBOX_BIN="$cand"
        break
    fi
done

if [ -z "$BUSYBOX_BIN" ]; then
    echo "[ERROR] No aarch64 busybox binary found for initramfs." >&2
    echo "Build rootfs first (scripts/build-rootfs.sh installs busybox-static) or set BUSYBOX_BIN=..." >&2
    exit 1
fi

if ! file "$BUSYBOX_BIN" | grep -q "statically linked"; then
    echo "[WARNING] $BUSYBOX_BIN is not statically linked! Initramfs requires static busybox unless libs are copied." >&2
fi

rm -rf "$STAGING"
mkdir -p "$STAGING"/{bin,sbin,etc,proc,sys,dev,run,sysroot,usr/bin,usr/sbin}

install -m 0755 "$BUSYBOX_BIN" "$STAGING/bin/busybox"
install -m 0755 "$PROJECT_DIR/device/initramfs/init" "$STAGING/init"

# Pre-create essential busybox symlinks in case kernel executes /bin/sh directly
for cmd in sh ash mount umount switch_root chroot mdev blkid findfs sleep cat ls mkdir ln rm echo seq ip ifconfig nc head dd sync dmesg cp reboot; do
    ln -sf busybox "$STAGING/bin/$cmd"
done

if [ -d "$PROJECT_DIR/output/repair" ]; then
    mkdir -p "$STAGING/repair"
    cp -a "$PROJECT_DIR/output/repair/." "$STAGING/repair/"
fi
install -m 0755 "$PROJECT_DIR/device/initramfs/repair.sh" "$STAGING/repair/repair.sh"

echo "[*] Packing $OUT_CPIO..."
(
    cd "$STAGING"
    find . -print0 | cpio --null -ov --format=newc -R 0:0 2>/dev/null | gzip -9 > "$OUT_CPIO"
)

echo "[+] Initramfs created: $OUT_CPIO ($(du -h "$OUT_CPIO" | awk '{print $1}'))"
