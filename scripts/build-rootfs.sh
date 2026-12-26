#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

ROOTFS_URL="${OPENSUSE_ROOTFS_URL:-https://download.opensuse.org/ports/aarch64/tumbleweed/appliances/openSUSE-Tumbleweed-20261203.aarch64.tar.xz}"
DL_DIR="$PROJECT_DIR/output/downloads"
ROOTFS_TAR="$DL_DIR/$(basename "$ROOTFS_URL")"
ROOTFS_DIR="$PROJECT_DIR/output/rootfs"
KERNEL_STAGING="$PROJECT_DIR/output/kernel-staging"
FW_STAGING="$PROJECT_DIR/output/firmware-staging"
SHIMS_STAGING="$PROJECT_DIR/output/shims-staging"
SENSORS_STAGING="$PROJECT_DIR/output/sensors-staging"

IMAGE_SIZE_MB="${IMAGE_SIZE_MB:-2048}"
RAW_IMG="$PROJECT_DIR/output/userdata_raw.img"
SPARSE_IMG="$PROJECT_DIR/output/userdata.img"
ROOT_UUID_FILE="$PROJECT_DIR/output/rootfs.uuid"

FOGOS_USER="${FOGOS_USER:-symbiot}"
FOGOS_PASS="${FOGOS_PASS:-1}"
FOGOS_LOCALE="${FOGOS_LOCALE:-id_ID.UTF-8}"
FOGOS_LANGUAGE="${FOGOS_LANGUAGE:-id_ID:id}"
FOGOS_TIMEZONE="${FOGOS_TIMEZONE:-Asia/Jakarta}"

if [ "$EUID" -ne 0 ]; then
    echo "[ERROR] build-rootfs.sh must run as root (for tar device nodes, chroot, and mkfs.ext4 ownership)." >&2
    echo "Run: sudo $0 $*" >&2
    exit 1
fi

find_qemu() {
    for p in \
        "/usr/bin/qemu-aarch64-static" \
        "$PROJECT_DIR/tools/bin/qemu-aarch64-static" \
        "$(command -v qemu-aarch64-static 2>/dev/null || true)"; do
        if [ -n "$p" ] && [ -s "$p" ] && [ -x "$p" ]; then
            echo "$p"
            return 0
        fi
    done
    return 1
}

QEMU_BIN="$(find_qemu || true)"
if [ -z "$QEMU_BIN" ]; then
    echo "[ERROR] No valid qemu-aarch64-static binary found." >&2
    echo "Install it on Manjaro/Arch with: sudo pacman -S qemu-user-static qemu-user-static-binfmt" >&2
    echo "Or place a static x86_64->aarch64 binary at $PROJECT_DIR/tools/bin/qemu-aarch64-static" >&2
    exit 1
fi

mkdir -p "$DL_DIR"
if [ ! -f "$ROOTFS_TAR" ]; then
    echo "[*] Downloading openSUSE Tumbleweed ARM JeOS aarch64 rootfs..."
    curl -fL --retry 3 -o "$ROOTFS_TAR.part" "$ROOTFS_URL"
    mv "$ROOTFS_TAR.part" "$ROOTFS_TAR"
fi

if [ ! -d "$KERNEL_STAGING/usr/lib/modules" ]; then
    echo "[ERROR] Kernel staging missing in $KERNEL_STAGING. Run scripts/build-kernel.sh first." >&2
    exit 1
fi

echo "[*] Extracting openSUSE JeOS rootfs to $ROOTFS_DIR..."
rm -rf "$ROOTFS_DIR"
mkdir -p "$ROOTFS_DIR"
tar -xpf "$ROOTFS_TAR" -C "$ROOTFS_DIR" --numeric-owner

echo "[*] Installing kernel modules, firmware, udev rules, modprobe configs, systemd units, and shims..."
mkdir -p "$ROOTFS_DIR/usr/lib/modules" "$ROOTFS_DIR/usr/lib/firmware" \
    "$ROOTFS_DIR/etc/udev/rules.d" "$ROOTFS_DIR/etc/modprobe.d" \
    "$ROOTFS_DIR/etc/systemd/system" "$ROOTFS_DIR/etc/systemd/system/pd-mapper.service.d" \
    "$ROOTFS_DIR/etc/systemd/system/ModemManager.service.d" "$ROOTFS_DIR/etc/systemd/system/tqftpserv.service.d" \
    "$ROOTFS_DIR/etc/systemd/system/iio-sensor-proxy.service.d" \
    "$ROOTFS_DIR/usr/share/qcom/sensors" \
    "$ROOTFS_DIR/usr/libexec/fogos" "$ROOTFS_DIR/usr/bin" "$ROOTFS_DIR/usr/lib64"

cp -a --no-preserve=ownership "$KERNEL_STAGING/usr/lib/modules/"* "$ROOTFS_DIR/usr/lib/modules/"
if [ -d "$FW_STAGING/usr/lib/firmware" ]; then
    cp -a --no-preserve=ownership "$FW_STAGING/usr/lib/firmware/"* "$ROOTFS_DIR/usr/lib/firmware/"
fi
# Device-specific WCN3990 firmware must override the generic qca files.
if [ -d "$PROJECT_DIR/device/firmware/qca" ]; then
    install -Dm644 "$PROJECT_DIR/device/firmware/qca/crbtfw21.tlv" \
        "$ROOTFS_DIR/usr/lib/firmware/updates/qca/crbtfw21.tlv"
    install -Dm644 "$PROJECT_DIR/device/firmware/qca/crnv21.bin" \
        "$ROOTFS_DIR/usr/lib/firmware/updates/qca/crnv21.bin"
fi
if [ -d "$PROJECT_DIR/device/firmware/nfc" ]; then
    for nfcfw in "$PROJECT_DIR/device/firmware/nfc/"*; do
        [ -f "$nfcfw" ] && install -Dm644 "$nfcfw" "$ROOTFS_DIR/usr/lib/firmware/$(basename "$nfcfw")"
    done
fi
# Compatibility symlink for /lib/firmware if not usrmerged
if [ ! -e "$ROOTFS_DIR/lib/firmware" ] && [ -d "$ROOTFS_DIR/lib" ]; then
    ln -s ../usr/lib/firmware "$ROOTFS_DIR/lib/firmware"
fi

cp -a --no-preserve=ownership "$PROJECT_DIR/device/udev/"*.rules "$ROOTFS_DIR/etc/udev/rules.d/"
install -m 0644 "$PROJECT_DIR/device/modprobe/fogos-qcom.conf" "$ROOTFS_DIR/etc/modprobe.d/fogos-qcom.conf"
install -Dm644 "$PROJECT_DIR/device/modules-load.d/waydroid.conf" "$ROOTFS_DIR/etc/modules-load.d/waydroid.conf"
install -m 0755 "$PROJECT_DIR/device/scripts/fogos-early-init.sh" "$ROOTFS_DIR/usr/libexec/fogos/fogos-early-init.sh"
install -m 0755 "$PROJECT_DIR/device/scripts/fogos-usb-gadget.sh" "$ROOTFS_DIR/usr/libexec/fogos/fogos-usb-gadget.sh"
install -m 0755 "$PROJECT_DIR/device/scripts/fogos-firmware-loader.sh" "$ROOTFS_DIR/usr/libexec/fogos/fogos-firmware-loader.sh"
install -m 0755 "$PROJECT_DIR/device/scripts/fogos-wifi-modem.sh" "$ROOTFS_DIR/usr/libexec/fogos/fogos-wifi-modem.sh"
install -m 0755 "$PROJECT_DIR/device/scripts/fogos-fsg-mount.sh" "$ROOTFS_DIR/usr/libexec/fogos/fogos-fsg-mount.sh"
install -m 0755 "$PROJECT_DIR/device/scripts/fogos-modem-provision.sh" "$ROOTFS_DIR/usr/libexec/fogos/fogos-modem-provision.sh"
install -m 0755 "$PROJECT_DIR/device/scripts/fogos-mobileshell-fix.sh" "$ROOTFS_DIR/usr/libexec/fogos/fogos-mobileshell-fix.sh"
install -m 0755 "$PROJECT_DIR/device/scripts/fogos-voice-stream.sh" "$ROOTFS_DIR/usr/libexec/fogos/fogos-voice-stream"
install -m 0755 "$PROJECT_DIR/device/scripts/fogos-callaudio-route.py" "$ROOTFS_DIR/usr/libexec/fogos/fogos-callaudio-route"
install -m 0755 "$PROJECT_DIR/device/scripts/fogos-flashlight-helper.py" "$ROOTFS_DIR/usr/libexec/fogos/fogos-flashlight-helper"
install -m 0755 "$PROJECT_DIR/device/scripts/fogos-waydroid-session.py" "$ROOTFS_DIR/usr/libexec/fogos/fogos-waydroid-session"
install -m 0755 "$PROJECT_DIR/device/scripts/fogos-waydroid-cgroup-fix.py" "$ROOTFS_DIR/usr/libexec/fogos/fogos-waydroid-cgroup-fix"
install -m 0755 "$PROJECT_DIR/device/scripts/fogos-notify-feedback.py" "$ROOTFS_DIR/usr/libexec/fogos/fogos-notify-feedback"
install -m 0755 "$PROJECT_DIR/device/scripts/fogos-wake-sync.sh" "$ROOTFS_DIR/usr/libexec/fogos/fogos-wake-sync"
install -m 0755 "$PROJECT_DIR/device/scripts/fogos-gsm-time-sync.sh" "$ROOTFS_DIR/usr/libexec/fogos/fogos-gsm-time-sync"
install -Dm644 "$PROJECT_DIR/device/dbus-1/system.d/org.kde.plasma.mobileshell.flashlighthelper.conf" \
    "$ROOTFS_DIR/usr/share/dbus-1/system.d/org.kde.plasma.mobileshell.flashlighthelper.conf"
install -Dm644 "$PROJECT_DIR/device/dbus-1/system-services/org.kde.plasma.mobileshell.flashlighthelper.service" \
    "$ROOTFS_DIR/usr/share/dbus-1/system-services/org.kde.plasma.mobileshell.flashlighthelper.service"
install -Dm644 "$PROJECT_DIR/device/polkit-1/actions/org.kde.plasma.mobileshell.flashlighthelper.policy" \
    "$ROOTFS_DIR/usr/share/polkit-1/actions/org.kde.plasma.mobileshell.flashlighthelper.policy"
install -m 0644 "$PROJECT_DIR/device/systemd/fogos-early-init.service" "$ROOTFS_DIR/etc/systemd/system/fogos-early-init.service"
install -m 0644 "$PROJECT_DIR/device/systemd/fogos-mobileshell-fix.service" "$ROOTFS_DIR/etc/systemd/system/fogos-mobileshell-fix.service"
install -m 0644 "$PROJECT_DIR/device/systemd/fogos-usb-gadget.service" "$ROOTFS_DIR/etc/systemd/system/fogos-usb-gadget.service"
install -m 0644 "$PROJECT_DIR/device/systemd/fogos-firmware-loader.service" "$ROOTFS_DIR/etc/systemd/system/fogos-firmware-loader.service"
install -m 0644 "$PROJECT_DIR/device/systemd/fogos-wifi-modem.service" "$ROOTFS_DIR/etc/systemd/system/fogos-wifi-modem.service"
install -m 0644 "$PROJECT_DIR/device/systemd/tqftpserv.service" "$ROOTFS_DIR/etc/systemd/system/tqftpserv.service"
install -m 0644 "$PROJECT_DIR/device/systemd/rmtfs.service" "$ROOTFS_DIR/etc/systemd/system/rmtfs.service"
install -m 0644 "$PROJECT_DIR/device/systemd/pd-mapper.service.d/override.conf" "$ROOTFS_DIR/etc/systemd/system/pd-mapper.service.d/override.conf"
install -m 0644 "$PROJECT_DIR/device/systemd/ModemManager.service.d/10-fogos-slot-fix.conf" "$ROOTFS_DIR/etc/systemd/system/ModemManager.service.d/10-fogos-slot-fix.conf"
install -Dm644 "$PROJECT_DIR/device/systemd/tqftpserv.service.d/10-fogos-fsg.conf" "$ROOTFS_DIR/etc/systemd/system/tqftpserv.service.d/10-fogos-fsg.conf"
install -Dm644 "$PROJECT_DIR/device/systemd/neard.service.d/override.conf" "$ROOTFS_DIR/etc/systemd/system/neard.service.d/override.conf"
install -Dm644 "$PROJECT_DIR/device/systemd/NetworkManager.service.d/10-fogos-logind.conf" "$ROOTFS_DIR/etc/systemd/system/NetworkManager.service.d/10-fogos-logind.conf"
install -Dm644 "$PROJECT_DIR/device/systemd/waydroid-container.service.d/10-fogos-cgroup.conf" "$ROOTFS_DIR/etc/systemd/system/waydroid-container.service.d/10-fogos-cgroup.conf"
install -Dm644 "$PROJECT_DIR/device/plymouth/plymouthd.conf" "$ROOTFS_DIR/etc/plymouth/plymouthd.conf"
install -Dm644 "$PROJECT_DIR/device/systemd/plymouth-start.service.d/10-fogos-splash.conf" "$ROOTFS_DIR/etc/systemd/system/plymouth-start.service.d/10-fogos-splash.conf"
install -Dm644 "$PROJECT_DIR/device/systemd/plymouth-reboot.service.d/10-fogos-splash.conf" "$ROOTFS_DIR/etc/systemd/system/plymouth-reboot.service.d/10-fogos-splash.conf"
install -Dm644 "$PROJECT_DIR/device/systemd/plymouth-poweroff.service.d/10-fogos-splash.conf" "$ROOTFS_DIR/etc/systemd/system/plymouth-poweroff.service.d/10-fogos-splash.conf"
install -Dm644 "$PROJECT_DIR/device/systemd/man-db.timer.d/10-fogos-no-boot-stall.conf" "$ROOTFS_DIR/etc/systemd/system/man-db.timer.d/10-fogos-no-boot-stall.conf"
install -Dm644 "$PROJECT_DIR/device/systemd/fstrim.timer.d/10-fogos-no-boot-stall.conf" "$ROOTFS_DIR/etc/systemd/system/fstrim.timer.d/10-fogos-no-boot-stall.conf"
install -Dm644 "$PROJECT_DIR/device/systemd/zram-generator.conf" "$ROOTFS_DIR/etc/systemd/zram-generator.conf"
install -Dm644 "$PROJECT_DIR/device/sysctl/99-fogos-zram.conf" "$ROOTFS_DIR/etc/sysctl.d/99-fogos-zram.conf"
install -Dm644 "$PROJECT_DIR/device/tuned/ppd.conf" "$ROOTFS_DIR/etc/tuned/ppd.conf"
install -Dm644 "$PROJECT_DIR/device/tuned/profiles/fogos-powersave/tuned.conf" "$ROOTFS_DIR/etc/tuned/profiles/fogos-powersave/tuned.conf"
install -Dm644 "$PROJECT_DIR/device/tuned/profiles/fogos-balanced/tuned.conf" "$ROOTFS_DIR/etc/tuned/profiles/fogos-balanced/tuned.conf"
install -Dm644 "$PROJECT_DIR/device/tuned/profiles/fogos-performance/tuned.conf" "$ROOTFS_DIR/etc/tuned/profiles/fogos-performance/tuned.conf"
if [ -d "$PROJECT_DIR/device/plasma/quicksettings/org.kde.plasma.quicksetting.powerprofile" ]; then
    install -Dm644 "$PROJECT_DIR/device/plasma/quicksettings/org.kde.plasma.quicksetting.powerprofile/metadata.json" \
        "$ROOTFS_DIR/usr/share/plasma/quicksettings/org.kde.plasma.quicksetting.powerprofile/metadata.json"
    install -Dm644 "$PROJECT_DIR/device/plasma/quicksettings/org.kde.plasma.quicksetting.powerprofile/contents/ui/main.qml" \
        "$ROOTFS_DIR/usr/share/plasma/quicksettings/org.kde.plasma.quicksetting.powerprofile/contents/ui/main.qml"
fi
install -m 0644 "$PROJECT_DIR/device/systemd/hexagonrpcd-adsp-sensorspd.service" "$ROOTFS_DIR/etc/systemd/system/hexagonrpcd-adsp-sensorspd.service"
install -m 0644 "$PROJECT_DIR/device/systemd/iio-sensor-proxy.service.d/10-fogos-sensors.conf" "$ROOTFS_DIR/etc/systemd/system/iio-sensor-proxy.service.d/10-fogos-sensors.conf"
install -Dm644 "$PROJECT_DIR/device/systemd/sleep.conf.d/99-fogos-sleep.conf" "$ROOTFS_DIR/etc/systemd/sleep.conf.d/99-fogos-sleep.conf"
install -Dm644 "$PROJECT_DIR/device/display/99-fogos-power.conf" "$ROOTFS_DIR/etc/systemd/logind.conf.d/99-fogos-power.conf"
install -Dm644 "$PROJECT_DIR/device/display/90-fogos-media.conf" "$ROOTFS_DIR/etc/environment.d/90-fogos-media.conf"
install -Dm755 "$PROJECT_DIR/device/display/00-fogos-media.sh" "$ROOTFS_DIR/etc/profile.d/00-fogos-media.sh"
install -Dm644 "$PROJECT_DIR/device/display/mpv.conf" "$ROOTFS_DIR/etc/mpv/mpv.conf"
install -Dm644 "$PROJECT_DIR/device/display/opendisplay-sender.toml" "$ROOTFS_DIR/etc/skel/.config/opendisplay/sender.toml"
install -Dm644 "$PROJECT_DIR/device/display/opendisplay-sender.toml" "$ROOTFS_DIR/home/$FOGOS_USER/.config/opendisplay/sender.toml"
install -Dm644 "$PROJECT_DIR/device/geoclue/99-fogos-plasma.conf" "$ROOTFS_DIR/etc/geoclue/conf.d/99-fogos-plasma.conf"
install -Dm644 "$PROJECT_DIR/device/network/99-fogos-modem-mtu.conf" "$ROOTFS_DIR/etc/NetworkManager/conf.d/99-fogos-modem-mtu.conf"
install -Dm755 "$PROJECT_DIR/device/systemd/system-sleep/90-fogos-sensors" "$ROOTFS_DIR/usr/lib/systemd/system-sleep/90-fogos-sensors"
install -Dm755 "$PROJECT_DIR/device/systemd/system-sleep/95-fogos-wake-sync" "$ROOTFS_DIR/usr/lib/systemd/system-sleep/95-fogos-wake-sync"
install -Dm755 "$PROJECT_DIR/device/systemd/system-sleep/96-fogos-gsm-time" "$ROOTFS_DIR/usr/lib/systemd/system-sleep/96-fogos-gsm-time"
install -m 0644 "$PROJECT_DIR/device/systemd/fogos-wake-sync.service" "$ROOTFS_DIR/etc/systemd/system/fogos-wake-sync.service"
install -m 0644 "$PROJECT_DIR/device/systemd/fogos-wake-sync.timer" "$ROOTFS_DIR/etc/systemd/system/fogos-wake-sync.timer"
install -m 0644 "$PROJECT_DIR/device/systemd/fogos-gsm-time-sync.service" "$ROOTFS_DIR/etc/systemd/system/fogos-gsm-time-sync.service"
install -m 0644 "$PROJECT_DIR/device/systemd/fogos-gsm-time-sync.timer" "$ROOTFS_DIR/etc/systemd/system/fogos-gsm-time-sync.timer"
ln -sfn /run/msm-firmware-loader/dsp "$ROOTFS_DIR/usr/share/qcom/dsp"
ln -sfn /sys/devices/soc0 "$ROOTFS_DIR/usr/share/qcom/socinfo"
ln -sfn /run/msm-firmware-loader/mnt/persist-fastrpc/sensors/registry/registry "$ROOTFS_DIR/usr/share/qcom/sensors/registry"
install -Dm644 "$PROJECT_DIR/device/systemd/fogos-voice-stream@.service" \
    "$ROOTFS_DIR/usr/lib/systemd/user/fogos-voice-stream@.service"
install -Dm644 "$PROJECT_DIR/device/systemd/fogos-callaudio-route.service" \
    "$ROOTFS_DIR/usr/lib/systemd/user/fogos-callaudio-route.service"
install -Dm644 "$PROJECT_DIR/device/systemd/fogos-waydroid-session.service" \
    "$ROOTFS_DIR/usr/lib/systemd/user/fogos-waydroid-session.service"
install -Dm644 "$PROJECT_DIR/device/systemd/fogos-notify-feedback.service" \
    "$ROOTFS_DIR/usr/lib/systemd/user/fogos-notify-feedback.service"

if [ -d "$PROJECT_DIR/device/alsa/ucm2" ]; then
    mkdir -p "$ROOTFS_DIR/usr/share/alsa/ucm2/Qualcomm/sm8250" "$ROOTFS_DIR/usr/share/alsa/ucm2/conf.d/sm8250"
    install -m 0644 "$PROJECT_DIR/device/alsa/ucm2/Qualcomm/sm8250/Motorola-Moto-G34-5G.conf" \
        "$ROOTFS_DIR/usr/share/alsa/ucm2/Qualcomm/sm8250/Motorola-Moto-G34-5G.conf"
    install -m 0644 "$PROJECT_DIR/device/alsa/ucm2/Qualcomm/sm8250/HiFi-fogos.conf" \
        "$ROOTFS_DIR/usr/share/alsa/ucm2/Qualcomm/sm8250/HiFi-fogos.conf"
    install -m 0644 "$PROJECT_DIR/device/alsa/ucm2/Qualcomm/sm8250/VoiceCall-fogos.conf" \
        "$ROOTFS_DIR/usr/share/alsa/ucm2/Qualcomm/sm8250/VoiceCall-fogos.conf"
    ln -sfn ../../Qualcomm/sm8250/Motorola-Moto-G34-5G.conf \
        "$ROOTFS_DIR/usr/share/alsa/ucm2/conf.d/sm8250/Motorola-Moto-G34-5G.conf"
fi
if [ -f "$PROJECT_DIR/device/alsa/wireplumber/51-fogos-audio.conf" ]; then
    install -Dm644 "$PROJECT_DIR/device/alsa/wireplumber/51-fogos-audio.conf" \
        "$ROOTFS_DIR/etc/wireplumber/wireplumber.conf.d/51-fogos-audio.conf"
fi
if [ -f "$PROJECT_DIR/device/alsa/wireplumber/51-fogos-camera.conf" ]; then
    install -Dm644 "$PROJECT_DIR/device/alsa/wireplumber/51-fogos-camera.conf" \
        "$ROOTFS_DIR/etc/wireplumber/wireplumber.conf.d/51-fogos-camera.conf"
fi

if [ -d "$SHIMS_STAGING/usr/bin" ]; then
    cp -a --no-preserve=ownership "$SHIMS_STAGING/usr/bin/"* "$ROOTFS_DIR/usr/bin/" 2>/dev/null || true
fi
if [ -d "$SHIMS_STAGING/usr/lib64" ]; then
    cp -a --no-preserve=ownership "$SHIMS_STAGING/usr/lib64/"* "$ROOTFS_DIR/usr/lib64/" 2>/dev/null || true
fi
if [ -d "$SENSORS_STAGING" ]; then
    cp -a --no-preserve=ownership "$SENSORS_STAGING/"* "$ROOTFS_DIR/" 2>/dev/null || true
fi

# Generate deterministic or fresh UUID for /etc/fstab and ext4 filesystem
ROOT_UUID="$(uuidgen 2>/dev/null || cat /proc/sys/kernel/random/uuid)"
echo "$ROOT_UUID" > "$ROOT_UUID_FILE"

cat > "$ROOTFS_DIR/etc/fstab" <<EOF
/dev/sde26  /  ext4  defaults,relatime  0  1
EOF
echo "opensuse-fogos" > "$ROOTFS_DIR/etc/hostname"

# Prepare QEMU chroot
install -Dm755 "$QEMU_BIN" "$ROOTFS_DIR/usr/bin/qemu-aarch64-static"
cp -L /etc/resolv.conf "$ROOTFS_DIR/etc/resolv.conf.fogos-tmp" || true
if [ -e "$ROOTFS_DIR/etc/resolv.conf" ] && [ ! -L "$ROOTFS_DIR/etc/resolv.conf" ]; then
    mv "$ROOTFS_DIR/etc/resolv.conf" "$ROOTFS_DIR/etc/resolv.conf.orig"
fi
[ -f "$ROOTFS_DIR/etc/resolv.conf.fogos-tmp" ] && mv "$ROOTFS_DIR/etc/resolv.conf.fogos-tmp" "$ROOTFS_DIR/etc/resolv.conf"

mkdir -p "$ROOTFS_DIR/proc" "$ROOTFS_DIR/sys" "$ROOTFS_DIR/dev" "$ROOTFS_DIR/dev/pts" "$ROOTFS_DIR/run" "$ROOTFS_DIR/tmp"
chmod 1777 "$ROOTFS_DIR/tmp"
mount --bind /proc "$ROOTFS_DIR/proc"
mount --bind /sys "$ROOTFS_DIR/sys"
mount --bind /dev "$ROOTFS_DIR/dev"
mount -t devpts devpts "$ROOTFS_DIR/dev/pts"

cleanup_chroot() {
    umount "$ROOTFS_DIR/dev/pts" 2>/dev/null || true
    umount "$ROOTFS_DIR/dev" 2>/dev/null || true
    umount "$ROOTFS_DIR/sys" 2>/dev/null || true
    umount "$ROOTFS_DIR/proc" 2>/dev/null || true
    if [ -e "$ROOTFS_DIR/etc/resolv.conf.orig" ]; then
        mv -f "$ROOTFS_DIR/etc/resolv.conf.orig" "$ROOTFS_DIR/etc/resolv.conf"
    fi
    rm -f "$ROOTFS_DIR/usr/bin/qemu-aarch64-static"
}
trap cleanup_chroot EXIT

KREL="$(cat "$KERNEL_STAGING/kernel.release")"

echo "[*] Running openSUSE aarch64 chroot configuration (QEMU)..."
chroot "$ROOTFS_DIR" /usr/bin/qemu-aarch64-static /bin/bash -euo pipefail -c "
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

if [ '${OFFLINE:-0}' != '1' ]; then
    zypper --non-interactive --gpg-auto-import-keys refresh
    zypper --non-interactive install --no-recommends udev kmod e2fsprogs busybox-static \
        glibc-locale glibc-lang timezone \
        ModemManager NetworkManager-wwan libqmi-tools geoclue2 qt6-positioning python3-gobject python3-dbus-python neard wireless-regdb \
        plymouth plymouth-theme-opensuse-beat plymouth-scripts zram-generator tuned tuned-ppd \
        v4l-utils libcamera-ipa libcamera-cam gstreamer-plugin-pipewire \
        gstreamer-plugins-good gstreamer-plugins-bad snapshot \
        xdg-desktop-portal-gtk nautilus myspell-id_ID
    LANG_PKGS=\$(comm -12 \
        <(rpm -qa --qf '%{NAME}-lang\n' | sort -u) \
        <(zypper --non-interactive --no-refresh se -t package '*-lang' | awk -F'|' 'NF >= 2 { gsub(/ /, \"\", \$2); if (\$2 ~ /-lang\$/) print \$2 }' | sort -u)) || true
    if [ -n \"\$LANG_PKGS\" ]; then
        zypper --non-interactive --no-refresh install --no-recommends \$LANG_PKGS
    fi
fi

if [ -e '/usr/share/zoneinfo/$FOGOS_TIMEZONE' ]; then
    ln -sfn '/usr/share/zoneinfo/$FOGOS_TIMEZONE' /etc/localtime
fi
printf 'LANG=%s\n' '$FOGOS_LOCALE' > /etc/locale.conf

getent group wheel >/dev/null || groupadd -r wheel
getent group fastrpc >/dev/null || groupadd -r fastrpc
if ! id -u fastrpc >/dev/null 2>&1; then
    useradd -r -g fastrpc -s /sbin/nologin -d / -M fastrpc
fi
if ! id -u '$FOGOS_USER' >/dev/null 2>&1; then
    useradd -m -G wheel,video,render,input,audio -s /bin/bash '$FOGOS_USER'
fi
echo 'root:$FOGOS_PASS' | chpasswd
echo '$FOGOS_USER:$FOGOS_PASS' | chpasswd

for cfg_dir in /etc/skel/.config /home/'$FOGOS_USER'/.config; do
    mkdir -p \"\$cfg_dir\"
    cat > \"\$cfg_dir/plasma-localerc\" <<'LOCALEEOF'
[Formats]
LANG=$FOGOS_LOCALE

[Translations]
LANGUAGE=$FOGOS_LANGUAGE
LOCALEEOF
done
for app_dir in /etc/skel/.local/share/applications /home/'$FOGOS_USER'/.local/share/applications; do
    mkdir -p \"\$app_dir\"
    cat > \"\$app_dir/org.kde.dolphinsu.desktop\" <<'SUAPP_EOF'
[Desktop Entry]
Type=Application
Name=File Manager - Super User Mode
NoDisplay=true
Hidden=true
SUAPP_EOF
    cat > \"\$app_dir/org.kde.plasma.camera.desktop\" <<'PCAM_EOF'
[Desktop Entry]
Type=Application
Name=Camera
NoDisplay=true
PCAM_EOF
done
chown -R '$FOGOS_USER:$FOGOS_USER' /home/'$FOGOS_USER'/.config /home/'$FOGOS_USER'/.local

mkdir -p /etc/sudoers.d
echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/wheel
chmod 0440 /etc/sudoers.d/wheel

mkdir -p /etc/ssh/sshd_config.d
cat > /etc/ssh/sshd_config.d/99-fogos.conf <<'SSHEOF'
PasswordAuthentication yes
KbdInteractiveAuthentication yes
PermitRootLogin yes
SSHEOF

depmod -a '$KREL'

systemctl enable sshd.service
systemctl enable fogos-early-init.service
systemctl enable fogos-usb-gadget.service
systemctl enable fogos-mobileshell-fix.service
systemctl enable fogos-wake-sync.timer
systemctl enable fogos-gsm-time-sync.service
systemctl enable fogos-gsm-time-sync.timer
systemctl enable tuned.service tuned-ppd.service
[ -f /usr/lib/systemd/system/neard.service ] && systemctl enable neard.service || true
systemctl --global enable fogos-callaudio-route.service
systemctl --global enable fogos-waydroid-session.service
systemctl --global enable fogos-notify-feedback.service
# X11-only Plasma helper daemons crash (SIGABRT) under pure Wayland without DISPLAY
mkdir -p /etc/systemd/user
ln -sfn /dev/null /etc/systemd/user/plasma-gmenudbusmenuproxy.service
ln -sfn /dev/null /etc/systemd/user/plasma-kaccess.service
ln -sfn /dev/null /etc/systemd/user/plasma-xembedsniproxy.service
if [ -x /usr/local/bin/hexagonrpcd ] || [ -x /usr/bin/hexagonrpcd ]; then
    systemctl enable hexagonrpcd-adsp-sensorspd.service
fi
chkstat --system || true
"

# Copy out busybox binary if present for initramfs builder
if [ -x "$ROOTFS_DIR/usr/bin/busybox-static" ]; then
    install -Dm755 "$ROOTFS_DIR/usr/bin/busybox-static" "$PROJECT_DIR/output/busybox-aarch64"
elif [ -x "$ROOTFS_DIR/usr/bin/busybox" ]; then
    install -Dm755 "$ROOTFS_DIR/usr/bin/busybox" "$PROJECT_DIR/output/busybox-aarch64"
fi

cleanup_chroot
trap - EXIT

echo "[*] Building raw ext4 image ($IMAGE_SIZE_MB MiB, UUID=$ROOT_UUID)..."
rm -f "$RAW_IMG" "$SPARSE_IMG"
truncate -s "${IMAGE_SIZE_MB}M" "$RAW_IMG"
mkfs.ext4 -F -L "openSUSE_root" -U "$ROOT_UUID" -d "$ROOTFS_DIR" "$RAW_IMG"

echo "[*] Converting to Android sparse image..."
img2simg "$RAW_IMG" "$SPARSE_IMG"

echo "[+] Rootfs ready:"
echo "    UUID   : $ROOT_UUID"
echo "    Raw    : $RAW_IMG"
echo "    Sparse : $SPARSE_IMG"
