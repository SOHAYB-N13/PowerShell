# ═══════════════════════════════════════════════════════════════════════════════
# 📁 Navigation Aliases
# ═══════════════════════════════════════════════════════════════════════════════

function .. { Set-Location .. }
function ... { Set-Location ../.. }
function .... { Set-Location ../../.. }
function ..... { Set-Location ../../../.. }
function ~ { Set-Location ~ }
function - { Set-Location - }

# ═══════════════════════════════════════════════════════════════════════════════
# 📁 Quick Directory Shortcuts
# ═══════════════════════════════════════════════════════════════════════════════

function docs { Set-Location ~/Documents }
function downloads { Set-Location ~/Downloads }
function desktop { Set-Location ~/Desktop }
function projects { 
    $projectsPath = "~/Projects"
    if (Test-Path $projectsPath) {
        Set-Location $projectsPath
    } else {
        Set-Location ~/Documents/Projects
    }
}