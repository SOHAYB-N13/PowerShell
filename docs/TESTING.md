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
- `LazyLoading.Tests.ps1`: N13.CDriveManager proxy loading, admin.ps1 doesn't load engine, non-interactive startup silent, heavy modules not loaded at startup, `appdetails` auto-load.
- `Install.Tests.ps1`: isolated temp-destination install, idempotency, backup, update, uninstall restore, unrelated data/UninstallAudit-like folder untouched.
- `Parser.Tests.ps1`: AST parse of project PowerShell files in the current edition; timer module; network-reset BOM; PS5.1 helper-module surface.

## Existing module suites

```powershell
pwsh -NoLogo -NoProfile -File .\Modules\N13.CDriveManager\Tests\Run-N13Tests.ps1   # 109 assertions
pwsh -NoLogo -NoProfile -File .\Modules\tests\smart-cd.tests.ps1                   # 20 assertions
```

Both create disposable fixtures under `%TEMP%` and clean up.

## Startup benchmark

```powershell
pwsh -NoProfile -File .\tests\Measure-Startup.ps1 -Runs 7
```

Starts fresh `pwsh -NoLogo -Command exit` processes with and without the profile and prints values plus median/min/max. It writes no files.

Reference results on the audit machine (PowerShell 7.6.11):

- Before hardening: with profile ~1,350 ms, `-NoProfile` ~204 ms → overhead ~1,150 ms.
- After hardening: with profile ~505 ms, `-NoProfile` ~204 ms → overhead ~300 ms (median, 5 runs during development; use the script for repeatable numbers).

## Static analysis

- AST parser validation is part of `tests\Parser.Tests.ps1` and passes with 0 syntax errors in both PowerShell 7.6.11 and Windows PowerShell 5.1.
- **PSScriptAnalyzer is not installed** on the audit machine (checked in PS7 and PS5.1) and was intentionally not installed. Run `Invoke-ScriptAnalyzer` locally if you have it.
- `.github\workflows\ci.yml` defines Windows CI jobs for PowerShell 7 (Pester + N13.CDriveManager + smart-cd suites) and Windows PowerShell 5.1 (Pester subset). The workflow has **not** been executed on GitHub (no remote/push performed); it was written for publication.

## Notes

- Legacy validation harnesses in `Scripts\` (real-world removal/rollback) are local evidence, not part of the published test suite; they reference machine-specific apps/paths and are git-ignored. Do not run them unattended.
- Tests never perform destructive operations on the real system: dangerous commands are checked via parameter/helper tests, mocks or temporary directories.
