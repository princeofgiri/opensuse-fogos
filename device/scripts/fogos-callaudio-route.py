#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Bridge callaudiod speaker/mute state to PipeWire profiles and WCD938x mic."""

import logging
import subprocess
import sys
from pathlib import Path

from gi.repository import Gio, GLib

CARD_NAME = "alsa_card.platform-sound"
ALSA_CARD_ID = "MotorolaMotoG34"
PROFILE_EARPIECE = "Voice Call (Earpiece, Mic)"
PROFILE_SPEAKER = "Voice Call (Mic, Speaker)"

BUS_NAME = "org.mobian_project.CallAudio"
OBJ_PATH = "/org/mobian_project/CallAudio"
IFACE_CALLAUDIO = "org.mobian_project.CallAudio"
IFACE_PROPS = "org.freedesktop.DBus.Properties"

logging.basicConfig(
    level=logging.INFO,
    format="fogos-callaudio-route: %(levelname)s: %(message)s",
)
log = logging.getLogger("fogos-callaudio-route")


def find_alsa_card_index() -> str:
    """Resolve ALSA card number by card ID so index shifts do not break amixer."""
    cards_path = Path("/proc/asound/cards")
    try:
        for line in cards_path.read_text(encoding="utf-8").splitlines():
            if f"[{ALSA_CARD_ID}" in line:
                parts = line.strip().split()
                if parts and parts[0].isdigit():
                    return parts[0]
    except OSError as exc:
        log.warning("Failed reading %s: %s", cards_path, exc)
    return "0"


def get_card_profile_state() -> tuple[str | None, str | None]:
    """Return (active_profile, best_available_hifi_profile) for CARD_NAME."""
    try:
        res = subprocess.run(
            ["pactl", "list", "cards"],
            capture_output=True,
            text=True,
            timeout=3,
            check=True,
        )
    except (subprocess.SubprocessError, OSError) as exc:
        log.warning("pactl list cards failed: %s", exc)
        return None, None

    in_target_card = False
    in_profiles = False
    active_profile = None
    best_hifi = None
    best_hifi_prio = -1

    for line in res.stdout.splitlines():
        stripped = line.strip()
        if stripped.startswith("Name:"):
            in_target_card = stripped == f"Name: {CARD_NAME}"
            in_profiles = False
        elif not in_target_card:
            continue
        elif stripped == "Profiles:":
            in_profiles = True
        elif stripped.startswith("Active Profile:"):
            in_profiles = False
            active_profile = stripped.split(":", 1)[1].strip()
        elif stripped.startswith("Ports:"):
            in_profiles = False
        elif in_profiles and stripped.startswith("HiFi"):
            # Example: "HiFi (Mic, Speaker): ... (sinks: 1, sources: 1, priority: 8200, available: yes)"
            if "available: yes" not in stripped:
                continue
            name = stripped.split(":", 1)[0].strip()
            prio = 0
            if "priority:" in stripped:
                tail = stripped.split("priority:", 1)[1].split(",", 1)[0].strip()
                if tail.isdigit():
                    prio = int(tail)
            if prio > best_hifi_prio:
                best_hifi_prio = prio
                best_hifi = name

    return active_profile, best_hifi


def set_card_profile(profile: str) -> bool:
    """Switch CARD_NAME to the requested PipeWire profile."""
    try:
        subprocess.run(
            ["pactl", "set-card-profile", CARD_NAME, profile],
            capture_output=True,
            text=True,
            timeout=5,
            check=True,
        )
        log.info("Switched card profile to '%s'", profile)
        return True
    except (subprocess.SubprocessError, OSError) as exc:
        log.warning("Failed setting card profile '%s': %s", profile, exc)
        return False


def set_adc1_unmuted(unmuted: bool) -> None:
    """Toggle hardware ADC1 Switch (0=muted, 1=unmuted) for q6voice TX uplink."""
    card_idx = find_alsa_card_index()
    val = "1" if unmuted else "0"
    try:
        subprocess.run(
            ["amixer", "-q", "-c", card_idx, "cset", "name=ADC1 Switch", val],
            capture_output=True,
            text=True,
            timeout=3,
            check=True,
        )
        log.info("Set ADC1 Switch=%s on card %s", val, card_idx)
    except (subprocess.SubprocessError, OSError) as exc:
        log.warning("Failed setting ADC1 Switch=%s: %s", val, exc)


class CallAudioRouter:
    """Watches org.mobian_project.CallAudio properties and syncs routing."""

    def __init__(self, conn: Gio.DBusConnection) -> None:
        self.conn = conn
        self.audio_mode = 0
        self.speaker_state = 0
        self.mic_state = 1
        self._sync_id = 0
        self._retry_id = 0

        self.conn.signal_subscribe(
            BUS_NAME,
            IFACE_PROPS,
            "PropertiesChanged",
            OBJ_PATH,
            IFACE_CALLAUDIO,
            Gio.DBusSignalFlags.NONE,
            self._on_properties_changed,
        )
        self.conn.signal_subscribe(
            "org.freedesktop.DBus",
            "org.freedesktop.DBus",
            "NameOwnerChanged",
            "/org/freedesktop/DBus",
            BUS_NAME,
            Gio.DBusSignalFlags.NONE,
            self._on_name_owner_changed,
        )
        self._fetch_initial_state()

    def _on_name_owner_changed(
        self, _conn, _sender, _path, _iface, _signal, params
    ) -> None:
        _name, _old_owner, new_owner = params.unpack()
        if new_owner:
            log.info("callaudiod appeared on bus (%s)", new_owner)
            self._fetch_initial_state()

    def _fetch_initial_state(self) -> None:
        try:
            res = self.conn.call_sync(
                BUS_NAME,
                OBJ_PATH,
                IFACE_PROPS,
                "GetAll",
                GLib.Variant("(s)", (IFACE_CALLAUDIO,)),
                GLib.VariantType("(a{sv})"),
                Gio.DBusCallFlags.NO_AUTO_START,
                2000,
                None,
            )
        except GLib.Error:
            return
        props = res.unpack()[0]
        self._apply_props(props)

    def _on_properties_changed(
        self, _conn, _sender, _path, _iface, _signal, params
    ) -> None:
        _iface_name, changed, _invalidated = params.unpack()
        self._apply_props(changed)

    def _apply_props(self, props: dict) -> None:
        prev_mode = self.audio_mode
        if "AudioMode" in props:
            self.audio_mode = int(props["AudioMode"])
        if "SpeakerState" in props:
            self.speaker_state = int(props["SpeakerState"])
        if "MicState" in props:
            self.mic_state = int(props["MicState"])

        if self.audio_mode != 1:
            self._cancel_timers()
            if prev_mode == 1:
                if "MicState" in props and self.mic_state == 1:
                    set_adc1_unmuted(True)
                # Ensure card does not remain on Voice Call if a profile switch
                # raced with callaudiod SelectMode(0).
                self._sync_id = GLib.timeout_add(250, self._ensure_hifi_profile)
            return

        if "AudioMode" in props or "SpeakerState" in props:
            # Coalesce rapid end-of-call signals (callaudiod resets SpeakerState=0
            # ~160ms before AudioMode=0) so we do not race SelectMode(0) -> HiFi.
            self._schedule_sync(250)

        if "MicState" in props:
            set_adc1_unmuted(self.mic_state != 0)

    def _cancel_timers(self) -> None:
        if self._sync_id:
            GLib.source_remove(self._sync_id)
            self._sync_id = 0
        if self._retry_id:
            GLib.source_remove(self._retry_id)
            self._retry_id = 0

    def _schedule_sync(self, delay_ms: int) -> None:
        self._cancel_timers()
        self._sync_id = GLib.timeout_add(
            delay_ms, self._sync_voice_profile, True
        )

    def _ensure_hifi_profile(self) -> bool:
        self._sync_id = 0
        if self.audio_mode != 0:
            return False
        current, best_hifi = get_card_profile_state()
        if current and current.startswith("Voice Call") and best_hifi:
            set_card_profile(best_hifi)
        return False

    def _sync_voice_profile(self, allow_retry: bool) -> bool:
        self._sync_id = 0
        self._retry_id = 0
        if self.audio_mode != 1:
            return False

        target = PROFILE_SPEAKER if self.speaker_state else PROFILE_EARPIECE
        current, _ = get_card_profile_state()

        if current is None:
            return False

        if not current.startswith("Voice Call"):
            # callaudiod/WirePlumber may still be transitioning from HiFi.
            if allow_retry and self.speaker_state:
                self._retry_id = GLib.timeout_add(
                    350, self._sync_voice_profile, False
                )
            return False

        if current != target and set_card_profile(target):
            # Re-apply hardware mute if MicState is muted, since switching
            # Voice Call profiles re-runs UCM Mic EnableSequence.
            if self.mic_state == 0:
                set_adc1_unmuted(False)
        return False


def main() -> int:
    conn = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    CallAudioRouter(conn)
    loop = GLib.MainLoop()
    try:
        loop.run()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
