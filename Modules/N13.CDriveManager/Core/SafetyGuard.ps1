# ==============================================================================
# N13 C: Drive Manager - Centralized safety guard
# EVERY deletion must pass through Test-N13DeletionAllowed. Cleaners may not
# delete directly and may not bypass these checks.
# ==============================================================================

$script:N13UserProfile = $env:USERPROFILE
$script:N13ReparseCache = @{}

# Category -> static anchor. A cleaner-supplied path is only acceptable when it
# matches the independent anchor for its category (defense in depth).
$script:N13CategoryAnchors = @{
    UserTemp             = '^C:\\Users\\[^\\]+\\AppData\\Local\\Temp(\\|$)'
    WindowsTemp          = '^C:\\Windows\\Temp(\\|$)'
    WindowsUpdateCache   = '^C:\\Windows\\SoftwareDistribution\\Download(\\|$)'
    DeliveryOptimization = '^C:\\(Windows\\SoftwareDistribution\\DeliveryOptimization|Windows\\ServiceProfiles\\NetworkService\\AppData\\Local\\Microsoft\\Windows\\DeliveryOptimization|ProgramData\\Microsoft\\Windows\\DeliveryOptimization)(\\|$)'
    BrowserCache         = $script:N13BrowserVendorRegex
    ApplicationCache     = $script:N13AppCacheAnchorRegex
    ShaderCache          = '^C:\\(Users\\[^\\]+\\AppData\\Local\\(D3DSCache|NVIDIA\\(DXCache|GLCache|ComputeCache)|AMD\\(DxCache|GLCache|VkCache)|Intel\\ShaderCache|Microsoft\\DirectX\\(ShaderCache|UserGpuCache))|Program Files \(x86\)\\Steam\\steamapps\\shadercache)(\\|$)'
    ThumbnailCache       = '^C:\\Users\\[^\\]+\\AppData\\Local\\Microsoft\\Windows\\Explorer(\\|$)'
    ErrorReports         = '^C:\\(ProgramData\\Microsoft\\Windows\\WER|Windows\\WER|Users\\[^\\]+\\AppData\\(Local|Roaming)\\Microsoft\\Windows\\WER)(\\|$)'
    OldLogs              = '^C:\\Windows\\Logs(\\|$)'
    Prefetch             = '^C:\\Windows\\Prefetch(\\|$)'
    CrashDumps           = '^C:\\(Users\\[^\\]+\\AppData\\Local\\CrashDumps|Windows\\Minidump)(\\|$)'
    DevCache             = $script:N13DevCacheRootRegex
}

$script:N13ProtectedPathPatterns = @(
    '(?i)^C:\\Windows\\WinSxS(\\|$)'
    '(?i)^C:\\Windows\\System32(\\|$)'
    '(?i)^C:\\Windows\\SysWOW64(\\|$)'
    '(?i)^C:\\Windows\\Installer(\\|$)'
    '(?i)^C:\\Windows\\Boot(\\|$)'
    '(?i)^C:\\Windows\\servicing(\\|$)'
    '(?i)^C:\\Windows\\assembly(\\|$)'
    '(?i)^C:\\Windows\\Microsoft\.NET(\\|$)'
    '(?i)^C:\\Windows\\SystemApps(\\|$)'
    '(?i)^C:\\Windows\\Fonts(\\|$)'
    '(?i)^C:\\Windows\\CSC(\\|$)'
    '(?i)^C:\\Windows\\security(\\|$)'
    '(?i)^C:\\Windows\\LiveKernelReports(\\|$)'
    '(?i)^C:\\Recovery(\\|$)'
    '(?i)^C:\\System Volume Information(\\|$)'
    '(?i)^C:\\\$Recycle\.Bin(\\|$)'
    '(?i)^C:\\\$WinREAgent(\\|$)'
    '(?i)^C:\\\$Windows\.~BT(\\|$)'
    '(?i)^C:\\\$Windows\.~WS(\\|$)'
    '(?i)^C:\\pagefile\.sys$'
    '(?i)^C:\\hiberfil\.sys$'
    '(?i)^C:\\swapfile\.sys$'
    '(?i)^C:\\DumpStack\.log(\.tmp)?$'
    '(?i)^C:\\Program Files\\Tencent(\\|$)'
    '(?i)^C:\\ProgramData\\Tencent(\\|$)'
    '(?i)^C:\\Users\\[^\\]+\\AppData\\Roaming\\Tencent(\\|$)'
    '(?i)\\(GameLoop|TxGameAssistant|GameAssist)(\\|$)'
    '(?i)^C:\\Users\\[^\\]+\\(Documents|Desktop|Downloads|Pictures|Videos|Music|OneDrive[^\\]*|Dropbox|Google Drive|source|repos|projects|workspace|\.ssh|\.git|Virtual Machines|VirtualBox VMs)(\\|$)'
    '(?i)\\(Virtual Machines|VirtualBox VMs|VMware|Hyper-V|Docker)(\\|$)'
    '(?i)\.(vhd|vhdx|vmdk|vdi|ova|iso|wim|esd)$'
)

$script:N13NeverDeleteDirectories = @(
    'C:\', 'C:\Windows', 'C:\Windows\Temp', 'C:\Windows\Prefetch', 'C:\Windows\Logs',
    'C:\Windows\SoftwareDistribution', 'C:\Windows\SoftwareDistribution\Download',
    'C:\ProgramData', 'C:\Program Files', 'C:\Program Files (x86)',
    'C:\Users', 'C:\Users\Public', 'C:\Users\Default', 'C:\Users\All Users',
    'C:\ProgramData\Microsoft', 'C:\ProgramData\Microsoft\Windows',
    'C:\ProgramData\Microsoft\Windows\WER'
)

function Resolve-N13CanonicalPath {
    <#
        Canonicalizes a path and rejects ambiguous/unsafe forms:
        relative paths, drive-relative paths, UNC, alternate data streams,
        8.3 short-name segments and non-C: volumes.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    try {
        if ($Path -match '^[A-Za-z]:(?![\\/])') { return $null }
        if ($Path -match '^[\\/]{2}') { return $null }
        $full = [System.IO.Path]::GetFullPath($Path)
    }
    catch { return $null }
    if ($full -match '^[A-Za-z]:$') { $full += '\' }
    while ($full.Length -gt 3 -and ($full.EndsWith('\') -or $full.EndsWith('/'))) {
        $full = $full.Substring(0, $full.Length - 1)
    }
    if ($full -match '~\d') { return $null }
    if ($full -match '^[A-Za-z]:\\.*:') { return $null }
    if ($full.Substring(0, 2) -ine 'C:') { return $null }
    return $full
}

function Get-N13CategoryAnchor {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Category)
    if ($script:N13CategoryAnchors.ContainsKey($Category)) { return $script:N13CategoryAnchors[$Category] }
    return $null
}

function Test-N13ProtectedPath {
    <# Returns a human-readable protection reason, or $null when not protected. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    $p = $Path
    foreach ($pattern in $script:N13ProtectedPathPatterns) {
        if ($p -match $pattern) { return ('Protected location: {0}' -f $pattern) }
    }
    $name = [System.IO.Path]::GetFileName($p)
    if ($name -and (Test-N13NameMatch -Name $name -Patterns $script:N13BlockedFileNamePatterns)) {
        return ('Protected file type: {0}' -f $name)
    }
    return $null
}

function Test-N13ReparseChain {
    <#
        True when the path itself or any ancestor up to C:\ is a reparse point.
        Directory results are cached for the duration of the process.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    $current = $Path
    try {
        if (Test-Path -LiteralPath $Path -PathType Leaf) {
            $fi = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
            if (($fi.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return $true }
            $current = $fi.DirectoryName
        }
        elseif (Test-Path -LiteralPath $Path -PathType Container) {
            $current = ([System.IO.DirectoryInfo]$Path).FullName
        }
    }
    catch { }

    while ($current -and $current.Length -gt 3) {
        if ($script:N13ReparseCache.ContainsKey($current)) {
            if ($script:N13ReparseCache[$current]) { return $true }
        }
        else {
            $isReparse = $false
            try {
                $item = Get-Item -LiteralPath $current -Force -ErrorAction Stop
                $isReparse = (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
            }
            catch { $isReparse = $false }
            $script:N13ReparseCache[$current] = $isReparse
            if ($isReparse) { return $true }
        }
        try { $current = [System.IO.Directory]::GetParent($current).FullName } catch { break }
    }
    return $false
}

function Get-N13FileState {
    <# Returns Free, Locked, Denied or Missing. Never modifies the file. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return 'Missing' }
    try {
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        $fs.Dispose()
        return 'Free'
    }
    catch [System.UnauthorizedAccessException] { return 'Denied' }
    catch [System.IO.IOException] { return 'Locked' }
    catch { return 'Denied' }
}

function Test-N13DeletionAllowed {
    <#
        The single authorization gate for file deletion.
        Returns an object: Allowed, Reason, CanonicalPath, LogicalBytes,
        AllocatedBytes, Classification, FileState.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Category,
        [double]$MinAgeHours = 0,
        [switch]$AllowDirectory,
        [switch]$SkipLockCheck
    )

    $deny = {
        param($reason, $canonical)
        [pscustomobject]@{
            Allowed = $false; Reason = $reason; CanonicalPath = $canonical
            LogicalBytes = [long]0; AllocatedBytes = [long]0
            Classification = $null; FileState = 'Unknown'
        }
    }

    if ($Category -eq 'RecycleBin') { return (& $deny 'Recycle Bin must be emptied through the Shell API, not file deletion.' $Path) }
    if ($Category -eq 'WinSxS') { return (& $deny 'WinSxS is serviced only by DISM; manual deletion is forbidden.' $Path) }

    $canonical = Resolve-N13CanonicalPath -Path $Path
    if (-not $canonical) { return (& $deny 'Path is not a canonical path on C: (relative, UNC, ADS, short name or other drive).' $Path) }

    $protected = Test-N13ProtectedPath -Path $canonical
    if ($protected) { return (& $deny $protected $canonical) }

    $anchor = Get-N13CategoryAnchor -Category $Category
    if (-not $anchor) { return (& $deny ('Unknown cleanup category: {0}' -f $Category) $canonical) }
    if ($canonical -notmatch $anchor) { return (& $deny ('Path is outside the approved root for category {0}.' -f $Category) $canonical) }

    if (Test-N13ReparseChain -Path $canonical) { return (& $deny 'Path traverses a reparse point or junction.' $canonical) }

    if (-not (Test-Path -LiteralPath $canonical)) { return (& $deny 'Path does not exist.' $canonical) }

    $item = Get-Item -LiteralPath $canonical -Force -ErrorAction SilentlyContinue
    if (-not $item) { return (& $deny 'Path could not be inspected.' $canonical) }

    if ($item.PSIsContainer) {
        if (-not $AllowDirectory) { return (& $deny 'Directories are not deleted by the file deletion engine.' $canonical) }
        if ($script:N13NeverDeleteDirectories -contains $canonical) { return (& $deny 'Refusing to delete an approved root directory.' $canonical) }
    }

    $classification = Get-N13FileClassification -Path $canonical
    if ($classification.Risk -eq 'Protected' -or $classification.Category -eq 'Protected' -or $classification.Category -eq 'Personal') {
        return (& $deny ('Classification blocks deletion: {0}' -f $classification.Reason) $canonical)
    }
    if ($classification.Category -ne $Category) {
        return (& $deny ('Classifier mismatch: path is {0}, category is {1}.' -f $classification.Category, $Category) $canonical)
    }

    $logical = [long]0
    $alloc = [long]0
    if (-not $item.PSIsContainer) {
        $logical = [long]$item.Length
        $alloc = Get-N13AllocatedSize -Path $canonical
        if ($alloc -lt 0) { $alloc = $logical }
        if ($MinAgeHours -gt 0) {
            $cutoff = (Get-Date).ToUniversalTime().AddHours(-$MinAgeHours)
            if ($item.LastWriteTimeUtc -ge $cutoff) {
                return (& $deny ('File is newer than the {0} hour safety window.' -f $MinAgeHours) $canonical)
            }
        }
    }

    $state = 'Directory'
    if (-not $item.PSIsContainer -and -not $SkipLockCheck) {
        $state = Get-N13FileState -Path $canonical
        if ($state -eq 'Locked') { return (& $deny 'File is currently in use (locked).' $canonical) }
        if ($state -eq 'Denied') { return (& $deny 'Access denied while opening the file.' $canonical) }
        if ($state -eq 'Missing') { return (& $deny 'File disappeared before deletion.' $canonical) }
    }

    return [pscustomobject]@{
        Allowed        = $true
        Reason         = 'Approved'
        CanonicalPath  = $canonical
        LogicalBytes   = $logical
        AllocatedBytes = $alloc
        Classification = $classification
        FileState      = $state
    }
}

function Test-N13DirectoryRemovable {
    <# Authorizes removal of an EMPTY directory inside an approved category root. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Category
    )
    $canonical = Resolve-N13CanonicalPath -Path $Path
    if (-not $canonical) { return $false }
    if (Test-N13ProtectedPath -Path $canonical) { return $false }
    if ($script:N13NeverDeleteDirectories -contains $canonical) { return $false }
    $anchor = Get-N13CategoryAnchor -Category $Category
    if (-not $anchor -or $canonical -notmatch $anchor) { return $false }
    if (Test-N13ReparseChain -Path $canonical) { return $false }
    try {
        $dir = [System.IO.DirectoryInfo]$canonical
        if (-not $dir.Exists) { return $false }
        if (($dir.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return $false }
        foreach ($e in $dir.EnumerateFileSystemInfos()) { return $false }
        return $true
    }
    catch { return $false }
}

function Get-N13ProtectedInventory {
    <# Read-only inventory of protected locations for the audit report. #>
    [CmdletBinding()]
    param()
    $items = @(
        @{ Path = 'C:\Windows\WinSxS'; Reason = 'Component store - DISM only' }
        @{ Path = 'C:\Windows\System32'; Reason = 'Operating system binaries' }
        @{ Path = 'C:\Windows\Installer'; Reason = 'Windows Installer cache (uninstall/repair)' }
        @{ Path = 'C:\Windows\System32\DriverStore'; Reason = 'Driver store' }
        @{ Path = 'C:\Windows\Boot'; Reason = 'Boot files' }
        @{ Path = 'C:\Recovery'; Reason = 'Recovery environment' }
        @{ Path = 'C:\System Volume Information'; Reason = 'Restore points / VSS' }
        @{ Path = 'C:\$Recycle.Bin'; Reason = 'Recycle Bin - Shell API only' }
        @{ Path = 'C:\Program Files\Tencent'; Reason = 'GameLoop / TxGameAssistant - excluded' }
        @{ Path = 'C:\ProgramData\Tencent'; Reason = 'GameLoop / TxGameAssistant - excluded' }
        @{ Path = (Join-Path $env:APPDATA 'Tencent'); Reason = 'GameLoop / TxGameAssistant - excluded' }
    )
    $out = New-Object 'System.Collections.Generic.List[object]'
    foreach ($i in $items) {
        $exists = Test-Path -LiteralPath $i.Path
        $out.Add([pscustomobject]@{ Path = $i.Path; Reason = $i.Reason; Exists = $exists })
    }
    return $out
}
