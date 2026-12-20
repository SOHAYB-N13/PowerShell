# N13.CDriveManager 2.0

Safe, modular C: drive storage analysis and cleanup.

- Imported lazily by `Modules\cleanup.ps1` proxy functions (`Clear-CDriveSpace`, `Get-N13CDriveInfo`, ...).
- Cleaner definitions live in `Cleaners\*.ps1` and register declaratively via `Register-N13Cleaner`.
- Every file deletion is authorized by `Core\SafetyGuard.ps1` (`Test-N13DeletionAllowed`) using canonical C: paths, protected patterns, category anchors, classifier agreement, reparse-chain checks, lock checks and age windows.
- Cleaners include UserTemp, WindowsTemp, BrowserCache, ShaderCache, ThumbnailCache, ApplicationCache, DevCache, Prefetch, ErrorReports, OldLogs, CrashDumps, WindowsUpdateCache, DeliveryOptimization, RecycleBin (C: only through `Clear-RecycleBin`) and WinSxS (DISM StartComponentCleanup only, never `/ResetBase`).
- `Clear-CDriveSpace -Mode Audit` is read-only; `-DryRun`/`-WhatIf` previews cleanup; `-Yes` skips prompts; admin-only categories are skipped when not elevated.
- Reports and logs: `%LOCALAPPDATA%\N13\CDriveManager`.
- ApplicationCache also classifies Steam `htmlcache` and Epic Games `webcache`. DevCache ignores package caches configured on drives other than C:.

## Tests

```powershell
pwsh -NoLogo -NoProfile -File .\Tests\Run-N13Tests.ps1
```

The suite uses disposable sandboxes in `%TEMP%` and currently passes 109/109 assertions on PowerShell 7.6.11.
