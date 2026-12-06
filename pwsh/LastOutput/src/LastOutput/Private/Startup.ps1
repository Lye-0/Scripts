# Startup-only command discovery. Never request an exact name from Get-Command:
# even a lookup limited to Application/ExternalScript may trigger module discovery.
function Get-LOStartupCommand {
    param([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Name)
    # Local preference is defense in depth, not the primary protection.
    $PSModuleAutoLoadingPreference = 'None'
    $pattern = [System.Management.Automation.WildcardPattern]::Escape($Name) + '*'
    $extensions = @('.ps1') + @($env:PATHEXT -split ';' | Where-Object { $_ })
    # A trailing * guarantees discovery mode. Filter the results afterwards.
    # ListImported avoids discovering commands in other unimported modules.
    foreach ($command in @(Get-Command -Name $pattern -CommandType Alias,Function,Filter,Cmdlet,Configuration,Application,ExternalScript -ListImported -All -ErrorAction SilentlyContinue)) {
        if ($command.Name -eq $Name) { $command; continue }
        if ($command.CommandType -in @('Application','ExternalScript')) {
            $extension = [IO.Path]::GetExtension($command.Name)
            if ($extension -in $extensions -and [IO.Path]::GetFileNameWithoutExtension($command.Name) -eq $Name) {
                $command
            }
        }
    }
}

function Assert-LOStartupNamesAvailable {
    foreach ($name in @('last','lo')) {
        if (@(Get-LOStartupCommand -Name $name).Count -gt 0) {
            throw "Existing command '$name'."
        }
    }
}

# Call only after installation, when the function must already be imported.
function Assert-LOVisibleFunction {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][scriptblock]$Expected)
    $command = Get-Command -Name $Name -CommandType Function -ListImported -ErrorAction Stop
    $actual = $command.ScriptBlock
    if ($actual -isnot [scriptblock] -or $actual.ToString() -cne $Expected.ToString()) {
        throw "LastOutput function '$Name' is not the expected active hook."
    }
}
