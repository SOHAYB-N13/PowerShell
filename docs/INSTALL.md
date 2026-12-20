# Installation Guide

## One-command installation (recommended)

Run this in Windows PowerShell 5.1 or PowerShell 7:

```powershell
irm https://raw.githubusercontent.com/SOHAYB-N13/PowerShell/main/install.ps1 | iex
```

### What happens automatically

1. **Preflight:** detects Windows 10 22H2 / Windows 11, x64 or ARM64, the current PowerShell edition/version, the effective execution policy (stopping with a clear explanation if `Restricted`/`AllSigned` blocks unsigned profile scripts; policy is never changed automatically), and HTTPS connectivity to GitHub. Unsupported systems stop safely before any change. If an existing manifest is present, its installed version is detected and logged/displayed before updating.
2. **Project resolution and archive validation:** resolves the latest stable GitHub release (or `main` if no release exists) to a specific 40-character commit SHA, downloads `https://github.com/SOHAYB-N13/PowerShell/archive/<sha>.zip` over HTTPS, validates every archive path and the single `PowerShell-<sha>` root folder, and checks all required project files, runtime modules and `VERSION`.
3. **PowerShell 7 setup:** if the current shell is PowerShell 7.2+ it is used directly. Otherwise an existing `pwsh.exe` 7.2+ is used and the installer relaunches under it. If no PowerShell 7.2+ exists, the installer downloads the latest stable official release from `github.com/PowerShell/PowerShell`, verifies the official `hashes.sha256` SHA-256 checksum, extracts a portable copy to `%LOCALAPPDATA%\Programs\N13\PowerShell\<version>`, validates it, adds that folder to the **user** PATH (never machine PATH), and relaunches the installer with it. A relaunch guard prevents loops.
4. **Profile installation:** installs `Microsoft.PowerShell_profile.ps1` and all runtime modules from the validated archive into the current user's PowerShell 7 profile directory (`Documents\PowerShell`, respecting OneDrive/Documents redirection), writes `.n13-profile-manifest.json` with SHA-256 hashes, version and source commit, backs up any differing existing files, verifies every installed file and verifies that a fresh PowerShell 7 process can load the profile. On any failure, installed/changed files are rolled back from the backup.
5. **Summary:** shows the installed version, PowerShell version, install folder, profile path, confirmation command (`qa`), and update/uninstall commands. A short optional-tools notice appears only for missing optional features.

No Git, no administrator rights, no third-party PowerShell modules, no ExecutionPolicy changes and no system-wide settings are needed. Detailed logs are saved locally under `%LOCALAPPDATA%\N13\PowerShellPrivate\Logs\Install` (with user-profile paths replaced by `%USERPROFILE%`/`%LOCALAPPDATA%`/`%TEMP%`, and no credentials or environment dumps).

### Requirements and optional dependencies

| Classification | Item | Handling |
|---|---|---|
| Required | 64-bit Windows 10 22H2 (build 19045) or Windows 11, x64 or ARM64 | Checked before changes; unsupported systems stop safely |
| Required | PowerShell 7.2 or newer | Used when present; otherwise official portable PowerShell 7 is installed per-user and verified |
| Required | Profile runtime files bundled with the project | Downloaded at a pinned commit SHA and validated; no external PowerShell modules required |
| Optional | Git | Git shortcuts (`gs`, `ga`, ...) use it when present; installer prints the Git download link when absent and continues |
| Optional | WinRAR | Used by `x`; installer prints the WinRAR link when absent and continues |
| Optional | VS Code | Used by `vsc`/`vsf`; installer prints the VS Code link when absent and continues; auto-detected or set `N13_VSCODE_EXE` (see `docs/CONFIGURATION.md`) |
| Optional | winget | Adds package-manager entries to `N13.AppUninstaller` inventory when present |
| Optional | Python | Used for the `python` alias when installed; otherwise resolved from PATH |

Optional tools are never installed automatically.

## Update

Run the same one-command installation:

```powershell
irm https://raw.githubusercontent.com/SOHAYB-N13/PowerShell/main/install.ps1 | iex
```

- Detects the existing `.n13-profile-manifest.json`.
- Downloads the latest stable release revision, verifies it, and updates only files listed as N13-managed.
- Unrelated files in the profile directory are never touched.
- Locally modified N13-managed files are backed up first under `%LOCALAPPDATA%\N13\PowerShellPrivate\Backups\Install\pre-install-<timestamp>-<id>`.
- Repeated runs with the same version are idempotent (`Updated=0`, no new backup).
- If copying, hash verification or profile-load verification fails, changes are rolled back.

## Uninstall

```powershell
irm https://raw.githubusercontent.com/SOHAYB-N13/PowerShell/main/uninstall.ps1 | iex
```

You must type `UNINSTALL` to confirm; anything else (or non-interactive empty input) cancels with no changes. The uninstaller:

- Reads `.n13-profile-manifest.json` and validates every path.
- Moves only N13-managed files to `%LOCALAPPDATA%\N13\PowerShellPrivate\Backups\Install\uninstall-<timestamp>-<id>` (modified files are kept there too).
- Restores previous files from the latest `pre-install-*` backup for managed paths only.
- Removes empty directories that held only managed files.
- Preserves unrelated profile files, all private data (`%LOCALAPPDATA%\N13\PowerShellPrivate`), and PowerShell 7 (including any portable PowerShell 7 installed by the bootstrap).
- Verifies the manifest is gone; failures roll back moved files and the manifest.

Portable PowerShell 7 installed by the bootstrap remains at `%LOCALAPPDATA%\Programs\N13\PowerShell` and its user PATH entry is kept. Remove that folder manually only if you no longer need PowerShell 7.

### Local uninstall alternative

From a local repository copy:

```powershell
pwsh -NoProfile -File .\tools\Uninstall-Profile.ps1 -WhatIf   # preview
pwsh -NoProfile -File .\tools\Uninstall-Profile.ps1
```

For non-interactive automation with the root script: `pwsh -NoProfile -File .\uninstall.ps1 -Force` (use only after reviewing the target).

## Inspecting the scripts before running

The public scripts are plain, ASCII-only PowerShell and can be reviewed first:

```powershell
irm https://raw.githubusercontent.com/SOHAYB-N13/PowerShell/main/install.ps1 -OutFile install.ps1
notepad .\install.ps1
```

Security properties:

- Only official HTTPS endpoints: `raw.githubusercontent.com`, `api.github.com`, `github.com` (downloads verified against official checksums for PowerShell releases).
- Project archive is resolved to an explicit commit SHA before download; every archive entry must be under `PowerShell-<sha>/` with no rooted, drive, colon or `..` paths.
- Downloaded project files are never passed to `Invoke-Expression`; the installer runs a downloaded `pwsh.exe` only after SHA-256 verification against the official `hashes.sha256` asset.
- No credentials or passwords are requested; no ExecutionPolicy, registry policy or system-wide environment changes are made. The installer only reads the effective execution policy and stops safely with a recovery instruction if it blocks script files.
- Release resolution validates repository identity in GitHub API responses and exact download URLs.

## Advanced options (local `-File` usage)

When running from a local copy of the repository, existing installer tools remain available:

```powershell
# Preview without changing files
pwsh -NoProfile -File .\tools\Install-Profile.ps1 -WhatIf

# Install from local files to the default destination
pwsh -NoProfile -File .\tools\Install-Profile.ps1

# Custom destination and backup root
pwsh -NoProfile -File .\tools\Install-Profile.ps1 -Destination 'D:\Profiles\PowerShell' -BackupRoot 'D:\Backups\N13'
```

The root bootstrap also accepts advanced parameters when launched with `-File`:

| Parameter | Purpose |
|---|---|
| `-Ref <branch/tag/sha>` | Install a specific revision instead of the latest stable release |
| `-Destination <path>` | Override the profile directory |
| `-BackupRoot <path>` | Override pre-install/uninstall backup root |
| `-LogRoot <path>` | Override diagnostic log directory |
| `-LocalArchive <zip>` | Use a local project archive (must contain a single `PowerShell-<40-hex-sha>/` root with the full project) |
| `-AllowUnsupportedOS` | Testing/CI only; bypasses the Windows 10 22H2 / Windows 11 check |
| `-FromExtracted`, `-ExpectedSha`, `-Relaunched`, `-OriginalEdition` | Internal relaunch plumbing; not intended for direct use |

For isolated automated runs (also used by the project's tests), environment variables provide the same path overrides when executing through `Invoke-Expression`:

- `N13_INSTALL_DESTINATION`, `N13_INSTALL_BACKUP_ROOT`, `N13_INSTALL_LOG_ROOT`, `N13_INSTALL_LOCAL_ARCHIVE`, `N13_INSTALL_REF`, `N13_INSTALL_ALLOW_UNSUPPORTED_OS`
- `N13_UNINSTALL_DESTINATION`, `N13_UNINSTALL_BACKUP_ROOT`, `N13_UNINSTALL_LOG_ROOT`, `N13_UNINSTALL_LOCAL_ARCHIVE`, `N13_UNINSTALL_REF`

## Where files are stored

| Item | Location |
|---|---|
| Profile + runtime modules | `Documents\PowerShell` (PowerShell 7 current-user profile folder, honoring Documents redirection/OneDrive) |
| Installation manifest | `Documents\PowerShell\.n13-profile-manifest.json` (version, source commit, SHA-256 per file) |
| Pre-install / uninstall backups | `%LOCALAPPDATA%\N13\PowerShellPrivate\Backups\Install` |
| Installer logs | `%LOCALAPPDATA%\N13\PowerShellPrivate\Logs\Install` |
| Portable PowerShell 7 (only if auto-installed) | `%LOCALAPPDATA%\Programs\N13\PowerShell\<version>` |
| Private profile/audit data | `%LOCALAPPDATA%\N13\PowerShellPrivate\` |

## Validation scope and limitations

- Developed and tested locally on Windows 11 with PowerShell 7.6.11 and Windows PowerShell 5.1.
- GitHub Actions CI runs on Windows Server 2022/2025 with PowerShell 7 and Windows PowerShell 5.1; Windows Server is a compatibility proxy, not identical to Windows 10/11 client testing.
- Windows 10 22H2 detection and behavior are covered by unit tests and mocked/bootstrap plan tests; actual Windows 10 22H2 client validation requires a real Windows 10 machine and is not claimed.
- Live automatic PowerShell 7 download/install was executed under Windows PowerShell 5.1 with official PowerShell 7.7.1 into an isolated Unicode `%LOCALAPPDATA%` path (checksum verified, archive extracted, version validated, user PATH add/restore tested). A full public one-command bootstrap on a machine where PowerShell 7 is completely absent was not executed because the existing Program Files PowerShell 7 could not be hidden safely; the bootstrap decision/relaunch/loop paths are unit-tested and the 5.1-to-7 relaunch path is tested end-to-end.
- See `docs/TESTING.md` for the full test-scenario matrix and current results.
