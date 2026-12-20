# ═══════════════════════════════════════════════════════════════════════════════
# 🌐 N13 Windows Network Reset & Optimization
#    Public functions: netreset, netreset-restore
#    Target: Windows 11, Windows PowerShell 5.1 and PowerShell 7.x
# ═══════════════════════════════════════════════════════════════════════════════
#
# Design principles (why this file looks the way it does):
#   * Reset = "restore the documented Windows 11 defaults", never "apply magic".
#   * Every destructive change is preceded by a timestamped backup.
#   * Virtual / VPN / hypervisor adapters are preserved, never deleted.
#   * Optimization only restores Microsoft defaults (autotuning, RSS, RSC,
#     congestion provider, ECN). It never applies gaming/registry "tweaks".
#   * Detection is done with cmdlets (Get-Net*), not by parsing netsh stdout,
#     so it behaves identically in 5.1 and 7.x and in non-console hosts.
#   * Native tools are invoked through Start-Process with output redirection,
#     which is reliable regardless of console/ConPTY capture quirks.
#
# ═══════════════════════════════════════════════════════════════════════════════

$script:NetResetBackupRoot = Join-Path $env:LOCALAPPDATA 'N13NetReset'

# Adapter name / description patterns that must NEVER be disabled or enabled by
# netreset. They belong to VPN clients, hypervisors, packet capture and
# tunnelling software, and are owned by their own applications.
# GameLoop / TxGameAssistant and Hiddify / WireSock are explicitly preserved:
# this machine relies on them and they own their virtual interfaces.
$script:NetResetPreservePattern = 'Npcap|Loopback|Hyper-?V|vEthernet|VMware|VirtualBox|TAP-|Wintun|WireGuard|OpenVPN|Tailscale|ZeroTier|sing-tun|RAS|WAN Miniport|Teredo|6to4|IP-HTTPS|Bluetooth|Kernel Debugger|Local Area Connection|NdisWan|GameLoop|TxGameAssistant|Hiddify|WireSock|WSL|Android|Anbox|BlueStacks|LDPlayer|Nox|MEmu'

$script:NetResetHostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'

# Session log file (set when a backup folder is created; all stages append here).
$script:NetResetLogFile = ''

# Networking services that are safe to restart (no lease / dependency cascade).
$script:NetResetRestartableServices = @('Dnscache', 'Dhcp', 'WinHttpAutoProxySvc')

# Networking services that are only reported, never restarted.
$script:NetResetReportServices = @('NlaSvc', 'netprofm', 'Netman', 'nsi', 'iphlpsvc', 'WlanSvc', 'NetBT')

# ═══════════════════════════════════════════════════════════════════════════════
# Low-level helpers
# ═══════════════════════════════════════════════════════════════════════════════

function Write-NetResetStatus {
    <#
    .SYNOPSIS
        Prints a single indented status line: [OK] / [WARN] / [FAIL] / [SKIP] / [INFO].
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('OK', 'WARN', 'FAIL', 'SKIP', 'INFO')][string]$Status,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Message
    )
    $color = switch ($Status) {
        'OK' { 'Green' }
        'WARN' { 'Yellow' }
        'FAIL' { 'Red' }
        'SKIP' { 'DarkGray' }
        default { 'Gray' }
    }
    Write-Host ("       [{0}] {1}" -f $Status, $Message) -ForegroundColor $color
}

function Write-NetResetStep {
    <# .SYNOPSIS Prints a numbered phase header, e.g. "[3/13] Winsock". #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][int]$Number,
        [Parameter(Mandatory)][int]$Total,
        [Parameter(Mandatory)][string]$Title
    )
    Write-Host ""
    Write-Host ("[{0}/{1}] {2}" -f $Number, $Total, $Title) -ForegroundColor Cyan
}

function Test-NetResetCommand {
    <# .SYNOPSIS Returns $true when a command/cmdlet/alias is available. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name)
    return [bool](Get-Command -Name $Name -ErrorAction SilentlyContinue)
}

function Get-NetResetDiscard {
    <# .SYNOPSIS Returns a stable per-process temp path used to swallow native output. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateSet('out', 'err')][string]$Kind)
    return (Join-Path $env:TEMP ("n13nr_discard_{0}_{1}.txt" -f $PID, $Kind))
}

function Invoke-NetResetNative {
    <#
    .SYNOPSIS
        Runs a native executable (netsh / ipconfig ...) and returns its exit code.
    .DESCRIPTION
        Uses Start-Process so stdout/stderr can be redirected to a file reliably
        (console/ConPTY capture is unreliable, especially for elevated hosts).
        Returns -1 when the process could not be started.

        -RedirectTo <path>   capture stdout there (stderr -> <path>.err unless
                             -RedirectError is given)
        -RedirectError <p>   send stderr to a shared file
        -Quiet               discard both streams (for action-only calls)
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$Arguments = @(),
        [string]$RedirectTo,
        [string]$RedirectError,
        [switch]$Quiet
    )
    try {
        $params = @{
            FilePath     = $FilePath
            ArgumentList = $Arguments
            NoNewWindow  = $true
            Wait         = $true
            PassThru     = $true
            ErrorAction  = 'Stop'
        }
        if ($RedirectTo) {
            $params.RedirectStandardOutput = $RedirectTo
            if ($RedirectError) { $params.RedirectStandardError = $RedirectError }
            else { $params.RedirectStandardError = "$RedirectTo.err" }
        }
        elseif ($Quiet) {
            $params.RedirectStandardOutput = Get-NetResetDiscard -Kind 'out'
            $params.RedirectStandardError = Get-NetResetDiscard -Kind 'err'
        }

        $proc = Start-Process @params
        $code = [int]$proc.ExitCode
        # Release the redirect file handles promptly so temp files can be removed.
        try { $proc.Dispose() } catch { }
        return $code
    }
    catch {
        return -1
    }
}

function Get-NetResetSafeText {
    <#
    .SYNOPSIS
        Normalizes a possibly-$null value to a non-null string ('' when empty).
    .DESCRIPTION
        Get-Content -Raw returns $null for empty files, and a [string] cast of
        that $null can survive as $null on a PSCustomObject property - so any
        later .Trim() throws "You cannot call a method on a null-valued
        expression". Route every native-output value through here first.
    #>
    [CmdletBinding()]
    param($Value)
    if ($null -eq $Value) { return '' }
    try {
        $s = [string]$Value
        if ($null -eq $s) { return '' }
        return $s
    }
    catch { return '' }
}

function Get-NetResetTcpIpClassification {
    <#
    .SYNOPSIS
        Classifies a "netsh int ip reset" result as PASS / PARTIAL / FAIL.
    .DESCRIPTION
        Exit code 1 alone does NOT mean the reset failed: on current Windows 11
        builds netsh resets ~30 components and reports exit 1 when a single
        protected/non-present component (blank name, "Access is denied") refuses
        while every named component reports OK. Rules:
          PASS    - exit 0, at least one "OK!" and zero "failed" lines.
          PARTIAL - at least one "OK!" and every failure is a blank-named
                    "Resetting , failed" accompanied by "Access is denied"
                    (a Windows-protected pseudo-interface reset; non-critical),
                    or a non-zero exit with OKs but no explicit failure lines.
          FAIL    - zero "OK!" lines, any named-component failure, or empty
                    output (the reset did not meaningfully execute).
        Never returns $null fields. Pure string analysis - no system changes.
    #>
    [CmdletBinding()]
    param(
        [int]$ExitCode = -1,
        $Stdout,
        $Stderr
    )
    $text = (Get-NetResetSafeText $Stdout) + "`r`n" + (Get-NetResetSafeText $Stderr)
    $lines = @($text -split "`r?`n")
    $okCount = @($lines | Where-Object { $_ -match ',\s*OK!\s*$' }).Count
    $failLines = @($lines | Where-Object { $_ -match '\bfailed\.?\s*$' })
    $blankFail = @($failLines | Where-Object { $_ -match '^\s*Resetting\s*,\s*failed' }).Count
    $denied = [bool]($text -match 'Access is denied')
    $total = $okCount + $failLines.Count

    if ($ExitCode -eq 0 -and $failLines.Count -eq 0 -and $okCount -ge 1) {
        return [PSCustomObject]@{
            Verdict = 'PASS'; OkCount = $okCount; FailCount = 0
            Reason  = ("All {0} TCP/IP components reset (exit 0)." -f $okCount)
        }
    }
    if ($okCount -ge 1 -and $failLines.Count -ge 1 -and $failLines.Count -eq $blankFail -and $denied) {
        return [PSCustomObject]@{
            Verdict = 'PARTIAL'; OkCount = $okCount; FailCount = $failLines.Count
            Reason  = ("{0}/{1} operations OK; Windows refused {2} protected/non-present component(s) (Access Denied) - non-critical." -f $okCount, $total, $failLines.Count)
        }
    }
    if ($okCount -ge 1 -and $failLines.Count -eq 0 -and $ExitCode -ne 0) {
        return [PSCustomObject]@{
            Verdict = 'PARTIAL'; OkCount = $okCount; FailCount = 0
            Reason  = ("Exit {0}, but {1} operations reported OK and no explicit failures." -f $ExitCode, $okCount)
        }
    }
    $why = 'no reset operations reported success'
    if ([string]::IsNullOrWhiteSpace($text)) { $why = 'empty netsh output' }
    elseif ($failLines.Count -gt $blankFail) {
        $first = (Get-NetResetSafeText $failLines[0]).Trim()
        if ($first.Length -gt 120) { $first = $first.Substring(0, 120) }
        $why = ("named-component failure: {0}" -f $first)
    }
    elseif ($okCount -eq 0) { $why = 'no reset operations reported success' }
    return [PSCustomObject]@{
        Verdict = 'FAIL'; OkCount = $okCount; FailCount = $failLines.Count
        Reason  = ("TCP/IP reset did not meaningfully execute ({0}; ip exit {1})." -f $why, $ExitCode)
    }
}

function Invoke-NetResetNativeCapture {
    <#
    .SYNOPSIS
        Runs a native executable and returns exit code + stdout + stderr.
    .DESCRIPTION
        Same Start-Process redirection strategy as Invoke-NetResetNative, but
        the streams are read back so the caller can report the real failure
        reason instead of only an exit code. Returns a PSCustomObject with
        ExitCode (int, -1 when the process could not start), Stdout and
        Stderr (strings, possibly empty).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$Arguments = @()
    )
    $outFile = Join-Path $env:TEMP ("n13nr_cap_out_{0}_{1}.txt" -f $PID, ([guid]::NewGuid().ToString('N')))
    $errFile = "$outFile.err"
    try {
        $params = @{
            FilePath              = $FilePath
            ArgumentList          = $Arguments
            NoNewWindow           = $true
            Wait                  = $true
            PassThru              = $true
            ErrorAction           = 'Stop'
            RedirectStandardOutput = $outFile
            RedirectStandardError  = $errFile
        }
        $proc = Start-Process @params
        $code = [int]$proc.ExitCode
        try { $proc.Dispose() } catch { }
    }
    catch {
        Remove-Item -LiteralPath $outFile, $errFile -Force -ErrorAction SilentlyContinue
        return [PSCustomObject]@{ ExitCode = -1; Stdout = ''; Stderr = (Get-NetResetSafeText $_.Exception.Message); Success = $false }
    }
    $out = ''; $err = ''
    try { if (Test-Path -LiteralPath $outFile) { $out = Get-NetResetSafeText (Get-Content -LiteralPath $outFile -Raw -ErrorAction SilentlyContinue) } } catch { $out = '' }
    try { if (Test-Path -LiteralPath $errFile) { $err = Get-NetResetSafeText (Get-Content -LiteralPath $errFile -Raw -ErrorAction SilentlyContinue) } } catch { $err = '' }
    if ($null -eq $out) { $out = '' }
    if ($null -eq $err) { $err = '' }
    Remove-Item -LiteralPath $outFile, $errFile -Force -ErrorAction SilentlyContinue
    return [PSCustomObject]@{ ExitCode = $code; Stdout = $out; Stderr = $err; Success = ($code -eq 0) }
}

function Write-NetResetLog {
    <#
    .SYNOPSIS
        Appends a timestamped line to the session log (no-op when no log file).
        Never logs secrets: callers must not pass proxy credentials or tokens.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Message)
    if ([string]::IsNullOrWhiteSpace($script:NetResetLogFile)) { return }
    try {
        $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
        Add-Content -LiteralPath $script:NetResetLogFile -Value ("[{0}] {1}" -f $ts, $Message) -Encoding UTF8 -ErrorAction SilentlyContinue
    }
    catch { }
}

function Test-NetResetHiddifyActive {
    <#
    .SYNOPSIS
        Returns $true when a Hiddify / local-proxy VPN environment is active.
    .DESCRIPTION
        Checks for the Hiddify process and for a WinINET proxy pointing at a
        loopback endpoint (the standard Hiddify local-proxy shape). Used to
        keep netreset from destroying the proxy configuration OpenCode needs.
    #>
    [CmdletBinding()]
    param()
    try {
        if (Get-Process -Name 'Hiddify*' -ErrorAction SilentlyContinue) { return $true }
    }
    catch { }
    try {
        $ie = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
        if ($ie -and $ie.ProxyEnable -eq 1 -and [string]$ie.ProxyServer -match '127\.0\.0\.1|localhost|::1') { return $true }
    }
    catch { }
    return $false
}

function Get-NetResetPrimaryAdapter {
    <#
    .SYNOPSIS
        Selects the single physical adapter that carries Internet connectivity.
    .DESCRIPTION
        Prefers the non-virtual adapter owning the lowest-cost default IPv4
        route (RouteMetric + InterfaceMetric), which is the adapter Windows
        itself uses for outbound traffic. Falls back to the first eligible
        physical adapter, then to the connection profile. Never returns a
        virtual/VPN adapter while a usable physical one exists.
    .OUTPUTS
        PSCustomObject with Alias / Index / Description / MacAddress /
        LinkSpeed / Status / Gateway, or $null when nothing qualifies.
    #>
    [CmdletBinding()]
    param()
    try {
        $routes = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
            Where-Object { $_.InterfaceAlias -notlike '*Loopback*' })
        $ranked = foreach ($r in $routes) {
            $ad = Get-NetAdapter -Name $r.InterfaceAlias -ErrorAction SilentlyContinue
            if (-not $ad) { continue }
            [PSCustomObject]@{
                Adapter = $ad
                NextHop = $r.NextHop
                Cost    = [int]$r.RouteMetric + [int]$r.InterfaceMetric
            }
        }
        $pick = $ranked |
            Where-Object { -not $_.Adapter.Virtual -and $_.Adapter.HardwareInterface -and $_.Adapter.Name -notmatch $script:NetResetPreservePattern } |
            Sort-Object Cost | Select-Object -First 1
        if (-not $pick) {
            $pick = $ranked | Where-Object { -not $_.Adapter.Virtual } | Sort-Object Cost | Select-Object -First 1
        }
        if (-not $pick) { $pick = $ranked | Sort-Object Cost | Select-Object -First 1 }
        if ($pick) {
            $a = $pick.Adapter
            return [PSCustomObject]@{
                Alias       = $a.Name
                Index       = $a.InterfaceIndex
                Description = $a.InterfaceDescription
                MacAddress  = $a.MacAddress
                LinkSpeed   = [string]$a.LinkSpeed
                Status      = [string]$a.Status
                Gateway     = $pick.NextHop
            }
        }
    }
    catch { }
    try {
        $elig = @(Get-NetResetEligibleAdapter)
        if ($elig.Count -gt 0) {
            $a = $elig | Sort-Object InterfaceIndex | Select-Object -First 1
            return [PSCustomObject]@{
                Alias       = $a.Name
                Index       = $a.InterfaceIndex
                Description = $a.InterfaceDescription
                MacAddress  = $a.MacAddress
                LinkSpeed   = [string]$a.LinkSpeed
                Status      = [string]$a.Status
                Gateway     = $null
            }
        }
    }
    catch { }
    return $null
}

function Wait-NetResetAdapterReady {
    <#
    .SYNOPSIS
        Waits for a physical adapter to come back: link -> IPv4 -> gateway.
    .DESCRIPTION
        Polls for up to $TimeoutSec seconds: adapter status Up, a non-APIPA
        IPv4 address, and a default gateway on that interface. Returns a
        result object; never waits indefinitely.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Alias,
        [int]$TimeoutSec = 45
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $state = [ordered]@{ AdapterUp = $false; IPv4 = $null; Gateway = $null }
    while ((Get-Date) -lt $deadline) {
        try {
            $a = Get-NetAdapter -Name $Alias -ErrorAction SilentlyContinue
            if ($a -and $a.Status -eq 'Up') { $state.AdapterUp = $true }
        }
        catch { }
        try {
            $ip = Get-NetIPAddress -InterfaceAlias $Alias -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Where-Object { $_.IPAddress -notmatch '^(169\.254\.|127\.)' } | Select-Object -First 1
            if ($ip) { $state.IPv4 = "$($ip.IPAddress)/$($ip.PrefixLength)" }
        }
        catch { }
        try {
            $gw = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
                Where-Object { $_.InterfaceAlias -eq $Alias } | Select-Object -First 1
            if ($gw) { $state.Gateway = $gw.NextHop }
        }
        catch { }
        if ($state.AdapterUp -and $state.IPv4 -and $state.Gateway) { break }
        Start-Sleep -Seconds 2
    }
    $state['Ok'] = [bool]($state.AdapterUp -and $state.IPv4 -and $state.Gateway)
    return [PSCustomObject]$state
}

function Get-NetResetHostsDefaultContent {
    <#
    .SYNOPSIS Returns a minimal standard Windows default Hosts file content. #>
    [CmdletBinding()]
    param()
    return @(
        '# Copyright (c) 1993-2009 Microsoft Corp.'
        '#'
        '# This is a sample HOSTS file used by Microsoft TCP/IP for Windows.'
        '#'
        '# This file contains the mappings of IP addresses to host names. Each'
        '# entry should be kept on an individual line. The IP address should'
        '# be placed in the first column followed by the corresponding host name.'
        '# The IP address and the host name should be separated by at least one'
        '# space.'
        '#'
        '# Additionally, comments (such as these) may be inserted on individual'
        '# lines or following the machine name denoted by a "#" symbol.'
        '#'
        '# For example:'
        '#'
        '#      102.54.94.97     rhino.acme.com          # source server'
        '#       38.25.63.10     x.acme.com              # x client host'
        ''
        '# localhost name resolution is handled within DNS itself.'
        '#      127.0.0.1       localhost'
        '#      ::1             localhost'
        ''
    ) -join "`r`n"
}

function Test-NetResetHostsClean {
    <#
    .SYNOPSIS
        Returns $true when the Hosts file has no active custom mappings.
    .DESCRIPTION
        Ignores blank lines and comments. Any remaining line that maps an
        IPv4/IPv6 address to a hostname counts as a custom entry.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return $false }
        $active = @(Get-Content -LiteralPath $Path -ErrorAction Stop |
            Where-Object { $_ -match '\S' -and $_ -notmatch '^\s*#' })
        return ($active.Count -eq 0)
    }
    catch { return $false }
}

function Get-NetResetWinHttpProxy {
    <# .SYNOPSIS Returns a one-line description of the current WinHTTP proxy state. #>
    [CmdletBinding()]
    param()
    $tmp = Join-Path $env:TEMP ("n13nr_winhttp_{0}.txt" -f [guid]::NewGuid().ToString('N'))
    try {
        $null = Invoke-NetResetNative -FilePath 'netsh.exe' -Arguments @('winhttp', 'show', 'proxy') -RedirectTo $tmp
        if (Test-Path -LiteralPath $tmp) {
            $txt = Get-Content -LiteralPath $tmp -Raw -ErrorAction SilentlyContinue
            $line = ($txt -split "`r?`n" |
                    Where-Object { $_ -match '\S' -and $_ -notmatch 'Current WinHTTP proxy settings' -and $_ -notmatch '^\s*-{3,}' } |
                    Select-Object -First 1)
            if ($line) { return $line.Trim() }
        }
    }
    catch { }
    finally { Remove-Item -LiteralPath $tmp, "$tmp.err" -Force -ErrorAction SilentlyContinue }
    return 'unknown'
}

function Get-NetResetStaticDnsCount {
    <# .SYNOPSIS Counts interfaces that carry a manually configured (static) DNS server. #>
    [CmdletBinding()]
    param()
    $count = 0
    try {
        $base = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
        foreach ($key in @(Get-ChildItem -Path $base -ErrorAction SilentlyContinue)) {
            $ns = (Get-ItemProperty -Path $key.PSPath -Name 'NameServer' -ErrorAction SilentlyContinue).NameServer
            if (-not [string]::IsNullOrWhiteSpace($ns)) { $count++ }
        }
    }
    catch { }
    return $count
}

function Get-NetResetRegValues {
    <#
    .SYNOPSIS
        Reads a registry key's values into an ordered hashtable (PS* properties removed).
    .DESCRIPTION
        Used instead of "reg export" so the backup has no dependency on an
        external binary and works in locked-down environments.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    $values = [ordered]@{}
    try {
        $props = Get-ItemProperty -LiteralPath $Path -ErrorAction Stop
        foreach ($p in $props.PSObject.Properties) {
            if ($p.Name -notmatch '^PS(Path|ParentPath|ChildName|Drive|Provider)$') {
                $values[$p.Name] = $p.Value
            }
        }
    }
    catch { }
    return $values
}

function Get-NetResetEligibleAdapter {
    <#
    .SYNOPSIS
        Returns the physical adapters netreset is allowed to bounce.
    .DESCRIPTION
        Only real, currently present hardware interfaces are returned:
          * Virtual = $false and HardwareInterface = $true  (excludes VPN/tunnel)
          * Status is Up or Disconnected                    (excludes Disabled / Not Present)
          * Name does not match the VPN/hypervisor preserve pattern
        Adapters the user deliberately Disabled are therefore left untouched.
    #>
    [CmdletBinding()]
    param()
    try {
        return @(
            Get-NetAdapter -Physical -ErrorAction SilentlyContinue |
                Where-Object {
                    $_.Status -in @('Up', 'Disconnected') -and
                    $_.HardwareInterface -eq $true -and
                    $_.Name -notmatch $script:NetResetPreservePattern
                }
        )
    }
    catch {
        return @()
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
# State snapshot / reporting
# ═══════════════════════════════════════════════════════════════════════════════

function Get-NetResetSnapshot {
    <#
    .SYNOPSIS
        Collects a compact, human-readable snapshot of the current network state.
    .OUTPUTS
        PSCustomObject with Adapter / IPv4 / Gateway / DNS / DHCP / Proxy /
        Firewall / TCP / Routes plus the raw PrimaryAlias / PrimaryGateway.
    #>
    [CmdletBinding()]
    param()

    $snap = [ordered]@{
        Adapter        = 'n/a'
        IPv4           = 'n/a'
        Gateway        = 'n/a'
        DNS            = 'n/a'
        DHCP           = 'n/a'
        Proxy          = 'n/a'
        Firewall       = 'n/a'
        TCP            = 'n/a'
        Routes         = 'n/a'
        PrimaryAlias   = $null
        PrimaryGateway = $null
    }

    # --- Primary interface ----------------------------------------------------
    # Prefer a real (non-virtual) uplink that carries a default route, so the
    # report describes the adapter netreset actually touches. Fall back to the
    # lowest-cost default route when internet only exists over a tunnel/VPN.
    try {
        $candidates = @()
        foreach ($r in @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
                Where-Object { $_.InterfaceAlias -notlike '*Loopback*' })) {
            $ad = Get-NetAdapter -Name $r.InterfaceAlias -ErrorAction SilentlyContinue
            $candidates += [PSCustomObject]@{
                Alias   = $r.InterfaceAlias
                NextHop = $r.NextHop
                Virtual = [bool]$ad.Virtual
                Cost    = [int]$r.RouteMetric + [int]$r.InterfaceMetric
            }
        }
        $pick = $candidates | Where-Object { -not $_.Virtual } | Sort-Object Cost | Select-Object -First 1
        if (-not $pick) { $pick = $candidates | Sort-Object Cost | Select-Object -First 1 }
        if ($pick) {
            $snap.PrimaryAlias = $pick.Alias
            $snap.PrimaryGateway = $pick.NextHop
        }
    }
    catch { }

    if (-not $snap.PrimaryAlias) {
        try {
            $prof = Get-NetConnectionProfile -ErrorAction SilentlyContinue |
                Where-Object { $_.IPv4Connectivity -eq 'Internet' } |
                Select-Object -First 1
            if ($prof) { $snap.PrimaryAlias = $prof.InterfaceAlias }
        }
        catch { }
    }

    # --- Adapter -------------------------------------------------------------
    if ($snap.PrimaryAlias) {
        try {
            $a = Get-NetAdapter -Name $snap.PrimaryAlias -ErrorAction SilentlyContinue
            if ($a) {
                $snap.Adapter = "{0} ({1}) - {2}, {3}" -f $a.Name, $a.InterfaceDescription, $a.Status, $a.LinkSpeed
            }
        }
        catch { }
    }
    if ($snap.Adapter -eq 'n/a') {
        try {
            $up = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up')
            if ($up.Count -gt 0) { $snap.Adapter = ($up | ForEach-Object { $_.Name }) -join ', ' }
        }
        catch { }
    }

    # --- IPv4 / DHCP / DNS ---------------------------------------------------
    try {
        $v4 = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object {
                $_.InterfaceAlias -notlike '*Loopback*' -and
                $_.IPAddress -notmatch '^169\.254\.' -and
                ($_.InterfaceAlias -eq $snap.PrimaryAlias -or -not $snap.PrimaryAlias)
            }
        if ($v4) {
            $snap.IPv4 = (@($v4 | ForEach-Object { "$($_.IPAddress)/$($_.PrefixLength)" }) -join ', ')
        }
    }
    catch { }

    if (-not $snap.PrimaryGateway) {
        try {
            $gw = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
                Where-Object { $_.InterfaceAlias -eq $snap.PrimaryAlias } |
                Select-Object -First 1
            if ($gw) { $snap.PrimaryGateway = $gw.NextHop }
        }
        catch { }
    }
    if ($snap.PrimaryGateway) { $snap.Gateway = $snap.PrimaryGateway }

    if ($snap.PrimaryAlias) {
        try {
            $if = Get-NetIPInterface -InterfaceAlias $snap.PrimaryAlias -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Select-Object -First 1
            if ($if) { $snap.DHCP = [string]$if.Dhcp }
        }
        catch { }
        try {
            $dns = Get-DnsClientServerAddress -InterfaceAlias $snap.PrimaryAlias -AddressFamily IPv4 -ErrorAction SilentlyContinue
            if ($dns -and $dns.ServerAddresses.Count -gt 0) {
                $snap.DNS = ($dns.ServerAddresses -join ', ')
            }
            else {
                $snap.DNS = 'automatic (none set)'
            }
        }
        catch { }
    }

    # --- Proxy ---------------------------------------------------------------
    $ieState = 'n/a'
    try {
        $ie = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
        if ($ie) {
            if ($ie.ProxyEnable -eq 1) { $ieState = "enabled ($($ie.ProxyServer))" }
            else { $ieState = 'disabled' }
            if ($ie.AutoConfigURL) { $ieState += " +PAC $($ie.AutoConfigURL)" }
        }
    }
    catch { }
    $snap.Proxy = "WinINET=$ieState; WinHTTP=$(Get-NetResetWinHttpProxy)"

    # --- Firewall ------------------------------------------------------------
    try {
        $fw = @(Get-NetFirewallProfile -ErrorAction SilentlyContinue)
        if ($fw.Count -gt 0) {
            $snap.Firewall = (($fw | ForEach-Object {
                        $state = 'On'; if (-not $_.Enabled) { $state = 'Off' }
                        "$($_.Name)=$state"
                    }) -join ' ')
        }
    }
    catch { }

    # --- TCP ----------------------------------------------------------------
    try {
        $t = Get-NetTCPSetting -SettingName Internet -ErrorAction SilentlyContinue
        if ($t) {
            $snap.TCP = "congestion={0}, autotuning={1}, ECN={2}, timestamps={3}" -f `
                $t.CongestionProvider, $t.AutoTuningLevelLocal, $t.EcnCapability, $t.Timestamps
        }
    }
    catch { }

    # --- Routes -------------------------------------------------------------
    try {
        $snap.Routes = "{0} entries" -f @(Get-NetRoute -ErrorAction SilentlyContinue).Count
    }
    catch { }

    return [PSCustomObject]$snap
}

function Show-NetResetSnapshot {
    <# .SYNOPSIS Prints a snapshot using the standard BEFORE / AFTER block layout. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('BEFORE', 'AFTER')][string]$Phase,
        [Parameter(Mandatory)][psobject]$Snapshot
    )
    Write-Host ""
    Write-Host ("=== NETWORK STATE {0} ===" -f $Phase) -ForegroundColor Magenta
    Write-Host ("Adapter:   {0}" -f $Snapshot.Adapter)
    Write-Host ("IPv4:      {0}" -f $Snapshot.IPv4)
    Write-Host ("Gateway:   {0}" -f $Snapshot.Gateway)
    Write-Host ("DNS:       {0}" -f $Snapshot.DNS)
    Write-Host ("DHCP:      {0}" -f $Snapshot.DHCP)
    Write-Host ("Proxy:     {0}" -f $Snapshot.Proxy)
    Write-Host ("Firewall:  {0}" -f $Snapshot.Firewall)
    Write-Host ("TCP:       {0}" -f $Snapshot.TCP)
    Write-Host ("Routes:    {0}" -f $Snapshot.Routes)
}

# ═══════════════════════════════════════════════════════════════════════════════
# Connectivity validation (lightweight)
# ═══════════════════════════════════════════════════════════════════════════════

function Test-NetResetPing {
    <#
    .SYNOPSIS
        Pings a host with System.Net.NetworkInformation.Ping.
    .DESCRIPTION
        Chosen over Test-Connection because it has an explicit, short timeout and
        behaves identically on PowerShell 5.1 and 7.x (Test-Connection's object
        shape and default timeout differ between editions).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Target,
        [int]$Count = 3,
        [int]$TimeoutMs = 1000
    )
    $sent = 0; $recv = 0; $rtt = @()
    $ping = New-Object System.Net.NetworkInformation.Ping
    for ($i = 0; $i -lt $Count; $i++) {
        $sent++
        try {
            $reply = $ping.Send($Target, $TimeoutMs)
            if ($reply -and $reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                $recv++
                $rtt += [int]$reply.RoundtripTime
            }
        }
        catch { }
    }
    $loss = 100
    if ($sent -gt 0) { $loss = [int][math]::Round((($sent - $recv) / $sent) * 100) }
    $avg = $null
    if ($rtt.Count -gt 0) { $avg = [int][math]::Round(($rtt | Measure-Object -Average).Average) }
    return [PSCustomObject]@{
        Target = $Target
        Sent   = $sent
        Recv   = $recv
        Loss   = $loss
        AvgMs  = $avg
        Ok     = ($recv -gt 0)
    }
}

function Test-NetResetConnectivity {
    <#
    .SYNOPSIS
        Runs a short, lightweight connectivity check and returns a result object.
    .DESCRIPTION
        Checks: loopback, default gateway, DNS resolution, a well-known public
        endpoint (ICMP) and an HTTPS fetch. Kept intentionally small (a few
        seconds) so netreset never becomes a multi-minute benchmark.
    #>
    [CmdletBinding()]
    param([string]$Gateway)

    $result = [ordered]@{
        Localhost = $false
        Gateway   = $false
        Dns       = $false
        DnsMs     = $null
        Internet  = $false
        Https     = $false
        HttpsVia  = ''
        LatencyMs = $null
        PacketLoss = $null
    }

    # Loopback
    $r = Test-NetResetPing -Target '127.0.0.1' -Count 1
    $result.Localhost = $r.Ok

    # Default gateway
    if ($Gateway) {
        $r = Test-NetResetPing -Target $Gateway -Count 2
        $result.Gateway = $r.Ok
    }

    # DNS resolution latency
    try {
        if (Test-NetResetCommand 'Clear-DnsClientCache') { Clear-DnsClientCache -ErrorAction SilentlyContinue }
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $null = Resolve-DnsName -Name 'www.msftconnecttest.com' -Type A -ErrorAction Stop
        $sw.Stop()
        $result.Dns = $true
        $result.DnsMs = [int]$sw.ElapsedMilliseconds
    }
    catch {
        $result.Dns = $false
    }

    # Public endpoint: latency + packet loss
    $r = Test-NetResetPing -Target '1.1.1.1' -Count 3
    $result.Internet = $r.Ok
    $result.LatencyMs = $r.AvgMs
    $result.PacketLoss = $r.Loss

    # HTTPS connectivity: try several well-known endpoints and accept the first
    # success. Relying on a single endpoint can give a false negative when that
    # host is blocked/unreachable on a particular network (captive portal,
    # regional filtering, ISP policy).
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    }
    catch { }
    $httpsTargets = @(
        'https://www.msftconnecttest.com/connecttest.txt',
        'https://connectivitycheck.gstatic.com/generate_204',
        'https://www.cloudflare.com/cdn-cgi/trace',
        'https://www.google.com/generate_204'
    )
    foreach ($u in $httpsTargets) {
        try {
            $resp = Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 5 -ErrorAction Stop
            if ($resp.StatusCode -ge 200 -and $resp.StatusCode -lt 400) {
                $result.Https = $true
                $result.HttpsVia = $u
                break
            }
        }
        catch { }
    }

    return [PSCustomObject]$result
}

# ═══════════════════════════════════════════════════════════════════════════════
# Backup
# ═══════════════════════════════════════════════════════════════════════════════

function New-NetResetBackup {
    <#
    .SYNOPSIS
        Writes a timestamped snapshot of the current network configuration to disk.
    .DESCRIPTION
        Creates %LOCALAPPDATA%\N13NetReset\NetworkReset_Backup_<timestamp> and
        stores adapter / IP / DNS / route / proxy / firewall / TCP state so the
        previous configuration can be inspected or partly restored afterwards.
    .OUTPUTS
        String - the backup folder path (empty string when the backup failed).
    #>
    [CmdletBinding()]
    param()

    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $dir = Join-Path $script:NetResetBackupRoot ("NetworkReset_Backup_{0}" -f $stamp)

    try {
        $null = New-Item -Path $dir -ItemType Directory -Force -ErrorAction Stop
    }
    catch {
        return ''
    }

    # --- Cmdlet-based state (portable, structured) ---------------------------
    $json = @(
        @{ Name = 'adapters.json'; Data = (Get-NetAdapter -IncludeHidden -ErrorAction SilentlyContinue | Select-Object Name, InterfaceDescription, InterfaceIndex, Status, MacAddress, LinkSpeed, Virtual, HardwareInterface) }
        @{ Name = 'ipaddresses.json'; Data = (Get-NetIPAddress -ErrorAction SilentlyContinue | Select-Object InterfaceAlias, InterfaceIndex, AddressFamily, IPAddress, PrefixLength, PrefixOrigin, SuffixOrigin) }
        @{ Name = 'ipinterface.json'; Data = (Get-NetIPInterface -ErrorAction SilentlyContinue | Select-Object InterfaceAlias, InterfaceIndex, AddressFamily, Dhcp, ConnectionState, InterfaceMetric, AutomaticMetric, NlMtu) }
        @{ Name = 'dns.json'; Data = (Get-DnsClientServerAddress -ErrorAction SilentlyContinue | Select-Object InterfaceAlias, InterfaceIndex, AddressFamily, ServerAddresses) }
        @{ Name = 'dns_static.json'; Data = (Get-NetResetStaticDnsIndexMap) }
        @{ Name = 'routes.json'; Data = (Get-NetRoute -ErrorAction SilentlyContinue | Select-Object InterfaceAlias, InterfaceIndex, DestinationPrefix, NextHop, RouteMetric, InterfaceMetric) }
        @{ Name = 'tcp.json'; Data = @(Get-NetTCPSetting -ErrorAction SilentlyContinue | Select-Object SettingName, CongestionProvider, AutoTuningLevelLocal, EcnCapability, Timestamps, InitialRto); }
        @{ Name = 'offload.json'; Data = (Get-NetOffloadGlobalSetting -ErrorAction SilentlyContinue) }
    )
    foreach ($item in $json) {
        try {
            $item.Data | ConvertTo-Json -Depth 8 -WarningAction SilentlyContinue | Set-Content -LiteralPath (Join-Path $dir $item.Name) -Encoding UTF8 -ErrorAction SilentlyContinue
        }
        catch { }
    }

    # --- Native dumps (text) -------------------------------------------------
    # stdout is captured to files; stderr goes to the shared discard sink so the
    # backup folder holds only meaningful files and the console stays clean.
    $discardErr = Get-NetResetDiscard -Kind 'err'
    $null = Invoke-NetResetNative -FilePath 'ipconfig.exe' -Arguments @('/all') -RedirectTo (Join-Path $dir 'ipconfig_all.txt') -RedirectError $discardErr
    $null = Invoke-NetResetNative -FilePath 'netsh.exe' -Arguments @('int', 'tcp', 'show', 'global') -RedirectTo (Join-Path $dir 'tcp_global.txt') -RedirectError $discardErr
    $null = Invoke-NetResetNative -FilePath 'netsh.exe' -Arguments @('winsock', 'show', 'catalog') -RedirectTo (Join-Path $dir 'winsock_catalog.txt') -RedirectError $discardErr
    $null = Invoke-NetResetNative -FilePath 'netsh.exe' -Arguments @('winhttp', 'show', 'proxy') -RedirectTo (Join-Path $dir 'winhttp_proxy.txt') -RedirectError $discardErr
    $null = Invoke-NetResetNative -FilePath 'netsh.exe' -Arguments @('advfirewall', 'show', 'allprofiles') -RedirectTo (Join-Path $dir 'firewall.txt') -RedirectError $discardErr

    # --- Registry state (PowerShell-native, no reg.exe dependency) -----------
    try {
        Get-NetResetRegValues -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' |
            ConvertTo-Json -Depth 8 -WarningAction SilentlyContinue | Set-Content -LiteralPath (Join-Path $dir 'wininet_proxy.json') -Encoding UTF8 -ErrorAction SilentlyContinue
    }
    catch { }
    try {
        Get-NetResetRegValues -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters' |
            ConvertTo-Json -Depth 8 -WarningAction SilentlyContinue | Set-Content -LiteralPath (Join-Path $dir 'tcpip_parameters.json') -Encoding UTF8 -ErrorAction SilentlyContinue
    }
    catch { }
    try {
        $ifaces = [ordered]@{}
        $base = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
        foreach ($k in @(Get-ChildItem -LiteralPath $base -ErrorAction SilentlyContinue)) {
            $ifaces[$k.PSChildName] = Get-NetResetRegValues -Path $k.PSPath
        }
        $ifaces | ConvertTo-Json -Depth 8 -WarningAction SilentlyContinue | Set-Content -LiteralPath (Join-Path $dir 'tcpip_interfaces.json') -Encoding UTF8 -ErrorAction SilentlyContinue
    }
    catch { }

    # --- Firewall policy (importable) ---------------------------------------
    # -Quiet: netsh writes both its progress and its errors to stdout, so both
    # streams must be swallowed to keep the console clean.
    $null = Invoke-NetResetNative -FilePath 'netsh.exe' -Arguments @('advfirewall', 'export', (Join-Path $dir 'firewall.wfw')) -Quiet

    # --- Hosts file (backup + hash) ----------------------------------------
    try {
        if (Test-Path -LiteralPath $script:NetResetHostsPath) {
            Copy-Item -LiteralPath $script:NetResetHostsPath -Destination (Join-Path $dir 'hosts.backup') -Force -ErrorAction SilentlyContinue
            try {
                $h = Get-FileHash -LiteralPath $script:NetResetHostsPath -Algorithm SHA256 -ErrorAction Stop
                $h.Hash | Set-Content -LiteralPath (Join-Path $dir 'hosts.sha256') -Encoding UTF8 -ErrorAction SilentlyContinue
            }
            catch { }
        }
    }
    catch { }

    # --- Session log ---------------------------------------------------------
    try {
        $script:NetResetLogFile = Join-Path $dir 'netreset.log'
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        Add-Content -LiteralPath $script:NetResetLogFile -Value ("netreset session started {0}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) -Encoding UTF8 -ErrorAction SilentlyContinue
        Add-Content -LiteralPath $script:NetResetLogFile -Value ("OS: {0} build {1}; PowerShell {2}" -f $os.Caption, $os.Version, $PSVersionTable.PSVersion) -Encoding UTF8 -ErrorAction SilentlyContinue
    }
    catch { }

    return $dir
}

# ═══════════════════════════════════════════════════════════════════════════════
# Optimization (Microsoft-default restoration only)
# ═══════════════════════════════════════════════════════════════════════════════

function Invoke-NetResetOptimization {
    <#
    .SYNOPSIS
        Applies only safe, evidence-based optimizations that restore Windows 11
        defaults. Never applies undocumented or gaming "tweaks".
    .DESCRIPTION
        Touched:
          * TCP auto-tuning      -> normal
          * RSS / RSC (global)   -> enabled
          * ECN capability       -> default (Windows default = disabled)
          * Congestion provider  -> CUBIC (Windows 11 default) if it deviates
          * Per-adapter RSS/RSC  -> enabled where the NIC supports it
          * NIC power saving     -> DeviceSleepOnDisconnect/SelectiveSuspend off where supported
        Deliberately NOT touched:
          * Interface metrics (managed by the profile's netpri function)
          * MTU, IPv6, offloads, timestamps, heuristics, chimney
          * TcpAckFrequency / TCPNoDelay / NetworkThrottlingIndex / SystemResponsiveness
    .OUTPUTS
        PSCustomObject with Applied (array) and Warnings (array).
    #>
    [CmdletBinding()]
    param()

    $applied = New-Object System.Collections.ArrayList
    $warn = New-Object System.Collections.ArrayList

    # --- Global TCP parameters (netsh is the documented Win11 surface) -------
    $global = @(
        @{ Args = @('int', 'tcp', 'set', 'global', 'autotuninglevel=normal'); Label = 'TCP auto-tuning -> normal' }
        @{ Args = @('int', 'tcp', 'set', 'global', 'rss=enabled'); Label = 'Global RSS -> enabled' }
        @{ Args = @('int', 'tcp', 'set', 'global', 'rsc=enabled'); Label = 'Global RSC -> enabled' }
        @{ Args = @('int', 'tcp', 'set', 'global', 'ecncapability=default'); Label = 'ECN -> Windows default' }
    )
    foreach ($g in $global) {
        $code = Invoke-NetResetNative -FilePath 'netsh.exe' -Arguments $g.Args -Quiet
        if ($code -eq 0) { [void]$applied.Add($g.Label) }
        else { [void]$warn.Add("$($g.Label) failed (exit $code)") }
    }

    # --- Congestion provider: restore CUBIC only if it deviates --------------
    try {
        $cur = Get-NetTCPSetting -SettingName Internet -ErrorAction Stop
        if ($cur.CongestionProvider -ne 'CUBIC') {
            $code = Invoke-NetResetNative -FilePath 'netsh.exe' -Arguments @('int', 'tcp', 'set', 'supplemental', 'Internet', 'congestionprovider=cubic') -Quiet
            if ($code -eq 0) { [void]$applied.Add("Congestion provider -> CUBIC (was $($cur.CongestionProvider))") }
            else { [void]$warn.Add("Congestion provider restore failed (exit $code)") }
        }
        else {
            [void]$applied.Add('Congestion provider already CUBIC (Windows 11 default)')
        }
    }
    catch {
        [void]$warn.Add("Congestion provider check skipped: $($_.Exception.Message)")
    }

    # --- Per-adapter RSS / RSC / power management ---------------------------
    # NOTE: many NICs (e.g. Realtek PCIe GbE) have no per-adapter RSS object:
    # Get-NetAdapterRss then throws "No MSFT_NetAdapterRssSettingData objects
    # found". That means "unsupported", not failure, so it is recorded as a
    # SKIP-style note inside Warnings with a clear prefix. InterfaceAlias and
    # InterfaceIndex both resolve to the same adapter; -Name is authoritative
    # and the InterfaceDescription is only used for the message.
    foreach ($adapter in (Get-NetResetEligibleAdapter)) {
        # RSS
        try {
            $rss = Get-NetAdapterRss -Name $adapter.Name -ErrorAction Stop
            if ($rss -and $rss.Enabled -eq $false) {
                Enable-NetAdapterRss -Name $adapter.Name -NoRestart -ErrorAction Stop
                [void]$applied.Add("RSS enabled on $($adapter.Name)")
            }
            else {
                [void]$applied.Add("RSS already enabled on $($adapter.Name) (or N/A)")
            }
        }
        catch {
            $msg = $_.Exception.Message
            if ($msg -match 'No MSFT_NetAdapterRssSettingData|not supported|not found') {
                [void]$warn.Add("SKIP - RSS unsupported on $($adapter.Name) ($($adapter.InterfaceDescription))")
            }
            else {
                [void]$warn.Add("RSS on $($adapter.Name): $msg")
            }
        }

        # RSC
        try {
            $rsc = Get-NetAdapterRsc -Name $adapter.Name -ErrorAction Stop
            if ($rsc -and (($rsc.IPv4Enabled -eq $false) -or ($rsc.IPv6Enabled -eq $false))) {
                Set-NetAdapterRsc -Name $adapter.Name -IPv4Enabled $true -IPv6Enabled $true -NoRestart -ErrorAction Stop
                [void]$applied.Add("RSC enabled on $($adapter.Name)")
            }
        }
        catch {
            [void]$warn.Add("RSC on $($adapter.Name): $($_.Exception.Message)")
        }

        # Power management: only act where the NIC actually supports the knob.
        try {
            $pm = Get-NetAdapterPowerManagement -Name $adapter.Name -ErrorAction Stop
            $pmParams = @{}
            foreach ($prop in @('DeviceSleepOnDisconnect', 'SelectiveSuspend')) {
                $val = $pm.$prop
                if ($val -and ([string]$val) -eq 'Enabled') { $pmParams[$prop] = 'Disabled' }
            }
            if ($pmParams.Count -gt 0) {
                Set-NetAdapterPowerManagement -Name $adapter.Name @pmParams -NoRestart -ErrorAction Stop
                [void]$applied.Add("Power saving disabled on $($adapter.Name) ($($pmParams.Keys -join ', '))")
            }
        }
        catch {
            # "Unsupported" is the normal outcome for many NICs - not a warning.
        }
    }

    return [PSCustomObject]@{
        Applied  = @($applied)
        Warnings = @($warn)
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
# Elevation helper
# ═══════════════════════════════════════════════════════════════════════════════

function Get-NetResetElevationCommand {
    <#
    .SYNOPSIS
        Builds the executable + encoded command used to re-run netreset elevated.
    .DESCRIPTION
        Returns a hashtable with Exe (pwsh.exe/powershell.exe) and Encoded
        (base64 -EncodedCommand payload). Separated from the launcher so it can
        be unit-tested without raising a UAC prompt.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ScriptFile,
        [string[]]$ArgParts = @()
    )
    $psName = 'powershell.exe'
    if ($PSVersionTable.PSEdition -eq 'Core') { $psName = 'pwsh.exe' }
    $exe = Join-Path $PSHOME $psName

    $call = 'netreset'
    if ($ArgParts.Count -gt 0) { $call = "netreset $($ArgParts -join ' ')" }
    $inner = ". '$ScriptFile' ; $call"
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($inner))

    return @{ Exe = $exe; Encoded = $encoded }
}

# ═══════════════════════════════════════════════════════════════════════════════
# DNS mode capture / restore helpers + remote-session detection
# ═══════════════════════════════════════════════════════════════════════════════

function Get-NetResetStaticDnsIndexMap {
    <#
    .SYNOPSIS
        Returns an ordered map of InterfaceIndex -> $true for interfaces with a
        manually configured DNS server (registry NameServer value).
    #>
    [CmdletBinding()]
    param()
    $map = [ordered]@{}
    $base = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
    try {
        foreach ($adapter in @(Get-NetAdapter -ErrorAction SilentlyContinue)) {
            if (-not $adapter.InterfaceGuid) { continue }
            $key = Join-Path $base ([string]$adapter.InterfaceGuid)
            $ns = (Get-ItemProperty -LiteralPath $key -Name 'NameServer' -ErrorAction SilentlyContinue).NameServer
            if (-not [string]::IsNullOrWhiteSpace([string]$ns)) {
                $map[[string]$adapter.InterfaceIndex] = $true
            }
        }
    }
    catch { }
    return $map
}

function Get-NetResetDnsRestoreActions {
    <#
    .SYNOPSIS
        Pure decision helper: decides for each backed-up DNS row whether to
        restore static servers, reset to automatic (DHCP), or skip.
    .DESCRIPTION
        Never converts a DHCP-provided DNS row into static DNS.
        - With dns_static.json (new backups): only indexes marked static are restored;
          other rows with addresses are reset to automatic.
        - Legacy backups (no dns_static.json): uses ipinterface.json Dhcp state;
          Dhcp=Disabled => static, Dhcp=Enabled => automatic, unknown => skip.
    #>
    [CmdletBinding()]
    param(
        [object[]]$Entries = @(),
        [hashtable]$StaticDnsByIndex,
        [bool]$StaticMapAvailable = $false,
        [hashtable]$DhcpByIndex
    )
    $actions = New-Object System.Collections.Generic.List[object]
    foreach ($e in @($Entries)) {
        if ($null -eq $e) { continue }
        if ([int]$e.AddressFamily -ne 2) { continue }
        if ([string]$e.InterfaceAlias -like '*Loopback*') { continue }
        $addresses = @($e.ServerAddresses | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
        if ($addresses.Count -eq 0) { continue }
        $idx = [string]$e.InterfaceIndex
        $isStatic = $false
        $known = $false
        $reason = ''
        if ($StaticMapAvailable) {
            $known = $true
            if ($StaticDnsByIndex -and $StaticDnsByIndex.ContainsKey($idx)) { $isStatic = $true }
            $reason = if ($isStatic) { 'static DNS recorded in backup' } else { 'DHCP-assigned DNS recorded in backup' }
        }
        elseif ($DhcpByIndex -and $DhcpByIndex.ContainsKey($idx)) {
            $known = $true
            $isStatic = ([string]$DhcpByIndex[$idx] -ieq 'Disabled')
            $reason = if ($isStatic) { 'legacy backup: static-IP interface' } else { 'legacy backup: DHCP-enabled interface' }
        }
        else {
            $reason = 'no DNS mode information in backup'
        }

        $action = 'Skip'
        if ($known) { if ($isStatic) { $action = 'RestoreStatic' } else { $action = 'ResetAutomatic' } }
        $actions.Add([pscustomobject]@{
                InterfaceIndex  = $e.InterfaceIndex
                InterfaceAlias  = $e.InterfaceAlias
                ServerAddresses = @($addresses)
                Action          = $action
                Reason          = $reason
            })
    }
    return $actions.ToArray()
}

function Test-NetResetRemoteSession {
    <#
    .SYNOPSIS
        Detects common remote sessions (RDP / SSH) where bouncing adapters can
        disconnect the operator.
    #>
    [CmdletBinding()]
    param()
    $reasons = New-Object System.Collections.Generic.List[string]
    if ($env:SESSIONNAME -and $env:SESSIONNAME -match '(?i)^RDP') { $reasons.Add("RDP session ($env:SESSIONNAME)") }
    if ($env:SSH_CONNECTION) { $reasons.Add('SSH session (SSH_CONNECTION set)') }
    elseif ($env:SSH_CLIENT) { $reasons.Add('SSH session (SSH_CLIENT set)') }
    return [pscustomobject]@{
        IsRemote = ($reasons.Count -gt 0)
        Reasons  = @($reasons)
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
# Public: netreset
# ═══════════════════════════════════════════════════════════════════════════════

function netreset {
    <#
    .SYNOPSIS
        Restores Windows 11 networking to a clean/default state, then applies
        only safe, evidence-based optimizations, and validates the result.
    .DESCRIPTION
        A production-grade network recovery tool. It performs, in order:
        preflight + elevation, timestamped backup (+Hosts backup, +session
        log), Winsock reset, TCP/IP reset, Hosts reset, DNS cache flush +
        automatic DNS on DHCP-managed interfaces, DHCP renew with address
        verification, neighbor/ARP cache flush, primary-physical-adapter
        recovery with link/IPv4/gateway waits, route inspection, Hiddify-aware
        proxy handling, optional firewall reset, safe service reporting,
        Microsoft-default optimization and layered validation (physical ->
        gateway -> DNS -> direct/Https) with one bounded auto-recovery pass.

        Virtual, VPN and hypervisor adapters (Hyper-V, WSL, VMware, VirtualBox,
        GameLoop/TxGameAssistant, Hiddify/WireSock, Npcap, sing-tun/Wintun,
        Tailscale, ZeroTier, Bluetooth PAN, ...) are preserved by default and
        never deleted. Adapters the user deliberately disabled are left
        untouched. When Hiddify (or another loopback proxy/VPN) is active its
        configuration is preserved and direct-Internet probes are reported as
        NOT TESTED instead of FAIL.

        Requires Administrator. When launched from a non-elevated session it
        re-launches itself elevated (UAC prompt) unless -Diagnostics is used.
    .PARAMETER RestartComputer
        Restart the machine when the run finishes (default: $false). Pass
        -RestartComputer $true to restart. A reboot is required for the
        Winsock / TCP-IP stack reset to take full effect.
    .PARAMETER Reboot
        Alias-style opt-in for -RestartComputer $true (i.e. netreset -Reboot).
        No automatic reboot or countdown happens unless one of these is given.
    .PARAMETER ResetOnly
        Skip the optimization phase; only reset and validate.
    .PARAMETER Optimize
        Explicitly request the optimization phase (it already runs by default;
        use this to override -ResetOnly).
    .PARAMETER Diagnostics
        Read-only mode: detect and report the current state, change nothing and
        do not require Administrator.
    .PARAMETER ResetFirewall
        Also reset Windows Defender Firewall to its defaults. This removes all
        custom rules, so it is opt-in. The previous policy is exported to the
        backup folder as firewall.wfw and can be re-imported with
        netreset-restore.
    .PARAMETER SkipAdapterRestart
        Do not disable/enable physical adapters. Useful when the active link is
        a USB-tethered (RNDIS) device that is awkward to re-enumerate.
    .PARAMETER AllowRemoteSession
        Explicit opt-in required to run inside an RDP/SSH session (adapter
        restart is automatically skipped unless you override it).
    .EXAMPLE
        netreset -WhatIf
        Full reset + optimization. No automatic reboot; reports whether a
        reboot is required.
    .EXAMPLE
        netreset -Reboot
        Full reset + optimization, then restart the computer.
    .EXAMPLE
        netreset -ResetOnly
        Reset only, no optimization, no restart.
    .EXAMPLE
        netreset -Diagnostics
        Show the current network state without changing anything.
    .EXAMPLE
        netreset -SkipAdapterRestart -ResetFirewall
        Reset everything except the adapter bounce, and also reset the firewall.
    .NOTES
        Windows 11, Windows PowerShell 5.1 and PowerShell 7.x compatible.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [bool]$RestartComputer = $false,
        [switch]$Reboot,
        [switch]$ResetOnly,
        [switch]$Optimize,
        [switch]$Diagnostics,
        [switch]$ResetFirewall,
        [switch]$SkipAdapterRestart,
        [switch]$AllowRemoteSession
    )

    $ErrorActionPreference = 'Stop'

    # ------------------------------------------------------------------ banner
    Write-Host ""
    Write-Host "╔══════════════════════════════════════════════════╗" -ForegroundColor Cyan
    Write-Host "║            N13 WINDOWS NETWORK RESET             ║" -ForegroundColor Cyan
    Write-Host "╚══════════════════════════════════════════════════╝" -ForegroundColor Cyan

    # ------------------------------------------------------- diagnostics mode
    if ($Diagnostics) {
        Write-Host ""
        Write-Host "Diagnostics mode - read only, no changes will be made." -ForegroundColor Yellow

        $snap = Get-NetResetSnapshot
        Show-NetResetSnapshot -Phase 'BEFORE' -Snapshot $snap

        Write-Host ""
        Write-Host "--- Adapters ---" -ForegroundColor Cyan
        try {
            Get-NetAdapter -IncludeHidden -ErrorAction SilentlyContinue |
                Select-Object Name, InterfaceDescription, Status, LinkSpeed, Virtual |
                Format-Table -AutoSize | Out-Host
        }
        catch { Write-NetResetStatus -Status WARN -Message 'Adapter enumeration failed' }

        Write-Host "--- DNS servers ---" -ForegroundColor Cyan
        try {
            Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Select-Object InterfaceAlias, ServerAddresses | Format-Table -AutoSize | Out-Host
        }
        catch { Write-NetResetStatus -Status WARN -Message 'DNS enumeration failed' }

        Write-Host "--- Default routes ---" -ForegroundColor Cyan
        try {
            Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
                Select-Object InterfaceAlias, NextHop, RouteMetric, InterfaceMetric |
                Format-Table -AutoSize | Out-Host
        }
        catch { Write-NetResetStatus -Status WARN -Message 'Route enumeration failed' }

        Write-Host "--- Networking services ---" -ForegroundColor Cyan
        try {
            Get-Service -Name ($script:NetResetRestartableServices + $script:NetResetReportServices) -ErrorAction SilentlyContinue |
                Select-Object Name, Status, StartType | Format-Table -AutoSize | Out-Host
        }
        catch { }

        Write-Host "--- Primary adapter / VPN awareness ---" -ForegroundColor Cyan
        $diagPrimary = Get-NetResetPrimaryAdapter
        if ($diagPrimary) {
            Write-Host ("Primary: {0} ({1}), ifIndex {2}, {3}, MAC {4}" -f `
                $diagPrimary.Alias, $diagPrimary.Description, $diagPrimary.Index, $diagPrimary.Status, $diagPrimary.MacAddress)
        }
        else { Write-Host "Primary: n/a (no physical adapter detected)" -ForegroundColor Yellow }
        if (Test-NetResetHiddifyActive) { Write-Host "Hiddify / Proxy: ACTIVE (would be preserved)" -ForegroundColor Yellow }
        else { Write-Host "Hiddify / Proxy: not active" }
        try {
            if (Test-Path -LiteralPath $script:NetResetHostsPath) {
                if (Test-NetResetHostsClean -Path $script:NetResetHostsPath) { Write-Host "Hosts: clean (Windows default shape)" }
                else {
                    $n = @(Get-Content -LiteralPath $script:NetResetHostsPath -ErrorAction SilentlyContinue | Where-Object { $_ -match '\S' -and $_ -notmatch '^\s*#' }).Count
                    Write-Host ("Hosts: {0} active custom mapping(s)" -f $n) -ForegroundColor Yellow
                }
            }
        }
        catch { }

        $conn = Test-NetResetConnectivity -Gateway $snap.PrimaryGateway
        Write-Host ""
        Write-Host "--- Connectivity ---" -ForegroundColor Cyan
        Write-Host ("Loopback:   {0}" -f (Get-NetResetBool $conn.Localhost))
        Write-Host ("Gateway:    {0}" -f (Get-NetResetBool $conn.Gateway))
        if ($conn.Dns) { Write-Host ("DNS:        OK ({0} ms)" -f $conn.DnsMs) }
        else { Write-Host "DNS:        FAILED" -ForegroundColor Red }
        Write-Host ("Internet:   {0}" -f (Get-NetResetBool $conn.Internet))
        Write-Host ("HTTPS:      {0}" -f (Get-NetResetBool $conn.Https))
        if ($null -ne $conn.LatencyMs) { Write-Host ("Latency:    {0} ms" -f $conn.LatencyMs) }
        if ($null -ne $conn.PacketLoss) { Write-Host ("Packet loss:{0} %" -f $conn.PacketLoss) }
        Write-Host ""
        return
    }

    # ------------------------------------------- remote session protection
    $remoteInfo = Test-NetResetRemoteSession
    if ($remoteInfo.IsRemote -and -not $AllowRemoteSession) {
        Write-NetResetStatus -Status FAIL -Message ("Remote session detected ({0}). Refusing to reset networking because adapter/DHCP changes can disconnect this session." -f ($remoteInfo.Reasons -join '; '))
        Write-Host "Run locally on the machine, or re-run with -AllowRemoteSession (adapter restart is then skipped unless explicitly overridden)." -ForegroundColor Yellow
        return
    }
    if ($remoteInfo.IsRemote -and $AllowRemoteSession -and -not $SkipAdapterRestart) {
        Write-NetResetStatus -Status WARN -Message 'Remote session allowed (-AllowRemoteSession): adapter restart is skipped automatically.'
        $SkipAdapterRestart = $true
    }

    # ------------------------------------------------------------ WhatIf preview
    if ($WhatIfPreference) {
        $null = $PSCmdlet.ShouldProcess($env:COMPUTERNAME, 'Reset Winsock/TCP-IP/Hosts/DNS/DHCP/ARP/adapters and optimize TCP defaults')
        return
    }

    # ---------------------------------------------------------------- preflight
    $totalSteps = 15

    $failures = 0
    $rebootRequired = $false
    $backupPath = ''
    $primary = $null
    $stageStatus = [ordered]@{ Winsock = 'SKIP'; TcpIp = 'SKIP'; Hosts = 'SKIP'; DNS = 'SKIP'; DHCP = 'SKIP' }
    $tcpipReason = ''
    $doReboot = [bool]($Reboot -or $RestartComputer)
    $isAdmin = (New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

    Write-NetResetStep -Number 1 -Total $totalSteps -Title 'Preflight'

    if (-not $isAdmin) {
        Write-NetResetStatus -Status WARN -Message 'Not running as Administrator.'
        Write-Host ""
        Write-Host "🔐 Network reset needs Administrator rights - requesting elevation (UAC)..." -ForegroundColor Cyan

        $scriptFile = $MyInvocation.MyCommand.ScriptBlock.File
        if (-not $scriptFile) { $scriptFile = $PROFILE }

        $argParts = @()
        if ($doReboot) { $argParts += '-Reboot' }
        if ($ResetOnly) { $argParts += '-ResetOnly' }
        if ($Optimize) { $argParts += '-Optimize' }
        if ($ResetFirewall) { $argParts += '-ResetFirewall' }
        if ($SkipAdapterRestart) { $argParts += '-SkipAdapterRestart' }

        $elev = Get-NetResetElevationCommand -ScriptFile $scriptFile -ArgParts $argParts
        try {
            Start-Process -FilePath $elev.Exe -Verb RunAs -ArgumentList '-NoExit', '-EncodedCommand', $elev.Encoded -ErrorAction Stop | Out-Null
            Write-NetResetStatus -Status OK -Message 'Elevated session launched. Continue there.'
        }
        catch {
            Write-NetResetStatus -Status FAIL -Message "Elevation declined or failed: $($_.Exception.Message)"
            Write-Host ""
            Write-Host "No changes were made. Re-run netreset from an elevated PowerShell window." -ForegroundColor Yellow
        }
        return
    }

    # Required cmdlets - abort early with a clear message rather than crashing.
    $required = @('Get-NetAdapter', 'Get-NetIPInterface', 'Get-DnsClientServerAddress', 'Get-NetRoute')
    $missing = @($required | Where-Object { -not (Test-NetResetCommand $_) })
    if ($missing.Count -gt 0) {
        Write-NetResetStatus -Status FAIL -Message "Required cmdlets missing: $($missing -join ', ')"
        return
    }
    Write-NetResetStatus -Status OK -Message 'Administrator privileges confirmed.'
    Write-NetResetStatus -Status OK -Message ("OS: {0} (build {1}), PowerShell {2}" -f (Get-CimInstance Win32_OperatingSystem).Caption, (Get-CimInstance Win32_OperatingSystem).Version, $PSVersionTable.PSVersion)

    # Explicit confirmation before any change (ConfirmImpact=High prompts by default;
    # -Confirm:$false bypasses the prompt for deliberately unattended runs).
    $confirmScope = 'Reset Winsock, TCP/IP, Hosts, DNS/DHCP, ARP, adapters, WinHTTP proxy; optimize TCP defaults; validate connectivity'
    if ($ResetFirewall) { $confirmScope += '; reset Windows Firewall' }
    if ($SkipAdapterRestart) { $confirmScope += '; adapter restart skipped' }
    if (-not $PSCmdlet.ShouldProcess($env:COMPUTERNAME, $confirmScope)) {
        Write-NetResetStatus -Status SKIP -Message 'Cancelled - no changes were made.'
        return
    }

    $snapBefore = Get-NetResetSnapshot
    Show-NetResetSnapshot -Phase 'BEFORE' -Snapshot $snapBefore

    # ------------------------------------------------------------------ backup
    Write-NetResetStep -Number 2 -Total $totalSteps -Title 'Backup'
    $backupPath = New-NetResetBackup
    if ($backupPath) {
        $fileCount = @(Get-ChildItem -Path $backupPath -File -ErrorAction SilentlyContinue).Count
        Write-NetResetStatus -Status OK -Message ("Backup saved ({0} files): {1}" -f $fileCount, $backupPath)
        $staticDns = Get-NetResetStaticDnsCount
        if ($staticDns -gt 0) {
            Write-NetResetStatus -Status INFO -Message "$staticDns interface(s) carry static DNS (captured in dns.json)."
        }
    }
    else {
        Write-NetResetStatus -Status FAIL -Message 'Backup could not be created - aborting to avoid an unrecoverable change.'
        return
    }
    Write-NetResetLog -Message ("Backup completed: {0}" -f $backupPath)

    # Select the single physical adapter used for every later stage so the
    # reset and the validation can never drift onto a virtual/VPN interface.
    $primary = Get-NetResetPrimaryAdapter
    if ($primary) {
        Write-NetResetStatus -Status OK -Message ("Primary adapter: {0} ({1}), ifIndex {2}, MAC {3}, link {4}, status {5}" -f `
            $primary.Alias, $primary.Description, $primary.Index, $primary.MacAddress, $primary.LinkSpeed, $primary.Status)
        Write-NetResetLog -Message ("Primary adapter: {0} ifIndex {1} desc [{2}] MAC {3} link {4} status {5} gw {6}" -f `
            $primary.Alias, $primary.Index, $primary.Description, $primary.MacAddress, $primary.LinkSpeed, $primary.Status, $primary.Gateway)
    }
    else {
        Write-NetResetStatus -Status WARN -Message 'No physical adapter detected - adapter-scoped stages will be skipped.'
        Write-NetResetLog -Message 'WARN: no primary physical adapter detected.'
    }

    # ----------------------------------------------------------------- winsock
    Write-NetResetStep -Number 3 -Total $totalSteps -Title 'Winsock'
    $ws = Invoke-NetResetNativeCapture -FilePath 'netsh.exe' -Arguments @('winsock', 'reset')
    Write-NetResetLog -Message ("netsh winsock reset -> exit {0}; stdout=[{1}]; stderr=[{2}]" -f $ws.ExitCode, (Get-NetResetSafeText $ws.Stdout).Trim(), (Get-NetResetSafeText $ws.Stderr).Trim())
    if ($ws.ExitCode -eq 0) {
        Write-NetResetStatus -Status OK -Message 'Winsock catalog reset.'
        Write-NetResetStatus -Status INFO -Message 'Reboot required to fully apply the Winsock reset.'
        $rebootRequired = $true
        $stageStatus.Winsock = 'PASS'
    }
    else {
        $detail = ((Get-NetResetSafeText $ws.Stdout) + ' ' + (Get-NetResetSafeText $ws.Stderr)).Trim()
        if ([string]::IsNullOrWhiteSpace($detail)) { $detail = 'no output captured' }
        Write-NetResetStatus -Status FAIL -Message ("netsh winsock reset failed (exit {0}): {1}" -f $ws.ExitCode, $detail)
        $failures++
        $stageStatus.Winsock = 'FAIL'
    }

    # ----------------------------------------------------------------- tcp/ip
    # ROOT CAUSE of the historic "exit 1": current Windows 11 builds accept
    # only bare "netsh int ip reset" (Usage: reset / Parameters: none). The
    # old "netsh int ip reset <logfile>" syntax is rejected with exit 1, so
    # the log-file argument is no longer passed. Output is captured so the
    # real reason is always visible instead of a bare exit code.
    Write-NetResetStep -Number 4 -Total $totalSteps -Title 'TCP/IP'
    $ipLog = Join-Path $backupPath 'ipreset.log'
    $ip = Invoke-NetResetNativeCapture -FilePath 'netsh.exe' -Arguments @('int', 'ip', 'reset')
    try { "exit=$($ip.ExitCode)`r`nSTDOUT:`r`n$($ip.Stdout)`r`nSTDERR:`r`n$($ip.Stderr)" | Set-Content -LiteralPath $ipLog -Encoding UTF8 -ErrorAction SilentlyContinue } catch { }
    Write-NetResetLog -Message ("netsh int ip reset -> exit {0}; stdout=[{1}]; stderr=[{2}]" -f $ip.ExitCode, (Get-NetResetSafeText $ip.Stdout).Trim(), (Get-NetResetSafeText $ip.Stderr).Trim())
    # Exit code alone is not the verdict: on this Windows 11 build netsh exits
    # 1 when a single protected/non-present component reports "Access is
    # denied" while all ~33 other operations report OK. Classify the output.
    $tcp = Get-NetResetTcpIpClassification -ExitCode $ip.ExitCode -Stdout $ip.Stdout -Stderr $ip.Stderr
    $stageStatus.TcpIp = $tcp.Verdict
    $tcpipReason = $tcp.Reason
    Write-NetResetLog -Message ("TCP/IP classification: {0} ({1})" -f $tcp.Verdict, $tcp.Reason)
    if ($tcp.Verdict -eq 'PASS') {
        Write-NetResetStatus -Status OK -Message 'TCP/IP stack reset to installation defaults (reboot required to fully apply).'
        $rebootRequired = $true
    }
    elseif ($tcp.Verdict -eq 'PARTIAL') {
        Write-NetResetStatus -Status WARN -Message ("TCP/IP reset partially completed: {0}" -f $tcp.Reason)
        Write-NetResetStatus -Status INFO -Message 'Windows protected component returned Access Denied; other TCP/IP operations completed successfully.'
        Write-NetResetStatus -Status INFO -Message 'Skipping per-family fallback (same protected component would refuse again); reboot required to apply.'
        $rebootRequired = $true
    }
    else {
        $detail = ((Get-NetResetSafeText $ip.Stdout) + ' ' + (Get-NetResetSafeText $ip.Stderr)).Trim()
        if ([string]::IsNullOrWhiteSpace($detail)) { $detail = 'no output captured' }
        Write-NetResetStatus -Status WARN -Message ("netsh int ip reset returned exit {0}: {1}" -f $ip.ExitCode, $detail)
        Write-NetResetStatus -Status INFO -Message 'Trying per-family fallback: netsh int ipv4 reset + netsh int ipv6 reset.'
        $v4 = Invoke-NetResetNativeCapture -FilePath 'netsh.exe' -Arguments @('int', 'ipv4', 'reset')
        $v6 = Invoke-NetResetNativeCapture -FilePath 'netsh.exe' -Arguments @('int', 'ipv6', 'reset')
        Write-NetResetLog -Message ("fallback ipv4 reset -> exit {0} [{1} {2}]" -f $v4.ExitCode, (Get-NetResetSafeText $v4.Stdout).Trim(), (Get-NetResetSafeText $v4.Stderr).Trim())
        Write-NetResetLog -Message ("fallback ipv6 reset -> exit {0} [{1} {2}]" -f $v6.ExitCode, (Get-NetResetSafeText $v6.Stdout).Trim(), (Get-NetResetSafeText $v6.Stderr).Trim())
        if ($v4.ExitCode -eq 0 -and $v6.ExitCode -eq 0) {
            Write-NetResetStatus -Status OK -Message 'TCP/IP stack reset via IPv4+IPv6 fallback (reboot required to fully apply).'
            $rebootRequired = $true
        }
        else {
            Write-NetResetStatus -Status FAIL -Message ("TCP/IP reset failed (ip exit {0}, ipv4 exit {1}, ipv6 exit {2}). Stack may already be at defaults or require reboot." -f $ip.ExitCode, $v4.ExitCode, $v6.ExitCode)
            $failures++
        }
    }

    # ------------------------------------------------------------------- hosts
    # Order matters: Hosts -> DNS flush -> DHCP/adapter recovery -> validation,
    # so stale Hosts entries can never confuse the later checks.
    Write-NetResetStep -Number 5 -Total $totalSteps -Title 'Hosts'
    try {
        $hostsBackup = Join-Path $backupPath 'hosts.backup'
        if (Test-Path -LiteralPath $script:NetResetHostsPath) {
            if (-not (Test-Path -LiteralPath $hostsBackup)) {
                Copy-Item -LiteralPath $script:NetResetHostsPath -Destination $hostsBackup -Force -ErrorAction Stop
            }
            if (Test-NetResetHostsClean -Path $script:NetResetHostsPath) {
                Write-NetResetStatus -Status OK -Message 'Hosts file already clean - left untouched.'
                Write-NetResetLog -Message 'Hosts: already clean.'
            }
            else {
                $beforeHash = ''
                try { $beforeHash = (Get-FileHash -LiteralPath $script:NetResetHostsPath -Algorithm SHA256 -ErrorAction Stop).Hash } catch { }
                Get-NetResetHostsDefaultContent | Set-Content -LiteralPath $script:NetResetHostsPath -Encoding ASCII -Force -ErrorAction Stop
                $afterHash = ''
                try { $afterHash = (Get-FileHash -LiteralPath $script:NetResetHostsPath -Algorithm SHA256 -ErrorAction Stop).Hash } catch { }
                try { $afterHash | Set-Content -LiteralPath (Join-Path $backupPath 'hosts.restored.sha256') -Encoding UTF8 -ErrorAction SilentlyContinue } catch { }
                $custom = @((Get-Content -LiteralPath $hostsBackup -ErrorAction SilentlyContinue | Where-Object { $_ -match '\S' -and $_ -notmatch '^\s*#' }).Count)
                Write-NetResetStatus -Status OK -Message ("Hosts restored to Windows default ({0} custom mapping(s) removed; backup: hosts.backup)." -f $custom)
                Write-NetResetLog -Message ("Hosts restored. before={0} after={1} removed={2}" -f $beforeHash, $afterHash, $custom)
            }
            # Readability check
            try {
                $null = Get-Content -LiteralPath $script:NetResetHostsPath -TotalCount 1 -ErrorAction Stop
                Write-NetResetStatus -Status OK -Message 'Hosts file verified readable.'
            }
            catch {
                Write-NetResetStatus -Status FAIL -Message ("Hosts file not readable: {0}" -f $_.Exception.Message)
                $failures++
            }
        }
        else {
            Get-NetResetHostsDefaultContent | Set-Content -LiteralPath $script:NetResetHostsPath -Encoding ASCII -Force -ErrorAction Stop
            Write-NetResetStatus -Status OK -Message 'Hosts file was missing - clean default created.'
            Write-NetResetLog -Message 'Hosts: missing, default created.'
        }
        $stageStatus.Hosts = 'PASS'
    }
    catch {
        Write-NetResetStatus -Status FAIL -Message ("Hosts reset failed: {0}" -f $_.Exception.Message)
        Write-NetResetLog -Message ("Hosts FAILED: {0}" -f $_.Exception.Message)
        $failures++
        $stageStatus.Hosts = 'FAIL'
    }

    # -------------------------------------------------------------------- dns
    Write-NetResetStep -Number 6 -Total $totalSteps -Title 'DNS'
    $flushed = $false
    try {
        if (Test-NetResetCommand 'Clear-DnsClientCache') { Clear-DnsClientCache -ErrorAction Stop; $flushed = $true }
    }
    catch { }
    if (-not $flushed) {
        $code = Invoke-NetResetNative -FilePath 'ipconfig.exe' -Arguments @('/flushdns') -Quiet
        if ($code -eq 0) { $flushed = $true }
    }
    if ($flushed) {
        Write-NetResetStatus -Status OK -Message 'DNS resolver cache flushed.'
        Write-NetResetLog -Message 'DNS cache flushed.'
        $stageStatus.DNS = 'PASS'
    }
    else { Write-NetResetStatus -Status WARN -Message 'Could not flush DNS cache.'; $stageStatus.DNS = 'PARTIAL' }

    # Only DHCP-managed interfaces are returned to automatic DNS. Interfaces
    # with Dhcp=Disabled are static by user intent and are preserved.
    $dnsReset = 0
    $dnsPreserved = 0
    foreach ($adapter in (Get-NetResetEligibleAdapter)) {
        $isDhcp = $false
        try {
            $ii = Get-NetIPInterface -InterfaceIndex $adapter.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($ii -and $ii.Dhcp -eq 'Enabled') { $isDhcp = $true }
        }
        catch { }
        if (-not $isDhcp) { $dnsPreserved++; continue }
        try {
            Set-DnsClientServerAddress -InterfaceIndex $adapter.InterfaceIndex -ResetServerAddresses -ErrorAction Stop
            $dnsReset++
        }
        catch {
            Write-NetResetStatus -Status WARN -Message "DNS reset failed on $($adapter.Name): $($_.Exception.Message)"
        }
    }
    if ($dnsReset -gt 0) {
        Write-NetResetStatus -Status OK -Message "DHCP-managed DNS restored to automatic on $dnsReset interface(s)."
        Write-NetResetLog -Message ("DNS reset to automatic on {0} interface(s)." -f $dnsReset)
    }
    else {
        Write-NetResetStatus -Status SKIP -Message 'No DHCP-managed physical interface needed a DNS change.'
    }
    if ($dnsPreserved -gt 0) {
        Write-NetResetStatus -Status INFO -Message "$dnsPreserved static-IP interface(s) DNS preserved by intent."
    }
    # Verify DNS configuration on the primary adapter.
    if ($primary) {
        try {
            $pd = Get-DnsClientServerAddress -InterfaceIndex $primary.Index -AddressFamily IPv4 -ErrorAction SilentlyContinue
            if ($pd -and $pd.ServerAddresses.Count -gt 0) {
                Write-NetResetStatus -Status INFO -Message ("Primary DNS now: {0}" -f ($pd.ServerAddresses -join ', '))
            }
            else {
                Write-NetResetStatus -Status INFO -Message 'Primary DNS now: automatic (none set - will come from DHCP).'
            }
        }
        catch { }
    }

    # ------------------------------------------------------------------- dhcp
    Write-NetResetStep -Number 7 -Total $totalSteps -Title 'DHCP'
    $dhcpDone = 0
    $dhcpSkipped = 0
    foreach ($adapter in (Get-NetResetEligibleAdapter)) {
        $if = $null
        try {
            $if = Get-NetIPInterface -InterfaceIndex $adapter.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -First 1
        }
        catch { }
        if ($if -and $if.Dhcp -eq 'Enabled') {
            $rel = Invoke-NetResetNativeCapture -FilePath 'ipconfig.exe' -Arguments @('/release', $adapter.Name)
            Start-Sleep -Seconds 2
            $ren = Invoke-NetResetNativeCapture -FilePath 'ipconfig.exe' -Arguments @('/renew', $adapter.Name)
            Write-NetResetLog -Message ("DHCP {0}: release exit {1}, renew exit {2}" -f $adapter.Name, $rel.ExitCode, $ren.ExitCode)
            if ($ren.ExitCode -eq 0) {
                # Wait up to ~30s for a non-APIPA address on this interface.
                $gotIp = $false
                $deadline = (Get-Date).AddSeconds(30)
                while ((Get-Date) -lt $deadline) {
                    try {
                        $cur = Get-NetIPAddress -InterfaceIndex $adapter.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                            Where-Object { $_.IPAddress -notmatch '^(169\.254\.|127\.)' } | Select-Object -First 1
                        if ($cur) { $gotIp = $true; break }
                    }
                    catch { }
                    Start-Sleep -Seconds 2
                }
                if ($gotIp) {
                    Write-NetResetStatus -Status OK -Message ("DHCP lease renewed on {0} ({1})." -f $adapter.Name, $cur.IPAddress)
                    $dhcpDone++
                }
                else {
                    Write-NetResetStatus -Status WARN -Message ("DHCP renew on {0} returned exit 0 but no IPv4 address yet." -f $adapter.Name)
                    $dhcpDone++
                }
            }
            else {
                Write-NetResetStatus -Status WARN -Message ("DHCP renew on {0} failed (release exit {1}, renew exit {2})." -f $adapter.Name, $rel.ExitCode, $ren.ExitCode)
                $failures++
            }
        }
        else {
            $dhcpSkipped++
        }
    }
    if ($dhcpDone -gt 0) { Write-NetResetStatus -Status OK -Message "DHCP lease released/renewed on $dhcpDone interface(s)."; $stageStatus.DHCP = 'PASS' }
    else { Write-NetResetStatus -Status SKIP -Message 'No DHCP-enabled physical interface found.' }
    if ($dhcpSkipped -gt 0) { Write-NetResetStatus -Status INFO -Message "$dhcpSkipped interface(s) use static IP - left unchanged." }

    # -------------------------------------------------------------- neighbors
    Write-NetResetStep -Number 8 -Total $totalSteps -Title 'Neighbors'
    $arpPerm = 0
    try {
        $arpPerm = @(arp -a | Select-String -Pattern 'static' -SimpleMatch).Count
    }
    catch { }
    $code = Invoke-NetResetNative -FilePath 'netsh.exe' -Arguments @('interface', 'ip', 'delete', 'arpcache') -Quiet
    if ($code -eq 0) { Write-NetResetStatus -Status OK -Message 'IPv4 ARP cache cleared (dynamic entries).' }
    else { Write-NetResetStatus -Status WARN -Message "ARP cache clear returned exit $code." }
    if ($arpPerm -gt 0) {
        Write-NetResetStatus -Status INFO -Message "$arpPerm static ARP entries detected - permanent entries preserved."
    }
    else {
        Write-NetResetStatus -Status INFO -Message 'Permanent/static ARP entries preserved (none removed).'
    }
    Write-NetResetLog -Message ("ARP clear exit {0}; static entries seen: {1}" -f $code, $arpPerm)

    try {
        $stale = @(Get-NetNeighbor -AddressFamily IPv6 -ErrorAction SilentlyContinue |
                Where-Object { $_.State -ne 'Permanent' -and $_.IPAddress -notmatch '^(fe80|ff00)' })
        if ($stale.Count -gt 0) {
            $stale | Remove-NetNeighbor -Confirm:$false -ErrorAction SilentlyContinue
            Write-NetResetStatus -Status OK -Message "IPv6 neighbor cache cleared ($($stale.Count) entries)."
        }
        else {
            Write-NetResetStatus -Status SKIP -Message 'No non-permanent IPv6 neighbors to clear.'
        }
    }
    catch {
        Write-NetResetStatus -Status SKIP -Message 'IPv6 neighbor cache not available on this build.'
    }

    # --------------------------------------------------------------- adapters
    Write-NetResetStep -Number 9 -Total $totalSteps -Title 'Adapter Recovery'
    if ($SkipAdapterRestart) {
        Write-NetResetStatus -Status SKIP -Message 'Adapter restart skipped (-SkipAdapterRestart).'
    }
    else {
        $targets = Get-NetResetEligibleAdapter
        # Always bounce the primary adapter first so recovery is deterministic.
        if ($primary) {
            $targets = @($targets | Where-Object { $_.Name -eq $primary.Alias }) + @($targets | Where-Object { $_.Name -ne $primary.Alias })
            $targets = @($targets | Where-Object { $_ })
        }
        if ($targets.Count -eq 0) {
            Write-NetResetStatus -Status SKIP -Message 'No eligible physical adapter to restart.'
        }
        else {
            foreach ($adapter in $targets) {
                Write-Host ("       -> {0}: disabling..." -f $adapter.Name) -ForegroundColor DarkGray
                try {
                    Disable-NetAdapter -Name $adapter.Name -Confirm:$false -ErrorAction Stop
                    $deadline = (Get-Date).AddSeconds(10)
                    do {
                        Start-Sleep -Milliseconds 400
                        $st = (Get-NetAdapter -Name $adapter.Name -ErrorAction SilentlyContinue).Status
                    } while ($st -ne 'Disabled' -and (Get-Date) -lt $deadline)

                    Write-Host ("       -> {0}: enabling..." -f $adapter.Name) -ForegroundColor DarkGray
                    Enable-NetAdapter -Name $adapter.Name -Confirm:$false -ErrorAction Stop
                    # Layered wait: link -> IPv4 -> gateway (never declare Up
                    # from the adapter state alone).
                    $ready = Wait-NetResetAdapterReady -Alias $adapter.Name -TimeoutSec 45
                    Write-NetResetLog -Message ("Adapter {0} ready: up={1} ipv4={2} gw={3}" -f $adapter.Name, $ready.AdapterUp, $ready.IPv4, $ready.Gateway)
                    if ($ready.Ok) {
                        Write-NetResetStatus -Status OK -Message ("{0} is Up ({1}, gw {2})." -f $adapter.Name, $ready.IPv4, $ready.Gateway)
                        # Gateway reachability before leaving this stage.
                        if ($ready.Gateway) {
                            $g = Test-NetResetPing -Target $ready.Gateway -Count 2
                            if ($g.Ok) { Write-NetResetStatus -Status OK -Message ("Gateway {0} reachable." -f $ready.Gateway) }
                            else { Write-NetResetStatus -Status WARN -Message ("Gateway {0} not answering ping yet." -f $ready.Gateway) }
                        }
                    }
                    elseif ($ready.AdapterUp -and $ready.IPv4) {
                        Write-NetResetStatus -Status WARN -Message ("{0} is Up ({1}) but no default gateway yet." -f $adapter.Name, $ready.IPv4)
                    }
                    elseif ($ready.AdapterUp) {
                        Write-NetResetStatus -Status WARN -Message ("{0} link is up but waiting for DHCP address." -f $adapter.Name)
                    }
                    else {
                        $st = (Get-NetAdapter -Name $adapter.Name -ErrorAction SilentlyContinue).Status
                        Write-NetResetStatus -Status WARN -Message ("{0} did not come back yet (state: {1})." -f $adapter.Name, $st)
                    }
                }
                catch {
                    Write-NetResetStatus -Status WARN -Message "Adapter $($adapter.Name) restart failed: $($_.Exception.Message)"
                }
            }
        }
        # Report what was intentionally left alone.
        try {
            $disabled = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object Status -eq 'Disabled')
            if ($disabled.Count -gt 0) {
                Write-NetResetStatus -Status INFO -Message ("Left disabled (user choice): {0}" -f (($disabled | ForEach-Object { $_.Name }) -join ', '))
            }
            $virtual = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Virtual -eq $true -and $_.Status -eq 'Up' })
            if ($virtual.Count -gt 0) {
                Write-NetResetStatus -Status INFO -Message ("Preserved virtual/VPN adapters: {0}" -f (($virtual | ForEach-Object { $_.Name }) -join ', '))
            }
        }
        catch { }
    }

    # ----------------------------------------------------------------- routes
    Write-NetResetStep -Number 10 -Total $totalSteps -Title 'Routes'
    try {
        $def4 = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceAlias -notlike '*Loopback*' })
        $persist = @(Get-NetRoute -PolicyStore PersistentStore -ErrorAction SilentlyContinue | Where-Object { $_.DestinationPrefix -eq '0.0.0.0/0' })
        Write-NetResetLog -Message ("Routes: {0} default-v4 entries; persistent defaults: {1}" -f $def4.Count, $persist.Count)
        foreach ($r in $def4) {
            $ad = Get-NetAdapter -Name $r.InterfaceAlias -ErrorAction SilentlyContinue
            $kind = 'physical'
            if ($ad -and $ad.Virtual) { $kind = 'virtual/VPN (preserved)' }
            Write-NetResetStatus -Status INFO -Message ("Default route via {0} -> {1} [{2}]." -f $r.InterfaceAlias, $r.NextHop, $kind)
        }
        $primaryRoute = $false
        if ($primary) {
            $primaryRoute = [bool]($def4 | Where-Object { $_.InterfaceAlias -eq $primary.Alias })
        }
        if ($primary -and -not $primaryRoute) {
            Write-NetResetStatus -Status WARN -Message ("Primary adapter {0} has no default route - refreshing DHCP instead of forcing a route." -f $primary.Alias)
            $null = Invoke-NetResetNative -FilePath 'ipconfig.exe' -Arguments @('/renew', $primary.Alias) -Quiet
            Start-Sleep -Seconds 5
            $def4b = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceAlias -eq $primary.Alias })
            if ($def4b.Count -gt 0) {
                Write-NetResetStatus -Status OK -Message ("Default route restored via {0} -> {1}." -f $primary.Alias, $def4b[0].NextHop)
            }
            else {
                Write-NetResetStatus -Status WARN -Message 'Default route still missing - will re-check after reboot/recovery.'
            }
        }
        elseif ($def4.Count -gt 0) {
            Write-NetResetStatus -Status OK -Message 'Default route verified.'
        }
        else {
            Write-NetResetStatus -Status WARN -Message 'No default IPv4 route found.'
        }
        if ($persist.Count -gt 0) {
            Write-NetResetStatus -Status INFO -Message ("{0} persistent default route(s) left untouched." -f $persist.Count)
        }
        # No route is ever deleted here: VPN/virtual routes belong to their apps.
    }
    catch {
        Write-NetResetStatus -Status WARN -Message ("Route inspection failed: {0}" -f $_.Exception.Message)
    }

    # ------------------------------------------------------------------ proxy
    # Hiddify-aware: when a local-proxy VPN is active the WinINET proxy IS the
    # connection OpenCode needs. It is backed up, reported, and preserved -
    # never destroyed. Only a truly direct machine gets its proxy reset.
    Write-NetResetStep -Number 11 -Total $totalSteps -Title 'Proxy'
    $hiddify = Test-NetResetHiddifyActive
    if ($hiddify) {
        Write-NetResetStatus -Status SKIP -Message 'Active Hiddify/local-proxy detected - WinINET and WinHTTP proxy configuration PRESERVED.'
        Write-NetResetLog -Message 'Proxy: Hiddify active, WinINET and WinHTTP configuration preserved.'
    }
    else {
        $code = Invoke-NetResetNative -FilePath 'netsh.exe' -Arguments @('winhttp', 'reset', 'proxy') -Quiet
        if ($code -eq 0) { Write-NetResetStatus -Status OK -Message 'WinHTTP proxy reset to direct.' }
        else { Write-NetResetStatus -Status WARN -Message "WinHTTP proxy reset returned exit $code." }
    }

    $ieCleared = $false
    if (-not $hiddify) {
        try {
            $ie = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
            if ($ie) {
                if ($ie.ProxyEnable -eq 1 -or $ie.AutoConfigURL) {
                    Set-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -Name ProxyEnable -Value 0 -ErrorAction SilentlyContinue
                    foreach ($name in @('AutoConfigURL', 'ProxyServer', 'ProxyOverride')) {
                        Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -Name $name -ErrorAction SilentlyContinue
                    }
                    $ieCleared = $true
                    Write-NetResetStatus -Status OK -Message 'User (WinINET) proxy disabled and cleared.'
                }
            }
        }
        catch { }
        if (-not $ieCleared) {
            Write-NetResetStatus -Status SKIP -Message 'No active user proxy - retained the proxy client configuration untouched.'
        }
    }
    else {
        try {
            $ie = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
            if ($ie -and $ie.ProxyEnable -eq 1) {
                Write-NetResetStatus -Status INFO -Message ("WinINET proxy preserved: {0}" -f $ie.ProxyServer)
            }
            if (Get-Process -Name 'Hiddify*' -ErrorAction SilentlyContinue) {
                Write-NetResetStatus -Status INFO -Message 'Hiddify process running - left untouched.'
            }
        }
        catch { }
    }

    # --------------------------------------------------------------- firewall
    Write-NetResetStep -Number 12 -Total $totalSteps -Title 'Firewall'
    if ($ResetFirewall) {
        if ($backupPath -and (Test-Path -LiteralPath (Join-Path $backupPath 'firewall.wfw'))) {
            Write-NetResetStatus -Status INFO -Message ("Previous policy exported: {0}" -f (Join-Path $backupPath 'firewall.wfw'))
        }
        $code = Invoke-NetResetNative -FilePath 'netsh.exe' -Arguments @('advfirewall', 'reset') -Quiet
        if ($code -eq 0) {
            Write-NetResetStatus -Status OK -Message 'Firewall configuration reset to defaults (custom rules removed).'
        }
        else {
            Write-NetResetStatus -Status WARN -Message "Firewall reset returned exit $code."
        }
    }
    else {
        Write-NetResetStatus -Status SKIP -Message 'Firewall left intact (use -ResetFirewall to reset it).'
    }
    try {
        $fw = @(Get-NetFirewallProfile -ErrorAction SilentlyContinue | ForEach-Object {
                $s = 'On'; if (-not $_.Enabled) { $s = 'Off' }; "$($_.Name)=$s"
            })
        Write-NetResetStatus -Status INFO -Message ("Profiles: {0}" -f ($fw -join ' '))
    }
    catch { }

    # --------------------------------------------------------------- services
    # These services are only bounced when safely possible. "Cannot restart /
    # dependency" failures are INFO/SKIP by design - the reset itself uses the
    # networking commands directly and does not depend on these restarts.
    Write-NetResetStep -Number 13 -Total $totalSteps -Title 'Services'
    foreach ($svc in $script:NetResetRestartableServices) {
        $s = Get-Service -Name $svc -ErrorAction SilentlyContinue
        if (-not $s) { Write-NetResetStatus -Status SKIP -Message "$svc not present."; continue }
        if ($s.Status -ne 'Running') { Write-NetResetStatus -Status SKIP -Message "$svc not running ($($s.Status))."; continue }
        try {
            Restart-Service -Name $svc -ErrorAction Stop
            Write-NetResetStatus -Status OK -Message "$svc restarted."
            Write-NetResetLog -Message ("Service restarted: {0}" -f $svc)
        }
        catch {
            $msg = $_.Exception.Message
            if ($msg -match 'depend|dependency|cannot be (stopped|started)|required') {
                Write-NetResetStatus -Status INFO -Message "$svc restart skipped (dependency/service constraint): $msg"
            }
            else {
                Write-NetResetStatus -Status INFO -Message "$svc restart skipped: $msg"
            }
            Write-NetResetLog -Message ("Service {0} restart skipped: {1}" -f $svc, $msg)
        }
    }
    $reportOnly = @(Get-Service -Name $script:NetResetReportServices -ErrorAction SilentlyContinue |
            ForEach-Object { "$($_.Name)=$($_.Status)" })
    if ($reportOnly.Count -gt 0) {
        Write-NetResetStatus -Status INFO -Message ("Reported only: {0}" -f ($reportOnly -join ' '))
    }

    # ----------------------------------------------------------- optimization
    Write-NetResetStep -Number 14 -Total $totalSteps -Title 'Optimization'
    $runOptimize = $true
    if ($ResetOnly) { $runOptimize = $false }
    if ($Optimize) { $runOptimize = $true }

    $optimizationStatus = 'SKIP'
    if ($runOptimize) {
        $opt = Invoke-NetResetOptimization
        if ($opt.Applied.Count -gt 0) {
            foreach ($a in $opt.Applied) { Write-NetResetStatus -Status OK -Message $a }
        }
        foreach ($w in $opt.Warnings) {
            if ($w -match '^SKIP -') { Write-NetResetStatus -Status SKIP -Message $w }
            else { Write-NetResetStatus -Status WARN -Message $w }
        }
        if ($opt.Applied.Count -eq 0 -and $opt.Warnings.Count -eq 0) {
            Write-NetResetStatus -Status SKIP -Message 'Nothing to optimize.'
        }
        $optimizationStatus = 'PASS'
    }
    else {
        Write-NetResetStatus -Status SKIP -Message 'Optimization skipped (-ResetOnly).'
    }

    # ------------------------------------------------------------- validation
    # Layered validation bound to the SAME primary adapter selected after the
    # backup. Each layer gates the next: a failed layer marks deeper layers
    # NOT TESTED instead of FAIL, and physical-network vs proxy/VPN results
    # are reported separately so Hiddify use never looks like breakage.
    Write-NetResetStep -Number 15 -Total $totalSteps -Title 'Validation'
    $freshPrimary = Get-NetResetPrimaryAdapter
    if ($freshPrimary) { $primary = $freshPrimary }

    function Get-NetResetLayer([bool]$Pass, [bool]$Tested) {
        if (-not $Tested) { return 'NOT TESTED' }
        if ($Pass) { return 'PASS' }
        return 'FAIL'
    }

    $L = [ordered]@{
        Adapter       = 'FAIL'
        IPv4          = 'NOT TESTED'
        Gateway       = 'NOT TESTED'
        GatewayPing   = 'NOT TESTED'
        DNS           = 'NOT TESTED'
        DirectNet     = 'NOT TESTED'
        Https         = 'NOT TESTED'
        Hiddify       = 'NOT ACTIVE'
        TestedDns     = $false
        TestedDirect  = $false
        TestedHttps   = $false
    }
    $valDetail = [ordered]@{
        AdapterText = 'n/a'; IPv4 = 'n/a'; Gateway = 'n/a'; DnsServers = 'n/a'
        DnsMs = $null; LatencyMs = $null; PacketLoss = $null; HttpsVia = ''
    }

    if ($primary) {
        try {
            $aNow = Get-NetAdapter -Name $primary.Alias -ErrorAction SilentlyContinue
            if ($aNow -and $aNow.Status -eq 'Up') {
                $L.Adapter = 'PASS'
                $valDetail.AdapterText = "{0} ({1}) - Up, {2}" -f $aNow.Name, $aNow.InterfaceDescription, $aNow.LinkSpeed
            }
            elseif ($aNow) {
                $L.Adapter = 'FAIL'
                $valDetail.AdapterText = "{0} ({1}) - {2}" -f $aNow.Name, $aNow.InterfaceDescription, $aNow.Status
            }
        }
        catch { }
    }

    if ($L.Adapter -eq 'PASS') {
        try {
            $ip = Get-NetIPAddress -InterfaceAlias $primary.Alias -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Where-Object { $_.IPAddress -notmatch '^(169\.254\.|127\.)' } | Select-Object -First 1
            if ($ip) { $L.IPv4 = 'PASS'; $valDetail.IPv4 = "$($ip.IPAddress)/$($ip.PrefixLength)" }
            else { $L.IPv4 = 'FAIL' }
        }
        catch { $L.IPv4 = 'FAIL' }
    }

    if ($L.IPv4 -eq 'PASS') {
        try {
            $gw = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
                Where-Object { $_.InterfaceAlias -eq $primary.Alias } | Select-Object -First 1
            if ($gw) { $L.Gateway = 'PASS'; $valDetail.Gateway = $gw.NextHop }
            else { $L.Gateway = 'FAIL' }
        }
        catch { $L.Gateway = 'FAIL' }
    }

    if ($L.Gateway -eq 'PASS') {
        $gp = Test-NetResetPing -Target $valDetail.Gateway -Count 2
        $L.GatewayPing = Get-NetResetLayer -Pass $gp.Ok -Tested $true
    }

    if ($L.Gateway -eq 'PASS') {
        $L.TestedDns = $true
        try {
            if (Test-NetResetCommand 'Clear-DnsClientCache') { Clear-DnsClientCache -ErrorAction SilentlyContinue }
            $pd = Get-DnsClientServerAddress -InterfaceIndex $primary.Index -AddressFamily IPv4 -ErrorAction SilentlyContinue
            if ($pd -and $pd.ServerAddresses.Count -gt 0) { $valDetail.DnsServers = ($pd.ServerAddresses -join ', ') }
            else { $valDetail.DnsServers = 'automatic (from DHCP)' }
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $null = Resolve-DnsName -Name 'www.msftconnecttest.com' -Type A -ErrorAction Stop
            $sw.Stop()
            $L.DNS = 'PASS'; $valDetail.DnsMs = [int]$sw.ElapsedMilliseconds
        }
        catch { $L.DNS = 'FAIL' }
    }

    if ($L.DNS -eq 'PASS') {
        # Direct-Internet probe is skipped when a proxy/VPN owns the path:
        # absence of direct access is expected there, not a reset failure.
        if ($hiddify) {
            $L.DirectNet = 'NOT TESTED'; $L.Https = 'NOT TESTED'
            $L.TestedDirect = $false; $L.TestedHttps = $false
        }
        else {
            $L.TestedDirect = $true; $L.TestedHttps = $true
            $r = Test-NetResetPing -Target '1.1.1.1' -Count 3
            $valDetail.LatencyMs = $r.AvgMs; $valDetail.PacketLoss = $r.Loss
            $L.DirectNet = Get-NetResetLayer -Pass $r.Ok -Tested $true
            try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
            $httpsOk = $false
            foreach ($u in @('https://www.msftconnecttest.com/connecttest.txt', 'https://connectivitycheck.gstatic.com/generate_204')) {
                try {
                    $resp = Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 5 -ErrorAction Stop
                    if ($resp.StatusCode -ge 200 -and $resp.StatusCode -lt 400) { $httpsOk = $true; $valDetail.HttpsVia = $u; break }
                }
                catch { }
            }
            $L.Https = Get-NetResetLayer -Pass $httpsOk -Tested $true
        }
    }

    if ($hiddify) { $L.Hiddify = 'ACTIVE (preserved)' }
    elseif (Test-NetResetHiddifyActive) { $L.Hiddify = 'ACTIVE (preserved)'; $hiddify = $true }

    # Automatic recovery: one bounded pass (DHCP refresh + primary-adapter
    # bounce + DNS flush), then re-check only the failed physical layers.
    $recovered = $false
    $physFail = ($L.Adapter -eq 'FAIL' -or $L.IPv4 -eq 'FAIL' -or $L.Gateway -eq 'FAIL' -or $L.GatewayPing -eq 'FAIL' -or $L.DNS -eq 'FAIL')
    if ($physFail -and $primary -and -not $SkipAdapterRestart) {
        Write-NetResetStatus -Status INFO -Message 'Physical layer unhealthy - attempting bounded auto-recovery (1 pass).'
        Write-NetResetLog -Message 'Auto-recovery started (1 pass).'
        try {
            $null = Invoke-NetResetNative -FilePath 'ipconfig.exe' -Arguments @('/renew', $primary.Alias) -Quiet
            Start-Sleep -Seconds 5
            $ready = Wait-NetResetAdapterReady -Alias $primary.Alias -TimeoutSec 30
            if (-not $ready.Ok) {
                try { Disable-NetAdapter -Name $primary.Alias -Confirm:$false -ErrorAction Stop } catch { }
                Start-Sleep -Seconds 3
                try { Enable-NetAdapter -Name $primary.Alias -Confirm:$false -ErrorAction Stop } catch { }
                $ready = Wait-NetResetAdapterReady -Alias $primary.Alias -TimeoutSec 45
            }
            if (Test-NetResetCommand 'Clear-DnsClientCache') { Clear-DnsClientCache -ErrorAction SilentlyContinue }
            Write-NetResetLog -Message ("Auto-recovery result: up={0} ipv4={1} gw={2}" -f $ready.AdapterUp, $ready.IPv4, $ready.Gateway)
            if ($ready.Ok) {
                $recovered = $true
                $freshPrimary = Get-NetResetPrimaryAdapter
                if ($freshPrimary) { $primary = $freshPrimary }
                # Re-check failed layers once.
                try {
                    $aNow = Get-NetAdapter -Name $primary.Alias -ErrorAction SilentlyContinue
                    if ($aNow -and $aNow.Status -eq 'Up') {
                        $L.Adapter = 'PASS'
                        $valDetail.AdapterText = "{0} ({1}) - Up, {2}" -f $aNow.Name, $aNow.InterfaceDescription, $aNow.LinkSpeed
                        $ip = Get-NetIPAddress -InterfaceAlias $primary.Alias -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                            Where-Object { $_.IPAddress -notmatch '^(169\.254\.|127\.)' } | Select-Object -First 1
                        if ($ip) { $L.IPv4 = 'PASS'; $valDetail.IPv4 = "$($ip.IPAddress)/$($ip.PrefixLength)" }
                        $gw = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
                            Where-Object { $_.InterfaceAlias -eq $primary.Alias } | Select-Object -First 1
                        if ($gw -and $L.IPv4 -eq 'PASS') {
                            $L.Gateway = 'PASS'; $valDetail.Gateway = $gw.NextHop
                            $gp = Test-NetResetPing -Target $gw.NextHop -Count 2
                            $L.GatewayPing = Get-NetResetLayer -Pass $gp.Ok -Tested $true
                            if ($gp.Ok -and $L.DNS -ne 'PASS') {
                                try {
                                    $sw = [System.Diagnostics.Stopwatch]::StartNew()
                                    $null = Resolve-DnsName -Name 'www.msftconnecttest.com' -Type A -ErrorAction Stop
                                    $sw.Stop()
                                    $L.DNS = 'PASS'; $L.TestedDns = $true; $valDetail.DnsMs = [int]$sw.ElapsedMilliseconds
                                }
                                catch { }
                            }
                        }
                    }
                }
                catch { }
                Write-NetResetStatus -Status OK -Message 'Auto-recovery pass completed - layers re-checked.'
            }
            else {
                Write-NetResetStatus -Status WARN -Message 'Auto-recovery could not restore the physical layer.'
            }
        }
        catch {
            Write-NetResetStatus -Status WARN -Message ("Auto-recovery error: {0}" -f $_.Exception.Message)
        }
    }

    $snapAfter = Get-NetResetSnapshot

    Show-NetResetSnapshot -Phase 'AFTER' -Snapshot $snapAfter

    Write-Host ""
    Write-Host "--- Primary Adapter ---" -ForegroundColor Cyan
    if ($primary) {
        Write-Host ("Primary Adapter: {0}" -f $primary.Alias)
        Write-Host ("Hardware:        {0}" -f $primary.Description)
        Write-Host ("InterfaceIndex:  {0}" -f $primary.Index)
        try {
            $aNow = Get-NetAdapter -Name $primary.Alias -ErrorAction SilentlyContinue
            if ($aNow) { Write-Host ("Status:          {0} / {1}" -f $aNow.Status, $aNow.LinkSpeed) }
        }
        catch { }
        Write-Host ("IPv4:            {0}" -f $valDetail.IPv4)
        Write-Host ("Gateway:         {0}" -f $valDetail.Gateway)
        Write-Host ("DNS:             {0}" -f $valDetail.DnsServers)
    }
    else {
        Write-Host "Primary Adapter: n/a (no physical adapter detected)" -ForegroundColor Yellow
    }

    Write-Host ""
    Write-Host "--- Layer Results ---" -ForegroundColor Cyan
    foreach ($kv in @(
            @('Adapter', $L.Adapter), @('IPv4', $L.IPv4), @('Gateway', $L.Gateway),
            @('Gateway Ping', $L.GatewayPing), @('DNS', $L.DNS),
            @('Direct Internet', $L.DirectNet), @('HTTPS', $L.Https))) {
        $c = 'Gray'
        if ($kv[1] -eq 'PASS') { $c = 'Green' }
        elseif ($kv[1] -eq 'FAIL') { $c = 'Red' }
        elseif ($kv[1] -eq 'NOT TESTED') { $c = 'DarkGray' }
        Write-Host ("{0,-15}: {1}" -f $kv[0], $kv[1]) -ForegroundColor $c
    }
    Write-Host ("Hiddify / Proxy: {0}" -f $L.Hiddify)
    if ($hiddify -and $L.DirectNet -eq 'NOT TESTED') {
        Write-Host "[SKIP] Direct connectivity test skipped because an active proxy/VPN configuration is present." -ForegroundColor DarkGray
    }
    if ($null -ne $valDetail.LatencyMs) { Write-Host ("Latency:     {0} ms" -f $valDetail.LatencyMs) }
    if ($null -ne $valDetail.PacketLoss) { Write-Host ("Packet loss: {0} %" -f $valDetail.PacketLoss) }
    Write-Host ("Network profile: {0}" -f (Get-NetResetProfileString))

    # ----------------------------------------------------------------- summary
    $resetStatus = 'PASS'
    if ($failures -gt 0) { $resetStatus = 'PARTIAL' }

    # Connectivity verdict: physical layers decide. Direct-Internet/Https only
    # count when they were actually tested (no proxy/VPN in the path).
    $connectivityStatus = 'PASS'
    foreach ($v in @($L.Adapter, $L.IPv4, $L.Gateway, $L.GatewayPing, $L.DNS)) {
        if ($v -eq 'FAIL') { $connectivityStatus = 'FAIL'; break }
    }
    if ($connectivityStatus -eq 'PASS' -and $L.TestedDirect -and $L.DirectNet -eq 'FAIL') { $connectivityStatus = 'PARTIAL' }
    if ($connectivityStatus -eq 'PASS' -and $L.TestedHttps -and $L.Https -eq 'FAIL') { $connectivityStatus = 'PARTIAL' }

    $physicalStatus = 'PASS'
    foreach ($v in @($L.Adapter, $L.IPv4, $L.Gateway, $L.GatewayPing)) {
        if ($v -eq 'FAIL') { $physicalStatus = 'FAIL'; break }
    }

    $overall = 'PASS'
    if ($resetStatus -ne 'PASS' -or $connectivityStatus -eq 'FAIL') { $overall = 'PARTIAL' }
    elseif ($connectivityStatus -eq 'PARTIAL') { $overall = 'PARTIAL' }

    try {
        Write-NetResetLog -Message ("VALIDATION adapter={0} ipv4={1} gw={2} gping={3} dns={4} direct={5} https={6} hiddify={7} recovered={8}" -f `
            $L.Adapter, $L.IPv4, $L.Gateway, $L.GatewayPing, $L.DNS, $L.DirectNet, $L.Https, $L.Hiddify, $recovered)
        Write-NetResetLog -Message ("SUMMARY reset={0} optimization={1} connectivity={2} overall={3} rebootRequired={4} tcpip={5} [{6}]" -f `
            $resetStatus, $optimizationStatus, $connectivityStatus, $overall, $rebootRequired, $stageStatus.TcpIp, $tcpipReason)
    }
    catch { }

    Write-Host ""
    Write-Host "=== NETWORK RESET COMPLETE ===" -ForegroundColor Green
    Write-Host ("Reset:           {0}" -f $resetStatus)
    Write-Host ("Optimization:    {0}" -f $optimizationStatus)
    Write-Host ("Physical Net:    {0}" -f $physicalStatus)
    Write-Host ("Gateway:         {0}" -f $L.GatewayPing)
    Write-Host ("DNS:             {0}" -f $L.DNS)
    if ($hiddify) {
        Write-Host "Direct Internet: NOT TESTED (proxy/VPN active)"
        Write-Host ("Hiddify:         {0}" -f $L.Hiddify)
    }
    else {
        Write-Host ("Direct Internet: {0}" -f $L.DirectNet)
    }
    Write-Host ("Connectivity:    {0}" -f $connectivityStatus)
    Write-Host ""
    Write-Host "--- Stage Results ---" -ForegroundColor Cyan
    Write-Host ("Winsock:         {0}" -f $stageStatus.Winsock)
    Write-Host ("TCP/IP:          {0}" -f $stageStatus.TcpIp)
    if ($stageStatus.TcpIp -eq 'PARTIAL' -and $tcpipReason) {
        Write-Host ("  Reason: Windows protected component returned Access Denied.") -ForegroundColor DarkGray
        Write-Host ("  {0}" -f $tcpipReason) -ForegroundColor DarkGray
        Write-Host "  Other TCP/IP reset operations completed successfully." -ForegroundColor DarkGray
    }
    Write-Host ("Hosts:           {0}" -f $stageStatus.Hosts)
    Write-Host ("DNS:             {0}" -f $stageStatus.DNS)
    Write-Host ("DHCP:            {0}" -f $stageStatus.DHCP)
    Write-Host ""
    Write-Host ("Backup:          {0}" -f $backupPath)
    Write-Host ("Log:             {0}" -f $script:NetResetLogFile)
    if ($rebootRequired) {
        Write-Host "Reboot:          REQUIRED (Winsock / TCP-IP stack reset)" -ForegroundColor Yellow
    }
    else {
        Write-Host "Reboot:          not required"
    }
    Write-Host ("Result:          {0}" -f $overall)

    # Remove the shared temp files used to swallow native-command output.
    Remove-Item -LiteralPath (Get-NetResetDiscard -Kind 'out'), (Get-NetResetDiscard -Kind 'err') -Force -ErrorAction SilentlyContinue

    # ---------------------------------------------------------------- restart
    # No automatic reboot: only -Reboot / -RestartComputer $true reboots, and
    # only then is there a 10-second cancel window.
    if ($doReboot) {
        Write-Host ""
        if ($rebootRequired) {
            Write-Host "A system restart is required to fully apply the network stack reset." -ForegroundColor Yellow
        }
        Write-Host "Restarting in 10 seconds - press Ctrl+C to cancel." -ForegroundColor Magenta
        Start-Sleep -Seconds 10
        Restart-Computer -Force
    }
    else {
        Write-Host ""
        if ($rebootRequired) {
            Write-Host "A system restart is required to fully apply the network stack reset." -ForegroundColor Yellow
            Write-Host "Run: Restart-Computer   (or: netreset -Reboot)" -ForegroundColor Cyan
        }
        else {
            Write-Host "No restart needed." -ForegroundColor Cyan
        }
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
# Small display helpers used by the report
# ═══════════════════════════════════════════════════════════════════════════════

function Get-NetResetBool {
    <# .SYNOPSIS Formats a boolean as OK / FAILED. #>
    [CmdletBinding()]
    param([bool]$Value)
    if ($Value) { return 'OK' }
    return 'FAILED'
}

function Get-NetResetProfileString {
    <# .SYNOPSIS Returns "alias=category" pairs for connected network profiles. #>
    [CmdletBinding()]
    param()
    try {
        $p = @(Get-NetConnectionProfile -ErrorAction SilentlyContinue |
                ForEach-Object { "$($_.InterfaceAlias)=$($_.NetworkCategory)" })
        if ($p.Count -gt 0) { return ($p -join ', ') }
    }
    catch { }
    return 'n/a'
}

# ═══════════════════════════════════════════════════════════════════════════════
# Public: netreset-restore
# ═══════════════════════════════════════════════════════════════════════════════

function netreset-restore {
    <#
    .SYNOPSIS
        Restores firewall, proxy, Hosts file and static DNS settings from a netreset backup.
    .DESCRIPTION
        Reads a backup folder created by netreset and re-applies what it can
        safely restore:
          * Windows Firewall policy   (firewall.wfw import)
          * User (WinINET) proxy      (wininet_proxy.json re-applied)
          * WinHTTP proxy             (imported from the IE/WinINET settings)
          * Static DNS servers        (dns_static.json / ipinterface.json + dns.json)
          * Hosts file                (exact copy from hosts.backup)
        DHCP-assigned DNS rows are reset to automatic and are never converted
        into static DNS.
        Static IP addresses are NOT auto-restored; the full previous
        configuration is available in the backup (ipconfig_all.txt,
        ipaddresses.json) for manual recovery.
    .PARAMETER BackupPath
        Path to a specific NetworkReset_Backup_* folder. When omitted, the most
        recent backup is used.
    .EXAMPLE
        netreset-restore
    .EXAMPLE
        netreset-restore -BackupPath "$env:LOCALAPPDATA\N13NetReset\NetworkReset_Backup_20260922_151000"
    .NOTES
        Requires Administrator.
    #>
    [CmdletBinding()]
    param([string]$BackupPath)

    Write-Host ""
    Write-Host "╔══════════════════════════════════════════════════╗" -ForegroundColor Cyan
    Write-Host "║            N13 NETWORK RESET - RESTORE           ║" -ForegroundColor Cyan
    Write-Host "╚══════════════════════════════════════════════════╝" -ForegroundColor Cyan

    $isAdmin = (New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) {
        Write-Host ""
        Write-NetResetStatus -Status FAIL -Message 'Administrator rights required to restore network settings.'
        Write-Host "Re-run from an elevated PowerShell window." -ForegroundColor Yellow
        return
    }

    if (-not $BackupPath) {
        if (-not (Test-Path -LiteralPath $script:NetResetBackupRoot)) {
            Write-NetResetStatus -Status FAIL -Message "No backups found under $($script:NetResetBackupRoot)."
            return
        }
        $BackupPath = (Get-ChildItem -Path $script:NetResetBackupRoot -Directory -Filter 'NetworkReset_Backup_*' -ErrorAction SilentlyContinue |
                Sort-Object Name -Descending | Select-Object -First 1).FullName
    }

    if (-not $BackupPath -or -not (Test-Path -LiteralPath $BackupPath)) {
        Write-NetResetStatus -Status FAIL -Message "Backup folder not found: $BackupPath"
        return
    }
    Write-NetResetStatus -Status INFO -Message "Using backup: $BackupPath"

    # Firewall
    $fwFile = Join-Path $BackupPath 'firewall.wfw'
    if (Test-Path -LiteralPath $fwFile) {
        $code = Invoke-NetResetNative -FilePath 'netsh.exe' -Arguments @('advfirewall', 'import', "`"$fwFile`"") -Quiet
        if ($code -eq 0) { Write-NetResetStatus -Status OK -Message 'Firewall policy restored.' }
        else { Write-NetResetStatus -Status WARN -Message "Firewall import returned exit $code." }
    }
    else {
        Write-NetResetStatus -Status SKIP -Message 'No firewall.wfw in this backup.'
    }

    # WinINET (user) proxy
    $ieFile = Join-Path $BackupPath 'wininet_proxy.json'
    if (Test-Path -LiteralPath $ieFile) {
        try {
            $saved = Get-Content -LiteralPath $ieFile -Raw | ConvertFrom-Json
            $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
            $restored = 0
            foreach ($name in @('ProxyEnable', 'ProxyServer', 'ProxyOverride', 'AutoConfigURL', 'AutoDetect')) {
                if ($saved.PSObject.Properties.Name -contains $name) {
                    Set-ItemProperty -Path $key -Name $name -Value $saved.$name -ErrorAction Stop
                    $restored++
                }
                else {
                    Remove-ItemProperty -Path $key -Name $name -ErrorAction SilentlyContinue
                }
            }
            Write-NetResetStatus -Status OK -Message "User (WinINET) proxy restored ($restored value(s))."
        }
        catch {
            Write-NetResetStatus -Status WARN -Message "Could not restore WinINET proxy: $($_.Exception.Message)"
        }
    }
    else {
        Write-NetResetStatus -Status SKIP -Message 'No wininet_proxy.json in this backup.'
    }

    # WinHTTP proxy (from IE settings)
    $code = Invoke-NetResetNative -FilePath 'netsh.exe' -Arguments @('winhttp', 'import', 'proxy', 'source=ie') -Quiet
    if ($code -eq 0) { Write-NetResetStatus -Status OK -Message 'WinHTTP proxy restored from WinINET settings.' }
    else { Write-NetResetStatus -Status WARN -Message "WinHTTP import returned exit $code." }

    # DNS servers: restore static DNS only when it was really static; DHCP-assigned
    # DNS rows are reset to automatic and never converted into static DNS.
    $dnsFile = Join-Path $BackupPath 'dns.json'
    if (Test-Path -LiteralPath $dnsFile) {
        try {
            $entries = @(Get-Content -LiteralPath $dnsFile -Raw | ConvertFrom-Json)

            $staticMap = @{}
            $staticMapAvailable = $false
            $staticFile = Join-Path $BackupPath 'dns_static.json'
            if (Test-Path -LiteralPath $staticFile) {
                try {
                    $savedStatic = Get-Content -LiteralPath $staticFile -Raw | ConvertFrom-Json
                    foreach ($prop in $savedStatic.PSObject.Properties) { $staticMap[[string]$prop.Name] = [bool]$prop.Value }
                    $staticMapAvailable = $true
                }
                catch { $staticMapAvailable = $false }
            }

            $dhcpMap = @{}
            $ipifFile = Join-Path $BackupPath 'ipinterface.json'
            if (Test-Path -LiteralPath $ipifFile) {
                try {
                    $rows = @(Get-Content -LiteralPath $ipifFile -Raw | ConvertFrom-Json)
                    foreach ($r in $rows) {
                        if ($r.AddressFamily -eq 2 -and $null -ne $r.InterfaceIndex) { $dhcpMap[[string]$r.InterfaceIndex] = [string]$r.Dhcp }
                    }
                }
                catch { }
            }

            $actions = @(Get-NetResetDnsRestoreActions -Entries $entries -StaticDnsByIndex $staticMap -StaticMapAvailable $staticMapAvailable -DhcpByIndex $dhcpMap)
            $restored = 0; $resetAutomatic = 0; $failed = 0; $skipped = 0
            foreach ($a in $actions) {
                try {
                    if ($a.Action -eq 'RestoreStatic') {
                        Set-DnsClientServerAddress -InterfaceIndex $a.InterfaceIndex -ServerAddresses $a.ServerAddresses -ErrorAction Stop
                        $restored++
                    }
                    elseif ($a.Action -eq 'ResetAutomatic') {
                        Set-DnsClientServerAddress -InterfaceIndex $a.InterfaceIndex -ResetServerAddresses -ErrorAction Stop
                        $resetAutomatic++
                    }
                    else { $skipped++ }
                }
                catch { $failed++ }
            }
            if ($restored -gt 0) { Write-NetResetStatus -Status OK -Message "Static DNS restored on $restored interface(s)." }
            if ($resetAutomatic -gt 0) { Write-NetResetStatus -Status OK -Message "$resetAutomatic DHCP-managed interface(s) reset to automatic DNS (not converted to static)." }
            if ($skipped -gt 0) { Write-NetResetStatus -Status INFO -Message "$skipped DNS row(s) skipped (no DNS mode information in backup)." }
            if ($failed -gt 0) { Write-NetResetStatus -Status WARN -Message "$failed DNS restore action(s) failed." }
            if ($restored -eq 0 -and $resetAutomatic -eq 0 -and $skipped -eq 0) { Write-NetResetStatus -Status SKIP -Message 'Backup contained no DNS entries to restore.' }
        }
        catch {
            Write-NetResetStatus -Status WARN -Message "Could not parse dns.json: $($_.Exception.Message)"
        }
    }
    else {
        Write-NetResetStatus -Status SKIP -Message 'No dns.json in this backup.'
    }

    # Hosts file (exact pre-reset copy)
    $hostsFile = Join-Path $BackupPath 'hosts.backup'
    if (Test-Path -LiteralPath $hostsFile) {
        try {
            Copy-Item -LiteralPath $hostsFile -Destination $script:NetResetHostsPath -Force -ErrorAction Stop
            if (Test-NetResetCommand 'Clear-DnsClientCache') { Clear-DnsClientCache -ErrorAction SilentlyContinue }
            Write-NetResetStatus -Status OK -Message 'Hosts file restored from backup (DNS cache flushed).'
        }
        catch {
            Write-NetResetStatus -Status WARN -Message "Could not restore Hosts file: $($_.Exception.Message)"
        }
    }
    else {
        Write-NetResetStatus -Status SKIP -Message 'No hosts.backup in this backup.'
    }

    Remove-Item -LiteralPath (Get-NetResetDiscard -Kind 'out'), (Get-NetResetDiscard -Kind 'err') -Force -ErrorAction SilentlyContinue

    Write-Host ""
    Write-Host "Restore finished. A restart is recommended." -ForegroundColor Cyan
}
