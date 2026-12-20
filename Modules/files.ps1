# ═══════════════════════════════════════════════════════════════════════════════
# 📄 Enhanced File Listing
# ═══════════════════════════════════════════════════════════════════════════════

function ll {
    param(
        [string]$Filter = "*",
        [switch]$a,
        [switch]$l
    )

    $params = @{
        Path        = $PWD
        Filter      = $Filter
        Force       = $a.IsPresent
        ErrorAction = "SilentlyContinue"
    }

    $items = Get-ChildItem @params |
             Sort-Object PSIsContainer -Descending |
             Sort-Object Name

    if ($l) {
        $items | Format-Table Name,
            @{L="Size";E={Format-FileSize $_.Length}},
            LastWriteTime, Mode -AutoSize
        return
    }

    # محاسبهٔ پهنای ستون Name بر اساس طولانی‌ترین نام
    $maxNameLen = if ($items.Count -gt 0) {
        ($items | ForEach-Object { $_.Name.Length } | Measure-Object -Maximum).Maximum
    } else { 0 }
    if ($maxNameLen -lt 30) { $maxNameLen = 30 }

    foreach ($item in $items) {
        $icon  = Get-FileIcon  $item
        $color = Get-FileColor $item

        if ($item.PSIsContainer) {
            $count = try {
                @(Get-ChildItem -LiteralPath $item.FullName -Force -ErrorAction Stop).Count
            } catch { 0 }
            $sizeStr = if ($count -gt 0) { "$count items" } else { "–" }
        }
        else {
            # خواندن صحیح حجم فایل‌ها در مسیرهای یونیکد
            $realSize = (Get-Item -LiteralPath $item.FullName -Force).Length
            $sizeStr = Format-FileSize $realSize
        }

        # نمایش خروجی با ستون‌های ترازشده
        Write-Host "$icon " -NoNewline
        Write-Host ("{0,-$maxNameLen}" -f $item.Name) -ForegroundColor $color -NoNewline
        Write-Host (" {0,14}" -f $sizeStr) -ForegroundColor DarkGray -NoNewline
        Write-Host "  $($item.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))" -ForegroundColor DarkGray
    }
}

function Get-FileIcon {
    param($item)
    
    if ($item.PSIsContainer) { return "📁" }
    
    switch -Regex ($item.Extension) {
        '\.(exe|bat|cmd|ps1|sh)$' { return "⚙️" }
        '\.(txt|md|log|rtf)$' { return "📄" }
        '\.(jpg|png|gif|bmp|svg|ico|webp)$' { return "🖼️" }
        '\.(zip|rar|7z|tar|gz|bz2)$' { return "📦" }
        '\.(mp3|wav|flac|ogg|aac)$' { return "🎵" }
        '\.(mp4|avi|mkv|mov|wmv)$' { return "🎬" }
        '\.pdf$' { return "📕" }
        '\.(docx?|xlsx?|pptx?)$' { return "📊" }
        '\.(json|xml|yaml|yml|toml)$' { return "⚙️" }
        '\.(js|ts|jsx|tsx|py|java|cpp|cs|go|rs|rb|php)$' { return "💻" }
        '\.(html|css|scss|sass|less)$' { return "🌐" }
        '\.(sql|mdb|db|sqlite)$' { return "🗄️" }
        default { return "📃" }
    }
}

function Get-FileColor {
    param($item)
    
    if ($item.PSIsContainer) { return "Blue" }
    
    switch -Regex ($item.Extension) {
        '\.(exe|bat|cmd|ps1)$' { return "Green" }
        '\.(md|txt)$' { return "White" }
        '\.(json|yaml|xml)$' { return "Cyan" }
        default { return "White" }
    }
}

function Format-FileSize {
    param([long]$size)

    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    if ($size -eq 0) { return "0 B" }
    if ($size -lt 1KB) { return [string]::Format($inv, '{0:N0} B', $size) }
    if ($size -lt 1MB) { return [string]::Format($inv, '{0:N1} KB', ($size / 1KB)) }
    if ($size -lt 1GB) { return [string]::Format($inv, '{0:N1} MB', ($size / 1MB)) }
    return [string]::Format($inv, '{0:N2} GB', ($size / 1GB))
}

function la { 
    Get-ChildItem -Force | 
    Sort-Object PSIsContainer -Descending | 
    Sort-Object Name 
}

function lt { 
    Get-ChildItem | 
    Sort-Object LastWriteTime -Descending | 
    Select-Object -First 10 
}

function lsize { 
    Get-ChildItem | 
    Sort-Object Length -Descending | 
    Select-Object -First 10 
}

# ═══════════════════════════════════════════════════════════════════════════════
# 🗂️ Directory Operations
# ═══════════════════════════════════════════════════════════════════════════════

function mkcd {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$dir)

    if (Test-Path -LiteralPath $dir -PathType Leaf) {
        Write-Error "A file with that name already exists: $dir"
        return
    }
    if (Test-Path -LiteralPath $dir -PathType Container) {
        Set-Location -LiteralPath $dir
        Write-Host "✓ Changed to: $dir" -ForegroundColor Yellow
    } else {
        $null = New-Item -ItemType Directory -Path $dir -Force
        Set-Location -LiteralPath $dir
        Write-Host "✓ Created and moved to: $dir" -ForegroundColor Green
    }
}

# Resolves a filesystem path without wildcard expansion. Relative paths are
# resolved against PowerShell's current location.
function Resolve-N13DeleteTarget {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { throw 'Path cannot be empty.' }
    if ([System.Management.Automation.WildcardPattern]::ContainsWildcardCharacters($Path)) {
        throw "Wildcard characters are not allowed in a recursive delete path: $Path"
    }
    if ($Path -match '^[A-Za-z]:(?![\\/])') {
        throw "Drive-relative paths are not allowed (use C:\path): $Path"
    }
    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    if ([string]::IsNullOrWhiteSpace($full)) { throw "Could not resolve path: $Path" }
    $full = [System.IO.Path]::GetFullPath($full)
    if ($full.Length -gt 3) { $full = $full.TrimEnd('\', '/') }
    return $full
}

# Returns a human-readable reason when a canonical path must never be deleted
# recursively, or $null when the target is permitted (still requires confirmation).
function Get-N13DeleteRefusalReason {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    $p = $Path
    if ($p.Length -gt 3) { $p = $p.TrimEnd('\', '/') }
    if ($p -match '^[A-Za-z]:$' -or $p -match '^[A-Za-z]:\\?$') { return 'drive root' }
    if ($p -match '^[A-Za-z]:\\?$') { return 'drive root' }

    $sep = [System.IO.Path]::DirectorySeparatorChar
    $norm = { param($x) if ($x) { ([System.IO.Path]::GetFullPath([string]$x)).TrimEnd('\', '/') } else { $null } }
    $isSameOrUnder = {
        param($candidate, $root)
        if (-not $root) { return $false }
        if ($candidate.Equals($root, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
        return $candidate.StartsWith($root + '\', [System.StringComparison]::OrdinalIgnoreCase)
    }
    $isAncestorOf = {
        param($candidate, $root)
        if (-not $root) { return $false }
        return $root.StartsWith($candidate + '\', [System.StringComparison]::OrdinalIgnoreCase)
    }

    # Critical operating-system / shared locations: never delete the root or anything below it.
    $systemRoots = @($env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData)
    foreach ($raw in $systemRoots) {
        $root = & $norm $raw
        if ($root -and (& $isSameOrUnder $p $root)) { return "protected system location: $root" }
        if ($root -and (& $isAncestorOf $p $root)) { return "path is an ancestor of protected system location: $root" }
    }

    # The current user's profile root and its ancestors.
    $homeRoot = & $norm $env:USERPROFILE
    if ($homeRoot) {
        if ($p.Equals($homeRoot, [System.StringComparison]::OrdinalIgnoreCase)) { return 'user profile root' }
        if (& $isAncestorOf $p $homeRoot) { return 'path is an ancestor of the user profile' }
    }

    # C:\Users itself (not its descendants) is protected; subfolders are handled below.
    $usersRoot = & $norm (Join-Path $env:SystemDrive 'Users')
    if ($usersRoot -and $p.Equals($usersRoot, [System.StringComparison]::OrdinalIgnoreCase)) { return 'protected system location: users root' }

    # Other user profiles and Windows special profile folders are off limits entirely.
    if ($p -match '(?i)^[A-Za-z]:\\Users\\([^\\]+)(\\|$)') {
        $segment = $Matches[1]
        $myName = Split-Path -Leaf $homeRoot
        if ($segment -ine $myName) { return "another user or special profile folder: $segment" }
    }

    # Well-known personal folders for any user: never delete the folder itself or anything inside.
    if ($p -match '(?i)^[A-Za-z]:\\Users\\[^\\]+\\(Documents|Desktop|Downloads|Pictures|Videos|Music|Favorites|Contacts|Links|Saved Games|Searches|OneDrive[^\\]*)(\\|$)') {
        return 'personal user data folder'
    }

    # AppData container roots: never delete the whole container; specific subfolders are allowed.
    $appDataRoots = @($env:APPDATA, $env:LOCALAPPDATA, (Join-Path $env:USERPROFILE 'AppData'), (Join-Path $env:USERPROFILE 'AppData\LocalLow'))
    foreach ($raw in $appDataRoots) {
        $root = & $norm $raw
        if ($root -and $p.Equals($root, [System.StringComparison]::OrdinalIgnoreCase)) { return 'AppData container root' }
        if ($root -and (& $isAncestorOf $p $root)) { return 'path is an ancestor of an AppData container' }
    }

    return $null
}

function rmrf {
    <#
    .SYNOPSIS
        Safely delete a file or directory tree after validation and confirmation.
    .DESCRIPTION
        Rejects wildcards, reparse points, drive roots, Windows/Program Files/
        ProgramData, the user profile root/ancestors and well-known personal
        folders. Requires ShouldProcess confirmation (use -WhatIf to preview,
        -Confirm:$false to skip the prompt when you are certain).
    .EXAMPLE
        rmrf .\build -WhatIf
        rmrf .\build -Confirm:$false
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory, Position = 0)]
        [ValidateNotNullOrEmpty()]
        [string]$Path
    )

    try { $canonical = Resolve-N13DeleteTarget -Path $Path }
    catch { Write-Error $_.Exception.Message; return }

    $reason = Get-N13DeleteRefusalReason -Path $canonical
    if ($reason) {
        Write-Error ("Refusing to delete '{0}': {1}" -f $canonical, $reason)
        return
    }

    $item = Get-Item -LiteralPath $canonical -Force -ErrorAction SilentlyContinue
    if (-not $item) { Write-Error ("Not found: {0}" -f $canonical); return }
    if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        Write-Error ("Refusing to delete a symbolic link/junction target: {0}" -f $canonical)
        return
    }

    if ($PSCmdlet.ShouldProcess($canonical, 'Recursively delete (Remove-Item -Recurse -Force)')) {
        try {
            Remove-Item -LiteralPath $canonical -Recurse -Force -ErrorAction Stop
            Write-Host ("✓ Deleted: {0}" -f $canonical) -ForegroundColor Green
        }
        catch {
            Write-Error ("Delete failed for '{0}': {1}" -f $canonical, $_.Exception.Message)
        }
    }
}

function touch {
    param([Parameter(Mandatory)][string]$file)
    
    if (Test-Path $file) {
        (Get-Item $file).LastWriteTime = Get-Date
        Write-Host "✓ Updated: $file" -ForegroundColor Green
    } else {
        New-Item -ItemType File -Path $file | Out-Null
        Write-Host "✓ Created: $file" -ForegroundColor Green
    }
}

function cpdir {
    param(
        [Parameter(Mandatory)][string]$source,
        [Parameter(Mandatory)][string]$destination
    )
    
    if (-not (Test-Path $source)) {
        Write-Host "✗ Source not found: $source" -ForegroundColor Red
        return
    }
    
    Copy-Item -Path $source -Destination $destination -Recurse -Force -ErrorAction Stop
    Write-Host "✓ Copied: $source → $destination" -ForegroundColor Green
}

function mvdir {
    param(
        [Parameter(Mandatory)][string]$source,
        [Parameter(Mandatory)][string]$destination
    )
    
    if (-not (Test-Path $source)) {
        Write-Host "✗ Source not found: $source" -ForegroundColor Red
        return
    }
    
    Move-Item -Path $source -Destination $destination -Force -ErrorAction Stop
    Write-Host "✓ Moved: $source → $destination" -ForegroundColor Green
}

# ═══════════════════════════════════════════════════════════════════════════════
# 🌳 Tree View
# ═══════════════════════════════════════════════════════════════════════════════

function tree {
    param(
        [string]$path = ".",
        [int]$depth = 3,
        [switch]$a
    )
    
    $indent = "    "
    $branch = "├── "
    $lastBranch = "└── "
    $vertical = "│   "
    
    function Show-Tree {
        param($currentPath, $currentDepth, $prefix)
        
        if ($currentDepth -ge $depth) { return }
        
        $items = Get-ChildItem -Path $currentPath -Force -ErrorAction SilentlyContinue | 
                 Where-Object { $a -or $_.Name -notmatch '^\.' }
        
        $count = 0
        foreach ($item in $items) {
            $count++
            $isLast = ($count -eq $items.Count)
            $currentPrefix = if ($isLast) { $prefix + $lastBranch } else { $prefix + $branch }
            $nextPrefix = if ($isLast) { $prefix + $indent } else { $prefix + $vertical }
            
            $icon = if ($item.PSIsContainer) { "📁" } else { "📄" }
            Write-Host "$currentPrefix$icon $($item.Name)"
            
            if ($item.PSIsContainer) {
                Show-Tree -currentPath $item.FullName -currentDepth ($currentDepth + 1) -prefix $nextPrefix
            }
        }
    }
    
    Write-Host "📂 $path" -ForegroundColor Cyan
    Show-Tree -currentPath $path -currentDepth 0 -prefix ""
}

# ═══════════════════════════════════════════════════════════════════════════════
# 📦 Archive Operations
# ═══════════════════════════════════════════════════════════════════════════════

# Builds WinRAR arguments without ever placing a password in the process command
# line. When a password is needed, plain "-p" makes WinRAR prompt interactively.
function Get-N13WinRarArguments {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Archive,
        [Parameter(Mandatory)][string]$Destination,
        [switch]$PromptForPassword
    )
    $rarArgs = @('x', '-y', '-o+')
    if ($PromptForPassword) { $rarArgs += '-p' } else { $rarArgs += '-p-' }
    $rarArgs += $Archive
    $rarArgs += ($Destination.TrimEnd('\') + '\')
    return $rarArgs
}

function x {
param(
    [Parameter(Position=0,Mandatory)]
    [string[]]$f,
    [string]$p,
    [string]$o
)

$rar="$env:ProgramFiles\WinRAR\WinRAR.exe"
if(!(Test-Path -LiteralPath $rar)){$rar="${env:ProgramFiles(x86)}\WinRAR\WinRAR.exe"}
if(!(Test-Path -LiteralPath $rar)){Write-Host "WinRAR not found";return}
if ($p) { Write-Warning 'For security the -p password value is not placed on the WinRAR command line; WinRAR will prompt for the password interactively.' }

foreach($i in $f){

$path=(Resolve-Path -Path $i -ErrorAction SilentlyContinue)
if(!$path){Write-Host "not found: $i";continue}

foreach($file in $path){

$dest = if($o){$o}else{[IO.Path]::GetFileNameWithoutExtension($file)}
if(!(Test-Path -LiteralPath $dest)){New-Item -ItemType Directory -Path $dest -Force | Out-Null}

$rarArgs = Get-N13WinRarArguments -Archive ([string]$file) -Destination $dest -PromptForPassword:([bool]$p)
& $rar @rarArgs

if($LASTEXITCODE -eq 0){
Write-Host "✔ extracted -> $dest" -ForegroundColor Green
}else{
Write-Host "✖ failed ($LASTEXITCODE)" -ForegroundColor Red
}

}
}
}




function zip {
    param(
        [Parameter(Mandatory)][string]$path,
        [string]$output
    )
    
    if (-not (Test-Path $path)) {
        Write-Host "✗ Path not found: $path" -ForegroundColor Red
        return
    }
    
    if (-not $output) {
        $output = "$path.zip"
    }
    
    try {
        Compress-Archive -Path $path -DestinationPath $output -Force
        Write-Host "✓ Created: $output" -ForegroundColor Green
    } catch {
        Write-Host "✗ Failed: $_" -ForegroundColor Red
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
# 🔄 File Comparison
# ═══════════════════════════════════════════════════════════════════════════════

function Compare-Files {
    param(
        [Parameter(Mandatory)][string]$file1,
        [Parameter(Mandatory)][string]$file2
    )
    
    if (-not (Test-Path $file1)) {
        Write-Host "✗ File not found: $file1" -ForegroundColor Red
        return
    }
    if (-not (Test-Path $file2)) {
        Write-Host "✗ File not found: $file2" -ForegroundColor Red
        return
    }
    
    $hash1 = (Get-FileHash $file1).Hash
    $hash2 = (Get-FileHash $file2).Hash
    
    if ($hash1 -eq $hash2) {
        Write-Host "✓ Files are identical" -ForegroundColor Green
    } else {
        Write-Host "✗ Files are different" -ForegroundColor Red
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
# 🧹 Cleanup Utilities
# ═══════════════════════════════════════════════════════════════════════════════

function clean-temp {
    <#
    .SYNOPSIS
        Delete temporary files older than a safety window and report the real count/bytes removed.
    .PARAMETER Path
        Directories to clean. Defaults to $env:TEMP and %LOCALAPPDATA%\Temp (deduplicated).
    .PARAMETER OlderThanDays
        Only delete files whose LastWriteTime is older than this many days (default 7).
    .EXAMPLE
        clean-temp -WhatIf
        clean-temp -OlderThanDays 7
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [string[]]$Path,
        [ValidateRange(1, 3650)]
        [int]$OlderThanDays = 7
    )

    if (-not $Path -or $Path.Count -eq 0) {
        $Path = @($env:TEMP, (Join-Path $env:LOCALAPPDATA 'Temp')) | Where-Object { $_ }
    }
    $cutoff = (Get-Date).AddDays(-$OlderThanDays)
    $seenDirs = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $seenFiles = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $candidates = New-Object 'System.Collections.Generic.List[System.IO.FileInfo]'

    foreach ($p in @($Path)) {
        if ([string]::IsNullOrWhiteSpace($p)) { continue }
        try { $full = [System.IO.Path]::GetFullPath($p) } catch { continue }
        if (-not $seenDirs.Add($full)) { continue }
        if (-not (Test-Path -LiteralPath $full -PathType Container)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $full -Recurse -File -Force -ErrorAction SilentlyContinue)) {
            if ($f.LastWriteTime -ge $cutoff) { continue }
            if (($f.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
            if ($seenFiles.Add($f.FullName)) { $candidates.Add($f) }
        }
    }

    $result = [pscustomobject]@{
        Candidates = $candidates.Count
        Deleted    = 0
        Failed     = 0
        BytesFreed = [long]0
        DryRun     = (-not $PSBoundParameters.ContainsKey('Confirm') -and $WhatIfPreference)
    }
    if ($candidates.Count -eq 0) {
        Write-Host ("No temporary files older than {0} day(s)." -f $OlderThanDays) -ForegroundColor Yellow
        return $result
    }

    if ($PSCmdlet.ShouldProcess(("{0} file(s) older than {1} day(s)" -f $candidates.Count, $OlderThanDays), 'Delete temporary files')) {
        foreach ($f in $candidates) {
            try {
                $size = $f.Length
                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
                $result.Deleted++
                $result.BytesFreed += $size
            }
            catch {
                $result.Failed++
            }
        }
        Write-Host ("✓ Cleaned {0} temporary file(s), freed {1} ({2} failed)." -f $result.Deleted, (Format-FileSize $result.BytesFreed), $result.Failed) -ForegroundColor Green
    }
    return $result
}