# WinSxS component store - supported DISM maintenance only. No file deletion.
Register-N13Cleaner @{
    Id              = 'WinSxS'
    DisplayName     = 'WinSxS component cleanup (DISM)'
    Description     = 'Runs DISM /Online /Cleanup-Image /StartComponentCleanup. /ResetBase is never used.'
    Mode            = 'Deep'
    Risk            = 'Medium'
    RequiresAdmin   = $true
    MinAgeHours     = 0
    Deletion        = 'Dism'
    DefaultSelected = $false
    Targets         = @()
    Notes           = 'Update uninstall capability is preserved. No file in WinSxS is ever deleted manually.'
}
