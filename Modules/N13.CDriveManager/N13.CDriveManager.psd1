@{
    RootModule        = 'N13.CDriveManager.psm1'
    ModuleVersion     = '2.0.0'
    GUID              = 'b7f4c2a1-9d3e-4f6a-8c21-5e7d0b3a9f14'
    Author            = 'N13'
    CompanyName       = 'N13'
    Copyright         = '(c) N13. All rights reserved.'
    Description       = 'Safe, modular C: drive storage analysis and cleanup. Protects Windows components, personal data and GameLoop/TxGameAssistant.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Clear-CDriveSpace'
        'Get-N13CDriveInfo'
        'Get-N13CleanupCandidate'
        'Show-N13Report'
        'Invoke-N13Cleanup'
        'Get-N13StorageAudit'
        'Get-N13LatestReport'
        'Get-N13ScanSummary'
        'Find-N13DuplicateFiles'
        'Format-Size'
        'Get-FolderSize'
        'Clean-UserTemp'
        'Clean-WindowsTemp'
        'Clean-Prefetch'
        'Clean-ErrorLogs'
        'Clean-WinSxS'
        'Clean-BrowserCache'
        'Clean-RecycleBin'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
    PrivateData       = @{
        PSData = @{
            Tags         = @('Cleanup', 'Storage', 'Windows', 'Maintenance', 'N13')
            ProjectUri   = ''
            ReleaseNotes = 'v2.0: modular architecture, deep scanner, safety guard, measured allocation, JSON/TXT reports, duplicate analysis, DISM without /ResetBase.'
        }
    }
}
