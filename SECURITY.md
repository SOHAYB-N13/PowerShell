# Security Policy

## Reporting a vulnerability

Please report security issues privately to the repository maintainer (do not open a public issue for an exploitable problem). Include affected command, version, reproduction steps and impact. Do not attach real credentials, tokens, quarantine files or personal data.

## Security model

- **Local user tooling:** the profile runs with the current user's privileges. Commands that need administrator rights elevate explicitly (UAC) or tell you to run elevated.
- **Destructive operations:** `rmrf`, `netreset`, `pkill`, `u`/`re`, adapter enable/disable, git force/clean/undo, N13 cleanup and AppUninstaller removal validate inputs and require confirmation or `-WhatIf`/`-Confirm`. N13.CDriveManager routes every file deletion through a central safety guard.
- **Remote sessions:** `netreset` refuses to run in RDP/SSH sessions unless `-AllowRemoteSession` is specified; adapter restart is then skipped automatically.
- **Network restore:** `netreset-restore` restores static DNS only when recorded as static; DHCP DNS is reset to automatic.
- **Private local data separation:** all private data now lives outside the repository under `%LOCALAPPDATA%\N13\PowerShellPrivate\` (`Audit`, `Backups`, `Logs`, `LocalData`, `PrivateConfig`, `Recovery`). `backup-profile` and `tools\Install-Profile.ps1`/`Uninstall-Profile.ps1` default their backups to `...\PowerShellPrivate\Backups` (override with `-BackupRoot`), so backups are not written into the repository. `N13AU_AUDIT_ROOT` points to `...\PowerShellPrivate\Audit`. Legacy private folders previously kept inside the repo (`UninstallAudit`, `audit`, `verification`, `Backups`, `Help`, `.workbuddy-ai`, legacy `Scripts`, root `*.bak-*`, inert `powershell.config.json`) were moved to the private root after verified copies (residual System-protected GameLoop quarantine files that could not be deleted were moved to `PowerShellPrivate\Recovery\UninstallAuditResidual`). Local installed third-party modules remain in place for compatibility and are git-ignored.
- **Privacy documentation:** `.gitignore` is retained as defense in depth; no private data is stored in the repository merely because it is ignored.
- **Encryption:** `enc`/`dec` use PBKDF2-SHA256 (150,000 iterations), AES-256-CBC and HMAC-SHA256 in an encrypt-then-MAC v2 format. The MAC is verified in constant time before decryption or any output. Corrupted/unknown `N13ENC*` version headers are rejected explicitly; legacy v1 files (no MAC) still decrypt. Key-material byte arrays are cleared in `finally`; .NET password strings cannot be reliably zeroed. `keygen` writes plaintext key/IV JSON only when you pass a path and copies keys to the clipboard unless `-NoClipboard`. This is custom engineering using standard primitives and has **not** been independently audited; do not use it as the only protection for critical secrets.
- **WinRAR `x`:** the `-p` password value is never placed on the WinRAR command line; WinRAR prompts interactively instead. Non-interactive password extraction is therefore not supported by `x`.
- **Elevation helper:** `Modules\elevation.ps1` sends elevated commands via `-EncodedCommand` (UTF-16LE base64) without `-ExecutionPolicy Bypass` and supports `-WhatIf`; callers escape embedded paths. `sudo` still intentionally executes the typed command elevated via encoded Invoke-Expression; review before confirming UAC.
- **External calls:** `weather` contacts wttr.in; `qr` sends the supplied text to api.qrserver.com; `shorten-url` sends URLs to is.gd; `myip` contacts ipify.org and ipwho.is over HTTPS; `speedtest` downloads from speedtest.ftp.otenet.gr over HTTPS. Do not pass secrets to these commands.
- **Clipboard:** generator/hash/base64 helpers write to the shared clipboard; use `-NoClipboard` where available or clear the clipboard afterwards.
- **Elevation:** `sudo` intentionally runs the typed command elevated via an encoded command; review the command before confirming UAC. `N13.CDriveManager`'s elevation helper uses `-ExecutionPolicy Bypass` only for the elevated child process.
- **Windows PowerShell 5.1:** only shared/helper modules are supported there; the main profile and `N13.AppUninstaller` require PowerShell 7.

## Before publishing a fork

Run a publication scan: ensure `UninstallAudit/`, `Backups/`, `Help/`, `verification/`, `audit/`, `Scripts/`, `*.bak*`, third-party module directories and any local logs/config are not tracked. Do not rely on `.gitignore` alone; inspect `git status` and the staged file list.
