#!/bin/sh
# Prepare the Qualcomm modem and SIM before ModemManager starts.
# Mirrors the proven postmarketOS modemmanager-wrapper sequence:
#   1. wait for QMI, bring baseband online
#   2. prepare IPA sysfs link used by libmm-slot-fix
#   3. activate the primary GW provisioning session if the card app
#      is only 'detected', then wait until it becomes 'ready'
set -u

# 1. Wait for QRTR node 0 / QMI DMS to respond.
for _ in $(seq 1 60); do
    if qmicli -d qrtr://0 --dms-get-operating-mode >/dev/null 2>&1; then
        break
    fi
    sleep 1
done
qmicli -d qrtr://0 --dms-set-operating-mode=online >/dev/null 2>&1 || true

# 2. Initialize IPA WAN pipes once rmnet_ipa0 is registered by the kernel,
#    and prepare the qmapmux sysfs redirection used by libmm-slot-fix.
for _ in $(seq 1 45); do
    [ -d /sys/class/net/rmnet_ipa0 ] && break
    sleep 1
done
if [ -x /usr/bin/rmnet-setup ] && [ -d /sys/class/net/rmnet_ipa0 ]; then
    /usr/bin/rmnet-setup rmnet_ipa0 >/dev/null 2>&1 || true
fi
# Remove any stale qmapmux links left from a prior ModemManager crash/restart.
for dev in /sys/class/net/qmapmux*; do
    [ -e "$dev" ] || continue
    ip link del "$(basename "$dev")" >/dev/null 2>&1 || true
done
mkdir -p /run/mm_qmapmux_sysfs
IPA_PATH="$(readlink -f /sys/class/net/rmnet_ipa0 2>/dev/null || true)"
if [ -n "$IPA_PATH" ]; then
    ln -sfn "$IPA_PATH" /run/mm_qmapmux_sysfs/lower_rmnet_ipa0
fi

# 3. SIM application init: activate provisioning session once, then wait.
PROVISIONED=0
for _ in $(seq 1 60); do
    status="$(qmicli -d qrtr://0 --uim-get-card-status 2>/dev/null)"
    if echo "$status" | grep -q "Application state: 'ready'"; then
        qmicli -d qrtr://0 --dms-set-operating-mode=online >/dev/null 2>&1 || true
        break
    elif [ "$PROVISIONED" -eq 0 ] && echo "$status" | grep -q "Application state: 'detected'"; then
        AID="$(echo "$status" | awk '/Application type:.*usim/{found=1} found && /Application ID:/{getline; gsub(/[: \t\r\n]/,""); print $1; exit}')"
        [ -z "$AID" ] && AID="$(echo "$status" | awk '/Application ID:/{getline; gsub(/[: \t\r\n]/,""); print $1; exit}')"
        [ -z "$AID" ] && AID="A0000000871002F230FF018907020000"
        qmicli -d qrtr://0 --uim-change-provisioning-session="session-type=primary-gw-provisioning,activate=yes,slot=1,aid=$AID" >/dev/null 2>&1 || true
        qmicli -d qrtr://0 --dms-set-operating-mode=online >/dev/null 2>&1 || true
        PROVISIONED=1
    fi
    sleep 1
done

qmicli -d qrtr://0 --dms-set-operating-mode=online >/dev/null 2>&1 || true

# 4. Pre-enable NMEA traces on QMI LOC (ModemManager's SetNmeaTypes call times out on SM6375)
qmicli -d qrtr://0 --loc-set-nmea-types="gga|rmc|gsv|gsa|vtg" >/dev/null 2>&1 || true
exit 0
