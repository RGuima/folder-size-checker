# Folder Size Checker

A small Windows desktop app for checking how much disk space a folder (or an
entire drive) is using, with an expandable tree so you can drill into
subfolders to see where the space is going.

No installation required — it runs on plain Windows PowerShell + WinForms,
both of which ship with Windows.

## Features

- Point it at any folder or drive (e.g. `C:\` or `D:\Projects`) and see its
  total size.
- Expand any folder in the tree to lazily compute and show its immediate
  subfolders' sizes — each one is calculated in the background so the UI
  never freezes, even on huge drives.
- Loose files directly inside a folder (not in any subfolder) are shown as
  an aggregate `(files in this folder)` line.
- **Threshold filter**: set "Ignore folders smaller than" (default 400 MB)
  to collapse every subfolder below that size into a single
  `Remaining Folders - <total>` line, so small folders don't clutter the
  view. Applies to folders you expand from that point on.
- **Refresh**: re-scans the current root folder while keeping the tree's
  expanded state, as far as those folders still exist, so you don't lose
  your place after making changes on disk.
- Sizes are formatted in B / KB / MB / GB automatically.

## How to run it

1. Download or clone this repository.
2. Double-click **`Run.bat`**.

That's it — no Python, no Node, no installer. `Run.bat` just launches
`FolderSizeChecker.ps1` with PowerShell.

### Alternative: run it directly from a terminal

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\FolderSizeChecker.ps1
```

(`-ExecutionPolicy Bypass` is only needed if your system's default PowerShell
execution policy blocks running local `.ps1` scripts; it does not change any
system-wide setting.)

## Requirements

- Windows with Windows PowerShell 5.1 (pre-installed on Windows 10/11).
- No other dependencies.
