// SPDX-License-Identifier: LGPL-2.0-or-later

import QtQuick
import org.kde.plasma.private.mobileshell.quicksettingsplugin as QS
import org.kde.plasma.private.batterymonitor

QS.QuickSetting {
    text: i18n("Power Profile")
    status: profileLabel(powerProfiles.activeProfile)
    icon: profileIcon(powerProfiles.activeProfile)
    settingsCommand: "plasma-open-settings kcm_mobile_power"
    available: powerProfiles.isPowerProfileDaemonInstalled
    enabled: powerProfiles.activeProfile === "performance" || powerProfiles.activeProfile === "power-saver"

    PowerProfilesControl {
        id: powerProfiles
        isSilent: false
    }

    function profileLabel(profile) {
        if (profile === "power-saver") {
            return i18n("Power Saver");
        }
        if (profile === "performance") {
            return i18n("Performance");
        }
        return i18n("Balanced");
    }

    function profileIcon(profile) {
        if (profile === "power-saver") {
            return "battery-profile-powersave-symbolic";
        }
        if (profile === "performance") {
            return "battery-profile-performance-symbolic";
        }
        return "battery-profile-balanced-symbolic";
    }

    function toggle() {
        const order = ["balanced", "power-saver", "performance"];
        const list = powerProfiles.profiles.length > 0 ? powerProfiles.profiles : order;
        const currentIdx = order.indexOf(powerProfiles.activeProfile);
        for (let step = 1; step <= order.length; step++) {
            const next = order[(currentIdx + step) % order.length];
            if (list.indexOf(next) !== -1) {
                powerProfiles.setProfile(next);
                return;
            }
        }
    }
}
