#!/bin/bash
set -euo pipefail

# Build and install Qualcomm ADSP SSC sensor stack on target device via SSH:
#   1. linux-msm/hexagonrpc (+ listener AEE_EUNSUPPORTED fix, verbose=false)
#   2. DylanVanAssche/libssc (v0.4.4)
#   3. hadess/iio-sensor-proxy (3.9 + -Dssc-support=enabled + D-Bus/SSC startup race fix)
# Also copies Motorola fogos sensor configs from vendor/etc/sensors if available.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SRC_ROOT="$PROJECT_DIR/output/sensors-src"
PATCH_DIR="$PROJECT_DIR/device/patches/sensors"

TARGET_HOST="${FOGOS_SSH_HOST:-symbiot@172.16.42.1}"
TARGET_PASS="${FOGOS_SSH_PASS:-1}"

SSH_OPTS="-o StrictHostKeyChecking=no"
run_ssh() {
    sshpass -p "$TARGET_PASS" ssh $SSH_OPTS "$TARGET_HOST" "$@"
}

mkdir -p "$SRC_ROOT"

clone_if_missing() {
    local url="$1" dir="$2" ref="$3"
    if [ ! -d "$dir/.git" ]; then
        git clone --depth 1 ${ref:+--branch "$ref"} "$url" "$dir"
    fi
}

apply_patch_once() {
    local repo="$1" patch="$2"
    if git -C "$repo" apply --reverse --check "$patch" >/dev/null 2>&1; then
        echo "[*] Patch already applied in $(basename "$repo"): $(basename "$patch")"
    else
        echo "[*] Applying $(basename "$patch") to $(basename "$repo")..."
        git -C "$repo" apply "$patch"
    fi
}

clone_if_missing "https://github.com/linux-msm/hexagonrpc.git" "$SRC_ROOT/hexagonrpc" ""
clone_if_missing "https://codeberg.org/DylanVanAssche/libssc.git" "$SRC_ROOT/libssc" "0.4.4"
clone_if_missing "https://gitlab.freedesktop.org/hadess/iio-sensor-proxy.git" "$SRC_ROOT/iio-sensor-proxy" "3.9"

apply_patch_once "$SRC_ROOT/hexagonrpc" "$PATCH_DIR/hexagonrpc-listener-unsupported-handle.patch"
apply_patch_once "$SRC_ROOT/iio-sensor-proxy" "$PATCH_DIR/iio-sensor-proxy-ssc-dbus-race.patch"

echo "[*] Copying patched sources to $TARGET_HOST..."
tar -C "$SRC_ROOT" --exclude='.git' --exclude='build' -cf - hexagonrpc libssc iio-sensor-proxy | \
    run_ssh "rm -rf /tmp/sensors-src && mkdir -p /tmp/sensors-src && tar -C /tmp/sensors-src -xf -"

echo "[*] Installing build dependencies and building on target..."
run_ssh "echo '$TARGET_PASS' | sudo -S bash -euo pipefail -c '
zypper --non-interactive install --no-recommends \
    gcc meson ninja pkg-config git protobuf-c-devel protobuf-devel \
    libgudev-1_0-devel polkit-devel python313-devel libqmi-glib-devel libqrtr-glib-devel

getent group fastrpc >/dev/null || groupadd -r fastrpc
if ! id -u fastrpc >/dev/null 2>&1; then
    useradd -r -g fastrpc -s /sbin/nologin -d / -M fastrpc
fi

cd /tmp/sensors-src/hexagonrpc
meson setup build --prefix=/usr/local -Dlibdir=lib64 -Dhexagonrpcd_verbose=false
meson compile -C build
meson install -C build

cd /tmp/sensors-src/libssc
meson setup build --prefix=/usr/local -Dlibdir=lib64
meson compile -C build
meson install -C build
ldconfig

cd /tmp/sensors-src/iio-sensor-proxy
PKG_CONFIG_PATH=/usr/local/lib64/pkgconfig:/usr/local/share/pkgconfig \
    meson setup build --prefix=/usr/local -Dssc-support=enabled
meson compile -C build
meson install -C build

mkdir -p /usr/share/qcom/sensors
ln -sfn /run/msm-firmware-loader/dsp /usr/share/qcom/dsp
ln -sfn /sys/devices/soc0 /usr/share/qcom/socinfo
ln -sfn /run/msm-firmware-loader/mnt/persist-fastrpc/sensors/registry/registry /usr/share/qcom/sensors/registry
'"

echo "[*] Deploying device udev rules, systemd units, and firmware loader..."
tar -C "$PROJECT_DIR" -cf - \
    device/udev/60-fastrpc.rules \
    device/udev/81-fogos-sensors.rules \
    device/systemd/hexagonrpcd-adsp-sensorspd.service \
    device/systemd/iio-sensor-proxy.service.d/10-fogos-sensors.conf \
    device/systemd/system-sleep/90-fogos-sensors \
    device/scripts/fogos-firmware-loader.sh | \
    run_ssh "echo '$TARGET_PASS' | sudo -S bash -euo pipefail -c '
tmpd=\$(mktemp -d)
tar -C \"\$tmpd\" -xf -
install -Dm644 \"\$tmpd/device/udev/60-fastrpc.rules\" /etc/udev/rules.d/60-fastrpc.rules
install -Dm644 \"\$tmpd/device/udev/81-fogos-sensors.rules\" /etc/udev/rules.d/81-fogos-sensors.rules
install -Dm644 \"\$tmpd/device/systemd/hexagonrpcd-adsp-sensorspd.service\" /etc/systemd/system/hexagonrpcd-adsp-sensorspd.service
install -Dm644 \"\$tmpd/device/systemd/iio-sensor-proxy.service.d/10-fogos-sensors.conf\" /etc/systemd/system/iio-sensor-proxy.service.d/10-fogos-sensors.conf
install -Dm755 \"\$tmpd/device/systemd/system-sleep/90-fogos-sensors\" /usr/lib/systemd/system-sleep/90-fogos-sensors
install -Dm755 \"\$tmpd/device/scripts/fogos-firmware-loader.sh\" /usr/libexec/fogos/fogos-firmware-loader.sh
rm -rf \"\$tmpd\"
systemctl daemon-reload
udevadm control --reload-rules
udevadm trigger --subsystem-match=misc --attr-match=dev
systemctl enable hexagonrpcd-adsp-sensorspd.service
systemctl restart fogos-firmware-loader.service hexagonrpcd-adsp-sensorspd.service iio-sensor-proxy.service
'"

echo "[+] Sensor stack deployed."
