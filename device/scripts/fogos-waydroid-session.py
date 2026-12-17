#!/usr/bin/env python3
"""Launch Waydroid session with notification deduplication and Plasma re-popup handling."""

import logging
import os
import re
import sys
import threading
import time

WAYDROID_LIB_DIR = "/usr/lib/waydroid"
if WAYDROID_LIB_DIR not in sys.path:
    sys.path.insert(0, WAYDROID_LIB_DIR)

import tools  # noqa: E402
from tools.interfaces import INotifications  # noqa: E402
from tools.services import notification_manager  # noqa: E402

_DEDUP_WINDOW_SEC = 2.0
_REPOPUP_AGE_SEC = 1.5

_SUPPRESSED_PACKAGES = {
    "com.google.android.setupwizard",
}

_SUMMARY_BODY_RE = re.compile(
    r"^(?:"
    r"\d+\s+(?:new\s+|unread\s+)?messages?(?:\s+(?:from|in)\s+\d+\s+chats?)?|"
    r"\d+\s+pesan(?:\s+(?:baru|belum\s+dibaca))?(?:\s+(?:dari|di)\s+\d+\s+(?:obrolan|chat))?"
    r")$",
    re.IGNORECASE,
)


def _install_notification_filter() -> None:
    orig_add_service = INotifications.add_service
    lock = threading.Lock()
    # Maps (package_name, summary, body) -> (monotonic_ts, android_id, has_extra_actions)
    recent: dict[tuple[str, str, str], tuple[float, int, bool]] = {}
    android_to_plasma: dict[int, int] = {}
    plasma_to_android: dict[int, int] = {}
    posted_at: dict[int, float] = {}

    def filtered_add_service(args, registerListener, notify, closeNotification):
        def wrapped_register_listener(listener):
            orig_cb = listener.onActionInvoked

            def mapped_on_action_invoked(notification_id, action_id, xdg_activation_token):
                with lock:
                    android_id = plasma_to_android.get(int(notification_id), int(notification_id))
                return orig_cb(android_id, action_id, xdg_activation_token)

            listener.onActionInvoked = mapped_on_action_invoked
            return registerListener(listener)

        def filtered_notify(
            replaces_id,
            app_name,
            package_name,
            summary,
            body,
            actions,
            image_data,
            category,
            suppress_sound,
            expire_timeout,
            resident,
            transient,
            urgency,
        ):
            pkg = str(package_name or "")
            sum_text = str(summary or "").strip()
            body_text = str(body or "").strip()
            if pkg in _SUPPRESSED_PACKAGES:
                logging.info("Suppressed Android notification from %s", pkg)
                return INotifications.ID_NONE
            # WayDroidService always adds 1 click ("default") action; extra actions (>1) indicate real child message cards.
            num_actions = len(actions) if actions else 0
            has_extra_actions = num_actions > 1
            req_replaces = int(replaces_id or 0)
            now = time.monotonic()

            if not has_extra_actions and _SUMMARY_BODY_RE.match(body_text):
                logging.info(
                    "Suppressed Android group-summary count (%s: %s — %s, actions=%d)",
                    pkg,
                    sum_text,
                    body_text,
                    num_actions,
                )
                return INotifications.ID_NONE

            key = (pkg, sum_text, body_text)
            with lock:
                for k in [k for k, v in recent.items() if now - v[0] > 10.0]:
                    del recent[k]
                prev = recent.get(key)
                if prev is not None and (now - prev[0]) <= _DEDUP_WINDOW_SEC:
                    _, prev_android_id, prev_extra = prev
                    if not has_extra_actions and req_replaces == 0:
                        logging.info(
                            "Suppressed duplicate Android summary (%s: %s, prev_extra=%s)",
                            pkg,
                            sum_text,
                            prev_extra,
                        )
                        return INotifications.ID_NONE
                    if has_extra_actions and not prev_extra and req_replaces == 0 and prev_android_id > 0:
                        logging.info(
                            "Merging child notification onto prior summary id=%d (%s: %s)",
                            prev_android_id,
                            pkg,
                            sum_text,
                        )
                        req_replaces = prev_android_id

                # Plasma Mobile hides expired popups silently if replaces_id updates an old notification.
                # Close the expired Plasma ID and post fresh (replaces_id=0) so the banner pops up again.
                repopup_close_id = 0
                android_key_id = req_replaces
                send_replaces_id = req_replaces
                if req_replaces > 0:
                    real_plasma_id = android_to_plasma.get(req_replaces, req_replaces)
                    age = now - posted_at.get(real_plasma_id, 0.0)
                    if age > _REPOPUP_AGE_SEC:
                        repopup_close_id = real_plasma_id
                        send_replaces_id = 0
                    else:
                        send_replaces_id = real_plasma_id

            if repopup_close_id > 0:
                closeNotification(repopup_close_id)

            new_plasma_id = int(
                notify(
                    send_replaces_id,
                    app_name,
                    package_name,
                    summary,
                    body,
                    actions,
                    image_data,
                    category,
                    suppress_sound,
                    expire_timeout,
                    resident,
                    transient,
                    urgency,
                )
            )
            if new_plasma_id == INotifications.ID_NONE:
                return INotifications.ID_NONE

            if android_key_id == 0:
                android_key_id = new_plasma_id

            with lock:
                old_plasma_id = android_to_plasma.get(android_key_id)
                if old_plasma_id and old_plasma_id != new_plasma_id:
                    plasma_to_android.pop(old_plasma_id, None)
                    posted_at.pop(old_plasma_id, None)
                android_to_plasma[android_key_id] = new_plasma_id
                plasma_to_android[new_plasma_id] = android_key_id
                posted_at[new_plasma_id] = now
                recent[key] = (now, android_key_id, has_extra_actions)

            logging.info(
                "Posted Android notification android_id=%d plasma_id=%d req_replaces=%d pkg=%s actions=%d",
                android_key_id,
                new_plasma_id,
                req_replaces,
                pkg,
                num_actions,
            )
            return android_key_id

        def filtered_close(notification_id):
            android_id = int(notification_id)
            if android_id == INotifications.ID_NONE:
                return
            with lock:
                real_plasma_id = android_to_plasma.pop(android_id, android_id)
                plasma_to_android.pop(real_plasma_id, None)
                posted_at.pop(real_plasma_id, None)
            closeNotification(real_plasma_id)

        return orig_add_service(args, wrapped_register_listener, filtered_notify, filtered_close)

    INotifications.add_service = filtered_add_service


def _install_notification_dbus_follow() -> None:
    """Keep Waydroid's notification D-Bus proxy following org.freedesktop.Notifications across restarts."""
    import dbus

    orig_start = notification_manager.start

    def wrapped_start(args, session):
        orig_get_object = dbus.bus.BusConnection.get_object

        def patched_get_object(
            self, bus_name, object_path, introspect=True, follow_name_owner_changes=False, **kwargs
        ):
            if bus_name == "org.freedesktop.Notifications":
                follow_name_owner_changes = True
            return orig_get_object(
                self,
                bus_name,
                object_path,
                introspect=introspect,
                follow_name_owner_changes=follow_name_owner_changes,
                **kwargs,
            )

        dbus.bus.BusConnection.get_object = patched_get_object
        try:
            return orig_start(args, session)
        finally:
            dbus.bus.BusConnection.get_object = orig_get_object

    notification_manager.start = wrapped_start


def main() -> int:
    os.umask(0o0022)
    _install_notification_filter()
    _install_notification_dbus_follow()
    sys.argv = ["waydroid", "session", "start", *sys.argv[1:]]
    return tools.main()


if __name__ == "__main__":
    sys.exit(main())
