#Requires -Version 5.1
<#
.SYNOPSIS
    Safely uninstall files installed by Install-Profile.ps1.
.DESCRIPTION
    Moves only files recorded in .n13-profile-manifest.json to
    %LOCALAPPDATA%\N13\PowerShellPrivate\Backups\Install\uninstall-<timestamp>
    (never deletes them). Unrelated files and private audit data are untouched.
    Files from the latest pre-install backup are restored for managed paths.
    The operation is transactional: if moving fails, files and the manifest are
    restored to their previous state.
.PARAMETER Destination
    Installed profile directory. Defaults to Documents\PowerShell.
.PARAMETER BackupRoot
    Backup root used by Install-Profile.ps1 (defaults to the private user-data location).
.EXAMPLE
    .\tools\Uninstall-Profile.ps1 -WhatIf
    .\tools\Uninstall-Profile.ps1
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [string]$Destination,
    [string]$BackupRoot = (Join-Path $env:LOCALAPPDATA 'N13\PowerShellPrivate\Backups\Install')
)

$ErrorActionPreference = 'Stop'
if (-not $Destination) {
    $documents = [Environment]::GetFolderPath('MyDocuments')
    if ([string]::IsNullOrWhiteSpace($documents)) { $documents = Join-Path $HOME 'Documents' }
    $Destination = Join-Path $documents 'PowerShell'
}
$Destination = [System.IO.Path]::GetFullPath($Destination)
$manifestPath = Join-Path $Destination '.n13-profile-manifest.json'
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    throw "No installation manifest found at $manifestPath. Nothing was changed."
}
$manifestBytes = [System.IO.File]::ReadAllBytes($manifestPath)
$manifestRaw = [System.Text.Encoding]::UTF8.GetString($manifestBytes)
if ($manifestRaw.Length -gt 0 -and [int]$manifestRaw[0] -eq 0xFEFF) { $manifestRaw = $manifestRaw.Substring(1) }
try { $manifest = $manifestRaw | ConvertFrom-Json -ErrorAction Stop }
catch { throw "Installation manifest is invalid: $manifestPath. Nothing was changed." }
if ($manifest.name -and [string]$manifest.name -ne 'N13.PowerShellProfile') {
    throw "Installation manifest does not belong to N13 PowerShell Profile: $manifestPath"
}
if (-not $manifest.files) { throw "Installation manifest is empty or invalid: $manifestPath" }

function Test-N13UninstallSafeRelativePath {
    param([string]$RelativePath)
    if ([string]::IsNullOrWhiteSpace($RelativePath)) { return $false }
    if ([System.IO.Path]::IsPathRooted($RelativePath)) { return $false }
    if ($RelativePath -match '^[\\/]' -or $RelativePath -match ':') { return $false }
    if ($RelativePath -match '(^|[\\/])\.\.([\\/]|$)') { return $false }
    return $true
}

$entries = @($manifest.files.PSObject.Properties)
$managedRels = @{}
foreach ($prop in $entries) {
    $rel = [string]$prop.Name
    if (-not (Test-N13UninstallSafeRelativePath $rel)) {
        throw "Refusing unsafe path in installation manifest: $rel"
    }
    $managedRels[$rel] = [string]$prop.Value
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backupDir = Join-Path $BackupRoot ("uninstall-{0}-{1}" -f $stamp, ([guid]::NewGuid().ToString('N').Substring(0, 6)))
if (-not $PSCmdlet.ShouldProcess($Destination, ("Uninstall N13 profile files listed in manifest ({0} files); files are moved to {1}\uninstall-*" -f $entries.Count, $BackupRoot))) { return }

$moved = New-Object System.Collections.Generic.List[object]
$missing = 0; $modified = 0; $restored = 0
try {
    foreach ($prop in $entries) {
        $rel = [string]$prop.Name
        $expected = [string]$prop.Value
        $dst = Join-Path $Destination $rel
        if (-not (Test-Path -LiteralPath $dst -PathType Leaf)) { $missing++; continue }
        $actual = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash
        if ($actual -ne $expected) { $modified++ }
        $bak = Join-Path $backupDir $rel
        $bakDir = Split-Path -Parent $bak
        if (-not (Test-Path -LiteralPath $bakDir)) { $null = New-Item -ItemType Directory -Path $bakDir -Force }
        Move-Item -LiteralPath $dst -Destination $bak -Force
        if ((Get-FileHash -LiteralPath $bak -Algorithm SHA256).Hash -ne $actual) { throw "Backup verification failed for $rel" }
        $moved.Add([pscustomobject]@{ Rel = $rel; Backup = $bak; Hash = $actual })
    }

    if (Test-Path -LiteralPath $BackupRoot -PathType Container) {
        $latestBackup = Get-ChildItem -LiteralPath $BackupRoot -Directory -Filter 'pre-install-*' -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending | Select-Object -First 1
        if ($latestBackup) {
            $baseLength = $latestBackup.FullName.Length + 1
            foreach ($f in @(Get-ChildItem -LiteralPath $latestBackup.FullName -Recurse -File -ErrorAction SilentlyContinue)) {
                $rel = $f.FullName.Substring($baseLength)
                if (-not (Test-N13UninstallSafeRelativePath $rel)) { continue }
                if (-not $managedRels.ContainsKey($rel)) { continue }
                $target = Join-Path $Destination $rel
                $targetDir = Split-Path -Parent $target
                if (-not (Test-Path -LiteralPath $targetDir)) { $null = New-Item -ItemType Directory -Path $targetDir -Force }
                Copy-Item -LiteralPath $f.FullName -Destination $target -Force
                if ((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash) {
                    throw "Restore verification failed for $rel"
                }
                $restored++
            }
        }
    }

    Remove-Item -LiteralPath $manifestPath -Force
    if (Test-Path -LiteralPath $manifestPath) { throw 'Installation manifest could not be removed.' }

    # Remove empty directories that belonged to managed files (never unrelated content).
    $dirs = @{}
    foreach ($rel in $managedRels.Keys) {
        $parent = Split-Path -Parent $rel
        while (-not [string]::IsNullOrWhiteSpace($parent) -and $parent -ne '.') {
            $dirs[$parent] = $true
            $next = Split-Path -Parent $parent
            if ($next -eq $parent) { break }
            $parent = $next
        }
    }
    foreach ($relDir in @($dirs.Keys | Sort-Object { $_.Length } -Descending)) {
        $fullDir = Join-Path $Destination $relDir
        if ((Test-Path -LiteralPath $fullDir -PathType Container) -and @(Get-ChildItem -LiteralPath $fullDir -Force -ErrorAction SilentlyContinue).Count -eq 0) {
            Remove-Item -LiteralPath $fullDir -Force -ErrorAction SilentlyContinue
        }
    }

    [pscustomobject]@{
        Destination     = $Destination
        Version         = [string]$manifest.version
        MovedToBackup   = $moved.Count
        ModifiedFiles   = $modified
        MissingFiles    = $missing
        RestoredFromPre = $restored
        BackupRoot      = $backupDir
        Verified        = $true
    }
}
catch {
    $failureMessage = $_.Exception.Message
    foreach ($item in $moved) {
        try {
            $dst = Join-Path $Destination $item.Rel
            $dstDir = Split-Path -Parent $dst
            if (-not (Test-Path -LiteralPath $dstDir)) { $null = New-Item -ItemType Directory -Path $dstDir -Force -ErrorAction SilentlyContinue }
            if (Test-Path -LiteralPath $item.Backup -PathType Leaf) { Copy-Item -LiteralPath $item.Backup -Destination $dst -Force -ErrorAction SilentlyContinue }
        }
        catch { }
    }
    try { [System.IO.File]::WriteAllBytes($manifestPath, $manifestBytes) } catch { }
    throw ("Uninstall failed and was rolled back: {0}" -f $failureMessage)
}
