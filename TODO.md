# TODO — Moto G34 5G (fogos) / openSUSE Tumbleweed

## terbuka

- *(Tidak ada blocker audio/telefoni terbuka — dua arah `VoiceMMode1` + earpiece + speaker + data/SMS sudah terverifikasi.)*
- **Catatan opsional**: `callaudiod.EnableSpeaker(true)` mengubah `SpeakerState=1`, tetapi pada PipeWire profil tetap di `Voice Call (Earpiece, Mic)` (perpindahan manual ke profil `Voice Call (Mic, Speaker)` tersedia).

## selesai
- [x] **Panggilan suara two-way end-to-end (`VoiceMMode1` uplink mic + downlink earpiece)** (14 Des 2026, `[VERIFIED]`):
  - **Gejala awal**: saat uji panggilan telepon nyata setelah earpiece aktif, suara lawan bicara terdengar di earpiece tetapi suara mic (`TX`) tidak terkirim. Uji loopback akustik `1 kHz` pada `hw:0,1` + diff register `wcd937x_csr`/`tx_macro` membuktikan jalur analog & SoundWire TX (`AMIC1 → MICBIAS1 → ADC1 → swr0 port=1 → txmacro`) sudah aktif; masalah ada pada konfigurasi QDSP6 voice uplink.
  - **Akar masalah & perbaikan**:
    1. `sound/soc/qcom/sm8250.c` (`kernel/patches/0045-asoc-qcom-sm8250-allow-mono-tx-codec-dma.patch`): `sm8250_be_hw_params_fixup()` memaksa `2 channels` pada semua backend DAI sehingga `TX_CODEC_DMA_TX_3` (`0xB037`) dibuka Q6AFE dengan 2 channel sementara SoundWire TX dan `q6cvp` memakai 1 channel. Ditambahkan `channels->min = 1` untuk `TX_CODEC_DMA_TX_0..3` (mengikuti `sc8280xp.c`/`x1e80100.c`).
    2. `kernel/patches/0041-asoc-qdsp6-add-q6voice.patch`: memindahkan `q6voice_start()` ke `.prepare` (idempoten, memastikan `q6afe_port_start` + SoundWire TX/RX aktif sebelum CVP/MVM start), zero-init seluruh struct APR (`q6cvp.c`, `q6mvm.c`), default `tx_topo` ke `VSS_IVOCPROC_TOPOLOGY_ID_NONE` (`0x00010F70`) saat tanpa ACDB, serta menambahkan sesi pasif `q6cvs` (`0x11140`) + unmute TX eksplisit (`VSS_IVOLUME_CMD_MUTE_V2` `0x1138b`) sebelum `q6mvm_start`.
  - **Verifikasi**: modul terbuild & terdeploy di perangkat (`/lib/modules/6.12.16/kernel/sound/soc/qcom/`), seluruh APR MVM/CVS/CVP mengembalikan `status: 0x0`, `arecord -D hw:0,1` mono bersih, dan panggilan telepon nyata dua arah terverifikasi oleh user.
- [x] **Earpiece (`FS1815 0x34`) berfungsi permanen di openSUSE** (14 Des 2026, `[VERIFIED]`):
  - Akar masalah: `GPIO 86` (`FS1815_SDZ_34`) berstatus `egpio_present` (`BIT(11)` di `0x556000`), namun `pinctrl-sm6375.c` tidak menyetel `egpio_func` sehingga `pinctrl-msm.c` melewatkan `BIT(12)` (`egpio_enable`); pin tetap dikuasai eGPIO/LPASS dan membaca `0` (`IO=0x00000002`, `0x34` terjebak di `0x04=0x0180`).
  - Fix: patch `kernel/patches/0044-pinctrl-qcom-msm-claim-egpio-ownership-when-present.patch` + sinkronisasi `kernel/fsm-driver/` (`fsm_core.c`, `fsm_i2c.c`) & `0015-asoc-codecs-add-foursemi-fs1815-amp.patch`.
  - Rebuild `output/boot.img` & flash ke `boot_b`: setelah reboot, `0x34` otomatis masuk `0x03=0x000d`, `0x04=0x7580`, `0x20=0x8000`, `0xbc=0x142b`; `pw-play` ke `HiFi__Earpiece__sink` terdengar oleh user.
  - `device/alsa/ucm2/Qualcomm/sm8250/VoiceCall-fogos.conf` dipulihkan memakai jalur `EAR_RDAC`/`RX_EAR`/`FSM_Scene=15` untuk `Earpiece` (plus `SectionDevice."Speaker"`) dan terverifikasi lewat `SelectMode(1)` (`0x34` aktif, `0x35` standby).
- [x] Audio panggilan via **speaker bawah** (`HiFi (Mic, Speaker)` & `VoiceCall-fogos.conf` `SectionDevice."Speaker"`). Sudah berjalan & terverifikasi.
- [x] Integrasi driver FSM vendor + DTB (GPIO reset `output-high`, route `Rcv IN`/`Spk IN`, `aux-devs`), modul `CONFIG_FSM_I2C`, patch q6voice/FSM — sudah di-commit & di-push.
- [x] Data/SMS, modem, Bluetooth A2DP, indikator 5G/LTE di status bar berfungsi.
