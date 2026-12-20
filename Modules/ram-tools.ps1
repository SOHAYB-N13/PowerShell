# ═══════════════════════════════════════════════════════════════════════════════
# 🧠 RAM information and safe memory housekeeping
# ═══════════════════════════════════════════════════════════════════════════════

function Get-N13MemorySnapshotMB {
    [CmdletBinding()]
    param()
    $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
    $totalMB = [math]::Round($os.TotalVisibleMemorySize / 1KB, 1)
    $freeMB = [math]::Round($os.FreePhysicalMemory / 1KB, 1)
    return [pscustomobject]@{
        TotalMB = [double]$totalMB
        FreeMB  = [double]$freeMB
        UsedMB  = [double]($totalMB - $freeMB)
        UsedPct = if ($totalMB -gt 0) { [math]::Round((($totalMB - $freeMB) / $totalMB) * 100, 1) } else { 0 }
    }
}

function raminfo {
    <#
    .SYNOPSIS
        Show physical memory usage.
    .EXAMPLE
        raminfo
    #>
    [CmdletBinding()]
    param()
    $snap = Get-N13MemorySnapshotMB
    Write-Host "`n🧠 RAM Information" -ForegroundColor Cyan
    Write-Host ("   Total     : {0} MB ({1} GB)" -f $snap.TotalMB, [math]::Round($snap.TotalMB / 1024, 2)) -ForegroundColor White
    Write-Host ("   Used      : {0} MB ({1} GB, {2}%)" -f $snap.UsedMB, [math]::Round($snap.UsedMB / 1024, 2), $snap.UsedPct) -ForegroundColor $(if ($snap.UsedPct -gt 85) { "Red" } else { "Green" })
    Write-Host ("   Free      : {0} MB ({1} GB)" -f $snap.FreeMB, [math]::Round($snap.FreeMB / 1024, 2)) -ForegroundColor $(if ($snap.FreeMB -lt 2048) { "Red" } elseif ($snap.FreeMB -lt 4096) { "Yellow" } else { "Green" })

    try {
        $mem = Get-Counter '\Memory\Available MBytes', '\Memory\Cache Bytes', '\Memory\Standby Cache Core Bytes' -ErrorAction SilentlyContinue
        if ($mem -and $mem.CounterSamples.Count -ge 1) {
            $availableMB = [double]$mem.CounterSamples[0].CookedValue
            Write-Host ("   Available : {0} MB" -f [math]::Round($availableMB, 1)) -ForegroundColor DarkGray
            if ($mem.CounterSamples.Count -ge 3) {
                $cacheMB = [double]$mem.CounterSamples[1].CookedValue / 1MB
                $standbyMB = [double]$mem.CounterSamples[2].CookedValue / 1MB
                Write-Host ("   Cached    : {0} MB  (Standby: {1} MB)" -f [math]::Round($cacheMB, 1), [math]::Round($standbyMB, 1)) -ForegroundColor DarkGray
            }
        }
    }
    catch { }
    Write-Host ""
}

function ramcl {
    <#
    .SYNOPSIS
        Ask the .NET garbage collector to run and report the measured free-memory change.
    .DESCRIPTION
        Safe replacement for the previous "RAM optimizer". It no longer calls
        undocumented kernel APIs (SetSystemFileCacheSize) and no longer trims the
        working sets of every background process. Only managed garbage collection
        and the current PowerShell process's own working set are involved; the
        change is reported in MB. Administrator rights are not required.
    .EXAMPLE
        ramcl
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Low')]
    param()

    $before = Get-N13MemorySnapshotMB
    if (-not $PSCmdlet.ShouldProcess('PowerShell/.NET managed heap', 'Run garbage collection (safe) and report memory in MB')) {
        return [pscustomobject]@{ BeforeFreeMB = $before.FreeMB; AfterFreeMB = $null; FreedMB = $null }
    }

    [System.GC]::Collect()
    [System.GC]::WaitForPendingFinalizers()
    [System.GC]::Collect()

    $after = Get-N13MemorySnapshotMB
    $freed = [math]::Round($after.FreeMB - $before.FreeMB, 1)

    Write-Host "`n🧠 Managed memory housekeeping (safe mode)" -ForegroundColor Cyan
    Write-Host ("   Free before : {0} MB" -f $before.FreeMB) -ForegroundColor DarkGray
    Write-Host ("   Free after  : {0} MB" -f $after.FreeMB) -ForegroundColor DarkGray
    if ($freed -gt 0) {
        Write-Host ("   Freed       : ~{0} MB (plus normal OS activity)" -f $freed) -ForegroundColor Green
    } else {
        Write-Host "   Freed       : no measurable increase (system memory is shared with other processes)" -ForegroundColor Yellow
    }
    Write-Host "   Note: mass working-set trimming and undocumented cache APIs were removed for safety." -ForegroundColor DarkGray
    Write-Host ""

    return [pscustomobject]@{
        BeforeFreeMB = $before.FreeMB
        AfterFreeMB  = $after.FreeMB
        FreedMB      = $freed
    }
}
