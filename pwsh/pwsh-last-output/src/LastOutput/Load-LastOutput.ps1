#Requires -Version 7.2
# Loaded by the managed profile block. No changes outside the current session.
if (-not $IsWindows) { return }
if ($Host.Name -ne 'ConsoleHost' -or [Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { return }
# Do not load for noninteractive script/command invocations that happen to have a console.
$loArgs = [Environment]::GetCommandLineArgs()
if ($loArgs -match '^-(?:NonInteractive|NonI|File|F|Command|C|EncodedCommand|Enc)$') { return }
if (Get-Module LastOutput) { return }
try {
    Import-Module PSReadLine -ErrorAction Stop
    $loRead = Get-Command PSConsoleHostReadLine -ListImported -ErrorAction SilentlyContinue
    if ($loRead -and $loRead.ModuleName -ne 'PSReadLine') { throw 'Existing PSConsoleHostReadLine override.' }
    if ((Get-Command Out-Default -ListImported -ErrorAction Stop).CommandType -ne 'Cmdlet') { throw 'Existing Out-Default override.' }
    foreach ($loName in @('last','lo')) {
        if (Get-Command $loName -ListImported -ErrorAction SilentlyContinue) { throw "Existing command '$loName'." }
    }
    Import-Module (Join-Path $PSScriptRoot 'LastOutput.psd1') -Global -ErrorAction Stop
} catch {
    Write-Warning "LastOutput not loaded: $_"
} finally {
    Remove-Variable loArgs,loRead,loName -ErrorAction SilentlyContinue
}
