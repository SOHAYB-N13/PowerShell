#Requires -Version 5.1
$repoRoot = Split-Path -Parent $PSScriptRoot

function Test-N13InstallThrows {
    param([scriptblock]$Script)
    try { & $Script | Out-Null; return $false } catch { return $true }
}

Describe 'Install-Profile and Uninstall-Profile (isolated temp destination)' {
    It 'installs, is idempotent, backs up changed files, and uninstall restores without touching unrelated data' {
        $dest = Join-Path $env:TEMP ("n13-install-test-{0}" -f [guid]::NewGuid().ToString('N'))
        $bkRoot = Join-Path $dest '_test_backups'
        $install = Join-Path $repoRoot 'tools\Install-Profile.ps1'
        $uninstall = Join-Path $repoRoot 'tools\Uninstall-Profile.ps1'
        try {
            New-Item -ItemType Directory -Path $dest -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $dest 'Microsoft.PowerShell_profile.ps1') -Value '# existing user profile'
            New-Item -ItemType Directory -Path (Join-Path $dest 'UninstallAudit') -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $dest 'UninstallAudit\keep.txt') -Value 'do-not-touch'
            Set-Content -LiteralPath (Join-Path $dest 'user-owned.txt') -Value 'mine'

            $r1 = & $install -Destination $dest -BackupRoot $bkRoot -Confirm:$false
            ($r1.TotalFiles -gt 30) | Should Be $true
            ($r1.Updated -gt 30) | Should Be $true
            $r1.BackedUp | Should Be 1
            (Test-Path -LiteralPath (Join-Path $dest '.n13-profile-manifest.json')) | Should Be $true
            (Test-Path -LiteralPath (Join-Path $dest 'Modules\N13.CDriveManager\N13.CDriveManager.psd1')) | Should Be $true
            (Test-Path -LiteralPath (Join-Path $dest 'Modules\N13.AppUninstaller\N13.AppUninstaller.psd1')) | Should Be $true
            (Test-Path -LiteralPath (Join-Path $dest 'Modules\AppUninstaller\00-core.ps1')) | Should Be $true
            $srcHash = (Get-FileHash -LiteralPath (Join-Path $repoRoot 'Microsoft.PowerShell_profile.ps1')).Hash
            (Get-FileHash -LiteralPath (Join-Path $dest 'Microsoft.PowerShell_profile.ps1')).Hash | Should Be $srcHash

            # Second run: no changes, no new backup.
            $r2 = & $install -Destination $dest -BackupRoot $bkRoot -Confirm:$false
            $r2.Updated | Should Be 0
            $r2.BackedUp | Should Be 0

            # Modify an installed file, re-run: backed up and restored to source version.
            Add-Content -LiteralPath (Join-Path $dest 'Microsoft.PowerShell_profile.ps1') -Value '# local edit'
            $r3 = & $install -Destination $dest -BackupRoot $bkRoot -Confirm:$false
            $r3.Updated | Should Be 1
            $r3.BackedUp | Should Be 1
            (Get-FileHash -LiteralPath (Join-Path $dest 'Microsoft.PowerShell_profile.ps1')).Hash | Should Be $srcHash

            # Uninstall: manifest files moved to backup, pre-install modified profile restored, unrelated data untouched.
            $u = & $uninstall -Destination $dest -BackupRoot $bkRoot -Confirm:$false
            ($u.MovedToBackup -gt 30) | Should Be $true
            (Test-Path -LiteralPath (Join-Path $dest '.n13-profile-manifest.json')) | Should Be $false
            (Test-Path -LiteralPath (Join-Path $dest 'Modules\N13.CDriveManager\N13.CDriveManager.psd1')) | Should Be $false
            (Test-Path -LiteralPath (Join-Path $dest 'UninstallAudit\keep.txt')) | Should Be $true
            (Test-Path -LiteralPath (Join-Path $dest 'user-owned.txt')) | Should Be $true
            (Test-Path -LiteralPath (Join-Path $dest 'Microsoft.PowerShell_profile.ps1')) | Should Be $true
            (Get-Content -LiteralPath (Join-Path $dest 'Microsoft.PowerShell_profile.ps1') -Raw) | Should Match '# local edit'
            ($u.BackupRoot.Length -gt 0 -and (Test-Path -LiteralPath $u.BackupRoot)) | Should Be $true
        }
        finally {
            Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'uninstall refuses unsafe paths in the manifest and leaves files untouched' {
        $dest = Join-Path $env:TEMP ("n13-install-unsafe-{0}" -f [guid]::NewGuid().ToString('N'))
        $bkRoot = Join-Path $dest '_test_backups'
        $uninstall = Join-Path $repoRoot 'tools\Uninstall-Profile.ps1'
        $outside = Join-Path (Split-Path -Parent $dest) ("n13-outside-{0}.txt" -f [guid]::NewGuid().ToString('N'))
        try {
            New-Item -ItemType Directory -Path $dest -Force | Out-Null
            Set-Content -LiteralPath $outside -Value 'keep me'
            $manifest = [ordered]@{
                name = 'N13.PowerShellProfile'; version = '3.1.2'; installedAt = (Get-Date).ToString('o'); destination = $dest
                files = [ordered]@{ '..\..\outside.txt' = 'ABC'; 'Microsoft.PowerShell_profile.ps1' = 'DEF' }
            }
            $manifest | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $dest '.n13-profile-manifest.json') -Encoding UTF8
            $threw = Test-N13InstallThrows { & $uninstall -Destination $dest -BackupRoot $bkRoot -Confirm:$false -ErrorAction Stop }
            $threw | Should Be $true
            (Test-Path -LiteralPath $outside) | Should Be $true
            (Test-Path -LiteralPath (Join-Path $dest '.n13-profile-manifest.json')) | Should Be $true
        }
        finally {
            Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $outside -Force -ErrorAction SilentlyContinue
        }
    }

    It 'records the project VERSION and SourceCommit and rolls back copied files when profile load verification fails' {
        $root = Join-Path $env:TEMP ("n13-install-txn-{0}" -f [guid]::NewGuid().ToString('N'))
        $dest = Join-Path $root 'profile'
        $dest2 = Join-Path $root 'profile-rollback'
        $bkRoot = Join-Path $root 'backups'
        $fakeBin = Join-Path $root 'fakebin'
        $install = Join-Path $repoRoot 'tools\Install-Profile.ps1'
        $expectedVersion = (Get-Content -LiteralPath (Join-Path $repoRoot 'VERSION') -Raw).Trim()
        $sha = '0123456789abcdef0123456789abcdef01234567'
        try {
            $null = New-Item -ItemType Directory -Path $dest -Force
            $r = & $install -Destination $dest -BackupRoot $bkRoot -Source $repoRoot -SourceCommit $sha -Confirm:$false
            $r.Version | Should Be $expectedVersion
            $m = Get-Content -LiteralPath (Join-Path $dest '.n13-profile-manifest.json') -Raw | ConvertFrom-Json
            $m.version | Should Be $expectedVersion
            $m.sourceCommit | Should Be $sha
            $m.files.PSObject.Properties['Modules\elevation.ps1'] | Should Not BeNullOrEmpty

            $null = New-Item -ItemType Directory -Path $dest2 -Force
            $null = New-Item -ItemType Directory -Path $fakeBin -Force
            Set-Content -LiteralPath (Join-Path $dest2 'Microsoft.PowerShell_profile.ps1') -Value '# keep my original profile'
            Set-Content -LiteralPath (Join-Path $dest2 'user-owned.txt') -Value 'mine'
            Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\cmd.exe') -Destination (Join-Path $fakeBin 'pwsh.exe') -Force
            $oldPath = $env:Path
            try {
                $env:Path = $fakeBin + ';' + $oldPath
                $threw = Test-N13InstallThrows { & $install -Destination $dest2 -BackupRoot $bkRoot -Source $repoRoot -Confirm:$false -ErrorAction Stop }
                $threw | Should Be $true
            }
            finally { $env:Path = $oldPath }
            (Get-Content -LiteralPath (Join-Path $dest2 'Microsoft.PowerShell_profile.ps1') -Raw).Trim() | Should Be '# keep my original profile'
            (Get-Content -LiteralPath (Join-Path $dest2 'user-owned.txt') -Raw).Trim() | Should Be 'mine'
            (Test-Path -LiteralPath (Join-Path $dest2 '.n13-profile-manifest.json')) | Should Be $false
            (Test-Path -LiteralPath (Join-Path $dest2 'Modules')) | Should Be $false
        }
        finally {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
