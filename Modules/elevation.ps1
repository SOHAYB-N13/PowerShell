# ═══════════════════════════════════════════════════════════════════════════════
# Shared elevation helpers (encoded command; no string-interpolated -Command)
# ═══════════════════════════════════════════════════════════════════════════════

function Get-N13ElevationPayload {
    <#
    .SYNOPSIS
        Builds the executable + argument array for an elevated PowerShell process.
    .DESCRIPTION
        The command text is passed as -EncodedCommand (UTF-16LE base64), avoiding
        quoting issues with -Command strings. Callers are responsible for escaping
        single quotes in paths they embed in the command text.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Command,
        [switch]$NoExit
    )
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($Command))
    $arguments = @('-NoProfile')
    if ($NoExit) { $arguments += '-NoExit' }
    $arguments += @('-EncodedCommand', $encoded)
    $process = Get-Process -Id $PID -ErrorAction SilentlyContinue
    $exe = if ($process -and $process.Path) { $process.Path } else { 'pwsh.exe' }
    return [pscustomobject]@{
        Exe            = $exe
        Arguments      = $arguments
        EncodedCommand = $encoded
    }
}

function Start-N13ElevatedPowerShell {
    <#
    .SYNOPSIS
        Starts an elevated PowerShell process (UAC) running a command via -EncodedCommand.
    .DESCRIPTION
        Supports -WhatIf. Cancellation/refusal of UAC is reported as a non-terminating
        error and returns $null. Never uses -ExecutionPolicy Bypass.
    .PARAMETER Command
        PowerShell statement(s) to run elevated.
    .PARAMETER WorkingDirectory
        Initial working directory (defaults to current location).
    .PARAMETER NoExit
        Keep the elevated window open after the command finishes.
    .PARAMETER Wait
        Wait for the elevated process to exit and return its exit code.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Command,
        [string]$WorkingDirectory = (Get-Location).ProviderPath,
        [switch]$NoExit,
        [switch]$Wait
    )
    $payload = Get-N13ElevationPayload -Command $Command -NoExit:$NoExit
    if (-not $PSCmdlet.ShouldProcess($payload.Exe, 'Start elevated PowerShell process')) { return $null }
    try {
        $sp = @{
            FilePath         = $payload.Exe
            ArgumentList     = $payload.Arguments
            Verb             = 'RunAs'
            ErrorAction      = 'Stop'
            WorkingDirectory = $WorkingDirectory
        }
        if ($Wait) { $sp.Wait = $true; $sp.PassThru = $true }
        $proc = Start-Process @sp
        if ($Wait -and $proc) { return $proc.ExitCode }
        return $null
    }
    catch {
        Write-Error ("Elevation was cancelled or failed: {0}" -f $_.Exception.Message)
        return $null
    }
}
