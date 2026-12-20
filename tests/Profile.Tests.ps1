#Requires -Version 5.1
$repoRoot = Split-Path -Parent $PSScriptRoot

Describe 'profile reload and prompt' {
    It 'reload publishes new functions and aliases to the global scope' {
        . (Join-Path $repoRoot 'Modules\profile.ps1')
        $tmp = Join-Path $env:TEMP ("n13-reload-test-{0}.ps1" -f [guid]::NewGuid().ToString('N'))
        try {
            Set-Content -LiteralPath $tmp -Encoding UTF8 -Value @'
function Test-N13ReloadMarker { 'v2-reloaded' }
Set-Alias -Name Test-N13ReloadAlias -Value Test-N13ReloadMarker
'@
            function global:Test-N13ReloadMarker { 'v1-old' }
            $null = reload -Path $tmp 6>$null
            (Test-N13ReloadMarker) | Should Be 'v2-reloaded'
            $alias = Get-Alias -Name Test-N13ReloadAlias -ErrorAction SilentlyContinue
            $alias | Should Not BeNullOrEmpty
            $alias.Definition | Should Be 'Test-N13ReloadMarker'
        }
        finally {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            Remove-Item -Path Function:\global:Test-N13ReloadMarker -ErrorAction SilentlyContinue
            Remove-Item -Path Alias:\global:Test-N13ReloadAlias -ErrorAction SilentlyContinue
            Remove-Item -Path Function:\global:reload -ErrorAction SilentlyContinue
        }
    }

    It 'prompt preserves the user exit code outside a git repository and does not show git failure 128' {
        . (Join-Path $repoRoot 'Modules\console.ps1')
        $tmp = Join-Path $env:TEMP ("n13-prompt-norepo-{0}" -f [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        try {
            Push-Location -LiteralPath $tmp
            $global:LASTEXITCODE = 7
            $out = (prompt 6>&1 | Out-String)
            $global:LASTEXITCODE | Should Be 7
            $out | Should Not Match '\[[^\]]*128[^\]]*\]'
            $out | Should Match '\[[^\]]*7[^\]]*\]'
        }
        finally {
            Pop-Location
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'prompt shows and preserves a real failure exit code inside a git repository' {
        if (-not (Get-Command git -ErrorAction SilentlyContinue)) { return }
        . (Join-Path $repoRoot 'Modules\console.ps1')
        $tmp = Join-Path $env:TEMP ("n13-prompt-repo-{0}" -f [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        try {
            Push-Location -LiteralPath $tmp
            & git init --quiet 2>$null | Out-Null
            $global:LASTEXITCODE = 9
            $out = (prompt 6>&1 | Out-String)
            $global:LASTEXITCODE | Should Be 9
            $out | Should Match '9'
        }
        finally {
            Pop-Location
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'merges $PSDefaultParameterValues instead of overwriting existing entries' {
        $saved = $global:PSDefaultParameterValues
        try {
            $global:PSDefaultParameterValues = @{ 'Get-ChildItem:Force' = $true }
            if ($global:PSDefaultParameterValues.ContainsKey('Out-File:Encoding')) {
                $global:PSDefaultParameterValues.Remove('Out-File:Encoding')
            }
            . (Join-Path $repoRoot 'Modules\console.ps1')
            $global:PSDefaultParameterValues['Get-ChildItem:Force'] | Should Be $true
            $global:PSDefaultParameterValues.ContainsKey('Out-File:Encoding') | Should Be $true
        }
        finally { $global:PSDefaultParameterValues = $saved }
    }
}

Describe 'complete profile backup and restore' {
    It 'backs up profile + runtime modules with verified manifest, supports WhatIf, and restores safely' {
        . (Join-Path $repoRoot 'Modules\profile.ps1')
        $tmp = Join-Path $env:TEMP ("n13-profile-backup-{0}" -f [guid]::NewGuid().ToString('N'))
        $bkRoot = Join-Path $tmp 'Backups\profile-backups'
        try {
            New-Item -ItemType Directory -Path (Join-Path $tmp 'Modules\N13.CDriveManager') -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $tmp 'Microsoft.PowerShell_profile.ps1') -Value '# profile v1'
            Set-Content -LiteralPath (Join-Path $tmp 'Modules\console.ps1') -Value '# console v1'
            Set-Content -LiteralPath (Join-Path $tmp 'Modules\files.ps1') -Value '# files v1'
            Set-Content -LiteralPath (Join-Path $tmp 'Modules\N13.CDriveManager\N13.CDriveManager.psd1') -Value '# module v1'
            $profilePath = Join-Path $tmp 'Microsoft.PowerShell_profile.ps1'

            $null = backup-profile -ProfilePath $profilePath -BackupRoot $bkRoot -WhatIf 6>$null
            (Test-Path -LiteralPath $bkRoot) | Should Be $false

            $result = backup-profile -ProfilePath $profilePath -BackupRoot $bkRoot -Confirm:$false 6>$null
            $result.FileCount | Should Be 4
            (Test-Path -LiteralPath $result.Manifest) | Should Be $true
            (Test-Path -LiteralPath (Join-Path $result.BackupDir 'Modules\N13.CDriveManager\N13.CDriveManager.psd1')) | Should Be $true
            $manifest = Get-Content -LiteralPath $result.Manifest -Raw | ConvertFrom-Json
            $manifest.Files.'Microsoft.PowerShell_profile.ps1' | Should Be (Get-FileHash -LiteralPath $profilePath -Algorithm SHA256).Hash

            # Modify files, restore from backup and verify integrity + pre-restore backup of replaced files.
            Set-Content -LiteralPath $profilePath -Value '# profile v2-edited'
            Set-Content -LiteralPath (Join-Path $tmp 'Modules\console.ps1') -Value '# console v2-edited'
            $restore = Restore-ProfileBackup -BackupPath $result.BackupDir -Destination $tmp -Confirm:$false 6>$null
            $restore.Restored | Should Be 4
            (Get-Content -LiteralPath $profilePath -Raw) | Should Match '# profile v1'
            (Get-Content -LiteralPath (Join-Path $tmp 'Modules\console.ps1') -Raw) | Should Match '# console v1'
            (Test-Path -LiteralPath (Join-Path $restore.PreRestoreBackup 'Microsoft.PowerShell_profile.ps1')) | Should Be $true
            (Get-Content -LiteralPath (Join-Path $restore.PreRestoreBackup 'Microsoft.PowerShell_profile.ps1') -Raw) | Should Match 'v2-edited'

            # Tampered backup is rejected before touching destination.
            Set-Content -LiteralPath (Join-Path $result.BackupDir 'Modules\console.ps1') -Value '# tampered backup'
            $threw = $false
            try { $null = Restore-ProfileBackup -BackupPath $result.BackupDir -Destination $tmp -Confirm:$false -ErrorAction Stop 6>$null } catch { $threw = $true }
            $threw | Should Be $true
            (Get-Content -LiteralPath $profilePath -Raw) | Should Match '# profile v1'
        }
        finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
