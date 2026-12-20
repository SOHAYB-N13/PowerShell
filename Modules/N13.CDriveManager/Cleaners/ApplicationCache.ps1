# Recognized application caches only. Application data outside cache segments is
# classified as ApplicationData/High and is never eligible.
function Get-N13ApplicationCacheTargets {
    $targets = New-Object 'System.Collections.Generic.List[hashtable]'
    $apps = @(
        @{ Name = 'Discord'; Root = (Join-Path $env:APPDATA 'discord'); Segments = @('Cache', 'Code Cache', 'GPUCache') }
        @{ Name = 'Slack'; Root = (Join-Path $env:APPDATA 'Slack'); Segments = @('Cache', 'Code Cache', 'GPUCache', 'Service Worker\CacheStorage') }
        @{ Name = 'VS Code'; Root = (Join-Path $env:APPDATA 'Code'); Segments = @('Cache', 'CachedData', 'GPUCache', 'Code Cache') }
        @{ Name = 'Cursor'; Root = (Join-Path $env:APPDATA 'Cursor'); Segments = @('Cache', 'CachedData', 'GPUCache', 'Code Cache') }
        @{ Name = 'Microsoft Teams'; Root = (Join-Path $env:APPDATA 'Microsoft\Teams'); Segments = @('Cache', 'Code Cache', 'GPUCache', 'Service Worker\CacheStorage') }
        @{ Name = 'Telegram Desktop'; Root = (Join-Path $env:APPDATA 'Telegram Desktop'); Segments = @('Cache') }
        @{ Name = 'Epic Games Launcher'; Root = (Join-Path $env:LOCALAPPDATA 'EpicGamesLauncher\Saved\webcache'); Segments = @('') }
    )
    foreach ($app in $apps) {
        if (-not (Test-Path -LiteralPath $app.Root -PathType Container)) { continue }
        foreach ($segment in $app.Segments) {
            $path = if ([string]::IsNullOrEmpty($segment)) { $app.Root } else { Join-Path $app.Root $segment }
            if (Test-Path -LiteralPath $path -PathType Container) {
                $targets.Add(@{ Path = $path; Recurse = $true; MaxDepth = 12; Application = $app.Name })
            }
        }
    }
    $steam = 'C:\Program Files (x86)\Steam\htmlcache'
    if (Test-Path -LiteralPath $steam -PathType Container) {
        $targets.Add(@{ Path = $steam; Recurse = $true; MaxDepth = 8; Application = 'Steam' })
    }
    return @($targets)
}

Register-N13Cleaner @{
    Id              = 'ApplicationCache'
    DisplayName     = 'Application caches'
    Description     = 'Cache directories of recognized desktop applications (Discord, Slack, VS Code, Teams, Steam, ...).'
    Mode            = 'Deep'
    Risk            = 'Low'
    RequiresAdmin   = $false
    MinAgeHours     = 24
    Deletion        = 'Files'
    DefaultSelected = $false
    Targets         = @()
    TargetProvider  = { Get-N13ApplicationCacheTargets }
    Notes           = 'Only recognized cache subdirectories are eligible. Application databases and settings are excluded.'
}
