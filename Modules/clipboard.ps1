# ═══════════════════════════════════════════════════════════════════════════════
# 📋 Clipboard Utilities
# ═══════════════════════════════════════════════════════════════════════════════

function clip-copy {
    [CmdletBinding()]
    param([Parameter(Mandatory, ValueFromPipeline)][string]$text)

    process {
        Set-Clipboard -Value $text
        Write-Host "✓ Copied to clipboard" -ForegroundColor Green
    }
}

function clip-paste {
    Get-Clipboard
}

function clip-file {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$file)

    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        Write-Host "✗ File not found: $file" -ForegroundColor Red
        return
    }

    Get-Content -LiteralPath $file | Set-Clipboard
    Write-Host "✓ File content copied to clipboard" -ForegroundColor Green
}
