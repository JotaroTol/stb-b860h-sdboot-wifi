#Requires -Version 5.1
<#
.SYNOPSIS
    Menyiapkan partisi FAT32 BOOT pada MicroSD Armbian untuk ZTE B860H V2.1 (tanpa eMMC):
    - Memeriksa header ARM64 zImage (text_offset harus >= 0x1080000 agar aman untuk U-Boot 2015)
    - Mem-backup dan mengganti aml_autoscript ke versi bebas eMMC (tanpa saveenv)
    - Mem-backup dan menambahkan rootdelay=10 ke uEnv.txt (Unix LF, tanpa UTF-8 BOM)
#>
param(
    [Parameter(Mandatory = $false)]
    [ValidatePattern('^[A-Za-z]$')]
    [string]$DriveLetter = 'E'
)

$ErrorActionPreference = 'Stop'
$DriveLetter = $DriveLetter.ToUpper()
$root = "${DriveLetter}:\"
$repoRoot = Split-Path -Parent $PSScriptRoot
$srcAs = Join-Path $repoRoot "bootloader\aml_autoscript"

if (-not (Test-Path -LiteralPath $srcAs)) {
    throw "File tidak ditemukan: $srcAs"
}
if (-not (Test-Path -LiteralPath "${root}uEnv.txt")) {
    throw "Drive ${root} tidak berisi uEnv.txt. Pastikan huruf drive partisi BOOT MicroSD benar."
}

# Safety check: hanya izinkan USB/SD MBR
$part = Get-Partition -DriveLetter $DriveLetter -ErrorAction Stop
$disk = $part | Get-Disk -ErrorAction Stop
if ($disk.BusType -notin @('USB', 'SD')) {
    throw "Guard gagal: ${DriveLetter}: bukan disk USB/SD (BusType=$($disk.BusType))."
}
if ($disk.PartitionStyle -ne 'MBR') {
    throw "Guard gagal: ${DriveLetter}: bukan MBR (PartitionStyle=$($disk.PartitionStyle))."
}

Write-Host "=== TARGET BOOT PARTITION ===" -ForegroundColor Cyan
Write-Host "  Drive      : ${root}"
Write-Host "  Disk       : #$($disk.Number) - $($disk.FriendlyName) ($([math]::Round($disk.Size/1GB, 2)) GB)"
Write-Host "  Part1 Offs : $($part.Offset) byte (Sector $($part.Offset / 512))"

# 1. Periksa header ARM64 zImage
$zImg = "${root}zImage"
if (Test-Path -LiteralPath $zImg) {
    $fs = [System.IO.File]::OpenRead($zImg)
    $hdr = New-Object byte[] 64
    [void]$fs.Read($hdr, 0, 64)
    $fs.Close()
    $magic = [System.Text.Encoding]::ASCII.GetString($hdr, 56, 4)
    $textOff = [BitConverter]::ToUInt64($hdr, 8)
    Write-Host ("  zImage     : magic='{0}', text_offset=0x{1:X}" -f $magic, $textOff)
    if ($magic -eq 'ARMd' -and $textOff -lt 0x1000000) {
        Write-Host "  WARNING    : text_offset < 0x1000000 berisiko crash di U-Boot 2015 (area TrustZone)." -ForegroundColor Yellow
    }
}

# 2. Backup & salin aml_autoscript bebas eMMC
$dstAs = "${root}aml_autoscript"
$bakAs = "${root}aml_autoscript.ophub.bak"
if ((Test-Path -LiteralPath $dstAs) -and (-not (Test-Path -LiteralPath $bakAs))) {
    Copy-Item -LiteralPath $dstAs -Destination $bakAs -Force
    Write-Host "[OK] Backup aml_autoscript asli -> $bakAs"
}
Copy-Item -LiteralPath $srcAs -Destination $dstAs -Force
Write-Host "[OK] aml_autoscript bebas eMMC terpasang ($((Get-Item -LiteralPath $dstAs).Length) byte)" -ForegroundColor Green

# 3. Backup & tambahkan rootdelay=10 pada uEnv.txt (Unix LF, tanpa UTF-8 BOM)
$uEnvPath = "${root}uEnv.txt"
$uEnvBak = "${root}uEnv.txt.bak"
if (-not (Test-Path -LiteralPath $uEnvBak)) {
    Copy-Item -LiteralPath $uEnvPath -Destination $uEnvBak -Force
    Write-Host "[OK] Backup uEnv.txt asli -> $uEnvBak"
}
$raw = [System.IO.File]::ReadAllText($uEnvPath) -replace "`r`n", "`n" -replace "`r", "`n"
if ($raw -notmatch "rootdelay=") {
    if ($raw -match "(root=UUID=[0-9a-fA-F-]+)") {
        $raw = $raw -replace "(root=UUID=[0-9a-fA-F-]+)", "`$1 rootdelay=10"
    } elseif ($raw -match "(root=LABEL=\S+)") {
        $raw = $raw -replace "(root=LABEL=\S+)", "`$1 rootdelay=10"
    } else {
        throw "Parameter root= tidak ditemukan di $uEnvPath"
    }
}
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($uEnvPath, $raw, $utf8NoBom)

$uBytes = [System.IO.File]::ReadAllBytes($uEnvPath)
$hasBom = ($uBytes.Length -ge 3 -and $uBytes[0] -eq 0xEF -and $uBytes[1] -eq 0xBB -and $uBytes[2] -eq 0xBF)
$hasCR = ($uBytes -contains 0x0D)
Write-Host "[OK] uEnv.txt diperbarui (HasBOM=$hasBom, HasCR=$hasCR)" -ForegroundColor Green
Write-Host ""
Write-Host ([System.Text.Encoding]::UTF8.GetString($uBytes))
Write-Host ""
Write-Host "Lanjut jalankan windows\inject_uboot_sd.ps1 -DriveLetter $DriveLetter sebagai Administrator." -ForegroundColor Cyan
