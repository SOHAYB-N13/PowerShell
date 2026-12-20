# ═══════════════════════════════════════════════════════════════════════════════
# 🧭 Smart CD – Intelligent Folder Navigation
# ═══════════════════════════════════════════════════════════════════════════════
# If `cd <name>` fails because the folder does not exist in the current path,
# this module automatically searches the whole system, ranks the results and
# lets you pick the best match. Extra commands: cdf / jump / goto.
# ═══════════════════════════════════════════════════════════════════════════════

# ───────────────────────────────────────────────────────────────────────────────
# Config (override before reload if you want to change defaults)
# ───────────────────────────────────────────────────────────────────────────────
if (-not $script:SmartCdSettings) {
    $script:SmartCdSettings = [ordered]@{
        Enabled       = $true
        CacheTtlHours = 6            # refresh full scan when cache is older
        MaxResults    = 15           # max menu entries
        RootsOverride = $null        # if set (string[]), search ONLY these folders
        ExcludeNames  = @('node_modules', '.git', '.hg', '.svn', '__pycache__', 'bin', 'obj',
                          'dist', 'build', '.venv', 'venv', 'site-packages', '.cache', '.idea',
                          '.vs', '.vscode', 'node_modules', 'Windows', 'Windows.old',
                          'System Volume Information', '$Recycle.Bin', 'ProgramData',
                          'Microsoft', 'AppData', 'Recovery', 'PerfLogs', 'Boot')
        ExtraRoots    = @()          # add custom roots via Add-SmartCdRoot
    }
}

# ───────────────────────────────────────────────────────────────────────────────
# Paths & helpers
# ───────────────────────────────────────────────────────────────────────────────
if (-not $script:SmartCdDir) {
    $script:SmartCdDir = Join-Path $env:LOCALAPPDATA 'N13\SmartCd'
}
$script:SmartCdCacheFile = Join-Path $script:SmartCdDir 'index.json'
$script:SmartCdUsageFile = Join-Path $script:SmartCdDir 'usage.json'
$script:SmartCdLogFile   = Join-Path $script:SmartCdDir 'smart-cd.log'
$script:usage            = @{}        # path -> @{ c=count; t=lastUseTicks }
$script:usageDirty       = $false
$script:lastUsageSave    = 0
$script:lastCdResult     = 'ok'       # ok | notfound | cancelled

function Write-SmartCdLog {
    param([string]$Message)
    try {
        New-Item -ItemType Directory -Path $script:SmartCdDir -Force -ErrorAction SilentlyContinue | Out-Null
        Add-Content -LiteralPath $script:SmartCdLogFile -Value "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] $Message" -ErrorAction SilentlyContinue
    } catch { }
}

# ───────────────────────────────────────────────────────────────────────────────
# Small pure helpers (used by matching & tests)
# ───────────────────────────────────────────────────────────────────────────────

# Damerau-ish Levenshtein distance (typo detection)
function Get-EditDistance {
    param([string]$A, [string]$B)
    $a = $A.ToLowerInvariant(); $b = $B.ToLowerInvariant()
    if ($a.Length -eq 0) { return $b.Length }
    if ($b.Length -eq 0) { return $a.Length }
    $prev = 0..$b.Length
    for ($i = 1; $i -le $a.Length; $i++) {
        $cur = [int[]]::new($b.Length + 1)
        $cur[0] = $i
        for ($j = 1; $j -le $b.Length; $j++) {
            $cost = if ($a[$i - 1] -ceq $b[$j - 1]) { 0 } else { 1 }
            $cur[$j] = [Math]::Min([Math]::Min($prev[$j] + 1, $cur[$j - 1] + 1), $prev[$j - 1] + $cost)
        }
        $prev = $cur
    }
    return $prev[$b.Length]
}

# Score how well a folder name matches the query (0 = no match)
function Get-MatchScore {
    param([string]$Name, [string]$Query)
    if ([string]::IsNullOrEmpty($Query)) { return 0 }
    if ($Query -match '[*?]') {
        if ($Name -like $Query) { return 700 + [Math]::Max(0, 60 - $Name.Length) }
        return 0
    }
    $q = $Query.ToLowerInvariant(); $n = $Name.ToLowerInvariant()
    if ($n -ceq $q) { return 1000 }
    if ($n.StartsWith($q, [StringComparison]::OrdinalIgnoreCase)) { return 800 + [Math]::Max(0, 80 - $n.Length) }
    if ($n.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return 600 + [Math]::Max(0, 80 - $n.Length) }
    # fuzzy subsequence: characters of query appear in order
    $idx = 0
    foreach ($ch in $q.ToCharArray()) {
        $found = $n.IndexOf($ch, $idx)
        if ($found -lt 0) { return 0 }
        $idx = $found + 1
    }
    $coverage = $q.Length / [Math]::Max(1, $n.Length)
    return [Math]::Round(300 + $coverage * 300)
}

function Get-DirLeaf {
    param([string]$Path)
    return $Path.TrimEnd('\').Split('\')[-1]
}

function Get-DirDepth {
    param([string]$Path)
    return ($Path.ToCharArray() | Where-Object { $_ -eq '\' }).Count
}

# ───────────────────────────────────────────────────────────────────────────────
# Roots: where to search
# ───────────────────────────────────────────────────────────────────────────────
function Get-SmartCdRoots {
    if ($script:SmartCdSettings.RootsOverride) {
        return @($script:SmartCdSettings.RootsOverride)
    }
    $roots = [System.Collections.Generic.List[string]]::new()
    # Common home locations
    foreach ($sub in @('Desktop', 'Documents', 'Downloads', 'Projects', 'Source', 'Code', 'Workspace', 'Repository', 'Dev', 'repos', 'work', 'Pictures', 'Music', 'Videos')) {
        $p = Join-Path $HOME $sub
        if (Test-Path -LiteralPath $p) { $roots.Add($p) }
    }
    # Every fixed drive EXCEPT the drive that contains $HOME (usually C:) to
    # avoid a huge system scan (C:\ is covered by the home locations above).
    # Also skip custom PSDrives that point inside $HOME (e.g. a "Temp" drive).
    $homeDrive = [System.IO.Path]::GetPathRoot($HOME).TrimEnd('\')
    Get-PSDrive -PSProvider FileSystem | Where-Object {
        $null -ne $_.Free -and $null -ne $_.Root
    } | ForEach-Object {
        $r = $_.Root.TrimEnd('\')
        if ($r -ne $homeDrive -and -not $r.StartsWith($HOME + '\', [StringComparison]::OrdinalIgnoreCase)) {
            $roots.Add($r)
        }
    }
    # User-defined extra roots
    foreach ($r in $script:SmartCdSettings.ExtraRoots) {
        if ($r -and (Test-Path -LiteralPath $r)) { $roots.Add($r) }
    }
    $roots | Sort-Object -Unique
}

function Add-SmartCdRoot {
    <#
    .SYNOPSIS
        Add a folder to the smart search roots (persisted only for this session).
    #>
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        Write-Host "✗ Not a folder: $Path" -ForegroundColor Red
        return
    }
    $script:SmartCdSettings.ExtraRoots += $Path
    Write-Host "✓ Added search root: $Path" -ForegroundColor Green
    Write-SmartCdLog "root added: $Path"
}

# ───────────────────────────────────────────────────────────────────────────────
# Index build + cache
# ───────────────────────────────────────────────────────────────────────────────
function Build-FolderIndex {
    param([string[]]$Roots)
    $exclude = $script:SmartCdSettings.ExcludeNames
    $excludePattern = '\\(' + (($exclude | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')(\\|$)'
    $all = [System.Collections.Generic.List[string]]::new()
    if ($PSVersionTable.PSVersion.Major -ge 7) {
        $groups = $Roots | ForEach-Object -Parallel {
            $rx = [regex]::new($using:excludePattern, [Text.RegularExpressions.RegexOptions]::IgnoreCase)
            $found = New-Object System.Collections.Generic.List[string]
            $stack = New-Object 'System.Collections.Generic.Stack[System.IO.DirectoryInfo]'
            $stack.Push([System.IO.DirectoryInfo]$_)
            while ($stack.Count -gt 0) {
                $dir = $stack.Pop()
                $dirs = $null
                try { $dirs = @($dir.EnumerateDirectories()) } catch { continue }
                foreach ($d in $dirs) {
                    try {
                        if (($d.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                        if ($rx.IsMatch($d.FullName)) { continue }
                        $found.Add($d.FullName)
                        $stack.Push($d)
                    }
                    catch { }
                }
            }
            , @($found.ToArray())
        } -ThrottleLimit 8
        foreach ($g in $groups) { foreach ($p in $g) { $all.Add($p) } }
    }
    else {
        # Windows PowerShell 5.1 fallback: sequential pruned scan.
        $rx = [regex]::new($excludePattern, [Text.RegularExpressions.RegexOptions]::IgnoreCase)
        foreach ($root in $Roots) {
            if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
            $stack = New-Object 'System.Collections.Generic.Stack[System.IO.DirectoryInfo]'
            $stack.Push([System.IO.DirectoryInfo]$root)
            while ($stack.Count -gt 0) {
                $dir = $stack.Pop()
                $dirs = $null
                try { $dirs = @($dir.EnumerateDirectories()) } catch { continue }
                foreach ($d in $dirs) {
                    try {
                        if (($d.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                        if ($rx.IsMatch($d.FullName)) { continue }
                        $all.Add($d.FullName)
                        $stack.Push($d)
                    }
                    catch { }
                }
            }
        }
    }
    return $all
}

function Get-RootSignature {
    param([string[]]$Roots)
    $sigs = foreach ($r in $Roots) {
        $t = (Get-Item -LiteralPath $r -Force -ErrorAction SilentlyContinue).LastWriteTimeUtc.Ticks
        "$r=$t"
    }
    return ($sigs -join ';')
}

function Save-SmartCdCache {
    param([string[]]$Folders, [string[]]$Roots)
    try { New-Item -ItemType Directory -Path $script:SmartCdDir -Force -ErrorAction SilentlyContinue | Out-Null } catch { }
    $cache = [ordered]@{
        version   = 1
        createdUtc = [DateTime]::UtcNow.ToString('o')
        roots     = (Get-RootSignature -Roots $Roots)
        folders   = @($Folders)
    }
    $cache | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $script:SmartCdCacheFile -Encoding utf8
}

function Load-SmartCdCache {
    if (-not (Test-Path -LiteralPath $script:SmartCdCacheFile)) { return $null }
    try {
        $cache = Get-Content -LiteralPath $script:SmartCdCacheFile -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        if ($cache.version -ne 1 -or $null -eq $cache.folders) { return $null }
        return $cache
    } catch {
        Write-SmartCdLog "cache read failed: $_"
        return $null
    }
}

# Returns the folder index (from cache when fresh, otherwise rebuilds it)
function Get-FolderIndex {
    param([switch]$Force)
    $roots = Get-SmartCdRoots
    if (-not $Force) {
        $cache = Load-SmartCdCache
        if ($cache) {
            $age = [DateTime]::UtcNow - [DateTime]::Parse($cache.createdUtc).ToUniversalTime()
            $rootsOk = ($cache.roots -eq (Get-RootSignature -Roots $roots))
            if ($rootsOk -and $age.TotalHours -le $script:SmartCdSettings.CacheTtlHours) {
                return @($cache.folders)
            }
        }
    }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $folders = Build-FolderIndex -Roots $roots
    $sw.Stop()
    Save-SmartCdCache -Folders $folders -Roots $roots
    Write-SmartCdLog "index rebuilt: $($folders.Count) folders in $($sw.Elapsed.TotalSeconds) sec"
    return $folders
}

function Invoke-SmartCdRefresh {
    <#
    .SYNOPSIS
        Force a full re-index of the smart folder cache.
    .EXAMPLE
        cd -Refresh
    #>
    Write-Host "🔃 Rebuilding Smart CD index..." -ForegroundColor Cyan
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $null = Get-FolderIndex -Force
    $sw.Stop()
    Write-Host "✓ Index rebuilt in $([Math]::Round($sw.Elapsed.TotalSeconds,1)) sec." -ForegroundColor Green
}

# ───────────────────────────────────────────────────────────────────────────────
# Usage tracking (for "most used / last used" ranking)
# ───────────────────────────────────────────────────────────────────────────────
function Read-SmartCdUsage {
    if (-not (Test-Path -LiteralPath $script:SmartCdUsageFile)) { return }
    try {
        $data = Get-Content -LiteralPath $script:SmartCdUsageFile -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        $script:usage = @{}
        foreach ($p in $data.PSObject.Properties) {
            $script:usage[$p.Name] = @{ c = [int]$p.Value.c; t = [long]$p.Value.t }
        }
    } catch {
        $script:usage = @{}
    }
}

function Save-SmartCdUsage {
    try {
        New-Item -ItemType Directory -Path $script:SmartCdDir -Force -ErrorAction SilentlyContinue | Out-Null
        $obj = [ordered]@{}
        foreach ($k in $script:usage.Keys) { $obj[$k] = $script:usage[$k] }
        [pscustomobject]$obj | ConvertTo-Json -Depth 3 -Compress |
            Set-Content -LiteralPath $script:SmartCdUsageFile -Encoding utf8 -ErrorAction Stop
        $script:usageDirty = $false
        $script:lastUsageSave = [Environment]::TickCount64
    } catch { Write-SmartCdLog "usage save failed: $_" }
}

function Record-SmartCdUsage {
    param([string]$Path)
    if (-not $Path) { return }
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    if ($script:usage.ContainsKey($Path)) {
        $script:usage[$Path].c++
        $script:usage[$Path].t = $now
    } else {
        $script:usage[$Path] = @{ c = 1; t = $now }
    }
    $script:usageDirty = $true
    # Throttled write: max once per 10 seconds unless forced
    $elapsed = [Environment]::TickCount64 - $script:lastUsageSave
    if ($script:usageDirty -and ($elapsed -gt 10000)) { Save-SmartCdUsage }
}

# ───────────────────────────────────────────────────────────────────────────────
# Search + ranking
# ───────────────────────────────────────────────────────────────────────────────
function Invoke-SmartFolderSearch {
    <#
    .SYNOPSIS
        Search the whole index for folders matching a query.
    .DESCRIPTION
        Combines exact / prefix / contains / wildcard / fuzzy matching, then
        ranks results by match quality, usage, workspace affinity and depth.
    #>
    param([string]$Query)

    $sw = [Diagnostics.Stopwatch]::StartNew()
    $index = Get-FolderIndex
    Read-SmartCdUsage
    $now = [DateTime]::UtcNow
    $scanned = 0

    $nameMatches = [System.Collections.Generic.List[object]]::new()
    foreach ($path in $index) {
        $scanned++
        $leaf = Get-DirLeaf -Path $path
        $score = Get-MatchScore -Name $leaf -Query $Query
        if ($score -le 0) { continue }

        $u = $script:usage[$path]
        $usageBonus = 0
        if ($u) {
            $lastUse = [DateTimeOffset]::FromUnixTimeSeconds($u.t).UtcDateTime
            $daysSince = [int]($now - $lastUse).TotalDays
            $usageBonus = [Math]::Min(200, $u.c * 4) + [Math]::Max(0, 40 - $daysSince)
        }
        $workspace = if ($path -match '(?i)\\(projects|workspace|dev|source|code|repos?|git)(\\|$)') { 40 } else { 0 }
        $closeness = [Math]::Max(0, 60 - (Get-DirDepth -Path $path))

        $nameMatches.Add([pscustomobject]@{
            Path  = $path
            Name  = $leaf
            Rank  = $score + $usageBonus + $workspace + $closeness
            Score = $score
        })
    }

    $primary = @($nameMatches | Sort-Object Rank -Descending)
    $results = $primary

    # Typo fallback: nothing matched, suggest nearest names by edit distance
    if ($primary.Count -eq 0 -and $Query.Length -ge 2) {
        $maxDist = [Math]::Max(1, [Math]::Floor($Query.Length / 3))
        $typo = foreach ($path in $index) {
            $leaf = Get-DirLeaf -Path $path
            $d = Get-EditDistance -A $Query -B $leaf
            if ($d -le $maxDist) {
                $u = $script:usage[$path]
                $usageBonus = 0
                if ($u) { $usageBonus = [Math]::Min(120, $u.c * 3) }
                [pscustomobject]@{ Path = $path; Name = $leaf; Rank = (100 - $d * 10) + $usageBonus; Score = [Math]::Max(1, 50 - $d * 15) }
            }
        }
        $results = @($typo | Sort-Object Rank -Descending | Select-Object -First 8)
    }

    $sw.Stop()
    return [pscustomobject]@{
        Query      = $Query
        Results    = @($results | Select-Object -First $script:SmartCdSettings.MaxResults)
        Count      = @($results).Count
        Indexed    = $index.Count
        Scanned    = $scanned
        ElapsedSec = [Math]::Round($sw.Elapsed.TotalSeconds, 2)
        Cached     = (Test-Path -LiteralPath $script:SmartCdCacheFile)
    }
}

# ───────────────────────────────────────────────────────────────────────────────
# UI
# ───────────────────────────────────────────────────────────────────────────────
function Write-SearchHeader {
    param($Search)
    Write-Host ""
    Write-Host "──────────────────────────────────────────────" -ForegroundColor DarkCyan
    Write-Host "🔍 Smart Folder Search" -ForegroundColor Cyan
    Write-Host "──────────────────────────────────────────────" -ForegroundColor DarkCyan
    Write-Host ""
    Write-Host "Searching: " -NoNewline -ForegroundColor White
    Write-Host "$($Search.Query)" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "Scan completed in $($Search.ElapsedSec) sec" -NoNewline -ForegroundColor DarkGray
    Write-Host "  •  $($Search.Indexed) folders indexed" -NoNewline -ForegroundColor DarkGray
    if (-not $Search.Cached) { Write-Host "  •  fresh index" -NoNewline -ForegroundColor DarkGray }
    Write-Host ""
}

function Show-FolderPickerSimple {
    param([string[]]$Results, [string]$Query, [double]$ElapsedSec, [int]$Indexed)
    Write-SearchHeader -Search ([pscustomobject]@{
        Query      = $Query
        ElapsedSec = $ElapsedSec
        Indexed    = $Indexed
        Cached     = $true
    })
    Write-Host "Folders found: $($Results.Count)" -ForegroundColor Green
    Write-Host ""
    for ($i = 0; $i -lt $Results.Count; $i++) {
        Write-Host ("  {0,2}. {1}" -f ($i + 1), $Results[$i]) -ForegroundColor White
    }
    Write-Host ""
    $answer = Read-Host "Select folder number (Enter/q to cancel)"
    if ($answer -match '^\d+$') {
        $n = [int]$answer
        if ($n -ge 1 -and $n -le $Results.Count) { return $Results[$n - 1] }
    }
    return $null
}

function Show-FolderPicker {
    <#
    .SYNOPSIS
        Interactive folder picker: arrow keys, type-to-filter, Esc/Enter to cancel.
    #>
    param([string[]]$Results, [string]$Query, [double]$ElapsedSec, [int]$Indexed)

    $isTty = (-not [Console]::IsOutputRedirected) -and ($null -ne $Host.UI) -and ($null -ne $Host.UI.RawUI)
    if (-not $isTty) {
        return Show-FolderPickerSimple -Results $Results -Query $Query -ElapsedSec $ElapsedSec -Indexed $Indexed
    }

    $filter = ''
    $selected = 0
    $visible = [Math]::Min(10, $Results.Count)
    try {
        while ($true) {
            Clear-Host
            Write-SearchHeader -Search ([pscustomobject]@{ Query = $Query; ElapsedSec = $ElapsedSec; Indexed = $Indexed; Cached = $true })
            $filtered = if ($filter) {
                @($Results | Where-Object { (Get-DirLeaf -Path $_).ToLowerInvariant().Contains($filter.ToLowerInvariant()) })
            } else { @($Results) }

            if ($filtered.Count -eq 0) {
                Write-Host "No folders match the current filter." -ForegroundColor Yellow
            } else {
                if ($selected -ge $filtered.Count) { $selected = $filtered.Count - 1 }
                if ($selected -lt 0) { $selected = 0 }
                Write-Host "Folders found: $($filtered.Count)" -ForegroundColor Green
                Write-Host ""

                $maxStart = [Math]::Max(0, $filtered.Count - $visible)
                $start = [Math]::Min([Math]::Max(0, $selected - [Math]::Floor($visible / 2)), $maxStart)
                $end = [Math]::Min($filtered.Count, $start + $visible)

                for ($i = $start; $i -lt $end; $i++) {
                    $label = ("  {0,2}. {1}" -f ($i + 1), $filtered[$i])
                    if ($i -eq $selected) {
                        Write-Host $label -BackgroundColor DarkCyan -ForegroundColor Black
                    } else {
                        Write-Host $label -ForegroundColor White
                    }
                }
                if ($filtered.Count -gt $visible) {
                    Write-Host ("      ... {0} more ..." -f ($filtered.Count - $visible)) -ForegroundColor DarkGray
                }
            }

            Write-Host ""
            Write-Host ("  ⬆/⬇ move   [type] filter   ⏎ go   Esc cancel") -ForegroundColor DarkGray
            if ($filter) {
                Write-Host ("  Filter: {0}" -f $filter) -ForegroundColor Cyan
            } else {
                Write-Host "  Filter: " -NoNewline -ForegroundColor Cyan
            }

            $key = $Host.UI.RawUI.ReadKey('NoEcho, IncludeKeyDown')
            switch ($key.VirtualKeyCode) {
                27 { $script:lastCdResult = 'cancelled'; return $null }                 # Esc
                13 {
                    if ($filtered.Count -gt 0) { $script:lastCdResult = 'ok'; return $filtered[$selected] }
                    $script:lastCdResult = 'cancelled'; return $null                     # Enter = cancel
                }
                38 { $selected = [Math]::Max(0, $selected - 1) }                        # Up
                40 { $selected = [Math]::Min($filtered.Count - 1, $selected + 1) }      # Down
                33 { $selected = [Math]::Max(0, $selected - 10) }                       # PgUp
                34 { $selected = [Math]::Min($filtered.Count - 1, $selected + 10) }     # PgDn
                36 { $selected = 0 }                                                    # Home
                35 { $selected = $filtered.Count - 1 }                                  # End
                8  { if ($filter.Length -gt 0) { $filter = $filter.Substring(0, $filter.Length - 1); $selected = 0 } } # Backspace
                default {
                    $ch = $key.Character
                    if ($ch -and ($ch -match '[\w _\-.\\/]')) { $filter += $ch; $selected = 0 }
                }
            }
        }
    } catch [System.Management.Automation.PipelineStoppedException] {
        $script:lastCdResult = 'cancelled'
        return $null
    } catch {
        $script:lastCdResult = 'cancelled'
        return $null
    }
}

# ───────────────────────────────────────────────────────────────────────────────
# Core smart navigation
# ───────────────────────────────────────────────────────────────────────────────
function Invoke-SmartCd {
    <#
    .SYNOPSIS
        Search + navigate to a folder anywhere on the system.
    .DESCRIPTION
        - 0 results  → returns nothing (caller shows the standard error)
        - 1 result   → navigates automatically
        - many       → shows the interactive picker
    #>
    param(
        [Parameter(Position = 0)][string]$Query,
        [switch]$Interactive
    )

    if (-not $script:SmartCdSettings.Enabled) { return $null }
    if (-not $Query) { $Query = '' }
    $script:lastCdResult = 'ok'

    $search = Invoke-SmartFolderSearch -Query $Query

    if ($search.Count -eq 0) {
        $script:lastCdResult = 'notfound'
        return $null
    }

    if ($search.Count -eq 1) {
        $target = $search.Results[0].Path
        Write-Host "🔍 Searching..." -ForegroundColor Cyan
        Write-Host ""
        Write-Host "✓ Folder found" -ForegroundColor Green
        Write-Host ""
        Write-Host $target -ForegroundColor White
        Write-Host ""
        Write-Host "Opening..." -ForegroundColor DarkGray
        Set-Location -LiteralPath $target
        Record-SmartCdUsage -Path $target
        return $target
    }

    $picked = Show-FolderPicker -Results $search.Results.Path -Query $Query -ElapsedSec $search.ElapsedSec -Indexed $search.Indexed
    if ($picked) {
        Write-Host ""
        Set-Location -LiteralPath $picked
        Record-SmartCdUsage -Path $picked
        Write-Host "✓ Opened: $picked" -ForegroundColor Green
        $script:lastCdResult = 'ok'
        return $picked
    }
    $script:lastCdResult = 'cancelled'
    return $null
}

# ───────────────────────────────────────────────────────────────────────────────
# The smart `cd` override
# ───────────────────────────────────────────────────────────────────────────────
Remove-Item Alias:cd -ErrorAction SilentlyContinue

function cd {
    <#
    .SYNOPSIS
        Smart cd: behaves like Set-Location, but searches the whole system
        when the folder is not found in the current directory.
    .EXAMPLE
        cd live              # cd, or auto-search "live"
        cd -Refresh          # rebuild the search index cache
    #>
    param(
        [Parameter(Position = 0)][string]$Path,
        [switch]$Refresh
    )

    if ($Refresh) { Invoke-SmartCdRefresh; return }

    if (-not $Path) { Set-Location $HOME; return }
    if ($Path -eq '-') { Set-Location -; return }

    # 1) Normal behavior first
    try {
        Set-Location -Path $Path -ErrorAction Stop
        Record-SmartCdUsage -Path (Get-Location).Path
        return
    } catch { }

    # 2) Smart search only for simple folder names (no separators / drive colon)
    if ($Path -match '^[^\\/:]+$' -and $script:SmartCdSettings.Enabled) {
        $target = Invoke-SmartCd -Query $Path
        if ($target -and $script:lastCdResult -ne 'cancelled') { return }
        if ($script:lastCdResult -eq 'cancelled') { return }
        # notfound → fall through to standard error
    }

    # 3) Preserve standard PowerShell behavior (throws the usual error)
    Set-Location -Path $Path
}

function cdf {
    <# Smart cd search (alias-style). #>
    param([Parameter(Position = 0)][string]$Query)
    $target = Invoke-SmartCd -Query $Query
    if ($target -and $script:lastCdResult -eq 'ok') { }
    elseif ($script:lastCdResult -eq 'notfound') {
        Write-Host "✗ No folder found matching: $Query" -ForegroundColor Red
    }
}

function jump {
    <# Smart cd search. With no argument lists most-used folders. #>
    param([Parameter(Position = 0)][string]$Query)
    if ($Query) {
        $target = Invoke-SmartCd -Query $Query
    } else {
        $target = Invoke-SmartCd -Query '' -Interactive
    }
    if (-not $target -and $script:lastCdResult -eq 'notfound') {
        Write-Host "✗ No folder found matching: $Query" -ForegroundColor Red
    }
}

function goto {
    <# Smart cd search (alias-style). #>
    param([Parameter(Position = 0)][string]$Query)
    $target = Invoke-SmartCd -Query $Query
    if ($target -and $script:lastCdResult -eq 'ok') { }
    elseif ($script:lastCdResult -eq 'notfound') {
        Write-Host "✗ No folder found matching: $Query" -ForegroundColor Red
    }
}

# Argument completion for cd / cdf / jump / goto (preserves tab completion)
$cdCompleter = {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    $w = $wordToComplete.Trim('"', "'")
    if ($w -match '^~') { $w = $w -replace '^~', $HOME }
    if ([string]::IsNullOrWhiteSpace($w)) {
        Get-ChildItem -LiteralPath (Get-Location).Path -Directory -Force -ErrorAction SilentlyContinue |
            ForEach-Object { [System.Management.Automation.CompletionResult]::new($_.Name + '\', $_.Name, 'ProviderContainer', $_.Name) }
    } elseif (Test-Path -LiteralPath $w -PathType Container) {
        Get-ChildItem -LiteralPath $w -Directory -Force -ErrorAction SilentlyContinue |
            ForEach-Object { [System.Management.Automation.CompletionResult]::new((Join-Path $w $_.Name) + '\', $_.Name, 'ProviderContainer', $_.Name) }
    } else {
        $parent = Split-Path $w -Parent
        $leaf = Split-Path $w -Leaf
        $base = if ($parent) { $parent } else { (Get-Location).Path }
        if ($parent -and -not (Test-Path -LiteralPath $parent)) { return }
        Get-ChildItem -LiteralPath $base -Directory -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like "$leaf*" } |
            ForEach-Object {
                $full = Join-Path $base $_.Name
                [System.Management.Automation.CompletionResult]::new($full + '\', $full, 'ProviderContainer', $_.Name)
            }
    }
}
foreach ($cmd in @('cd', 'cdf', 'jump', 'goto')) {
    try { Register-ArgumentCompleter -CommandName $cmd -ParameterName Path -ScriptBlock $cdCompleter } catch { }
    try { Register-ArgumentCompleter -CommandName $cmd -ParameterName Query -ScriptBlock $cdCompleter } catch { }
}
