#Requires -Version 5.1
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules\utilities.ps1')
. (Join-Path $repoRoot 'Modules\ram-tools.ps1')

Describe 'VS Code discovery' {
    It 'honours N13_VSCODE_EXE override and returns an existing Code.exe path' {
        $tmp = Join-Path $env:TEMP ("n13-vscode-{0}\Code.exe" -f [guid]::NewGuid().ToString('N'))
        $old = $env:N13_VSCODE_EXE
        try {
            New-Item -ItemType Directory -Path (Split-Path -Parent $tmp) -Force | Out-Null
            Set-Content -LiteralPath $tmp -Value 'stub'
            $env:N13_VSCODE_EXE = $tmp
            (Get-VsCodeExecutable) | Should Be $tmp
        }
        finally {
            $env:N13_VSCODE_EXE = $old
            Remove-Item -LiteralPath (Split-Path -Parent $tmp) -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'secure password generator' {
    It 'returns requested length and charset' {
        $p = New-N13SecurePassword -length 24
        $p.Length | Should Be 24
        $p | Should Match '^[A-Za-z0-9]+$'
        $s = New-N13SecurePassword -length 32 -special
        $s.Length | Should Be 32
    }
}

Describe 'memory reporting' {
    It 'reports MB values with Total = Used + Free' {
        $m = Get-N13MemorySnapshotMB
        ($m.TotalMB -gt 0) | Should Be $true
        ($m.FreeMB -gt 0) | Should Be $true
        ([math]::Abs(($m.UsedMB + $m.FreeMB) - $m.TotalMB) -lt 0.2) | Should Be $true
    }
    It 'ramcl -WhatIf does not run GC changes and returns before-state in MB' {
        $r = ramcl -WhatIf 6>$null
        ($r.BeforeFreeMB -gt 0) | Should Be $true
        $r.AfterFreeMB | Should BeNullOrEmpty
    }
}

Describe 'N13 application cache classification' {
    It 'classifies Steam htmlcache and Epic webcache as ApplicationCache with matching anchor' {
        $manifest = Join-Path $repoRoot 'Modules\N13.CDriveManager\N13.CDriveManager.psd1'
        Import-Module $manifest -Force -DisableNameChecking
        $module = Get-Module N13.CDriveManager
        $steam = 'C:\Program Files (x86)\Steam\htmlcache\somefile.bin'
        $epic = Join-Path $env:LOCALAPPDATA 'EpicGamesLauncher\Saved\webcache\data_0'
        $results = & $module {
            param($steamPath, $epicPath)
            $anchor = Get-N13CategoryAnchor -Category 'ApplicationCache'
            [pscustomobject]@{
                Steam = (Get-N13FileClassification -Path $steamPath).Category
                Epic = (Get-N13FileClassification -Path $epicPath).Category
                SteamAnchor = [bool]($steamPath -match $anchor)
                EpicAnchor = [bool]($epicPath -match $anchor)
            }
        } $steam $epic
        $results.Steam | Should Be 'ApplicationCache'
        $results.Epic | Should Be 'ApplicationCache'
        $results.SteamAnchor | Should Be $true
        $results.EpicAnchor | Should Be $true
    }
}
