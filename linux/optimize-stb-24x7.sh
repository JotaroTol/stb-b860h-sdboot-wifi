#!/usr/bin/env bash
set -euo pipefail

echo "=================================================="
echo "   Optimasi STB B860H 24/7 - by JotaroTech        "
echo "=================================================="

if [ "${EUID}" -ne 0 ]; then
  echo "[!] Jalankan dengan sudo: sudo bash $0"
  exit 1
fi

ask_yn() {
  local prompt="$1"
  local ans
  read -r -p "${prompt} [y/n]: " ans
  [[ "${ans}" =~ ^[Yy]$ ]]
}

APPLY_ALL=false
if ask_yn "Aktifkan semua opsi optimasi sekaligus?"; then
  APPLY_ALL=true
fi

# 1. ZRAM swap & RAM log
if ${APPLY_ALL} || ask_yn "1. Aktifkan ZRAM swap & RAM log?"; then
  systemctl enable --now armbian-zram-config.service 2>/dev/null || true
  systemctl enable --now armbian-ramlog.service 2>/dev/null || true
  echo "[OK] ZRAM & RAM log diaktifkan."
fi

# 2. Tuning memori & hemat tulis MicroSD
if ${APPLY_ALL} || ask_yn "2. Terapkan tuning memori & hemat tulis MicroSD?"; then
  cat > /etc/sysctl.d/99-homelab.conf <<'EOF'
vm.swappiness = 60
vm.vfs_cache_pressure = 50
vm.dirty_background_ratio = 5
vm.dirty_ratio = 10
vm.dirty_writeback_centisecs = 6000
EOF
  sysctl --system >/dev/null 2>&1 || true
  echo "[OK] Tuning memori & MicroSD diterapkan."
fi

# 3. Matikan service tidak terpakai
if ${APPLY_ALL} || ask_yn "3. Matikan service tidak terpakai (bluetooth, modem, print)?"; then
  for svc in bluetooth hciuart ModemManager cups cups-browsed; do
    if systemctl is-enabled "${svc}" >/dev/null 2>&1; then
      systemctl disable --now "${svc}" 2>/dev/null && echo "[OK] Disabled: ${svc}"
    fi
  done
fi

# 4. Batasi ukuran log sistem
if ${APPLY_ALL} || ask_yn "4. Batasi ukuran log sistem (journald)?"; then
  read -r -p "   Masukkan batas ukuran log dalam MB (contoh: 25): " LOG_MB
  if [[ "${LOG_MB}" =~ ^[0-9]+$ ]] && [ "${LOG_MB}" -ge 5 ]; then
    mkdir -p /etc/systemd/journald.conf.d
    cat > /etc/systemd/journald.conf.d/size.conf <<EOF
[Journal]
SystemMaxUse=${LOG_MB}M
RuntimeMaxUse=${LOG_MB}M
EOF
    systemctl restart systemd-journald
    echo "[OK] Batas log sistem diatur ke ${LOG_MB}M."
  else
    echo "[!] Input tidak valid, langkah ini dilewati."
  fi
fi

# 5. Rotasi log Docker
if command -v docker >/dev/null 2>&1; then
  if ${APPLY_ALL} || ask_yn "5. Aktifkan rotasi log Docker?"; then
    if [ ! -f /etc/docker/daemon.json ]; then
      read -r -p "   Ukuran maks per file log dalam MB (contoh: 10): " D_SIZE
      read -r -p "   Jumlah file log yang disimpan (contoh: 3): " D_FILES
      if [[ "${D_SIZE}" =~ ^[0-9]+$ ]] && [[ "${D_FILES}" =~ ^[0-9]+$ ]] && [ "${D_SIZE}" -ge 1 ] && [ "${D_FILES}" -ge 1 ]; then
        mkdir -p /etc/docker
        cat > /etc/docker/daemon.json <<EOF
{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "${D_SIZE}m",
    "max-file": "${D_FILES}"
  },
  "live-restore": true
}
EOF
        systemctl restart docker || true
        echo "[OK] Rotasi log Docker (${D_SIZE}m x ${D_FILES}) diaktifkan."
      else
        echo "[!] Input tidak valid, langkah ini dilewati."
      fi
    else
      echo "[SKIP] /etc/docker/daemon.json sudah ada."
    fi
  fi
fi

# 6. Bersihkan cache apt
if ${APPLY_ALL} || ask_yn "6. Bersihkan cache paket apt?"; then
  apt-get clean
  echo "[OK] Cache apt dibersihkan."
fi

echo ""
echo "=== STATUS AKHIR (JotaroTech) ==="
free -h
if [ -x /usr/sbin/zramctl ]; then /usr/sbin/zramctl; fi
awk '{printf "Suhu CPU: %.1f C\n", $1/1000}' /sys/class/thermal/thermal_zone0/temp 2>/dev/null || true
