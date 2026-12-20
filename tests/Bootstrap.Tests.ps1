#Requires -Version 5.1
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'Bootstrap.Helpers.ps1')

$env:N13_INSTALLER_LIB_ONLY = '1'
try {
    . (Join-Path $repoRoot 'install.ps1')
    . (Join-Path $repoRoot 'uninstall.ps1')
}
finally {
    Remove-Item Env:N13_INSTALLER_LIB_ONLY -ErrorAction SilentlyContinue
}

function Test-N13BootstrapThrows {
    param([scriptblock]$Script)
    try { & $Script | Out-Null; return $false } catch { return $true }
}

function Get-N13TestPwshPath {
    if ($PSVersionTable.PSEdition -eq 'Core') {
        $candidate = Join-Path $PSHOME 'pwsh.exe'
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    $cmd = Get-Command pwsh.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    return ''
}

function Get-N13TestWindowsPowerShellPath {
    $candidate = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    return ''
}

function Invoke-N13TestIexInstall {
    param(
        [Parameter(Mandatory)][string]$InstallScript,
        [Parameter(Mandatory)][string]$ZipPath,
        [Parameter(Mandatory)][string]$Destination,
        [Parameter(Mandatory)][string]$BackupRoot,
        [Parameter(Mandatory)][string]$LogRoot,
        [switch]$StripGit
    )
    $pwshPath = Get-N13TestPwshPath
    if (-not $pwshPath) { throw 'pwsh.exe is required for this test.' }
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('$env:N13_INSTALL_LOCAL_ARCHIVE = ' + (ConvertTo-N13TestSingleQuoted $ZipPath))
    $lines.Add('$env:N13_INSTALL_DESTINATION = ' + (ConvertTo-N13TestSingleQuoted $Destination))
    $lines.Add('$env:N13_INSTALL_BACKUP_ROOT = ' + (ConvertTo-N13TestSingleQuoted $BackupRoot))
    $lines.Add('$env:N13_INSTALL_LOG_ROOT = ' + (ConvertTo-N13TestSingleQuoted $LogRoot))
    if (Test-N13TestNeedsOsOverride) { $lines.Add("`$env:N13_INSTALL_ALLOW_UNSUPPORTED_OS = '1'") }
    if ($StripGit) {
        $safePath = (Split-Path -Parent $pwshPath) + ';' + (Join-Path $env:SystemRoot 'System32')
        $lines.Add('$env:Path = ' + (ConvertTo-N13TestSingleQuoted $safePath))
        $lines.Add("if (Get-Command git.exe -ErrorAction SilentlyContinue) { throw 'git.exe unexpectedly found on PATH' }")
    }
    $lines.Add('$code = Get-Content -Raw -LiteralPath ' + (ConvertTo-N13TestSingleQuoted $InstallScript))
    $lines.Add('Invoke-Expression $code')
    $lines.Add("Write-Output 'AFTER_IEX_OK'")
    $lines.Add('if (-not (Test-Path -LiteralPath (Join-Path $env:N13_INSTALL_DESTINATION ''.n13-profile-manifest.json''))) { throw ''manifest missing after install'' }')
    return (Invoke-N13TestEncodedProcess -ExePath $pwshPath -CommandText ($lines -join "`n"))
}

Describe 'install bootstrap preflight and integrity helpers' {
    It 'detects supported Windows 10 22H2 / Windows 11 and rejects unsupported systems' {
        (Test-N13SupportedOs -OsInfo ([pscustomobject]@{ IsWindows = $true; ProductType = 1; Build = 19045 })).Supported | Should Be $true
        (Test-N13SupportedOs -OsInfo ([pscustomobject]@{ IsWindows = $true; ProductType = 1; Build = 26100 })).Supported | Should Be $true
        (Test-N13SupportedOs -OsInfo ([pscustomobject]@{ IsWindows = $true; ProductType = 1; Build = 28000 })).Supported | Should Be $true
        $old = Test-N13SupportedOs -OsInfo ([pscustomobject]@{ IsWindows = $true; ProductType = 1; Build = 19044 })
        $old.Supported | Should Be $false
        $old.Reason | Should Match 'Windows 10 22H2'
        $server = Test-N13SupportedOs -OsInfo ([pscustomobject]@{ IsWindows = $true; ProductType = 3; Build = 20348 })
        $server.Supported | Should Be $false
        $server.Reason | Should Match 'Windows 10 22H2 or Windows 11'
        $nonwin = Test-N13SupportedOs -OsInfo ([pscustomobject]@{ IsWindows = $false; ProductType = 0; Build = 0 })
        $nonwin.Supported | Should Be $false
    }

    It 'maps supported processor architectures and rejects 32-bit x86' {
        (ConvertFrom-N13ProcessorArchitecture -Value 'AMD64') | Should Be 'x64'
        (ConvertFrom-N13ProcessorArchitecture -Value 'ARM64') | Should Be 'arm64'
        (ConvertFrom-N13ProcessorArchitecture -Value 'x86') | Should Be ''
        (ConvertFrom-N13ProcessorArchitecture -Value '') | Should Be ''
    }

    It 'decides between current PowerShell 7, existing pwsh relaunch, portable install and loop protection' {
        (Test-N13PowerShellSuitable -Version '7.6.11' -Edition 'Core') | Should Be $true
        (Test-N13PowerShellSuitable -Version '7.2.0' -Edition 'Core') | Should Be $true
        (Test-N13PowerShellSuitable -Version '7.1.9' -Edition 'Core') | Should Be $false
        (Test-N13PowerShellSuitable -Version '5.1.28000.3779' -Edition 'Desktop') | Should Be $false
        (Test-N13PowerShellSuitable -Version '7.6.11' -Edition 'Desktop') | Should Be $false
        $found = [pscustomobject]@{ Version = '7.6.11'; Edition = 'Core' }
        (Get-N13PowerShellAction -CurrentVersion '7.6.11' -CurrentEdition 'Core' -FoundPowerShell $null -RelaunchGuard $false) | Should Be 'UseCurrent'
        (Get-N13PowerShellAction -CurrentVersion '5.1.28000.3779' -CurrentEdition 'Desktop' -FoundPowerShell $found -RelaunchGuard $false) | Should Be 'RelaunchFound'
        (Get-N13PowerShellAction -CurrentVersion '5.1.28000.3779' -CurrentEdition 'Desktop' -FoundPowerShell $null -RelaunchGuard $false) | Should Be 'InstallPortable'
        (Get-N13PowerShellAction -CurrentVersion '7.1.9' -CurrentEdition 'Core' -FoundPowerShell $found -RelaunchGuard $false) | Should Be 'RelaunchFound'
        (Get-N13PowerShellAction -CurrentVersion '5.1.28000.3779' -CurrentEdition 'Desktop' -FoundPowerShell $null -RelaunchGuard $true) | Should Be 'LoopError'
        (Get-N13PowerShellAction -CurrentVersion '7.6.11' -CurrentEdition 'Core' -FoundPowerShell $null -RelaunchGuard $true) | Should Be 'UseCurrent'
        (Test-N13ExecutionPolicyUsable -Policy 'Restricted') | Should Be $false
        (Test-N13ExecutionPolicyUsable -Policy 'AllSigned') | Should Be $false
        (Test-N13ExecutionPolicyUsable -Policy 'RemoteSigned') | Should Be $true
        (Test-N13ExecutionPolicyUsable -Policy 'Unrestricted') | Should Be $true
    }

    It 'selects only official PowerShell release assets and verifies the official checksum format' {
        $fake = [pscustomobject]@{
            tag_name   = 'v7.7.1'
            draft      = $false
            prerelease = $false
            url        = 'https://api.github.com/repos/PowerShell/PowerShell/releases/12345'
            html_url   = 'https://github.com/PowerShell/PowerShell/releases/tag/v7.7.1'
            assets     = @(
                [pscustomobject]@{ name = 'PowerShell-7.7.1-win-x64.zip'; size = 115465936; browser_download_url = 'https://github.com/PowerShell/PowerShell/releases/download/v7.7.1/PowerShell-7.7.1-win-x64.zip' },
                [pscustomobject]@{ name = 'PowerShell-7.7.1-win-arm64.zip'; size = 107954303; browser_download_url = 'https://github.com/PowerShell/PowerShell/releases/download/v7.7.1/PowerShell-7.7.1-win-arm64.zip' },
                [pscustomobject]@{ name = 'hashes.sha256'; size = 4708; browser_download_url = 'https://github.com/PowerShell/PowerShell/releases/download/v7.7.1/hashes.sha256' }
            )
        }
        $x64 = Select-N13PowerShellRelease -Release $fake -Architecture 'x64'
        $x64.Version | Should Be '7.7.1'
        $x64.ZipUrl | Should Be 'https://github.com/PowerShell/PowerShell/releases/download/v7.7.1/PowerShell-7.7.1-win-x64.zip'
        $x64.HashesUrl | Should Be 'https://github.com/PowerShell/PowerShell/releases/download/v7.7.1/hashes.sha256'
        (Select-N13PowerShellRelease -Release $fake -Architecture 'arm64').ZipName | Should Be 'PowerShell-7.7.1-win-arm64.zip'

        $tampered = [pscustomobject]@{
            tag_name = 'v7.7.1'; draft = $false; prerelease = $false
            url = $fake.url; html_url = $fake.html_url
            assets = @(
                [pscustomobject]@{ name = 'PowerShell-7.7.1-win-x64.zip'; size = 1; browser_download_url = 'https://evil.example/PowerShell-7.7.1-win-x64.zip' },
                $fake.assets[2]
            )
        }
        (Test-N13BootstrapThrows { Select-N13PowerShellRelease -Release $tampered -Architecture 'x64' }) | Should Be $true
        $noHash = [pscustomobject]@{ tag_name = 'v7.7.1'; draft = $false; prerelease = $false; url = $fake.url; html_url = $fake.html_url; assets = @($fake.assets[0]) }
        (Test-N13BootstrapThrows { Select-N13PowerShellRelease -Release $noHash -Architecture 'x64' }) | Should Be $true
        $noArm = [pscustomobject]@{ tag_name = 'v7.7.1'; draft = $false; prerelease = $false; url = $fake.url; html_url = $fake.html_url; assets = @($fake.assets[0], $fake.assets[2]) }
        (Test-N13BootstrapThrows { Select-N13PowerShellRelease -Release $noArm -Architecture 'arm64' }) | Should Be $true
        $pre = [pscustomobject]@{ tag_name = 'v7.7.1'; draft = $false; prerelease = $true; url = $fake.url; html_url = $fake.html_url; assets = $fake.assets }
        (Test-N13BootstrapThrows { Select-N13PowerShellRelease -Release $pre -Architecture 'x64' }) | Should Be $true
        $old = [pscustomobject]@{ tag_name = 'v7.1.0'; draft = $false; prerelease = $false; url = $fake.url; html_url = $fake.html_url; assets = $fake.assets }
        (Test-N13BootstrapThrows { Select-N13PowerShellRelease -Release $old -Architecture 'x64' }) | Should Be $true

        $hashText = "b0717912547d5ec7c1cf02ab61543fe1034ac6d1e91a4bba96d317cab5b9fe42 *PowerShell-7.7.1-win-arm64.zip`r`n" +
                    "8f4c3878c8da9a5a599c23294fd585ab3c4269a4ec140cf18b7904cdca132a48 *PowerShell-7.7.1-win-x64.zip`r`n"
        $utf16 = [byte[]](@(0xFF, 0xFE) + [Text.Encoding]::Unicode.GetBytes($hashText))
        (Get-N13ChecksumFromHashes -Bytes $utf16 -FileName 'PowerShell-7.7.1-win-x64.zip') | Should Be '8f4c3878c8da9a5a599c23294fd585ab3c4269a4ec140cf18b7904cdca132a48'
        $utf8 = [Text.Encoding]::UTF8.GetBytes($hashText)
        (Get-N13ChecksumFromHashes -Bytes $utf8 -FileName 'PowerShell-7.7.1-win-arm64.zip') | Should Be 'b0717912547d5ec7c1cf02ab61543fe1034ac6d1e91a4bba96d317cab5b9fe42'
        (Get-N13ChecksumFromHashes -Bytes $utf8 -FileName 'PowerShell-7.7.1-win-x86.zip') | Should BeNullOrEmpty

        $tmpDir = Join-Path $env:TEMP ('n13-hash-test-' + [guid]::NewGuid().ToString('N'))
        try {
            $null = New-Item -ItemType Directory -Path $tmpDir -Force
            $file = Join-Path $tmpDir 'sample.bin'
            Set-Content -LiteralPath $file -Value 'sample content' -NoNewline
            $realHash = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
            (Test-N13FileSha256 -Path $file -ExpectedHash $realHash) | Should Be $true
            (Test-N13FileSha256 -Path $file -ExpectedHash ('0' * 64)) | Should Be $false
        }
        finally { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'rejects unsafe archive paths, corrupt archives and incomplete project archives' {
        (Test-N13ArchivePathSafe -EntryName 'PowerShell-0123456789abcdef0123456789abcdef01234567/install.ps1') | Should Be $true
        (Test-N13ArchivePathSafe -EntryName 'PowerShell-0123456789abcdef0123456789abcdef01234567/../evil.ps1') | Should Be $false
        (Test-N13ArchivePathSafe -EntryName '/rooted.ps1') | Should Be $false
        (Test-N13ArchivePathSafe -EntryName 'C:\evil.ps1') | Should Be $false
        (Test-N13ArchivePathSafe -EntryName 'PowerShell-0123456789abcdef0123456789abcdef01234567/a:b') | Should Be $false

        $tmpDir = Join-Path $env:TEMP ('n13-archive-test-' + [guid]::NewGuid().ToString('N'))
        $arc = $null
        try {
            $null = New-Item -ItemType Directory -Path $tmpDir -Force
            $badZip = Join-Path $tmpDir 'bad.zip'
            [IO.File]::WriteAllText($badZip, 'this is not a zip archive')
            (Test-N13BootstrapThrows { Expand-N13ProjectArchive -ArchivePath $badZip -ExtractTo (Join-Path $tmpDir 'bad-out') -ExpectedSha '' }) | Should Be $true

            $incompleteZip = Join-Path $tmpDir 'incomplete.zip'
            $incompleteRoot = Join-Path $tmpDir 'incomplete-src'
            $null = New-Item -ItemType Directory -Path (Join-Path $incompleteRoot 'PowerShell-0123456789abcdef0123456789abcdef01234567') -Force
            Set-Content -LiteralPath (Join-Path $incompleteRoot 'PowerShell-0123456789abcdef0123456789abcdef01234567\README.md') -Value 'incomplete'
            Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
            [System.IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $incompleteRoot 'PowerShell-0123456789abcdef0123456789abcdef01234567'), $incompleteZip, [System.IO.Compression.CompressionLevel]::Optimal, $true)
            (Test-N13BootstrapThrows { Expand-N13ProjectArchive -ArchivePath $incompleteZip -ExtractTo (Join-Path $tmpDir 'incomplete-out') -ExpectedSha '' }) | Should Be $true

            $arc = New-N13TestProjectArchive -RepoRoot $repoRoot
            $good = Expand-N13ProjectArchive -ArchivePath $arc.ZipPath -ExtractTo (Join-Path $tmpDir 'good تست 空格 out') -ExpectedSha $arc.Sha
            $good.Sha | Should Be $arc.Sha
            $good.Version | Should Be ((Get-Content -LiteralPath (Join-Path $repoRoot 'VERSION') -Raw).Trim())
            (Test-Path -LiteralPath (Join-Path $good.Root 'Modules\N13.CDriveManager\N13.CDriveManager.psd1')) | Should Be $true
            (Test-N13BootstrapThrows { Expand-N13ProjectArchive -ArchivePath $arc.ZipPath -ExtractTo (Join-Path $tmpDir 'wrong-out') -ExpectedSha ('f' * 40) }) | Should Be $true
        }
        finally {
            if ($arc) { Remove-Item -LiteralPath $arc.TempRoot -Recurse -Force -ErrorAction SilentlyContinue }
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'validates PowerShell archives and rejects unusable downloaded binaries' {
        $tmpDir = Join-Path $env:TEMP ('n13-pszip-test-' + [guid]::NewGuid().ToString('N'))
        try {
            $null = New-Item -ItemType Directory -Path $tmpDir -Force
            Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
            $withPwsh = Join-Path $tmpDir 'with-pwsh'
            $null = New-Item -ItemType Directory -Path $withPwsh -Force
            Set-Content -LiteralPath (Join-Path $withPwsh 'pwsh.exe') -Value 'not-a-real-exe'
            $zipWith = Join-Path $tmpDir 'with.zip'
            [System.IO.Compression.ZipFile]::CreateFromDirectory($withPwsh, $zipWith, [System.IO.Compression.CompressionLevel]::Optimal, $false)
            $extracted = Expand-N13PowerShellZip -ZipPath $zipWith -StagingDir (Join-Path $tmpDir 'stage تست 空格')
            (Test-Path -LiteralPath $extracted -PathType Leaf) | Should Be $true
            (Get-N13PowerShellInfo -ExePath $extracted) | Should BeNullOrEmpty

            $withoutPwsh = Join-Path $tmpDir 'without-pwsh'
            $null = New-Item -ItemType Directory -Path $withoutPwsh -Force
            Set-Content -LiteralPath (Join-Path $withoutPwsh 'README.txt') -Value 'missing pwsh'
            $zipWithout = Join-Path $tmpDir 'without.zip'
            [System.IO.Compression.ZipFile]::CreateFromDirectory($withoutPwsh, $zipWithout, [System.IO.Compression.CompressionLevel]::Optimal, $false)
            (Test-N13BootstrapThrows { Expand-N13PowerShellZip -ZipPath $zipWithout -StagingDir (Join-Path $tmpDir 'stage2') }) | Should Be $true
        }
        finally { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'cleans partial files on download failure and reports a clear error' {
        $tmpDir = Join-Path $env:TEMP ('n13-dl-test-' + [guid]::NewGuid().ToString('N'))
        try {
            $null = New-Item -ItemType Directory -Path $tmpDir -Force
            $outFile = Join-Path $tmpDir 'download.zip'
            Set-Content -LiteralPath $outFile -Value 'stale'
            Set-Content -LiteralPath ($outFile + '.part') -Value 'partial stale'
            $failed = Test-N13BootstrapThrows { Invoke-N13Download -Uri 'http://127.0.0.1:1/unreachable.zip' -OutFile $outFile -MaxAttempts 1 -TimeoutSec 5 -DisplayName 'test archive' }
            $failed | Should Be $true
            (Test-Path -LiteralPath $outFile) | Should Be $false
            (Test-Path -LiteralPath ($outFile + '.part')) | Should Be $false
        }
        finally { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'reports only missing optional tools with install hints and resolves redirected Documents folders' {
        $none = Get-N13OptionalDependencyNotice -HasGit $false -HasWinRar $false
        $none | Should Match 'Git \(git shortcuts\)'
        $none | Should Match 'https://git-scm\.com/download/win'
        $none | Should Match 'WinRAR \(x archive extraction\)'
        $none | Should Match 'https://www\.win-rar\.com/'
        $none | Should Match 'core profile works without them'
        $onlyRar = Get-N13OptionalDependencyNotice -HasGit $true -HasWinRar $false
        $onlyRar | Should Match 'WinRAR'
        $onlyRar | Should Not Match 'Git \('
        (Get-N13OptionalDependencyNotice -HasGit $true -HasWinRar $true) | Should BeNullOrEmpty
        $noCode = Get-N13OptionalDependencyNotice -HasGit $true -HasWinRar $true -HasVsCode $false
        $noCode | Should Match 'VS Code \(vsc/vsf\)'
        $noCode | Should Match 'https://code\.visualstudio\.com/'
        (Get-N13ProfileDirectory -DocumentsPath 'C:\Users\example\OneDrive\Documents') | Should Be 'C:\Users\example\OneDrive\Documents\PowerShell'
        (Get-N13UninstallProfileDirectory -DocumentsPath 'D:\Redirected Docs') | Should Be 'D:\Redirected Docs\PowerShell'
    }

    It 'keeps public bootstrap scripts ASCII-only, auditable and free of machine-wide or execution-policy changes' {
        foreach ($name in 'install.ps1', 'uninstall.ps1') {
            $path = Join-Path $repoRoot $name
            $bytes = [IO.File]::ReadAllBytes($path)
            @($bytes | Where-Object { $_ -gt 127 }).Count | Should Be 0
            ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should Be $false
            $content = Get-Content -LiteralPath $path -Raw
            $content | Should Not Match 'Invoke-Expression'
            $content | Should Not Match '(?m)^\s*Set-ExecutionPolicy'
            $content | Should Not Match '-ExecutionPolicy\s+Bypass'
            $content | Should Not Match 'RunAs'
            $content | Should Not Match 'RunAsAdministrator'
            $content | Should Not Match "SetEnvironmentVariable\([^\)]*'Machine'"
            $content | Should Match 'SOHAYB-N13/PowerShell'
            $content | Should Match 'https://api\.github\.com'
            $content | Should Match 'https://github\.com/SOHAYB-N13/PowerShell/archive/'
        }
        $installSource = Get-Content -LiteralPath (Join-Path $repoRoot 'install.ps1') -Raw
        $installSource | Should Match 'https://github\.com/PowerShell/PowerShell/releases/download/'
        $installSource | Should Match 'hashes\.sha256'
    }
}

Describe 'one-command bootstrap end-to-end in isolated environments' {
    It 'installs via iex with spaces/non-ASCII paths, no Git, existing profile content, then uninstalls via iex confirmation' {
        $arc = New-N13TestProjectArchive -RepoRoot $repoRoot
        $base = Join-Path ([IO.Path]::GetTempPath()) ('n13 bootstrap تست 空格 ' + [guid]::NewGuid().ToString('N'))
        $dest = Join-Path $base 'profile folder'
        $bk = Join-Path $base 'backups'
        $logs = Join-Path $base 'logs'
        try {
            $null = New-Item -ItemType Directory -Path $dest -Force
            Set-Content -LiteralPath (Join-Path $dest 'Microsoft.PowerShell_profile.ps1') -Value '# original user profile'
            Set-Content -LiteralPath (Join-Path $dest 'unrelated.txt') -Value 'keep this file'
            $installScript = Join-Path $arc.ProjectRoot 'install.ps1'
            $uninstallScript = Join-Path $arc.ProjectRoot 'uninstall.ps1'
            $expectedVersion = (Get-Content -LiteralPath (Join-Path $repoRoot 'VERSION') -Raw).Trim()
            $r = Invoke-N13TestIexInstall -InstallScript $installScript -ZipPath $arc.ZipPath -Destination $dest -BackupRoot $bk -LogRoot $logs -StripGit
            $r.ExitCode | Should Be 0
            $r.Output | Should Match 'N13 PowerShell Profile is installed'
            $r.Output | Should Match ('Profile version : ' + [regex]::Escape($expectedVersion))
            $r.Output | Should Match 'Install folder'
            $r.Output | Should Match 'Open a new PowerShell 7 terminal'
            $r.Output | Should Match 'Confirm it works by running:  qa'
            $r.Output | Should Match 'Update \(same command\)'
            $r.Output | Should Match 'uninstall\.ps1 \| iex'
            $r.Output | Should Match 'AFTER_IEX_OK'
            $r.Output | Should Match 'Optional tools not found: Git \(git shortcuts\)'
            if (-not (Test-N13WinRarPresent)) { $r.Output | Should Match 'WinRAR \(x archive extraction\)' }

            $manifestPath = Join-Path $dest '.n13-profile-manifest.json'
            (Test-Path -LiteralPath $manifestPath -PathType Leaf) | Should Be $true
            $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
            $manifest.version | Should Be ((Get-Content -LiteralPath (Join-Path $repoRoot 'VERSION') -Raw).Trim())
            $manifest.sourceCommit | Should Be $arc.Sha
            (@($manifest.files.PSObject.Properties).Count -gt 50) | Should Be $true
            (Get-Content -LiteralPath (Join-Path $dest 'unrelated.txt') -Raw).Trim() | Should Be 'keep this file'
            $srcHash = (Get-FileHash -LiteralPath (Join-Path $arc.ProjectRoot 'Microsoft.PowerShell_profile.ps1') -Algorithm SHA256).Hash
            (Get-FileHash -LiteralPath (Join-Path $dest 'Microsoft.PowerShell_profile.ps1') -Algorithm SHA256).Hash | Should Be $srcHash
            $pre = @(Get-ChildItem -LiteralPath $bk -Directory -Filter 'pre-install-*')
            $pre.Count | Should Be 1
            (Test-Path -LiteralPath (Join-Path $pre[0].FullName 'Microsoft.PowerShell_profile.ps1')) | Should Be $true

            $load = Invoke-N13TestEncodedProcess -ExePath (Get-N13TestPwshPath) -CommandText (
                "`$env:PSModulePath = " + (ConvertTo-N13TestSingleQuoted (Join-Path $dest 'Modules')) + " + [IO.Path]::PathSeparator + `$env:PSModulePath; " +
                ". " + (ConvertTo-N13TestSingleQuoted (Join-Path $dest 'Microsoft.PowerShell_profile.ps1')) + " *> `$null; " +
                "`$Error.Clear(); `$missing = @('qa','get-largest','Clear-CDriveSpace','apps','run-timer','backup-profile','netreset') | Where-Object { -not (Get-Command `$_ -ErrorAction SilentlyContinue) }; " +
                "if (`$Error.Count -gt 0 -or `$missing.Count -gt 0) { throw ('profile load failed: errors=' + `$Error.Count + ' missing=' + (`$missing -join ',')) }; Write-Output 'PROFILE_LOAD_OK'"
            )
            $load.ExitCode | Should Be 0
            $load.Output | Should Match 'PROFILE_LOAD_OK'

            $installLogs = @(Get-ChildItem -LiteralPath $logs -File -Filter 'install-*.log')
            $installLogs.Count | Should Be 1
            $logText = Get-Content -LiteralPath $installLogs[0].FullName -Raw
            $logText | Should Match ([regex]::Escape($arc.Sha))
            $logText | Should Match 'Installation completed'
            $logText | Should Not Match ([regex]::Escape($env:USERPROFILE))

            $uLines = New-Object System.Collections.Generic.List[string]
            $uLines.Add('$env:N13_UNINSTALL_DESTINATION = ' + (ConvertTo-N13TestSingleQuoted $dest))
            $uLines.Add('$env:N13_UNINSTALL_BACKUP_ROOT = ' + (ConvertTo-N13TestSingleQuoted $bk))
            $uLines.Add('$env:N13_UNINSTALL_LOG_ROOT = ' + (ConvertTo-N13TestSingleQuoted $logs))
            $uLines.Add('$env:N13_UNINSTALL_LOCAL_ARCHIVE = ' + (ConvertTo-N13TestSingleQuoted $arc.ZipPath))
            $uLines.Add('$code = Get-Content -Raw -LiteralPath ' + (ConvertTo-N13TestSingleQuoted $uninstallScript))
            $uLines.Add('Invoke-Expression $code')
            $uLines.Add("Write-Output 'AFTER_UNINSTALL_IEX'")
            $uLines.Add('if (Test-Path -LiteralPath (Join-Path $env:N13_UNINSTALL_DESTINATION ''.n13-profile-manifest.json'')) { throw ''manifest still present after uninstall'' }')
            $uCmd = $uLines -join "`n"
            $u = Invoke-N13TestEncodedProcess -ExePath (Get-N13TestPwshPath) -CommandText $uCmd -InputText "UNINSTALL`n" -HasInput
            $u.ExitCode | Should Be 0
            $u.Output | Should Match 'N13 PowerShell Profile uninstalled'
            $u.Output | Should Match 'AFTER_UNINSTALL_IEX'
            $u.Output | Should Match 'PowerShell 7 and %LOCALAPPDATA%\\N13\\PowerShellPrivate were not removed'
            (Test-Path -LiteralPath $manifestPath) | Should Be $false
            (Test-Path -LiteralPath (Join-Path $dest 'Modules')) | Should Be $false
            (Get-Content -LiteralPath (Join-Path $dest 'Microsoft.PowerShell_profile.ps1') -Raw).Trim() | Should Be '# original user profile'
            (Get-Content -LiteralPath (Join-Path $dest 'unrelated.txt') -Raw).Trim() | Should Be 'keep this file'
            @(Get-ChildItem -LiteralPath $bk -Directory -Filter 'uninstall-*').Count | Should Be 1
            @(Get-ChildItem -LiteralPath $logs -File -Filter 'uninstall-*.log').Count | Should Be 1
        }
        finally {
            Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $arc.TempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'is idempotent, backs up local edits on update, cancels uninstall without confirmation, uninstalls safely and reinstalls' {
        $arc = New-N13TestProjectArchive -RepoRoot $repoRoot
        $base = Join-Path ([IO.Path]::GetTempPath()) ('n13 lifecycle ' + [guid]::NewGuid().ToString('N'))
        $dest = Join-Path $base 'profile'
        $bk = Join-Path $base 'backups'
        $logs = Join-Path $base 'logs'
        $pwshPath = Get-N13TestPwshPath
        try {
            $null = New-Item -ItemType Directory -Path $dest -Force
            Set-Content -LiteralPath (Join-Path $dest 'Microsoft.PowerShell_profile.ps1') -Value '# original user profile'
            Set-Content -LiteralPath (Join-Path $dest 'unrelated-notes.txt') -Value 'user notes'
            $serverArg = @()
            if (Test-N13TestNeedsOsOverride) { $serverArg = @('-AllowUnsupportedOS') }
            $installScript = Join-Path $arc.ProjectRoot 'install.ps1'
            $uninstallScript = Join-Path $arc.ProjectRoot 'uninstall.ps1'
            $baseInstallArgs = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $installScript, '-LocalArchive', $arc.ZipPath, '-Destination', $dest, '-BackupRoot', $bk, '-LogRoot', $logs) + $serverArg

            $r1 = Invoke-N13TestProcess -ExePath $pwshPath -Arguments $baseInstallArgs
            $r1.ExitCode | Should Be 0
            @(Get-ChildItem -LiteralPath $bk -Directory -Filter 'pre-install-*').Count | Should Be 1

            $r2 = Invoke-N13TestProcess -ExePath $pwshPath -Arguments $baseInstallArgs
            $r2.ExitCode | Should Be 0
            $r2.Output | Should Not Match 'Previous files'
            @(Get-ChildItem -LiteralPath $bk -Directory -Filter 'pre-install-*').Count | Should Be 1

            Add-Content -LiteralPath (Join-Path $dest 'Microsoft.PowerShell_profile.ps1') -Value '# local edit'
            Set-Content -LiteralPath (Join-Path $dest 'user-custom.ps1') -Value '# unrelated custom script'
            $r3 = Invoke-N13TestProcess -ExePath $pwshPath -Arguments $baseInstallArgs
            $r3.ExitCode | Should Be 0
            $r3.Output | Should Match 'Previous files'
            @(Get-ChildItem -LiteralPath $bk -Directory -Filter 'pre-install-*').Count | Should Be 2
            $srcHash = (Get-FileHash -LiteralPath (Join-Path $arc.ProjectRoot 'Microsoft.PowerShell_profile.ps1') -Algorithm SHA256).Hash
            (Get-FileHash -LiteralPath (Join-Path $dest 'Microsoft.PowerShell_profile.ps1') -Algorithm SHA256).Hash | Should Be $srcHash
            (Get-Content -LiteralPath (Join-Path $dest 'user-custom.ps1') -Raw).Trim() | Should Be '# unrelated custom script'

            $cancel = Invoke-N13TestProcess -ExePath $pwshPath -Arguments @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $uninstallScript, '-Destination', $dest, '-BackupRoot', $bk, '-LogRoot', $logs) -InputText "`n" -HasInput
            $cancel.ExitCode | Should Be 0
            $cancel.Output | Should Match 'Uninstall cancelled'
            (Test-Path -LiteralPath (Join-Path $dest '.n13-profile-manifest.json')) | Should Be $true

            $u = Invoke-N13TestProcess -ExePath $pwshPath -Arguments @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $uninstallScript, '-Destination', $dest, '-BackupRoot', $bk, '-LogRoot', $logs) -InputText "UNINSTALL`n" -HasInput
            $u.ExitCode | Should Be 0
            $u.Output | Should Match 'N13 PowerShell Profile uninstalled'
            (Test-Path -LiteralPath (Join-Path $dest '.n13-profile-manifest.json')) | Should Be $false
            (Test-Path -LiteralPath (Join-Path $dest 'Modules')) | Should Be $false
            (Get-Content -LiteralPath (Join-Path $dest 'unrelated-notes.txt') -Raw).Trim() | Should Be 'user notes'
            (Test-Path -LiteralPath (Join-Path $dest 'user-custom.ps1')) | Should Be $true
            (Get-Content -LiteralPath (Join-Path $dest 'Microsoft.PowerShell_profile.ps1') -Raw) | Should Match '# local edit'
            @(Get-ChildItem -LiteralPath $bk -Directory -Filter 'uninstall-*').Count | Should Be 1

            $r4 = Invoke-N13TestProcess -ExePath $pwshPath -Arguments $baseInstallArgs
            $r4.ExitCode | Should Be 0
            $r4.Output | Should Match 'N13 PowerShell Profile is installed'
            (Test-Path -LiteralPath (Join-Path $dest '.n13-profile-manifest.json')) | Should Be $true
            (Get-Content -LiteralPath (Join-Path $dest 'unrelated-notes.txt') -Raw).Trim() | Should Be 'user notes'
        }
        finally {
            Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $arc.TempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'relaunches from Windows PowerShell 5.1 into PowerShell 7 and completes the installation' -Skip:([string]::IsNullOrEmpty((Get-N13TestPwshPath)) -or [string]::IsNullOrEmpty((Get-N13TestWindowsPowerShellPath))) {
        $arc = New-N13TestProjectArchive -RepoRoot $repoRoot
        $base = Join-Path ([IO.Path]::GetTempPath()) ('n13 ps51 launch ' + [guid]::NewGuid().ToString('N'))
        $dest = Join-Path $base 'profile folder'
        $bk = Join-Path $base 'backups'
        $logs = Join-Path $base 'logs'
        try {
            $argsList = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $arc.ProjectRoot 'install.ps1'), '-LocalArchive', $arc.ZipPath, '-Destination', $dest, '-BackupRoot', $bk, '-LogRoot', $logs)
            if (Test-N13TestNeedsOsOverride) { $argsList += '-AllowUnsupportedOS' }
            $r = Invoke-N13TestProcess -ExePath (Get-N13TestWindowsPowerShellPath) -Arguments $argsList
            $r.ExitCode | Should Be 0
            $r.Output | Should Match 'PowerShell 5\.1[^\r\n]*\(Desktop\)'
            $r.Output | Should Match 'Relaunching the installer with PowerShell 7'
            $r.Output | Should Match 'You started from Windows PowerShell 5\.1'
            $r.Output | Should Match 'N13 PowerShell Profile is installed'
            $manifest = Get-Content -LiteralPath (Join-Path $dest '.n13-profile-manifest.json') -Raw | ConvertFrom-Json
            $manifest.version | Should Be ((Get-Content -LiteralPath (Join-Path $repoRoot 'VERSION') -Raw).Trim())
            (Test-Path -LiteralPath (Join-Path $dest 'Modules\N13.CDriveManager\N13.CDriveManager.psd1')) | Should Be $true
        }
        finally {
            Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $arc.TempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'stops safely on corrupt or incomplete archives without touching the destination' {
        $base = Join-Path ([IO.Path]::GetTempPath()) ('n13 badarchive ' + [guid]::NewGuid().ToString('N'))
        $dest = Join-Path $base 'profile'
        $bk = Join-Path $base 'backups'
        $logs = Join-Path $base 'logs'
        $pwshPath = Get-N13TestPwshPath
        try {
            $null = New-Item -ItemType Directory -Path $dest -Force
            Set-Content -LiteralPath (Join-Path $dest 'unrelated.txt') -Value 'safe'
            $badZip = Join-Path $base 'corrupt.zip'
            [IO.File]::WriteAllText($badZip, 'not a zip file')
            $osArgs = @()
            if (Test-N13TestNeedsOsOverride) { $osArgs = @('-AllowUnsupportedOS') }
            $argsBad = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $repoRoot 'install.ps1'), '-LocalArchive', $badZip, '-Destination', $dest, '-BackupRoot', $bk, '-LogRoot', $logs) + $osArgs
            $incompleteZip = Join-Path $base 'incomplete.zip'
            $incRoot = Join-Path $base 'inc-src'
            $fakeSha = '0123456789abcdef0123456789abcdef01234567'
            $null = New-Item -ItemType Directory -Path (Join-Path $incRoot "PowerShell-$fakeSha") -Force
            Set-Content -LiteralPath (Join-Path $incRoot "PowerShell-$fakeSha\README.md") -Value 'incomplete'
            Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
            [System.IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $incRoot "PowerShell-$fakeSha"), $incompleteZip, [System.IO.Compression.CompressionLevel]::Optimal, $true)
            $argsIncomplete = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $repoRoot 'install.ps1'), '-LocalArchive', $incompleteZip, '-Destination', $dest, '-BackupRoot', $bk, '-LogRoot', $logs) + $osArgs

            $r1 = Invoke-N13TestProcess -ExePath $pwshPath -Arguments $argsBad
            $r1.ExitCode | Should Not Be 0
            $r1.Output | Should Match 'Installation failed'
            $r1.Output | Should Match 'corrupt or malformed|corrupt or unreadable'
            (Test-Path -LiteralPath (Join-Path $dest '.n13-profile-manifest.json')) | Should Be $false
            (Test-Path -LiteralPath (Join-Path $dest 'Modules')) | Should Be $false
            (Get-Content -LiteralPath (Join-Path $dest 'unrelated.txt') -Raw).Trim() | Should Be 'safe'

            $r2 = Invoke-N13TestProcess -ExePath $pwshPath -Arguments $argsIncomplete
            $r2.ExitCode | Should Not Be 0
            $r2.Output | Should Match 'Installation failed'
            $r2.Output | Should Match 'incomplete or malformed'
            (Test-Path -LiteralPath (Join-Path $dest '.n13-profile-manifest.json')) | Should Be $false
            @(Get-ChildItem -LiteralPath $logs -File -Filter 'install-*.log').Count | Should BeGreaterThan 1
        }
        finally { Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
