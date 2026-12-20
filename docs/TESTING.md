# Testing

## Automated Pester suite (Pester 3.4-compatible)

```powershell
# PowerShell 7
pwsh -NoLogo -NoProfile -File .\tests\Run-Tests.ps1

# Windows PowerShell 5.1
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-Tests.ps1

# Run one file
pwsh -NoLogo -NoProfile -File .\tests\Run-Tests.ps1 -Path .\tests\Bootstrap.Tests.ps1

# CI bootstrap check (clean archive, Invoke-Expression, PATH without Git)
pwsh -NoLogo -NoProfile -File .\tests\Test-BootstrapCI.ps1
```

Runner: `tests\Run-Tests.ps1`; test files live in `tests\*.Tests.ps1`; shared helpers live in `tests\Bootstrap.Helpers.ps1`.

Current automated results (PowerShell 7.6.11 and Windows PowerShell 5.1.28000 on Windows 11, non-admin user):

| Suite | PS 7 | PS 5.1 |
|---|---|---|
| `tests\Run-Tests.ps1` (Pester 3.4) | **88 / 88 passed** | **84 / 84 passed** |
| `Modules\N13.CDriveManager\Tests\Run-N13Tests.ps1` | **109 / 109 passed** | not part of automated 5.1 suite (PS7 only) |
| `Modules\tests\smart-cd.tests.ps1` | **20 / 20 passed** | **20 / 20 passed** |
| AST parser (`Parser.Tests.ps1`, included above) | 0 syntax errors | 0 syntax errors |
| `tests\Test-BootstrapCI.ps1` | passed | run with PowerShell 7 (CI job) |

Coverage highlights:

- `Bootstrap.Tests.ps1` (new in 3.1.1; Unicode extraction regression in 3.1.2): Windows 10 22H2 / Windows 11 detection and rejection of Server/old Windows/non-Windows; x64/ARM64 mapping; PowerShell 7.2+ suitability and install/relaunch/loop decision table; official PowerShell release asset selection, tampered URL rejection, missing architecture/checksum rejection, UTF-16LE/UTF-8 `hashes.sha256` parsing and SHA-256 verification; archive path traversal/root/required-file validation, corrupt/incomplete archives, PowerShell zip validation and unusable binary rejection; extraction into paths with spaces and non-ASCII characters; interrupted/network download cleanup; optional Git/WinRAR/VS Code notices; redirected Documents/OneDrive path resolution; ASCII/no-BOM/no-`Invoke-Expression`/no-ExecutionPolicy/no-machine-PATH source audits; end-to-end `Invoke-Expression` install in paths with spaces and non-ASCII characters with Git removed from PATH and existing unrelated content; idempotent reinstall; update backup of modified managed files; uninstall cancel/confirmation; Windows PowerShell 5.1 launch relaunching into PowerShell 7; corrupt/incomplete archive end-to-end failure without touching the destination.
- `Install.Tests.ps1`: isolated temp-destination install, idempotency, backup, update, uninstall restore, unrelated data/UninstallAudit-like folder untouched, unsafe manifest rejection, VERSION/SourceCommit manifest records, and transactional rollback when profile-load verification fails (fake `pwsh.exe` exits without marker -> original profile restored, manifest removed, created module folders removed).
- `Profile.Tests.ps1`: reload publishes global functions/aliases; prompt preserves `$LASTEXITCODE` outside and inside a git repository; `$PSDefaultParameterValues` merge.
- `Files.Tests.ps1`: rmrf protected-path validation, wildcard rejection, `-WhatIf` vs confirmed delete in a temp directory; clean-temp accounting/dedup/`-WhatIf`.
- `System.Tests.ps1`: `which` for alias/cmdlet/application; Safe Mode BootupState parsing; `pkill` wildcard rejection and `-WhatIf`.
- `Utilities.Tests.ps1`: VS Code discovery override; CSPRNG password shape; RAM MB reporting; `ramcl -WhatIf`; N13 ApplicationCache classification for Steam/Epic + anchors.
- `Crypto.Tests.ps1`: v2 round-trip (Persian/UTF-8), empty data, tamper detection, wrong password, legacy v1 decryption, truncated data.
- `Network.Tests.ps1`: DNS restore decisions (static/DHCP/legacy/unknown), remote-session detection with env restore, `-WhatIf`/safety parameters, TCP/IP classification helper, hosts helpers.
- `AppUninstaller.Tests.ps1` (PS7 only): module exports only public commands, internals private, protected-path checks, `-WhatIf` surface, `N13AU_AUDIT_ROOT` override; PS5.1 checks manifest requires 7.0.
- `AppUninstallerFixture.Tests.ps1` (PS7 only): creates a disposable HKCU uninstall registry fixture + temp folder, verifies `apps` discovery, `appinfo`, and `rmapp -Plan` dry-run in an isolated child process with a temporary audit root, then removes only its fixture and verifies cleanup.
- `Search.Tests.ps1`: excluded-directory pruning, hidden-file skipping, Find-File/Find-Text behavior, regex validation, smart-cd `Build-FolderIndex` pruning.
- `LazyLoading.Tests.ps1`: N13.CDriveManager proxy loading, admin.ps1 doesn't load engine, non-interactive startup silent, heavy modules not loaded at startup, `appdetails` auto-load.
- `Parser.Tests.ps1`: AST parse of project PowerShell files in the current edition; timer module; network-reset BOM; PS5.1 helper-module surface.
- Additional tests: crypto adversarial cases (tag/header/salt/IV tamper, unknown version, truncation, malformed legacy, 2 MB payload), WinRAR argument helper, `top` CPU delta helper, shared elevation payload, `netpri` backup checksum/restore plan, complete profile backup + verified restore.

## Installer scenario coverage (Task 12 matrix)

`A` = actual end-to-end execution in this release; `U` = unit/helper or mocked-plan verification; `CI` = executed in GitHub Actions; `-` = not directly executable without a separate machine.

| Scenario | Coverage | Notes |
|---|---|---|
| 1. Clean Windows 11 with PowerShell 7 installed | A, CI | Windows 11 + PS 7.6.11; clean archive in isolated temp destination using `Invoke-Expression` |
| 2. Clean Windows 11 with PowerShell 7 missing | U + live provisioning | OS/shell detection, `InstallPortable` decision, official release selection, checksum parser/verifier, archive/zip validation, unusable binary rejection, relaunch/loop tests. `Install-N13PortablePowerShell7` was executed live under Windows PowerShell 5.1: downloaded official PowerShell 7.7.1 (110 MB), verified `hashes.sha256`, extracted and validated `pwsh.exe` 7.7.1 in an isolated Unicode `%LOCALAPPDATA%` path, and verified user PATH add/restore. A full public bootstrap with the existing Program Files PowerShell 7 hidden was not possible without touching the installation |
| 3. Windows 10 22H2 with PowerShell 7 installed | U | `Win10 build 19045` accepted by OS detection; install path identical to Windows 11; no real Windows 10 client available |
| 4. Windows 10 22H2 with PowerShell 7 missing | U | OS detection + `InstallPortable` plan + live PowerShell 7 provisioning helpers (same as scenario 2); no real Windows 10 client |
| 5. Launch from Windows PowerShell 5.1 | A (PS7 and PS5.1 suites), CI | Real `powershell.exe -File install.ps1` and `Invoke-Expression` launch; downloads/extracts under 5.1, finds PS 7, relaunches, installs |
| 6. Existing profile with unrelated custom content | A | Original profile backed up and restored; unrelated files remain untouched |
| 7. Existing N13 installation update | A | Second install updates modified managed file, backs up local edit, preserves unrelated files, verifies hashes |
| 8. Interrupted download | U | Download helper removes `.part` and destination on failure; retry logic; project archive validation rejects truncated/corrupt files |
| 9. Network failure | U | Download helper connection failure test (no stale files), GitHub error message mapping; network check in bootstrap fails safely before project changes |
| 10. Corrupt or incomplete archive | A, U | End-to-end corrupt zip and missing-required-files zip rejected before destination changes; traversal/wrong-root/invalid-size tests |
| 11. Missing optional dependencies | A, U | Installer run with Git removed from PATH shows Git link notice and succeeds; WinRAR notice tested functionally |
| 12. Non-administrator account | A | Development machine user is non-elevated (`IsInRole(Administrator) == False`); all tests/installs run without elevation |
| 13. Administrator account | CI | GitHub-hosted Windows runner executes the bootstrap CI job; script has no admin requirement |
| 14. Paths with spaces and non-ASCII characters | A | End-to-end `Invoke-Expression` install into temp path with spaces, Persian and Chinese characters |
| 15. OneDrive / Documents redirection | U | `Get-N13ProfileDirectory`/`Get-N13UninstallProfileDirectory` tested with redirected Documents paths; default uses `[Environment]::GetFolderPath('MyDocuments')` |
| 16. Repeated installation | A | Idempotent: no new backup, no errors, unchanged content |
| 17. Uninstall then reinstall | A, CI | Uninstall confirmation, managed files removed, unrelated files kept, backup created, previous file restored, then reinstall succeeds |

Not physically tested and not claimed: real Windows 10 22H2 client, real Windows 11 clean machine without Python/Git/PowerShell 7 end-to-end (portable PowerShell 7 provisioning itself was live-validated as above), ARM64 hardware (asset selection tested), environments with Documents redirected by OneDrive (helper tested, not a real OneDrive account).

## Existing module suites

```powershell
pwsh -NoLogo -NoProfile -File .\Modules\N13.CDriveManager\Tests\Run-N13Tests.ps1   # 109 assertions (PowerShell 7)
pwsh -NoLogo -NoProfile -File .\Modules\tests\smart-cd.tests.ps1                   # 20 assertions (PS 7 and 5.1 pass)
```

Both create disposable fixtures under `%TEMP%` and clean up. The N13.CDriveManager 109-assertion suite is run on PowerShell 7 (its PS 5.1 test harness uses a PS7-only `Select-Object -ExpandProperty` pattern in one test; the module itself parses and lazy-loads in 5.1 as covered by Pester).

## Bootstrap CI script

`tests\Test-BootstrapCI.ps1 -RequireCleanTree` is run by the `windows-2025 / bootstrap-iex` GitHub Actions job. It:

- requires a clean checkout and builds the project archive with `git archive` at the current commit SHA (fallback to a public-file archive for local development);
- runs `install.ps1` through `Invoke-Expression` with a sanitized PATH that contains no `git.exe`, an isolated destination/backup/log root and no dependency on the developer's profile;
- verifies the manifest/version/source commit, profile loading in a fresh PowerShell 7 process, optional Git notice, update backup of a local edit, idempotency, uninstall through `Invoke-Expression` with typed confirmation, unrelated-file preservation, private logs and reinstall;
- verifies the repository working tree is unchanged.

## Startup benchmark

```powershell
pwsh -NoProfile -File .\tests\Measure-Startup.ps1 -Runs 7
```

Starts fresh `pwsh -NoLogo -Command exit` processes with and without the profile and prints values plus median/min/max. It writes no files.

Reference results on the audit machine (PowerShell 7.6.11):

- Before hardening: with profile ~1,350 ms, `-NoProfile` ~204 ms -> overhead ~1,150 ms.
- After Phase 1 completion: with profile median ~567.7 ms, `-NoProfile` median ~211.4 ms -> overhead ~356.3 ms (median of 7 runs; includes lazy modules/tests-safe helpers).
- 3.1.0/3.1.1/3.1.2 check: with profile median ~581 ms, `-NoProfile` ~213 ms (no profile loader changes in 3.1.x).

## Static analysis

- AST parser validation is part of `tests\Parser.Tests.ps1` and passes with 0 syntax errors in both PowerShell 7.6.11 and Windows PowerShell 5.1.
- **PSScriptAnalyzer 1.25.0** is installed from the official GitHub release into the local ignored module folder and run against all **86** project-owned PowerShell files with `PSScriptAnalyzerSettings.psd1` (documented exclusions for intentional interactive `Write-Host` UI, legacy command names, best-effort empty catches, compatibility parameters, etc.).
  - 3.1.0 review: 1,118 initial findings (778 Warning, 340 Information, 0 Error); genuine issues fixed; final with settings: 0 findings over 81 files.
  - 3.1.1 review: one new warning (`PSUseSupportsShouldProcess` from an internal preview parameter named `WhatIf` in `uninstall.ps1`) fixed by renaming the internal parameter; final with settings: **0 findings across 86 files**.
  - 3.1.2 review (direct zip extraction helper/staging fix): final with settings: **0 findings across 86 files**.
  - Run locally: `Invoke-ScriptAnalyzer -Path . -Recurse -Settings .\PSScriptAnalyzerSettings.psd1` (download PSScriptAnalyzer 1.25.0 separately if not installed; exclude local git-ignored third-party module folders when analyzing project-owned files).
- `.github\workflows\ci.yml` runs a Windows matrix `windows-2022`/`windows-2025` x PowerShell 7 (`pwsh`) / Windows PowerShell 5.1 (`powershell`) for Pester, N13.CDriveManager and smart-cd, plus a `windows-2025 / bootstrap-iex` job for `Test-BootstrapCI.ps1`. Windows Server CI is a proxy for compatibility; it is not identical to Windows 10/11 client testing.

## Notes

- Legacy validation harnesses in `Scripts\` (real-world removal/rollback) are local evidence, not part of the published test suite; they reference machine-specific apps/paths and are git-ignored. Do not run them unattended.
- Tests never perform destructive operations on the real system: dangerous commands are checked via parameter/helper tests, mocks or temporary directories.
- Tests isolate profile destinations under `%TEMP%` and clean up; they never modify the developer's real `Documents\PowerShell` profile.
