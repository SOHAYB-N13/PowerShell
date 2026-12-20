# Delivery Optimization peer cache - uses the supported cmdlet when available.
Register-N13Cleaner @{
    Id              = 'DeliveryOptimization'
    DisplayName     = 'Delivery Optimization cache'
    Description     = 'Delivery Optimization content cache used for update distribution.'
    Mode            = 'Deep'
    Risk            = 'Medium'
    RequiresAdmin   = $true
    MinAgeHours     = 24
    Deletion        = 'DeliveryOptimization'
    DefaultSelected = $false
    Targets         = @(
        @{ Path = 'C:\Windows\SoftwareDistribution\DeliveryOptimization'; Recurse = $true; MaxDepth = 16 }
        @{ Path = 'C:\Windows\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache'; Recurse = $true; MaxDepth = 16 }
        @{ Path = 'C:\ProgramData\Microsoft\Windows\DeliveryOptimization\Cache'; Recurse = $true; MaxDepth = 16 }
    )
    Notes           = 'Uses Delete-DeliveryOptimizationCache when present; otherwise removes unlocked cache files only.'
}
