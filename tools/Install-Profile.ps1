#Requires -Version 5.1
<#
.SYNOPSIS
    Safely install or update the N13 PowerShell profile for the current user.
.DESCRIPTION
    Copies the profile entry point and the project's runtime modules into a
    user-scope PowerShell 7 profile directory (default: the user's Documents\PowerShell,
    honoring Documents redirection/OneDrive). Existing differing files are backed up
    first under %LOCALAPPDATA%\N13\PowerShellPrivate\Backups\Install\pre-install-<timestamp>.
    No administrator rights, registry changes or third-party modules are needed.
    The operation is idempotent and transactional: if copying, hash verification or
    profile load verification fails, changed files are rolled back from the backup.
.PARAMETER Destination
    Profile directory to install into. Defaults to Documents\PowerShell.
.PARAMETER Source
    Project root to install from. Defaults to the parent of tools\.
.PARAMETER BackupRoot
    Where pre-install backups are written (outside the repository by default).
.PARAMETER SourceCommit
    Optional git commit SHA recorded in the installation manifest.
.EXAMPLE
    .\tools\Install-Profile.ps1 -WhatIf
    .\tools\Install-Profile.ps1
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [string]$Destination,
    [string]$Source = (Split-Path -Parent $PSScriptRoot),
    [string]$BackupRoot = (Join-Path $env:LOCALAPPDATA 'N13\PowerShellPrivate\Backups\Install'),
    [string]$SourceCommit = ''
)

$ErrorActionPreference = 'Stop'
$Source = [System.IO.Path]::GetFullPath($Source)
if (-not $Destination) {
    $documents = [Environment]::GetFolderPath('MyDocuments')
    if ([string]::IsNullOrWhiteSpace($documents)) { $documents = Join-Path $HOME 'Documents' }
    $Destination = Join-Path $documents 'PowerShell'
}
$Destination = [System.IO.Path]::GetFullPath($Destination)

if ($Destination -match '^[A-Za-z]:\\?$' -or $Destination.Length -lt 4) {
    throw "Refusing to install into a drive root: $Destination"
}
if (-not (Test-Path -LiteralPath (Join-Path $Source 'Microsoft.PowerShell_profile.ps1') -PathType Leaf)) {
    throw "Source does not look like the N13 profile project: $Source"
}
$versionPath = Join-Path $Source 'VERSION'
if (-not (Test-Path -LiteralPath $versionPath -PathType Leaf)) {
    throw "Source is missing VERSION: $Source"
}
$version = (Get-Content -LiteralPath $versionPath -Raw -ErrorAction Stop).Trim()
if ($version -notmatch '^\d+\.\d+\.\d+$') {
    throw "Invalid VERSION file in source: $version"
}
if ($SourceCommit -and $SourceCommit -notmatch '^[0-9a-f]{40}$') {
    throw "SourceCommit must be a 40-character lowercase hexadecimal commit SHA."
}

function Ensure-N13Directory {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[string]]$Created
    )
    if (Test-Path -LiteralPath $Path -PathType Container) { return }
    $missing = New-Object System.Collections.Generic.List[string]
    $probe = $Path
    while ($probe -and -not (Test-Path -LiteralPath $probe)) {
        $missing.Add($probe)
        $probe = Split-Path -Parent $probe
    }
    $null = New-Item -ItemType Directory -Path $Path -Force
    foreach ($dir in $missing) { $Created.Add($dir) }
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
        foreach ($f in @(Get-ChildItem -LiteralPath $fullDir -Recurse -File | Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1', '.md' } | Sort-Object FullName)) {
            $files.Add($f.FullName.Substring($Source.Length + 1))
        }
    }
}

$missing = @($files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $Source $_) -PathType Leaf) })
if ($missing.Count -gt 0) { throw ("Source files missing: {0}" -f ($missing -join ', ')) }

$requiredInstalled = @(
    'Microsoft.PowerShell_profile.ps1',
    'Modules\console.ps1', 'Modules\elevation.ps1', 'Modules\cleanup.ps1', 'Modules\admin.ps1',
    'Modules\N13.CDriveManager\N13.CDriveManager.psd1',
    'Modules\N13.AppUninstaller\N13.AppUninstaller.psd1',
    'Modules\N13.AppUninstaller\N13.AppUninstaller.psm1',
    'Modules\AppUninstaller\00-core.ps1'
)
$missingRequired = @($requiredInstalled | Where-Object { $files -notcontains $_ })
if ($missingRequired.Count -gt 0) { throw ("Required project modules missing: {0}" -f ($missingRequired -join ', ')) }

if (-not $PSCmdlet.ShouldProcess($Destination, ("Install/update N13 profile v{0} ({1} files)" -f $version, $files.Count))) { return }

$createdDirs = New-Object System.Collections.Generic.List[string]
Ensure-N13Directory -Path $Destination -Created $createdDirs

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backupDir = Join-Path $BackupRoot ("pre-install-{0}-{1}" -f $stamp, ([guid]::NewGuid().ToString('N').Substring(0, 6)))
$manifestPath = Join-Path $Destination '.n13-profile-manifest.json'
$manifestFiles = [ordered]@{}
$updated = 0; $unchanged = 0; $backedUp = 0
$sourceFull = [System.IO.Path]::GetFullPath($Source).TrimEnd('\')
$destFull = $Destination.TrimEnd('\')
$sameRoot = $sourceFull.Equals($destFull, [System.StringComparison]::OrdinalIgnoreCase)
$backedUpFiles = New-Object System.Collections.Generic.List[object]
$createdFiles = New-Object System.Collections.Generic.List[string]
$manifestExisted = Test-Path -LiteralPath $manifestPath -PathType Leaf
$oldManifestBytes = $null
if ($manifestExisted) {
    try { $oldManifestBytes = [System.IO.File]::ReadAllBytes($manifestPath) } catch { $oldManifestBytes = $null }
}

try {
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
                if ((Get-FileHash -LiteralPath $bak -Algorithm SHA256).Hash -ne $dstHash) { throw "Backup verification failed for $rel" }
                $backedUp++
                $backedUpFiles.Add([pscustomobject]@{ Rel = $rel; Backup = $bak; Hash = $dstHash })
            }
        }
        else {
            $createdFiles.Add($dst)
        }
        if ($needCopy -and -not $sameRoot) {
            $dstDir = Split-Path -Parent $dst
            Ensure-N13Directory -Path $dstDir -Created $createdDirs
            Copy-Item -LiteralPath $src -Destination $dst -Force
            $updated++
        }
        if (-not $sameRoot) {
            if (-not (Test-Path -LiteralPath $dst -PathType Leaf)) { throw "Installed file missing after copy: $rel" }
            if ((Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash -ne $srcHash) { throw "Installed-file hash verification failed for $rel" }
        }
        $manifestFiles[$rel] = $srcHash
    }

    foreach ($rel in $requiredInstalled) {
        if (-not (Test-Path -LiteralPath (Join-Path $Destination $rel) -PathType Leaf)) {
            throw "Required installed module missing: $rel"
        }
    }

    $manifest = [ordered]@{
        name        = 'N13.PowerShellProfile'
        version     = $version
        installedAt = (Get-Date).ToString('o')
        destination = $Destination
        files       = $manifestFiles
    }
    if ($SourceCommit) { $manifest['sourceCommit'] = $SourceCommit }
    if (-not $sameRoot) {
        $manifest | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $manifestPath -Encoding UTF8 -ErrorAction Stop
    }

    # Verify the installed profile can be loaded in a fresh PowerShell 7 process (when pwsh is available).
    $pwsh = $null
    $pwshCmd = Get-Command pwsh.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($pwshCmd) { $pwsh = $pwshCmd.Source }
    elseif ($PSVersionTable.PSEdition -eq 'Core') {
        $candidate = Join-Path $PSHOME 'pwsh.exe'
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { $pwsh = $candidate }
    }
    if ($pwsh -and -not $sameRoot) {
        $destEsc = $Destination.Replace("'", "''")
        $cmd = "`$env:PSModulePath = '$destEsc\Modules' + [IO.Path]::PathSeparator + `$env:PSModulePath; . '$destEsc\Microsoft.PowerShell_profile.ps1' *> `$null; `$Error.Clear(); `$names = @('Clear-CDriveSpace','apps','run-timer','get-largest','netreset','qa') | Where-Object { -not (Get-Command `$_ -ErrorAction SilentlyContinue) }; if (`$Error.Count -gt 0 -or `$names.Count -gt 0) { throw 'profile load verification failed' }; 'N13_PROFILE_LOAD_OK'"
        $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
        $out = & $pwsh -NoLogo -NoProfile -NonInteractive -EncodedCommand $enc 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0 -or $out -notmatch 'N13_PROFILE_LOAD_OK') {
            throw ("Installed profile failed load verification: {0}" -f $out.Trim())
        }
    }
}
catch {
    $failureMessage = $_.Exception.Message
    # Transactional rollback: restore backed-up files, remove files/directories created by this run.
    foreach ($item in $backedUpFiles) {
        try {
            $dst = Join-Path $Destination $item.Rel
            $dstDir = Split-Path -Parent $dst
            if (-not (Test-Path -LiteralPath $dstDir)) { $null = New-Item -ItemType Directory -Path $dstDir -Force -ErrorAction SilentlyContinue }
            Copy-Item -LiteralPath $item.Backup -Destination $dst -Force -ErrorAction SilentlyContinue
            if ((Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash -ne $item.Hash) { throw 'restore verification failed' }
        }
        catch { }
    }
    foreach ($f in $createdFiles) { if (Test-Path -LiteralPath $f -PathType Leaf) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue } }
    foreach ($dir in @($createdDirs | Sort-Object { $_.Length } -Descending)) {
        if (Test-Path -LiteralPath $dir -PathType Container) { Remove-Item -LiteralPath $dir -Force -ErrorAction SilentlyContinue }
    }
    if ($manifestExisted) {
        if ($null -ne $oldManifestBytes) {
            try { [System.IO.File]::WriteAllBytes($manifestPath, $oldManifestBytes) } catch { }
        }
    }
    elseif (Test-Path -LiteralPath $manifestPath) { Remove-Item -LiteralPath $manifestPath -Force -ErrorAction SilentlyContinue }
    throw ("Installation failed and was rolled back: {0}" -f $failureMessage)
}

[pscustomobject]@{
    Destination  = $Destination
    Version      = $version
    TotalFiles   = $files.Count
    Updated      = $updated
    Unchanged    = $unchanged
    BackedUp     = $backedUp
    BackupRoot   = $(if ($backedUp -gt 0) { $backupDir } else { $null })
    Manifest     = $(if (-not $sameRoot) { $manifestPath } else { $null })
    SourceCommit = $SourceCommit
    Verified     = $true
}
