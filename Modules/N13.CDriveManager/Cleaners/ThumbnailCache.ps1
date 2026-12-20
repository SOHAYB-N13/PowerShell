# Thumbnail/icon cache databases. Explorer usually locks them; locked files are
# reported as skipped rather than forced.
Register-N13Cleaner @{
    Id              = 'ThumbnailCache'
    DisplayName     = 'Thumbnail and icon caches'
    Description     = 'thumbcache_*.db and iconcache_*.db in the Explorer cache directory.'
    Mode            = 'Quick'
    Risk            = 'Safe'
    RequiresAdmin   = $false
    MinAgeHours     = 24
    Deletion        = 'Files'
    DefaultSelected = $true
    Targets         = @(
        @{ Path = '%LOCALAPPDATA%\Microsoft\Windows\Explorer'; Recurse = $false; Include = @('thumbcache_*.db', 'iconcache_*.db') }
    )
    Notes           = 'Explorer may hold these files open. Nothing is forced; skipped files are counted.'
}
