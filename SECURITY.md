# Security Policy

## Reporting a vulnerability

Please report security issues privately to the repository maintainer (do not open a public issue for an exploitable problem). Include affected command, version, reproduction steps and impact. Do not attach real credentials, tokens, quarantine files or personal data.

## Security model

- **Local user tooling:** the profile runs with the current user's privileges. Commands that need administrator rights elevate explicitly (UAC) or tell you to run elevated.
- **Destructive operations:** `rmrf`, `netreset`, `pkill`, `u`/`re`, adapter enable/disable, git force/clean/undo, N13 cleanup and AppUninstaller removal validate inputs and require confirmation or `-WhatIf`/`-Confirm`. N13.CDriveManager routes every file deletion through a central safety guard.
- **Remote sessions:** `netreset` refuses to run in RDP/SSH sessions unless `-AllowRemoteSession` is specified; adapter restart is then skipped automatically.
- **Network restore:** `netreset-restore` restores static DNS only when recorded as static; DHCP DNS is reset to automatic.
- **Secrets and quarantined data:** `UninstallAudit\` may contain quarantined application files, credential/config files, device identifiers and registry exports. It is ignored by Git and must never be published. Use `N13AU_AUDIT_ROOT` to move it outside the repository (for example `%LOCALAPPDATA%\N13\AppUninstaller\Audit`). Quarantine is not encrypted; protect the machine/account and purge old sessions manually.
- **Encryption:** `enc`/`dec` use PBKDF2-SHA256 (150,000 iterations), AES-256-CBC and HMAC-SHA256 in an encrypt-then-MAC v2 format; legacy v1 files (no MAC) still decrypt. `keygen` writes plaintext key/IV JSON only when you pass a path and copies keys to the clipboard unless `-NoClipboard`. The cryptography has not been independently audited; do not use it as the only protection for critical secrets.
- **External calls:** `weather` contacts wttr.in; `qr` sends the supplied text to api.qrserver.com; `shorten-url` sends URLs to is.gd; `myip` contacts ipify.org and ipwho.is over HTTPS; `speedtest` downloads from speedtest.ftp.otenet.gr over HTTPS. Do not pass secrets to these commands.
- **Clipboard:** generator/hash/base64 helpers write to the shared clipboard; use `-NoClipboard` where available or clear the clipboard afterwards.
- **Elevation:** `sudo` intentionally runs the typed command elevated via an encoded command; review the command before confirming UAC. `N13.CDriveManager`'s elevation helper uses `-ExecutionPolicy Bypass` only for the elevated child process.
- **Windows PowerShell 5.1:** only shared/helper modules are supported there; the main profile and `N13.AppUninstaller` require PowerShell 7.

## Before publishing a fork

Run a publication scan: ensure `UninstallAudit/`, `Backups/`, `Help/`, `verification/`, `audit/`, `Scripts/`, `*.bak*`, third-party module directories and any local logs/config are not tracked. Do not rely on `.gitignore` alone; inspect `git status` and the staged file list.
