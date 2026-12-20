# Windows Error Reporting archives older than 7 days.
Register-N13Cleaner @{
    Id              = 'ErrorReports'
    DisplayName     = 'Windows Error Reporting archives'
    Description     = 'Old WER report archives, queues and local dump folders.'
    Mode            = 'Deep'
    Risk            = 'Safe'
    RequiresAdmin   = $true
    MinAgeHours     = 168
    Deletion        = 'Files'
    DefaultSelected = $false
    Targets         = @(
        @{ Path = 'C:\ProgramData\Microsoft\Windows\WER\ReportArchive'; Recurse = $true; MaxDepth = 16 }
        @{ Path = 'C:\ProgramData\Microsoft\Windows\WER\ReportQueue'; Recurse = $true; MaxDepth = 16 }
        @{ Path = 'C:\ProgramData\Microsoft\Windows\WER\Temp'; Recurse = $true; MaxDepth = 16 }
        @{ Path = 'C:\ProgramData\Microsoft\Windows\WER\LocalDumps'; Recurse = $true; MaxDepth = 16 }
        @{ Path = '%LOCALAPPDATA%\Microsoft\Windows\WER'; Recurse = $true; MaxDepth = 16 }
    )
    Notes           = 'Diagnostic history older than 7 days. Current reports are untouched.'
}
