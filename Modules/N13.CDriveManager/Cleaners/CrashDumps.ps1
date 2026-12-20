# Diagnostic crash dumps older than 7 days.
Register-N13Cleaner @{
    Id              = 'CrashDumps'
    DisplayName     = 'Crash dumps'
    Description     = 'User crash dumps and Windows minidumps older than 7 days.'
    Mode            = 'Deep'
    Risk            = 'Low'
    RequiresAdmin   = $true
    MinAgeHours     = 168
    Deletion        = 'Files'
    DefaultSelected = $false
    Targets         = @(
        @{ Path = '%LOCALAPPDATA%\CrashDumps'; Recurse = $false; Include = @('*.dmp', '*.mdmp') }
        @{ Path = 'C:\Windows\Minidump'; Recurse = $false; Include = @('*.dmp'); RequiresAdmin = $true }
    )
    Notes           = 'Useful only for diagnosing a past crash. Nothing is deleted while a dump is being written.'
}
