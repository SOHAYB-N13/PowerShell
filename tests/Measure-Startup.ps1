#Requires -Version 5.1
<#
.SYNOPSIS
    Repeatable startup measurement for the N13 profile.
.DESCRIPTION
    Starts fresh pwsh processes with the profile (and without it) and reports
    each run plus median/min/max in milliseconds. Read-only: the profile is not
    modified. Output is written to stdout; no files are created.
.EXAMPLE
    pwsh -NoProfile -File .\tests\Measure-Startup.ps1
#>
[CmdletBinding()]
param(
    [int]$Runs = 7,
    [int]$WarmupRuns = 1
)

$ErrorActionPreference = 'Stop'
$pwsh = (Get-Command pwsh.exe -ErrorAction SilentlyContinue).Source
if (-not $pwsh) { throw 'pwsh.exe not found on PATH.' }

function Measure-ProcessStart {
    param([string[]]$Arguments, [int]$Count, [int]$Warmup)
    for ($i = 0; $i -lt $Warmup; $i++) { $null = & $pwsh @Arguments }
    $times = New-Object System.Collections.Generic.List[double]
    for ($i = 0; $i -lt $Count; $i++) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $null = & $pwsh @Arguments
        $sw.Stop()
        $times.Add([math]::Round($sw.Elapsed.TotalMilliseconds, 1))
    }
    $sorted = @($times | Sort-Object)
    $median = if ($sorted.Count % 2 -eq 1) { $sorted[[int](($sorted.Count - 1) / 2)] } else { [math]::Round((($sorted[$sorted.Count / 2 - 1] + $sorted[$sorted.Count / 2]) / 2), 1) }
    return [pscustomobject]@{
        Runs   = $Count
        Values = @($sorted)
        Median = $median
        Min    = $sorted[0]
        Max    = $sorted[$sorted.Count - 1]
    }
}

$withProfile = Measure-ProcessStart -Arguments @('-NoLogo', '-Command', 'exit') -Count $Runs -Warmup $WarmupRuns
$withoutProfile = Measure-ProcessStart -Arguments @('-NoLogo', '-NoProfile', '-Command', 'exit') -Count $Runs -Warmup $WarmupRuns

Write-Host ("PowerShell: {0}" -f (& $pwsh -NoProfile -Command '$PSVersionTable.PSVersion.ToString()'))
Write-Host ("With profile    (n={0}): median={1} ms min={2} max={3} values=[{4}]" -f $withProfile.Runs, $withProfile.Median, $withProfile.Min, $withProfile.Max, ($withProfile.Values -join ', '))
Write-Host ("Without profile (n={0}): median={1} ms min={2} max={3} values=[{4}]" -f $withoutProfile.Runs, $withoutProfile.Median, $withoutProfile.Min, $withoutProfile.Max, ($withoutProfile.Values -join ', '))
Write-Host ("Profile overhead (median): {0} ms" -f [math]::Round($withProfile.Median - $withoutProfile.Median, 1))
