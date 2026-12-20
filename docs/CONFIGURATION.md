# Configuration

The profile works with built-in defaults and intentionally has no mandatory configuration file. Options below are environment variables/preferences read at runtime.

## Environment variables

| Variable | Used by | Purpose |
|---|---|---|
| `N13AU_AUDIT_ROOT` | `N13.AppUninstaller` (`00-core.ps1`) | Override the audit/quarantine/backup/cache root. Default: `$HOME\Documents\PowerShell\UninstallAudit`. Recommended for a Git working tree: `%LOCALAPPDATA%\N13\AppUninstaller\Audit`. Read when the module is first imported. |
| `N13_VSCODE_EXE` | `Get-VsCodeExecutable` (`vsc`, `vsf`) | Explicit `Code.exe` path, checked before auto-detection. |
| `N13_DOWNLOAD_SCRIPT` | `N13-Download` (`startup.ps1`) | Path to the user's downloader script; required to use the command (no machine-specific default). |
| `N13_HACK_SCRIPT` | `N13-Hack` (`startup.ps1`) | Path to the user's script; required to use the command. |
| `N13_ROZE_SCRIPT` | `roze` (`startup.ps1`) | Path to the user's script; required to use the command. |
| `EDITOR` | `edit-profile` | Editor command (arguments separated by the first whitespace); defaults to `notepad.exe`. |
| `VIRTUAL_ENV` | `prompt` | Shows the active Python virtualenv name. |
| `N13_CDRIVE_ELEVATED` | `N13.CDriveManager` elevation helper | Internal recursion guard for elevated child processes. |
| `N13_NETPRI_BACKUP_DIR` | `netpri` (`network-priority.ps1`) | Override directory for metric backups (default `%LOCALAPPDATA%\N13\NetPriority`). |

## Preferences and shell settings

- `$PSDefaultParameterValues['Out-File:Encoding']`: added only when missing (`utf8NoBOM` on PowerShell 7, `utf8` on 5.1). Existing entries are preserved.
- Console/output encoding: set to UTF-8 (no BOM) when not already code page 65001.
- PSReadLine (interactive console only): EditMode Windows, BellStyle None, HistorySearchCursorMovesToEnd, HistoryAndPlugin predictions, InlineView (ListView via F2), token colours, Tab=MenuComplete, history arrows, Persian punctuation `،؛؟` appended to `WordDelimiters`.
- Banner/greeting: shown only in interactive console sessions (`ConsoleHost` with redirected stdin/stdout false). Non-interactive `pwsh -Command` runs stay silent.

## Smart-CD (`Modules\smart-cd.ps1`)

In-memory `$script:SmartCdSettings` (edit before `reload` if desired): `Enabled`, `CacheTtlHours` (6), `MaxResults` (15), `RootsOverride`, `ExcludeNames`, `ExtraRoots` (session-only; use `Add-SmartCdRoot`). Cache/usage/log files live under `%LOCALAPPDATA%\N13\SmartCd\`.

## N13.CDriveManager

- Reports/logs: `%LOCALAPPDATA%\N13\CDriveManager\Reports` and `\Logs`.
- Cleaner definitions are declarative files in `Modules\N13.CDriveManager\Cleaners\*.ps1`; all deletions are checked by `Core\SafetyGuard.ps1` and classified by `Core\FileClassifier.ps1`.
- `Clear-CDriveSpace` supports `-DryRun` and `-WhatIf` for non-destructive previews.

## AppUninstaller

- Default config in `Modules\AppUninstaller\00-core.ps1` (`$global:__N13AU.Config`): inventory TTL 120 s, winget cache 24 h, process timeout 30 min, quarantine limit 5 GB, audit file limit 25 MB, registry search 30 s.
- `-AllowUntrustedUninstaller`, `-AllowScriptUninstaller`, `-AllowDriverRemoval`, `-AllowProvisionedRemoval` are explicit opt-ins for risky categories.
- `Restore-AURemoval -WhatIf` previews restore actions.

## Network reset

- Backups/logs: `%LOCALAPPDATA%\N13NetReset\NetworkReset_Backup_<timestamp>\`.
- Preserved adapters/patterns are defined in `Modules\network-reset.ps1` (`$script:NetResetPreservePattern`) — virtual/VPN/hypervisor adapters are never disabled.

## Network priority (`netpri`)

- Metric backups: `%LOCALAPPDATA%\N13\NetPriority\metric-backup-<timestamp>-<id>.json` (override with `N13_NETPRI_BACKUP_DIR`). Backups contain `InterfaceGuid`, `InterfaceAlias`, `OldMetric`, `NewMetric`, `CreatedUtc` and a SHA-256 checksum.
- `netpri -Restore` restores only adapters still carrying the metric netpri applied; missing adapters and independently changed metrics are skipped and reported.

## Profile backups

    Default location: `%LOCALAPPDATA%\N13\PowerShellPrivate\Backups\ProfileBackups\profile-<timestamp>-<id>\` (contains the profile, all runtime modules and `manifest.json`; override with `-BackupRoot`). `Restore-ProfileBackup` verifies hashes and saves replaced files under `pre-restore-<timestamp>` in the backup root. Installer pre-install/uninstall backups default to `%LOCALAPPDATA%\N13\PowerShellPrivate\Backups\Install` (`-BackupRoot` override).

## Search & smart-cd

- `Find-File`/`Find-Text`/`Find-Large`/`Find-Old` prune excluded directories (`node_modules`, `.git`, `bin`, `obj`, etc. for Find-File/Text) before descending, skip reparse points and hidden entries, and ignore access-denied folders. Ctrl+C stops a scan.
- `smart-cd` uses the same pruning approach; its settings remain in `Modules\smart-cd.ps1` (`$script:SmartCdSettings`).

## Machine-specific startup commands

`N13-Download`, `N13-Hack`, `roze` and `local` reference user-specific scripts/tools and are intentionally not portable. Configure `N13_DOWNLOAD_SCRIPT`, `N13_HACK_SCRIPT`, `N13_ROZE_SCRIPT` environment variables; the commands fail with a clear message when unset or missing. `local` looks for LocalSend under `%LOCALAPPDATA%\Programs\LocalSend`.
