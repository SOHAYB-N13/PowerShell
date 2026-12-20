# ═══════════════════════════════════════════════════════════════════════════════
# 🚀 Final Startup
# ═══════════════════════════════════════════════════════════════════════════════

# Interactive-only startup presentation. Non-interactive pwsh (-Command, CI,
# scripts) stays clean and fast.
$isInteractiveStartup = $script:N13InteractiveConsole
if ($null -eq $isInteractiveStartup) {
    $isInteractiveStartup = ($Host.Name -eq 'ConsoleHost') -and
        (-not [Console]::IsInputRedirected) -and (-not [Console]::IsOutputRedirected)
}
if ($isInteractiveStartup) {
    Show-Banner
    Write-Host "N13 PowerShell Profile loaded." -ForegroundColor Green
}

function N13-Download {
    [CmdletBinding()]
    param(
        [switch]$gui
    )
    if (-not $env:N13_DOWNLOAD_SCRIPT) {
        Write-Error 'N13-Download is not configured. Set N13_DOWNLOAD_SCRIPT to the downloader script path.'
        return
    }
    $scriptPath = $env:N13_DOWNLOAD_SCRIPT
    if (-not (Test-Path -LiteralPath $scriptPath)) {
        Write-Error "N13-Download script not found: $scriptPath"
        return
    }
    if ($gui) {
        & py -3 $scriptPath --gui
    } else {
        & py -3 $scriptPath
    }
}
function N13-Hack {
    [CmdletBinding()]
    param()
    if (-not $env:N13_HACK_SCRIPT) {
        Write-Error 'N13-Hack is not configured. Set N13_HACK_SCRIPT to the script path.'
        return
    }
    $scriptPath = $env:N13_HACK_SCRIPT
    if (-not (Test-Path -LiteralPath $scriptPath)) {
        Write-Error "N13-Hack script not found: $scriptPath"
        return
    }
    & py $scriptPath
}
function roze {
    [CmdletBinding()]
    param(
        [int]$Choice = 0
    )
    if (-not $env:N13_ROZE_SCRIPT) {
        Write-Error 'roze is not configured. Set N13_ROZE_SCRIPT to the script path.'
        return
    }
    $scriptPath = $env:N13_ROZE_SCRIPT
    if (-not (Test-Path -LiteralPath $scriptPath)) {
        Write-Error "roze script not found: $scriptPath"
        return
    }
    & $scriptPath -Choice $Choice
}

function u {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param()
    if ($PSCmdlet.ShouldProcess($env:COMPUTERNAME, 'Shut down the computer immediately (Stop-Computer -Force)')) {
        Write-Host "Shutting down..." -ForegroundColor Red
        Stop-Computer -Force
    }
}

function re {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param()
    if ($PSCmdlet.ShouldProcess($env:COMPUTERNAME, 'Restart the computer immediately (Restart-Computer -Force)')) {
        Write-Host "Restarting..." -ForegroundColor Yellow
        Restart-Computer -Force
    }
}

Set-Alias -Name r -Value re -Scope Global

function local {
    [CmdletBinding()]
    param()
    $exePath = Join-Path $env:LOCALAPPDATA 'Programs\LocalSend\localsend_app.exe'

    if (-not (Test-Path -LiteralPath $exePath)) {
        Write-Host "✗ LocalSend not found at: $exePath" -ForegroundColor Red
        return
    }

    Start-Process -FilePath $exePath
    Write-Host "✓ LocalSend launched." -ForegroundColor Green
}
