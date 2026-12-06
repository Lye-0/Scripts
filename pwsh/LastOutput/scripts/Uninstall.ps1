#Requires -Version 7.2
[CmdletBinding()]
param([switch]$KeepFiles)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ProfileTools.ps1')
$pkg = Get-LOPackageInfo
$moduleRoot = Get-LOInstallRoot
$target = Join-Path $moduleRoot $pkg.Version
$profileDir = Split-Path -Parent $PROFILE.CurrentUserAllHosts
# Only remove the managed blocks from the current host and all-hosts profiles.
foreach ($path in @($PROFILE.CurrentUserCurrentHost,$PROFILE.CurrentUserAllHosts) | Select-Object -Unique) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
    $data = Get-LOProfileContent $path
    $new = Remove-LOProfileBlock $data.Content
    if ($new -cne $data.Content) { Write-LOProfile $path $new $data.Encoding; Write-Host "Removed profile block: $path" }
}
# Keep the module if a different host still uses a managed block.
if (Test-Path -LiteralPath $profileDir -PathType Container) {
    foreach ($profileFile in Get-ChildItem -LiteralPath $profileDir -File -Filter '*profile.ps1') {
        if ((Get-LOProfileContent $profileFile.FullName).Content.Contains('# >>> PwshLastOutput managed block >>>')) {
            $KeepFiles = $true
            Write-Warning "Module retained: managed block exists in $($profileFile.FullName)"
        }
    }
}
if (-not $KeepFiles -and (Test-Path -LiteralPath $target)) {
    if (-not (Test-LOOwnedModule $target $pkg.Guid)) { throw "Refusing to remove an unknown module: $target" }
    # Remove known module files only, and empty directories. Leave unrelated files intact.
    $known = @('LastOutput.psd1','LastOutput.psm1','Load-LastOutput.ps1','Private/Store.ps1','Private/Parser.ps1','Private/Capture.ps1','Private/Menu.ps1','Private/KeyBindings.ps1','Private/Startup.ps1')
    foreach ($name in $known) {
        $file = Join-Path $target $name
        if (Test-Path -LiteralPath $file -PathType Leaf) { Remove-Item -LiteralPath $file -Force }
    }
    foreach ($dir in @((Join-Path $target 'Private'),$target,$moduleRoot)) {
        if ((Test-Path -LiteralPath $dir -PathType Container) -and -not (Get-ChildItem -LiteralPath $dir -Force | Select-Object -First 1)) { Remove-Item -LiteralPath $dir -Force }
    }
}
Write-Host 'Uninstalled for this profile. Open a new pwsh session.'
