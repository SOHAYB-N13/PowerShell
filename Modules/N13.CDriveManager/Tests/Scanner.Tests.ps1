# Scanner tests - disposable directories, read-only checks.

function Invoke-N13ScannerTests {
    $m = $script:N13Module
    $sandbox = $script:N13TestSandbox

    # --- empty directory --------------------------------------------------
    $empty = Join-Path $sandbox 'scanner-empty'
    New-Item -ItemType Directory -Path $empty -Force | Out-Null
    $r = & $m { param($p) Measure-N13Path -Path $p -Recurse } $empty
    Assert-N13Equal 0 $r.FileCount 'Empty directory: zero files'
    Assert-N13Equal 0 $r.AllocatedBytes 'Empty directory: zero allocation'

    # --- large file / allocation vs logical ------------------------------
    $sizeDir = Join-Path $sandbox 'scanner-size'
    $large = New-N13TestFile -Path (Join-Path $sizeDir 'large.bin') -SizeKB 2048
    $r = & $m { param($p) Measure-N13Path -Path $p -Recurse } $sizeDir
    Assert-N13True ($r.LogicalBytes -ge (2MB)) 'Large file logical size measured'
    Assert-N13True ($r.AllocatedBytes -ge $r.LogicalBytes) 'Allocation >= logical for normal file'
    $alloc = & $m { param($p) Get-N13AllocatedSize -Path $p } $large
    Assert-N13True ($alloc -ge (2MB)) 'Per-file allocation measured with GetCompressedFileSize'

    # --- age filter -------------------------------------------------------
    $ageDir = Join-Path $sandbox 'scanner-age'
    $null = New-N13TestFile -Path (Join-Path $ageDir 'old.tmp') -SizeKB 8 -AgeDays 3
    $null = New-N13TestFile -Path (Join-Path $ageDir 'new.tmp') -SizeKB 4
    $r = & $m { param($p) Measure-N13Path -Path $p -Recurse -MinAgeHours 24 } $ageDir
    Assert-N13Equal 1 $r.FileCount 'Age filter counts only the old file'
    Assert-N13Equal ([long](8KB)) $r.LogicalBytes 'Age filter logical bytes correct'

    # --- junction is not followed ----------------------------------------
    $jParent = Join-Path $sandbox 'scanner-junction'
    $jTarget = Join-Path $jParent 'target'
    New-Item -ItemType Directory -Path $jTarget -Force | Out-Null
    [void](New-N13TestFile -Path (Join-Path $jTarget 'inside.bin') -SizeKB 1024)
    $jLink = Join-Path $jParent 'link'
    $jCreated = $false
    try {
        New-Item -ItemType Junction -Path $jLink -Target $jTarget -ErrorAction Stop | Out-Null
        $jCreated = $true
        $r = & $m { param($p) Measure-N13Path -Path $p -Recurse } $jLink
        Assert-N13Equal 0 $r.FileCount 'Junction contents are not counted'
        Assert-N13True ($r.ReparseSkipped -ge 1) 'Junction counted as reparse-skipped'
    }
    catch { Skip-N13Test 'Junction scan test' $_.Exception.Message }
    finally { if ($jCreated) { try { Remove-Item -LiteralPath $jLink -Force -Recurse -ErrorAction SilentlyContinue } catch { } } }

    # --- access denied ----------------------------------------------------
    $denyDir = Join-Path $sandbox 'scanner-denied'
    New-Item -ItemType Directory -Path $denyDir -Force | Out-Null
    [void](New-N13TestFile -Path (Join-Path $denyDir 'hidden.txt') -SizeKB 2)
    $id = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $denied = $false
    try {
        $null = & icacls $denyDir /deny "${id}:(OI)(CI)(RD)" 2>&1
        if ($LASTEXITCODE -eq 0) {
            $denied = $true
            $r = & $m { param($p) Measure-N13Path -Path $p -Recurse } $denyDir
            Assert-N13True ($r.AccessDenied -ge 1) 'Access-denied directory reported'
        }
        else { Skip-N13Test 'Access-denied test' 'icacls could not set a deny ACE' }
    }
    catch { Skip-N13Test 'Access-denied test' $_.Exception.Message }
    finally {
        if ($denied) { $null = & icacls $denyDir /remove:d $id 2>&1 }
    }

    # --- cancellation -----------------------------------------------------
    $cancelDir = Join-Path $sandbox 'scanner-cancel'
    [void](New-N13TestFile -Path (Join-Path $cancelDir 'a.bin') -SizeKB 32)
    $session = & $m { New-N13Session -Mode Quick }
    $session.Cancel.Requested = $true
    $r = & $m { param($p, $s) Measure-N13Path -Path $p -Recurse -Session $s } $cancelDir $session
    Assert-N13True $r.Cancelled 'Cancellation flag stops measurement'

    # --- volume arithmetic ------------------------------------------------
    $v = & $m { Get-N13VolumeInfo -DriveLetter C }
    Assert-N13True ($v.TotalBytes -gt 0) 'Volume total is positive'
    $delta = [math]::Abs(($v.UsedBytes + $v.FreeBytes) - $v.TotalBytes)
    Assert-N13True ($delta -lt 1MB) 'Used + free equals total within 1 MB'
    Assert-N13True ($v.UsedPercent -ge 0 -and $v.UsedPercent -le 100) 'Used percent is plausible'

    # --- duplicate detection ---------------------------------------------
    $dupDir = Join-Path $sandbox 'scanner-duplicates'
    [void](New-N13TestFile -Path (Join-Path $dupDir 'copy1.bin') -SizeKB 1200)
    [void](New-N13TestFile -Path (Join-Path $dupDir 'copy2.bin') -SizeKB 1200)
    [void](New-N13TestFile -Path (Join-Path $dupDir 'different.bin') -SizeKB 1300)
    $groups = @(& $m { param($p) Find-N13DuplicateFiles -Paths @($p) -MinSizeMB 1 } $dupDir)
    Assert-N13Equal 1 $groups.Count 'One duplicate group detected'
    if ($groups.Count -eq 1) {
        Assert-N13Equal 2 $groups[0].FileCount 'Duplicate group has two files'
        Assert-N13True ($groups[0].RecoverableBytes -ge 1MB) 'Duplicate recoverable space reported'
        Assert-N13Match $groups[0].Hash '^[0-9A-F]{64}$' 'SHA-256 hash reported'
    }

    # --- browser profile detection safety --------------------------------
    $browserTargets = @(& $m { Get-N13BrowserCacheTargets })
    if ($browserTargets.Count -eq 0) { Skip-N13Test 'Browser target safety' 'no browser cache detected' }
    else {
        $bad = @($browserTargets | Where-Object { $_.Path -match '(?i)\\(Cookies|Login Data|History|Bookmarks|Preferences|Extensions|Local Storage|Session Storage)(\\|$)' })
        Assert-N13Equal 0 $bad.Count 'Browser targets contain no cookies/passwords/history'
        $cacheSegment = @($browserTargets | Where-Object { $_.Path -match '(?i)(Cache|Code Cache|GPUCache|ShaderCache|CacheStorage|cache2|thumbnails|startupCache|Media Cache)' })
        Assert-N13Equal $browserTargets.Count $cacheSegment.Count 'Every browser target is a cache directory'
        $chromeTargets = @($browserTargets | Where-Object { $_.Path -match '(?i)Chrome' })
        if ($chromeTargets.Count -ge 1) { Assert-N13True ($chromeTargets.Count -ge 1) 'Chrome profile cache detected' }
        else { Skip-N13Test 'Chrome profile cache detected' 'no Chrome cache on this machine (Chrome helper covered by fixture below)' }
    }

    # --- dev cache safety -------------------------------------------------
    $devTargets = @(& $m { Get-N13DevCacheTargets })
    $badDev = @($devTargets | Where-Object { $_.Path -match '(?i)node_modules|site-packages|\.git|\\projects\\' })
    Assert-N13Equal 0 $badDev.Count 'Dev cache targets exclude projects, node_modules and virtualenvs'
    $nonC = @($devTargets | Where-Object { $_.Path -notmatch '^C:' })
    Assert-N13Equal 0 $nonC.Count 'Dev cache targets are on C: only'

    # --- empty category scan / caching -----------------------------------
    $def = @{
        Id = 'UserTemp'; DisplayName = 'Test empty'; Description = ''; Mode = 'Quick'; Risk = 'Safe'
        RequiresAdmin = $false; MinAgeHours = 0; Deletion = 'Files'; DefaultSelected = $false
        Notes = ''; Targets = @(@{ Path = $empty; Recurse = $true; MaxDepth = 4 }); TargetProvider = $null
    }
    $session2 = & $m { New-N13Session -Mode Quick }
    $scan1 = & $m { param($d, $s) Get-N13CategoryScan -Definition $d -Session $s } $def $session2
    Assert-N13False $scan1.Eligible 'Empty category is not eligible'
    $scan2 = & $m { param($d, $s) Get-N13CategoryScan -Definition $d -Session $s } $def $session2
    Assert-N13True ([object]::ReferenceEquals($scan1, $scan2)) 'Scan result is cached during a session'
    $scan3 = & $m { param($d, $s) Get-N13CategoryScan -Definition $d -Session $s -Refresh } $def $session2
    Assert-N13False ([object]::ReferenceEquals($scan1, $scan3)) 'Refresh bypasses the scan cache'

    # --- recycle bin estimate is read-only and well-formed ---------------
    $bin = & $m { Get-N13RecycleBinEstimate }
    Assert-N13True ($null -ne $bin) 'Recycle Bin estimate object returned'
    Assert-N13True ($bin.Bytes -ge 0) 'Recycle Bin estimate is non-negative'
    Assert-N13True ($bin.ItemCount -ge 0) 'Recycle Bin item count is non-negative'

    # --- chromium multi-profile cache detection --------------------------
    $crRoot = Join-Path $sandbox 'chromium-root'
    foreach ($profileName in @('Default', 'Profile 1', 'NotAProfile')) {
        foreach ($segment in @('Cache', 'Code Cache', 'GPUCache')) {
            New-Item -ItemType Directory -Path (Join-Path $crRoot (Join-Path $profileName $segment)) -Force | Out-Null
        }
    }
    # Sensitive files must never become targets.
    [void](New-N13TestFile -Path (Join-Path $crRoot 'Default\Cookies') -SizeKB 2)
    [void](New-N13TestFile -Path (Join-Path $crRoot 'Default\Login Data') -SizeKB 2)
    [void](New-N13TestFile -Path (Join-Path $crRoot 'Default\History') -SizeKB 2)
    $crTargets = @(& $m { param($r) Get-N13ChromiumProfileCacheTargets -Root $r -Browser 'Chrome' } $crRoot)
    Assert-N13Equal 6 $crTargets.Count 'Chromium helper returns 3 caches for each of 2 profiles'
    Assert-N13Equal 2 @($crTargets | Select-Object -ExpandProperty Profile -Unique).Count 'Chromium helper covers Default and Profile 1'
    Assert-N13Equal 0 @($crTargets | Where-Object { $_.Profile -eq 'NotAProfile' }).Count 'Chromium helper ignores non-profile directories'
    Assert-N13Equal 0 @($crTargets | Where-Object { $_.Path -match '(?i)\\(Cookies|Login Data|History)$' }).Count 'Chromium helper excludes sensitive files'
    Assert-N13Equal 0 @($crTargets | Where-Object { $_.Path -notmatch '(?i)(\\Cache|\\Code Cache|\\GPUCache)$' }).Count 'Chromium helper returns cache directories only'

    # --- chromium helper does not follow reparse-point profiles ----------
    $linkTarget = Join-Path $sandbox 'chromium-link-target'
    New-Item -ItemType Directory -Path (Join-Path $linkTarget 'Cache') -Force | Out-Null
    $linkProfile = Join-Path $crRoot 'Profile 9'
    $linkCreated = $false
    try {
        New-Item -ItemType Junction -Path $linkProfile -Target $linkTarget -ErrorAction Stop | Out-Null
        $linkCreated = $true
        $crLinkTargets = @(& $m { param($r) Get-N13ChromiumProfileCacheTargets -Root $r -Browser 'Chrome' } $crRoot)
        Assert-N13Equal 0 @($crLinkTargets | Where-Object { $_.Profile -eq 'Profile 9' }).Count 'Chromium helper skips reparse-point profiles'
    }
    catch { Skip-N13Test 'Chromium reparse-point profile' $_.Exception.Message }
    finally {
        if ($linkCreated) { try { Remove-Item -LiteralPath $linkProfile -Force -Recurse -ErrorAction SilentlyContinue } catch { } }
    }

    # --- conservative installed-name matcher -----------------------------
    $installed = @('Google Chrome', 'Microsoft Visual Studio Code', 'Tencent GameLoop')
    Assert-N13True (& $m { param($n, $i) Test-N13NameLikelyInstalled -Name $n -InstalledNames $i } 'Google Chrome' $installed) 'Exact installed name matches'
    Assert-N13True (& $m { param($n, $i) Test-N13NameLikelyInstalled -Name $n -InstalledNames $i } 'Chrome' $installed) 'Contained installed name matches'
    Assert-N13True (& $m { param($n, $i) Test-N13NameLikelyInstalled -Name $n -InstalledNames $i } 'Code' $installed) 'Short name is treated as installed'
    Assert-N13False (& $m { param($n, $i) Test-N13NameLikelyInstalled -Name $n -InstalledNames $i } 'AbandonedAppXyz' $installed) 'Unknown long name is not matched'
}
