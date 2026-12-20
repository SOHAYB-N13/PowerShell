# ==============================================================================
# timer.ps1 - lightweight countdown timer for the modular PowerShell profile.
# Loaded by Microsoft.PowerShell_profile.ps1 via the $modules array.
#
# Usage:
#   run-timer          prompt for a duration
#   run-timer 25s      25 seconds
#   run-timer 5m       5 minutes
#   run-timer 3h       3 hours
#   run-timer 1h30m    combined durations
#   run-timer 2m30s    combined durations
#
# Also accepts bare minutes (25) and HH:MM:SS (00:05:00).
# Ctrl+C cancels. No external modules or dependencies.
# Compatible with Windows PowerShell 5.1 and PowerShell 7+.
# ==============================================================================

function run-timer {
    [CmdletBinding()]
    param([Parameter(Position = 0)][string] $Duration)

    function ConvertTo-TimerSeconds {
        param([string] $Value)

        $v = $Value.Trim()
        if ([string]::IsNullOrEmpty($v)) { throw 'Please enter a duration.' }
        $inv = [Globalization.CultureInfo]::InvariantCulture

        # HH:MM:SS or MM:SS
        if ($v -match '^\d+(?::\d{1,2}){1,2}$') {
            $p = $v.Split(':')
            if ($p.Count -eq 2 -and [int]$p[1] -lt 60) {
                return [double]([int]$p[0] * 60 + [int]$p[1])
            }
            if ($p.Count -eq 3 -and [int]$p[1] -lt 60 -and [int]$p[2] -lt 60) {
                return [double]([int]$p[0] * 3600 + [int]$p[1] * 60 + [int]$p[2])
            }
            throw 'Use HH:MM:SS with minutes and seconds below 60.'
        }

        # A bare number means minutes.
        if ($v -match '^\d+(?:\.\d+)?$') {
            return ([double]::Parse($v, $inv) * 60)
        }

        # Unit suffixes: 25s, 5m, 3h, 1h30m, 2m30s, ...
        if ($v -match '^(?:\d+(?:\.\d+)?[hms])+$') {
            $seconds = [double]0
            foreach ($part in [regex]::Matches($v, '(?<value>\d+(?:\.\d+)?)(?<unit>[hms])')) {
                $amount = [double]::Parse($part.Groups['value'].Value, $inv)
                switch ($part.Groups['unit'].Value) {
                    'h' { $seconds += $amount * 3600 }
                    'm' { $seconds += $amount * 60 }
                    's' { $seconds += $amount }
                }
            }
            return $seconds
        }

        throw 'Enter a duration such as 25s, 5m, 3h, 1h30m, or 00:05:00.'
    }

    if ([string]::IsNullOrWhiteSpace($Duration)) {
        try { $Duration = Read-Host '  Duration (e.g. 25s, 5m, 3h, 1h30m)' }
        catch { $Duration = $null }
        if ([string]::IsNullOrWhiteSpace($Duration)) {
            Write-Host '  Usage: run-timer <25s | 5m | 3h | 1h30m | 2m30s>' -ForegroundColor DarkYellow
            return
        }
    }

    try {
        $totalSeconds = [Math]::Round((ConvertTo-TimerSeconds $Duration), 3)
        if ($totalSeconds -le 0) { throw 'Duration must be greater than zero.' }
    }
    catch {
        Write-Host ('  ' + $_.Exception.Message) -ForegroundColor DarkYellow
        return
    }

    $deadline = [DateTime]::UtcNow.AddSeconds($totalSeconds)
    $barWidth = 24
    $width = 80
    try { if (-not [Console]::IsOutputRedirected) { $width = [Console]::WindowWidth } } catch { }

    Write-Host ''
    Write-Host ('  TIMER  -  ' + $Duration.Trim()) -ForegroundColor DarkGray
    Write-Host ''

    $completed = $false
    $line = ''
    $pad = 0
    try {
        while ($true) {
            $left = ($deadline - [DateTime]::UtcNow).TotalSeconds
            if ($left -le 0) { $completed = $true; break }

            $shown = [Math]::Ceiling($left)
            $clock = '{0:D2}:{1:D2}:{2:D2}' -f `
                [int][Math]::Floor($shown / 3600),
                [int][Math]::Floor(($shown % 3600) / 60),
                [int]($shown % 60)
            $done = [Math]::Max(0, [Math]::Min($barWidth,
                [int][Math]::Floor(($totalSeconds - $left) / $totalSeconds * $barWidth)))
            $bar = '[' + ('#' * $done) + ('.' * ($barWidth - $done)) + '] ' +
                ('{0,3}' -f [int][Math]::Floor((1 - $left / $totalSeconds) * 100)) + '%'
            $line = $clock + '   ' + $bar
            $pad = [Math]::Max(0, [int](($width - $line.Length) / 2))
            Write-Host ("`r" + (' ' * $pad) + $line) -NoNewline -ForegroundColor Cyan
            Start-Sleep -Milliseconds 100
        }
    }
    finally {
        Write-Host ("`r" + (' ' * ($pad + $line.Length + 2)) + "`r") -NoNewline
        if ($completed) {
            try { [System.Media.SystemSounds]::Asterisk.Play() }
            catch { try { [Console]::Beep(880, 180) } catch { } }
            Write-Host '  Timer complete.' -ForegroundColor Green
        }
        else {
            Write-Host '  Timer cancelled.' -ForegroundColor DarkYellow
        }
        Write-Host ''
    }
}
