# ═══════════════════════════════════════════════════════════════════════════════
# N13 Deep Application Uninstaller - compatibility loader
# -------------------------------------------------------------------------------
# Historically this file dot-sourced the engine into global scope. It now imports
# the properly scoped N13.AppUninstaller module and exports its public commands
# globally while keeping internal helpers private.
# ═══════════════════════════════════════════════════════════════════════════════

$__n13auManifest = Join-Path $PSScriptRoot 'N13.AppUninstaller\N13.AppUninstaller.psd1'
if (Test-Path -LiteralPath $__n13auManifest) {
    Import-Module $__n13auManifest -Global -Force -DisableNameChecking -ErrorAction Stop
}
else {
    Write-Warning "N13.AppUninstaller manifest missing: $__n13auManifest"
}
Remove-Variable -Name __n13auManifest -ErrorAction SilentlyContinue
