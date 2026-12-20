# ==============================================================================
# N13 C: Drive Manager - isolated test harness
# Custom harness (Pester 3.4 is the only installed version; see README section).
# Every destructive test runs inside a disposable sandbox under %TEMP%.
# ==============================================================================

[CmdletBinding()]
param([switch]$KeepSandbox)

$ErrorActionPreference = 'Stop'
$modulePath = Join-Path $PSScriptRoot '..\N13.CDriveManager.psd1'
Import-Module $modulePath -Force -DisableNameChecking

$script:N13Pass = 0
$script:N13Fail = 0
$script:N13Skip = 0
$script:N13Failures = New-Object 'System.Collections.Generic.List[string]'
$script:N13TestSandbox = Join-Path $env:TEMP ('N13-CDM-Tests-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $script:N13TestSandbox -Force | Out-Null
$script:N13Module = Get-Module N13.CDriveManager

function Write-N13TestResult {
    param([string]$Name, [bool]$Ok, [string]$Detail = '')
    if ($Ok) {
        $script:N13Pass++
        Write-Host ('  [PASS] {0}' -f $Name) -ForegroundColor Green
    }
    else {
        $script:N13Fail++
        $script:N13Failures.Add(('{0} :: {1}' -f $Name, $Detail))
        Write-Host ('  [FAIL] {0}  {1}' -f $Name, $Detail) -ForegroundColor Red
    }
}

function Assert-N13True {
    param([bool]$Condition, [string]$Name, [string]$Detail = '')
    Write-N13TestResult -Name $Name -Ok $Condition -Detail $Detail
}
function Assert-N13False {
    param([bool]$Condition, [string]$Name, [string]$Detail = '')
    Write-N13TestResult -Name $Name -Ok (-not $Condition) -Detail $Detail
}
function Assert-N13Equal {
    param($Expected, $Actual, [string]$Name)
    Write-N13TestResult -Name $Name -Ok ($Expected -eq $Actual) -Detail ('expected [{0}] got [{1}]' -f $Expected, $Actual)
}
function Assert-N13Match {
    param([string]$Text, [string]$Pattern, [string]$Name)
    Write-N13TestResult -Name $Name -Ok ([bool]($Text -match $Pattern)) -Detail ('pattern [{0}] not found' -f $Pattern)
}
function Skip-N13Test {
    param([string]$Name, [string]$Reason)
    $script:N13Skip++
    Write-Host ('  [SKIP] {0}  ({1})' -f $Name, $Reason) -ForegroundColor Yellow
}
function New-N13TestFile {
    param([string]$Path, [int]$SizeKB = 1, [int]$AgeDays = 0)
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $bytes = New-Object byte[] ($SizeKB * 1024)
    [System.Random]::new(42).NextBytes($bytes)
    [System.IO.File]::WriteAllBytes($Path, $bytes)
    if ($AgeDays -gt 0) { (Get-Item -LiteralPath $Path).LastWriteTime = (Get-Date).AddDays(-$AgeDays) }
    return $Path
}
function New-N13TestScan {
    param([string]$Id = 'UserTemp', [string]$TargetPath, [double]$MinAgeHours = 0)
    return [pscustomobject]@{
        Id = $Id; DisplayName = 'Test category'; Risk = 'Safe'; RequiresAdmin = $false
        Deletion = 'Files'; MinAgeHours = $MinAgeHours
        Targets = @(@{ Path = $TargetPath; Recurse = $true; MaxDepth = 16; Include = @(); Exclude = @() })
        LogicalBytes = [long]0; AllocatedBytes = [long]0; FileCount = [long]0
    }
}

Write-Host ''
Write-Host 'N13 C: Drive Manager - isolated test suite' -ForegroundColor Cyan
Write-Host ('Sandbox: {0}' -f $script:N13TestSandbox) -ForegroundColor DarkGray
Write-Host ('Module : {0}' -f $modulePath) -ForegroundColor DarkGray

try {
    foreach ($file in @('Safety.Tests.ps1', 'Scanner.Tests.ps1', 'Cleanup.Tests.ps1')) {
        . (Join-Path $PSScriptRoot $file)
    }
    Write-Host ''
    Write-Host '-- Safety ----------------------------------------------------------' -ForegroundColor Cyan
    Invoke-N13SafetyTests
    Write-Host ''
    Write-Host '-- Scanner ---------------------------------------------------------' -ForegroundColor Cyan
    Invoke-N13ScannerTests
    Write-Host ''
    Write-Host '-- Cleanup ---------------------------------------------------------' -ForegroundColor Cyan
    Invoke-N13CleanupTests
}
finally {
    if (-not $KeepSandbox) {
        try { Remove-Item -LiteralPath $script:N13TestSandbox -Recurse -Force -ErrorAction SilentlyContinue } catch { }
    }
    else {
        Write-Host ('Sandbox kept: {0}' -f $script:N13TestSandbox) -ForegroundColor Yellow
    }
}

Write-Host ''
Write-Host '======================================================================' -ForegroundColor Cyan
Write-Host (' PASS: {0}   FAIL: {1}   SKIP: {2}' -f $script:N13Pass, $script:N13Fail, $script:N13Skip) -ForegroundColor $(if ($script:N13Fail -eq 0) { 'Green' } else { 'Red' })
if ($script:N13Fail -gt 0) {
    Write-Host ' Failures:' -ForegroundColor Red
    foreach ($f in $script:N13Failures) { Write-Host ('  - {0}' -f $f) -ForegroundColor Red }
}
Write-Host '======================================================================' -ForegroundColor Cyan
if ($script:N13Fail -gt 0) { exit 1 }
exit 0
