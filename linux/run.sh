#!/usr/bin/env bash
set -euo pipefail

REPO_OWNER="JotaroTol"
REPO_NAME="stb-b860h-sdboot-wifi"
BRANCH="main"
TAR_URL="https://github.com/${REPO_OWNER}/${REPO_NAME}/archive/refs/heads/${BRANCH}.tar.gz"
WORK_DIR="$(mktemp -d /tmp/stb-b860h-XXXXXX)"
REPO_DIR="${WORK_DIR}/${REPO_NAME}-${BRANCH}"

cleanup() {
  rm -rf "${WORK_DIR}"
}
trap cleanup EXIT

echo "=================================================="
echo "   STB ZTE B860H Toolkit by JotaroTech            "
echo "=================================================="

if [ "${EUID}" -ne 0 ]; then
  echo "[!] Jalankan dengan sudo."
  echo "    curl -fsSL https://raw.githubusercontent.com/${REPO_OWNER}/${REPO_NAME}/${BRANCH}/linux/run.sh | sudo bash"
  exit 1
fi

if [ ! -r /dev/tty ]; then
  echo "[!] Terminal interaktif (/dev/tty) tidak tersedia."
  exit 1
fi

echo "[JotaroTech] Mengunduh versi terbaru dari GitHub..."
if command -v curl >/dev/null 2>&1; then
  curl -fsSL "${TAR_URL}" | tar -xz -C "${WORK_DIR}"
elif command -v wget >/dev/null 2>&1; then
  wget -qO- "${TAR_URL}" | tar -xz -C "${WORK_DIR}"
else
  echo "[!] Membutuhkan curl atau wget."
  exit 1
fi

if [ ! -f "${REPO_DIR}/linux/setup-wifi-b860h.sh" ]; then
  echo "[!] Gagal mengunduh file skrip dari GitHub."
  exit 1
fi
echo "[JotaroTech] OK - File terbaru siap digunakan."
echo ""

echo "Pilih tindakan:"
echo "  [1] Setup WiFi"
echo "  [2] Optimasi Server 24/7"
echo "  [3] Jalankan keduanya (Setup WiFi lalu Optimasi)"
echo "  [Q] Batal"
read -r -p "Masukkan pilihan [1/2/3/Q]: " CHOICE < /dev/tty

case "${CHOICE}" in
  1)
    bash "${REPO_DIR}/linux/setup-wifi-b860h.sh" < /dev/tty
    ;;
  2)
    bash "${REPO_DIR}/linux/optimize-stb-24x7.sh" < /dev/tty
    ;;
  3)
    bash "${REPO_DIR}/linux/setup-wifi-b860h.sh" < /dev/tty
    echo ""
    bash "${REPO_DIR}/linux/optimize-stb-24x7.sh" < /dev/tty
    ;;
  [Qq])
    echo "Dibatalkan."
    ;;
  *)
    echo "[!] Pilihan tidak valid."
    exit 1
    ;;
esac
