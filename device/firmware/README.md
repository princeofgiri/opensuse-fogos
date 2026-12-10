# WCN3990 Bluetooth firmware for Motorola Moto G34 5G (fogos)

Device-specific files extracted from the stock `bluetooth_a` / `bluetooth_b`
partitions (both slots are identical):

| File | Size (bytes) | SHA-256 |
| --- | ---: | --- |
| `crbtfw21.tlv` | 226988 | `c7c3d29da3bb141e81528f8dad9d283c56262c9e7a272249633d59946474876a` |
| `crnv21.bin` | 4837 | `4235524dcccfa7b25a55a662c4f2b2b2354c4c72cc5c20ee20d2d5367d914a95` |

The generic `crnv21.bin` shipped by Linux firmware packages contains a different
BD address (`39:90:21:64:07:00`) and leaves the WCN3990 controller unconfigured.
The stock NVM matches the controller address `39:90:21:74:07:00` used by the
`local-bd-address` property in `kernel/sm6375-motorola-fogos.dts`.

`scripts/build-rootfs.sh` installs these files under
`/usr/lib/firmware/updates/qca/`. The kernel firmware loader searches the
`updates` directory before `/usr/lib/firmware/`, so the stock firmware also
survives updates of the generic `kernel-firmware` package.

These files are proprietary firmware from Qualcomm/Motorola. They are included
only to make the device build reproducible and are not covered by the
repository's license.
