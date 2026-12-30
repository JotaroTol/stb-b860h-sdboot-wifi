#Requires -Version 5.1
<#
.SYNOPSIS
    Launcher satu perintah untuk mengunduh versi terbaru stb-b860h-sdboot-wifi dari GitHub
    lalu menjalankan persiapan partisi BOOT dan/atau injeksi bootloader MicroSD.
#>

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$repoOwner  = 'JotaroTol'
$repoName   = 'stb-b860h-sdboot-wifi'
$branch     = 'main'
$rawRunUrl  = "https://raw.githubusercontent.com/$repoOwner/$repoName/$branch/windows/run.ps1"

# Otomatis minta akses Administrator (UAC) jika belum elevated
$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "[JotaroTech] Meminta akses Administrator (UAC)..." -ForegroundColor Yellow
    try {
        if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) {
            $elevArgs = @('-NoExit', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
        } else {
            $cmd = "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; irm '$rawRunUrl' | iex"
            $elevArgs = @('-NoExit', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', "`"$cmd`"")
        }
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $elevArgs | Out-Null
        Write-Host "[JotaroTech] Jendela Administrator dibuka. Silakan lanjutkan di jendela baru." -ForegroundColor Green
    } catch {
        Write-Host "[JotaroTech] Akses Administrator dibatalkan atau gagal dibuka." -ForegroundColor Red
    }
    return
}

$zipUrl     = "https://github.com/$repoOwner/$repoName/archive/refs/heads/$branch.zip"
$workRoot   = Join-Path $env:TEMP "$repoName-runner"
$zipPath    = Join-Path $workRoot "$repoName.zip"
$extractDir = Join-Path $workRoot "src"
$repoDir    = Join-Path $extractDir "$repoName-$branch"

Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "   STB ZTE B860H Toolkit by JotaroTech            " -ForegroundColor Cyan
Write-Host "==================================================" -ForegroundColor Cyan
Write-Host ""

# 1. Menu pilihan user
Write-Host "Pilih tindakan:" -ForegroundColor Green
Write-Host "  [1] Lengkap: Siapkan partisi BOOT + Suntik Bootloader"
Write-Host "  [2] Siapkan partisi BOOT saja"
Write-Host "  [3] Suntik Bootloader saja"
Write-Host "  [Q] Batal"
Write-Host ""

$menu = (Read-Host "Masukkan pilihan [1/2/3/Q]").Trim().ToUpper()
if ($menu -eq 'Q') {
    Write-Host "Dibatalkan." -ForegroundColor Yellow
    return
}
if ($menu -notin @('1', '2', '3')) {
    Write-Host "ERROR: Pilihan tidak valid." -ForegroundColor Red
    return
}

# 2. Unduh & ekstrak repo terbaru dari GitHub
Write-Host ""
Write-Host "[JotaroTech] Mengunduh versi terbaru dari GitHub..." -ForegroundColor Cyan
if (Test-Path -LiteralPath $workRoot) {
    Remove-Item -LiteralPath $workRoot -Recurse -Force
}
New-Item -ItemType Directory -Path $extractDir -Force | Out-Null

Invoke-WebRequest -Uri $zipUrl -OutFile $zipPath -UseBasicParsing
Expand-Archive -Path $zipPath -DestinationPath $extractDir -Force

if (-not (Test-Path -LiteralPath (Join-Path $repoDir "windows\prepare_boot_partition.ps1"))) {
    Write-Host "ERROR: Struktur file dari GitHub tidak lengkap." -ForegroundColor Red
    return
}
Write-Host "[JotaroTech] OK - Berhasil mengunduh ke: $repoDir" -ForegroundColor Green
Write-Host ""

# 3. Jalankan skrip sesuai pilihan user
$runSucceeded = $false
try {
    if ($menu -in @('1', '2')) {
        $global:LASTEXITCODE = 0
        & (Join-Path $repoDir "windows\prepare_boot_partition.ps1")
        if ($LASTEXITCODE -ne 0) {
            throw "Persiapan partisi BOOT gagal atau dibatalkan."
        }
    }

    if ($menu -eq '1') {
        Write-Host ""
        Read-Host "Tutup jendela File Explorer yang membuka MicroSD, lalu tekan Enter untuk lanjut" | Out-Null
        Write-Host ""
    }

    if ($menu -in @('1', '3')) {
        $global:LASTEXITCODE = 0
        & (Join-Path $repoDir "windows\inject_uboot_sd.ps1")
        if ($LASTEXITCODE -ne 0) {
            throw "Injeksi bootloader gagal atau dibatalkan."
        }
    }

    $runSucceeded = $true
} catch {
    Write-Host "[JotaroTech] Proses tidak selesai: $($_.Exception.Message)" -ForegroundColor Yellow
} finally {
    $mbrBackup  = Join-Path $repoDir "windows\disk_mbr_backup.bin"
    $safeBackup = Join-Path $env:USERPROFILE "b860h_disk_mbr_backup.bin"

    if ($runSucceeded) {
        if (Test-Path -LiteralPath $safeBackup) {
            Remove-Item -LiteralPath $safeBackup -Force -ErrorAction SilentlyContinue
        }
        Remove-Item -LiteralPath $workRoot -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host ""
        Write-Host "[JotaroTech] Semua file instalasi sementara & backup telah dibersihkan." -ForegroundColor Green
    } else {
        # Jika gagal/error, simpan backup MBR sementara untuk jaga-jaga
        if (Test-Path -LiteralPath $mbrBackup) {
            Copy-Item -LiteralPath $mbrBackup -Destination $safeBackup -Force
            Write-Host "[JotaroTech] Backup MBR disimpan sementara untuk pemulihan di: $safeBackup" -ForegroundColor Yellow
        }
        Remove-Item -LiteralPath $workRoot -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host "[JotaroTech] File unduhan sementara dibersihkan." -ForegroundColor Cyan
    }
}
