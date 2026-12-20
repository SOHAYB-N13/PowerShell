# Architecture Overview

## Entry point

`Microsoft.PowerShell_profile.ps1` is a lightweight loader:

1. Sets `$global:N13ProfileRoot` and detects interactive console mode (`$script:N13InteractiveConsole`).
2. Dot-sources 20 topic modules from `Modules\` with per-file existence checks and warnings for missing files.
3. Sets the `python` alias (per-user Python 3.12 if present, else `python.exe` on PATH).
4. In interactive sessions only: refines PSReadLine predictions (InlineView, F2 toggle, RightArrow accept, gray inline colour) and Persian word delimiters.
5. Forces UTF-8 console/output encoding (all sessions).
6. Defines `get-largest` inline (read-only directory size analysis).

## Installation and update flow

- `install.ps1` (repository root) is the public one-command bootstrap: preflight (OS, architecture, shell, network) -> resolve stable release/commit SHA -> download and validate archive -> ensure PowerShell 7.2+ (install official portable PowerShell 7 if missing, then relaunch with loop guard) -> invoke `tools\Install-Profile.ps1` from the validated archive -> summarize.
- `tools\Install-Profile.ps1` owns transactional file installation: backup differing files under `%LOCALAPPDATA%\N13\PowerShellPrivate\Backups\Install`, copy the profile entry point + runtime modules + module folders, write `.n13-profile-manifest.json` (`version`, `sourceCommit`, SHA-256 per file), verify hashes and profile load in fresh `pwsh`, and roll back on failure.
- `tools\Uninstall-Profile.ps1` reads the manifest, validates paths, moves only managed files to an uninstall backup, restores matching files from the latest pre-install backup, cleans only empty managed directories and rolls back on failure. `uninstall.ps1` adds one-command resolution, explicit confirmation and summary output.
- `VERSION` is the single project version source consumed by the installer. `tests\Bootstrap.Tests.ps1` and `tests\Test-BootstrapCI.ps1` cover the bootstrap without touching a real user profile.

## Modules

| File | Responsibility | Load behavior |
|---|---|---|
| `console.ps1` | Banner, prompt, PSReadLine options/key handlers, `$PSStyle`, aliases | Loaded at startup; interactive-only PSReadLine work |
| `navigation.ps1` | Directory shortcuts | Startup (definitions only) |
| `smart-cd.ps1` | Smart cd/index/usage/picker with PS7 parallel scan and PS5.1 fallback | Startup (definitions/state only) |
| `files.ps1`, `search.ps1`, `git.ps1`, `clipboard.ps1`, `utilities.ps1`, `crypto.ps1`, `system.ps1`, `network.ps1`, `help.ps1` | Command definitions | Startup (definitions only) |
| `network-reset.ps1` | `netreset`, `netreset-restore` + private helpers | Startup (definitions only, ~20 ms) |
| `network-priority.ps1`, `ram-tools.ps1`, `profile.ps1`, `startup.ps1`, `timer.ps1` | Priorities, RAM info/GC, reload/backups, startup commands, countdown | Startup (definitions only) |
| `cleanup.ps1` | Lazy proxy functions for `N13.CDriveManager` | Startup; real module imported on first command |
| `admin.ps1` | `sudo`, `sudo-admin` | Startup; AppUninstaller no longer loaded here |
| `N13.CDriveManager\` (module 2.0) | Declarative cleaners, scanner, classifier, centralized safety guard, cleanup engine, reports, tests | Imported on first proxy call |
| `N13.AppUninstaller\` (module 3.0) | Wraps `AppUninstaller\*.ps1` engine in module scope; exports 7 public commands + `appdetails` alias | Auto-loaded by PowerShell on first public command |
| `AppUninstaller\*.ps1` | Engine: discovery, planning, native uninstall, quarantine, registry backup, verification, reports, UI | Loaded by `N13.AppUninstaller` on demand |
| `app-uninstaller.ps1` | Compatibility loader importing `N13.AppUninstaller` globally | Only used by legacy harnesses/tests |

## Lazy loading

- `N13.CDriveManager`: `cleanup.ps1` defines lightweight proxy functions for all 18 exported commands. Each proxy calls `Initialize-N13CDriveManager` (imports the manifest globally once) and forwards `@PSBoundParameters` to the module-qualified command.
- `N13.AppUninstaller`: lives in `Modules\N13.AppUninstaller`, which is on the normal PSModulePath (`Documents\PowerShell\Modules`). PowerShell auto-loads it on first use of `apps`, `appinfo`, `appscan`, `rmapp`, `appaudit`, `Get-InstalledApps`, `Restore-AURemoval` or `appdetails`.
- No heavy C# `Add-Type` compilation happens at startup; AppUninstaller compiles native helpers on first use.

## Safety model

- **N13.CDriveManager:** every deletion passes `Test-N13DeletionAllowed` (canonical C: path, protected patterns, category anchor regex, classifier agreement, reparse-chain rejection, lock check, age window). Cleaners are declarative; deletion logic exists only in `CleanupEngine.ps1`.
- **rmrf:** `Resolve-N13DeleteTarget` (wildcard/drive-relative rejection, provider-path resolution) + `Get-N13DeleteRefusalReason` (system roots, profile root/ancestors, other user profiles, personal folders, AppData containers) + `ShouldProcess` + `-LiteralPath`.
- **netreset:** backup before changes; typed confirmation via `ShouldProcess`; remote-session refusal; Hiddify-aware proxy preservation; DNS mode tracking; no route deletion.
- **AppUninstaller:** plan/dry-run by default preview, elevation required for removal, restore point, registry exports before deletion, quarantine instead of permanent delete by default, protected/shared/user-data guards, verification and reports.

## Reload semantics

`reload` dot-sources `$PROFILE` and then promotes functions/aliases from the reload function's local scope to global scope (skipping module-provided functions), so updated definitions take effect in the current session.

- `N13.CDriveManager` is imported lazily by the proxies in `Modules\cleanup.ps1`; `Modules\elevation.ps1` provides `Get-N13ElevationPayload` / `Start-N13ElevatedPowerShell` (`-EncodedCommand`, no string `-Command`, supports `-WhatIf`), used by `netpri`.
- Search (`Modules\search.ps1`) and smart-cd use pruned directory walkers (`Get-N13PrunedFiles`, inline walker in `Build-FolderIndex`) that skip excluded directories before descending, skip reparse points, and tolerate access denied.
- `Modules\profile.ps1` owns `reload`, `edit-profile`, `backup-profile` (profile + runtime modules + SHA-256 manifest) and `Restore-ProfileBackup` (verify-before-write, pre-restore backup).
- `netpri` stores checksummed metric backups and restores only metrics it can prove it changed (by `InterfaceGuid` + expected current metric).
- After loading, the main profile removes loader-only global variables; loose topic modules are still dot-sourced to preserve command compatibility.

## Startup measurement

See `tests\Measure-Startup.ps1` and `docs\TESTING.md`. Lazy loading and interactive-only UI reduced non-interactive startup overhead from ~1.15 s to ~0.30 s (measured on the audit machine).
