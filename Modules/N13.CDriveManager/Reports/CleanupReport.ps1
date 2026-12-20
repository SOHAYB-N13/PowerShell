# ==============================================================================
# N13 C: Drive Manager - Cleanup reports
# ==============================================================================

function Get-N13EnvironmentInfo {
    [CmdletBinding()]
    param()
    $os = $null
    try { $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop } catch { }
    return [pscustomobject]@{
        CapturedAt        = (Get-Date).ToString('o')
        ComputerName      = $env:COMPUTERNAME
        UserName          = $env:USERNAME
        WindowsCaption    = $(if ($os) { $os.Caption } else { [System.Environment]::OSVersion.VersionString })
        WindowsVersion    = $(if ($os) { $os.Version } else { [System.Environment]::OSVersion.Version.ToString() })
        PowerShellVersion = $PSVersionTable.PSVersion.ToString()
        PSEdition         = $PSVersionTable.PSEdition
        IsElevated        = (Test-N13IsElevated)
        ReportRoot        = (Get-N13ReportRoot)
    }
}

function New-N13CleanupReport {
    <# Writes the timestamped TXT report and the structured JSON report. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Result,
        [Parameter(Mandatory)]$Session
    )
    $root = Get-N13ReportRoot -Create
    $reports = Join-Path $root 'Reports'
    if (-not (Test-Path -LiteralPath $reports)) { New-Item -ItemType Directory -Path $reports -Force | Out-Null }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $base = '{0}_{1}' -f $stamp, $Result.Mode
    $txtPath = Join-Path $reports ($base + '.txt')
    $jsonPath = Join-Path $reports ($base + '.json')
    $envInfo = Get-N13EnvironmentInfo

    $lines = New-Object 'System.Collections.Generic.List[string]'
    $add = { param($s) $lines.Add([string]$s) }
    & $add '======================================================================'
    & $add ' N13 C: DRIVE MANAGER - CLEANUP REPORT'
    & $add '======================================================================'
    & $add ('Session          : {0}' -f $Result.SessionId)
    & $add ('Mode             : {0}{1}' -f $Result.Mode, $(if ($Result.DryRun) { ' (DRY RUN - nothing deleted)' } else { '' }))
    & $add ('Started          : {0}' -f $Result.StartedAt)
    & $add ('Finished         : {0}' -f $Result.FinishedAt)
    & $add ('Duration         : {0} s' -f $Result.DurationSeconds)
    & $add ''
    & $add '-- ENVIRONMENT -------------------------------------------------------'
    & $add ('Windows          : {0} ({1})' -f $envInfo.WindowsCaption, $envInfo.WindowsVersion)
    & $add ('PowerShell       : {0} {1}' -f $envInfo.PSEdition, $envInfo.PowerShellVersion)
    & $add ('Elevated         : {0}' -f $envInfo.IsElevated)
    & $add ('User             : {0}\{1}' -f $envInfo.ComputerName, $envInfo.UserName)
    & $add ''
    & $add '-- DISK SPACE --------------------------------------------------------'
    & $add ('Free before      : {0}' -f (Format-N13Size $Result.FreeBeforeBytes))
    & $add ('Free after       : {0}' -f (Format-N13Size $Result.FreeAfterBytes))
    & $add ('Observed change  : {0}  [{1}]' -f (Format-N13Size ([math]::Abs($Result.ObservedDeltaBytes))), $Result.ObservedDeltaClass)
    & $add ('                   {0}' -f $Result.ObservedDeltaNote)
    & $add ''
    & $add '-- MEASUREMENT BREAKDOWN (values are not interchangeable) -------------'
    & $add ('Estimated candidate size (on-disk allocation) : {0}' -f (Format-N13Size $Result.EstimatedCandidateBytes))
    & $add ('Logical bytes removed                         : {0}' -f (Format-N13Size $Result.RemovedLogicalBytes))
    & $add ('Measured allocation removed                   : {0}' -f (Format-N13Size $Result.RemovedAllocatedBytes))
    & $add ('Observed free-space change                    : {0}' -f (Format-N13Size $Result.ObservedDeltaBytes))
    & $add ''
    & $add '-- OPERATION TOTALS --------------------------------------------------'
    & $add ('Files deleted          : {0}' -f $Result.FilesDeleted)
    & $add ('Files that would delete: {0}' -f $Result.FilesWouldDelete)
    & $add ('Skipped (locked)       : {0}' -f $Result.FilesSkippedLocked)
    & $add ('Skipped (policy)       : {0}' -f $Result.FilesSkippedPolicy)
    & $add ('Skipped (age)          : {0}' -f $Result.FilesSkippedAge)
    & $add ('Failed                 : {0}' -f $Result.FilesFailed)
    & $add ('Verification           : {0}' -f $Result.VerificationStatus)
    & $add ''
    & $add '-- CATEGORIES --------------------------------------------------------'
    foreach ($c in $Result.Categories) {
        & $add ('[{0}] {1}' -f $c.Status, $c.DisplayName)
        & $add ('    Risk: {0} | Deletion: {1} | Duration: {2}s' -f $c.Risk, $c.Deletion, $c.DurationSeconds)
        & $add ('    Before: {0} / {1} file(s)' -f (Format-N13Size $c.BeforeAllocatedBytes), $c.BeforeFileCount)
        & $add ('    Deleted: {0} | Locked: {1} | Policy-skipped: {2} | Failed: {3}' -f $c.FilesDeleted, $c.FilesSkippedLocked, $c.FilesSkippedPolicy, $c.FilesFailed)
        & $add ('    Removed allocation: {0} | Directories pruned: {1}' -f (Format-N13Size $c.RemovedAllocatedBytes), $c.DirectoriesRemoved)
        & $add ('    Result: {0}' -f $c.Message)
        if ($c.LockedSamples.Count -gt 0) {
            & $add '    Locked samples (first 10):'
            foreach ($s in @($c.LockedSamples | Select-Object -First 10)) { & $add ('      - {0}' -f $s) }
        }
        if ($c.FailedSamples.Count -gt 0) {
            & $add '    Failed samples (first 10):'
            foreach ($s in @($c.FailedSamples | Select-Object -First 10)) { & $add ('      - {0}' -f $s) }
        }
        if ($c.SkippedSamples.Count -gt 0) {
            & $add '    Policy-skipped samples (first 5):'
            foreach ($s in @($c.SkippedSamples | Select-Object -First 5)) { & $add ('      - {0}' -f $s) }
        }
        if ($c.Errors.Count -gt 0) {
            & $add '    Errors:'
            foreach ($e in @($c.Errors | Select-Object -First 5)) { & $add ('      - {0}' -f $e) }
        }
        & $add ''
    }
    if ($Result.AdminSkipped.Count -gt 0) {
        & $add '-- ELEVATION SKIPPED -------------------------------------------------'
        foreach ($a in $Result.AdminSkipped) { & $add ('  - {0}' -f $a) }
        & $add ''
    }
    if ($Result.ProtectedMissing.Count -gt 0) {
        & $add '-- PROTECTED PATH VERIFICATION FAILED --------------------------------'
        foreach ($p in $Result.ProtectedMissing) { & $add ('  - MISSING: {0}' -f $p.Path) }
        & $add ''
    }
    else {
        & $add '-- PROTECTED PATH VERIFICATION ----------------------------------------'
        & $add '  All previously existing protected locations are still present.'
        & $add ''
    }
    & $add ('Operation log    : {0}' -f $Session.LogPath)
    & $add ('JSON report      : {0}' -f $jsonPath)
    & $add '======================================================================'

    $text = ($lines -join [Environment]::NewLine) + [Environment]::NewLine
    [System.IO.File]::WriteAllText($txtPath, $text, $script:N13Utf8NoBom)

    $payload = [ordered]@{
        ReportType      = 'Cleanup'
        Environment     = $envInfo
        Result          = $Result
        OperationLog    = $Session.LogPath
        TxtReport       = $txtPath
        JsonReport      = $jsonPath
    }
    $json = $payload | ConvertTo-Json -Depth 10
    [System.IO.File]::WriteAllText($jsonPath, $json, $script:N13Utf8NoBom)

    return [pscustomobject]@{ TxtPath = $txtPath; JsonPath = $jsonPath }
}

function Get-N13LatestReport {
    <# Returns the newest report file of the requested kind. #>
    [CmdletBinding()]
    param([ValidateSet('Any', 'Cleanup', 'Storage')][string]$Kind = 'Any')
    $root = Join-Path (Get-N13ReportRoot) 'Reports'
    if (-not (Test-Path -LiteralPath $root)) { return $null }
    $files = @(Get-ChildItem -LiteralPath $root -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.txt', '.json') })
    if ($Kind -eq 'Cleanup') { $files = @($files | Where-Object { $_.Name -match '_(Quick|Deep)(_|\.)' }) }
    if ($Kind -eq 'Storage') { $files = @($files | Where-Object { $_.Name -match '_(Audit)(_|\.)' }) }
    if ($files.Count -eq 0) { return $null }
    $latest = ($files | Sort-Object -Property LastWriteTime -Descending | Select-Object -First 1)
    # Prefer the human-readable TXT twin written for the same report.
    $txtTwin = Join-Path $latest.DirectoryName ($latest.BaseName + '.txt')
    if ($latest.Extension -ne '.txt' -and (Test-Path -LiteralPath $txtTwin)) {
        return (Get-Item -LiteralPath $txtTwin)
    }
    return $latest
}

function Show-N13LatestReport {
    [CmdletBinding()]
    param([ValidateSet('Any', 'Cleanup', 'Storage')][string]$Kind = 'Any')
    $latest = Get-N13LatestReport -Kind $Kind
    if (-not $latest) {
        Write-N13Console 'No report has been generated yet.' -Kind Warning
        return
    }
    Write-N13Console ('Report: {0}' -f $latest.FullName) -Kind Title
    Get-Content -LiteralPath $latest.FullName -Encoding UTF8
}
