# ==============================================================================
# N13 C: Drive Manager - Size measurement
# Distinguishes logical length from on-disk allocation. Allocation is measured
# with GetCompressedFileSize (cluster-rounded, compression/sparse aware).
# ==============================================================================

if (-not ('N13Native' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class N13Native {
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern uint GetCompressedFileSize(string lpFileName, out uint lpFileSizeHigh);

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern bool GetDiskFreeSpaceEx(string lpDirectoryName,
        out ulong lpFreeBytesAvailable, out ulong lpTotalNumberOfBytes, out ulong lpTotalNumberOfFreeBytes);
}
'@ -ErrorAction Stop
}

function Get-N13AllocatedSize {
    <# On-disk allocation for one file in bytes, or -1 when unavailable. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    try {
        $high = [uint32]0
        $low = [N13Native]::GetCompressedFileSize($Path, [ref]$high)
        if ($low -eq [uint32]::MaxValue -and $high -eq [uint32]0) { return [long]-1 }
        return ([long]$high * 4294967296) + [long]$low
    }
    catch { return [long]-1 }
}

function Get-N13VolumeInfo {
    <# Capacity / used / free for a drive letter, using the Win32 volume API. #>
    [CmdletBinding()]
    param([ValidatePattern('^[A-Za-z]$')][string]$DriveLetter = 'C')
    $root = '{0}:\' -f $DriveLetter.ToUpperInvariant()
    $free = [uint64]0; $total = [uint64]0; $totalFree = [uint64]0
    $ok = $false
    try {
        $ok = [N13Native]::GetDiskFreeSpaceEx($root, [ref]$free, [ref]$total, [ref]$totalFree)
    }
    catch { $ok = $false }
    if (-not $ok) {
        try {
            $d = Get-PSDrive -Name $DriveLetter -ErrorAction Stop
            $free = [uint64]$d.Free; $total = [uint64]($d.Used + $d.Free); $totalFree = [uint64]$d.Free
        }
        catch { return $null }
    }
    $used = [long]$total - [long]$totalFree
    $pct = 0
    if ($total -gt 0) { $pct = [math]::Round(([double]$used / [double]$total) * 100, 1) }
    return [pscustomobject]@{
        DriveLetter       = $DriveLetter.ToUpperInvariant()
        TotalBytes        = [long]$total
        UsedBytes         = [long]$used
        FreeBytes         = [long]$totalFree
        AvailableBytes    = [long]$free
        UsedPercent       = $pct
        CapturedAt        = (Get-Date).ToString('o')
    }
}

function Test-N13NameMatch {
    param([string]$Name, [string[]]$Patterns)
    if (-not $Patterns -or $Patterns.Count -eq 0) { return $true }
    foreach ($p in $Patterns) { if ($Name -like $p) { return $true } }
    return $false
}

function Measure-N13Path {
    <#
        Efficient, cancellable directory measurement.

        Returns logical bytes, measured on-disk allocation, file/dir counts,
        oldest/newest candidate timestamps, access-denied and skipped counters.
        Never follows reparse points. Optionally returns the eligible file list.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [switch]$Recurse,
        [int]$MaxDepth = 64,
        [double]$MinAgeHours = 0,
        [string[]]$Include,
        [string[]]$Exclude,
        [string[]]$ExcludeDirectoryNames,
        [switch]$CollectFiles,
        [int]$MaxFiles = 500000,
        $Session,
        [switch]$SkipReparse = $true
    )

    $result = [pscustomobject]@{
        Path              = $Path
        Exists            = $false
        LogicalBytes      = [long]0
        AllocatedBytes    = [long]0
        AllocationUnknown = 0
        FileCount         = [long]0
        DirectoryCount    = [long]0
        OldestUtc         = $null
        NewestUtc         = $null
        AccessDenied      = 0
        ReparseSkipped    = 0
        Skipped           = 0
        Truncated         = $false
        Cancelled         = $false
        Errors            = New-Object 'System.Collections.Generic.List[string]'
        Files             = $(if ($CollectFiles) { New-Object 'System.Collections.Generic.List[string]' } else { $null })
    }

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        if (Test-Path -LiteralPath $Path -PathType Leaf) {
            $result.Exists = $true
            $fi = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
            if ($fi -and (($fi.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) -and $SkipReparse) {
                $result.ReparseSkipped++
                return $result
            }
            if ($fi) {
                $result.LogicalBytes = [long]$fi.Length
                $alloc = Get-N13AllocatedSize -Path $fi.FullName
                if ($alloc -lt 0) { $alloc = [long]$fi.Length; $result.AllocationUnknown++ }
                $result.AllocatedBytes = $alloc
                $result.FileCount = 1
                $result.OldestUtc = $fi.LastWriteTimeUtc
                $result.NewestUtc = $fi.LastWriteTimeUtc
                if ($CollectFiles) { $result.Files.Add($fi.FullName) }
            }
        }
        return $result
    }

    $result.Exists = $true
    $rootItem = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($rootItem -and (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) -and $SkipReparse) {
        $result.ReparseSkipped++
        return $result
    }
    $cutoff = $null
    if ($MinAgeHours -gt 0) { $cutoff = (Get-Date).ToUniversalTime().AddHours(-$MinAgeHours) }

    $root = [System.IO.DirectoryInfo]$Path
    $stack = New-Object 'System.Collections.Generic.Stack[object]'
    $stack.Push(@($root, 0))
    $visited = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    [void]$visited.Add($root.FullName.TrimEnd('\'))

    while ($stack.Count -gt 0) {
        if (Test-N13Cancelled -Session $Session) { $result.Cancelled = $true; break }
        $frame = $stack.Pop()
        $dir = [System.IO.DirectoryInfo]$frame[0]
        $depth = [int]$frame[1]
        $result.DirectoryCount++

        try {
            $entries = $dir.EnumerateFileSystemInfos()
        }
        catch [System.UnauthorizedAccessException] {
            $result.AccessDenied++
            if ($result.Errors.Count -lt 20) { $result.Errors.Add(('{0} [access denied]' -f $dir.FullName)) }
            continue
        }
        catch [System.IO.DirectoryNotFoundException] {
            $result.Skipped++
            continue
        }
        catch {
            $result.Skipped++
            if ($result.Errors.Count -lt 20) { $result.Errors.Add(('{0} [{1}]' -f $dir.FullName, $_.Exception.Message)) }
            continue
        }

        try {
            foreach ($entry in $entries) {
                if ($result.FileCount -ge $MaxFiles) { $result.Truncated = $true; break }

                $attr = $entry.Attributes
                $isReparse = (($attr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
                if ($isReparse -and $SkipReparse) { $result.ReparseSkipped++; continue }

                if (($attr -band [System.IO.FileAttributes]::Directory) -ne 0) {
                    if ($ExcludeDirectoryNames -and ($ExcludeDirectoryNames -contains $entry.Name)) { continue }
                    if (-not $Recurse) { continue }
                    if ($depth -ge $MaxDepth) { continue }
                    $canonical = $entry.FullName.TrimEnd('\')
                    if (-not $visited.Add($canonical)) { continue }
                    $stack.Push(@([System.IO.DirectoryInfo]$entry, ($depth + 1)))
                    continue
                }

                $fi = [System.IO.FileInfo]$entry
                if (-not (Test-N13NameMatch -Name $fi.Name -Patterns $Include)) { continue }
                if ($Exclude -and (Test-N13NameMatch -Name $fi.Name -Patterns $Exclude)) { continue }

                $lw = $fi.LastWriteTimeUtc
                if ($cutoff -and $lw -ge $cutoff) { continue }

                $len = [long]0
                try { $len = [long]$fi.Length } catch { $result.Skipped++; continue }
                $result.LogicalBytes += $len
                $alloc = Get-N13AllocatedSize -Path $fi.FullName
                if ($alloc -lt 0) { $alloc = $len; $result.AllocationUnknown++ }
                $result.AllocatedBytes += $alloc
                $result.FileCount++
                if ($null -eq $result.OldestUtc -or $lw -lt $result.OldestUtc) { $result.OldestUtc = $lw }
                if ($null -eq $result.NewestUtc -or $lw -gt $result.NewestUtc) { $result.NewestUtc = $lw }
                if ($CollectFiles) { $result.Files.Add($fi.FullName) }
            }
        }
        catch [System.UnauthorizedAccessException] {
            $result.AccessDenied++
            if ($result.Errors.Count -lt 20) { $result.Errors.Add(('{0} [access denied during enumeration]' -f $dir.FullName)) }
        }
        catch {
            $result.Skipped++
            if ($result.Errors.Count -lt 20) { $result.Errors.Add(('{0} [{1}]' -f $dir.FullName, $_.Exception.Message)) }
        }

        if ($result.Truncated) { break }
    }

    if ($result.AllocationUnknown -gt 0) {
        $result.Errors.Add(('Allocation unavailable for {0} file(s); logical length used for those files.' -f $result.AllocationUnknown))
    }
    return $result
}

function Measure-N13DirectoryChildren {
    <# Measures immediate child directories/files of a location (bounded, read-only). #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [int]$MaxDepth = 2,
        [int]$Top = 25,
        [string[]]$ExcludeDirectoryNames = @('WinSxS', 'System Volume Information', '$Recycle.Bin'),
        $Session
    )
    $out = New-Object 'System.Collections.Generic.List[object]'
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $out }
    try {
        $children = [System.IO.DirectoryInfo]$Path | ForEach-Object { $_.EnumerateFileSystemInfos() }
    }
    catch { return $out }

    foreach ($child in $children) {
        if (Test-N13Cancelled -Session $Session) { break }
        if (($child.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
        if (($child.Attributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
            if ($ExcludeDirectoryNames -contains $child.Name) { continue }
            $m = Measure-N13Path -Path $child.FullName -Recurse -MaxDepth $MaxDepth -Session $Session
            $out.Add([pscustomobject]@{
                Path           = $child.FullName
                Name           = $child.Name
                Type           = 'Directory'
                LogicalBytes   = $m.LogicalBytes
                AllocatedBytes = $m.AllocatedBytes
                FileCount      = $m.FileCount
                AccessDenied   = $m.AccessDenied
                Cancelled      = $m.Cancelled
            })
        }
        else {
            $fi = [System.IO.FileInfo]$child
            $alloc = Get-N13AllocatedSize -Path $fi.FullName
            if ($alloc -lt 0) { $alloc = $fi.Length }
            $out.Add([pscustomobject]@{
                Path           = $fi.FullName
                Name           = $fi.Name
                Type           = 'File'
                LogicalBytes   = [long]$fi.Length
                AllocatedBytes = $alloc
                FileCount      = 1
                AccessDenied   = 0
                Cancelled      = $false
            })
        }
    }
    return @($out | Sort-Object -Property AllocatedBytes -Descending | Select-Object -First $Top)
}
