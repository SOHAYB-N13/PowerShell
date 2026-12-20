# Safety tests - read-only guard/classifier validation plus disposable sandbox files.

function Invoke-N13SafetyTests {
    $m = $script:N13Module
    $sandbox = $script:N13TestSandbox

    # --- protected Windows components -------------------------------------
    $r = & $m { Test-N13DeletionAllowed -Path 'C:\Windows\System32\kernel32.dll' -Category 'UserTemp' -SkipLockCheck }
    Assert-N13False $r.Allowed 'System32 file rejected'

    $r = & $m { Test-N13DeletionAllowed -Path 'C:\Windows\WinSxS\Manifests\x.manifest' -Category 'WindowsTemp' -SkipLockCheck }
    Assert-N13False $r.Allowed 'WinSxS file rejected'

    $r = & $m { Test-N13DeletionAllowed -Path 'C:\Windows\Installer\abc.msi' -Category 'OldLogs' -SkipLockCheck }
    Assert-N13False $r.Allowed 'Windows Installer cache rejected'

    $r = & $m { Test-N13DeletionAllowed -Path 'C:\Windows\System32\DriverStore\FileRepository\x' -Category 'WindowsUpdateCache' -SkipLockCheck }
    Assert-N13False $r.Allowed 'DriverStore rejected'

    $r = & $m { Test-N13DeletionAllowed -Path 'C:\pagefile.sys' -Category 'WindowsTemp' -SkipLockCheck }
    Assert-N13False $r.Allowed 'pagefile rejected'

    # --- GameLoop / TxGameAssistant --------------------------------------
    foreach ($p in @(
            'C:\Program Files\Tencent\GameLoop\GameLoop.exe',
            'C:\ProgramData\Tencent\TxGameAssistant\cache\x.bin',
            'C:\Users\TestUser\AppData\Roaming\Tencent\GameLoop\cache\a.dat',
            'D:\Games\GameLoop\cache\a.dat'
        )) {
        $r = & $m { param($path) Test-N13DeletionAllowed -Path $path -Category 'ApplicationCache' -SkipLockCheck } $p
        Assert-N13False $r.Allowed ('GameLoop/TxGameAssistant rejected: {0}' -f $p)
    }

    # --- personal data ----------------------------------------------------
    foreach ($p in @(
            'C:\Users\TestUser\Documents\thesis.docx',
            'C:\Users\TestUser\Desktop\photo.jpg',
            'C:\Users\TestUser\Downloads\archive.zip',
            'C:\Users\TestUser\Pictures\family.png',
            'C:\Users\TestUser\source\repo\app.cs'
        )) {
        $r = & $m { param($path) Test-N13DeletionAllowed -Path $path -Category 'UserTemp' -SkipLockCheck } $p
        Assert-N13False $r.Allowed ('Personal data rejected: {0}' -f $p)
    }

    # --- path form safety -------------------------------------------------
    foreach ($p in @('D:\temp\x.tmp', '\\server\share\x.tmp', 'C:\Users\TestUser\AppData\Local\Temp\a.tmp:stream', 'C:\PROGRA~1\x.tmp', 'relative\x.tmp')) {
        $r = & $m { param($path) Test-N13DeletionAllowed -Path $path -Category 'UserTemp' -SkipLockCheck } $p
        Assert-N13False $r.Allowed ('Unsafe path form rejected: {0}' -f $p)
    }

    # --- category anchor mismatch ----------------------------------------
    $r = & $m { Test-N13DeletionAllowed -Path 'C:\Windows\Temp\x.tmp' -Category 'BrowserCache' -SkipLockCheck }
    Assert-N13False $r.Allowed 'Category anchor mismatch rejected'

    # --- allowed old sandbox file ----------------------------------------
    $old = New-N13TestFile -Path (Join-Path $sandbox 'old.tmp') -SizeKB 4 -AgeDays 3
    $r = & $m { param($p) Test-N13DeletionAllowed -Path $p -Category 'UserTemp' -MinAgeHours 24 } $old
    Assert-N13True $r.Allowed 'Old file inside approved TEMP root allowed' $r.Reason
    Assert-N13Equal 'UserTemp' $r.Classification.Category 'Classification agrees with category'

    # --- age window -------------------------------------------------------
    $fresh = New-N13TestFile -Path (Join-Path $sandbox 'fresh.tmp') -SizeKB 2
    $r = & $m { param($p) Test-N13DeletionAllowed -Path $p -Category 'UserTemp' -MinAgeHours 24 } $fresh
    Assert-N13False $r.Allowed 'File inside age safety window rejected'

    # --- locked file ------------------------------------------------------
    $locked = New-N13TestFile -Path (Join-Path $sandbox 'locked.tmp') -SizeKB 2 -AgeDays 3
    $fs = [System.IO.File]::Open($locked, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    try {
        $r = & $m { param($p) Test-N13DeletionAllowed -Path $p -Category 'UserTemp' -MinAgeHours 0 } $locked
        Assert-N13False $r.Allowed 'Locked file rejected'
        Assert-N13Match $r.Reason '(?i)locked|in use' 'Locked reason reported'
    }
    finally { $fs.Dispose() }

    # --- junction / reparse chain ----------------------------------------
    $target = Join-Path $sandbox 'junction-target'
    New-Item -ItemType Directory -Path $target -Force | Out-Null
    $payload = New-N13TestFile -Path (Join-Path $target 'payload.tmp') -SizeKB 3 -AgeDays 3
    $link = Join-Path $sandbox 'junction-link'
    $junctionCreated = $false
    try {
        New-Item -ItemType Junction -Path $link -Target $target -ErrorAction Stop | Out-Null
        $junctionCreated = $true
        $viaLink = Join-Path $link 'payload.tmp'
        $r = & $m { param($p) Test-N13DeletionAllowed -Path $p -Category 'UserTemp' -MinAgeHours 0 } $viaLink
        Assert-N13False $r.Allowed 'Path through junction rejected'
        Assert-N13Match $r.Reason '(?i)reparse|junction' 'Reparse reason reported'
    }
    catch {
        Skip-N13Test 'Junction chain test' ('junction creation failed: {0}' -f $_.Exception.Message)
    }
    finally {
        if ($junctionCreated) { try { Remove-Item -LiteralPath $link -Force -Recurse -ErrorAction SilentlyContinue } catch { } }
    }

    # --- classifier -------------------------------------------------------
    $c = & $m { Get-N13FileClassification -Path 'C:\Users\TestUser\AppData\Local\Google\Chrome\User Data\Default\Cookies' }
    Assert-N13Equal 'Personal' $c.Category 'Chrome Cookies classified as personal'
    $c = & $m { Get-N13FileClassification -Path 'C:\Users\TestUser\AppData\Local\Google\Chrome\User Data\Default\Login Data' }
    Assert-N13Equal 'Personal' $c.Category 'Chrome Login Data classified as personal'
    $c = & $m { Get-N13FileClassification -Path 'C:\Users\TestUser\AppData\Local\Google\Chrome\User Data\Default\Cache\data_0' }
    Assert-N13Equal 'BrowserCache' $c.Category 'Chrome cache classified as rebuildable'
    $c = & $m { Get-N13FileClassification -Path 'C:\Windows\Prefetch\FOO.pf' }
    Assert-N13Equal 'Prefetch' $c.Category 'Prefetch .pf classified'
    $c = & $m { Get-N13FileClassification -Path 'C:\Windows\Prefetch\ReadyBoot.etl' }
    Assert-N13False ($c.Category -eq 'Prefetch') 'Prefetch non-.pf not classified as prefetch'
    $c = & $m { Get-N13FileClassification -Path 'C:\Users\TestUser\AppData\Local\Microsoft\Windows\Explorer\settings.dat' }
    Assert-N13False ($c.Category -eq 'ThumbnailCache') 'Explorer settings.dat not classified as thumbnail cache'

    # --- prefetch guard ---------------------------------------------------
    $r = & $m { Test-N13DeletionAllowed -Path 'C:\Windows\Prefetch\ReadyBoot.etl' -Category 'Prefetch' -SkipLockCheck }
    Assert-N13False $r.Allowed 'Prefetch guard rejects non-.pf files'

    # --- protected inventory ---------------------------------------------
    $inv = & $m { Get-N13ProtectedInventory }
    $tencent = @($inv | Where-Object { $_.Path -match 'Tencent' })
    Assert-N13True ($tencent.Count -ge 2) 'Protected inventory includes Tencent/GameLoop locations'
    $winsxs = @($inv | Where-Object { $_.Path -match 'WinSxS' })
    Assert-N13True ($winsxs.Count -ge 1) 'Protected inventory includes WinSxS'

    # --- Recycle Bin isolation (static contract) -------------------------
    $rbDef = & $m { (Get-Command Invoke-N13RecycleBinCleanup).Definition }
    Assert-N13Match $rbDef 'Clear-RecycleBin\s+-DriveLetter\s+C' 'Recycle Bin uses -DriveLetter C'
    Assert-N13False ($rbDef -match 'Remove-Item') 'Recycle Bin has no unsafe Remove-Item fallback'

    # --- guard is used by the engine -------------------------------------
    $engine = & $m { (Get-Command Invoke-N13FileCategoryCleanup).Definition }
    Assert-N13Match $engine 'Test-N13DeletionAllowed' 'Cleanup engine calls the centralized safety guard'
}
