# PSScriptAnalyzer settings for the N13 PowerShell Profile.
# Run: Invoke-ScriptAnalyzer -Path . -Recurse -Settings .\PSScriptAnalyzerSettings.psd1
#
# Excluded rules are documented, intentional design decisions for this profile:
# - PSAvoidUsingWriteHost: interactive console UI/prompt/menus are intentionally coloured via Write-Host.
# - PSAvoidUsingEmptyCatchBlock: best-effort cleanup/guard paths intentionally suppress non-critical errors.
# - PSUseSingularNouns / PSUseApprovedVerbs: legacy public and internal command names are preserved for compatibility.
# - PSUseShouldProcessForStateChangingFunctions: internal helpers construct objects or run only after a confirmed public command;
#   public destructive commands already support ShouldProcess/WhatIf or explicit confirmation.
# - PSUseOutputTypeCorrectly: many legacy helpers intentionally return mixed pipeline output; information-level only.
# - PSAvoidGlobalVars: $global:N13ProfileRoot and AppUninstaller session state are intentional.
# - PSReviewUnusedParameter: compatibility parameters are retained for existing callers.
# - PSAvoidDefaultValueSwitchParameter: -SkipReparse is a compatibility switch with default $true (callers pass -SkipReparse).
# - PSShouldProcess: rmapp implements WhatIf via its DryRun path and explicit internal confirmation.
@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        'PSAvoidUsingWriteHost'
        'PSAvoidUsingEmptyCatchBlock'
        'PSUseSingularNouns'
        'PSUseApprovedVerbs'
        'PSUseShouldProcessForStateChangingFunctions'
        'PSUseOutputTypeCorrectly'
        'PSAvoidGlobalVars'
        'PSReviewUnusedParameter'
        'PSAvoidDefaultValueSwitchParameter'
        'PSShouldProcess'
    )
}
