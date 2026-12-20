#Requires -Version 5.1
<#
.SYNOPSIS
    Safely uninstall files installed by Install-Profile.ps1.
.DESCRIPTION
    Moves only files recorded in .n13-profile-manifest.json to
    %LOCALAPPDATA%\N13\PowerShellPrivate\Backups\Install\uninstall-<timestamp>
    (never deletes them). Unrelated files and UninstallAudit/ personal data are
    never touched. If a pre-install backup exists, its files are restored.
.PARAMETER BackupRoot
    Backup root used by Install-Profile.ps1 (defaults to the private user-data location).
.EXAMPLE
    .\tools\Uninstall-Profile.ps1 -WhatIf
    .\tools\Uninstall-Profile.ps1
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [string]$Destination = (Join-Path $HOME 'Documents\PowerShell'),
    [string]$BackupRoot = (Join-Path $env:LOCALAPPDATA 'N13\PowerShellPrivate\Backups\Install')
)

$ErrorActionPreference = 'Stop'
$Destination = [System.IO.Path]::GetFullPath($Destination)
$manifestPath = Join-Path $Destination '.n13-profile-manifest.json'
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    throw "No installation manifest found at $manifestPath. Nothing was changed."
}
$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
if (-not $manifest.Files) { throw "Installation manifest is empty or invalid: $manifestPath" }
foreach ($prop in @($manifest.Files.PSObject.Properties)) {
    $rel = [string]$prop.Name
    if ([System.IO.Path]::IsPathRooted($rel) -or $rel -match '(^|[\\/])\.\.([\\/]|$)') {
        throw "Refusing unsafe path in installation manifest: $rel"
    }
}
if (-not $PSCmdlet.ShouldProcess($Destination, ("Uninstall N13 profile files listed in manifest ({0} files); files are moved to {1}\uninstall-*" -f @($manifest.files.PSObject.Properties).Count, $BackupRoot))) { return }

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backupDir = Join-Path $BackupRoot ("uninstall-{0}" -f $stamp)
$moved = 0; $missing = 0; $modified = 0

foreach ($prop in @($manifest.files.PSObject.Properties)) {
    $rel = $prop.Name
    $expected = [string]$prop.Value
    $dst = Join-Path $Destination $rel
    if (-not (Test-Path -LiteralPath $dst -PathType Leaf)) { $missing++; continue }
    $actual = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash
    if ($actual -ne $expected) { $modified++ }
    $bak = Join-Path $backupDir $rel
    $bakDir = Split-Path -Parent $bak
    if (-not (Test-Path -LiteralPath $bakDir)) { $null = New-Item -ItemType Directory -Path $bakDir -Force }
    Move-Item -LiteralPath $dst -Destination $bak -Force
    $moved++
}

$restored = 0
if (Test-Path -LiteralPath $BackupRoot -PathType Container) {
    $latestBackup = Get-ChildItem -LiteralPath $BackupRoot -Directory -Filter 'pre-install-*' -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending | Select-Object -First 1
    if ($latestBackup) {
        foreach ($f in @(Get-ChildItem -LiteralPath $latestBackup.FullName -Recurse -File -ErrorAction SilentlyContinue)) {
            $rel = $f.FullName.Substring($latestBackup.FullName.Length + 1)
            $target = Join-Path $Destination $rel
            $targetDir = Split-Path -Parent $target
            if (-not (Test-Path -LiteralPath $targetDir)) { $null = New-Item -ItemType Directory -Path $targetDir -Force }
            Copy-Item -LiteralPath $f.FullName -Destination $target -Force
            $restored++
        }
    }
}

Remove-Item -LiteralPath $manifestPath -Force -ErrorAction SilentlyContinue

[pscustomobject]@{
    Destination     = $Destination
    MovedToBackup   = $moved
    ModifiedFiles   = $modified
    MissingFiles    = $missing
    RestoredFromPre = $restored
    BackupRoot      = $backupDir
}
