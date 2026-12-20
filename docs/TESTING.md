# Testing

## Automated Pester suite (Pester 3.4-compatible)

```powershell
# PowerShell 7
pwsh -NoLogo -NoProfile -File .\tests\Run-Tests.ps1

# Windows PowerShell 5.1
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-Tests.ps1
```

Runner: `tests\Run-Tests.ps1`; test files live in `tests\*.Tests.ps1`.

Coverage highlights:

- `Profile.Tests.ps1`: reload publishes global functions/aliases; prompt preserves `$LASTEXITCODE` outside and inside a git repository; `$PSDefaultParameterValues` merge.
- `Files.Tests.ps1`: rmrf protected-path validation, wildcard rejection, `-WhatIf` vs confirmed delete in a temp directory; clean-temp accounting/dedup/`-WhatIf`.
- `System.Tests.ps1`: `which` for alias/cmdlet/application; Safe Mode BootupState parsing; `pkill` wildcard rejection and `-WhatIf`.
- `Utilities.Tests.ps1`: VS Code discovery override; CSPRNG password shape; RAM MB reporting; `ramcl -WhatIf`; N13 ApplicationCache classification for Steam/Epic + anchors.
- `Crypto.Tests.ps1`: v2 round-trip (Persian/UTF-8), empty data, tamper detection, wrong password, legacy v1 decryption, truncated data.
- `Network.Tests.ps1`: DNS restore decisions (static/DHCP/legacy/unknown), remote-session detection with env restore, `-WhatIf`/safety parameters, TCP/IP classification helper, hosts helpers.
- `AppUninstaller.Tests.ps1` (PS7 only): module exports only public commands, internals private, protected-path checks, `-WhatIf` surface, `N13AU_AUDIT_ROOT` override; PS5.1 checks manifest requires 7.0.
- `AppUninstallerFixture.Tests.ps1` (PS7 only): creates a disposable HKCU uninstall registry fixture + temp folder, verifies `apps` discovery, `appinfo`, and `rmapp -Plan` dry-run in an isolated child process with a temporary audit root, then removes only its fixture and verifies cleanup.
- `Search.Tests.ps1`: excluded-directory pruning, hidden-file skipping, Find-File/Find-Text behavior, regex validation, smart-cd `Build-FolderIndex` pruning.
- Additional tests: crypto adversarial cases (tag/header/salt/IV tamper, unknown version, truncation, malformed legacy, 2 MB payload), WinRAR argument helper, `top` CPU delta helper, shared elevation payload, `netpri` backup checksum/restore plan, complete profile backup + verified restore, unsafe installer manifest rejection.
- `LazyLoading.Tests.ps1`: N13.CDriveManager proxy loading, admin.ps1 doesn't load engine, non-interactive startup silent, heavy modules not loaded at startup, `appdetails` auto-load.
- `Install.Tests.ps1`: isolated temp-destination install, idempotency, backup, update, uninstall restore, unrelated data/UninstallAudit-like folder untouched.
- `Parser.Tests.ps1`: AST parse of project PowerShell files in the current edition; timer module; network-reset BOM; PS5.1 helper-module surface.

## Existing module suites

```powershell
pwsh -NoLogo -NoProfile -File .\Modules\N13.CDriveManager\Tests\Run-N13Tests.ps1   # 109 assertions (PowerShell 7)
pwsh -NoLogo -NoProfile -File .\Modules\tests\smart-cd.tests.ps1                   # 20 assertions (PS 7 and 5.1 pass)
```

Both create disposable fixtures under `%TEMP%` and clean up. The N13.CDriveManager 109-assertion suite is run on PowerShell 7 (its PS 5.1 test harness uses a PS7-only `Select-Object -ExpandProperty` pattern in one test; the module itself parses and lazy-loads in 5.1 as covered by Pester).

## Startup benchmark

```powershell
pwsh -NoProfile -File .\tests\Measure-Startup.ps1 -Runs 7
```

Starts fresh `pwsh -NoLogo -Command exit` processes with and without the profile and prints values plus median/min/max. It writes no files.

Reference results on the audit machine (PowerShell 7.6.11):

- Before hardening: with profile ~1,350 ms, `-NoProfile` ~204 ms -> overhead ~1,150 ms.
- After Phase 1 completion: with profile median ~567.7 ms, `-NoProfile` median ~211.4 ms -> overhead ~356.3 ms (median of 7 runs; includes new lazy modules/tests-safe helpers).

## Static analysis

- AST parser validation is part of `tests\Parser.Tests.ps1` and passes with 0 syntax errors in both PowerShell 7.6.11 and Windows PowerShell 5.1.
- **PSScriptAnalyzer 1.25.0** was installed from the official GitHub release into the current user's module scope and run against all 81 project-owned PowerShell files with `PSScriptAnalyzerSettings.psd1` (documented exclusions for intentional interactive `Write-Host` UI, legacy command names, best-effort empty catches, compatibility parameters, etc.).
  - Initial review: 1,118 findings (778 Warning, 340 Information, 0 Error); genuine issues fixed: `$Matches` automatic-variable shadowing in `40-ui.ps1`/`smart-cd.ps1`, `$PROFILE`/`$sender` automatic-variable shadowing in `N13.CDriveManager`, null-comparison ordering, `clipboard.ps1` pipeline `process` block, unused variables, plus two real AppUninstaller defects (`Invoke-AURemovalStage -PermanentDelete` was not forwarded to file removal; `Get-InstalledApps -IncludeStoreManagers` was ignored).
  - Final run with settings: **0 findings** across 81 files.
  - Run locally: `Invoke-ScriptAnalyzer -Path . -Recurse -Settings .\PSScriptAnalyzerSettings.psd1` (download PSScriptAnalyzer 1.25.0 separately if not installed).
- `.github\workflows\ci.yml` runs a Windows matrix: `windows-2022` and `windows-2025` × PowerShell 7 (`pwsh`) and Windows PowerShell 5.1 (`powershell`). Windows Server CI is a proxy for compatibility; it is not identical to Windows 10/11 client testing.

## Notes

- Legacy validation harnesses in `Scripts\` (real-world removal/rollback) are local evidence, not part of the published test suite; they reference machine-specific apps/paths and are git-ignored. Do not run them unattended.
- Tests never perform destructive operations on the real system: dangerous commands are checked via parameter/helper tests, mocks or temporary directories.
