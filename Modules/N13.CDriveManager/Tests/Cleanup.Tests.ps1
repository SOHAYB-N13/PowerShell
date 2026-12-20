# Cleanup tests - destructive operations are limited to the disposable sandbox.

function Invoke-N13CleanupTests {
    $m = $script:N13Module
    $sandbox = $script:N13TestSandbox

    # --- dry run ----------------------------------------------------------
    $dryDir = Join-Path $sandbox 'cleanup-dry'
    $dryFile = New-N13TestFile -Path (Join-Path $dryDir 'old.tmp') -SizeKB 16 -AgeDays 3
    $scan = New-N13TestScan -TargetPath $dryDir -MinAgeHours 0
    $session = & $m { New-N13Session -Mode Quick }
    $r = & $m { param($s, $ss) Invoke-N13FileCategoryCleanup -Scan $s -Session $ss -DryRun } $scan $session
    Assert-N13Equal 'DryRun' $r.Status 'Dry run status reported'
    Assert-N13True ($r.FilesWouldDelete -ge 1) 'Dry run counts files that would be deleted'
    Assert-N13True (Test-Path -LiteralPath $dryFile) 'Dry run deletes nothing'

    # --- real deletion inside sandbox ------------------------------------
    $realDir = Join-Path $sandbox 'cleanup-real'
    [void](New-N13TestFile -Path (Join-Path $realDir 'a.tmp') -SizeKB 32 -AgeDays 3)
    [void](New-N13TestFile -Path (Join-Path $realDir 'b.tmp') -SizeKB 32 -AgeDays 3)
    $scan = New-N13TestScan -TargetPath $realDir -MinAgeHours 0
    $session = & $m { New-N13Session -Mode Quick }
    $r = & $m { param($s, $ss) Invoke-N13FileCategoryCleanup -Scan $s -Session $ss } $scan $session
    Assert-N13Equal 2 $r.FilesDeleted 'Two sandbox files deleted'
    Assert-N13True ($r.RemovedAllocatedBytes -gt 0) 'Removed allocation reported'
    Assert-N13Equal 0 @(Get-ChildItem -LiteralPath $realDir -File -ErrorAction SilentlyContinue).Count 'Sandbox directory is empty after deletion'

    # --- repeated execution ----------------------------------------------
    $scan = New-N13TestScan -TargetPath $realDir -MinAgeHours 0
    $session = & $m { New-N13Session -Mode Quick }
    $r2 = & $m { param($s, $ss) Invoke-N13FileCategoryCleanup -Scan $s -Session $ss } $scan $session
    Assert-N13Equal 0 $r2.FilesDeleted 'Second run deletes nothing'

    # --- locked file ------------------------------------------------------
    $lockDir = Join-Path $sandbox 'cleanup-locked'
    $lockFile = New-N13TestFile -Path (Join-Path $lockDir 'locked.tmp') -SizeKB 8 -AgeDays 3
    $fs = [System.IO.File]::Open($lockFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    try {
        $scan = New-N13TestScan -TargetPath $lockDir -MinAgeHours 0
        $session = & $m { New-N13Session -Mode Quick }
        $r = & $m { param($s, $ss) Invoke-N13FileCategoryCleanup -Scan $s -Session $ss } $scan $session
        Assert-N13True ($r.FilesSkippedLocked -ge 1) 'Locked file counted as skipped'
        Assert-N13Equal 0 $r.FilesDeleted 'Locked file is not force-deleted'
        Assert-N13True (Test-Path -LiteralPath $lockFile) 'Locked file still exists'
    }
    finally { $fs.Dispose() }

    # --- age safety -------------------------------------------------------
    $ageDir = Join-Path $sandbox 'cleanup-age'
    $newFile = New-N13TestFile -Path (Join-Path $ageDir 'fresh.tmp') -SizeKB 8
    $scan = New-N13TestScan -TargetPath $ageDir -MinAgeHours 24
    $session = & $m { New-N13Session -Mode Quick }
    $r = & $m { param($s, $ss) Invoke-N13FileCategoryCleanup -Scan $s -Session $ss } $scan $session
    Assert-N13Equal 0 $r.FilesDeleted 'File inside age window is not deleted'
    Assert-N13True (Test-Path -LiteralPath $newFile) 'Fresh file still exists'

    # --- empty directory pruning -----------------------------------------
    $pruneDir = Join-Path $sandbox 'cleanup-prune'
    $nested = Join-Path $pruneDir 'emptyA\emptyB'
    New-Item -ItemType Directory -Path $nested -Force | Out-Null
    [void](New-N13TestFile -Path (Join-Path $pruneDir 'only.tmp') -SizeKB 4 -AgeDays 3)
    $scan = New-N13TestScan -TargetPath $pruneDir -MinAgeHours 0
    $session = & $m { New-N13Session -Mode Quick }
    $r = & $m { param($s, $ss) Invoke-N13FileCategoryCleanup -Scan $s -Session $ss } $scan $session
    Assert-N13True ($r.DirectoriesRemoved -ge 2) 'Empty directories pruned'
    Assert-N13False (Test-Path -LiteralPath (Join-Path $pruneDir 'emptyA')) 'Nested empty directory removed'
    Assert-N13True (Test-Path -LiteralPath $pruneDir) 'Category root is preserved'

    # --- cancellation -----------------------------------------------------
    $cancelDir = Join-Path $sandbox 'cleanup-cancel'
    $cancelFile = New-N13TestFile -Path (Join-Path $cancelDir 'keep.tmp') -SizeKB 8 -AgeDays 3
    $scan = New-N13TestScan -TargetPath $cancelDir -MinAgeHours 0
    $session = & $m { New-N13Session -Mode Quick }
    $session.Cancel.Requested = $true
    $r = & $m { param($s, $ss) Invoke-N13FileCategoryCleanup -Scan $s -Session $ss } $scan $session
    Assert-N13Equal 'Cancelled' $r.Status 'Cancelled cleanup reports status'
    Assert-N13True (Test-Path -LiteralPath $cancelFile) 'Cancelled cleanup deletes nothing'

    # --- no targets -------------------------------------------------------
    $scan = New-N13TestScan -TargetPath $sandbox -MinAgeHours 0
    $scan.Targets = @()
    $session = & $m { New-N13Session -Mode Quick }
    $r = & $m { param($s, $ss) Invoke-N13FileCategoryCleanup -Scan $s -Session $ss } $scan $session
    Assert-N13Equal 'Skipped' $r.Status 'Category without targets is skipped'

    # --- public command + report (dry run) -------------------------------
    $publicDir = Join-Path $sandbox 'cleanup-public'
    [void](New-N13TestFile -Path (Join-Path $publicDir 'old-public.tmp') -SizeKB 16 -AgeDays 3)
    $result = Clear-CDriveSpace -Mode Quick -Categories UserTemp -DryRun -Yes -NoElevate
    if ($null -eq $result) {
        Skip-N13Test 'Public command dry run' 'no eligible UserTemp files at this moment'
    }
    else {
        Assert-N13True $result.DryRun 'Public command reports dry run'
        Assert-N13Equal 0 $result.FilesDeleted 'Public dry run deletes nothing'
        Assert-N13True ($result.FilesWouldDelete -ge 1) 'Public dry run reports would-delete count'
        Assert-N13Equal 'Passed' $result.VerificationStatus 'Protected-path verification passed'

        $latest = Get-N13LatestReport -Kind Cleanup
        Assert-N13True ($null -ne $latest) 'Cleanup report file exists'
        if ($latest) {
            Assert-N13Equal '.txt' $latest.Extension 'Latest report is the human-readable TXT file'
            $jsonPath = [System.IO.Path]::ChangeExtension($latest.FullName, '.json')
            Assert-N13True (Test-Path -LiteralPath $jsonPath) 'Structured JSON report exists'
            if (Test-Path -LiteralPath $jsonPath) {
                $json = Get-Content -LiteralPath $jsonPath -Raw | ConvertFrom-Json
                Assert-N13Equal 'Cleanup' $json.ReportType 'JSON report type is Cleanup'
                Assert-N13True ($json.Result.DryRun -eq $true) 'JSON records dry-run state'
                Assert-N13True ($null -ne $json.Result.EstimatedCandidateBytes) 'JSON separates estimated candidate size'
                Assert-N13True ($null -ne $json.Result.RemovedLogicalBytes) 'JSON separates logical bytes removed'
                Assert-N13True ($null -ne $json.Result.RemovedAllocatedBytes) 'JSON separates allocation removed'
                Assert-N13True ($null -ne $json.Result.ObservedDeltaBytes) 'JSON records observed free-space delta'
            }
        }
    }
}
