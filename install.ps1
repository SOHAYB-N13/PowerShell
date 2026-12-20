#Requires -Version 5.1
<#
.SYNOPSIS
    One-command installer for the N13 PowerShell Profile.
.DESCRIPTION
    Public installation command:
        irm https://raw.githubusercontent.com/SOHAYB-N13/PowerShell/main/install.ps1 | iex

    The installer checks Windows 10 22H2 / Windows 11 and the current PowerShell
    edition, installs official portable PowerShell 7 for the current user when
    missing, downloads the project revision resolved to a specific commit SHA,
    validates the archive, and installs/updates the profile with backup, hash
    verification, load verification and rollback. No Git or administrator rights
    are required. Detailed logs are written under
    %LOCALAPPDATA%\N13\PowerShellPrivate\Logs\Install.
.EXAMPLE
    irm https://raw.githubusercontent.com/SOHAYB-N13/PowerShell/main/install.ps1 | iex
#>
param(
    [string]$Ref = '',
    [string]$Destination = '',
    [string]$BackupRoot = '',
    [string]$LogRoot = '',
    [string]$LocalArchive = '',
    [switch]$AllowUnsupportedOS,
    [string]$FromExtracted = '',
    [string]$ExpectedSha = '',
    [string]$OriginalEdition = '',
    [switch]$Relaunched
)

$script:N13InstallLogFile = $null
$script:N13InstallExitCode = 0
$script:N13InstallIsFileScript = -not [string]::IsNullOrWhiteSpace($PSCommandPath)

function Protect-N13LogText {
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

function Write-N13InstallLog {
    param([string]$Message)
    if (-not $script:N13InstallLogFile) { return }
    $line = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ') + ' ' + (Protect-N13LogText -Text $Message)
    try { Add-Content -LiteralPath $script:N13InstallLogFile -Value $line -Encoding UTF8 -ErrorAction Stop } catch { }
}

function Initialize-N13InstallLog {
    param([string]$LogRoot)
    if (-not $LogRoot) { $LogRoot = Join-Path $env:LOCALAPPDATA 'N13\PowerShellPrivate\Logs\Install' }
    try {
        if (-not (Test-Path -LiteralPath $LogRoot -PathType Container)) {
            $null = New-Item -ItemType Directory -Path $LogRoot -Force -ErrorAction Stop
        }
        $name = 'install-{0}-{1}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), ([guid]::NewGuid().ToString('N').Substring(0, 6))
        $script:N13InstallLogFile = Join-Path $LogRoot $name
        Write-N13InstallLog 'N13 PowerShell Profile installer started'
        return $script:N13InstallLogFile
    }
    catch {
        $script:N13InstallLogFile = $null
        return $null
    }
}

function Initialize-N13Tls {
    try {
        if ($PSVersionTable.PSEdition -eq 'Desktop') {
            $current = [Net.ServicePointManager]::SecurityProtocol
            $tls12 = [Net.SecurityProtocolType]::Tls12
            if (($current -band $tls12) -ne $tls12) {
                [Net.ServicePointManager]::SecurityProtocol = $current -bor $tls12
            }
        }
    }
    catch { Write-N13InstallLog ('Could not adjust TLS settings: ' + $_.Exception.Message) }
}

function Get-N13HttpStatusCode {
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

function Invoke-N13GitHubApi {
    param([Parameter(Mandatory)][string]$Path, [int]$MaxAttempts = 2)
    Initialize-N13Tls
    $uri = 'https://api.github.com' + $Path
    $headers = @{ 'User-Agent' = 'N13-PowerShell-Installer'; 'Accept' = 'application/vnd.github+json' }
    $lastMessage = ''
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        try {
            return Invoke-RestMethod -Uri $uri -Headers $headers -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop
        }
        catch {
            $status = Get-N13HttpStatusCode -ErrorRecord $_
            $lastMessage = $_.Exception.Message
            Write-N13InstallLog ("GitHub API request failed ({0}): HTTP {1}: {2}" -f $Path, $status, $lastMessage)
            if ($status -eq 404) { return $null }
            if ($status -eq 403 -or $status -eq 429) {
                throw ("GitHub API refused the request (HTTP {0}). This is usually a temporary rate limit. Wait a few minutes and run the command again." -f $status)
            }
            if ($status -eq 0 -or $status -ge 500) {
                if ($attempt -lt $MaxAttempts) { Start-Sleep -Seconds 2; continue }
                throw ("Could not reach GitHub over HTTPS ({0}). Check your internet connection and run the command again." -f $lastMessage)
            }
            throw ("GitHub API request failed (HTTP {0}) while contacting GitHub. Wait a moment and run the command again." -f $status)
        }
    }
    throw ("GitHub request failed: {0}. Check your internet connection and run the command again." -f $lastMessage)
}

function Test-N13Network {
    Initialize-N13Tls
    try {
        $response = Invoke-WebRequest -Uri 'https://api.github.com/rate_limit' -Headers @{ 'User-Agent' = 'N13-PowerShell-Installer' } -UseBasicParsing -TimeoutSec 20 -ErrorAction Stop
        return ([int]$response.StatusCode -ge 200 -and [int]$response.StatusCode -lt 400)
    }
    catch {
        Write-N13InstallLog ('Network check failed: ' + $_.Exception.Message)
        return $false
    }
}

function Invoke-N13Download {
    param(
        [Parameter(Mandatory)][string]$Uri,
        [Parameter(Mandatory)][string]$OutFile,
        [int]$MaxAttempts = 3,
        [int]$TimeoutSec = 300,
        [string]$DisplayName = 'file'
    )
    Initialize-N13Tls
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
            finally {
                $ProgressPreference = $oldProgress
            }
            if (-not (Test-Path -LiteralPath $part -PathType Leaf)) { throw 'The download produced no file.' }
            $length = (Get-Item -LiteralPath $part).Length
            if ($length -lt 1) { throw 'The downloaded file is empty.' }
            Move-Item -LiteralPath $part -Destination $OutFile -Force -ErrorAction Stop
            Write-N13InstallLog ("Downloaded {0} ({1} bytes) from {2}" -f $DisplayName, $length, $Uri)
            return (Get-Item -LiteralPath $OutFile)
        }
        catch {
            $status = Get-N13HttpStatusCode -ErrorRecord $_
            if ($status -eq 404) { $lastReason = 'the file was not found (HTTP 404)' }
            elseif ($status -eq 403 -or $status -eq 429) { $lastReason = "GitHub refused the download (HTTP $status)" }
            else { $lastReason = $_.Exception.Message }
            Write-N13InstallLog ("Download attempt {0}/{1} failed for {2}: {3}" -f $attempt, $MaxAttempts, $DisplayName, $lastReason)
            if (Test-Path -LiteralPath $part) { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue }
            if (Test-Path -LiteralPath $OutFile) { Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue }
            if ($status -eq 404 -or $status -eq 403 -or $status -eq 429) { break }
            if ($attempt -lt $MaxAttempts) {
                Write-Host ("Download interrupted; retrying ({0} of {1})..." -f ($attempt + 1), $MaxAttempts) -ForegroundColor Yellow
                Start-Sleep -Seconds 2
            }
        }
    }
    throw ("Download failed for {0}: {1}. Check your internet connection and run the command again." -f $DisplayName, $lastReason)
}

function ConvertFrom-N13ProcessorArchitecture {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return '' }
    switch ($Value.Trim().ToUpperInvariant()) {
        'AMD64' { return 'x64' }
        'ARM64' { return 'arm64' }
        default { return '' }
    }
}

function Get-N13Architecture {
    $raw = $env:PROCESSOR_ARCHITEW6432
    if ([string]::IsNullOrWhiteSpace($raw)) { $raw = $env:PROCESSOR_ARCHITECTURE }
    return (ConvertFrom-N13ProcessorArchitecture -Value $raw)
}

function Get-N13OsInfo {
    $onWindows = ($env:OS -eq 'Windows_NT')
    $caption = ''
    $version = ''
    $build = 0
    $productType = 0
    if ($onWindows) {
        try {
            $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
            $caption = [string]$os.Caption
            $version = [string]$os.Version
            $build = [int]$os.BuildNumber
            $productType = [int]$os.ProductType
        }
        catch {
            try {
                $cv = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
                $caption = [string]$cv.ProductName
                $build = [int]$cv.CurrentBuildNumber
                $major = 10
                $minor = 0
                if ($cv.PSObject.Properties['CurrentMajorVersionNumber'] -and $cv.CurrentMajorVersionNumber) { $major = [int]$cv.CurrentMajorVersionNumber }
                if ($cv.PSObject.Properties['CurrentMinorVersionNumber'] -and $cv.CurrentMinorVersionNumber) { $minor = [int]$cv.CurrentMinorVersionNumber }
                $version = '{0}.{1}.{2}' -f $major, $minor, $build
                if ($caption -match 'Server') { $productType = 3 } else { $productType = 1 }
            }
            catch { }
        }
    }
    return [pscustomobject]@{
        IsWindows   = $onWindows
        Caption     = $caption
        Version     = $version
        Build       = $build
        ProductType = $productType
    }
}

function Test-N13SupportedOs {
    param($OsInfo)
    if (-not $OsInfo -or -not $OsInfo.IsWindows) {
        return [pscustomobject]@{ Supported = $false; Name = 'Non-Windows or unknown OS'; Reason = 'N13 PowerShell Profile supports Windows 10 22H2 and Windows 11 only.' }
    }
    $build = [int]$OsInfo.Build
    if ([int]$OsInfo.ProductType -ne 1) {
        return [pscustomobject]@{ Supported = $false; Name = ("Windows Server / non-client (build {0})" -f $build); Reason = 'N13 PowerShell Profile requires Windows 10 22H2 or Windows 11 (Windows Server is not supported).' }
    }
    if ($build -ge 22000) {
        return [pscustomobject]@{ Supported = $true; Name = ("Windows 11 (build {0})" -f $build); Reason = '' }
    }
    if ($build -ge 19045) {
        return [pscustomobject]@{ Supported = $true; Name = ("Windows 10 22H2 (build {0})" -f $build); Reason = '' }
    }
    return [pscustomobject]@{ Supported = $false; Name = ("Windows 10 (build {0})" -f $build); Reason = ("Windows 10 22H2 (build 19045) or Windows 11 is required (detected build {0})." -f $build) }
}

function Test-N13PowerShellSuitable {
    param([string]$Version, [string]$Edition)
    if ($Edition -ne 'Core') { return $false }
    try {
        $parsed = [version]$Version
        return ($parsed -ge [version]'7.2.0')
    }
    catch { return $false }
}

function Test-N13ExecutionPolicyUsable {
    param([string]$Policy)
    return ($Policy -notin @('Restricted', 'AllSigned'))
}

function Get-N13PowerShellInfo {
    param([Parameter(Mandatory)][string]$ExePath)
    if (-not (Test-Path -LiteralPath $ExePath -PathType Leaf)) { return $null }
    try {
        $output = & $ExePath -NoLogo -NoProfile -NonInteractive -Command '$PSVersionTable.PSVersion.ToString()+[char]124+$PSVersionTable.PSEdition' 2>$null
        if ($LASTEXITCODE -ne 0 -or -not $output) { return $null }
        $text = (@($output | ForEach-Object { [string]$_ }) -join "`n")
        $match = [regex]::Match($text, '(?m)^\s*(\d+\.\d+(?:\.\d+){0,2})\|(Core|Desktop)\s*$')
        if (-not $match.Success) { return $null }
        $ver = $match.Groups[1].Value
        $edition = $match.Groups[2].Value
        return [pscustomobject]@{
            ExePath  = $ExePath
            Version  = $ver
            Edition  = $edition
            Suitable = (Test-N13PowerShellSuitable -Version $ver -Edition $edition)
        }
    }
    catch { return $null }
}

function Add-N13CandidatePath {
    param([System.Collections.Generic.List[string]]$List, [string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return }
    foreach ($existing in $List) {
        if ($existing.Equals($Path, [StringComparison]::OrdinalIgnoreCase)) { return }
    }
    $List.Add($Path)
}

function Find-N13SuitablePowerShell7 {
    $candidates = New-Object System.Collections.Generic.List[string]
    if ($PSVersionTable.PSEdition -eq 'Core') { Add-N13CandidatePath -List $candidates -Path (Join-Path $PSHOME 'pwsh.exe') }
    foreach ($cmd in @(Get-Command pwsh.exe -All -ErrorAction SilentlyContinue)) {
        if ($cmd.Source) { Add-N13CandidatePath -List $candidates -Path $cmd.Source }
    }
    if ($env:ProgramFiles) { Add-N13CandidatePath -List $candidates -Path (Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe') }
    if (${env:ProgramFiles(x86)}) { Add-N13CandidatePath -List $candidates -Path (Join-Path ${env:ProgramFiles(x86)} 'PowerShell\7\pwsh.exe') }
    if ($env:LOCALAPPDATA) {
        Add-N13CandidatePath -List $candidates -Path (Join-Path $env:LOCALAPPDATA 'Programs\PowerShell\7\pwsh.exe')
        $portableRoot = Join-Path $env:LOCALAPPDATA 'Programs\N13\PowerShell'
        if (Test-Path -LiteralPath $portableRoot -PathType Container) {
            foreach ($dir in @(Get-ChildItem -LiteralPath $portableRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)) {
                Add-N13CandidatePath -List $candidates -Path (Join-Path $dir.FullName 'pwsh.exe')
            }
        }
        Add-N13CandidatePath -List $candidates -Path (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\pwsh.exe')
    }
    $valid = New-Object System.Collections.Generic.List[object]
    foreach ($candidate in $candidates) {
        $info = Get-N13PowerShellInfo -ExePath $candidate
        if ($info -and $info.Suitable) { $valid.Add($info) }
    }
    if ($valid.Count -eq 0) { return $null }
    $sorted = @($valid | Sort-Object @{ Expression = { [version]$_.Version }; Descending = $true })
    return $sorted[0]
}

function Get-N13CurrentPwshExe {
    $candidate = Join-Path $PSHOME 'pwsh.exe'
    if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    try {
        $proc = Get-Process -Id $PID -ErrorAction Stop
        if ($proc.Path) { return $proc.Path }
    }
    catch { }
    $cmd = Get-Command pwsh.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    return $candidate
}

function Get-N13PowerShellAction {
    param(
        [string]$CurrentVersion,
        [string]$CurrentEdition,
        [object]$FoundPowerShell,
        [bool]$RelaunchGuard
    )
    if (Test-N13PowerShellSuitable -Version $CurrentVersion -Edition $CurrentEdition) { return 'UseCurrent' }
    if ($RelaunchGuard) { return 'LoopError' }
    if ($FoundPowerShell -and (Test-N13PowerShellSuitable -Version $FoundPowerShell.Version -Edition $FoundPowerShell.Edition)) { return 'RelaunchFound' }
    return 'InstallPortable'
}

function Select-N13PowerShellRelease {
    param($Release, [Parameter(Mandatory)][string]$Architecture)
    if (-not $Release) { throw 'Could not read the latest PowerShell release information from GitHub.' }
    if ($Release.draft -or $Release.prerelease) { throw 'The latest PowerShell release on GitHub is not a stable release.' }
    $tag = [string]$Release.tag_name
    $tagMatch = [regex]::Match($tag, '^v?(7\.\d+\.\d+)$')
    if (-not $tagMatch.Success) { throw ("Unexpected PowerShell release tag: {0}" -f $tag) }
    $version = $tagMatch.Groups[1].Value
    if ([version]$version -lt [version]'7.2.0') { throw ("The latest PowerShell release ({0}) is older than 7.2." -f $version) }
    if ($Architecture -notin @('x64', 'arm64')) { throw ("Unsupported processor architecture for PowerShell 7: {0}" -f $Architecture) }
    if ($Release.url -and ([string]$Release.url -notmatch '^https://api\.github\.com/repos/PowerShell/PowerShell/releases/\d+$')) {
        throw 'Unexpected PowerShell release metadata source.'
    }
    if ($Release.html_url -and ([string]$Release.html_url -ne ("https://github.com/PowerShell/PowerShell/releases/tag/{0}" -f $tag))) {
        throw 'Unexpected PowerShell release page URL.'
    }
    $zipName = "PowerShell-$version-win-$Architecture.zip"
    $zipUrl = "https://github.com/PowerShell/PowerShell/releases/download/$tag/$zipName"
    $hashesName = 'hashes.sha256'
    $hashesUrl = "https://github.com/PowerShell/PowerShell/releases/download/$tag/$hashesName"
    $assets = @($Release.assets)
    $zipAsset = $assets | Where-Object { $_.name -eq $zipName } | Select-Object -First 1
    $hashAsset = $assets | Where-Object { $_.name -eq $hashesName } | Select-Object -First 1
    if (-not $zipAsset) { throw ("PowerShell {0} does not provide a download for architecture {1}." -f $version, $Architecture) }
    if (-not $hashAsset) { throw 'The official PowerShell release does not provide hashes.sha256; refusing to install an unverified download.' }
    if ([string]$zipAsset.browser_download_url -ne $zipUrl) { throw 'Refusing an unexpected PowerShell download URL.' }
    if ([string]$hashAsset.browser_download_url -ne $hashesUrl) { throw 'Refusing an unexpected PowerShell checksum URL.' }
    return [pscustomobject]@{
        Version = $version
        Tag     = $tag
        ZipName = $zipName
        ZipUrl  = $zipUrl
        HashesUrl = $hashesUrl
        Size    = $zipAsset.size
    }
}

function Get-N13ChecksumFromHashes {
    param([byte[]]$Bytes, [Parameter(Mandatory)][string]$FileName)
    if (-not $Bytes -or $Bytes.Length -eq 0) { return $null }
    if ($Bytes.Length -ge 2 -and $Bytes[0] -eq 0xFF -and $Bytes[1] -eq 0xFE) {
        $text = [Text.Encoding]::Unicode.GetString($Bytes, 2, $Bytes.Length - 2)
    }
    elseif ($Bytes.Length -ge 2 -and $Bytes[0] -eq 0xFE -and $Bytes[1] -eq 0xFF) {
        $text = [Text.Encoding]::BigEndianUnicode.GetString($Bytes, 2, $Bytes.Length - 2)
    }
    elseif ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) {
        $text = [Text.Encoding]::UTF8.GetString($Bytes, 3, $Bytes.Length - 3)
    }
    else {
        $zeroCount = 0
        $limit = [Math]::Min($Bytes.Length, 200)
        for ($i = 0; $i -lt $limit; $i++) { if ($Bytes[$i] -eq 0) { $zeroCount++ } }
        if ($zeroCount -gt ($limit / 4)) { $text = [Text.Encoding]::Unicode.GetString($Bytes) }
        else { $text = [Text.Encoding]::UTF8.GetString($Bytes) }
    }
    foreach ($rawLine in ($text -split "`r?`n")) {
        $line = $rawLine.Trim()
        if ($line.Length -gt 0 -and [int]$line[0] -eq 0xFEFF) { $line = $line.Substring(1).Trim() }
        if (-not $line) { continue }
        $match = [regex]::Match($line, '^([0-9a-fA-F]{64})\s+\*?(.+?)\s*$')
        if ($match.Success) {
            if ($match.Groups[2].Value.Trim() -ieq $FileName) { return $match.Groups[1].Value.ToLowerInvariant() }
            continue
        }
        $bsd = [regex]::Match($line, '^SHA256\s*\((.+?)\)\s*=\s*([0-9a-fA-F]{64})\s*$')
        if ($bsd.Success -and $bsd.Groups[1].Value.Trim() -ieq $FileName) { return $bsd.Groups[2].Value.ToLowerInvariant() }
    }
    return $null
}

function Test-N13FileSha256 {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$ExpectedHash)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    if ($ExpectedHash -notmatch '^[0-9a-fA-F]{64}$') { return $false }
    try {
        $actual = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
        return ($actual -ieq $ExpectedHash)
    }
    catch { return $false }
}

function Test-N13ArchivePathSafe {
    param([string]$EntryName)
    if ([string]::IsNullOrWhiteSpace($EntryName)) { return $false }
    if ($EntryName.IndexOf([char]0) -ge 0) { return $false }
    $name = $EntryName.Replace('\', '/')
    if ($name.StartsWith('/')) { return $false }
    if ($name -match '^[A-Za-z]:') { return $false }
    if ($name.Contains(':')) { return $false }
    foreach ($segment in $name.Split('/')) {
        if ($segment -eq '..') { return $false }
    }
    return $true
}

function Expand-N13ZipArchive {
    param(
        [Parameter(Mandatory)][string]$ArchivePath,
        [Parameter(Mandatory)][string]$Destination,
        [int]$MaxEntries = 10000,
        [long]$MaxBytes = 200000000
    )
    if (-not (Test-Path -LiteralPath $Destination)) { $null = New-Item -ItemType Directory -Path $Destination -Force -ErrorAction Stop }
    $zip = [System.IO.Compression.ZipFile]::OpenRead($ArchivePath)
    try {
        $count = 0
        [long]$total = 0
        foreach ($entry in $zip.Entries) {
            $name = $entry.FullName.Replace('\', '/')
            if ($name.EndsWith('/')) { continue }
            if (-not (Test-N13ArchivePathSafe -EntryName $name)) { throw 'Archive contains an unsafe path.' }
            $count++
            $total += [long]$entry.Length
            if ($count -gt $MaxEntries -or $total -gt $MaxBytes) { throw 'Archive has an unexpected size.' }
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

function Expand-N13PowerShellZip {
    param([Parameter(Mandatory)][string]$ZipPath, [Parameter(Mandatory)][string]$StagingDir)
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
    $hasPwsh = $false
    try {
        $zip = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
        try {
            $files = 0
            [long]$total = 0
            foreach ($entry in $zip.Entries) {
                if (-not (Test-N13ArchivePathSafe -EntryName $entry.FullName)) { throw 'PowerShell archive contains an unsafe path.' }
                if ($entry.FullName.Replace('\', '/').TrimEnd('/') -ieq 'pwsh.exe') { $hasPwsh = $true }
                $files++
                $total += [long]$entry.Length
                if ($files -gt 20000 -or $total -gt 2000000000) { throw 'PowerShell archive has an unexpected size.' }
            }
        }
        finally { $zip.Dispose() }
    }
    catch { throw ("The downloaded PowerShell archive is corrupt or unreadable: {0}" -f $_.Exception.Message) }
    if (-not $hasPwsh) { throw 'The downloaded PowerShell archive does not contain pwsh.exe.' }
    try { Expand-N13ZipArchive -ArchivePath $ZipPath -Destination $StagingDir -MaxEntries 20000 -MaxBytes 2000000000 }
    catch { throw ("PowerShell archive could not be extracted: {0}" -f $_.Exception.Message) }
    $pwshPath = Join-Path $StagingDir 'pwsh.exe'
    if (-not (Test-Path -LiteralPath $pwshPath -PathType Leaf)) { throw 'PowerShell archive did not extract pwsh.exe to the expected location.' }
    return $pwshPath
}

function Add-N13UserPathEntry {
    param([Parameter(Mandatory)][string]$Directory)
    $normalized = $Directory.TrimEnd('\')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @()
    if ($userPath) { $parts = @($userPath -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) }
    $already = $false
    foreach ($p in $parts) { if ($p.Trim().TrimEnd('\') -ieq $normalized) { $already = $true } }
    $added = $false
    if (-not $already) {
        if ($parts.Count -gt 0) { $newPath = ($parts -join ';') + ';' + $normalized } else { $newPath = $normalized }
        [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
        $added = $true
    }
    $procParts = @($env:Path -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $inProcess = $false
    foreach ($p in $procParts) { if ($p.Trim().TrimEnd('\') -ieq $normalized) { $inProcess = $true } }
    if (-not $inProcess) { $env:Path = $normalized + ';' + $env:Path }
    return [pscustomobject]@{ Added = $added; Directory = $normalized }
}

function Install-N13PortablePowerShell7 {
    param([Parameter(Mandatory)][string]$Architecture)
    Write-Host 'PowerShell 7.2 or newer was not found.'
    Write-Host 'Installing official portable PowerShell 7 for your user account (no administrator rights required)...'
    Write-N13InstallLog 'Querying latest official PowerShell release'
    $releaseInfo = Invoke-N13GitHubApi -Path '/repos/PowerShell/PowerShell/releases/latest' -MaxAttempts 2
    $release = Select-N13PowerShellRelease -Release $releaseInfo -Architecture $Architecture
    Write-N13InstallLog ("Selected PowerShell {0} ({1})" -f $release.Version, $release.ZipName)
    $destRoot = Join-Path $env:LOCALAPPDATA 'Programs\N13\PowerShell'
    $dest = Join-Path $destRoot $release.Version
    if (Test-Path -LiteralPath $dest) {
        $existing = Get-N13PowerShellInfo -ExePath (Join-Path $dest 'pwsh.exe')
        if ($existing -and $existing.Suitable) {
            return [pscustomobject]@{ Path = $existing.ExePath; Version = $existing.Version; PathAdded = $false; InstallRoot = $dest }
        }
        throw ("A folder already exists at {0} but does not contain a working PowerShell 7. Rename or remove that folder and run the command again." -f $dest)
    }
    $tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("N13PowerShell7-" + [guid]::NewGuid().ToString('N'))
    $staging = Join-Path $destRoot ('.n13-' + [guid]::NewGuid().ToString('N').Substring(0, 10))
    while (Test-Path -LiteralPath $staging) { $staging = Join-Path $destRoot ('.n13-' + [guid]::NewGuid().ToString('N').Substring(0, 10)) }
    try {
        $null = New-Item -ItemType Directory -Path $tempRoot -Force -ErrorAction Stop
        $hashesPath = Join-Path $tempRoot 'hashes.sha256'
        $zipPath = Join-Path $tempRoot $release.ZipName
        Write-Host ("Downloading PowerShell {0} checksums..." -f $release.Version)
        $null = Invoke-N13Download -Uri $release.HashesUrl -OutFile $hashesPath -MaxAttempts 3 -TimeoutSec 120 -DisplayName 'PowerShell checksums'
        $expectedHash = Get-N13ChecksumFromHashes -Bytes ([IO.File]::ReadAllBytes($hashesPath)) -FileName $release.ZipName
        if (-not $expectedHash) { throw ("No official SHA-256 checksum was found for {0}. Installation stopped safely." -f $release.ZipName) }
        if ($release.Size) {
            $sizeMb = [Math]::Round(([double]$release.Size / 1MB), 0)
            Write-Host ("Downloading PowerShell {0} ({1} MB, one time)..." -f $release.Version, $sizeMb)
        }
        else { Write-Host ("Downloading PowerShell {0} (one time)..." -f $release.Version) }
        $null = Invoke-N13Download -Uri $release.ZipUrl -OutFile $zipPath -MaxAttempts 3 -TimeoutSec 900 -DisplayName ("PowerShell {0}" -f $release.Version)
        if (-not (Test-N13FileSha256 -Path $zipPath -ExpectedHash $expectedHash)) {
            throw 'The PowerShell download failed checksum verification. Installation stopped safely. Please run the command again.'
        }
        Write-N13InstallLog 'PowerShell archive checksum verified'
        if (-not (Test-Path -LiteralPath $destRoot)) { $null = New-Item -ItemType Directory -Path $destRoot -Force -ErrorAction Stop }
        Write-Host 'Validating PowerShell 7...'
        $stagedPwsh = Expand-N13PowerShellZip -ZipPath $zipPath -StagingDir $staging
        $stagedInfo = Get-N13PowerShellInfo -ExePath $stagedPwsh
        if (-not $stagedInfo -or -not $stagedInfo.Suitable) { throw 'The downloaded PowerShell 7 could not be started or is older than 7.2. Installation stopped safely.' }
        if ($stagedInfo.Version -ne $release.Version) {
            throw ("The downloaded PowerShell version ({0}) did not match the expected release ({1}). Installation stopped safely." -f $stagedInfo.Version, $release.Version)
        }
        if (Test-Path -LiteralPath $dest) { throw ("The destination folder already exists: {0}" -f $dest) }
        Move-Item -LiteralPath $staging -Destination $dest -ErrorAction Stop
        $installed = Get-N13PowerShellInfo -ExePath (Join-Path $dest 'pwsh.exe')
        if (-not $installed -or -not $installed.Suitable) {
            throw 'PowerShell 7 was extracted but could not be verified. Remove the incomplete folder and run the command again.'
        }
        $pathResult = $null
        try { $pathResult = Add-N13UserPathEntry -Directory $dest }
        catch { Write-N13InstallLog ('Could not add PowerShell 7 to user PATH: ' + $_.Exception.Message) }
        Write-Host ("PowerShell {0} installed for your user." -f $installed.Version) -ForegroundColor Green
        Write-N13InstallLog ("Portable PowerShell {0} installed at {1}" -f $installed.Version, $dest)
        return [pscustomobject]@{
            Path        = $installed.ExePath
            Version     = $installed.Version
            PathAdded   = [bool]($pathResult -and $pathResult.Added)
            InstallRoot = $dest
        }
    }
    catch {
        if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue }
        throw
    }
    finally {
        if (Test-Path -LiteralPath $tempRoot) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Test-N13ProjectTree {
    param([Parameter(Mandatory)][string]$Root)
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) { throw ("Project folder not found: {0}" -f $Root) }
    $loaderModules = @(
        'console.ps1', 'elevation.ps1', 'navigation.ps1', 'smart-cd.ps1', 'files.ps1', 'search.ps1', 'git.ps1',
        'network.ps1', 'network-reset.ps1', 'system.ps1', 'clipboard.ps1', 'utilities.ps1',
        'crypto.ps1', 'cleanup.ps1', 'admin.ps1', 'app-uninstaller.ps1', 'profile.ps1',
        'help.ps1', 'network-priority.ps1', 'ram-tools.ps1', 'startup.ps1', 'timer.ps1'
    )
    $required = New-Object System.Collections.Generic.List[string]
    foreach ($item in @(
            'VERSION', 'install.ps1', 'uninstall.ps1', 'Microsoft.PowerShell_profile.ps1',
            'tools\Install-Profile.ps1', 'tools\Uninstall-Profile.ps1',
            'Modules\N13.CDriveManager\N13.CDriveManager.psd1',
            'Modules\N13.AppUninstaller\N13.AppUninstaller.psd1',
            'Modules\N13.AppUninstaller\N13.AppUninstaller.psm1',
            'Modules\AppUninstaller\00-core.ps1'
        )) { $required.Add($item) }
    foreach ($mod in $loaderModules) { $required.Add((Join-Path 'Modules' $mod)) }
    $missing = @()
    foreach ($rel in $required) {
        if (-not (Test-Path -LiteralPath (Join-Path $Root $rel) -PathType Leaf)) { $missing += $rel }
    }
    if ($missing.Count -gt 0) { throw ("Profile archive is incomplete or malformed; missing: {0}" -f ($missing -join ', ')) }
    $version = (Get-Content -LiteralPath (Join-Path $Root 'VERSION') -Raw -ErrorAction Stop).Trim()
    if ($version -notmatch '^\d+\.\d+\.\d+$') { throw 'Profile archive has an invalid VERSION file.' }
    return $version
}

function Expand-N13ProjectArchive {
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
                if (-not (Test-N13ArchivePathSafe -EntryName $name)) { throw 'Project archive contains an unsafe path.' }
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
    try { Expand-N13ZipArchive -ArchivePath $ArchivePath -Destination $ExtractTo -MaxEntries 10000 -MaxBytes 200000000 }
    catch { throw ("Project archive could not be extracted: {0}" -f $_.Exception.Message) }
    $root = Join-Path $ExtractTo $rootName
    $version = Test-N13ProjectTree -Root $root
    return [pscustomobject]@{ Root = $root; Sha = $sha; Version = $version; Files = $entryCount }
}

function Resolve-N13ProjectCommit {
    param([string]$Ref = '')
    $project = 'SOHAYB-N13/PowerShell'
    $tagName = ''
    if ($Ref) {
        $refName = $Ref.Trim()
        if ([string]::IsNullOrWhiteSpace($refName)) { throw 'The requested revision is empty.' }
    }
    else {
        Write-N13InstallLog 'Resolving latest stable GitHub release'
        $release = Invoke-N13GitHubApi -Path ("/repos/{0}/releases/latest" -f $project)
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
    Write-Host ("Resolving N13 PowerShell Profile revision ({0})..." -f $refName)
    $commit = Invoke-N13GitHubApi -Path ("/repos/{0}/commits/{1}" -f $project, [uri]::EscapeDataString($refName))
    if (-not $commit) { throw ("Could not find revision '{0}' in {1}. Check the revision name and run the command again." -f $refName, $project) }
    $sha = [string]$commit.sha
    if ($sha -notmatch '^[0-9a-f]{40}$') { throw 'GitHub returned an invalid commit SHA.' }
    if ([string]$commit.html_url -notmatch ('^https://github\.com/' + [regex]::Escape($project) + '/commit/[0-9a-f]{40}$')) {
        throw 'Unexpected project repository identity in GitHub response.'
    }
    return [pscustomobject]@{ Sha = $sha; Reference = $refName; Tag = $tagName }
}

function Get-N13ProfileDirectory {
    param([string]$DocumentsPath = '')
    if ([string]::IsNullOrWhiteSpace($DocumentsPath)) {
        $DocumentsPath = [Environment]::GetFolderPath('MyDocuments')
        if ([string]::IsNullOrWhiteSpace($DocumentsPath)) { $DocumentsPath = Join-Path $HOME 'Documents' }
    }
    return (Join-Path $DocumentsPath 'PowerShell')
}

function Test-N13WinRarPresent {
    $candidates = @()
    if ($env:ProgramFiles) { $candidates += (Join-Path $env:ProgramFiles 'WinRAR\WinRAR.exe') }
    if (${env:ProgramFiles(x86)}) { $candidates += (Join-Path ${env:ProgramFiles(x86)} 'WinRAR\WinRAR.exe') }
    foreach ($candidate in $candidates) { if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $true } }
    return [bool](Get-Command WinRAR.exe -ErrorAction SilentlyContinue)
}

function Test-N13VsCodePresent {
    if ($env:N13_VSCODE_EXE -and (Test-Path -LiteralPath $env:N13_VSCODE_EXE -PathType Leaf)) { return $true }
    $candidates = @()
    if ($env:LOCALAPPDATA) { $candidates += (Join-Path $env:LOCALAPPDATA 'Programs\Microsoft VS Code\Code.exe') }
    if ($env:ProgramFiles) { $candidates += (Join-Path $env:ProgramFiles 'Microsoft VS Code\Code.exe') }
    if (${env:ProgramFiles(x86)}) { $candidates += (Join-Path ${env:ProgramFiles(x86)} 'Microsoft VS Code\Code.exe') }
    foreach ($candidate in $candidates) { if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $true } }
    return [bool](Get-Command code.exe, code.cmd, code -ErrorAction SilentlyContinue)
}

function Get-N13OptionalDependencyNotice {
    param([bool]$HasGit, [bool]$HasWinRar, [bool]$HasVsCode = $true)
    $missing = @()
    if (-not $HasGit) { $missing += 'Git (git shortcuts) - install from https://git-scm.com/download/win' }
    if (-not $HasWinRar) { $missing += 'WinRAR (x archive extraction) - install from https://www.win-rar.com/' }
    if (-not $HasVsCode) { $missing += 'VS Code (vsc/vsf) - install from https://code.visualstudio.com/' }
    if ($missing.Count -eq 0) { return '' }
    return ("Optional tools not found: {0}. The core profile works without them." -f ($missing -join '; '))
}

function Invoke-N13InstallMain {
    param(
        [string]$Ref,
        [string]$Destination,
        [string]$BackupRoot,
        [string]$LogRoot,
        [string]$LocalArchive,
        [bool]$AllowUnsupportedOS,
        [string]$FromExtracted,
        [string]$ExpectedSha,
        [string]$OriginalEdition,
        [bool]$Relaunched
    )
    $ErrorActionPreference = 'Stop'
    if (-not $Ref) { $Ref = $env:N13_INSTALL_REF }
    if (-not $Destination) { $Destination = $env:N13_INSTALL_DESTINATION }
    if (-not $BackupRoot) { $BackupRoot = $env:N13_INSTALL_BACKUP_ROOT }
    if (-not $LogRoot) { $LogRoot = $env:N13_INSTALL_LOG_ROOT }
    if (-not $LocalArchive) { $LocalArchive = $env:N13_INSTALL_LOCAL_ARCHIVE }
    if (-not $AllowUnsupportedOS -and $env:N13_INSTALL_ALLOW_UNSUPPORTED_OS -eq '1') { $AllowUnsupportedOS = $true }
    if (-not $OriginalEdition) { $OriginalEdition = $env:N13_INSTALL_ORIGINAL_EDITION }

    $null = Initialize-N13InstallLog -LogRoot $LogRoot
    Write-N13InstallLog ("Starting install. Ref='{0}' LocalArchive='{1}' FromExtracted='{2}'" -f $Ref, $LocalArchive, $FromExtracted)
    Write-Host ''
    Write-Host 'N13 PowerShell Profile Installer' -ForegroundColor Cyan
    Write-Host '--------------------------------' -ForegroundColor Cyan

    $currentVersion = $PSVersionTable.PSVersion.ToString()
    $currentEdition = [string]$PSVersionTable.PSEdition
    Write-N13InstallLog ("Current shell: PowerShell {0} ({1})" -f $currentVersion, $currentEdition)

    $osInfo = Get-N13OsInfo
    $osCheck = Test-N13SupportedOs -OsInfo $osInfo
    Write-N13InstallLog ("Detected OS: {0} (supported={1})" -f $osInfo.Caption, $osCheck.Supported)
    if (-not $osCheck.Supported) {
        if (-not $AllowUnsupportedOS) { throw ("Unsupported operating system: {0}. {1} No changes were made." -f $osCheck.Name, $osCheck.Reason) }
        Write-Host ("Warning: unsupported OS override enabled (testing/CI only): {0}" -f $osCheck.Name) -ForegroundColor Yellow
        Write-N13InstallLog 'Unsupported OS override active'
    }
    $arch = Get-N13Architecture
    if ($arch -notin @('x64', 'arm64')) { throw 'This installer requires 64-bit Windows (x64 or ARM64). No changes were made.' }
    $effectivePolicy = [string](Get-ExecutionPolicy)
    if (-not (Test-N13ExecutionPolicyUsable -Policy $effectivePolicy)) {
        throw ("PowerShell execution policy '{0}' prevents unsigned profile scripts from loading. Allow local scripts for your user (for example: Set-ExecutionPolicy -Scope CurrentUser RemoteSigned), then run the install command again. No changes were made." -f $effectivePolicy)
    }
    Write-N13InstallLog ("Execution policy: {0}" -f $effectivePolicy)
    Write-Host ("Environment: {0}; {1}; PowerShell {2} ({3})" -f $osCheck.Name, $arch, $currentVersion, $currentEdition)

    $sha = ''
    $projectRoot = ''
    $version = ''
    $tempRoot = $null
    $destination = $Destination
    if (-not $destination) { $destination = Get-N13ProfileDirectory }
    $destination = [System.IO.Path]::GetFullPath($destination)
    $existingVersion = ''
    $existingManifestPath = Join-Path $destination '.n13-profile-manifest.json'
    if (Test-Path -LiteralPath $existingManifestPath -PathType Leaf) {
        try {
            $existingManifest = Get-Content -LiteralPath $existingManifestPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            if ($existingManifest.name -eq 'N13.PowerShellProfile' -and $existingManifest.version) { $existingVersion = [string]$existingManifest.version }
        }
        catch { Write-N13InstallLog 'Existing installation manifest could not be read; treating as a fresh install' }
        if ($existingVersion) {
            Write-N13InstallLog ("Existing installation detected: version {0}" -f $existingVersion)
            Write-Host ("Existing N13 PowerShell Profile v{0} detected; verifying/updating..." -f $existingVersion)
        }
    }

    try {
        if ($FromExtracted) {
            if ($ExpectedSha -notmatch '^[0-9a-f]{40}$') { throw 'Internal error: expected commit SHA is missing for relaunch.' }
            $candidateRoot = [System.IO.Path]::GetFullPath($FromExtracted)
            if ((Split-Path -Leaf $candidateRoot) -ne ("PowerShell-" + $ExpectedSha)) { throw 'Extracted project folder does not match the expected commit.' }
            $version = Test-N13ProjectTree -Root $candidateRoot
            $projectRoot = $candidateRoot
            $sha = $ExpectedSha
            Write-N13InstallLog ("Using validated extracted project for commit {0} (version {1})" -f $sha, $version)
        }
        else {
            Write-Host 'Preparing installation...'
            if ($LocalArchive) {
                if (-not (Test-Path -LiteralPath $LocalArchive -PathType Leaf)) {
                    throw ("Local project archive not found: {0}. Check the path and run the command again." -f $LocalArchive)
                }
                $tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("N13ProfileInstall-" + [guid]::NewGuid().ToString('N'))
                $null = New-Item -ItemType Directory -Path $tempRoot -Force -ErrorAction Stop
                $archiveCopy = Join-Path $tempRoot 'project.zip'
                Copy-Item -LiteralPath $LocalArchive -Destination $archiveCopy -Force -ErrorAction Stop
                $archiveInfo = Expand-N13ProjectArchive -ArchivePath $archiveCopy -ExtractTo (Join-Path $tempRoot 'extract') -ExpectedSha ''
                $projectRoot = $archiveInfo.Root
                $sha = $archiveInfo.Sha
                $version = $archiveInfo.Version
                Write-N13InstallLog ("Using local project archive for commit {0} (version {1})" -f $sha, $version)
            }
            else {
                Write-Host 'Checking network connection to GitHub...'
                if (-not (Test-N13Network)) { throw 'Could not reach GitHub over HTTPS. Check your internet connection and run the command again.' }
                $commitInfo = Resolve-N13ProjectCommit -Ref $Ref
                $sha = $commitInfo.Sha
                Write-Host ("Found revision {0} ({1})." -f $commitInfo.Reference, $sha.Substring(0, 7))
                $tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("N13ProfileInstall-" + [guid]::NewGuid().ToString('N'))
                $null = New-Item -ItemType Directory -Path $tempRoot -Force -ErrorAction Stop
                $archivePath = Join-Path $tempRoot 'project.zip'
                Write-Host ("Downloading N13 PowerShell Profile (commit {0})..." -f $sha.Substring(0, 7))
                $null = Invoke-N13Download -Uri ("https://github.com/SOHAYB-N13/PowerShell/archive/{0}.zip" -f $sha) -OutFile $archivePath -MaxAttempts 3 -TimeoutSec 120 -DisplayName 'N13 profile archive'
                $archiveInfo = Expand-N13ProjectArchive -ArchivePath $archivePath -ExtractTo (Join-Path $tempRoot 'extract') -ExpectedSha $sha
                $projectRoot = $archiveInfo.Root
                $version = $archiveInfo.Version
                if ($commitInfo.Tag) {
                    $tagVersion = $commitInfo.Tag.TrimStart('v')
                    if ($tagVersion -match '^\d+\.\d+\.\d+$' -and $version -ne $tagVersion) {
                        throw ("Project archive version mismatch: release {0} contains VERSION {1}. Installation stopped safely." -f $commitInfo.Tag, $version)
                    }
                }
                Write-N13InstallLog ("Project archive validated: commit {0}, version {1}, files {2}" -f $sha, $version, $archiveInfo.Files)
            }
        }

        $found = $null
        $currentSuitable = Test-N13PowerShellSuitable -Version $currentVersion -Edition $currentEdition
        if (-not $currentSuitable -and -not $Relaunched) { $found = Find-N13SuitablePowerShell7 }
        $action = Get-N13PowerShellAction -CurrentVersion $currentVersion -CurrentEdition $currentEdition -FoundPowerShell $found -RelaunchGuard $Relaunched
        Write-N13InstallLog ("PowerShell plan: {0}" -f $action)
        $pwshExe = $null
        if ($action -eq 'LoopError') {
            throw ("The installer was relaunched with PowerShell 7 but the current shell is still PowerShell {0} ({1}). Install PowerShell 7.2 or newer from https://aka.ms/powershell and run the command again." -f $currentVersion, $currentEdition)
        }
        elseif ($action -eq 'InstallPortable') {
            $provision = Install-N13PortablePowerShell7 -Architecture $arch
            $pwshExe = $provision.Path
        }
        elseif ($action -eq 'RelaunchFound') {
            $pwshExe = $found.ExePath
        }
        else {
            $pwshExe = Get-N13CurrentPwshExe
        }

        if ($action -ne 'UseCurrent') {
            $probe = Get-N13PowerShellInfo -ExePath $pwshExe
            if (-not $probe -or -not $probe.Suitable) {
                throw 'PowerShell 7 could not be started after setup. Install PowerShell 7.2 or newer from https://aka.ms/powershell and run the command again.'
            }
            Write-Host ("Relaunching the installer with PowerShell {0}..." -f $probe.Version)
            $childScript = Join-Path $projectRoot 'install.ps1'
            if (-not (Test-Path -LiteralPath $childScript -PathType Leaf)) { throw 'Project archive is missing install.ps1.' }
            $childArgs = @('-NoLogo', '-NoProfile', '-File', $childScript, '-FromExtracted', $projectRoot, '-ExpectedSha', $sha, '-Destination', $destination, '-Relaunched')
            if ($BackupRoot) { $childArgs += @('-BackupRoot', $BackupRoot) }
            if ($LogRoot) { $childArgs += @('-LogRoot', $LogRoot) }
            if ($AllowUnsupportedOS) { $childArgs += '-AllowUnsupportedOS' }
            $childArgs += @('-OriginalEdition', $currentEdition)
            Write-N13InstallLog ("Launching child installer: {0}" -f $pwshExe)
            $oldPath = $env:Path
            $pwshDir = Split-Path -Parent $pwshExe
            if ($pwshDir) { $env:Path = $pwshDir + ';' + $env:Path }
            try {
                & $pwshExe @childArgs
                $childExit = $LASTEXITCODE
            }
            finally { $env:Path = $oldPath }
            if ($null -eq $childExit) { $childExit = 1 }
            Write-N13InstallLog ("Relaunched installer exited with code {0}" -f $childExit)
            if ($childExit -ne 0) {
                Write-Host ("The PowerShell 7 installer step did not complete (exit code {0}). See the messages above." -f $childExit) -ForegroundColor Red
                if ($script:N13InstallLogFile) { Write-Host ("Details: {0}" -f $script:N13InstallLogFile) -ForegroundColor DarkGray }
            }
            $script:N13InstallExitCode = [int]$childExit
            return
        }

        Write-Host ("Installing profile version {0} for PowerShell 7..." -f $version)
        $installerScript = Join-Path $projectRoot 'tools\Install-Profile.ps1'
        if (-not (Test-Path -LiteralPath $installerScript -PathType Leaf)) { throw 'Project archive is missing tools\Install-Profile.ps1.' }
        $installParams = @{ Destination = $destination; Source = $projectRoot; SourceCommit = $sha; Confirm = $false }
        if ($BackupRoot) { $installParams['BackupRoot'] = $BackupRoot }
        $result = & $installerScript @installParams
        if (-not $result -or -not $result.Verified) { throw 'The profile installer did not report a verified installation.' }
        $manifestPath = Join-Path $destination '.n13-profile-manifest.json'
        if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { throw 'The installation manifest was not created.' }
        $manifest = Get-Content -LiteralPath $manifestPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        if ([string]$manifest.version -ne $version) { throw 'The installed manifest version does not match the project version.' }
        if (-not (Test-Path -LiteralPath (Join-Path $destination 'Microsoft.PowerShell_profile.ps1') -PathType Leaf)) { throw 'The installed profile file is missing.' }
        Write-N13InstallLog ("Installation completed: version {0}, files {1}, updated {2}, backed up {3}" -f $version, $result.TotalFiles, $result.Updated, $result.BackedUp)

        $psInfo = Get-N13PowerShellInfo -ExePath $pwshExe
        if ($psInfo) { $installedPsVersion = $psInfo.Version } else { $installedPsVersion = $currentVersion }
        Write-Host ''
        Write-Host 'N13 PowerShell Profile is installed.' -ForegroundColor Green
        Write-Host ''
        Write-Host ("  Profile version : {0}" -f $version)
        if ($existingVersion) { Write-Host ("  Previous version: {0}" -f $existingVersion) }
        Write-Host ("  PowerShell      : {0} ({1})" -f $installedPsVersion, $pwshExe)
        Write-Host ("  Install folder  : {0}" -f $destination)
        Write-Host ("  Profile file    : {0}" -f (Join-Path $destination 'Microsoft.PowerShell_profile.ps1'))
        $portableRoot = Join-Path $env:LOCALAPPDATA 'Programs\N13\PowerShell'
        if ($pwshExe.StartsWith($portableRoot, [StringComparison]::OrdinalIgnoreCase)) {
            Write-Host ("  Portable PowerShell 7 folder: {0}" -f $portableRoot)
        }
        if ($result.BackedUp -gt 0) { Write-Host ("  Previous files  : backed up to {0}" -f $result.BackupRoot) }
        Write-Host ''
        if ($OriginalEdition -eq 'Desktop' -or $currentEdition -eq 'Desktop') {
            Write-Host 'You started from Windows PowerShell 5.1. Open a new PowerShell 7 terminal (search for "PowerShell 7" in the Start menu) to use the profile.' -ForegroundColor Yellow
        }
        else {
            Write-Host 'Open a new PowerShell 7 terminal to start using the profile.' -ForegroundColor Cyan
        }
        Write-Host 'Confirm it works by running:  qa' -ForegroundColor Cyan
        Write-Host ''
        Write-Host 'Update (same command):'
        Write-Host '  irm https://raw.githubusercontent.com/SOHAYB-N13/PowerShell/main/install.ps1 | iex'
        Write-Host 'Uninstall:'
        Write-Host '  irm https://raw.githubusercontent.com/SOHAYB-N13/PowerShell/main/uninstall.ps1 | iex'
        $notice = Get-N13OptionalDependencyNotice -HasGit ([bool](Get-Command git.exe -ErrorAction SilentlyContinue)) -HasWinRar (Test-N13WinRarPresent) -HasVsCode (Test-N13VsCodePresent)
        if ($notice) {
            Write-Host ''
            Write-Host $notice -ForegroundColor DarkGray
        }
        if ($script:N13InstallLogFile) {
            Write-Host ''
            Write-Host ("Details log: {0}" -f $script:N13InstallLogFile) -ForegroundColor DarkGray
        }
        Write-N13InstallLog 'Success output displayed'
        $script:N13InstallExitCode = 0
    }
    finally {
        if ($tempRoot -and (Test-Path -LiteralPath $tempRoot)) {
            Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

if ($env:N13_INSTALLER_LIB_ONLY -eq '1') { return }

try {
    Invoke-N13InstallMain -Ref $Ref -Destination $Destination -BackupRoot $BackupRoot -LogRoot $LogRoot -LocalArchive $LocalArchive -AllowUnsupportedOS ([bool]$AllowUnsupportedOS) -FromExtracted $FromExtracted -ExpectedSha $ExpectedSha -OriginalEdition $OriginalEdition -Relaunched ([bool]$Relaunched)
}
catch {
    $failure = $_.Exception.Message
    Write-N13InstallLog ("FAILED: {0}" -f $failure)
    if ($_.ScriptStackTrace) { Write-N13InstallLog ("Stack: {0}" -f ($_.ScriptStackTrace -replace "`r?`n", ' | ')) }
    Write-Host ''
    Write-Host ("Installation failed: {0}" -f $failure) -ForegroundColor Red
    if ($script:N13InstallLogFile) { Write-Host ("Details: {0}" -f $script:N13InstallLogFile) -ForegroundColor DarkGray }
    $script:N13InstallExitCode = 1
}
if ($script:N13InstallIsFileScript) { exit $script:N13InstallExitCode }
