#Requires -Version 5.1
<#
.SYNOPSIS
    One-command uninstaller for the N13 PowerShell Profile.
.DESCRIPTION
    Public uninstall command:
        irm https://raw.githubusercontent.com/SOHAYB-N13/PowerShell/main/uninstall.ps1 | iex

    Moves only files recorded in the N13 installation manifest to a backup
    under %LOCALAPPDATA%\N13\PowerShellPrivate\Backups\Install, restores previous
    files from the latest pre-install backup, and preserves unrelated profile
    files, PowerShell 7 and all private data. The user must confirm interactively
    (type UNINSTALL); automation can use -Force with -File.
.EXAMPLE
    irm https://raw.githubusercontent.com/SOHAYB-N13/PowerShell/main/uninstall.ps1 | iex
#>
param(
    [string]$Destination = '',
    [string]$BackupRoot = '',
    [string]$LogRoot = '',
    [string]$LocalArchive = '',
    [string]$Ref = '',
    [switch]$Force,
    [switch]$WhatIf
)

$script:N13UninstallLogFile = $null
$script:N13UninstallExitCode = 0
$script:N13UninstallIsFileScript = -not [string]::IsNullOrWhiteSpace($PSCommandPath)

function Protect-N13UninstallLogText {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $value = $Text
    foreach ($pair in @(
            @($env:LOCALAPPDATA, '%LOCALAPPDATA%'),
            @($env:TEMP, '%TEMP%'),
            @($env:USERPROFILE, '%USERPROFILE%')
        )) {
        if ($pair[0]) { $value = $value.Replace([string]$pair[0], [string]$pair[1]) }
    }
    return $value
}

function Write-N13UninstallLog {
    param([string]$Message)
    if (-not $script:N13UninstallLogFile) { return }
    $line = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ') + ' ' + (Protect-N13UninstallLogText -Text $Message)
    try { Add-Content -LiteralPath $script:N13UninstallLogFile -Value $line -Encoding UTF8 -ErrorAction Stop } catch { }
}

function Initialize-N13UninstallLog {
    param([string]$LogDirectory)
    if (-not $LogDirectory) { $LogDirectory = Join-Path $env:LOCALAPPDATA 'N13\PowerShellPrivate\Logs\Install' }
    try {
        if (-not (Test-Path -LiteralPath $LogDirectory -PathType Container)) {
            $null = New-Item -ItemType Directory -Path $LogDirectory -Force -ErrorAction Stop
        }
        $name = 'uninstall-{0}-{1}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), ([guid]::NewGuid().ToString('N').Substring(0, 6))
        $script:N13UninstallLogFile = Join-Path $LogDirectory $name
        Write-N13UninstallLog 'N13 PowerShell Profile uninstaller started'
        return $script:N13UninstallLogFile
    }
    catch {
        $script:N13UninstallLogFile = $null
        return $null
    }
}

function Initialize-N13UninstallTls {
    try {
        if ($PSVersionTable.PSEdition -eq 'Desktop') {
            $current = [Net.ServicePointManager]::SecurityProtocol
            $tls12 = [Net.SecurityProtocolType]::Tls12
            if (($current -band $tls12) -ne $tls12) {
                [Net.ServicePointManager]::SecurityProtocol = $current -bor $tls12
            }
        }
    }
    catch { Write-N13UninstallLog ('Could not adjust TLS settings: ' + $_.Exception.Message) }
}

function Get-N13UninstallHttpStatusCode {
    param($ErrorRecord)
    try {
        if ($ErrorRecord.Exception.Response) {
            $code = $ErrorRecord.Exception.Response.StatusCode
            if ($null -ne $code) { return [int]$code }
        }
        if ($ErrorRecord.Exception.PSObject.Properties['StatusCode']) {
            return [int]$ErrorRecord.Exception.StatusCode
        }
    }
    catch { }
    return 0
}

function Invoke-N13UninstallGitHubApi {
    param([Parameter(Mandatory)][string]$Path, [int]$MaxAttempts = 2)
    Initialize-N13UninstallTls
    $uri = 'https://api.github.com' + $Path
    $headers = @{ 'User-Agent' = 'N13-PowerShell-Installer'; 'Accept' = 'application/vnd.github+json' }
    $lastMessage = ''
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        try {
            return Invoke-RestMethod -Uri $uri -Headers $headers -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop
        }
        catch {
            $status = Get-N13UninstallHttpStatusCode -ErrorRecord $_
            $lastMessage = $_.Exception.Message
            Write-N13UninstallLog ("GitHub API request failed ({0}): HTTP {1}: {2}" -f $Path, $status, $lastMessage)
            if ($status -eq 404) { return $null }
            if ($status -eq 403 -or $status -eq 429) {
                throw ("GitHub API refused the request (HTTP {0}). Wait a few minutes and run the uninstall command again." -f $status)
            }
            if ($status -eq 0 -or $status -ge 500) {
                if ($attempt -lt $MaxAttempts) { Start-Sleep -Seconds 2; continue }
                throw ("Could not reach GitHub over HTTPS ({0}). Check your internet connection and run the uninstall command again, or run tools\Uninstall-Profile.ps1 from a local copy of the repository." -f $lastMessage)
            }
            throw ("GitHub API request failed (HTTP {0}) while contacting GitHub. Wait a moment and run the uninstall command again." -f $status)
        }
    }
    throw ("GitHub request failed: {0}. Check your internet connection and run the uninstall command again." -f $lastMessage)
}

function Invoke-N13UninstallDownload {
    param(
        [Parameter(Mandatory)][string]$Uri,
        [Parameter(Mandatory)][string]$OutFile,
        [int]$MaxAttempts = 3,
        [int]$TimeoutSec = 120,
        [string]$DisplayName = 'file'
    )
    Initialize-N13UninstallTls
    $part = $OutFile + '.part'
    $lastReason = ''
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        try {
            if (Test-Path -LiteralPath $part) { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue }
            if (Test-Path -LiteralPath $OutFile) { Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue }
            $oldProgress = $ProgressPreference
            $ProgressPreference = 'SilentlyContinue'
            try {
                Invoke-WebRequest -Uri $Uri -OutFile $part -UseBasicParsing -TimeoutSec $TimeoutSec -Headers @{ 'User-Agent' = 'N13-PowerShell-Installer' } -ErrorAction Stop
            }
            finally { $ProgressPreference = $oldProgress }
            if (-not (Test-Path -LiteralPath $part -PathType Leaf)) { throw 'The download produced no file.' }
            if ((Get-Item -LiteralPath $part).Length -lt 1) { throw 'The downloaded file is empty.' }
            Move-Item -LiteralPath $part -Destination $OutFile -Force -ErrorAction Stop
            Write-N13UninstallLog ("Downloaded {0} from {1}" -f $DisplayName, $Uri)
            return (Get-Item -LiteralPath $OutFile)
        }
        catch {
            $status = Get-N13UninstallHttpStatusCode -ErrorRecord $_
            if ($status -eq 404) { $lastReason = 'the file was not found (HTTP 404)' }
            elseif ($status -eq 403 -or $status -eq 429) { $lastReason = "GitHub refused the download (HTTP $status)" }
            else { $lastReason = $_.Exception.Message }
            Write-N13UninstallLog ("Download attempt {0}/{1} failed for {2}: {3}" -f $attempt, $MaxAttempts, $DisplayName, $lastReason)
            if (Test-Path -LiteralPath $part) { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue }
            if (Test-Path -LiteralPath $OutFile) { Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue }
            if ($status -eq 404 -or $status -eq 403 -or $status -eq 429) { break }
            if ($attempt -lt $MaxAttempts) { Start-Sleep -Seconds 2 }
        }
    }
    throw ("Download failed for {0}: {1}. Check your internet connection and run the uninstall command again." -f $DisplayName, $lastReason)
}

function Test-N13UninstallSafeRelativePath {
    param([string]$RelativePath)
    if ([string]::IsNullOrWhiteSpace($RelativePath)) { return $false }
    if ([System.IO.Path]::IsPathRooted($RelativePath)) { return $false }
    if ($RelativePath -match '^[\\/]' -or $RelativePath -match ':') { return $false }
    if ($RelativePath -match '(^|[\\/])\.\.([\\/]|$)') { return $false }
    return $true
}

function Test-N13UninstallArchivePathSafe {
    param([string]$EntryName)
    if ([string]::IsNullOrWhiteSpace($EntryName)) { return $false }
    if ($EntryName.IndexOf([char]0) -ge 0) { return $false }
    $name = $EntryName.Replace('\', '/')
    if ($name.StartsWith('/')) { return $false }
    if ($name -match '^[A-Za-z]:') { return $false }
    if ($name.Contains(':')) { return $false }
    foreach ($segment in $name.Split('/')) { if ($segment -eq '..') { return $false } }
    return $true
}

function Expand-N13UninstallZipArchive {
    param([Parameter(Mandatory)][string]$ArchivePath, [Parameter(Mandatory)][string]$Destination)
    if (-not (Test-Path -LiteralPath $Destination)) { $null = New-Item -ItemType Directory -Path $Destination -Force -ErrorAction Stop }
    $zip = [System.IO.Compression.ZipFile]::OpenRead($ArchivePath)
    try {
        foreach ($entry in $zip.Entries) {
            $name = $entry.FullName.Replace('\', '/')
            if ($name.EndsWith('/')) { continue }
            if (-not (Test-N13UninstallArchivePathSafe -EntryName $name)) { throw 'Project archive contains an unsafe path.' }
            $segments = @($name.Split('/') | Where-Object { $_ -ne '' })
            if ($segments.Count -eq 0) { continue }
            $targetDir = $Destination
            for ($i = 0; $i -lt ($segments.Count - 1); $i++) { $targetDir = Join-Path $targetDir $segments[$i] }
            if (-not (Test-Path -LiteralPath $targetDir)) { $null = New-Item -ItemType Directory -Path $targetDir -Force -ErrorAction Stop }
            $targetFile = Join-Path $targetDir $segments[$segments.Count - 1]
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $targetFile, $true)
        }
    }
    finally { $zip.Dispose() }
}

function Expand-N13UninstallProjectArchive {
    param(
        [Parameter(Mandatory)][string]$ArchivePath,
        [Parameter(Mandatory)][string]$ExtractTo,
        [string]$ExpectedSha = ''
    )
    if (-not (Test-Path -LiteralPath $ArchivePath -PathType Leaf)) { throw ("Project archive not found: {0}" -f $ArchivePath) }
    if ($ExpectedSha -and $ExpectedSha -notmatch '^[0-9a-f]{40}$') { throw 'Expected commit SHA is invalid.' }
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
    $rootName = $null
    $entryCount = 0
    [long]$totalBytes = 0
    try {
        $zip = [System.IO.Compression.ZipFile]::OpenRead($ArchivePath)
        try {
            foreach ($entry in $zip.Entries) {
                $name = $entry.FullName
                if (-not (Test-N13UninstallArchivePathSafe -EntryName $name)) { throw 'Project archive contains an unsafe path.' }
                $name = $name.Replace('\', '/')
                if ($name.EndsWith('/')) { continue }
                $segments = $name.Split('/')
                if ($segments.Count -lt 2) { throw 'Project archive has an unexpected structure.' }
                if ($null -eq $rootName) {
                    $rootName = $segments[0]
                    if ($ExpectedSha) {
                        if ($rootName -ne ("PowerShell-" + $ExpectedSha)) { throw ("Project archive folder does not match the resolved commit: {0}" -f $rootName) }
                    }
                    elseif ($rootName -notmatch '^PowerShell-[0-9a-f]{40}$') { throw ("Project archive folder name is invalid: {0}" -f $rootName) }
                }
                elseif ($segments[0] -ne $rootName) { throw 'Project archive contains files outside its root folder.' }
                $entryCount++
                $totalBytes += [long]$entry.Length
                if ($entryCount -gt 10000 -or $totalBytes -gt 200000000) { throw 'Project archive has an unexpected size.' }
            }
        }
        finally { $zip.Dispose() }
    }
    catch { throw ("Project archive is corrupt or malformed: {0}" -f $_.Exception.Message) }
    if ($entryCount -eq 0 -or -not $rootName) { throw 'Project archive is empty.' }
    $sha = $rootName.Substring('PowerShell-'.Length)
    try { Expand-N13UninstallZipArchive -ArchivePath $ArchivePath -Destination $ExtractTo }
    catch { throw ("Project archive could not be extracted: {0}" -f $_.Exception.Message) }
    $root = Join-Path $ExtractTo $rootName
    foreach ($req in @('VERSION', 'Microsoft.PowerShell_profile.ps1', 'tools\Uninstall-Profile.ps1')) {
        if (-not (Test-Path -LiteralPath (Join-Path $root $req) -PathType Leaf)) {
            throw ("Project archive is incomplete or malformed; missing: {0}" -f $req)
        }
    }
    $version = (Get-Content -LiteralPath (Join-Path $root 'VERSION') -Raw -ErrorAction Stop).Trim()
    if ($version -notmatch '^\d+\.\d+\.\d+$') { throw 'Project archive has an invalid VERSION file.' }
    return [pscustomobject]@{ Root = $root; Sha = $sha; Version = $version }
}

function Resolve-N13UninstallProjectCommit {
    param([string]$Ref = '')
    $project = 'SOHAYB-N13/PowerShell'
    $tagName = ''
    if ($Ref) {
        $refName = $Ref.Trim()
        if ([string]::IsNullOrWhiteSpace($refName)) { throw 'The requested revision is empty.' }
    }
    else {
        Write-N13UninstallLog 'Resolving latest stable GitHub release'
        $release = Invoke-N13UninstallGitHubApi -Path ("/repos/{0}/releases/latest" -f $project)
        if ($release) {
            if ([string]$release.url -notmatch ('^https://api\.github\.com/repos/' + [regex]::Escape($project) + '/releases/\d+$')) {
                throw 'Unexpected release metadata source.'
            }
            if ($release.draft -or $release.prerelease) { throw 'The latest project release is not stable.' }
            $tagName = [string]$release.tag_name
            if ($tagName -notmatch '^v?\d+\.\d+\.\d+$') { throw ("Unexpected release tag: {0}" -f $tagName) }
            $refName = $tagName
        }
        else { $refName = 'main' }
    }
    $commit = Invoke-N13UninstallGitHubApi -Path ("/repos/{0}/commits/{1}" -f $project, [uri]::EscapeDataString($refName))
    if (-not $commit) { throw ("Could not find revision '{0}' in {1}. Run the uninstall command again or use tools\Uninstall-Profile.ps1 from a local copy." -f $refName, $project) }
    $sha = [string]$commit.sha
    if ($sha -notmatch '^[0-9a-f]{40}$') { throw 'GitHub returned an invalid commit SHA.' }
    if ([string]$commit.html_url -notmatch ('^https://github\.com/' + [regex]::Escape($project) + '/commit/[0-9a-f]{40}$')) {
        throw 'Unexpected project repository identity in GitHub response.'
    }
    return [pscustomobject]@{ Sha = $sha; Reference = $refName; Tag = $tagName }
}

function Get-N13UninstallProfileDirectory {
    param([string]$DocumentsPath = '')
    if ([string]::IsNullOrWhiteSpace($DocumentsPath)) {
        $DocumentsPath = [Environment]::GetFolderPath('MyDocuments')
        if ([string]::IsNullOrWhiteSpace($DocumentsPath)) { $DocumentsPath = Join-Path $HOME 'Documents' }
    }
    return (Join-Path $DocumentsPath 'PowerShell')
}

function Invoke-N13UninstallMain {
    param(
        [string]$Destination,
        [string]$BackupRoot,
        [string]$LogRoot,
        [string]$LocalArchive,
        [string]$Ref,
        [bool]$Force,
        [bool]$PreviewOnly
    )
    $ErrorActionPreference = 'Stop'
    if (-not $Destination) { $Destination = $env:N13_UNINSTALL_DESTINATION }
    if (-not $BackupRoot) { $BackupRoot = $env:N13_UNINSTALL_BACKUP_ROOT }
    if (-not $LogRoot) { $LogRoot = $env:N13_UNINSTALL_LOG_ROOT }
    if (-not $LocalArchive) { $LocalArchive = $env:N13_UNINSTALL_LOCAL_ARCHIVE }
    if (-not $Ref) { $Ref = $env:N13_UNINSTALL_REF }

    $null = Initialize-N13UninstallLog -LogDirectory $LogRoot
    Write-Host ''
    Write-Host 'N13 PowerShell Profile Uninstaller' -ForegroundColor Cyan
    Write-Host '----------------------------------' -ForegroundColor Cyan
    Write-N13UninstallLog ("Starting uninstall. LocalArchive='{0}'" -f $LocalArchive)

    $destination = $Destination
    if (-not $destination) { $destination = Get-N13UninstallProfileDirectory }
    $destination = [System.IO.Path]::GetFullPath($destination)
    $manifestPath = Join-Path $destination '.n13-profile-manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        Write-Host ("N13 PowerShell Profile is not installed for this user (no manifest in {0})." -f $destination) -ForegroundColor Yellow
        Write-Host 'Nothing to do.'
        Write-N13UninstallLog 'No manifest found; nothing to do'
        return
    }
    $manifest = $null
    try { $manifest = Get-Content -LiteralPath $manifestPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop }
    catch { throw ("Installation manifest is invalid: {0}. Nothing was changed." -f $manifestPath) }
    if ($manifest.name -and [string]$manifest.name -ne 'N13.PowerShellProfile') {
        throw ("Installation manifest does not belong to N13 PowerShell Profile: {0}" -f $manifestPath)
    }
    if (-not $manifest.files) { throw ("Installation manifest is empty or invalid: {0}" -f $manifestPath) }
    $entries = @($manifest.files.PSObject.Properties)
    foreach ($prop in $entries) {
        if (-not (Test-N13UninstallSafeRelativePath -RelativePath ([string]$prop.Name))) {
            throw ("Refusing unsafe path in installation manifest: {0}" -f $prop.Name)
        }
    }
    $version = [string]$manifest.version
    $backupDisplay = $BackupRoot
    if (-not $backupDisplay) { $backupDisplay = Join-Path $env:LOCALAPPDATA 'N13\PowerShellPrivate\Backups\Install' }

    if ($PreviewOnly) {
        Write-Host ("WhatIf: would uninstall N13 PowerShell Profile v{0} ({1} managed files) from {2}" -f $version, $entries.Count, $destination)
        Write-Host ("Managed files would be moved to a backup under {0}; previous files would be restored." -f $backupDisplay)
        Write-Host 'Unrelated files, PowerShell 7 and private data would be preserved.'
        Write-N13UninstallLog 'WhatIf preview shown; nothing changed'
        return
    }

    $effectivePolicy = [string](Get-ExecutionPolicy)
    if ($effectivePolicy -in @('Restricted', 'AllSigned')) {
        throw ("PowerShell execution policy '{0}' prevents the uninstaller script from running. Allow local scripts for your user (for example: Set-ExecutionPolicy -Scope CurrentUser RemoteSigned), then run the uninstall command again. No changes were made." -f $effectivePolicy)
    }

    if (-not $Force) {
        Write-Host ''
        Write-Host ("N13 PowerShell Profile v{0} is installed in:" -f $version)
        Write-Host ("  {0}" -f $destination)
        Write-Host 'Only N13-managed files are moved to a backup; previous files are restored.'
        Write-Host 'Unrelated files, PowerShell 7 and private data are preserved.'
        $answer = ''
        try { $answer = Read-Host 'Type UNINSTALL to continue (anything else cancels)' } catch { $answer = '' }
        if ([string]::IsNullOrWhiteSpace($answer) -or $answer.Trim() -ine 'UNINSTALL') {
            Write-Host 'Uninstall cancelled. Nothing was changed.' -ForegroundColor Yellow
            Write-N13UninstallLog 'User cancelled uninstall'
            return
        }
    }

    $tempRoot = $null
    try {
        $uninstallScript = $null
        if ($LocalArchive) {
            if (-not (Test-Path -LiteralPath $LocalArchive -PathType Leaf)) { throw ("Local project archive not found: {0}" -f $LocalArchive) }
            $tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("N13ProfileUninstall-" + [guid]::NewGuid().ToString('N'))
            $null = New-Item -ItemType Directory -Path $tempRoot -Force -ErrorAction Stop
            $archiveCopy = Join-Path $tempRoot 'project.zip'
            Copy-Item -LiteralPath $LocalArchive -Destination $archiveCopy -Force -ErrorAction Stop
            $archiveInfo = Expand-N13UninstallProjectArchive -ArchivePath $archiveCopy -ExtractTo (Join-Path $tempRoot 'extract') -ExpectedSha ''
            $uninstallScript = Join-Path $archiveInfo.Root 'tools\Uninstall-Profile.ps1'
            Write-N13UninstallLog ("Using uninstaller from local archive commit {0}" -f $archiveInfo.Sha)
        }
        elseif ($PSScriptRoot -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'tools\Uninstall-Profile.ps1') -PathType Leaf)) {
            $uninstallScript = Join-Path $PSScriptRoot 'tools\Uninstall-Profile.ps1'
            Write-N13UninstallLog 'Using local repository uninstaller'
        }
        else {
            $commitInfo = Resolve-N13UninstallProjectCommit -Ref $Ref
            Write-Host ("Downloading verified uninstaller (commit {0})..." -f $commitInfo.Sha.Substring(0, 7))
            $tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("N13ProfileUninstall-" + [guid]::NewGuid().ToString('N'))
            $null = New-Item -ItemType Directory -Path $tempRoot -Force -ErrorAction Stop
            $archivePath = Join-Path $tempRoot 'project.zip'
            $null = Invoke-N13UninstallDownload -Uri ("https://github.com/SOHAYB-N13/PowerShell/archive/{0}.zip" -f $commitInfo.Sha) -OutFile $archivePath -MaxAttempts 3 -TimeoutSec 120 -DisplayName 'N13 uninstaller archive'
            $archiveInfo = Expand-N13UninstallProjectArchive -ArchivePath $archivePath -ExtractTo (Join-Path $tempRoot 'extract') -ExpectedSha $commitInfo.Sha
            if ($commitInfo.Tag) {
                $tagVersion = $commitInfo.Tag.TrimStart('v')
                if ($tagVersion -match '^\d+\.\d+\.\d+$' -and $archiveInfo.Version -ne $tagVersion) {
                    throw ("Project archive version mismatch: release {0} contains VERSION {1}. Uninstall stopped safely." -f $commitInfo.Tag, $archiveInfo.Version)
                }
            }
            $uninstallScript = Join-Path $archiveInfo.Root 'tools\Uninstall-Profile.ps1'
            Write-N13UninstallLog ("Using uninstaller from commit {0}" -f $commitInfo.Sha)
        }
        if (-not $uninstallScript -or -not (Test-Path -LiteralPath $uninstallScript -PathType Leaf)) { throw 'The safe uninstaller script could not be located.' }

        $uninstallParams = @{ Destination = $destination; Confirm = $false }
        if ($BackupRoot) { $uninstallParams['BackupRoot'] = $BackupRoot }
        $result = & $uninstallScript @uninstallParams
        if (-not $result -or -not $result.Verified) { throw 'The uninstaller did not report a verified result.' }
        if (Test-Path -LiteralPath $manifestPath) { throw 'Uninstall verification failed: the installation manifest is still present.' }
        Write-N13UninstallLog ("Uninstall completed: version {0}, moved {1}, restored {2}" -f $version, $result.MovedToBackup, $result.RestoredFromPre)

        Write-Host ''
        Write-Host 'N13 PowerShell Profile uninstalled.' -ForegroundColor Green
        Write-Host ''
        Write-Host ("  Version removed : {0}" -f $version)
        Write-Host ("  Profile folder  : {0}" -f $destination)
        Write-Host ("  Files backed up : {0} (moved to {1})" -f $result.MovedToBackup, $result.BackupRoot)
        if ($result.RestoredFromPre -gt 0) { Write-Host ("  Previous files restored: {0}" -f $result.RestoredFromPre) }
        Write-Host '  Unrelated files and private data were kept.'
        Write-Host ''
        Write-Host 'PowerShell 7 and %LOCALAPPDATA%\N13\PowerShellPrivate were not removed.'
        $portableRoot = Join-Path $env:LOCALAPPDATA 'Programs\N13\PowerShell'
        if (Test-Path -LiteralPath $portableRoot -PathType Container) {
            Write-Host ("Portable PowerShell 7 installed by N13 remains at: {0}" -f $portableRoot)
            Write-Host 'Remove that folder manually only if you no longer need PowerShell 7.'
        }
        Write-Host 'Reinstall with:'
        Write-Host '  irm https://raw.githubusercontent.com/SOHAYB-N13/PowerShell/main/install.ps1 | iex'
        if ($script:N13UninstallLogFile) {
            Write-Host ''
            Write-Host ("Details log: {0}" -f $script:N13UninstallLogFile) -ForegroundColor DarkGray
        }
        $script:N13UninstallExitCode = 0
    }
    finally {
        if ($tempRoot -and (Test-Path -LiteralPath $tempRoot)) {
            Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

if ($env:N13_INSTALLER_LIB_ONLY -eq '1') { return }

try {
    Invoke-N13UninstallMain -Destination $Destination -BackupRoot $BackupRoot -LogRoot $LogRoot -LocalArchive $LocalArchive -Ref $Ref -Force ([bool]$Force) -PreviewOnly ([bool]$WhatIf)
}
catch {
    $failure = $_.Exception.Message
    Write-N13UninstallLog ("FAILED: {0}" -f $failure)
    if ($_.ScriptStackTrace) { Write-N13UninstallLog ("Stack: {0}" -f ($_.ScriptStackTrace -replace "`r?`n", ' | ')) }
    Write-Host ''
    Write-Host ("Uninstall failed: {0}" -f $failure) -ForegroundColor Red
    if ($script:N13UninstallLogFile) { Write-Host ("Details: {0}" -f $script:N13UninstallLogFile) -ForegroundColor DarkGray }
    $script:N13UninstallExitCode = 1
}
if ($script:N13UninstallIsFileScript) { exit $script:N13UninstallExitCode }
