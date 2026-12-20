# ═══════════════════════════════════════════════════════════════════════════════
# 🔄 Profile Management
# ═══════════════════════════════════════════════════════════════════════════════

function reload {
    <#
    .SYNOPSIS
        Reload the PowerShell profile and publish its functions/aliases to the
        global session scope.
    .DESCRIPTION
        Dot-sourcing a script from inside a function normally creates functions
        and aliases in that function's local scope, so they disappear when the
        function returns. This implementation dot-sources the profile and then
        promotes the resulting functions/aliases to the global scope so changes
        take effect in the current session.
    .PARAMETER Path
        Profile file to load. Defaults to $PROFILE.
    .EXAMPLE
        reload
    #>
    [CmdletBinding()]
    param([string]$Path = $PROFILE)

    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path)) {
        Write-Error "Profile file not found: $Path"
        return
    }

    try {
        . $Path
    }
    catch {
        Write-Error ("Profile reload failed: {0}" -f $_.Exception.Message)
        return
    }

    # Promote functions created in this function's local scope to global scope.
    foreach ($fn in @(Get-ChildItem -Path Function: -ErrorAction SilentlyContinue)) {
        if ($fn.ModuleName) { continue }
        try {
            Set-Item -Path ("Function:\global:" + $fn.Name) -Value $fn.ScriptBlock -ErrorAction Stop
        }
        catch { }
    }

    # Same for aliases (skip read-only/constant built-ins; failures ignored).
    foreach ($al in @(Get-ChildItem -Path Alias: -ErrorAction SilentlyContinue)) {
        try {
            Set-Alias -Name $al.Name -Value $al.Definition -Scope Global -ErrorAction Stop
        }
        catch { }
    }

    Write-Host "✓ Profile reloaded!" -ForegroundColor Green
}

function edit-profile {
    [CmdletBinding()]
    param()
    if ($env:EDITOR) {
        $editorParts = $env:EDITOR -split '\s+', 2
        if ($editorParts.Count -gt 1) {
            & $editorParts[0] $editorParts[1] $PROFILE
        }
        else {
            & $editorParts[0] $PROFILE
        }
    }
    else {
        & notepad.exe $PROFILE
    }
}

function backup-profile {
    <#
    .SYNOPSIS
        Create a timestamped backup of the main profile file under Backups\profile-backups.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param()
    $backupDir = Join-Path (Split-Path -Parent $PROFILE) 'Backups\profile-backups'
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $backup = Join-Path $backupDir ("Microsoft.PowerShell_profile.{0}.bak" -f $stamp)
    if (-not $PSCmdlet.ShouldProcess($backup, "Back up profile file $PROFILE")) { return }
    try {
        if (-not (Test-Path -LiteralPath $backupDir)) {
            $null = New-Item -ItemType Directory -Path $backupDir -Force -ErrorAction Stop
        }
        Copy-Item -LiteralPath $PROFILE -Destination $backup -ErrorAction Stop
        Write-Host "✓ Profile backed up to: $backup" -ForegroundColor Green

        # Keep the newest 10 automatic profile backups; never touch other files.
        $old = @(Get-ChildItem -LiteralPath $backupDir -Filter 'Microsoft.PowerShell_profile.*.bak' -File -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending | Select-Object -Skip 10)
        foreach ($item in $old) {
            Remove-Item -LiteralPath $item.FullName -Force -ErrorAction SilentlyContinue
        }
    }
    catch {
        Write-Error ("Profile backup failed: {0}" -f $_.Exception.Message)
    }
}
