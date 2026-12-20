#Requires -Version 5.1
<#
.SYNOPSIS
    CI end-to-end check of the public one-command install/update/uninstall path.
.DESCRIPTION
    Builds a clean archive from the current checkout (git archive when available),
    removes Git from PATH for the installer process, runs install.ps1 through
    Invoke-Expression (the same execution model as irm ... | iex) in an isolated
    temporary destination, verifies update/idempotency/uninstall/reinstall and
    fails on any error. Does not touch the developer's real profile.
#>
param(
    [switch]$RequireCleanTree
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'Bootstrap.Helpers.ps1')

function Write-N13CiStep {
    param([string]$Text)
    Write-Host ("[bootstrap-ci] {0}" -f $Text) -ForegroundColor Cyan
}

function Test-N13CiAssert {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw ("Assertion failed: {0}" -f $Message) }
}

function Invoke-N13CiIexChild {
    param(
        [Parameter(Mandatory)][string]$PwshPath,
        [Parameter(Mandatory)][string]$ScriptPath,
        [hashtable]$Environment = @{},
        [string]$InputText = '',
        [switch]$HasInput,
        [switch]$StripGit
    )
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($key in $Environment.Keys) {
        $lines.Add(('$env:{0} = {1}' -f $key, (ConvertTo-N13TestSingleQuoted ([string]$Environment[$key]))))
    }
    if ($StripGit) {
        $safePath = (Split-Path -Parent $PwshPath) + ';' + (Join-Path $env:SystemRoot 'System32')
        $lines.Add('$env:Path = ' + (ConvertTo-N13TestSingleQuoted $safePath))
        $lines.Add("if (Get-Command git.exe -ErrorAction SilentlyContinue) { throw 'git.exe unexpectedly found on PATH' }")
    }
    $lines.Add('$code = Get-Content -Raw -LiteralPath ' + (ConvertTo-N13TestSingleQuoted $ScriptPath))
    $lines.Add('Invoke-Expression $code')
    $lines.Add("Write-Output 'AFTER_IEX_OK'")
    $commandText = $lines -join "`n"
    if ($HasInput) {
        return (Invoke-N13TestEncodedProcess -ExePath $PwshPath -CommandText $commandText -InputText $InputText -HasInput)
    }
    return (Invoke-N13TestEncodedProcess -ExePath $PwshPath -CommandText $commandText)
}

$pwshPath = ''
if ($PSVersionTable.PSEdition -eq 'Core') {
    $pwshPath = Join-Path $PSHOME 'pwsh.exe'
    if (-not (Test-Path -LiteralPath $pwshPath -PathType Leaf)) { $pwshPath = '' }
}
if (-not $pwshPath) {
    $cmd = Get-Command pwsh.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { $pwshPath = $cmd.Source }
}
if (-not $pwshPath) { throw 'pwsh.exe (PowerShell 7) is required for the bootstrap CI test.' }

$base = Join-Path ([IO.Path]::GetTempPath()) ('n13 bootstrap CI ' + [guid]::NewGuid().ToString('N'))
$dest = Join-Path $base 'profile folder'
$bk = Join-Path $base 'backups'
$logs = Join-Path $base 'logs'
$cleanRoot = Join-Path $base 'clean'
$zipPath = Join-Path $base 'project.zip'
$arc = $null
$gitSha = ''
$git = Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1
$dirtyBefore = ''
try {
    $null = New-Item -ItemType Directory -Path $base -Force
    if ($git) {
        $oldPref = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $resolved = (& $git.Source -C $repoRoot rev-parse HEAD 2>$null)
            if ($LASTEXITCODE -eq 0 -and ([string]$resolved).Trim() -match '^[0-9a-f]{40}$') { $gitSha = ([string]$resolved).Trim() }
            $dirtyBefore = (& $git.Source -C $repoRoot status --porcelain 2>$null | Out-String).Trim()
        }
        finally { $ErrorActionPreference = $oldPref }
    }
    if ($RequireCleanTree -and $dirtyBefore) { throw 'The checkout is not clean; CI requires a clean checkout for this test.' }

    if ($git -and $gitSha -and -not $dirtyBefore) {
        Write-N13CiStep ("Creating clean git archive for commit {0}" -f $gitSha.Substring(0, 7))
        $prefix = "PowerShell-$gitSha/"
        $oldPref = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $archiveOut = (& $git.Source -C $repoRoot archive --format=zip "--prefix=$prefix" -o $zipPath HEAD 2>&1 | Out-String)
            if ($LASTEXITCODE -ne 0) { throw ("git archive failed: {0}" -f $archiveOut) }
        }
        finally { $ErrorActionPreference = $oldPref }
        $sha = $gitSha
        $null = New-Item -ItemType Directory -Path $cleanRoot -Force
        Expand-Archive -LiteralPath $zipPath -DestinationPath $cleanRoot -Force
        $projectRoot = Join-Path $cleanRoot ("PowerShell-$sha")
    }
    else {
        Write-N13CiStep 'Git checkout metadata unavailable; building archive from public project files'
        $arc = New-N13TestProjectArchive -RepoRoot $repoRoot -TempBase $base
        $sha = $arc.Sha
        $zipPath = $arc.ZipPath
        $projectRoot = $arc.ProjectRoot
    }
    Test-N13CiAssert (Test-Path -LiteralPath (Join-Path $projectRoot 'install.ps1') -PathType Leaf) 'clean project contains install.ps1'
    Test-N13CiAssert (Test-Path -LiteralPath (Join-Path $projectRoot 'uninstall.ps1') -PathType Leaf) 'clean project contains uninstall.ps1'
    Test-N13CiAssert (-not (Test-Path -LiteralPath (Join-Path $projectRoot '.git'))) 'clean archive has no .git directory'
    $installScript = Join-Path $projectRoot 'install.ps1'
    $uninstallScript = Join-Path $projectRoot 'uninstall.ps1'
    $expectedVersion = (Get-Content -LiteralPath (Join-Path $projectRoot 'VERSION') -Raw).Trim()

    $installEnv = @{
        N13_INSTALL_LOCAL_ARCHIVE = $zipPath
        N13_INSTALL_DESTINATION   = $dest
        N13_INSTALL_BACKUP_ROOT   = $bk
        N13_INSTALL_LOG_ROOT      = $logs
    }
    if (Test-N13TestNeedsOsOverride) { $installEnv['N13_INSTALL_ALLOW_UNSUPPORTED_OS'] = '1' }

    Write-N13CiStep 'Testing one-command install through iex without Git on PATH'
    $r1 = Invoke-N13CiIexChild -PwshPath $pwshPath -ScriptPath $installScript -Environment $installEnv -StripGit
    Test-N13CiAssert ($r1.ExitCode -eq 0) ("install exit code {0}: {1}" -f $r1.ExitCode, $r1.Output)
    Test-N13CiAssert ($r1.Output -match 'N13 PowerShell Profile is installed') 'install success message shown'
    Test-N13CiAssert ($r1.Output -match 'AFTER_IEX_OK') 'iex session continued after installer'
    Test-N13CiAssert ($r1.Output -match 'Optional tools not found: Git \(git shortcuts\)') 'optional Git notice shown when Git is absent'
    $manifestPath = Join-Path $dest '.n13-profile-manifest.json'
    Test-N13CiAssert (Test-Path -LiteralPath $manifestPath -PathType Leaf) 'manifest created'
    $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    Test-N13CiAssert ($manifest.version -eq $expectedVersion) 'manifest version matches VERSION'
    Test-N13CiAssert ($manifest.sourceCommit -eq $sha) 'manifest sourceCommit matches resolved commit'
    Test-N13CiAssert (-not (Test-Path -LiteralPath (Join-Path $dest 'install.ps1'))) 'bootstrap script not installed into profile folder'

    Write-N13CiStep 'Verifying installed profile loads in a fresh PowerShell 7 process'
    $loadCmd = "`$env:PSModulePath = " + (ConvertTo-N13TestSingleQuoted (Join-Path $dest 'Modules')) + " + [IO.Path]::PathSeparator + `$env:PSModulePath; " +
        ". " + (ConvertTo-N13TestSingleQuoted (Join-Path $dest 'Microsoft.PowerShell_profile.ps1')) + " *> `$null; " +
        "`$Error.Clear(); `$missing = @('qa','get-largest','Clear-CDriveSpace','apps','run-timer','backup-profile') | Where-Object { -not (Get-Command `$_ -ErrorAction SilentlyContinue) }; " +
        "if (`$Error.Count -gt 0 -or `$missing.Count -gt 0) { throw ('profile load failed: ' + (`$missing -join ',')) }; Write-Output 'PROFILE_LOAD_OK'"
    $load = Invoke-N13TestEncodedProcess -ExePath $pwshPath -CommandText $loadCmd
    Test-N13CiAssert ($load.ExitCode -eq 0 -and $load.Output -match 'PROFILE_LOAD_OK') ("profile load verification failed: {0}" -f $load.Output)

    Write-N13CiStep 'Testing update with local modification backup and idempotent repeated install'
    Add-Content -LiteralPath (Join-Path $dest 'Microsoft.PowerShell_profile.ps1') -Value '# ci local edit'
    Set-Content -LiteralPath (Join-Path $dest 'user-unrelated.txt') -Value 'keep-me'
    $r2 = Invoke-N13CiIexChild -PwshPath $pwshPath -ScriptPath $installScript -Environment $installEnv -StripGit
    Test-N13CiAssert ($r2.ExitCode -eq 0) 'update install exit 0'
    Test-N13CiAssert ($r2.Output -match 'Previous files') 'update backs up locally modified managed file'
    Test-N13CiAssert (@(Get-ChildItem -LiteralPath $bk -Directory -Filter 'pre-install-*').Count -eq 1) 'one pre-install backup created'
    $sourceHash = (Get-FileHash -LiteralPath (Join-Path $projectRoot 'Microsoft.PowerShell_profile.ps1') -Algorithm SHA256).Hash
    Test-N13CiAssert ((Get-FileHash -LiteralPath (Join-Path $dest 'Microsoft.PowerShell_profile.ps1') -Algorithm SHA256).Hash -eq $sourceHash) 'managed file restored to release content'
    $r3 = Invoke-N13CiIexChild -PwshPath $pwshPath -ScriptPath $installScript -Environment $installEnv -StripGit
    Test-N13CiAssert ($r3.ExitCode -eq 0) 'idempotent install exit 0'
    Test-N13CiAssert ($r3.Output -notmatch 'Previous files') 'idempotent install creates no new backup'
    Test-N13CiAssert (@(Get-ChildItem -LiteralPath $bk -Directory -Filter 'pre-install-*').Count -eq 1) 'backup count unchanged on repeated install'

    Write-N13CiStep 'Testing uninstall through iex with explicit confirmation'
    $uninstallEnv = @{
        N13_UNINSTALL_DESTINATION   = $dest
        N13_UNINSTALL_BACKUP_ROOT   = $bk
        N13_UNINSTALL_LOG_ROOT      = $logs
        N13_UNINSTALL_LOCAL_ARCHIVE = $zipPath
    }
    $u = Invoke-N13CiIexChild -PwshPath $pwshPath -ScriptPath $uninstallScript -Environment $uninstallEnv -InputText "UNINSTALL`n" -HasInput
    Test-N13CiAssert ($u.ExitCode -eq 0) ("uninstall exit code {0}: {1}" -f $u.ExitCode, $u.Output)
    Test-N13CiAssert ($u.Output -match 'N13 PowerShell Profile uninstalled') 'uninstall success message shown'
    Test-N13CiAssert ($u.Output -match 'AFTER_IEX_OK') 'iex session continued after uninstaller'
    Test-N13CiAssert (-not (Test-Path -LiteralPath $manifestPath)) 'manifest removed'
    Test-N13CiAssert (-not (Test-Path -LiteralPath (Join-Path $dest 'Modules'))) 'managed Modules directory removed'
    Test-N13CiAssert ((Get-Content -LiteralPath (Join-Path $dest 'user-unrelated.txt') -Raw).Trim() -eq 'keep-me') 'unrelated file preserved'
    Test-N13CiAssert ((Get-Content -LiteralPath (Join-Path $dest 'Microsoft.PowerShell_profile.ps1') -Raw) -match '# ci local edit') 'previous profile restored from backup'
    Test-N13CiAssert (@(Get-ChildItem -LiteralPath $bk -Directory -Filter 'uninstall-*').Count -eq 1) 'uninstall files backed up'

    Write-N13CiStep 'Testing reinstall after uninstall'
    $r4 = Invoke-N13CiIexChild -PwshPath $pwshPath -ScriptPath $installScript -Environment $installEnv -StripGit
    Test-N13CiAssert ($r4.ExitCode -eq 0) 'reinstall exit 0'
    Test-N13CiAssert (Test-Path -LiteralPath $manifestPath -PathType Leaf) 'manifest recreated after reinstall'
    Test-N13CiAssert ((Get-Content -LiteralPath (Join-Path $dest 'user-unrelated.txt') -Raw).Trim() -eq 'keep-me') 'unrelated file still preserved'

    $installLogs = @(Get-ChildItem -LiteralPath $logs -File -Filter 'install-*.log')
    $uninstallLogs = @(Get-ChildItem -LiteralPath $logs -File -Filter 'uninstall-*.log')
    Test-N13CiAssert ($installLogs.Count -ge 3) 'install logs written to private log root'
    Test-N13CiAssert ($uninstallLogs.Count -ge 1) 'uninstall log written to private log root'
    $allLogText = (@($installLogs + $uninstallLogs) | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw }) -join "`n"
    Test-N13CiAssert ($allLogText -notmatch [regex]::Escape($env:USERPROFILE)) 'logs do not contain raw user profile paths'

    if ($RequireCleanTree -and $git) {
        $dirtyAfter = (& $git.Source -C $repoRoot status --porcelain 2>$null | Out-String).Trim()
        Test-N13CiAssert ($dirtyAfter -eq $dirtyBefore) 'repository working tree unchanged by bootstrap test'
    }
    Write-Host ''
    Write-Host ("BOOTSTRAP CI PASS: commit {0}, version {1}" -f $sha.Substring(0, 7), $expectedVersion) -ForegroundColor Green
}
catch {
    Write-Host ''
    Write-Host ("BOOTSTRAP CI FAILED: {0}" -f $_.Exception.Message) -ForegroundColor Red
    exit 1
}
finally {
    Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
    if ($arc -and $arc.TempRoot -and $arc.TempRoot -ne $base) { Remove-Item -LiteralPath $arc.TempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
exit 0
