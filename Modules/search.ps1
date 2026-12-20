# ═══════════════════════════════════════════════════════════════════════════════
# 🔍 Search Functions (pruned, reparse-safe recursive walker)
# ═══════════════════════════════════════════════════════════════════════════════

function Get-N13PrunedFiles {
    <#
    .SYNOPSIS
        Enumerates non-hidden files recursively while pruning excluded directories
        before descending and skipping reparse points. Access-denied folders are skipped.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [string[]]$ExcludeDirectoryNames = @(),
        [string[]]$IncludePatterns = @()
    )
    $root = Resolve-Path -LiteralPath $Path -ErrorAction SilentlyContinue
    if (-not $root -or -not (Test-Path -LiteralPath $root.ProviderPath -PathType Container)) { return }
    $exclude = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($name in $ExcludeDirectoryNames) { if ($name) { [void]$exclude.Add($name) } }

    $stack = New-Object 'System.Collections.Generic.Stack[System.IO.DirectoryInfo]'
    $stack.Push([System.IO.DirectoryInfo]$root.ProviderPath)
    while ($stack.Count -gt 0) {
        $dir = $stack.Pop()
        $entries = $null
        try { $entries = @($dir.EnumerateFileSystemInfos()) } catch { continue }
        foreach ($entry in $entries) {
            try {
                $attr = $entry.Attributes
                if (($attr -band [System.IO.FileAttributes]::Hidden) -ne 0) { continue }
                if (($attr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                if (($attr -band [System.IO.FileAttributes]::Directory) -ne 0) {
                    if (-not $exclude.Contains($entry.Name)) { $stack.Push([System.IO.DirectoryInfo]$entry) }
                    continue
                }
                $fi = [System.IO.FileInfo]$entry
                if ($IncludePatterns.Count -gt 0) {
                    $matched = $false
                    foreach ($pat in $IncludePatterns) { if ($fi.Name -like $pat) { $matched = $true; break } }
                    if (-not $matched) { continue }
                }
                Write-Output $fi
            }
            catch { }
        }
    }
}

function Find-File {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)][string]$pattern,
        [string]$path = ".",
        [switch]$exact,
        [switch]$i
    )
    $excludeDirs = @('node_modules', '__pycache__', '.git', '.venv', 'venv', 'env', 'site-packages', 'dist', 'build', 'bin', 'obj', '.idea', '.vs')
    $files = @(Get-N13PrunedFiles -Path $path -ExcludeDirectoryNames $excludeDirs)
    $needle = if ($exact) { $pattern } else { "*$pattern*" }
    $results = @($files | Where-Object { $_.Name -like $needle })
    if ($i) { $results = @($results | Where-Object { $_.Name -like "*$pattern*" }) }

    $results | Select-Object FullName,
        @{N = "Size"; E = { Format-FileSize $_.Length } },
        @{N = "Modified"; E = { $_.LastWriteTime.ToString("yyyy-MM-dd HH:mm") } } |
        Format-Table -AutoSize
    Write-Host "Found: $($results.Count) files" -ForegroundColor $(if ($results.Count -gt 0) { "Green" } else { "Yellow" })
}

function Find-Text {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)][string]$pattern,
        [string]$path = ".",
        [string[]]$ext = @("*.txt", "*.md", "*.ps1", "*.js", "*.py", "*.json", "*.xml", "*.yaml", "*.yml")
    )
    try { [void][regex]::new($pattern) }
    catch { Write-Error ("Invalid regular expression pattern: {0}" -f $_.Exception.Message); return }

    $excludeDirs = @('node_modules', '__pycache__', '.git', '.venv', 'venv', 'env', 'site-packages', 'dist', 'build', 'bin', 'obj', '.idea', '.vs')
    $files = @(Get-N13PrunedFiles -Path $path -ExcludeDirectoryNames $excludeDirs -IncludePatterns $ext)
    if ($files.Count -eq 0) { Write-Host "No matching files found." -ForegroundColor Yellow; return }

    $results = @($files | Select-String -Pattern $pattern -ErrorAction SilentlyContinue | Select-Object -First 50)
    $results | Select-Object Path, LineNumber, @{N = "Content"; E = { if ($_.Line.Length -gt 60) { $_.Line.Substring(0, 60) } else { $_.Line } } } | Format-Table -AutoSize
    Write-Host "Found: $($results.Count) matches" -ForegroundColor Green
}

function Find-Large {
    [CmdletBinding()]
    param([int]$minMB = 10, [string]$path = ".")
    $files = @(Get-N13PrunedFiles -Path $path)
    $files | Where-Object { $_.Length -gt ($minMB * 1MB) } |
        Sort-Object Length -Descending | Select-Object -First 20 |
        Select-Object FullName, @{N = "Size(MB)"; E = { [math]::Round($_.Length / 1MB, 2) } } |
        Format-Table -AutoSize
}

function Find-Old {
    [CmdletBinding()]
    param([int]$days = 30, [string]$path = ".")
    $cutoff = (Get-Date).AddDays(-$days)
    $files = @(Get-N13PrunedFiles -Path $path)
    $files | Where-Object { $_.LastWriteTime -lt $cutoff } |
        Sort-Object LastWriteTime | Select-Object -First 20 |
        Select-Object FullName, LastWriteTime | Format-Table -AutoSize
}
