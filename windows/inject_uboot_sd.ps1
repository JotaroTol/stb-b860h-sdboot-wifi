#Requires -Version 5.1
<#
.SYNOPSIS
    Menyuntikkan bootloader SD-boot (uboot_HG680P-sdboot.bin) ke MicroSD eksternal
    untuk STB ZTE B860H tanpa eMMC, dengan tetap menjaga tabel partisi MBR.
    Hanya mengizinkan drive eksternal (USB/SD) dan menolak partisi Windows/disk internal.
#>
param(
    [Parameter(Mandatory = $false)]
    [string]$DriveLetter,

    [Parameter(Mandatory = $false)]
    [int]$MaxDiskGB = 0
)

$ErrorActionPreference = 'Stop'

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

    if ($letter -eq $sysDrive) { return $false }
    if ($Partition.IsBoot -or $Partition.IsSystem) { return $false }
    if ($Disk.IsBoot -or $Disk.IsSystem) { return $false }
    if ($Disk.BusType -notin @('USB', 'SD')) { return $false }
    if ($Disk.PartitionStyle -ne 'MBR') { return $false }
    if (Test-Path -LiteralPath "${letter}:\Windows\System32") { return $false }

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
                DriveLetter  = ([string]$p.DriveLetter).ToUpper()
                Label        = $label
                FileSystem   = $fs
                DiskNumber   = $d.Number
                FriendlyName = $d.FriendlyName
                BusType      = $d.BusType
                SizeGB       = [math]::Round($d.Size / 1GB, 2)
            }
        }
    }
    return $results
}

function Assert-DriveAllowed {
    param(
        [string]$Letter,
        [int]$ExpectedSize,
        [int]$LimitGB
    )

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

    $sizeGB = [math]::Round($disk.Size / 1GB, 2)
    if ($sizeGB -lt 4) {
        throw "DITOLAK: Ukuran disk $sizeGB GB terlalu kecil (minimal 4 GB)."
    }
    if ($LimitGB -gt 0 -and $sizeGB -gt $LimitGB) {
        throw "DITOLAK: Ukuran disk $sizeGB GB melebihi batas maksimal yang Anda tentukan ($LimitGB GB)."
    }

    $part1 = Get-Partition -DiskNumber $disk.Number | Where-Object { $_.PartitionNumber -eq 1 } | Select-Object -First 1
    if (-not $part1 -or $part1.Offset -lt $ExpectedSize) {
        throw "DITOLAK: Ruang kosong sebelum Partisi 1 ($($part1.Offset) byte) lebih kecil dari ukuran bootloader ($ExpectedSize byte)."
    }

    return [PSCustomObject]@{
        DriveLetter = $L
        Partition   = $part1
        Disk        = $disk
        SizeGB      = $sizeGB
    }
}

Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "  Injector Bootloader MicroSD - by JotaroTech     " -ForegroundColor Cyan
Write-Host "==================================================" -ForegroundColor Cyan
Write-Host "Drive Windows dan SSD/HDD internal otomatis diblokir." -ForegroundColor Yellow
Write-Host ""

# 1. Otomatis minta akses Administrator (UAC) jika belum elevated
$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "[JotaroTech] Meminta akses Administrator (UAC)..." -ForegroundColor Yellow
    try {
        $elevArgs = @('-NoExit', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
        if (-not [string]::IsNullOrWhiteSpace($DriveLetter)) {
            $elevArgs += @('-DriveLetter', $DriveLetter)
        }
        if ($MaxDiskGB -gt 0) {
            $elevArgs += @('-MaxDiskGB', "$MaxDiskGB")
        }
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $elevArgs | Out-Null
        Write-Host "[JotaroTech] Jendela Administrator dibuka. Silakan lanjutkan di jendela baru." -ForegroundColor Green
    } catch {
        Write-Host "[JotaroTech] Akses Administrator dibatalkan atau gagal dibuka." -ForegroundColor Red
    }
    exit 0
}

# 2. Verifikasi binary bootloader
$repoRoot  = Split-Path -Parent $PSScriptRoot
$ubootPath = Join-Path $repoRoot "bootloader\uboot_HG680P-sdboot.bin"
if (-not (Test-Path -LiteralPath $ubootPath)) {
    Write-Host "ERROR: File tidak ditemukan: $ubootPath" -ForegroundColor Red
    exit 1
}

$ubootBytes   = [System.IO.File]::ReadAllBytes($ubootPath)
$expectedSize = 4194304
if ($ubootBytes.Length -ne $expectedSize) {
    Write-Host "ERROR: Ukuran uboot_HG680P-sdboot.bin tidak valid ($($ubootBytes.Length) byte)." -ForegroundColor Red
    exit 1
}

$expectedFip = [byte[]]@(0x01, 0x00, 0x64, 0xAA, 0x78, 0x56, 0x34, 0x12)
for ($i = 0; $i -lt $expectedFip.Length; $i++) {
    if ($ubootBytes[0xC200 + $i] -ne $expectedFip[$i]) {
        Write-Host "ERROR: File bootloader tidak valid atau rusak! Dibatalkan." -ForegroundColor Red
        exit 1
    }
}
Write-Host "[OK] Bootloader terverifikasi: $ubootPath" -ForegroundColor Green
Write-Host ""

# 3. Pilih drive eksternal (user wajib memilih, tidak ada default)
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
            $check = Assert-DriveAllowed -Letter $choice -ExpectedSize $expectedSize -LimitGB 0
            $DriveLetter = $check.DriveLetter
            break
        } catch {
            Write-Host $_.Exception.Message -ForegroundColor Red
        }
    }
}

if ($MaxDiskGB -le 0) {
    $maxInput = (Read-Host "Masukkan batas ukuran maksimal disk eksternal dalam GB (contoh: 256)").Trim()
    if ($maxInput -notmatch '^\d+$' -or [int]$maxInput -lt 4) {
        Write-Host "ERROR: Batas ukuran harus angka bulat minimal 4 GB." -ForegroundColor Red
        exit 1
    }
    $MaxDiskGB = [int]$maxInput
}

$target      = Assert-DriveAllowed -Letter $DriveLetter -ExpectedSize $expectedSize -LimitGB $MaxDiskGB
$DriveLetter = $target.DriveLetter
$targetDisk  = $target.Disk
$part1       = $target.Partition
$diskNum     = $targetDisk.Number
$sizeGB      = $target.SizeGB

Write-Host ""
Write-Host "=== TARGET DISK DETECTED ===" -ForegroundColor Cyan
Write-Host "  Disk Number    : $diskNum (\\.\PhysicalDrive$diskNum)"
Write-Host "  Friendly Name  : $($targetDisk.FriendlyName)"
Write-Host "  Bus Type       : $($targetDisk.BusType)"
Write-Host "  PartitionStyle : $($targetDisk.PartitionStyle)"
Write-Host "  Size           : $sizeGB GB"
Write-Host "  Drive Letter   : ${DriveLetter}:"
Write-Host "  Partition 1    : Offset $($part1.Offset) byte (Sector $($part1.Offset / 512))"
Write-Host "============================" -ForegroundColor Cyan
Write-Host ""

$confirm = (Read-Host "Untuk konfirmasi, ketik ulang huruf drive target ('$DriveLetter') lalu Enter").Trim().ToUpper()
if ($confirm -ne $DriveLetter) {
    Write-Host "Konfirmasi tidak cocok. Dibatalkan oleh pengguna." -ForegroundColor Yellow
    exit 0
}

# 4. P/Invoke helper untuk I/O raw disk
$csharp = @"
using System;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

public static class RawDiskHelper {
    public const uint GENERIC_READ  = 0x80000000;
    public const uint GENERIC_WRITE = 0x40000000;
    public const uint FILE_SHARE_READ  = 0x00000001;
    public const uint FILE_SHARE_WRITE = 0x00000002;
    public const uint OPEN_EXISTING = 3;

    public const uint FSCTL_LOCK_VOLUME            = 0x00090018;
    public const uint FSCTL_UNLOCK_VOLUME          = 0x0009001C;
    public const uint FSCTL_DISMOUNT_VOLUME        = 0x00090020;
    public const uint IOCTL_DISK_UPDATE_PROPERTIES = 0x00070140;

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern SafeFileHandle CreateFileW(
        string lpFileName, uint dwDesiredAccess, uint dwShareMode,
        IntPtr lpSecurityAttributes, uint dwCreationDisposition,
        uint dwFlagsAndAttributes, IntPtr hTemplateFile
    );

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool DeviceIoControl(
        SafeFileHandle hDevice, uint dwIoControlCode,
        IntPtr lpInBuffer, uint nInBufferSize,
        IntPtr lpOutBuffer, uint nOutBufferSize,
        out uint lpBytesReturned, IntPtr lpOverlapped
    );

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool SetFilePointerEx(
        SafeFileHandle hFile, long liDistanceToMove,
        out long lpNewFilePointer, uint dwMoveMethod
    );

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool ReadFile(
        SafeFileHandle hFile, byte[] lpBuffer, uint nNumberOfBytesToRead,
        out uint lpNumberOfBytesRead, IntPtr lpOverlapped
    );

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool WriteFile(
        SafeFileHandle hFile, byte[] lpBuffer, uint nNumberOfBytesToWrite,
        out uint lpNumberOfBytesWritten, IntPtr lpOverlapped
    );

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool FlushFileBuffers(SafeFileHandle hFile);

    public static byte[] ReadAt(SafeFileHandle h, long offset, int length) {
        long newPos;
        if (!SetFilePointerEx(h, offset, out newPos, 0))
            throw new IOException("SetFilePointerEx failed: Win32 error " + Marshal.GetLastWin32Error());
        byte[] buf = new byte[length];
        uint read;
        if (!ReadFile(h, buf, (uint)length, out read, IntPtr.Zero) || read != length)
            throw new IOException("ReadFile failed: read " + read + "/" + length + ", Win32 error " + Marshal.GetLastWin32Error());
        return buf;
    }

    public static void WriteChunked(SafeFileHandle h, long offset, byte[] data, int chunkSize) {
        long newPos;
        if (!SetFilePointerEx(h, offset, out newPos, 0))
            throw new IOException("SetFilePointerEx failed: Win32 error " + Marshal.GetLastWin32Error());
        int writtenTotal = 0;
        byte[] chunk = new byte[chunkSize];
        while (writtenTotal < data.Length) {
            int n = Math.Min(chunkSize, data.Length - writtenTotal);
            Buffer.BlockCopy(data, writtenTotal, chunk, 0, n);
            uint written;
            if (!WriteFile(h, chunk, (uint)n, out written, IntPtr.Zero) || written != n)
                throw new IOException("WriteFile failed at offset " + writtenTotal + ": Win32 error " + Marshal.GetLastWin32Error());
            writtenTotal += (int)written;
        }
    }
}
"@
Add-Type -TypeDefinition $csharp -Language CSharp

$volPath       = "\\.\${DriveLetter}:"
$diskPath      = "\\.\PhysicalDrive$diskNum"
$mbrBackupPath = Join-Path $PSScriptRoot "disk_mbr_backup.bin"

$hVol               = $null
$hDisk              = $null
$volLocked          = $false
$injectionSucceeded = $false

try {
    Write-Host "Mengunci & me-dismount volume $volPath ..."
    $hVol = [RawDiskHelper]::CreateFileW(
        $volPath,
        [RawDiskHelper]::GENERIC_READ -bor [RawDiskHelper]::GENERIC_WRITE,
        [RawDiskHelper]::FILE_SHARE_READ -bor [RawDiskHelper]::FILE_SHARE_WRITE,
        [IntPtr]::Zero, [RawDiskHelper]::OPEN_EXISTING, 0, [IntPtr]::Zero
    )
    if (-not $hVol.IsInvalid) {
        [uint32]$ret = 0
        if ([RawDiskHelper]::DeviceIoControl($hVol, [RawDiskHelper]::FSCTL_LOCK_VOLUME, [IntPtr]::Zero, 0, [IntPtr]::Zero, 0, [ref]$ret, [IntPtr]::Zero)) {
            $volLocked = $true
            Write-Host "[OK] Volume $volPath dikunci."
        } else {
            Write-Host "WARNING: Tutup jendela Explorer ${DriveLetter}: jika masih terbuka. Melanjutkan dismount..." -ForegroundColor Yellow
        }
        [void][RawDiskHelper]::DeviceIoControl($hVol, [RawDiskHelper]::FSCTL_DISMOUNT_VOLUME, [IntPtr]::Zero, 0, [IntPtr]::Zero, 0, [ref]$ret, [IntPtr]::Zero)
        Write-Host "[OK] Volume $volPath di-dismount."
    } else {
        throw "Gagal membuka handle volume $volPath (Win32 error $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))"
    }

    Write-Host "Membuka $diskPath ..."
    $hDisk = [RawDiskHelper]::CreateFileW(
        $diskPath,
        [RawDiskHelper]::GENERIC_READ -bor [RawDiskHelper]::GENERIC_WRITE,
        [RawDiskHelper]::FILE_SHARE_READ -bor [RawDiskHelper]::FILE_SHARE_WRITE,
        [IntPtr]::Zero, [RawDiskHelper]::OPEN_EXISTING, 0, [IntPtr]::Zero
    )
    if ($hDisk.IsInvalid) {
        throw "Gagal membuka $diskPath (Win32 error $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))"
    }

    $origMbr = [RawDiskHelper]::ReadAt($hDisk, 0, 512)
    if ($origMbr[510] -ne 0x55 -or $origMbr[511] -ne 0xAA) {
        throw ("Signature MBR asli tidak valid: {0:X2} {1:X2} (harus 55 AA)" -f $origMbr[510], $origMbr[511])
    }
    [System.IO.File]::WriteAllBytes($mbrBackupPath, $origMbr)
    Write-Host "[OK] Backup MBR asli disimpan: $mbrBackupPath"

    $merged = New-Object byte[] $expectedSize
    [System.Buffer]::BlockCopy($ubootBytes, 0, $merged, 0, 442)
    [System.Buffer]::BlockCopy($origMbr, 442, $merged, 442, 70)
    [System.Buffer]::BlockCopy($ubootBytes, 512, $merged, 512, $expectedSize - 512)

    Write-Host "Menulis bootloader ke $diskPath ..."
    [RawDiskHelper]::WriteChunked($hDisk, 0, $merged, 65536)
    if (-not [RawDiskHelper]::FlushFileBuffers($hDisk)) {
        throw "FlushFileBuffers gagal (Win32 error $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))"
    }

    $verifyHead = [RawDiskHelper]::ReadAt($hDisk, 0, 1024)
    for ($i = 0; $i -lt 1024; $i++) {
        if ($verifyHead[$i] -ne $merged[$i]) {
            throw ("Verifikasi gagal pada offset 0x{0:X}: terbaca 0x{1:X2}, harus 0x{2:X2}" -f $i, $verifyHead[$i], $merged[$i])
        }
    }
    $verifyFip = [RawDiskHelper]::ReadAt($hDisk, 0xC200, 512)
    for ($i = 0; $i -lt 16; $i++) {
        if ($verifyFip[$i] -ne $merged[0xC200 + $i]) {
            throw ("Verifikasi gagal pada offset 0x{0:X}: terbaca 0x{1:X2}, harus 0x{2:X2}" -f (0xC200 + $i), $verifyFip[$i], $merged[0xC200 + $i])
        }
    }
    Write-Host "[OK] Verifikasi penulisan selesai dan cocok!" -ForegroundColor Green
    $injectionSucceeded = $true

    [uint32]$updRet = 0
    [void][RawDiskHelper]::DeviceIoControl($hDisk, [RawDiskHelper]::IOCTL_DISK_UPDATE_PROPERTIES, [IntPtr]::Zero, 0, [IntPtr]::Zero, 0, [ref]$updRet, [IntPtr]::Zero)
} finally {
    if ($null -ne $hDisk -and -not $hDisk.IsInvalid) { $hDisk.Close() }
    if ($null -ne $hVol -and -not $hVol.IsInvalid) {
        if ($volLocked) {
            [uint32]$unRet = 0
            [void][RawDiskHelper]::DeviceIoControl($hVol, [RawDiskHelper]::FSCTL_UNLOCK_VOLUME, [IntPtr]::Zero, 0, [IntPtr]::Zero, 0, [ref]$unRet, [IntPtr]::Zero)
        }
        $hVol.Close()
    }
    if ($injectionSucceeded -and (Test-Path -LiteralPath $mbrBackupPath)) {
        Remove-Item -LiteralPath $mbrBackupPath -Force -ErrorAction SilentlyContinue
        Write-Host "[JotaroTech] File backup MBR sementara dibersihkan." -ForegroundColor Green
    }
}

Write-Host ""
Write-Host "==========================================================" -ForegroundColor Green
Write-Host " SUCCESS! Bootloader berhasil disuntik (JotaroTech)" -ForegroundColor Green
Write-Host " Lakukan Safely Eject drive ${DriveLetter}: lalu pasang ke STB B860H." -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green
