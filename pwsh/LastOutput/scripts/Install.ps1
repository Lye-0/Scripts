#Requires -Version 7.2
[CmdletBinding()]
param([switch]$AllHosts)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ProfileTools.ps1')
$pkg = Get-LOPackageInfo
$moduleRoot = Get-LOInstallRoot
$target = Join-Path $moduleRoot $pkg.Version
$profilePath = if ($AllHosts) { $PROFILE.CurrentUserAllHosts } else { $PROFILE.CurrentUserCurrentHost }
# Validate all source before touching the installed module or profile.
$repo = Split-Path -Parent $PSScriptRoot
foreach ($file in Get-ChildItem -LiteralPath $repo -Recurse -File | Where-Object Extension -in '.ps1','.psm1','.psd1') {
    $tokens = $null; $errors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$errors)
    if ($errors.Count) { throw "Parse failure $($file.FullName): $($errors -join '; ')" }
}
$null = Test-ModuleManifest -Path (Join-Path $pkg.Source 'LastOutput.psd1') -ErrorAction Stop
if ((Test-Path -LiteralPath $target) -and -not (Test-LOOwnedModule $target $pkg.Guid)) {
    throw "Refusing to overwrite an unknown module: $target"
}
$data = Get-LOProfileContent $profilePath
$old = Remove-LOProfileBlock $data.Content
$nl = $data.NewLine
$loader = (Join-Path $target 'Load-LastOutput.ps1').Replace("'","''")
$block = @('# >>> PwshLastOutput managed block >>>', "& '$loader'", '# <<< PwshLastOutput managed block <<<') -join $nl
if ($old.Length -and -not $old.EndsWith("`n")) { $old += $nl }
$new = $old + $block + $nl
$null = New-Item -ItemType Directory -Path $target -Force
# Copy only the module, not the development scripts or tests.
foreach ($file in Get-ChildItem -LiteralPath $pkg.Source -Recurse -File) {
    $relative = [IO.Path]::GetRelativePath($pkg.Source,$file.FullName)
    $destination = Join-Path $target $relative
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force
    Copy-Item -LiteralPath $file.FullName -Destination $destination -Force
}
if ($new -cne $data.Content) { Write-LOProfile $profilePath $new $data.Encoding }
Write-Host "Installed: $target"
Write-Host "Profile: $profilePath"
Write-Host 'Open a new interactive pwsh session and run the README smoke tests.'
