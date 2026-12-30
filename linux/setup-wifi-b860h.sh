#!/usr/bin/env bash
set -euo pipefail

echo "=================================================="
echo "   Auto Setup WiFi ZTE B860H (Armbian Optimized)  "
echo "=================================================="

# 1. Wajib root
if [ "${EUID}" -ne 0 ]; then
  echo "[!] Jalankan dengan sudo: sudo bash $0"
  exit 1
fi

# Pastikan NetworkManager & wpa_supplicant aktif, radio tidak terblokir
systemctl enable --now NetworkManager wpa_supplicant >/dev/null 2>&1 || true
command -v rfkill >/dev/null 2>&1 && rfkill unblock wifi 2>/dev/null || true

# Helper compile driver Realtek RTL8189FS / RTL8189ES (hemat RAM: -j2 + --depth 1)
install_rtl8189() {
  local BRANCH="$1"   # rtl8189fs atau master (untuk 8189es)
  local MODNAME="$2"  # 8189fs atau 8189es
  local KVER
  KVER="$(uname -r)"
  local BUILD_DIR="/tmp/rtl8189ES_linux"

  if lsmod | grep -q "^${MODNAME}\b"; then
    echo "[OK] Driver ${MODNAME} sudah aktif."
    return 0
  elif modprobe "${MODNAME}" 2>/dev/null; then
    echo "[OK] Driver ${MODNAME} berhasil diload."
    return 0
  fi

  echo "[*] Memeriksa kernel headers untuk ${KVER}..."
  if [ ! -d "/lib/modules/${KVER}/build" ]; then
    echo "[!] Kernel headers tidak ditemukan di /lib/modules/${KVER}/build."
    echo "    Install dulu kernel headers yang sesuai versi kernel (${KVER})."
    exit 1
  fi

  echo "[*] Menginstall dependency build..."
  apt-get update -qq
  apt-get install -y build-essential git bc bison flex libssl-dev

  echo "[*] Mengunduh source (--depth 1) & compile ${MODNAME} (branch: ${BRANCH}, -j2)..."
  rm -rf "${BUILD_DIR}"
  git clone --depth 1 -b "${BRANCH}" https://github.com/jwrdegoede/rtl8189ES_linux.git "${BUILD_DIR}"
  cd "${BUILD_DIR}"
  make -j2 ARCH=arm64 KSRC="/lib/modules/${KVER}/build"

  echo "[*] Memasang modul ${MODNAME}..."
  local KO_FILE
  KO_FILE="$(find "${BUILD_DIR}" -maxdepth 2 -type f -name "*.ko" | head -n 1)"
  if [ -z "${KO_FILE}" ]; then
    echo "[!] File .ko tidak ditemukan setelah kompilasi!"
    exit 1
  fi

  mkdir -p "/lib/modules/${KVER}/kernel/drivers/net/wireless"
  cp -f "${KO_FILE}" "/lib/modules/${KVER}/kernel/drivers/net/wireless/${MODNAME}.ko"
  depmod -a "${KVER}"
  modprobe "${MODNAME}"

  # Autoload standar systemd / Debian Trixie
  mkdir -p /etc/modules-load.d
  echo "${MODNAME}" > "/etc/modules-load.d/${MODNAME}.conf"

  # Bersihkan folder build sementara agar MicroSD tetap lega
  cd /
  rm -rf "${BUILD_DIR}"
  echo "[OK] Driver ${MODNAME} terpasang, aktif, dan autoload diset!"
}

# Helper firmware Broadcom AP6330 (BCM4330)
install_bcm4330() {
  echo "[*] Memasang firmware Broadcom AP6330 (BCM4330)..."
  mkdir -p /lib/firmware/brcm
  apt-get update -qq
  apt-get install -y firmware-brcm80211 curl

  if [ ! -f /lib/firmware/brcm/brcmfmac4330-sdio.txt ]; then
    echo "[*] Mengunduh NVRAM brcmfmac4330-sdio.txt..."
    curl -fsSL "https://raw.githubusercontent.com/armbian/firmware/master/brcm/brcmfmac4330-sdio.txt" \
      -o /lib/firmware/brcm/brcmfmac4330-sdio.txt || true
  fi

  modprobe -r brcmfmac 2>/dev/null || true
  sleep 1
  modprobe brcmfmac
  echo "[OK] Modul brcmfmac (AP6330) aktif!"
}

# 2. Deteksi interface / chipset WiFi
if nmcli -t -f TYPE device | grep -q "^wifi$"; then
  echo "[OK] Interface WiFi sudah terdeteksi oleh sistem!"
else
  echo "[*] Memindai chipset WiFi pada bus SDIO..."
  SDIO_INFO="$(cat /sys/bus/sdio/devices/*/vendor /sys/bus/sdio/devices/*/device 2>/dev/null | tr '\n' ' ' || true)"
  echo "    SDIO ID terbaca: ${SDIO_INFO:-Tidak ada}"

  if echo "${SDIO_INFO}" | grep -qi "f179"; then
    echo "[+] Terdeteksi: Realtek RTL8189FS / RTL8189FTV"
    install_rtl8189 "rtl8189fs" "8189fs"

  elif echo "${SDIO_INFO}" | grep -qi "8179"; then
    echo "[+] Terdeteksi: Realtek RTL8189ES / RTL8189ETV"
    install_rtl8189 "master" "8189es"

  elif echo "${SDIO_INFO}" | grep -qi "4330"; then
    echo "[+] Terdeteksi: Broadcom / Ampak AP6330 (BCM4330)"
    install_bcm4330

  elif echo "${SDIO_INFO}" | grep -qi "7668"; then
    echo "[!] Terdeteksi: MediaTek MT7668 (0x7668)."
    echo "    Chip MT7668 SDIO tidak didukung stabil di kernel Linux 6.x."
    echo "    Solusi: gunakan USB WiFi dongle (MT7601U / RTL8188EUS)."
    exit 1

  else
    echo "[!] Chipset WiFi tidak terdeteksi di SDIO maupun USB."
    echo "    1. Pastikan DTB di /boot/uEnv.txt -> meson-gxl-s905x-b860h.dtb"
    echo "    2. Jika memakai USB WiFi dongle, pastikan tercolok rapat."
    exit 1
  fi
fi

# 3. Nyalakan radio & scan jaringan
echo ""
echo "[*] Menyalakan radio WiFi & memindai jaringan..."
nmcli radio wifi on
sleep 2
nmcli dev wifi rescan 2>/dev/null || true
sleep 2
echo "--------------------------------------------------"
nmcli dev wifi list
echo "--------------------------------------------------"

# 4. Input SSID & password (atau lewat env WIFI_SSID / WIFI_PASS)
if [ -z "${WIFI_SSID:-}" ]; then
  read -r -p "Masukkan Nama WiFi (SSID): " WIFI_SSID
fi
if [ -z "${WIFI_SSID}" ]; then
  echo "[!] Nama WiFi tidak boleh kosong."
  exit 1
fi

if [ -z "${WIFI_PASS+x}" ]; then
  read -r -s -p "Masukkan Password (kosongkan & Enter jika tanpa password): " WIFI_PASS
  echo ""
fi

# 5. Konek & atur auto-connect (route-metric 600 agar LAN eth0 tetap prioritas utama!)
nmcli con delete "${WIFI_SSID}" 2>/dev/null || true

echo "[*] Menyambungkan ke '${WIFI_SSID}'..."
if [ -z "${WIFI_PASS}" ]; then
  nmcli dev wifi connect "${WIFI_SSID}"
else
  nmcli dev wifi connect "${WIFI_SSID}" password "${WIFI_PASS}"
fi

nmcli con modify "${WIFI_SSID}" connection.autoconnect yes ipv4.route-metric 600

echo ""
echo "=================================================="
echo "  SELESAI! Status Koneksi WiFi (LAN tetap utama): "
ip -4 -brief addr show | grep -E "wlan|wlx|eth" || ip -4 -brief addr
echo "=================================================="
echo "[NOTE] Jika suatu saat kernel Armbian naik versi, jalankan ulang skrip ini"
echo "       untuk meng-compile ulang modul .ko sesuai kernel baru."
