# openSUSE Tumbleweed (CLI Bring-Up) for Motorola Moto G34 5G (`fogos`)

Mainline Linux `6.12.16` LTS port of **openSUSE Tumbleweed (`aarch64`)** for the **Motorola Moto G34 5G (`XT2363-9`, codename `fogos`, Qualcomm Snapdragon 695 / SM6375)**.

Derived from the kernel/DTS/firmware/shim bring-up in `nura-fogos`, replacing Alpine Linux / OpenRC / `pmbootstrap` with **openSUSE Tumbleweed (glibc + systemd + zypper)** built via rootfs tarball + `qemu-aarch64-static`.

## Current Scope (Phase 1 — CLI & USB SSH Bring-Up)

- Mainline Linux `6.12.16` LTS + SM6375 / `fogos` patches (`kernel/patches/series`), `sm6375-motorola-fogos.dts`, `panel-mot-txd-ili9883c.c`, `ilitek_v3_mmi`.
- Minimal BusyBox initramfs (`device/initramfs/init`) mounting `/dev/sde26` (`PARTLABEL=userdata` / UUID) and handing off via `switch_root` to openSUSE `systemd`.
- `systemd` services for early hardware init (`fogos-early-init.service`) and USB Gadget networking (`fogos-usb-gadget.service` -> `172.16.42.1/24` over NCM/RNDIS + `sshd`).
- Proprietary firmware fetched at build time from pinned `TheMuppets` commits (`firmware/fetch-firmware.sh`).

## Host Requirements (x86_64 Linux)

- `clang`, `lld`, `llvm`, `bc`, `bison`, `flex`, `pahole`, `openssl`, `xz`, `zstd` (kernel cross-build)
- `aarch64-linux-gnu-gcc` (C helpers)
- `qemu-user-static` (`qemu-aarch64-static`) + `binfmt_misc` (for chrooting into `aarch64` rootfs)
- `mkbootimg`, `img2simg`, `avbtool`, `fastboot`, `e2fsprogs` (`mkfs.ext4`), `curl`

On Manjaro / Arch Linux:
```bash
sudo pacman -S --needed qemu-user-static qemu-user-static-binfmt android-tools
```

## Build

```bash
chmod +x build.sh flash.sh firmware/fetch-firmware.sh scripts/*.sh device/scripts/*.sh
./build.sh
```

Individual stages can also be run separately:
```bash
./build.sh --kernel-only
./build.sh --shims-only
./build.sh --firmware-only
./build.sh --rootfs-only
./build.sh --boot-only
```

## Flashing & Important ABL Rules

1. **Back up your current slot & rootfs first** before overwriting `/dev/sde26`.
2. **Never run `sudo reboot bootloader` from Linux userspace** on `fogos` — Motorola ABL may set fallback boot flags. Always use **Power + Vol Down** hardware keys to enter Fastboot.
3. `fastboot flash userdata` is denied by Motorola ABL; write `output/userdata_raw.img` to `/dev/sde26` via USB mass-storage initramfs (`USBMASS_INITRAMFS=1 ./scripts/build-bootimg.sh && fastboot boot output/boot.img`) or `nc` stream, then flash `vbmeta`, `dtbo`, and `boot` via `./flash.sh`.

Default login (CLI bring-up): `symbiot@172.16.42.1` (password `1`).
