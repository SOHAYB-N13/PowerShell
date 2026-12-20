# Windows temporary files - files older than 24 hours only.
Register-N13Cleaner @{
    Id              = 'WindowsTemp'
    DisplayName     = 'Windows temporary files'
    Description     = 'Files in C:\Windows\Temp older than 24 hours.'
    Mode            = 'Quick'
    Risk            = 'Safe'
    RequiresAdmin   = $true
    MinAgeHours     = 24
    Deletion        = 'Files'
    DefaultSelected = $true
    Targets         = @(
        @{ Path = 'C:\Windows\Temp'; Recurse = $true; MaxDepth = 64 }
    )
    Notes           = 'System-owned files require elevation. Locked files are reported, not forced.'
}
