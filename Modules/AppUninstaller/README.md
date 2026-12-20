# N13 Deep Application Uninstaller

Modular replacement for the old in-profile App Manager. It keeps the `apps` and
`rmapp` commands, and adds discovery, forensic planning, verified cleanup and
auditable reports.

Nothing in this folder scans the system while the profile loads. Only function
definitions are dot-sourced; every inventory, registry walk and process query
happens when you call a command.

## Commands

| Command | Purpose |
| --- | --- |
| `apps [search]` | Multi-source inventory: HKLM/HKCU 64-bit, WOW6432Node, MSI, AppX/MSIX, winget (optional), Chocolatey, Scoop, portable. Duplicates are merged and confidence is shown. |
| `appinfo <id\|name> [-Scan]` | Full record: every registration, evidence, install location, native uninstaller, trust decision, components, optional residual scan. |
| `appscan <id\|name> [-Clean]` | Read-only residual scan (files, registry references, services, tasks, startup, firewall, env, drivers). `-Clean` runs the staged cleanup only. |
| `rmapp <id\|name>` | Staged deep removal with confirmations, restore point, registry exports, quarantine, verification and reports. |
| `appaudit [-Last N] [-Show\|-Open\|-Json]` | Previous sessions and their Markdown/JSON reports. |
| `Restore-AURemoval [-Last\|-SessionPath]` | Puts quarantined files back and imports registry backups. |
| `Get-InstalledApps` | Original command, now backed by the multi-source inventory. |

`rmapp` options: `-Plan`/`-WhatIf` (read-only), `-Deep`, `-Standard`,
`-ResidualOnly`, `-Yes`/`-Force`, `-SkipNative`, `-NoRestorePoint`,
`-AllowDriverRemoval`, `-AllowUntrustedUninstaller`, `-AllowScriptUninstaller`,
`-AllowProvisionedRemoval`, `-IncludeAllUsers`, `-TimeoutMinutes`.

## Removal pipeline

1. Resolve the target and merge every registration of the same product.
2. Stage 1 – native uninstaller (MSI, EXE, AppX, winget/choco/scoop where known),
   with trust checks: path inside the installation root, signature, publisher.
   Script-based uninstallers (`powershell`, `cmd`, `msiexec /qb` wrappers) need
   an explicit flag.
3. Lock detection through Restart Manager; blocking processes are named and can
   be stopped after confirmation. Unremovable locked files are reported, not
   forced.
4. Registry cleanup: export first, then delete only approved categories
   (uninstall entry, App Paths, package state, vendor key with enough depth,
   startup values individually). Containers, hives, `Software`, `Classes` and
   `Run` keys are never deleted.
5. File cleanup: installation roots, shortcuts whose target belongs to the app,
   caches, logs and leftovers with proof. Files are moved to quarantine when
   possible, deleted only inside verified boundaries.
6. Components: services, drivers (opt-in), scheduled tasks, startup entries,
   firewall rules, environment variables, COM/file associations.
7. Independent residual scan and verification score.
8. Reports: `report.md`, `audit.json`, `manifest.json`, `plan.json`,
   `restore.ps1`, `registry-backups\`, `quarantine\` in
   `~\Documents\PowerShell\UninstallAudit\<timestamp>_<app>_<id>`.

## Safety rules

- Never uses `Win32_Product`.
- No disk-wide scanning; only known install, user-data and shortcut roots.
- Windows components, shared runtimes, VC++/.NET redistributables and shared
  vendor directories are refused.
- Personal data (Documents, Desktop, Downloads, Pictures, Videos, Music,
  OneDrive), other user profiles, and folders containing user documents are
  protected.
- Junctions and symbolic links are detected; recursive deletion never follows
  them.
- Every deletion is checked again immediately before it happens.
- Destructive work requires an elevated session; `-Plan` does not.
- Unknown or ambiguous components are listed for manual review instead of being
  deleted.

## Tests

```powershell
pwsh -NoLogo -File .\Scripts\Test-AppUninstaller.ps1
```

The suite creates disposable fixtures in `%TEMP%`, writes them to HKCU registry
views, redirects audit output to a temporary root and cleans up afterwards. It
covers discovery, merging, 32/64-bit views, MSI, AppX, protected paths, shared
components, junctions, registry backup/restore, planning, dry-run, elevation
refusal, cancellation, quarantine, locked files, reports and profile
preservation.
