# Troubleshooting

## One-command installer (`install.ps1`)

- **Check the log first:** details are saved under `%LOCALAPPDATA%\N13\PowerShellPrivate\Logs\Install` (paths are sanitized; no credentials are logged). The console prints the exact log path on failure.
- **Unsupported OS / architecture:** the installer supports 64-bit Windows 10 22H2 (build 19045) or Windows 11 on x64/ARM64 and stops before making changes on other systems. `-AllowUnsupportedOS` (or `N13_INSTALL_ALLOW_UNSUPPORTED_OS=1`) exists only for CI/testing.
- **Network or TLS failure:** it needs HTTPS access to `api.github.com`, `github.com` and (when PowerShell 7 is missing) PowerShell release assets on `github.com`. Wait a moment and run the same command again; interrupted downloads are retried up to 3 times and partial files are deleted.
- **PowerShell 7 missing:** the installer downloads the latest official stable PowerShell 7 release, verifies `hashes.sha256`, installs it under `%LOCALAPPDATA%\Programs\N13\PowerShell\<version>` and relaunches automatically. If a folder already exists there without a working PowerShell 7, rename/remove that folder and run the command again.
- **Rollback:** if copying, hash verification or profile-load verification fails, files changed by that run are restored from the pre-install backup and the old manifest is restored. No partial profile is left behind.
- **Update mentally changed files:** locally modified managed files are backed up under `%LOCALAPPDATA%\N13\PowerShellPrivate\Backups\Install\pre-install-*` before being replaced. Unrelated files are never touched.
- **Optional tools notice:** Git (git shortcuts) and WinRAR (`x`) are optional; the installer prints their download links when missing and still succeeds.
- **Inspect before running:** `irm https://raw.githubusercontent.com/SOHAYB-N13/PowerShell/main/install.ps1 -OutFile install.ps1`, review it, then run `.\install.ps1`. Advanced options are in `docs\INSTALL.md`.
- **Execution policy blocked:** the installer never changes execution policy and stops safely with an explanation if the effective policy is `Restricted` or `AllSigned` (unsigned profile scripts cannot load). Allow local scripts for your user if your organization permits it (for example `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`), then run the same command again.

## One-command uninstaller (`uninstall.ps1`)

- It asks you to type `UNINSTALL`; anything else cancels without changes. Non-interactive empty input also cancels.
- Offline or local alternative: `pwsh -NoProfile -File .\tools\Uninstall-Profile.ps1 -WhatIf` then run without `-WhatIf`. Root script supports `-Force` for deliberate automation after review.
- Uninstall moves only manifest-listed files to `%LOCALAPPDATA%\N13\PowerShellPrivate\Backups\Install\uninstall-*`, restores prior pre-install files, and keeps unrelated files, private data and PowerShell 7. Remove `%LOCALAPPDATA%\Programs\N13\PowerShell` manually only if you no longer want the portable PowerShell 7.

## The profile does not load / commands are missing

- Run `pwsh -NoLogo -NoProfile -File .\tests\Run-Tests.ps1` to check syntax and module import.
- The loader prints a warning when a module file is missing from `Modules\`. Ensure the whole `Modules\` folder (including `N13.CDriveManager`, `AppUninstaller`, `N13.AppUninstaller`) was copied.
- If you installed via `tools\Install-Profile.ps1`, check `$HOME\Documents\PowerShell\.n13-profile-manifest.json`.

## `reload` did not pick up changes

`reload` promotes functions/aliases defined directly by the profile into global scope. Changes inside a real module (`N13.CDriveManager`, `N13.AppUninstaller`) are refreshed with `Import-Module <manifest> -Force -Global` (or call `Initialize-N13CDriveManager` / let `N13.AppUninstaller` reload in a new session). If a function was deleted from the profile source, remove the old global function (`Remove-Item Function:\OldName`).

## `vsc` / `vsf` cannot find VS Code

Set `N13_VSCODE_EXE` to the full path of `Code.exe`, or ensure VS Code is installed in `%LOCALAPPDATA%\Programs\Microsoft VS Code` / `Program Files\Microsoft VS Code` / on PATH.

## Prompt shows an old exit code

The prompt preserves the real `$LASTEXITCODE` of your previous native command. Inside a git repo, a red `[✗ N]` now means your last command really exited with N. Use `$LASTEXITCODE` in the shell to inspect it.

## `netreset` refuses to run

- It requires Administrator (it self-elevates) and refuses in RDP/SSH sessions. Run locally, or pass `-AllowRemoteSession` (adapter restart is skipped automatically). Use `-Diagnostics` for a read-only report, `-WhatIf` to preview.
- Confirmation prompt: answer yes, or use `-Confirm:$false` only for deliberate unattended runs.

## `netreset-restore` and DNS

New backups write `dns_static.json`. Old backups are interpreted using `ipinterface.json` DHCP state; rows with no DNS-mode information are skipped rather than guessed. DHCP DNS is reset to automatic, never converted to static.

## `rmrf` refuses a path

`rmrf` refuses wildcards, reparse points, drive roots, Windows/Program Files/ProgramData, the user profile root/ancestors, other user profiles, personal folders (Documents/Desktop/Downloads/Pictures/Videos/Music/etc.) and AppData container roots. Use `Remove-Item -LiteralPath` manually if you really need to delete one of those (not recommended), or `clean-temp`/`Clear-CDriveSpace` for caches/temp.

## `Clear-CDriveSpace` or `Get-N13CDriveInfo` not found

`Modules\cleanup.ps1` defines proxies; they load `N13.CDriveManager` from `Modules\N13.CDriveManager\N13.CDriveManager.psd1`. Ensure the folder is complete. For `-WhatIf`/`-DryRun` no deletion is performed.

## `apps` / `rmapp` not found

`N13.AppUninstaller` is auto-loaded from `Modules\N13.AppUninstaller` via PSModulePath. Ensure that folder exists under `Documents\PowerShell\Modules` (or your custom profile `Modules` folder if it is on PSModulePath), and that you run PowerShell 7+.

## Audit data grows large / privacy

`UninstallAudit\` can grow quickly (quarantined applications). It is never committed to Git. To relocate for future sessions set `N13AU_AUDIT_ROOT` (e.g. `%LOCALAPPDATA%\N13\AppUninstaller\Audit`) before starting PowerShell, and review/remove old sessions manually; the tooling never deletes them automatically. If you move existing sessions, update `N13AU_AUDIT_ROOT` to the new location so `appaudit`/`Restore-AURemoval -Last` find them.

## Startup is slow

`tests\Measure-Startup.ps1` reports medians. Heavy modules are lazy; if startup is slow, check for third-party profile files in `Documents\PowerShell\profile.ps1` (not managed by this project), antivirus scanning, or run `pwsh -NoLogo -NoProfile -Command` timing as a baseline.

## `netpri` rollback

- Apply a plan with `netpri`; a checksummed backup is saved under `%LOCALAPPDATA%\N13\NetPriority`.
- Preview restore with `netpri -Restore -WhatIf`, then run `netpri -Restore` (or `-BackupPath <file>`). Interfaces are matched by `InterfaceGuid`; only metrics still equal to the value netpri set are restored. Missing adapters or metrics changed elsewhere are skipped and reported.

## `top` shows percentages instead of cumulative CPU seconds

`top` samples process CPU time twice over `-refresh` seconds and displays `CPU(%)` relative to total logical CPU capacity. It exits after `-Samples` (default 10); use `-Continuous` to run until Ctrl+C.

## WinRAR extraction asks for the password

`x` no longer passes a password value on the WinRAR command line. Pass `-p` (any value) and type the password when WinRAR prompts. Non-interactive password extraction is not supported; use another tool for unattended extraction.

## Profile backup and restore

`backup-profile` stores `%LOCALAPPDATA%\N13\PowerShellPrivate\Backups\ProfileBackups\profile-<timestamp>-<id>` (override with `-BackupRoot`) with `manifest.json`; `Restore-ProfileBackup -WhatIf` previews, and restore rejects any backup whose SHA-256 manifest no longer matches. Replaced files are saved under `<backup root>\pre-restore-*`. Installer/uninstaller backups default to `%LOCALAPPDATA%\N13\PowerShellPrivate\Backups\Install`.

## Encrypted file says "Authentication failed" or "Unsupported ... version header"

The password is wrong or the `.n13enc` file was modified/corrupted. v2 files include an HMAC-SHA256 tag. Legacy v1 files have no integrity check and are decrypted on a best-effort basis.
