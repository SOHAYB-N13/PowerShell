# ═══════════════════════════════════════════════════════════════════════════════
# 🌐 Network Priority Manager - confirmations + verifiable backup/rollback
# ═══════════════════════════════════════════════════════════════════════════════

function Get-N13NetPriorityDirectory {
    [CmdletBinding()]
    param()
    if ($env:N13_NETPRI_BACKUP_DIR) { return $env:N13_NETPRI_BACKUP_DIR }
    return (Join-Path $env:LOCALAPPDATA 'N13\NetPriority')
}

function Get-N13NetPriorityInterfaces {
    [CmdletBinding()]
    param()
    $rows = @()
    foreach ($iface in @(Get-NetIPInterface -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.ConnectionState -eq 'Connected' -and $_.InterfaceAlias -notlike '*Loopback*' } |
            Sort-Object InterfaceMetric)) {
        $guid = $null
        try {
            $adapter = Get-NetAdapter -InterfaceIndex $iface.InterfaceIndex -ErrorAction SilentlyContinue
            if ($adapter) { $guid = [string]$adapter.InterfaceGuid }
        }
        catch { }
        $rows += [pscustomobject]@{
            InterfaceGuid  = $guid
            InterfaceAlias = [string]$iface.InterfaceAlias
            InterfaceIndex = [int]$iface.InterfaceIndex
            InterfaceMetric = [int]$iface.InterfaceMetric
        }
    }
    return @($rows)
}

function Get-N13MetricBackupChecksum {
    <# Deterministic checksum over the backup document fields (pure). #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CreatedUtc,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Entries
    )
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('v1|').Append($CreatedUtc).Append('|')
    foreach ($e in @($Entries | Sort-Object -Property InterfaceGuid, InterfaceAlias, OldMetric, NewMetric)) {
        [void]$sb.Append([string]$e.InterfaceGuid).Append('|').Append([string]$e.OldMetric).Append('|').Append([string]$e.NewMetric).Append(';')
    }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($sb.ToString())
        return ([BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '').ToLowerInvariant()
    }
    finally { $sha.Dispose() }
}

function New-N13MetricBackupDocument {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object[]]$Entries)
    $created = [DateTime]::UtcNow.ToString('o')
    $clean = @($Entries | ForEach-Object {
            [pscustomobject]@{
                InterfaceGuid  = [string]$_.InterfaceGuid
                InterfaceAlias = [string]$_.InterfaceAlias
                OldMetric      = [int]$_.OldMetric
                NewMetric      = [int]$_.NewMetric
            }
        })
    $checksum = Get-N13MetricBackupChecksum -CreatedUtc $created -Entries $clean
    return [pscustomobject]@{
        Version   = 1
        CreatedUtc = $created
        Entries   = $clean
        Checksum  = $checksum
    }
}

function Test-N13MetricBackupDocument {
    <# Verifies structure and checksum of a metric backup document (pure). #>
    [CmdletBinding()]
    param($Backup)
    if ($null -eq $Backup) { return $false }
    if ($null -eq $Backup.PSObject.Properties['Version'] -or $Backup.Version -ne 1) { return $false }
    if (-not $Backup.CreatedUtc -or -not $Backup.Entries -or -not $Backup.Checksum) { return $false }
    $expected = Get-N13MetricBackupChecksum -CreatedUtc ([string]$Backup.CreatedUtc) -Entries @($Backup.Entries)
    return ($expected -eq [string]$Backup.Checksum)
}

function Get-N13MetricRestorePlan {
    <#
    .SYNOPSIS
        Pure helper: decides which metrics to restore.
    .DESCRIPTION
        Only restores an interface when it is identified by InterfaceGuid AND its
        current metric still equals the NewMetric this tool applied. Missing adapters
        and values changed by someone else are skipped (never blindly overwritten).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Backup,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$CurrentStates
    )
    $plan = New-Object System.Collections.Generic.List[object]
    foreach ($e in @($Backup.Entries)) {
        $guid = [string]$e.InterfaceGuid
        $match = @($CurrentStates | Where-Object { $_.InterfaceGuid -and ([string]$_.InterfaceGuid -ieq $guid) }) | Select-Object -First 1
        if (-not $match) {
            $plan.Add([pscustomobject]@{ Action = 'SkipMissingAdapter'; InterfaceGuid = $guid; InterfaceAlias = $e.InterfaceAlias; CurrentMetric = $null; TargetMetric = $null; Reason = 'adapter not present or not identified by GUID' })
            continue
        }
        $cur = [int]$match.InterfaceMetric
        if ($cur -eq [int]$e.NewMetric) {
            $plan.Add([pscustomobject]@{ Action = 'Restore'; InterfaceGuid = $guid; InterfaceAlias = $match.InterfaceAlias; CurrentMetric = $cur; TargetMetric = [int]$e.OldMetric; Reason = 'current metric matches value applied by netpri' })
        }
        elseif ($cur -eq [int]$e.OldMetric) {
            $plan.Add([pscustomobject]@{ Action = 'AlreadyOriginal'; InterfaceGuid = $guid; InterfaceAlias = $match.InterfaceAlias; CurrentMetric = $cur; TargetMetric = [int]$e.OldMetric; Reason = 'already at original metric' })
        }
        else {
            $plan.Add([pscustomobject]@{ Action = 'SkipChanged'; InterfaceGuid = $guid; InterfaceAlias = $match.InterfaceAlias; CurrentMetric = $cur; TargetMetric = [int]$e.OldMetric; Reason = 'metric was changed after netpri; not overwriting' })
        }
    }
    return $plan.ToArray()
}

function Save-N13MetricBackup {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][object[]]$Entries)
    $dir = Get-N13NetPriorityDirectory
    $doc = New-N13MetricBackupDocument -Entries $Entries
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $path = Join-Path $dir ("metric-backup-{0}-{1}.json" -f $stamp, ([guid]::NewGuid().ToString('N').Substring(0, 6)))
    if (-not $PSCmdlet.ShouldProcess($path, 'Save network metric backup')) { return $null }
    if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop }
    if (Test-Path -LiteralPath $path) { throw "Backup already exists and will not be overwritten: $path" }
    $doc | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $path -Encoding UTF8 -ErrorAction Stop
    return $path
}

function Get-N13LatestMetricBackupPath {
    [CmdletBinding()]
    param()
    $dir = Get-N13NetPriorityDirectory
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return $null }
    $file = Get-ChildItem -LiteralPath $dir -Filter 'metric-backup-*.json' -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTimeUtc, Name -Descending | Select-Object -First 1
    if ($file) { return $file.FullName }
    return $null
}

function netpri {
    <#
    .SYNOPSIS
        Manage IPv4 network adapter priorities with confirmation and rollback.
    .DESCRIPTION
        Interactive mode shows connected interfaces and applies a new metric plan
        after confirmation, saving a verifiable backup under %LOCALAPPDATA%\N13\NetPriority.
        Use -Restore [-BackupPath <file>] to restore metrics that still match the values
        netpri applied. -WhatIf previews without changes.
    .EXAMPLE
        netpri
        netpri -WhatIf
        netpri -Restore -WhatIf
        netpri -Restore
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [switch]$Restore,
        [string]$BackupPath
    )

    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

    if (-not $isAdmin -and -not $WhatIfPreference) {
        $profileEsc = $PROFILE -replace "'", "''"
        $tail = if ($Restore) {
            $bpEsc = if ($BackupPath) { " -BackupPath '" + ($BackupPath -replace "'", "''") + "'" } else { '' }
            "netpri -Restore$bpEsc"
        }
        else { 'netpri' }
        Write-Host '⏳ Restarting with Administrator privileges...' -ForegroundColor Yellow
        $null = Start-N13ElevatedPowerShell -Command (". '{0}'; {1}" -f $profileEsc, $tail) -NoExit -WorkingDirectory (Get-Location).ProviderPath
        return
    }

    # ------------------------------------------------------------- Restore mode
    if ($Restore) {
        if (-not $BackupPath) { $BackupPath = Get-N13LatestMetricBackupPath }
        if (-not $BackupPath -or -not (Test-Path -LiteralPath $BackupPath -PathType Leaf)) {
            Write-Error 'No netpri metric backup found to restore.'
            return
        }
        try { $backup = Get-Content -LiteralPath $BackupPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop }
        catch { Write-Error ("Could not read backup: {0}" -f $_.Exception.Message); return }
        if (-not (Test-N13MetricBackupDocument -Backup $backup)) {
            Write-Error ("Backup verification failed (checksum/format invalid): {0}" -f $BackupPath)
            return
        }
        $current = @(Get-N13NetPriorityInterfaces)
        $plan = @(Get-N13MetricRestorePlan -Backup $backup -CurrentStates $current)
        foreach ($a in $plan) {
            if ($a.Action -eq 'Restore') { Write-Host ("  {0}: {1} -> {2}" -f $a.InterfaceAlias, $a.CurrentMetric, $a.TargetMetric) -ForegroundColor Yellow }
            else { Write-Host ("  skip {0}: {1} ({2})" -f $a.InterfaceAlias, $a.Action, $a.Reason) -ForegroundColor DarkGray }
        }
        $toRestore = @($plan | Where-Object Action -eq 'Restore')
        if ($toRestore.Count -eq 0) { Write-Host 'Nothing to restore.' -ForegroundColor Yellow; return }
        if (-not $PSCmdlet.ShouldProcess(($toRestore | ForEach-Object { "$($_.InterfaceAlias): $($_.CurrentMetric) -> $($_.TargetMetric)" }) -join '; ', "Restore network metrics from $BackupPath")) { return }
        foreach ($a in $toRestore) {
            try {
                $iface = Get-NetIPInterface -AddressFamily IPv4 -ErrorAction Stop | Where-Object { $_.InterfaceIndex -eq ((Get-NetAdapter -InterfaceGuid $a.InterfaceGuid -ErrorAction Stop).InterfaceIndex) } | Select-Object -First 1
                if ($iface) { Set-NetIPInterface -InterfaceIndex $iface.InterfaceIndex -InterfaceMetric $a.TargetMetric -ErrorAction Stop; Write-Host "   ✓ $($a.InterfaceAlias) → Metric $($a.TargetMetric)" -ForegroundColor Green }
            }
            catch { Write-Warning ("Could not restore {0}: {1}" -f $a.InterfaceAlias, $_.Exception.Message) }
        }
        return
    }

    # --------------------------------------------------------- Interactive mode
    $interfaces = @(Get-N13NetPriorityInterfaces)
    if ($interfaces.Count -eq 0) {
        Write-Host '✗ No connected network interfaces found.' -ForegroundColor Red
        return
    }

    if (-not $WhatIfPreference) { Clear-Host }
    Write-Host '╔══════════════════════════════════════════════╗' -ForegroundColor Cyan
    Write-Host '║       🌐 NETWORK PRIORITY MANAGER            ║' -ForegroundColor Cyan
    Write-Host '╠══════════════════════════════════════════════╣' -ForegroundColor DarkCyan
    Write-Host '║ Current order (lower metric = higher priority):' -ForegroundColor White
    $i = 1
    foreach ($iface in $interfaces) {
        Write-Host ("║  [{0}] {1,-30} Metric: {2}" -f $i, $iface.InterfaceAlias, $iface.InterfaceMetric) -ForegroundColor White
        $i++
    }
    Write-Host '╠══════════════════════════════════════════════╣' -ForegroundColor DarkCyan
    Write-Host '║ Options:                                      ║'
    Write-Host '║  <number>   Move selected interface to top     ║'
    Write-Host '║  auto       Set Ethernet > Wi-Fi (recommended)║'
    Write-Host '║  r          Restore last metric backup         ║'
    Write-Host '║  q          Quit                              ║'
    Write-Host '╚══════════════════════════════════════════════╝' -ForegroundColor Cyan
    Write-Host ''

    $choice = Read-Host 'Select'
    if ($choice -eq 'q') { return }
    if ($choice -eq 'r') { netpri -Restore; return }

    $plan = New-Object System.Collections.Generic.List[object]
    if ($choice -eq 'auto') {
        $eth = @($interfaces | Where-Object { $_.InterfaceAlias -match 'Ethernet|Local Area Connection' })
        $wifi = @($interfaces | Where-Object { $_.InterfaceAlias -match 'Wi-Fi|Wireless' })
        $others = @($interfaces | Where-Object { $_ -notin $eth -and $_ -notin $wifi })
        $metric = 5
        foreach ($group in @($eth, $wifi, $others)) {
            foreach ($adapter in $group) {
                $plan.Add([pscustomobject]@{ Guid = $adapter.InterfaceGuid; Index = $adapter.InterfaceIndex; Alias = $adapter.InterfaceAlias; Old = $adapter.InterfaceMetric; New = $metric })
                $metric += 5
            }
        }
    }
    elseif ($choice -match '^\d+$') {
        $num = [int]$choice
        if ($num -lt 1 -or $num -gt $interfaces.Count) { Write-Host '✗ Invalid selection.' -ForegroundColor Red; return }
        $selected = $interfaces[$num - 1]
        $newMetric = 5
        $plan.Add([pscustomobject]@{ Guid = $selected.InterfaceGuid; Index = $selected.InterfaceIndex; Alias = $selected.InterfaceAlias; Old = $selected.InterfaceMetric; New = $newMetric })
        $metric = $newMetric + 5
        foreach ($o in @($interfaces | Where-Object { $_.InterfaceIndex -ne $selected.InterfaceIndex } | Sort-Object InterfaceMetric)) {
            $plan.Add([pscustomobject]@{ Guid = $o.InterfaceGuid; Index = $o.InterfaceIndex; Alias = $o.InterfaceAlias; Old = $o.InterfaceMetric; New = $metric })
            $metric += 5
        }
    }
    else {
        Write-Host '✗ Invalid input.' -ForegroundColor Red
        return
    }

    $planArray = $plan.ToArray()
    $planText = ($planArray | ForEach-Object { "{0}: metric {1} -> {2}" -f $_.Alias, $_.Old, $_.New }) -join '; '
    if (-not $PSCmdlet.ShouldProcess($planText, 'Apply network interface priorities (backup is saved first)')) { return }

    if (@($planArray | Where-Object { -not $_.Guid }).Count -gt 0) {
        Write-Error 'Cannot create a verifiable backup: one or more adapters have no InterfaceGuid.'
        return
    }
    $backupFile = Save-N13MetricBackup -Entries $planArray -Confirm:$false
    if (-not $backupFile) { Write-Warning 'Backup was not saved; no changes applied.'; return }
    Write-Host "   Backup: $backupFile" -ForegroundColor DarkGray
    foreach ($p in $planArray) {
        try {
            Set-NetIPInterface -InterfaceIndex $p.Index -InterfaceMetric $p.New -ErrorAction Stop
            Write-Host "   ✓ $($p.Alias) → Metric $($p.New)" -ForegroundColor Green
        }
        catch { Write-Warning ("Failed to set metric for {0}: {1}" -f $p.Alias, $_.Exception.Message) }
    }
    Write-Host "`n✅ Network priorities updated. Use 'netpri -Restore' to roll back." -ForegroundColor Green
}
