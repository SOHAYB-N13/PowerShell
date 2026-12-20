# ═══════════════════════════════════════════════════════════════════════════════
# N13 Deep Application Uninstaller - Interactive interface
# ═══════════════════════════════════════════════════════════════════════════════

function Format-AUDisplayText {
    param([string]$Text, [int]$Width)
    if ($null -eq $Text) { return '' }
    $t = $Text -replace "`r?`n", ' '
    if ($t.Length -le $Width) { return $t.PadRight($Width) }
    if ($Width -le 3) { return $t.Substring(0, $Width) }
    return ($t.Substring(0, $Width - 3) + '...')
}

function Get-AUConfidenceLevel {
    param([int]$Confidence)
    if ($Confidence -ge 85) { return 'Ok' }
    if ($Confidence -ge 65) { return 'Warn' }
    return 'Muted'
}

function apps {
    <#
    .SYNOPSIS
        Searchable inventory of installed applications from every major source.
    .DESCRIPTION
        Lists applications discovered from the 64-bit and 32-bit Uninstall
        registry views, AppX/MSIX packages, and optionally winget, Chocolatey,
        Scoop and portable locations. Duplicate registrations are merged.
        No Win32_Product queries and no disk-wide scanning.
    .EXAMPLE
        apps
        apps chrome
        apps -Search adobe -Details
        apps -All -Refresh
        apps -Search python -Json
        apps -IncludeWinget -Refresh      # refresh the slow winget cache (~15s)
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)][string]$Search,
        [string]$Publisher,
        [ValidateSet('Any', 'MSI', 'EXE', 'AppX', 'Winget', 'Chocolatey', 'Scoop', 'Portable')]
        [string]$Type = 'Any',
        [switch]$Details,
        [switch]$All,
        [switch]$IncludeWinget,
        [switch]$IncludePortable,
        [switch]$Refresh,
        [switch]$Json,
        [switch]$PassThru,
        [switch]$HideProtected,
        [ValidateRange(1, 10000)][int]$Top = 200
    )

    $params = @{
        IncludeSystemComponents = [bool]$All
        IncludeUpdates          = [bool]$All
        IncludeAppx             = $true
        IncludeWinget           = [bool]($IncludeWinget -or $All)
        IncludeStoreManagers    = $true
        IncludePortable         = [bool]($IncludePortable -or $All)
        Refresh                 = [bool]$Refresh
    }
    $inventory = Get-AUInventory @params
    $list = @($inventory.Apps)

    if ($HideProtected) { $list = @($list | Where-Object { -not $_.IsProtected }) }
    if ($Search) {
        $needle = $Search.Trim()
        $list = @($list | Where-Object {
            $_.Name -like "*$needle*" -or
            $_.Publisher -like "*$needle*" -or
            $_.InstallLocation -like "*$needle*" -or
            $_.ProductCode -like "*$needle*" -or
            $_.WingetId -like "*$needle*" -or
            $_.PackageName -like "*$needle*"
        })
    }
    if ($Publisher) { $list = @($list | Where-Object { $_.Publisher -like "*$Publisher*" }) }
    if ($Type -ne 'Any') {
        $list = @($list | Where-Object { $_.InstallType -eq $Type -or $_.Sources -contains $Type })
    }

    if ($Json) {
        return ($list | ConvertTo-Json -Depth 8)
    }
    if ($PassThru) { return $list }

    if (@($list).Count -eq 0) {
        Write-AUConsole ''
        Write-AUConsole '  No matching applications.' -Level Warn
        if (-not $IncludeWinget -and -not $All) {
            Write-AUConsole '  winget-only or portable applications are not in the fast inventory.' -Level Detail
            Write-AUConsole '  Try: apps -IncludeWinget -Refresh   or   apps -All -Refresh' -Level Detail
        }
        Write-AUConsole ''
        return
    }

    $shown = @($list | Select-Object -First $Top)
    Write-AUConsole ''
    Write-AUConsole ('  Installed applications  ({0}{1})' -f @($list).Count, $(if (@($list).Count -gt $Top) { ", showing $Top" } else { '' })) -Level Title
    Write-AUConsole ('  ' + ('-' * 118)) -Level Detail
    Write-AUConsole ('  {0,4}  {1} {2} {3} {4} {5}' -f '#', (Format-AUDisplayText 'Name' 44), (Format-AUDisplayText 'Version' 14), (Format-AUDisplayText 'Publisher' 28), (Format-AUDisplayText 'Type' 10), (Format-AUDisplayText 'Size' 10)) -Level Detail
    Write-AUConsole ('  ' + ('-' * 118)) -Level Detail

    foreach ($app in $shown) {
        $flags = ''
        if ($app.IsProtected) { $flags += 'P' }
        if ($app.Sources.Count -gt 1) { $flags += 'M' }
        if ($app.IsUpdate) { $flags += 'U' }
        Write-AUConsole ('  {0,4}  ' -f $app.ID) -NoNewline
        Write-AUConsole (Format-AUDisplayText $app.Name 44) -NoNewline
        Write-AUConsole (Format-AUDisplayText $(if ($app.Version) { $app.Version } else { '-' }) 14) -NoNewline -Level Muted
        Write-AUConsole (Format-AUDisplayText $app.Publisher 28) -NoNewline
        Write-AUConsole (Format-AUDisplayText $app.InstallType 10) -NoNewline -Level Step
        Write-AUConsole (Format-AUDisplayText $(if ($app.EstimatedSizeBytes) { Format-AUSize $app.EstimatedSizeBytes } else { '-' }) 10) -NoNewline -Level Muted
        Write-AUConsole (' {0,3}%  {1}' -f $app.Confidence, $flags) -Level (Get-AUConfidenceLevel $app.Confidence)
        if ($Details) {
            if ($app.InstallLocation) { Write-AUConsole ('        {0}' -f $app.InstallLocation) -Level Detail }
            Write-AUConsole ('        sources: {0}   registrations: {1}' -f ($app.Sources -join ', '), $app.DuplicateCount) -Level Detail
            if ($app.ProductCode) { Write-AUConsole ('        product: {0}' -f $app.ProductCode) -Level Detail }
            if ($app.PackageFullName) { Write-AUConsole ('        package: {0}' -f $app.PackageFullName) -Level Detail }
            if ($app.WingetId) { Write-AUConsole ('        winget : {0}' -f $app.WingetId) -Level Detail }
        }
    }

    Write-AUConsole ('  ' + ('-' * 118)) -Level Detail
    Write-AUConsole '  Flags: P=protected  M=merged/multiple sources  U=update entry' -Level Detail
    $timing = ''
    if ($inventory.Timing) {
        $timing = '  (' + (($inventory.Timing.Keys | ForEach-Object { "$_=$($inventory.Timing[$_])ms" }) -join ', ') + ')'
    }
    Write-AUConsole ('  Tip: appinfo <id> for details, rmapp <id> to remove.{0}' -f $timing) -Level Muted
    if ($inventory.Diagnostics.Count -gt 0) {
        foreach ($diag in $inventory.Diagnostics) { Write-AUConsole ('  ! {0}' -f $diag) -Level Warn }
    }
    Write-AUConsole ''
}

function appinfo {
    <#
    .SYNOPSIS
        Shows detailed information and associations for one application.
    .EXAMPLE
        appinfo 12
        appinfo "Google Chrome" -Scan
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0, Mandatory)][string]$Target,
        [switch]$Scan,
        [switch]$Json,
        [switch]$Refresh
    )
    $appMatches = @(Resolve-AUApplication -Target $Target -Refresh:$Refresh)
    if ($appMatches.Count -eq 0) {
        Write-AUConsole "  No application found matching '$Target'." -Level Error
        Write-AUConsole '  Try: apps -All -Refresh  (winget/portable discovery can add entries)' -Level Detail
        return
    }
    if ($appMatches.Count -gt 1) {
        Write-AUConsole "  Multiple applications match '$Target':" -Level Warn
        foreach ($m in $appMatches) { Write-AUConsole ('    [{0}] {1}  ({2})' -f $m.ID, $m.Name, $m.Publisher) }
        Write-AUConsole '  Re-run with an ID: appinfo <id>' -Level Detail
        return
    }
    $app = $appMatches[0]
    if ($Json) { return ($app | ConvertTo-Json -Depth 8) }

    Show-AUApplicationHeader -App $app

    Write-AUConsole ''
    Write-AUConsole '  Evidence' -Level Step
    foreach ($e in @($app.Evidence)) { Write-AUConsole ('    - {0}' -f $e) -Level Detail }

    if ($app.RawEntries.Count -gt 0) {
        Write-AUConsole ''
        Write-AUConsole ('  Registrations ({0})' -f $app.RawEntries.Count) -Level Step
        foreach ($raw in $app.RawEntries) {
            Write-AUConsole ('    {0,-10} {1,-9} {2}' -f $raw.Source, $raw.Architecture, $raw.Name)
            if ($raw.InstallLocation) { Write-AUConsole ('      {0}' -f $raw.InstallLocation) -Level Detail }
            if ($raw.UninstallString) { Write-AUConsole ('      uninstall: {0}' -f $raw.UninstallString) -Level Detail }
            if ($raw.RegistryPath) { Write-AUConsole ('      registry : {0}' -f $raw.RegistryPath) -Level Detail }
        }
    }

    $native = Get-AUNativeUninstallPlan -App $app
    Write-AUConsole ''
    Write-AUConsole '  Native uninstaller' -Level Step
    Write-AUConsole ('    Method : {0}' -f $native.Method)
    Write-AUConsole ('    Command: {0}' -f $native.Display)
    Write-AUConsole ('    Trust  : {0}' -f $native.TrustReason) -Level $(if ($native.Trusted) { 'Ok' } else { 'Warn' })
    foreach ($note in @($native.Notes)) { Write-AUConsole ('    {0}' -f $note) -Level Detail }

    if ($Scan) {
        $plan = New-AURemovalPlan -App $app -Mode Deep
        Show-AURemovalPlan -Plan $plan
    }
    else {
        Write-AUConsole ''
        Write-AUConsole '  Tip: appinfo <id> -Scan analyzes files, registry, services, tasks and leftovers.' -Level Muted
    }
    Write-AUConsole ''
}

function appscan {
    <#
    .SYNOPSIS
        Read-only residual scan for an installed or partially removed application.
    .DESCRIPTION
        Runs the full application analysis without changing anything. Use
        -Clean to enter the same staged, confirmed cleanup used by rmapp.
    .EXAMPLE
        appscan "Adobe Photoshop"
        appscan 42 -Clean
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Position = 0, Mandatory)][string]$Target,
        [switch]$Clean,
        [switch]$Refresh,
        [switch]$IncludeAllUsers
    )
    $appMatches = @(Resolve-AUApplication -Target $Target -Refresh:$Refresh -IncludeWinget)
    if ($appMatches.Count -eq 0) {
        Write-AUConsole "  No application found matching '$Target'." -Level Error
        return
    }
    if ($appMatches.Count -gt 1) {
        Write-AUConsole "  Multiple applications match '$Target':" -Level Warn
        foreach ($m in $appMatches) { Write-AUConsole ('    [{0}] {1}  ({2})' -f $m.ID, $m.Name, $m.Publisher) }
        return
    }
    $app = $appMatches[0]
    $plan = New-AURemovalPlan -App $app -Mode ResidualOnly -IncludeAllUsers:$IncludeAllUsers
    Show-AURemovalPlan -Plan $plan
    if ($Clean) {
        if ($PSCmdlet.ShouldProcess($app.Name, 'Run residual cleanup')) {
            return Invoke-AUDeepRemoval -App $app -Mode ResidualOnly -Plan $plan -IncludeAllUsers:$IncludeAllUsers
        }
    }
    else {
        Write-AUConsole '  Read-only scan complete. No changes were made.' -Level Ok
    }
}

function rmapp {
    <#
    .SYNOPSIS
        Deep application uninstaller with verified residual cleanup.
    .DESCRIPTION
        The original rmapp interface is preserved, but it now uses the full
        multi-source discovery engine and a staged, safety-checked removal
        pipeline: native uninstaller, residual scan, registry backup, file
        quarantine, component cleanup, independent verification and audit
        reports.

        Requires an elevated session for destructive work. Use -Plan or
        -WhatIf for a read-only preview.
    .EXAMPLE
        rmapp 12
        rmapp "Google Chrome" -Plan
        rmapp "Old App" -Deep -Yes
        rmapp 42 -ResidualOnly
        rmapp 17 -Standard -WhatIf
        sudo rmapp "Some App" -Force
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Position = 0, Mandatory, ValueFromPipeline)][string]$Target,
        [switch]$Force,
        [switch]$Yes,
        [switch]$Deep,
        [switch]$Standard,
        [switch]$ResidualOnly,
        [switch]$Plan,
        [switch]$SkipNative,
        [switch]$NoRestorePoint,
        [switch]$AllowDriverRemoval,
        [switch]$AllowUntrustedUninstaller,
        [switch]$AllowScriptUninstaller,
        [switch]$AllowProvisionedRemoval,
        [switch]$IncludeAllUsers,
        [switch]$Refresh,
        [int]$TimeoutMinutes = 30
    )

    process {
        $appMatches = @(Resolve-AUApplication -Target $Target -Refresh:$Refresh)
        if ($appMatches.Count -eq 0) {
            Write-AUConsole "  No application matches '$Target' in the fast inventory." -Level Warn
            if (Get-Command winget.exe -ErrorAction SilentlyContinue) {
                Write-AUConsole '  Refreshing the winget inventory once (this takes ~15 seconds)...' -Level Detail
                try {
                    $null = Get-AUWingetInventory -Refresh
                    $appMatches = @(Resolve-AUApplication -Target $Target -IncludeWinget -Refresh -IncludePortable)
                }
                catch { }
            }
        }
        if ($appMatches.Count -eq 0) {
            Write-AUConsole "  No application found matching '$Target'." -Level Error
            return
        }

        $app = $null
        if ($appMatches.Count -eq 1) { $app = $appMatches[0] }
        else {
            Write-AUConsole ''
            Write-AUConsole "  Multiple applications match '$Target':" -Level Warn
            foreach ($m in $appMatches) {
                Write-AUConsole ('    [{0}] {1}  v{2}  ({3})' -f $m.ID, $m.Name, $m.Version, $m.Publisher)
            }
            if (-not (Test-AUInteractive)) {
                Write-AUConsole '  Re-run with an exact ID in non-interactive mode.' -Level Error
                return
            }
            $choice = Read-Host '  Enter the application ID (or q to cancel)'
            if ($choice -eq 'q' -or [string]::IsNullOrWhiteSpace($choice)) { return }
            $selected = @($appMatches | Where-Object { "$($_.ID)" -eq $choice.Trim() })
            if ($selected.Count -ne 1) {
                $selected = @($appMatches | Where-Object { $_.Name -eq $choice })
            }
            if ($selected.Count -ne 1) { Write-AUConsole '  Invalid selection.' -Level Error; return }
            $app = $selected[0]
        }

        $mode = if ($ResidualOnly) { 'ResidualOnly' } elseif ($Standard) { 'Standard' } else { 'Deep' }
        $dryRun = [bool]($Plan -or $WhatIfPreference)
        if ($dryRun) { $mode = 'Plan' }

        if (-not (Test-AUAdministrator) -and -not $dryRun) {
            Write-AUConsole '  Administrator rights are required for removal.' -Level Error
            Write-AUConsole ('  Run: sudo rmapp "{0}" -Deep' -f $app.Name) -Level Detail
            return
        }

        try {
            $result = Invoke-AUDeepRemoval -App $app -Mode $mode -Force:($Force -or $Yes) -DryRun:$dryRun `
                -SkipNative:$SkipNative -NoRestorePoint:$NoRestorePoint -AllowDriverRemoval:$AllowDriverRemoval `
                -AllowUntrustedUninstaller:$AllowUntrustedUninstaller -AllowScriptUninstaller:$AllowScriptUninstaller `
                -AllowProvisionedRemoval:$AllowProvisionedRemoval -IncludeAllUsers:$IncludeAllUsers -TimeoutMinutes $TimeoutMinutes
        }
        catch {
            Write-AUConsole ('  Removal failed: {0}' -f $_.Exception.Message) -Level Error
            return
        }
        return $result
    }
}

function appaudit {
    <#
    .SYNOPSIS
        Shows or opens previous removal audit sessions.
    .EXAMPLE
        appaudit
        appaudit -Last 5
        appaudit -Last 1 -Show
        appaudit -Last 1 -Open
    #>
    [CmdletBinding()]
    param(
        [ValidateRange(1, 200)][int]$Last = 15,
        [switch]$Show,
        [switch]$Open,
        [switch]$Json
    )
    $state = Get-AUState
    # Read-only history listing: do not create audit directories as a side effect.
    if (-not (Test-Path -LiteralPath $state.AuditRoot)) {
        Write-AUConsole '  No audit history exists yet.' -Level Warn
        return
    }
    $sessions = @(Get-ChildItem -LiteralPath $state.AuditRoot -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path (Join-Path $_.FullName 'audit.json') } |
        Sort-Object LastWriteTime -Descending | Select-Object -First $Last)

    if ($sessions.Count -eq 0) {
        Write-AUConsole '  No removal sessions were found.' -Level Warn
        return
    }

    $rows = foreach ($sessionDir in $sessions) {
        $audit = $null
        try { $audit = Get-Content -LiteralPath (Join-Path $sessionDir.FullName 'audit.json') -Raw | ConvertFrom-Json } catch { }
        [pscustomobject]@{
            Date       = $sessionDir.LastWriteTime.ToString('yyyy-MM-dd HH:mm')
            Application = if ($audit.application) { $audit.application.name } else { $sessionDir.Name }
            Mode       = if ($audit.mode) { $audit.mode } else { '' }
            Status     = if ($audit.verification) { $audit.verification.status } else { 'unknown' }
            Score      = if ($audit.verification) { $audit.verification.score } else { $null }
            Path       = $sessionDir.FullName
            Audit      = $audit
        }
    }

    if ($Json) { return ($rows | ConvertTo-Json -Depth 10) }

    Write-AUConsole ''
    Write-AUConsole ('  Removal audit sessions ({0})' -f @($rows).Count) -Level Title
    Write-AUConsole ('  ' + ('-' * 110)) -Level Detail
    foreach ($row in $rows) {
        Write-AUConsole ('  {0}  {1}  [{2}] {3}%  {4}' -f $row.Date, (Format-AUDisplayText $row.Application 40), $row.Status, $row.Score, $row.Path)
    }
    Write-AUConsole ('  ' + ('-' * 110)) -Level Detail
    Write-AUConsole '  Tip: appaudit -Last 1 -Show   or   appaudit -Last 1 -Open' -Level Muted
    Write-AUConsole ''

    $latest = $rows | Select-Object -First 1
    if ($Show) {
        $report = Join-Path $latest.Path 'report.md'
        if (Test-Path -LiteralPath $report) {
            Write-AUConsole ''
            Get-Content -LiteralPath $report | ForEach-Object { Write-Host $_ }
        }
        else { Write-AUConsole '  report.md not found for the latest session.' -Level Warn }
    }
    if ($Open) {
        $report = Join-Path $latest.Path 'report.md'
        if (Test-Path -LiteralPath $report) { Start-Process -FilePath $report }
        else { Write-AUConsole '  report.md not found for the latest session.' -Level Warn }
    }
}

# Compatibility alias: the old interface only had apps/rmapp, but appinfo is
# useful enough to expose a short alias without touching existing aliases.
if (-not (Get-Alias -Name appdetails -ErrorAction Ignore)) {
    Set-Alias -Name appdetails -Value appinfo -Scope Global
}
