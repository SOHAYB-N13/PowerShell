# ═══════════════════════════════════════════════════════════════════════════════
# 🔐 Sudo - Run as Administrator
# ═══════════════════════════════════════════════════════════════════════════════

function sudo {
    <#
    .SYNOPSIS
        Run a command as Administrator.
    .DESCRIPTION
        Elevates to a new interactive elevated PowerShell window, preserves the
        current directory and keeps quoting exactly as typed. The elevated
        window stays open so interactive scripts (Read-Host / menus) work.
        Use `sudo -Quiet <cmd>` to run a non-interactive command invisibly and
        see its output + exit code here in the current console.
        Running `sudo` with no command opens an elevated shell in this folder.
    .EXAMPLE
        sudo Get-Service BITS
        sudo roze
        sudo Remove-Item 'C:\Program Files\Temp App\logs' -Recurse -Force
        sudo -Quiet ipconfig /flushdns
    #>

    # Rebuild the typed command with original quoting (safe against $args -join)
    $line = $MyInvocation.Line
    $rest = $null
    if ($line) {
        $tokens = $null; $errs = $null
        [System.Management.Automation.Language.Parser]::ParseInput($line, [ref]$tokens, [ref]$errs) | Out-Null
        if ($tokens -and $tokens.Count -gt 0) {
            $off = $MyInvocation.OffsetInLine - 1
            $nameToken = $tokens | Where-Object { $_.Extent.StartOffset -eq $off } | Select-Object -First 1
            if (-not $nameToken) { $nameToken = $tokens[0] }
            $start = $nameToken.Extent.EndOffset
            $end = $line.Length
            foreach ($t in $tokens) {
                if ($t.Extent.StartOffset -lt $start) { continue }
                if ($t.Kind -in 'Pipe', 'StatementSeparator', 'And', 'Or') { $end = $t.Extent.StartOffset; break }
            }
            $rest = $line.Substring($start, $end - $start).Trim()
        }
    }

    $cwd = (Get-Location).Path

    # No command -> open an elevated shell in the current folder
    if (-not $rest) {
        Start-Process pwsh.exe -Verb RunAs -WorkingDirectory $cwd
        return
    }

    # If the whole command is one quoted string (e.g. a pipeline), unquote it
    if ($rest.Length -ge 2 -and (($rest[0] -eq '"' -and $rest[-1] -eq '"') -or ($rest[0] -eq "'" -and $rest[-1] -eq "'"))) {
        $rest = $rest.Substring(1, $rest.Length - 2)
    }

    # Optional quiet mode: capture output and show it in this console instead of a window
    $quiet = $false
    if ($rest -match '^-(Quiet|q)(\s+|$)') {
        $quiet = $true
        $rest = $rest -replace '^-(Quiet|q)(\s+|$)', ''
    }

    # Embed the command + cwd as base64 (env vars do NOT reach elevated processes)
    $cwdB64 = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cwd))
    $cmdB64 = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($rest))

    Write-Host "🔐 Elevating: $rest" -ForegroundColor Cyan

    if ($quiet) {
        # Same-console mode: hidden elevated process, output captured and replayed
        $outFile = Join-Path $env:TEMP ("sudo_out_{0}_{1}.txt" -f $PID, [guid]::NewGuid().ToString('N').Substring(0, 6))
        $inner = @"
Set-Location -LiteralPath ([Text.Encoding]::Unicode.GetString([Convert]::FromBase64String('$cwdB64')))
`$cmd = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String('$cmdB64'))
`$LASTEXITCODE = `$null
try { `$o = Invoke-Expression `$cmd 2>&1 } catch { `$o = `$_ }
`$o | Out-File -LiteralPath "$outFile" -Encoding utf8
`$code = 0
if (`$LASTEXITCODE -ne `$null) { `$code = `$LASTEXITCODE }
Add-Content -LiteralPath "$outFile" -Value "__SUDO_EXIT__=`$code"
"@
        $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($inner))
        try {
            $proc = Start-Process pwsh.exe -Verb RunAs -Wait -PassThru -WorkingDirectory $cwd `
                -WindowStyle Hidden `
                -ArgumentList '-NonInteractive', '-EncodedCommand', $encoded
        } catch {
            Write-Host "✗ sudo cancelled or failed: $_" -ForegroundColor Red
            return
        }
        $exitCode = $proc.ExitCode
        if (Test-Path -LiteralPath $outFile) {
            $content = Get-Content -LiteralPath $outFile -Encoding utf8
            $codeLine = $content | Where-Object { $_ -like '__SUDO_EXIT__=*' } | Select-Object -First 1
            if ($codeLine) { $exitCode = [int]($codeLine -replace '^__SUDO_EXIT__=', '') }
            $content | Where-Object { $_ -notlike '__SUDO_EXIT__=*' } | ForEach-Object { Write-Host $_ }
            Remove-Item -LiteralPath $outFile -Force -ErrorAction SilentlyContinue
        }
        if ($exitCode -ne 0) {
            Write-Host "⚠ Exit code: $exitCode" -ForegroundColor Yellow
        }
        return
    }

    # Default: visible, interactive elevated window (supports Read-Host / GUI)
    $inner = @"
Set-Location -LiteralPath ([Text.Encoding]::Unicode.GetString([Convert]::FromBase64String('$cwdB64')))
Invoke-Expression ([Text.Encoding]::Unicode.GetString([Convert]::FromBase64String('$cmdB64')))
"@
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($inner))
    try {
        Start-Process pwsh.exe -Verb RunAs -WorkingDirectory $cwd `
            -ArgumentList '-NoExit', '-EncodedCommand', $encoded
    } catch {
        Write-Host "✗ sudo cancelled or failed: $_" -ForegroundColor Red
    }
}

function sudo-admin {
    Start-Process pwsh.exe -Verb RunAs
}


# ═══════════════════════════════════════════════════════════════════════════════
# 📦 App Manager (apps, rmapp, appinfo, appscan, appaudit, Restore-AURemoval)
# -------------------------------------------------------------------------------
# These commands live in the N13.AppUninstaller module (Modules\N13.AppUninstaller),
# which PowerShell auto-loads on first use. Nothing from the 5.9k-line engine is
# dot-sourced or loaded at profile startup anymore; internal *-AU* helpers stay
# private to the module.
# ═══════════════════════════════════════════════════════════════════════════════