# ═══════════════════════════════════════════════════════════════════════════════
# N13 PowerShell Profile - console / prompt / PSReadLine
# ═══════════════════════════════════════════════════════════════════════════════

# Default parameter value: merge instead of replacing the whole preference table.
if ($Host.Name -eq 'ConsoleHost') {
    try {
        if ($null -eq $global:PSDefaultParameterValues) { $global:PSDefaultParameterValues = @{} }
        if (-not $global:PSDefaultParameterValues.ContainsKey('Out-File:Encoding')) {
            $global:PSDefaultParameterValues['Out-File:Encoding'] = if ($PSVersionTable.PSVersion.Major -ge 6) { 'utf8NoBOM' } else { 'utf8' }
        }
    }
    catch { }
}

if ($null -eq $script:N13InteractiveConsole) {
    $script:N13InteractiveConsole = ($Host.Name -eq 'ConsoleHost') -and
        (-not [Console]::IsInputRedirected) -and (-not [Console]::IsOutputRedirected)
}

# ═══════════════════════════════════════════════════════════════════════════════
# Banner
# ═══════════════════════════════════════════════════════════════════════════════

function Show-Banner {
    $banner = @"
                ..    .::---::..    .     .
                    .:+#%@@@@@@@%#*=:       .
             .  .  -#@@%#*+====+*#%@@*:  .
             .   .*@@*-.          .-+%@+.
             .. .#@#:                .+@+
             ...+@+. .              .  +%.
             . :@+                     .#- .
             . +*.     ...::---:::...   -: .
               =. .-=+*##############*+=:.
              .-+*#*+=::..........:::-=+***=-.
      ..   .-+*+-:.:-=+**#%%%%%%%%%%#**+====+++-.
      .. .-==--=*#%%%##**++==========+++**##*++++=:. .
      ..:===+*+==-:..                      ..:--=--:..
       .:-:--=*-.   :--==.     -===.:==:.=+=:     ....
      ..  .=-*%@#=. .--%#....:-#@@=.+#:..=%@@=
      .....  :-+#%*-   =+ .+*=:=@@- ..    -@%: .
       ..... =- .+@%+. -= ...  -%@-     .-==. ..
       .  .. +=   -#@*.:: .  . =@@-   .-+#%##: .
            .*+    .+@#+= .    =@@-  ... .%@%: .
            .#%+-:.  -%%+...::-#%%*-.  .:+%+.
            .=-:-:.. .+: ...---:.:::.-==+=:
                     .              .::.
                                   .
"@
    Write-Host $banner -ForegroundColor Red
    Write-Host ""
}

# ═══════════════════════════════════════════════════════════════════════════════
# Enhanced Prompt
# ═══════════════════════════════════════════════════════════════════════════════

function prompt {
    # Preserve the real exit code of the user's previous command. Anything this
    # function runs (git, Get-History, ...) must never change it.
    $previousExitCode = $global:LASTEXITCODE

    # ========== CONFIG ==========
    $showTime = $true
    $showExecutionTime = $true
    $showGit = $true
    $showPython = $true
    $showExitCode = $true
    $showAdmin = $true

    # ========== PATH ==========
    $currentPath = $PWD.Path
    $homePath = [string]$HOME
    if ($homePath) {
        $homeTrim = $homePath.TrimEnd('\', '/')
        if ($currentPath.Equals($homeTrim, [System.StringComparison]::OrdinalIgnoreCase)) {
            $path = '~'
        }
        elseif ($currentPath.StartsWith($homeTrim + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
            $path = '~' + $currentPath.Substring($homeTrim.Length)
        }
        else {
            $path = $currentPath
        }
    }
    else {
        $path = $currentPath
    }

    # ========== ADMIN ==========
    if ($showAdmin) {
        try {
            $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
            if ($isAdmin) {
                Write-Host "⚡" -NoNewline -ForegroundColor Red
                Write-Host " " -NoNewline
            }
        }
        catch { }
    }

    # ========== PYTHON VENV ==========
    if ($showPython -and $env:VIRTUAL_ENV) {
        try {
            $venv = Split-Path $env:VIRTUAL_ENV -Leaf
            Write-Host "🐍$venv " -NoNewline -ForegroundColor Cyan
        }
        catch { }
    }

    # ========== GIT ==========
    # Run git with LASTEXITCODE saved/restored and without treating "not a repo"
    # as a failure of the user's previous command.
    if ($showGit) {
        $gitExe = Get-Command git.exe, git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($gitExe) {
            try {
                $branch = @(& $gitExe.Source rev-parse --abbrev-ref HEAD 2>$null) | Select-Object -First 1
                if ($LASTEXITCODE -eq 0 -and $branch) {
                    $status = @(& $gitExe.Source status --porcelain 2>$null)
                    $changes = @($status | Where-Object { $_ -match '^[^?]' }).Count
                    $staged = @($status | Where-Object { $_ -match '^[MADRC]' }).Count

                    $gitColor = "Green"
                    if ($changes -gt 0) { $gitColor = "Red" }

                    Write-Host "[" -NoNewline -ForegroundColor $gitColor
                    Write-Host $branch -NoNewline -ForegroundColor $gitColor
                    if ($changes -gt 0) {
                        Write-Host " +$changes" -NoNewline -ForegroundColor Red
                    }
                    if ($staged -gt 0) {
                        Write-Host " ●$staged" -NoNewline -ForegroundColor Yellow
                    }
                    Write-Host "] " -NoNewline -ForegroundColor $gitColor
                }
            }
            catch { }
            finally { $global:LASTEXITCODE = $previousExitCode }
        }
    }

    # ========== EXECUTION TIME ==========
    if ($showExecutionTime) {
        try {
            $history = Get-History -Count 1 -ErrorAction SilentlyContinue
            if ($history -and $history.EndExecutionTime) {
                $executionTime = ($history.EndExecutionTime - $history.StartExecutionTime).TotalSeconds
                if ($executionTime -gt 0.5) {
                    $timeColor = "Yellow"
                    if ($executionTime -gt 2) { $timeColor = "Red" }
                    Write-Host "⏱$([math]::Round($executionTime, 2))s " -NoNewline -ForegroundColor $timeColor
                }
            }
        }
        catch { }
    }

    # ========== TIME ==========
    if ($showTime) {
        try {
            Write-Host "$(Get-Date -Format 'HH:mm:ss') " -NoNewline -ForegroundColor DarkGray
        }
        catch { }
    }

    # ========== EXIT CODE (captured before any git call) ==========
    if ($showExitCode -and $null -ne $previousExitCode -and $previousExitCode -ne 0) {
        Write-Host "[✗ $previousExitCode] " -NoNewline -ForegroundColor Red
    }

    # ========== MAIN PROMPT LINE ==========
    if ($path -eq '~') {
        Write-Host "N13 " -NoNewline -ForegroundColor Red
    } else {
        $displayPath = $path -replace '^~', 'N13'

        # Shorten very long paths.
        if ($displayPath.Length -gt 50) {
            $displayPath = "..." + $displayPath.Substring($displayPath.Length - 47)
        }

        # Colour the last folder differently.
        $folders = $displayPath -split '\\'
        if ($folders.Count -gt 1) {
            $lastFolder = $folders[-1]
            $parentPath = $folders[0..($folders.Count - 2)] -join '\'
            Write-Host "$parentPath\" -NoNewline -ForegroundColor DarkCyan
            Write-Host $lastFolder -NoNewline -ForegroundColor Cyan
        } else {
            Write-Host $displayPath -NoNewline -ForegroundColor Cyan
        }

        Write-Host " " -NoNewline
    }

    # Arrow colour reflects the captured user exit code.
    $arrowColor = "Green"
    if ($null -ne $previousExitCode -and $previousExitCode -ne 0) {
        $arrowColor = "Red"
    }
    Write-Host "❯" -NoNewline -ForegroundColor $arrowColor

    # Always restore the user's real exit code before leaving the prompt.
    $global:LASTEXITCODE = $previousExitCode
    return " "
}

# ═══════════════════════════════════════════════════════════════════════════════
# PSReadLine Configuration (interactive sessions only)
# ═══════════════════════════════════════════════════════════════════════════════

if ($script:N13InteractiveConsole -and (Get-Module -ListAvailable -Name PSReadLine)) {
    Import-Module PSReadLine -ErrorAction SilentlyContinue

    try {
        $supportsVT = $false
        try { $supportsVT = [bool]$host.UI.SupportsVirtualTerminal } catch { }

        $psrlVersion = (Get-Module PSReadLine).Version
        if ($supportsVT -and $psrlVersion -ge [version]'2.1.0') {
            Set-PSReadLineOption -PredictionSource HistoryAndPlugin
            if ($psrlVersion -ge [version]'2.2.0') {
                Set-PSReadLineOption -PredictionViewStyle ListView
            }
        }
        Set-PSReadLineOption -EditMode Windows
        Set-PSReadLineOption -HistorySearchCursorMovesToEnd
        Set-PSReadLineOption -BellStyle None

        Set-PSReadLineOption -Colors @{
            Command   = 'Green'
            Parameter = 'Gray'
            String    = 'Yellow'
            Operator  = 'Magenta'
            Variable  = 'White'
            Number    = 'Cyan'
            Type      = 'Blue'
        }

        Set-PSReadLineKeyHandler -Key UpArrow -Function HistorySearchBackward
        Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward
        Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete
        Set-PSReadLineKeyHandler -Key Ctrl+d -Function DeleteChar
        Set-PSReadLineKeyHandler -Key Ctrl+w -Function BackwardDeleteWord
        Set-PSReadLineKeyHandler -Key Ctrl+LeftArrow -Function BackwardWord
        Set-PSReadLineKeyHandler -Key Ctrl+RightArrow -Function ForwardWord
        Set-PSReadLineKeyHandler -Key Ctrl+a -Function SelectAll
        Set-PSReadLineKeyHandler -Key Home -Function BeginningOfLine
        Set-PSReadLineKeyHandler -Key End -Function EndOfLine
    } catch {
        # Fall back gracefully if the terminal/host does not support these options
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
# Terminal Styling ($PSStyle exists in PowerShell 7.2+)
# ═══════════════════════════════════════════════════════════════════════════════

try {
    if (Get-Variable -Name PSStyle -ErrorAction SilentlyContinue) {
        $PSStyle.FileInfo.Directory = "`e[34;1m"
        $PSStyle.FileInfo.Executable = "`e[32;1m"
        $PSStyle.Formatting.FormatAccent = "`e[96;1m"
    }
} catch { }

# ═══════════════════════════════════════════════════════════════════════════════
# Common Aliases
# ═══════════════════════════════════════════════════════════════════════════════

Set-Alias -Name g -Value git -Scope Global
Set-Alias -Name c -Value clear -Scope Global
Set-Alias -Name e -Value explorer -Scope Global
Set-Alias -Name n -Value notepad -Scope Global
Set-Alias -Name o -Value Invoke-Item -Scope Global
