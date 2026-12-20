#Requires -Version 5.1
$repoRoot = Split-Path -Parent $PSScriptRoot

if ($PSVersionTable.PSEdition -eq 'Core') {
Describe 'N13.AppUninstaller module surface' {
    It 'exports only public commands and keeps internal helpers private' {
        $manifest = Join-Path $repoRoot 'Modules\N13.AppUninstaller\N13.AppUninstaller.psd1'
        Import-Module $manifest -Force -Global -DisableNameChecking
        $module = Get-Module N13.AppUninstaller
        $exported = @(Get-Command -Module N13.AppUninstaller | ForEach-Object Name | Sort-Object)
        $expected = @('appaudit', 'appinfo', 'apps', 'appscan', 'Get-InstalledApps', 'Restore-AURemoval', 'rmapp')
        ($exported -join ',') | Should Be ($expected -join ',')
        $alias = Get-Alias -Name appdetails -ErrorAction Ignore
        $alias | Should Not BeNullOrEmpty
        $alias.Definition | Should Be 'appinfo'
        [bool](Get-Command Test-AUProtectedPath -ErrorAction SilentlyContinue) | Should Be $false
        [bool](Get-Command Invoke-AUDeepRemoval -ErrorAction SilentlyContinue) | Should Be $false
    }

    It 'protected-path checks refuse Windows / other-user / personal data paths' {
        $module = Get-Module N13.AppUninstaller
        if (-not $module) { Import-Module (Join-Path $repoRoot 'Modules\N13.AppUninstaller\N13.AppUninstaller.psd1') -Force -Global -DisableNameChecking; $module = Get-Module N13.AppUninstaller }
        $results = & $module {
            [pscustomobject]@{
                Windows = [bool](Test-AUProtectedPath -Path 'C:\Windows')
                ProgramFiles = [bool](Test-AUProtectedPath -Path 'C:\Program Files')
                Documents = [bool](Test-AUProtectedPath -Path (Join-Path $env:USERPROFILE 'Documents\client-list.xlsx'))
                Normal = [bool](Test-AUProtectedPath -Path (Join-Path $env:LOCALAPPDATA 'Programs\SomeApp'))
            }
        }
        $results.Windows | Should Be $true
        $results.ProgramFiles | Should Be $true
        $results.Documents | Should Be $true
        $results.Normal | Should Be $false
    }

    It 'destructive public commands expose -WhatIf' {
        foreach ($name in 'appscan', 'rmapp', 'Restore-AURemoval') {
            (Get-Command $name).Parameters.ContainsKey('WhatIf') | Should Be $true
        }
    }

    It 'supports N13AU_AUDIT_ROOT override for the audit root' {
        $manifest = Join-Path $repoRoot 'Modules\N13.AppUninstaller\N13.AppUninstaller.psd1'
        $override = Join-Path $env:TEMP 'n13-au-audit-root-test'
        $old = $env:N13AU_AUDIT_ROOT
        try {
            $env:N13AU_AUDIT_ROOT = $override
            $probe = "Import-Module '$manifest' -Force -DisableNameChecking; & (Get-Module N13.AppUninstaller) { (Get-AUState).AuditRoot }"
            $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($probe))
            $exe = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }
            $actual = (& $exe -NoProfile -EncodedCommand $enc 2>$null | Select-Object -Last 1)
            $actual | Should Be $override
        }
        finally { $env:N13AU_AUDIT_ROOT = $old }
    }
}
}
else {
    Describe 'N13.AppUninstaller PowerShell 7 requirement' {
        It 'manifest requires PowerShell 7.0 and is intentionally not loaded in Windows PowerShell 5.1' {
            $manifest = Import-PowerShellDataFile -Path (Join-Path $repoRoot 'Modules\N13.AppUninstaller\N13.AppUninstaller.psd1')
            $manifest.PowerShellVersion | Should Be '7.0'
        }
    }
}
