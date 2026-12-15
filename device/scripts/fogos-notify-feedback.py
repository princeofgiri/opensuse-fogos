#!/usr/bin/env python3
"""Trigger feedbackd haptic vibration on incoming Plasma Mobile notifications."""

import logging
import sys
import time

import dbus
import dbus.lowlevel
import dbus.mainloop.glib
from gi.repository import GLib

_MIN_INTERVAL_SEC = 0.6
_VIBRA_PATTERN = dbus.Array(
    [
        dbus.Struct((dbus.Double(0.85), dbus.UInt32(140)), signature="du"),
        dbus.Struct((dbus.Double(0.0), dbus.UInt32(80)), signature="du"),
        dbus.Struct((dbus.Double(0.85), dbus.UInt32(140)), signature="du"),
    ],
    signature="(du)",
)


class NotifyFeedbackMonitor:
    def __init__(self, ctrl_bus: dbus.Bus) -> None:
        self._ctrl_bus = ctrl_bus
        self._last_vibrate = 0.0

    def _trigger_vibration(self) -> None:
        try:
            obj = self._ctrl_bus.get_object("org.sigxcpu.Feedback", "/org/sigxcpu/Feedback")
            props = dbus.Interface(obj, "org.freedesktop.DBus.Properties")
            profile = str(props.Get("org.sigxcpu.Feedback", "Profile"))
            if profile == "silent":
                return
            haptic = dbus.Interface(obj, "org.sigxcpu.Feedback.Haptic")
            haptic.Vibrate("fogos-notify", _VIBRA_PATTERN)
        except dbus.DBusException as exc:
            logging.warning("feedbackd Vibrate failed: %s", exc)

    def handle_message(self, _conn: dbus.connection.Connection, msg: dbus.lowlevel.Message) -> int:
        if (
            msg.get_type() != dbus.lowlevel.MESSAGE_TYPE_METHOD_CALL
            or msg.get_interface() != "org.freedesktop.Notifications"
            or msg.get_member() != "Notify"
        ):
            return dbus.lowlevel.HANDLER_RESULT_NOT_YET_HANDLED

        args = msg.get_args_list()
        if len(args) < 7:
            return dbus.lowlevel.HANDLER_RESULT_HANDLED

        app_name = str(args[0] or "")
        hints = args[6] if isinstance(args[6], dict) else {}
        urgency = int(hints.get("urgency", 1))
        suppress_sound = bool(hints.get("suppress-sound", False))
        category = str(hints.get("category", ""))
        desktop_entry = str(hints.get("desktop-entry", ""))

        if desktop_entry == "org.kde.plasma.volume" or app_name == "KDE Power Management System":
            return dbus.lowlevel.HANDLER_RESULT_HANDLED
        if urgency == 0 and category != "msg":
            logging.info(
                "Skipping low-urgency notification (app=%s desktop=%s suppress_sound=%s)",
                app_name,
                desktop_entry,
                suppress_sound,
            )
            return dbus.lowlevel.HANDLER_RESULT_HANDLED

        now = time.monotonic()
        if now - self._last_vibrate < _MIN_INTERVAL_SEC:
            return dbus.lowlevel.HANDLER_RESULT_HANDLED
        self._last_vibrate = now

        logging.info(
            "Triggering notification vibration (app=%s desktop=%s urgency=%d suppress_sound=%s)",
            app_name,
            desktop_entry,
            urgency,
            suppress_sound,
        )
        # Run on idle so DBus message filter stays non-blocking.
        GLib.idle_add(self._on_idle_vibrate)
        return dbus.lowlevel.HANDLER_RESULT_HANDLED

    def _on_idle_vibrate(self) -> bool:
        self._trigger_vibration()
        return False


def main() -> int:
    logging.basicConfig(level=logging.INFO, format="%(levelname)s: %(message)s")
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)

    ctrl_bus = dbus.SessionBus(private=True)
    mon_bus = dbus.SessionBus(private=True)

    monitor_iface = dbus.Interface(
        mon_bus.get_object("org.freedesktop.DBus", "/org/freedesktop/DBus"),
        "org.freedesktop.DBus.Monitoring",
    )
    monitor_iface.BecomeMonitor(
        ["type='method_call',interface='org.freedesktop.Notifications',member='Notify'"],
        dbus.UInt32(0),
    )

    handler = NotifyFeedbackMonitor(ctrl_bus)
    mon_bus.add_message_filter(handler.handle_message)

    loop = GLib.MainLoop()
    loop.run()
    return 0


if __name__ == "__main__":
    sys.exit(main())
