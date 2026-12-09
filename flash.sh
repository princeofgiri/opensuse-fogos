#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT_DIR="${OUT_DIR:-$SCRIPT_DIR/output}"

for req in boot.img dtbo.img vbmeta.img; do
    if [ ! -f "$OUT_DIR/$req" ]; then
        echo "[ERROR] Missing $OUT_DIR/$req. Run ./build.sh first." >&2
        exit 1
    fi
done

if ! command -v fastboot >/dev/null 2>&1; then
    echo "[ERROR] 'fastboot' not found in PATH." >&2
    exit 1
fi

DEVICE="$(fastboot devices | awk 'NR==1 {print $1}')"
if [ -z "$DEVICE" ]; then
    echo "[ERROR] No fastboot device detected. Boot into fastboot (Power + Vol Down) and connect USB." >&2
    exit 1
fi

SLOT="$(fastboot getvar current-slot 2>&1 | awk -F': ' '/current-slot:/ {print $2}' | tr -d '\r' || true)"
SLOT="${SLOT:-b}"

echo "[*] Detected device: $DEVICE (slot _$SLOT)"
read -rp "Flash vbmeta_${SLOT}, dtbo_${SLOT}, and boot_${SLOT}? (y/N): " CONFIRM
if [[ ! "$CONFIRM" =~ ^[yY]$ ]]; then
    echo "Cancelled."
    exit 0
fi

fastboot flash "vbmeta_${SLOT}" "$OUT_DIR/vbmeta.img" || fastboot flash vbmeta "$OUT_DIR/vbmeta.img"
fastboot flash "dtbo_${SLOT}" "$OUT_DIR/dtbo.img" || fastboot flash dtbo "$OUT_DIR/dtbo.img"
fastboot flash "boot_${SLOT}" "$OUT_DIR/boot.img" || fastboot flash boot "$OUT_DIR/boot.img"

echo ""
echo "[*] Boot partitions flashed."
echo "[!] Note: Motorola ABL denies 'fastboot flash userdata'."
echo "    To write output/userdata_raw.img to /dev/sde26:"
echo "    1. Boot with USBMASS_INITRAMFS=1 (or DEBUG_INITRAMFS=1) via:"
echo "       USBMASS_INITRAMFS=1 ./scripts/build-bootimg.sh && fastboot boot output/boot.img"
echo "    2. Once /dev/sde26 appears as a USB block device on host (or via 172.16.42.1:23):"
echo "       sudo dd if=output/userdata_raw.img of=/dev/sdX bs=4M status=progress conv=fsync"
echo "    3. Reboot (hold Power + Vol Down if returning to fastboot; avoid 'reboot bootloader' from userspace)."
