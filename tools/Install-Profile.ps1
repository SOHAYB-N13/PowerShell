#Requires -Version 5.1
<#
.SYNOPSIS
    Safely install or update the N13 PowerShell profile for the current user.
.DESCRIPTION
    Copies the profile entry point and the project's runtime modules into a
    user-scope PowerShell profile directory (default: Documents\PowerShell).
    Existing, differing files are backed up first under %LOCALAPPDATA%\N13\PowerShellPrivate\Backups\Install\pre-install-<timestamp>.
    No administrator rights, registry changes or third-party modules are needed.
    The operation is idempotent: unchanged files are skipped.
.PARAMETER Destination
    Profile directory to install into. Defaults to $HOME\Documents\PowerShell.
    Tests pass a temporary directory here.
.PARAMETER BackupRoot
    Where pre-install backups are written (outside the repository by default).
.EXAMPLE
    .\tools\Install-Profile.ps1 -WhatIf
    .\tools\Install-Profile.ps1
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [string]$Destination = (Join-Path $HOME 'Documents\PowerShell'),
    [string]$Source = (Split-Path -Parent $PSScriptRoot),
    [string]$BackupRoot = (Join-Path $env:LOCALAPPDATA 'N13\PowerShellPrivate\Backups\Install')
)

$ErrorActionPreference = 'Stop'
$Source = [System.IO.Path]::GetFullPath($Source)
$Destination = [System.IO.Path]::GetFullPath($Destination)

if ($Destination -match '^[A-Za-z]:\\?$' -or $Destination.Length -lt 4) {
    throw "Refusing to install into a drive root: $Destination"
}
if (-not (Test-Path -LiteralPath (Join-Path $Source 'Microsoft.PowerShell_profile.ps1') -PathType Leaf)) {
    throw "Source does not look like the N13 profile project: $Source"
}

$files = New-Object System.Collections.Generic.List[string]
$files.Add('Microsoft.PowerShell_profile.ps1')
$loose = @(
    'console.ps1', 'elevation.ps1', 'navigation.ps1', 'smart-cd.ps1', 'files.ps1', 'search.ps1', 'git.ps1',
    'network.ps1', 'network-reset.ps1', 'system.ps1', 'clipboard.ps1', 'utilities.ps1',
    'crypto.ps1', 'cleanup.ps1', 'admin.ps1', 'app-uninstaller.ps1', 'profile.ps1',
    'help.ps1', 'network-priority.ps1', 'ram-tools.ps1', 'startup.ps1', 'timer.ps1'
)
foreach ($f in $loose) { $files.Add((Join-Path 'Modules' $f)) }
foreach ($dir in @('Modules\N13.CDriveManager', 'Modules\AppUninstaller', 'Modules\N13.AppUninstaller')) {
    $fullDir = Join-Path $Source $dir
    if (Test-Path -LiteralPath $fullDir -PathType Container) {
        foreach ($f in @(Get-ChildItem -LiteralPath $fullDir -Recurse -File -Include *.ps1, *.psm1, *.psd1, *.md)) {
            $files.Add($f.FullName.Substring($Source.Length + 1))
        }
    }
}

$missing = @($files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $Source $_) -PathType Leaf) })
if ($missing.Count -gt 0) { throw ("Source files missing: {0}" -f ($missing -join ', ')) }

if (-not $PSCmdlet.ShouldProcess($Destination, ("Install/update {0} profile file(s)" -f $files.Count))) { return }

if (-not (Test-Path -LiteralPath $Destination)) {
    $null = New-Item -ItemType Directory -Path $Destination -Force
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backupDir = Join-Path $BackupRoot ("pre-install-{0}" -f $stamp)
$manifestPath = Join-Path $Destination '.n13-profile-manifest.json'

$manifestFiles = [ordered]@{}
$updated = 0; $unchanged = 0; $backedUp = 0
$sourceFull = [System.IO.Path]::GetFullPath($Source).TrimEnd('\')
$destFull = $Destination.TrimEnd('\')
$sameRoot = $sourceFull.Equals($destFull, [System.StringComparison]::OrdinalIgnoreCase)

foreach ($rel in $files) {
    $src = Join-Path $Source $rel
    $dst = Join-Path $Destination $rel
    $srcHash = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash
    $needCopy = $true
    if (Test-Path -LiteralPath $dst -PathType Leaf) {
        $dstHash = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash
        if ($dstHash -eq $srcHash) { $needCopy = $false; $unchanged++ }
        elseif (-not $sameRoot) {
            $bak = Join-Path $backupDir $rel
            $bakDir = Split-Path -Parent $bak
            if (-not (Test-Path -LiteralPath $bakDir)) { $null = New-Item -ItemType Directory -Path $bakDir -Force }
            Copy-Item -LiteralPath $dst -Destination $bak -Force
            $backedUp++
        }
    }
    if ($needCopy -and -not $sameRoot) {
        $dstDir = Split-Path -Parent $dst
        if (-not (Test-Path -LiteralPath $dstDir)) { $null = New-Item -ItemType Directory -Path $dstDir -Force }
        Copy-Item -LiteralPath $src -Destination $dst -Force
        $updated++
    }
    $manifestFiles[$rel] = $srcHash
}

$manifest = [ordered]@{
    name        = 'N13.PowerShellProfile'
    version     = '3.1.0'
    installedAt = (Get-Date).ToString('o')
    destination = $Destination
    files       = $manifestFiles
}
if (-not $sameRoot) {
    $manifest | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $manifestPath -Encoding UTF8
}

[pscustomobject]@{
    Destination = $Destination
    TotalFiles  = $files.Count
    Updated     = $updated
    Unchanged   = $unchanged
    BackedUp    = $backedUp
    BackupRoot  = $(if ($backedUp -gt 0) { $backupDir } else { $null })
    Manifest    = $manifestPath
}
