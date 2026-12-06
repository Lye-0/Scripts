#Requires -Version 7.2
# Loaded by the managed profile block. No changes outside the current session.
if (-not $IsWindows) { return }
if ($Host.Name -ne 'ConsoleHost' -or [Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { return }
# Do not load for noninteractive script/command invocations that happen to have a console.
$loArgs = [Environment]::GetCommandLineArgs()
if ($loArgs -match '^-(?:NonInteractive|NonI|File|F|Command|C|EncodedCommand|Enc)$') { return }
try {
    # Do not re-import an active module or silently accept a different installed version.
    $loLoaded = @(Get-Module -Name LastOutput)
    if ($loLoaded.Count) {
        $loExpected = Import-PowerShellDataFile -LiteralPath (Join-Path $PSScriptRoot 'LastOutput.psd1')
        if ($loLoaded.Count -eq 1 -and $loLoaded[0].Guid -eq [guid]$loExpected.GUID -and
            $loLoaded[0].Version -eq [version]$loExpected.ModuleVersion -and
            $loLoaded[0].ModuleBase -eq $PSScriptRoot -and
            $loLoaded[0].ExportedFunctions.ContainsKey('last')) { return }
        throw 'Another LastOutput instance is already loaded. Restart pwsh or inspect the existing module.'
    }
    Import-Module PSReadLine -ErrorAction Stop
    . (Join-Path $PSScriptRoot 'Private/Startup.ps1')
    $loRead = @(Get-LOStartupCommand -Name PSConsoleHostReadLine)
    if ($loRead.Count -and $loRead[0].ModuleName -ne 'PSReadLine') { throw 'Existing PSConsoleHostReadLine override.' }
    $loOut = @(Get-LOStartupCommand -Name Out-Default)
    if (-not $loOut.Count -or $loOut[0].CommandType -ne 'Cmdlet') { throw 'Existing Out-Default override.' }
    Assert-LOStartupNamesAvailable
    # The host did not use the merely exported input function on pwsh 7.7.0.
    # Install the module-bound scriptblock explicitly in the actual global scope.
    $loModule = Import-Module (Join-Path $PSScriptRoot 'LastOutput.psd1') -Global -PassThru -ErrorAction Stop
    try {
        $loOriginal = if ($loRead.Count) { $loRead[0].ScriptBlock } else { $null }
        $loHook = & $loModule {
            param($original)
            if (-not $script:state.Active) { throw 'LastOutput is not active.' }
            $script:state.OriginalReadLine = $original
            $script:state.ReadLineHook = (Get-Command PSConsoleHostReadLine -CommandType Function).ScriptBlock
            $script:state.ReadLineHook
        } $loOriginal
        Set-Item -Path Function:global:PSConsoleHostReadLine -Value $loHook -Force -ErrorAction Stop
    } catch {
        Remove-Module -ModuleInfo $loModule -ErrorAction SilentlyContinue
        throw
    }
} catch {
    Write-Warning "LastOutput not loaded: $_"
}
