# N13 PowerShell Profile

A modular, safety-focused PowerShell profile for Windows: a productive interactive shell plus carefully guarded storage, network, encryption and application-uninstaller tools.

- **Primary target:** Windows 10 22H2 / Windows 11 with PowerShell 7.2+ (tested locally on Windows 11 with PowerShell 7.6.11; CI covers Windows Server 2022/2025 with PowerShell 7 and Windows PowerShell 5.1).
- **Shared cross-version support:** `Modules\timer.ps1`, pure helper modules, smart-cd and the Pester subset are tested on Windows PowerShell 5.1; `N13.AppUninstaller` requires PowerShell 7.
- **License:** MIT (see [LICENSE](LICENSE)).

## Install

Open PowerShell (Windows PowerShell 5.1 or PowerShell 7) and paste one command:

```powershell
irm https://raw.githubusercontent.com/SOHAYB-N13/PowerShell/main/install.ps1 | iex
```

The installer handles everything automatically:

- Detects Windows 10 22H2 / Windows 11 and PowerShell 7.2 or newer.
- If PowerShell 7 is missing, downloads the official Microsoft PowerShell 7 release package, verifies its SHA-256 checksum, installs a portable copy under `%LOCALAPPDATA%\Programs\N13\PowerShell` for your user (no administrator rights) and relaunches the installer with it automatically.
- Downloads the N13 project archive from GitHub over HTTPS at a specific resolved commit SHA, validates the archive and required files (no Git required), installs the profile into your current-user PowerShell 7 folder (respecting OneDrive/Documents redirection), backs up conflicting files, verifies hashes and profile loading, and rolls back on failure.
- Does not require Git, administrator rights, or third-party PowerShell modules, and does not change system-wide PATH or execution policies.
- Logs details locally under `%LOCALAPPDATA%\N13\PowerShellPrivate\Logs\Install` (paths sanitized, no credentials).

After installing, open a new **PowerShell 7** terminal and run `qa` to confirm it works. Optional tools such as Git (git shortcuts) and WinRAR (`x` extraction) are not required; the installer shows a short note with install links if they are missing.

### Update

Run the same command again. Existing unrelated files are preserved, locally modified N13-managed files are backed up first, and repeated runs are idempotent.

```powershell
irm https://raw.githubusercontent.com/SOHAYB-N13/PowerShell/main/install.ps1 | iex
```

### Uninstall

```powershell
irm https://raw.githubusercontent.com/SOHAYB-N13/PowerShell/main/uninstall.ps1 | iex
```

Type `UNINSTALL` when prompted. The uninstaller moves only N13-managed files to a backup, restores previous profile files, and keeps unrelated profile files, private data and PowerShell 7. You can also run the local alternative `pwsh -NoProfile -File .\tools\Uninstall-Profile.ps1 -WhatIf` before uninstalling.

Advanced options (inspect-before-run, local/offline install, custom destinations, logs, backups, recovery) are documented in [docs/INSTALL.md](docs/INSTALL.md). Security details are in [SECURITY.md](SECURITY.md).

> This is a power-user profile with safety guards. Destructive commands require validation and confirmation, but you should still read [docs/COMMANDS.md](docs/COMMANDS.md) before using them.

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
- **Copy/move/archives:** `x` (WinRAR; when `-p` is used WinRAR prompts interactively so no password appears in the process command line), `zip`, `Compare-Files`, `clean-temp`, `Find-File`, `Find-Text`, `Find-Large`, `Find-Old`.
- **Performance/UX:** real CPU% sampling in `top` with bounded default samples; pruned reparse-safe search walker for `Find-*` and smart-cd; profile backup covers all runtime modules with verified restore (`Restore-ProfileBackup`).
- **Encryption:** `enc` / `dec` / `keygen` — password-based PBKDF2-SHA256 (150k) + AES-256-CBC + HMAC-SHA256 (v2 authenticated format; legacy v1 files still decrypt; unknown/corrupted `N13ENC*` headers are rejected). Key material byte arrays are cleared after use; .NET string limitations documented. Not independently audited.
- **Utilities:** `weather`, `calc`, `hash`, base64/url helpers, `gen-password` (CSPRNG), `gen-ssh-key`, `vsc`/`vsf` (VS Code auto-detection), `run-timer`, clipboard helpers.
- **Persian/Unicode:** UTF-8 console/output encoding and Persian punctuation word delimiters. See [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) for the documented RTL rendering limitation.

Full command reference: [docs/COMMANDS.md](docs/COMMANDS.md).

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

## Compatibility

| Component | PowerShell 7.2+ (tested 7.6.11) | Windows PowerShell 5.1 |
|---|---|---|
| Main profile (`Microsoft.PowerShell_profile.ps1`) and `Modules\*.ps1` | Yes | Not intended (PS 5.1 uses its own profile) |
| `Modules\timer.ps1` | Yes | Yes |
| Pure helper functions (files, search, utilities, crypto, ram-tools, network helpers) | Yes | Yes (automated subset passes) |
| `N13.CDriveManager` 2.0 | Yes (109/109 module tests pass) | Manifest declares 5.1; not part of automated 5.1 suite |
| `N13.AppUninstaller` 3.0 | Yes (requires PowerShell 7.0+) | No (manifest blocks; documented) |
| One-command installer / uninstaller | Yes | Installer launches from 5.1 and relaunches with PowerShell 7; uninstaller runs in 5.1 or 7 |

Details: [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md).

## Security notes

- **One-command installer:** `install.ps1` and `uninstall.ps1` are public, ASCII-only bootstrap scripts. They use only official HTTPS endpoints (`raw.githubusercontent.com`, `api.github.com`, `github.com`, `api.github.com`/`github.com/PowerShell/PowerShell` releases), resolve a commit SHA before downloading the project archive, validate archive structure and paths, verify the official PowerShell `hashes.sha256` checksum when installing PowerShell 7, and never use `Invoke-Expression` on downloaded project files. They do not request credentials, do not disable ExecutionPolicy, and do not modify system-wide settings. You can inspect them with `irm ... -OutFile install.ps1` before running.
- **Never commit `UninstallAudit\` or `Backups\`:** private local data is stored under `%LOCALAPPDATA%\N13\PowerShellPrivate\` (`Audit`, `Backups`, `Logs`, `LocalData`, `PrivateConfig`, `Recovery`), outside the repository. The user-level `N13AU_AUDIT_ROOT` environment variable points to `%LOCALAPPDATA%\N13\PowerShellPrivate\Audit`. Quarantined application data and credentials must never enter Git; defensive `.gitignore` entries remain in place.
- **Confirmations:** `rmrf`, `netreset`, `pkill`, `u`/`re`, `D-Net`/`E-Net`, `netrestart`, `netpri`, `gpf`/`gundo`/`gclean`, `enc`/`dec` deletion options and AppUninstaller removal all prompt or support `-WhatIf`/`-Confirm`.
- **Network resets** are refused automatically in RDP/SSH sessions unless `-AllowRemoteSession` is passed (adapter restart is then skipped).
- **`netreset-restore`** restores only DNS entries recorded as static; DHCP-assigned DNS is reset to automatic.
- **External calls:** `weather` (wttr.in), `qr` (api.qrserver.com — sends the text), `shorten-url` (is.gd), `myip` (ipify/ipwho.is over HTTPS). Clipboard-writing commands put output on the shared clipboard.
- **Encryption v2** is authenticated (encrypt-then-MAC); cryptography has not been independently audited and key files saved by `keygen` are plaintext JSON.
- See [SECURITY.md](SECURITY.md) for the full security model.

## Project structure

```
install.ps1                        One-command bootstrap installer (irm ... | iex)
uninstall.ps1                      One-command uninstaller (irm ... | iex)
VERSION                            Project version (3.1.2)
Microsoft.PowerShell_profile.ps1   Lightweight loader (topic modules, PSReadLine, Persian delimiters, get-largest)
Modules\                           Runtime modules (console, navigation, files, network, system, utilities, ...)
  AppUninstaller\                  N13.AppUninstaller engine (PS7; exported through N13.AppUninstaller module)
  N13.AppUninstaller\              Module manifest + psm1 (public commands only; lazy auto-load)
  N13.CDriveManager\               Script module 2.0 (Cleaners/Core/Reports/Tests)
  tests\smart-cd.tests.ps1         Standalone smart-cd test script
tests\                             Pester 3.4 test suite, bootstrap tests, CI bootstrap script, startup measurement
tools\                             Install-Profile.ps1, Uninstall-Profile.ps1 (transactional local installers)
docs\                              Command reference, installation, architecture, configuration, testing, troubleshooting, compatibility
```

More: [docs/INSTALL.md](docs/INSTALL.md), [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/CONFIGURATION.md](docs/CONFIGURATION.md).

## Testing

```powershell
# PowerShell 7
pwsh -NoLogo -NoProfile -File .\tests\Run-Tests.ps1

# Windows PowerShell 5.1 (subset + compatibility checks)
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-Tests.ps1

# Existing module suites
pwsh -NoLogo -NoProfile -File .\Modules\N13.CDriveManager\Tests\Run-N13Tests.ps1
pwsh -NoLogo -NoProfile -File .\Modules\tests\smart-cd.tests.ps1

# Bootstrap CI check (clean archive, iex, no Git)
pwsh -NoLogo -NoProfile -File .\tests\Test-BootstrapCI.ps1

# Startup measurement (median of fresh pwsh starts)
pwsh -NoProfile -File .\tests\Measure-Startup.ps1
```

See [docs/TESTING.md](docs/TESTING.md) for coverage, results, test-scenario matrix and PSScriptAnalyzer notes.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Do not include personal paths, secrets, logs or `UninstallAudit` data in commits.

## License

MIT — see [LICENSE](LICENSE).
