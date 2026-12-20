#Requires -Version 5.1
<#
.SYNOPSIS
    Runs the Pester 3.4-compatible test suite for the N13 PowerShell profile.
.EXAMPLE
    pwsh -NoProfile -File .\tests\Run-Tests.ps1
    powershell.exe -NoProfile -File .\tests\Run-Tests.ps1
#>
[CmdletBinding()]
param(
    [string[]]$Path
)

$ErrorActionPreference = 'Stop'
try { Import-Module Pester -RequiredVersion 3.4.0 -ErrorAction Stop }
catch { Import-Module Pester -ErrorAction Stop }

if (-not $Path -or $Path.Count -eq 0) {
    $Path = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.Tests.ps1' -File | Sort-Object Name | ForEach-Object FullName)
}
Write-Host ("PowerShell {0} ({1}) - Pester {2}" -f $PSVersionTable.PSVersion, $PSVersionTable.PSEdition, (Get-Module Pester).Version) -ForegroundColor Cyan
$result = Invoke-Pester -Script $Path -PassThru

Write-Host ''
Write-Host ("RESULT: Passed={0} Failed={1} Skipped={2} Total={3}" -f $result.PassedCount, $result.FailedCount, $result.SkippedCount, $result.TotalCount) -ForegroundColor $(if ($result.FailedCount -gt 0) { 'Red' } else { 'Green' })
if ($result.FailedCount -gt 0) {
    foreach ($f in $result.TestResult | Where-Object { -not $_.Passed -and -not $_.Skipped }) {
        Write-Host ("  FAIL: {0} :: {1} :: {2}" -f $f.Describe, $f.Name, $f.FailureMessage) -ForegroundColor Red
    }
    exit 1
}
exit 0
