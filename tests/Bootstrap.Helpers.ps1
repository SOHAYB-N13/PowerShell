#Requires -Version 5.1
<#
.SYNOPSIS
    Shared helpers for bootstrap/installer tests (not a Pester test file).
#>

function Get-N13TestPublicFileList {
    param([Parameter(Mandatory)][string]$RepoRoot)
    $paths = @()
    $git = Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($git) {
        $oldPreference = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $out = & $git.Source -C $RepoRoot ls-files --cached --others --exclude-standard 2>$null
            if ($LASTEXITCODE -eq 0 -and $out) {
                $paths = @($out | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
            }
        }
        finally { $ErrorActionPreference = $oldPreference }
    }
    if ($paths.Count -eq 0) {
        $paths = @(Get-ChildItem -LiteralPath $RepoRoot -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object {
                $rel = $_.FullName.Substring($RepoRoot.Length + 1)
                $rel -notmatch '^(\.git|UninstallAudit|audit|Backups|Logs|verification|Help|Scripts|PowerShellPrivate|\.workbuddy-ai)\\'
                $rel -notmatch '^Modules\\(Microsoft\.WinGet\.Client|Microsoft\.WinGet\.CommandNotFound|ps2exe|PSWindowsUpdate|PSScriptAnalyzer)\\'
                $rel -notmatch '\.(log|bak)$'
                $rel -notmatch '^\.n13-profile-manifest\.json$'
            } | ForEach-Object { $_.FullName.Substring($RepoRoot.Length + 1) })
    }
    return @($paths | Where-Object { $_ -and (Test-Path -LiteralPath (Join-Path $RepoRoot $_) -PathType Leaf) })
}

function New-N13TestProjectArchive {
    param(
        [Parameter(Mandatory)][string]$RepoRoot,
        [string]$Sha = '',
        [string]$TempBase = ''
    )
    if (-not $Sha) {
        $Sha = '0123456789abcdef0123456789abcdef01234567'
        $git = Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($git) {
            $oldPreference = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            try {
                $resolved = & $git.Source -C $RepoRoot rev-parse HEAD 2>$null
                if ($LASTEXITCODE -eq 0 -and ([string]$resolved).Trim() -match '^[0-9a-f]{40}$') { $Sha = ([string]$resolved).Trim() }
            }
            finally { $ErrorActionPreference = $oldPreference }
        }
    }
    if ($Sha -notmatch '^[0-9a-f]{40}$') { throw 'Sha must be 40 lowercase hex characters.' }
    if (-not $TempBase) { $TempBase = [System.IO.Path]::GetTempPath() }
    $tempRoot = Join-Path $TempBase ('n13-archive-' + [guid]::NewGuid().ToString('N'))
    $stagingRoot = Join-Path $tempRoot ("PowerShell-$Sha")
    $null = New-Item -ItemType Directory -Path $stagingRoot -Force
    foreach ($rel in @(Get-N13TestPublicFileList -RepoRoot $RepoRoot)) {
        $src = Join-Path $RepoRoot $rel
        $dst = Join-Path $stagingRoot $rel
        $dstDir = Split-Path -Parent $dst
        if (-not (Test-Path -LiteralPath $dstDir)) { $null = New-Item -ItemType Directory -Path $dstDir -Force }
        Copy-Item -LiteralPath $src -Destination $dst -Force
    }
    $zipPath = Join-Path $tempRoot 'project.zip'
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
    [System.IO.Compression.ZipFile]::CreateFromDirectory($stagingRoot, $zipPath, [System.IO.Compression.CompressionLevel]::Optimal, $true)
    return [pscustomobject]@{
        ZipPath     = $zipPath
        Sha         = $Sha
        TempRoot    = $tempRoot
        StagingRoot = $stagingRoot
        ProjectRoot = $stagingRoot
    }
}

function Invoke-N13TestProcess {
    param(
        [Parameter(Mandatory)][string]$ExePath,
        [Parameter(Mandatory)][string[]]$Arguments,
        [string]$InputText = '',
        [switch]$HasInput
    )
    if ($HasInput) {
        $text = $InputText | & $ExePath @Arguments 2>&1 | Out-String
    }
    else {
        $text = & $ExePath @Arguments 2>&1 | Out-String
    }
    $code = $LASTEXITCODE
    if ($null -eq $code) { $code = 0 }
    return [pscustomobject]@{ ExitCode = [int]$code; Output = $text }
}

function Invoke-N13TestEncodedProcess {
    param(
        [Parameter(Mandatory)][string]$ExePath,
        [Parameter(Mandatory)][string]$CommandText,
        [string]$InputText = '',
        [switch]$HasInput
    )
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($CommandText))
    $arguments = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encoded)
    if ($HasInput) { return (Invoke-N13TestProcess -ExePath $ExePath -Arguments $arguments -InputText $InputText -HasInput) }
    return (Invoke-N13TestProcess -ExePath $ExePath -Arguments $arguments)
}

function Test-N13TestNeedsOsOverride {
    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
        if ([int]$os.ProductType -ne 1) { return $true }
        if ([int]$os.BuildNumber -lt 19045) { return $true }
        return $false
    }
    catch { return $false }
}

function ConvertTo-N13TestSingleQuoted {
    param([string]$Value)
    return "'" + ([string]$Value).Replace("'", "''") + "'"
}
