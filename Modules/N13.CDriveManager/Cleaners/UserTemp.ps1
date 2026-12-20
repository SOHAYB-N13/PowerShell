# User temporary files - files older than 24 hours only.
Register-N13Cleaner @{
    Id              = 'UserTemp'
    DisplayName     = 'User temporary files'
    Description     = 'Files in the current user TEMP directory older than 24 hours.'
    Mode            = 'Quick'
    Risk            = 'Safe'
    RequiresAdmin   = $false
    MinAgeHours     = 24
    Deletion        = 'Files'
    DefaultSelected = $true
    Targets         = @(
        @{ Path = '%TEMP%'; Recurse = $true; MaxDepth = 64; Exclude = @('*.vhd', '*.vhdx', '*.vmdk', '*.iso') }
    )
    Notes           = 'Files currently in use are skipped. The TEMP directory itself is never removed.'
}
