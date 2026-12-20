# ═══════════════════════════════════════════════════════════════════════════════
# 🔄 Profile Management
# ═══════════════════════════════════════════════════════════════════════════════

function reload {
    <#
    .SYNOPSIS
        Reload the PowerShell profile and publish its functions/aliases to the
        global session scope.
    .PARAMETER Path
        Profile file to load. Defaults to $PROFILE.
    #>
    [CmdletBinding()]
    param([string]$Path = $PROFILE)

    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path)) {
        Write-Error "Profile file not found: $Path"
        return
    }
    try { . $Path }
    catch { Write-Error ("Profile reload failed: {0}" -f $_.Exception.Message); return }

    foreach ($fn in @(Get-ChildItem -Path Function: -ErrorAction SilentlyContinue)) {
        if ($fn.ModuleName) { continue }
        try { Set-Item -Path ("Function:\global:" + $fn.Name) -Value $fn.ScriptBlock -ErrorAction Stop } catch { }
    }
    foreach ($al in @(Get-ChildItem -Path Alias: -ErrorAction SilentlyContinue)) {
        try { Set-Alias -Name $al.Name -Value $al.Definition -Scope Global -ErrorAction Stop } catch { }
    }
    Write-Host "✓ Profile reloaded!" -ForegroundColor Green
}

function edit-profile {
    [CmdletBinding()]
    param()
    if ($env:EDITOR) {
        $editorParts = $env:EDITOR -split '\s+', 2
        if ($editorParts.Count -gt 1) { & $editorParts[0] $editorParts[1] $PROFILE }
        else { & $editorParts[0] $PROFILE }
    }
    else { & notepad.exe $PROFILE }
}

function Get-N13ProfileBackupFileList {
    <#
    .SYNOPSIS
        Returns relative paths of the profile entry point and required runtime modules.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$ProfilePath)
    # Resolve to the provider's canonical long path (env TEMP may use 8.3 short names).
    $root = (Get-Item -LiteralPath (Split-Path -Parent $ProfilePath)).FullName
    $list = New-Object System.Collections.Generic.List[string]
    $list.Add((Split-Path -Leaf $ProfilePath))
    $modulesDir = Join-Path $root 'Modules'
    if (Test-Path -LiteralPath $modulesDir -PathType Container) {
        foreach ($f in @(Get-ChildItem -LiteralPath $modulesDir -File -Filter '*.ps1' | Sort-Object Name)) {
            $list.Add((Join-Path 'Modules' $f.Name))
        }
        foreach ($dir in @('N13.CDriveManager', 'AppUninstaller', 'N13.AppUninstaller')) {
            $full = Join-Path $modulesDir $dir
            if (Test-Path -LiteralPath $full -PathType Container) {
                foreach ($f in @(Get-ChildItem -LiteralPath $full -Recurse -File | Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1', '.md' } | Sort-Object FullName)) {
                    $list.Add($f.FullName.Substring($root.Length + 1))
                }
            }
        }
    }
    return $list.ToArray()
}

function backup-profile {
    <#
    .SYNOPSIS
        Create a timestamped, verified backup of the profile and runtime modules.
    .DESCRIPTION
        Copies the main profile, all Modules\*.ps1 runtime files and the
        N13.CDriveManager / AppUninstaller / N13.AppUninstaller module folders into
        Backups\profile-backups\profile-<timestamp>-<id>\ together with manifest.json
        (SHA-256 per file). Never overwrites an existing backup; keeps the newest 10.
    .PARAMETER BackupRoot
        Override backup root (defaults to %LOCALAPPDATA%\N13\PowerShellPrivate\Backups\ProfileBackups, outside the repository).
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [string]$ProfilePath = $PROFILE,
        [string]$BackupRoot
    )
    if (-not (Test-Path -LiteralPath $ProfilePath -PathType Leaf)) { Write-Error "Profile file not found: $ProfilePath"; return }
    $profileRoot = (Get-Item -LiteralPath (Split-Path -Parent $ProfilePath)).FullName
    $privateBase = Join-Path $env:LOCALAPPDATA 'N13\PowerShellPrivate\Backups'
    if (-not $BackupRoot) { $BackupRoot = Join-Path $privateBase 'ProfileBackups' }
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $backupDir = Join-Path $BackupRoot ("profile-{0}-{1}" -f $stamp, ([guid]::NewGuid().ToString('N').Substring(0, 6)))
    if (-not $PSCmdlet.ShouldProcess($backupDir, "Back up profile and runtime modules from $profileRoot")) { return }

    try {
        $files = @(Get-N13ProfileBackupFileList -ProfilePath $ProfilePath)
        if ($files.Count -lt 2) { throw 'No runtime module files found to back up.' }
        if (-not (Test-Path -LiteralPath $backupDir)) { $null = New-Item -ItemType Directory -Path $backupDir -Force -ErrorAction Stop }
        $manifestFiles = [ordered]@{}
        foreach ($rel in $files) {
            $src = Join-Path $profileRoot $rel
            if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { throw "Required file missing: $rel" }
            $dst = Join-Path $backupDir $rel
            $dstDir = Split-Path -Parent $dst
            if (-not (Test-Path -LiteralPath $dstDir)) { $null = New-Item -ItemType Directory -Path $dstDir -Force -ErrorAction Stop }
            Copy-Item -LiteralPath $src -Destination $dst -ErrorAction Stop
            $srcHash = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash
            $dstHash = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash
            if ($srcHash -ne $dstHash) { throw "Backup verification failed for $rel" }
            $manifestFiles[$rel] = $srcHash
        }
        $manifest = [ordered]@{
            Version    = 1
            CreatedUtc = (Get-Date).ToUniversalTime().ToString('o')
            Files      = $manifestFiles
        }
        $manifest | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $backupDir 'manifest.json') -Encoding UTF8 -ErrorAction Stop

        $old = @(Get-ChildItem -LiteralPath $BackupRoot -Directory -Filter 'profile-*' -ErrorAction SilentlyContinue |
                Sort-Object Name -Descending | Select-Object -Skip 10)
        foreach ($d in $old) { Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction SilentlyContinue }

        Write-Host "✓ Profile + $($files.Count) file(s) backed up and verified: $backupDir" -ForegroundColor Green
        return [pscustomobject]@{ BackupDir = $backupDir; FileCount = $files.Count; Manifest = (Join-Path $backupDir 'manifest.json') }
    }
    catch {
        Write-Error ("Profile backup failed: {0}" -f $_.Exception.Message)
    }
}

function Restore-ProfileBackup {
    <#
    .SYNOPSIS
        Verify and restore a backup created by backup-profile.
    .DESCRIPTION
        Validates every SHA-256 in manifest.json before touching any target file.
        Existing target files are first copied to Backups\pre-restore-<timestamp>.
        Use -WhatIf to preview.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [string]$BackupPath,
        [string]$BackupRoot,
        [string]$Destination
    )
    if (-not $BackupPath) {
        if (-not $BackupRoot) {
            $BackupRoot = Join-Path $env:LOCALAPPDATA 'N13\PowerShellPrivate\Backups\ProfileBackups'
        }
        $latest = Get-ChildItem -LiteralPath $BackupRoot -Directory -Filter 'profile-*' -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending | Select-Object -First 1
        if (-not $latest) { Write-Error "No profile backups found under $BackupRoot"; return }
        $BackupPath = $latest.FullName
    }
    if (-not (Test-Path -LiteralPath $BackupPath -PathType Container)) { Write-Error "Backup not found: $BackupPath"; return }
    if (-not $Destination) { $Destination = Split-Path -Parent $PROFILE }
    if (-not $BackupRoot) { $BackupRoot = Split-Path -Parent $BackupPath }
    $manifestPath = Join-Path $BackupPath 'manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { Write-Error "Backup manifest missing: $manifestPath"; return }
    try { $manifest = Get-Content -LiteralPath $manifestPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop }
    catch { Write-Error ("Invalid backup manifest: {0}" -f $_.Exception.Message); return }
    if ($manifest.Version -ne 1 -or -not $manifest.Files) { Write-Error 'Unsupported or empty backup manifest.'; return }

    $entries = @($manifest.Files.PSObject.Properties)
    foreach ($prop in $entries) {
        $rel = [string]$prop.Name
        if ([System.IO.Path]::IsPathRooted($rel) -or $rel -match '(^|[\\/])\.\.([\\/]|$)') { Write-Error "Unsafe path in backup manifest: $rel"; return }
        $src = Join-Path $BackupPath $rel
        if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { Write-Error "Backup file missing: $rel"; return }
        $hash = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash
        if ($hash -ne [string]$prop.Value) { Write-Error "Backup integrity check failed for $rel"; return }
    }

    if (-not $PSCmdlet.ShouldProcess($Destination, ("Restore {0} verified file(s) from {1} (current files saved under {2}\pre-restore-*)" -f $entries.Count, $BackupPath, $BackupRoot))) { return }
    $preRestore = Join-Path $BackupRoot ("pre-restore-{0}" -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
    $restored = 0
    foreach ($prop in $entries) {
        $rel = [string]$prop.Name
        $src = Join-Path $BackupPath $rel
        $dst = Join-Path $Destination $rel
        if (Test-Path -LiteralPath $dst -PathType Leaf) {
            $bak = Join-Path $preRestore $rel
            $bakDir = Split-Path -Parent $bak
            if (-not (Test-Path -LiteralPath $bakDir)) { $null = New-Item -ItemType Directory -Path $bakDir -Force -ErrorAction SilentlyContinue }
            Copy-Item -LiteralPath $dst -Destination $bak -Force -ErrorAction SilentlyContinue
        }
        $dstDir = Split-Path -Parent $dst
        if (-not (Test-Path -LiteralPath $dstDir)) { $null = New-Item -ItemType Directory -Path $dstDir -Force }
        Copy-Item -LiteralPath $src -Destination $dst -Force -ErrorAction Stop
        if ((Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash -ne [string]$prop.Value) { throw "Restore verification failed for $rel" }
        $restored++
    }
    Write-Host "✓ Restored and verified $restored file(s) into $Destination" -ForegroundColor Green
    return [pscustomobject]@{ Restored = $restored; Destination = $Destination; PreRestoreBackup = $(if (Test-Path -LiteralPath $preRestore) { $preRestore } else { $null }) }
}
