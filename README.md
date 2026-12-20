# N13 PowerShell Profile

A modular, safety-focused PowerShell profile for Windows: a productive interactive shell plus carefully guarded storage, network, encryption and application-uninstaller tools.

- **Primary target:** Windows 10 22H2 / Windows 11 with PowerShell 7.2+ (tested locally on Windows 11 with PowerShell 7.6.11; CI covers Windows Server 2022/2025 with PowerShell 7 and Windows PowerShell 5.1).
- **Shared cross-version support:** `Modules\timer.ps1`, pure helper modules, smart-cd and the Pester subset are tested on Windows PowerShell 5.1; `N13.AppUninstaller` requires PowerShell 7.
- **License:** MIT (see [LICENSE](LICENSE)).

> This is a power-user profile with safety guards. Destructive commands require validation and confirmation, but you should still read `docs\COMMANDS.md` before using them.

## Features

- **Lightweight startup:** heavy modules (`N13.CDriveManager`, `N13.AppUninstaller`) load on first use. Non-interactive `pwsh -Command` runs stay silent (no banner) and fast.
- **Prompt & PSReadLine:** git-aware prompt that preserves the previous command's `$LASTEXITCODE`; PSReadLine inline history predictions, Persian word delimiters and UTF-8 console output.
- **Navigation:** `cd` smart search with index/cache (`cd -Refresh`, `cdf`, `jump`, `goto`), quick folders (`docs`, `downloads`, `projects`), `get-largest`.
- **Files & search:** `ll`, `tree`, `zip`, `x` (WinRAR), `rmrf` (strictly validated recursive delete with `-WhatIf`/confirmation), `clean-temp` (accurate accounting, `-WhatIf`), `Find-File`, `Find-Text`, `Find-Large`, `Find-Old`.
- **Git shortcuts:** `gs`, `ga`, `gc`, `gp`, `gpl`, `glog`, plus confirmed `gpf`, `gundo`, `gclean`.
- **System & network:** `sysinfo`, `disk`, `drive`, `myip`, `which`, `ports`, `ping-test`, `test-internet`, `speedtest`, `top` (real CPU% over bounded samples); `netreset` / `netreset-restore` with backups, confirmations, remote-session protection and DHCP-safe DNS restore; `netpri` with confirmation and verified `-Restore` rollback.
- **Cleanup:** `Clear-CDriveSpace` (`N13.CDriveManager` 2.0) — safety-guarded C: cleanup/audit with dry-run, reports, central deletion policy, protected personal/Windows paths.
- **App uninstaller:** `N13.AppUninstaller` — multi-source inventory (`apps`), plans (`appscan`, `rmapp -Plan`), verified removal with quarantine, registry backups, restore (`Restore-AURemoval`) and audit reports. Requires PowerShell 7 and an elevated session for removal.
- **Backup/restore:** `backup-profile` copies the profile and all runtime modules into `%LOCALAPPDATA%\N13\PowerShellPrivate\Backups\ProfileBackups\profile-<timestamp>-<id>` with a SHA-256 manifest; `Restore-ProfileBackup` verifies every hash before restoring and saves replaced files first.
- **Copy/move/archives:** `x` (WinRAR; when `-p` is used WinRAR prompts interactively so no password appears in the process command line), `zip`, `Compare-Files`, `clean-temp` (accurate accounting, `-WhatIf`), `Find-File`, `Find-Text`, `Find-Large`, `Find-Old`.

- **Performance/UX:** real CPU% sampling in `top` with bounded default samples; pruned reparse-safe search walker for `Find-*` and smart-cd; profile backup covers all runtime modules with verified restore (`Restore-ProfileBackup`).
- **Encryption:** `enc` / `dec` / `keygen` — password-based PBKDF2-SHA256 (150k) + AES-256-CBC + HMAC-SHA256 (v2 authenticated format; legacy v1 files still decrypt; unknown/corrupted `N13ENC*` headers are rejected). Key material byte arrays are cleared after use; .NET string limitations documented. Not independently audited.
- **Utilities:** `weather`, `calc`, `hash`, base64/url helpers, `gen-password` (CSPRNG), `gen-ssh-key`, `vsc`/`vsf` (VS Code auto-detection), `run-timer`, clipboard helpers.
- **Persian/Unicode:** UTF-8 console/output encoding and Persian punctuation word delimiters. See [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) for the documented RTL rendering limitation.

Full command reference: [docs/COMMANDS.md](docs/COMMANDS.md).

## Installation

Requirements: Windows 10/11, PowerShell 7.2+ (`pwsh.exe`), Git optional (for git shortcuts and cloning). No administrator rights or third-party modules are required.

### Fresh install from GitHub (clean Windows machine)

```powershell
git clone https://github.com/SOHAYB-N13/PowerShell.git
cd PowerShell
pwsh -NoProfile -File .\tools\Install-Profile.ps1 -WhatIf   # preview
pwsh -NoProfile -File .\tools\Install-Profile.ps1           # install for current user
```

No Git yet? Download the ZIP from `https://github.com/SOHAYB-N13/PowerShell/archive/refs/heads/main.zip`, extract it, open PowerShell in the extracted folder and run the same `pwsh -NoProfile -File .\tools\Install-Profile.ps1` command. Open a new PowerShell 7 terminal afterwards.

```powershell
# If you already have the project locally:
pwsh -NoProfile -File .\tools\Install-Profile.ps1 -WhatIf

# Install to a custom profile directory
pwsh -NoProfile -File .\tools\Install-Profile.ps1 -Destination 'D:\Profiles\PowerShell'
```

- Default destination: `$HOME\Documents\PowerShell` (PowerShell 7 current-user profile directory).
- Existing files that differ are copied to `%LOCALAPPDATA%\N13\PowerShellPrivate\Backups\Install\pre-install-<timestamp>` (override with `-BackupRoot`) before being replaced.
- Re-running the installer is idempotent (unchanged files are skipped). Use the same command to update.
- Windows PowerShell 5.1 profile (`Documents\WindowsPowerShell`) is **not modified** by the installer.

## Quick start

```powershell
# Reload after editing the profile (new functions/aliases persist globally)
reload

# Discover commands
qa                      # built-in quick help
which ls                # resolves alias / function / cmdlet / application

# Safe previews
rmrf .\build -WhatIf
clean-temp -WhatIf
netreset -Diagnostics
netreset -WhatIf
Clear-CDriveSpace -Mode Audit

# Common tasks
get-largest -Top 10
Find-File *report*.xlsx -path $HOME\Documents
run-timer 25m
enc secret.txt          # prompts for password; writes secret.txt.n13enc (v2 authenticated)
dec secret.txt.n13enc
```

## Updating and uninstallation

```powershell
# Update: re-run the installer (backs up locally changed files first)
pwsh -NoProfile -File .\tools\Install-Profile.ps1

# Uninstall: moves only files recorded in .n13-profile-manifest.json to
# %LOCALAPPDATA%\N13\PowerShellPrivate\Backups\Install\uninstall-<timestamp>
# and restores the latest pre-install backup. Unrelated files and private audit data are untouched.
pwsh -NoProfile -File .\tools\Uninstall-Profile.ps1 -WhatIf
pwsh -NoProfile -File .\tools\Uninstall-Profile.ps1
```

## Compatibility

| Component | PowerShell 7.2+ (tested 7.6.11) | Windows PowerShell 5.1 |
|---|---|---|
| Main profile (`Microsoft.PowerShell_profile.ps1`) and `Modules\*.ps1` | Yes | Not intended (PS 5.1 uses its own profile) |
| `Modules\timer.ps1` | Yes | Yes |
| Pure helper functions (files, search, utilities, crypto, ram-tools, network helpers) | Yes | Yes (automated subset: 48 tests pass) |
| `N13.CDriveManager` 2.0 | Yes (109/109 module tests pass) | Manifest declares 5.1; not part of automated 5.1 suite |
| `N13.AppUninstaller` 3.0 | Yes (requires PowerShell 7.0+) | No (manifest blocks; documented) |

Details: [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md).

## Security notes

- **Never commit `UninstallAudit\` or `Backups\`:** private local data is stored under `%LOCALAPPDATA%\N13\PowerShellPrivate\` (`Audit`, `Backups`, `Logs`, `LocalData`, `PrivateConfig`, `Recovery`), outside the repository. The user-level `N13AU_AUDIT_ROOT` environment variable points to `%LOCALAPPDATA%\N13\PowerShellPrivate\Audit`. Quarantined application data and credentials must never enter Git; defensive `.gitignore` entries remain in place.
- Confirmations: `rmrf`, `netreset`, `pkill`, `u`/`re`, `D-Net`/`E-Net`, `netrestart`, `netpri`, `gpf`/`gundo`/`gclean`, `enc`/`dec` deletion options and AppUninstaller removal all prompt or support `-WhatIf`/`-Confirm`.
- Network resets are refused automatically in RDP/SSH sessions unless `-AllowRemoteSession` is passed (adapter restart is then skipped).
- `netreset-restore` restores only DNS entries recorded as static; DHCP-assigned DNS is reset to automatic.
- External calls: `weather` (wttr.in), `qr` (api.qrserver.com — sends the text), `shorten-url` (is.gd), `myip` (ipify/ipwho.is over HTTPS). Clipboard-writing commands put output on the shared clipboard.
- Encryption v2 is authenticated (encrypt-then-MAC); cryptography has not been independently audited and key files saved by `keygen` are plaintext JSON.
- See [SECURITY.md](SECURITY.md) for the full security model.

## Project structure

```
Microsoft.PowerShell_profile.ps1   Lightweight loader (20 modules, PSReadLine, Persian delimiters, get-largest)
Modules\                           Runtime modules (console, navigation, files, network, system, utilities, ...)
  AppUninstaller\                  N13.AppUninstaller engine (PS7; exported through N13.AppUninstaller module)
  N13.AppUninstaller\              Module manifest + psm1 (public commands only; lazy auto-load)
  N13.CDriveManager\               Script module 2.0 (Cleaners/Core/Reports/Tests)
  tests\smart-cd.tests.ps1         Standalone smart-cd test script
tests\                             Pester 3.4 test suite + startup measurement + runner
tools\                             Install-Profile.ps1, Uninstall-Profile.ps1
docs\                              Command reference, architecture, configuration, testing, troubleshooting, compatibility
```

More: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/CONFIGURATION.md](docs/CONFIGURATION.md).

## Testing

```powershell
# PowerShell 7
pwsh -NoLogo -NoProfile -File .\tests\Run-Tests.ps1

# Windows PowerShell 5.1 (subset + compatibility checks)
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-Tests.ps1

# Existing module suites
pwsh -NoLogo -NoProfile -File .\Modules\N13.CDriveManager\Tests\Run-N13Tests.ps1
pwsh -NoLogo -NoProfile -File .\Modules\tests\smart-cd.tests.ps1

# Startup measurement (median of fresh pwsh starts)
pwsh -NoProfile -File .\tests\Measure-Startup.ps1
```

See [docs/TESTING.md](docs/TESTING.md) for coverage, results and PSScriptAnalyzer notes. Current automated counts: PS 7 Pester 74/74, Windows PowerShell 5.1 Pester 70/70, N13.CDriveManager 109/109 (PS 7), smart-cd 20/20 (PS 7 and 5.1).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Do not include personal paths, secrets, logs or `UninstallAudit` data in commits.

## License

MIT — see [LICENSE](LICENSE).
