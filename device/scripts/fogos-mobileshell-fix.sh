#!/bin/bash
# Plasma Mobile status bar fixes for the Motorola Moto G34 5G (fogos).
#
# 1. Duplicate cellular icon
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
# 2. Mobile technology label
#
# Add a small text label next to the Internet indicator showing the current
# mobile access technology (5G, LTE, H+, 3G, E, G) whenever the active
# Internet connection is mobile data.  The label disappears when Wi-Fi (or
# any other connection type) is the primary connection, and while the modem
# is merely available but not connected.
#
# 3. Embedded QML shadowing
#
# The module's qmldir has `prefer :/org/kde/plasma/private/mobileshell/`, so
# plasmashell loads the QML embedded in libmobileshellplugin.so and ignores
# the files patched above.  Remove that line so the on-disk files are used.
set -euo pipefail

MODDIR="${FOGOS_MOBILESHELL_QMLDIR:-/usr/lib64/qt6/qml/org/kde/plasma/private/mobileshell}"
SIGNAL_QML="$MODDIR/SignalStrengthIndicator.qml"
STATUS_QML="$MODDIR/StatusBar.qml"
QMLDIR="$MODDIR/qmldir"

BAD_LINE='visible: (!isInternetIndicatorMobileData || wirelessStatus.hotspotSSID.length !== 0) && MobileShell.SignalStrengthInfo.showIndicator'
GOOD_LINE='visible: !isInternetIndicatorMobileData && MobileShell.SignalStrengthInfo.showIndicator'

TECH_MARKER='// fogos: mobile technology indicator'
TECH_IMPORT='import org.kde.plasma.networkmanagement.cellular as Cellular'
TECH_IMPORT_ANCHOR='import org.kde.plasma.private.mobileshell.state as MobileShellState'
INTERNET_ANCHOR='MobileShell.InternetIndicator {'

changed=0

# Prefer the on-disk QML over the copy embedded in the plugin.  Do this
# unconditionally: the technology label only exists in StatusBar.qml, so the
# embedded copy would shadow it even when the duplicate-icon binding has
# already been fixed upstream.
if [ -f "$QMLDIR" ] && grep -qF 'prefer :/org/kde/plasma/private/mobileshell/' "$QMLDIR"; then
    sed -i '\|^prefer :/org/kde/plasma/private/mobileshell/$|d' "$QMLDIR"
    changed=1
fi

# 1. Drop the broken hotspot clause from the signal icon visibility binding.
if [ -f "$SIGNAL_QML" ] && grep -qF "$BAD_LINE" "$SIGNAL_QML"; then
    sed -i "s#${BAD_LINE//./\\.}#${GOOD_LINE//&/\\&}#" "$SIGNAL_QML"

    if grep -qF "$BAD_LINE" "$SIGNAL_QML"; then
        echo "[ERROR] failed to patch $SIGNAL_QML" >&2
        exit 1
    fi

    changed=1
fi

# 2. Add the mobile technology label after the Internet indicator.
if [ -f "$STATUS_QML" ] && ! grep -qF "$TECH_MARKER" "$STATUS_QML"; then
    if ! grep -qF "$TECH_IMPORT_ANCHOR" "$STATUS_QML" || ! grep -qF "$INTERNET_ANCHOR" "$STATUS_QML"; then
        echo "[!] $STATUS_QML has an unexpected layout; skipping mobile technology label" >&2
    else
        if ! grep -qF "$TECH_IMPORT" "$STATUS_QML"; then
            sed -i '/^import org\.kde\.plasma\.private\.mobileshell\.state as MobileShellState$/a import org.kde.plasma.networkmanagement.cellular as Cellular' "$STATUS_QML"
        fi

        TECH_BLOCK="$(mktemp)"
        TECH_OUT="$(mktemp)"
        trap 'rm -f "$TECH_BLOCK" "$TECH_OUT"' EXIT

        cat > "$TECH_BLOCK" <<'EOF'

                    // fogos: mobile technology indicator
                    PlasmaComponents.Label {
                        id: mobileTechnologyLabel
                        visible: (internetIndicatorItem.icon || "").startsWith("network-mobile-")
                                 && internetIndicatorItem.icon !== "network-mobile-available"
                                 && text.length > 0
                        text: {
                            var modem = cellularModemList.primaryModem;
                            if (!modem || !modem.details) {
                                return "";
                            }
                            var techs = modem.details.accessTechnologies;
                            if (!techs) {
                                return "";
                            }
                            var best = "";
                            var bestRank = 0;
                            for (var i = 0; i < techs.length; ++i) {
                                var t = String(techs[i]).toUpperCase();
                                var rank = 0;
                                var label = "";
                                if (t.indexOf("5G") !== -1 || t.indexOf("NR") !== -1) {
                                    rank = 6; label = "5G";
                                } else if (t.indexOf("LTE") !== -1) {
                                    rank = 5; label = "LTE";
                                } else if (t.indexOf("HSPA") !== -1 || t.indexOf("HSDPA") !== -1 || t.indexOf("HSUPA") !== -1) {
                                    rank = 4; label = "H+";
                                } else if (t.indexOf("UMTS") !== -1 || t.indexOf("3G") !== -1) {
                                    rank = 3; label = "3G";
                                } else if (t.indexOf("EDGE") !== -1) {
                                    rank = 2; label = "E";
                                } else if (t.indexOf("GPRS") !== -1 || t.indexOf("GSM") !== -1) {
                                    rank = 1; label = "G";
                                }
                                if (rank > bestRank) {
                                    bestRank = rank;
                                    best = label;
                                }
                            }
                            return best;
                        }
                        color: Kirigami.Theme.textColor
                        font.pixelSize: Math.round(root.textPixelSize * 0.9)
                        Layout.alignment: Qt.AlignVCenter

                        Cellular.CellularModemList {
                            id: cellularModemList
                        }
                    }
EOF

        # Insert the block right after the closing brace of the
        # InternetIndicator instance, tracking brace depth so nested braces in
        # the instance are handled.
        if ! awk -v block="$TECH_BLOCK" '
            !inserted && /MobileShell\.InternetIndicator \{/ { in_anchor = 1; depth = 0 }
            in_anchor {
                line = $0
                depth += gsub(/\{/, "", line) - gsub(/\}/, "", line)
                print
                if (depth == 0) {
                    while ((getline blockline < block) > 0) {
                        print blockline
                    }
                    close(block)
                    in_anchor = 0
                    inserted = 1
                }
                next
            }
            { print }
            END { if (!inserted) exit 42 }
        ' "$STATUS_QML" > "$TECH_OUT"; then
            echo "[ERROR] failed to insert mobile technology label into $STATUS_QML" >&2
            exit 1
        fi

        cat "$TECH_OUT" > "$STATUS_QML"
        rm -f "$TECH_BLOCK" "$TECH_OUT"
        trap - EXIT

        if ! grep -qF "$TECH_MARKER" "$STATUS_QML" || ! grep -qF "$TECH_IMPORT" "$STATUS_QML"; then
            echo "[ERROR] failed to patch $STATUS_QML" >&2
            exit 1
        fi

        changed=1
    fi
fi

# 3. Allow GTK4/GNOME apps under Breeze icon theme to fall back to Adwaita symbolic icons
# (e.g. camera-disabled-symbolic, camera-switch-symbolic used by Snapshot).
BREEZE_INDEX="${FOGOS_BREEZE_INDEX:-/usr/share/icons/breeze/index.theme}"
if [ -f "$BREEZE_INDEX" ] && grep -q '^Inherits=hicolor$' "$BREEZE_INDEX"; then
    sed -i 's/^Inherits=hicolor$/Inherits=hicolor,Adwaita/' "$BREEZE_INDEX"
    changed=1
fi

# 4. Fix Breeze BusyIndicator OpacityAnimator/RotationAnimator and ProgressBar
# unconditional Animation.Infinite leaks.
# - qqc2-breeze-style6 BusyIndicator.qml uses OpacityAnimator/RotationAnimator
#   which never finish when the window is obscured (lockscreen or DPMS off).
# - qqc2-breeze-style6 ProgressBar.qml sets `running: true` unconditionally
#   on its indeterminate NumberAnimation (`duration: 3 * veryLongDuration`,
#   `loops: Animation.Infinite`), so every NotificationCard / ProgressBar keeps
#   the entire plasmashell / kscreenlocker_greet main loop ticking at 125 Hz.
BREEZE_QMLDIR="${FOGOS_BREEZE_QMLDIR:-/usr/lib64/qt6/qml/org/kde/breeze/qmldir}"
BREEZE_BUSY="${FOGOS_BREEZE_BUSY:-/usr/lib64/qt6/qml/org/kde/breeze/BusyIndicator.qml}"
BREEZE_PROGRESS="${FOGOS_BREEZE_PROGRESS:-/usr/lib64/qt6/qml/org/kde/breeze/ProgressBar.qml}"
if [ -f "$BREEZE_QMLDIR" ] && grep -q '^prefer :/qt/qml/org/kde/breeze/$' "$BREEZE_QMLDIR"; then
    sed -i '\|^prefer :/qt/qml/org/kde/breeze/$|d' "$BREEZE_QMLDIR"
    changed=1
fi
if [ -f "$BREEZE_BUSY" ]; then
    if grep -q 'OpacityAnimator {' "$BREEZE_BUSY"; then
        sed -i 's/OpacityAnimator {/NumberAnimation {/' "$BREEZE_BUSY"
        changed=1
    fi
    if grep -q 'RotationAnimator on rotation {' "$BREEZE_BUSY"; then
        sed -i 's/RotationAnimator on rotation {/RotationAnimation on rotation {/' "$BREEZE_BUSY"
        changed=1
    fi
fi
if [ -f "$BREEZE_PROGRESS" ] && grep -q '                running: true$' "$BREEZE_PROGRESS"; then
    sed -i 's/                running: true$/                running: indeterminateFill.visible \&\& Window.visibility !== Window.Hidden/' "$BREEZE_PROGRESS"
    changed=1
fi

PC3_QMLDIR="${FOGOS_PC3_QMLDIR:-/usr/lib64/qt6/qml/org/kde/plasma/components/qmldir}"
PC3_BUSY="${FOGOS_PC3_BUSY:-/usr/lib64/qt6/qml/org/kde/plasma/components/BusyIndicator.qml}"
if [ -f "$PC3_QMLDIR" ] && grep -q '^prefer :/qt/qml/org/kde/plasma/components/$' "$PC3_QMLDIR"; then
    sed -i '\|^prefer :/qt/qml/org/kde/plasma/components/$|d' "$PC3_QMLDIR"
    changed=1
fi
if [ -f "$PC3_BUSY" ] && grep -q 'RotationAnimator on rotation {' "$PC3_BUSY"; then
    sed -i 's/RotationAnimator on rotation {/RotationAnimation on rotation {/' "$PC3_BUSY"
    changed=1
fi

# Use PlasmaComponents3.BusyIndicator in InternetIndicator.qml as well so
# it matches ThumbnailStrip/NotificationJobItem/StartupFeedbackWindows.
INTERNET_QML="$MODDIR/InternetIndicator.qml"
if [ -f "$INTERNET_QML" ] && grep -qF 'QQC2.BusyIndicator {' "$INTERNET_QML"; then
    sed -i 's/QQC2\.BusyIndicator {/PlasmaComponents3.BusyIndicator {/' "$INTERNET_QML"
    if ! grep -q 'org\.kde\.plasma\.components.*as PlasmaComponents3' "$INTERNET_QML"; then
        sed -i 's/^import QtQuick\.Controls as QQC2$/import org.kde.plasma.components 3.0 as PlasmaComponents3/' "$INTERNET_QML"
    fi
    changed=1
fi

# 5. Prevent negative/zero width during ActionDrawer layout (Qt 6.12) from
# producing a negative rowCount/pageSize in QuickSettings.qml, which causes
# PaginateModel to insert hundreds of undefined delegates in minimizedView
# and push the real quick settings tiles off-screen (upstream commit 7d58ddd8).
QUICKSETTINGS_QML="$MODDIR/actiondrawer/private/QuickSettings.qml"
if [ -f "$QUICKSETTINGS_QML" ]; then
    if grep -qF 'return Math.min(maxRows, Math.min(totalRows, targetRows));' "$QUICKSETTINGS_QML"; then
        sed -i 's/return Math\.min(maxRows, Math\.min(totalRows, targetRows));/return columnWidth > 0 ? Math.max(0, Math.min(maxRows, Math.min(totalRows, targetRows))) : 0;/' "$QUICKSETTINGS_QML"
        changed=1
    fi
    if grep -qF 'pageSize: Math.min(root.pageSize, root.minimizedColumns)' "$QUICKSETTINGS_QML"; then
        sed -i 's/pageSize: Math\.min(root\.pageSize, root\.minimizedColumns)/pageSize: Math.max(0, Math.min(root.pageSize, root.minimizedColumns))/' "$QUICKSETTINGS_QML"
        changed=1
    fi
    if grep -qF 'model: Math.ceil(quickSettingsCount / pageSize)' "$QUICKSETTINGS_QML"; then
        sed -i 's/model: Math\.ceil(quickSettingsCount \/ pageSize)/model: pageSize > 0 ? Math.ceil(quickSettingsCount \/ pageSize) : 0/' "$QUICKSETTINGS_QML"
        changed=1
    fi
fi

# 6. Fix Qt 6.10+ QML syntax error ("Type annotations on default parameters are not supported")
# in KWin's mobiletaskswitcher effect so the gesture/task switcher loads properly.
MOBILE_SWITCHER_DIR="${FOGOS_MOBILE_SWITCHER_QMLDIR:-/usr/share/kwin/effects/mobiletaskswitcher/contents/ui}"
if [ -f "$MOBILE_SWITCHER_DIR/TaskList.qml" ] && grep -qF 'function setTaskOffsetValue(value: int, immediately = false,' "$MOBILE_SWITCHER_DIR/TaskList.qml"; then
    sed -i 's/function setTaskOffsetValue(value: int, immediately = false,/function setTaskOffsetValue(value, immediately = false,/' "$MOBILE_SWITCHER_DIR/TaskList.qml"
    changed=1
fi
if [ -f "$MOBILE_SWITCHER_DIR/TaskSwitcherHelpers.qml" ]; then
    if grep -qF 'function openApp(index: int, duration = ' "$MOBILE_SWITCHER_DIR/TaskSwitcherHelpers.qml"; then
        sed -i 's/function openApp(index: int, duration = /function openApp(index, duration = /' "$MOBILE_SWITCHER_DIR/TaskSwitcherHelpers.qml"
        changed=1
    fi
    if grep -qF 'function animateGoToTaskIndex(index: int, duration = ' "$MOBILE_SWITCHER_DIR/TaskSwitcherHelpers.qml"; then
        sed -i 's/function animateGoToTaskIndex(index: int, duration = /function animateGoToTaskIndex(index, duration = /' "$MOBILE_SWITCHER_DIR/TaskSwitcherHelpers.qml"
        changed=1
    fi
fi

if [ "$changed" -eq 1 ]; then
    echo "[+] Plasma Mobile status bar fixes applied"
else
    echo "[*] Plasma Mobile status bar already fixed"
fi
