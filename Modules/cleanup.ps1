# ═══════════════════════════════════════════════════════════════════════════════
# N13 C: Drive Manager - lazy loader (performance + compatibility)
# -------------------------------------------------------------------------------
# Loading N13.CDriveManager costs ~0.6 s. The exported commands below are thin
# proxies that import the real module on first use, then forward all arguments.
# Existing command names, parameters and behavior are preserved.
# ═══════════════════════════════════════════════════════════════════════════════

$script:N13CDriveManagerManifest = Join-Path $PSScriptRoot 'N13.CDriveManager\N13.CDriveManager.psd1'

function Initialize-N13CDriveManager {
    [CmdletBinding()]
    param()
    if (Get-Module -Name 'N13.CDriveManager' -ErrorAction SilentlyContinue) { return }
    if (-not (Test-Path -LiteralPath $script:N13CDriveManagerManifest)) {
        throw "N13.CDriveManager module not found at: $($script:N13CDriveManagerManifest)"
    }
    Import-Module $script:N13CDriveManagerManifest -Global -Force -DisableNameChecking -ErrorAction Stop
}

function Clear-CDriveSpace {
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
    Initialize-N13CDriveManager
    if ($WhatIfPreference) { $DryRun = $true; $Yes = $true }
    & 'N13.CDriveManager\Clear-CDriveSpace' @PSBoundParameters
}

function Get-N13CDriveInfo {
    [CmdletBinding()]
    param()
    Initialize-N13CDriveManager
    & 'N13.CDriveManager\Get-N13CDriveInfo' @PSBoundParameters
}

function Get-N13CleanupCandidate {
    [CmdletBinding()]
    param(
        [ValidateSet('Quick', 'Deep')][string]$Mode = 'Quick',
        [string[]]$Categories
    )
    Initialize-N13CDriveManager
    & 'N13.CDriveManager\Get-N13CleanupCandidate' @PSBoundParameters
}

function Show-N13Report {
    [CmdletBinding()]
    param([ValidateSet('Any', 'Cleanup', 'Storage')][string]$Kind = 'Any')
    Initialize-N13CDriveManager
    & 'N13.CDriveManager\Show-N13Report' @PSBoundParameters
}

function Invoke-N13Cleanup {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Session,
        [ValidateSet('Quick', 'Deep')][string]$Mode = 'Quick',
        [string[]]$Categories,
        [switch]$AssumeYes,
        [switch]$DryRun,
        [switch]$IncludeDuplicates
    )
    Initialize-N13CDriveManager
    & 'N13.CDriveManager\Invoke-N13Cleanup' @PSBoundParameters
}

function Get-N13StorageAudit {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Session,
        [switch]$IncludeDuplicates,
        [int]$DuplicateMinSizeMB = 5
    )
    Initialize-N13CDriveManager
    & 'N13.CDriveManager\Get-N13StorageAudit' @PSBoundParameters
}

function Get-N13LatestReport {
    [CmdletBinding()]
    param([ValidateSet('Any', 'Cleanup', 'Storage')][string]$Kind = 'Any')
    Initialize-N13CDriveManager
    & 'N13.CDriveManager\Get-N13LatestReport' @PSBoundParameters
}

function Get-N13ScanSummary {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Session,
        [ValidateSet('Quick', 'Deep', 'All')][string]$Mode = 'Quick',
        [string[]]$OnlyCategories,
        [switch]$Refresh
    )
    Initialize-N13CDriveManager
    & 'N13.CDriveManager\Get-N13ScanSummary' @PSBoundParameters
}

function Find-N13DuplicateFiles {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string[]]$Paths,
        [int]$MinSizeMB = 5,
        [int]$MaxFiles = 40000,
        [double]$MaxHashGB = 8,
        $Session
    )
    Initialize-N13CDriveManager
    & 'N13.CDriveManager\Find-N13DuplicateFiles' @PSBoundParameters
}

function Format-Size {
    [CmdletBinding()]
    param([long]$Bytes)
    Initialize-N13CDriveManager
    & 'N13.CDriveManager\Format-Size' @PSBoundParameters
}

function Get-FolderSize {
    [CmdletBinding()]
    param([string[]]$Paths, [TimeSpan]$MinAge = [TimeSpan]::Zero)
    Initialize-N13CDriveManager
    & 'N13.CDriveManager\Get-FolderSize' @PSBoundParameters
}

function Clean-UserTemp {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param([switch]$Yes)
    Initialize-N13CDriveManager
    & 'N13.CDriveManager\Clean-UserTemp' @PSBoundParameters
}
function Clean-WindowsTemp {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param([switch]$Yes)
    Initialize-N13CDriveManager
    & 'N13.CDriveManager\Clean-WindowsTemp' @PSBoundParameters
}
function Clean-Prefetch {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param([switch]$Yes)
    Initialize-N13CDriveManager
    & 'N13.CDriveManager\Clean-Prefetch' @PSBoundParameters
}
function Clean-ErrorLogs {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param([switch]$Yes)
    Initialize-N13CDriveManager
    & 'N13.CDriveManager\Clean-ErrorLogs' @PSBoundParameters
}
function Clean-WinSxS {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param([switch]$Yes)
    Initialize-N13CDriveManager
    & 'N13.CDriveManager\Clean-WinSxS' @PSBoundParameters
}
function Clean-BrowserCache {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param([switch]$Yes)
    Initialize-N13CDriveManager
    & 'N13.CDriveManager\Clean-BrowserCache' @PSBoundParameters
}
function Clean-RecycleBin {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param([switch]$Yes)
    Initialize-N13CDriveManager
    & 'N13.CDriveManager\Clean-RecycleBin' @PSBoundParameters
}
