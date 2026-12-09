#!/bin/bash
set -euo pipefail

# Install full Plasma 6 Mobile stack + openSUSE branding + fogos device tweaks
# Run directly on the device as root (or via sudo) once internet access is available.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
FOGOS_USER="${FOGOS_USER:-symbiot}"

if [ "$EUID" -ne 0 ]; then
    echo "[ERROR] Run as root: sudo $0" >&2
    exit 1
fi

zypper --non-interactive --gpg-auto-import-keys refresh
zypper --non-interactive install --no-recommends -- \
    -patterns-wsl-tmpfiles \
    plasma6-mobile plasma6-session plasma6-nm plasma6-pa \
    plasma6-keyboard plasma6-keyboard-kcm plasma-settings \
    sddm-qt6 Mesa-dri libvulkan_freedreno NetworkManager \
    pipewire wireplumber pipewire-pulseaudio google-noto-sans-fonts \
    breeze6-wallpapers wallpaper-branding-openSUSE plasma6-branding-openSUSE \
    plasma6-theme-openSUSE plasma6-sddm-theme-openSUSE oxygen6-sounds feedbackd \
    kalk kclock kweather calindori krecorder plasma-camera plasma-phonebook \
    elisa haruna alligator angelfish discover6 koko konsole dolphin qrca

install -Dm644 "$PROJECT_DIR/device/display/90-fogos-kwin.conf" /etc/environment.d/90-fogos-kwin.conf
install -Dm755 "$PROJECT_DIR/device/display/00-kwin.sh" /etc/profile.d/00-kwin.sh
install -Dm644 "$PROJECT_DIR/device/display/local-overrides.quirks" /etc/libinput/local-overrides.quirks
install -Dm644 "$PROJECT_DIR/device/display/99-fogos-power.conf" /etc/systemd/logind.conf.d/99-fogos-power.conf
install -Dm644 "$PROJECT_DIR/device/display/powerdevilrc" /etc/xdg/powerdevilrc
install -Dm644 "$PROJECT_DIR/device/display/powerdevilrc" /etc/xdg/powermanagementprofilesrc
install -Dm644 "$PROJECT_DIR/device/display/99-fogos-sddm.conf" /etc/sddm.conf.d/99-fogos.conf
install -Dm755 "$PROJECT_DIR/device/scripts/fogos-display-setup.sh" /usr/libexec/fogos/fogos-display-setup.sh
install -Dm644 "$PROJECT_DIR/device/systemd/fogos-display-setup.service" /etc/systemd/system/fogos-display-setup.service

if [ -f /etc/sysconfig/displaymanager ]; then
    sed -i "s/^DISPLAYMANAGER_AUTOLOGIN=.*/DISPLAYMANAGER_AUTOLOGIN=\"$FOGOS_USER\"/" /etc/sysconfig/displaymanager
fi

# Hide desktop System Settings from mobile app drawer so only Mobile Settings (plasma-settings) shows
USER_HOME="$(getent passwd "$FOGOS_USER" | cut -d: -f6 || echo "/home/$FOGOS_USER")"
if [ -d "$USER_HOME" ] && [ -f /usr/share/applications/systemsettings.desktop ]; then
    install -d -m 0755 -o "$FOGOS_USER" -g "$FOGOS_USER" "$USER_HOME/.local/share/applications"
    awk 'BEGIN{done=0} {print} !done && /^\[Desktop Entry\]$/ {print "NoDisplay=true"; done=1}' \
        /usr/share/applications/systemsettings.desktop > "$USER_HOME/.local/share/applications/systemsettings.desktop"
    chown "$FOGOS_USER:$FOGOS_USER" "$USER_HOME/.local/share/applications/systemsettings.desktop"
fi

systemctl daemon-reload
systemctl enable fogos-display-setup.service NetworkManager.service
systemctl enable --force sddm.service

echo "[+] Plasma 6 Mobile setup complete. Reboot to launch graphical session."
