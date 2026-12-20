# Windows Update download cache (superseded downloads only).
Register-N13Cleaner @{
    Id              = 'WindowsUpdateCache'
    DisplayName     = 'Windows Update download cache'
    Description     = 'Downloaded update payloads in SoftwareDistribution\Download.'
    Mode            = 'Deep'
    Risk            = 'Medium'
    RequiresAdmin   = $true
    MinAgeHours     = 24
    Deletion        = 'Files'
    DefaultSelected = $false
    Targets         = @(
        @{ Path = 'C:\Windows\SoftwareDistribution\Download'; Recurse = $true; MaxDepth = 32 }
    )
    Notes           = 'Updates already installed are not affected. Update uninstall capability is preserved.'
}
