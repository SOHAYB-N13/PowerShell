# Recycle Bin - Drive C: only, through the supported Shell cmdlet.
Register-N13Cleaner @{
    Id              = 'RecycleBin'
    DisplayName     = 'Recycle Bin (C: only)'
    Description     = 'Empties the Recycle Bin for drive C: only.'
    Mode            = 'Deep'
    Risk            = 'Medium'
    RequiresAdmin   = $false
    MinAgeHours     = 0
    Deletion        = 'RecycleBin'
    DefaultSelected = $false
    Targets         = @()
    Notes           = 'Never falls back to deleting files on other drives. Items on D:, E:, ... are untouched.'
}
