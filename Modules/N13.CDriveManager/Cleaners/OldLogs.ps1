# Old Windows diagnostic logs (log/etl/cab) older than 30 days.
Register-N13Cleaner @{
    Id              = 'OldLogs'
    DisplayName     = 'Old Windows diagnostic logs'
    Description     = 'CBS, DISM, WindowsUpdate and other .log/.etl/.cab files older than 30 days.'
    Mode            = 'Deep'
    Risk            = 'Safe'
    RequiresAdmin   = $true
    MinAgeHours     = 720
    Deletion        = 'Files'
    DefaultSelected = $false
    Targets         = @(
        @{ Path = 'C:\Windows\Logs'; Recurse = $true; MaxDepth = 24; Include = @('*.log', '*.etl', '*.cab') }
    )
    Notes           = 'Event log databases (.evtx) and current logs are not targeted.'
}
