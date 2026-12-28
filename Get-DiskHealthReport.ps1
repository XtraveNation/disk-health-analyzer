# Disk Health Analyzer
# Read-only Windows disk health report. It never writes to, repairs, formats or
# partitions any disk. It only reads disk status, volume dirty flags, Windows
# event log storage errors, and runs `chkdsk` in read-only mode (no /f, no /r).
#
# Usage (PowerShell, no admin needed for most checks):
#   .\Get-DiskHealthReport.ps1
#   .\Get-DiskHealthReport.ps1 -Days 30 -SkipChkdsk -OutputPath .\reports

[CmdletBinding()]
param(
    [int]$Days = 30,
    [string]$OutputPath = (Join-Path $PSScriptRoot 'reports'),
    [switch]$SkipChkdsk
)

$ErrorActionPreference = 'Continue'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$lines = New-Object System.Collections.Generic.List[string]
$findings = New-Object System.Collections.Generic.List[object]

function Add-Line([string]$text = '') { $lines.Add($text) | Out-Null }

function Add-Finding([string]$severity, [string]$message) {
    $findings.Add([pscustomobject]@{ Severity = $severity; Message = $message }) | Out-Null
}

Add-Line "Disk Health Report - $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Add-Line "Computer: $env:COMPUTERNAME   Window: last $Days days"
Add-Line ('=' * 70)

# 1. Physical and logical disks
$disks = Get-Disk -ErrorAction SilentlyContinue
Add-Line ''
Add-Line 'DISKS'
Add-Line ('-' * 70)
foreach ($d in $disks) {
    $sizeGB = [math]::Round($d.Size / 1GB, 1)
    Add-Line ("Disk {0}: {1} | {2} | {3} GB | Bus {4} | {5} | Health {6} | Status {7}" -f `
        $d.Number, $d.FriendlyName, $d.PartitionStyle, $sizeGB, $d.BusType, $d.Size, $d.HealthStatus, $d.OperationalStatus)
    if ($d.HealthStatus -ne 'Healthy') {
        Add-Finding 'CRITICAL' "Disk $($d.Number) ($($d.FriendlyName)) reports health '$($d.HealthStatus)'."
    }
    if ($d.OperationalStatus -ne 'Online') {
        Add-Finding 'WARNING' "Disk $($d.Number) ($($d.FriendlyName)) is '$($d.OperationalStatus)'."
    }
}

# 2. Drives Windows sees with no media (e.g. enclosure connected, drive dead)
$drives = Get-CimInstance Win32_DiskDrive -ErrorAction SilentlyContinue
foreach ($dd in $drives) {
    if ($dd.MediaLoaded -eq $false -or $dd.Size -eq 0 -or $null -eq $dd.Size) {
        Add-Line ("NO MEDIA: {0} (index {1}) reports no capacity." -f $dd.Model.Trim(), $dd.Index)
        Add-Finding 'WARNING' "$($dd.Model.Trim()) (index $($dd.Index)) shows no media or 0 bytes. Possible power, cable or drive failure."
    }
}

# 3. Volumes, dirty flags, and read-only file system checks
$volumes = Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter }
Add-Line ''
Add-Line 'VOLUMES'
Add-Line ('-' * 70)
foreach ($v in $volumes) {
    $letter = $v.DriveLetter
    $dirty = (& fsutil dirty query "$($letter):") 2>$null | Out-String
    $isDirty = $dirty -match 'is Dirty'
    $sizeGB = [math]::Round($v.Size / 1GB, 1)
    $freeGB = [math]::Round($v.SizeRemaining / 1GB, 1)
    Add-Line ("{0}: {1} | {2} | {3} GB ({4} GB free) | Health {5} | {6}" -f `
        $letter, $v.FileSystemLabel, $v.FileSystem, $sizeGB, $freeGB, $v.HealthStatus, $(if ($isDirty) { 'DIRTY' } else { 'clean' }))

    if ($v.HealthStatus -ne 'Healthy') {
        Add-Finding 'WARNING' "Volume $($letter): reports health '$($v.HealthStatus)' ($($v.OperationalStatus))."
    }
    if ($isDirty) {
        Add-Finding 'WARNING' "Volume $($letter): dirty flag is set. The file system was not shut down cleanly. Back up before running chkdsk /f."
    }
    if (-not $SkipChkdsk) {
        # Read-only scan: no /f or /r, so nothing on the disk is changed.
        $scan = (& chkdsk "$($letter):") 2>&1 | Out-String
        if ($scan -match 'Access Denied|sufficient privileges|elevated mode') {
            # chkdsk refuses to run without administrator rights. That is not a disk problem.
            Add-Line '   chkdsk (read-only): skipped, needs an elevated (Administrator) PowerShell'
            $script:chkdskSkipped = $true
        } else {
            $bad = if ($scan -match '([\d,]+)\s*KB in bad sectors') { $Matches[1] -replace ',', '' } else { '?' }
            $verdict = if ($scan -match 'found no problems') { 'no problems' } else { 'problems reported' }
            Add-Line "   chkdsk (read-only): $verdict; bad sectors: $bad KB"
            if ($verdict -ne 'no problems') {
                Add-Finding 'WARNING' "chkdsk (read-only) reports problems on $($letter):. Review the output before any repair."
            }
        }
    }
}

# 4. Storage hardware errors in the System event log.
# Filter by disk and storage drivers too: event IDs 7, 11, 51 and 153 are also
# used by unrelated components (e.g. Hyper-V, file system filters).
$since = (Get-Date).AddDays(-$Days)
$storageIds = 7, 11, 51, 153, 154
$storageProviders = 'disk', 'Disk', 'storahci', 'stornvme', 'USBSTOR', 'uaspstor', 'iaStorAC', 'iaStorVD', 'volmgr', 'partmgr'
$events = Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = $storageIds; ProviderName = $storageProviders; StartTime = $since } -ErrorAction SilentlyContinue
Add-Line ''
Add-Line "STORAGE ERRORS (last $Days days)"
Add-Line ('-' * 70)
if (-not $events) {
    Add-Line 'None found.'
} else {
    $events | Group-Object Id | ForEach-Object {
        Add-Line ("Event {0}: {1} occurrence(s)" -f $_.Name, $_.Count)
    }
    $recent = $events | Sort-Object TimeCreated -Descending | Select-Object -First 1
    Add-Line ("Most recent: {0}" -f $recent.TimeCreated)
    Add-Finding 'CRITICAL' "$($events.Count) storage hardware error event(s) in the last $Days days. Latest: $($recent.TimeCreated)."
}

# 5. Summary and verdict
Add-Line ''
Add-Line 'SUMMARY'
Add-Line ('=' * 70)
if ($findings.Count -eq 0) {
    Add-Line 'No problems found in the checks that ran. Keep regular backups.'
} else {
    foreach ($f in $findings) { Add-Line ("[{0}] {1}" -f $f.Severity, $f.Message) }
}
if ($script:chkdskSkipped) {
    Add-Line 'Some read-only chkdsk scans were skipped. Run this script in an elevated (Administrator) PowerShell for a complete check.'
}
Add-Line ''
Add-Line 'Note: this tool cannot read SMART data through every USB enclosure.'
Add-Line 'For SMART, use CrystalDiskInfo or your drive vendor''s diagnostic tool.'

# Write the report and print it
New-Item -ItemType Directory -Force -Path $OutputPath | Out-Null
$reportFile = Join-Path $OutputPath "DiskHealth-$stamp.txt"
$lines | Set-Content -Path $reportFile -Encoding UTF8
$lines | ForEach-Object { Write-Output $_ }
Write-Output ''
Write-Output "Report saved to: $reportFile"

# Exit 0 on success. Native commands above (fsutil, chkdsk) set $LASTEXITCODE,
# which would otherwise leak out as a failure code.
$global:LASTEXITCODE = 0
exit 0
