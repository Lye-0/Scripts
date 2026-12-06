#Requires -Version 7.2
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
foreach ($file in Get-ChildItem -LiteralPath $root -Recurse -File | Where-Object Extension -in '.ps1','.psm1','.psd1') {
    $tokens=$null; $errors=$null
    $null=[System.Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$errors)
    if ($errors.Count) { throw "Parse failure $($file.Name): $($errors -join '; ')" }
}
if (-not $IsWindows) { throw 'Run the Windows edition tests in Windows pwsh.' }
$manifest = Test-ModuleManifest -Path (Join-Path $root 'src/LastOutput/LastOutput.psd1') -ErrorAction Stop
if ($manifest.Version -ne [version]'0.2.0') { throw 'FAIL: module version' }
Write-Host 'PASS: module manifest'
$module=Import-Module (Join-Path $root 'src/LastOutput/LastOutput.psm1') -ArgumentList $true -PassThru -Force
& $module {
    function Assert-LO($Condition,[string]$Name) { if (-not $Condition) { throw "FAIL: $Name" }; Write-Host "PASS: $Name" }
    $script:state.Items=@(New-LOCandidates @('README.md  experiments','pyproject.toml','uv.lock'))
    Assert-LO ($script:state.Items.Count -eq 4) 'whitespace split'
    Assert-LO ((last 2) -ceq 'experiments') 'one-based index'
    Assert-LO ((last -1) -ceq 'uv.lock') 'negative index'
    Assert-LO (((last 1,3) -join ',') -ceq 'README.md,pyproject.toml') 'multiple index'
    Assert-LO (((last (1..3)) -join ',') -ceq 'README.md,experiments,pyproject.toml') 'range index'
    Assert-LO (@(last -All).Count -eq 4) 'all'
    $failed=$false; try { last 0 } catch { $failed=$true }; Assert-LO $failed 'reject zero'
    $failed=$false; try { last 1,99 } catch { $failed=$true }; Assert-LO $failed 'reject out of range'
    $script:state.Raw=@('one two'); Assert-LO ((last -Raw) -ceq 'one two') 'raw'
    Assert-LO ((ConvertTo-LOLiteral 'experiments') -ceq 'experiments') 'plain literal'
    Assert-LO ((ConvertTo-LOLiteral '0012') -ceq "'0012'") 'preserve numeric-looking text'
    Assert-LO ((ConvertTo-LOLiteral 'My Project') -ceq "'My Project'") 'quote whitespace'
    Assert-LO ((ConvertTo-LOLiteral "O'Brien") -ceq "'O''Brien'") 'quote apostrophe'
    $payload='$(throw "must not run"); #'
    $literal=ConvertTo-LOLiteral $payload
    Assert-LO ((& ([scriptblock]::Create("Write-Output $literal"))) -ceq $payload) 'literal injection protection'
    Assert-LO ((Remove-LOControl ("$([char]27)[31mhello$([char]27)[0m")) -ceq 'hello') 'ANSI stripping'
    Assert-LO (Test-LOManagementLine 'lo -All') 'management line preserved'
    Assert-LO (-not (Test-LOManagementLine 'cd (lo 2)')) 'normal line captured'
    $temp=Join-Path ([System.IO.Path]::GetTempPath()) ('lo-test-'+[guid]::NewGuid().ToString('N'))
    try {
        $null=New-Item -ItemType Directory -Path $temp
        Push-Location $temp
        try {
            $dir=New-Item -ItemType Directory -Path 'My Project'
            $candidate=@(New-LOCandidates @($dir))
            Assert-LO ($candidate.Count -eq 1 -and $candidate[0].Value -ceq 'My Project') 'file object with spaces'
        } finally { Pop-Location }
    } finally { Remove-Item -LiteralPath $temp -Recurse -Force }
    $script:state.Pending=$true; $script:state.Preserve=$false; $script:state.Start=$null
    $script:state.Objects.Clear(); Add-LOObject 'one two'; Add-LOObject 'three'
    Complete-LOCapture
    Assert-LO (((last -All) -join ',') -ceq 'one,two,three') 'capture finalization'
    $script:state.Pending=$true; $script:state.Preserve=$true; Add-LOObject 'do not replace'; Complete-LOCapture
    Assert-LO ((last 1) -ceq 'one') 'management preservation'
    $script:state.Pending=$true; $script:state.Preserve=$false; $script:state.Start=$null; $script:state.Objects.Clear()
    'proxy test' | Out-Default
    Complete-LOCapture
    Assert-LO (((last -All) -join ',') -ceq 'proxy,test') 'Out-Default proxy input capture'
    last -Clear; Assert-LO (@(last -All).Count -eq 0) 'clear'
}
. (Join-Path $root 'scripts/ProfileTools.ps1')
$sample="before`n# >>> PwshLastOutput managed block >>>`n& 'load.ps1'`n# <<< PwshLastOutput managed block <<<`nafter`n"
if ((Remove-LOProfileBlock $sample) -cne "before`nafter`n") { throw 'FAIL: profile markers' }
Write-Host 'PASS: profile markers'
$pkg = Get-LOPackageInfo
if ($pkg.Version -ne '0.2.0' -or -not (Test-LOOwnedModule $pkg.Source $pkg.Guid)) { throw 'FAIL: package identity' }
Write-Host 'PASS: package identity'
if ((Get-LOInstallRoot) -ne (Join-Path (Split-Path -Parent $PROFILE.CurrentUserAllHosts) 'Modules/LastOutput')) { throw 'FAIL: module path' }
Write-Host 'PASS: module path'
Remove-Module $module.Name
Write-Host 'All noninteractive unit checks passed. Run the separate interactive smoke tests in README.md.'
