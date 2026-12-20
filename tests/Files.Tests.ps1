#Requires -Version 5.1
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules\files.ps1')

function Test-N13TestThrows {
    param([scriptblock]$Script)
    try { & $Script | Out-Null; return $false } catch { return $true }
}

Describe 'rmrf safety validation' {
    It 'refuses drive roots, Windows, Program Files, ProgramData, users and the user profile' {
        $paths = @('C:\', 'C:\Windows', 'C:\Windows\System32', 'C:\Program Files', 'C:\ProgramData',
                   'C:\Users', $env:USERPROFILE, (Join-Path $env:USERPROFILE 'Documents'))
        foreach ($p in $paths) {
            $canon = Resolve-N13DeleteTarget -Path $p
            $reason = Get-N13DeleteRefusalReason -Path $canon
            ($null -ne $reason) | Should Be $true
            $reason | Should Not BeNullOrEmpty
        }
    }

    It 'refuses personal folders and anything inside them' {
        foreach ($p in @((Join-Path $env:USERPROFILE 'Documents\secret.txt'), (Join-Path $env:USERPROFILE 'Desktop'), (Join-Path $env:USERPROFILE 'Downloads\a.zip'))) {
            $canon = Resolve-N13DeleteTarget -Path $p
            $reason = Get-N13DeleteRefusalReason -Path $canon
            ($null -ne $reason) | Should Be $true
        }
    }

    It 'rejects wildcard paths' {
        (Test-N13TestThrows { Resolve-N13DeleteTarget -Path (Join-Path $env:TEMP 'n13-*') }) | Should Be $true
    }

    It 'allows a normal non-protected temporary path' {
        $tmp = Join-Path $env:TEMP 'n13-rmrf-safe-target'
        $canon = Resolve-N13DeleteTarget -Path $tmp
        (Get-N13DeleteRefusalReason -Path $canon) | Should BeNullOrEmpty
    }

    It 'rmrf -WhatIf does not delete, and confirmed rmrf deletes only the target directory' {
        $tmp = Join-Path $env:TEMP ("n13-rmrf-test-{0}" -f [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $tmp 'child') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $tmp 'child\a.txt') -Value 'x'
        try {
            $null = rmrf -Path $tmp -WhatIf 6>$null
            (Test-Path -LiteralPath $tmp) | Should Be $true
            $null = rmrf -Path $tmp -Confirm:$false 6>$null
            (Test-Path -LiteralPath $tmp) | Should Be $false
        }
        finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'rmrf refuses a protected path without deleting anything' {
        $err = $null
        rmrf -Path 'C:\Windows' -Confirm:$false -ErrorAction SilentlyContinue -ErrorVariable err 6>$null
        ($null -ne $err -and @($err).Count -gt 0) | Should Be $true
        (Test-Path -LiteralPath 'C:\Windows\System32') | Should Be $true
    }
}

Describe 'WinRAR argument construction' {
    It 'never places a password value on the command line' {
        $argsNoPw = Get-N13WinRarArguments -Archive 'C:\archives\a.rar' -Destination 'C:\out'
        ($argsNoPw -join ' ') | Should Match '-p-'
        $argsPw = Get-N13WinRarArguments -Archive 'C:\archives\a.rar' -Destination 'C:\out' -PromptForPassword
        ($argsPw -contains '-p') | Should Be $true
        @($argsPw | Where-Object { $_ -like '-p*' -and $_ -ne '-p' }).Count | Should Be 0
        ($argsPw -join ' ') | Should Not Match 'secret'
    }
}

Describe 'clean-temp accounting' {
    It 'deletes only old files, deduplicates paths, and reports exact bytes' {
        $tmp = Join-Path $env:TEMP ("n13-clean-temp-test-{0}" -f [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        $old = Join-Path $tmp 'old.tmp'
        $new = Join-Path $tmp 'new.tmp'
        try {
            [System.IO.File]::WriteAllBytes($old, (New-Object byte[] 100))
            [System.IO.File]::WriteAllBytes($new, (New-Object byte[] 50))
            (Get-Item -LiteralPath $old).LastWriteTime = (Get-Date).AddDays(-10)
            $result = clean-temp -Path @($tmp, $tmp) -OlderThanDays 7 -Confirm:$false 6>$null
            $result.Deleted | Should Be 1
            $result.BytesFreed | Should Be 100
            $result.Failed | Should Be 0
            (Test-Path -LiteralPath $old) | Should Be $false
            (Test-Path -LiteralPath $new) | Should Be $true
        }
        finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'clean-temp -WhatIf leaves files untouched' {
        $tmp = Join-Path $env:TEMP ("n13-clean-temp-whatif-{0}" -f [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        $old = Join-Path $tmp 'old.tmp'
        try {
            Set-Content -LiteralPath $old -Value 'x'
            (Get-Item -LiteralPath $old).LastWriteTime = (Get-Date).AddDays(-10)
            $null = clean-temp -Path $tmp -OlderThanDays 7 -WhatIf 6>$null
            (Test-Path -LiteralPath $old) | Should Be $true
        }
        finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
