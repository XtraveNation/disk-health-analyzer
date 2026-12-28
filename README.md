# Disk Health Analyzer

A read-only Windows PowerShell tool that tells you whether an external or internal drive is healthy, and what to do next.

It checks:

- **Disk status**: health and online state from Windows storage.
- **Drives with no media**: enclosures that connect but report 0 bytes, which often means a dead drive or a power or cable fault.
- **Volumes**: health, free space, and the dirty flag (a sign the drive was disconnected mid-write).
- **Read-only file system scan**: runs `chkdsk` without `/f` or `/r`, so nothing is repaired or written.
- **Storage errors**: counts disk hardware events (IDs 7, 11, 51, 153, 154) in the System event log.

It does **not** repair, format, partition, or write to any disk. It does not read SMART data through every USB enclosure. For SMART, use CrystalDiskInfo or your drive vendor's diagnostic tool.

## Requirements

- Windows 10 or 11
- PowerShell 5.1 or later (PowerShell 7 works too)
- Administrator rights are not required for most checks. Some event log reads may need them.

## Usage

```powershell
.\Get-DiskHealthReport.ps1
```

Options:

| Parameter     | Default        | Purpose                                                        |
|---------------|----------------|----------------------------------------------------------------|
| `-Days`       | `30`           | How far back to search the event log for storage errors.       |
| `-OutputPath` | `.\reports`    | Folder where the text report is saved.                         |
| `-SkipChkdsk` | off            | Skip the read-only `chkdsk` scan (faster on large volumes).    |

Each run prints the report and saves it as `reports\DiskHealth-<timestamp>.txt`.

## Reading the result

- **CRITICAL**: the drive is failing or Windows reports hardware errors. Stop writing to it, copy off anything you need, and plan a replacement.
- **WARNING**: something needs attention, such as a dirty volume, no media, or a read-only `chkdsk` finding. Back up first, then investigate before any repair.
- **No problems found**: keep regular backups anyway. A clean report today doesn't guarantee tomorrow.

Before running `chkdsk /f` or any repair tool, back up the drive's contents first.

## Safety

The script only reads. Output goes to the `reports` folder, which is ignored by git.

