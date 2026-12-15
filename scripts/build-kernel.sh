#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

KVER="6.12.16"
KTAR_URL="https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-$KVER.tar.xz"
KTAR_SHA512="744b985df4c63e27e01febec41fd8dc24f1dfdaa45f12f3b044f45d457718ff3c31bf43abc8b6513d486dfea6390ad5ba342b8f8a53030dd30a90018b782b917"

DL_DIR="$PROJECT_DIR/output/downloads"
BUILD_ROOT="$PROJECT_DIR/output/kernel-build"
SRC_DIR="$BUILD_ROOT/linux-$KVER"
STAGING="$PROJECT_DIR/output/kernel-staging"
JOBS="${JOBS:-$(nproc)}"

mkdir -p "$DL_DIR" "$BUILD_ROOT" "$STAGING"

KTAR="$DL_DIR/linux-$KVER.tar.xz"
if [ ! -f "$KTAR" ]; then
    echo "[*] Downloading linux-$KVER.tar.xz..."
    curl -fL --retry 3 -o "$KTAR.part" "$KTAR_URL"
    mv "$KTAR.part" "$KTAR"
fi

echo "[*] Verifying linux-$KVER.tar.xz SHA512..."
ACTUAL_SHA="$(sha512sum "$KTAR" | awk '{print $1}')"
if [ "$ACTUAL_SHA" != "$KTAR_SHA512" ]; then
    echo "[ERROR] SHA512 mismatch for $KTAR" >&2
    exit 1
fi

if [ ! -f "$SRC_DIR/.fogos_prepared" ]; then
    rm -rf "$SRC_DIR"
    echo "[*] Extracting linux-$KVER.tar.xz..."
    tar -xJf "$KTAR" -C "$BUILD_ROOT"

    echo "[*] Applying patches from kernel/patches/series..."
    while IFS= read -r p || [ -n "$p" ]; do
        [ -z "$p" ] && continue
        case "$p" in \#*) continue ;; esac
        echo "  -> $p"
        patch -d "$SRC_DIR" -Np1 -i "$PROJECT_DIR/kernel/patches/$p"
    done < "$PROJECT_DIR/kernel/patches/series"

    echo "[*] Installing DTS, panel driver, and ilitek_v3_mmi..."
    cp "$PROJECT_DIR/kernel/sm6375-motorola-fogos.dts" "$SRC_DIR/arch/arm64/boot/dts/qcom/"
    cp "$PROJECT_DIR/kernel/panel-mot-txd-ili9883c.c" "$SRC_DIR/drivers/gpu/drm/panel/"
    mkdir -p "$SRC_DIR/sound/soc/codecs/fsm"
    cp "$PROJECT_DIR"/kernel/fsm-driver/* "$SRC_DIR/sound/soc/codecs/fsm/"
    tar -xzf "$PROJECT_DIR/kernel/ilitek_v3_mmi.tar.gz" -C "$SRC_DIR/drivers/input/touchscreen/"

    if ! grep -q "sm6375-motorola-fogos.dtb" "$SRC_DIR/arch/arm64/boot/dts/qcom/Makefile"; then
        sed -i '/sm6375-sony-xperia-murray-pdx225.dtb/a dtb-$(CONFIG_ARCH_QCOM) += sm6375-motorola-fogos.dtb' \
            "$SRC_DIR/arch/arm64/boot/dts/qcom/Makefile"
    fi

    touch "$SRC_DIR/.fogos_prepared"
fi

cp "$PROJECT_DIR/kernel/sm6375-motorola-fogos.dts" "$SRC_DIR/arch/arm64/boot/dts/qcom/"
cp "$PROJECT_DIR/kernel/config-motorola-fogos.aarch64" "$SRC_DIR/.config"

echo "[*] Building kernel $KVER for arm64 with LLVM=1 (-j$JOBS)..."
unset LDFLAGS
make -C "$SRC_DIR" -j"$JOBS" \
    ARCH=arm64 \
    LLVM=1 \
    HOSTLDFLAGS="-fuse-ld=lld" \
    KBUILD_BUILD_VERSION="1-openSUSE" \
    olddefconfig all

rm -rf "$STAGING"
mkdir -p "$STAGING/boot/dtbs/qcom" "$STAGING/usr"

make -C "$SRC_DIR" \
    ARCH=arm64 \
    LLVM=1 \
    INSTALL_PATH="$STAGING/boot" \
    INSTALL_MOD_PATH="$STAGING/usr" \
    INSTALL_MOD_STRIP=1 \
    INSTALL_DTBS_PATH="$STAGING/boot/dtbs" \
    dtbs_install modules_install

cp "$SRC_DIR/arch/arm64/boot/Image" "$STAGING/boot/Image"
[ -f "$SRC_DIR/arch/arm64/boot/Image.gz" ] && cp "$SRC_DIR/arch/arm64/boot/Image.gz" "$STAGING/boot/Image.gz"
cp "$SRC_DIR/arch/arm64/boot/dts/qcom/sm6375-motorola-fogos.dtb" "$STAGING/boot/dtbs/qcom/sm6375-motorola-fogos.dtb"
cp "$SRC_DIR/include/config/kernel.release" "$STAGING/kernel.release"

echo "[+] Kernel build complete: $(cat "$STAGING/kernel.release")"
