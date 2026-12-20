#Requires -Version 5.1
$repoRoot = Split-Path -Parent $PSScriptRoot

Describe 'lazy module loading' {
    It 'N13.CDriveManager is not loaded at import; its commands are proxies that load it on first use' {
        if (Get-Module N13.CDriveManager) { Remove-Module N13.CDriveManager -Force -ErrorAction SilentlyContinue }
        . (Join-Path $repoRoot 'Modules\cleanup.ps1')
        [bool](Get-Module N13.CDriveManager) | Should Be $false
        foreach ($name in 'Clear-CDriveSpace', 'Get-N13CDriveInfo', 'Get-N13CleanupCandidate', 'Show-N13Report', 'Clean-UserTemp') {
            [bool](Get-Command $name -ErrorAction SilentlyContinue) | Should Be $true
        }
        $info = Get-N13CDriveInfo
        ($info.TotalBytes -gt 0) | Should Be $true
        [bool](Get-Module N13.CDriveManager) | Should Be $true
        (Get-Command Clear-CDriveSpace).Parameters.ContainsKey('WhatIf') | Should Be $true
    }

    It 'admin.ps1 does not dot-source the AppUninstaller engine at load' {
        $before = @(Get-Module N13.AppUninstaller).Count
        . (Join-Path $repoRoot 'Modules\admin.ps1')
        [bool](Get-Command sudo -ErrorAction SilentlyContinue) | Should Be $true
        [bool](Get-Command sudo-admin -ErrorAction SilentlyContinue) | Should Be $true
        if ($before -eq 0) { [bool](Get-Module N13.AppUninstaller) | Should Be $false }
    }
}

if ($PSVersionTable.PSEdition -eq 'Core') {
    Describe 'profile startup behavior' {
        It 'non-interactive pwsh starts without banner output or errors' {
            $out = (& pwsh -NoLogo -Command 'exit' 2>&1 | Out-String)
            $out.Trim() | Should Be ''
            $out | Should Not Match 'HI MY NAME'
        }
        It 'fresh profile does not eagerly load heavy modules' {
            $out = (& pwsh -NoLogo -Command '((Get-Module N13.CDriveManager,N13.AppUninstaller,PSReadLine | Measure-Object).Count)' 2>$null | Out-String).Trim()
            $out | Should Be '0'
        }
        It 'fresh profile exposes lazy commands and appdetails auto-loads' {
            $out = (& pwsh -NoLogo -Command '$Error.Clear(); (Get-Command apps).CommandType; (Get-Command appdetails).CommandType; $Error.Count' 2>$null | Out-String)
            $out | Should Match 'Function'
            $out | Should Match 'Alias'
            $out | Should Match '0\s*$'
        }
    }
}
