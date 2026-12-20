# ═══════════════════════════════════════════════════════════════════════════════
# 💻 System Information
# ═══════════════════════════════════════════════════════════════════════════════

function which {
    <#
    .SYNOPSIS
        Resolve an alias, function, cmdlet, script or application and show where it comes from.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)][string]$command)

    $result = Get-Command -Name $command -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $result) {
        Write-Host "✗ Command not found: $command" -ForegroundColor Red
        return $null
    }

    switch ($result.CommandType.ToString()) {
        'Application' {
            $out = if ($result.Source) { $result.Source } else { $result.Path }
            Write-Host $out -ForegroundColor Green
            return $out
        }
        'ExternalScript' {
            $out = $result.Source
            Write-Host $out -ForegroundColor Green
            return $out
        }
        'Alias' {
            $resolved = $result.ResolvedCommand
            $target = if ($resolved -and $resolved.Source) { $resolved.Source } else { $result.Definition }
            $out = "{0} -> {1} (alias)" -f $result.Name, $result.Definition
            Write-Host $out -ForegroundColor Cyan
            return $result.Definition
        }
        'Function' {
            $src = $result.Source
            if ($src) { $out = "{0} (function, {1})" -f $result.Name, $src }
            else { $out = "{0} (function, global)" -f $result.Name }
            Write-Host $out -ForegroundColor Yellow
            return $out
        }
        'Cmdlet' {
            $out = "{0} (cmdlet, {1})" -f $result.Name, $result.Source
            Write-Host $out -ForegroundColor Magenta
            return $out
        }
        'Filter' {
            $out = "{0} (filter, {1})" -f $result.Name, $result.Source
            Write-Host $out -ForegroundColor Yellow
            return $out
        }
        default {
            $out = if ($result.Source) { $result.Source } else { $result.Name }
            Write-Host $out -ForegroundColor Green
            return $out
        }
    }
}

# Pure helper: interprets Win32_ComputerSystem.BootupState.
function Test-N13SafeModeBootupState {
    [CmdletBinding()]
    param([AllowNull()][AllowEmptyString()][string]$BootupState)
    if ([string]::IsNullOrWhiteSpace($BootupState)) { return $false }
    return [bool]($BootupState -match '(?i)Fail-safe')
}

# Reads the current Safe Mode state. BootupState reports the running mode
# ("Fail-safe boot" / "Fail-safe with network boot"); bcdedit reports whether a
# safeboot flag is configured (may be unavailable without elevation).
function Get-N13SafeModeState {
    [CmdletBinding()]
    param()
    $state = [pscustomobject]@{
        BootedInSafeMode      = $false
        ConfiguredSafeBoot    = $false
        BootupState           = $null
        BcdAvailable          = $false
        Error                 = $null
    }
    try {
        $cs = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
        $state.BootupState = [string]$cs.BootupState
        $state.BootedInSafeMode = Test-N13SafeModeBootupState -BootupState $state.BootupState
    }
    catch {
        $state.Error = $_.Exception.Message
    }
    try {
        $bcd = @(& bcdedit.exe /enum '{current}' 2>$null)
        if ($LASTEXITCODE -eq 0) {
            $state.BcdAvailable = $true
            if ((($bcd -join "`n") -match '(?im)^\s*safeboot\s+\S+')) { $state.ConfiguredSafeBoot = $true }
        }
    }
    catch { }
    return $state
}

function disk {
    Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Used -or $_.Free } |
    Select-Object Name,
        @{N="Used(GB)";E={[math]::Round($_.Used/1GB,2)}},
        @{N="Free(GB)";E={[math]::Round($_.Free/1GB,2)}},
        @{N="Total(GB)";E={[math]::Round(($_.Used+$_.Free)/1GB,2)}},
        @{N="Usage%";E={[math]::Round(($_.Used/($_.Used+$_.Free))*100,1)}} |
    Format-Table -AutoSize
}

function myip {
    Write-Host "Local IP:  " -NoNewline
    $localIP = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.InterfaceAlias -notlike "*Loopback*" -and $_.IPAddress -notmatch '^169\.254' }).IPAddress
    Write-Host $localIP -ForegroundColor Green
    
    try {
        $publicIP = (Invoke-RestMethod -Uri "https://api.ipify.org?format=json" -TimeoutSec 5 -ErrorAction Stop).ip
        Write-Host "Public IP: " -NoNewline
        Write-Host $publicIP -ForegroundColor Cyan
        
        $geoInfo = Invoke-RestMethod -Uri "https://ipwho.is/$publicIP" -TimeoutSec 5 -ErrorAction SilentlyContinue
        if ($geoInfo -and $geoInfo.success) {
            Write-Host "Location:  " -NoNewline
            Write-Host "$($geoInfo.city), $($geoInfo.country)" -ForegroundColor Yellow
        }
    } catch {
        Write-Host "Public IP: Unable to fetch" -ForegroundColor Red
    }
}

function sysinfo {
    $os = Get-CimInstance Win32_OperatingSystem
    $cpu = Get-CimInstance Win32_Processor
    $gpu = Get-CimInstance Win32_VideoController
    $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
    
    Write-Host "`n=== System Information ===" -ForegroundColor Cyan
    Write-Host "OS:       " -NoNewline; Write-Host "$($os.Caption) $($os.Version)" -ForegroundColor Green
    Write-Host "CPU:      " -NoNewline; Write-Host "$($cpu.Name)" -ForegroundColor Green
    Write-Host "          " -NoNewline; Write-Host "$($cpu.NumberOfCores) cores, $($cpu.NumberOfLogicalProcessors) threads" -ForegroundColor DarkGray
    Write-Host "RAM:      " -NoNewline; Write-Host "$([math]::Round($os.TotalVisibleMemorySize/1MB,2)) GB" -ForegroundColor Green
    Write-Host "GPU:      " -NoNewline; Write-Host $gpu.Name -ForegroundColor Green
    Write-Host "Disk C:\  " -NoNewline; Write-Host "$([math]::Round($disk.FreeSpace/1GB,2)) GB free of $([math]::Round($disk.Size/1GB,2)) GB" -ForegroundColor Green
    Write-Host "User:     " -NoNewline; Write-Host $env:USERNAME -ForegroundColor Green
    Write-Host "Computer: " -NoNewline; Write-Host $env:COMPUTERNAME -ForegroundColor Green
    Write-Host ""
}

function Get-N13ProcessCpuSample {
    <# Snapshot of process CPU time (seconds) and memory for delta-based utilization sampling. #>
    [CmdletBinding()]
    param()
    $sample = @{}
    foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
        try {
            $cpu = $p.CPU
            if ($null -eq $cpu) { continue }
            $startTicks = $null
            try { $startTicks = $p.StartTime.ToUniversalTime().Ticks } catch { }
            $sample[[int]$p.Id] = [pscustomobject]@{
                Id           = [int]$p.Id
                ProcessName  = [string]$p.ProcessName
                CpuSeconds   = [double]$cpu
                StartTicks   = $startTicks
                MemoryMB     = [math]::Round($p.WorkingSet64 / 1MB, 1)
            }
        }
        catch { }
    }
    return $sample
}

function Get-N13CpuUsageTable {
    <#
    .SYNOPSIS
        Pure helper: computes per-process CPU utilization (%) from two samples.
    .DESCRIPTION
        CPU% = delta CPU seconds / (elapsed seconds * logical processors) * 100.
        Processes that exited, were reused (different StartTime) or are inaccessible
        are omitted safely.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][hashtable]$Before,
        [Parameter(Mandatory)][hashtable]$After,
        [Parameter(Mandatory)][double]$ElapsedSeconds,
        [int]$LogicalProcessors = 1,
        [int]$Top = 15
    )
    if ($ElapsedSeconds -le 0) { return @() }
    $capacity = $ElapsedSeconds * [Math]::Max(1, $LogicalProcessors)
    $rows = foreach ($entry in $After.GetEnumerator()) {
        $a = $entry.Value
        $b = $Before[$entry.Key]
        if (-not $b) { continue }
        if ($b.StartTicks -and $a.StartTicks -and $b.StartTicks -ne $a.StartTicks) { continue }
        $delta = [double]$a.CpuSeconds - [double]$b.CpuSeconds
        if ($delta -lt 0) { continue }
        [pscustomobject]@{
            Id          = $a.Id
            ProcessName = $a.ProcessName
            'CPU(%)'    = [math]::Round(($delta / $capacity) * 100, 1)
            'Memory(MB)' = $a.MemoryMB
        }
    }
    return @($rows | Sort-Object -Property 'CPU(%)' -Descending | Select-Object -First $Top)
}

function top {
    <#
    .SYNOPSIS
        Show top processes by real CPU utilization measured over a sampling interval.
    .PARAMETER refresh
        Seconds between two CPU samples (default 2).
    .PARAMETER count
        Number of processes to display (default 15).
    .PARAMETER Samples
        Number of samples before exiting (default 10). Use -Continuous for the old until-Ctrl+C behavior.
    .PARAMETER Continuous
        Keep sampling until Ctrl+C (explicit opt-in; no implicit unbounded polling).
    #>
    [CmdletBinding()]
    param(
        [ValidateRange(1, 60)][int]$refresh = 2,
        [ValidateRange(1, 200)][int]$count = 15,
        [ValidateRange(1, 10000)][int]$Samples = 10,
        [switch]$Continuous
    )

    $cpuCount = [Math]::Max(1, [Environment]::ProcessorCount)
    $sampleNumber = 0
    try {
        while ($Continuous -or $sampleNumber -lt $Samples) {
            $sampleNumber++
            $before = Get-N13ProcessCpuSample
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            Start-Sleep -Seconds $refresh
            $sw.Stop()
            $after = Get-N13ProcessCpuSample
            $rows = @(Get-N13CpuUsageTable -Before $before -After $after -ElapsedSeconds $sw.Elapsed.TotalSeconds -LogicalProcessors $cpuCount -Top $count)

            Clear-Host
            Write-Host ("=== Top Processes by CPU (sample {0}{1}, {2}s window, {3} logical CPUs) ===" -f $sampleNumber, $(if ($Continuous) { '' } else { "/$Samples" }), $refresh, $cpuCount) -ForegroundColor Cyan
            $rows | Format-Table Id, ProcessName, 'CPU(%)', 'Memory(MB)' -AutoSize | Out-Host
            if (-not $Continuous -and $sampleNumber -ge $Samples) { break }
        }
    }
    catch {
        Write-Host "`nExited top view" -ForegroundColor Yellow
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
# ⚙️ Process Management
# ═══════════════════════════════════════════════════════════════════════════════

function pkill {
    <#
    .SYNOPSIS
        Stop processes by exact name after confirmation (never wildcards, never the current shell or core OS processes).
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param([Parameter(Mandatory, Position = 0)][ValidateNotNullOrEmpty()][string]$processName)

    if ([System.Management.Automation.WildcardPattern]::ContainsWildcardCharacters($processName)) {
        Write-Error "Wildcards are not allowed for pkill; pass an exact process name."
        return
    }
    $protected = @('System', 'Idle', 'Registry', 'smss', 'csrss', 'wininit', 'winlogon', 'services', 'lsass', 'lsaiso',
                   'svchost', 'fontdrvhost', 'dwm', 'explorer', 'sihost', 'ctfmon', 'conhost', 'MsMpEng', 'SecurityHealthService')
    $processes = @(Get-Process -Name $processName -ErrorAction SilentlyContinue | Where-Object {
            $_.Id -ne $PID -and $protected -notcontains $_.ProcessName
        })
    if ($processes.Count -eq 0) {
        Write-Host "✗ No killable process found matching: $processName" -ForegroundColor Red
        return
    }
    $targets = ($processes | ForEach-Object { "{0} ({1})" -f $_.ProcessName, $_.Id }) -join ', '
    if ($PSCmdlet.ShouldProcess($targets, 'Stop-Process -Force')) {
        $processes | Stop-Process -Force
        Write-Host "✓ Killed $($processes.Count) process(es): $targets" -ForegroundColor Green
    }
}

function plist {
    param([string]$processName = "*")
    
    Get-Process -Name $processName -ErrorAction SilentlyContinue |
    Select-Object Id, ProcessName,
        @{N="CPU(s)";E={[math]::Round($_.CPU,2)}},
        @{N="Memory(MB)";E={[math]::Round($_.WorkingSet64/1MB,2)}},
        StartTime |
    Sort-Object -Property "Memory(MB)" -Descending |
    Format-Table -AutoSize
}

function pinfo {
    param([Parameter(Mandatory)][string]$processName)
    
    $process = Get-Process -Name $processName -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($process) {
        $process | Format-List *
    } else {
        Write-Host "✗ Process not found: $processName" -ForegroundColor Red
    }
}
function drive {
    param(
        [Parameter(Mandatory, Position=0)]
        [string]$Letter
    )

    # حذف دو نقطه احتمالی (C: یا C)
    $driveLetter = $Letter.TrimEnd(':')
    $drive = Get-PSDrive -Name $driveLetter -PSProvider FileSystem -ErrorAction SilentlyContinue

    if (-not $drive) {
        Write-Host "✗ Drive '$driveLetter' not found." -ForegroundColor Red
        return
    }

    # جمع کل فضا (Used + Free)
    $total = $drive.Used + $drive.Free
    if ($total -eq 0) {
        Write-Host "⚠ Drive '$driveLetter' has no measurable size." -ForegroundColor Yellow
        return
    }

    $usedPct = ($drive.Used / $total) * 100
    $freePct = 100 - $usedPct

    Write-Host "`n💾 Drive ${driveLetter}:" -ForegroundColor Cyan
    Write-Host "   Total : $([math]::Round($total/1GB,2)) GB" -ForegroundColor White
    Write-Host "   Used  : $([math]::Round($drive.Used/1GB,2)) GB" -ForegroundColor $(if ($usedPct -gt 85) {"Red"} else {"Green"})
    Write-Host "   Free  : $([math]::Round($drive.Free/1GB,2)) GB" -ForegroundColor $(if ($freePct -lt 15) {"Red"} elseif ($freePct -lt 30) {"Yellow"} else {"Green"})
    Write-Host "   Used %: $([math]::Round($usedPct,1))%" -ForegroundColor $(if ($usedPct -gt 85) {"Red"} else {"White"})
    Write-Host "   Free %: $([math]::Round($freePct,1))%" -ForegroundColor $(if ($freePct -lt 15) {"Red"} elseif ($freePct -lt 30) {"Yellow"} else {"Green"})
    Write-Host ""
}

# ═══════════════════════════════════════════════════════════════════════════════
# 🔁 Safe Mode - Restart to/from Safe Mode (s -on, s -off)
# ═══════════════════════════════════════════════════════════════════════════════

function s {
    <#
    .SYNOPSIS
        Restart into Safe Mode or back to normal mode.
    .DESCRIPTION
        s -on  : Sets the safeboot flag (bcdedit) and restarts -> next boot is Safe Mode.
        s -off : Clears the safeboot flag and restarts (run while in Safe Mode) -> next boot is normal.
        Requires Administrator rights; if the session is not elevated, a UAC prompt is raised first.
    .EXAMPLE
        s -on
        s -off
    #>
    param(
        [switch]$on,  # Restart into Safe Mode
        [switch]$off  # Restart back to normal mode
    )

    # ── Validate arguments (exactly one of -on / -off) ──
    if ($on -and $off) {
        Write-Host "✗ Use either -on or -off, not both." -ForegroundColor Red
        return
    }
    if (-not $on -and -not $off) {
        Write-Host "✗ Usage: s -on  (restart into Safe Mode)  |  s -off  (restart to normal)" -ForegroundColor Red
        return
    }
    $mode = if ($on) { 'on' } else { 'off' }

    $isAdmin = (New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

    $safeState = Get-N13SafeModeState
    $inSafeMode = [bool]$safeState.BootedInSafeMode

    # ── Guard rails ──
    if ($mode -eq 'on' -and $inSafeMode) {
        Write-Host "⚠ Already booted in Safe Mode - use 's -off' to return to normal." -ForegroundColor Yellow
        return
    }
    if ($mode -eq 'off' -and -not $inSafeMode) {
        Write-Host "⚠ Not in Safe Mode - nothing to disable." -ForegroundColor Yellow
        return
    }

    # ── Elevate if needed (UAC prompt) ──
    if (-not $isAdmin) {
        Write-Host "🔐 Administrator rights required - raising UAC prompt..." -ForegroundColor Cyan

        # Re-source the module that defines s inside the elevated process, then re-run it.
        $srcFile = $MyInvocation.MyCommand.ScriptBlock.File
        if (-not $srcFile) { $srcFile = $PROFILE }
        $inner = ". '$srcFile' ; s -$mode"

        $psName = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }
        $psExe = Join-Path $PSHOME $psName
        $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($inner))

        try {
            Start-Process -FilePath $psExe -Verb RunAs -ArgumentList '-NoExit', '-EncodedCommand', $encoded -ErrorAction Stop
        } catch {
            Write-Host "✗ Elevation was declined or failed - nothing was changed." -ForegroundColor Red
        }
        return
    }

    # ── Apply boot flag (elevated session) ──
    if ($mode -eq 'on') {
        $result = bcdedit /set '{current}' safeboot minimal 2>&1
    } else {
        $result = bcdedit /deletevalue '{current}' safeboot 2>&1
    }
    $exitCode = $LASTEXITCODE

    if ($exitCode -ne 0) {
        Write-Host "✗ bcdedit failed (exit code $exitCode) - restart aborted." -ForegroundColor Red
        $result | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkGray }
        return
    }

    # ── Restart ──
    if ($mode -eq 'on') {
        Write-Host "✓ Safe Mode enabled. Restarting in 5 seconds (Ctrl+C to cancel)..." -ForegroundColor Green
    } else {
        Write-Host "✓ Safe Mode disabled. Restarting in 5 seconds (Ctrl+C to cancel)..." -ForegroundColor Green
    }
    Start-Sleep 5
    shutdown /r /t 0
}