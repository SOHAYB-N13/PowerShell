# ==============================================================================
# N13 C: Drive Manager - Administrator detection and explicit elevation
# ==============================================================================

function Test-N13IsElevated {
    <# True when the current process is running with the Administrator role. #>
    [CmdletBinding()]
    param()
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    catch {
        return $false
    }
}

function Get-N13ElevationInfo {
    <# Describes whether elevation is needed for the selected categories. #>
    [CmdletBinding()]
    param([object[]]$Categories)
    $elevated = Test-N13IsElevated
    $adminCategories = @()
    foreach ($c in $Categories) {
        if ($c -and $c.RequiresAdmin) { $adminCategories += $c.Id }
    }
    return [pscustomobject]@{
        IsElevated      = $elevated
        Required        = ($adminCategories.Count -gt 0)
        Missing         = (-not $elevated -and $adminCategories.Count -gt 0)
        AdminCategories = $adminCategories
    }
}

function Restart-N13Elevated {
    <#
        Relaunches the requested operation in an elevated PowerShell window.
        The original mode/category/flag selection is preserved. Returns $true when
        a child process was started, $false when elevation was refused or skipped.
        Never loops: a marker environment variable prevents recursive elevation.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('Quick', 'Deep', 'Audit', 'Menu')][string]$Mode,
        [string[]]$Categories,
        [switch]$Yes,
        [switch]$DryRun,
        [switch]$IncludeDuplicates
    )
    if ($env:N13_CDRIVE_ELEVATED -eq '1') { return $false }
    if (Test-N13IsElevated) { return $false }

    $mutex = $null
    try {
        $mutex = New-Object System.Threading.Mutex($false, 'Global\N13.CDriveManager.Elevate')
        if (-not $mutex.WaitOne(0)) {
            Write-N13Console 'An elevated N13 C: Drive Manager instance is already starting.' -Kind Warning
            return $false
        }

        $modulePath = Join-Path $PSScriptRoot '..\N13.CDriveManager.psd1'
        $modulePath = [System.IO.Path]::GetFullPath($modulePath)
        if (-not (Test-Path -LiteralPath $modulePath)) { return $false }

        $parts = New-Object 'System.Collections.Generic.List[string]'
        $parts.Add(('Import-Module ''{0}'' -Force' -f $modulePath.Replace("'", "''")))
        $cmd = 'Clear-CDriveSpace -Mode {0}' -f $Mode
        if ($Categories -and $Categories.Count -gt 0) {
            $quoted = ($Categories | ForEach-Object { "'{0}'" -f $_.Replace("'", "''") }) -join ','
            $cmd += ' -Categories @({0})' -f $quoted
        }
        if ($Yes) { $cmd += ' -Yes' }
        if ($DryRun) { $cmd += ' -DryRun' }
        if ($IncludeDuplicates) { $cmd += ' -IncludeDuplicates' }
        $parts.Add($cmd)

        $argList = @(
            '-NoLogo'
            '-NoExit'
            '-ExecutionPolicy', 'Bypass'
            '-Command', ($parts -join '; ')
        )
        Write-N13Console '' 
        Write-N13Console 'Elevation is required for the selected categories:' -Kind Warning
        foreach ($c in $Categories) { Write-N13Console ("  - {0}" -f $c) -Kind Muted }
        Write-N13Console 'A new elevated window will be opened. This window can be closed.' -Kind Muted
        $env:N13_CDRIVE_ELEVATED = '1'
        try {
            Start-Process -FilePath (Get-Process -Id $PID).Path -ArgumentList $argList -Verb RunAs | Out-Null
            return $true
        }
        finally {
            Remove-Item Env:\N13_CDRIVE_ELEVATED -ErrorAction SilentlyContinue
        }
    }
    catch {
        Write-N13Console ("Could not start an elevated instance: {0}" -f $_.Exception.Message) -Kind Warning
        return $false
    }
    finally {
        if ($mutex) {
            try { $mutex.ReleaseMutex() } catch { }
            $mutex.Dispose()
        }
    }
}
