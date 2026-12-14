# TODO — Moto G34 5G (fogos) / openSUSE Tumbleweed

## terbuka

### [ ] Verifikasi panggilan two-way end-to-end (`VoiceMMode1` uplink + downlink earpiece)
- **Perekaman mikrofon lokal & polaritas mute sudah terverifikasi** (`[VERIFIED]`):
  - Jalur `AMIC1 → ADC1 → TX_CODEC_DMA_TX_3` berfungsi (`arecord`/PipeWire bersih).
  - `callaudiod.MuteMic`: polaritas normal (`SelectMode(1)` → `MicState=1, Mute: no`; `MuteMic(true)` → `MicState=0, Mute: yes`; `MuteMic(false)` → `MicState=1, Mute: no`).
- **Yang belum teruji**: panggilan suara nyata end-to-end lewat `VoiceMMode1` setelah pemulihan route earpiece di `VoiceCall-fogos.conf` (pastikan lawan bicara mendengar suara kita lewat uplink modem dan downlink terdengar jelas di earpiece).
- **Catatan**: `callaudiod.EnableSpeaker(true)` mengubah `SpeakerState=1`, tetapi pada PipeWire profil tetap di `Voice Call (Earpiece, Mic)` (perpindahan manual ke profil `Voice Call (Mic, Speaker)` tersedia).
- Uji panggilan hanya ke nomor yang diizinkan: `+6281362877070` atau `085181726367` / `+6285181726367`.

## selesai
- [x] **Earpiece (`FS1815 0x34`) berfungsi permanen di openSUSE** (14 Des 2026, `[VERIFIED]`):
  - Akar masalah: `GPIO 86` (`FS1815_SDZ_34`) berstatus `egpio_present` (`BIT(11)` di `0x556000`), namun `pinctrl-sm6375.c` tidak menyetel `egpio_func` sehingga `pinctrl-msm.c` melewatkan `BIT(12)` (`egpio_enable`); pin tetap dikuasai eGPIO/LPASS dan membaca `0` (`IO=0x00000002`, `0x34` terjebak di `0x04=0x0180`).
  - Fix: patch `kernel/patches/0044-pinctrl-qcom-msm-claim-egpio-ownership-when-present.patch` + sinkronisasi `kernel/fsm-driver/` (`fsm_core.c`, `fsm_i2c.c`) & `0015-asoc-codecs-add-foursemi-fs1815-amp.patch`.
  - Rebuild `output/boot.img` & flash ke `boot_b`: setelah reboot, `0x34` otomatis masuk `0x03=0x000d`, `0x04=0x7580`, `0x20=0x8000`, `0xbc=0x142b`; `pw-play` ke `HiFi__Earpiece__sink` terdengar oleh user.
  - `device/alsa/ucm2/Qualcomm/sm8250/VoiceCall-fogos.conf` dipulihkan memakai jalur `EAR_RDAC`/`RX_EAR`/`FSM_Scene=15` untuk `Earpiece` (plus `SectionDevice."Speaker"`) dan terverifikasi lewat `SelectMode(1)` (`0x34` aktif, `0x35` standby).
- [x] Audio panggilan via **speaker bawah** (`HiFi (Mic, Speaker)` & `VoiceCall-fogos.conf` `SectionDevice."Speaker"`). Sudah berjalan & terverifikasi.
- [x] Integrasi driver FSM vendor + DTB (GPIO reset `output-high`, route `Rcv IN`/`Spk IN`, `aux-devs`), modul `CONFIG_FSM_I2C`, patch q6voice/FSM — sudah di-commit & di-push.
- [x] Data/SMS, modem, Bluetooth A2DP, indikator 5G/LTE di status bar berfungsi.
