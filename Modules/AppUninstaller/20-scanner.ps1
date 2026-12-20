# ═══════════════════════════════════════════════════════════════════════════════
# N13 Deep Application Uninstaller - Analysis / removal-plan scanner
# ═══════════════════════════════════════════════════════════════════════════════

function New-AUPlanItem {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Type,
        [Parameter(Mandatory)][string]$Action,
        [string]$Path,
        [string]$Key,
        [string]$Name,
        [Parameter(Mandatory)][string]$Category,
        [int]$Confidence = 50,
        [string]$Reason,
        [switch]$Auto,
        [switch]$RequiresAdmin,
        [switch]$Blocked,
        [long]$SizeBytes = 0,
        [hashtable]$Data = @{}
    )
    return [pscustomobject]@{
        Type          = $Type
        Action        = $Action
        Path          = $Path
        Key           = $Key
        Name          = $Name
        Category      = $Category
        Confidence    = $Confidence
        ConfidenceLabel = if ($Confidence -ge 85) { 'Confirmed' } elseif ($Confidence -ge 65) { 'Probable' } elseif ($Confidence -ge 40) { 'Possible' } else { 'Review' }
        Reason        = $Reason
        Auto          = [bool]$Auto
        RequiresAdmin = [bool]$RequiresAdmin
        Blocked       = [bool]$Blocked
        SizeBytes     = $SizeBytes
        Size          = if ($SizeBytes -gt 0) { Format-AUSize $SizeBytes } else { '' }
        Status        = 'Planned'
        Data          = $Data
    }
}

function Add-AUPlanItem {
    param(
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][object]$Item,
        [ValidateSet('Files', 'Registry', 'Services', 'Tasks', 'Startup', 'Environment', 'Firewall', 'Drivers', 'ManualReview', 'Protected')]
        [string]$Bucket = 'Files'
    )
    $identity = @($Item.Type, $Item.Path, $Item.Key, $Item.Name) -join '|'
    foreach ($existing in @($Plan.$Bucket)) {
        $existingIdentity = @($existing.Type, $existing.Path, $existing.Key, $existing.Name) -join '|'
        if ($existingIdentity -eq $identity) { return $false }
    }
    $Plan.$Bucket = @($Plan.$Bucket) + @($Item)
    return $true
}

# -------------------------------------------------------------------------------
# Install roots, executable names
# -------------------------------------------------------------------------------

function Get-AUExecutableFromCommandLine {
    [CmdletBinding()]
    param([AllowEmptyString()][string]$CommandLine)
    if ([string]::IsNullOrWhiteSpace($CommandLine)) { return $null }
    $cmd = $CommandLine.Trim()
    $cmd = $cmd -replace '^\\\?\?\\', ''
    try { $cmd = [Environment]::ExpandEnvironmentVariables($cmd) } catch { }
    if ($cmd -match '^"([^"]+)"') { $p = $matches[1] }
    elseif ($cmd -match '^\\SystemRoot\\(.+)') { $p = Join-Path $env:SystemRoot $matches[1] }
    elseif ($cmd -match '^(?i)(system32|syswow64)\\(.+)$') { $p = Join-Path $env:SystemRoot $matches[0] }
    else {
        $parsed = ConvertFrom-AUCommandLine -CommandLine $cmd
        $p = $parsed.FileName
    }
    if (-not $p) { return $null }
    return $p.Trim().Trim('"')
}

function Get-AUAppExecutableNames {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$App, [string[]]$InstallRoots)
    $names = [System.Collections.Generic.List[string]]::new()
    $generic = @(
        'uninstall', 'uninstaller', 'unins000', 'unins001', 'uninst', 'setup', 'install',
        'installer', 'update', 'updater', 'helper', 'crashreport', 'crashpad', 'report',
        'elevate', 'vc_redist', 'vcredist', 'dotnet', 'directx', 'dxsetup', 'maintenancetool'
    )
    $add = {
        param([string]$value)
        if (-not $value) { return }
        $leaf = $null
        try { $leaf = Get-AULeafName -Path ($value.Trim().Trim('"')) } catch { }
        if (-not $leaf) { $leaf = [System.IO.Path]::GetFileName($value) }
        if ($leaf -and $leaf -match '(?i)\.(exe|dll)$') {
            $base = [System.IO.Path]::GetFileNameWithoutExtension($leaf).ToLowerInvariant()
            if ($generic -contains $base) { return }
            $names.Add($leaf) | Out-Null
        }
    }
    & $add $App.UninstallString
    & $add $App.QuietUninstallString
    foreach ($raw in @($App.RawEntries)) {
        if ($raw.UninstallString) { & $add $raw.UninstallString }
        if ($raw.QuietUninstallString) { & $add $raw.QuietUninstallString }
        if ($raw.DisplayIcon) { & $add (($raw.DisplayIcon -split ',')[0]) }
    }
    foreach ($root in @($InstallRoots)) {
        if (-not $root -or -not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        try {
            $entries = @([System.IO.Directory]::EnumerateFiles($root) | Select-Object -First 250)
            foreach ($file in $entries) {
                if ($file -match '(?i)\.exe$') {
                    $leaf = [System.IO.Path]::GetFileName($file)
                    if ($leaf -notmatch '(?i)unins|setup|update|crash|report|helper') { $names.Add($leaf) | Out-Null }
                }
            }
        }
        catch { }
    }
    return @($names | Select-Object -Unique)
}

function Get-AUAppInstallRoots {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$App)
    $roots = [System.Collections.Generic.List[string]]::new()
    $candidates = [System.Collections.Generic.List[string]]::new()
    if ($App.InstallLocation) { $candidates.Add($App.InstallLocation) | Out-Null }
    foreach ($raw in @($App.RawEntries)) {
        if ($raw.InstallLocation) { $candidates.Add($raw.InstallLocation) | Out-Null }
    }
    foreach ($value in @($App.UninstallString, $App.QuietUninstallString)) {
        $exe = Get-AUExecutableFromCommandLine -CommandLine $value
        if ($exe -and $exe -match '(?i)\.(exe|dll)$') {
            $dir = Get-AUParentPath -Path $exe
            if ($dir -and (Test-Path -LiteralPath $dir)) { $candidates.Add($dir) | Out-Null }
        }
    }
    if ($App.InstallType -eq 'Scoop' -and $App.InstallLocation) {
        $parent = Get-AUParentPath -Path $App.InstallLocation
        if ($parent) { $candidates.Add($parent) | Out-Null }
    }

    foreach ($candidate in $candidates) {
        if (-not $candidate) { continue }
        $resolved = Resolve-AUExistingPath -Path $candidate
        if (-not $resolved) { continue }
        if (-not (Get-Item -LiteralPath $resolved -Force).PSIsContainer) { continue }
        # Never treat Windows or a shared runtime directory as an app root.
        $blocked = @($env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData,
                     (Join-Path $env:ProgramFiles 'Common Files'), (Join-Path ${env:ProgramFiles(x86)} 'Common Files'))
        $isBlocked = $false
        foreach ($b in $blocked) {
            if ($b -and (Test-AUPathEqual -Path1 $resolved -Path2 $b)) { $isBlocked = $true; break }
        }
        if ($isBlocked) { continue }
        if (-not $roots.Contains($resolved)) { $roots.Add($resolved) | Out-Null }
    }

    # Keep the deepest roots when one root is contained by another.
    $sorted = @($roots | Sort-Object { $_.Length } -Descending)
    $final = [System.Collections.Generic.List[string]]::new()
    foreach ($root in $sorted) {
        $contained = $false
        foreach ($kept in $final) {
            if (Test-AUPathUnder -Path $root -Parent $kept) { $contained = $true; break }
        }
        if (-not $contained) { $final.Add($root) | Out-Null }
    }
    return @($final)
}

# -------------------------------------------------------------------------------
# Process analysis
# -------------------------------------------------------------------------------

function Get-AUAppProcesses {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$App,
        [string[]]$InstallRoots,
        [string[]]$ExeNames
    )
    $critical = Get-AUCriticalProcessNames
    $snapshot = Get-AUProcessSnapshot -Refresh
    $byId = @{}
    foreach ($p in $snapshot) { $byId[$p.Id] = $p }

    $result = [System.Collections.Generic.List[object]]::new()
    $ownedIds = @{}

    foreach ($p in $snapshot) {
        if (-not $p.Path) { continue }
        if ($critical -contains $p.Name.ToLowerInvariant()) { continue }
        $isOwned = $false
        $reason = $null
        foreach ($root in $InstallRoots) {
            if (Test-AUPathUnder -Path $p.Path -Parent $root) { $isOwned = $true; $reason = "executable is inside $root"; break }
        }
        if (-not $isOwned -and $p.Path -notmatch '(?i)\\Windows\\') {
            $leaf = [System.IO.Path]::GetFileName($p.Path)
            if ($ExeNames -contains $leaf) {
                # Name-only matches are reported, never auto-stopped.
                $result.Add([pscustomobject]@{
                    Id = $p.Id; Name = $p.Name; Path = $p.Path; ParentId = $null
                    IsOwned = $false; IsProbable = $true; IsCritical = $false
                    Reason = 'executable name matches the application (path not verified)'
                }) | Out-Null
                continue
            }
        }
        if ($isOwned) {
            $ownedIds[$p.Id] = $true
            $result.Add([pscustomobject]@{
                Id = $p.Id; Name = $p.Name; Path = $p.Path; ParentId = $null
                IsOwned = $true; IsProbable = $false; IsCritical = $false
                Reason = $reason
            }) | Out-Null
        }
    }

    # Add verified child processes (parent-child relationship) for reporting.
    try {
        $cim = @(Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, Name, ExecutablePath -ErrorAction SilentlyContinue)
        $parentMap = @{}
        foreach ($c in $cim) { $parentMap[[int]$c.ProcessId] = [int]$c.ParentProcessId }
        foreach ($entry in @($result)) {
            if (-not $entry.IsOwned) { continue }
            $ownerPid = $entry.Id
            foreach ($c in $cim) {
                if ([int]$c.ParentProcessId -eq $ownerPid -and -not ($result | Where-Object { $_.Id -eq [int]$c.ProcessId })) {
                    $childPath = [string]$c.ExecutablePath
                    $childOwned = $false
                    if ($childPath) {
                        foreach ($root in $InstallRoots) {
                            if (Test-AUPathUnder -Path $childPath -Parent $root) { $childOwned = $true; break }
                        }
                    }
                    if ($critical -contains ([string]$c.Name).ToLowerInvariant()) { continue }
                    $result.Add([pscustomobject]@{
                        Id = [int]$c.ProcessId; Name = ([string]$c.Name -replace '\.exe$', ''); Path = $childPath
                        ParentId = $ownerPid; IsOwned = $childOwned; IsProbable = (-not $childOwned)
                        IsCritical = $false
                        Reason = if ($childOwned) { "child of application process $ownerPid" } else { "child of application process $ownerPid (path not verified)" }
                    }) | Out-Null
                }
            }
        }
    }
    catch { }
    return @($result)
}

# -------------------------------------------------------------------------------
# Services / drivers
# -------------------------------------------------------------------------------

function Get-AUServiceSnapshot {
    [CmdletBinding()]
    param([switch]$Refresh)
    $state = Get-AUState
    if (-not $Refresh -and $state.ServiceCache -and $state.DriverCache) {
        return [pscustomobject]@{ Services = $state.ServiceCache; Drivers = $state.DriverCache }
    }
    $services = [System.Collections.Generic.List[object]]::new()
    $drivers = [System.Collections.Generic.List[object]]::new()
    try {
        foreach ($s in @(Get-CimInstance Win32_Service -Property Name, DisplayName, PathName, StartMode, State, ProcessId, Description -ErrorAction Stop)) {
            $services.Add([pscustomobject]@{
                Name = [string]$s.Name; DisplayName = [string]$s.DisplayName
                PathName = [string]$s.PathName; StartMode = [string]$s.StartMode
                State = [string]$s.State; ProcessId = [int]$s.ProcessId
                Description = [string]$s.Description; Kind = 'Service'
                RegistryKey = "HKLM:\SYSTEM\CurrentControlSet\Services\$($s.Name)"
            }) | Out-Null
        }
    }
    catch {
        try {
            foreach ($s in @(Get-Service -ErrorAction Stop)) {
                $services.Add([pscustomobject]@{
                    Name = $s.Name; DisplayName = $s.DisplayName; PathName = ''
                    StartMode = ''; State = [string]$s.Status; ProcessId = 0
                    Description = ''; Kind = 'Service'
                    RegistryKey = "HKLM:\SYSTEM\CurrentControlSet\Services\$($s.Name)"
                }) | Out-Null
            }
        }
        catch { }
    }
    try {
        foreach ($d in @(Get-CimInstance Win32_SystemDriver -Property Name, DisplayName, PathName, StartMode, State -ErrorAction Stop)) {
            $drivers.Add([pscustomobject]@{
                Name = [string]$d.Name; DisplayName = [string]$d.DisplayName
                PathName = [string]$d.PathName; StartMode = [string]$d.StartMode
                State = [string]$d.State; ProcessId = 0; Description = ''
                Kind = 'Driver'; RegistryKey = "HKLM:\SYSTEM\CurrentControlSet\Services\$($d.Name)"
            }) | Out-Null
        }
    }
    catch { }
    $state.ServiceCache = $services.ToArray()
    $state.DriverCache = $drivers.ToArray()
    return [pscustomobject]@{ Services = $state.ServiceCache; Drivers = $state.DriverCache }
}

function Get-AUServiceMatches {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$App,
        [string[]]$InstallRoots,
        [string[]]$ExeNames
    )
    $snapshot = Get-AUServiceSnapshot
    $critical = @(
        'winmgmt', 'rpcss', 'rpcss', 'dcomlaunch', 'lsm', 'samss', 'eventlog', 'schedule', 'themes',
        'audioendpointbuilder', 'audiosrv', 'bfe', 'mpssvc', 'windefend', 'securityhealthservice',
        'wuauserv', 'bits', 'cryptsvc', 'trustedinstaller', 'msiserver', 'plugplay', 'power',
        'profssvc', 'seclogon', 'termservice', 'lanmanserver', 'lanmanworkstation', 'dnscache',
        'dhcp', 'nsi', 'netprofm', 'nlasvc', 'sysmain', 'wscsvc', 'wsearch', 'spooler'
    )
    $result = [System.Collections.Generic.List[object]]::new()
    foreach ($svc in @($snapshot.Services) + @($snapshot.Drivers)) {
        if ($critical -contains $svc.Name.ToLowerInvariant()) { continue }
        $image = Get-AUExecutableFromCommandLine -CommandLine $svc.PathName
        $owned = $false
        $reason = $null
        if ($image) {
            foreach ($root in $InstallRoots) {
                if (Test-AUPathUnder -Path $image -Parent $root) { $owned = $true; $reason = "binary is inside $root"; break }
            }
        }
        if (-not $owned -and $image -and $image -match '(?i)\\Windows\\') { continue }
        $probable = $false
        if (-not $owned) {
            $svcNorm = Get-AUNormalizedName -Text $svc.Name
            $appNorm = Get-AUNormalizedName -Text $App.Name
            if ($svcNorm -and $appNorm -and ($svcNorm -eq $appNorm -or $svcNorm.StartsWith($appNorm) -or $appNorm.StartsWith($svcNorm))) {
                $probable = $true
                $reason = 'service name strongly matches the application (binary not verified)'
            }
        }
        if (-not $owned -and -not $probable) { continue }
        $result.Add([pscustomobject]@{
            Name = $svc.Name
            DisplayName = $svc.DisplayName
            PathName = $svc.PathName
            ImagePath = $image
            State = $svc.State
            StartMode = $svc.StartMode
            Kind = $svc.Kind
            RegistryKey = $svc.RegistryKey
            IsOwned = $owned
            IsProbable = $probable
            Reason = $reason
        }) | Out-Null
    }
    return @($result)
}

# -------------------------------------------------------------------------------
# Scheduled tasks
# -------------------------------------------------------------------------------

function Get-AUScheduledTaskSnapshot {
    [CmdletBinding()]
    param([switch]$Refresh)
    $state = Get-AUState
    if (-not $Refresh -and $state.TaskCache) { return $state.TaskCache }
    $tasks = [System.Collections.Generic.List[object]]::new()
    if (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue) {
        try {
            foreach ($task in @(Get-ScheduledTask -ErrorAction Stop)) {
                $actions = @()
                foreach ($action in @($task.Actions)) {
                    $actions += [pscustomobject]@{
                        Execute = [string]$action.Execute
                        Arguments = [string]$action.Arguments
                        WorkingDirectory = [string]$action.WorkingDirectory
                    }
                }
                $tasks.Add([pscustomobject]@{
                    TaskName = [string]$task.TaskName
                    TaskPath = [string]$task.TaskPath
                    FullName = ([string]$task.TaskPath + [string]$task.TaskName)
                    State = [string]$task.State
                    Author = [string]$task.Author
                    Description = [string]$task.Description
                    Actions = $actions
                }) | Out-Null
            }
        }
        catch { }
    }
    if ($tasks.Count -eq 0) {
        # Fallback for hosts where the ScheduledTasks module is unavailable.
        try {
            $csv = & schtasks.exe /query /fo CSV /v 2>$null
            $rows = @($csv | ConvertFrom-Csv)
            foreach ($row in $rows) {
                $taskName = [string]$row.TaskName
                if (-not $taskName) { continue }
                $tasks.Add([pscustomobject]@{
                    TaskName = ($taskName -split '\\')[-1]
                    TaskPath = if ($taskName -match '^(.*\\)') { $matches[1] } else { '\' }
                    FullName = $taskName
                    State = [string]$row.Status
                    Author = [string]$row.'Author'
                    Description = ''
                    Actions = @([pscustomobject]@{ Execute = [string]$row.'Task To Run'; Arguments = ''; WorkingDirectory = '' })
                }) | Out-Null
            }
        }
        catch { }
    }
    $state.TaskCache = $tasks.ToArray()
    return $state.TaskCache
}

function Get-AUScheduledTaskMatches {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$App,
        [string[]]$InstallRoots,
        [string[]]$ExeNames
    )
    $result = [System.Collections.Generic.List[object]]::new()
    foreach ($task in @(Get-AUScheduledTaskSnapshot)) {
        if ($task.TaskPath -match '(?i)^\\Microsoft\\') { continue }
        $owned = $false
        $probable = $false
        $reason = $null
        foreach ($action in @($task.Actions)) {
            $exe = $action.Execute
            if (-not $exe) { continue }
            $resolved = $null
            if ($exe -match '^[A-Za-z]:\\' -or $exe -match '^\\\\') { $resolved = $exe }
            else {
                foreach ($root in $InstallRoots) {
                    $candidate = Join-Path $root $exe
                    if (Test-Path -LiteralPath $candidate) { $resolved = $candidate; break }
                }
            }
            if ($resolved) {
                foreach ($root in $InstallRoots) {
                    if (Test-AUPathUnder -Path $resolved -Parent $root) { $owned = $true; $reason = "task action runs $resolved"; break }
                }
            }
            $leaf = if ($resolved) { [System.IO.Path]::GetFileName($resolved) } else { [System.IO.Path]::GetFileName($exe) }
            if (-not $owned -and $leaf -and ($ExeNames -contains $leaf)) {
                $probable = $true
                $reason = 'task action executable name matches the application'
            }
            if ($owned) { break }
        }
        if (-not $owned -and -not $probable) {
            $taskNorm = Get-AUNormalizedName -Text $task.TaskName
            $appNorm = Get-AUNormalizedName -Text $App.Name
            if ($taskNorm -and $appNorm -and ($taskNorm -eq $appNorm -or $taskNorm.StartsWith($appNorm))) {
                $probable = $true
                $reason = 'task name strongly matches the application'
            }
        }
        if (-not $owned -and -not $probable) { continue }
        $result.Add([pscustomobject]@{
            FullName = $task.FullName
            TaskName = $task.TaskName
            TaskPath = $task.TaskPath
            State = $task.State
            Author = $task.Author
            Actions = $task.Actions
            IsOwned = $owned
            IsProbable = $probable
            Reason = $reason
        }) | Out-Null
    }
    return @($result)
}

# -------------------------------------------------------------------------------
# Startup / environment / firewall
# -------------------------------------------------------------------------------

function Get-AUStartupCandidates {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$App,
        [string[]]$InstallRoots,
        [string[]]$ExeNames
    )
    $items = [System.Collections.Generic.List[object]]::new()
    $runKeys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
    )
    foreach ($key in ($runKeys | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $key)) { continue }
        try { $props = Get-ItemProperty -LiteralPath $key -ErrorAction Stop } catch { continue }
        foreach ($prop in $props.PSObject.Properties) {
            if ($prop.Name -match '^(PSPath|PSParentPath|PSChildName|PSDrive|PSProvider)$') { continue }
            $command = [string]$prop.Value
            $exe = Get-AUExecutableFromCommandLine -CommandLine $command
            $owned = $false
            $probable = $false
            if ($exe) {
                foreach ($root in $InstallRoots) {
                    if (Test-AUPathUnder -Path $exe -Parent $root) { $owned = $true; break }
                }
                $leaf = [System.IO.Path]::GetFileName($exe)
                if (-not $owned -and $leaf -and ($ExeNames -contains $leaf)) { $probable = $true }
            }
            if (-not $owned -and -not $probable) {
                $propNorm = Get-AUNormalizedName -Text $prop.Name
                $appNorm = Get-AUNormalizedName -Text $App.Name
                if ($propNorm -and $appNorm -and ($propNorm -eq $appNorm)) { $probable = $true }
            }
            if (-not $owned -and -not $probable) { continue }
            $items.Add([pscustomobject]@{
                Type = 'RegistryValue'; Action = 'DeleteValue'; Key = $key; Name = $prop.Name
                Value = $command; IsOwned = $owned; IsProbable = $probable
                Reason = if ($owned) { 'startup command points inside the application directory' } else { 'startup entry name/executable matches the application' }
            }) | Out-Null
        }
    }

    $startupDirs = @(
        (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'),
        (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Startup')
    )
    foreach ($dir in ($startupDirs | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) { continue }
        try { $files = @(Get-ChildItem -LiteralPath $dir -File -ErrorAction Stop) } catch { continue }
        foreach ($file in $files) {
            if ($file.Extension -notin @('.lnk', '.url')) { continue }
            $target = $null
            if ($file.Extension -eq '.lnk') { $target = (Get-AUShortcutInfo -Path $file.FullName).TargetPath }
            $owned = $false
            $probable = $false
            if ($target) {
                foreach ($root in $InstallRoots) {
                    if (Test-AUPathUnder -Path $target -Parent $root) { $owned = $true; break }
                }
                if (-not $owned -and ($ExeNames -contains [System.IO.Path]::GetFileName($target))) { $probable = $true }
            }
            if (-not $owned -and -not $probable) {
                $fileNorm = Get-AUNormalizedName -Text $file.BaseName
                $appNorm = Get-AUNormalizedName -Text $App.Name
                if ($fileNorm -and $appNorm -and ($fileNorm -eq $appNorm)) { $probable = $true }
            }
            if (-not $owned -and -not $probable) { continue }
            $items.Add([pscustomobject]@{
                Type = 'File'; Action = 'QuarantineFile'; Path = $file.FullName; Name = $file.Name
                Value = $target; IsOwned = $owned; IsProbable = $probable
                Reason = if ($owned) { 'startup shortcut target is inside the application directory' } else { 'startup shortcut name matches the application' }
            }) | Out-Null
        }
    }
    return @($items)
}

function Get-AUEnvironmentCandidates {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$App, [string[]]$InstallRoots)
    $items = [System.Collections.Generic.List[object]]::new()
    $keys = @(
        @{ Key = 'HKCU:\Environment'; Scope = 'User' },
        @{ Key = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment'; Scope = 'Machine' }
    )
    $tokens = @(Get-AUNameTokens -Text $App.Name) + @(Get-AUVendorToken -Publisher $App.Publisher)
    $tokens = @($tokens | Where-Object { $_ -and $_.Length -ge 3 } | Select-Object -Unique)
    foreach ($entry in $keys) {
        if (-not (Test-Path -LiteralPath $entry.Key)) { continue }
        try { $props = Get-ItemProperty -LiteralPath $entry.Key -ErrorAction Stop } catch { continue }
        foreach ($prop in $props.PSObject.Properties) {
            if ($prop.Name -match '^(PSPath|PSParentPath|PSChildName|PSDrive|PSProvider)$') { continue }
            $value = [string]$prop.Value
            $nameNorm = Get-AUNormalizedName -Text $prop.Name
            $nameMatch = $false
            foreach ($token in $tokens) {
                if ($nameNorm -and ($nameNorm -split ' ') -contains $token.ToLowerInvariant()) { $nameMatch = $true; break }
            }
            $valueMatch = $false
            if ($value) {
                $expanded = [Environment]::ExpandEnvironmentVariables($value)
                foreach ($root in $InstallRoots) {
                    if ($expanded -and $expanded.IndexOf($root, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $valueMatch = $true; break }
                }
            }
            if (-not $nameMatch -and -not $valueMatch) { continue }
            if (-not $valueMatch) { continue }  # never delete an env var only because of its name
            $items.Add([pscustomobject]@{
                Type = 'RegistryValue'; Action = 'DeleteEnvironmentVariable'; Key = $entry.Key; Name = $prop.Name
                Value = $value; Scope = $entry.Scope; IsOwned = $true; IsProbable = $false
                Reason = 'environment variable value references the application directory'
            }) | Out-Null
        }
    }
    return @($items)
}

function Get-AUFirewallCandidates {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$App, [string[]]$InstallRoots)
    $items = [System.Collections.Generic.List[object]]::new()
    $key = 'HKLM:\SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy\FirewallRules'
    if (-not (Test-Path -LiteralPath $key)) { return @() }
    try { $props = Get-ItemProperty -LiteralPath $key -ErrorAction Stop } catch { return @() }
    foreach ($prop in $props.PSObject.Properties) {
        if ($prop.Name -match '^(PSPath|PSParentPath|PSChildName|PSDrive|PSProvider)$') { continue }
        $data = [string]$prop.Value
        if ($data -notmatch '(?:^|\|)App=([^|]+)') { continue }
        $appPath = $matches[1].Trim()
        if (-not $appPath -or $appPath -eq 'System') { continue }
        $appPath = $appPath -replace '^\\\?\?\\', ''
        $owned = $false
        foreach ($root in $InstallRoots) {
            if (Test-AUPathUnder -Path $appPath -Parent $root) { $owned = $true; break }
        }
        if (-not $owned) { continue }
        $ruleName = $prop.Name
        if ($data -match '(?:^|\|)Name=([^|]+)') { $ruleName = $matches[1] }
        $items.Add([pscustomobject]@{
            Type = 'FirewallRule'; Action = 'DeleteFirewallRule'; Name = $prop.Name
            Value = $ruleName; Program = $appPath; IsOwned = $true; IsProbable = $false
            Reason = 'firewall rule is bound to an application executable'
        }) | Out-Null
    }
    return @($items)
}

# -------------------------------------------------------------------------------
# Targeted registry reference search (COM, file associations, leftovers)
# -------------------------------------------------------------------------------

function Find-AURegistryReferences {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Needle,
        [string[]]$Roots = @('HKCU\Software', 'HKLM\Software', 'HKLM\SYSTEM\CurrentControlSet\Services'),
        [int]$TimeoutMs = 30000
    )
    $state = Get-AUState
    $cacheKey = $Needle.ToLowerInvariant() + '|' + ($Roots -join ',')
    if ($state.ReferenceCache.ContainsKey($cacheKey)) {
        $cached = $state.ReferenceCache[$cacheKey]
        if (((Get-Date) - $cached.At).TotalMinutes -lt 60) { return $cached.Results }
    }
    $results = [System.Collections.Generic.List[object]]::new()
    $reg = Join-Path $env:SystemRoot 'System32\reg.exe'
    foreach ($root in $Roots) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $proc = Invoke-AUProcess -FilePath $reg -Arguments ('query "{0}" /f "{1}" /d /s' -f $root, $Needle) `
            -TimeoutSeconds ([int][Math]::Ceiling($TimeoutMs / 1000)) -NoWindow
        if ($proc.TimedOut -or $proc.ExitCode -notin @(0, 1)) { continue }
        $currentKey = $null
        foreach ($line in @($proc.StdOut -split "`r?`n")) {
            if ($line -match '^HKEY_') {
                $currentKey = $line.Trim()
                continue
            }
            if (-not $currentKey) { continue }
            if ($line -match '^\s+(.+?)\s{2,}(REG_[A-Z_]+)\s{2,}(.*)$') {
                $valueName = $matches[1].Trim()
                $type = $matches[2]
                $data = $matches[3]
                if ($data -notmatch [regex]::Escape($Needle)) { continue }
                $results.Add([pscustomobject]@{
                    NativeKey = $currentKey
                    ValueName = $valueName
                    Type      = $type
                    Data      = $data
                    Root      = $root
                }) | Out-Null
                if ($results.Count -ge 500) { break }
            }
        }
        if ($results.Count -ge 500) { break }
        if ($sw.ElapsedMilliseconds -gt $TimeoutMs) { break }
    }
    $state.ReferenceCache[$cacheKey] = [pscustomobject]@{ At = (Get-Date); Results = $results.ToArray() }
    return $results.ToArray()
}

function ConvertFrom-AUNativeRegistryKey {
    param([string]$NativeKey)
    if (-not $NativeKey) { return $null }
    $p = $NativeKey
    $p = $p -replace '^HKEY_LOCAL_MACHINE', 'HKLM:'
    $p = $p -replace '^HKEY_CURRENT_USER', 'HKCU:'
    $p = $p -replace '^HKEY_CLASSES_ROOT', 'HKCR:'
    $p = $p -replace '^HKEY_USERS', 'HKU:'
    return $p
}

function Get-AURegistryReferenceCandidates {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$App,
        [string[]]$InstallRoots,
        [string[]]$ExeNames,
        [switch]$Deep
    )
    $items = [System.Collections.Generic.List[object]]::new()
    if (-not $Deep -or $InstallRoots.Count -eq 0) { return @() }
    $needle = $InstallRoots | Sort-Object { $_.Length } -Descending | Select-Object -First 1
    if (-not $needle) { return @() }

    Write-AUConsole '  registry: searching for application-specific references...' -Level Detail
    $refs = @(Find-AURegistryReferences -Needle $needle -Roots @(
        'HKCU\Software', 'HKLM\Software', 'HKLM\SYSTEM\CurrentControlSet\Services'
    ) -TimeoutMs ([int](Get-AUConfig -Name 'RegistrySearchTimeoutMs')))

    $seenKeys = @{}
    foreach ($ref in $refs) {
        $providerKey = ConvertFrom-AUNativeRegistryKey -NativeKey $ref.NativeKey
        if (-not $providerKey) { continue }
        if ($seenKeys.ContainsKey($providerKey)) { continue }
        $seenKeys[$providerKey] = $true

        $lower = $ref.NativeKey.ToLowerInvariant()
        if ($lower -match '\\currentversion\\uninstall\\') { continue }  # handled exactly
        if ($lower -match '\\currentversion\\run(once)?$' -or $lower -match '\\currentversion\\run(once)?\\') { continue }
        if ($lower -match '\\app paths\\') { continue }
        if ($lower -match '\\services\\[^\\]+$') { continue }
        if ($lower -match '\\environment$') { continue }
        if ($lower -match '\\firewallrules$') { continue }

        $confidence = 60
        $reason = 'registry value references the application directory'
        if ($lower -match '\\classes\\clsid\\\{[0-9a-f-]+\}\\(inprocserver32|localserver32)$') {
            $confidence = 88
            $reason = 'COM server registration points inside the application directory'
        }
        elseif ($lower -match '\\classes\\.+\\shell\\open\\command$') {
            $confidence = 84
            $reason = 'file association command points inside the application directory'
        }
        elseif ($lower -match '\\classes\\applications\\') {
            $confidence = 82
            $reason = 'application registration points inside the application directory'
        }
        elseif ($lower -match '\\classes\\') {
            $confidence = 70
            $reason = 'shell/class registration references the application directory'
        }

        # Never auto-delete top-level vendor keys or broad Software keys.
        $relative = $ref.NativeKey
        $depth = @($relative.Split('\')).Count
        $isBroad = ($depth -le 4 -and $lower -notmatch '\\classes\\') -or
                   ($lower -match '^hkey_local_machine\\software\\[^\\]+$') -or
                   ($lower -match '^hkey_current_user\\software\\[^\\]+$')
        if ($isBroad) { $confidence = [Math]::Min($confidence, 35); $reason += ' (broad key - manual review)' }

        $items.Add([pscustomobject]@{
            ProviderKey = $providerKey
            NativeKey   = $ref.NativeKey
            ValueName   = $ref.ValueName
            Data        = $ref.Data
            Confidence  = $confidence
            Reason      = $reason
            IsBroad     = $isBroad
        }) | Out-Null
    }
    return @($items)
}

# -------------------------------------------------------------------------------
# Native uninstall plan
# -------------------------------------------------------------------------------

function Get-AUNativeUninstallPlan {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$App)
    $plan = [pscustomobject]@{
        Method              = 'None'
        Display             = 'No native uninstaller found'
        FilePath            = $null
        Arguments           = ''
        Silent              = $false
        Trusted             = $false
        TrustReason         = ''
        RequiresScript      = $false
        ProductCode         = $App.ProductCode
        InstallerEngine     = $null
        CanRun              = $false
        Notes               = [System.Collections.Generic.List[string]]::new()
    }

    if ($App.InstallType -eq 'AppX' -and $App.PackageFullName) {
        $plan.Method = 'AppX'
        $plan.Display = "Remove-AppxPackage -Package $($App.PackageFullName)"
        $plan.Trusted = -not $App.NonRemovable
        $plan.TrustReason = if ($App.NonRemovable) { 'package is marked non-removable' } else { 'signed AppX/MSIX package registration' }
        $plan.CanRun = $plan.Trusted
        return $plan
    }
    if ($App.InstallType -eq 'Provisioned' -and $App.PackageName) {
        $plan.Method = 'ProvisionedAppX'
        $plan.Display = "Remove-AppxProvisionedPackage -Online -PackageName $($App.PackageName)"
        $plan.Trusted = $true
        $plan.TrustReason = 'provisioned package (explicit flag required)'
        $plan.CanRun = $false
        $plan.Notes.Add('Provisioned package removal must be requested explicitly.')
        return $plan
    }
    if ($App.InstallType -eq 'Chocolatey' -and $App.ChocoPackage) {
        $plan.Method = 'Chocolatey'
        $plan.Display = "choco uninstall $($App.ChocoPackage) -y"
        $plan.FilePath = (Get-Command choco.exe -ErrorAction SilentlyContinue).Source
        $plan.Arguments = "uninstall `"$($App.ChocoPackage)`" -y"
        $plan.Silent = $true
        $plan.Trusted = [bool]$plan.FilePath
        $plan.TrustReason = if ($plan.FilePath) { 'official Chocolatey CLI' } else { 'choco.exe not found' }
        $plan.CanRun = [bool]$plan.FilePath
        return $plan
    }
    if ($App.InstallType -eq 'Scoop' -and $App.ScoopApp) {
        $plan.Method = 'Scoop'
        $plan.Display = "scoop uninstall $($App.ScoopApp)"
        $plan.FilePath = (Get-Command scoop.cmd, scoop.ps1, scoop -ErrorAction SilentlyContinue | Select-Object -First 1).Source
        $plan.Arguments = "uninstall `"$($App.ScoopApp)`""
        $plan.Silent = $false
        $plan.Trusted = [bool]$plan.FilePath
        $plan.TrustReason = if ($plan.FilePath) { 'official Scoop launcher' } else { 'scoop not found' }
        $plan.CanRun = [bool]$plan.FilePath
        return $plan
    }

    $uninstall = $App.QuietUninstallString
    $useQuiet = [bool]$uninstall
    if (-not $uninstall) { $uninstall = $App.UninstallString }

    if ($uninstall) {
        $parsed = ConvertFrom-AUCommandLine -CommandLine $uninstall
        $file = $parsed.FileName
        $arguments = $parsed.Arguments
        if ($file -and $file -match '(?i)msiexec(\.exe)?$') {
            $code = $App.ProductCode
            if (-not $code -and $uninstall -match '(\{[0-9A-Fa-f-]{36}\})') { $code = $matches[1] }
            if ($code) {
                $plan.Method = 'MSI'
                $plan.ProductCode = $code
                $plan.FilePath = Join-Path $env:SystemRoot 'System32\msiexec.exe'
                $plan.Arguments = "/x $code /qn /norestart"
                $plan.Silent = $true
                $plan.Trusted = $true
                $plan.TrustReason = 'Microsoft Windows Installer product code'
                $plan.Display = "msiexec.exe $($plan.Arguments)"
                $plan.CanRun = $true
                return $plan
            }
            $plan.Notes.Add('msiexec command has no product code; it will be run as recorded.')
        }

        if ($file) {
            if (-not [System.IO.Path]::IsPathRooted($file)) {
                $resolved = Get-Command $file -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($resolved) { $file = $resolved.Source }
            }
            $plan.FilePath = $file
            $plan.Arguments = $arguments
            $plan.Method = if ($file -match '(?i)\.msi$') { 'MSI-Bundle' } else { 'EXE' }
            $ext = [System.IO.Path]::GetExtension($file).ToLowerInvariant()
            $plan.RequiresScript = $ext -in @('.cmd', '.bat', '.ps1', '.vbs', '.js')

            if (-not $useQuiet -and -not $plan.RequiresScript) {
                $engine = Get-AUInstallerEngine -Path $file
                $plan.InstallerEngine = $engine
                switch ($engine) {
                    'NSIS'         { $arguments = ($arguments + ' /S').Trim(); $plan.Silent = $true }
                    'InnoSetup'    { $arguments = ($arguments + ' /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-').Trim(); $plan.Silent = $true }
                    'MSIWrapper'   { $arguments = ($arguments + ' /quiet /norestart').Trim(); $plan.Silent = $true }
                    'Squirrel'     { $arguments = ($arguments + ' --silent').Trim(); $plan.Silent = $true }
                    default        { $plan.Silent = $false }
                }
                $plan.Arguments = $arguments.Trim()
            }
            elseif ($useQuiet) {
                $plan.Silent = $true
            }

            $plan.Display = ('"{0}" {1}' -f $file, $plan.Arguments).Trim()
            $trustRoots = @(
                $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:SystemRoot,
                (Join-Path $env:LOCALAPPDATA 'Programs'), (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages')
            ) + @($App.InstallRoots)
            $isTrustedLocation = $false
            foreach ($root in $trustRoots) {
                if ($root -and (Test-AUPathUnder -Path $file -Parent $root -AllowEqual)) { $isTrustedLocation = $true; break }
            }
            $signature = Get-AUFileSignature -Path $file
            if (-not (Test-Path -LiteralPath $file)) {
                $plan.Trusted = $false
                $plan.TrustReason = 'uninstaller executable does not exist'
            }
            elseif ($plan.RequiresScript) {
                $plan.Trusted = $false
                $plan.TrustReason = 'uninstaller is a script; explicit approval required'
            }
            elseif (-not $isTrustedLocation -and -not $signature.IsValid) {
                $plan.Trusted = $false
                $plan.TrustReason = 'uninstaller is outside trusted directories and is not validly signed'
            }
            else {
                $plan.Trusted = $true
                $plan.TrustReason = if ($signature.IsValid) { "signature valid: $($signature.Signer)" } else { 'uninstaller is inside a trusted installation directory' }
            }
            $plan.CanRun = $true
            return $plan
        }
    }

    if ($App.ProductCode) {
        $plan.Method = 'MSI'
        $plan.FilePath = Join-Path $env:SystemRoot 'System32\msiexec.exe'
        $plan.Arguments = "/x $($App.ProductCode) /qn /norestart"
        $plan.Silent = $true
        $plan.Trusted = $true
        $plan.TrustReason = 'Windows Installer product code'
        $plan.Display = "msiexec.exe $($plan.Arguments)"
        $plan.CanRun = $true
        return $plan
    }

    if ($App.WingetId) {
        $plan.Method = 'Winget'
        $plan.Display = "winget uninstall --id $($App.WingetId) --exact --silent"
        $plan.FilePath = (Get-Command winget.exe -ErrorAction SilentlyContinue).Source
        $plan.Arguments = "uninstall --id `"$($App.WingetId)`" --exact --silent --accept-source-agreements --disable-interactivity"
        $plan.Silent = $true
        $plan.Trusted = [bool]$plan.FilePath
        $plan.TrustReason = if ($plan.FilePath) { 'official winget CLI' } else { 'winget not found' }
        $plan.CanRun = [bool]$plan.FilePath
        return $plan
    }

    $plan.Notes.Add('No safe native uninstall command was identified. Deep cleanup requires explicit confirmation.')
    return $plan
}

# -------------------------------------------------------------------------------
# Filesystem candidates
# -------------------------------------------------------------------------------

function Get-AUNameMatchVariants {
    param([object]$App, [string[]]$ExeNames)
    $variants = [System.Collections.Generic.List[string]]::new()
    $add = { param($v) if ($v -and $v.Length -ge 3) { $variants.Add($v) | Out-Null } }
    & $add $App.Name
    & $add (Get-AUNormalizedName -Text $App.Name)
    & $add (Get-AUVendorToken -Publisher $App.Publisher)
    foreach ($name in @($ExeNames)) {
        if ($name) { & $add ([System.IO.Path]::GetFileNameWithoutExtension($name)) }
    }
    return @($variants | Select-Object -Unique)
}

function Test-AUNameStrongMatch {
    param([string]$FolderName, [object]$App, [string[]]$ExeNames)
    if (-not $FolderName) { return $false }
    $folderNorm = Get-AUNormalizedName -Text $FolderName
    if (-not $folderNorm) { return $false }
    $genericFolders = @(
        'uninstall', 'uninstaller', 'setup', 'install', 'installer', 'update', 'updater',
        'helper', 'crash', 'crashreport', 'crashpad', 'report', 'temp', 'cache', 'logs'
    )
    if ($genericFolders -contains $folderNorm) { return $false }
    $targets = @(
        (Get-AUNormalizedName -Text $App.Name),
        (Get-AUNormalizedName -Text $App.PackageName)
    ) + @($ExeNames | ForEach-Object { Get-AUNormalizedName -Text ([System.IO.Path]::GetFileNameWithoutExtension($_)) })
    $targets = @($targets | Where-Object { $_ -and $_.Length -ge 3 -and $genericFolders -notcontains $_ } | Select-Object -Unique)
    foreach ($target in $targets) {
        if ($folderNorm -eq $target) { return $true }
        if ($folderNorm.Length -ge 6 -and $target.Length -ge 6 -and ($folderNorm.StartsWith($target) -or $target.StartsWith($folderNorm))) { return $true }
    }
    return $false
}

function Test-AUInstallRootPayload {
    <#
    .SYNOPSIS
        Returns $true when a registered installation directory still contains an
        executable payload.
    .DESCRIPTION
        A stale uninstall registration can point at a folder that now holds user
        data (textures, mods, saves) or only leftovers. Removing such a folder
        automatically would destroy data that no longer belongs to the program.
        This check walks a few levels without following reparse points.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [string[]]$ExeNames,
        [int]$MaxDepth = 3,
        [int]$MaxEntries = 20000
    )
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $false }
    $wanted = @($ExeNames | Where-Object { $_ } |
        ForEach-Object { ([System.IO.Path]::GetFileName($_)).ToLowerInvariant() } |
        Where-Object { $_ } | Select-Object -Unique)

    $queue = [System.Collections.Generic.Queue[object]]::new()
    $queue.Enqueue(@{ Path = $Path; Depth = 0 })
    $seen = 0
    while ($queue.Count -gt 0 -and $seen -lt $MaxEntries) {
        $node = $queue.Dequeue()
        try {
            foreach ($entry in [System.IO.Directory]::EnumerateFileSystemEntries($node.Path)) {
                $seen++
                if ($seen -ge $MaxEntries) { break }
                try {
                    $attr = [System.IO.File]::GetAttributes($entry)
                    if (($attr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                    if (($attr -band [System.IO.FileAttributes]::Directory) -ne 0) {
                        if ($node.Depth -lt $MaxDepth) {
                            $queue.Enqueue(@{ Path = $entry; Depth = ($node.Depth + 1) })
                        }
                        continue
                    }
                    $name = [System.IO.Path]::GetFileName($entry)
                    if ($name -match '(?i)\.exe$') {
                        if ($wanted.Count -eq 0 -or $wanted -contains $name.ToLowerInvariant()) { return $true }
                        # Any executable still makes this a program directory
                        # rather than a repurposed user-data folder.
                        return $true
                    }
                }
                catch { }
            }
        }
        catch { }
    }
    return $false
}

function Get-AUFileCandidates {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$App,
        [string[]]$InstallRoots,
        [string[]]$ExeNames,
        [object[]]$Inventory,
        [switch]$IncludeAllUsers,
        [switch]$SkipShortcuts
    )
    $items = [System.Collections.Generic.List[object]]::new()
    $addedPaths = @{}
    $addItem = {
        param($item)
        $key = ConvertTo-AUPathKey -Path $item.Path
        if (-not $key -or $addedPaths.ContainsKey($key)) { return }
        $addedPaths[$key] = $true
        $items.Add($item) | Out-Null
    }

    # 1) Verified installation roots.
    foreach ($root in $InstallRoots) {
        if (-not $root -or -not (Test-Path -LiteralPath $root)) { continue }
        $protected = Test-AUProtectedPath -Path $root -AppName $App.Name -AllowVendorRoot
        if ($protected) {
            & $addItem (New-AUPlanItem -Type 'Directory' -Action 'Blocked' -Path $root -Category 'Protected' -Confidence 100 -Reason $protected -Blocked)
            continue
        }
        $isLink = Test-AUReparsePoint -Path $root
        $shared = Test-AUSharedPath -Path $root -ExcludeApp $App -Inventory $Inventory
        if ($shared) {
            & $addItem (New-AUPlanItem -Type 'Directory' -Action 'Blocked' -Path $root -Category 'SharedComponent' -Confidence 90 -Reason $shared -Blocked)
            continue
        }
        $size = Get-AUPathSize -Path $root
        # A registration can outlive the program: the folder may now hold user
        # data (stale entry) or nothing at all. Only remove it automatically when
        # the directory still contains an executable payload.
        $hasPayload = Test-AUInstallRootPayload -Path $root -ExeNames $ExeNames
        $autoRemove = (-not $isLink) -and $hasPayload
        if ($autoRemove) {
            & $addItem (New-AUPlanItem -Type 'Directory' -Action 'QuarantineDirectory' -Path $root -Category 'InstallDirectory' `
                -Confidence 98 -Reason 'registered installation directory' -Auto -SizeBytes $size `
                -Data @{ IsReparsePoint = $isLink; HasPayload = $true })
        }
        else {
            $reason = if (-not $hasPayload) {
                'registered installation directory no longer contains application executables; review before removal'
            }
            else {
                'registered installation directory is a reparse point; review before removal'
            }
            & $addItem (New-AUPlanItem -Type 'Directory' -Action 'QuarantineDirectory' -Path $root -Category 'InstallDirectory' `
                -Confidence 55 -Reason $reason -Auto:$false -SizeBytes $size `
                -Data @{ IsReparsePoint = $isLink; HasPayload = $false })
        }
    }

    # 2) Name-matched application directories in standard locations.
    $searchRoots = @(
        $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:LOCALAPPDATA,
        $env:APPDATA, (Join-Path $env:USERPROFILE 'AppData\LocalLow')
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique

    foreach ($searchRoot in $searchRoots) {
        try { $dirs = @(Get-ChildItem -LiteralPath $searchRoot -Directory -Force -ErrorAction Stop | Select-Object -First 800) }
        catch { continue }
        foreach ($dir in $dirs) {
            if (-not (Test-AUNameStrongMatch -FolderName $dir.Name -App $App -ExeNames $ExeNames)) { continue }
            $path = $dir.FullName
            $userScoped = @($env:LOCALAPPDATA, $env:APPDATA, (Join-Path $env:USERPROFILE 'AppData\LocalLow'))
            $protected = Test-AUProtectedPath -Path $path -AppName $App.Name -AllowVendorRoot:($userScoped -contains $searchRoot)
            if ($protected) { continue }
            $shared = Test-AUSharedPath -Path $path -ExcludeApp $App -Inventory $Inventory
            if ($shared) { continue }
            $containsUserData = $false
            if ($searchRoot -in @($env:LOCALAPPDATA, $env:APPDATA, (Join-Path $env:USERPROFILE 'AppData\LocalLow'))) {
                $containsUserData = Test-AUContainsUserDocuments -Path $path -MaxDepth 4
            }
            if ($containsUserData) {
                $size = Get-AUPathSize -Path $path
                & $addItem (New-AUPlanItem -Type 'Directory' -Action 'QuarantineDirectory' -Path $path -Category 'UserData' `
                    -Confidence 55 -Reason 'name matches the application but the directory contains user documents/saves/projects' `
                    -SizeBytes $size -Data @{ RequiresReview = $true })
            }
            else {
                $size = Get-AUPathSize -Path $path
                & $addItem (New-AUPlanItem -Type 'Directory' -Action 'QuarantineDirectory' -Path $path -Category 'ApplicationData' `
                    -Confidence 78 -Reason 'application-specific data directory (strong name match)' -Auto $true -SizeBytes $size)
            }
        }
    }

    # 3) Vendor\App data directories.
    $vendor = Get-AUVendorToken -Publisher $App.Publisher
    if ($vendor) {
        foreach ($base in @($env:LOCALAPPDATA, $env:APPDATA, $env:ProgramData)) {
            if (-not $base) { continue }
            $vendorDir = Join-Path $base $vendor
            if (-not (Test-Path -LiteralPath $vendorDir -PathType Container)) { continue }
            try { $subDirs = @(Get-ChildItem -LiteralPath $vendorDir -Directory -Force -ErrorAction Stop | Select-Object -First 200) } catch { continue }
            foreach ($sub in $subDirs) {
                if (-not (Test-AUNameStrongMatch -FolderName $sub.Name -App $App -ExeNames $ExeNames)) { continue }
                $path = $sub.FullName
                $shared = Test-AUSharedPath -Path $path -ExcludeApp $App -Inventory $Inventory
                if ($shared) { continue }
                $size = Get-AUPathSize -Path $path
                & $addItem (New-AUPlanItem -Type 'Directory' -Action 'QuarantineDirectory' -Path $path -Category 'ApplicationData' `
                    -Confidence 80 -Reason "application data under vendor directory ($vendor)" -Auto $true -SizeBytes $size)
            }
        }
    }

    # 4) AppX package data.
    if ($App.PackageFamilyName) {
        $pkgData = Join-Path $env:LOCALAPPDATA "Packages\$($App.PackageFamilyName)"
        if (Test-Path -LiteralPath $pkgData) {
            $size = Get-AUPathSize -Path $pkgData
            & $addItem (New-AUPlanItem -Type 'Directory' -Action 'QuarantineDirectory' -Path $pkgData -Category 'PackageData' `
                -Confidence 92 -Reason 'local AppX/MSIX package data container' -Auto $true -SizeBytes $size)
        }
    }

    # 5) MSI package cache for this product code.
    if ($App.ProductCode) {
        $cache = Join-Path $env:ProgramData "Package Cache\$($App.ProductCode)"
        if (Test-Path -LiteralPath $cache) {
            $size = Get-AUPathSize -Path $cache
            & $addItem (New-AUPlanItem -Type 'Directory' -Action 'QuarantineDirectory' -Path $cache -Category 'InstallerCache' `
                -Confidence 82 -Reason 'MSI cached installer payload for this product code' -SizeBytes $size -Data @{ RequiresReview = $true })
        }
    }

    # 6) Temp leftovers (direct children only, name matched).
    foreach ($tempRoot in @($env:TEMP, (Join-Path $env:LOCALAPPDATA 'Temp')) | Select-Object -Unique) {
        if (-not $tempRoot -or -not (Test-Path -LiteralPath $tempRoot -PathType Container)) { continue }
        try { $children = @(Get-ChildItem -LiteralPath $tempRoot -Force -ErrorAction Stop | Select-Object -First 2000) } catch { continue }
        foreach ($child in $children) {
            if (-not (Test-AUNameStrongMatch -FolderName ([System.IO.Path]::GetFileNameWithoutExtension($child.Name)) -App $App -ExeNames $ExeNames)) { continue }
            if ($child.Name -match '(?i)^(tmp|temp|crash|~)') { continue }
            $size = if ($child.PSIsContainer) { Get-AUPathSize -Path $child.FullName } else { [long]$child.Length }
            $itemType = if ($child.PSIsContainer) { 'Directory' } else { 'File' }
            $itemAction = if ($child.PSIsContainer) { 'DeleteDirectory' } else { 'DeleteFile' }
            & $addItem (New-AUPlanItem -Type $itemType -Action $itemAction `
                -Path $child.FullName -Category 'Temp' -Confidence 72 -Reason 'temporary item with a strong application name match' -Auto $true -SizeBytes $size)
        }
    }

    # 7) Crash dumps.
    $crash = Join-Path $env:LOCALAPPDATA 'CrashDumps'
    if (Test-Path -LiteralPath $crash -PathType Container) {
        try { $dumps = @(Get-ChildItem -LiteralPath $crash -File -ErrorAction Stop | Select-Object -First 1000) } catch { $dumps = @() }
        foreach ($dump in $dumps) {
            $match = $false
            foreach ($exe in @($ExeNames)) {
                $base = [System.IO.Path]::GetFileNameWithoutExtension($exe)
                if ($base -and $dump.Name -like "$base*") { $match = $true; break }
            }
            if (-not $match) { continue }
            & $addItem (New-AUPlanItem -Type 'File' -Action 'QuarantineFile' -Path $dump.FullName -Category 'CrashDump' `
                -Confidence 75 -Reason 'crash dump created by an application executable' -Auto $true -SizeBytes $dump.Length)
        }
    }

    # 8) Start Menu / Desktop shortcuts.
    if (-not $SkipShortcuts) {
        $shortcutRoots = @(
            (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'),
            (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'),
            (Join-Path $env:USERPROFILE 'Desktop'),
            (Join-Path $env:PUBLIC 'Desktop')
        ) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique
        foreach ($sroot in $shortcutRoots) {
            try { $links = @(Get-ChildItem -LiteralPath $sroot -Filter '*.lnk' -File -Recurse -Depth 4 -ErrorAction Stop | Select-Object -First 1200) }
            catch { continue }
            foreach ($link in $links) {
                $nameMatch = Test-AUNameStrongMatch -FolderName $link.BaseName -App $App -ExeNames $ExeNames
                $info = $null
                if ($nameMatch -or $links.Count -le 700) { $info = Get-AUShortcutInfo -Path $link.FullName }
                $target = if ($info) { $info.TargetPath } else { $null }
                $targetOwned = $false
                if ($target) {
                    foreach ($root in $InstallRoots) {
                        if (Test-AUPathUnder -Path $target -Parent $root) { $targetOwned = $true; break }
                    }
                    if (-not $targetOwned -and ($ExeNames -contains [System.IO.Path]::GetFileName($target))) { $targetOwned = $true }
                }
                if (-not $nameMatch -and -not $targetOwned) { continue }
                & $addItem (New-AUPlanItem -Type 'File' -Action 'QuarantineFile' -Path $link.FullName -Category 'Shortcut' `
                    -Confidence $(if ($targetOwned) { 92 } else { 55 }) -Reason $(if ($targetOwned) { 'shortcut target belongs to the application' } else { 'shortcut name matches the application' }) `
                    -Auto $targetOwned -Data @{ Target = $target })
            }
        }
    }

    # 9) Downloaded installers - reported only, never auto-deleted.
    $downloads = Join-Path $env:USERPROFILE 'Downloads'
    if (Test-Path -LiteralPath $downloads -PathType Container) {
        try { $files = @(Get-ChildItem -LiteralPath $downloads -File -ErrorAction Stop | Select-Object -First 3000) } catch { $files = @() }
        foreach ($file in $files) {
            if ($file.Extension -notin @('.exe', '.msi', '.zip', '.7z', '.rar')) { continue }
            $base = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
            if (-not (Test-AUNameStrongMatch -FolderName $base -App $App -ExeNames $ExeNames)) { continue }
            & $addItem (New-AUPlanItem -Type 'File' -Action 'ManualReview' -Path $file.FullName -Category 'DownloadedInstaller' `
                -Confidence 45 -Reason 'downloaded installer with a matching name (may be personal data)' -SizeBytes $file.Length)
        }
    }

    # 10) Other user profiles - report only; deletion needs -IncludeAllUsers and confirmation.
    if ($IncludeAllUsers) {
        $usersRoot = Split-Path -Path $env:USERPROFILE -Parent
        try { $userDirs = @(Get-ChildItem -LiteralPath $usersRoot -Directory -ErrorAction Stop | Select-Object -First 50) } catch { $userDirs = @() }
        foreach ($userDir in $userDirs) {
            if ($userDir.FullName -ieq $env:USERPROFILE) { continue }
            foreach ($sub in @('AppData\Local', 'AppData\Roaming', 'AppData\LocalLow')) {
                $base = Join-Path $userDir.FullName $sub
                if (-not (Test-Path -LiteralPath $base -PathType Container)) { continue }
                try { $dirs = @(Get-ChildItem -LiteralPath $base -Directory -Force -ErrorAction Stop | Select-Object -First 500) } catch { continue }
                foreach ($dir in $dirs) {
                    if (-not (Test-AUNameStrongMatch -FolderName $dir.Name -App $App -ExeNames $ExeNames)) { continue }
                    $size = Get-AUPathSize -Path $dir.FullName
                    & $addItem (New-AUPlanItem -Type 'Directory' -Action 'ManualReview' -Path $dir.FullName -Category 'OtherUser' `
                        -Confidence 50 -Reason "application data in another user profile ($($userDir.Name))" -SizeBytes $size -RequiresAdmin)
                }
            }
        }
    }

    # Nested paths: keep the parent, drop redundant children (except protected review items).
    $ordered = @($items | Sort-Object { if ($_.Path) { $_.Path.Length } else { 0 } })
    $final = [System.Collections.Generic.List[object]]::new()
    foreach ($item in $ordered) {
        if (-not $item.Path) { $final.Add($item) | Out-Null; continue }
        $skip = $false
        foreach ($kept in $final) {
            if ($kept.Category -eq 'UserData' -or $kept.Category -eq 'DownloadedInstaller') { continue }
            if ($kept.Path -and (Test-AUPathUnder -Path $item.Path -Parent $kept.Path)) { $skip = $true; break }
        }
        if (-not $skip) { $final.Add($item) | Out-Null }
    }
    return @($final)
}

# -------------------------------------------------------------------------------
# Registry candidates
# -------------------------------------------------------------------------------

function ConvertTo-AUPackedProductCode {
    param([string]$ProductCode)
    if (-not $ProductCode) { return $null }
    $hex = ($ProductCode -replace '[{}\-]', '').ToUpperInvariant()
    if ($hex.Length -ne 32) { return $null }
    $reversed = -join ($hex[0..7][7..0])
    $reversed += -join ($hex[8..11][3..0])
    $reversed += -join ($hex[12..15][3..0])
    $reversed += $hex.Substring(16)
    return $reversed
}

function Get-AURegistryCandidates {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$App,
        [string[]]$InstallRoots,
        [string[]]$ExeNames,
        [object[]]$Inventory,
        [object[]]$ServiceMatches,
        [switch]$Deep
    )
    $items = [System.Collections.Generic.List[object]]::new()
    $keys = @{}
    $addKey = {
        param([string]$key, [int]$confidence, [string]$category, [string]$reason, [switch]$auto, [switch]$admin)
        if (-not $key) { return }
        $identity = ConvertTo-AUPathKey -Path $key
        if ($keys.ContainsKey($identity)) { return }
        $keys[$identity] = $true
        $items.Add((New-AUPlanItem -Type 'RegistryKey' -Action 'DeleteKey' -Key $key -Category $category `
            -Confidence $confidence -Reason $reason -Auto:$auto -RequiresAdmin:$admin)) | Out-Null
    }

    # Exact Add/Remove Programs registrations.
    foreach ($path in @($App.RegistryPaths)) {
        if ($path) { & $addKey $path 100 'UninstallRegistration' 'registered uninstall entry for this application' -auto }
    }
    if ($App.ProductCode) {
        $guid = $App.ProductCode
        foreach ($base in @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
            'HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'
        )) {
            $candidate = Join-Path $base $guid
            if (Test-Path -LiteralPath $candidate) { & $addKey $candidate 98 'UninstallRegistration' 'product-code uninstall registration' -auto }
        }
    }

    # App Paths.
    $appPathBases = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths'
    )
    foreach ($base in $appPathBases) {
        if (-not (Test-Path -LiteralPath $base)) { continue }
        try { $subs = @(Get-ChildItem -LiteralPath $base -ErrorAction Stop) } catch { continue }
        foreach ($sub in $subs) {
            $exeName = $sub.PSChildName
            if (-not ($ExeNames -contains $exeName)) { continue }
            $default = Get-AURegistryValueSafe -Key $sub.PSPath -Name '(default)'
            $owned = $false
            if ($default) {
                $exe = Get-AUExecutableFromCommandLine -CommandLine ([string]$default)
                foreach ($root in $InstallRoots) {
                    if ($exe -and (Test-AUPathUnder -Path $exe -Parent $root)) { $owned = $true; break }
                }
            }
            if ($owned -or ($ExeNames -contains $exeName)) {
                & $addKey $sub.PSPath 90 'AppPath' 'App Paths registration for an application executable' -auto
            }
        }
    }

    # Service / driver registrations that were verified by binary path.
    foreach ($svc in @($ServiceMatches)) {
        if (-not $svc.IsOwned) { continue }
        if ($svc.Kind -eq 'Driver') { continue }
        & $addKey $svc.RegistryKey 95 'ServiceRegistration' "service registration for verified binary ($($svc.Name))" -auto -admin
    }

    # AppX per-package state container.
    if ($App.PackageFamilyName) {
        $stateKey = "HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData\$($App.PackageFamilyName)"
        if (Test-Path -LiteralPath $stateKey) {
            & $addKey $stateKey 85 'PackageState' 'AppX package state container' -auto
        }
    }

    # MSI cached product metadata (leftovers after failed uninstalls).
    if ($App.ProductCode) {
        $packed = ConvertTo-AUPackedProductCode -ProductCode $App.ProductCode
        if ($packed) {
            foreach ($candidate in @(
                "HKLM:\SOFTWARE\Classes\Installer\Products\$packed",
                "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData\S-1-5-18\Products\$packed",
                "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData\S-1-5-18\Components"
            )) {
                if ($candidate -match '\\Components$') { continue }
                if (Test-Path -LiteralPath $candidate) {
                    & $addKey $candidate 72 'MsiMetadata' 'cached Windows Installer product metadata' -auto -admin
                }
            }
            # Per-user Installer\UserData product caches.
            $userData = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData'
            if (Test-Path -LiteralPath $userData) {
                try {
                    foreach ($sid in @(Get-ChildItem -LiteralPath $userData -ErrorAction Stop)) {
                        $productKey = Join-Path $sid.PSPath "Products\$packed"
                        if (Test-Path -LiteralPath $productKey) {
                            & $addKey $productKey 72 'MsiMetadata' 'cached Windows Installer product metadata' -auto -admin
                        }
                    }
                }
                catch { }
            }
        }
    }

    # Targeted references (COM, file associations, shell extensions).
    if ($Deep) {
        $refs = @(Get-AURegistryReferenceCandidates -App $App -InstallRoots $InstallRoots -ExeNames $ExeNames -Deep)
        foreach ($ref in $refs) {
            if ($ref.IsBroad) {
                $items.Add((New-AUPlanItem -Type 'RegistryKey' -Action 'ManualReview' -Key $ref.ProviderKey -Category 'RegistryReference' `
                    -Confidence $ref.Confidence -Reason $ref.Reason -Data @{ ValueName = $ref.ValueName; Data = $ref.Data })) | Out-Null
            }
            else {
                & $addKey $ref.ProviderKey $ref.Confidence 'RegistryReference' $ref.Reason
            }
        }
    }

    # Vendor and vendor\application roots: review only, never automatic.
    $vendor = Get-AUVendorToken -Publisher $App.Publisher
    if ($vendor -and $vendor -notmatch '(?i)^(microsoft|windows|unknown|google|apple|adobe|oracle|intel|nvidia|amd|realtek|dell|hp|lenovo)$') {
        $otherSameVendor = @($Inventory | Where-Object {
            $_.ID -ne $App.ID -and (Get-AUVendorToken -Publisher $_.Publisher) -eq $vendor
        })
        foreach ($base in @('HKCU:\Software', 'HKLM:\Software', 'HKLM:\Software\WOW6432Node')) {
            $vendorKey = Join-Path $base $vendor
            if (-not (Test-Path -LiteralPath $vendorKey)) { continue }
            try { $children = @(Get-ChildItem -LiteralPath $vendorKey -ErrorAction Stop | Select-Object -First 200) } catch { continue }
            $appSpecific = @($children | Where-Object { Test-AUNameStrongMatch -FolderName $_.PSChildName -App $App -ExeNames $ExeNames })
            foreach ($child in $appSpecific) {
                $items.Add((New-AUPlanItem -Type 'RegistryKey' -Action 'ManualReview' -Key $child.PSPath -Category 'VendorAppKey' `
                    -Confidence 65 -Reason "application-specific key under vendor root ($vendor); requires explicit approval" -Data @{ VendorRoot = $vendorKey })) | Out-Null
            }
            if ($otherSameVendor.Count -gt 0) {
                $items.Add((New-AUPlanItem -Type 'RegistryKey' -Action 'Blocked' -Key $vendorKey -Category 'SharedComponent' `
                    -Confidence 90 -Reason "vendor key is shared with other installed applications ($($otherSameVendor.Name -join ', '))" -Blocked)) | Out-Null
            }
            elseif ($appSpecific.Count -eq 0 -and $children.Count -gt 0) {
                $items.Add((New-AUPlanItem -Type 'RegistryKey' -Action 'ManualReview' -Key $vendorKey -Category 'VendorRoot' `
                    -Confidence 30 -Reason 'vendor-level registry root - never deleted automatically')) | Out-Null
            }
        }
    }

    return @($items)
}

# -------------------------------------------------------------------------------
# Full plan construction
# -------------------------------------------------------------------------------

function New-AURemovalPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$App,
        [ValidateSet('Plan', 'Standard', 'Deep', 'ResidualOnly')][string]$Mode = 'Deep',
        [switch]$IncludeAllUsers,
        [switch]$SkipShortcuts,
        [switch]$NoProcessScan
    )
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $inventoryInfo = Get-AUInventory
    $inventory = @($inventoryInfo.Apps)

    $plan = [pscustomobject]@{
        PSTypeName  = 'N13.AppUninstaller.Plan'
        App         = $App
        Mode        = $Mode
        Created     = Get-Date
        DurationMs  = 0
        Native      = $null
        Processes   = @()
        Files       = @()
        Registry    = @()
        Services    = @()
        Tasks       = @()
        Startup     = @()
        Environment = @()
        Firewall    = @()
        Drivers     = @()
        ManualReview = @()
        Protected   = @()
        Warnings    = [System.Collections.Generic.List[string]]::new()
        Blocked     = @()
        InstallRoots = @()
        ExeNames    = @()
        TotalBytes  = [long]0
    }

    $plan.Native = Get-AUNativeUninstallPlan -App $App
    $roots = @(Get-AUAppInstallRoots -App $App)
    $exeNames = @(Get-AUAppExecutableNames -App $App -InstallRoots $roots)
    $plan.InstallRoots = $roots
    $plan.ExeNames = $exeNames

    if (-not $NoProcessScan) {
        $plan.Processes = @(Get-AUAppProcesses -App $App -InstallRoots $roots -ExeNames $exeNames)
    }

    $serviceMatches = @(Get-AUServiceMatches -App $App -InstallRoots $roots -ExeNames $exeNames)
    foreach ($svc in $serviceMatches) {
        $item = New-AUPlanItem -Type 'Service' -Action 'DeleteService' -Name $svc.Name -Path $svc.ImagePath `
            -Category $(if ($svc.Kind -eq 'Driver') { 'Driver' } else { 'Service' }) `
            -Confidence $(if ($svc.IsOwned) { 94 } else { 50 }) `
            -Reason $svc.Reason -Auto:($svc.IsOwned -and $svc.Kind -ne 'Driver') -RequiresAdmin `
            -Data @{ DisplayName = $svc.DisplayName; PathName = $svc.PathName; State = $svc.State; Kind = $svc.Kind; RegistryKey = $svc.RegistryKey }
        if ($svc.Kind -eq 'Driver') { Add-AUPlanItem -Plan $plan -Item $item -Bucket 'Drivers' | Out-Null }
        else { Add-AUPlanItem -Plan $plan -Item $item -Bucket 'Services' | Out-Null }
    }

    foreach ($task in @(Get-AUScheduledTaskMatches -App $App -InstallRoots $roots -ExeNames $exeNames)) {
        $item = New-AUPlanItem -Type 'ScheduledTask' -Action 'DeleteScheduledTask' -Name $task.FullName `
            -Category 'ScheduledTask' -Confidence $(if ($task.IsOwned) { 92 } else { 50 }) `
            -Reason $task.Reason -Auto:$task.IsOwned -RequiresAdmin `
            -Data @{ TaskPath = $task.TaskPath; TaskName = $task.TaskName; State = $task.State }
        Add-AUPlanItem -Plan $plan -Item $item -Bucket 'Tasks' | Out-Null
    }

    foreach ($startup in @(Get-AUStartupCandidates -App $App -InstallRoots $roots -ExeNames $exeNames)) {
        $item = New-AUPlanItem -Type $startup.Type -Action $startup.Action -Key $startup.Key -Path $startup.Path -Name $startup.Name `
            -Category 'Startup' -Confidence $(if ($startup.IsOwned) { 92 } else { 55 }) -Reason $startup.Reason `
            -Auto:$startup.IsOwned -RequiresAdmin:($startup.Key -like 'HKLM:*')
        $item.Data['Value'] = $startup.Value
        Add-AUPlanItem -Plan $plan -Item $item -Bucket 'Startup' | Out-Null
    }

    foreach ($env in @(Get-AUEnvironmentCandidates -App $App -InstallRoots $roots)) {
        $item = New-AUPlanItem -Type $env.Type -Action $env.Action -Key $env.Key -Name $env.Name `
            -Category 'EnvironmentVariable' -Confidence 88 -Reason $env.Reason `
            -Auto:$false -RequiresAdmin:($env.Key -like 'HKLM:*')
        $item.Data['Value'] = $env.Value
        $item.Data['Scope'] = $env.Scope
        Add-AUPlanItem -Plan $plan -Item $item -Bucket 'Environment' | Out-Null
    }

    if ($Mode -in @('Deep', 'ResidualOnly')) {
        foreach ($fw in @(Get-AUFirewallCandidates -App $App -InstallRoots $roots)) {
            $item = New-AUPlanItem -Type 'FirewallRule' -Action 'DeleteFirewallRule' -Name $fw.Name `
                -Category 'FirewallRule' -Confidence 90 -Reason $fw.Reason -RequiresAdmin
            $item.Data['Program'] = $fw.Program
            Add-AUPlanItem -Plan $plan -Item $item -Bucket 'Firewall' | Out-Null
        }
    }

    foreach ($file in @(Get-AUFileCandidates -App $App -InstallRoots $roots -ExeNames $exeNames -Inventory $inventory `
        -IncludeAllUsers:$IncludeAllUsers -SkipShortcuts:$SkipShortcuts)) {
        if ($file.Blocked) { Add-AUPlanItem -Plan $plan -Item $file -Bucket 'Protected' | Out-Null }
        elseif ($file.Action -eq 'ManualReview' -or ($file.Category -in @('UserData', 'DownloadedInstaller', 'OtherUser'))) {
            Add-AUPlanItem -Plan $plan -Item $file -Bucket 'ManualReview' | Out-Null
        }
        else { Add-AUPlanItem -Plan $plan -Item $file -Bucket 'Files' | Out-Null }
    }

    foreach ($reg in @(Get-AURegistryCandidates -App $App -InstallRoots $roots -ExeNames $exeNames -Inventory $inventory `
        -ServiceMatches $serviceMatches -Deep:($Mode -in @('Deep', 'ResidualOnly')))) {
        if ($reg.Blocked) { Add-AUPlanItem -Plan $plan -Item $reg -Bucket 'Protected' | Out-Null }
        elseif ($reg.Action -eq 'ManualReview') { Add-AUPlanItem -Plan $plan -Item $reg -Bucket 'ManualReview' | Out-Null }
        else { Add-AUPlanItem -Plan $plan -Item $reg -Bucket 'Registry' | Out-Null }
    }

    # Drivers are reported separately; removal always requires an explicit opt-in.
    foreach ($driver in @($plan.Drivers)) {
        $driver.Auto = $false
        $driver.Reason = $driver.Reason + ' (driver removal requires -AllowDriverRemoval)'
    }

    $plan.TotalBytes = [long]0
    foreach ($item in @($plan.Files | Where-Object { $_.SizeBytes -gt 0 })) {
        $isNested = $false
        foreach ($other in @($plan.Files | Where-Object { $_.SizeBytes -gt $item.SizeBytes -and $_.Path })) {
            if ($item.Path -and $other.Path -and (Test-AUPathUnder -Path $item.Path -Parent $other.Path)) { $isNested = $true; break }
        }
        if (-not $isNested) { $plan.TotalBytes += [long]$item.SizeBytes }
    }

    if ($App.IsProtected) {
        $plan.Warnings.Add("This application matches a protected system/shared-component pattern. Removal is blocked by default.")
    }
    if ($App.NonRemovable) { $plan.Warnings.Add('The package is marked non-removable by Windows.') }
    if ($roots.Count -eq 0) { $plan.Warnings.Add('No verified installation directory was found; file cleanup will be name-based only.') }
    if (-not (Test-AUAdministrator)) { $plan.Warnings.Add('The current session is not elevated; machine-wide cleanup will be planned but cannot be executed without elevation.') }

    $plan.DurationMs = $sw.ElapsedMilliseconds
    return $plan
}

# -------------------------------------------------------------------------------
# Plan display
# -------------------------------------------------------------------------------

function Show-AUApplicationHeader {
    param([object]$App)
    $size = if ($App.EstimatedSizeBytes) { Format-AUSize $App.EstimatedSizeBytes } else { 'unknown' }
    Write-AUConsole ''
    Write-AUConsole ('  {0}' -f $App.Name) -Level Title
    Write-AUConsole ('  Publisher : {0}' -f $App.Publisher)
    Write-AUConsole ('  Version   : {0}' -f $(if ($App.Version) { $App.Version } else { 'unknown' }))
    Write-AUConsole ('  Type      : {0}   Architecture: {1}' -f $App.InstallType, $App.Architecture)
    Write-AUConsole ('  Location  : {0}' -f $(if ($App.InstallLocation) { $App.InstallLocation } else { '(not recorded)' }))
    Write-AUConsole ('  Registry  : {0}' -f $(if ($App.RegistryPaths.Count) { $App.RegistryPaths[0] } else { '(none)' }))
    Write-AUConsole ('  Size      : {0}   Confidence: {1}% ({2})' -f $size, $App.Confidence, $App.ConfidenceLabel)
    Write-AUConsole ('  Sources   : {0}' -f ($App.Sources -join ', '))
    if ($App.ProductCode) { Write-AUConsole ('  Product   : {0}' -f $App.ProductCode) }
    if ($App.PackageFullName) { Write-AUConsole ('  Package   : {0}' -f $App.PackageFullName) }
    if ($App.WingetId) { Write-AUConsole ('  winget    : {0}' -f $App.WingetId) }
    if ($App.IsProtected) { Write-AUConsole '  PROTECTED : matches a protected system/shared component pattern' -Level Warn }
}

function Show-AURemovalPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Plan,
        [switch]$Compact
    )
    $app = $Plan.App
    Show-AUApplicationHeader -App $app

    Write-AUConsole ''
    Write-AUConsole '  Native uninstall' -Level Step
    if ($Plan.Native.CanRun) {
        Write-AUConsole ('    Method : {0}' -f $Plan.Native.Method)
        Write-AUConsole ('    Command: {0}' -f $Plan.Native.Display)
        Write-AUConsole ('    Trust  : {0}' -f $Plan.Native.TrustReason) -Level $(if ($Plan.Native.Trusted) { 'Ok' } else { 'Warn' })
        if ($Plan.Native.InstallerEngine -and $Plan.Native.InstallerEngine -ne 'Unknown') {
            Write-AUConsole ('    Engine : {0}' -f $Plan.Native.InstallerEngine) -Level Detail
        }
    }
    else {
        Write-AUConsole ('    {0}' -f $Plan.Native.Display) -Level Warn
        foreach ($note in @($Plan.Native.Notes)) { Write-AUConsole ("    $note") -Level Detail }
    }

    if (@($Plan.Processes).Count -gt 0) {
        Write-AUConsole ''
        Write-AUConsole ('  Running processes ({0})' -f @($Plan.Processes).Count) -Level Step
        foreach ($p in @($Plan.Processes | Select-Object -First 20)) {
            $tag = if ($p.IsOwned) { 'verified' } elseif ($p.IsProbable) { 'probable' } else { 'related' }
            Write-AUConsole ('    PID {0,6}  {1,-28} {2}  [{3}]' -f $p.Id, $p.Name, $p.Path, $tag)
        }
    }

    $fileConfirmed = @($Plan.Files | Where-Object { $_.Confidence -ge 85 })
    $fileProbable  = @($Plan.Files | Where-Object { $_.Confidence -lt 85 -and $_.Confidence -ge 60 })
    $filePossible  = @($Plan.Files | Where-Object { $_.Confidence -lt 60 })

    Write-AUConsole ''
    Write-AUConsole ('  Files and directories ({0} items, {1})' -f @($Plan.Files).Count, (Format-AUSize $Plan.TotalBytes)) -Level Step
    foreach ($group in @(
        @{ Label = 'Confirmed'; Items = $fileConfirmed; Level = 'Info' },
        @{ Label = 'Probable';  Items = $fileProbable;  Level = 'Warn' },
        @{ Label = 'Possible';  Items = $filePossible;  Level = 'Muted' }
    )) {
        if ($group.Items.Count -eq 0) { continue }
        Write-AUConsole ('    [{0}]' -f $group.Label) -Level Detail
        foreach ($item in @($group.Items | Select-Object -First $(if ($Compact) { 8 } else { 40 }))) {
            $cat = $item.Category
            Write-AUConsole ('      {0,-22} {1} {2}' -f $cat, $item.Size, $item.Path)
            if (-not $Compact -and $item.Reason) { Write-AUConsole ('        {0}' -f $item.Reason) -Level Detail }
        }
        if ($group.Items.Count -gt $(if ($Compact) { 8 } else { 40 })) {
            Write-AUConsole ('      ... and {0} more' -f ($group.Items.Count - $(if ($Compact) { 8 } else { 40 }))) -Level Detail
        }
    }

    $registryVisible = @($Plan.Registry)
    Write-AUConsole ''
    Write-AUConsole ('  Registry ({0})' -f $registryVisible.Count) -Level Step
    foreach ($item in @($registryVisible | Select-Object -First $(if ($Compact) { 10 } else { 60 }))) {
        $tag = if ($item.Auto) { 'auto' } else { 'confirm' }
        Write-AUConsole ('    {0,-22} [{1}] {2}' -f $item.Category, $tag, $item.Key)
        if (-not $Compact -and $item.Reason) { Write-AUConsole ('      {0}' -f $item.Reason) -Level Detail }
    }
    if ($registryVisible.Count -gt $(if ($Compact) { 10 } else { 60 })) {
        Write-AUConsole ('      ... and {0} more' -f ($registryVisible.Count - $(if ($Compact) { 10 } else { 60 }))) -Level Detail
    }

    foreach ($section in @(
        @{ Name = 'Services'; Items = $Plan.Services },
        @{ Name = 'Scheduled tasks'; Items = $Plan.Tasks },
        @{ Name = 'Startup entries'; Items = $Plan.Startup },
        @{ Name = 'Environment variables'; Items = $Plan.Environment },
        @{ Name = 'Firewall rules'; Items = $Plan.Firewall },
        @{ Name = 'Drivers'; Items = $Plan.Drivers }
    )) {
        if (@($section.Items).Count -eq 0) { continue }
        Write-AUConsole ''
        Write-AUConsole ('  {0} ({1})' -f $section.Name, @($section.Items).Count) -Level Step
        foreach ($item in @($section.Items | Select-Object -First 30)) {
            $label = if ($item.Name) { $item.Name } else { $item.Path }
            Write-AUConsole ('    {0,-36} {1}' -f $label, $(if ($item.Auto) { 'auto' } else { 'confirm' }))
            if ($item.Reason -and -not $Compact) { Write-AUConsole ('      {0}' -f $item.Reason) -Level Detail }
        }
    }

    if (@($Plan.ManualReview).Count -gt 0) {
        Write-AUConsole ''
        Write-AUConsole ('  Manual review / uncertain ({0})' -f @($Plan.ManualReview).Count) -Level Warn
        foreach ($item in @($Plan.ManualReview | Select-Object -First $(if ($Compact) { 6 } else { 30 }))) {
            $label = if ($item.Path) { $item.Path } elseif ($item.Key) { $item.Key } else { $item.Name }
            Write-AUConsole ('    {0}' -f $label)
            if ($item.Reason) { Write-AUConsole ('      {0}' -f $item.Reason) -Level Detail }
        }
        if ($Plan.ManualReview.Count -gt $(if ($Compact) { 6 } else { 30 })) {
            Write-AUConsole ('    ... and {0} more (see the audit report)' -f ($Plan.ManualReview.Count - $(if ($Compact) { 6 } else { 30 }))) -Level Detail
        }
    }

    if (@($Plan.Protected).Count -gt 0) {
        Write-AUConsole ''
        Write-AUConsole ('  Protected / shared - will NOT be removed ({0})' -f @($Plan.Protected).Count) -Level Warn
        foreach ($item in @($Plan.Protected | Select-Object -First 15)) {
            $label = if ($item.Path) { $item.Path } elseif ($item.Key) { $item.Key } else { $item.Name }
            Write-AUConsole ('    {0}' -f $label)
            if ($item.Reason) { Write-AUConsole ('      {0}' -f $item.Reason) -Level Detail }
        }
    }

    if ($Plan.Warnings.Count -gt 0) {
        Write-AUConsole ''
        foreach ($warning in $Plan.Warnings) { Write-AUConsole ('  ! {0}' -f $warning) -Level Warn }
    }
    Write-AUConsole ''
}
