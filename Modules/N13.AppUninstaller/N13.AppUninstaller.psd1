@{
    RootModule        = 'N13.AppUninstaller.psm1'
    ModuleVersion     = '3.0.0'
    GUID              = 'c2e6a1d4-7b3f-4b1e-9a6d-2f8c5e1b7a90'
    Author            = 'N13'
    CompanyName       = 'N13'
    Copyright         = '(c) N13'
    Description       = 'N13 Deep Application Uninstaller: inventory, planning, verified removal, quarantine, restore and audit reports.'
    PowerShellVersion = '7.0'
    FunctionsToExport = @(
        'apps'
        'appinfo'
        'appscan'
        'rmapp'
        'appaudit'
        'Restore-AURemoval'
        'Get-InstalledApps'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @('appdetails')
    PrivateData       = @{
        PSData = @{
            Tags = @('Uninstaller', 'Cleanup', 'Windows', 'N13')
        }
    }
}
