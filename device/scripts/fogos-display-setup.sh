#!/bin/sh
# Unbind fbcon so KWin Wayland takes exclusive DRM master on /dev/dri/card1
echo 0 > /sys/class/vtconsole/vtcon1/bind 2>/dev/null || true
