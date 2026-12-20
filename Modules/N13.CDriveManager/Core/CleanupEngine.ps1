# ==============================================================================
# N13 C: Drive Manager - Cleanup engine
# All deletion passes through SafetyGuard. Every attempt is logged. Locked files
# are never forced. Reports distinguish estimates, logical bytes and observed
# free-space change.
# ==============================================================================

function Remove-N13EmptyDirectories {
    <# Removes only empty, non-reparse directories inside an approved category root. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$Category,
        $Session
    )
    $removed = 0
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) { return 0 }
    $dirs = New-Object 'System.Collections.Generic.List[string]'
    $stack = New-Object 'System.Collections.Generic.Stack[System.IO.DirectoryInfo]'
    $stack.Push([System.IO.DirectoryInfo]$Root)
    while ($stack.Count -gt 0 -and $dirs.Count -lt 100000) {
        if (Test-N13Cancelled -Session $Session) { break }
        $dir = $stack.Pop()
        try {
            foreach ($entry in $dir.EnumerateDirectories()) {
                if (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                $dirs.Add($entry.FullName)
                $stack.Push($entry)
            }
        }
        catch { }
    }
    $ordered = @($dirs | Sort-Object -Property { $_.Length } -Descending)
    foreach ($d in $ordered) {
        if (Test-N13Cancelled -Session $Session) { break }
        if (-not (Test-N13DirectoryRemovable -Path $d -Category $Category)) { continue }
        try {
            [System.IO.Directory]::Delete($d, $false)
            $removed++
        }
        catch { }
    }
    return $removed
}

function Invoke-N13FileCategoryCleanup {
    <# Deletes eligible files for one Files/DeliveryOptimization category. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Scan,
        [Parameter(Mandatory)]$Session,
        [switch]$DryRun
    )
    $started = Get-Date
    $result = [pscustomobject]@{
        Id                    = $Scan.Id
        DisplayName           = $Scan.DisplayName
        Risk                  = $Scan.Risk
        RequiresAdmin         = $Scan.RequiresAdmin
        Deletion              = $Scan.Deletion
        DryRun                = [bool]$DryRun
        BeforeLogicalBytes    = [long]$Scan.LogicalBytes
        BeforeAllocatedBytes  = [long]$Scan.AllocatedBytes
        BeforeFileCount       = [long]$Scan.FileCount
        AfterLogicalBytes     = [long]0
        AfterAllocatedBytes   = [long]0
        AfterFileCount        = [long]0
        RemovedLogicalBytes   = [long]0
        RemovedAllocatedBytes = [long]0
        FilesDeleted          = 0
        FilesWouldDelete      = 0
        FilesSkippedLocked    = 0
        FilesSkippedPolicy    = 0
        FilesSkippedAge       = 0
        FilesFailed           = 0
        DirectoriesRemoved    = 0
        Status                = 'Running'
        Message               = ''
        DurationSeconds       = 0
        Errors                = New-Object 'System.Collections.Generic.List[string]'
        LockedSamples         = New-Object 'System.Collections.Generic.List[string]'
        SkippedSamples        = New-Object 'System.Collections.Generic.List[string]'
        FailedSamples         = New-Object 'System.Collections.Generic.List[string]'
    }

    $logBuffer = New-Object 'System.Collections.Generic.List[string]'
    $flush = {
        if ($logBuffer.Count -gt 0) {
            try { [System.IO.File]::AppendAllLines($Session.LogPath, $logBuffer, $script:N13Utf8NoBom) } catch { }
            $logBuffer.Clear()
        }
    }
    $appendLog = {
        param($entry)
        try { $logBuffer.Add(($entry | ConvertTo-Json -Compress -Depth 4)) } catch { }
        if ($logBuffer.Count -ge 250) { & $flush }
    }

    $before = [pscustomobject]@{
        Logical = [long]$Scan.LogicalBytes
        Allocated = [long]$Scan.AllocatedBytes
        Files = [long]$Scan.FileCount
    }

    if (-not $DryRun -and $Scan.Targets.Count -eq 0) {
        $result.Status = 'Skipped'
        $result.Message = 'No matching location found.'
        return $result
    }

    foreach ($target in $Scan.Targets) {
        if (Test-N13Cancelled -Session $Session) { break }
        $measure = Measure-N13Path -Path $target.Path -Recurse:$target.Recurse -MaxDepth $target.MaxDepth `
            -MinAgeHours $Scan.MinAgeHours -Include $target.Include -Exclude $target.Exclude `
            -CollectFiles -Session $Session -SkipReparse
        if (-not $measure.Exists -or $null -eq $measure.Files) { continue }

        $files = @($measure.Files)
        $total = $files.Count
        $index = 0
        foreach ($file in $files) {
            if (Test-N13Cancelled -Session $Session) { break }
            $index++
            if (($index % 25) -eq 0 -or $index -eq $total) {
                $pct = if ($total -gt 0) { [int](($index / $total) * 100) } else { 0 }
                Write-Progress -Id 20 -Activity ('N13: {0}' -f $Scan.DisplayName) `
                    -Status ('{0} / {1} files' -f $index, $total) -PercentComplete $pct
            }

            $auth = Test-N13DeletionAllowed -Path $file -Category $Scan.Id -MinAgeHours $Scan.MinAgeHours
            if (-not $auth.Allowed) {
                $reason = [string]$auth.Reason
                if ($reason -match '(?i)locked|in use') {
                    $result.FilesSkippedLocked++
                    if ($result.LockedSamples.Count -lt 25) { $result.LockedSamples.Add($file) }
                    & $appendLog @{ ts = (Get-Date).ToString('o'); level = 'Skipped'; session = $Session.Id; category = $Scan.Id; path = $file; result = 'locked'; reason = $reason }
                }
                elseif ($reason -match '(?i)newer than') {
                    $result.FilesSkippedAge++
                }
                elseif ($reason -match '(?i)access denied') {
                    $result.FilesFailed++
                    if ($result.FailedSamples.Count -lt 25) { $result.FailedSamples.Add($file) }
                    & $appendLog @{ ts = (Get-Date).ToString('o'); level = 'Error'; session = $Session.Id; category = $Scan.Id; path = $file; result = 'access-denied'; reason = $reason }
                }
                else {
                    $result.FilesSkippedPolicy++
                    if ($result.SkippedSamples.Count -lt 25) { $result.SkippedSamples.Add(('{0} :: {1}' -f $file, $reason)) }
                    & $appendLog @{ ts = (Get-Date).ToString('o'); level = 'Skipped'; session = $Session.Id; category = $Scan.Id; path = $file; result = 'policy'; reason = $reason }
                }
                continue
            }

            if ($DryRun) {
                $result.FilesWouldDelete++
                $result.RemovedLogicalBytes += $auth.LogicalBytes
                $result.RemovedAllocatedBytes += $auth.AllocatedBytes
                & $appendLog @{ ts = (Get-Date).ToString('o'); level = 'Info'; session = $Session.Id; category = $Scan.Id; path = $file; result = 'would-delete'; bytes = $auth.AllocatedBytes }
                continue
            }

            try {
                [System.IO.File]::Delete($auth.CanonicalPath)
                $result.FilesDeleted++
                $result.RemovedLogicalBytes += $auth.LogicalBytes
                $result.RemovedAllocatedBytes += $auth.AllocatedBytes
                & $appendLog @{ ts = (Get-Date).ToString('o'); level = 'Success'; session = $Session.Id; category = $Scan.Id; path = $auth.CanonicalPath; result = 'deleted'; bytes = $auth.AllocatedBytes }
            }
            catch [System.UnauthorizedAccessException] {
                $result.FilesFailed++
                if ($result.FailedSamples.Count -lt 25) { $result.FailedSamples.Add($file) }
                & $appendLog @{ ts = (Get-Date).ToString('o'); level = 'Error'; session = $Session.Id; category = $Scan.Id; path = $file; result = 'denied'; reason = $_.Exception.Message }
            }
            catch [System.IO.IOException] {
                $result.FilesSkippedLocked++
                if ($result.LockedSamples.Count -lt 25) { $result.LockedSamples.Add($file) }
                & $appendLog @{ ts = (Get-Date).ToString('o'); level = 'Skipped'; session = $Session.Id; category = $Scan.Id; path = $file; result = 'locked-at-delete'; reason = $_.Exception.Message }
            }
            catch {
                $result.FilesFailed++
                if ($result.FailedSamples.Count -lt 25) { $result.FailedSamples.Add($file) }
                if ($result.Errors.Count -lt 25) { $result.Errors.Add(('{0} :: {1}' -f $file, $_.Exception.Message)) }
                & $appendLog @{ ts = (Get-Date).ToString('o'); level = 'Error'; session = $Session.Id; category = $Scan.Id; path = $file; result = 'failed'; reason = $_.Exception.Message }
            }
        }
        Write-Progress -Id 20 -Activity ('N13: {0}' -f $Scan.DisplayName) -Completed
        & $flush

        if (-not $DryRun -and -not (Test-N13Cancelled -Session $Session)) {
            $result.DirectoriesRemoved += (Remove-N13EmptyDirectories -Root $target.Path -Category $Scan.Id -Session $Session)
        }
    }

    if (-not $DryRun) {
        $afterLogical = [long]0; $afterAlloc = [long]0; $afterFiles = [long]0
        foreach ($target in $Scan.Targets) {
            $m = Measure-N13Path -Path $target.Path -Recurse:$target.Recurse -MaxDepth $target.MaxDepth `
                -MinAgeHours $Scan.MinAgeHours -Include $target.Include -Exclude $target.Exclude -Session $Session -SkipReparse
            if ($m.Exists) { $afterLogical += $m.LogicalBytes; $afterAlloc += $m.AllocatedBytes; $afterFiles += $m.FileCount }
        }
        $result.AfterLogicalBytes = $afterLogical
        $result.AfterAllocatedBytes = $afterAlloc
        $result.AfterFileCount = $afterFiles
        $logicalDelta = $before.Logical - $afterLogical
        $allocDelta = $before.Allocated - $afterAlloc
        if ($logicalDelta -gt 0) { $result.RemovedLogicalBytes = $logicalDelta }
        if ($allocDelta -gt 0) { $result.RemovedAllocatedBytes = $allocDelta }
    }

    & $flush
    $result.DurationSeconds = [math]::Round(((Get-Date) - $started).TotalSeconds, 2)
    if (Test-N13Cancelled -Session $Session) { $result.Status = 'Cancelled' }
    elseif ($DryRun) { $result.Status = 'DryRun' }
    elseif ($result.FilesDeleted -gt 0 -and $result.FilesFailed -gt 0) { $result.Status = 'CompletedWithErrors' }
    elseif ($result.FilesDeleted -gt 0) { $result.Status = 'Completed' }
    elseif ($result.FilesSkippedLocked -gt 0) { $result.Status = 'SkippedLocked' }
    elseif ($result.FilesFailed -gt 0) { $result.Status = 'Failed' }
    else { $result.Status = 'Skipped' }
    if (-not $result.Message) {
        if ($DryRun) {
            $result.Message = ('Dry run: {0} file(s) would be deleted; {1} locked, {2} policy-skipped, {3} failed.' -f $result.FilesWouldDelete, $result.FilesSkippedLocked, $result.FilesSkippedPolicy, $result.FilesFailed)
        }
        else {
            $result.Message = ('{0} deleted, {1} locked, {2} policy-skipped, {3} failed.' -f $result.FilesDeleted, $result.FilesSkippedLocked, $result.FilesSkippedPolicy, $result.FilesFailed)
        }
    }
    Write-N13Log -Session $Session -Level 'Info' -Message ('Category complete: {0}' -f $Scan.Id) -Data @{
        status = $result.Status; deleted = $result.FilesDeleted; locked = $result.FilesSkippedLocked
        policy = $result.FilesSkippedPolicy; failed = $result.FilesFailed; allocated = $result.RemovedAllocatedBytes
    }
    return $result
}

function Invoke-N13RecycleBinCleanup {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Scan, [Parameter(Mandatory)]$Session, [switch]$DryRun)
    $started = Get-Date
    $before = Get-N13RecycleBinEstimate
    $result = [pscustomobject]@{
        Id = $Scan.Id; DisplayName = $Scan.DisplayName; Risk = $Scan.Risk; RequiresAdmin = $false
        Deletion = 'RecycleBin'; DryRun = [bool]$DryRun
        BeforeLogicalBytes = $before.Bytes; BeforeAllocatedBytes = $before.Bytes; BeforeFileCount = [long]$before.ItemCount
        AfterLogicalBytes = [long]0; AfterAllocatedBytes = [long]0; AfterFileCount = [long]0
        RemovedLogicalBytes = [long]0; RemovedAllocatedBytes = [long]0
        FilesDeleted = 0; FilesWouldDelete = 0; FilesSkippedLocked = 0; FilesSkippedPolicy = 0
        FilesSkippedAge = 0; FilesFailed = 0; DirectoriesRemoved = 0
        Status = 'Running'; Message = ''; DurationSeconds = 0
        Errors = New-Object 'System.Collections.Generic.List[string]'
        LockedSamples = New-Object 'System.Collections.Generic.List[string]'
        SkippedSamples = New-Object 'System.Collections.Generic.List[string]'
        FailedSamples = New-Object 'System.Collections.Generic.List[string]'
    }
    if ($before.ItemCount -eq 0) {
        $result.Status = 'Skipped'; $result.Message = 'Recycle Bin for C: is empty.'
        return $result
    }
    if ($DryRun) {
        $result.Status = 'DryRun'; $result.FilesWouldDelete = $before.ItemCount
        $result.RemovedAllocatedBytes = $before.Bytes; $result.RemovedLogicalBytes = $before.Bytes
        $result.Message = ('Would empty {0} C: item(s), {1}.' -f $before.ItemCount, (Format-N13Size $before.Bytes))
        return $result
    }
    $ok = $false
    try {
        Clear-RecycleBin -DriveLetter C -Force -ErrorAction Stop
        $ok = $true
    }
    catch {
        $result.Errors.Add(('Clear-RecycleBin failed: {0}' -f $_.Exception.Message))
        $result.Status = 'Failed'
        $result.Message = 'Recycle Bin could not be emptied for C:. No unsafe fallback was used.'
        Write-N13Log -Session $Session -Level 'Error' -Message 'Recycle Bin cleanup failed' -Data @{ reason = $_.Exception.Message }
        return $result
    }
    $after = Get-N13RecycleBinEstimate
    $result.AfterLogicalBytes = $after.Bytes; $result.AfterAllocatedBytes = $after.Bytes; $result.AfterFileCount = [long]$after.ItemCount
    $removed = $before.Bytes - $after.Bytes
    if ($removed -lt 0) { $removed = 0 }
    $result.RemovedLogicalBytes = $removed; $result.RemovedAllocatedBytes = $removed
    $result.FilesDeleted = [math]::Max(0, $before.ItemCount - $after.ItemCount)
    $result.DurationSeconds = [math]::Round(((Get-Date) - $started).TotalSeconds, 2)
    if ($ok -and $after.ItemCount -eq 0) {
        $result.Status = 'Completed'; $result.Message = ('Recycle Bin C: emptied ({0}).' -f (Format-N13Size $removed))
    }
    elseif ($ok) {
        $result.Status = 'CompletedWithErrors'
        $result.Message = ('Remaining items may belong to other users or drives. Only C: was targeted.')
    }
    Write-N13Log -Session $Session -Level 'Info' -Message 'Recycle Bin cleanup finished' -Data @{ status = $result.Status; bytes = $removed; remaining = $after.ItemCount }
    return $result
}

function Invoke-N13DismCleanup {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Scan, [Parameter(Mandatory)]$Session, [switch]$DryRun)
    $started = Get-Date
    $result = [pscustomobject]@{
        Id = $Scan.Id; DisplayName = $Scan.DisplayName; Risk = $Scan.Risk; RequiresAdmin = $true
        Deletion = 'Dism'; DryRun = [bool]$DryRun
        BeforeLogicalBytes = [long]0; BeforeAllocatedBytes = [long]0; BeforeFileCount = [long]0
        AfterLogicalBytes = [long]0; AfterAllocatedBytes = [long]0; AfterFileCount = [long]0
        RemovedLogicalBytes = [long]0; RemovedAllocatedBytes = [long]0
        FilesDeleted = 0; FilesWouldDelete = 0; FilesSkippedLocked = 0; FilesSkippedPolicy = 0
        FilesSkippedAge = 0; FilesFailed = 0; DirectoriesRemoved = 0
        Status = 'Running'; Message = ''; DurationSeconds = 0
        Errors = New-Object 'System.Collections.Generic.List[string]'
        LockedSamples = New-Object 'System.Collections.Generic.List[string]'
        SkippedSamples = New-Object 'System.Collections.Generic.List[string]'
        FailedSamples = New-Object 'System.Collections.Generic.List[string]'
    }
    if (-not (Test-N13IsElevated)) {
        $result.Status = 'NotElevated'
        $result.Message = 'DISM component cleanup requires an elevated session.'
        return $result
    }
    if ($DryRun) {
        $result.Status = 'DryRun'
        $result.Message = 'Would run: dism.exe /Online /Cleanup-Image /StartComponentCleanup (without /ResetBase).'
        return $result
    }
    try {
        Write-N13Console '   Running DISM StartComponentCleanup (no /ResetBase). This can take several minutes...' -Kind Muted
        $proc = Start-Process -FilePath 'dism.exe' `
            -ArgumentList @('/Online', '/Cleanup-Image', '/StartComponentCleanup') `
            -Wait -NoNewWindow -PassThru
        $result.DurationSeconds = [math]::Round(((Get-Date) - $started).TotalSeconds, 2)
        if ($proc.ExitCode -eq 0 -or $proc.ExitCode -eq 3010) {
            $result.Status = 'Completed'
            $result.Message = ('DISM completed (exit {0}). Freed bytes are included only in the observed free-space delta.' -f $proc.ExitCode)
        }
        else {
            $result.Status = 'Failed'
            $result.Message = ('DISM returned exit code {0}.' -f $proc.ExitCode)
            $result.Errors.Add($result.Message)
        }
        Write-N13Log -Session $Session -Level 'Info' -Message 'DISM StartComponentCleanup finished' -Data @{ exit = $proc.ExitCode; resetBase = $false }
    }
    catch {
        $result.Status = 'Failed'; $result.Message = ('DISM failed: {0}' -f $_.Exception.Message)
        $result.Errors.Add($result.Message)
    }
    return $result
}

function Measure-N13ScanTargets {
    <# Aggregates before/after measurements across a category's resolved targets. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Scan, $Session)
    $logical = [long]0; $alloc = [long]0; $files = [long]0
    foreach ($target in $Scan.Targets) {
        $m = Measure-N13Path -Path $target.Path -Recurse:$target.Recurse -MaxDepth $target.MaxDepth `
            -MinAgeHours $Scan.MinAgeHours -Include $target.Include -Exclude $target.Exclude -Session $Session -SkipReparse
        if ($m.Exists) { $logical += $m.LogicalBytes; $alloc += $m.AllocatedBytes; $files += $m.FileCount }
    }
    return [pscustomobject]@{ LogicalBytes = $logical; AllocatedBytes = $alloc; FileCount = $files }
}

function Invoke-N13DeliveryOptimizationCleanup {
    <# Prefers the supported Delete-DeliveryOptimizationCache cmdlet; falls back to guarded file cleanup. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Scan, [Parameter(Mandatory)]$Session, [switch]$DryRun)
    if ($DryRun) { return (Invoke-N13FileCategoryCleanup -Scan $Scan -Session $Session -DryRun) }
    if (-not (Test-N13IsElevated)) {
        return (Invoke-N13FileCategoryCleanup -Scan $Scan -Session $Session)
    }
    $cmd = Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue
    if (-not $cmd) {
        $r = Invoke-N13FileCategoryCleanup -Scan $Scan -Session $Session
        $r.Message = $r.Message + ' Delete-DeliveryOptimizationCache is unavailable; guarded file cleanup was used.'
        return $r
    }
    $started = Get-Date
    $before = Measure-N13ScanTargets -Scan $Scan -Session $Session
    $cmdletError = $null
    try {
        Delete-DeliveryOptimizationCache -Force -ErrorAction Stop
        Write-N13Log -Session $Session -Level 'Info' -Message 'Delete-DeliveryOptimizationCache completed'
    }
    catch {
        $cmdletError = $_.Exception.Message
        Write-N13Log -Session $Session -Level 'Warning' -Message 'Delete-DeliveryOptimizationCache failed; falling back' -Data @{ reason = $cmdletError }
    }
    $fallback = Invoke-N13FileCategoryCleanup -Scan $Scan -Session $Session
    $after = Measure-N13ScanTargets -Scan $Scan -Session $Session
    $removed = $before.AllocatedBytes - $after.AllocatedBytes
    if ($removed -lt 0) { $removed = 0 }
    $fallback.BeforeLogicalBytes = $before.LogicalBytes
    $fallback.BeforeAllocatedBytes = $before.AllocatedBytes
    $fallback.BeforeFileCount = $before.FileCount
    $fallback.AfterLogicalBytes = $after.LogicalBytes
    $fallback.AfterAllocatedBytes = $after.AllocatedBytes
    $fallback.AfterFileCount = $after.FileCount
    $fallback.RemovedLogicalBytes = [math]::Max([long]$fallback.RemovedLogicalBytes, [long]$removed)
    $fallback.RemovedAllocatedBytes = [math]::Max([long]$fallback.RemovedAllocatedBytes, [long]$removed)
    $fallback.DurationSeconds = [math]::Round(((Get-Date) - $started).TotalSeconds, 2)
    if ($cmdletError) {
        $fallback.Message = ('Supported cmdlet failed ({0}); guarded file cleanup was used. {1}' -f $cmdletError, $fallback.Message)
    }
    else {
        $fallback.Message = ('Delete-DeliveryOptimizationCache used; remaining files handled by guarded cleanup. {0}' -f $fallback.Message)
    }
    return $fallback
}

function Invoke-N13Cleanup {
    <#
        Runs the selected cleanup categories. Each category is independently
        authorized, confirmed (unless -Yes) and reported.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Session,
        [ValidateSet('Quick', 'Deep')][string]$Mode = 'Quick',
        [string[]]$Categories,
        [switch]$AssumeYes,
        [switch]$DryRun,
        [switch]$IncludeDuplicates
    )
    $started = Get-Date
    $volumeBefore = Get-N13VolumeInfo -DriveLetter C
    $protectedBefore = @(Get-N13ProtectedInventory | Where-Object { $_.Exists })

    $scanMode = if ($Categories -and $Categories.Count -gt 0) { 'All' } else { $Mode }
    $summary = Get-N13ScanSummary -Session $Session -Mode $scanMode -OnlyCategories $Categories
    $scans = @($summary.Categories)
    if ($Categories -and $Categories.Count -gt 0) {
        $scans = @($scans | Where-Object { $Categories -contains $_.Id })
    }

    $elevated = Test-N13IsElevated
    $results = New-Object 'System.Collections.Generic.List[object]'
    $adminSkipped = New-Object 'System.Collections.Generic.List[string]'

    Write-N13Console ''
    Write-N13Console ('Mode: {0}   |   Categories: {1}   |   Estimated candidates: {2}' -f $Mode, $scans.Count, (Format-N13Size $summary.TotalAllocatedBytes)) -Kind Title

    foreach ($scan in $scans) {
        if (Test-N13Cancelled -Session $Session) { break }

        $needsWork = $true
        if ($scan.Deletion -eq 'Files' -and -not $scan.Eligible) { $needsWork = $false }
        if ($scan.Deletion -eq 'RecycleBin' -and $scan.FileCount -eq 0) { $needsWork = $false }
        if (-not $needsWork) {
            $results.Add([pscustomobject]@{
                Id = $scan.Id; DisplayName = $scan.DisplayName; Risk = $scan.Risk; RequiresAdmin = $scan.RequiresAdmin
                Deletion = $scan.Deletion; DryRun = [bool]$DryRun
                BeforeLogicalBytes = [long]0; BeforeAllocatedBytes = [long]0; BeforeFileCount = [long]0
                AfterLogicalBytes = [long]0; AfterAllocatedBytes = [long]0; AfterFileCount = [long]0
                RemovedLogicalBytes = [long]0; RemovedAllocatedBytes = [long]0
                FilesDeleted = 0; FilesWouldDelete = 0; FilesSkippedLocked = 0; FilesSkippedPolicy = 0
                FilesSkippedAge = 0; FilesFailed = 0; DirectoriesRemoved = 0
                Status = 'Skipped'; Message = $scan.Reason; DurationSeconds = 0
                Errors = @(); LockedSamples = @(); SkippedSamples = @(); FailedSamples = @()
            })
            continue
        }

        if ($scan.RequiresAdmin -and -not $elevated) {
            $adminSkipped.Add($scan.DisplayName)
            $results.Add([pscustomobject]@{
                Id = $scan.Id; DisplayName = $scan.DisplayName; Risk = $scan.Risk; RequiresAdmin = $true
                Deletion = $scan.Deletion; DryRun = [bool]$DryRun
                BeforeLogicalBytes = [long]$scan.LogicalBytes; BeforeAllocatedBytes = [long]$scan.AllocatedBytes; BeforeFileCount = [long]$scan.FileCount
                AfterLogicalBytes = [long]0; AfterAllocatedBytes = [long]0; AfterFileCount = [long]0
                RemovedLogicalBytes = [long]0; RemovedAllocatedBytes = [long]0
                FilesDeleted = 0; FilesWouldDelete = 0; FilesSkippedLocked = 0; FilesSkippedPolicy = 0
                FilesSkippedAge = 0; FilesFailed = 0; DirectoriesRemoved = 0
                Status = 'NotElevated'; Message = 'Administrator rights are required; category was not run.'
                DurationSeconds = 0
                Errors = @(); LockedSamples = @(); SkippedSamples = @(); FailedSamples = @()
            })
            Write-N13Console ('   [skip] {0} requires elevation.' -f $scan.DisplayName) -Kind Warning
            continue
        }

        Write-N13Console ''
        Write-N13Console ('[{0}] {1}' -f $scan.Risk, $scan.DisplayName) -Kind Accent
        Write-N13Console ('   Estimated recoverable: {0} in {1} file(s)' -f (Format-N13Size $scan.EstimatedRecoverableBytes), $scan.FileCount) -Kind Muted
        if ($scan.MinAgeHours -gt 0) { Write-N13Console ('   Age safety window: {0} hours' -f $scan.MinAgeHours) -Kind Muted }
        if ($scan.Notes) { Write-N13Console ('   {0}' -f $scan.Notes) -Kind Muted }
        if ($scan.Warnings.Count -gt 0) { foreach ($w in $scan.Warnings) { Write-N13Console ('   ! {0}' -f $w) -Kind Warning } }

        if (-not $AssumeYes -and -not $DryRun) {
            $defaultYes = $false
            if ($Categories -and $Categories.Count -gt 0) { $defaultYes = $true }
            elseif ($scan.DefaultSelected) { $defaultYes = $true }
            $prompt = if ($defaultYes) { '   Proceed? [Y/n] ' } else { '   Proceed? [y/N] ' }
            $answer = Read-Host $prompt
            $proceed = if ([string]::IsNullOrWhiteSpace($answer)) { $defaultYes } else { $answer -match '^(?i)y' }
            if (-not $proceed) {
                $results.Add([pscustomobject]@{
                    Id = $scan.Id; DisplayName = $scan.DisplayName; Risk = $scan.Risk; RequiresAdmin = $scan.RequiresAdmin
                    Deletion = $scan.Deletion; DryRun = $false
                    BeforeLogicalBytes = [long]$scan.LogicalBytes; BeforeAllocatedBytes = [long]$scan.AllocatedBytes; BeforeFileCount = [long]$scan.FileCount
                    AfterLogicalBytes = [long]0; AfterAllocatedBytes = [long]0; AfterFileCount = [long]0
                    RemovedLogicalBytes = [long]0; RemovedAllocatedBytes = [long]0
                    FilesDeleted = 0; FilesWouldDelete = 0; FilesSkippedLocked = 0; FilesSkippedPolicy = 0
                    FilesSkippedAge = 0; FilesFailed = 0; DirectoriesRemoved = 0
                    Status = 'Declined'; Message = 'User declined this category.'; DurationSeconds = 0
                    Errors = @(); LockedSamples = @(); SkippedSamples = @(); FailedSamples = @()
                })
                continue
            }
        }

        switch ($scan.Deletion) {
            'RecycleBin' { $r = Invoke-N13RecycleBinCleanup -Scan $scan -Session $Session -DryRun:$DryRun }
            'Dism' { $r = Invoke-N13DismCleanup -Scan $scan -Session $Session -DryRun:$DryRun }
            'DeliveryOptimization' { $r = Invoke-N13DeliveryOptimizationCleanup -Scan $scan -Session $Session -DryRun:$DryRun }
            default { $r = Invoke-N13FileCategoryCleanup -Scan $scan -Session $Session -DryRun:$DryRun }
        }
        $results.Add($r)
        $kind = switch ($r.Status) {
            'Completed' { 'Success' }
            'DryRun' { 'Accent' }
            'CompletedWithErrors' { 'Warning' }
            'Failed' { 'Error' }
            'Cancelled' { 'Warning' }
            default { 'Muted' }
        }
        Write-N13Console ('   {0} - {1}' -f $r.Status, $r.Message) -Kind $kind
    }

    $volumeAfter = Get-N13VolumeInfo -DriveLetter C
    $protectedAfter = @(Get-N13ProtectedInventory | Where-Object { $_.Exists })
    $protectedMissing = @($protectedBefore | Where-Object { $p = $_.Path; -not ($protectedAfter | Where-Object { $_.Path -eq $p }) })

    $logicalRemoved = [long]0; $allocRemoved = [long]0; $filesDeleted = 0; $wouldDelete = 0
    $locked = 0; $policy = 0; $age = 0; $failed = 0
    foreach ($r in $results) {
        $logicalRemoved += [long]$r.RemovedLogicalBytes
        $allocRemoved += [long]$r.RemovedAllocatedBytes
        $filesDeleted += [int]$r.FilesDeleted
        $wouldDelete += [int]$r.FilesWouldDelete
        $locked += [int]$r.FilesSkippedLocked
        $policy += [int]$r.FilesSkippedPolicy
        $age += [int]$r.FilesSkippedAge
        $failed += [int]$r.FilesFailed
    }

    $delta = [long]0
    if ($volumeBefore -and $volumeAfter) { $delta = [long]$volumeAfter.FreeBytes - [long]$volumeBefore.FreeBytes }
    $deltaClass = 'NoChange'
    $deltaNote = 'No measurable free-space change was observed.'
    if ($delta -gt 0) { $deltaClass = 'ObservedIncrease'; $deltaNote = 'Free space increased while the tool was running; other processes may also have written data.' }
    elseif ($delta -lt 0) { $deltaClass = 'DecreasedDuringRun'; $deltaNote = 'Free space decreased during the run (concurrent disk activity). This is not reported as recovered space.' }

    $verification = 'Passed'
    if ($protectedMissing.Count -gt 0) { $verification = 'ReviewRequired' }
    if ($results | Where-Object { $_.Status -eq 'Failed' }) { $verification = 'CompletedWithFailures' }

    $finished = Get-Date
    return [pscustomobject]@{
        SessionId           = $Session.Id
        Mode                = $Mode
        DryRun              = [bool]$DryRun
        StartedAt           = $started.ToString('o')
        FinishedAt          = $finished.ToString('o')
        DurationSeconds     = [math]::Round(($finished - $started).TotalSeconds, 1)
        Scan                = $summary
        Categories          = $results.ToArray()
        AdminSkipped        = @($adminSkipped)
        FreeBeforeBytes     = $(if ($volumeBefore) { $volumeBefore.FreeBytes } else { 0 })
        FreeAfterBytes      = $(if ($volumeAfter) { $volumeAfter.FreeBytes } else { 0 })
        ObservedDeltaBytes  = $delta
        ObservedDeltaClass  = $deltaClass
        ObservedDeltaNote   = $deltaNote
        EstimatedCandidateBytes = [long]$summary.TotalAllocatedBytes
        RemovedLogicalBytes = $logicalRemoved
        RemovedAllocatedBytes = $allocRemoved
        FilesDeleted        = $filesDeleted
        FilesWouldDelete    = $wouldDelete
        FilesSkippedLocked  = $locked
        FilesSkippedPolicy  = $policy
        FilesSkippedAge     = $age
        FilesFailed         = $failed
        ProtectedMissing    = @($protectedMissing)
        VerificationStatus  = $verification
        Cancelled           = (Test-N13Cancelled -Session $Session)
        Note                = 'Estimated candidate size, logical bytes removed, measured allocation removed and observed free-space change are separate values.'
    }
}
