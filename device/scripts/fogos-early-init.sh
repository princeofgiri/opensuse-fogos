#!/bin/sh
set -eu

# Set all Qualcomm subsystem restart levels to RELATED so DSP/modem restarts do not panic the kernel
for s in /sys/bus/msm_subsys/devices/subsys*; do
    [ -e "$s/restart_level" ] && echo RELATED > "$s/restart_level" 2>/dev/null || true
done

# Unmount any dummy battery type if present and set fast-charge current limit (2.5A)
umount /sys/class/power_supply/qcom_battery/type 2>/dev/null || true
if [ -e /sys/class/power_supply/qcom_battery ]; then
    umount "$(readlink -f /sys/class/power_supply/qcom_battery)/type" 2>/dev/null || true
fi
FCC="/sys/bus/iio/devices/iio:device5/in_current_main_constant_charge_current_max_input"
if [ -f "$FCC" ]; then
    echo 2500000 > "$FCC" 2>/dev/null || true
fi

# Ensure Adreno 619 zap shader (qcom/a615_zap.*) is staged from modem_b if absent
if [ ! -f /usr/lib/firmware/qcom/a615_zap.mdt ] && [ -b /dev/disk/by-partlabel/modem_b ]; then
    mkdir -p /run/fogos-modem /usr/lib/firmware/qcom
    if mount -o ro /dev/disk/by-partlabel/modem_b /run/fogos-modem 2>/dev/null; then
        cp -a /run/fogos-modem/image/a615_zap.* /usr/lib/firmware/qcom/ 2>/dev/null || true
        umount /run/fogos-modem 2>/dev/null || true
    fi
    rmdir /run/fogos-modem 2>/dev/null || true
fi

# fogos: ilitek probe requires chipone to touch the shared SPI/reset bus first when modular
if ! grep -qiE 'ILITEK|chipone|focaltech' /proc/bus/input/devices 2>/dev/null && \
   ! grep -qE 'ilitek_v3_mmi\.ko$' "/lib/modules/$(uname -r)/modules.builtin" 2>/dev/null; then
    modprobe chipone_tddi_v2_mmi 2>/dev/null || true
    sleep 5
    modprobe ilitek_v3_mmi 2>/dev/null || true
fi

# Default Waydroid Android locale and timezone to Indonesian once initialized
WAYDROID_BASE_PROP="/var/lib/waydroid/waydroid_base.prop"
if [ -f "$WAYDROID_BASE_PROP" ]; then
    grep -q '^persist\.sys\.locale=' "$WAYDROID_BASE_PROP" || printf 'persist.sys.locale=id-ID\n' >> "$WAYDROID_BASE_PROP"
    grep -q '^persist\.sys\.timezone=' "$WAYDROID_BASE_PROP" || printf 'persist.sys.timezone=Asia/Jakarta\n' >> "$WAYDROID_BASE_PROP"
fi
