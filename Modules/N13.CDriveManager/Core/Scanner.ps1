# ==============================================================================
# N13 C: Drive Manager - Deep storage scanner
# Read-only enumeration. Results are cached per session; reparse points are not
# followed; overlapping targets are de-duplicated.
# ==============================================================================

function Expand-N13TargetPath {
    <# Expands environment variables and wildcards into concrete C: targets. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][hashtable]$Target)
    $out = New-Object 'System.Collections.Generic.List[hashtable]'
    $raw = [Environment]::ExpandEnvironmentVariables([string]$Target.Path)
    if ([string]::IsNullOrWhiteSpace($raw)) { return @() }

    $concrete = New-Object 'System.Collections.Generic.List[string]'
    if ($raw -match '[\*\?]') {
        try {
            foreach ($resolved in @(Resolve-Path -Path $raw -ErrorAction Stop)) {
                if ($resolved.Provider.Name -eq 'FileSystem') { $concrete.Add($resolved.Path) }
            }
        }
        catch { }
    }
    else {
        if (Test-Path -LiteralPath $raw -ErrorAction SilentlyContinue) { $concrete.Add($raw) }
    }

    foreach ($path in $concrete) {
        $canonical = Resolve-N13CanonicalPath -Path $path
        if (-not $canonical) { continue }
        if (Test-N13ProtectedPath -Path $canonical) { continue }
        $item = Get-Item -LiteralPath $canonical -Force -ErrorAction SilentlyContinue
        if (-not $item) { continue }
        if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
        $entry = @{
            Path          = $canonical
            Recurse       = $(if ($Target.ContainsKey('Recurse')) { [bool]$Target.Recurse } else { $true })
            MaxDepth      = $(if ($Target.ContainsKey('MaxDepth')) { [int]$Target.MaxDepth } else { 64 })
            Include       = $(if ($Target.ContainsKey('Include')) { @($Target.Include) } else { @() })
            Exclude       = $(if ($Target.ContainsKey('Exclude')) { @($Target.Exclude) } else { @() })
            RequiresAdmin = [bool]($Target.ContainsKey('RequiresAdmin') -and $Target.RequiresAdmin)
            Browser       = $(if ($Target.ContainsKey('Browser')) { $Target.Browser } else { $null })
            Profile       = $(if ($Target.ContainsKey('Profile')) { $Target.Profile } else { $null })
            Tool          = $(if ($Target.ContainsKey('Tool')) { $Target.Tool } else { $null })
            Application   = $(if ($Target.ContainsKey('Application')) { $Target.Application } else { $null })
        }
        $out.Add($entry)
    }
    return @($out)
}

function Resolve-N13CleanerTargets {
    [CmdletBinding()]
    param([Parameter(Mandatory)][hashtable]$Definition, $Session)
    $targets = New-Object 'System.Collections.Generic.List[hashtable]'
    $rawTargets = @()
    if ($Definition.TargetProvider) {
        try { $rawTargets = @(& $Definition.TargetProvider) }
        catch { $rawTargets = @() }
    }
    if ($Definition.Targets) { $rawTargets += @($Definition.Targets) }

    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($t in $rawTargets) {
        foreach ($resolved in @(Expand-N13TargetPath -Target $t)) {
            if ($seen.Add($resolved.Path)) { $targets.Add($resolved) }
        }
    }
    # Remove nested targets that are already covered by a parent target.
    $ordered = @($targets | Sort-Object -Property { $_.Path.Length })
    $final = New-Object 'System.Collections.Generic.List[hashtable]'
    foreach ($t in $ordered) {
        $covered = $false
        foreach ($parent in $final) {
            $prefix = $parent.Path.TrimEnd('\') + '\'
            if ($t.Path.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) { $covered = $true; break }
        }
        if (-not $covered) { $final.Add($t) }
    }
    return @($final)
}

function Get-N13RecycleBinEstimate {
    <# Read-only estimate of Recycle Bin content for C: only. #>
    [CmdletBinding()]
    param()
    $result = [pscustomobject]@{
        Bytes        = [long]0
        ItemCount    = 0
        OtherDrives  = 0
        Method       = 'Shell.Application'
        AccessDenied = $false
    }
    $shell = $null
    try {
        $shell = New-Object -ComObject Shell.Application
        $bin = $shell.Namespace(0xA)
        if ($null -eq $bin) { throw 'Recycle Bin namespace unavailable' }
        foreach ($item in $bin.Items()) {
            try {
                $from = [string]$item.ExtendedProperty('System.Recycle.DeletedFrom')
                $size = [long]$item.ExtendedProperty('System.Size')
                if ($from -match '^[A-Za-z]:') {
                    if ($from.Substring(0, 2) -ine 'C:') { $result.OtherDrives++; continue }
                }
                $result.Bytes += $size
                $result.ItemCount++
            }
            catch { $result.AccessDenied = $true }
        }
    }
    catch {
        $result.Method = 'Unavailable'
        $result.AccessDenied = $true
    }
    finally {
        if ($shell) { try { [System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell) | Out-Null } catch { } }
    }
    return $result
}

function Get-N13CategoryScan {
    <# Scans one cleaner category. Cached per session unless -Refresh is used. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][hashtable]$Definition,
        [Parameter(Mandatory)]$Session,
        [switch]$Refresh
    )
    $cacheKey = 'scan|{0}|{1}|{2}' -f $Definition.Id, $Definition.MinAgeHours, $Session.Mode
    if (-not $Refresh -and $Session.ScanCache.ContainsKey($cacheKey)) { return $Session.ScanCache[$cacheKey] }

    $targets = @(Resolve-N13CleanerTargets -Definition $Definition -Session $Session)
    $scan = [pscustomobject]@{
        Id                       = $Definition.Id
        DisplayName              = $Definition.DisplayName
        Description              = $Definition.Description
        Mode                     = $Definition.Mode
        Risk                     = $Definition.Risk
        RequiresAdmin            = [bool]$Definition.RequiresAdmin
        MinAgeHours              = [double]$Definition.MinAgeHours
        Deletion                 = $Definition.Deletion
        DefaultSelected          = [bool]$Definition.DefaultSelected
        Notes                    = $Definition.Notes
        Targets                  = $targets
        TargetCount              = $targets.Count
        LogicalBytes             = [long]0
        AllocatedBytes           = [long]0
        FileCount                = [long]0
        OldestUtc                = $null
        NewestUtc                = $null
        AccessDenied             = 0
        ReparseSkipped           = 0
        Skipped                  = 0
        AllocationUnknown        = 0
        Truncated                = $false
        EstimatedRecoverableBytes = [long]0
        SizeBasis                = 'Measured on-disk allocation (cluster-rounded); recoverable amount is an estimate'
        Eligible                 = $false
        Reason                   = ''
        Warnings                 = New-Object 'System.Collections.Generic.List[string]'
        Extra                    = $null
    }

    if ($Definition.Deletion -eq 'RecycleBin') {
        $bin = Get-N13RecycleBinEstimate
        $scan.Extra = $bin
        $scan.AllocatedBytes = $bin.Bytes
        $scan.LogicalBytes = $bin.Bytes
        $scan.FileCount = [long]$bin.ItemCount
        $scan.EstimatedRecoverableBytes = $bin.Bytes
        $scan.SizeBasis = 'Shell-reported size of C: Recycle Bin items (estimate)'
        $scan.Eligible = ($bin.ItemCount -gt 0)
        if ($bin.OtherDrives -gt 0) {
            $scan.Warnings.Add(('{0} item(s) on other drives will NOT be touched.' -f $bin.OtherDrives))
        }
        if ($bin.AccessDenied) { $scan.Warnings.Add('Some Recycle Bin metadata could not be read.') }
        $Session.ScanCache[$cacheKey] = $scan
        return $scan
    }

    if ($Definition.Deletion -eq 'Dism') {
        $scan.Eligible = $true
        $scan.SizeBasis = 'Not measurable before DISM runs'
        $scan.Reason = 'Requires elevation. Uses StartComponentCleanup without /ResetBase.'
        $Session.ScanCache[$cacheKey] = $scan
        return $scan
    }

    foreach ($target in $targets) {
        if (Test-N13Cancelled -Session $Session) { break }
        $measure = Measure-N13Path -Path $target.Path -Recurse:$target.Recurse -MaxDepth $target.MaxDepth `
            -MinAgeHours $Definition.MinAgeHours -Include $target.Include -Exclude $target.Exclude `
            -Session $Session -SkipReparse
        if (-not $measure.Exists) { continue }
        $scan.LogicalBytes += $measure.LogicalBytes
        $scan.AllocatedBytes += $measure.AllocatedBytes
        $scan.FileCount += $measure.FileCount
        $scan.AccessDenied += $measure.AccessDenied
        $scan.ReparseSkipped += $measure.ReparseSkipped
        $scan.Skipped += $measure.Skipped
        $scan.AllocationUnknown += $measure.AllocationUnknown
        if ($measure.Truncated) { $scan.Truncated = $true }
        if ($measure.OldestUtc -and ($null -eq $scan.OldestUtc -or $measure.OldestUtc -lt $scan.OldestUtc)) { $scan.OldestUtc = $measure.OldestUtc }
        if ($measure.NewestUtc -and ($null -eq $scan.NewestUtc -or $measure.NewestUtc -gt $scan.NewestUtc)) { $scan.NewestUtc = $measure.NewestUtc }
        foreach ($err in $measure.Errors) { if ($scan.Warnings.Count -lt 8) { $scan.Warnings.Add($err) } }
        if ($measure.Cancelled) { $scan.Warnings.Add('Scan cancelled before completion; sizes are partial.'); break }
    }

    $scan.EstimatedRecoverableBytes = $scan.AllocatedBytes
    $scan.Eligible = ($scan.FileCount -gt 0)
    if (-not $scan.Eligible) {
        $scan.Reason = if ($targets.Count -eq 0) { 'No matching location was found on this system.' } else { 'Nothing older than the safety window.' }
        if ($Definition.RequiresAdmin -and $scan.AccessDenied -gt 0) {
            $scan.Eligible = $true
            $scan.Reason = 'Access denied without elevation; an elevated run is required to measure and clean this category.'
            $scan.SizeBasis = 'Unknown until elevated (access denied)'
        }
    }
    elseif ($scan.Truncated) {
        $scan.Reason = 'File limit reached; size is a lower bound.'
    }
    else {
        $scan.Reason = 'Ready.'
    }
    if ($scan.AllocationUnknown -gt 0) {
        $scan.Warnings.Add(('{0} file(s) reported no allocation; logical length used.' -f $scan.AllocationUnknown))
    }

    $Session.ScanCache[$cacheKey] = $scan
    return $scan
}

function Get-N13ScanSummary {
    <# Scans all categories for a mode. Deep includes the quick categories too. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Session,
        [ValidateSet('Quick', 'Deep', 'All')][string]$Mode = 'Quick',
        [string[]]$OnlyCategories,
        [switch]$Refresh
    )
    $definitions = @()
    if ($Mode -eq 'Quick') { $definitions = @(Get-N13CleanerCatalog -Mode Quick) }
    else { $definitions = @(Get-N13CleanerCatalog -Mode All) }
    if ($OnlyCategories -and $OnlyCategories.Count -gt 0) {
        $definitions = @($definitions | Where-Object { $OnlyCategories -contains $_.Id })
    }
    $scans = New-Object 'System.Collections.Generic.List[object]'
    foreach ($def in $definitions) {
        if (Test-N13Cancelled -Session $Session) { break }
        $scans.Add((Get-N13CategoryScan -Definition $def -Session $Session -Refresh:$Refresh))
    }
    $totalLogical = [long]0; $totalAlloc = [long]0; $totalFiles = [long]0
    foreach ($s in $scans) {
        $totalLogical += $s.LogicalBytes
        $totalAlloc += $s.AllocatedBytes
        $totalFiles += $s.FileCount
    }
    return [pscustomobject]@{
        Mode             = $Mode
        Categories       = $scans.ToArray()
        TotalLogicalBytes = $totalLogical
        TotalAllocatedBytes = $totalAlloc
        TotalFiles       = $totalFiles
        GeneratedAt      = (Get-Date).ToString('o')
        Cancelled        = (Test-N13Cancelled -Session $Session)
    }
}

function Find-N13LargeFiles {
    <# Bounded, read-only search for large files under selected roots. #>
    [CmdletBinding()]
    param(
        [string[]]$Roots,
        [long]$MinBytes = 200MB,
        [int]$Top = 40,
        [int]$MaxFiles = 400000,
        $Session
    )
    $skipNames = @('WinSxS', 'System32', 'SysWOW64', 'DriverStore', 'Installer', 'System Volume Information', '$Recycle.Bin', 'servicing', 'assembly', 'Microsoft.NET', 'SystemApps')
    $found = New-Object 'System.Collections.Generic.List[object]'
    $visited = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $count = 0

    foreach ($root in $Roots) {
        if (Test-N13Cancelled -Session $Session) { break }
        if (-not (Test-Path -LiteralPath $root -PathType Container -ErrorAction SilentlyContinue)) { continue }
        $stack = New-Object 'System.Collections.Generic.Stack[System.IO.DirectoryInfo]'
        $stack.Push([System.IO.DirectoryInfo]$root)
        while ($stack.Count -gt 0) {
            if (Test-N13Cancelled -Session $Session) { break }
            $dir = $stack.Pop()
            if (-not $visited.Add($dir.FullName)) { continue }
            try {
                foreach ($entry in $dir.EnumerateFileSystemInfos()) {
                    $count++
                    if ($count -ge $MaxFiles) { break }
                    if (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                    if (($entry.Attributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
                        if ($skipNames -contains $entry.Name) { continue }
                        $stack.Push([System.IO.DirectoryInfo]$entry)
                    }
                    else {
                        $fi = [System.IO.FileInfo]$entry
                        if ($fi.Length -ge $MinBytes) {
                            $alloc = Get-N13AllocatedSize -Path $fi.FullName
                            if ($alloc -lt 0) { $alloc = $fi.Length }
                            $found.Add([pscustomobject]@{
                                Path           = $fi.FullName
                                LogicalBytes   = [long]$fi.Length
                                AllocatedBytes = [long]$alloc
                                LastWriteUtc   = $fi.LastWriteTimeUtc
                            })
                        }
                    }
                }
            }
            catch { continue }
            if ($count -ge $MaxFiles) { break }
        }
    }
    return @($found | Sort-Object -Property LogicalBytes -Descending | Select-Object -First $Top)
}

function ConvertTo-N13AppKey {
    <# Normalizes an application name for conservative comparison. #>
    [CmdletBinding()]
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return '' }
    return ($Name -replace '[^A-Za-z0-9]', '').ToLowerInvariant()
}

function Test-N13NameLikelyInstalled {
    <#
        Conservative name matcher used only for reporting potential abandoned
        folders. Short/generic names are treated as installed (no finding).
    #>
    [CmdletBinding()]
    param([string]$Name, [string[]]$InstalledNames)
    $key = ConvertTo-N13AppKey -Name $Name
    if ($key.Length -lt 5) { return $true }
    foreach ($installed in $InstalledNames) {
        $ik = ConvertTo-N13AppKey -Name $installed
        if ($ik.Length -lt 5) { continue }
        if ($ik -eq $key) { return $true }
        if ($key.Length -ge 5 -and $ik.Contains($key)) { return $true }
        if ($ik.Length -ge 5 -and $key.Contains($ik)) { return $true }
    }
    return $false
}

function Get-N13InstalledApplicationInventory {
    <# Reads DisplayName/Publisher/InstallLocation from the uninstall registry. #>
    [CmdletBinding()]
    param()
    $names = New-Object 'System.Collections.Generic.List[string]'
    $locations = New-Object 'System.Collections.Generic.List[string]'
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($key in $keys) {
        try {
            $items = @(Get-ItemProperty -Path $key -ErrorAction Stop)
        }
        catch { continue }
        foreach ($item in $items) {
            try {
                if ($item.DisplayName) { $names.Add([string]$item.DisplayName) }
                if ($item.Publisher) { $names.Add([string]$item.Publisher) }
                if ($item.InstallLocation) {
                    $loc = ([string]$item.InstallLocation).Trim().Trim('"')
                    if ($loc) {
                        $canonical = Resolve-N13CanonicalPath -Path $loc
                        if ($canonical) { $locations.Add($canonical) }
                    }
                }
            }
            catch { }
        }
    }
    return [pscustomobject]@{
        Names     = @($names | Select-Object -Unique)
        Locations = @($locations | Select-Object -Unique)
    }
}

function Find-N13AbandonedApplications {
    <#
        Analysis-only. Flags large, old application folders that have no registry
        name/publisher match, no InstallLocation match and no uninstaller.
        Findings are never deleted automatically; confidence is explicitly Low.
    #>
    [CmdletBinding()]
    param(
        [int]$MinSizeMB = 200,
        [int]$MinAgeDays = 365,
        [int]$MaxFindings = 30,
        $Session
    )
    $inventory = Get-N13InstalledApplicationInventory
    $allowNames = @(
        'Microsoft', 'Windows', 'Common Files', 'WindowsApps', 'ModifiableWindowsApps',
        'Programs', 'Packages', 'Temp', 'NVIDIA', 'AMD', 'Intel', 'Realtek', 'Steam',
        'Tencent', 'Google', 'Mozilla', 'Nodejs', 'Git', 'Python', 'dotnet', 'NuGet',
        'Apple', 'Dell', 'HP', 'Lenovo', 'Adobe', 'Java', 'Docker', 'WSL'
    )
    $roots = @(
        'C:\Program Files', 'C:\Program Files (x86)', 'C:\ProgramData',
        (Join-Path $env:LOCALAPPDATA ''), (Join-Path $env:APPDATA '')
    )
    $cutoff = (Get-Date).ToUniversalTime().AddDays(-$MinAgeDays)
    $findings = New-Object 'System.Collections.Generic.List[object]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($root in $roots) {
        if (Test-N13Cancelled -Session $Session) { break }
        if (-not (Test-Path -LiteralPath $root -PathType Container -ErrorAction SilentlyContinue)) { continue }
        $dirs = @()
        try {
            $dirs = @(Get-ChildItem -LiteralPath $root -Directory -Force -ErrorAction Stop)
        }
        catch { continue }
        foreach ($dir in $dirs) {
            if ($findings.Count -ge $MaxFindings) { break }
            if (Test-N13Cancelled -Session $Session) { break }
            if (($dir.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
            if (-not $seen.Add($dir.FullName)) { continue }
            if (Test-N13ProtectedPath -Path $dir.FullName) { continue }
            if ($allowNames -contains $dir.Name) { continue }
            if ($dir.Name.Length -lt 3) { continue }
            if ($dir.LastWriteTimeUtc -gt $cutoff) { continue }
            if (Test-N13NameLikelyInstalled -Name $dir.Name -InstalledNames $inventory.Names) { continue }
            $underKnown = $false
            foreach ($loc in $inventory.Locations) {
                $prefix = $loc.TrimEnd('\') + '\'
                if ($dir.FullName.Equals($loc, [System.StringComparison]::OrdinalIgnoreCase) -or
                    $dir.FullName.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $underKnown = $true; break
                }
            }
            if ($underKnown) { continue }
            $hasUninstaller = $false
            try {
                foreach ($e in $dir.EnumerateFiles()) {
                    if ($e.Name -match '(?i)^(unins|uninstall|unwise|setup).*\.exe$') { $hasUninstaller = $true; break }
                }
            }
            catch { }
            if ($hasUninstaller) { continue }

            $m = Measure-N13Path -Path $dir.FullName -Recurse -MaxDepth 8 -Session $Session
            if ($m.AllocatedBytes -lt ([long]$MinSizeMB * 1MB)) { continue }
            $findings.Add([pscustomobject]@{
                Path            = $dir.FullName
                Name            = $dir.Name
                AllocatedBytes  = $m.AllocatedBytes
                LastWriteUtc    = $dir.LastWriteTimeUtc
                Confidence      = 'Low'
                Evidence        = 'No registry DisplayName/Publisher/InstallLocation match, no uninstaller, large and old.'
                Action          = 'Report only - never deleted automatically.'
            })
        }
    }
    return @($findings | Sort-Object -Property AllocatedBytes -Descending)
}

function Get-N13StorageAudit {
    <# Mode C: comprehensive read-only audit. Never deletes or modifies anything. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Session,
        [switch]$IncludeDuplicates,
        [int]$DuplicateMinSizeMB = 5
    )
    $started = Get-Date
    $volume = Get-N13VolumeInfo -DriveLetter C

    $profileRoot = $env:USERPROFILE
    $auditRoots = @(
        @{ Label = 'User profile'; Path = $profileRoot; Depth = 64 }
        @{ Label = 'AppData\Local'; Path = (Join-Path $profileRoot 'AppData\Local'); Depth = 2 }
        @{ Label = 'AppData\Roaming'; Path = (Join-Path $profileRoot 'AppData\Roaming'); Depth = 2 }
        @{ Label = 'ProgramData'; Path = 'C:\ProgramData'; Depth = 2 }
        @{ Label = 'Program Files'; Path = 'C:\Program Files'; Depth = 2 }
        @{ Label = 'Program Files (x86)'; Path = 'C:\Program Files (x86)'; Depth = 2 }
    )

    $topDirs = New-Object 'System.Collections.Generic.List[object]'
    foreach ($root in $auditRoots) {
        if (Test-N13Cancelled -Session $Session) { break }
        if (-not (Test-Path -LiteralPath $root.Path -PathType Container -ErrorAction SilentlyContinue)) { continue }
        $children = Measure-N13DirectoryChildren -Path $root.Path -MaxDepth $root.Depth -Top 15 -Session $Session
        foreach ($c in $children) {
            $c | Add-Member -NotePropertyName Group -NotePropertyValue $root.Label -Force
            $topDirs.Add($c)
        }
    }
    $topDirs = @($topDirs | Sort-Object -Property AllocatedBytes -Descending | Select-Object -First 40)

    $largeRoots = @($profileRoot, 'C:\ProgramData', 'C:\Program Files', 'C:\Program Files (x86)')
    $largeFiles = @(Find-N13LargeFiles -Roots $largeRoots -MinBytes 200MB -Top 40 -Session $Session)

    $summary = Get-N13ScanSummary -Session $Session -Mode All -Refresh

    $protected = @(Get-N13ProtectedInventory)
    $accessDenied = New-Object 'System.Collections.Generic.List[string]'
    foreach ($s in $summary.Categories) {
        if ($s.AccessDenied -gt 0) { $accessDenied.Add(('{0}: {1} location(s) access denied' -f $s.DisplayName, $s.AccessDenied)) }
    }

    $anomalies = New-Object 'System.Collections.Generic.List[string]'
    $abandoned = @(Find-N13AbandonedApplications -Session $Session)
    if ($abandoned.Count -gt 0) {
        $anomalies.Add(('{0} potential abandoned application folder(s) found; report only, nothing was deleted.' -f $abandoned.Count))
    }
    if ($volume) {
        if ($volume.FreeBytes -lt 10GB) { $anomalies.Add(('Low free space: {0} free ({1}% used).' -f (Format-N13Size $volume.FreeBytes), $volume.UsedPercent)) }
        elseif ($volume.UsedPercent -ge 90) { $anomalies.Add(('High usage: {0}% of C: is used.' -f $volume.UsedPercent)) }
    }
    foreach ($s in $summary.Categories) {
        if ($s.Id -eq 'ErrorReports' -and $s.AllocatedBytes -gt 1GB) { $anomalies.Add(('Windows Error Reporting uses {0}.' -f (Format-N13Size $s.AllocatedBytes))) }
        if ($s.Id -eq 'UserTemp' -and $s.AllocatedBytes -gt 5GB) { $anomalies.Add(('User TEMP uses {0}.' -f (Format-N13Size $s.AllocatedBytes))) }
        if ($s.Id -eq 'WindowsUpdateCache' -and $s.AllocatedBytes -gt 5GB) { $anomalies.Add(('Windows Update cache uses {0}.' -f (Format-N13Size $s.AllocatedBytes))) }
    }
    foreach ($special in @('C:\hiberfil.sys', 'C:\pagefile.sys', 'C:\swapfile.sys')) {
        if (Test-Path -LiteralPath $special -ErrorAction SilentlyContinue) {
            try {
                $fi = Get-Item -LiteralPath $special -Force
                $anomalies.Add(('{0} occupies {1} (system-managed; not modified).' -f $special, (Format-N13Size $fi.Length)))
            }
            catch { }
        }
    }

    $duplicates = $null
    if ($IncludeDuplicates) {
        $duplicates = @(Find-N13DuplicateFiles -Paths @((Join-Path $profileRoot 'Documents'), (Join-Path $profileRoot 'Downloads'), (Join-Path $profileRoot 'Desktop'), (Join-Path $profileRoot 'Pictures')) -MinSizeMB $DuplicateMinSizeMB -Session $Session)
    }

    return [pscustomobject]@{
        GeneratedAt        = (Get-Date).ToString('o')
        DurationSeconds    = [math]::Round(((Get-Date) - $started).TotalSeconds, 1)
        Volume             = $volume
        TopDirectories     = @($topDirs)
        LargestFiles       = @($largeFiles)
        CleanupCandidates  = $summary
        ProtectedLocations = $protected
        AbandonedApplications = $abandoned
        AccessDenied       = @($accessDenied)
        Anomalies          = @($anomalies)
        Duplicates         = $duplicates
        Cancelled          = (Test-N13Cancelled -Session $Session)
        Note               = 'Read-only audit. Sizes are measured on-disk allocation unless labelled otherwise.'
    }
}
