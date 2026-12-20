# ==============================================================================
# N13 C: Drive Manager - Storage audit report (read-only)
# ==============================================================================

function New-N13StorageReport {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Audit,
        [Parameter(Mandatory)]$Session
    )
    $root = Get-N13ReportRoot -Create
    $reports = Join-Path $root 'Reports'
    if (-not (Test-Path -LiteralPath $reports)) { New-Item -ItemType Directory -Path $reports -Force | Out-Null }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $base = '{0}_Audit' -f $stamp
    $txtPath = Join-Path $reports ($base + '.txt')
    $jsonPath = Join-Path $reports ($base + '.json')
    $envInfo = Get-N13EnvironmentInfo

    $lines = New-Object 'System.Collections.Generic.List[string]'
    $add = { param($s) $lines.Add([string]$s) }
    & $add '======================================================================'
    & $add ' N13 C: DRIVE MANAGER - FULL C: STORAGE AUDIT (READ-ONLY)'
    & $add '======================================================================'
    & $add ('Session          : {0}' -f $Session.Id)
    & $add ('Generated        : {0}' -f $Audit.GeneratedAt)
    & $add ('Scan duration    : {0} s' -f $Audit.DurationSeconds)
    & $add ('Cancelled        : {0}' -f $Audit.Cancelled)
    & $add ''
    & $add '-- ENVIRONMENT -------------------------------------------------------'
    & $add ('Windows          : {0} ({1})' -f $envInfo.WindowsCaption, $envInfo.WindowsVersion)
    & $add ('PowerShell       : {0} {1}' -f $envInfo.PSEdition, $envInfo.PowerShellVersion)
    & $add ('Elevated         : {0}' -f $envInfo.IsElevated)
    & $add ''
    & $add '-- VOLUME C: ---------------------------------------------------------'
    if ($Audit.Volume) {
        & $add ('Capacity         : {0}' -f (Format-N13Size $Audit.Volume.TotalBytes))
        & $add ('Used             : {0} ({1}%)' -f (Format-N13Size $Audit.Volume.UsedBytes), $Audit.Volume.UsedPercent)
        & $add ('Free             : {0}' -f (Format-N13Size $Audit.Volume.FreeBytes))
    }
    else { & $add 'Volume information unavailable.' }
    & $add ''
    & $add '-- LARGEST DIRECTORIES (measured allocation) -------------------------'
    foreach ($d in $Audit.TopDirectories) {
        & $add ('{0,12}  {1}  [{2}]' -f (Format-N13Size $d.AllocatedBytes), $d.Path, $d.Group)
    }
    & $add ''
    & $add '-- LARGEST FILES (>= 200 MB) -----------------------------------------'
    foreach ($f in $Audit.LargestFiles) {
        & $add ('{0,12}  {1}' -f (Format-N13Size $f.LogicalBytes), $f.Path)
    }
    if ($Audit.LargestFiles.Count -eq 0) { & $add 'None found above the threshold.' }
    & $add ''
    & $add '-- CLEANUP CANDIDATES ------------------------------------------------'
    & $add ('Total estimated recoverable (all categories): {0}' -f (Format-N13Size $Audit.CleanupCandidates.TotalAllocatedBytes))
    & $add ('Total candidate files                       : {0}' -f $Audit.CleanupCandidates.TotalFiles)
    foreach ($c in $Audit.CleanupCandidates.Categories) {
        & $add ('{0,12}  {1,-32} {2,-8} {3} file(s)  {4}' -f (Format-N13Size $c.AllocatedBytes), $c.DisplayName, $c.Risk, $c.FileCount, $c.Mode)
    }
    & $add ''
    & $add '-- PROTECTED LOCATIONS -----------------------------------------------'
    foreach ($p in $Audit.ProtectedLocations) {
        & $add ('{0}  {1}  ({2})' -f $(if ($p.Exists) { '[present]' } else { '[absent ]' }), $p.Path, $p.Reason)
    }
    & $add ''
    & $add '-- ACCESS DENIED -----------------------------------------------------'
    if ($Audit.AccessDenied.Count -eq 0) { & $add 'No access-denied locations were reported by the scanners.' }
    else { foreach ($a in $Audit.AccessDenied) { & $add ('  - {0}' -f $a) } }
    & $add ''
    & $add '-- POTENTIAL ABANDONED APPLICATIONS (analysis only) ------------------'
    if ($null -eq $Audit.AbandonedApplications -or $Audit.AbandonedApplications.Count -eq 0) {
        & $add 'No potential abandoned application folders detected.'
    }
    else {
        foreach ($a in $Audit.AbandonedApplications) {
            & $add ('{0,12}  {1}' -f (Format-N13Size $a.AllocatedBytes), $a.Path)
            & $add ('              last write : {0}   confidence: {1}' -f $a.LastWriteUtc, $a.Confidence)
            & $add ('              evidence   : {0}' -f $a.Evidence)
            & $add ('              action     : {0}' -f $a.Action)
        }
        & $add 'These folders are reported only. They are never deleted automatically.'
    }
    & $add ''
    & $add '-- POTENTIAL ANOMALIES -----------------------------------------------'
    if ($Audit.Anomalies.Count -eq 0) { & $add 'No anomalies detected.' }
    else { foreach ($a in $Audit.Anomalies) { & $add ('  - {0}' -f $a) } }
    & $add ''
    if ($null -ne $Audit.Duplicates) {
        & $add '-- DUPLICATE FILES (analysis only, nothing deleted) ------------------'
        if ($Audit.Duplicates.Count -eq 0) { & $add 'No duplicate groups found above the minimum size.' }
        else {
            foreach ($g in $Audit.Duplicates) {
                & $add ('{0,12}  {1} copies  {2}' -f (Format-N13Size $g.SizeBytes), $g.FileCount, $g.Hash)
                & $add ('              original : {0}' -f $g.OriginalPath)
                foreach ($d in $g.DuplicatePaths) { & $add ('              duplicate: {0}' -f $d) }
            }
            $dupTotal = ($Audit.Duplicates | Measure-Object -Property RecoverableBytes -Sum).Sum
            & $add ('Potential recoverable (if duplicates were removed): {0}' -f (Format-N13Size ([long]$dupTotal)))
        }
        & $add ''
    }
    & $add '-- NOTES -------------------------------------------------------------'
    & $add $Audit.Note
    & $add 'No file was deleted or modified by the audit.'
    & $add ('Operation log    : {0}' -f $Session.LogPath)
    & $add ('JSON report      : {0}' -f $jsonPath)
    & $add '======================================================================'

    $text = ($lines -join [Environment]::NewLine) + [Environment]::NewLine
    [System.IO.File]::WriteAllText($txtPath, $text, $script:N13Utf8NoBom)

    $payload = [ordered]@{
        ReportType   = 'StorageAudit'
        Environment  = $envInfo
        Audit        = $Audit
        OperationLog = $Session.LogPath
        TxtReport    = $txtPath
        JsonReport   = $jsonPath
    }
    $json = $payload | ConvertTo-Json -Depth 10
    [System.IO.File]::WriteAllText($jsonPath, $json, $script:N13Utf8NoBom)

    return [pscustomobject]@{ TxtPath = $txtPath; JsonPath = $jsonPath }
}
