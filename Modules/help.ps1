# ═══════════════════════════════════════════════════════════════════════════════
# 📖 Help & Quick Access – Full Profile Reference
# ═══════════════════════════════════════════════════════════════════════════════

function quick-access {
    Write-Host @"

╔══════════════════════════════════════════════════════════════════════════════╗
║                    📖 N13 PowerShell Profile Help                             ║
╠══════════════════════════════════════════════════════════════════════════════╣

📁 Navigation:
  .., ..., ...., .....     - Go up directories
  ~, -, docs, downloads, desktop, projects
  cd <name>                - Smart cd: normal first, else auto system-wide search
  cd -Refresh              - Rebuild the smart search index cache
  cdf / jump / goto <name> - Search the whole system and jump (zoxide-style)
  Add-SmartCdRoot <path>   - Add a folder to the smart search roots

📄 File Operations:
  ll [filter]              - List files with icons (-a: include hidden, -l: details)
  la                       - All files (including hidden)
  lt                       - Last 10 files by modification time
  lsize                    - Largest 10 files
  mkcd <dir>               - Create and enter directory
  rmrf <path>              - SAFE recursive delete (validates path; prompts; supports -WhatIf)
  touch <file>             - Create or update file
  cpdir <src> <dst>        - Copy directory
  mvdir <src> <dst>        - Move directory
  tree [path] [depth]      - Visual folder tree (-a to include hidden)
  x <archive> [-p pwd] [-o dest]  - Extract with WinRAR (requires WinRAR; -p warns about command line)
  zip <path> [-output a.zip]      - Create zip archive
  Compare-Files <f1> <f2>  - Compare two files by hash
  clean-temp [-WhatIf]     - Delete temp files older than 7 days (reports real count/bytes)

🔍 Search:
  Find-File <pattern> [-path .] [-exact] [-i]   - Search file names
  Find-Text <pattern> [-path .] [-ext *.ps1]    - Search inside files (regex validated)
  Find-Large [minMB] [-path .]                  - Large file finder
  Find-Old [days] [-path .]                     - Old file finder
  get-largest [-Path .] [-Top N]                - Read-only directory size analysis

🔧 Git Shortcuts:
  gs, ga, gc, gp, gpf, gpl, gplr, glog, gdiff, gdiffc
  gclone <url>, gco <branch>, gcb <branch>, gbr, gfetch
  gstash, gstashp, gmerge <branch>, gundo, gclean
  gac <msg>                - git add . && git commit -m
  (gpf / gundo / gclean support -WhatIf and ask for confirmation)

💻 System Info:
  disk                     - Drive usage (all file system drives)
  drive <letter>           - Details for one drive (e.g. drive D)
  myip                     - Local & public IP with geolocation (HTTPS)
  sysinfo                  - OS, CPU, RAM, GPU, Disk C:
  top                      - Live process monitor (Ctrl+C to exit)
  which <cmd>              - Resolve alias / function / cmdlet / app source
  plist [name]             - Process list (name, CPU, memory)
  pkill <name>             - Stop processes by exact name (confirmation, no wildcards)
  pinfo <name>             - All details of a process
  s -on | s -off           - Restart into Safe Mode / back to normal (admin, confirmed)

🌐 Network:
  ports [-a]               - Listening ports (or all connections)
  ping-test [host]         - Ping with latency
  speedtest                - Quick download speed test (-WhatIf to preview)
  test-internet            - Ping google, cloudflare, github
  netreset                 - Full network reset + safe optimization (admin; confirms; supports -WhatIf)
      netreset -Diagnostics              - read-only report (no admin needed)
      netreset -WhatIf                   - preview without changing anything
      netreset -ResetOnly                - reset only, skip optimization
      netreset -ResetFirewall            - also reset Windows Firewall (opt-in)
      netreset -SkipAdapterRestart       - do not bounce physical adapters
      netreset -AllowRemoteSession       - allow RDP/SSH session (adapter restart auto-skipped)
  netreset-restore [-BackupPath p]  - Restore firewall/proxy/DNS from a backup
  netrestart [adapter]     - Restart a network adapter (admin, confirmed)
  netpri                   - Set network adapter priorities (admin, confirmed, -WhatIf)
  E-Net / D-Net            - Enable/disable a network adapter (confirmed)

📋 Clipboard:
  clip-copy <text>         - Copy to clipboard
  clip-paste               - Paste from clipboard
  clip-file <file>         - Copy file content to clipboard

🛠️ Utilities:
  weather [city]           - Weather (wttr.in, default: Tehran)
  qr <text>                - Generate QR code in browser (text is sent to api.qrserver.com)
  shorten-url <url>        - Shorten URL via is.gd & copy
  calc <expression>        - Safe calculator (e.g. "2+2*8")
  base64-encode/decode     - Base64 encode/decode
  url-encode/decode        - URL encode/decode
  hash <file> [-algorithm] - File checksum & copy
  gen-password [-length 16] [-special] [-NoClipboard] - Secure random password
  gen-ssh-key [name]       - Generate ed25519 SSH key (refuses overwrite; confirmed)
  note <text> / notes      - Save / view notes (~/notes.txt, plaintext)
  now, today, timestamp    - Current date/time helpers
  count-lines [-path .]    - Count lines of code
  coin, roll               - Flip coin / roll dice

💻 Editor Shortcuts:
  vsc <file|folder>        - Open in VS Code (auto-detects LocalAppData/Program Files)
  vsf [folder]             - Open folder as project (default: current)

🔐 Encryption (password-based, v2 authenticated):
  enc <path> [-Recurse] [-DeleteOriginal] [-OutDir]  - Encrypt file(s)/folder
  dec <path> [-DeleteEncrypted] [-OutDir]            - Decrypt .n13enc files
  keygen [output.json] [-NoClipboard]                - Generate random key/IV
  (v2 = AES-256-CBC + HMAC-SHA256; legacy v1 files still decrypt)

🧹 Cleanup & RAM:
  Clear-CDriveSpace [-WhatIf] [-DryRun] - Interactive C: drive cleanup (lazy-loads module)
  raminfo                  - Show RAM details in MB
  ramcl                    - Safe GC housekeeping + measured free-memory change in MB

📦 App Manager (Deep Uninstaller; auto-loads on first use):
  apps [search] [-Details] [-All] [-IncludeWinget] [-Json]
                           - Multi-source app inventory (registry 32/64,
                             AppX/MSIX, winget, choco, scoop, portable)
  appinfo <id|name> [-Scan]  - Details, evidence, native uninstaller, components
  appdetails                 - Alias for appinfo
  appscan <id|name> [-Clean] - Read-only residual scan (or staged cleanup)
  rmapp <id|name> [-Plan] [-Deep|-Standard|-ResidualOnly] [-Yes]
                           - Native uninstall + verified deep cleanup
  appaudit [-Last N] [-Show] - Previous removal sessions and reports
  Restore-AURemoval -Last    - Restore quarantined files + registry backups

  Safety: dry-run first, explicit confirmations, registry exported before
  deletion, files quarantined, shared/Windows/personal data protected,
  audit + Markdown/JSON reports in ~\Documents\PowerShell\UninstallAudit
  (override with env N13AU_AUDIT_ROOT; audit data is never committed to Git)

🔐 Admin:
  sudo <command>           - Run any command as administrator
  sudo-admin               - Open new privileged PowerShell window

📁 Quick Dirs:
  docs, downloads, desktop, projects   - Jump to common locations

⏱️ Timer:
  run-timer <25s|5m|3h|1h30m|2m30s|HH:MM:SS> - Countdown timer (Ctrl+C cancels)

🚀 Startup / System:
  N13-Download, N13-Hack, roze   - Custom local scripts (machine-specific paths)
  local                    - Launch LocalSend
  u / re (alias r)         - Shutdown / Restart (confirmed, -WhatIf supported)

🔄 Profile:
  reload                   - Reload profile; new functions/aliases persist globally
  edit-profile             - Open profile in editor
  backup-profile           - Timestamped backup under Backups\profile-backups
  qa                       - Show this help text
  help-profile             - Same as quick-access

╚══════════════════════════════════════════════════════════════════════════════╝
"@ -ForegroundColor Cyan
}

Set-Alias -Name qa -Value quick-access -Scope Global

function help-profile {
    quick-access
}
