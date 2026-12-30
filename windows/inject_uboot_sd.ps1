#Requires -Version 5.1
<#
.SYNOPSIS
    Menyuntikkan signed Amlogic GXL SD-boot bootloader (uboot_HG680P-sdboot.bin)
    ke sektor awal 0..8191 MicroSD Armbian untuk ZTE B860H V1/V2/V2.1 tanpa eMMC,
    sambil mempertahankan tabel partisi MBR (byte 442..511) dan signature 0x55 0xAA.
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\windows\inject_uboot_sd.ps1 -DriveLetter E
#>
param(
    [Parameter(Mandatory = $false)]
    [ValidatePattern('^[A-Za-z]$')]
    [string]$DriveLetter = 'E',

    [Parameter(Mandatory = $false)]
    [int]$MaxDiskGB = 256
)

$ErrorActionPreference = 'Stop'
$DriveLetter = $DriveLetter.ToUpper()

# 1. Wajib Administrator
$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "ERROR: Skrip ini harus dijalankan sebagai Administrator (Run as Administrator)." -ForegroundColor Red
    exit 1
}

# 2. Verifikasi binary bootloader
$repoRoot  = Split-Path -Parent $PSScriptRoot
$ubootPath = Join-Path $repoRoot "bootloader\uboot_HG680P-sdboot.bin"
if (-not (Test-Path -LiteralPath $ubootPath)) {
    Write-Host "ERROR: File tidak ditemukan: $ubootPath" -ForegroundColor Red
    exit 1
}

$ubootBytes   = [System.IO.File]::ReadAllBytes($ubootPath)
$expectedSize = 4194304 # 4 MB (8192 sektor x 512 byte)
if ($ubootBytes.Length -ne $expectedSize) {
    Write-Host "ERROR: Ukuran uboot_HG680P-sdboot.bin tidak valid ($($ubootBytes.Length) byte, harus $expectedSize byte)." -ForegroundColor Red
    exit 1
}

# Verifikasi header FIP ToC Amlogic GXL di offset 0xC200: 01 00 64 AA 78 56 34 12
$expectedFip = [byte[]]@(0x01, 0x00, 0x64, 0xAA, 0x78, 0x56, 0x34, 0x12)
for ($i = 0; $i -lt $expectedFip.Length; $i++) {
    if ($ubootBytes[0xC200 + $i] -ne $expectedFip[$i]) {
        Write-Host "ERROR: Magic FIP ToC pada offset 0xC200 tidak cocok! Dibatalkan." -ForegroundColor Red
        exit 1
    }
}
Write-Host "[OK] Bootloader terverifikasi: $ubootPath ($($ubootBytes.Length) byte, FIP 0xAA640001)" -ForegroundColor Green

# 3. Deteksi disk & safety guards ketat
try {
    $targetPart = Get-Partition -DriveLetter $DriveLetter -ErrorAction Stop
    $targetDisk = $targetPart | Get-Disk -ErrorAction Stop
} catch {
    Write-Host "ERROR: Drive ${DriveLetter}: tidak ditemukan. Pastikan MicroSD sudah tercolok." -ForegroundColor Red
    exit 1
}

$diskNum = $targetDisk.Number
$sizeGB  = [math]::Round($targetDisk.Size / 1GB, 2)
$part1   = Get-Partition -DiskNumber $diskNum | Where-Object { $_.PartitionNumber -eq 1 } | Select-Object -First 1

Write-Host ""
Write-Host "=== TARGET DISK DETECTED ===" -ForegroundColor Cyan
Write-Host "  Disk Number    : $diskNum (\\.\PhysicalDrive$diskNum)"
Write-Host "  Friendly Name  : $($targetDisk.FriendlyName)"
Write-Host "  Bus Type       : $($targetDisk.BusType)"
Write-Host "  PartitionStyle : $($targetDisk.PartitionStyle)"
Write-Host "  Size           : $sizeGB GB"
Write-Host "  Drive Letter   : ${DriveLetter}:"
if ($part1) {
    Write-Host "  Partition 1    : Offset $($part1.Offset) byte (Sector $($part1.Offset / 512))"
}
Write-Host "============================" -ForegroundColor Cyan

if ($targetDisk.BusType -notin @('USB', 'SD')) {
    Write-Host "ERROR: Guard gagal - BusType '$($targetDisk.BusType)' bukan USB atau SD!" -ForegroundColor Red
    exit 1
}
if ($targetDisk.PartitionStyle -ne 'MBR') {
    Write-Host "ERROR: Guard gagal - PartitionStyle '$($targetDisk.PartitionStyle)' bukan MBR!" -ForegroundColor Red
    exit 1
}
if ($sizeGB -lt 4 -or $sizeGB -gt $MaxDiskGB) {
    Write-Host "ERROR: Guard gagal - Ukuran disk $sizeGB GB di luar rentang aman (4..$MaxDiskGB GB)!" -ForegroundColor Red
    exit 1
}
if (-not $part1 -or $part1.Offset -lt $expectedSize) {
    Write-Host "ERROR: Guard gagal - Offset Partition 1 ($($part1.Offset)) lebih kecil dari $expectedSize byte!" -ForegroundColor Red
    exit 1
}

Write-Host ""
$confirm = Read-Host "Ketik Y lalu Enter untuk menyuntikkan bootloader ke PhysicalDrive$diskNum (${DriveLetter}:)"
if ($confirm -ne 'Y' -and $confirm -ne 'y') {
    Write-Host "Dibatalkan oleh pengguna." -ForegroundColor Yellow
    exit 0
}

# 4. P/Invoke helper untuk I/O sektor-aligned terkunci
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

$hVol      = $null
$hDisk     = $null
$volLocked = $false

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
            Write-Host "WARNING: FSCTL_LOCK_VOLUME gagal (tutup jendela Explorer ${DriveLetter}: jika terbuka). Melanjutkan dismount..." -ForegroundColor Yellow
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

    # Backup MBR asli & verifikasi 0x55 0xAA
    $origMbr = [RawDiskHelper]::ReadAt($hDisk, 0, 512)
    if ($origMbr[510] -ne 0x55 -or $origMbr[511] -ne 0xAA) {
        throw ("Signature MBR asli tidak valid: {0:X2} {1:X2} (harus 55 AA)" -f $origMbr[510], $origMbr[511])
    }
    [System.IO.File]::WriteAllBytes($mbrBackupPath, $origMbr)
    Write-Host "[OK] Backup MBR asli disimpan: $mbrBackupPath (sig 55 AA)"

    # Gabung buffer 4 MB:
    # [0..441]       = bootloader[0..441] (nol bersih, aman untuk ARM BootROM)
    # [442..511]     = MBR asli[442..511] (tabel partisi + 0x55 0xAA tetap utuh)
    # [512..4194303] = bootloader[512..4194303] (BL2 + FIP)
    $merged = New-Object byte[] $expectedSize
    [System.Buffer]::BlockCopy($ubootBytes, 0, $merged, 0, 442)
    [System.Buffer]::BlockCopy($origMbr, 442, $merged, 442, 70)
    [System.Buffer]::BlockCopy($ubootBytes, 512, $merged, 512, $expectedSize - 512)

    Write-Host "Menulis $expectedSize byte (sektor 0..8191) ke $diskPath ..."
    [RawDiskHelper]::WriteChunked($hDisk, 0, $merged, 65536)
    if (-not [RawDiskHelper]::FlushFileBuffers($hDisk)) {
        throw "FlushFileBuffers gagal (Win32 error $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))"
    }

    # Read-back verification (0..1023 & 0xC200..0xC20F)
    $verifyHead = [RawDiskHelper]::ReadAt($hDisk, 0, 1024)
    for ($i = 0; $i -lt 1024; $i++) {
        if ($verifyHead[$i] -ne $merged[$i]) {
            throw ("Verifikasi gagal pada offset 0x{0:X}: terbaca 0x{1:X2}, harus 0x{2:X2}" -f $i, $verifyHead[$i], $merged[$i])
        }
    }
    $verifyFip = [RawDiskHelper]::ReadAt($hDisk, 0xC200, 512)
    for ($i = 0; $i -lt 16; $i++) {
        if ($verifyFip[$i] -ne $merged[0xC200 + $i]) {
            throw ("Verifikasi FIP gagal pada offset 0x{0:X}: terbaca 0x{1:X2}, harus 0x{2:X2}" -f (0xC200 + $i), $verifyFip[$i], $merged[0xC200 + $i])
        }
    }
    Write-Host "[OK] Verifikasi read-back byte-for-byte LOLOS (MBR 55 AA utuh, BL2 di 0x200, FIP ToC di 0xC200)!" -ForegroundColor Green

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
}

Write-Host ""
Write-Host "==========================================================" -ForegroundColor Green
Write-Host " SUCCESS! Bootloader S905X berhasil disuntik ke MicroSD." -ForegroundColor Green
Write-Host " Lakukan Safely Eject drive ${DriveLetter}: lalu pasang ke STB B860H." -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green
