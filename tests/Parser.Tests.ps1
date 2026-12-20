#Requires -Version 5.1
$repoRoot = Split-Path -Parent $PSScriptRoot

Describe 'PowerShell source validation' {
    It 'all project PowerShell files parse with zero syntax errors in this edition' {
        $skip = '\\(UninstallAudit|Help|Backups|verification|audit|\.git|Microsoft\.WinGet\.Client|Microsoft\.WinGet\.CommandNotFound|ps2exe|PSWindowsUpdate)\\'
        $files = @(Get-ChildItem -LiteralPath $repoRoot -Recurse -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1' -and $_.FullName -notmatch $skip })
        $files.Count | Should BeGreaterThan 20
        $bad = New-Object System.Collections.Generic.List[string]
        foreach ($f in $files) {
            $tokens = $null; $errors = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
            if ($errors -and $errors.Count -gt 0) {
                $bad.Add(("{0}:{1} {2}" -f $f.FullName.Substring($repoRoot.Length + 1), $errors[0].Extent.StartLineNumber, $errors[0].Message))
            }
        }
        ($bad -join '; ') | Should BeNullOrEmpty
    }

    It 'timer module works in the current PowerShell edition' {
        . (Join-Path $repoRoot 'Modules\timer.ps1')
        $cmd = Get-Command run-timer -ErrorAction SilentlyContinue
        [bool]$cmd | Should Be $true
        $cmd.Parameters.ContainsKey('Duration') | Should Be $true
    }

    It 'network-reset.ps1 has a UTF-8 BOM for Windows PowerShell 5.1 compatibility' {
        $bytes = [System.IO.File]::ReadAllBytes((Join-Path $repoRoot 'Modules\network-reset.ps1'))
        ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should Be $true
    }
}

if ($PSVersionTable.PSEdition -eq 'Desktop') {
    Describe 'Windows PowerShell 5.1 compatibility surface' {
        It 'timer module exposes run-timer and parses cleanly' {
            . (Join-Path $repoRoot 'Modules\timer.ps1')
            (Get-Command run-timer -ErrorAction SilentlyContinue) | Should Not BeNullOrEmpty
        }
        It 'pure helper modules (files, search, utilities, crypto) dot-source without errors' {
            foreach ($m in 'files.ps1', 'search.ps1', 'utilities.ps1', 'crypto.ps1', 'ram-tools.ps1') {
                $ok = $true
                try { . (Join-Path $repoRoot "Modules\$m") } catch { $ok = $false }
                $ok | Should Be $true
            }
            (Get-Command New-N13SecurePassword) | Should Not BeNullOrEmpty
            (Get-Command Resolve-N13DeleteTarget) | Should Not BeNullOrEmpty
        }
    }
}
