# Startup-only command discovery. Never autoload a module while testing its name.
function Get-LOStartupCommand {
    param([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Name)
    # Function-local preference: do not change the caller's/session's setting.
    $PSModuleAutoLoadingPreference = 'None'
    # A wildcard with exactly one permitted first character matches the requested
    # name without triggering Get-Command's exact-name module discovery.
    $pattern = '[' + [System.Management.Automation.WildcardPattern]::Escape($Name.Substring(0,1)) + ']' +
        [System.Management.Automation.WildcardPattern]::Escape($Name.Substring(1))
    Get-Command -Name $pattern -CommandType Alias,Function,Filter,Cmdlet,Configuration -ListImported -All -ErrorAction SilentlyContinue
    # Native applications and scripts need exact lookup so PATH/PATHEXT resolution
    # (e.g. last.exe or last.ps1) is preserved. This lookup cannot load a module.
    Get-Command -Name $Name -CommandType Application,ExternalScript -ListImported -All -ErrorAction SilentlyContinue
}

function Assert-LOStartupNamesAvailable {
    foreach ($name in @('last','lo')) {
        if (@(Get-LOStartupCommand -Name $name).Count -gt 0) {
            throw "Existing command '$name'."
        }
    }
}
