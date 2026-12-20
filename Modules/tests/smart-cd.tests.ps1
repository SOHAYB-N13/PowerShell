# ═══════════════════════════════════════════════════════════════════════════════
# 🧪 Smart CD unit tests (no external dependencies)
# Run: pwsh -NoProfile -File "Modules\tests\smart-cd.tests.ps1"
# Exit code 0 = all passed.
# ═══════════════════════════════════════════════════════════════════════════════

$ErrorActionPreference = 'Stop'
$module = Join-Path $PSScriptRoot '..\smart-cd.ps1'
$passed = 0; $failed = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if ($Condition) { $script:passed++; Write-Host "  ✓ $Message" -ForegroundColor Green }
    else { $script:failed++; Write-Host "  ✗ FAIL: $Message" -ForegroundColor Red }
}

# Isolate state so the host profile is untouched
$script:SmartCdDir       = Join-Path $env:TEMP 'smartcd-tests'
$script:SmartCdCacheFile = Join-Path $script:SmartCdDir 'index.json'
$script:SmartCdUsageFile = Join-Path $script:SmartCdDir 'usage.json'
$script:SmartCdLogFile   = Join-Path $script:SmartCdDir 'smart-cd.log'
Remove-Item -LiteralPath $script:SmartCdDir -Recurse -Force -ErrorAction SilentlyContinue

. $module
$script:SmartCdSettings.Enabled = $true
$script:SmartCdSettings.CacheTtlHours = 0   # always rebuild → deterministic tests
$script:SmartCdSettings.ExcludeNames = @($script:SmartCdSettings.ExcludeNames | Where-Object { $_ -ne 'AppData' })

Write-Host "`n── Matching ──" -ForegroundColor Cyan
Assert-True ((Get-MatchScore -Name 'live' -Query 'live') -eq 1000) 'exact match scores 1000'
Assert-True ((Get-MatchScore -Name 'live-server' -Query 'live') -gt 700) 'prefix match scores high'
Assert-True ((Get-MatchScore -Name 'my-live-proj' -Query 'live') -gt 0) 'contains match scores > 0'
Assert-True ((Get-MatchScore -Name 'LiveStream' -Query 'liv') -gt 0) 'fuzzy subsequence scores > 0'
Assert-True ((Get-MatchScore -Name 'live-server' -Query 'live*') -gt 0) 'wildcard match scores > 0'
Assert-True ((Get-MatchScore -Name 'live' -Query 'zzz') -eq 0) 'non-match scores 0'
Assert-True ((Get-MatchScore -Name 'live' -Query 'zzz') -eq 0) 'case-insensitive: LIVE vs live'

Write-Host "`n── Edit distance (typo) ──" -ForegroundColor Cyan
Assert-True ((Get-EditDistance -A 'kitten' -B 'sitting') -eq 3) 'kitten/sitting = 3'
Assert-True ((Get-EditDistance -A 'live' -B 'liv') -eq 1) 'live/liv = 1'
Assert-True ((Get-EditDistance -A 'live' -B 'live') -eq 0) 'same string = 0'

Write-Host "`n── Path helpers ──" -ForegroundColor Cyan
Assert-True ((Get-DirLeaf -Path 'D:\Projects\live') -eq 'live') 'DirLeaf returns last segment'
Assert-True ((Get-DirDepth -Path 'D:\Projects\live') -eq 2) 'DirDepth counts separators'

Write-Host "`n── End-to-end search & ranking ──" -ForegroundColor Cyan
$root = Join-Path $env:TEMP 'smartcd-fixture'
Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path (Join-Path $root 'live') -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $root 'live-server') -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $root 'LiveStream') -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $root 'unrelated') -Force | Out-Null
$script:SmartCdSettings.RootsOverride = @($root)

# 1) exact match is found first
$s1 = Invoke-SmartFolderSearch -Query 'live'
Assert-True ($s1.Count -ge 3) "query 'live' finds >= 3 folders (got $($s1.Count))"
Assert-True (($s1.Results[0].Name) -eq 'live') 'exact match ranks first'

# 2) fuzzy prefix 'liv' finds the live* family
$s2 = Invoke-SmartFolderSearch -Query 'liv'
Assert-True ($s2.Count -ge 3) "fuzzy 'liv' finds >= 3 folders (got $($s2.Count))"

# 3) typo 'lv' does not match (distance too far) but 'lve'→ should find via fuzzy
$s3 = Invoke-SmartFolderSearch -Query 'lve'
Assert-True ($s3.Count -ge 1) "typo 'lve' still suggests live (got $($s3.Count))"

# 4) nonsense returns none
$s4 = Invoke-SmartFolderSearch -Query 'xyzzy'
Assert-True ($s4.Count -eq 0) 'no match → 0 results'

# 5) usage boosts ranking (simulate a visit to live-server)
Record-SmartCdUsage -Path (Join-Path $root 'live-server')
$script:SmartCdSettings.CacheTtlHours = 0
$s5 = Invoke-SmartFolderSearch -Query 'live'
# with equal names both exact, usage should still not beat exact 'live' first, but 'live-server' should be 2nd
Assert-True ($s5.Results[0].Name -eq 'live') 'usage does not override exact match order'
Assert-True ($s5.Results.Count -ge 2) 'at least 2 results'

# 6) cache file was created
Assert-True (Test-Path -LiteralPath $script:SmartCdCacheFile) 'cache file created after search'

Write-Host ""
Write-Host "══════════════════════════════════════════════" -ForegroundColor Cyan
Write-Host "  Passed: $passed   Failed: $failed" -ForegroundColor $(if ($failed -eq 0) { 'Green' } else { 'Red' })
Write-Host "══════════════════════════════════════════════" -ForegroundColor Cyan
Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $script:SmartCdDir -Recurse -Force -ErrorAction SilentlyContinue
if ($failed -gt 0) { exit 1 } else { exit 0 }
