#!/bin/sh
# Build and install patched libcamera v0.8.0 (SimplePipeline stop fix, CDAF, sensor helpers/tuning, udmabuf preference) on device.
set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SRC_DIR="${1:-}"
[ -n "$SRC_DIR" ] || {
    echo "Usage: $0 <path-to-libcamera-v0.8.0-git-dir>" >&2
    exit 1
}

cd "$SRC_DIR"
for p in "$SCRIPT_DIR"/*.patch; do
    if git apply --check "$p" 2>/dev/null; then
        git apply "$p"
    else
        echo "[*] Skipping already-applied or conflicting patch check: $(basename "$p")"
    fi
done

meson setup build --prefix=/usr --libdir=/usr/lib64 \
    -Dbuildtype=release \
    -Dpipelines=simple,uvcvideo -Dipas=softisp -Dsoftisp-gpu=enabled \
    -Dcam=disabled -Dqcam=disabled -Dgstreamer=disabled \
    -Dpycamera=disabled -Ddocumentation=disabled -Dtest=false \
    -Dlc-compliance=disabled -Dtracing=disabled

ninja -C build -j"$(nproc)"
STAGE_DIR="$(mktemp -d /tmp/libcamera-stage.XXXXXX)"
DESTDIR="$STAGE_DIR" meson install -C build --no-rebuild >/dev/null

sudo install -m 0755 "$STAGE_DIR/usr/lib64/libcamera.so.0.8.0" /usr/lib64/libcamera.so.0.8.0
sudo install -m 0755 "$STAGE_DIR/usr/lib64/libcamera/ipa/ipa_softisp.so" /usr/lib64/libcamera/ipa/ipa_softisp.so
sudo install -m 0755 "$STAGE_DIR/usr/libexec/libcamera/softisp_ipa_proxy" /usr/libexec/libcamera/softisp_ipa_proxy
sudo install -m 0644 "$SRC_DIR/src/ipa/softisp/data/"{s5kjn1,s5k3p9,sc202acs}.yaml /usr/share/libcamera/ipa/softisp/
sudo zypper --non-interactive addlock libcamera0_8 libcamera-base0_8 libcamera-ipa || true

echo "[+] Patched libcamera installed and locked."
