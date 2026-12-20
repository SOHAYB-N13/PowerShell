#Requires -Version 5.1
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules\network-reset.ps1')
. (Join-Path $repoRoot 'Modules\network.ps1')
. (Join-Path $repoRoot 'Modules\network-priority.ps1')
. (Join-Path $repoRoot 'Modules\elevation.ps1')

Describe 'netpri metric backup and rollback logic' {
    It 'creates a verifiable checksummed backup and detects tampering' {
        $doc = New-N13MetricBackupDocument -Entries @(
            [pscustomobject]@{ InterfaceGuid = '{g1}'; InterfaceAlias = 'Ethernet'; OldMetric = 10; NewMetric = 5 },
            [pscustomobject]@{ InterfaceGuid = '{g2}'; InterfaceAlias = 'Wi-Fi'; OldMetric = 20; NewMetric = 15 }
        )
        (Test-N13MetricBackupDocument -Backup $doc) | Should Be $true
        $doc.Entries[0].OldMetric = 999
        (Test-N13MetricBackupDocument -Backup $doc) | Should Be $false
    }
    It 'restores only metrics still equal to the value netpri applied; skips changed/missing adapters' {
        $doc = New-N13MetricBackupDocument -Entries @(
            [pscustomobject]@{ InterfaceGuid = '{g1}'; InterfaceAlias = 'A'; OldMetric = 10; NewMetric = 5 },
            [pscustomobject]@{ InterfaceGuid = '{g2}'; InterfaceAlias = 'B'; OldMetric = 20; NewMetric = 15 },
            [pscustomobject]@{ InterfaceGuid = '{g3}'; InterfaceAlias = 'C'; OldMetric = 30; NewMetric = 25 },
            [pscustomobject]@{ InterfaceGuid = '{g4}'; InterfaceAlias = 'D'; OldMetric = 40; NewMetric = 35 }
        )
        $current = @(
            [pscustomobject]@{ InterfaceGuid = '{g1}'; InterfaceAlias = 'A'; InterfaceMetric = 5 },
            [pscustomobject]@{ InterfaceGuid = '{g2}'; InterfaceAlias = 'B'; InterfaceMetric = 20 },
            [pscustomobject]@{ InterfaceGuid = '{g3}'; InterfaceAlias = 'C'; InterfaceMetric = 99 }
        )
        $plan = @(Get-N13MetricRestorePlan -Backup $doc -CurrentStates $current)
        ($plan | Where-Object InterfaceGuid -eq '{g1}').Action | Should Be 'Restore'
        ($plan | Where-Object InterfaceGuid -eq '{g1}').TargetMetric | Should Be 10
        ($plan | Where-Object InterfaceGuid -eq '{g2}').Action | Should Be 'AlreadyOriginal'
        ($plan | Where-Object InterfaceGuid -eq '{g3}').Action | Should Be 'SkipChanged'
        ($plan | Where-Object InterfaceGuid -eq '{g4}').Action | Should Be 'SkipMissingAdapter'
    }
    It 'netpri supports -Restore, -BackupPath and -WhatIf; backup dir honors env override' {
        $cmd = Get-Command netpri
        $cmd.Parameters.ContainsKey('Restore') | Should Be $true
        $cmd.Parameters.ContainsKey('BackupPath') | Should Be $true
        $cmd.Parameters.ContainsKey('WhatIf') | Should Be $true
        $old = $env:N13_NETPRI_BACKUP_DIR
        try {
            $env:N13_NETPRI_BACKUP_DIR = Join-Path $env:TEMP 'n13-netpri-test'
            (Get-N13NetPriorityDirectory) | Should Be $env:N13_NETPRI_BACKUP_DIR
        }
        finally { $env:N13_NETPRI_BACKUP_DIR = $old }
    }
}

Describe 'netreset DNS restore decision logic' {
    $entries = @(
        [pscustomobject]@{ InterfaceAlias = 'Ethernet'; InterfaceIndex = 5; AddressFamily = 2; ServerAddresses = @('192.168.1.1') },
        [pscustomobject]@{ InterfaceAlias = 'Wi-Fi'; InterfaceIndex = 6; AddressFamily = 2; ServerAddresses = @('1.1.1.1', '8.8.8.8') },
        [pscustomobject]@{ InterfaceAlias = 'Loopback'; InterfaceIndex = 1; AddressFamily = 2; ServerAddresses = @('127.0.0.1') }
    )
    It 'restores static DNS only for indexes recorded as static; resets DHCP rows to automatic' {
        $static = @{ '5' = $true }
        $actions = @(Get-NetResetDnsRestoreActions -Entries $entries -StaticDnsByIndex $static -StaticMapAvailable $true -DhcpByIndex @{})
        $actions.Count | Should Be 2
        ($actions | Where-Object { $_.InterfaceIndex -eq 5 }).Action | Should Be 'RestoreStatic'
        ($actions | Where-Object { $_.InterfaceIndex -eq 6 }).Action | Should Be 'ResetAutomatic'
    }
    It 'legacy backups use Dhcp state and never turn DHCP DNS into static' {
        $actions = @(Get-NetResetDnsRestoreActions -Entries $entries -StaticDnsByIndex @{} -StaticMapAvailable $false -DhcpByIndex @{ '5' = 'Enabled'; '6' = 'Disabled' })
        ($actions | Where-Object { $_.InterfaceIndex -eq 5 }).Action | Should Be 'ResetAutomatic'
        ($actions | Where-Object { $_.InterfaceIndex -eq 6 }).Action | Should Be 'RestoreStatic'
    }
    It 'skips rows with no DNS mode information' {
        $actions = @(Get-NetResetDnsRestoreActions -Entries @($entries[0]) -StaticDnsByIndex @{} -StaticMapAvailable $false -DhcpByIndex @{})
        $actions[0].Action | Should Be 'Skip'
    }
}

Describe 'remote session detection' {
    It 'detects RDP and SSH environment markers and restores the environment' {
        $origSession = $env:SESSIONNAME
        $origSsh = $env:SSH_CONNECTION
        try {
            $env:SESSIONNAME = 'Console'
            $env:SSH_CONNECTION = $null
            (Test-NetResetRemoteSession).IsRemote | Should Be $false
            $env:SESSIONNAME = 'RDP-Tcp#4'
            (Test-NetResetRemoteSession).IsRemote | Should Be $true
            $env:SESSIONNAME = 'Console'
            $env:SSH_CONNECTION = '1.2.3.4 1234 5.6.7.8 22'
            (Test-NetResetRemoteSession).IsRemote | Should Be $true
        }
        finally {
            $env:SESSIONNAME = $origSession
            $env:SSH_CONNECTION = $origSsh
        }
    }
}

Describe 'netreset safety surface' {
    It 'netreset supports -WhatIf and -AllowRemoteSession' {
        $cmd = Get-Command netreset
        $cmd.Parameters.ContainsKey('WhatIf') | Should Be $true
        $cmd.Parameters.ContainsKey('Confirm') | Should Be $true
        $cmd.Parameters.ContainsKey('AllowRemoteSession') | Should Be $true
    }
    It 'other destructive network commands support -WhatIf' {
        (Get-Command D-Net).Parameters.ContainsKey('WhatIf') | Should Be $true
        (Get-Command E-Net).Parameters.ContainsKey('WhatIf') | Should Be $true
        (Get-Command netrestart).Parameters.ContainsKey('WhatIf') | Should Be $true
        (Get-Command netpri).Parameters.ContainsKey('WhatIf') | Should Be $true
    }
}

Describe 'netsh TCP/IP classification helper' {
    It 'classifies clean exit 0 output as PASS' {
        $stdout = "Resetting Global, OK!`r`nResetting Interface, OK!`r`n"
        (Get-NetResetTcpIpClassification -ExitCode 0 -Stdout $stdout -Stderr '').Verdict | Should Be 'PASS'
    }
    It 'classifies exit 1 with OKs and only blank-named Access Denied failure as PARTIAL' {
        $stdout = "Resetting Global, OK!`r`nResetting , failed.`r`nAccess is denied.`r`n"
        (Get-NetResetTcpIpClassification -ExitCode 1 -Stdout $stdout -Stderr '').Verdict | Should Be 'PARTIAL'
    }
    It 'classifies empty output as FAIL' {
        (Get-NetResetTcpIpClassification -ExitCode 1 -Stdout '' -Stderr '').Verdict | Should Be 'FAIL'
    }
}

Describe 'hosts helpers' {
    It 'classifies default comments-only hosts as clean and a custom mapping as not clean' {
        $tmp = Join-Path $env:TEMP ("n13-hosts-{0}.txt" -f [guid]::NewGuid().ToString('N'))
        try {
            Set-Content -LiteralPath $tmp -Value @('# comment', '', '# 127.0.0.1 localhost')
            (Test-NetResetHostsClean -Path $tmp) | Should Be $true
            Add-Content -LiteralPath $tmp -Value '127.0.0.1 example.test'
            (Test-NetResetHostsClean -Path $tmp) | Should Be $false
        }
        finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    }
}
