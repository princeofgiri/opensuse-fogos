#!/bin/sh
set -eu

BASEDIR="/run/msm-firmware-loader"

# Determine active A/B slot from kernel cmdline, defaulting to _b on fogos
SLOT="$(grep -o 'androidboot\.slot_suffix=_[ab]' /proc/cmdline 2>/dev/null | head -n1 | cut -d= -f2 || true)"
if [ -z "$SLOT" ]; then
    if [ -e /dev/disk/by-partlabel/modem_b ]; then
        SLOT="_b"
    else
        SLOT="_a"
    fi
fi

# Recreate staging tree cleanly on tmpfs
if ! mountpoint -q "$BASEDIR" 2>/dev/null; then
    mkdir -p "$BASEDIR"
    mount -o mode=755,nodev,noexec,nosuid -t tmpfs none "$BASEDIR"
fi
rm -rf "$BASEDIR/target"
mkdir -p "$BASEDIR/mnt" "$BASEDIR/target" "$BASEDIR/target/qca"

mount_part() {
    partlabel="$1"
    mntdir="$BASEDIR/mnt/$partlabel"
    mkdir -p "$mntdir"
    if mountpoint -q "$mntdir" 2>/dev/null; then
        return 0
    fi
    dev=""
    if [ -e "/dev/disk/by-partlabel/$partlabel" ]; then
        dev="/dev/disk/by-partlabel/$partlabel"
    else
        for part in /sys/block/sd*/sd* /sys/block/mmcblk*/mmcblk*p*; do
            [ -e "$part/uevent" ] || continue
            pname="$(sed -n 's/^PARTNAME=//p' "$part/uevent" | head -n1)"
            if [ "$pname" = "$partlabel" ]; then
                dname="$(sed -n 's/^DEVNAME=//p' "$part/uevent" | head -n1)"
                dev="/dev/$dname"
                break
            fi
        done
    fi
    if [ -n "$dev" ] && [ -b "$dev" ]; then
        mount -o ro,nodev,noexec,nosuid "$dev" "$mntdir" 2>/dev/null || true
    fi
}

for p in "modem${SLOT}" "dsp${SLOT}" "bluetooth${SLOT}" "persist"; do
    mount_part "$p"
done

[ -d "$BASEDIR/mnt/dsp${SLOT}" ] && ln -sfn "$BASEDIR/mnt/dsp${SLOT}" "$BASEDIR/dsp"

# Optional UID/GID-mapped persist mount if fastrpc user exists
if id -u fastrpc >/dev/null 2>&1 && [ -f "$BASEDIR/mnt/persist/sensors/registry/registry/sensors_registry" ]; then
    if ! mountpoint -q "$BASEDIR/mnt/persist-fastrpc" 2>/dev/null; then
        s_uid="$(stat -c '%u' "$BASEDIR/mnt/persist/sensors/registry/registry/sensors_registry")"
        s_gid="$(stat -c '%g' "$BASEDIR/mnt/persist/sensors/registry/registry/sensors_registry")"
        t_uid="$(id -u fastrpc)"
        t_gid="$(id -g fastrpc)"
        mkdir -p "$BASEDIR/mnt/persist-fastrpc"
        mount -o ro,nodev,noexec,nosuid \
            --map-users="$s_uid:$t_uid:1" \
            --map-groups="$s_gid:$t_gid:1" \
            /dev/disk/by-partlabel/persist "$BASEDIR/mnt/persist-fastrpc" 2>/dev/null || true
    fi
fi

# Preserve preinstalled firmware files (e.g. qcom/a615_zap.*, touch/amp/nfc blobs)
# while keeping qcom/ a tmpfs directory so extra subdirs don't write to rootfs
if [ -d /usr/lib/firmware ]; then
    for entry in /usr/lib/firmware/*; do
        [ -e "$entry" ] || continue
        name="$(basename "$entry")"
        case "$name" in
            image|modem_pr|*.jsn|qcom|ath10k) continue ;;
        esac
        [ -e "$BASEDIR/target/$name" ] || ln -s "$entry" "$BASEDIR/target/$name"
    done
    if [ -d /usr/lib/firmware/qcom ]; then
        mkdir -p "$BASEDIR/target/qcom"
        for qentry in /usr/lib/firmware/qcom/*; do
            [ -e "$qentry" ] || continue
            qname="$(basename "$qentry")"
            [ -e "$BASEDIR/target/qcom/$qname" ] || ln -s "$qentry" "$BASEDIR/target/qcom/$qname"
        done
    fi
    if [ -d /usr/lib/firmware/ath10k/WCN3990/hw1.0 ]; then
        mkdir -p "$BASEDIR/target/ath10k/WCN3990/hw1.0"
        for aentry in /usr/lib/firmware/ath10k/WCN3990/hw1.0/*; do
            [ -e "$aentry" ] || continue
            aname="$(basename "$aentry")"
            [ -e "$BASEDIR/target/ath10k/WCN3990/hw1.0/$aname" ] || ln -s "$aentry" "$BASEDIR/target/ath10k/WCN3990/hw1.0/$aname"
        done
    fi
fi

# Link modem partition blobs and subdirectories (image/* -> target/*)
MODEM_IMG="$BASEDIR/mnt/modem${SLOT}/image"
if [ -d "$MODEM_IMG" ]; then
    for item in "$MODEM_IMG"/*; do
        [ -e "$item" ] || continue
        name="$(basename "$item")"
        [ -e "$BASEDIR/target/$name" ] || ln -s "$item" "$BASEDIR/target/$name"
    done

    # Stage non-empty .jsn files for pd-mapper in /usr/lib/firmware/
    for jsn in "$MODEM_IMG"/*.jsn; do
        [ -e "$jsn" ] || continue
        b="$(basename "$jsn")"
        if [ ! -s "/usr/lib/firmware/$b" ]; then
            cp -f "$jsn" "/usr/lib/firmware/$b" 2>/dev/null || true
        fi
    done

    # Provide /lib/firmware/{image,modem_pr} links required by modem TZIQ / RFC
    ln -sfn "$MODEM_IMG" /usr/lib/firmware/image
    if [ -d "$MODEM_IMG/modem_pr" ]; then
        ln -sfn "$MODEM_IMG/modem_pr" /usr/lib/firmware/modem_pr
    fi

    # Stage WCN3990 board calibration (BDF) and WLAN DSP firmware for ath10k_snoc
    mkdir -p "$BASEDIR/target/ath10k/WCN3990/hw1.0"
    if [ -f "$MODEM_IMG/bdwlan_fogos_ipa.bin" ]; then
        ln -sfn "$MODEM_IMG/bdwlan_fogos_ipa.bin" "$BASEDIR/target/ath10k/WCN3990/hw1.0/board.bin"
    elif [ -f "$MODEM_IMG/bdwlan.bin" ]; then
        ln -sfn "$MODEM_IMG/bdwlan.bin" "$BASEDIR/target/ath10k/WCN3990/hw1.0/board.bin"
    fi
    if [ -f "$MODEM_IMG/wlanmdsp.mbn" ]; then
        ln -sfn "$MODEM_IMG/wlanmdsp.mbn" "$BASEDIR/target/ath10k/WCN3990/hw1.0/wlanmdsp.mbn"
    fi
fi

# Link Bluetooth firmware from bluetooth slot into target/qca/
BT_DIR="$BASEDIR/mnt/bluetooth${SLOT}/image"
[ -d "$BT_DIR" ] || BT_DIR="$BASEDIR/mnt/bluetooth${SLOT}"
if [ -d "$BT_DIR" ]; then
    for btblob in "$BT_DIR"/*; do
        [ -f "$btblob" ] || continue
        name="$(basename "$btblob")"
        [ -e "$BASEDIR/target/qca/$name" ] || ln -s "$btblob" "$BASEDIR/target/qca/$name"
    done
fi

# Optional persist Wi-Fi NV / sensor registry
if [ -f "$BASEDIR/mnt/persist/WCNSS_qcom_wlan_nv.bin" ] && [ ! -e "$BASEDIR/target/WCNSS_qcom_wlan_nv.bin" ]; then
    ln -s "$BASEDIR/mnt/persist/WCNSS_qcom_wlan_nv.bin" "$BASEDIR/target/WCNSS_qcom_wlan_nv.bin"
fi
if [ -f "$BASEDIR/mnt/persist/sensors/sns.reg" ] && [ ! -e "$BASEDIR/target/qcom/sensors/sns.reg" ]; then
    mkdir -p "$BASEDIR/target/qcom/sensors"
    ln -s "$BASEDIR/mnt/persist/sensors/sns.reg" "$BASEDIR/target/qcom/sensors/sns.reg"
fi

# Kernel remoteproc expects .mbn instead of .mdt on some subsystems
for mdt in "$BASEDIR"/target/*.mdt; do
    [ -e "$mdt" ] || continue
    mbn="${mdt%.mdt}.mbn"
    [ -e "$mbn" ] || ln -s "$mdt" "$mbn"
done

# Point kernel firmware loader to staged tmpfs tree
printf "%s" "$BASEDIR/target" > /sys/module/firmware_class/parameters/path

# Create rmtfs partlabel symlinks (modemst1/2, fsc, fsg)
mkdir -p /dev/disk/by-partlabel
FSG_TGT="$(readlink "/dev/disk/by-partlabel/fsg${SLOT}" 2>/dev/null || true)"
[ -n "$FSG_TGT" ] || FSG_TGT="$(readlink /dev/disk/by-partlabel/fsg_b 2>/dev/null || true)"
[ -n "$FSG_TGT" ] && ln -sfn "$FSG_TGT" /dev/disk/by-partlabel/modem_fsg
FSC_TGT="$(readlink /dev/disk/by-partlabel/fsc 2>/dev/null || true)"
[ -n "$FSC_TGT" ] && ln -sfn "$FSC_TGT" /dev/disk/by-partlabel/modem_fsc
FS1_TGT="$(readlink /dev/disk/by-partlabel/modemst1 2>/dev/null || true)"
[ -n "$FS1_TGT" ] && ln -sfn "$FS1_TGT" /dev/disk/by-partlabel/modem_fs1
FS2_TGT="$(readlink /dev/disk/by-partlabel/modemst2 2>/dev/null || true)"
[ -n "$FS2_TGT" ] && ln -sfn "$FS2_TGT" /dev/disk/by-partlabel/modem_fs2

# Load IPA and Venus now that firmware blobs are staged and before rmtfs powers remoteproc0
/sbin/modprobe ipa 2>/dev/null || true
/sbin/modprobe venus_core 2>/dev/null || true
