# Changelog

All notable changes to the N13 PowerShell Profile are documented here.

## 3.1.2 - 2026-12-20

Patch release fixing automatic PowerShell 7 provisioning on Windows PowerShell 5.1 with Unicode or long destination paths.

### Fixed

- `Install-N13PortablePowerShell7` no longer uses `Expand-Archive` (the Windows PowerShell 5.1 Microsoft.PowerShell.Archive wrapper failed on Unicode destination paths and was slow on the 110 MB PowerShell zip). Project and PowerShell archives are now extracted with direct .NET `ZipArchive` entry extraction after safe-path/size validation, preserving directories explicitly.
- The portable PowerShell staging folder is now short (`.n13-<10 hex>`) instead of a full GUID name, keeping extracted paths within normal Windows path limits even when `%LOCALAPPDATA%` is long; the staging folder is still created under the same destination root for an atomic same-volume rename.
- `tools`/bootstrap archive extraction for both `install.ps1` and `uninstall.ps1` uses the same validated direct .NET extraction path (works from Windows PowerShell 5.1 and PowerShell 7).

### Validation (2026-12-20)

- Live provisioning test under Windows PowerShell 5.1 with an isolated `%LOCALAPPDATA%` path containing spaces, Persian characters and a long directory name: official PowerShell 7.7.1 checksum downloaded and verified, 110 MB zip extracted, staged `pwsh.exe` reported `7.7.1|Core`, installed under `Programs\N13\PowerShell\7.7.1`, and user PATH add/restore was verified (real user PATH and real `%LOCALAPPDATA%` unchanged after cleanup).
- Unicode destination regression tests added for project and PowerShell archive extraction (`Bootstrap.Tests.ps1`, 13 tests pass in both PowerShell 7 and Windows PowerShell 5.1).
- Full suites re-run: PowerShell 7 Pester **88/88**, Windows PowerShell 5.1 Pester **84/84**, N13.CDriveManager **109/109**, smart-cd **20/20** both editions, AST 0 errors both editions, PSScriptAnalyzer 1.25.0 **0 findings across 86 project files**.
- Live public `v3.1.1` install/uninstall commands were verified against the published release before this patch; `v3.1.2` supersedes it with the provisioning fix.

## 3.1.1 - 2026-12-20

One-command installer, safe update/uninstall and automatic per-user PowerShell 7 release.

### Added

- **Root `install.ps1`** for the public command `irm https://raw.githubusercontent.com/SOHAYB-N13/PowerShell/main/install.ps1 | iex`:
  - works through `Invoke-Expression` (does not call `exit` in that mode) as well as `-File`;
  - detects Windows 10 22H2 / Windows 11, x64/ARM64, current PowerShell edition/version and network availability, stopping safely on unsupported systems;
  - resolves the latest stable release tag (or `main` fallback) to a specific commit SHA, then downloads and validates the exact `archive/<sha>.zip` (safe paths, single `PowerShell-<sha>` root, required runtime files and `VERSION`); no Git required;
  - installs official portable PowerShell 7 for the current user when 7.2+ is missing: latest stable `PowerShell/PowerShell` release, verifies official `hashes.sha256` (including UTF-16LE encoding), extracts to `%LOCALAPPDATA%\Programs\N13\PowerShell\<version>`, validates the binary, adds only a user PATH entry, relaunches the installer with loop protection and never overwrites an existing installation;
  - keeps TLS 1.2 working on Windows PowerShell 5.1, retries interrupted downloads, cleans partial files and reports clear recovery instructions;
  - displays installed version, previous version when updating, PowerShell version, install folder, profile path, `qa` confirmation, update/uninstall commands and only missing optional-tool notices (Git, WinRAR, VS Code) with install links;
  - never uses `-ExecutionPolicy Bypass` or changes execution policy; stops safely with one recovery instruction if the effective policy (`Restricted`/`AllSigned`) blocks unsigned profile scripts;
  - writes sanitized diagnostics to `%LOCALAPPDATA%\N13\PowerShellPrivate\Logs\Install`.
- **Root `uninstall.ps1`** for `irm https://raw.githubusercontent.com/SOHAYB-N13/PowerShell/main/uninstall.ps1 | iex`: requires typing `UNINSTALL`, validates the manifest, reuses `tools\Uninstall-Profile.ps1` from the pinned release archive (or local repository/`-LocalArchive`), moves only N13-managed files to backup, restores previous files, verifies the result, and preserves unrelated files, private data and PowerShell 7. Supports `-Force` and `-WhatIf` with `-File`.
- `VERSION` (`3.1.1`) as the project version source; the installation manifest now records `version`, `sourceCommit` and SHA-256 per file.
- Optional dependency classification (Required: Windows 10 22H2/11 x64/ARM64, PowerShell 7.2+, bundled runtime files; Optional: Git, WinRAR, VS Code, winget, Python).
- `docs/INSTALL.md` with advanced/local/offline options, security properties, storage locations and validation scope; README now leads with Install / Update / Uninstall one-command instructions.
- New tests: `tests\Bootstrap.Tests.ps1` (13 tests), `tests\Bootstrap.Helpers.ps1`, `tests\Test-BootstrapCI.ps1`, plus transactional rollback and manifest `VERSION`/`SourceCommit` coverage in `tests\Install.Tests.ps1`.
- GitHub Actions job `windows-2025 / bootstrap-iex` runs the clean-archive, `Invoke-Expression`, no-Git end-to-end install/update/uninstall/reinstall check.

### Changed

- **`tools\Install-Profile.ps1`**: transactional rollback restores differing files, removes files/directories created by a failed run and restores the previous manifest; reads `VERSION`; verifies required modules, installed hashes, manifest contents and profile load in a fresh PowerShell 7 process; resolves the default destination through `[Environment]::GetFolderPath('MyDocuments')` (OneDrive/Documents redirection) and uses the PowerShell 7 `$PSHOME\pwsh.exe` fallback for load verification.
- **`tools\Uninstall-Profile.ps1`**: uses the same Documents resolution, validates manifest ownership and paths, filters backup restores to currently managed paths, handles UTF-8 BOM manifests written by Windows PowerShell 5.1, rolls back moved files/manifest on failure, verifies manifest removal and removes only empty managed directories.
- `docs\TESTING.md` documents the install scenario matrix with actual vs simulated coverage; `docs\COMPATIBILITY.md` removes the stale "PSScriptAnalyzer not run" note and records Windows 10/11 validation limits.

### Validation (2026-12-20)

- PowerShell 7.6.11 Pester: **88/88 passed**; Windows PowerShell 5.1 Pester: **84/84 passed**; N13.CDriveManager: **109/109 passed**; smart-cd: **20/20 passed** in both editions; AST parser: **0 errors** in both editions.
- PSScriptAnalyzer 1.25.0 with documented `PSScriptAnalyzerSettings.psd1`: **0 findings across 86 project files** (one new `PSUseSupportsShouldProcess` warning in `uninstall.ps1` fixed during review).
- `tests\Test-BootstrapCI.ps1`: passed locally (working-tree clean-archive fallback) and wired into CI for clean-checkout execution.
- Local development machine: Windows 11 Pro build 28000, non-admin user; Windows 10 22H2 client, real missing-PowerShell-7 download/install and ARM64 hardware were not physically tested and are documented as such.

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
