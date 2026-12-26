#!/usr/bin/env python3
"""Ensure Waydroid LXC mounts cgroup2 rw and skips non-existent v1 task profiles."""

import json
import sys
from pathlib import Path

LXC_CFG = Path("/var/lib/waydroid/lxc/waydroid/config")
ROOTFS_ETC = Path("/var/lib/waydroid/rootfs/system/etc")
OVERLAY_ETC = Path("/var/lib/waydroid/overlay/system/etc")

BAD_CTRLS = {"cpuset", "cpu", "schedtune"}
BAD_ATTRS = {
    "UClampMin",
    "UClampMax",
    "UClampLatencySensitive",
    "STuneBoost",
    "STunePreferIdle",
    "LowCapacityCPUs",
    "HighCapacityCPUs",
    "MaxCapacityCPUs",
}


def ensure_cgroup_rw() -> None:
    if not LXC_CFG.exists():
        return
    txt = LXC_CFG.read_text()
    if "lxc.mount.auto = cgroup:ro " in txt:
        LXC_CFG.write_text(txt.replace("lxc.mount.auto = cgroup:ro ", "lxc.mount.auto = cgroup:rw ", 1))


def ensure_task_profiles_overlay() -> None:
    pairs = [
        (ROOTFS_ETC / "task_profiles.json", OVERLAY_ETC / "task_profiles.json"),
        (ROOTFS_ETC / "task_profiles/task_profiles_28.json", OVERLAY_ETC / "task_profiles/task_profiles_28.json"),
        (ROOTFS_ETC / "task_profiles/task_profiles_29.json", OVERLAY_ETC / "task_profiles/task_profiles_29.json"),
        (ROOTFS_ETC / "task_profiles/task_profiles_30.json", OVERLAY_ETC / "task_profiles/task_profiles_30.json"),
    ]
    for src, dst in pairs:
        if dst.exists() or not src.exists():
            continue
        dst.parent.mkdir(parents=True, exist_ok=True)
        data = json.loads(src.read_text())
        for prof in data.get("Profiles", []):
            prof["Actions"] = [
                act
                for act in prof.get("Actions", [])
                if act.get("Params", {}).get("Controller") not in BAD_CTRLS
                and not (
                    act.get("Name") == "SetAttribute"
                    and act.get("Params", {}).get("Name") in BAD_ATTRS
                )
            ]
        dst.write_text(json.dumps(data, indent=2) + "\n")


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "--pre"
    if mode == "--pre":
        ensure_cgroup_rw()
    elif mode == "--post":
        ensure_task_profiles_overlay()
