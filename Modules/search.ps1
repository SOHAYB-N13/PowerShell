# ═══════════════════════════════════════════════════════════════════════════════
# 🔍 Search Functions
# ═══════════════════════════════════════════════════════════════════════════════

function Find-File {
    param(
        [Parameter(Mandatory)][string]$pattern,
        [string]$path = ".",
        [switch]$exact,
        [switch]$i
    )
    
    $options = @{
        Path = $path
        Recurse = $true
        File = $true
        ErrorAction = "SilentlyContinue"
    }
    
    if ($exact) {
        $options.Filter = $pattern
    } else {
        $options.Filter = "*$pattern*"
    }
    
    $excludeDirs = @("node_modules", "__pycache__", ".git", ".venv", "venv", "env", "site-packages", "dist", "build", "bin", "obj", ".idea", ".vs")
    
    $results = Get-ChildItem @options | Where-Object {
        $fullPath = $_.FullName
        $exclude = $false
        foreach ($dir in $excludeDirs) {
            if ($fullPath -match "[\\/]$([regex]::Escape($dir))[\\/]") {
                $exclude = $true
                break
            }
        }
        -not $exclude
    }
    
    if ($i) {
        $results = @($results | Where-Object { $_.Name -like "*$pattern*" })
    }
    
    $results | Select-Object FullName, 
        @{N="Size";E={Format-FileSize $_.Length}},
        @{N="Modified";E={$_.LastWriteTime.ToString("yyyy-MM-dd HH:mm")}} |
    Format-Table -AutoSize
    
    Write-Host "Found: $($results.Count) files" -ForegroundColor $(if ($results.Count -gt 0) { "Green" } else { "Yellow" })
}

function Find-Text {
    param(
        [Parameter(Mandatory)][string]$pattern,
        [string]$path = ".",
        [string[]]$ext = @("*.txt", "*.md", "*.ps1", "*.js", "*.py", "*.json", "*.xml", "*.yaml", "*.yml")
    )
    
    try { [void][regex]::new($pattern) }
    catch { Write-Error ("Invalid regular expression pattern: {0}" -f $_.Exception.Message); return }

    $files = Get-ChildItem -Path $path -Include $ext -Recurse -File -ErrorAction SilentlyContinue
    if (-not $files) {
        Write-Host "No matching files found." -ForegroundColor Yellow
        return
    }
    
    $results = Select-String -Path $files.FullName -Pattern $pattern -ErrorAction SilentlyContinue |
               Select-Object Path, LineNumber, Line -First 50
    
    $results | Format-Table Path, LineNumber, @{N="Content";E={ if ($_.Line.Length -gt 60) { $_.Line.Substring(0, 60) } else { $_.Line } }} -AutoSize
    Write-Host "Found: $($results.Count) matches" -ForegroundColor Green
}

function Find-Large {
    param(
        [int]$minMB = 10,
        [string]$path = "."
    )
    
    Get-ChildItem -Path $path -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Length -gt ($minMB * 1MB) } |
        Sort-Object Length -Descending |
        Select-Object FullName, @{N="Size(MB)";E={[math]::Round($_.Length/1MB,2)}} -First 20 |
        Format-Table -AutoSize
}

function Find-Old {
    param(
        [int]$days = 30,
        [string]$path = "."
    )
    
    $cutoff = (Get-Date).AddDays(-$days)
    Get-ChildItem -Path $path -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -lt $cutoff } |
        Sort-Object LastWriteTime |
        Select-Object FullName, LastWriteTime -First 20 |
        Format-Table -AutoSize
}