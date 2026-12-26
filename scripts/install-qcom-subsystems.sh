#!/bin/bash
set -euo pipefail

# Build/install Qualcomm QRTR/rmtfs/tqftpserv stack and firmware loader units on fogos.
# Run directly on the device as root once internet access is available.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

if [ "$EUID" -ne 0 ]; then
    echo "[ERROR] Run as root: sudo $0" >&2
    exit 1
fi

zypper --non-interactive --gpg-auto-import-keys refresh
zypper --non-interactive install --no-recommends -- \
    pd-mapper qrtr qrtr-devel systemd-devel gcc make glibc-devel linux-glibc-devel \
    kernel-firmware-ath10k upower alsa-utils alsa-ucm-conf libqmi-tools git-core \
    ModemManager NetworkManager-wwan glib2-devel libqmi-devel pkg-config neard

BUILD_TMP="$(mktemp -d)"
trap 'rm -rf "$BUILD_TMP"' EXIT

git clone --depth 1 https://github.com/linux-msm/tqftpserv.git "$BUILD_TMP/tqftpserv"
gcc -O2 -Wall -o "$BUILD_TMP/tqftpserv/tqftpserv" \
    "$BUILD_TMP/tqftpserv/translate.c" "$BUILD_TMP/tqftpserv/tqftpserv.c" -lqrtr
install -Dm755 "$BUILD_TMP/tqftpserv/tqftpserv" /usr/local/bin/tqftpserv

git clone --depth 1 https://github.com/linux-msm/rmtfs.git "$BUILD_TMP/rmtfs"
make -C "$BUILD_TMP/rmtfs"
install -Dm755 "$BUILD_TMP/rmtfs/rmtfs" /usr/local/bin/rmtfs

install -Dm644 "$PROJECT_DIR/device/modprobe/fogos-qcom.conf" /etc/modprobe.d/fogos-qcom.conf
install -Dm644 "$PROJECT_DIR/device/network/99-fogos-modem-mtu.conf" /etc/NetworkManager/conf.d/99-fogos-modem-mtu.conf
install -Dm755 "$PROJECT_DIR/device/scripts/fogos-firmware-loader.sh" /usr/libexec/fogos/fogos-firmware-loader.sh
install -Dm755 "$PROJECT_DIR/device/scripts/fogos-wifi-modem.sh" /usr/libexec/fogos/fogos-wifi-modem.sh
install -Dm755 "$PROJECT_DIR/device/scripts/fogos-fsg-mount.sh" /usr/libexec/fogos/fogos-fsg-mount.sh
install -Dm755 "$PROJECT_DIR/device/scripts/fogos-modem-provision.sh" /usr/libexec/fogos/fogos-modem-provision.sh
install -Dm755 "$PROJECT_DIR/device/scripts/fogos-gsm-time-sync.sh" /usr/libexec/fogos/fogos-gsm-time-sync
install -Dm644 "$PROJECT_DIR/device/systemd/fogos-firmware-loader.service" /etc/systemd/system/fogos-firmware-loader.service
install -Dm644 "$PROJECT_DIR/device/systemd/fogos-wifi-modem.service" /etc/systemd/system/fogos-wifi-modem.service
install -Dm644 "$PROJECT_DIR/device/systemd/tqftpserv.service" /etc/systemd/system/tqftpserv.service
install -Dm644 "$PROJECT_DIR/device/systemd/rmtfs.service" /etc/systemd/system/rmtfs.service
install -Dm644 "$PROJECT_DIR/device/systemd/pd-mapper.service.d/override.conf" /etc/systemd/system/pd-mapper.service.d/override.conf
install -Dm644 "$PROJECT_DIR/device/systemd/ModemManager.service.d/10-fogos-slot-fix.conf" /etc/systemd/system/ModemManager.service.d/10-fogos-slot-fix.conf
install -Dm644 "$PROJECT_DIR/device/systemd/tqftpserv.service.d/10-fogos-fsg.conf" /etc/systemd/system/tqftpserv.service.d/10-fogos-fsg.conf
install -Dm644 "$PROJECT_DIR/device/systemd/neard.service.d/override.conf" /etc/systemd/system/neard.service.d/override.conf
install -Dm644 "$PROJECT_DIR/device/systemd/NetworkManager.service.d/10-fogos-logind.conf" /etc/systemd/system/NetworkManager.service.d/10-fogos-logind.conf
install -Dm644 "$PROJECT_DIR/device/systemd/fogos-gsm-time-sync.service" /etc/systemd/system/fogos-gsm-time-sync.service
install -Dm644 "$PROJECT_DIR/device/systemd/fogos-gsm-time-sync.timer" /etc/systemd/system/fogos-gsm-time-sync.timer
install -Dm755 "$PROJECT_DIR/device/systemd/system-sleep/96-fogos-gsm-time" /usr/lib/systemd/system-sleep/96-fogos-gsm-time

gcc -O2 -shared -fPIC -o /usr/lib64/libmm-slot-fix.so \
    "$PROJECT_DIR/src/libmm-slot-fix.c" $(pkg-config --cflags --libs qmi-glib) -ldl
gcc -O2 -shared -fPIC -o /usr/lib64/libmm-netlink-fix.so \
    "$PROJECT_DIR/src/libmm-netlink-fix.c" -ldl

systemctl daemon-reload
systemctl enable \
    fogos-firmware-loader.service \
    qrtr-ns.service \
    tqftpserv.service \
    pd-mapper.service \
    rmtfs.service \
    fogos-wifi-modem.service \
    ModemManager.service \
    fogos-gsm-time-sync.service \
    fogos-gsm-time-sync.timer \
    neard.service \
    upower.service

echo "[+] Qualcomm subsystem stack installed. Reboot to bring up ADSP, CDSP, modem, and Wi-Fi."
