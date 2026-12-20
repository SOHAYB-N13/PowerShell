# ═══════════════════════════════════════════════════════════════════════════════
# N13 Deep Application Uninstaller - Core infrastructure
# -------------------------------------------------------------------------------
# Loaded by Modules\app-uninstaller.ps1 (dot-sourced from admin.ps1).
# This file only DEFINES functions. No inventory scans, no disk walks and no
# external process calls happen while the profile is loading.
# ═══════════════════════════════════════════════════════════════════════════════

$__auAuditRoot = if ($env:N13AU_AUDIT_ROOT) {
    $env:N13AU_AUDIT_ROOT
} else {
    Join-Path $HOME 'Documents\PowerShell\UninstallAudit'
}

$global:__N13AU = @{
    Version         = '3.0.0'
    AuditRoot       = $__auAuditRoot
    QuarantineRoot  = (Join-Path $__auAuditRoot 'quarantine')
    BackupRoot      = (Join-Path $__auAuditRoot 'registry-backups')
    CacheRoot       = (Join-Path $__auAuditRoot 'cache')
    Inventory       = $null
    InventoryAt     = $null
    InventoryTiming = $null
    PathSizeCache   = @{}
    ProcessCache    = $null
    ServiceCache    = $null
    DriverCache     = $null
    TaskCache       = $null
    SignatureCache  = @{}
    ReferenceCache  = @{}
    NativeTypes     = $false
    Config          = @{
        InventoryTtlSeconds      = 120
        WingetCacheHours         = 24
        ProcessTimeoutMinutes    = 30
        MaxQuarantineBytes       = 5GB
        MaxAuditFileBytes        = 25MB
        MaxFileWalkEntries       = 250000
        MaxUserDataInspection    = 2500
        RegistrySearchTimeoutMs  = 30000
        DeepRegistrySearch       = $true
        GenerateMarkdownReport   = $true
        GenerateJsonReport       = $true
        CreateRestorePoint       = $true
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
# State / paths
# ═══════════════════════════════════════════════════════════════════════════════

function Get-AUState {
    [CmdletBinding()]
    param()
    if (-not $global:__N13AU) {
        throw 'N13 App Uninstaller state was lost. Reload the profile (reload) and try again.'
    }
    return $global:__N13AU
}

function Get-AUConfig {
    [CmdletBinding()]
    param([string]$Name)
    $state = Get-AUState
    if ($Name) { return $state.Config[$Name] }
    return $state.Config
}

function Initialize-AUDirectory {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        # New-Item has no -LiteralPath, so brackets in a path would be treated
        # as wildcards. Use the .NET API for a strictly literal creation.
        $null = [System.IO.Directory]::CreateDirectory($Path)
    }
    return $Path
}

function Initialize-AUEnvironment {
    [CmdletBinding()]
    param()
    $state = Get-AUState
    foreach ($p in @($state.AuditRoot, $state.QuarantineRoot, $state.BackupRoot, $state.CacheRoot)) {
        $null = Initialize-AUDirectory -Path $p
    }
    return $state.AuditRoot
}

function Test-AUAdministrator {
    [CmdletBinding()]
    param()
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = [Security.Principal.WindowsPrincipal]::new($id)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    catch { return $false }
}

function Test-AUInteractive {
    [CmdletBinding()]
    param()
    try {
        if ([Console]::IsInputRedirected -and -not $Host.UI.RawUI) { return $false }
        return $true
    }
    catch { return $false }
}

# ═══════════════════════════════════════════════════════════════════════════════
# Logging / audit session
# ═══════════════════════════════════════════════════════════════════════════════

function Write-AUConsole {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)][AllowEmptyString()][string]$Message = '',
        [ValidateSet('Info', 'Ok', 'Warn', 'Error', 'Step', 'Detail', 'Title', 'Muted')]
        [string]$Level = 'Info',
        [switch]$NoNewline
    )
    $color = switch ($Level) {
        'Ok'     { 'Green' }
        'Warn'   { 'Yellow' }
        'Error'  { 'Red' }
        'Step'   { 'Cyan' }
        'Detail' { 'DarkGray' }
        'Title'  { 'Cyan' }
        'Muted'  { 'DarkGray' }
        default  { 'Gray' }
    }
    if ($NoNewline) { Write-Host $Message -ForegroundColor $color -NoNewline }
    else { Write-Host $Message -ForegroundColor $color }
}

function Write-AUEvent {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Type,
        [hashtable]$Data = @{},
        [string]$Message
    )
    try {
        $record = [ordered]@{
            time    = (Get-Date).ToString('o')
            type    = $Type
            message = $Message
            data    = $Data
        }
        $json = $record | ConvertTo-Json -Depth 12 -Compress
        Add-Content -LiteralPath $Path -Value $json -Encoding utf8 -ErrorAction Stop
    }
    catch { }
}

function Write-AULog {
    [CmdletBinding()]
    param(
        [string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR', 'DEBUG', 'STEP')][string]$Level = 'INFO',
        [hashtable]$Data = @{},
        [object]$Session
    )
    if ($Session -and $Session.EventsPath) {
        Write-AUEvent -Path $Session.EventsPath -Type $Level.ToLowerInvariant() -Message $Message -Data $Data
    }
    switch ($Level) {
        'ERROR' { Write-AUConsole "  x $Message" -Level Error }
        'WARN'  { Write-AUConsole "  ! $Message" -Level Warn }
        'STEP'  { Write-AUConsole "  > $Message" -Level Step }
        'DEBUG' { Write-Verbose $Message }
        default { Write-Verbose $Message }
    }
}

function New-AUSession {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Application,
        [ValidateSet('Plan', 'Standard', 'Deep', 'ResidualOnly')][string]$Mode = 'Deep'
    )
    $auditRoot = Initialize-AUEnvironment
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $slug = ConvertTo-AUSafeName -Text $Application.Name -MaxLength 48
    $id = '{0}_{1}_{2}' -f $stamp, $slug, ([guid]::NewGuid().ToString('N').Substring(0, 6))
    $root = Join-Path $auditRoot $id
    $null = Initialize-AUDirectory -Path $root

    $session = [pscustomobject]@{
        Id            = $id
        Started       = (Get-Date)
        Application   = $Application
        Mode          = $Mode
        Root          = $root
        EventsPath    = (Join-Path $root 'events.jsonl')
        ManifestPath  = (Join-Path $root 'manifest.json')
        RegistryDir   = (Join-Path $root 'registry-backups')
        QuarantineDir = (Join-Path $root 'quarantine')
        ReportsDir    = $root
        State         = @{
            Events      = [System.Collections.Generic.List[object]]::new()
            Removed     = [System.Collections.Generic.List[object]]::new()
            Skipped     = [System.Collections.Generic.List[object]]::new()
            Failed      = [System.Collections.Generic.List[object]]::new()
            PendingBoot = [System.Collections.Generic.List[object]]::new()
            Warnings    = [System.Collections.Generic.List[string]]::new()
            FileMoves   = [System.Collections.Generic.List[object]]::new()
            RegistryExports = @{}
            RestorePoint = $null
            Native      = $null
            Verification = $null
        }
        Audit         = [ordered]@{
            sessionId       = $id
            toolVersion     = (Get-AUState).Version
            started         = (Get-Date).ToString('o')
            mode            = $Mode
            user            = [Environment]::UserName
            computer        = [Environment]::MachineName
            isAdministrator = (Test-AUAdministrator)
            powershell      = $PSVersionTable.PSVersion.ToString()
            application     = $null
            nativeUninstall = $null
            plan            = $null
            actions         = @()
            skipped         = @()
            failures        = @()
            pendingReboot   = @()
            warnings        = @()
            verification    = $null
        }
    }

    $null = Initialize-AUDirectory -Path $session.RegistryDir
    $null = Initialize-AUDirectory -Path $session.QuarantineDir
    Write-AUEvent -Path $session.EventsPath -Type 'session-start' -Message "Removal session started for $($Application.Name)" -Data @{
        sessionId = $id
        mode      = $Mode
        app       = $Application.Name
    }
    return $session
}

function Add-AUSessionAction {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Session,
        [Parameter(Mandatory)][string]$Kind,
        [Parameter(Mandatory)][string]$Target,
        [ValidateSet('Removed', 'Quarantined', 'Skipped', 'Failed', 'PendingReboot', 'ManualReview')]
        [string]$Status = 'Removed',
        [string]$Reason,
        [hashtable]$Data = @{}
    )
    $entry = [ordered]@{
        time   = (Get-Date).ToString('o')
        kind   = $Kind
        target = $Target
        status = $Status
        reason = $Reason
        data   = $Data
    }
    $Session.State.Removed.Add([pscustomobject]$entry) | Out-Null
    switch ($Status) {
        'Skipped'       { $Session.State.Skipped.Add([pscustomobject]$entry) | Out-Null }
        'Failed'        { $Session.State.Failed.Add([pscustomobject]$entry) | Out-Null }
        'PendingReboot' { $Session.State.PendingBoot.Add([pscustomobject]$entry) | Out-Null }
    }
    if ($Session.Audit) {
        $Session.Audit.actions = @($Session.Audit.actions) + @($entry)
    }
    Write-AUEvent -Path $Session.EventsPath -Type ('action-' + $Status.ToLowerInvariant()) -Message $Reason -Data @{
        kind   = $Kind
        target = $Target
        reason = $Reason
        data   = $Data
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
# String / path helpers
# ═══════════════════════════════════════════════════════════════════════════════

function ConvertTo-AUSafeName {
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$Text,
        [int]$MaxLength = 60
    )
    if ([string]::IsNullOrWhiteSpace($Text)) { return 'unknown' }
    $safe = $Text -replace '[<>:"/\\|?*\x00-\x1F]', '_'
    $safe = $safe -replace '\s+', ' '
    $safe = $safe.Trim(' ', '.')
    if ($safe.Length -gt $MaxLength) { $safe = $safe.Substring(0, $MaxLength).Trim() }
    if (-not $safe) { $safe = 'unknown' }
    return $safe
}

function Get-AUNormalizedName {
    [CmdletBinding()]
    param([AllowEmptyString()][string]$Text)
    if (-not $Text) { return '' }
    $t = $Text.ToLowerInvariant()
    $t = $t -replace '[™®©]', ' '
    $t = $t -replace '\((x64|x86|32-bit|64-bit|arm64)\)', ' '
    $t = $t -replace '\b(version|ver|v)\s*\d+(\.\d+)*\b', ' '
    $t = $t -replace '\b\d+(\.\d+){1,4}\b', ' '
    $t = $t -replace '\b(microsoft|windows|application|app|desktop|client|setup|installer|edition|professional|premium|ultimate|home|business|free|trial)\b', ' '
    $t = $t -replace '[^a-z0-9]+', ' '
    return ($t.Trim() -replace '\s+', ' ')
}

function Get-AUNameTokens {
    [CmdletBinding()]
    param([AllowEmptyString()][string]$Text)
    $norm = Get-AUNormalizedName -Text $Text
    if (-not $norm) { return @() }
    return @($norm.Split(' ', [StringSplitOptions]::RemoveEmptyEntries) | Where-Object { $_.Length -ge 2 })
}

function Get-AUVendorToken {
    [CmdletBinding()]
    param([AllowEmptyString()][string]$Publisher)
    if (-not $Publisher) { return '' }
    $p = $Publisher -replace '[™®©]', ' '
    $p = $p -replace '\b(inc|incorporated|corp|corporation|llc|ltd|limited|gmbh|ag|sa|sas|bv|oy|ab|co|company|technologies|technology|software|systems|studios?|labs?|group|international)\b\.?', ' '
    $p = $p -replace '[^A-Za-z0-9 ]+', ' '
    $token = ($p.Trim() -split '\s+')[0]
    if (-not $token -or $token.Length -lt 2) { return '' }
    return $token
}

function ConvertTo-AUPathKey {
    [CmdletBinding()]
    param([AllowEmptyString()][string]$Path)
    if (-not $Path) { return '' }
    $p = $Path.Trim().Trim('"')
    $p = $p -replace '/', '\'
    $p = $p -replace '\\+', '\'
    if ($p.Length -gt 3) { $p = $p.TrimEnd('\') }
    return $p.ToLowerInvariant()
}

function Test-AUPathEqual {
    [CmdletBinding()]
    param([string]$Path1, [string]$Path2)
    if (-not $Path1 -or -not $Path2) { return $false }
    return (ConvertTo-AUPathKey -Path $Path1) -eq (ConvertTo-AUPathKey -Path $Path2)
}

function Test-AUPathUnder {
    [CmdletBinding()]
    param(
        [string]$Path,
        [string]$Parent,
        [switch]$AllowEqual
    )
    if (-not $Path -or -not $Parent) { return $false }
    $p = (ConvertTo-AUPathKey -Path $Path)
    $r = (ConvertTo-AUPathKey -Path $Parent)
    if (-not $p -or -not $r) { return $false }
    if ($p -eq $r) { return [bool]$AllowEqual }
    if (-not $r.EndsWith('\')) { $r += '\' }
    return $p.StartsWith($r, [StringComparison]::OrdinalIgnoreCase)
}

function Resolve-AUExistingPath {
    [CmdletBinding()]
    param([AllowEmptyString()][string]$Path)
    if (-not $Path) { return $null }
    $clean = $Path.Trim().Trim('"')
    if (-not $clean) { return $null }
    try {
        if (Test-Path -LiteralPath $clean -ErrorAction Stop) {
            return (Get-Item -LiteralPath $clean -Force -ErrorAction Stop).FullName
        }
    }
    catch { }
    return $null
}

function Join-AUPathSafe {
    param([string]$Parent, [string]$Child)
    if (-not $Parent) { return $null }
    try { return [System.IO.Path]::Combine($Parent, $Child) } catch { return $null }
}

function Get-AUParentPath {
    [CmdletBinding()]
    param([AllowEmptyString()][string]$Path)
    if (-not $Path) { return $null }
    try {
        $dir = [System.IO.Path]::GetDirectoryName($Path)
        if ($dir) { return $dir.TrimEnd('\') }
        return $null
    }
    catch { return $null }
}

function Get-AULeafName {
    [CmdletBinding()]
    param([AllowEmptyString()][string]$Path)
    if (-not $Path) { return $null }
    try {
        $trimmed = $Path.TrimEnd('\', '/')
        if (-not $trimmed) { return $null }
        return [System.IO.Path]::GetFileName($trimmed)
    }
    catch { return $null }
}

function Format-AUSize {
    [CmdletBinding()]
    param([Nullable[long]]$Bytes)
    if ($null -eq $Bytes -or $Bytes -lt 0) { return '-' }
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    if ($Bytes -lt 1KB) { return ('{0} B' -f $Bytes) }
    if ($Bytes -lt 1MB) { return [string]::Format($inv, '{0:0.#} KB', ($Bytes / 1KB)) }
    if ($Bytes -lt 1GB) { return [string]::Format($inv, '{0:0.#} MB', ($Bytes / 1MB)) }
    if ($Bytes -lt 1TB) { return [string]::Format($inv, '{0:0.##} GB', ($Bytes / 1GB)) }
    return [string]::Format($inv, '{0:0.##} TB', ($Bytes / 1TB))
}

function Test-AUReparsePoint {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        return (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
    }
    catch { return $false }
}

function Test-AUReparseInAncestors {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [switch]$IncludeSelf
    )
    $current = if ($IncludeSelf) { $Path } else { Get-AUParentPath -Path $Path }
    $guard = 0
    while ($current -and $guard -lt 128) {
        $guard++
        try {
            $item = Get-Item -LiteralPath $current -Force -ErrorAction Stop
            if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return $true }
            $parent = Get-AUParentPath -Path $current
            if (-not $parent -or $parent -eq $current) { break }
            $current = $parent
        }
        catch { break }
    }
    return $false
}

function Get-AUPathSize {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [switch]$Refresh
    )
    $state = Get-AUState
    $key = ConvertTo-AUPathKey -Path $Path
    if (-not $Refresh -and $state.PathSizeCache.ContainsKey($key)) { return $state.PathSizeCache[$key] }
    $item = $null
    try { $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop } catch { return [long]0 }
    if (-not $item.PSIsContainer) {
        try { $size = [long]$item.Length } catch { $size = [long]0 }
        $state.PathSizeCache[$key] = $size
        return $size
    }
    if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        $state.PathSizeCache[$key] = [long]0
        return [long]0
    }
    $total = [long]0
    $stack = [System.Collections.Generic.Stack[System.IO.DirectoryInfo]]::new()
    $stack.Push([System.IO.DirectoryInfo]$item)
    $visited = 0
    $max = [int](Get-AUConfig -Name 'MaxFileWalkEntries')
    while ($stack.Count -gt 0 -and $visited -lt $max) {
        $dir = $stack.Pop()
        $visited++
        try {
            foreach ($entry in $dir.EnumerateFileSystemInfos()) {
                try {
                    if (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                    if (($entry.Attributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
                        $stack.Push([System.IO.DirectoryInfo]$entry)
                    }
                    else { $total += ([System.IO.FileInfo]$entry).Length }
                }
                catch { }
            }
        }
        catch { }
    }
    $state.PathSizeCache[$key] = $total
    return $total
}

function Get-AUPathEntries {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [int]$MaxDepth = 1
    )
    $result = [System.Collections.Generic.List[object]]::new()
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $result }
    $base = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (-not $base) { return $result }
    $queue = [System.Collections.Generic.Queue[object]]::new()
    $queue.Enqueue(@{ Dir = $base; Depth = 0 })
    while ($queue.Count -gt 0) {
        $node = $queue.Dequeue()
        if ($node.Depth -ge $MaxDepth) { continue }
        try {
            foreach ($entry in $node.Dir.EnumerateFileSystemInfos()) {
                try {
                    if (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                    $result.Add($entry) | Out-Null
                    if (($entry.Attributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
                        $queue.Enqueue(@{ Dir = [System.IO.DirectoryInfo]$entry; Depth = ($node.Depth + 1) })
                    }
                }
                catch { }
            }
        }
        catch { }
    }
    return $result
}

# ═══════════════════════════════════════════════════════════════════════════════
# Protected paths / deletion boundaries
# ═══════════════════════════════════════════════════════════════════════════════

function Get-AUProtectedRoots {
    [CmdletBinding()]
    param()
    $roots = [System.Collections.Generic.List[string]]::new()
    $add = {
        param([string]$p)
        if ($p) { $roots.Add($p) | Out-Null }
    }
    & $add $env:SystemDrive
    & $add $env:SystemRoot
    & $add (Join-Path $env:SystemRoot 'System32')
    & $add (Join-Path $env:SystemRoot 'SysWOW64')
    & $add (Join-Path $env:SystemRoot 'WinSxS')
    & $add (Join-Path $env:SystemRoot 'Installer')
    & $add (Join-Path $env:SystemRoot 'servicing')
    & $add $env:ProgramFiles
    & $add ${env:ProgramFiles(x86)}
    & $add (Join-Path $env:ProgramFiles 'Common Files')
    & $add (Join-Path ${env:ProgramFiles(x86)} 'Common Files')
    & $add (Join-Path $env:ProgramFiles 'WindowsApps')
    & $add $env:ProgramData
    & $add $env:USERPROFILE
    & $add (Join-Path $env:USERPROFILE 'AppData')
    & $add $env:LOCALAPPDATA
    & $add $env:APPDATA
    & $add (Join-Path $env:USERPROFILE 'AppData\LocalLow')
    & $add (Join-Path $env:USERPROFILE 'Documents')
    & $add (Join-Path $env:USERPROFILE 'Desktop')
    & $add (Join-Path $env:USERPROFILE 'Downloads')
    & $add (Join-Path $env:USERPROFILE 'Pictures')
    & $add (Join-Path $env:USERPROFILE 'Videos')
    & $add (Join-Path $env:USERPROFILE 'Music')
    & $add (Join-Path $env:USERPROFILE 'OneDrive')
    & $add (Join-Path $env:USERPROFILE '.ssh')
    & $add (Join-Path $env:USERPROFILE '.gnupg')
    & $add (Join-Path $env:ProgramData 'Microsoft')
    & $add (Join-Path $env:ProgramData 'Package Cache')
    & $add 'C:\Users'
    & $add 'C:\$Recycle.Bin'
    & $add 'C:\Recovery'
    & $add 'C:\System Volume Information'
    return @($roots | Where-Object { $_ } | Select-Object -Unique)
}

function Test-AUUserDataPath {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    $protected = @(
        (Join-Path $env:USERPROFILE 'Documents'),
        (Join-Path $env:USERPROFILE 'Desktop'),
        (Join-Path $env:USERPROFILE 'Downloads'),
        (Join-Path $env:USERPROFILE 'Pictures'),
        (Join-Path $env:USERPROFILE 'Videos'),
        (Join-Path $env:USERPROFILE 'Music'),
        (Join-Path $env:USERPROFILE 'OneDrive')
    )
    foreach ($p in $protected) {
        if (Test-AUPathUnder -Path $Path -Parent $p -AllowEqual) { return $true }
    }
    return $false
}

function Test-AUContainsUserDocuments {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [int]$MaxDepth = 4
    )
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $false }
    $state = Get-AUState
    $max = [int]$state.Config.MaxUserDataInspection
    $patterns = @(
        '*.doc', '*.docx', '*.xls', '*.xlsx', '*.ppt', '*.pptx', '*.pdf', '*.odt',
        '*.psd', '*.ai', '*.indd', '*.blend', '*.sav', '*.save', '*.srm', '*.psk',
        '*.kdbx', '*.pst', '*.ost', '*.eml', '*.msg', '*.ps1', '*.psm1', '*.py',
        '*.cs', '*.js', '*.ts', '*.sql', '*.bak', '*.backup', '*.vhdx'
    )
    $seen = 0
    $queue = [System.Collections.Generic.Queue[object]]::new()
    $queue.Enqueue(@{ Path = $Path; Depth = 0 })
    while ($queue.Count -gt 0 -and $seen -lt $max) {
        $node = $queue.Dequeue()
        if ($node.Depth -ge $MaxDepth) { continue }
        try {
            foreach ($entry in [System.IO.Directory]::EnumerateFileSystemEntries($node.Path)) {
                $seen++
                if ($seen -ge $max) { break }
                try {
                    $attr = [System.IO.File]::GetAttributes($entry)
                    if (($attr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                    if (($attr -band [System.IO.FileAttributes]::Directory) -ne 0) {
                        $queue.Enqueue(@{ Path = $entry; Depth = ($node.Depth + 1) })
                    }
                    else {
                        $name = [System.IO.Path]::GetFileName($entry)
                        foreach ($pattern in $patterns) {
                            if ($name -like $pattern) { return $true }
                        }
                        if ($name -ieq 'package.json' -or $name -ieq '.gitignore' -or $name -ieq 'go.mod' -or $name -ieq 'Cargo.toml') {
                            return $true
                        }
                    }
                }
                catch { }
            }
        }
        catch { }
    }
    return $false
}

function Test-AUProtectedPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$AppName,
        [switch]$AllowVendorRoot,
        [switch]$AllowUserData,
        [switch]$AllowShortcut
    )

    if ([string]::IsNullOrWhiteSpace($Path)) { return 'empty path' }
    $normalized = $null
    try { $normalized = [System.IO.Path]::GetFullPath($Path) } catch { return 'invalid path' }
    if (-not $normalized) { return 'invalid path' }

    $leaf = Get-AULeafName -Path $normalized
    if (-not $leaf -or $leaf -match '^[A-Za-z]:$') { return 'drive root' }
    if ($normalized -match '^[A-Za-z]:\\?$') { return 'drive root' }

    # Application-owned shortcuts live in shared menus (All Users Start Menu,
    # Public Desktop) and in the current user's Start Menu. The planner already
    # verified that the shortcut target belongs to the application, so these
    # specific .lnk files are safe to remove without tripping the container and
    # profile protections below.
    $shortcutExempt = $false
    if ($AllowShortcut -and $normalized -match '(?i)\.lnk$') {
        $shortcutRoots = @(
            (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'),
            (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'),
            (Join-Path $env:PUBLIC 'Desktop'),
            [Environment]::GetFolderPath('Desktop')
        )
        foreach ($root in $shortcutRoots) {
            if ($root -and (Test-AUPathUnder -Path $normalized -Parent $root)) { $shortcutExempt = $true; break }
        }
    }

    if (-not $shortcutExempt) {
        foreach ($root in (Get-AUProtectedRoots)) {
            if (Test-AUPathEqual -Path1 $normalized -Path2 $root) { return "protected system root: $root" }
            if (Test-AUPathUnder -Path $normalized -Parent $root) {
                # These roots are containers of legitimate install/data locations.
                # Their sensitive contents are guarded by the dedicated checks below
                # (user-data, shared/system segments, reparse ancestry) and every
                # path is checked again immediately before deletion.
                $containerRoots = @(
                    $env:SystemDrive,
                    (Get-AUParentPath -Path $env:USERPROFILE),
                    $env:USERPROFILE,
                    (Join-Path $env:USERPROFILE 'AppData'),
                    $env:LOCALAPPDATA,
                    $env:APPDATA,
                    (Join-Path $env:USERPROFILE 'AppData\LocalLow'),
                    $env:ProgramData,
                    $env:ProgramFiles,
                    ${env:ProgramFiles(x86)}
                )
                $isContainer = $false
                foreach ($c in $containerRoots) {
                    if ($c -and (Test-AUPathEqual -Path1 $root -Path2 $c)) { $isContainer = $true; break }
                }
                if ($isContainer) { continue }
                return "path is inside protected root: $root"
            }
        }
    }

    if ((Test-AUUserDataPath -Path $normalized) -and -not $shortcutExempt) {
        if (-not $AllowUserData) { return 'path is inside personal user data (Documents/Desktop/Downloads/Pictures/Videos/Music)' }
    }

    # Another user's profile is never ours to clean up from this session.
    $usersRoot = Get-AUParentPath -Path $env:USERPROFILE
    $myProfileName = Get-AULeafName -Path $env:USERPROFILE
    if (-not $shortcutExempt -and $usersRoot -and $myProfileName -and (Test-AUPathUnder -Path $normalized -Parent $usersRoot)) {
        $relative = $normalized.Substring($usersRoot.Length).Trim('\')
        $owner = @($relative.Split('\'))[0]
        if ($owner -and $owner -ine $myProfileName) {
            return "path belongs to a different user profile: $owner"
        }
    }

    if (Test-AUReparseInAncestors -Path $normalized) {
        return 'path contains a symbolic link or junction in its ancestry'
    }

    # Never delete Windows servicing or shared runtime directories, even by accident.
    $blockedNames = @(
        'winsxs', 'servicing', 'system32', 'syswow64', 'installer', 'windowspowershell',
        'microsoft.net', 'dotnet', 'shared', 'common files', 'windowsapps',
        'microsoft visual c++', 'vc_redist', 'vcredist', 'package cache', '$recycle.bin'
    )
    $segments = @($normalized.Split('\') | Where-Object { $_ })
    foreach ($seg in $segments) {
        if ($blockedNames -contains $seg.ToLowerInvariant()) {
            return "protected shared/system segment: $seg"
        }
    }

    # Vendor-level roots under Program Files/ProgramData require extra proof.
    $pf = @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData) | Where-Object { $_ }
    foreach ($root in $pf) {
        if (Test-AUPathUnder -Path $normalized -Parent $root) {
            $rel = $normalized.Substring($root.Length).Trim('\')
            $depth = @($rel.Split('\')).Count
            if ($depth -le 1 -and -not $AllowVendorRoot) {
                return "refusing to remove top-level vendor directory: $normalized"
            }
        }
    }

    # Reparse-point item itself is allowed to be deleted as a link (not followed),
    # but only if its parent is not a protected root.
    return $null
}

function Test-AUSharedPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [object]$ExcludeApp,
        [object[]]$Inventory
    )
    if (-not $Inventory) { return $null }
    foreach ($other in $Inventory) {
        if ($ExcludeApp -and $other.ID -eq $ExcludeApp.ID) { continue }
        if ($ExcludeApp -and $other.Name -eq $ExcludeApp.Name -and $other.Publisher -eq $ExcludeApp.Publisher) { continue }
        foreach ($loc in @($other.InstallLocation) + @($other.InstallRoots)) {
            if (-not $loc) { continue }
            if (Test-AUPathEqual -Path1 $Path -Path2 $loc) { return "shared with application: $($other.Name)" }
            if (Test-AUPathUnder -Path $Path -Parent $loc) { return "inside another application's install root: $($other.Name)" }
            if (Test-AUPathUnder -Path $loc -Parent $Path) { return "contains another application's install root: $($other.Name)" }
        }
    }
    return $null
}

# ═══════════════════════════════════════════════════════════════════════════════
# Shortcuts, signatures, processes
# ═══════════════════════════════════════════════════════════════════════════════

function Get-AUShortcutInfo {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    $result = [pscustomobject]@{
        Path        = $Path
        TargetPath  = $null
        Arguments   = $null
        WorkingDirectory = $null
        Kind        = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
    }
    if ($result.Kind -ne '.lnk') { return $result }
    try {
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($Path)
        $result.TargetPath = $shortcut.TargetPath
        $result.Arguments = $shortcut.Arguments
        $result.WorkingDirectory = $shortcut.WorkingDirectory
        [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shortcut)
        [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell)
    }
    catch { }
    return $result
}

function Get-AUFileSignature {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    $state = Get-AUState
    $key = ConvertTo-AUPathKey -Path $Path
    if ($state.SignatureCache.ContainsKey($key)) { return $state.SignatureCache[$key] }
    $info = [pscustomobject]@{
        Status  = 'Unknown'
        Signer  = $null
        IsValid = $false
    }
    try {
        $sig = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
        $info.Status = [string]$sig.Status
        $info.IsValid = ($sig.Status -eq 'Valid')
        if ($sig.SignerCertificate) { $info.Signer = $sig.SignerCertificate.Subject }
    }
    catch { }
    $state.SignatureCache[$key] = $info
    return $info
}

function Get-AUInstallerEngine {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    $result = 'Unknown'
    try {
        $vi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
        $hay = @($vi.FileDescription, $vi.ProductName, $vi.CompanyName, $vi.OriginalFilename) -join ' '
    }
    catch { $hay = '' }
    try {
        $fi = [System.IO.FileInfo]::new($Path)
        if ($fi.Length -gt 0) {
            $read = [int][Math]::Min($fi.Length, 4MB)
            $bytes = [byte[]]::new($read)
            $fs = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
            try { $null = $fs.Read($bytes, 0, $read) } finally { $fs.Dispose() }
            $text = [System.Text.Encoding]::ASCII.GetString($bytes)
            $hay += ' ' + $text
        }
    }
    catch { }
    if ($hay -match 'Nullsoft|NSIS') { $result = 'NSIS' }
    elseif ($hay -match 'Inno Setup') { $result = 'InnoSetup' }
    elseif ($hay -match 'InstallShield') { $result = 'InstallShield' }
    elseif ($hay -match 'WiX|Windows Installer') { $result = 'MSIWrapper' }
    elseif ($hay -match 'Squirrel') { $result = 'Squirrel' }
    return $result
}

function Get-AUProcessSnapshot {
    [CmdletBinding()]
    param([switch]$Refresh)
    $state = Get-AUState
    if (-not $Refresh -and $state.ProcessCache) { return $state.ProcessCache }
    $list = [System.Collections.Generic.List[object]]::new()
    try {
        foreach ($p in Get-Process -ErrorAction SilentlyContinue) {
            $path = $null
            try { $path = $p.Path } catch { }
            $startTime = $null
            try { $startTime = $p.StartTime } catch { }
            $company = $null
            try { $company = $p.Company } catch { }
            $list.Add([pscustomobject]@{
                Id        = $p.Id
                Name      = $p.ProcessName
                Path      = $path
                StartTime = $startTime
                Company   = $company
            }) | Out-Null
        }
    }
    catch { }
    $state.ProcessCache = $list.ToArray()
    return $state.ProcessCache
}

function Get-AUCriticalProcessNames {
    [CmdletBinding()]
    param()
    return @(
        'system', 'idle', 'registry', 'smss', 'csrss', 'wininit', 'winlogon', 'services',
        'lsass', 'lsm', 'svchost', 'fontdrvhost', 'dwm', 'explorer', 'sihost', 'ctfmon',
        'taskhostw', 'runtimebroker', 'searchindexer', 'searchhost', 'startmenuexperiencehost',
        'shellexperiencehost', 'textinputhost', 'securityhealthservice', 'msmpeng', 'nissrv',
        'audiodg', 'spoolsv', 'dllhost', 'conhost', 'wudfhost', 'memcompression', 'wslservice',
        'vmcompute', 'vmmem', 'vmmemwsl', 'pwsh', 'powershell', 'windowsterminal', 'openconsole'
    )
}

function Invoke-AUProcess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string]$Arguments = '',
        [int]$TimeoutSeconds = 1800,
        [string]$WorkingDirectory,
        [switch]$NoWindow
    )
    $result = [pscustomobject]@{
        FilePath   = $FilePath
        Arguments  = $Arguments
        ExitCode   = $null
        TimedOut   = $false
        Started    = (Get-Date)
        Duration   = $null
        StdOut     = ''
        StdErr     = ''
        Error      = $null
    }
    try {
        $psi = [System.Diagnostics.ProcessStartInfo]::new()
        $psi.FileName = $FilePath
        $psi.Arguments = $Arguments
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = [bool]$NoWindow
        if ($WorkingDirectory -and (Test-Path -LiteralPath $WorkingDirectory)) {
            $psi.WorkingDirectory = $WorkingDirectory
        }
        $proc = [System.Diagnostics.Process]::new()
        $proc.StartInfo = $psi
        $null = $proc.Start()
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $ms = [int]([Math]::Max(5, $TimeoutSeconds) * 1000)
        if (-not $proc.WaitForExit($ms)) {
            $result.TimedOut = $true
            # Kill(true) (process tree) exists on .NET Core / PowerShell 7+ only.
            try { $proc.Kill($true) }
            catch { try { $proc.Kill() } catch { } }
            $null = $proc.WaitForExit(5000)
        }
        $result.ExitCode = try { $proc.ExitCode } catch { $null }
        $result.StdOut = try { $outTask.Result } catch { '' }
        $result.StdErr = try { $errTask.Result } catch { '' }
        $proc.Dispose()
    }
    catch {
        $result.Error = $_.Exception.Message
    }
    $result.Duration = ((Get-Date) - $result.Started)
    return $result
}

function ConvertFrom-AUCommandLine {
    [CmdletBinding()]
    param([AllowEmptyString()][string]$CommandLine)
    if ([string]::IsNullOrWhiteSpace($CommandLine)) {
        return [pscustomobject]@{ FileName = $null; Arguments = ''; Parts = @() }
    }
    $trimmed = $CommandLine.Trim()
    # Unquoted command lines whose executable path contains spaces are common in
    # the wild (e.g. "C:\Program Files\App\uninst.exe /S"). Split at the first
    # real executable extension instead of the first space.
    if ($trimmed -and -not $trimmed.StartsWith('"') -and $trimmed -match '\s') {
        if ($trimmed -match '^(?<exe>[A-Za-z]:\\.+?\.(?:exe|com|bat|cmd))(?=\s|$)(?<rest>.*)$') {
            $candidate = $matches['exe'].Trim()
            $restText = $matches['rest'].Trim()
            if ($candidate -match '\s' -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
                $list = [System.Collections.Generic.List[string]]::new()
                $list.Add($candidate) | Out-Null
                if ($restText) { $list.Add($restText) | Out-Null }
                return [pscustomobject]@{
                    FileName  = $candidate
                    Arguments = $restText
                    Parts     = @($list.ToArray())
                }
            }
        }
    }
    Initialize-AUNativeTypes
    $parts = $null
    try {
        $parts = [N13.AppUninstaller.Native]::SplitCommandLine($CommandLine)
    }
    catch { $parts = $null }
    if (-not $parts -or @($parts).Count -eq 0) {
        # Fallback parser: quoted executable first, then the remaining text as
        # one argument blob. Never hand the whole command line back as a path.
        $trim = $CommandLine.Trim()
        $fallback = [System.Collections.Generic.List[string]]::new()
        if ($trim -match '^\s*"([^"]+)"\s*(.*)$') {
            $fallback.Add($matches[1]) | Out-Null
            if ($matches[2]) { $fallback.Add($matches[2].Trim()) | Out-Null }
        }
        elseif ($trim -match '^(\S+)\s+(.*)$') {
            $fallback.Add($matches[1]) | Out-Null
            $fallback.Add($matches[2].Trim()) | Out-Null
        }
        else { $fallback.Add($trim) | Out-Null }
        $parts = $fallback.ToArray()
    }
    if (-not $parts -or @($parts).Count -eq 0) {
        return [pscustomobject]@{ FileName = $null; Arguments = ''; Parts = @() }
    }
    $file = $parts[0].Trim('"')
    $rest = @()
    if (@($parts).Count -gt 1) { $rest = @($parts[1..(@($parts).Count - 1)]) }
    $argString = ($rest | ForEach-Object {
        if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
    }) -join ' '
    return [pscustomobject]@{ FileName = $file; Arguments = $argString; Parts = @($parts) }
}

function Get-AUFileLockingProcesses {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    try {
        # The Restart Manager helper lives in the lazily loaded native type; without
        # this call the lookup fails and every locked file looks unlocked.
        Initialize-AUNativeTypes
        $pids = [N13.AppUninstaller.Native]::GetLockingProcesses($Path)
        $result = foreach ($pidValue in $pids) {
            $p = Get-Process -Id $pidValue -ErrorAction SilentlyContinue
            if ($p) {
                [pscustomobject]@{
                    Id   = $p.Id
                    Name = $p.ProcessName
                    Path = try { $p.Path } catch { $null }
                }
            }
        }
        return @($result)
    }
    catch {
        Write-AUConsole "  locker detection unavailable: $($_.Exception.Message)" -Level Detail
        return @()
    }
}

function Test-AUFileWritableExclusive {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    try {
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        $fs.Dispose()
        return $true
    }
    catch { return $false }
}

# ═══════════════════════════════════════════════════════════════════════════════
# Native interop (loaded lazily on first use)
# ═══════════════════════════════════════════════════════════════════════════════

function Initialize-AUNativeTypes {
    [CmdletBinding()]
    param()
    $state = Get-AUState
    if ($state.NativeTypes) { return }
    $code = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace N13.AppUninstaller {
    public static class Native {
        [DllImport("shell32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern IntPtr CommandLineToArgvW(string lpCmdLine, out int pNumArgs);
        [DllImport("kernel32.dll")]
        private static extern IntPtr LocalFree(IntPtr hMem);

        public static string[] SplitCommandLine(string commandLine) {
            if (string.IsNullOrWhiteSpace(commandLine)) return new string[0];
            int argc;
            IntPtr argv = CommandLineToArgvW(commandLine, out argc);
            if (argv == IntPtr.Zero) return new string[] { commandLine.Trim() };
            try {
                string[] result = new string[argc];
                for (int i = 0; i < argc; i++) {
                    IntPtr p = Marshal.ReadIntPtr(argv, i * IntPtr.Size);
                    result[i] = Marshal.PtrToStringUni(p);
                }
                return result;
            } finally { LocalFree(argv); }
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct RM_UNIQUE_PROCESS {
            public int dwProcessId;
            public System.Runtime.InteropServices.ComTypes.FILETIME ProcessStartTime;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct RM_PROCESS_INFO {
            public RM_UNIQUE_PROCESS Process;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)]
            public string strAppName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)]
            public string strServiceShortName;
            public int ApplicationType;
            public uint AppStatus;
            public uint TSSessionId;
            [MarshalAs(UnmanagedType.Bool)]
            public bool bRestartable;
        }

        [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
        private static extern int RmStartSession(out uint pSessionHandle, int dwSessionFlags, string strSessionKey);
        [DllImport("rstrtmgr.dll")]
        private static extern int RmEndSession(uint pSessionHandle);
        [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
        private static extern int RmRegisterResources(uint pSessionHandle, uint nFiles, string[] rgsFilenames,
            uint nApplications, RM_UNIQUE_PROCESS[] rgApplications, uint nServices, string[] rgsServiceNames);
        [DllImport("rstrtmgr.dll")]
        private static extern int RmGetList(uint dwSessionHandle, out uint pnProcInfoNeeded, ref uint pnProcInfo,
            [In, Out] RM_PROCESS_INFO[] rgAffectedApps, ref uint lpdwRebootReasons);

        public static int[] GetLockingProcesses(string path) {
            uint handle;
            string key = Guid.NewGuid().ToString();
            int rv = RmStartSession(out handle, 0, key);
            if (rv != 0) return new int[0];
            try {
                rv = RmRegisterResources(handle, 1, new string[] { path }, 0, null, 0, null);
                if (rv != 0) return new int[0];
                uint needed = 0, count = 0, reasons = 0;
                rv = RmGetList(handle, out needed, ref count, null, ref reasons);
                if (rv == 234 && needed > 0) {
                    count = needed;
                    RM_PROCESS_INFO[] infos = new RM_PROCESS_INFO[count];
                    rv = RmGetList(handle, out needed, ref count, infos, ref reasons);
                    if (rv == 0) {
                        List<int> ids = new List<int>();
                        for (int i = 0; i < count; i++) ids.Add(infos[i].Process.dwProcessId);
                        return ids.ToArray();
                    }
                }
                return new int[0];
            } finally { RmEndSession(handle); }
        }

        [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
        private static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam,
            string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);

        public static void BroadcastSettingChange() {
            UIntPtr result;
            SendMessageTimeout(new IntPtr(0xffff), 0x001A, UIntPtr.Zero, "Environment", 0x0002, 3000, out result);
        }

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool MoveFileEx(string lpExistingFileName, string lpNewFileName, int dwFlags);

        public static bool ScheduleDeleteOnReboot(string path) {
            return MoveFileEx(path, null, 4);
        }
    }
}
'@
    try {
        if (-not ('N13.AppUninstaller.Native' -as [type])) {
            Add-Type -TypeDefinition $code -Language CSharp -ErrorAction Stop
        }
        $state.NativeTypes = $true
    }
    catch {
        $state.NativeTypes = $false
        Write-Verbose "Native helper compilation failed: $($_.Exception.Message)"
    }
}

function Move-AUPathOnReboot {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    Initialize-AUNativeTypes
    try { return [N13.AppUninstaller.Native]::ScheduleDeleteOnReboot($Path) }
    catch { return $false }
}

function Send-AUEnvironmentChange {
    [CmdletBinding()]
    param()
    Initialize-AUNativeTypes
    try { [N13.AppUninstaller.Native]::BroadcastSettingChange() } catch { }
}

# ═══════════════════════════════════════════════════════════════════════════════
# Registry helpers
# ═══════════════════════════════════════════════════════════════════════════════

function ConvertTo-AURegistryNativePath {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$ProviderPath)
    $p = $ProviderPath
    $p = $p -replace '^Microsoft\.PowerShell\.Core\\Registry::', ''
    $p = $p -replace '^Registry::', ''
    $p = $p -replace '^(?i)HKEY_LOCAL_MACHINE:\\?', 'HKEY_LOCAL_MACHINE\'
    $p = $p -replace '^(?i)HKEY_CURRENT_USER:\\?', 'HKEY_CURRENT_USER\'
    $p = $p -replace '^(?i)HKEY_CLASSES_ROOT:\\?', 'HKEY_CLASSES_ROOT\'
    $p = $p -replace '^(?i)HKEY_USERS:\\?', 'HKEY_USERS\'
    $p = $p -replace '^(?i)HKLM:\\?', 'HKEY_LOCAL_MACHINE\'
    $p = $p -replace '^(?i)HKCU:\\?', 'HKEY_CURRENT_USER\'
    $p = $p -replace '^(?i)HKCR:\\?', 'HKEY_CLASSES_ROOT\'
    $p = $p -replace '^(?i)HKU:\\?', 'HKEY_USERS\'
    $p = $p -replace '\\\\+', '\'
    return $p
}

function Export-AURegistryKey {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ProviderPath,
        [Parameter(Mandatory)][string]$Destination
    )
    $native = ConvertTo-AURegistryNativePath -ProviderPath $ProviderPath
    $dir = Get-AUParentPath -Path $Destination
    if ($dir) { $null = Initialize-AUDirectory -Path $dir }
    $result = Invoke-AUProcess -FilePath (Join-Path $env:SystemRoot 'System32\reg.exe') `
        -Arguments ('export "{0}" "{1}" /y /reg:64' -f $native, $Destination) -TimeoutSeconds 120 -NoWindow
    $ok = ($result.ExitCode -eq 0) -and (Test-Path -LiteralPath $Destination) -and ((Get-Item -LiteralPath $Destination).Length -gt 0)
    return [pscustomobject]@{
        Success    = $ok
        Path       = $Destination
        NativePath = $native
        ExitCode   = $result.ExitCode
        StdErr     = $result.StdErr
    }
}

function Get-AURegistryValueSafe {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)][string]$Name
    )
    try {
        $item = Get-ItemProperty -LiteralPath $Key -Name $Name -ErrorAction Stop
        return $item.$Name
    }
    catch { return $null }
}

function Get-AURegistryOwners {
    [CmdletBinding()]
    param([string]$Publisher, [string]$Name)
    $result = [System.Collections.Generic.List[string]]::new()
    $candidates = @(
        (Get-AUVendorToken -Publisher $Publisher),
        ($Name -replace '[^A-Za-z0-9 ]', ' ').Trim(),
        (Get-AUNormalizedName -Text $Name)
    )
    foreach ($c in $candidates) {
        if ($c -and ($c.Length -ge 2)) { $result.Add($c) | Out-Null }
    }
    return @($result | Select-Object -Unique)
}
