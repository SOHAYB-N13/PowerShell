# ==============================================================================
# N13.AppUninstaller - module root
# Loads the engine files from ..\AppUninstaller into module scope and exports
# only the public commands (internal *-AU* helpers stay private).
# ==============================================================================

$engineRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'AppUninstaller'
$engineFiles = @(
    '00-core.ps1'
    '10-discovery.ps1'
    '20-scanner.ps1'
    '30-removal.ps1'
    '40-ui.ps1'
)
foreach ($file in $engineFiles) {
    $path = Join-Path $engineRoot $file
    if (-not (Test-Path -LiteralPath $path)) { throw "AppUninstaller component missing: $path" }
    . $path
}

if (-not (Get-Alias -Name appdetails -ErrorAction Ignore)) {
    Set-Alias -Name appdetails -Value appinfo
}

Export-ModuleMember -Function @(
    'apps'
    'appinfo'
    'appscan'
    'rmapp'
    'appaudit'
    'Restore-AURemoval'
    'Get-InstalledApps'
) -Alias @('appdetails')
