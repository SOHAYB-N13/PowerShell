# ═══════════════════════════════════════════════════════════════════════════════
# N13 Deep Application Uninstaller - Discovery engine
# ═══════════════════════════════════════════════════════════════════════════════

function Get-AUProtectedAppPatterns {
    [CmdletBinding()]
    param()
    return @(
        'Microsoft Visual C\+\+ \d+.*Redistributable',
        'Microsoft \.NET.*(Runtime|SDK|Host|Targeting Pack)',
        'Windows (Desktop|App|Software Development Kit) Runtime',
        'Microsoft Edge( WebView2)?',
        'Microsoft Defender',
        'Windows Security',
        'Microsoft Windows (SDK|Driver Kit|Assessment)',
        'DirectX',
        'Microsoft Update Health Tools',
        'Windows (Feature|Quality) Update',
        'Microsoft Store',
        'Windows Terminal',
        'App Installer',
        'Microsoft UI Xaml',
        'VCLibs',
        'Windows App Runtime',
        'Microsoft Advertising',
        'Microsoft Office Licensing',
        'Microsoft 365 Apps',
        'Microsoft OneDrive'
    )
}

function Test-AUProtectedApplication {
    [CmdletBinding()]
    param([string]$Name, [string]$Publisher)
    if (-not $Name) { return $false }
    foreach ($pattern in (Get-AUProtectedAppPatterns)) {
        if ($Name -match $pattern) { return $true }
    }
    return $false
}

# -------------------------------------------------------------------------------
# Registry (Add/Remove Programs) discovery - 64-bit, 32-bit/WOW6432Node, HKLM/HKCU
# -------------------------------------------------------------------------------

function Get-AURegistryUninstallEntries {
    [CmdletBinding()]
    param(
        [switch]$IncludeSystemComponents,
        [switch]$IncludeUpdates
    )
    $entries = [System.Collections.Generic.List[object]]::new()
    $roots = @(
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'; Arch = 'x64'; Hive = 'HKLM'; View = 64 },
        @{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'; Arch = 'x86'; Hive = 'HKLM'; View = 32 },
        @{ Path = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'; Arch = 'x64'; Hive = 'HKCU'; View = 64 },
        @{ Path = 'HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'; Arch = 'x86'; Hive = 'HKCU'; View = 32 }
    )

    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root.Path -ErrorAction SilentlyContinue)) { continue }
        try {
            $childKeys = Get-ChildItem -LiteralPath $root.Path -ErrorAction Stop
        }
        catch {
            Write-Verbose "Cannot enumerate $($root.Path): $($_.Exception.Message)"
            continue
        }
        foreach ($child in $childKeys) {
            try {
                $item = Get-ItemProperty -LiteralPath $child.PSPath -ErrorAction Stop
            }
            catch { continue }

            $displayName = [string]$item.DisplayName
            if ([string]::IsNullOrWhiteSpace($displayName)) { continue }

            if (-not $IncludeUpdates) {
                $release = [string]$item.ReleaseType
                if ($release -match '(?i)update|security|hotfix|service ?pack') { continue }
                if ($item.ParentKeyName -or $item.ParentDisplayName) { continue }
                if ($displayName -match '^(KB\d{6,}|Update for |Security Update for |Hotfix for )') { continue }
            }
            if (-not $IncludeSystemComponents -and ([int]$item.SystemComponent -eq 1)) { continue }

            $installLocation = [string]$item.InstallLocation
            if ($installLocation) {
                try { $installLocation = [Environment]::ExpandEnvironmentVariables($installLocation.Trim().Trim('"')) } catch { }
                if ($installLocation -and -not (Test-Path -LiteralPath $installLocation -ErrorAction SilentlyContinue)) {
                    # Keep the recorded value; existence is evaluated separately.
                }
            }

            $keyName = [string]$child.PSChildName
            $productCode = $null
            if ($keyName -match '^\{[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\}$') {
                $productCode = $keyName
            }
            elseif ($item.ProductCode -match '^\{[0-9A-Fa-f]{8}-') {
                $productCode = [string]$item.ProductCode
            }

            $uninstallString = [string]$item.UninstallString
            $quietString = [string]$item.QuietUninstallString
            $isMsi = ([int]$item.WindowsInstaller -eq 1) -or
                     ($productCode -and $uninstallString -match '(?i)msiexec')

            $estimated = $null
            if ($null -ne $item.EstimatedSize) {
                try { $estimated = [long]$item.EstimatedSize * 1024 } catch { $estimated = $null }
            }

            $installType = if ($productCode -and $isMsi) { 'MSI' } elseif ($isMsi) { 'MSI' } else { 'EXE' }
            $arch = $root.Arch
            if ($productCode -and $installLocation) {
                if ($installLocation -match '(?i)\(x86\)' -or $installLocation -match '(?i)\\WOW6432Node\\') { $arch = 'x86' }
            }

            $entries.Add([pscustomobject]@{
                Source              = 'Registry'
                SourceDetail        = $root.Path
                Name                = $displayName.Trim()
                Version             = ([string]$item.DisplayVersion).Trim()
                Publisher           = ([string]$item.Publisher).Trim()
                InstallLocation     = $installLocation
                InstallDate         = [string]$item.InstallDate
                Architecture        = $arch
                InstallType         = $installType
                UninstallString     = $uninstallString
                QuietUninstallString = $quietString
                ModifyPath          = [string]$item.ModifyPath
                ProductCode         = $productCode
                RegistryPath        = $child.PSPath
                RegistryKeyName     = $keyName
                RegistryHive        = $root.Hive
                RegistryView        = $root.View
                DisplayIcon         = [string]$item.DisplayIcon
                EstimatedSizeBytes  = $estimated
                SystemComponent     = ([int]$item.SystemComponent -eq 1)
                IsUpdate            = ($release -match '(?i)update|security|hotfix') -or [bool]$item.ParentKeyName
                IsFramework         = $false
                NonRemovable        = $false
                PackageFullName     = $null
                PackageFamilyName   = $null
                PackageName         = $null
                WingetId            = $null
                ChocoPackage        = $null
                ScoopApp            = $null
                DetectConfidence    = $null
            }) | Out-Null
        }
    }

    return $entries.ToArray()
}

# -------------------------------------------------------------------------------
# AppX / MSIX discovery
# -------------------------------------------------------------------------------

function Get-AUAppxManifestInfo {
    [CmdletBinding()]
    param([string]$InstallLocation)
    $result = [pscustomobject]@{
        DisplayName       = $null
        PublisherName     = $null
        Description       = $null
    }
    if (-not $InstallLocation) { return $result }
    $manifest = Join-Path $InstallLocation 'AppxManifest.xml'
    if (-not (Test-Path -LiteralPath $manifest)) { return $result }
    try {
        [xml]$xml = Get-Content -LiteralPath $manifest -Raw -ErrorAction Stop
        $props = $xml.Package.Properties
        if ($props) {
            $dn = [string]$props.DisplayName
            if ($dn -and $dn -notmatch '^ms-resource:') { $result.DisplayName = $dn }
            $pub = [string]$props.PublisherDisplayName
            if ($pub -and $pub -notmatch '^ms-resource:') { $result.PublisherName = $pub }
            $result.Description = [string]$props.Description
        }
    }
    catch { }
    return $result
}

function Get-AUAppxFriendlyNameMap {
    [CmdletBinding()]
    param()
    $map = @{}
    if (-not (Get-Command Get-StartApps -ErrorAction SilentlyContinue)) { return $map }
    try {
        foreach ($entry in @(Get-StartApps -ErrorAction Stop)) {
            $appId = [string]$entry.AppID
            if ($appId -match '^([^!]+)!') {
                $family = $matches[1]
                $name = [string]$entry.Name
                if ($name -and -not $map.ContainsKey($family)) { $map[$family] = $name }
            }
        }
    }
    catch { }
    return $map
}

function Get-AUAppxPackages {
    [CmdletBinding()]
    param(
        [switch]$IncludeSystemComponents,
        [switch]$IncludeProvisioned,
        [switch]$AllUsers
    )
    if (-not (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue)) { return @() }
    $entries = [System.Collections.Generic.List[object]]::new()
    $isAdmin = Test-AUAdministrator
    $friendlyNames = Get-AUAppxFriendlyNameMap
    $packages = @()
    try {
        if ($AllUsers -and $isAdmin) { $packages = @(Get-AppxPackage -AllUsers -ErrorAction Stop) }
        else { $packages = @(Get-AppxPackage -ErrorAction Stop) }
    }
    catch {
        try { $packages = @(Get-AppxPackage -ErrorAction SilentlyContinue) } catch { $packages = @() }
    }

    foreach ($pkg in $packages) {
        try {
            if ($pkg.IsFramework -and -not $IncludeSystemComponents) { continue }
            $manifest = Get-AUAppxManifestInfo -InstallLocation $pkg.InstallLocation
            $name = if ($manifest.DisplayName) { $manifest.DisplayName } else { $null }
            if (-not $name -and $pkg.PackageFamilyName -and $friendlyNames.ContainsKey([string]$pkg.PackageFamilyName)) {
                $name = $friendlyNames[[string]$pkg.PackageFamilyName]
            }
            $looksLikeId = (-not $name) -or ($name -match '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-')
            if ($looksLikeId -and -not $IncludeSystemComponents) {
                # Unresolved resource name and no Start-menu entry: this is a
                # background/system package, not an independently removable app.
                continue
            }
            if (-not $name) { $name = [string]$pkg.Name }
            $publisher = if ($manifest.PublisherName) { $manifest.PublisherName } else { [string]$pkg.Publisher }
            $entries.Add([pscustomobject]@{
                Source              = 'AppX'
                SourceDetail        = 'Get-AppxPackage'
                Name                = $name.Trim()
                Version             = [string]$pkg.Version
                Publisher           = $publisher.Trim()
                InstallLocation     = [string]$pkg.InstallLocation
                InstallDate         = ''
                Architecture        = [string]$pkg.Architecture
                InstallType         = 'AppX'
                UninstallString     = ''
                QuietUninstallString = ''
                ModifyPath          = ''
                ProductCode         = $null
                RegistryPath        = $null
                RegistryKeyName     = $null
                RegistryHive        = $null
                RegistryView        = $null
                DisplayIcon         = $null
                EstimatedSizeBytes  = $null
                SystemComponent     = ([bool]$pkg.IsFramework -or [bool]$pkg.NonRemovable)
                IsUpdate            = $false
                IsFramework         = [bool]$pkg.IsFramework
                NonRemovable        = [bool]$pkg.NonRemovable
                PackageFullName     = [string]$pkg.PackageFullName
                PackageFamilyName   = [string]$pkg.PackageFamilyName
                PackageName         = [string]$pkg.Name
                PackageStatus       = [string]$pkg.Status
                PackageSignature    = [string]$pkg.SignatureKind
                WingetId            = $null
                ChocoPackage        = $null
                ScoopApp            = $null
                DetectConfidence    = $null
            }) | Out-Null
        }
        catch { }
    }

    if ($IncludeProvisioned -and $isAdmin -and (Get-Command Get-AppxProvisionedPackage -ErrorAction SilentlyContinue)) {
        try {
            foreach ($pkg in @(Get-AppxProvisionedPackage -Online -ErrorAction Stop)) {
                $entries.Add([pscustomobject]@{
                    Source              = 'Provisioned'
                    SourceDetail        = 'Get-AppxProvisionedPackage'
                    Name                = ([string]$pkg.DisplayName).Trim()
                    Version             = [string]$pkg.Version
                    Publisher           = [string]$pkg.PublisherId
                    InstallLocation     = [string]$pkg.InstallLocation
                    InstallDate         = ''
                    Architecture        = [string]$pkg.Architecture
                    InstallType         = 'Provisioned'
                    UninstallString     = ''
                    QuietUninstallString = ''
                    ModifyPath          = ''
                    ProductCode         = $null
                    RegistryPath        = $null
                    RegistryKeyName     = $null
                    RegistryHive        = $null
                    RegistryView        = $null
                    DisplayIcon         = $null
                    EstimatedSizeBytes  = $null
                    SystemComponent     = $false
                    IsUpdate            = $false
                    IsFramework         = $false
                    NonRemovable        = $false
                    PackageFullName     = [string]$pkg.PackageName
                    PackageFamilyName   = $null
                    PackageName         = [string]$pkg.PackageName
                    PackageStatus       = ''
                    PackageSignature    = ''
                    WingetId            = $null
                    ChocoPackage        = $null
                    ScoopApp            = $null
                    DetectConfidence    = $null
                }) | Out-Null
            }
        }
        catch { }
    }

    return $entries.ToArray()
}

# -------------------------------------------------------------------------------
# winget discovery (cached - the CLI is slow, so it never blocks the default list)
# -------------------------------------------------------------------------------

function ConvertFrom-AUWingetTable {
    [CmdletBinding()]
    param([string[]]$Lines)
    $packages = [System.Collections.Generic.List[object]]::new()
    if (-not $Lines -or $Lines.Count -eq 0) { return $packages }
    $headerIndex = -1
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i] -match '^\s*Name\s+Id\s+Version') { $headerIndex = $i; break }
    }
    if ($headerIndex -lt 0) { return $packages }
    $header = $Lines[$headerIndex]
    $idIdx = $header.IndexOf('Id')
    $verIdx = $header.IndexOf('Version')
    $availIdx = $header.IndexOf('Available')
    $srcIdx = $header.IndexOf('Source')
    if ($idIdx -lt 1 -or $verIdx -le $idIdx) { return $packages }

    for ($i = $headerIndex + 1; $i -lt $Lines.Count; $i++) {
        $line = $Lines[$i]
        if (-not $line -or $line -match '^\s*-{3,}\s*$') { continue }
        if ($line.Length -le $idIdx) { continue }
        try {
            $name = $line.Substring(0, $idIdx).Trim()
            $idEnd = if ($verIdx -gt $idIdx) { $verIdx } else { $line.Length }
            $id = if ($line.Length -gt $idIdx) { $line.Substring($idIdx, [Math]::Min($idEnd - $idIdx, $line.Length - $idIdx)).Trim() } else { '' }
            $versionEnd = if ($availIdx -gt $verIdx) { $availIdx } elseif ($srcIdx -gt $verIdx) { $srcIdx } else { $line.Length }
            $version = if ($line.Length -gt $verIdx) { $line.Substring($verIdx, [Math]::Min($versionEnd - $verIdx, $line.Length - $verIdx)).Trim() } else { '' }
            $source = ''
            if ($srcIdx -gt 0 -and $line.Length -gt $srcIdx) {
                $source = $line.Substring($srcIdx).Trim()
            }
            if (-not $name -or -not $id) { continue }
            if ($name -match '^(Name|-+)$') { continue }
            $packages.Add([pscustomobject]@{
                Name    = $name
                Id      = $id
                Version = $version
                Source  = $source
            }) | Out-Null
        }
        catch { }
    }
    return $packages
}

function Get-AUWingetInventory {
    [CmdletBinding()]
    param([switch]$Refresh, [switch]$Force)
    $state = Get-AUState
    $cacheFile = Join-Path $state.CacheRoot 'winget-inventory.json'
    $ttl = [int]$state.Config.WingetCacheHours
    $cache = $null
    if (-not $Refresh -and (Test-Path -LiteralPath $cacheFile)) {
        try {
            $cache = Get-Content -LiteralPath $cacheFile -Raw -ErrorAction Stop | ConvertFrom-Json
            $fetched = [datetime]$cache.fetched
            if (-not $Force -and ((Get-Date) - $fetched).TotalHours -lt $ttl) {
                return [pscustomobject]@{
                    Packages = @($cache.packages)
                    Fetched  = $fetched
                    Cached   = $true
                    Error    = $null
                }
            }
        }
        catch { $cache = $null }
    }

    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        return [pscustomobject]@{ Packages = @(); Fetched = $null; Cached = $false; Error = 'winget not installed' }
    }

    Write-AUConsole '  winget: refreshing package inventory (this can take ~15 seconds)...' -Level Detail
    $result = Invoke-AUProcess -FilePath 'winget.exe' `
        -Arguments 'list --accept-source-agreements --disable-interactivity' `
        -TimeoutSeconds 90 -NoWindow
    $packages = @()
    $errorText = $result.Error
    if ($result.TimedOut) { $errorText = 'winget list timed out' }
    elseif ($result.ExitCode -ne 0 -and $result.StdErr) { $errorText = $result.StdErr.Trim() }
    if (-not $errorText) {
        $lines = @($result.StdOut -split "`r?`n")
        $packages = @(ConvertFrom-AUWingetTable -Lines $lines)
    }

    if ($packages.Count -gt 0) {
        try {
            $null = Initialize-AUDirectory -Path $state.CacheRoot
            $payload = [ordered]@{
                fetched  = (Get-Date).ToString('o')
                count    = $packages.Count
                packages = $packages
            }
            $payload | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $cacheFile -Encoding utf8 -Force
        }
        catch { }
    }

    return [pscustomobject]@{
        Packages = $packages
        Fetched  = (Get-Date)
        Cached   = $false
        Error    = $errorText
    }
}

# -------------------------------------------------------------------------------
# Chocolatey / Scoop discovery
# -------------------------------------------------------------------------------

function Get-AUChocolateyApps {
    [CmdletBinding()]
    param()
    $entries = [System.Collections.Generic.List[object]]::new()
    $roots = @()
    if ($env:ChocolateyInstall) { $roots += (Join-Path $env:ChocolateyInstall 'lib') }
    $roots += 'C:\ProgramData\chocolatey\lib'
    foreach ($root in ($roots | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        try {
            foreach ($dir in Get-ChildItem -LiteralPath $root -Directory -ErrorAction Stop) {
                $nuspec = Get-ChildItem -LiteralPath $dir.FullName -Filter '*.nuspec' -File -ErrorAction SilentlyContinue | Select-Object -First 1
                $version = ''
                $publisher = ''
                if ($nuspec) {
                    try {
                        [xml]$xml = Get-Content -LiteralPath $nuspec.FullName -Raw -ErrorAction Stop
                        $version = [string]$xml.package.metadata.version
                        $publisher = [string]$xml.package.metadata.authors
                    }
                    catch { }
                }
                $entries.Add([pscustomobject]@{
                    Source = 'Chocolatey'; SourceDetail = $root
                    Name = $dir.Name; Version = $version; Publisher = $publisher
                    InstallLocation = $dir.FullName; InstallDate = ''; Architecture = 'Any'
                    InstallType = 'Chocolatey'; UninstallString = "choco uninstall $($dir.Name) -y"
                    QuietUninstallString = ''; ModifyPath = ''; ProductCode = $null
                    RegistryPath = $null; RegistryKeyName = $null; RegistryHive = $null; RegistryView = $null
                    DisplayIcon = $null; EstimatedSizeBytes = $null; SystemComponent = $false
                    IsUpdate = $false; IsFramework = $false; NonRemovable = $false
                    PackageFullName = $null; PackageFamilyName = $null; PackageName = $null
                    WingetId = $null; ChocoPackage = $dir.Name; ScoopApp = $null; DetectConfidence = $null
                }) | Out-Null
            }
        }
        catch { }
    }
    return $entries.ToArray()
}

function Get-AUScoopApps {
    [CmdletBinding()]
    param()
    $entries = [System.Collections.Generic.List[object]]::new()
    $roots = @()
    if ($env:SCOOP) { $roots += (Join-Path $env:SCOOP 'apps') } else { $roots += (Join-Path $HOME 'scoop\apps') }
    if ($env:SCOOP_GLOBAL) { $roots += (Join-Path $env:SCOOP_GLOBAL 'apps') } else { $roots += 'C:\ProgramData\scoop\apps' }
    foreach ($root in ($roots | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        try {
            foreach ($dir in Get-ChildItem -LiteralPath $root -Directory -ErrorAction Stop) {
                $current = Join-Path $dir.FullName 'current'
                $location = if (Test-Path -LiteralPath $current) { $current } else { $dir.FullName }
                $version = ''
                $manifestPath = Join-Path $current 'manifest.json'
                if (Test-Path -LiteralPath $manifestPath) {
                    try {
                        $m = Get-Content -LiteralPath $manifestPath -Raw -ErrorAction Stop | ConvertFrom-Json
                        $version = [string]$m.version
                    }
                    catch { }
                }
                $entries.Add([pscustomobject]@{
                    Source = 'Scoop'; SourceDetail = $root
                    Name = $dir.Name; Version = $version; Publisher = 'Scoop'
                    InstallLocation = $location; InstallDate = ''; Architecture = 'Any'
                    InstallType = 'Scoop'; UninstallString = "scoop uninstall $($dir.Name)"
                    QuietUninstallString = ''; ModifyPath = ''; ProductCode = $null
                    RegistryPath = $null; RegistryKeyName = $null; RegistryHive = $null; RegistryView = $null
                    DisplayIcon = $null; EstimatedSizeBytes = $null; SystemComponent = $false
                    IsUpdate = $false; IsFramework = $false; NonRemovable = $false
                    PackageFullName = $null; PackageFamilyName = $null; PackageName = $null
                    WingetId = $null; ChocoPackage = $null; ScoopApp = $dir.Name; DetectConfidence = $null
                }) | Out-Null
            }
        }
        catch { }
    }
    return $entries.ToArray()
}

# -------------------------------------------------------------------------------
# Portable candidates (identifiable only - never a whole-disk scan)
# -------------------------------------------------------------------------------

function Get-AUPortableCandidates {
    [CmdletBinding()]
    param([object[]]$KnownEntries)
    $entries = [System.Collections.Generic.List[object]]::new()
    $knownLocations = @($KnownEntries | ForEach-Object { $_.InstallLocation } | Where-Object { $_ })
    $roots = @()
    $roots += (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages')
    $roots += (Join-Path $env:LOCALAPPDATA 'Programs')
    $roots += (Join-Path $env:USERPROFILE 'Applications')
    foreach ($root in ($roots | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        try {
            $dirs = @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction Stop | Select-Object -First 250)
        }
        catch { continue }
        foreach ($dir in $dirs) {
            if ($KnownLocations | Where-Object { Test-AUPathEqual -Path1 $_ -Path2 $dir.FullName }) { continue }
            try {
                $exe = Get-ChildItem -LiteralPath $dir.FullName -Filter '*.exe' -File -Recurse -Depth 2 -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -notmatch '(?i)unins|setup|update|crash|helper|report' } |
                    Sort-Object Length -Descending | Select-Object -First 1
                if (-not $exe) { continue }
                if ($KnownEntries | Where-Object { $_.Name -and (Get-AUNormalizedName $_.Name) -eq (Get-AUNormalizedName $dir.Name) }) { continue }
                $size = Get-AUPathSize -Path $dir.FullName
                $entries.Add([pscustomobject]@{
                    Source = 'Portable'; SourceDetail = $root
                    Name = $dir.Name; Version = ''; Publisher = ''
                    InstallLocation = $dir.FullName; InstallDate = ''
                    Architecture = 'Unknown'; InstallType = 'Portable'
                    UninstallString = ''; QuietUninstallString = ''; ModifyPath = ''
                    ProductCode = $null; RegistryPath = $null; RegistryKeyName = $null
                    RegistryHive = $null; RegistryView = $null; DisplayIcon = $exe.FullName
                    EstimatedSizeBytes = $size; SystemComponent = $false
                    IsUpdate = $false; IsFramework = $false; NonRemovable = $false
                    PackageFullName = $null; PackageFamilyName = $null; PackageName = $null
                    WingetId = $null; ChocoPackage = $null; ScoopApp = $null; DetectConfidence = 45
                    PortableExe = $exe.FullName
                }) | Out-Null
            }
            catch { }
        }
    }
    return $entries.ToArray()
}

# -------------------------------------------------------------------------------
# Merging / deduplication
# -------------------------------------------------------------------------------

function Get-AUEntryPublisherKey {
    param([string]$Publisher)
    if (-not $Publisher) { return '' }
    return ($Publisher.ToLowerInvariant() -replace '[^a-z0-9]', '')
}

function Merge-AUApplicationInventory {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object[]]$Entries, [object[]]$AllEntriesForSharing)

    $clusters = [System.Collections.Generic.List[object]]::new()

    foreach ($entry in $Entries) {
        if (-not $entry.Name) { continue }
        $norm = Get-AUNormalizedName -Text $entry.Name
        if (-not $norm) { $norm = $entry.Name.ToLowerInvariant() }
        $pubKey = Get-AUEntryPublisherKey -Publisher $entry.Publisher
        $locKey = if ($entry.InstallLocation) { ConvertTo-AUPathKey $entry.InstallLocation } else { '' }

        $target = $null
        foreach ($cluster in $clusters) {
            if ($cluster.NormName -ne $norm) { continue }
            $pubCompatible = (-not $cluster.PublisherKey) -or (-not $pubKey) -or ($cluster.PublisherKey -eq $pubKey) -or
                             ($cluster.PublisherKey.Length -ge 3 -and $pubKey.Length -ge 3 -and ($cluster.PublisherKey.Contains($pubKey) -or $pubKey.Contains($cluster.PublisherKey)))
            if (-not $pubCompatible) { continue }
            if ($locKey -and $cluster.LocationKeys.Count -gt 0) {
                $locationCompatible = $false
                foreach ($existing in $cluster.LocationKeys) {
                    if ($existing -eq $locKey) { $locationCompatible = $true; break }
                    if ((Test-AUPathUnder -Path $locKey -Parent $existing) -or (Test-AUPathUnder -Path $existing -Parent $locKey)) {
                        $locationCompatible = $true; break
                    }
                }
                if (-not $locationCompatible) { continue }
            }
            $target = $cluster
            break
        }

        if (-not $target) {
            $target = [pscustomobject]@{
                NormName     = $norm
                PublisherKey = $pubKey
                LocationKeys = [System.Collections.Generic.List[string]]::new()
                Entries      = [System.Collections.Generic.List[object]]::new()
            }
            $clusters.Add($target) | Out-Null
        }
        if (-not $target.PublisherKey) { $target.PublisherKey = $pubKey }
        if ($locKey -and -not $target.LocationKeys.Contains($locKey)) { $target.LocationKeys.Add($locKey) }
        $target.Entries.Add($entry) | Out-Null
    }

    $apps = [System.Collections.Generic.List[object]]::new()
    foreach ($cluster in $clusters) {
        $entriesInCluster = @($cluster.Entries)
        if ($entriesInCluster.Count -eq 0) { continue }

        $registryEntries = @($entriesInCluster | Where-Object { $_.Source -eq 'Registry' })
        $appxEntries     = @($entriesInCluster | Where-Object { $_.Source -in @('AppX', 'Provisioned') })
        $wingetEntries   = @($entriesInCluster | Where-Object { $_.Source -eq 'Winget' })
        $chocoEntries    = @($entriesInCluster | Where-Object { $_.Source -eq 'Chocolatey' })
        $scoopEntries    = @($entriesInCluster | Where-Object { $_.Source -eq 'Scoop' })
        $portableEntries = @($entriesInCluster | Where-Object { $_.Source -eq 'Portable' })

        $master = $null
        $master = $registryEntries | Where-Object { $_.UninstallString -or $_.QuietUninstallString } | Select-Object -First 1
        if (-not $master) { $master = $appxEntries | Select-Object -First 1 }
        if (-not $master) { $master = $chocoEntries | Select-Object -First 1 }
        if (-not $master) { $master = $scoopEntries | Select-Object -First 1 }
        if (-not $master) { $master = $wingetEntries | Select-Object -First 1 }
        if (-not $master) { $master = $portableEntries | Select-Object -First 1 }
        if (-not $master) { $master = $entriesInCluster[0] }

        $allLocations = @($entriesInCluster | ForEach-Object { $_.InstallLocation } | Where-Object { $_ } | Select-Object -Unique)
        $existingLocations = @($allLocations | Where-Object { Test-Path -LiteralPath $_ -ErrorAction SilentlyContinue })
        $installLocation = $null
        if ($master.InstallLocation -and $master.InstallLocation -in $existingLocations) { $installLocation = $master.InstallLocation }
        elseif ($existingLocations.Count -gt 0) { $installLocation = $existingLocations[0] }
        elseif ($allLocations.Count -gt 0) { $installLocation = $allLocations[0] }

        $version = @($entriesInCluster | ForEach-Object { $_.Version } | Where-Object { $_ } | Select-Object -Unique) -join ', '
        $publisher = $master.Publisher
        if (-not $publisher) { $publisher = ($entriesInCluster | Where-Object { $_.Publisher } | Select-Object -First 1).Publisher }
        if (-not $publisher) { $publisher = 'Unknown' }

        $productCode = ($entriesInCluster | ForEach-Object { $_.ProductCode } | Where-Object { $_ } | Select-Object -First 1)
        $packageFullName = ($appxEntries | ForEach-Object { $_.PackageFullName } | Where-Object { $_ } | Select-Object -First 1)
        $packageFamilyName = ($appxEntries | ForEach-Object { $_.PackageFamilyName } | Where-Object { $_ } | Select-Object -First 1)
        $packageName = ($appxEntries | ForEach-Object { $_.PackageName } | Where-Object { $_ } | Select-Object -First 1)
        $wingetId = ($wingetEntries | ForEach-Object { $_.WingetId } | Where-Object { $_ } | Select-Object -First 1)
        $chocoPackage = ($chocoEntries | ForEach-Object { $_.ChocoPackage } | Where-Object { $_ } | Select-Object -First 1)
        $scoopApp = ($scoopEntries | ForEach-Object { $_.ScoopApp } | Where-Object { $_ } | Select-Object -First 1)

        $installType = if ($appxEntries.Count -gt 0) { 'AppX' }
                       elseif ($productCode -and ($registryEntries | Where-Object { $_.InstallType -eq 'MSI' })) { 'MSI' }
                       elseif ($registryEntries.Count -gt 0) { 'EXE' }
                       elseif ($chocoEntries.Count -gt 0) { 'Chocolatey' }
                       elseif ($scoopEntries.Count -gt 0) { 'Scoop' }
                       elseif ($wingetEntries.Count -gt 0) { 'Winget' }
                       elseif ($portableEntries.Count -gt 0) { 'Portable' }
                       else { 'Unknown' }

        $architectures = @($entriesInCluster | ForEach-Object { $_.Architecture } | Where-Object { $_ } | Select-Object -Unique)
        $architecture = if ($architectures.Count -eq 0) { 'Unknown' }
                        elseif ($architectures.Count -eq 1) { $architectures[0] }
                        else { 'Mixed' }

        $sources = @($entriesInCluster | ForEach-Object { $_.Source } | Select-Object -Unique)
        $confidence = 50
        $evidence = [System.Collections.Generic.List[string]]::new()
        if ($registryEntries.Count -gt 0) {
            $confidence = 62
            $evidence.Add("Windows Uninstall registry entry ($($registryEntries.Count))")
            if ($productCode) { $confidence += 6; $evidence.Add("Product code $productCode") }
            if ($master.UninstallString) { $confidence += 8; $evidence.Add('Native uninstall command present') }
            if ($installLocation -and (Test-Path -LiteralPath $installLocation -ErrorAction SilentlyContinue)) {
                $confidence += 12; $evidence.Add('Installation directory exists')
            }
            if ($publisher -and $publisher -ne 'Unknown') { $confidence += 4 }
            if ($master.InstallType -eq 'MSI') { $confidence += 3 }
        }
        if ($appxEntries.Count -gt 0) {
            $confidence = [Math]::Max($confidence, 82)
            $evidence.Add("AppX/MSIX package registration ($($appxEntries.Count))")
            if ($packageFamilyName) { $confidence += 5 }
        }
        if ($wingetEntries.Count -gt 0) {
            $confidence = [Math]::Max($confidence, 55)
            $evidence.Add("winget package inventory ($($wingetEntries.Count))")
        }
        if ($chocoEntries.Count -gt 0) { $confidence = [Math]::Max($confidence, 78); $evidence.Add('Chocolatey package') }
        if ($scoopEntries.Count -gt 0) { $confidence = [Math]::Max($confidence, 74); $evidence.Add('Scoop package') }
        if ($portableEntries.Count -gt 0 -and $sources.Count -eq 1) { $confidence = 45; $evidence.Add('Portable directory heuristic') }
        if ($sources.Count -gt 1) { $confidence += 3; $evidence.Add("Cross-source match: $($sources -join ', ')") }
        if ($master.SystemComponent -or $master.NonRemovable) { $confidence = [Math]::Max($confidence, 85) }
        $confidence = [Math]::Min(99, $confidence)

        $rawEntries = @($entriesInCluster | ForEach-Object {
            [ordered]@{
                Source          = $_.Source
                SourceDetail    = $_.SourceDetail
                Name            = $_.Name
                Version         = $_.Version
                Publisher       = $_.Publisher
                InstallLocation = $_.InstallLocation
                InstallType     = $_.InstallType
                Architecture    = $_.Architecture
                UninstallString = $_.UninstallString
                QuietUninstallString = $_.QuietUninstallString
                ProductCode     = $_.ProductCode
                RegistryPath    = $_.RegistryPath
                PackageFullName = $_.PackageFullName
                PackageFamilyName = $_.PackageFamilyName
                PackageName     = $_.PackageName
                WingetId        = $_.WingetId
                ChocoPackage    = $_.ChocoPackage
                ScoopApp        = $_.ScoopApp
                EstimatedSizeBytes = $_.EstimatedSizeBytes
            }
        })

        $isProtected = Test-AUProtectedApplication -Name $master.Name -Publisher $publisher
        if ($master.NonRemovable) { $isProtected = $true }

        $app = [pscustomobject]@{
            PSTypeName         = 'N13.AppUninstaller.Application'
            ID                 = 0
            Name               = $master.Name
            Version            = if ($version) { $version } else { '' }
            Publisher          = $publisher
            InstallLocation    = $installLocation
            InstallRoots       = @($allLocations)
            InstallDate        = $master.InstallDate
            Architecture       = $architecture
            InstallType        = $installType
            Sources            = $sources
            UninstallString    = $master.UninstallString
            QuietUninstallString = $master.QuietUninstallString
            ProductCode        = $productCode
            PackageFullName    = $packageFullName
            PackageFamilyName  = $packageFamilyName
            PackageName        = $packageName
            PackageStatus      = $master.PackageStatus
            WingetId           = $wingetId
            ChocoPackage       = $chocoPackage
            ScoopApp           = $scoopApp
            RegistryPaths      = @($entriesInCluster | ForEach-Object { $_.RegistryPath } | Where-Object { $_ } | Select-Object -Unique)
            RegistryKeyNames   = @($entriesInCluster | ForEach-Object { $_.RegistryKeyName } | Where-Object { $_ } | Select-Object -Unique)
            EstimatedSizeBytes = $master.EstimatedSizeBytes
            Confidence         = $confidence
            ConfidenceLabel    = if ($confidence -ge 85) { 'High' } elseif ($confidence -ge 65) { 'Medium' } else { 'Low' }
            Evidence           = $evidence.ToArray()
            RawEntries         = $rawEntries
            IsSystemComponent  = [bool]$master.SystemComponent
            IsFramework        = [bool]$master.IsFramework
            IsUpdate           = [bool]$master.IsUpdate
            IsProtected        = $isProtected
            NonRemovable       = [bool]$master.NonRemovable
            DuplicateCount     = $entriesInCluster.Count
        }
        $apps.Add($app) | Out-Null
    }

    $sorted = @($apps | Sort-Object Name)
    $i = 1
    foreach ($app in $sorted) {
        $app.ID = $i
        $i++
    }
    return $sorted
}

# -------------------------------------------------------------------------------
# Inventory entry point (cached)
# -------------------------------------------------------------------------------

function Get-AUInventory {
    [CmdletBinding()]
    param(
        [switch]$IncludeSystemComponents,
        [switch]$IncludeUpdates,
        [switch]$IncludeAppx,
        [switch]$IncludeWinget,
        [switch]$IncludeStoreManagers,
        [switch]$IncludePortable,
        [switch]$IncludeProvisioned,
        [switch]$AllUsers,
        [switch]$Refresh
    )
    if (-not $PSBoundParameters.ContainsKey('IncludeAppx')) { $IncludeAppx = $true }
    if (-not $PSBoundParameters.ContainsKey('IncludeStoreManagers')) { $IncludeStoreManagers = $true }

    $state = Get-AUState
    $cacheKey = (@(
        [int][bool]$IncludeSystemComponents, [int][bool]$IncludeUpdates, [int][bool]$IncludeAppx,
        [int][bool]$IncludeWinget, [int][bool]$IncludeStoreManagers, [int][bool]$IncludePortable,
        [int][bool]$IncludeProvisioned, [int][bool]$AllUsers
    ) -join '') + '|' + $state.Version

    $ttl = [int]$state.Config.InventoryTtlSeconds
    if (-not $Refresh -and $state.Inventory -and $state.InventoryKey -eq $cacheKey -and $state.InventoryAt -and
        ((Get-Date) - $state.InventoryAt).TotalSeconds -lt $ttl) {
        return [pscustomobject]@{
            Apps       = $state.Inventory
            Diagnostics = $state.InventoryDiagnostics
            Cached     = $true
        }
    }

    $timings = [ordered]@{}
    $diagnostics = [System.Collections.Generic.List[string]]::new()
    $entries = [System.Collections.Generic.List[object]]::new()

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $reg = @(Get-AURegistryUninstallEntries -IncludeSystemComponents:$IncludeSystemComponents -IncludeUpdates:$IncludeUpdates)
        foreach ($e in $reg) { $entries.Add($e) | Out-Null }
        $timings['registry'] = $sw.ElapsedMilliseconds
    }
    catch { $diagnostics.Add("Registry discovery failed: $($_.Exception.Message)") }
    $sw.Restart()

    if ($IncludeAppx) {
        try {
            $appx = @(Get-AUAppxPackages -IncludeSystemComponents:$IncludeSystemComponents -IncludeProvisioned:$IncludeProvisioned -AllUsers:$AllUsers)
            foreach ($e in $appx) { $entries.Add($e) | Out-Null }
            $timings['appx'] = $sw.ElapsedMilliseconds
        }
        catch { $diagnostics.Add("AppX discovery failed: $($_.Exception.Message)") }
    }
    $sw.Restart()

    if ($IncludeStoreManagers) {
        try {
            $choco = @(Get-AUChocolateyApps)
            foreach ($e in $choco) { $entries.Add($e) | Out-Null }
        }
        catch { $diagnostics.Add("Chocolatey discovery failed: $($_.Exception.Message)") }
        try {
            $scoop = @(Get-AUScoopApps)
            foreach ($e in $scoop) { $entries.Add($e) | Out-Null }
        }
        catch { $diagnostics.Add("Scoop discovery failed: $($_.Exception.Message)") }
        $timings['storeManagers'] = $sw.ElapsedMilliseconds
    }
    $sw.Restart()

    if ($IncludeWinget) {
        try {
            $winget = Get-AUWingetInventory -Refresh:($Refresh -or -not $IncludeWinget)
            foreach ($p in $winget.Packages) {
                $entries.Add([pscustomobject]@{
                    Source = 'Winget'; SourceDetail = 'winget list'
                    Name = $p.Name; Version = $p.Version; Publisher = ''
                    InstallLocation = ''; InstallDate = ''; Architecture = 'Unknown'
                    InstallType = 'Winget'; UninstallString = ''; QuietUninstallString = ''
                    ModifyPath = ''; ProductCode = $null; RegistryPath = $null
                    RegistryKeyName = $null; RegistryHive = $null; RegistryView = $null
                    DisplayIcon = $null; EstimatedSizeBytes = $null; SystemComponent = $false
                    IsUpdate = $false; IsFramework = $false; NonRemovable = $false
                    PackageFullName = $null; PackageFamilyName = $null; PackageName = $null
                    WingetId = $p.Id; ChocoPackage = $null; ScoopApp = $null
                    DetectConfidence = $null
                }) | Out-Null
            }
            if ($winget.Error) { $diagnostics.Add("winget: $($winget.Error)") }
            $timings['winget'] = $sw.ElapsedMilliseconds
        }
        catch { $diagnostics.Add("winget discovery failed: $($_.Exception.Message)") }
    }
    $sw.Restart()

    if ($IncludePortable) {
        try {
            $portable = @(Get-AUPortableCandidates -KnownEntries $entries)
            foreach ($e in $portable) { $entries.Add($e) | Out-Null }
            $timings['portable'] = $sw.ElapsedMilliseconds
        }
        catch { $diagnostics.Add("Portable discovery failed: $($_.Exception.Message)") }
    }

    $apps = @(Merge-AUApplicationInventory -Entries $entries.ToArray())

    $state.Inventory = $apps
    $state.InventoryKey = $cacheKey
    $state.InventoryAt = Get-Date
    $state.InventoryDiagnostics = @($diagnostics)
    $state.InventoryTiming = $timings

    return [pscustomobject]@{
        Apps        = $apps
        Diagnostics = @($diagnostics)
        Timing      = $timings
        Cached      = $false
    }
}

function Get-InstalledApps {
    <#
    .SYNOPSIS
        Discovers installed applications from every major Windows source.
    .DESCRIPTION
        Reads the 64-bit and 32-bit Uninstall registry views (HKLM/HKCU),
        AppX/MSIX packages, and optionally winget, Chocolatey, Scoop and
        portable applications. Duplicate registrations are merged into one
        application object with source evidence and a confidence score.
        Win32_Product is never used.
    .EXAMPLE
        Get-InstalledApps
        Get-InstalledApps -IncludeWinget -IncludePortable -Refresh
    #>
    [CmdletBinding()]
    param(
        [switch]$IncludeSystemComponents,
        [switch]$IncludeUpdates,
        [switch]$IncludeWinget,
        [switch]$IncludeStoreManagers,
        [switch]$IncludePortable,
        [switch]$IncludeProvisioned,
        [switch]$AllUsers,
        [switch]$Refresh,
        [switch]$Json
    )
    if (-not $PSBoundParameters.ContainsKey('IncludeStoreManagers')) { $IncludeStoreManagers = $true }
    $params = @{
        IncludeSystemComponents = [bool]$IncludeSystemComponents
        IncludeUpdates          = [bool]$IncludeUpdates
        IncludeAppx             = $true
        IncludeWinget           = [bool]$IncludeWinget
        IncludeStoreManagers    = [bool]$IncludeStoreManagers
        IncludePortable         = [bool]$IncludePortable
        IncludeProvisioned      = [bool]$IncludeProvisioned
        AllUsers                = [bool]$AllUsers
        Refresh                 = [bool]$Refresh
    }
    $inventory = Get-AUInventory @params
    if ($Json) {
        return ($inventory.Apps | ConvertTo-Json -Depth 8)
    }
    return $inventory.Apps
}

function Resolve-AUApplication {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Target,
        [switch]$Refresh,
        [switch]$IncludeWinget,
        [switch]$IncludePortable
    )
    $inventory = Get-AUInventory -IncludeWinget:$IncludeWinget -IncludePortable:$IncludePortable -Refresh:$Refresh
    $apps = @($inventory.Apps)
    if ($Target -match '^\d+$') {
        $id = [int]$Target
        return @($apps | Where-Object { $_.ID -eq $id })
    }
    $exact = @($apps | Where-Object { $_.Name -eq $Target })
    if ($exact.Count -gt 0) { return $exact }

    $identity = @($apps | Where-Object {
        ($_.ProductCode -and $_.ProductCode -eq $Target) -or
        ($_.PackageFullName -and $_.PackageFullName -eq $Target) -or
        ($_.PackageFamilyName -and $_.PackageFamilyName -eq $Target) -or
        ($_.WingetId -and $_.WingetId -eq $Target) -or
        ($_.ChocoPackage -and $_.ChocoPackage -eq $Target) -or
        ($_.ScoopApp -and $_.ScoopApp -eq $Target)
    })
    if ($identity.Count -gt 0) { return $identity }

    $normTarget = Get-AUNormalizedName -Text $Target
    $norm = @($apps | Where-Object { (Get-AUNormalizedName -Text $_.Name) -eq $normTarget })
    if ($norm.Count -gt 0) { return $norm }

    $wild = @($apps | Where-Object {
        $_.Name -like "*$Target*" -or
        $_.Publisher -like "*$Target*" -or
        $_.InstallLocation -like "*$Target*" -or
        ($_.WingetId -and $_.WingetId -like "*$Target*")
    })
    return $wild
}
