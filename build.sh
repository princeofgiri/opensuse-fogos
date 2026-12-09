#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
    cat <<EOF
Usage: $0 [--kernel-only | --shims-only | --firmware-only | --rootfs-only | --boot-only | --all]

Stages:
  1. Kernel 6.12.16 + fogos DTS/patches/drivers (scripts/build-kernel.sh)
  2. Userspace C shims & helpers (scripts/build-shims.sh)
  3. Motorola fogos firmware blobs (firmware/fetch-firmware.sh)
  4. openSUSE Tumbleweed aarch64 JeOS rootfs + systemd configs (sudo scripts/build-rootfs.sh)
  5. Minimal initramfs (scripts/build-initramfs.sh)
  6. Android boot.img, dtbo.img, vbmeta.img (scripts/build-bootimg.sh)
EOF
}

MODE="${1:---all}"
case "$MODE" in
    -h|--help)
        usage
        exit 0
        ;;
    --kernel-only)
        "$SCRIPT_DIR/scripts/build-kernel.sh"
        ;;
    --shims-only)
        "$SCRIPT_DIR/scripts/build-shims.sh"
        ;;
    --firmware-only)
        "$SCRIPT_DIR/firmware/fetch-firmware.sh"
        ;;
    --rootfs-only)
        sudo -E "$SCRIPT_DIR/scripts/build-rootfs.sh"
        ;;
    --boot-only)
        "$SCRIPT_DIR/scripts/build-initramfs.sh"
        "$SCRIPT_DIR/scripts/build-bootimg.sh"
        ;;
    --all)
        "$SCRIPT_DIR/scripts/build-kernel.sh"
        "$SCRIPT_DIR/scripts/build-shims.sh"
        "$SCRIPT_DIR/firmware/fetch-firmware.sh"
        sudo -E "$SCRIPT_DIR/scripts/build-rootfs.sh"
        "$SCRIPT_DIR/scripts/build-initramfs.sh"
        "$SCRIPT_DIR/scripts/build-bootimg.sh"
        ;;
    *)
        echo "[ERROR] Unknown option: $MODE" >&2
        usage
        exit 1
        ;;
esac
