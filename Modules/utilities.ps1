# ═══════════════════════════════════════════════════════════════════════════════
# 🛠️ Utility Functions
# ═══════════════════════════════════════════════════════════════════════════════

function weather {
    param([string]$city = "Tehran")
    
    try {
        $response = Invoke-RestMethod -Uri "https://wttr.in/${city}?format=3" -TimeoutSec 5 -ErrorAction Stop
        Write-Host $response -ForegroundColor Cyan
    } catch {
        Write-Host "✗ Unable to fetch weather" -ForegroundColor Red
    }
}

function qr {
    param([Parameter(Mandatory)][string]$text)
    
    $url = "https://api.qrserver.com/v1/create-qr-code/?size=300x300&data=$([uri]::EscapeDataString($text))"
    Start-Process $url
}

function shorten-url {
    param([Parameter(Mandatory)][string]$url)
    
    try {
        $response = Invoke-RestMethod -Uri "https://is.gd/create.php?format=simple&url=$([uri]::EscapeDataString($url))" -TimeoutSec 5 -ErrorAction Stop
        Write-Host "Short URL: " -NoNewline
        Write-Host $response -ForegroundColor Green
        Set-Clipboard -Value $response
        Write-Host "✓ Copied to clipboard" -ForegroundColor DarkGray
    } catch {
        Write-Host "✗ Failed to shorten URL" -ForegroundColor Red
    }
}

function calc {
    param([Parameter(Mandatory)][string]$expression)
    
    try {
        $result = [System.Data.DataTable]::new().Compute($expression, $null)
        Write-Host "= $result" -ForegroundColor Green
    } catch {
        Write-Host "✗ Invalid expression: $expression" -ForegroundColor Red
    }
}

function base64-encode {
    param([Parameter(Mandatory)][string]$text)
    
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($text)
    $encoded = [Convert]::ToBase64String($bytes)
    Write-Host $encoded -ForegroundColor Green
    Set-Clipboard -Value $encoded
}

function base64-decode {
    param([Parameter(Mandatory)][string]$encoded)
    
    try {
        $bytes = [Convert]::FromBase64String($encoded)
        $decoded = [System.Text.Encoding]::UTF8.GetString($bytes)
        Write-Host $decoded -ForegroundColor Green
    } catch {
        Write-Host "✗ Invalid base64 string" -ForegroundColor Red
    }
}

function url-encode {
    param([Parameter(Mandatory)][string]$text)
    
    $encoded = [uri]::EscapeDataString($text)
    Write-Host $encoded -ForegroundColor Green
    Set-Clipboard -Value $encoded
}

function url-decode {
    param([Parameter(Mandatory)][string]$text)
    
    $decoded = [uri]::UnescapeDataString($text)
    Write-Host $decoded -ForegroundColor Green
    Set-Clipboard -Value $decoded
}

function hash {
    param(
        [Parameter(Mandatory)][string]$file,
        [ValidateSet("SHA256", "SHA1", "MD5", "SHA384", "SHA512")]
        [string]$algorithm = "SHA256"
    )
    
    if (-not (Test-Path $file)) {
        Write-Host "✗ File not found: $file" -ForegroundColor Red
        return
    }
    
    $fileHash = (Get-FileHash -Path $file -Algorithm $algorithm).Hash
    Write-Host "${algorithm}: " -NoNewline
    Write-Host $fileHash -ForegroundColor Green
    Set-Clipboard -Value $fileHash
}

# ═══════════════════════════════════════════════════════════════════════════════
# ⏰ Date & Time Utilities
# ═══════════════════════════════════════════════════════════════════════════════

function now { Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
function today { Get-Date -Format "yyyy-MM-dd" }
function timestamp { [DateTimeOffset]::Now.ToUnixTimeSeconds() }

# ═══════════════════════════════════════════════════════════════════════════════
# 🔐 Password & Security
# ═══════════════════════════════════════════════════════════════════════════════

function Get-VsCodeExecutable {
    <#
    .SYNOPSIS
        Locate the VS Code GUI executable (Code.exe) for the current user or machine.
    #>
    [CmdletBinding()]
    param()
    $candidates = New-Object 'System.Collections.Generic.List[string]'
    if ($env:N13_VSCODE_EXE) { $candidates.Add($env:N13_VSCODE_EXE) }
    if ($env:LOCALAPPDATA) { $candidates.Add((Join-Path $env:LOCALAPPDATA 'Programs\Microsoft VS Code\Code.exe')) }
    if ($env:ProgramFiles) { $candidates.Add((Join-Path $env:ProgramFiles 'Microsoft VS Code\Code.exe')) }
    if (${env:ProgramFiles(x86)}) { $candidates.Add((Join-Path ${env:ProgramFiles(x86)} 'Microsoft VS Code\Code.exe')) }
    $codeCmd = Get-Command code.exe, code.cmd, code -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($codeCmd -and $codeCmd.Source) {
        $dir = Split-Path -Parent $codeCmd.Source
        if ((Split-Path -Leaf $dir) -ieq 'bin') { $dir = Split-Path -Parent $dir }
        $candidates.Add((Join-Path $dir 'Code.exe'))
    }
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return $c }
    }
    return $null
}

# Cryptographically random password helper (works on PowerShell 5.1 and 7+).
function New-N13SecurePassword {
    [CmdletBinding()]
    param(
        [ValidateRange(4, 256)][int]$length = 16,
        [switch]$special
    )
    $chars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
    if ($special) { $chars += "!@#$%^&*()_+-=[]{}|;:,.<>?" }
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $bytes = New-Object byte[] 1
        $limit = 256 - (256 % $chars.Length)
        $sb = New-Object System.Text.StringBuilder
        while ($sb.Length -lt $length) {
            $rng.GetBytes($bytes)
            if ($bytes[0] -lt $limit) { [void]$sb.Append($chars[$bytes[0] % $chars.Length]) }
        }
        return $sb.ToString()
    }
    finally { $rng.Dispose() }
}

function gen-password {
    <#
    .SYNOPSIS
        Generate a cryptographically random password, print it, and copy it to the clipboard.
    #>
    [CmdletBinding()]
    param(
        [ValidateRange(4, 256)][int]$length = 16,
        [switch]$special,
        [switch]$NoClipboard
    )

    $password = New-N13SecurePassword -length $length -special:$special

    Write-Host "Password: " -NoNewline
    Write-Host $password -ForegroundColor Green
    if (-not $NoClipboard) {
        Set-Clipboard -Value $password
        Write-Host "✓ Copied to clipboard" -ForegroundColor DarkGray
    }
}

function gen-ssh-key {
    <#
    .SYNOPSIS
        Create a new ed25519 SSH key without a passphrase (explicitly confirmed).
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param([ValidateNotNullOrEmpty()][string]$name = "id_rsa")

    if ([System.Management.Automation.WildcardPattern]::ContainsWildcardCharacters($name) -or $name -match '[\\/]') {
        Write-Error "Key name must be a simple file name: $name"
        return
    }
    $sshKeyGen = Get-Command ssh-keygen.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $sshKeyGen) { Write-Error "ssh-keygen.exe was not found on PATH."; return }

    $sshPath = Join-Path $HOME '.ssh'
    $keyPath = Join-Path $sshPath $name
    if (Test-Path -LiteralPath $keyPath) {
        Write-Error "SSH key already exists and will not be overwritten: $keyPath"
        return
    }
    if (-not $PSCmdlet.ShouldProcess($keyPath, 'Generate an unencrypted ed25519 SSH key')) { return }

    try {
        if (-not (Test-Path -LiteralPath $sshPath)) { $null = New-Item -ItemType Directory -Path $sshPath -Force -ErrorAction Stop }
        $argLine = '-t ed25519 -f "{0}" -N "" -q' -f $keyPath
        $proc = Start-Process -FilePath $sshKeyGen.Source -ArgumentList $argLine -NoNewWindow -Wait -PassThru -ErrorAction Stop
        if ($proc.ExitCode -ne 0) { Write-Error "ssh-keygen failed with exit code $($proc.ExitCode)."; return }
        Write-Host "✓ SSH key created (no passphrase): $keyPath" -ForegroundColor Green
    }
    catch {
        Write-Error ("SSH key generation failed: {0}" -f $_.Exception.Message)
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
# 📝 Notes & Todo
# ═══════════════════════════════════════════════════════════════════════════════

function note {
    param([string]$text)
    
    $notesFile = "$HOME\notes.txt"
    "$((Get-Date -Format 'yyyy-MM-dd HH:mm')) - $text" | Add-Content $notesFile
    Write-Host "✓ Note saved to notes.txt" -ForegroundColor Green
}

function notes {
    $notesFile = "$HOME\notes.txt"
    if (Test-Path $notesFile) {
        Get-Content $notesFile
    } else {
        Write-Host "No notes found" -ForegroundColor Yellow
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
# 🎮 Fun Commands
# ═══════════════════════════════════════════════════════════════════════════════

function coin {
    $result = if ((Get-Random -Minimum 0 -Maximum 2) -eq 0) { "Head" } else { "Tail" }
    Write-Host "🪙 $result" -ForegroundColor Yellow
}

function roll {
    param([int]$sides = 6)
    Write-Host "🎲 $(Get-Random -Minimum 1 -Maximum ($sides + 1))" -ForegroundColor Yellow
}

# ═══════════════════════════════════════════════════════════════════════════════
# 📊 Quick Stats
# ═══════════════════════════════════════════════════════════════════════════════

function count-lines {
    param([string]$path = ".", [string]$ext = "*")
    
    Get-ChildItem -Path $path -Include $ext -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -match '\.(py|js|ts|ps1|sh|java|cpp|cs|go|rs)$' } |
        ForEach-Object { (Get-Content $_.FullName).Count } |
        Measure-Object -Sum |
        Select-Object -ExpandProperty Sum
}
# تابع داخلی مشترک
function _OpenInVSCode {
    param([string]$Path)

    $vsCodePath = Get-VsCodeExecutable
    if (-not $vsCodePath) {
        Write-Host "✗ VS Code (Code.exe) not found. Set N13_VSCODE_EXE or install VS Code." -ForegroundColor Red
        return
    }

    $target = $Path
    if ($target -and (Test-Path -LiteralPath $target)) {
        $target = (Resolve-Path -LiteralPath $target).ProviderPath
    }

    try {
        Start-Process -FilePath $vsCodePath -ArgumentList ('"{0}"' -f $target)
        if (Test-Path -LiteralPath $target -PathType Container) {
            Write-Host "✓ VS Code project opened for: $target" -ForegroundColor Green
        } else {
            Write-Host "✓ VS Code file opened for: $target" -ForegroundColor Green
        }
    }
    catch {
        Write-Error ("Failed to launch VS Code: {0}" -f $_.Exception.Message)
    }
}

# دستور اصلی (فایل یا پوشه)
function vsc {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )
    _OpenInVSCode -Path $Path
}

# میانبر برای باز کردن پوشه (پروژه)
function vsf {
    [CmdletBinding()]
    param(
        [string]$Folder = "."
    )
    $resolved = Resolve-Path -LiteralPath $Folder -ErrorAction SilentlyContinue
    if (-not $resolved) {
        Write-Host "✗ Folder not found: $Folder" -ForegroundColor Red
        return
    }
    _OpenInVSCode -Path $resolved.ProviderPath
}