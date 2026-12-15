#!/usr/bin/env python3
"""Minimal Polkit-checked KAuth D-Bus helper for Plasma Mobile flashlight."""

import os
import struct
import sys

import dbus
import dbus.mainloop.glib
import dbus.service
from gi.repository import GLib

BUS_NAME = "org.kde.plasma.mobileshell.flashlighthelper"
ACTION_SET_BRIGHTNESS = f"{BUS_NAME}.setbrightness"

# KAuth::ActionReply::Type enum values in libKF6AuthCore.
REPLY_KAUTH_ERROR = 0
REPLY_HELPER_ERROR = 1
REPLY_SUCCESS = 2

# DBusHelperProxy::SignalType enum values in kauth_helper_plugin.
SIGNAL_ACTION_STARTED = 0
SIGNAL_ACTION_STOPPED = 1


def _read_qstring(buf: bytes, pos: int) -> tuple[str | None, int]:
    (byte_len,) = struct.unpack_from(">I", buf, pos)
    pos += 4
    if byte_len == 0xFFFFFFFF:
        return None, pos
    end = pos + byte_len
    return buf[pos:end].decode("utf-16-be"), end


def _parse_qvariant_map(buf: bytes) -> dict[str, object]:
    if not buf:
        return {}
    (count,) = struct.unpack_from(">I", buf, 0)
    pos = 4
    out: dict[str, object] = {}
    for _ in range(count):
        key, pos = _read_qstring(buf, pos)
        type_id, is_null = struct.unpack_from(">IB", buf, pos)
        pos += 5
        if is_null:
            val = None
        elif type_id == 10:  # QString
            val, pos = _read_qstring(buf, pos)
        elif type_id == 2:  # Int
            (val,) = struct.unpack_from(">i", buf, pos)
            pos += 4
        elif type_id == 3:  # UInt
            (val,) = struct.unpack_from(">I", buf, pos)
            pos += 4
        elif type_id == 4:  # LongLong
            (val,) = struct.unpack_from(">q", buf, pos)
            pos += 8
        elif type_id == 5:  # ULongLong
            (val,) = struct.unpack_from(">Q", buf, pos)
            pos += 8
        elif type_id == 6:  # Double
            (val,) = struct.unpack_from(">d", buf, pos)
            pos += 8
        elif type_id == 1:  # Bool
            val = buf[pos] != 0
            pos += 1
        else:
            raise ValueError(f"Unsupported QVariant type id: {type_id}")
        if key is not None:
            out[key] = val
    return out


def _serialize_reply(reply_type: int = REPLY_SUCCESS, error_code: int = 0) -> dbus.ByteArray:
    # ActionReply::serialized(): empty QVariantMap, int32 errorCode, int32 type, null QString.
    raw = struct.pack(">IiiI", 0, error_code, reply_type, 0xFFFFFFFF)
    return dbus.ByteArray(raw)


class FlashlightHelper(dbus.service.Object):
    def __init__(self, bus: dbus.SystemBus, loop: GLib.MainLoop) -> None:
        bus_name = dbus.service.BusName(BUS_NAME, bus=bus)
        super().__init__(bus_name, "/")
        self._bus = bus
        self._loop = loop
        self._idle_source: int | None = None
        self._arm_idle_exit()

    def _arm_idle_exit(self) -> None:
        if self._idle_source is not None:
            GLib.source_remove(self._idle_source)
        self._idle_source = GLib.timeout_add_seconds(60, self._on_idle)

    def _on_idle(self) -> bool:
        self._loop.quit()
        return False

    def _check_polkit(self, sender: str, action: str) -> bool:
        authority = self._bus.get_object(
            "org.freedesktop.PolicyKit1", "/org/freedesktop/PolicyKit1/Authority"
        )
        iface = dbus.Interface(authority, "org.freedesktop.PolicyKit1.Authority")
        subject = ("system-bus-name", {"name": dbus.String(sender)})
        res = iface.CheckAuthorization(subject, action, {}, dbus.UInt32(1), "")
        return bool(res[0])

    @dbus.service.signal("org.kde.kf6auth", signature="isay")
    def remoteSignal(self, signal_type, action, blob):
        pass

    def _finish_action(
        self, action: str, reply_type: int, error_code: int = 0
    ) -> dbus.ByteArray:
        reply = _serialize_reply(reply_type, error_code)
        # DBusHelperProxy client ignores performAction's normal return and waits on remoteSignal.
        self.remoteSignal(dbus.Int32(SIGNAL_ACTION_STOPPED), dbus.String(action), reply)
        return reply

    @dbus.service.method(
        "org.kde.kf6auth",
        in_signature="saya{sv}aya{sh}",
        out_signature="ay",
        sender_keyword="sender",
    )
    def performAction(self, action, caller_id, details, arguments, fd_arguments, sender=None):
        self._arm_idle_exit()
        action = str(action)
        if action != ACTION_SET_BRIGHTNESS:
            return self._finish_action(action, REPLY_KAUTH_ERROR, 2)
        if not sender or not self._check_polkit(sender, action):
            return self._finish_action(action, REPLY_KAUTH_ERROR, 4)

        self.remoteSignal(
            dbus.Int32(SIGNAL_ACTION_STARTED), dbus.String(action), dbus.ByteArray(b"")
        )

        try:
            args = _parse_qvariant_map(bytes(arguments))
            sys_path = str(args["sysPath"])
            brightness = int(args["brightness"])
        except Exception:
            return self._finish_action(action, REPLY_HELPER_ERROR, -3)

        # Restrict writes strictly to a real *:flash or *:torch sysfs LED node.
        if not (sys_path.startswith("/sys/class/leds/") or sys_path.startswith("/sys/devices/")):
            return self._finish_action(action, REPLY_HELPER_ERROR, -4)
        real_dir = os.path.realpath(sys_path)
        name = os.path.basename(real_dir)
        if not real_dir.startswith("/sys/devices/") or not (
            name.endswith(":flash") or name.endswith(":torch")
        ):
            return self._finish_action(action, REPLY_HELPER_ERROR, -4)

        try:
            with open(os.path.join(real_dir, "max_brightness"), "r", encoding="utf-8") as f:
                max_b = int(f.read().strip())
            clamped = max(0, min(brightness, max_b))
            with open(os.path.join(real_dir, "brightness"), "w", encoding="utf-8") as f:
                f.write(f"{clamped}\n")
        except OSError:
            return self._finish_action(action, REPLY_HELPER_ERROR, -5)

        return self._finish_action(action, REPLY_SUCCESS, 0)

    @dbus.service.method("org.kde.kf6auth", in_signature="s", out_signature="")
    def stopAction(self, action):
        self._arm_idle_exit()


def main() -> int:
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    loop = GLib.MainLoop()
    bus = dbus.SystemBus()
    FlashlightHelper(bus, loop)
    loop.run()
    return 0


if __name__ == "__main__":
    sys.exit(main())
