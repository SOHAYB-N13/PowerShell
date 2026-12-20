# Browser caches for every detected Chromium/Firefox profile.
# Cookies, passwords, history, sessions, extensions and profiles are NEVER touched.

function Get-N13ChromiumProfileCacheTargets {
    <# Enumerates cache directories for every profile under a Chromium-style root. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$Browser
    )
    $targets = New-Object 'System.Collections.Generic.List[hashtable]'
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) { return @() }
    $cacheSegments = @(
        'Cache', 'Code Cache', 'GPUCache', 'ShaderCache', 'GrShaderCache',
        'DawnCache', 'DawnGraphiteCache', 'DawnWebGPUCache',
        'Service Worker\CacheStorage', 'Media Cache'
    )
    $profiles = @()
    try {
        $profiles = @(Get-ChildItem -LiteralPath $Root -Directory -Force -ErrorAction Stop |
            Where-Object {
                ($_.Name -eq 'Default' -or $_.Name -like 'Profile *' -or $_.Name -eq 'Guest Profile' -or $_.Name -eq 'System Profile') -and
                (($_.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0)
            })
    }
    catch { return @() }
    foreach ($browserProfile in $profiles) {
        foreach ($segment in $cacheSegments) {
            $path = Join-Path $browserProfile.FullName $segment
            if (Test-Path -LiteralPath $path -PathType Container) {
                $targets.Add(@{ Path = $path; Recurse = $true; MaxDepth = 16; Browser = $Browser; Profile = $browserProfile.Name })
            }
        }
    }
    return @($targets)
}

function Get-N13BrowserCacheTargets {
    $targets = New-Object 'System.Collections.Generic.List[hashtable]'
    $chromiumRoots = @(
        @{ Name = 'Chrome'; Root = (Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data') }
        @{ Name = 'Edge'; Root = (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data') }
        @{ Name = 'Brave'; Root = (Join-Path $env:LOCALAPPDATA 'BraveSoftware\Brave-Browser\User Data') }
        @{ Name = 'Vivaldi'; Root = (Join-Path $env:LOCALAPPDATA 'Vivaldi\User Data') }
        @{ Name = 'Chrome Beta'; Root = (Join-Path $env:LOCALAPPDATA 'Google\Chrome Beta\User Data') }
    )

    foreach ($vendor in $chromiumRoots) {
        if (-not (Test-Path -LiteralPath $vendor.Root -PathType Container)) { continue }
        foreach ($t in @(Get-N13ChromiumProfileCacheTargets -Root $vendor.Root -Browser $vendor.Name)) {
            $targets.Add($t)
        }
        foreach ($segment in @('ShaderCache\GPUCache', 'GrShaderCache\GPUCache')) {
            $path = Join-Path $vendor.Root $segment
            if (Test-Path -LiteralPath $path -PathType Container) {
                $targets.Add(@{ Path = $path; Recurse = $true; MaxDepth = 8; Browser = $vendor.Name; Profile = 'Shared' })
            }
        }
    }

    # Opera stores cache under Roaming and Local profiles.
    foreach ($base in @((Join-Path $env:APPDATA 'Opera Software'), (Join-Path $env:LOCALAPPDATA 'Opera Software'))) {
        if (-not (Test-Path -LiteralPath $base -PathType Container)) { continue }
        try {
            $operaProfiles = @(Get-ChildItem -LiteralPath $base -Directory -Force -ErrorAction Stop |
                Where-Object { ($_.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0 })
        }
        catch { continue }
        foreach ($browserProfile in $operaProfiles) {
            foreach ($segment in @('Cache', 'Code Cache', 'GPUCache', 'ShaderCache', 'Service Worker\CacheStorage')) {
                $path = Join-Path $browserProfile.FullName $segment
                if (Test-Path -LiteralPath $path -PathType Container) {
                    $targets.Add(@{ Path = $path; Recurse = $true; MaxDepth = 12; Browser = 'Opera'; Profile = $browserProfile.Name })
                }
            }
        }
    }

    # Firefox: cache lives in LocalAppData; profile data in Roaming is not touched.
    $ffRoot = Join-Path $env:LOCALAPPDATA 'Mozilla\Firefox\Profiles'
    if (Test-Path -LiteralPath $ffRoot -PathType Container) {
        try {
            $ffProfiles = @(Get-ChildItem -LiteralPath $ffRoot -Directory -Force -ErrorAction Stop |
                Where-Object { ($_.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0 })
        }
        catch { $ffProfiles = @() }
        foreach ($browserProfile in $ffProfiles) {
            foreach ($segment in @('cache2', 'startupCache', 'thumbnails', 'jumpListCache')) {
                $path = Join-Path $browserProfile.FullName $segment
                if (Test-Path -LiteralPath $path -PathType Container) {
                    $targets.Add(@{ Path = $path; Recurse = $true; MaxDepth = 12; Browser = 'Firefox'; Profile = $browserProfile.Name })
                }
            }
        }
    }

    return @($targets)
}

Register-N13Cleaner @{
    Id              = 'BrowserCache'
    DisplayName     = 'Browser caches (all profiles)'
    Description     = 'Cache, code cache, GPU cache and service-worker cache for detected browsers.'
    Mode            = 'Quick'
    Risk            = 'Safe'
    RequiresAdmin   = $false
    MinAgeHours     = 24
    Deletion        = 'Files'
    DefaultSelected = $true
    Targets         = @()
    TargetProvider  = { Get-N13BrowserCacheTargets }
    Notes           = 'Cookies, passwords, history, sessions, extensions and profiles are excluded by classification.'
}
