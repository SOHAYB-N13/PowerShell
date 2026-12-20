# ═══════════════════════════════════════════════════════════════════════════════
# N13 Deep Application Uninstaller - Removal engine, verification and reports
# ═══════════════════════════════════════════════════════════════════════════════

# -------------------------------------------------------------------------------
# Interactive helpers
# -------------------------------------------------------------------------------

function Request-AUAnswer {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Question,
        [string[]]$Choices = @('y', 'n'),
        [string]$Default = 'n',
        [switch]$Force,
        [string]$ForceAnswer = 'y'
    )
    if ($Force) { return $ForceAnswer }
    if (-not (Test-AUInteractive)) { return 'n' }
    while ($true) {
        $answer = Read-Host ('{0} [{1}] (default {2})' -f $Question, ($Choices -join '/'), $Default)
        if ([string]::IsNullOrWhiteSpace($answer)) { $answer = $Default }
        $answer = $answer.Trim().ToLowerInvariant()
        if ($Choices -contains $answer) { return $answer }
        Write-AUConsole ('  Please answer one of: {0}' -f ($Choices -join ', ')) -Level Warn
    }
}

function Request-AUYesNo {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Question,
        [switch]$Force,
        [switch]$DefaultYes
    )
    $answer = Request-AUAnswer -Question $Question -Choices @('y', 'n') -Default $(if ($DefaultYes) { 'y' } else { 'n' }) -Force:$Force
    return ($answer -eq 'y')
}

function Select-AUPlanItems {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Items,
        [Parameter(Mandatory)][string]$Title,
        [switch]$Force
    )
    if ($Items.Count -eq 0) { return @() }
    $autoItems = @($Items | Where-Object { $_.Auto -and -not $_.Blocked })
    if ($Force) { return $autoItems }
    if (-not (Test-AUInteractive)) { return @() }

    Write-AUConsole ''
    Write-AUConsole ('  {0} ({1})' -f $Title, $Items.Count) -Level Step
    for ($i = 0; $i -lt $Items.Count; $i++) {
        $item = $Items[$i]
        $label = if ($item.Path) { $item.Path } elseif ($item.Key) { $item.Key } else { $item.Name }
        $flag = if ($item.Blocked) { 'PROTECTED' } elseif ($item.Auto) { 'auto' } else { 'confirm' }
        Write-AUConsole ('   [{0,2}] {1,-22} {2,-9} {3}' -f ($i + 1), $item.Category, $flag, $label)
    }
    $answer = Request-AUAnswer -Question '  Remove these? y=all, a=auto only, s=select, n=skip, c=cancel' `
        -Choices @('y', 'a', 's', 'n', 'c') -Default 'n'
    switch ($answer) {
        'c' { return $null }
        'n' { return @() }
        'a' { return $autoItems }
        'y' { return @($Items | Where-Object { -not $_.Blocked }) }
        's' {
            $raw = Read-Host '  Enter numbers separated by commas (or "all", "auto", "none")'
            if ($raw -eq 'all') { return @($Items | Where-Object { -not $_.Blocked }) }
            if ($raw -eq 'auto') { return $autoItems }
            if ($raw -in @('none', '')) { return @() }
            $selected = [System.Collections.Generic.List[object]]::new()
            foreach ($part in ($raw -split ',')) {
                $n = 0
                if ([int]::TryParse($part.Trim(), [ref]$n) -and $n -ge 1 -and $n -le $Items.Count) {
                    $candidate = $Items[$n - 1]
                    if (-not $candidate.Blocked) { $selected.Add($candidate) | Out-Null }
                }
            }
            return $selected.ToArray()
        }
    }
    return @()
}

# -------------------------------------------------------------------------------
# Restore point
# -------------------------------------------------------------------------------

function New-AURestorePointSafe {
    [CmdletBinding()]
    param([object]$Session, [switch]$Skip)
    $result = [pscustomobject]@{ Attempted = $false; Created = $false; Reason = 'disabled by configuration' }
    if ($Skip -or -not (Get-AUConfig -Name 'CreateRestorePoint')) { return $result }
    if (-not (Test-AUAdministrator)) { $result.Reason = 'administrator rights required'; return $result }
    $result.Attempted = $true
    try {
        Checkpoint-Computer -Description "N13 App Uninstaller - $($Session.Application.Name)" -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
        $result.Created = $true
        $result.Reason = 'restore point created'
        Write-AULog -Message 'System restore point created.' -Level STEP -Session $Session
    }
    catch {
        $result.Reason = $_.Exception.Message
        Write-AULog -Message "Restore point was not created: $($_.Exception.Message)" -Level WARN -Session $Session
    }
    if ($Session) { $Session.State.RestorePoint = $result }
    return $result
}

# -------------------------------------------------------------------------------
# Process stopping
# -------------------------------------------------------------------------------

function Stop-AUOwnedProcesses {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][object]$Session,
        [switch]$Force
    )
    $owned = @($Plan.Processes | Where-Object { $_.IsOwned -and -not $_.IsCritical })
    $probable = @($Plan.Processes | Where-Object { $_.IsProbable })
    if ($probable.Count -gt 0) {
        Write-AUConsole ('  {0} process(es) match by name but not by path; they will NOT be stopped:' -f $probable.Count) -Level Warn
        foreach ($p in $probable) { Write-AUConsole ('    PID {0,6} {1}  {2}' -f $p.Id, $p.Name, $p.Path) -Level Detail }
    }
    if ($owned.Count -eq 0) { return [pscustomobject]@{ Stopped = @(); Failed = @(); Cancelled = $false } }

    Write-AUConsole ''
    Write-AUConsole ('  Verified application processes: {0}' -f $owned.Count) -Level Step
    foreach ($p in $owned) { Write-AUConsole ('    PID {0,6}  {1,-28} {2}' -f $p.Id, $p.Name, $p.Path) }

    if (-not (Request-AUYesNo -Question '  Close these verified application processes?' -Force:$Force)) {
        if (-not $Force -and (Test-AUInteractive)) {
            $cancel = Request-AUAnswer -Question '  Cancel the whole removal instead?' -Choices @('y', 'n') -Default 'n'
            if ($cancel -eq 'y') { return [pscustomobject]@{ Stopped = @(); Failed = @(); Cancelled = $true } }
        }
        return [pscustomobject]@{ Stopped = @(); Failed = @(); Cancelled = $false }
    }

    $stopped = [System.Collections.Generic.List[object]]::new()
    $failed = [System.Collections.Generic.List[object]]::new()
    $critical = Get-AUCriticalProcessNames
    foreach ($entry in $owned) {
        if ($entry.Id -eq $PID) { continue }
        try {
            $proc = Get-Process -Id $entry.Id -ErrorAction Stop
            if ($critical -contains $proc.ProcessName.ToLowerInvariant()) { continue }
            $currentPath = $null
            try { $currentPath = $proc.Path } catch { }
            if ($currentPath) {
                $stillOwned = $false
                foreach ($root in @($Plan.InstallRoots)) {
                    if (Test-AUPathUnder -Path $currentPath -Parent $root) { $stillOwned = $true; break }
                }
                if (-not $stillOwned) { continue }
            }
            Stop-Process -Id $entry.Id -Force -ErrorAction Stop
            $null = $proc.WaitForExit(5000)
            $stopped.Add($entry) | Out-Null
            Add-AUSessionAction -Session $Session -Kind 'Process' -Target ("{0} (PID {1})" -f $entry.Name, $entry.Id) -Status 'Removed' -Reason 'verified application process stopped'
        }
        catch {
            $failed.Add([pscustomobject]@{ Process = $entry; Error = $_.Exception.Message }) | Out-Null
            Write-AULog -Message "Could not stop $($entry.Name) (PID $($entry.Id)): $($_.Exception.Message)" -Level WARN -Session $Session
        }
    }
    return [pscustomobject]@{ Stopped = $stopped.ToArray(); Failed = $failed.ToArray(); Cancelled = $false }
}

# -------------------------------------------------------------------------------
# Native uninstall
# -------------------------------------------------------------------------------

function Get-AUNativeExitInterpretation {
    [CmdletBinding()]
    param([int]$ExitCode, [string]$Method)
    if ($Method -eq 'AppX' -or $Method -eq 'Chocolatey' -or $Method -eq 'Scoop' -or $Method -eq 'Winget') {
        if ($ExitCode -eq 0) { return [pscustomobject]@{ Success = $true; PendingReboot = $false; Text = 'completed successfully' } }
        return [pscustomobject]@{ Success = $false; PendingReboot = $false; Text = "failed with exit code $ExitCode" }
    }
    switch ($ExitCode) {
        0     { return [pscustomobject]@{ Success = $true; PendingReboot = $false; Text = 'success' } }
        3010  { return [pscustomobject]@{ Success = $true; PendingReboot = $true; Text = 'success, reboot required' } }
        1641  { return [pscustomobject]@{ Success = $true; PendingReboot = $true; Text = 'success, reboot initiated' } }
        1605  { return [pscustomobject]@{ Success = $false; PendingReboot = $false; Text = 'product is not installed (1605)' } }
        1614  { return [pscustomobject]@{ Success = $true; PendingReboot = $false; Text = 'product already uninstalled (1614)' } }
        1602  { return [pscustomobject]@{ Success = $false; PendingReboot = $false; Text = 'user cancelled the uninstaller (1602)' } }
        1603  { return [pscustomobject]@{ Success = $false; PendingReboot = $false; Text = 'fatal error during installation (1603)' } }
        1638  { return [pscustomobject]@{ Success = $false; PendingReboot = $false; Text = 'another version is already installed (1638)' } }
        1639  { return [pscustomobject]@{ Success = $false; PendingReboot = $false; Text = 'invalid command line (1639)' } }
        default {
            return [pscustomobject]@{ Success = ($ExitCode -eq 0); PendingReboot = $false; Text = "exit code $ExitCode" }
        }
    }
}

function Invoke-AUNativeUninstall {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][object]$Session,
        [switch]$Force,
        [switch]$AllowUntrustedUninstaller,
        [switch]$AllowScriptUninstaller,
        [switch]$AllowProvisionedRemoval,
        [int]$TimeoutMinutes = 30
    )
    $app = $Plan.App
    $native = $Plan.Native
    $result = [pscustomobject]@{
        Method          = $native.Method
        Command         = $native.Display
        Attempted       = $false
        Skipped         = $false
        SkipReason      = $null
        ExitCode        = $null
        Success         = $false
        PendingReboot   = $false
        TimedOut        = $false
        Interpretation  = $null
        Output          = ''
        Error           = $null
        Duration        = $null
    }

    if (-not $native.CanRun) {
        $result.Skipped = $true
        $result.SkipReason = $native.Display
        Write-AULog -Message "Native uninstall skipped: $($native.Display)" -Level WARN -Session $Session
        return $result
    }
    if (-not $native.Trusted -and -not $AllowUntrustedUninstaller) {
        $result.Skipped = $true
        $result.SkipReason = "untrusted uninstaller ($($native.TrustReason)); use -AllowUntrustedUninstaller after verifying it"
        Write-AULog -Message $result.SkipReason -Level WARN -Session $Session
        return $result
    }
    if ($native.RequiresScript -and -not $AllowScriptUninstaller) {
        $result.Skipped = $true
        $result.SkipReason = 'uninstaller is a script; use -AllowScriptUninstaller to permit it'
        Write-AULog -Message $result.SkipReason -Level WARN -Session $Session
        return $result
    }
    if ($native.Method -eq 'ProvisionedAppX' -and -not $AllowProvisionedRemoval) {
        $result.Skipped = $true
        $result.SkipReason = 'provisioned package removal requires -AllowProvisionedRemoval'
        Write-AULog -Message $result.SkipReason -Level WARN -Session $Session
        return $result
    }

    Write-AUConsole ''
    Write-AUConsole ('  Native uninstall: {0}' -f $native.Method) -Level Step
    Write-AUConsole ('    {0}' -f $native.Display) -Level Detail
    Write-AUConsole ('    Trust: {0}' -f $native.TrustReason) -Level $(if ($native.Trusted) { 'Ok' } else { 'Warn' })
    if (-not (Request-AUYesNo -Question '  Run the official uninstaller now?' -Force:$Force)) {
        $result.Skipped = $true
        $result.SkipReason = 'declined by user'
        return $result
    }

    $result.Attempted = $true
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        switch ($native.Method) {
            'AppX' {
                $removeParams = @{ Package = $app.PackageFullName; ErrorAction = 'Stop' }
                if ($app.Sources -contains 'AppX' -and (Test-AUAdministrator)) {
                    try { Remove-AppxPackage @removeParams } catch { }
                }
                if (Get-AppxPackage -PackageTypeFilter Main, Bundle, Framework -ErrorAction SilentlyContinue | Where-Object { $_.PackageFullName -eq $app.PackageFullName }) {
                    Remove-AppxPackage @removeParams
                }
                $result.ExitCode = 0
                $result.Success = $true
            }
            'ProvisionedAppX' {
                Remove-AppxProvisionedPackage -Online -PackageName $app.PackageName -ErrorAction Stop | Out-Null
                $result.ExitCode = 0
                $result.Success = $true
            }
            'Chocolatey' {
                $exe = $native.FilePath
                if (-not $exe) { throw 'choco.exe not found' }
                $proc = Invoke-AUProcess -FilePath $exe -Arguments $native.Arguments -TimeoutSeconds ($TimeoutMinutes * 60) -NoWindow
                $result.ExitCode = $proc.ExitCode
                $result.Output = (($proc.StdOut + "`n" + $proc.StdErr).Trim())
                $result.TimedOut = $proc.TimedOut
                $result.Success = ($proc.ExitCode -eq 0 -and -not $proc.TimedOut)
            }
            'Scoop' {
                $exe = $native.FilePath
                if (-not $exe) { throw 'scoop launcher not found' }
                if ($exe -match '(?i)\.ps1$') {
                    $proc = Invoke-AUProcess -FilePath 'powershell.exe' -Arguments ('-NoProfile -ExecutionPolicy Bypass -File "{0}" {1}' -f $exe, $native.Arguments) -TimeoutSeconds ($TimeoutMinutes * 60) -NoWindow
                }
                else {
                    $proc = Invoke-AUProcess -FilePath $exe -Arguments $native.Arguments -TimeoutSeconds ($TimeoutMinutes * 60) -NoWindow
                }
                $result.ExitCode = $proc.ExitCode
                $result.Output = (($proc.StdOut + "`n" + $proc.StdErr).Trim())
                $result.TimedOut = $proc.TimedOut
                $result.Success = ($proc.ExitCode -eq 0 -and -not $proc.TimedOut)
            }
            default {
                if (-not $native.FilePath) { throw 'native uninstaller path is empty' }
                $exe = $native.FilePath
                $arguments = $native.Arguments
                if ($native.RequiresScript) {
                    $ext = [System.IO.Path]::GetExtension($exe).ToLowerInvariant()
                    if ($ext -eq '.ps1') {
                        $proc = Invoke-AUProcess -FilePath 'powershell.exe' -Arguments ('-NoProfile -ExecutionPolicy Bypass -File "{0}" {1}' -f $exe, $arguments) -TimeoutSeconds ($TimeoutMinutes * 60) -NoWindow
                    }
                    elseif ($ext -in @('.cmd', '.bat')) {
                        $proc = Invoke-AUProcess -FilePath $env:ComSpec -Arguments ('/d /c ""{0}" {1}"' -f $exe, $arguments) -TimeoutSeconds ($TimeoutMinutes * 60) -NoWindow
                    }
                    else {
                        $proc = Invoke-AUProcess -FilePath $exe -Arguments $arguments -TimeoutSeconds ($TimeoutMinutes * 60) -NoWindow
                    }
                }
                else {
                    $proc = Invoke-AUProcess -FilePath $exe -Arguments $arguments -TimeoutSeconds ($TimeoutMinutes * 60) -NoWindow
                }
                $result.ExitCode = $proc.ExitCode
                $result.Output = (($proc.StdOut + "`n" + $proc.StdErr).Trim())
                $result.TimedOut = $proc.TimedOut
                $result.Error = $proc.Error
                $interp = Get-AUNativeExitInterpretation -ExitCode ([int]$proc.ExitCode) -Method $native.Method
                $result.Success = $interp.Success -and -not $proc.TimedOut
                $result.PendingReboot = $interp.PendingReboot
                $result.Interpretation = $interp.Text
            }
        }
    }
    catch {
        $result.Error = $_.Exception.Message
        $result.Success = $false
        $result.Interpretation = 'uninstaller threw an exception'
    }
    $result.Duration = $sw.Elapsed
    if ($result.TimedOut) {
        $result.Success = $false
        $result.Interpretation = 'uninstaller timed out and was terminated'
    }
    if (-not $result.Interpretation) {
        $result.Interpretation = if ($result.Success) { 'completed successfully' } else { "failed (exit code $($result.ExitCode))" }
    }

    if ($result.Success) {
        Write-AUConsole ('    Result: {0}' -f $result.Interpretation) -Level Ok
    }
    else {
        Write-AUConsole ('    Result: {0}' -f $(if ($result.Error) { $result.Error } else { $result.Interpretation })) -Level Warn
    }
    if ($result.Output) {
        $trimmed = $result.Output
        if ($trimmed.Length -gt 4000) { $trimmed = $trimmed.Substring(0, 4000) + '...' }
        Write-AUConsole ('    Output: {0}' -f ($trimmed -replace "`r?`n", ' | ')) -Level Detail
    }

    $Session.State.Native = $result
    $Session.Audit.nativeUninstall = [ordered]@{
        method         = $result.Method
        command        = $result.Command
        attempted      = $result.Attempted
        exitCode       = $result.ExitCode
        success        = $result.Success
        pendingReboot  = $result.PendingReboot
        timedOut       = $result.TimedOut
        interpretation = $result.Interpretation
        error          = $result.Error
        durationMs     = if ($result.Duration) { [int]$result.Duration.TotalMilliseconds } else { $null }
    }
    Add-AUSessionAction -Session $Session -Kind 'NativeUninstall' -Target $result.Command -Status $(if ($result.Success) { 'Removed' } elseif ($result.Skipped) { 'Skipped' } else { 'Failed' }) `
        -Reason $result.Interpretation -Data @{ method = $result.Method; exitCode = $result.ExitCode; error = $result.Error }
    return $result
}

# -------------------------------------------------------------------------------
# File quarantine and safe deletion
# -------------------------------------------------------------------------------

function Move-AUToQuarantine {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][object]$Session,
        [string]$Category = 'Files'
    )
    if (-not (Test-Path -LiteralPath $Path)) { return [pscustomobject]@{ Success = $true; Message = 'already absent'; Destination = $null } }
    # A trailing separator makes GetDirectoryName return the path itself, which
    # would create an empty folder and force a spurious _xxxxxx suffix.
    $canonical = $Path.TrimEnd('\', '/')
    if ($canonical -match '^[A-Za-z]:$') { $canonical += '\' }
    $relative = $canonical -replace '^([A-Za-z]):', '$1' -replace '^\\+', ''
    $destination = Join-Path (Join-Path $Session.QuarantineDir (ConvertTo-AUSafeName -Text $Category -MaxLength 30)) $relative
    $parent = Get-AUParentPath -Path $destination
    $null = Initialize-AUDirectory -Path $parent
    if (Test-Path -LiteralPath $destination) {
        $destination = '{0}_{1}' -f $destination, ([guid]::NewGuid().ToString('N').Substring(0, 6))
    }
    try {
        Move-Item -LiteralPath $canonical -Destination $destination -Force -ErrorAction Stop
        if (Test-Path -LiteralPath $canonical) { throw 'source still exists after move' }
        $Session.State.FileMoves.Add([pscustomobject]@{
            Original    = $canonical
            Destination = $destination
            Category    = $Category
            Status      = 'Quarantined'
            At          = (Get-Date).ToString('o')
        }) | Out-Null
        return [pscustomobject]@{ Success = $true; Message = 'moved to quarantine'; Destination = $destination }
    }
    catch {
        $msg = $_.Exception.Message
        $lockers = @()
        try {
            if (Test-Path -LiteralPath $canonical -PathType Container) {
                $files = @(Get-ChildItem -LiteralPath $canonical -File -Recurse -Depth 2 -ErrorAction SilentlyContinue | Select-Object -First 25)
                foreach ($file in $files) { $lockers += Get-AUFileLockingProcesses -Path $file.FullName }
            }
            else { $lockers = @(Get-AUFileLockingProcesses -Path $canonical) }
        }
        catch { }
        $lockers = @($lockers | Sort-Object Id -Unique)
        return [pscustomobject]@{
            Success     = $false
            Message     = $msg
            Destination = $null
            Lockers     = $lockers
        }
    }
}

function Remove-AUDirectoryTreeSafe {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    $root = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if (-not $root.PSIsContainer) { throw 'not a directory' }
    if (($root.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        [System.IO.Directory]::Delete($Path, $false)
        return
    }
    $order = [System.Collections.Generic.List[System.IO.DirectoryInfo]]::new()
    $stack = [System.Collections.Generic.Stack[System.IO.DirectoryInfo]]::new()
    $stack.Push([System.IO.DirectoryInfo]$root)
    while ($stack.Count -gt 0) {
        $dir = $stack.Pop()
        $order.Add($dir) | Out-Null
        try {
            foreach ($entry in $dir.EnumerateDirectories()) {
                if (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                $stack.Push($entry)
            }
        }
        catch { }
    }
    $errors = [System.Collections.Generic.List[string]]::new()
    for ($i = $order.Count - 1; $i -ge 0; $i--) {
        $dir = $order[$i]
        try {
            foreach ($entry in $dir.EnumerateFileSystemInfos()) {
                try {
                    if (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                        if (($entry.Attributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
                            [System.IO.Directory]::Delete($entry.FullName, $false)
                        }
                        else { [System.IO.File]::Delete($entry.FullName) }
                        continue
                    }
                    if (($entry.Attributes -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
                        [System.IO.File]::SetAttributes($entry.FullName, ($entry.Attributes -band (-bnot [System.IO.FileAttributes]::ReadOnly)))
                    }
                    if (($entry.Attributes -band [System.IO.FileAttributes]::Directory) -ne 0) { continue }
                    [System.IO.File]::Delete($entry.FullName)
                }
                catch { $errors.Add($entry.FullName) | Out-Null }
            }
            [System.IO.Directory]::Delete($dir.FullName, $false)
        }
        catch {
            try {
                $info = Get-Item -LiteralPath $dir.FullName -Force -ErrorAction Stop
                if (($info.Attributes -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
                    [System.IO.File]::SetAttributes($dir.FullName, ($info.Attributes -band (-bnot [System.IO.FileAttributes]::ReadOnly)))
                    [System.IO.Directory]::Delete($dir.FullName, $false)
                }
                else { $errors.Add($dir.FullName) | Out-Null }
            }
            catch { $errors.Add($dir.FullName) | Out-Null }
        }
    }
    if (Test-Path -LiteralPath $Path) {
        throw ('directory could not be fully removed ({0} item(s) failed)' -f $errors.Count)
    }
}

function Remove-AUFileItem {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Item,
        [Parameter(Mandatory)][object]$Session,
        [switch]$PermanentDelete,
        [switch]$Force
    )
    if (-not $Item.Path) { return 'skipped' }
    if (-not (Test-Path -LiteralPath $Item.Path)) {
        Add-AUSessionAction -Session $Session -Kind 'File' -Target $Item.Path -Status 'Skipped' -Reason 'already absent'
        return 'absent'
    }
    $protection = Test-AUProtectedPath -Path $Item.Path -AppName $Session.Application.Name -AllowShortcut:($Item.Category -eq 'Shortcut')
    if ($protection) {
        Write-AUConsole ('    ! blocked: {0} ({1})' -f $Item.Path, $protection) -Level Warn
        Add-AUSessionAction -Session $Session -Kind 'File' -Target $Item.Path -Status 'Skipped' -Reason $protection
        return 'blocked'
    }
    $isReparse = Test-AUReparsePoint -Path $Item.Path

    $quarantine = -not $PermanentDelete -and $Item.Category -notin @('Temp', 'CrashDump')
    if ($quarantine) {
        $size = if ($Item.SizeBytes -gt 0) { [long]$Item.SizeBytes } else { Get-AUPathSize -Path $Item.Path }
        $limit = [long](Get-AUConfig -Name 'MaxQuarantineBytes')
        if ($size -gt $limit -and -not $Force) {
            Write-AUConsole ('    ! {0} is {1}, above the quarantine limit ({2}).' -f $Item.Path, (Format-AUSize $size), (Format-AUSize $limit)) -Level Warn
            $answer = Request-AUAnswer -Question '      Permanently delete instead? y=delete, k=keep/quarantine anyway, s=skip' -Choices @('y', 'k', 's') -Default 's'
            if ($answer -eq 's') {
                Add-AUSessionAction -Session $Session -Kind 'File' -Target $Item.Path -Status 'ManualReview' -Reason 'exceeds quarantine limit'
                return 'skipped'
            }
            if ($answer -eq 'y') { $quarantine = $false }
        }
        if ($size -gt $limit -and $Force) {
            Write-AUConsole ('    ! {0} exceeds the quarantine limit; left for manual review.' -f $Item.Path) -Level Warn
            Add-AUSessionAction -Session $Session -Kind 'File' -Target $Item.Path -Status 'ManualReview' -Reason 'exceeds quarantine limit'
            return 'skipped'
        }
    }

    if ($isReparse -and -not $quarantine) {
        try {
            $info = Get-Item -LiteralPath $Item.Path -Force
            if ($info.PSIsContainer) { [System.IO.Directory]::Delete($Item.Path, $false) }
            else { [System.IO.File]::Delete($Item.Path) }
            Add-AUSessionAction -Session $Session -Kind 'Link' -Target $Item.Path -Status 'Removed' -Reason 'reparse point removed without following the target'
            return 'removed'
        }
        catch {
            Add-AUSessionAction -Session $Session -Kind 'Link' -Target $Item.Path -Status 'Failed' -Reason $_.Exception.Message
            return 'failed'
        }
    }

    if ($quarantine) {
        $move = Move-AUToQuarantine -Path $Item.Path -Session $Session -Category $Item.Category
        if ($move.Success) {
            $detail = if ($move.Destination) { "quarantined to $($move.Destination)" } else { $move.Message }
            Add-AUSessionAction -Session $Session -Kind 'File' -Target $Item.Path -Status 'Quarantined' -Reason $detail
            Write-AUConsole ('    quarantined: {0}' -f $Item.Path) -Level Ok
            return 'quarantined'
        }
        $lockText = ''
        if ($move.Lockers.Count -gt 0) {
            $lockText = ' Locked by: ' + (($move.Lockers | ForEach-Object { "$($_.Name) (PID $($_.Id))" }) -join ', ')
        }
        Write-AUConsole ('    ! could not quarantine {0}: {1}{2}' -f $Item.Path, $move.Message, $lockText) -Level Warn
        Add-AUSessionAction -Session $Session -Kind 'File' -Target $Item.Path -Status 'Failed' -Reason ($move.Message + $lockText)
        return 'failed'
    }

    try {
        $info = Get-Item -LiteralPath $Item.Path -Force
        if ($info.PSIsContainer) { Remove-AUDirectoryTreeSafe -Path $Item.Path }
        else {
            if (($info.Attributes -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
                [System.IO.File]::SetAttributes($Item.Path, ($info.Attributes -band (-bnot [System.IO.FileAttributes]::ReadOnly)))
            }
            [System.IO.File]::Delete($Item.Path)
        }
        if (Test-Path -LiteralPath $Item.Path) { throw 'path still exists after deletion' }
        Add-AUSessionAction -Session $Session -Kind 'File' -Target $Item.Path -Status 'Removed' -Reason $(if ($PermanentDelete) { 'permanently deleted (temporary/cache item)' } else { 'permanently deleted' })
        Write-AUConsole ('    deleted: {0}' -f $Item.Path) -Level Ok
        return 'removed'
    }
    catch {
        $scheduled = $false
        if (-not (Test-Path -LiteralPath $Item.Path -PathType Container)) {
            $scheduled = Move-AUPathOnReboot -Path $Item.Path
        }
        if ($scheduled) {
            Add-AUSessionAction -Session $Session -Kind 'File' -Target $Item.Path -Status 'PendingReboot' -Reason 'locked; scheduled for deletion on reboot'
            Write-AUConsole ('    pending reboot: {0}' -f $Item.Path) -Level Warn
            return 'pending'
        }
        Add-AUSessionAction -Session $Session -Kind 'File' -Target $Item.Path -Status 'Failed' -Reason $_.Exception.Message
        Write-AUConsole ('    ! failed to delete {0}: {1}' -f $Item.Path, $_.Exception.Message) -Level Warn
        return 'failed'
    }
}

# -------------------------------------------------------------------------------
# Registry removal
# -------------------------------------------------------------------------------

function Test-AURegistryDeletionAllowed {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Item)
    $key = $Item.Key
    if (-not $key) { return 'empty registry key' }
    $native = ConvertTo-AURegistryNativePath -ProviderPath $key
    $lower = $native.ToLowerInvariant()
    $segments = @($native.Split('\') | Where-Object { $_ })

    if ($lower -match '^hkey_(local_machine|current_user|classes_root|users)\\?$') { return 'refusing to delete a registry hive root' }
    if ($lower -match '^hkey_(local_machine|current_user)\\software\\?$') { return 'refusing to delete the Software root' }
    if ($lower -match '\\microsoft\\windows\\currentversion\\uninstall\\?$') { return 'refusing to delete the Uninstall container' }
    if ($lower -match '\\classes\\?$') { return 'refusing to delete the Classes container' }
    if ($lower -match '\\currentcontrolset\\services\\?$') { return 'refusing to delete the Services container' }
    if ($lower -match '\\currentversion\\run(once)?$') { return 'refusing to delete a Run container (values are deleted individually)' }

    $allowedCategories = @('UninstallRegistration', 'AppPath', 'ServiceRegistration', 'RegistryReference', 'PackageState', 'MsiMetadata', 'VendorAppKey', 'Startup')
    if ($Item.Category -notin $allowedCategories) { return "category '$($Item.Category)' is not approved for key deletion" }

    if ($Item.Category -eq 'VendorAppKey' -and $segments.Count -lt 4) { return 'vendor key is too broad for deletion' }
    if ($Item.Category -eq 'RegistryReference' -and $lower -notmatch '\\classes\\') { return 'unclassified registry reference is not auto-deletable' }
    return $null
}

function Export-AURegistryForKeyOnce {
    param([object]$Item, [object]$Session)
    $cacheKey = ConvertTo-AUPathKey -Path $Item.Key
    if ($Session.State.RegistryExports.ContainsKey($cacheKey)) { return $Session.State.RegistryExports[$cacheKey] }
    $name = '{0:000}_{1}' -f ($Session.State.RegistryExports.Count + 1), (ConvertTo-AUSafeName -Text ($Item.Category + '_' + (Get-AULeafName -Path $Item.Key)) -MaxLength 50)
    $file = Join-Path $Session.RegistryDir ($name + '.reg')
    $export = Export-AURegistryKey -ProviderPath $Item.Key -Destination $file
    $Session.State.RegistryExports[$cacheKey] = $export
    if ($export.Success) {
        Write-AUConsole ('    registry backup: {0}' -f $file) -Level Detail
    }
    return $export
}

function Remove-AURegistryKeyItem {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Item,
        [Parameter(Mandatory)][object]$Session
    )
    if (-not $Item.Key) { return 'skipped' }
    if (-not (Test-Path -LiteralPath $Item.Key)) {
        Add-AUSessionAction -Session $Session -Kind 'Registry' -Target $Item.Key -Status 'Skipped' -Reason 'already absent'
        return 'absent'
    }
    $reason = Test-AURegistryDeletionAllowed -Item $Item
    if ($reason) {
        Write-AUConsole ('    ! registry blocked: {0} ({1})' -f $Item.Key, $reason) -Level Warn
        Add-AUSessionAction -Session $Session -Kind 'Registry' -Target $Item.Key -Status 'Skipped' -Reason $reason
        return 'blocked'
    }
    if ($Item.Key -match '^HKLM:' -and -not (Test-AUAdministrator)) {
        Add-AUSessionAction -Session $Session -Kind 'Registry' -Target $Item.Key -Status 'Skipped' -Reason 'administrator rights required'
        return 'skipped'
    }
    $backup = Export-AURegistryForKeyOnce -Item $Item -Session $Session
    if (-not $backup.Success) {
        Write-AUConsole ('    ! registry export failed; not deleting {0}' -f $Item.Key) -Level Warn
        Add-AUSessionAction -Session $Session -Kind 'Registry' -Target $Item.Key -Status 'Skipped' -Reason ('backup failed: ' + $backup.StdErr)
        return 'skipped'
    }
    try {
        Remove-Item -LiteralPath $Item.Key -Recurse -Force -ErrorAction Stop
        if (Test-Path -LiteralPath $Item.Key) { throw 'key still exists after deletion' }
        Add-AUSessionAction -Session $Session -Kind 'Registry' -Target $Item.Key -Status 'Removed' -Reason ('deleted; backup ' + $backup.Path) -Data @{ Backup = $backup.Path; Category = $Item.Category }
        Write-AUConsole ('    removed registry: {0}' -f $Item.Key) -Level Ok
        return 'removed'
    }
    catch {
        Add-AUSessionAction -Session $Session -Kind 'Registry' -Target $Item.Key -Status 'Failed' -Reason $_.Exception.Message
        Write-AUConsole ('    ! failed to remove registry {0}: {1}' -f $Item.Key, $_.Exception.Message) -Level Warn
        return 'failed'
    }
}

function Remove-AURegistryValueItem {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Item,
        [Parameter(Mandatory)][object]$Session
    )
    if (-not $Item.Key -or -not $Item.Name) { return 'skipped' }
    if (-not (Test-Path -LiteralPath $Item.Key)) { return 'absent' }
    $backup = Export-AURegistryForKeyOnce -Item $Item -Session $Session
    if (-not $backup.Success) {
        Add-AUSessionAction -Session $Session -Kind 'RegistryValue' -Target "$($Item.Key)\$($Item.Name)" -Status 'Skipped' -Reason 'registry export failed'
        return 'skipped'
    }
    try {
        $props = Get-ItemProperty -LiteralPath $Item.Key -ErrorAction Stop
        if (-not $props.PSObject.Properties[$Item.Name]) {
            Add-AUSessionAction -Session $Session -Kind 'RegistryValue' -Target "$($Item.Key)\$($Item.Name)" -Status 'Skipped' -Reason 'value already absent'
            return 'absent'
        }
        Remove-ItemProperty -LiteralPath $Item.Key -Name $Item.Name -Force -ErrorAction Stop
        Add-AUSessionAction -Session $Session -Kind 'RegistryValue' -Target "$($Item.Key)\$($Item.Name)" -Status 'Removed' -Reason 'startup/registry value removed' -Data @{ Backup = $backup.Path }
        # Remove the matching StartupApproved state as well.
        if ($Item.Category -eq 'Startup') {
            $approved = @{
                'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'          = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
                'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'      = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\RunOnce'
                'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'          = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
                'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'      = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\RunOnce'
            }
            if ($approved.ContainsKey($Item.Key) -and (Test-Path -LiteralPath $approved[$Item.Key])) {
                try { Remove-ItemProperty -LiteralPath $approved[$Item.Key] -Name $Item.Name -Force -ErrorAction SilentlyContinue } catch { }
            }
        }
        Write-AUConsole ('    removed value: {0}\{1}' -f $Item.Key, $Item.Name) -Level Ok
        return 'removed'
    }
    catch {
        Add-AUSessionAction -Session $Session -Kind 'RegistryValue' -Target "$($Item.Key)\$($Item.Name)" -Status 'Failed' -Reason $_.Exception.Message
        Write-AUConsole ('    ! failed to remove value {0}\{1}: {2}' -f $Item.Key, $Item.Name, $_.Exception.Message) -Level Warn
        return 'failed'
    }
}

function Remove-AUEnvironmentItem {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Item, [Parameter(Mandatory)][object]$Session)
    if (-not $Item.Name) { return 'skipped' }
    $scope = if ($Item.Data.Scope) { $Item.Data.Scope } else { if ($Item.Key -like 'HKLM:*') { 'Machine' } else { 'User' } }
    if ($scope -eq 'Machine' -and -not (Test-AUAdministrator)) {
        Add-AUSessionAction -Session $Session -Kind 'Environment' -Target "$scope\$($Item.Name)" -Status 'Skipped' -Reason 'administrator rights required'
        return 'skipped'
    }
    $backup = Export-AURegistryForKeyOnce -Item $Item -Session $Session
    $target = if ($scope -eq 'Machine') {
        [System.EnvironmentVariableTarget]::Machine
    }
    else {
        [System.EnvironmentVariableTarget]::User
    }
    try {
        $current = [Environment]::GetEnvironmentVariable($Item.Name, $target)
        if ($null -eq $current) { return 'absent' }
        [Environment]::SetEnvironmentVariable($Item.Name, $null, $target)
        Remove-ItemProperty -LiteralPath $Item.Key -Name $Item.Name -Force -ErrorAction SilentlyContinue
        Send-AUEnvironmentChange
        Add-AUSessionAction -Session $Session -Kind 'Environment' -Target "$scope\$($Item.Name)" -Status 'Removed' -Reason 'environment variable referenced the application directory' -Data @{ Backup = $backup.Path; PreviousValue = $current }
        Write-AUConsole ('    removed environment variable: {0} ({1})' -f $Item.Name, $scope) -Level Ok
        return 'removed'
    }
    catch {
        Add-AUSessionAction -Session $Session -Kind 'Environment' -Target "$scope\$($Item.Name)" -Status 'Failed' -Reason $_.Exception.Message
        return 'failed'
    }
}

# -------------------------------------------------------------------------------
# Services / tasks / firewall
# -------------------------------------------------------------------------------

function Remove-AUServiceItem {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Item,
        [Parameter(Mandatory)][object]$Session,
        [switch]$AllowDriverRemoval
    )
    $name = $Item.Name
    if (-not $name) { return 'skipped' }
    $svc = Get-Service -Name $name -ErrorAction SilentlyContinue
    if (-not $svc) {
        Add-AUSessionAction -Session $Session -Kind 'Service' -Target $name -Status 'Skipped' -Reason 'service already absent'
        return 'absent'
    }
    if ($Item.Category -eq 'Driver' -and -not $AllowDriverRemoval) {
        Add-AUSessionAction -Session $Session -Kind 'Driver' -Target $name -Status 'Skipped' -Reason 'driver removal requires -AllowDriverRemoval'
        return 'skipped'
    }
    $critical = @('winmgmt', 'rpcss', 'dcomlaunch', 'lsm', 'samss', 'eventlog', 'schedule', 'bfe', 'mpssvc', 'windefend', 'wuauserv', 'cryptsvc', 'trustedinstaller', 'msiserver', 'plugplay')
    if ($critical -contains $name.ToLowerInvariant()) { return 'blocked' }

    try {
        if ($svc.Status -ne 'Stopped') {
            Stop-Service -Name $name -Force -ErrorAction SilentlyContinue
            $svc.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(25))
        }
    }
    catch { }
    $sc = Join-Path $env:SystemRoot 'System32\sc.exe'
    $delete = Invoke-AUProcess -FilePath $sc -Arguments ('delete "{0}"' -f $name) -TimeoutSeconds 60 -NoWindow
    if ($delete.ExitCode -eq 0) {
        Add-AUSessionAction -Session $Session -Kind $(if ($Item.Category -eq 'Driver') { 'Driver' } else { 'Service' }) -Target $name -Status 'Removed' -Reason 'service deleted'
        Write-AUConsole ('    removed service: {0}' -f $name) -Level Ok
        return 'removed'
    }
    $query = Invoke-AUProcess -FilePath $sc -Arguments ('query "{0}"' -f $name) -TimeoutSeconds 30 -NoWindow
    if ($query.StdOut -match '1072') {
        Add-AUSessionAction -Session $Session -Kind 'Service' -Target $name -Status 'PendingReboot' -Reason 'service marked for deletion; reboot required'
        return 'pending'
    }
    Add-AUSessionAction -Session $Session -Kind 'Service' -Target $name -Status 'Failed' -Reason (($delete.StdOut + ' ' + $delete.StdErr).Trim())
    Write-AUConsole ('    ! could not delete service {0}: {1}' -f $name, (($delete.StdOut + ' ' + $delete.StdErr).Trim())) -Level Warn
    return 'failed'
}

function Remove-AUScheduledTaskItem {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Item, [Parameter(Mandatory)][object]$Session)
    $taskPath = if ($Item.Data.TaskPath) { $Item.Data.TaskPath } else { '\' }
    $taskName = if ($Item.Data.TaskName) { $Item.Data.TaskName } else { $Item.Name }
    if (-not $taskName) { return 'skipped' }
    if ($taskPath -match '(?i)^\\Microsoft\\') { return 'blocked' }
    $existing = Get-ScheduledTask -TaskPath $taskPath -TaskName $taskName -ErrorAction SilentlyContinue
    if (-not $existing) {
        Add-AUSessionAction -Session $Session -Kind 'ScheduledTask' -Target ($taskPath + $taskName) -Status 'Skipped' -Reason 'task already absent'
        return 'absent'
    }
    try {
        Unregister-ScheduledTask -TaskPath $taskPath -TaskName $taskName -Confirm:$false -ErrorAction Stop
        Add-AUSessionAction -Session $Session -Kind 'ScheduledTask' -Target ($taskPath + $taskName) -Status 'Removed' -Reason 'scheduled task unregistered'
        Write-AUConsole ('    removed scheduled task: {0}' -f ($taskPath + $taskName)) -Level Ok
        return 'removed'
    }
    catch {
        $fallback = Invoke-AUProcess -FilePath (Join-Path $env:SystemRoot 'System32\schtasks.exe') `
            -Arguments ('/Delete /TN "{0}" /F' -f ($taskPath + $taskName)) -TimeoutSeconds 60 -NoWindow
        if ($fallback.ExitCode -eq 0) {
            Add-AUSessionAction -Session $Session -Kind 'ScheduledTask' -Target ($taskPath + $taskName) -Status 'Removed' -Reason 'scheduled task deleted with schtasks'
            return 'removed'
        }
        Add-AUSessionAction -Session $Session -Kind 'ScheduledTask' -Target ($taskPath + $taskName) -Status 'Failed' -Reason $_.Exception.Message
        return 'failed'
    }
}

function Remove-AUFirewallItem {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Item, [Parameter(Mandatory)][object]$Session)
    if (-not (Test-AUAdministrator)) {
        Add-AUSessionAction -Session $Session -Kind 'FirewallRule' -Target $Item.Name -Status 'Skipped' -Reason 'administrator rights required'
        return 'skipped'
    }
    $key = 'HKLM:\SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy\FirewallRules'
    $backupItem = New-AUPlanItem -Type 'RegistryKey' -Action 'DeleteKey' -Key $key -Category 'FirewallBackup' -Reason 'firewall rule backup'
    $backup = Export-AURegistryKey -ProviderPath $key -Destination (Join-Path $Session.RegistryDir ('firewall-rules_{0}.reg' -f ([guid]::NewGuid().ToString('N').Substring(0, 6))))
    try {
        if (Get-Command Remove-NetFirewallRule -ErrorAction SilentlyContinue) {
            Remove-NetFirewallRule -Name $Item.Name -ErrorAction Stop
        }
        else {
            $netsh = Invoke-AUProcess -FilePath (Join-Path $env:SystemRoot 'System32\netsh.exe') `
                -Arguments ('advfirewall firewall delete rule name="{0}"' -f $Item.Data.Program) -TimeoutSeconds 60 -NoWindow
            if ($netsh.ExitCode -ne 0) { throw (($netsh.StdOut + ' ' + $netsh.StdErr).Trim()) }
        }
        Add-AUSessionAction -Session $Session -Kind 'FirewallRule' -Target $Item.Name -Status 'Removed' -Reason 'firewall rule bound to the application was removed' -Data @{ Program = $Item.Data.Program; Backup = $backup.Path }
        Write-AUConsole ('    removed firewall rule: {0}' -f $Item.Name) -Level Ok
        return 'removed'
    }
    catch {
        Add-AUSessionAction -Session $Session -Kind 'FirewallRule' -Target $Item.Name -Status 'Failed' -Reason $_.Exception.Message
        Write-AUConsole ('    ! could not remove firewall rule {0}: {1}' -f $Item.Name, $_.Exception.Message) -Level Warn
        return 'failed'
    }
}

# -------------------------------------------------------------------------------
# Stage execution
# -------------------------------------------------------------------------------

function Invoke-AURemovalStage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Items,
        [Parameter(Mandatory)][string]$Kind,
        [Parameter(Mandatory)][object]$Session,
        [switch]$Force,
        [switch]$AllowDriverRemoval,
        [switch]$PermanentDelete,
        [switch]$SkipSelection
    )
    $result = [pscustomobject]@{
        Kind      = $Kind
        Selected  = 0
        Removed   = 0
        Quarantined = 0
        Skipped   = 0
        Failed    = 0
        Pending   = 0
        Cancelled = $false
    }
    if ($Items.Count -eq 0) { return $result }

    $selected = if ($SkipSelection) { @($Items | Where-Object { -not $_.Blocked }) } else { Select-AUPlanItems -Items $Items -Title $Kind -Force:$Force }
    if ($null -eq $selected) { $result.Cancelled = $true; return $result }
    $result.Selected = @($selected).Count
    $index = 0
    foreach ($item in @($selected)) {
        $index++
        Write-Progress -Activity ("Removing $Kind") -Status ('[{0}/{1}] {2}' -f $index, @($selected).Count, $(if ($item.Path) { $item.Path } else { $item.Name })) `
            -PercentComplete ([int](($index - 1) * 100 / [Math]::Max(1, @($selected).Count)))
        $status = 'skipped'
        switch ($Kind) {
            'Files' {
                if ($item.Category -in @('Temp', 'CrashDump')) { $status = Remove-AUFileItem -Item $item -Session $Session -PermanentDelete -Force:$Force }
                else { $status = Remove-AUFileItem -Item $item -Session $Session -Force:$Force }
            }
            'Registry' {
                if ($item.Type -eq 'RegistryValue') { $status = Remove-AURegistryValueItem -Item $item -Session $Session }
                else { $status = Remove-AURegistryKeyItem -Item $item -Session $Session }
            }
            'Startup' {
                if ($item.Type -eq 'RegistryValue') { $status = Remove-AURegistryValueItem -Item $item -Session $Session }
                elseif ($item.Path) { $status = Remove-AUFileItem -Item $item -Session $Session -Force:$Force }
            }
            'Environment' { $status = Remove-AUEnvironmentItem -Item $item -Session $Session }
            'Services'   { $status = Remove-AUServiceItem -Item $item -Session $Session -AllowDriverRemoval:$AllowDriverRemoval }
            'Drivers'    { $status = Remove-AUServiceItem -Item $item -Session $Session -AllowDriverRemoval:$AllowDriverRemoval }
            'Tasks'      { $status = Remove-AUScheduledTaskItem -Item $item -Session $Session }
            'Firewall'   { $status = Remove-AUFirewallItem -Item $item -Session $Session }
            default      { $status = 'skipped' }
        }
        switch ($status) {
            'removed'     { $result.Removed++ }
            'quarantined' { $result.Quarantined++ }
            'pending'     { $result.Pending++ }
            'failed'      { $result.Failed++ }
            default       { $result.Skipped++ }
        }
    }
    Write-Progress -Activity ("Removing $Kind") -Completed
    return $result
}

# -------------------------------------------------------------------------------
# Verification
# -------------------------------------------------------------------------------

function Test-AURemovalVerification {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][object]$Session
    )
    $app = $Plan.App
    $checks = [System.Collections.Generic.List[object]]::new()
    $add = {
        param([string]$name, [bool]$exists, [string]$severity, [string]$detail)
        $checks.Add([pscustomobject]@{
            Check = $name; Exists = $exists; Severity = $severity; Detail = $detail
        }) | Out-Null
    }

    # Registration (retry briefly for AppX / installer services).
    $registration = @()
    for ($attempt = 0; $attempt -lt 2; $attempt++) {
        try {
            $inventory = Get-AUInventory -Refresh
            $registration = @($inventory.Apps | Where-Object {
                if ($app.ProductCode -and $_.ProductCode -eq $app.ProductCode) { return $true }
                if ($app.PackageFullName -and $_.PackageFullName -eq $app.PackageFullName) { return $true }
                return ($_.Name -eq $app.Name -and $_.Publisher -eq $app.Publisher)
            })
        }
        catch { $registration = @() }
        if ($registration.Count -eq 0) { break }
        if ($attempt -eq 0) { Start-Sleep -Milliseconds 1500 }
    }
    & $add 'Application registration' ($registration.Count -gt 0) 'Confirmed' $(if ($registration.Count) { 'still present in discovery sources' } else { 'no discovery source reports the application' })

    # Uninstall registry keys.
    $uninstallLeft = @($Plan.Registry | Where-Object { $_.Status -ne 'Removed' -and $_.Category -eq 'UninstallRegistration' -and $_.Key -and (Test-Path -LiteralPath $_.Key) })
    & $add 'Uninstall registry entry' ($uninstallLeft.Count -gt 0) 'Confirmed' $(if ($uninstallLeft.Count) { 'uninstall key still exists' } else { 'removed' })

    # Main executable and install directories.
    $exeLeft = @()
    foreach ($root in @($Plan.InstallRoots)) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        foreach ($exe in @($Plan.ExeNames)) {
            $candidate = Join-Path $root $exe
            if (Test-Path -LiteralPath $candidate) { $exeLeft += $candidate }
        }
    }
    & $add 'Main executable' ($exeLeft.Count -gt 0) 'Confirmed' $(if ($exeLeft.Count) { $exeLeft[0] } else { 'no registered executable remains' })

    $dirsLeft = @($Plan.InstallRoots | Where-Object { Test-Path -LiteralPath $_ })
    & $add 'Installation directories' ($dirsLeft.Count -gt 0) 'Confirmed' $(if ($dirsLeft.Count) { $dirsLeft -join '; ' } else { 'removed' })

    # Services.
    $servicesLeft = @()
    foreach ($item in @($Plan.Services + $Plan.Drivers)) {
        if ($item.Status -eq 'Removed') { continue }
        if ($item.Name -and (Get-Service -Name $item.Name -ErrorAction SilentlyContinue)) { $servicesLeft += $item.Name }
    }
    & $add 'Services/drivers' ($servicesLeft.Count -gt 0) 'Confirmed' $(if ($servicesLeft.Count) { $servicesLeft -join ', ' } else { 'none remain' })

    # Scheduled tasks.
    $tasksLeft = @()
    foreach ($item in @($Plan.Tasks)) {
        if ($item.Status -eq 'Removed') { continue }
        $tp = if ($item.Data.TaskPath) { $item.Data.TaskPath } else { '\' }
        $tn = if ($item.Data.TaskName) { $item.Data.TaskName } else { $item.Name }
        if ($tn -and (Get-ScheduledTask -TaskPath $tp -TaskName $tn -ErrorAction SilentlyContinue)) { $tasksLeft += ($tp + $tn) }
    }
    & $add 'Scheduled tasks' ($tasksLeft.Count -gt 0) 'Confirmed' $(if ($tasksLeft.Count) { $tasksLeft -join ', ' } else { 'none remain' })

    # Startup entries.
    $startupLeft = @()
    foreach ($item in @($Plan.Startup)) {
        if ($item.Status -eq 'Removed') { continue }
        if ($item.Type -eq 'RegistryValue' -and $item.Key -and (Test-Path -LiteralPath $item.Key)) {
            $value = Get-AURegistryValueSafe -Key $item.Key -Name $item.Name
            if ($null -ne $value) { $startupLeft += "$($item.Key)\$($item.Name)" }
        }
        elseif ($item.Path -and (Test-Path -LiteralPath $item.Path)) { $startupLeft += $item.Path }
    }
    & $add 'Startup entries' ($startupLeft.Count -gt 0) 'Confirmed' $(if ($startupLeft.Count) { $startupLeft -join ', ' } else { 'none remain' })

    # AppX / provisioned registration.
    if ($app.PackageFullName) {
        $pkg = $null
        try { $pkg = Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { $_.PackageFullName -eq $app.PackageFullName } } catch { }
        & $add 'AppX package registration' ([bool]$pkg) 'Confirmed' $(if ($pkg) { 'package is still registered' } else { 'package is no longer registered' })
    }

    # Items the engine planned but did not remove (blocked, failed or left for
    # manual review) must not be reported as a clean success.
    $leftoverPlanned = @()
    foreach ($action in @($Session.State.Removed)) {
        if (-not $action.target) { continue }
        if (@('Skipped', 'Failed', 'ManualReview') -notcontains $action.status) { continue }
        if (@('File', 'Link', 'Registry', 'RegistryValue') -notcontains $action.kind) { continue }
        if (Test-Path -LiteralPath $action.target) { $leftoverPlanned += $action.target }
    }
    & $add 'Planned removal items' ($leftoverPlanned.Count -gt 0) 'Confirmed' $(if ($leftoverPlanned.Count) { ($leftoverPlanned | Select-Object -Unique) -join '; ' } else { 'every planned file and registry item was removed or quarantined' })

    $remaining = @($checks | Where-Object { $_.Exists -and $_.Severity -eq 'Confirmed' })
    $pending = @($Session.State.PendingBoot)
    $nativeFailed = ($Session.State.Native -and -not $Session.State.Native.Success -and $Session.State.Native.Attempted -and -not $Session.State.Native.Skipped)

    if ($remaining.Count -eq 0 -and $pending.Count -eq 0) { $status = 'SuccessfullyRemoved' }
    elseif ($remaining.Count -eq 0 -and $pending.Count -gt 0) { $status = 'PendingReboot' }
    elseif ($nativeFailed -and ($registration.Count -gt 0)) { $status = 'FailedNativeUninstall' }
    elseif ($remaining.Count -gt 0) { $status = 'PartiallyRemoved' }
    else { $status = 'ManualReview' }

    $score = if ($checks.Count -eq 0) { 0 } else { [int](100 * ($checks.Count - $remaining.Count) / $checks.Count) }
    if ($status -ne 'SuccessfullyRemoved') { $score = [Math]::Min($score, 99) }

    $verification = [pscustomobject]@{
        Status          = $status
        Score           = $score
        Checks          = $checks.ToArray()
        Remaining       = $remaining
        PendingReboot   = $pending
        NativeFailed    = [bool]$nativeFailed
        ManualReview    = @($Plan.ManualReview | Where-Object { $_.Status -notin @('Removed', 'Quarantined') })
        Completed       = (Get-Date)
    }
    $Session.State.Verification = $verification
    $Session.Audit.verification = [ordered]@{
        status        = $status
        score         = $score
        checks        = $checks.ToArray()
        pendingReboot = $pending
        nativeFailed  = [bool]$nativeFailed
    }
    return $verification
}

# -------------------------------------------------------------------------------
# Reports / manifest / restore
# -------------------------------------------------------------------------------

function ConvertTo-AUMarkdownCell {
    param([AllowNull()][string]$Text)
    if ($null -eq $Text) { return '' }
    return ($Text -replace '\|', '\|' -replace "`r?`n", ' ')
}

function Write-AURestoreScript {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Session)
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('# N13 App Uninstaller - generated restore script') | Out-Null
    $lines.Add(('# Session : {0}' -f $Session.Id)) | Out-Null
    $lines.Add(('# App     : {0}' -f $Session.Application.Name)) | Out-Null
    $lines.Add('# Run this script to move quarantined files back and re-import registry backups.') | Out-Null
    $lines.Add('# Permanent deletions cannot be restored by this script.') | Out-Null
    $lines.Add('$ErrorActionPreference = ''Stop''') | Out-Null
    $lines.Add('$here = Split-Path -Parent $MyInvocation.MyCommand.Path') | Out-Null
    $lines.Add('') | Out-Null
    $moves = @($Session.State.FileMoves | Where-Object { $_.Status -eq 'Quarantined' })
    if ($moves.Count -gt 0) {
        $lines.Add('$files = @(') | Out-Null
        foreach ($move in $moves) {
            $from = $move.Destination -replace "'", "''"
            $to = $move.Original -replace "'", "''"
            $lines.Add(("  @{{ From = '{0}'; To = '{1}' }}" -f $from, $to)) | Out-Null
        }
        $lines.Add(')') | Out-Null
        $lines.Add('foreach ($file in $files) {') | Out-Null
        $lines.Add('    if (-not (Test-Path -LiteralPath $file.From)) { Write-Warning "Missing quarantine item: $($file.From)"; continue }') | Out-Null
        $lines.Add('    $parent = [System.IO.Path]::GetDirectoryName($file.To)') | Out-Null
        $lines.Add('    if ($parent -and -not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }') | Out-Null
        $lines.Add('    Move-Item -LiteralPath $file.From -Destination $file.To -Force') | Out-Null
        $lines.Add('    Write-Host "Restored: $($file.To)"') | Out-Null
        $lines.Add('}') | Out-Null
        $lines.Add('') | Out-Null
    }
    $exports = @($Session.State.RegistryExports.Values | Where-Object { $_.Success -and (Test-Path -LiteralPath $_.Path) })
    if ($exports.Count -gt 0) {
        $lines.Add('$registryBackups = @(') | Out-Null
        foreach ($export in $exports) {
            $p = $export.Path -replace "'", "''"
            $lines.Add(("  '{0}'" -f $p)) | Out-Null
        }
        $lines.Add(')') | Out-Null
        $lines.Add('foreach ($backup in $registryBackups) {') | Out-Null
        $lines.Add('    if (Test-Path -LiteralPath $backup) { & reg.exe import $backup | Out-Null; Write-Host "Imported: $backup" }') | Out-Null
        $lines.Add('}') | Out-Null
    }
    $path = Join-Path $Session.Root 'restore.ps1'
    Set-Content -LiteralPath $path -Value $lines -Encoding utf8 -Force
    return $path
}

function Write-AUReports {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Session,
        [object]$Plan,
        [object]$Verification
    )
    $app = $Session.Application
    $session.Audit.application = [ordered]@{
        id              = $app.ID
        name            = $app.Name
        version         = $app.Version
        publisher       = $app.Publisher
        installLocation = $app.InstallLocation
        installType     = $app.InstallType
        architecture    = $app.Architecture
        productCode     = $app.ProductCode
        packageFullName = $app.PackageFullName
        wingetId        = $app.WingetId
        confidence      = $app.Confidence
        sources         = $app.Sources
    }
    if ($Plan) {
        $Session.Audit.plan = [ordered]@{
            mode          = $Plan.Mode
            installRoots  = $Plan.InstallRoots
            fileItems     = @($Plan.Files | ForEach-Object { [ordered]@{ path = $_.Path; category = $_.Category; action = $_.Action; confidence = $_.Confidence; reason = $_.Reason; size = $_.SizeBytes } })
            registryItems = @($Plan.Registry | ForEach-Object { [ordered]@{ key = $_.Key; category = $_.Category; action = $_.Action; confidence = $_.Confidence; reason = $_.Reason } })
            services      = @($Plan.Services | ForEach-Object { [ordered]@{ name = $_.Name; reason = $_.Reason } })
            tasks         = @($Plan.Tasks | ForEach-Object { [ordered]@{ name = $_.Name; reason = $_.Reason } })
            startup       = @($Plan.Startup | ForEach-Object { [ordered]@{ key = $_.Key; name = $_.Name; path = $_.Path } })
            environment   = @($Plan.Environment | ForEach-Object { [ordered]@{ key = $_.Key; name = $_.Name } })
            firewall      = @($Plan.Firewall | ForEach-Object { [ordered]@{ name = $_.Name; program = $_.Data.Program } })
            manualReview  = @($Plan.ManualReview | ForEach-Object { [ordered]@{ path = $_.Path; key = $_.Key; name = $_.Name; reason = $_.Reason } })
            protected     = @($Plan.Protected | ForEach-Object { [ordered]@{ path = $_.Path; key = $_.Key; reason = $_.Reason } })
            warnings      = @($Plan.Warnings)
        }
    }
    if ($Verification) {
        $Session.Audit.verification = [ordered]@{
            status        = $Verification.Status
            score         = $Verification.Score
            checks        = $Verification.Checks
            pendingReboot = $Verification.PendingReboot
            nativeFailed  = $Verification.NativeFailed
        }
    }
    $Session.Audit.skipped = @($Session.State.Skipped)
    $Session.Audit.failures = @($Session.State.Failed)
    $Session.Audit.pendingReboot = @($Session.State.PendingBoot)
    $Session.Audit.warnings = @($Session.State.Warnings)
    $Session.Audit.completed = (Get-Date).ToString('o')

    $auditPath = Join-Path $Session.Root 'audit.json'
    $manifestPath = Join-Path $Session.Root 'manifest.json'
    $planPath = Join-Path $Session.Root 'plan.json'
    $reportPath = Join-Path $Session.Root 'report.md'

    $Session.Audit | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $auditPath -Encoding utf8 -Force

    $manifest = [ordered]@{
        sessionId       = $Session.Id
        application     = $app.Name
        started         = $Session.Started.ToString('o')
        completed       = (Get-Date).ToString('o')
        mode            = $Session.Mode
        auditRoot       = $Session.Root
        quarantineRoot  = $Session.QuarantineDir
        registryBackups = @($Session.State.RegistryExports.Values | ForEach-Object { $_.Path })
        fileMoves       = $Session.State.FileMoves
        actions         = $Session.State.Removed
        skipped         = $Session.State.Skipped
        failures        = $Session.State.Failed
        pendingReboot   = $Session.State.PendingBoot
        verify          = if ($Verification) { [ordered]@{ status = $Verification.Status; score = $Verification.Score } } else { $null }
        restoreScript   = (Join-Path $Session.Root 'restore.ps1')
    }
    $manifest | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $manifestPath -Encoding utf8 -Force

    if ($Plan) { $Plan | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $planPath -Encoding utf8 -Force }
    $restorePath = Write-AURestoreScript -Session $Session

    if ($Plan -and (Get-AUConfig -Name 'GenerateMarkdownReport')) {
        $md = [System.Text.StringBuilder]::new()
        $null = $md.AppendLine("# Application Removal Report")
        $null = $md.AppendLine('')
        $null = $md.AppendLine(('- **Application:** {0}' -f $app.Name))
        $null = $md.AppendLine(('- **Publisher:** {0}' -f $app.Publisher))
        $null = $md.AppendLine(('- **Version:** {0}' -f $app.Version))
        $null = $md.AppendLine(('- **Install type:** {0}' -f $app.InstallType))
        $null = $md.AppendLine(('- **Session:** `{0}`' -f $Session.Id))
        $null = $md.AppendLine(('- **Started:** {0}' -f $Session.Started.ToString('yyyy-MM-dd HH:mm:ss')))
        $null = $md.AppendLine(('- **Mode:** {0}' -f $Session.Mode))
        $null = $md.AppendLine(('- **Elevated:** {0}' -f $Session.Audit.isAdministrator))
        $null = $md.AppendLine('')
        $null = $md.AppendLine('## Native uninstaller')
        $null = $md.AppendLine('')
        $null = $md.AppendLine('```')
        $null = $md.AppendLine([string]$Plan.Native.Display)
        $null = $md.AppendLine('```')
        if ($Session.State.Native) {
            $n = $Session.State.Native
            $null = $md.AppendLine('')
            $null = $md.AppendLine(('- Result: **{0}**' -f $n.Interpretation))
            $null = $md.AppendLine(('- Exit code: `{0}`' -f $n.ExitCode))
            if ($n.Error) { $null = $md.AppendLine(('- Error: {0}' -f $n.Error)) }
        }
        $null = $md.AppendLine('')
        $null = $md.AppendLine('## Verification')
        $null = $md.AppendLine('')
        if ($Verification) {
            $null = $md.AppendLine(('- Status: **{0}**' -f $Verification.Status))
            $null = $md.AppendLine(('- Verification score: {0}%' -f $Verification.Score))
            $null = $md.AppendLine('')
            $null = $md.AppendLine('| Check | Still present | Detail |')
            $null = $md.AppendLine('|---|---|---|')
            foreach ($check in $Verification.Checks) {
                $null = $md.AppendLine(('| {0} | {1} | {2} |' -f (ConvertTo-AUMarkdownCell $check.Check), $(if ($check.Exists) { 'YES' } else { 'no' }), (ConvertTo-AUMarkdownCell $check.Detail)))
            }
        }
        $null = $md.AppendLine('')
        $null = $md.AppendLine('## Removed / quarantined')
        $null = $md.AppendLine('')
        if ($Session.State.Removed.Count -gt 0) {
            $null = $md.AppendLine('| Kind | Target | Status | Reason |')
            $null = $md.AppendLine('|---|---|---|---|')
            foreach ($action in @($Session.State.Removed | Where-Object { $_.status -in @('Removed', 'Quarantined', 'PendingReboot') } | Select-Object -First 500)) {
                $null = $md.AppendLine(('| {0} | {1} | {2} | {3} |' -f (ConvertTo-AUMarkdownCell $action.kind), (ConvertTo-AUMarkdownCell $action.target), $action.status, (ConvertTo-AUMarkdownCell $action.reason)))
            }
        }
        else { $null = $md.AppendLine('_Nothing was removed._') }
        $null = $md.AppendLine('')
        $null = $md.AppendLine('## Skipped / manual review')
        $null = $md.AppendLine('')
        $skipped = @($Session.State.Skipped | Select-Object -First 300)
        if ($skipped.Count -gt 0) {
            $null = $md.AppendLine('| Kind | Target | Reason |')
            $null = $md.AppendLine('|---|---|---|')
            foreach ($action in $skipped) {
                $null = $md.AppendLine(('| {0} | {1} | {2} |' -f (ConvertTo-AUMarkdownCell $action.kind), (ConvertTo-AUMarkdownCell $action.target), (ConvertTo-AUMarkdownCell $action.reason)))
            }
        }
        else { $null = $md.AppendLine('_None._') }
        if (@($Plan.ManualReview).Count -gt 0) {
            $null = $md.AppendLine('')
            $null = $md.AppendLine('### Uncertain items (not auto-removed)')
            foreach ($item in @($Plan.ManualReview | Select-Object -First 100)) {
                $label = if ($item.Path) { $item.Path } elseif ($item.Key) { $item.Key } else { $item.Name }
                $null = $md.AppendLine(('- `{0}` - {1}' -f $label, $item.Reason))
            }
        }
        $null = $md.AppendLine('')
        $null = $md.AppendLine('## Rollback')
        $null = $md.AppendLine('')
        $null = $md.AppendLine(('- Restore script: `{0}`' -f $restorePath))
        $null = $md.AppendLine(('- Registry backups: `{0}`' -f $Session.RegistryDir))
        $null = $md.AppendLine(('- Quarantine: `{0}`' -f $Session.QuarantineDir))
        $null = $md.AppendLine('')
        $null = $md.AppendLine('> Permanent deletions of temporary/cache items cannot be restored.')
        $null = $md.AppendLine('')
        $null = $md.AppendLine('## Safety notes')
        $null = $md.AppendLine('')
        $null = $md.AppendLine('- Shared components, Windows servicing files and personal user data are excluded by design.')
        $null = $md.AppendLine('- Items that could not be verified are left for manual review instead of being deleted.')
        Set-Content -LiteralPath $reportPath -Value $md.ToString() -Encoding utf8 -Force
    }

    return [pscustomobject]@{
        Audit     = $auditPath
        Manifest  = $manifestPath
        Plan      = if ($Plan) { $planPath } else { $null }
        Report    = $reportPath
        Restore   = $restorePath
        Session   = $Session.Root
    }
}

function Restore-AURemoval {
    <#
    .SYNOPSIS
        Restores quarantined files and registry backups from a removal session.
    .EXAMPLE
        Restore-AURemoval -SessionPath "$HOME\Documents\PowerShell\UninstallAudit\<session-id>"
        Restore-AURemoval -Last -WhatIf
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [string]$SessionPath,
        [switch]$Last
    )
    if ($Last -or -not $SessionPath) {
        $root = Get-AUState
        $auditRoot = $root.AuditRoot
        if (-not (Test-Path -LiteralPath $auditRoot)) { throw 'No audit directory exists.' }
        $latest = Get-ChildItem -LiteralPath $auditRoot -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'manifest.json') } |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if (-not $latest) { throw 'No removal sessions with a manifest were found.' }
        $SessionPath = $latest.FullName
    }
    if (-not (Test-Path -LiteralPath $SessionPath)) { throw "Session not found: $SessionPath" }
    $manifestFile = Join-Path $SessionPath 'manifest.json'
    if (-not (Test-Path -LiteralPath $manifestFile)) { throw "manifest.json not found in $SessionPath" }
    $manifest = Get-Content -LiteralPath $manifestFile -Raw | ConvertFrom-Json

    $restoredFiles = 0
    foreach ($move in @($manifest.fileMoves)) {
        if ($move.Status -ne 'Quarantined') { continue }
        if (-not (Test-Path -LiteralPath $move.Destination)) { Write-Warning "Missing quarantine item: $($move.Destination)"; continue }
        if ($PSCmdlet.ShouldProcess($move.Original, 'Restore file from quarantine')) {
            # A trailing separator makes Move-Item nest the restored folder
            # inside the target instead of recreating the original path.
            $original = ([string]$move.Original).TrimEnd('\', '/')
            if ($original -match '^[A-Za-z]:$') { $original += '\' }
            $parent = Get-AUParentPath -Path $original
            if ($parent -and -not (Test-Path -LiteralPath $parent)) { $null = New-Item -ItemType Directory -Path $parent -Force }
            Move-Item -LiteralPath $move.Destination -Destination $original -Force
            $restoredFiles++
        }
    }
    $imported = 0
    foreach ($backup in @($manifest.registryBackups)) {
        if (-not $backup -or -not (Test-Path -LiteralPath $backup)) { continue }
        if ($PSCmdlet.ShouldProcess($backup, 'Import registry backup')) {
            $proc = Invoke-AUProcess -FilePath (Join-Path $env:SystemRoot 'System32\reg.exe') -Arguments ('import "{0}"' -f $backup) -TimeoutSeconds 120 -NoWindow
            if ($proc.ExitCode -eq 0) { $imported++ } else { Write-Warning "Registry import failed: $backup" }
        }
    }
    return [pscustomobject]@{ Session = $SessionPath; FilesRestored = $restoredFiles; RegistryImports = $imported }
}

# -------------------------------------------------------------------------------
# Main orchestration
# -------------------------------------------------------------------------------

function Invoke-AUDeepRemoval {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$App,
        [ValidateSet('Standard', 'Deep', 'ResidualOnly', 'Plan')][string]$Mode = 'Deep',
        [object]$Plan,
        [switch]$Force,
        [switch]$DryRun,
        [switch]$SkipNative,
        [switch]$NoRestorePoint,
        [switch]$AllowDriverRemoval,
        [switch]$AllowUntrustedUninstaller,
        [switch]$AllowScriptUninstaller,
        [switch]$AllowProvisionedRemoval,
        [switch]$IncludeAllUsers,
        [switch]$PermanentDelete,
        [int]$TimeoutMinutes = 30
    )
    if (-not $Plan) {
        $Plan = New-AURemovalPlan -App $App -Mode $Mode -IncludeAllUsers:$IncludeAllUsers
    }

    if ($DryRun -or $Mode -eq 'Plan') {
        Show-AURemovalPlan -Plan $Plan
        Write-AUConsole '  DRY RUN: no changes were made.' -Level Ok
        if ($App.IsProtected) { Write-AUConsole '  This application is protected and cannot be removed by the engine.' -Level Warn }
        return [pscustomobject]@{ DryRun = $true; Plan = $Plan; Session = $null; Verification = $null; Reports = $null }
    }

    if ($App.IsProtected) {
        Write-AUConsole ('  BLOCKED: {0} matches a protected system/shared-component pattern.' -f $App.Name) -Level Error
        Write-AUConsole '  Use Windows Settings / the official uninstaller for system components.' -Level Warn
        return [pscustomobject]@{ Blocked = $true; Plan = $Plan; Session = $null; Verification = $null; Reports = $null }
    }
    if (-not (Test-AUAdministrator)) {
        throw 'Administrator rights are required for deep removal. Run: sudo rmapp <app> (or start an elevated PowerShell).'
    }

    $session = New-AUSession -Application $App -Mode $Mode
    $session.Audit.plan = [ordered]@{ mode = $Plan.Mode; summary = 'planned before execution' }
    Show-AURemovalPlan -Plan $Plan

    Write-AUConsole '  Removal plan shown above. Nothing has been changed yet.' -Level Warn
    if (-not (Request-AUYesNo -Question '  Start this removal?' -Force:$Force)) {
        Write-AUConsole '  Cancelled. No changes were made.' -Level Warn
        return [pscustomobject]@{ Cancelled = $true; Plan = $Plan; Session = $session; Verification = $null; Reports = $null }
    }

    $restore = New-AURestorePointSafe -Session $session -Skip:$NoRestorePoint
    if ($restore.Created) { Write-AUConsole '  System restore point created.' -Level Ok }

    $procedure = [ordered]@{}
    $cancelled = $false

    # Stage B (pre-uninstall): close verified processes so the uninstaller can run.
    $stopResult = Stop-AUOwnedProcesses -Plan $Plan -Session $session -Force:$Force
    if ($stopResult.Cancelled) { $cancelled = $true }

    # Stage A: native uninstall.
    $nativeResult = $null
    if (-not $cancelled -and -not $SkipNative) {
        $nativeResult = Invoke-AUNativeUninstall -Plan $Plan -Session $session -Force:$Force `
            -AllowUntrustedUninstaller:$AllowUntrustedUninstaller -AllowScriptUninstaller:$AllowScriptUninstaller `
            -AllowProvisionedRemoval:$AllowProvisionedRemoval -TimeoutMinutes $TimeoutMinutes
    }
    else {
        Write-AUConsole '  Native uninstall skipped by request or cancellation.' -Level Warn
    }
    $procedure['native'] = $nativeResult

    # Stage B/F: independent residual scan after the native uninstaller.
    $scanMode = if ($Mode -eq 'Standard') { 'Standard' } else { 'ResidualOnly' }
    Write-AUConsole ''
    Write-AUConsole '  Scanning for residual files, registry entries and components...' -Level Step
    Get-AUProcessSnapshot -Refresh | Out-Null
    $residualPlan = New-AURemovalPlan -App $App -Mode $scanMode -IncludeAllUsers:$IncludeAllUsers
    $residualPlan.Native = $Plan.Native

    if (-not $cancelled) {
        $leftoverProcesses = @($residualPlan.Processes | Where-Object { $_.IsOwned })
        if ($leftoverProcesses.Count -gt 0) {
            $stopResult2 = Stop-AUOwnedProcesses -Plan $residualPlan -Session $session -Force:$Force
            if ($stopResult2.Cancelled) { $cancelled = $true }
        }
    }

    if (-not $cancelled) {
        $registryItems = @($residualPlan.Registry)
        $stage = Invoke-AURemovalStage -Items $registryItems -Kind 'Registry' -Session $session -Force:$Force
        if ($stage.Cancelled) { $cancelled = $true }
        $procedure['registry'] = $stage

        if (-not $cancelled) {
            $stage = Invoke-AURemovalStage -Items @($residualPlan.Services) -Kind 'Services' -Session $session -Force:$Force
            if ($stage.Cancelled) { $cancelled = $true }
            $procedure['services'] = $stage
        }
        if (-not $cancelled) {
            $stage = Invoke-AURemovalStage -Items @($residualPlan.Tasks) -Kind 'Tasks' -Session $session -Force:$Force
            if ($stage.Cancelled) { $cancelled = $true }
            $procedure['tasks'] = $stage
        }
        if (-not $cancelled) {
            $stage = Invoke-AURemovalStage -Items @($residualPlan.Startup) -Kind 'Startup' -Session $session -Force:$Force
            if ($stage.Cancelled) { $cancelled = $true }
            $procedure['startup'] = $stage
        }
        if (-not $cancelled) {
            $stage = Invoke-AURemovalStage -Items @($residualPlan.Environment) -Kind 'Environment' -Session $session -Force:$Force
            if ($stage.Cancelled) { $cancelled = $true }
            $procedure['environment'] = $stage
        }
        if (-not $cancelled) {
            $stage = Invoke-AURemovalStage -Items @($residualPlan.Firewall) -Kind 'Firewall' -Session $session -Force:$Force
            if ($stage.Cancelled) { $cancelled = $true }
            $procedure['firewall'] = $stage
        }
        if (-not $cancelled) {
            $stage = Invoke-AURemovalStage -Items @($residualPlan.Files) -Kind 'Files' -Session $session -Force:$Force -PermanentDelete:$PermanentDelete
            if ($stage.Cancelled) { $cancelled = $true }
            $procedure['files'] = $stage
        }
        if (-not $cancelled -and $AllowDriverRemoval) {
            $stage = Invoke-AURemovalStage -Items @($residualPlan.Drivers) -Kind 'Drivers' -Session $session -Force:$Force -AllowDriverRemoval
            if ($stage.Cancelled) { $cancelled = $true }
            $procedure['drivers'] = $stage
        }
        elseif (@($residualPlan.Drivers).Count -gt 0) {
            Write-AUConsole ('  {0} driver(s) were detected but NOT removed (use -AllowDriverRemoval).' -f @($residualPlan.Drivers).Count) -Level Warn
            foreach ($driver in $residualPlan.Drivers) {
                Add-AUSessionAction -Session $session -Kind 'Driver' -Target $driver.Name -Status 'ManualReview' -Reason 'driver removal not authorized'
            }
        }
    }

    $verification = Test-AURemovalVerification -Plan $residualPlan -Session $session
    $reports = Write-AUReports -Session $session -Plan $residualPlan -Verification $verification

    Write-AUConsole ''
    Write-AUConsole '  Result' -Level Title
    Write-AUConsole ('    Status : {0}' -f $verification.Status) -Level $(if ($verification.Status -eq 'SuccessfullyRemoved') { 'Ok' } else { 'Warn' })
    Write-AUConsole ('    Score  : {0}%' -f $verification.Score)
    foreach ($check in $verification.Checks) {
        if ($check.Exists) { Write-AUConsole ('    still present: {0} ({1})' -f $check.Check, $check.Detail) -Level Warn }
    }
    if ($verification.PendingReboot.Count -gt 0) {
        Write-AUConsole ('    {0} item(s) are pending a reboot.' -f $verification.PendingReboot.Count) -Level Warn
    }
    if ($verification.ManualReview.Count -gt 0) {
        Write-AUConsole ('    {0} uncertain item(s) were left for manual review.' -f $verification.ManualReview.Count) -Level Warn
    }
    Write-AUConsole ''
    Write-AUConsole ('    Report   : {0}' -f $reports.Report)
    Write-AUConsole ('    Audit    : {0}' -f $reports.Audit)
    Write-AUConsole ('    Manifest : {0}' -f $reports.Manifest)
    Write-AUConsole ('    Restore  : {0}' -f $reports.Restore)
    Write-AUConsole ''

    return [pscustomobject]@{
        Cancelled    = $cancelled
        Session      = $session
        Plan         = $residualPlan
        Native       = $nativeResult
        Procedure    = $procedure
        Verification = $verification
        Reports      = $reports
    }
}
