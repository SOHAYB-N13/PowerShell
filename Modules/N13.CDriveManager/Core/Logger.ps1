# ==============================================================================
# N13 C: Drive Manager - Logging and formatting primitives
# ==============================================================================

$script:N13ReportRoot = Join-Path $env:LOCALAPPDATA 'N13\CDriveManager'
$script:N13Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Get-N13ReportRoot {
    <# Returns the persistent report root, creating it if necessary. #>
    [CmdletBinding()]
    param([switch]$Create)
    if ($Create -and -not (Test-Path -LiteralPath $script:N13ReportRoot)) {
        New-Item -ItemType Directory -Path $script:N13ReportRoot -Force | Out-Null
    }
    return $script:N13ReportRoot
}

function Format-N13Size {
    <# Human readable size using invariant culture. Negative values clamp to 0. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][long]$Bytes)
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    if ($Bytes -lt 0) { $Bytes = 0 }
    if ($Bytes -lt 1KB) { return ('{0} B' -f $Bytes) }
    if ($Bytes -lt 1MB) { return [string]::Format($inv, '{0:0.##} KB', ($Bytes / 1KB)) }
    if ($Bytes -lt 1GB) { return [string]::Format($inv, '{0:0.##} MB', ($Bytes / 1MB)) }
    if ($Bytes -lt 1TB) { return [string]::Format($inv, '{0:0.##} GB', ($Bytes / 1GB)) }
    return [string]::Format($inv, '{0:0.##} TB', ($Bytes / 1TB))
}

function New-N13Session {
    <# Creates an execution session: id, timings, log file, cancellation flag. #>
    [CmdletBinding()]
    param([string]$Mode = 'Menu')
    $root = Get-N13ReportRoot -Create
    $logs = Join-Path $root 'Logs'
    $reports = Join-Path $root 'Reports'
    foreach ($d in @($logs, $reports)) {
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    }
    $id = '{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), ([guid]::NewGuid().ToString('N').Substring(0, 6))
    $session = [pscustomobject]@{
        Id              = $id
        Mode            = $Mode
        StartedAt       = Get-Date
        FinishedAt      = $null
        ReportRoot      = $root
        LogPath         = Join-Path $logs ("{0}.jsonl" -f $id)
        ReportTxtPath   = Join-Path $reports ("{0}.txt" -f $id)
        ReportJsonPath  = Join-Path $reports ("{0}.json" -f $id)
        Cancel          = @{ Requested = $false }
        ScanCache       = @{}
        AdminRequired   = $false
        Warnings        = New-Object 'System.Collections.Generic.List[string]'
    }
    return $session
}

function Write-N13Log {
    <# Appends one structured JSON line to the session operation log. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Session,
        [ValidateSet('Info', 'Success', 'Warning', 'Error', 'Skipped')][string]$Level = 'Info',
        [Parameter(Mandatory)][string]$Message,
        [hashtable]$Data
    )
    try {
        $entry = [ordered]@{
            ts      = (Get-Date).ToString('o')
            level   = $Level
            session = $Session.Id
            message = $Message
        }
        if ($Data) {
            foreach ($k in $Data.Keys) { $entry[$k] = $Data[$k] }
        }
        $json = $entry | ConvertTo-Json -Compress -Depth 4
        [System.IO.File]::AppendAllText($Session.LogPath, $json + "`n", $script:N13Utf8NoBom)
    }
    catch {
        # Logging must never abort a cleanup operation.
    }
}

function Test-N13Cancelled {
    [CmdletBinding()]
    param($Session)
    if ($null -eq $Session) { return $false }
    return [bool]$Session.Cancel.Requested
}

function Write-N13Console {
    [CmdletBinding()]
    param(
        [string]$Message = '',
        [ValidateSet('Info', 'Success', 'Warning', 'Error', 'Muted', 'Title', 'Accent')][string]$Kind = 'Info'
    )
    switch ($Kind) {
        'Success' { Write-Host $Message -ForegroundColor Green }
        'Warning' { Write-Host $Message -ForegroundColor Yellow }
        'Error'   { Write-Host $Message -ForegroundColor Red }
        'Muted'   { Write-Host $Message -ForegroundColor DarkGray }
        'Title'   { Write-Host $Message -ForegroundColor Cyan }
        'Accent'  { Write-Host $Message -ForegroundColor White }
        default   { Write-Host $Message }
    }
}
