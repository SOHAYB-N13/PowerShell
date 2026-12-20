# Command Reference

> Destructive commands require confirmation and support `-WhatIf` where noted. Use `qa` in the shell for the short built-in help.

## Navigation

| Command | Description |
|---|---|
| `..`, `...`, `....`, `.....`, `~`, `-` | Navigate up / home / previous location |
| `docs`, `downloads`, `desktop`, `projects` | Jump to common folders |
| `cd <path>` / `cd -Refresh` | Normal `Set-Location` first; otherwise smart folder search; `-Refresh` rebuilds the index |
| `cdf`, `jump`, `goto <query>` | Smart folder search variants (`jump` without arguments opens the picker) |
| `Add-SmartCdRoot <path>` | Add a search root for the current session |
| `get-largest [-Path <dir>] [-Top <n>]` | Read-only recursive size report for immediate subdirectories |

## Files and search

| Command | Description |
|---|---|
| `ll [-Filter] [-a] [-l]`, `la`, `lt`, `lsize` | Listing helpers |
| `mkcd <dir>`, `touch <file>`, `cpdir <src> <dst>`, `mvdir <src> <dst>`, `tree [path] [depth] [-a]` | File/directory utilities |
| `rmrf <path> [-WhatIf] [-Confirm]` | Validated recursive delete. Refuses wildcards, reparse points, drive roots, Windows/Program Files/ProgramData, profile root/ancestors, other user profiles, personal folders and AppData container roots. |
| `clean-temp [-Path <dir[]>] [-OlderThanDays 7] [-WhatIf]` | Deletes only files older than the window; reports real count/bytes; deduplicates paths |
| `x <archive[]> [-p <password>] [-o <dest>]` | WinRAR extraction (requires WinRAR). For security the `-p` value is **not** passed on the command line; plain `-p` makes WinRAR prompt interactively. The password value argument is ignored with a warning. |
| `zip <path> [-output <file.zip>]` | Create zip archive |
| `Compare-Files <file1> <file2>` | SHA-256 comparison |
| `Find-File <pattern> [-path] [-exact] [-i]` | Filename search (exclusion dirs escaped properly) |
| `Find-Text <pattern> [-path] [-ext]` | Content search (validates regex) |
| `Find-Large [minMB] [-path]`, `Find-Old [days] [-path]` | Large/old file reports |

## Git shortcuts

`gs`, `ga [file]`, `gc <msg>`, `gca [msg]`, `gp`, `gpl`, `gplr`, `glog`, `gdiff`, `gdiffc`, `gclone <url>`, `gco <branch>`, `gcb <branch>`, `gbr`, `gfetch`, `gstash`, `gstashp`, `gmerge <branch>`, `gac <msg>`.

Confirmed with `-WhatIf`/`-Confirm`: `gpf` (force push), `gundo` (soft reset HEAD~1), `gclean` (git clean -fd).

## System

`disk`, `drive <letter>`, `sysinfo`, `top [-refresh 2] [-count 15] [-Samples 10] [-Continuous]`, `plist [name]`, `pinfo <name>`, `myip` (HTTPS), `which <command>` (alias/function/cmdlet/app).

- `top`: computes real CPU utilization (%) from two process CPU-time samples over the refresh window (delta CPU seconds / (elapsed × logical CPUs) × 100); skips processes that exited or whose PID was reused; defaults to 10 samples (bounded). Use `-Continuous` for until-Ctrl+C behavior.
- `pkill <exact-name> [-WhatIf] [-Confirm]`: rejects wildcards, protects the current shell and core OS processes.
- `s -on` / `s -off`: set/clear Safe Mode boot flag and restart (admin). Uses `Win32_ComputerSystem.BootupState` for running-mode detection.

## Network

`ports [-a]`, `ping-test [host] [count]`, `speedtest [-WhatIf]`, `test-internet`, `netrestart [adapter] [-WhatIf]`, `E-Net` / `D-Net [-Name Ethernet] [-WhatIf]`.

`netpri [-Restore] [-BackupPath <file>] [-WhatIf]`:
- interactive mode plans metric changes, requests confirmation and saves a checksummed backup under `%LOCALAPPDATA%\N13\NetPriority\metric-backup-*.json` (override with `N13_NETPRI_BACKUP_DIR`) before applying;
- `netpri -Restore` (latest backup) or `-BackupPath` verifies the backup checksum, identifies adapters by `InterfaceGuid`, restores only interfaces whose current metric still equals the value netpri applied, and skips missing adapters or metrics changed by someone else (`-WhatIf` previews);
- self-elevates via the shared encoded-command helper when needed (skipped for `-WhatIf`).

### netreset

```text
netreset [-Diagnostics] [-WhatIf] [-ResetOnly] [-Optimize] [-ResetFirewall]
         [-SkipAdapterRestart] [-AllowRemoteSession] [-RestartComputer <bool>] [-Reboot]
```

- Requires Administrator (self-elevates). `-Diagnostics` is read-only and needs no admin.
- Refuses RDP/SSH sessions unless `-AllowRemoteSession` (adapter restart auto-skipped).
- Confirms before changing anything (`-Confirm:$false` bypasses for deliberate unattended use).
- Creates a timestamped backup under `%LOCALAPPDATA%\N13NetReset\NetworkReset_Backup_*` before changes; DNS backups distinguish static vs DHCP DNS (`dns_static.json`).
- When Hiddify or a loopback proxy is active, both WinINET and WinHTTP proxy settings are preserved.

`netreset-restore [-BackupPath <dir>]`: restores firewall policy, WinINET proxy, WinHTTP proxy (from IE settings), Hosts and static DNS only; DHCP DNS rows are reset to automatic.

## Clipboard and utilities

`clip-copy <text>`, `clip-paste`, `clip-file <file>`, `weather [city]`, `qr <text>`, `shorten-url <url>`, `calc <expr>`, `base64-encode/decode`, `url-encode/decode`, `hash <file> [-algorithm]`, `now`, `today`, `timestamp`, `gen-password [-length] [-special] [-NoClipboard]`, `gen-ssh-key [name] [-WhatIf]`, `note <text>`, `notes`, `coin`, `roll`, `count-lines [-path] [-ext]`, `vsc <path>`, `vsf [folder]`.

## Encryption

| Command | Description |
|---|---|
| `enc <path> [-Recurse] [-DeleteOriginal] [-OutDir]` | PBKDF2-SHA256 (150k) + AES-256-CBC + HMAC-SHA256; output header `N13ENC2` |
| `dec <path> [-DeleteEncrypted] [-OutDir]` | Decrypts v2 authenticated files and legacy v1 files; reports authentication failures clearly |
| `keygen [output.json] [-NoClipboard] [-WhatIf]` | Random AES-256 key/IV; plaintext JSON only when a path is supplied |

## Cleanup and RAM

- `Clear-CDriveSpace` (`N13.CDriveManager`, lazy-loaded): `-Mode Menu|Quick|Deep|Audit`, `-Categories`, `-ShowReport`, `-Yes`, `-DryRun`, `-IncludeDuplicates`, `-NoElevate`, `-WhatIf`. Use `-Mode Audit` for a read-only full storage audit. Also exported: `Get-N13CDriveInfo`, `Get-N13CleanupCandidate`, `Show-N13Report`, `Invoke-N13Cleanup`, `Get-N13StorageAudit`, `Get-N13LatestReport`, `Get-N13ScanSummary`, `Find-N13DuplicateFiles`, `Format-Size`, `Get-FolderSize`, `Clean-UserTemp`, `Clean-WindowsTemp`, `Clean-Prefetch`, `Clean-ErrorLogs`, `Clean-WinSxS`, `Clean-BrowserCache`, `Clean-RecycleBin`.
- `raminfo`: memory usage in MB.
- `ramcl [-WhatIf]`: safe .NET GC housekeeping and measured free-memory change in MB (no P/Invoke working-set trimming).

## Application uninstaller (PowerShell 7, auto-loaded)

`apps [search] [-Details] [-All] [-IncludeWinget] [-IncludePortable] [-Refresh] [-Json] [-PassThru] [-HideProtected] [-Top]`, `Get-InstalledApps`, `appinfo <id|name> [-Scan] [-Json] [-Refresh]`, `appdetails` (alias), `appscan <id|name> [-Clean] [-Refresh] [-IncludeAllUsers]`, `rmapp <id|name> [-Plan] [-Deep|-Standard|-ResidualOnly] [-Yes] [-Force] [-SkipNative] [-NoRestorePoint] ... [-WhatIf]`, `appaudit [-Last N] [-Show] [-Open] [-Json]`, `Restore-AURemoval [-Last] [-SessionPath] [-WhatIf]`.

Audit data location: `$HOME\Documents\PowerShell\UninstallAudit` by default, override with `N13AU_AUDIT_ROOT`. Never commit it.

## Profile and startup

- `reload`: dot-sources `$PROFILE` and promotes new functions/aliases to global scope.
- `backup-profile [-WhatIf] [-BackupRoot <dir>]`: copies the profile and all runtime modules into `%LOCALAPPDATA%\N13\PowerShellPrivate\Backups\ProfileBackups\profile-<timestamp>-<id>` (override with `-BackupRoot`) with `manifest.json` (SHA-256 per file), verifies each copy, keeps the newest 10 backups, never overwrites an existing backup.
- `Restore-ProfileBackup [-BackupPath] [-BackupRoot] [-Destination] [-WhatIf]`: verifies every manifest hash before writing, copies replaced files to `<backup root>\pre-restore-<timestamp>`, verifies restored hashes.
- Private local data root: `%LOCALAPPDATA%\N13\PowerShellPrivate` (`Audit`, `Backups`, `Logs`, `LocalData`, `PrivateConfig`, `Recovery`). Nothing private belongs in the repository. Installer/uninstaller backups default to `...\Backups\Install` (`-BackupRoot` override).
- `edit-profile`, `qa` / `quick-access`, `help-profile`.
- `run-timer <25s|5m|3h|1h30m|2m30s|HH:MM:SS|bare minutes>`.
- Startup commands (machine-specific): `N13-Download [-gui]`, `N13-Hack`, `roze [-Choice]`, `local`; `u` / `re` (alias `r`) confirmed shutdown/restart.
- Aliases: `g` (git), `c` (clear), `e` (explorer), `n` (notepad), `o` (Invoke-Item), `qa`, `r` (re), `appdetails` (appinfo), `python` (per-user Python if found).
