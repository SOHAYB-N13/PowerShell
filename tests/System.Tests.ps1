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

Describe 'top CPU utilization sampling' {
    It 'computes CPU% from CPU-time deltas and skips exited/new/reused processes' {
        $before = @{
            100 = [pscustomobject]@{ Id = 100; ProcessName = 'busy'; CpuSeconds = 10.0; StartTicks = 111; MemoryMB = 50.0 }
            200 = [pscustomobject]@{ Id = 200; ProcessName = 'exited'; CpuSeconds = 3.0; StartTicks = 222; MemoryMB = 10.0 }
            400 = [pscustomobject]@{ Id = 400; ProcessName = 'reused'; CpuSeconds = 1.0; StartTicks = 1; MemoryMB = 5.0 }
        }
        $after = @{
            100 = [pscustomobject]@{ Id = 100; ProcessName = 'busy'; CpuSeconds = 12.0; StartTicks = 111; MemoryMB = 52.0 }
            300 = [pscustomobject]@{ Id = 300; ProcessName = 'new'; CpuSeconds = 1.0; StartTicks = 333; MemoryMB = 9.0 }
            400 = [pscustomobject]@{ Id = 400; ProcessName = 'reused'; CpuSeconds = 9.0; StartTicks = 2; MemoryMB = 5.0 }
        }
        $rows = @(Get-N13CpuUsageTable -Before $before -After $after -ElapsedSeconds 2 -LogicalProcessors 4 -Top 15)
        $rows.Count | Should Be 1
        $rows[0].Id | Should Be 100
        $rows[0].'CPU(%)' | Should Be 25
        $rows[0].'Memory(MB)' | Should Be 52
    }
    It 'returns empty for non-positive elapsed time and respects Top' {
        $b = @{ 1 = [pscustomobject]@{ Id = 1; ProcessName = 'a'; CpuSeconds = 0.0; StartTicks = 1; MemoryMB = 1.0 } }
        $a = @{ 1 = [pscustomobject]@{ Id = 1; ProcessName = 'a'; CpuSeconds = 1.0; StartTicks = 1; MemoryMB = 1.0 } }
        @(Get-N13CpuUsageTable -Before $b -After $a -ElapsedSeconds 0 -LogicalProcessors 4).Count | Should Be 0
        @(Get-N13CpuUsageTable -Before $b -After $a -ElapsedSeconds 1 -LogicalProcessors 4 -Top 1).Count | Should Be 1
    }
    It 'top exposes bounded sampling parameters (no implicit unbounded polling)' {
        $cmd = Get-Command top
        $cmd.Parameters.ContainsKey('Samples') | Should Be $true
        $cmd.Parameters.ContainsKey('Continuous') | Should Be $true
        $cmd.Parameters['Samples'].ParameterType.FullName | Should Be 'System.Int32'
    }
}

Describe 'shared elevation payload' {
    It 'encodes the command and avoids -Command string interpolation' {
        . (Join-Path $repoRoot 'Modules\elevation.ps1')
        $cmd = ". 'C:\Users\Test User\profile.ps1'; netpri -Restore"
        $payload = Get-N13ElevationPayload -Command $cmd -NoExit
        ($payload.Arguments -contains '-EncodedCommand') | Should Be $true
        ($payload.Arguments -contains '-Command') | Should Be $false
        $decoded = [System.Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($payload.EncodedCommand))
        $decoded | Should Be $cmd
        ($payload.Exe -match 'pwsh\.exe$|powershell\.exe$') | Should Be $true
    }
    It 'Start-N13ElevatedPowerShell supports -WhatIf without launching UAC' {
        . (Join-Path $repoRoot 'Modules\elevation.ps1')
        $r = Start-N13ElevatedPowerShell -Command 'Write-Output test' -WhatIf 6>$null
        $r | Should BeNullOrEmpty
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
