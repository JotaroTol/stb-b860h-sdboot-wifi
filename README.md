# ZTE B860H V2.1 (Tanpa eMMC) — Armbian SD-Boot + Auto WiFi Toolkit

Toolkit lengkap dan teruji untuk menjalankan **Armbian Linux (Debian 13 Trixie, Kernel `6.12.120-ophub`)** sepenuhnya dari **MicroSD** pada **STB ZTE B860H V1/V2/V2.1 (Amlogic S905X, RAM 2 GB)** dalam kondisi **tanpa eMMC / eMMC mati**, lengkap dengan **auto-installer WiFi** dan **optimasi server 24/7**.

---

## Isi Repository

| Path | Fungsi |
|---|---|
| `bootloader/uboot_HG680P-sdboot.bin` | Signed/encrypted Amlogic GXL SD-boot bootloader (4 MB, FIP ToC `0xAA640001` di `0xC200`) |
| `bootloader/aml_autoscript` | Autoscript bebas eMMC (`358` byte, tanpa `saveenv`, langsung boot `uEnv.txt` dari `mmc 0:1`) |
| `windows/prepare_boot_partition.ps1` | Cek `zImage` `text_offset`, backup & pasang `aml_autoscript`, tambahkan `rootdelay=10` (Unix LF, tanpa BOM) |
| `windows/inject_uboot_sd.ps1` | Suntik bootloader ke sektor `0..8191` MicroSD dengan safety guard ketat + backup MBR + read-back verification |
| `linux/setup-wifi-b860h.sh` | Auto-setup WiFi B860H (deteksi `RTL8189FS` / `RTL8189ES` / `BCM4330` / USB dongle, `make -j2`, `--depth 1`, `modules-load.d`, `route-metric 600` agar LAN tetap utama) |
| `linux/optimize-stb-24x7.sh` | Optimasi server 24/7 (ZRAM + RAM log + `sysctl` 60s writeback + matikan service idle + batas journal 25 MB + rotasi log Docker) |

---

## Cara Pakai Cepat

### Tahap 1 — Siapkan MicroSD di Windows
1. **Flash** image Armbian S905X B860H (contoh: `Armbian_26.11.0_amlogic_s905x-b860h_trixie_6.12.120_server_*.img.gz`) ke MicroSD menggunakan **BalenaEtcher** atau **Rufus**.
   > Disarankan memakai MicroSD original ber-rating **A1/A2** (contoh: SanDisk SDXC, Samsung EVO Plus).
2. Cabut-colok card reader agar partisi FAT32 `BOOT` terbaca di Windows (misal drive **`E:`**).
3. Jalankan skrip persiapan partisi boot:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\windows\prepare_boot_partition.ps1 -DriveLetter E
   ```
4. Tutup jendela File Explorer yang membuka `E:`, lalu buka **PowerShell (Run as Administrator)** dan suntikkan bootloader:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\windows\inject_uboot_sd.ps1 -DriveLetter E
   ```
5. Lakukan **Safely Eject** pada drive `E:`, pasang MicroSD ke STB, colok kabel LAN & adaptor daya. Tunggu ~45 detik lalu login SSH (`root` / `1234`).

### Tahap 2 — Aktifkan WiFi di STB (Armbian)
```bash
sudo bash linux/setup-wifi-b860h.sh
```
Fitur yang sudah dioptimasi:
- Otomatis mengaktifkan `NetworkManager`, `wpa_supplicant`, dan `rfkill unblock wifi`.
- Mendeteksi chipset SDIO (`f179` RTL8189FS, `8179` RTL8189ES, `4330` BCM4330) maupun USB WiFi dongle.
- Menggunakan `git clone --depth 1` dan `make -j2` (aman untuk RAM 2 GB).
- Menyimpan autoload di `/etc/modules-load.d/<driver>.conf` & membersihkan `/tmp` setelah selesai.
- Menetapkan **`ipv4.route-metric 600`** agar kabel **LAN (`eth0`) tetap menjadi koneksi utama** dan WiFi menjadi cadangan otomatis.
- Mendukung mode non-interaktif: `sudo WIFI_SSID="NamaWiFi" WIFI_PASS="Password" bash linux/setup-wifi-b860h.sh`.

> **Catatan:** Jika kernel Armbian diperbarui ke versi baru, jalankan ulang `setup-wifi-b860h.sh` untuk meng-compile ulang modul `.ko` sesuai kernel baru.

### Tahap 3 — Optimasi Server 24/7 (Opsional)
```bash
sudo bash linux/optimize-stb-24x7.sh
```

---

## Peringatan & Catatan Keamanan
- **Jangan** flash bootloader unsigned ke eMMC internal unit retail (`eFuse keynum is 4`). Toolkit ini hanya menulis ke **sektor awal MicroSD**, bukan eMMC.
- `windows/inject_uboot_sd.ps1` hanya berjalan pada disk **USB/SD**, **MBR**, ukuran **4..256 GB**, dengan **offset Partisi 1 >= 4 MB**.
- Untuk pemakaian 24/7, disarankan menambah **kipas mini 5V USB** (atau kipas 12V di jalur 5V USB agar senyap) mengarah ke heatsink S905X.

## Kredit & Referensi
- Bootloader `uboot_HG680P-sdboot.bin` & metode bypass SD-boot: [`trefeon/STB_B860H`](https://github.com/trefeon/STB_B860H)
- Driver Realtek RTL8189FS / RTL8189ES Linux: [`jwrdegoede/rtl8189ES_linux`](https://github.com/jwrdegoede/rtl8189ES_linux)
- Firmware Broadcom BCM4330: [`armbian/firmware`](https://github.com/armbian/firmware)
- Image OS Armbian Amlogic: [`ophub/amlogic-s9xxx-armbian`](https://github.com/ophub/amlogic-s9xxx-armbian)
