# ==============================================================================
# N13 C: Drive Manager - Interactive UI and public commands
# ==============================================================================

function Show-N13Banner {
    [CmdletBinding()]
    param()
    Write-Host ''
    Write-Host '╔════════════════════════════════════════════════════╗' -ForegroundColor Cyan
    Write-Host '║              N13 C: DRIVE MANAGER                  ║' -ForegroundColor Cyan
    Write-Host '║          INTELLIGENT STORAGE MANAGEMENT            ║' -ForegroundColor Cyan
    Write-Host '╚════════════════════════════════════════════════════╝' -ForegroundColor Cyan
    Write-Host ''
}

function Show-N13DiskSummary {
    [CmdletBinding()]
    param([switch]$IncludeCandidates, $Session)
    $v = Get-N13VolumeInfo -DriveLetter C
    if (-not $v) { Write-N13Console 'Could not read C: volume information.' -Kind Warning; return }
    $barWidth = 34
    $usedCells = [int][math]::Round(($v.UsedPercent / 100) * $barWidth)
    if ($usedCells -lt 0) { $usedCells = 0 }
    if ($usedCells -gt $barWidth) { $usedCells = $barWidth }
    $bar = ('█' * $usedCells) + ('░' * ($barWidth - $usedCells))
    Write-Host ('  C:  [{0}]  {1}% used' -f $bar, $v.UsedPercent) -ForegroundColor Gray
    Write-Host ('      Capacity {0}   Used {1}   Free {2}' -f (Format-N13Size $v.TotalBytes), (Format-N13Size $v.UsedBytes), (Format-N13Size $v.FreeBytes)) -ForegroundColor White
    Write-Host ('      Elevation: {0}' -f $(if (Test-N13IsElevated) { 'Administrator' } else { 'Standard user (some categories unavailable)' })) -ForegroundColor DarkGray
    if ($IncludeCandidates -and $Session) {
        Write-Host '      Scanning quick candidates...' -ForegroundColor DarkGray
        $quick = Get-N13ScanSummary -Session $Session -Mode Quick
        $count = ($quick.Categories | Where-Object { $_.FileCount -gt 0 }).Count
        Write-Host ('      Quick candidates: {0} categor(ies), ~{1} recoverable (estimate)' -f $count, (Format-N13Size $quick.TotalAllocatedBytes)) -ForegroundColor Gray
    }
    Write-Host ''
}

function Show-N13CandidateTable {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Summary)
    Write-Host ('  {0,-3} {1,-34} {2,-8} {3,11} {4,8} {5}' -f '#', 'Category', 'Risk', 'Est. size', 'Files', 'Admin') -ForegroundColor Cyan
    Write-Host ('  {0}' -f ('-' * 82)) -ForegroundColor DarkGray
    $i = 0
    foreach ($c in $Summary.Categories) {
        $i++
        $name = $c.DisplayName
        if ($name.Length -gt 34) { $name = $name.Substring(0, 31) + '...' }
        $sizeText = if ($c.Deletion -eq 'Dism') { 'DISM' } else { Format-N13Size $c.AllocatedBytes }
        Write-Host ('  {0,-3} {1,-34} {2,-8} {3,11} {4,8} {5}' -f $i, $name, $c.Risk, $sizeText, $c.FileCount, $(if ($c.RequiresAdmin) { 'yes' } else { 'no' })) -ForegroundColor Gray
    }
    Write-Host ''
    Write-Host ('  Estimated recoverable (on-disk allocation): {0}' -f (Format-N13Size $Summary.TotalAllocatedBytes)) -ForegroundColor Yellow
    Write-Host '  This is an estimate. Actual results are reported separately after the run.' -ForegroundColor DarkGray
    Write-Host ''
}

function Write-N13CleanupSummary {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Result)
    Write-Host ''
    Write-Host '══════════════════════════════════════════════════════' -ForegroundColor Cyan
    Write-Host '  CLEANUP RESULT' -ForegroundColor White
    Write-Host '══════════════════════════════════════════════════════' -ForegroundColor Cyan
    Write-Host ('  Estimated candidate size : {0}' -f (Format-N13Size $Result.EstimatedCandidateBytes)) -ForegroundColor Gray
    Write-Host ('  Logical bytes removed    : {0}' -f (Format-N13Size $Result.RemovedLogicalBytes)) -ForegroundColor White
    Write-Host ('  Allocation removed       : {0}' -f (Format-N13Size $Result.RemovedAllocatedBytes)) -ForegroundColor White
    Write-Host ('  Free space before        : {0}' -f (Format-N13Size $Result.FreeBeforeBytes)) -ForegroundColor Gray
    Write-Host ('  Free space after         : {0}' -f (Format-N13Size $Result.FreeAfterBytes)) -ForegroundColor Gray
    $deltaColor = if ($Result.ObservedDeltaBytes -gt 0) { 'Green' } elseif ($Result.ObservedDeltaBytes -lt 0) { 'Yellow' } else { 'Gray' }
    Write-Host ('  Observed change          : {0}  [{1}]' -f (Format-N13Size ([math]::Abs($Result.ObservedDeltaBytes))), $Result.ObservedDeltaClass) -ForegroundColor $deltaColor
    Write-Host ('  {0}' -f $Result.ObservedDeltaNote) -ForegroundColor DarkGray
    Write-Host ''
    Write-Host ('  Deleted: {0}   Locked/skipped: {1}   Policy-skipped: {2}   Failed: {3}' -f $Result.FilesDeleted, $Result.FilesSkippedLocked, $Result.FilesSkippedPolicy, $Result.FilesFailed) -ForegroundColor White
    if ($Result.FilesWouldDelete -gt 0) { Write-Host ('  Dry run: {0} file(s) would have been deleted.' -f $Result.FilesWouldDelete) -ForegroundColor Yellow }
    if ($Result.AdminSkipped.Count -gt 0) { Write-Host ('  Elevation skipped: {0}' -f ($Result.AdminSkipped -join ', ')) -ForegroundColor Yellow }
    Write-Host ('  Verification: {0}' -f $Result.VerificationStatus) -ForegroundColor $(if ($Result.VerificationStatus -eq 'Passed') { 'Green' } else { 'Yellow' })
    Write-Host '══════════════════════════════════════════════════════' -ForegroundColor Cyan
    Write-Host ''
}

function Show-N13AuditSummary {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Audit, [Parameter(Mandatory)][string]$ReportPath)
    Write-Host ''
    Write-Host '  STORAGE AUDIT (read-only)' -ForegroundColor White
    Write-Host ('  Capacity {0} | Used {1} | Free {2}' -f (Format-N13Size $Audit.Volume.TotalBytes), (Format-N13Size $Audit.Volume.UsedBytes), (Format-N13Size $Audit.Volume.FreeBytes)) -ForegroundColor Gray
    Write-Host ''
    Write-Host '  Largest directories:' -ForegroundColor Cyan
    foreach ($d in @($Audit.TopDirectories | Select-Object -First 12)) {
        Write-Host ('    {0,11}  {1}' -f (Format-N13Size $d.AllocatedBytes), $d.Path) -ForegroundColor Gray
    }
    Write-Host ''
    Write-Host ('  Estimated recoverable: {0} across {1} file(s)' -f (Format-N13Size $Audit.CleanupCandidates.TotalAllocatedBytes), $Audit.CleanupCandidates.TotalFiles) -ForegroundColor Yellow
    if ($Audit.Anomalies.Count -gt 0) {
        Write-Host ''
        Write-Host '  Anomalies:' -ForegroundColor Yellow
        foreach ($a in $Audit.Anomalies) { Write-Host ('    - {0}' -f $a) -ForegroundColor DarkYellow }
    }
    Write-Host ''
    Write-Host ('  Full report: {0}' -f $ReportPath) -ForegroundColor Cyan
    Write-Host ''
}

function Invoke-N13QuickOrDeep {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Session,
        [Parameter(Mandatory)][ValidateSet('Quick', 'Deep')][string]$Mode,
        [string[]]$Categories,
        [switch]$Yes,
        [switch]$DryRun,
        [switch]$NoElevate
    )
    Write-N13Console ('Scanning {0} cleanup candidates...' -f $Mode) -Kind Muted
    $summary = Get-N13ScanSummary -Session $Session -Mode $Mode -OnlyCategories $Categories
    if ($summary.Cancelled) {
        Write-N13Console 'Scan cancelled.' -Kind Warning
        return $null
    }
    Show-N13CandidateTable -Summary $summary

    if ($summary.TotalAllocatedBytes -eq 0 -and -not ($summary.Categories | Where-Object { $_.Deletion -eq 'Dism' })) {
        Write-N13Console 'No eligible files were found. Nothing was deleted.' -Kind Warning
        return $null
    }

    $elevation = Get-N13ElevationInfo -Categories $summary.Categories
    if ($elevation.Missing -and -not $NoElevate -and -not $Yes -and [Environment]::UserInteractive) {
        Write-N13Console 'The following categories require Administrator rights:' -Kind Warning
        foreach ($id in $elevation.AdminCategories) { Write-N13Console ('  - {0}' -f $id) -Kind Muted }
        Write-N13Console 'You can restart elevated (recommended) or continue and skip those categories.' -Kind Muted
        $answer = Read-Host 'Restart elevated now? [Y/n] (default Y)'
        if ([string]::IsNullOrWhiteSpace($answer) -or $answer -match '^(?i)y') {
            $started = Restart-N13Elevated -Mode $Mode -Categories $Categories -Yes:$Yes -DryRun:$DryRun
            if ($started) { return $null }
        }
    }
    elseif ($elevation.Missing -and $NoElevate) {
        Write-N13Console 'Elevation disabled (-NoElevate): administrator categories will be skipped.' -Kind Warning
    }

    $result = Invoke-N13Cleanup -Session $Session -Mode $Mode -Categories $Categories -AssumeYes:$Yes -DryRun:$DryRun
    $report = New-N13CleanupReport -Result $result -Session $Session
    Write-N13CleanupSummary -Result $result
    Write-N13Console ('  TXT report : {0}' -f $report.TxtPath) -Kind Muted
    Write-N13Console ('  JSON report: {0}' -f $report.JsonPath) -Kind Muted
    Write-N13Console ('  Operation log: {0}' -f $Session.LogPath) -Kind Muted
    return $result
}

function Invoke-N13Audit {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Session, [switch]$IncludeDuplicates)
    Write-N13Console 'Running read-only C: storage audit...' -Kind Muted
    $audit = Get-N13StorageAudit -Session $Session -IncludeDuplicates:$IncludeDuplicates
    $report = New-N13StorageReport -Audit $audit -Session $Session
    Show-N13AuditSummary -Audit $audit -ReportPath $report.TxtPath
    Write-N13Console ('  JSON report: {0}' -f $report.JsonPath) -Kind Muted
    return $audit
}

function Start-N13Menu {
    [CmdletBinding()]
    param($Session, [switch]$DryRun, [switch]$IncludeDuplicates)
    while ($true) {
        Show-N13Banner
        Show-N13DiskSummary -IncludeCandidates -Session $Session
        Write-Host '[1] Quick Cleanup' -ForegroundColor White
        Write-Host '[2] Deep Cleanup' -ForegroundColor White
        Write-Host '[3] Full C: Storage Audit' -ForegroundColor White
        Write-Host '[4] View Previous Report' -ForegroundColor White
        Write-Host '[5] Exit' -ForegroundColor White
        Write-Host ''
        $choice = Read-Host 'Select an option (1-5)'
        switch ($choice.Trim()) {
            '1' { [void](Invoke-N13QuickOrDeep -Session $Session -Mode Quick -DryRun:$DryRun) }
            '2' { [void](Invoke-N13QuickOrDeep -Session $Session -Mode Deep -DryRun:$DryRun) }
            '3' { [void](Invoke-N13Audit -Session $Session -IncludeDuplicates:$IncludeDuplicates) }
            '4' { Show-N13LatestReport }
            '5' { return }
            default { Write-N13Console 'Invalid selection.' -Kind Warning }
        }
        Write-Host ''
        [void](Read-Host 'Press Enter to continue')
    }
}

function Clear-CDriveSpace {
    <#
    .SYNOPSIS
        N13 C: Drive Manager - safe storage analysis and cleanup.

    .DESCRIPTION
        Quick mode removes safe, rebuildable caches. Deep mode adds Windows Update,
        Delivery Optimization, WER, old logs, application/dev caches and optional
        DISM component cleanup. Audit mode is strictly read-only.

        Every deletion is authorized by a centralized safety guard. GameLoop,
        TxGameAssistant, personal data, WinSxS, Windows Installer, DriverStore,
        restore points and installed applications are protected.

    .PARAMETER Mode
        Menu (default), Quick, Deep or Audit.

    .PARAMETER Categories
        Explicit cleaner IDs to run (for example UserTemp, BrowserCache, DevCache).

    .PARAMETER ShowReport
        Display the most recent report and exit.

    .PARAMETER Yes
        Non-interactive: do not prompt per category. Administrator-only categories
        are skipped when not elevated.

    .PARAMETER DryRun
        Analyze and report what would be deleted without deleting anything.

    .PARAMETER IncludeDuplicates
        Include duplicate-file analysis in audit mode (read-only).

    .PARAMETER NoElevate
        Never offer an elevated restart; skip administrator-only categories.

    .EXAMPLE
        Clear-CDriveSpace

    .EXAMPLE
        Clear-CDriveSpace -Mode Audit

    .EXAMPLE
        Clear-CDriveSpace -Mode Quick -DryRun

    .EXAMPLE
        Clear-CDriveSpace -Mode Deep -Categories DevCache, WindowsUpdateCache -Yes
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [ValidateSet('Menu', 'Quick', 'Deep', 'Audit')][string]$Mode = 'Menu',
        [string[]]$Categories,
        [switch]$ShowReport,
        [switch]$Yes,
        [switch]$DryRun,
        [switch]$IncludeDuplicates,
        [switch]$NoElevate
    )

    if ($WhatIfPreference) { $DryRun = $true; $Yes = $true }
    if ($ShowReport) { Show-N13LatestReport; return }

    if ($Categories -and $Categories.Count -gt 0) {
        $known = @(Get-N13CleanerCatalog -Mode All | ForEach-Object { $_.Id })
        $invalid = @($Categories | Where-Object { $known -notcontains $_ })
        if ($invalid.Count -gt 0) {
            Write-N13Console ('Unknown category id(s): {0}' -f ($invalid -join ', ')) -Kind Error
            Write-N13Console ('Valid ids: {0}' -f ($known -join ', ')) -Kind Muted
            return
        }
        if ($Mode -eq 'Menu') { $Mode = 'Deep' }
    }

    $session = New-N13Session -Mode $Mode
    Write-N13Log -Session $session -Level 'Info' -Message 'Session started' -Data @{
        mode = $Mode; dryRun = [bool]$DryRun; elevated = (Test-N13IsElevated); categories = ($Categories -join ',')
    }

    $handler = $null
    if ([Environment]::UserInteractive) {
        try {
            $script:N13ActiveSession = $session
            $handler = [ConsoleCancelEventHandler] {
                param($eventSender, $cancelEventArgs)
                $null = $eventSender
                $cancelEventArgs.Cancel = $true
                if ($script:N13ActiveSession) { $script:N13ActiveSession.Cancel.Requested = $true }
                Write-Host ''
                Write-Host 'Cancellation requested - finishing the current file safely...' -ForegroundColor Yellow
            }
            [Console]::add_CancelKeyPress($handler)
        }
        catch { $handler = $null }
    }

    try {
        if ($Mode -eq 'Audit') {
            return (Invoke-N13Audit -Session $session -IncludeDuplicates:$IncludeDuplicates)
        }
        if ($Mode -eq 'Menu') {
            if (-not [Environment]::UserInteractive) {
                Write-N13Console 'Non-interactive host: use -Mode Quick|Deep|Audit.' -Kind Warning
                return
            }
            Start-N13Menu -Session $session -DryRun:$DryRun -IncludeDuplicates:$IncludeDuplicates
            return
        }
        return (Invoke-N13QuickOrDeep -Session $session -Mode $Mode -Categories $Categories -Yes:$Yes -DryRun:$DryRun -NoElevate:$NoElevate)
    }
    finally {
        if ($handler) {
            try { [Console]::remove_CancelKeyPress($handler) } catch { }
        }
        $session.FinishedAt = Get-Date
        Write-N13Log -Session $session -Level 'Info' -Message 'Session finished' -Data @{ cancelled = $session.Cancel.Requested }
    }
}

# ------------------------------------------------------------------------------
# Public read-only helpers
# ------------------------------------------------------------------------------

function Get-N13CDriveInfo {
    <# Returns C: capacity, used and free space. Read-only. #>
    [CmdletBinding()]
    param()
    return Get-N13VolumeInfo -DriveLetter C
}

function Get-N13CleanupCandidate {
    <# Returns scan results (sizes, counts, eligibility) without deleting anything. #>
    [CmdletBinding()]
    param(
        [ValidateSet('Quick', 'Deep')][string]$Mode = 'Quick',
        [string[]]$Categories
    )
    $session = New-N13Session -Mode $Mode
    return Get-N13ScanSummary -Session $session -Mode $Mode -OnlyCategories $Categories
}

function Show-N13Report {
    <# Displays the newest report. #>
    [CmdletBinding()]
    param([ValidateSet('Any', 'Cleanup', 'Storage')][string]$Kind = 'Any')
    Show-N13LatestReport -Kind $Kind
}
