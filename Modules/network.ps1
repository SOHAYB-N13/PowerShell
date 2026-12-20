# ═══════════════════════════════════════════════════════════════════════════════
# 🌐 Network Tools
# ═══════════════════════════════════════════════════════════════════════════════

function ports {
    param([switch]$a)
    
    if ($a) {
        Get-NetTCPConnection | 
            Select-Object LocalAddress, LocalPort, State, OwningProcess,
                @{N="Process";E={(Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName}} |
            Sort-Object LocalPort | Format-Table -AutoSize
    } else {
        Get-NetTCPConnection | Where-Object { $_.State -eq "Listen" } |
            Select-Object LocalAddress, LocalPort, State,
                @{N="Process";E={(Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName}} |
            Sort-Object LocalPort | Format-Table -AutoSize
    }
}

function ping-test {
    param([string]$target = "8.8.8.8", [int]$count = 4)
    
    Test-Connection -ComputerName $target -Count $count |
    Format-Table Address, Latency, Status -AutoSize
}

function speedtest {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Low')]
    param()
    Write-Host "Testing internet speed..." -ForegroundColor Yellow

    $tmpFile = Join-Path $env:TEMP ("n13-speedtest-{0}.tmp" -f [guid]::NewGuid().ToString('N'))
    if (-not $PSCmdlet.ShouldProcess('speedtest.ftp.otenet.gr (10 MB download)', 'Run download speed test')) { return }
    try {
        try {
            $download = Measure-Command {
                Invoke-WebRequest -Uri "https://speedtest.ftp.otenet.gr/files/test10Mb.db" -OutFile $tmpFile -TimeoutSec 30 -ErrorAction Stop
            }
            $sizeBytes = (Get-Item -LiteralPath $tmpFile).Length
            if ($download.TotalSeconds -le 0) { throw 'No time measured.' }
            $speed = [math]::Round((($sizeBytes * 8) / $download.TotalSeconds) / 1MB, 2)
            Write-Host "Download Speed: $speed Mbps" -ForegroundColor Green
        } catch {
            Write-Host "✗ Speed test failed: $($_.Exception.Message)" -ForegroundColor Red
        }
    } finally {
        if (Test-Path -LiteralPath $tmpFile) { Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue }
    }
}

function test-internet {
    $targets = @("google.com", "cloudflare.com", "github.com")
    $results = @()
    
    foreach ($target in $targets) {
        $result = Test-Connection -ComputerName $target -Count 1 -ErrorAction SilentlyContinue
        if ($result) {
            $results += [PSCustomObject]@{
                Host = $target
                Status = "✓ Online"
                Latency = "$($result.Latency) ms"
            }
        } else {
            $results += [PSCustomObject]@{
                Host = $target
                Status = "✗ Offline"
                Latency = "-"
            }
        }
    }
    
    $results | Format-Table -AutoSize
}

# ═══════════════════════════════════════════════════════════════════════════════
# 🌐 Network Adapter Restart
# ═══════════════════════════════════════════════════════════════════════════════

function netrestart {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param([ValidateNotNullOrEmpty()][string]$name = "Ethernet")

    if (-not (Get-NetAdapter -Name $name -ErrorAction SilentlyContinue)) {
        Write-Host "✗ Adapter not found: $name" -ForegroundColor Red
        return
    }
    if (-not $PSCmdlet.ShouldProcess($name, 'Restart network adapter (disconnects it briefly)')) { return }

    try {
        Restart-NetAdapter -Name $name -Confirm:$false
        Write-Host "✓ Adapter '$name' restarted." -ForegroundColor Green
    } catch {
        Write-Host "✗ Failed to restart adapter (may need admin): $_" -ForegroundColor Red
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
# 🌐 Network Adapter Enable/Disable
# ═══════════════════════════════════════════════════════════════════════════════

function E-Net {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param([string]$Name = 'Ethernet')
    if (-not $PSCmdlet.ShouldProcess($Name, 'Enable network adapter')) { return }
    netsh interface set interface name="$Name" admin=enabled
}

function D-Net {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param([string]$Name = 'Ethernet')
    if (-not $PSCmdlet.ShouldProcess($Name, 'Disable network adapter (will disconnect the network)')) { return }
    netsh interface set interface name="$Name" admin=disabled
}