# ZTE B860H V2.1 (Tanpa eMMC) - Armbian SD-Boot + Auto WiFi Toolkit by JotaroTech

Toolkit untuk menjalankan **Armbian Linux** dari **MicroSD** pada **STB ZTE B860H** yang tidak memiliki eMMC atau eMMC rusak, lengkap dengan **auto-installer WiFi** dan **optimasi server 24/7**.

Semua skrip bersifat **interaktif** dan bisa langsung dijalankan **satu perintah dari GitHub** tanpa perlu clone atau download manual. Drive sistem Windows serta SSD/HDD internal laptop **otomatis diblokir**.

---

## Cara Pakai Cepat (Satu Perintah dari GitHub)

### Tahap 1 - Siapkan MicroSD di Windows
1. **Flash** image Armbian untuk ZTE B860H ke MicroSD memakai **BalenaEtcher** atau **Rufus**.
   > Disarankan memakai MicroSD original ber-rating **A1/A2** (contoh: SanDisk SDXC, Samsung EVO Plus).
2. Cabut-colok card reader agar partisi `BOOT` terbaca di Windows.
3. Buka **PowerShell** (skrip akan otomatis meminta izin Administrator / UAC jika belum), lalu jalankan:
   ```powershell
   irm https://raw.githubusercontent.com/JotaroTol/stb-b860h-sdboot-wifi/main/windows/run.ps1 | iex
   ```
4. Pilih menu di layar (bisa langsung **Lengkap: Siapkan partisi BOOT + Suntik Bootloader**).
5. Lakukan **Safely Eject**, pasang MicroSD ke STB, colok kabel LAN & adaptor daya. Tunggu sekitar 45 detik lalu login via SSH.

### Tahap 2 - Setup WiFi & Optimasi di STB (Armbian)
Di terminal SSH STB, jalankan satu perintah ini:
```bash
curl -fsSL https://raw.githubusercontent.com/JotaroTol/stb-b860h-sdboot-wifi/main/linux/run.sh | sudo bash
```
Pilih menu yang diinginkan:
- **Setup WiFi** - Deteksi chipset WiFi, pilih jaringan dari daftar atau ketik manual, input password, pilih prioritas LAN vs WiFi, dan opsi auto-connect.
- **Optimasi Server 24/7** - Pilihan interaktif untuk ZRAM & RAM log, hemat tulis MicroSD, matikan service tidak terpakai, batas ukuran log sistem, rotasi log Docker, dan bersih cache.
- **Keduanya** - Jalankan Setup WiFi lalu lanjut Optimasi.

---

## Isi Repository

| Path | Fitur |
|---|---|
| `windows/run.ps1` | Launcher satu perintah Windows by JotaroTech (menu interaktif) |
| `windows/prepare_boot_partition.ps1` | Memilih partisi BOOT eksternal (menolak Windows & disk internal), memasang `aml_autoscript`, mengatur `rootdelay` sesuai input pengguna, dan membersihkan file sementara |
| `windows/inject_uboot_sd.ps1` | Memilih MicroSD eksternal (menolak Windows & disk internal), batas ukuran disk sesuai input, konfirmasi ulang huruf drive, verifikasi hasil tulis, dan bersih file sementara |
| `linux/run.sh` | Launcher satu perintah Linux/Armbian by JotaroTech (menu interaktif) |
| `linux/setup-wifi-b860h.sh` | Deteksi chipset WiFi otomatis, pilih jaringan dari daftar atau ketik manual, input password, pilih prioritas LAN vs WiFi, dan opsi auto-connect |
| `linux/optimize-stb-24x7.sh` | Pilihan interaktif untuk ZRAM & RAM log, hemat tulis MicroSD, matikan service tidak terpakai, batas ukuran log sistem, rotasi log Docker, dan bersih cache |
| `bootloader/uboot_HG680P-sdboot.bin` | Bootloader SD-boot untuk ZTE B860H tanpa eMMC |
| `bootloader/aml_autoscript` | Autoscript boot langsung dari MicroSD tanpa eMMC |

### Cara Manual (Jika Sudah Download / Clone)
**Windows** (PowerShell di dalam folder repo):
```powershell
cd stb-b860h-sdboot-wifi
powershell -ExecutionPolicy Bypass -File .\windows\prepare_boot_partition.ps1
powershell -ExecutionPolicy Bypass -File .\windows\inject_uboot_sd.ps1
```
**Linux (STB):**
```bash
sudo bash linux/setup-wifi-b860h.sh
sudo bash linux/optimize-stb-24x7.sh
```

---

## Kompatibilitas

### Works (Sudah Diuji & Berhasil)
- **Perangkat:** ZTE B860H V2.1 (tanpa eMMC)
- **OS:** Armbian Debian 13 Trixie (Kernel `6.12.120-ophub`)
- **WiFi:** Realtek RTL8189FS / RTL8189FTV
- **MicroSD:** SanDisk SDXC 128 GB

### Not Works (Tidak Didukung / Gagal)
- **WiFi:** MediaTek MT7668 SDIO pada kernel Linux 6.x (solusi: pakai USB WiFi dongle seperti MT7601U / RTL8188EUS)
- **Bootloader:** Flashing bootloader unsigned ke eMMC internal unit retail

### Unknown (Belum Diuji)
- ZTE B860H V1 / V2 selain V2.1
- STB tipe lain (contoh: Fiberhome HG680P)
- Chipset WiFi Realtek RTL8189ES / RTL8189ETV
- Chipset WiFi Broadcom / Ampak AP6330 (BCM4330)
- Versi Armbian atau kernel selain `6.12.120-ophub`
- USB WiFi dongle selain yang disebutkan di atas

---

## Beritahu Kami!

Sudah mencoba toolkit ini di STB atau chipset lain? **Beritahu kami** lewat [Issues](https://github.com/JotaroTol/stb-b860h-sdboot-wifi/issues) atau **Pull Request** dengan info:
- Model & revisi STB
- Chipset WiFi
- Versi Armbian & kernel
- Status: **Works** / **Not Works** (lampirkan error jika ada)

---

## Peringatan
- Toolkit ini hanya menulis ke **MicroSD eksternal**, bukan eMMC internal.
- Skrip Windows hanya menampilkan dan mengizinkan disk eksternal (USB/SD) yang bukan drive Windows.
- Untuk pemakaian 24/7, disarankan menambah kipas pendingin mini (contoh: kipas 5V USB atau kipas 12V di jalur 5V USB agar senyap).

## Kredit & Referensi
- Bootloader & metode SD-boot: [`trefeon/STB_B860H`](https://github.com/trefeon/STB_B860H)
- Driver Realtek RTL8189FS / RTL8189ES: [`jwrdegoede/rtl8189ES_linux`](https://github.com/jwrdegoede/rtl8189ES_linux)
- Firmware Broadcom BCM4330: [`armbian/firmware`](https://github.com/armbian/firmware)
- Image OS Armbian Amlogic: [`ophub/amlogic-s9xxx-armbian`](https://github.com/ophub/amlogic-s9xxx-armbian)
