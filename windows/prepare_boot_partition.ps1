#Requires -Version 5.1
<#
.SYNOPSIS
    Menyiapkan partisi FAT32 BOOT pada MicroSD eksternal Armbian untuk ZTE B860H.
    Hanya mengizinkan drive eksternal (USB/SD) dan menolak partisi Windows/disk internal.
#>
param(
    [Parameter(Mandatory = $false)]
    [string]$DriveLetter
)

$ErrorActionPreference = 'Stop'

# Otomatis minta akses Administrator (UAC) jika belum elevated
$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "[JotaroTech] Meminta akses Administrator (UAC)..." -ForegroundColor Yellow
    try {
        $elevArgs = @('-NoExit', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
        if (-not [string]::IsNullOrWhiteSpace($DriveLetter)) {
            $elevArgs += @('-DriveLetter', $DriveLetter)
        }
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $elevArgs | Out-Null
        Write-Host "[JotaroTech] Jendela Administrator dibuka. Silakan lanjutkan di jendela baru." -ForegroundColor Green
    } catch {
        Write-Host "[JotaroTech] Akses Administrator dibatalkan atau gagal dibuka." -ForegroundColor Red
    }
    exit 0
}

function Test-SafeExternalPartition {
    param(
        [Parameter(Mandatory = $true)]
        [Microsoft.Management.Infrastructure.CimInstance]$Partition,
        [Parameter(Mandatory = $true)]
        [Microsoft.Management.Infrastructure.CimInstance]$Disk
    )

    if (-not $Partition.DriveLetter) { return $false }

    $letter = ([string]$Partition.DriveLetter).ToUpper()
    $sysDrive = if ($env:SystemDrive) { $env:SystemDrive.TrimEnd(':').ToUpper() } else { 'C' }

    # Tolak drive OS Windows
    if ($letter -eq $sysDrive) { return $false }
    if ($Partition.IsBoot -or $Partition.IsSystem) { return $false }
    if ($Disk.IsBoot -or $Disk.IsSystem) { return $false }

    # Wajib disk eksternal (USB atau SD) dan MBR
    if ($Disk.BusType -notin @('USB', 'SD')) { return $false }
    if ($Disk.PartitionStyle -ne 'MBR') { return $false }

    # Tolak jika berisi instalasi Windows
    $rootPath = "${letter}:\"
    if (Test-Path -LiteralPath "${rootPath}Windows\System32") { return $false }

    return $true
}

function Get-ExternalBootCandidates {
    $results = @()
    $disks = Get-Disk | Where-Object {
        $_.BusType -in @('USB', 'SD') -and
        $_.PartitionStyle -eq 'MBR' -and
        (-not $_.IsBoot) -and
        (-not $_.IsSystem)
    }
    foreach ($d in $disks) {
        $parts = Get-Partition -DiskNumber $d.Number -ErrorAction SilentlyContinue | Where-Object {
            Test-SafeExternalPartition -Partition $_ -Disk $d
        }
        foreach ($p in $parts) {
            $vol = Get-Volume -Partition $p -ErrorAction SilentlyContinue
            $label = if ($vol -and $vol.FileSystemLabel) { $vol.FileSystemLabel } else { "(tanpa label)" }
            $fs = if ($vol -and $vol.FileSystem) { $vol.FileSystem } else { "-" }
            $results += [PSCustomObject]@{
                DriveLetter    = ([string]$p.DriveLetter).ToUpper()
                Label          = $label
                FileSystem     = $fs
                DiskNumber     = $d.Number
                FriendlyName   = $d.FriendlyName
                BusType        = $d.BusType
                SizeGB         = [math]::Round($d.Size / 1GB, 2)
                PartitionObj   = $p
                DiskObj        = $d
            }
        }
    }
    return $results
}

function Assert-DriveAllowed {
    param([string]$Letter)

    if ($Letter -notmatch '^[A-Za-z]$') {
        throw "Huruf drive tidak valid: '$Letter'. Masukkan 1 huruf saja (contoh: E)."
    }
    $L = $Letter.ToUpper()
    $sysDrive = if ($env:SystemDrive) { $env:SystemDrive.TrimEnd(':').ToUpper() } else { 'C' }

    if ($L -eq $sysDrive) {
        throw "DITOLAK: Drive ${L}: adalah drive sistem Windows!"
    }

    $part = Get-Partition -DriveLetter $L -ErrorAction SilentlyContinue
    if (-not $part) {
        throw "Drive ${L}: tidak ditemukan. Pastikan MicroSD sudah terpasang."
    }
    $disk = $part | Get-Disk -ErrorAction Stop

    if ($part.IsBoot -or $part.IsSystem -or $disk.IsBoot -or $disk.IsSystem) {
        throw "DITOLAK: Drive ${L}: adalah partisi boot/sistem!"
    }
    if ($disk.BusType -notin @('USB', 'SD')) {
        throw "DITOLAK: Drive ${L}: berada di disk internal ($($disk.BusType)). Hanya disk eksternal USB/SD yang diizinkan!"
    }
    if ($disk.PartitionStyle -ne 'MBR') {
        throw "DITOLAK: Drive ${L}: bukan MBR (PartitionStyle=$($disk.PartitionStyle))."
    }
    if (Test-Path -LiteralPath "${L}:\Windows\System32") {
        throw "DITOLAK: Drive ${L}: terdeteksi berisi folder Windows!"
    }

    return [PSCustomObject]@{
        DriveLetter = $L
        Partition   = $part
        Disk        = $disk
    }
}

Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "  Persiapan Partisi Boot MicroSD - by JotaroTech  " -ForegroundColor Cyan
Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "Drive Windows dan SSD/HDD internal otomatis diblokir." -ForegroundColor Yellow
Write-Host ""

$repoRoot = Split-Path -Parent $PSScriptRoot
$srcAs = Join-Path $repoRoot "bootloader\aml_autoscript"
if (-not (Test-Path -LiteralPath $srcAs)) {
    throw "File tidak ditemukan: $srcAs"
}

if ([string]::IsNullOrWhiteSpace($DriveLetter)) {
    $candidates = @(Get-ExternalBootCandidates)
    if ($candidates.Count -eq 0) {
        Write-Host "ERROR: Tidak ada drive eksternal (USB/SD) MBR yang terdeteksi." -ForegroundColor Red
        Write-Host "Colokkan MicroSD via card reader lalu jalankan ulang skrip ini." -ForegroundColor Yellow
        exit 1
    }

    Write-Host "Daftar drive eksternal yang tersedia:" -ForegroundColor Green
    for ($i = 0; $i -lt $candidates.Count; $i++) {
        $c = $candidates[$i]
        Write-Host ("  [{0}] {1}:  | Label: {2} | FS: {3} | Disk #{4} - {5} ({6} GB, {7})" -f ($i + 1), $c.DriveLetter, $c.Label, $c.FileSystem, $c.DiskNumber, $c.FriendlyName, $c.SizeGB, $c.BusType)
    }
    Write-Host ""

    while ($true) {
        $choice = (Read-Host "Pilih nomor atau huruf drive eksternal (ketik Q untuk batal)").Trim()
        if ($choice -match '^[Qq]$') {
            Write-Host "Dibatalkan oleh pengguna." -ForegroundColor Yellow
            exit 0
        }
        if ($choice -match '^\d+$') {
            $idx = [int]$choice - 1
            if ($idx -ge 0 -and $idx -lt $candidates.Count) {
                $DriveLetter = $candidates[$idx].DriveLetter
                break
            }
            Write-Host "Nomor di luar daftar. Coba lagi." -ForegroundColor Yellow
            continue
        }
        try {
            $check = Assert-DriveAllowed -Letter $choice
            $DriveLetter = $check.DriveLetter
            break
        } catch {
            Write-Host $_.Exception.Message -ForegroundColor Red
        }
    }
}

$target = Assert-DriveAllowed -Letter $DriveLetter
$DriveLetter = $target.DriveLetter
$part = $target.Partition
$disk = $target.Disk
$root = "${DriveLetter}:\"

if (-not (Test-Path -LiteralPath "${root}uEnv.txt")) {
    throw "Drive ${root} tidak berisi uEnv.txt. Pastikan ini partisi BOOT MicroSD Armbian."
}

Write-Host ""
Write-Host "=== TARGET BOOT PARTITION ===" -ForegroundColor Cyan
Write-Host "  Drive      : ${root}"
Write-Host "  Disk       : #$($disk.Number) - $($disk.FriendlyName) ($([math]::Round($disk.Size/1GB, 2)) GB, $($disk.BusType))"
Write-Host "  Part1 Offs : $($part.Offset) byte (Sector $($part.Offset / 512))"
Write-Host "=============================" -ForegroundColor Cyan

# Cek header zImage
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
        Write-Host "  WARNING    : text_offset < 0x1000000 berisiko tidak kompatibel dengan U-Boot lama." -ForegroundColor Yellow
    }
}

Write-Host ""
$delayInput = (Read-Host "Masukkan nilai rootdelay dalam detik (contoh: 10)").Trim()
if ($delayInput -notmatch '^\d+$' -or [int]$delayInput -lt 1 -or [int]$delayInput -gt 60) {
    Write-Host "ERROR: Masukkan angka bulat antara 1 sampai 60." -ForegroundColor Red
    exit 1
}
$rootDelay = [int]$delayInput

$confirm = (Read-Host "Lanjutkan update partisi BOOT pada ${root}? Ketik YA untuk lanjut").Trim()
if ($confirm -ne 'YA' -and $confirm -ne 'ya' -and $confirm -ne 'Ya') {
    Write-Host "Dibatalkan oleh pengguna." -ForegroundColor Yellow
    exit 0
}

# 1. Backup & salin aml_autoscript
$dstAs = "${root}aml_autoscript"
$bakAs = "${root}aml_autoscript.ophub.bak"
if ((Test-Path -LiteralPath $dstAs) -and (-not (Test-Path -LiteralPath $bakAs))) {
    Copy-Item -LiteralPath $dstAs -Destination $bakAs -Force
    Write-Host "[OK] Backup aml_autoscript asli -> $bakAs"
}
Copy-Item -LiteralPath $srcAs -Destination $dstAs -Force
Write-Host "[OK] aml_autoscript terpasang." -ForegroundColor Green

# 2. Backup & update uEnv.txt dengan rootdelay pilihan user (Unix LF, tanpa BOM)
$uEnvPath = "${root}uEnv.txt"
$uEnvBak = "${root}uEnv.txt.bak"
if (-not (Test-Path -LiteralPath $uEnvBak)) {
    Copy-Item -LiteralPath $uEnvPath -Destination $uEnvBak -Force
    Write-Host "[OK] Backup uEnv.txt asli -> $uEnvBak"
}
$raw = [System.IO.File]::ReadAllText($uEnvPath) -replace "`r`n", "`n" -replace "`r", "`n"
if ($raw -match "rootdelay=\d+") {
    $raw = $raw -replace "rootdelay=\d+", "rootdelay=$rootDelay"
} elseif ($raw -match "(root=UUID=[0-9a-fA-F-]+)") {
    $raw = $raw -replace "(root=UUID=[0-9a-fA-F-]+)", "`$1 rootdelay=$rootDelay"
} elseif ($raw -match "(root=LABEL=\S+)") {
    $raw = $raw -replace "(root=LABEL=\S+)", "`$1 rootdelay=$rootDelay"
} else {
    throw "Parameter root= tidak ditemukan di $uEnvPath"
}
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($uEnvPath, $raw, $utf8NoBom)

Write-Host "[OK] uEnv.txt diperbarui dengan rootdelay=$rootDelay." -ForegroundColor Green

# Hapus file backup sementara di partisi BOOT agar bersih
if ((Test-Path -LiteralPath $dstAs) -and (Test-Path -LiteralPath $uEnvPath)) {
    if (Test-Path -LiteralPath $bakAs) {
        Remove-Item -LiteralPath $bakAs -Force -ErrorAction SilentlyContinue
    }
    if (Test-Path -LiteralPath $uEnvBak) {
        Remove-Item -LiteralPath $uEnvBak -Force -ErrorAction SilentlyContinue
    }
    Write-Host "[JotaroTech] File backup sementara di partisi BOOT dibersihkan." -ForegroundColor Green
}

Write-Host ""
Write-Host "Isi uEnv.txt sekarang:" -ForegroundColor Cyan
Write-Host $raw
Write-Host ""
Write-Host "[JotaroTech] Selesai! Lanjut jalankan windows\inject_uboot_sd.ps1 sebagai Administrator." -ForegroundColor Cyan
