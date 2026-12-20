# Compatibility

Tested on Windows 11 Pro 26H1 (build 10.0.28000.3782, x64) with PowerShell 7.6.11 and Windows PowerShell 5.1.28000.3779.

| Component | PowerShell 7.2+ | Windows PowerShell 5.1 | Notes |
|---|---|---|---|
| `Microsoft.PowerShell_profile.ps1` (PS7 profile) | Yes | Not loaded by 5.1 | PS5.1 uses its own `Documents\WindowsPowerShell` profile; not modified by installer |
| `Modules\console.ps1` | Yes | Not intended | `$PSStyle` guarded; PSReadLine predictions need 2.1+/2.2+ |
| `Modules\timer.ps1` | Yes | Yes | ASCII, verified in both editions |
| `Modules\files.ps1`, `search.ps1`, `utilities.ps1`, `crypto.ps1`, `ram-tools.ps1` | Yes | Yes (tests pass in 5.1) | Saved UTF-8 BOM for 5.1 parsing |
| `Modules\system.ps1`, `profile.ps1`, `network.ps1`, `network-priority.ps1`, `network-reset.ps1`, `clipboard.ps1`, `git.ps1`, `help.ps1`, `admin.ps1`, `startup.ps1` | Yes | Syntax parses; not part of automated 5.1 assertions | Saved UTF-8 BOM |
| `Modules\smart-cd.ps1` | Yes (`ForEach-Object -Parallel`) | Yes (pruned sequential fallback; 20/20 tests pass in 5.1) | Index scan on 5.1 is slower |
| `N13.CDriveManager` 2.0 | Yes (109/109 module tests pass) | Manifest declares 5.1; lazy-load and parser covered by Pester; full 109-assertion suite runs on PS7 only | Full suite runs on PS7 |
| `N13.AppUninstaller` 3.0 | Yes (requires PowerShell 7.0+) | No | Manifest blocks; `Process.Kill(true)` fallback included |
| `Modules\N13.AppUninstaller` auto-load | Yes | No | Depends on PS7 module semantics |

## Encoding

All runtime PowerShell files are saved as **UTF-8 with BOM**, so Windows PowerShell 5.1 parses non-ASCII comments and strings correctly instead of interpreting them as ANSI. The profile forces console/output encoding to UTF-8 (no BOM) for native command output.

## Persian / RTL

- UTF-8 console and `$OutputEncoding` are configured when the profile loads.
- Persian punctuation `،؛؟` is appended to PSReadLine word delimiters in interactive sessions.
- **Known limitation:** Windows Terminal and PSReadLine do not implement full Unicode bidi reordering; Persian text can still render visually reversed/jumbled in the terminal. This is an upstream terminal/PSReadLine limitation, not fixed by encoding or fonts.

## Not tested claims

- No full live `netreset` execution was performed during hardening (destructive network changes); helper logic, parameter surface and safety gates are tested.
- `PSScriptAnalyzer` was not available and not run.
- No real `rmapp` removal was performed during hardening; module surface/export, protected-path checks and parameter support are tested; historical validation is documented in the project audit (local, not published).
