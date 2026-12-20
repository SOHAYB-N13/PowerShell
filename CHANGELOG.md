# Changelog

All notable changes to the N13 PowerShell Profile are documented here.

## 3.1.0 - 2026-12-20

Security, reliability, startup-performance and documentation release based on the forensic audit.

### Fixed

- `reload` now publishes newly loaded functions and aliases to the global session scope.
- Prompt preserves the user's real `$LASTEXITCODE`, no longer shows git's exit code 128 outside repositories, and uses a single `git rev-parse` + `git status` check with restore in `finally`.
- `netreset-restore` no longer converts DHCP-provided DNS into static DNS: new backups record static DNS interfaces (`dns_static.json`); legacy backups use `ipinterface.json` DHCP state; DHCP rows are reset to automatic.
- Safe Mode detection for `s -on`/`s -off` now uses `Win32_ComputerSystem.BootupState` (plus optional `bcdedit` state) instead of the nonexistent `SafeBootOption` property.
- `rmrf` redesigned: rejects wildcards, reparse targets, drive roots, Windows/Program Files/ProgramData, user profile root/ancestors, other users' profiles, personal folders and AppData container roots; uses `-LiteralPath`, confirmation and `-WhatIf`.
- `netreset` now supports `-WhatIf`, `-Confirm` (ConfirmImpact High), refuses RDP/SSH sessions unless `-AllowRemoteSession`, auto-skips adapter restart in remote sessions, and no longer resets WinHTTP proxy when Hiddify/local proxy is active (WinINET and WinHTTP preserved).
- `which` resolves aliases, functions, cmdlets, scripts and applications correctly.
- `vsc`/`vsf` discover VS Code from LocalAppData, Program Files, `code` on PATH or `N13_VSCODE_EXE`.
- `pkill` rejects wildcards, excludes the current shell and core processes, and requires confirmation (`-WhatIf` supported).
- `u`/`re` (alias `r`), `D-Net`/`E-Net`, `netrestart`, `netpri`, `gpf`/`gundo`/`gclean`, `speedtest`, `ramcl`, `clean-temp`, `backup-profile`, `gen-ssh-key` and encryption paths support confirmation/`-WhatIf` where appropriate.
- N13 ApplicationCache classifier now recognises Steam `htmlcache` and Epic `webcache`; DevCache skips caches configured on other drives.
- `ramcl` no longer uses P/Invoke `EmptyWorkingSet`/`SetSystemFileCacheSize`; it performs safe GC housekeeping and reports MB correctly.
- `clean-temp` deduplicates paths, deletes only files older than the window, reports real bytes/count and supports `-WhatIf`.
- `$PSDefaultParameterValues` is merged, not overwritten (`Out-File:Encoding` defaults to `utf8NoBOM` on PS7).
- `crypto`: v2 authenticated format (PBKDF2-SHA256 150k, AES-256-CBC, HMAC-SHA256 encrypt-then-MAC); legacy v1 decryption retained; `-OutDir` creation, small-file handling, literal paths and password cleanup fixed.
- `Find-File` exclusion regex escaping; `Find-Text` validates regex; `speedtest` cleans temp file and uses HTTPS; `myip` uses HTTPS geolocation.
- `N13.AppUninstaller` converted into a proper module (`Modules\N13.AppUninstaller`): only public commands exported, internal `*-AU*` helpers private, lazy auto-load; `N13AU_AUDIT_ROOT` overrides audit/quarantine root; `appaudit` no longer creates directories as a side effect; `Process.Kill(true)` has a .NET Framework fallback.
- `gen-password` uses `RandomNumberGenerator` (CSPRNG).
- Hardcoded per-user path removed from the N13 protected inventory.

### Changed

- Startup: banner/greeting and PSReadLine UI configuration only run in interactive console sessions; PSReadLine is not imported in non-interactive automation.
- `N13.CDriveManager` is lazy-loaded through proxy functions; startup no longer imports it.
- All runtime PowerShell files saved as UTF-8 with BOM for Windows PowerShell 5.1 parsing compatibility.
- Main loader uses exact `Modules` casing, per-module load guards and dynamic Python alias resolution.
- `N13-Download`, `N13-Hack` and `roze` now read `N13_DOWNLOAD_SCRIPT`, `N13_HACK_SCRIPT`, `N13_ROZE_SCRIPT` instead of machine-specific drive paths; the interactive greeting no longer contains a personal name.
- Added `.gitignore`, README, MIT LICENSE, SECURITY, CONTRIBUTING and docs.
- Added Pester test suite (`tests\`), startup measurement script, installer/uninstaller (`tools\`), and a Windows CI workflow (`.github\workflows\ci.yml`, not yet run remotely).

### Public release finalization

- PSScriptAnalyzer 1.25.0 installed from the official GitHub release and run over 81 project-owned files with documented `PSScriptAnalyzerSettings.psd1`; final findings: **0**. Fixed genuine defects found during review:
  - `Invoke-AURemovalStage -PermanentDelete` now forwards `-PermanentDelete` to file removal (previously ignored except for Temp/CrashDump).
  - `Get-InstalledApps -IncludeStoreManagers` is now honored while preserving the previous default (true when not specified).
  - `clip-copy` now has a `process` block for pipeline input.
  - Removed automatic-variable shadowing (`$matches`/`$Matches` in AppUninstaller UI and smart-cd, `$profile`/`$PROFILE` in BrowserCache, `$sender` in N13 cancellation handler).
  - Corrected null-comparison ordering in smart-cd and cleaned unused variables.
- CI workflow expanded to a `windows-2022` / `windows-2025` × PowerShell 7 / Windows PowerShell 5.1 matrix.

### Publication preparation (repository/private-data separation)

- Private local data moved out of the repository into `%LOCALAPPDATA%\N13\PowerShellPrivate\` (`Audit`, `Backups`, `Logs`, `LocalData`, `PrivateConfig`, `Recovery`): verified 1,801-file UninstallAudit copy, audit reports, verification evidence, legacy backups and profile `.bak` files, generated Help cache, private notes, legacy `Scripts` harnesses and inert `powershell.config.json`.
- `N13AU_AUDIT_ROOT` updated to `%LOCALAPPDATA%\N13\PowerShellPrivate\Audit`; original repository audit data verified before removal; ACL-protected residual quarantine files preserved under `Recovery\UninstallAuditResidual`.
- `backup-profile`/`Restore-ProfileBackup` and `tools\Install-Profile.ps1`/`Uninstall-Profile.ps1` now default backups to `%LOCALAPPDATA%\N13\PowerShellPrivate\Backups` (`-BackupRoot` override) instead of writing private backups into the profile/repository directory.
- `.gitignore` kept as defensive protection; repository working tree contains only public project files plus local git-ignored third-party modules (kept in place for compatibility).

### Phase 1 completion additions (2026-12-20)

- Audit data (`UninstallAudit\`) copied and SHA-256 verified to `%LOCALAPPDATA%\N13\AppUninstaller\Audit`; user-level `N13AU_AUDIT_ROOT` configured; original preserved intact.
- Crypto v2 hardening: explicit rejection of corrupted/unknown `N13ENC*` version headers, key-material zeroing, adversarial tests (tag/header/salt/IV/truncation/malformed/large payload/legacy v1).
- `x` no longer places a password value on the WinRAR command line (`-p` prompts interactively instead; `-p` value is ignored with a warning). `Get-N13WinRarArguments` helper added.
- `top` now measures real CPU utilization from two process samples, skips exited/reused processes, defaults to 10 samples (`-Samples`, `-Continuous` opt-in) instead of implicit unbounded polling.
- `netpri` saves a checksummed metric backup before changes and supports `netpri -Restore [-BackupPath]`; restore only reverts interfaces whose current metric still matches the value applied. Backup directory override: `N13_NETPRI_BACKUP_DIR`.
- `backup-profile` now backs up the profile + all runtime modules with a verified SHA-256 manifest, keeps 10 newest, never overwrites; new `Restore-ProfileBackup` verifies integrity and saves replaced files first.
- Shared elevation helper `Modules\elevation.ps1` (`Get-N13ElevationPayload`, `Start-N13ElevatedPowerShell`) using `-EncodedCommand`; used by `netpri`. Other elevation paths remain documented.
- Search pruning: `Get-N13PrunedFiles` prunes excluded directories before descending, skips reparse points/hidden entries, handles access-denied folders; used by `Find-File`, `Find-Text`, `Find-Large`, `Find-Old`; smart-cd `Build-FolderIndex` pruned walker + PS 5.1 `IndexOf` compatibility fix.
- Loader removes load-only global variables at the end of profile loading.
- Installer/uninstaller: manifest path-traversal validation added; installation list includes `elevation.ps1`.
- New tests: crypto adversarial, WinRAR args, top CPU helper, elevation payload, netpri backup/restore logic, complete backup/restore, search pruning, installer unsafe manifest, disposable HKCU AppUninstaller fixture discovery/plan/cleanup.

### Removed

- No-op `Import-Module Terminal-Icons` call.
- Global `$global:LASTEXITCODE = 0` at profile load.
- Aggressive RAM working-set trimming and undocumented cache API usage.

## 3.0.0 - 2026-11-21

- Modular profile with 20 dot-sourced modules, smart-cd, network reset, N13.CDriveManager 2.0, N13 Deep Application Uninstaller 3.0 and timer module (historical baseline audited 2026-12-20).
