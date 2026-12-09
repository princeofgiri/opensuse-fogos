#!/bin/bash
set -euo pipefail

# Fetch Motorola Moto G34 5G (fogos) & SM6375 proprietary firmware blobs
# from pinned TheMuppets commits (never committed to git) and install into ROOTFS.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
CACHE_DIR="${CACHE_DIR:-$PROJECT_DIR/output/downloads}"
TARGET_DIR="${1:-$PROJECT_DIR/output/firmware-staging}"

FOGOS_COMMIT="d11da221738c6bff9c8e57115825c058f1c94ebe"
FOGOS_SHA512="175a52716a6f76a76ed26990c51dc980f4dee2d892f345e20697f3b726f6b04d62d309243c89b1a0879136c51ff7666e63ecf77790b12e3de43a11bdb034c429"
COMMON_COMMIT="450f2687811de53101e66d190bfd9e3017126dc9"
COMMON_SHA512="c4ed6fdfaef8b3ce1efcb07d128b98c0067bee5f3552bade35fd7f6c18b3952a58692e0c420bcbd0b7b99be62ff38ab33d1a6484cce761c05e31c763f6c453c9"

mkdir -p "$CACHE_DIR" "$TARGET_DIR/usr/lib/firmware/qcom"

fetch_and_verify() {
    local url="$1" dest="$2" expected_sha="$3"
    if [ ! -f "$dest" ]; then
        echo "[*] Downloading $(basename "$dest")..."
        curl -fL --retry 3 -o "$dest.part" "$url"
        mv "$dest.part" "$dest"
    fi
    local actual_sha
    actual_sha="$(sha512sum "$dest" | awk '{print $1}')"
    if [ "$actual_sha" != "$expected_sha" ]; then
        echo "[ERROR] SHA512 mismatch for $dest" >&2
        exit 1
    fi
}

FOGOS_TAR="$CACHE_DIR/firmware-motorola-fogos-$FOGOS_COMMIT.tar.gz"
COMMON_TAR="$CACHE_DIR/firmware-motorola-sm6375-common-$COMMON_COMMIT.tar.gz"

fetch_and_verify \
    "https://github.com/TheMuppets/proprietary_vendor_motorola_fogos/archive/$FOGOS_COMMIT.tar.gz" \
    "$FOGOS_TAR" \
    "$FOGOS_SHA512"

fetch_and_verify \
    "https://github.com/TheMuppets/proprietary_vendor_motorola_sm6375-common/archive/$COMMON_COMMIT.tar.gz" \
    "$COMMON_TAR" \
    "$COMMON_SHA512"

WORK_TMP="$(mktemp -d)"
trap 'rm -rf "$WORK_TMP"' EXIT

tar -xzf "$FOGOS_TAR" -C "$WORK_TMP"
tar -xzf "$COMMON_TAR" -C "$WORK_TMP"

FOGOS_SRC="$WORK_TMP/proprietary_vendor_motorola_fogos-$FOGOS_COMMIT/proprietary/vendor/firmware"
COMMON_SRC="$WORK_TMP/proprietary_vendor_motorola_sm6375-common-$COMMON_COMMIT/proprietary/vendor/firmware"

for f in sec_s3nrn4v_firmware.bin chipone_firmware.bin aw963xx_reg_0.bin fs1815.fsm ILITEK_FW; do
    install -Dm644 "$FOGOS_SRC/$f" "$TARGET_DIR/usr/lib/firmware/$f"
done

install -Dm644 "$COMMON_SRC/a619_gmu.bin" "$TARGET_DIR/usr/lib/firmware/a619_gmu.bin"
install -Dm644 "$COMMON_SRC/a630_sqe.fw" "$TARGET_DIR/usr/lib/firmware/a630_sqe.fw"
ln -sf ../a619_gmu.bin "$TARGET_DIR/usr/lib/firmware/qcom/a619_gmu.bin"
ln -sf ../a630_sqe.fw "$TARGET_DIR/usr/lib/firmware/qcom/a630_sqe.fw"

echo "[+] Firmware blobs staged in $TARGET_DIR/usr/lib/firmware"
