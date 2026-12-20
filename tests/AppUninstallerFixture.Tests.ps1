#Requires -Version 5.1
$repoRoot = Split-Path -Parent $PSScriptRoot

if ($PSVersionTable.PSEdition -eq 'Core') {
Describe 'AppUninstaller public interface with disposable HKCU fixture' {
    It 'discovers, inspects and dry-run plans a disposable fixture, then cleans up completely' {
        $manifest = Join-Path $repoRoot 'Modules\N13.AppUninstaller\N13.AppUninstaller.psd1'
        $id = [guid]::NewGuid().ToString('N').Substring(0, 8)
        $display = "N13 Pester Fixture $id"
        $fixtureRoot = Join-Path $env:TEMP ("n13-au-fixture-$id")
        $auditRoot = Join-Path $env:TEMP ("n13-au-audit-$id")
        $regKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\N13.Pester.Fixture.$id"
        $oldDisplay = $env:N13_AU_TEST_DISPLAY; $oldRoot = $env:N13_AU_TEST_ROOT; $oldAudit = $env:N13AU_AUDIT_ROOT
        try {
            New-Item -ItemType Directory -Path $fixtureRoot -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $fixtureRoot 'uninstall.exe') -Value 'stub'
            $null = New-Item -Path $regKey -Force
            Set-ItemProperty -LiteralPath $regKey -Name DisplayName -Value $display
            Set-ItemProperty -LiteralPath $regKey -Name DisplayVersion -Value '1.0.0'
            Set-ItemProperty -LiteralPath $regKey -Name Publisher -Value 'N13 Pester Tests'
            Set-ItemProperty -LiteralPath $regKey -Name InstallLocation -Value $fixtureRoot
            Set-ItemProperty -LiteralPath $regKey -Name UninstallString -Value ('"{0}" /S' -f (Join-Path $fixtureRoot 'uninstall.exe'))

            $env:N13_AU_TEST_DISPLAY = $display
            $env:N13_AU_TEST_ROOT = $fixtureRoot
            $env:N13AU_AUDIT_ROOT = $auditRoot

            $script = @'
$ErrorActionPreference = 'Stop'
Import-Module '__MANIFEST__' -Force -DisableNameChecking
$name = $env:N13_AU_TEST_DISPLAY
$list = @((apps -Search $name -Json 2>$null) | ConvertFrom-Json)
$app = @($list | Where-Object { $_.Name -eq $name }) | Select-Object -First 1
if (-not $app) { throw 'fixture app was not discovered by public apps command' }
$info = appinfo $app.ID -Json | ConvertFrom-Json
if ($info.Name -ne $name) { throw 'appinfo did not return the fixture' }
$res = rmapp $app.ID -Plan 6>$null
if (-not $res -or -not $res.DryRun) { throw 'rmapp -Plan was not a dry run' }
if ($null -ne $res.Session) { throw 'Plan mode created a removal session' }
[pscustomobject]@{ Found = $true; Name = $info.Name; DryRun = [bool]$res.DryRun; SessionCreated = $false } | ConvertTo-Json -Compress
'@
            $script = $script.Replace('__MANIFEST__', ($manifest -replace "'", "''"))
            $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
            $out = & pwsh -NoLogo -NoProfile -EncodedCommand $enc 2>&1 | Out-String
            $lines = @($out -split "`r?`n" | Where-Object { $_.Trim().StartsWith('{') })
            $lines.Count | Should BeGreaterThan 0
            $result = $lines[-1] | ConvertFrom-Json
            $result.Found | Should Be $true
            $result.Name | Should Be $display
            $result.DryRun | Should Be $true
            $result.SessionCreated | Should Be $false
        }
        finally {
            $env:N13_AU_TEST_DISPLAY = $oldDisplay; $env:N13_AU_TEST_ROOT = $oldRoot; $env:N13AU_AUDIT_ROOT = $oldAudit
            if (Test-Path -LiteralPath $regKey) { Remove-Item -LiteralPath $regKey -Recurse -Force -ErrorAction SilentlyContinue }
            Remove-Item -LiteralPath $fixtureRoot -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $auditRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
        (Test-Path -LiteralPath $regKey) | Should Be $false
        (Test-Path -LiteralPath $fixtureRoot) | Should Be $false
    }
}
}
else {
    Describe 'AppUninstaller fixture test (PowerShell 7 only)' {
        It 'is intentionally skipped in Windows PowerShell 5.1' {
            $true | Should Be $true
        }
    }
}
