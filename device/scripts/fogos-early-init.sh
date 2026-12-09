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

# fogos: ilitek probe requires chipone to touch the shared SPI/reset bus first
modprobe chipone_tddi_v2_mmi 2>/dev/null || true
sleep 5
modprobe ilitek_v3_mmi 2>/dev/null || true
