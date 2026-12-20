#Requires -Version 5.1
$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'Modules\files.ps1')
. (Join-Path $repoRoot 'Modules\search.ps1')
. (Join-Path $repoRoot 'Modules\smart-cd.ps1')

Describe 'pruned search walker' {
    It 'prunes excluded directories before descending and skips hidden files' {
        $tmp = Join-Path $env:TEMP ("n13-search-{0}" -f [guid]::NewGuid().ToString('N'))
        try {
            New-Item -ItemType Directory -Path (Join-Path $tmp 'src') -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $tmp 'node_modules\pkg') -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $tmp 'src\keep.ps1') -Value 'needle here'
            Set-Content -LiteralPath (Join-Path $tmp 'node_modules\pkg\skip.ps1') -Value 'needle hidden'
            $hidden = Join-Path $tmp 'src\hidden.ps1'
            Set-Content -LiteralPath $hidden -Value 'needle hidden file'
            [System.IO.File]::SetAttributes($hidden, [System.IO.FileAttributes]::Hidden)

            $files = @(Get-N13PrunedFiles -Path $tmp -ExcludeDirectoryNames @('node_modules'))
            @($files | ForEach-Object Name) -contains 'keep.ps1' | Should Be $true
            @($files | ForEach-Object Name) -contains 'skip.ps1' | Should Be $false
            @($files | ForEach-Object Name) -contains 'hidden.ps1' | Should Be $false

            $findOut = (Find-File -pattern 'keep' -path $tmp 6>$null | Out-String)
            $findOut | Should Match 'keep\.ps1'
            $findOut | Should Not Match 'skip\.ps1'
            $textOut = (Find-Text -pattern 'needle' -path $tmp -ext '*.ps1' 6>$null | Out-String)
            $textOut | Should Match 'keep\.ps1'
            $textOut | Should Not Match 'skip\.ps1'
        }
        finally {
            if (Test-Path -LiteralPath (Join-Path $tmp 'src\hidden.ps1')) { [System.IO.File]::SetAttributes((Join-Path $tmp 'src\hidden.ps1'), [System.IO.FileAttributes]::Normal) }
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Find-Text validates regular expressions without throwing unhandled errors' {
        $err = $null
        Find-Text -pattern '[' -path $env:TEMP -ErrorAction SilentlyContinue -ErrorVariable err 6>$null
        ($null -ne $err -and @($err).Count -gt 0) | Should Be $true
    }

    It 'smart-cd Build-FolderIndex prunes excluded directory names before descending' {
        $tmp = Join-Path $env:TEMP ("n13-smartcd-{0}" -f [guid]::NewGuid().ToString('N'))
        $savedExclude = $script:SmartCdSettings.ExcludeNames
        try {
            # Test fixture lives under %TEMP% (inside AppData), so allow that name for the test.
            $script:SmartCdSettings.ExcludeNames = @($savedExclude | Where-Object { $_ -ne 'AppData' })
            New-Item -ItemType Directory -Path (Join-Path $tmp 'work\app') -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $tmp 'node_modules\deep\pkg') -Force | Out-Null
            $index = @(Build-FolderIndex -Roots @($tmp))
            $joined = $index -join "`n"
            $joined | Should Match 'work'
            $joined | Should Match 'app'
            $joined | Should Not Match 'node_modules'
            $joined | Should Not Match 'pkg'
        }
        finally {
            $script:SmartCdSettings.ExcludeNames = $savedExclude
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
