# ==============================================================================
# N13 C: Drive Manager - Duplicate detection (analysis only, never deletes)
# Size prefilter -> SHA-256 verification. Bounded to avoid full-drive hashing.
# ==============================================================================

function Find-N13DuplicateFiles {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string[]]$Paths,
        [int]$MinSizeMB = 5,
        [int]$MaxFiles = 40000,
        [double]$MaxHashGB = 8,
        $Session
    )
    $minBytes = [long]$MinSizeMB * 1MB
    $bySize = @{}
    $total = 0
    $skipNames = @('WinSxS', 'System32', 'SysWOW64', 'DriverStore', 'Installer', '$Recycle.Bin', 'System Volume Information')

    foreach ($root in $Paths) {
        if (Test-N13Cancelled -Session $Session) { break }
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        $stack = New-Object 'System.Collections.Generic.Stack[System.IO.DirectoryInfo]'
        $stack.Push([System.IO.DirectoryInfo]$root)
        while ($stack.Count -gt 0) {
            if (Test-N13Cancelled -Session $Session) { break }
            $dir = $stack.Pop()
            try {
                foreach ($entry in $dir.EnumerateFileSystemInfos()) {
                    if (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                    if (($entry.Attributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
                        if ($skipNames -contains $entry.Name) { continue }
                        $stack.Push([System.IO.DirectoryInfo]$entry)
                        continue
                    }
                    $fi = [System.IO.FileInfo]$entry
                    if ($fi.Length -lt $minBytes) { continue }
                    $total++
                    if ($total -ge $MaxFiles) { break }
                    $key = [string]$fi.Length
                    if (-not $bySize.ContainsKey($key)) { $bySize[$key] = New-Object 'System.Collections.Generic.List[System.IO.FileInfo]' }
                    $bySize[$key].Add($fi)
                }
            }
            catch { continue }
            if ($total -ge $MaxFiles) { break }
        }
    }

    $candidates = @()
    foreach ($key in $bySize.Keys) {
        if ($bySize[$key].Count -gt 1) { $candidates += , $bySize[$key] }
    }
    if ($candidates.Count -eq 0) { return @() }

    $sha = [System.Security.Cryptography.SHA256]::Create()
    $hashedBytes = [double]0
    $hashedGroups = New-Object 'System.Collections.Generic.List[object]'
    try {
        foreach ($group in $candidates) {
            if (Test-N13Cancelled -Session $Session) { break }
            $byHash = @{}
            foreach ($fi in $group) {
                if (Test-N13Cancelled -Session $Session) { break }
                if ($hashedBytes -ge ($MaxHashGB * 1GB)) { break }
                $hash = $null
                try {
                    $fs = [System.IO.File]::Open($fi.FullName, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                    try { $hash = [System.BitConverter]::ToString($sha.ComputeHash($fs)).Replace('-', '') }
                    finally { $fs.Dispose() }
                }
                catch { continue }
                $hashedBytes += [double]$fi.Length
                if (-not $byHash.ContainsKey($hash)) { $byHash[$hash] = New-Object 'System.Collections.Generic.List[System.IO.FileInfo]' }
                $byHash[$hash].Add($fi)
            }
            foreach ($hash in $byHash.Keys) {
                $files = $byHash[$hash]
                if ($files.Count -lt 2) { continue }
                $size = [long]$files[0].Length
                $dupes = @($files | Select-Object -Skip 1 | ForEach-Object { $_.FullName })
                $hashedGroups.Add([pscustomobject]@{
                    Hash             = $hash
                    SizeBytes        = $size
                    FileCount        = $files.Count
                    OriginalPath     = $files[0].FullName
                    DuplicatePaths   = $dupes
                    RecoverableBytes = [long]($size * ($files.Count - 1))
                })
            }
        }
    }
    finally { $sha.Dispose() }

    return @($hashedGroups | Sort-Object -Property RecoverableBytes -Descending)
}
