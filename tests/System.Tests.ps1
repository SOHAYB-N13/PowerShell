#Requires -Version 5.1
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules\system.ps1')

Describe 'which resolution' {
    It 'resolves aliases, cmdlets/commands and applications to a non-empty source' {
        (which ls 6>$null) | Should Not BeNullOrEmpty
        (which Get-ChildItem 6>$null) | Should Match 'Get-ChildItem'
        (which notepad.exe 6>$null) | Should Match 'notepad\.exe$'
    }
    It 'returns null for an unknown command' {
        $r = which 'n13-definitely-not-a-command-xyz' 6>$null
        $r | Should BeNullOrEmpty
    }
}

Describe 'Safe Mode detection' {
    It 'parses BootupState values correctly' {
        (Test-N13SafeModeBootupState -BootupState 'Normal boot') | Should Be $false
        (Test-N13SafeModeBootupState -BootupState 'Fail-safe boot') | Should Be $true
        (Test-N13SafeModeBootupState -BootupState 'Fail-safe with network boot') | Should Be $true
        (Test-N13SafeModeBootupState -BootupState $null) | Should Be $false
        (Test-N13SafeModeBootupState -BootupState '') | Should Be $false
    }
    It 'Get-N13SafeModeState returns a state object without relying on SafeBootOption' {
        $state = Get-N13SafeModeState
        $state.PSObject.Properties.Name -contains 'BootedInSafeMode' | Should Be $true
        $state.PSObject.Properties.Name -contains 'BootupState' | Should Be $true
        ($state.PSObject.Properties.Name -contains 'ConfiguredSafeBoot') | Should Be $true
        $state.BootedInSafeMode | Should Be (Test-N13SafeModeBootupState -BootupState $state.BootupState)
    }
}

Describe 'pkill safety' {
    It 'rejects wildcard process names' {
        $err = $null
        pkill -processName 'note*' -WhatIf -ErrorAction SilentlyContinue -ErrorVariable err
        ($null -ne $err -and @($err).Count -gt 0) | Should Be $true
    }
    It 'supports -WhatIf' {
        (Get-Command pkill).Parameters.ContainsKey('WhatIf') | Should Be $true
    }
}
