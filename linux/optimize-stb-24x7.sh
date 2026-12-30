#!/usr/bin/env bash
set -euo pipefail

echo "=================================================="
echo "   Optimasi STB B860H 24/7 (RAM 2GB + MicroSD)    "
echo "=================================================="

if [ "${EUID}" -ne 0 ]; then
  echo "[!] Jalankan dengan sudo: sudo bash $0"
  exit 1
fi

# 1. Pastikan ZRAM swap & RAM log aktif otomatis saat boot
systemctl enable --now armbian-zram-config.service 2>/dev/null || true
systemctl enable --now armbian-ramlog.service 2>/dev/null || true

# 2. Tuning kernel sysctl (optimal untuk ZRAM + tahan tulis 60 detik agar MicroSD awet)
cat > /etc/sysctl.d/99-homelab.conf <<'EOF'
vm.swappiness = 60
vm.vfs_cache_pressure = 50
vm.dirty_background_ratio = 5
vm.dirty_ratio = 10
vm.dirty_writeback_centisecs = 6000
EOF
sysctl --system | grep -E 'vm\.(swappiness|vfs_cache|dirty_)' || true

# 3. Matikan service yang tidak dibutuhkan pada STB headless
for svc in bluetooth hciuart ModemManager cups cups-browsed; do
  if systemctl is-enabled "${svc}" >/dev/null 2>&1; then
    systemctl disable --now "${svc}" 2>/dev/null && echo "[OK] Disabled: ${svc}"
  fi
done

# 4. Batasi ukuran systemd-journald agar aman di zram1 50MB
mkdir -p /etc/systemd/journald.conf.d
cat > /etc/systemd/journald.conf.d/size.conf <<'EOF'
[Journal]
SystemMaxUse=25M
RuntimeMaxUse=25M
EOF
systemctl restart systemd-journald

# 5. Aktifkan rotasi log Docker jika Docker terpasang
if command -v docker >/dev/null 2>&1; then
  if [ ! -f /etc/docker/daemon.json ]; then
    mkdir -p /etc/docker
    cat > /etc/docker/daemon.json <<'EOF'
{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  },
  "live-restore": true
}
EOF
    systemctl restart docker || true
    echo "[OK] Docker log rotation (10m x 3) diaktifkan."
  fi
fi

# 6. Rapikan cache apt
apt-get clean

echo ""
echo "=== STATUS AKHIR ==="
free -h
if [ -x /usr/sbin/zramctl ]; then /usr/sbin/zramctl; fi
awk '{printf "Suhu CPU: %.1f C\n", $1/1000}' /sys/class/thermal/thermal_zone0/temp 2>/dev/null || true
