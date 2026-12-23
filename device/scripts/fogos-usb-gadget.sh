#!/bin/sh
set -eu

CONFIGFS="/sys/kernel/config/usb_gadget"
GADGET="$CONFIGFS/g1"
HOST_IP="172.16.42.1/24"
ENSURE_ONLY=0
[ "${1:-}" = "--ensure" ] && ENSURE_ONLY=1

modprobe libcomposite 2>/dev/null || true
mountpoint -q /sys/kernel/config || mount -t configfs configfs /sys/kernel/config

if [ ! -d "$CONFIGFS" ]; then
    echo "usb_gadget configfs unavailable" >&2
    exit 0
fi

# Create gadget configuration if missing (even if currently booted in OTG host mode)
if [ ! -d "$GADGET" ]; then
    mkdir -p "$GADGET"
    echo "0x18D1" > "$GADGET/idVendor"
    echo "0xD001" > "$GADGET/idProduct"

    mkdir -p "$GADGET/strings/0x409"
    echo "Motorola" > "$GADGET/strings/0x409/manufacturer"
    echo "opensuse-fogos" > "$GADGET/strings/0x409/serialnumber"
    echo "Moto G34 5G (openSUSE)" > "$GADGET/strings/0x409/product"

    FUNC="ncm.usb0"
    if ! mkdir -p "$GADGET/functions/$FUNC" 2>/dev/null; then
        FUNC="rndis.usb0"
        mkdir -p "$GADGET/functions/$FUNC"
    fi

    mkdir -p "$GADGET/configs/c.1/strings/0x409"
    echo "USB Network" > "$GADGET/configs/c.1/strings/0x409/configuration"
    ln -sf "$GADGET/functions/$FUNC" "$GADGET/configs/c.1/$FUNC"
fi

UDC=""
if [ "$ENSURE_ONLY" = "1" ]; then
    UDC="$(ls /sys/class/udc 2>/dev/null | head -n1 || true)"
else
    for _ in $(seq 1 12); do
        UDC="$(ls /sys/class/udc 2>/dev/null | head -n1 || true)"
        [ -n "$UDC" ] && break
        sleep 0.25
    done
fi

if [ -z "$UDC" ]; then
    echo "No UDC currently active (OTG host mode or deferred), gadget bind skipped" >&2
    exit 0
fi

CUR_UDC="$(cat "$GADGET/UDC" 2>/dev/null || true)"
if [ "$CUR_UDC" != "$UDC" ]; then
    [ -n "$CUR_UDC" ] && echo "" > "$GADGET/UDC" 2>/dev/null || true
    echo "$UDC" > "$GADGET/UDC"
fi

# Assign gadget IP when usb0/usb1/eth0 is ready (udev also handles post-OTG re-binds)
NET_IFACE=""
for _ in $(seq 1 20); do
    for iface in usb0 usb1 eth0; do
        if [ -d "/sys/class/net/$iface" ] && readlink -f "/sys/class/net/$iface" 2>/dev/null | grep -q "4e00000.usb"; then
            NET_IFACE="$iface"
            break
        fi
    done
    [ -n "$NET_IFACE" ] && break
    sleep 0.25
done

if [ -n "$NET_IFACE" ]; then
    ip addr replace "$HOST_IP" dev "$NET_IFACE" 2>/dev/null || true
    ip link set "$NET_IFACE" up
fi
