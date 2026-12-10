#!/bin/bash
# Fix the duplicate cellular icon in the Plasma Mobile status bar.
#
# plasma6-mobile 6.8.3 ships SignalStrengthIndicator.qml with an undefined
# `wirelessStatus` reference in the signal icon visibility binding:
#
#   visible: (!isInternetIndicatorMobileData || wirelessStatus.hotspotSSID.length !== 0) && ...
#
# The binding throws a ReferenceError and stays enabled, so the cellular
# signal icon is never hidden even though plasma-nm's InternetIndicator
# already renders the same network-mobile icon.  The result is two identical
# signal icons in the status bar.
#
# The hotspot clause is redundant: InternetIndicator.icon already switches to
# network-wireless-hotspot when a hotspot is active, which makes
# isInternetIndicatorMobileData false.  Drop the broken clause.
#
# The module's qmldir has `prefer :/org/kde/plasma/private/mobileshell/`, so
# plasmashell loads the QML embedded in libmobileshellplugin.so.  Remove that
# line so the patched on-disk file is used instead.
set -euo pipefail

MODDIR="${FOGOS_MOBILESHELL_QMLDIR:-/usr/lib64/qt6/qml/org/kde/plasma/private/mobileshell}"
QML="$MODDIR/SignalStrengthIndicator.qml"
QMLDIR="$MODDIR/qmldir"

BAD_LINE='visible: (!isInternetIndicatorMobileData || wirelessStatus.hotspotSSID.length !== 0) && MobileShell.SignalStrengthInfo.showIndicator'
GOOD_LINE='visible: !isInternetIndicatorMobileData && MobileShell.SignalStrengthInfo.showIndicator'

[ -f "$QML" ] || exit 0

# Nothing to do if this package version does not have the broken binding
# (for example, after an upstream fix).
if ! grep -qF "$BAD_LINE" "$QML"; then
    exit 0
fi

# Prefer the on-disk QML over the copy embedded in the plugin.
if [ -f "$QMLDIR" ]; then
    sed -i '\|^prefer :/org/kde/plasma/private/mobileshell/$|d' "$QMLDIR"
fi

sed -i "s#${BAD_LINE//./\\.}#${GOOD_LINE//&/\\&}#" "$QML"

if grep -qF "$BAD_LINE" "$QML"; then
    echo "[ERROR] failed to patch $QML" >&2
    exit 1
fi

echo "[+] Plasma Mobile status bar duplicate-icon fix applied"
