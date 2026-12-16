#!/bin/sh
# Repair helper: install the fixed FS1815 module into the rootfs, then reboot.

log() { echo "[repair] $*"; }

log "mounting root"
if ! mount -t ext4 -o rw /dev/sde26 /sysroot; then
    log "mount failed"
    exec /bin/sh
fi

D=/sysroot/usr/lib/modules/6.12.16/kernel/sound/soc/codecs
mkdir -p "$D"
if [ -f /repair/snd-soc-fs1815.ko.zst ]; then
    cp -f /repair/snd-soc-fs1815.ko.zst "$D/snd-soc-fs1815.ko.zst" && log "module copied"
fi
rm -f "$D/fsm_drv.ko.zst" && log "old fsm_drv removed"

mount --bind /dev /sysroot/dev
mount --bind /proc /sysroot/proc
mount --bind /sys /sysroot/sys
chroot /sysroot /usr/sbin/depmod -a 6.12.16 && log "depmod done"
umount /sysroot/sys /sysroot/proc /sysroot/dev 2>/dev/null
umount /sysroot
sync
log "rebooting"
reboot -f
