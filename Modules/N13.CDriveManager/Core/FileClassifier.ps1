# ==============================================================================
# N13 C: Drive Manager - File classification
# Classification is evidence used by the safety guard. A directory name that
# merely contains "Cache" or "Temp" is never sufficient on its own.
# ==============================================================================

$script:N13BlockedFileNamePatterns = @(
    'pagefile.sys', 'hiberfil.sys', 'swapfile.sys', 'DumpStack.log', 'DumpStack.log.tmp',
    'bootmgr', 'BOOTNXT', 'ntldr', 'ntdetect.com',
    '*.vhd', '*.vhdx', '*.vmdk', '*.vdi', '*.ova', '*.iso', '*.wim', '*.esd',
    '*.sys', '*.mui', '*.manifest'
)

$script:N13BrowserVendorRegex =
    '^C:\\Users\\[^\\]+\\AppData\\(Local|Roaming)\\(Google\\Chrome|Microsoft\\Edge|BraveSoftware\\Brave-Browser|Vivaldi|Opera Software|Mozilla\\Firefox)\\'

$script:N13BrowserCacheSegmentRegex =
    '\\(Cache|Code Cache|GPUCache|ShaderCache|GrShaderCache|DawnCache|DawnGraphiteCache|DawnWebGPUCache|CacheStorage|ScriptCache|Media Cache|Service Worker\\CacheStorage|StartupCache|startupCache|cache2|thumbnails|jumpListCache|imagecache)(\\|$)'

$script:N13BrowserSensitiveRegex =
    '\\(Cookies|Cookies-journal|Login Data|Login Data For Account|Web Data|History|History-journal|Bookmarks|Preferences|Secure Preferences|Local State|Extensions|Extension State|Local Extension Settings|Session Storage|Sessions|Local Storage|IndexedDB|WebStorage|Network\\Cookies|Network\\Login Data|logins\.json|key4\.db|key3\.db|cert9\.db|places\.sqlite|formhistory\.sqlite|cookies\.sqlite|permissions\.sqlite)(\\|$)'

$script:N13AppCacheVendorRegex =
    '^C:\\Users\\[^\\]+\\AppData\\(Local|Roaming)\\(discord|Slack|Code|Cursor|Microsoft\\Teams|Microsoft\\Teams \(work or school\)|Spotify|Steam|EpicGamesLauncher|Dropbox|Notion|Figma|obs-studio|zoom|Telegram Desktop|WhatsApp)\\.*'

$script:N13DevCacheRootRegex =
    '^C:\\Users\\[^\\]+\\AppData\\(Local\\(npm-cache|pip\\Cache|Yarn\\Cache|pnpm\\store|uv\\cache|NuGet\\v3-cache|Temp\\pip-)|Roaming\\npm-cache)\\.*'

# Explicit non-AppData application cache roots (must stay in sync with the
# ApplicationCache cleaner targets).
$script:N13SteamHtmlCacheRegex = '^C:\\Program Files \(x86\)\\Steam\\htmlcache(\\|$)'
$script:N13EpicWebCacheRegex = '^C:\\Users\\[^\\]+\\AppData\\Local\\EpicGamesLauncher\\Saved\\webcache(\\|$)'
$script:N13AppCacheAnchorRegex = $script:N13AppCacheVendorRegex + '|' + $script:N13SteamHtmlCacheRegex + '|' + $script:N13EpicWebCacheRegex

function Get-N13FileClassification {
    <#
        Returns Category, Risk, Rebuildable and Reason for a single path.
        Read-only. Used both for reporting and for deletion authorization.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    $p = $Path
    $name = [System.IO.Path]::GetFileName($p)
    $result = [pscustomobject]@{
        Path        = $p
        Category    = 'Unknown'
        Risk        = 'High'
        Rebuildable = $false
        Reason      = 'Unrecognized location'
    }

    # --- Explicitly protected / personal data (highest priority) -------------
    if ($p -match '(?i)\\(GameLoop|TxGameAssistant|GameAssist)(\\|$)') {
        $result.Category = 'Protected'; $result.Risk = 'Protected'; $result.Reason = 'GameLoop/TxGameAssistant is excluded from all operations'; return $result
    }
    if ($p -match '(?i)^C:\\Program Files\\Tencent(\\|$)' -or $p -match '(?i)^C:\\ProgramData\\Tencent(\\|$)' -or $p -match '(?i)^C:\\Users\\[^\\]+\\AppData\\Roaming\\Tencent(\\|$)') {
        $result.Category = 'Protected'; $result.Risk = 'Protected'; $result.Reason = 'Tencent/GameLoop application data is protected'; return $result
    }
    if ($p -match '(?i)^C:\\Windows\\WinSxS(\\|$)' -or $p -match '(?i)^C:\\Windows\\Installer(\\|$)' -or
        $p -match '(?i)^C:\\Windows\\System32(\\|$)' -or $p -match '(?i)^C:\\Windows\\SysWOW64(\\|$)' -or
        $p -match '(?i)^C:\\Windows\\Boot(\\|$)' -or $p -match '(?i)^C:\\Recovery(\\|$)' -or
        $p -match '(?i)^C:\\System Volume Information(\\|$)' -or $p -match '(?i)^C:\\\$Recycle\.Bin(\\|$)') {
        $result.Category = 'Protected'; $result.Risk = 'Protected'; $result.Reason = 'Essential Windows or recovery component'; return $result
    }
    if ($p -match '(?i)^C:\\Users\\[^\\]+\\(Documents|Desktop|Downloads|Pictures|Videos|Music|OneDrive[^\\]*|Dropbox|Google Drive|source|repos|projects|workspace|\.ssh|\.git)(\\|$)') {
        $result.Category = 'Personal'; $result.Risk = 'Protected'; $result.Reason = 'Personal or development data'; return $result
    }
    if ($name -and (Test-N13NameMatch -Name $name -Patterns $script:N13BlockedFileNamePatterns)) {
        $result.Category = 'Protected'; $result.Risk = 'Protected'; $result.Reason = 'Protected system or archive file type'; return $result
    }
    if ($p -match '(?i)\.(db|sqlite|sqlite3|mdb|accdb)$' -and -not ($p -match '(?i)\\Explorer\\(thumb|icon)cache_[^\\]+\.db$')) {
        $result.Category = 'Protected'; $result.Risk = 'Protected'; $result.Reason = 'Application database'; return $result
    }

    # --- Browser cache vs. browser personal data ----------------------------
    if ($p -match $script:N13BrowserVendorRegex) {
        if ($p -match $script:N13BrowserSensitiveRegex) {
            $result.Category = 'Personal'; $result.Risk = 'Protected'; $result.Rebuildable = $false; $result.Reason = 'Browser cookies, passwords, history or profile data'; return $result
        }
        if ($p -match $script:N13BrowserCacheSegmentRegex) {
            $result.Category = 'BrowserCache'; $result.Risk = 'Safe'; $result.Rebuildable = $true; $result.Reason = 'Rebuildable browser cache'; return $result
        }
        $result.Category = 'Personal'; $result.Risk = 'High'; $result.Reason = 'Browser profile content outside approved cache directories'; return $result
    }

    # --- Windows component caches -------------------------------------------
    if ($p -match '(?i)^C:\\Windows\\Prefetch\\[^\\]+\.pf$') {
        $result.Category = 'Prefetch'; $result.Risk = 'Safe'; $result.Rebuildable = $true; $result.Reason = 'Prefetch trace (.pf)'; return $result
    }
    if ($p -match '(?i)\\Explorer\\(thumb|icon)cache_[^\\]+\.db$') {
        $result.Category = 'ThumbnailCache'; $result.Risk = 'Safe'; $result.Rebuildable = $true; $result.Reason = 'Thumbnail/icon cache database'; return $result
    }
    if ($p -match '(?i)^C:\\Windows\\SoftwareDistribution\\Download(\\|$)') {
        $result.Category = 'WindowsUpdateCache'; $result.Risk = 'Medium'; $result.Rebuildable = $true; $result.Reason = 'Windows Update download cache (re-downloadable)'; return $result
    }
    if ($p -match '(?i)\\DeliveryOptimization\\(Cache|CacheData)(\\|$)') {
        $result.Category = 'DeliveryOptimization'; $result.Risk = 'Medium'; $result.Rebuildable = $true; $result.Reason = 'Delivery Optimization cache'; return $result
    }
    if ($p -match '(?i)\\WER\\(ReportArchive|ReportQueue|Temp|LocalDumps)(\\|$)') {
        $result.Category = 'ErrorReports'; $result.Risk = 'Safe'; $result.Rebuildable = $false; $result.Reason = 'Windows Error Reporting archive'; return $result
    }
    if ($p -match '(?i)^C:\\Windows\\Minidump\\.*\.dmp$' -or $p -match '(?i)\\CrashDumps\\.*\.(dmp|mdmp)$') {
        $result.Category = 'CrashDumps'; $result.Risk = 'Low'; $result.Rebuildable = $false; $result.Reason = 'Diagnostic crash dump'; return $result
    }
    if ($p -match '(?i)^C:\\Windows\\Logs\\.*\.(log|etl|cab)$') {
        $result.Category = 'OldLogs'; $result.Risk = 'Safe'; $result.Rebuildable = $false; $result.Reason = 'Windows diagnostic log'; return $result
    }
    if ($p -match '(?i)^C:\\Windows\\Temp(\\|$)') {
        $result.Category = 'WindowsTemp'; $result.Risk = 'Safe'; $result.Rebuildable = $false; $result.Reason = 'Windows temporary directory'; return $result
    }
    if ($p -match '(?i)^C:\\Users\\[^\\]+\\AppData\\Local\\Temp(\\|$)') {
        $result.Category = 'UserTemp'; $result.Risk = 'Safe'; $result.Rebuildable = $false; $result.Reason = 'User temporary directory'; return $result
    }

    # --- Rebuildable shader caches ------------------------------------------
    if ($p -match '(?i)^C:\\Users\\[^\\]+\\AppData\\Local\\(D3DSCache|NVIDIA\\(DXCache|GLCache|ComputeCache)|AMD\\(DxCache|GLCache|VkCache)|Intel\\ShaderCache)(\\|$)' -or
        $p -match '(?i)^C:\\Users\\[^\\]+\\AppData\\Local\\Microsoft\\DirectX\\(ShaderCache|UserGpuCache)(\\|$)' -or
        $p -match '(?i)^C:\\Program Files \(x86\)\\Steam\\steamapps\\shadercache(\\|$)') {
        $result.Category = 'ShaderCache'; $result.Risk = 'Safe'; $result.Rebuildable = $true; $result.Reason = 'GPU shader cache (regenerated automatically)'; return $result
    }

    # --- Development package-manager caches ---------------------------------
    if ($p -match $script:N13DevCacheRootRegex) {
        $result.Category = 'DevCache'; $result.Risk = 'Medium'; $result.Rebuildable = $true; $result.Reason = 'Package-manager download cache (re-downloadable)'; return $result
    }

    # --- Application caches (only recognized cache segments) ----------------
    if ($p -match $script:N13SteamHtmlCacheRegex) {
        $result.Category = 'ApplicationCache'; $result.Risk = 'Low'; $result.Rebuildable = $true; $result.Reason = 'Steam HTML/browser cache (rebuildable)'; return $result
    }
    if ($p -match $script:N13EpicWebCacheRegex) {
        $result.Category = 'ApplicationCache'; $result.Risk = 'Low'; $result.Rebuildable = $true; $result.Reason = 'Epic Games Launcher web cache (rebuildable)'; return $result
    }
    if ($p -match $script:N13AppCacheVendorRegex) {
        if ($p -match '(?i)\\(Cache|Code Cache|GPUCache|ShaderCache|CachedData|CachedExtensionVSIXs|CacheStorage|Service Worker\\CacheStorage|blob_storage|Crashpad|logs)(\\|$)') {
            $result.Category = 'ApplicationCache'; $result.Risk = 'Low'; $result.Rebuildable = $true; $result.Reason = 'Rebuildable application cache'; return $result
        }
        $result.Category = 'ApplicationData'; $result.Risk = 'High'; $result.Reason = 'Application data outside recognized cache directories'; return $result
    }

    if ($p -match '(?i)^C:\\\$Recycle\.Bin(\\|$)') {
        $result.Category = 'RecycleBin'; $result.Risk = 'High'; $result.Rebuildable = $false; $result.Reason = 'Recycle Bin (Shell API only)'; return $result
    }

    return $result
}

function Test-N13CategoryOwnership {
    <# True only when the classifier agrees that a path belongs to a category. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Category
    )
    $c = Get-N13FileClassification -Path $Path
    if ($c.Category -eq $Category) { return $true }
    # Temp categories: a path directly in the temp root or a subdirectory.
    if ($Category -eq 'UserTemp' -and $c.Category -eq 'UserTemp') { return $true }
    if ($Category -eq 'WindowsTemp' -and $c.Category -eq 'WindowsTemp') { return $true }
    return $false
}
