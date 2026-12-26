#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

# Load verified Motorola Moto G34 5G (fogos) boot layout constants
# shellcheck disable=SC1091
source "$PROJECT_DIR/device/boot/deviceinfo"

KERNEL_STAGING="$PROJECT_DIR/output/kernel-staging"
INITRAMFS="$PROJECT_DIR/output/initramfs.cpio.gz"
BOOT_IMG="$PROJECT_DIR/output/boot.img"
DTBO_IMG="$PROJECT_DIR/output/dtbo.img"
VBMETA_IMG="$PROJECT_DIR/output/vbmeta.img"
UUID_FILE="$PROJECT_DIR/output/rootfs.uuid"

KERNEL_IMAGE="$KERNEL_STAGING/boot/Image"
DTB_FILE="$KERNEL_STAGING/boot/dtbs/qcom/sm6375-motorola-fogos.dtb"

for req in "$KERNEL_IMAGE" "$DTB_FILE" "$INITRAMFS"; do
    if [ ! -f "$req" ]; then
        echo "[ERROR] Missing required artifact: $req" >&2
        exit 1
    fi
done

CMDLINE="console=tty0 clk_ignore_unused pd_ignore_unused earlycon fw_devlink=permissive splash plymouth.ignore-serial-consoles"
if [ -f "$UUID_FILE" ]; then
    CMDLINE="$CMDLINE root=UUID=$(cat "$UUID_FILE") rw rootwait"
else
    CMDLINE="$CMDLINE root=PARTLABEL=userdata rw rootwait"
fi
[ "${DEBUG_INITRAMFS:-0}" = "1" ] && CMDLINE="$CMDLINE fogos.debug=1"
[ "${USBMASS_INITRAMFS:-0}" = "1" ] && CMDLINE="$CMDLINE fogos.usbmass=1"
[ "${REPAIR_INITRAMFS:-0}" = "1" ] && CMDLINE="$CMDLINE fogos.repair=1"

KERNEL_WITH_DTB="$PROJECT_DIR/output/Image-dtb"
cat "$KERNEL_IMAGE" "$DTB_FILE" > "$KERNEL_WITH_DTB"

echo "[*] Packing Android boot.img (header_version=$deviceinfo_header_version)..."
mkbootimg \
    --header_version "$deviceinfo_header_version" \
    --kernel "$KERNEL_WITH_DTB" \
    --ramdisk "$INITRAMFS" \
    --dtb "$DTB_FILE" \
    --cmdline "$CMDLINE" \
    --pagesize "$deviceinfo_flash_pagesize" \
    --base "$deviceinfo_flash_offset_base" \
    --kernel_offset "$deviceinfo_flash_offset_kernel" \
    --ramdisk_offset "$deviceinfo_flash_offset_ramdisk" \
    --second_offset "$deviceinfo_flash_offset_second" \
    --tags_offset "$deviceinfo_flash_offset_tags" \
    --dtb_offset "$deviceinfo_flash_offset_dtb" \
    --os_patch_level 2026-09-01 \
    -o "$BOOT_IMG"

echo "[*] Generating empty 24 MiB dtbo.img (required by Motorola ABL)..."
dd if=/dev/zero of="$DTBO_IMG" bs=25165824 count=1 status=none

echo "[*] Generating verification-disabled vbmeta.img..."
avbtool make_vbmeta_image --flags 2 --padding_size 4096 --output "$VBMETA_IMG"

echo "[+] Boot images ready in $PROJECT_DIR/output/:"
ls -lh "$BOOT_IMG" "$DTBO_IMG" "$VBMETA_IMG"
