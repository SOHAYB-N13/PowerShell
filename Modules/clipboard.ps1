# ═══════════════════════════════════════════════════════════════════════════════
# 📋 Clipboard Utilities
# ═══════════════════════════════════════════════════════════════════════════════

function clip-copy {
    param([Parameter(Mandatory, ValueFromPipeline)][string]$text)
    
    Set-Clipboard -Value $text
    Write-Host "✓ Copied to clipboard" -ForegroundColor Green
}

function clip-paste {
    Get-Clipboard
}

function clip-file {
    param([Parameter(Mandatory)][string]$file)
    
    if (-not (Test-Path $file)) {
        Write-Host "✗ File not found: $file" -ForegroundColor Red
        return
    }
    
    Get-Content $file | Set-Clipboard
    Write-Host "✓ File content copied to clipboard" -ForegroundColor Green
}