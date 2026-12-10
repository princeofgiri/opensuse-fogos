#!/bin/sh
set -eu

# Prepare Motorola/Qualcomm modem RFS paths before tqftpserv and rmtfs start.
# The modem reads its carrier/MCFG configuration over TFTP very early during
# MPSS boot. On the stock firmware these paths are:
#   /readonly/vendor/fsg -> fsg partition (carrier mcfg_sw files)
# and the modem RFS daemons expect the modem_fsg/modem_fsc/modem_fs1/modem_fs2
# partition aliases to exist. Mounting FSG only after ModemManager starts is
# too late: the modem silently skips its RFS config reads, the USIM application
# stays at "detected" and NAS reports the home network as NotProvisioned.

BASEDIR="/run/msm-firmware-loader"

SLOT="$(grep -o 'androidboot\.slot_suffix=_[ab]' /proc/cmdline 2>/dev/null | head -n1 | cut -d= -f2 || true)"
if [ -z "$SLOT" ]; then
    if [ -e /dev/disk/by-partlabel/fsg_b ]; then
        SLOT="_b"
    else
        SLOT="_a"
    fi
fi

# Partition aliases used by the modem RFS stack.
FSG_DEV="/dev/disk/by-partlabel/fsg${SLOT}"
[ -e "$FSG_DEV" ] || FSG_DEV="/dev/disk/by-partlabel/fsg_a"
ln -sfn "$FSG_DEV" /dev/disk/by-partlabel/modem_fsg
ln -sfn "$FSG_DEV" /dev/disk/by-partlabel/fsg
ln -sfn /dev/disk/by-partlabel/fsc /dev/disk/by-partlabel/modem_fsc
ln -sfn /dev/disk/by-partlabel/modemst1 /dev/disk/by-partlabel/modem_fs1
ln -sfn /dev/disk/by-partlabel/modemst2 /dev/disk/by-partlabel/modem_fs2

mkdir -p /mnt/fsg /vendor/fsg /readonly/vendor/fsg /lib/firmware/fsg
if ! mountpoint -q /mnt/fsg 2>/dev/null; then
    mount -t ext4 -o ro,nodev,nosuid "$FSG_DEV" /mnt/fsg 2>/dev/null || true
fi
if mountpoint -q /mnt/fsg 2>/dev/null; then
    mountpoint -q /vendor/fsg 2>/dev/null || mount --bind /mnt/fsg /vendor/fsg 2>/dev/null || true
    mountpoint -q /readonly/vendor/fsg 2>/dev/null || mount --bind /mnt/fsg /readonly/vendor/fsg 2>/dev/null || true
    mountpoint -q /lib/firmware/fsg 2>/dev/null || mount --bind /mnt/fsg /lib/firmware/fsg 2>/dev/null || true
fi

# Seed the modem's read-write RFS tree from the persist partition. These files
# (HOB, datablocks and RF calibration) are written by the stock firmware and
# are required for UIM/NAS provisioning to complete. Copy only missing files:
# the modem may already have updated ticf.bin or created its own entries.
PERSIST_RFS="$BASEDIR/mnt/persist/rfs/msm/mpss"
if [ -d "$PERSIST_RFS" ]; then
    mkdir -p /var/lib/tqftpserv
    for f in shob.bin dhob.bin datablock mot_rfs cal_rfs; do
        [ -e "$PERSIST_RFS/$f" ] || continue
        cp -a -n "$PERSIST_RFS/$f" /var/lib/tqftpserv/ 2>/dev/null || true
    done
fi

# Make the modem image .jsn descriptors available to tqftpserv (same as the
# postmarketOS device package does in its tqftpserv start_pre).
MODEM_DIR="$BASEDIR/mnt/modem${SLOT}"
if [ ! -d "$MODEM_DIR/image" ]; then
    MODEM_DIR="$(ls -d "$BASEDIR"/mnt/modem_* 2>/dev/null | head -n1 || true)"
fi
if [ -n "${MODEM_DIR:-}" ] && [ -d "$MODEM_DIR/image" ]; then
    mkdir -p /var/lib/tqftpserv
    for f in "$MODEM_DIR/image"/*.jsn; do
        [ -e "$f" ] || continue
        b="$(basename "$f")"
        [ -s "/lib/firmware/$b" ] || cp -f "$f" "/lib/firmware/$b" 2>/dev/null || true
    done
    ln -sf /lib/firmware/wlanmdsp.mbn /var/lib/tqftpserv/ 2>/dev/null || true
fi

exit 0
