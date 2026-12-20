# Prefetch traces. Explicitly limited to *.pf files; ReadyBoot and other files
# in the directory are never touched.
Register-N13Cleaner @{
    Id              = 'Prefetch'
    DisplayName     = 'Prefetch traces (*.pf only)'
    Description     = 'Windows prefetch trace files; recreated automatically by Windows.'
    Mode            = 'Deep'
    Risk            = 'Safe'
    RequiresAdmin   = $true
    MinAgeHours     = 24
    Deletion        = 'Files'
    DefaultSelected = $false
    Targets         = @(
        @{ Path = 'C:\Windows\Prefetch'; Recurse = $false; Include = @('*.pf') }
    )
    Notes           = 'Only .pf files are eligible. ReadyBoot and other diagnostic files are excluded.'
}
