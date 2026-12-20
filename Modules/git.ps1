# ═══════════════════════════════════════════════════════════════════════════════
# 🔧 Git Shortcuts
# ═══════════════════════════════════════════════════════════════════════════════

function gs { git status }
function ga { param([string]$file) if ($file) { git add -- $file } else { git add . } }
function gc { param([Parameter(Mandatory)][string]$msg) git commit -m $msg }
function gca { param([string]$msg) git add .; git commit -m $(if ($msg) { $msg } else { "Update" }) }
function gp { git push }
function gpf {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param()
    if ($PSCmdlet.ShouldProcess((Get-Location).Path, 'git push --force')) { git push --force }
}
function gpl { git pull }
function gplr { git pull --rebase }
function glog { git log --oneline --graph --decorate --all -20 }
function gdiff { git diff }
function gdiffc { git diff --cached }
function gclone { param([Parameter(Mandatory)][string]$url) git clone -- $url }
function gco { param([Parameter(Mandatory)][ValidatePattern('^[^-]')][string]$branch) git checkout $branch }
function gcb { param([Parameter(Mandatory)][ValidatePattern('^[^-]')][string]$branch) git checkout -b $branch }
function gbr { git branch -vv }
function gfetch { git fetch --all }
function gstash { git stash }
function gstashp { git stash pop }
function gmerge { param([Parameter(Mandatory)][ValidatePattern('^[^-]')][string]$branch) git merge $branch }
function gundo {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param()
    if ($PSCmdlet.ShouldProcess((Get-Location).Path, 'git reset --soft HEAD~1')) { git reset --soft HEAD~1 }
}
function gclean {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param()
    if ($PSCmdlet.ShouldProcess((Get-Location).Path, 'git clean -fd (delete untracked files and directories)')) { git clean -fd }
}
function gac { param([Parameter(Mandatory)][string]$msg) git add .; git commit -m $msg }
