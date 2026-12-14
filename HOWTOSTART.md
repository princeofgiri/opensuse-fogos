# Panduan Instalasi & Build — openSUSE Tumbleweed di Motorola Moto G34 5G (`fogos`)

Panduan ini menjelaskan langkah demi langkah dari nol untuk membangun image openSUSE Tumbleweed (`aarch64`, mainline kernel `6.12.16` LTS) dan memasangnya di **Motorola Moto G34 5G (`XT2363-9`, codename `fogos`, Snapdragon 695 / SM6375)** sehingga menghasilkan setup yang sama persis (CLI, subsistem modem/Wi-Fi/ADSP, Plasma 6 Mobile, speaker/earpiece/mic panggilan dua arah).

---

## 1. Prasyarat & Peringatan Penting

- **Perangkat**: Motorola Moto G34 5G (`fogos`) dengan **Bootloader sudah di-unlock**.
- **PC Host**: Linux `x86_64` dengan koneksi internet dan kabel USB yang bagus.
- **Backup Wajib**: Partisi `userdata` (`/dev/sde26`) akan ditimpa total dan Android tidak bisa boot berdampingan di partisi data yang sama. **Backup terlebih dahulu** data pribadi serta dump partisi `boot_a/b`, `dtbo_a/b`, dan `vbmeta_a/b` bawaan Android agar mudah dikembalikan jika dibutuhkan.

> [!CAUTION]
> **Aturan Keras Bootloader Motorola (ABL):**
> 1. **JANGAN PERNAH** menjalankan `sudo reboot bootloader` dari userspace Linux pada `fogos` — ABL Motorola dapat menyetel flag fallback boot yang merepotkan. Selalu gunakan tombol fisik **Power + Vol Down** untuk masuk ke mode Fastboot.
> 2. Motorola ABL **menolak** `fastboot flash userdata`. Penulisan rootfs ke `/dev/sde26` wajib melalui initramfs USB Mass Storage (`USBMASS_INITRAMFS=1`).
> 3. `scripts/build-bootimg.sh` menyematkan `output/rootfs.uuid` ke cmdline `boot.img`. Pastikan `output/userdata_raw.img` dan `output/boot.img` yang di-flash berasal dari **build yang sama**.

---

## 2. Siapkan Tool Build di PC Host (`x86_64`)

Alat yang dibutuhkan di PC:
- **Build kernel & helper**: `clang`, `lld`, `llvm`, `bc`, `bison`, `flex`, `pahole`, `openssl`, `xz`, `zstd`, `aarch64-linux-gnu-gcc`, `make`, `git`, `curl`
- **Chroot rootfs ARM64**: `qemu-user-static` (`qemu-aarch64-static`) + `binfmt_misc`
- **Android boot/image tools**: `mkbootimg`, `img2simg`, `avbtool`, `fastboot`, `e2fsprogs` (`mkfs.ext4`), `util-linux` (`uuidgen`)

Contoh di **Manjaro / Arch Linux**:
```bash
sudo pacman -S --needed base-devel clang lld llvm bc bison flex pahole openssl xz zstd \
  aarch64-linux-gnu-gcc qemu-user-static qemu-user-static-binfmt \
  android-tools e2fsprogs curl git
```

*(Pastikan `qemu-aarch64-static` terdaftar di `/proc/sys/fs/binfmt_misc/` dan dapat mengeksekusi biner `aarch64`.)*

---

## 3. Clone Repo & Build Semua Image di PC

```bash
git clone https://github.com/princeofgiri/opensuse-fogos.git
cd opensuse-fogos
chmod +x build.sh flash.sh firmware/fetch-firmware.sh scripts/*.sh device/scripts/*.sh
./build.sh
```

Perintah `./build.sh` menjalankan 6 tahap berurutan:
1. `scripts/build-kernel.sh` — download & verifikasi Linux `6.12.16`, apply patch `kernel/patches/series` (`0002`–`0045`), DTS `sm6375-motorola-fogos.dts`, panel DSI, touch `ilitek_v3_mmi`, driver vendor PA `fsm1815`, lalu compile dengan `LLVM=1`.
2. `scripts/build-shims.sh` — cross-compile helper C (`android-log-catcher`, `rmnet-setup`, `libqrtr-fix.so`).
3. `firmware/fetch-firmware.sh` — mengunduh & memverifikasi SHA512 blob firmware `fogos` & `sm6375-common` dari commit `TheMuppets` yang sudah di-pin.
4. `sudo -E scripts/build-rootfs.sh` — mengunduh rootfs openSUSE Tumbleweed ARM (`aarch64`) JeOS, chroot lewat QEMU untuk instalasi paket dasar, membuat user `symbiot` (password `1`) dan `root` (password `1`), mengaktifkan `sshd` + USB gadget (`172.16.42.1`), menyalin service/udev/UCM2/WirePlumber, lalu mengemas `output/userdata_raw.img` (default `IMAGE_SIZE_MB=2048`).
5. `scripts/build-initramfs.sh` — membuat `output/initramfs.cpio.gz` (BusyBox static).
6. `scripts/build-bootimg.sh` — mengemas `output/boot.img`, `output/dtbo.img`, dan `output/vbmeta.img`.

---

## 4. Flashing ke Moto G34 5G (`fogos`)

### Langkah A — Masuk Fastboot
Matikan HP, lalu tahan tombol **Power + Vol Down** hingga masuk layar Fastboot. Pastikan terdeteksi di PC:
```bash
fastboot devices
```

### Langkah B — Tulis Rootfs (`userdata_raw.img`) ke `/dev/sde26` via USB Mass Storage
1. Bangun `boot.img` sementara berfitur USB Mass Storage dan boot tanpa flash permanen:
   ```bash
   USBMASS_INITRAMFS=1 ./scripts/build-bootimg.sh
   fastboot boot output/boot.img
   ```
2. Setelah ~5–10 detik, `/dev/sde26` akan muncul di PC sebagai disk USB (~110 GiB, sesuai kapasitas storage internal HP). **Cek nama device dengan teliti agar tidak salah menulis ke disk PC Anda:**
   ```bash
   lsblk -d -o NAME,SIZE,MODEL,TRAN
   ```
3. Ganti `/dev/sdX` dengan device UFS HP yang benar, lalu tulis `output/userdata_raw.img`:
   ```bash
   sudo dd if=output/userdata_raw.img of=/dev/sdX bs=4M status=progress conv=fsync
   ```
4. Kembalikan `output/boot.img` ke mode boot normal (tanpa `USBMASS_INITRAMFS=1`):
   ```bash
   ./build.sh --boot-only
   ```
5. Paksa HP masuk lagi ke Fastboot dengan menahan tombol fisik **Power + Vol Down**.

### Langkah C — Flash `vbmeta`, `dtbo`, dan `boot`
Jalankan skrip flash di PC (otomatis mendeteksi `current-slot`, misal `_b` atau `_a`):
```bash
./flash.sh
```
Konfirmasi dengan `y`, lalu reboot:
```bash
fastboot reboot
```

---

## 5. Boot Pertama, SSH & Resize Rootfs

1. Saat booting ke openSUSE (CLI), HP menyalakan interface USB Gadget Ethernet di IP `172.16.42.1/24`.
   Jika NetworkManager di PC belum otomatis memberi IP pada interface USB (`usb0` / `enp...`), set manual di PC:
   ```bash
   sudo ip addr add 172.16.42.2/24 dev <nama_interface_usb_pc>
   sudo ip link set <nama_interface_usb_pc> up
   ```
2. Masuk ke HP lewat SSH (password `1`):
   ```bash
   ssh symbiot@172.16.42.1
   ```
3. Perbesar filesystem `ext4` agar memakai seluruh ruang partisi `/dev/sde26`:
   ```bash
   sudo resize2fs /dev/sde26
   df -h /
   ```
4. **Bagikan koneksi internet PC via USB ke HP** sementara (dibutuhkan untuk mengunduh paket openSUSE dan build `tqftpserv`/`rmtfs` sebelum Wi-Fi aktif). Contoh di PC Linux:
   ```bash
   # Di PC (ganti <wan_if> dengan interface internet PC, mis. wlan0/eth0, dan <usb_if> dengan interface USB HP)
   sudo sysctl -w net.ipv4.ip_forward=1
   sudo iptables -t nat -A POSTROUTING -s 172.16.42.0/24 -o <wan_if> -j MASQUERADE
   ```
   Lalu di SSH HP:
   ```bash
   sudo ip route replace default via 172.16.42.2
   echo "nameserver 1.1.1.1" | sudo tee /etc/resolv.conf
   ping -c 2 download.opensuse.org
   ```

---

## 6. Pasang Subsistem Qualcomm, Plasma 6 Mobile & Fitur Telepon

1. Dari PC, salin direktori repo `opensuse-fogos` ke HP:
   ```bash
   scp -r /path/ke/opensuse-fogos symbiot@172.16.42.1:~/
   ```
2. Di SSH HP, masuk ke folder repo dan pasang subsistem Qualcomm (`qrtr`, `pd-mapper`, `tqftpserv`, `rmtfs`, `ModemManager` shims, firmware loader ADSP/CDSP/modem/Wi-Fi):
   ```bash
   cd ~/opensuse-fogos
   sudo ./scripts/install-qcom-subsystems.sh
   ```
3. Pasang **Plasma 6 Mobile** beserta tema openSUSE, display quirks, PipeWire/WirePlumber, dan SDDM autologin:
   ```bash
   sudo ./scripts/install-plasma-mobile.sh
   ```
4. Pasang paket aplikasi telepon/SMS/call-audio (`plasma-dialer`, `spacebar`, `callaudiod`), paket tema suara sistem, serta compile helper C `fogos-voice-stream` (pengganti `.sh` agar membuka PCM hostless `VoiceMMode1` tanpa overhead proses `aplay`/`arecord`):
   ```bash
   sudo zypper --non-interactive install --no-recommends \
     plasma-dialer spacebar callaudiod ocean-sound-theme6 sound-theme-freedesktop alsa-devel
   sudo gcc -O2 -Wall -o /usr/libexec/fogos/fogos-voice-stream device/scripts/fogos-voice-stream.c -lasound
   ```
5. Reboot HP agar seluruh subsistem (`ADSP`, modem, Wi-Fi, Bluetooth, Plasma Mobile) menyala bersamaan:
   ```bash
   sudo reboot
   ```

---

## 7. Verifikasi Setelah Reboot

Setelah boot ke Plasma 6 Mobile:
- **UI & Input**: layar sentuh dan on-screen keyboard (`plasma6-keyboard`) aktif.
- **Jaringan**: Wi-Fi muncul di Settings; cek modem via SSH dengan `mmcli -m 0` (`state: connected` / `registered`) untuk data seluler, SMS (`spacebar`), dan panggilan (`plasma-dialer`).
- **Audio & Panggilan Dua Arah (`VoiceMMode1`)**:
  - Media/dering menggunakan speaker bawah (`FS1815 0x35`, profil `HiFi`).
  - Saat panggilan suara aktif (`SelectMode(1)` / `plasma-dialer`), downlink otomatis diarahkan ke earpiece (`FS1815 0x34`, `FSM_Scene=15`) dan uplink mikrofon (`AMIC1 → TX_CODEC_DMA_TX_3`) aktif dua arah ke modem.

---

## 8. Troubleshooting Singkat

- **Gagal boot ke rootfs / perlu shell darurat sebelum `switch_root`**:
  ```bash
  DEBUG_INITRAMFS=1 ./scripts/build-bootimg.sh
  fastboot boot output/boot.img
  nc 172.16.42.1 23
  ```
- **Modem / Audio tidak muncul**: pastikan unit `fogos-firmware-loader`, `qrtr-ns`, `tqftpserv`, `pd-mapper`, `rmtfs`, `fogos-wifi-modem`, dan `ModemManager` berstatus `active`:
  ```bash
  systemctl status fogos-firmware-loader qrtr-ns tqftpserv pd-mapper rmtfs fogos-wifi-modem ModemManager
  ```
- **Kembali ke Fastboot**: selalu gunakan tombol fisik **Power + Vol Down** (jangan `sudo reboot bootloader`).
