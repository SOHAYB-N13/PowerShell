# ═══════════════════════════════════════════════════════════════════════════════
# PowerShell Profile – Modular Loader
# ═══════════════════════════════════════════════════════════════════════════════

$global:N13ProfileRoot = $PSScriptRoot
$modulePath = Join-Path $PSScriptRoot "Modules"

# Interactive = real console host with attached stdin/stdout (no banner/PSReadLine UI in automation).
$script:N13InteractiveConsole = ($Host.Name -eq 'ConsoleHost') -and
    (-not [Console]::IsInputRedirected) -and (-not [Console]::IsOutputRedirected)

$modules = @(
    "console.ps1",
    "elevation.ps1",
    "navigation.ps1",
    "smart-cd.ps1",
    "files.ps1",
    "search.ps1",
    "git.ps1",
    "network.ps1",
    "network-reset.ps1",   # ریست شبکه
    "system.ps1",
    "clipboard.ps1",
    "utilities.ps1",
    "crypto.ps1",           # رمزنگاری
    "cleanup.ps1",          # پاکسازی
    "admin.ps1",
    "profile.ps1",
    "help.ps1",
    "network-priority.ps1",
    "ram-tools.ps1",
    "startup.ps1",
    "timer.ps1"
)
$missingModules = [System.Collections.Generic.List[string]]::new()
foreach ($module in $modules) {
    $moduleFile = Join-Path $modulePath $module
    if (Test-Path -LiteralPath $moduleFile) {
        try { . $moduleFile }
        catch { Write-Warning ("Profile module failed to load: {0}: {1}" -f $module, $_.Exception.Message) }
    }
    else {
        $missingModules.Add($module)
    }
}
if ($missingModules.Count -gt 0) {
    Write-Warning ("PowerShell profile modules missing from {0}: {1}" -f $modulePath, ($missingModules -join ', '))
}

# Python alias: keep the original per-user Python 3.12 mapping when present, otherwise use python on PATH.
$pythonCandidates = @(
    (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python312\python.exe')
)
$pythonExe = $pythonCandidates | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
if (-not $pythonExe) {
    $pythonCmd = Get-Command python.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($pythonCmd) { $pythonExe = $pythonCmd.Source }
}
if ($pythonExe) { Set-Alias -Name python -Value $pythonExe -Scope Global }

# ════════════════════════════════════════════════════════════════════════
# PSReadLine predictive suggestions (added 2026-10-09)
# Kept minimal and last so it is the final authority on prediction options.
# The module scripts, aliases and imports above are untouched.
#   * console.ps1 already configures EditMode, BellStyle,
#     HistorySearchCursorMovesToEnd and the Tab/arrow bindings - nothing
#     here overrides those, and -Colors merges instead of replacing.
#   * Every call is guarded separately so a single unsupported option can
#     never abort the rest of the block or break shell startup.
# ══════════════════════════════════════════════════════════════════════════
if ($script:N13InteractiveConsole) {
try {
    Import-Module PSReadLine -ErrorAction SilentlyContinue
    $psrl = Get-Module PSReadLine

    if ($psrl -and $psrl.Version -ge [version]'2.2.0') {
        # 1) History-based predictions. console.ps1 may already have enabled
        #    them; only fill the gap so we never fight another setting.
        if ((Get-PSReadLineOption).PredictionSource -eq 'None') {
            try { Set-PSReadLineOption -PredictionSource HistoryAndPlugin } catch { }
        }

        # 2) Unobtrusive gray suggestion shown inline while typing (overrides
        #    the ListView default from console.ps1; F2 still opens ListView).
        try { Set-PSReadLineOption -PredictionViewStyle InlineView } catch { }
        try {
            Set-PSReadLineOption -Colors @{ InlinePrediction = [System.ConsoleColor]::DarkGray }
        } catch { }

        # 3) F2: toggle InlineView <-> ListView to browse multiple suggestions.
        #    Right Arrow: accept the visible suggestion without executing it.
        #    Enter keeps its default (AcceptLine), so a suggestion can never
        #    run on its own.
        try { Set-PSReadLineKeyHandler -Key F2 -Function SwitchPredictionView } catch { }
        try { Set-PSReadLineKeyHandler -Key RightArrow -Function ForwardChar } catch { }
    }
    elseif ($psrl -and $psrl.Version -ge [version]'2.1.0') {
        # Older PSReadLine: history predictions exist, but no view styles.
        try { Set-PSReadLineOption -PredictionSource HistoryAndPlugin } catch { }
    }
}
catch {
    # Never let suggestion setup break shell startup.
}
}


# ═══════════════════════════════════════════════════════════════════════════════
# Persian / Farsi (RTL) support - verified configuration, 2026-11-06
# ═══════════════════════════════════════════════════════════════════════════════
#
# KNOWN ARCHITECTURAL LIMITATION (verified on this machine, 2026-11-06):
# Windows Terminal 1.25.2733.0 (AtlasEngine) does NOT implement UAX #9 bidi
# reordering, and there is no supported settings.json option to enable it.
# PSReadLine 2.4.5 also has no RTL line-editing support. Persian is therefore
# still displayed reversed/jumbled in BOTH program output and interactive input.
# No font, code page, locale, keyboard layout or PSReadLine option can fix that.
# Upstream: microsoft/terminal#538 (open since 2019),
#           microsoft/terminal#18659 / #18873 / #20302, PSReadLine#5166.
#
# What this block DOES (verified):
#   1. Forces UTF-8 for console output, native-command output and $OutputEncoding,
#      so Persian code points are never mangled by the legacy OEM code page 437.
#      This is about ENCODING, not text direction.
#   2. Adds Persian punctuation (U+060C U+061B U+061F) to PSReadLine word
#      delimiters so Ctrl+Left/RightArrow and Ctrl+W respect Persian word breaks.
#   3. Leaves the prompt, colours, icons, aliases, modules, key bindings,
#      prediction settings and command history completely untouched.
#
# Fully additive and guarded. To undo, delete only this block.
# ═══════════════════════════════════════════════════════════════════════════════
try {
    $faUtf8 = New-Object System.Text.UTF8Encoding($false)
    if ([Console]::OutputEncoding.CodePage -ne 65001) { [Console]::OutputEncoding = $faUtf8 }
    if ($OutputEncoding.CodePage -ne 65001)          { $OutputEncoding          = $faUtf8 }
} catch { }
if ($script:N13InteractiveConsole) {
try {
    Import-Module PSReadLine -ErrorAction SilentlyContinue
    if (Get-Module -Name PSReadLine -ErrorAction SilentlyContinue) {
        $faOpts = Get-PSReadLineOption
        $faDelims = $faOpts.WordDelimiters
        foreach ($faChar in [char[]]'،؛؟') {
            if ($faDelims.IndexOf($faChar) -lt 0) { $faDelims += $faChar }
        }
        if ($faDelims -ne $faOpts.WordDelimiters) {
            Set-PSReadLineOption -WordDelimiters $faDelims
        }
    }
} catch { }
}


# ==============================================================================
# get-largest - read-only recursive directory size analysis (added 2026-11-08)
# Lists the immediate subdirectories of a location, largest first.
# Skips reparse points (symlinks/junctions) to prevent recursion loops and
# continues past unreadable files/directories. Never writes to scanned paths.
# ==============================================================================
if (-not (Test-Path -LiteralPath 'Function:\get-largest')) {
    function get-largest {
        <#
        .SYNOPSIS
            Lists immediate subdirectories sorted by total recursive size.

        .DESCRIPTION
            Read-only disk usage report. Recursively measures every immediate
            subdirectory of the selected location (including hidden files and
            folders) and displays them in descending size order.

            Symbolic links, junctions and other reparse points are skipped so a
            link loop can never cause infinite recursion. Files or folders that
            cannot be read are skipped and summarized as warnings; they never
            abort the scan. Results are sorted numerically by exact byte count.

        .PARAMETER Path
            Directory to analyze. Defaults to the current location (Get-Location).
            Works with any drive or UNC path.

        .PARAMETER Top
            Show only the N largest directories. Defaults to all of them.

        .EXAMPLE
            get-largest

            Analyzes the current directory and shows every immediate subdirectory.

        .EXAMPLE
            get-largest -Top 10

            Shows only the ten largest immediate subdirectories.

        .EXAMPLE
            get-largest -Top 5 -Path 'C:\Users'

            Analyzes C:\Users and shows the five largest subdirectories.

        .NOTES
            Read-only command. Requires no administrator privileges.
        #>
        [CmdletBinding()]
        param(
            [Parameter(Position = 0)]
            [ValidateNotNullOrEmpty()]
            [string]$Path = (Get-Location).ProviderPath,

            [ValidateRange(1, 2147483647)]
            [int]$Top = [int]::MaxValue
        )

        # ---------------------------------------------------------------------
        # Format an exact byte count using invariant culture (B, KB, MB, GB, TB, PB).
        # ---------------------------------------------------------------------
        function ConvertTo-ReadableSize {
            param([long]$Bytes)

            $inv = [System.Globalization.CultureInfo]::InvariantCulture
            if ($Bytes -lt 0)      { $Bytes = 0 }
            if ($Bytes -lt 1KB)    { return ('{0} B' -f $Bytes) }
            if ($Bytes -lt 1MB)    { return [string]::Format($inv, '{0:0.##} KB', ($Bytes / 1KB)) }
            if ($Bytes -lt 1GB)    { return [string]::Format($inv, '{0:0.##} MB', ($Bytes / 1MB)) }
            if ($Bytes -lt 1TB)    { return [string]::Format($inv, '{0:0.##} GB', ($Bytes / 1GB)) }
            if ($Bytes -lt 1PB)    { return [string]::Format($inv, '{0:0.##} TB', ($Bytes / 1TB)) }
            return [string]::Format($inv, '{0:0.##} PB', ($Bytes / 1PB))
        }

        # ---------------------------------------------------------------------
        # Recursively total a directory tree with an explicit stack (no recursive
        # function calls, so deep trees cannot exhaust the call stack).
        # ---------------------------------------------------------------------
        function Measure-DirectoryTree {
            param(
                [System.IO.DirectoryInfo]$Directory,
                [hashtable]$Stats,
                [System.Collections.Generic.List[string]]$Problems
            )

            $total   = [long]0
            $stack   = New-Object 'System.Collections.Generic.Stack[System.IO.DirectoryInfo]'
            $visited = 0
            $stack.Push($Directory)

            while ($stack.Count -gt 0) {
                $current = $stack.Pop()
                $visited++

                # Light progress updates (throttled so large trees stay fast).
                if (($visited % 250) -eq 0) {
                    Write-Progress -Id 2 -Activity 'get-largest: scanning' `
                        -Status ('{0} folders scanned' -f $visited) `
                        -CurrentOperation $current.FullName
                }

                try {
                    foreach ($entry in $current.EnumerateFileSystemInfos()) {
                        try {
                            $attr = $entry.Attributes

                            # Never follow symlinks, junctions or mount points.
                            if (($attr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                                $Stats['Links'] = $Stats['Links'] + 1
                                continue
                            }

                            if (($attr -band [System.IO.FileAttributes]::Directory) -ne 0) {
                                $stack.Push([System.IO.DirectoryInfo]$entry)
                            }
                            else {
                                $total += ([System.IO.FileInfo]$entry).Length
                            }
                        }
                        catch {
                            $Stats['Skipped'] = $Stats['Skipped'] + 1
                            if ($Problems.Count -lt 6) {
                                $Problems.Add(('{0} [{1}]' -f $entry.FullName, $_.Exception.Message))
                            }
                        }
                    }
                }
                catch {
                    $Stats['Skipped'] = $Stats['Skipped'] + 1
                    if ($Problems.Count -lt 6) {
                        $Problems.Add(('{0} [{1}]' -f $current.FullName, $_.Exception.Message))
                    }
                }
            }

            return $total
        }

        # ---------------------------------------------------------------------
        # Validate the target location.
        # ---------------------------------------------------------------------
        try {
            $rootItem = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        }
        catch {
            Write-Error ('cannot access "{0}": {1}' -f $Path, $_.Exception.Message) -ErrorAction Continue
            return
        }

        if (-not $rootItem.PSIsContainer) {
            Write-Error ('"{0}" is not a directory.' -f $Path) -ErrorAction Continue
            return
        }

        if ($rootItem.PSProvider.Name -ne 'FileSystem') {
            Write-Error ('"{0}" is not a file system path.' -f $Path) -ErrorAction Continue
            return
        }

        $rootPath = $rootItem.FullName

        try {
            $subDirs = @($rootItem.EnumerateDirectories() | Sort-Object -Property Name)
        }
        catch {
            Write-Error ('cannot enumerate "{0}": {1}' -f $rootPath, $_.Exception.Message) -ErrorAction Continue
            return
        }

        # ---------------------------------------------------------------------
        # Measure each immediate subdirectory.
        # ---------------------------------------------------------------------
        $results  = New-Object 'System.Collections.Generic.List[object]'
        $stats    = @{ Skipped = 0; Links = 0 }
        $problems = New-Object 'System.Collections.Generic.List[string]'
        $count    = $subDirs.Count
        $index    = 0

        foreach ($dir in $subDirs) {
            $index++
            $pct = if ($count -gt 0) { [int](($index - 1) * 100 / $count) } else { 0 }

            Write-Progress -Id 1 -Activity 'get-largest: measuring directories' `
                -Status ('[{0}/{1}] {2}' -f $index, $count, $dir.Name) `
                -PercentComplete $pct

            $bytes = Measure-DirectoryTree -Directory $dir -Stats $stats -Problems $problems

            $results.Add([pscustomobject]@{
                Rank      = 0
                Directory = $dir.Name
                Size      = (ConvertTo-ReadableSize -Bytes $bytes)
                Bytes     = $bytes
            })
        }

        Write-Progress -Id 1 -Activity 'get-largest: measuring directories' -Completed
        Write-Progress -Id 2 -Activity 'get-largest: scanning' -Completed

        # ---------------------------------------------------------------------
        # Sort numerically by exact bytes (descending), then apply -Top.
        # ---------------------------------------------------------------------
        $sorted = @($results | Sort-Object -Property `
            @{ Expression = 'Bytes'; Descending = $true }, `
            @{ Expression = 'Directory'; Descending = $false })

        $totalFound = $sorted.Count
        $shown      = $sorted
        if ($Top -lt $totalFound) {
            $shown = @($sorted[0..($Top - 1)])
        }

        for ($i = 0; $i -lt $shown.Count; $i++) {
            $shown[$i].Rank = $i + 1
        }

        # ---------------------------------------------------------------------
        # Display the report.
        # ---------------------------------------------------------------------
        Write-Host ''
        Write-Host 'Directory Size Analysis' -ForegroundColor Cyan
        Write-Host ('Location: {0}' -f $rootPath)
        Write-Host ''

        if ($shown.Count -eq 0) {
            Write-Host 'No subdirectories found.' -ForegroundColor Yellow
        }
        else {
            # Size columns to their content for a clean, readable table.
            $nameWidth = 9
            $sizeWidth = 4
            foreach ($row in $shown) {
                if ($row.Directory.Length -gt $nameWidth) { $nameWidth = $row.Directory.Length }
                if ($row.Size.Length -gt $sizeWidth)      { $sizeWidth = $row.Size.Length }
            }

            $table = $shown |
                Format-Table -Property `
                    @{ Label = 'Rank'; Expression = { $_.Rank }; Alignment = 'Right'; Width = 4 },
                    @{ Label = 'Directory'; Expression = { $_.Directory }; Width = ($nameWidth + 2) },
                    @{ Label = 'Size'; Expression = { $_.Size }; Alignment = 'Right'; Width = ($sizeWidth + 2) } |
                Out-String -Width 4096
            Write-Host $table.TrimEnd()

            Write-Host ''
            $noun = if ($shown.Count -eq 1) { 'directory' } else { 'directories' }
            $suffix = if ($Top -lt $totalFound) {
                ' (showing top {0} of {1})' -f $shown.Count, $totalFound
            } else { '' }
            Write-Host ('Total: {0} {1}{2}' -f $shown.Count, $noun, $suffix)
        }

        # ---------------------------------------------------------------------
        # Surface skipped items without flooding the console.
        # ---------------------------------------------------------------------
        if ($stats['Links'] -gt 0) {
            Write-Host ''
            Write-Host ('Note: skipped {0} symbolic link/junction item(s) to avoid recursion.' -f $stats['Links']) -ForegroundColor DarkYellow
        }

        if ($stats['Skipped'] -gt 0) {
            Write-Host ''
            Write-Warning ('{0} item(s) could not be read and were skipped.' -f $stats['Skipped'])
            foreach ($problem in $problems) {
                Write-Host ('  - {0}' -f $problem) -ForegroundColor DarkYellow
            }
            if ($stats['Skipped'] -gt $problems.Count) {
                Write-Host ('  ... and {0} more.' -f ($stats['Skipped'] - $problems.Count)) -ForegroundColor DarkYellow
            }
        }
    }
}

# Keep the global namespace tidy: drop loader-only variables (state/commands stay).
Remove-Variable -Name modulePath, modules, module, moduleFile, missingModules, psrl, faUtf8, faOpts, faDelims, faChar, pythonCandidates, pythonExe -Scope Global -ErrorAction SilentlyContinue

