# ==============================================================================
# N13 C: Drive Manager - Cleaner registry
# Cleaner files register declarative definitions. Deletion logic lives only in
# CleanupEngine and is always authorized by SafetyGuard.
# ==============================================================================

$script:N13CleanerRegistry = [ordered]@{}

function Register-N13Cleaner {
    [CmdletBinding()]
    param([Parameter(Mandatory)][hashtable]$Definition)

    foreach ($key in @('Id', 'DisplayName', 'Mode', 'Risk', 'Deletion')) {
        if (-not $Definition.ContainsKey($key)) {
            throw ('Cleaner definition is missing required key: {0}' -f $key)
        }
    }
    if ($script:N13CleanerRegistry.Contains($Definition.Id)) {
        throw ('Duplicate cleaner id: {0}' -f $Definition.Id)
    }
    if ($Definition.Mode -notin @('Quick', 'Deep')) { throw ('Invalid mode for {0}' -f $Definition.Id) }
    if ($Definition.Deletion -notin @('Files', 'RecycleBin', 'Dism', 'DeliveryOptimization')) {
        throw ('Invalid deletion mechanism for {0}' -f $Definition.Id)
    }
    if (-not $Definition.ContainsKey('Targets')) { $Definition.Targets = @() }
    if (-not $Definition.ContainsKey('TargetProvider')) { $Definition.TargetProvider = $null }
    if (-not $Definition.ContainsKey('MinAgeHours')) { $Definition.MinAgeHours = 0 }
    if (-not $Definition.ContainsKey('RequiresAdmin')) { $Definition.RequiresAdmin = $false }
    if (-not $Definition.ContainsKey('DefaultSelected')) { $Definition.DefaultSelected = ($Definition.Mode -eq 'Quick') }
    if (-not $Definition.ContainsKey('Description')) { $Definition.Description = '' }
    if (-not $Definition.ContainsKey('Notes')) { $Definition.Notes = '' }
    $script:N13CleanerRegistry[$Definition.Id] = $Definition
}

function Get-N13CleanerCatalog {
    [CmdletBinding()]
    param([ValidateSet('Quick', 'Deep', 'All')][string]$Mode = 'All')
    $all = @($script:N13CleanerRegistry.Values)
    if ($Mode -eq 'All') { return $all }
    return @($all | Where-Object { $_.Mode -eq $Mode })
}

function Get-N13CleanerDefinition {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Id)
    if ($script:N13CleanerRegistry.Contains($Id)) { return $script:N13CleanerRegistry[$Id] }
    return $null
}
