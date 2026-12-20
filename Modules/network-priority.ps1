# ═══════════════════════════════════════════════════════════════════════════════
# 🌐 Network Priority Manager – Clean & Interactive
# ═══════════════════════════════════════════════════════════════════════════════

function netpri {
    <#
    .SYNOPSIS
        اولویت‌بندی آداپتورهای شبکه (اینترنت) با رابط کاربری تعاملی
    .DESCRIPTION
        Sets IPv4 interface metrics after confirmation. Use -WhatIf to preview.
    .EXAMPLE
        netpri
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param()

    # بررسی ادمین
    if (-not ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Host "⏳ Restarting with Administrator privileges..." -ForegroundColor Yellow
        $profileEsc = $PROFILE -replace "'", "''"
        $inner = ". '$profileEsc'; netpri"
        $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($inner))
        $exe = (Get-Process -Id $PID).Path
        Start-Process -FilePath $exe -ArgumentList @('-NoProfile', '-EncodedCommand', $encoded) -Verb RunAs
        return
    }

    # دریافت آداپتورهای متصل با IPv4
    $interfaces = Get-NetIPInterface -AddressFamily IPv4 |
        Where-Object { $_.ConnectionState -eq 'Connected' -and $_.InterfaceAlias -notlike "*Loopback*" } |
        Sort-Object InterfaceMetric

    if (-not $interfaces) {
        Write-Host "✗ No connected network interfaces found." -ForegroundColor Red
        return
    }

    # نمایش وضعیت فعلی
    Clear-Host
    Write-Host "╔══════════════════════════════════════════════╗" -ForegroundColor Cyan
    Write-Host "║       🌐 NETWORK PRIORITY MANAGER            ║" -ForegroundColor Cyan
    Write-Host "╠══════════════════════════════════════════════╣" -ForegroundColor DarkCyan
    Write-Host "║ Current order (lower metric = higher priority):" -ForegroundColor White
    $i = 1
    foreach ($if in $interfaces) {
        $metric = $if.InterfaceMetric
        $name = $if.InterfaceAlias
        Write-Host ("║  [{0}] {1,-30} Metric: {2}" -f $i, $name, $metric) -ForegroundColor White
        $i++
    }
    Write-Host "╠══════════════════════════════════════════════╣" -ForegroundColor DarkCyan
    Write-Host "║ Options:                                      ║"
    Write-Host "║  <number>   Move selected interface to top     ║"
    Write-Host "║  auto       Set Ethernet > Wi-Fi (recommended)║"
    Write-Host "║  q          Quit                              ║"
    Write-Host "╚══════════════════════════════════════════════╝" -ForegroundColor Cyan
    Write-Host ""

    $choice = Read-Host "Select"
    if ($choice -eq 'q') { return }

    if ($choice -eq 'auto') {
        # اولویت خودکار: Ethernet → Wi‑Fi → بقیه
        $eth = $interfaces | Where-Object { $_.InterfaceAlias -match 'Ethernet|Local Area Connection' }
        $wifi = $interfaces | Where-Object { $_.InterfaceAlias -match 'Wi-Fi|Wireless' }
        $others = $interfaces | Where-Object { $_ -notin $eth -and $_ -notin $wifi }

        $plan = New-Object System.Collections.Generic.List[object]
        $metric = 5
        foreach ($group in @($eth, $wifi, $others)) {
            if ($group) {
                foreach ($adapter in $group) {
                    $plan.Add([pscustomobject]@{ Index = $adapter.InterfaceIndex; Alias = $adapter.InterfaceAlias; Old = $adapter.InterfaceMetric; New = $metric })
                    $metric += 5
                }
            }
        }
        $planText = ($plan | ForEach-Object { "{0}: metric {1} -> {2}" -f $_.Alias, $_.Old, $_.New }) -join '; '
        if (-not $PSCmdlet.ShouldProcess($planText, 'Apply network interface priorities (Ethernet > Wi-Fi > others)')) { return }
        foreach ($p in $plan) {
            Set-NetIPInterface -InterfaceIndex $p.Index -InterfaceMetric $p.New -ErrorAction SilentlyContinue
            Write-Host "   ✓ $($p.Alias) → Metric $($p.New)" -ForegroundColor Green
        }
        Write-Host "`n✅ Network priorities updated (Ethernet > Wi‑Fi > others)." -ForegroundColor Green
    }
    elseif ($choice -match '^\d+$') {
        $num = [int]$choice
        if ($num -lt 1 -or $num -gt $interfaces.Count) {
            Write-Host "✗ Invalid selection." -ForegroundColor Red
            return
        }
        $selected = $interfaces[$num - 1]
        $newMetric = 5
        $plan = New-Object System.Collections.Generic.List[object]
        $plan.Add([pscustomobject]@{ Index = $selected.InterfaceIndex; Alias = $selected.InterfaceAlias; Old = $selected.InterfaceMetric; New = $newMetric })
        # بقیه را پشت سر هم با متریک افزایشی تنظیم می‌کنیم
        $others = $interfaces | Where-Object { $_.InterfaceIndex -ne $selected.InterfaceIndex } | Sort-Object InterfaceMetric
        $metric = $newMetric + 5
        foreach ($o in $others) {
            $plan.Add([pscustomobject]@{ Index = $o.InterfaceIndex; Alias = $o.InterfaceAlias; Old = $o.InterfaceMetric; New = $metric })
            $metric += 5
        }
        $planText = ($plan | ForEach-Object { "{0}: metric {1} -> {2}" -f $_.Alias, $_.Old, $_.New }) -join '; '
        if (-not $PSCmdlet.ShouldProcess($planText, "Move '$($selected.InterfaceAlias)' to top network priority")) { return }
        foreach ($p in $plan) {
            Set-NetIPInterface -InterfaceIndex $p.Index -InterfaceMetric $p.New -ErrorAction SilentlyContinue
            Write-Host "   · $($p.Alias) → Metric $($p.New)" -ForegroundColor DarkGray
        }
        Write-Host "`n✅ '$($selected.InterfaceAlias)' is now top priority." -ForegroundColor Green
    }
    else {
        Write-Host "✗ Invalid input." -ForegroundColor Red
    }
}

