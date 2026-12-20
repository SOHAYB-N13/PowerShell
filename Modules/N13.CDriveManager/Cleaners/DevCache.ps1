# Package-manager download caches. Packages, virtual environments, node_modules
# and project directories are NEVER touched.
function Get-N13DevCacheTargets {
    $targets = New-Object 'System.Collections.Generic.List[hashtable]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    $candidates = New-Object 'System.Collections.Generic.List[object]'
    $npmCache = $null
    if ($env:npm_config_cache) { $npmCache = $env:npm_config_cache }
    else {
        $npmCmd = Get-Command npm.cmd -ErrorAction SilentlyContinue
        if ($npmCmd) {
            try {
                $out = & $npmCmd.Source config get cache 2>$null
                if ($LASTEXITCODE -eq 0 -and $out) { $npmCache = ([string]($out | Select-Object -First 1)).Trim() }
            }
            catch { }
        }
        if (-not $npmCache) { $npmCache = Join-Path $env:LOCALAPPDATA 'npm-cache' }
    }
    $candidates.Add(@{ Name = 'npm'; Path = $npmCache })
    $candidates.Add(@{ Name = 'pip'; Path = (Join-Path $env:LOCALAPPDATA 'pip\Cache') })
    $candidates.Add(@{ Name = 'Yarn'; Path = (Join-Path $env:LOCALAPPDATA 'Yarn\Cache') })
    $candidates.Add(@{ Name = 'uv'; Path = (Join-Path $env:LOCALAPPDATA 'uv\cache') })
    $candidates.Add(@{ Name = 'NuGet HTTP cache'; Path = (Join-Path $env:LOCALAPPDATA 'NuGet\v3-cache') })

    foreach ($c in $candidates) {
        if (-not $c.Path) { continue }
        if (-not (Test-Path -LiteralPath $c.Path -PathType Container)) { continue }
        # N13.CDriveManager is a C: drive manager and its safety guard only accepts C: paths.
        # Skip caches configured on other drives instead of over-reporting recoverable space.
        if ($c.Path -notmatch '^[Cc]:\\') { continue }
        if (-not $seen.Add($c.Path)) { continue }
        $targets.Add(@{ Path = $c.Path; Recurse = $true; MaxDepth = 24; Tool = $c.Name })
    }
    return @($targets)
}

Register-N13Cleaner @{
    Id              = 'DevCache'
    DisplayName     = 'Development package caches'
    Description     = 'npm, pip, Yarn, uv and NuGet HTTP download caches older than 7 days.'
    Mode            = 'Deep'
    Risk            = 'Medium'
    RequiresAdmin   = $false
    MinAgeHours     = 168
    Deletion        = 'Files'
    DefaultSelected = $false
    Targets         = @()
    TargetProvider  = { Get-N13DevCacheTargets }
    Notes           = 'Only download caches are eligible. node_modules, virtualenvs, projects and pnpm hardlink store are excluded.'
}
