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
            $out | Should Not Match '128'
            $out | Should Match '7'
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
