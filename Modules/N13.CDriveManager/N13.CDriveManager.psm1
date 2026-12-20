# ==============================================================================
# N13.CDriveManager - module root
# Load order is deliberate: primitives -> classifier -> safety -> registry ->
# cleaners -> scanner -> engine -> reports -> UI.
# ==============================================================================

$script:N13ModuleRoot = $PSScriptRoot
$script:N13ActiveSession = $null

$coreFirst = @(
    'Logger.ps1'
    'AdminCheck.ps1'
    'SizeCalculator.ps1'
    'FileClassifier.ps1'
    'SafetyGuard.ps1'
    'Registry.ps1'
)
foreach ($file in $coreFirst) {
    . (Join-Path $PSScriptRoot ('Core\' + $file))
}

foreach ($cleaner in @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'Cleaners') -Filter '*.ps1' -File | Sort-Object Name)) {
    . $cleaner.FullName
}

$coreLast = @(
    'Scanner.ps1'
    'DuplicateFinder.ps1'
    'CleanupEngine.ps1'
)
foreach ($file in $coreLast) {
    . (Join-Path $PSScriptRoot ('Core\' + $file))
}

foreach ($report in @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'Reports') -Filter '*.ps1' -File | Sort-Object Name)) {
    . $report.FullName
}

. (Join-Path $PSScriptRoot 'Core\UI.ps1')

# ------------------------------------------------------------------------------
# Backward-compatible shims for the original cleanup.ps1 surface.
# ------------------------------------------------------------------------------

function Format-Size {
    [CmdletBinding()]
    param([long]$Bytes)
    return (Format-N13Size -Bytes $Bytes)
}

function Get-FolderSize {
    [CmdletBinding()]
    param([string[]]$Paths, [TimeSpan]$MinAge = [TimeSpan]::Zero)
    $total = [long]0
    $hours = $MinAge.TotalHours
    foreach ($p in $Paths) {
        if (-not (Test-Path -LiteralPath $p)) { continue }
        $m = Measure-N13Path -Path $p -Recurse -MinAgeHours $hours
        $total += $m.AllocatedBytes
    }
    return $total
}

function Clean-UserTemp {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param([switch]$Yes)
    $r = Clear-CDriveSpace -Mode Quick -Categories UserTemp -Yes:$Yes -DryRun:$WhatIfPreference
    if ($r) { return [long]$r.RemovedAllocatedBytes }
    return [long]0
}

function Clean-WindowsTemp {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param([switch]$Yes)
    $r = Clear-CDriveSpace -Mode Quick -Categories WindowsTemp -Yes:$Yes -DryRun:$WhatIfPreference
    if ($r) { return [long]$r.RemovedAllocatedBytes }
    return [long]0
}

function Clean-Prefetch {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param([switch]$Yes)
    $r = Clear-CDriveSpace -Mode Deep -Categories Prefetch -Yes:$Yes -DryRun:$WhatIfPreference
    if ($r) { return [long]$r.RemovedAllocatedBytes }
    return [long]0
}

function Clean-ErrorLogs {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param([switch]$Yes)
    $r = Clear-CDriveSpace -Mode Deep -Categories ErrorReports -Yes:$Yes -DryRun:$WhatIfPreference
    if ($r) { return [long]$r.RemovedAllocatedBytes }
    return [long]0
}

function Clean-WinSxS {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param([switch]$Yes)
    $r = Clear-CDriveSpace -Mode Deep -Categories WinSxS -Yes:$Yes -DryRun:$WhatIfPreference
    if ($r) { return [long]$r.RemovedAllocatedBytes }
    return [long]0
}

function Clean-BrowserCache {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param([switch]$Yes)
    $r = Clear-CDriveSpace -Mode Quick -Categories BrowserCache -Yes:$Yes -DryRun:$WhatIfPreference
    if ($r) { return [long]$r.RemovedAllocatedBytes }
    return [long]0
}

function Clean-RecycleBin {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param([switch]$Yes)
    $r = Clear-CDriveSpace -Mode Deep -Categories RecycleBin -Yes:$Yes -DryRun:$WhatIfPreference
    if ($r) { return [long]$r.RemovedAllocatedBytes }
    return [long]0
}

Export-ModuleMember -Function @(
    'Clear-CDriveSpace'
    'Get-N13CDriveInfo'
    'Get-N13CleanupCandidate'
    'Show-N13Report'
    'Invoke-N13Cleanup'
    'Get-N13StorageAudit'
    'Get-N13LatestReport'
    'Get-N13ScanSummary'
    'Find-N13DuplicateFiles'
    # Backward compatibility
    'Format-Size'
    'Get-FolderSize'
    'Clean-UserTemp'
    'Clean-WindowsTemp'
    'Clean-Prefetch'
    'Clean-ErrorLogs'
    'Clean-WinSxS'
    'Clean-BrowserCache'
    'Clean-RecycleBin'
)
