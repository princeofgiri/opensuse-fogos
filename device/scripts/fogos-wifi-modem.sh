#!/bin/sh
set -u

# Boot ADSP (remoteproc1) and CDSP (remoteproc2) once firmware path & PD mapper are ready
for rp in /sys/class/remoteproc/remoteproc1 /sys/class/remoteproc/remoteproc2; do
    if [ -e "$rp/state" ] && [ "$(cat "$rp/state" 2>/dev/null)" = "offline" ]; then
        echo start > "$rp/state" 2>/dev/null || true
    fi
done

# Wait for rmtfs to power remoteproc0 (modem)
for _ in $(seq 1 30); do
    [ "$(cat /sys/class/remoteproc/remoteproc0/state 2>/dev/null)" = "running" ] && break
    sleep 0.5
done

# Wait for WLFW service (QRTR service 69) from modem before probing ath10k_snoc
for _ in $(seq 1 20); do
    qrtr-lookup 2>/dev/null | grep -qE '^[[:space:]]*69[[:space:]]+' && break
    sleep 0.5
done

/sbin/modprobe ath10k_snoc 2>/dev/null || true

for _ in $(seq 1 20); do
    [ -d /sys/class/net/wlan0 ] && break
    sleep 0.5
done

if [ -d /sys/class/net/wlan0 ]; then
    MAC="$(grep -oE '(androidboot\.)?wifimacaddr=[^, ]+' /proc/cmdline 2>/dev/null | head -n1 | cut -d= -f2 || true)"
    if [ -n "$MAC" ]; then
        ip link set dev wlan0 down 2>/dev/null || true
        ip link set dev wlan0 address "$MAC" 2>/dev/null || true
    fi
    rfkill unblock wifi 2>/dev/null || true
    ip link set dev wlan0 up 2>/dev/null || true
    if command -v nmcli >/dev/null 2>&1; then
        nmcli radio wifi on 2>/dev/null || true
    fi
fi

# Bring up IPA netdev if present
for _ in $(seq 1 10); do
    [ -d /sys/class/net/rmnet_ipa0 ] && break
    sleep 0.5
done
if [ -d /sys/class/net/rmnet_ipa0 ]; then
    ip link set dev rmnet_ipa0 up 2>/dev/null || true
fi
