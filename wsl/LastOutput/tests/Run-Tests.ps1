#Requires -Version 7.2
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
foreach ($file in Get-ChildItem -LiteralPath $root -Recurse -File | Where-Object Extension -in '.ps1','.psm1','.psd1') {
    $tokens=$null; $errors=$null
    $null=[System.Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$errors)
    if ($errors.Count) { throw "Parse failure $($file.Name): $($errors -join '; ')" }
}
if (-not $IsLinux) { throw 'Run the WSL edition tests in Linux pwsh.' }
$manifest = Test-ModuleManifest -Path (Join-Path $root 'src/LastOutput/LastOutput.psd1') -ErrorAction Stop
if ($manifest.Version -ne [version]'0.1.1') { throw 'FAIL: module version' }
Write-Host 'PASS: module manifest'
# Test the exact startup lookup with the real module discoverable on PSModulePath.
. (Join-Path $root 'src/LastOutput/Private/Startup.ps1')
$startupTemp = Join-Path ([IO.Path]::GetTempPath()) ('lo-startup-'+[guid]::NewGuid().ToString('N'))
$previousModulePath = $env:PSModulePath
try {
    $fixture = Join-Path $startupTemp 'LastOutput/0.1.1'
    $null = New-Item -ItemType Directory -Path $fixture -Force
    Copy-Item -Path (Join-Path $root 'src/LastOutput/*') -Destination $fixture -Recurse -Force
    $env:PSModulePath = $startupTemp + [IO.Path]::PathSeparator + $previousModulePath
    if (Get-Module -Name LastOutput) { throw 'FAIL: startup test requires a fresh -NoProfile process' }
    if (-not (Get-Module -ListAvailable -Name LastOutput | Where-Object ModuleBase -eq $fixture)) {
        throw 'FAIL: startup fixture not discoverable'
    }
    # Check the real installed module without actually importing it. This reproduces
    # the situation that triggered the original self-conflict at profile startup.
    $startupResults = @(foreach ($name in @('last','lo')) {
        $matchesForName = @(Get-LOStartupCommand -Name $name)
        if (Get-Module -Name LastOutput) { throw "FAIL: startup lookup '$name' autoloaded LastOutput" }
        $matchesForName
    })
    if ($startupResults | Where-Object ModuleName -eq 'LastOutput') { throw 'FAIL: startup lookup found its own unimported module' }
    Write-Host 'PASS: installed LastOutput does not conflict or autoload'
    # Only run the no-conflict assertion if the environment has no real last/lo.
    if ($startupResults.Count -eq 0) {
        Assert-LOStartupNamesAvailable
        Write-Host 'PASS: startup name availability'
    } else { Write-Host 'SKIP: startup name availability (real command present)' }
    & {
        function last { 'real existing function' }
        Set-Alias -Name lo -Value Get-Location -Scope Local -Force
        if (-not (Get-LOStartupCommand last | Where-Object CommandType -eq Function)) { throw 'FAIL: existing function not detected' }
        if (-not (Get-LOStartupCommand lo | Where-Object CommandType -eq Alias)) { throw 'FAIL: existing alias not detected' }
        $rejected = $false
        try { Assert-LOStartupNamesAvailable } catch { $rejected = $_.Exception.Message -eq "Existing command 'last'." }
        if (-not $rejected) { throw 'FAIL: real name conflict not rejected' }
    }
    Write-Host 'PASS: real function/alias conflicts detected'
    if (-not (Get-LOStartupCommand sh | Where-Object CommandType -eq Application)) { throw 'FAIL: native PATH lookup' }
    Write-Host 'PASS: native application conflict lookup'
    # Prefix matches are not conflicts. Test PATH scripts without executing them.
    $probe = 'LOStartupProbe' + [guid]::NewGuid().ToString('N')
    $probeDir = Join-Path $startupTemp 'bin'
    $null = New-Item -ItemType Directory -Path $probeDir -Force
    $previousPath = $env:PATH
    try {
        $env:PATH = $probeDir + [IO.Path]::PathSeparator + $previousPath
        $extra = Join-Path $probeDir ($probe + 'Extra')
        Set-Content -LiteralPath $extra -Value '#!/bin/sh'
        & /bin/chmod +x $extra
        if ($LASTEXITCODE -ne 0) { throw 'FAIL: chmod fixture' }
        Set-Content -LiteralPath (Join-Path $probeDir ($probe + '.txt')) -Value 'not a command'
        if (@(Get-LOStartupCommand $probe).Count) { throw 'FAIL: unrelated prefix or text file treated as a conflict' }
        $exe = Join-Path $probeDir $probe
        Set-Content -LiteralPath $exe -Value '#!/bin/sh'
        & /bin/chmod +x $exe
        if ($LASTEXITCODE -ne 0) { throw 'FAIL: chmod fixture' }
        $nativeMatches = @(Get-LOStartupCommand $probe)
        if (-not ($nativeMatches | Where-Object { $_.Name -ceq $probe -and $_.CommandType -eq 'Application' })) { throw 'FAIL: PATH executable conflict not detected' }
        if (Get-Module -Name LastOutput) { throw 'FAIL: native lookup autoloaded LastOutput' }
    } finally { $env:PATH = $previousPath }
    Write-Host 'PASS: native name and extension filtering' 
    # Verify that the caller's autoload preference is not changed by the lookup.
    & {
        $PSModuleAutoLoadingPreference = 'All'
        $null = Get-LOStartupCommand last
        if ($PSModuleAutoLoadingPreference -ne 'All') { throw 'FAIL: autoload preference changed' }
    }
    Write-Host 'PASS: autoload preference preserved'
    # Exercise the same verification helper used by the loader after a child-scope
    # global registration, without modifying the real interactive input function.
    $hookProbeName = 'LOHookProbe' + [guid]::NewGuid().ToString('N')
    $hookProbe = { 'LastOutput registration probe' }
    try {
        & {
            Set-Item -Path "Function:global:$hookProbeName" -Value $hookProbe -Force -ErrorAction Stop
            Assert-LOVisibleFunction -Name $hookProbeName -Expected $hookProbe
        }
        Assert-LOVisibleFunction -Name $hookProbeName -Expected $hookProbe
        $rejected = $false
        try { Assert-LOVisibleFunction -Name $hookProbeName -Expected { 'wrong hook' } } catch { $rejected = $true }
        if (-not $rejected) { throw 'FAIL: wrong global hook accepted' }
        Write-Host 'PASS: global function registration and callable hook verification'
    } finally { Remove-Item -Path "Function:global:$hookProbeName" -Force -ErrorAction SilentlyContinue }

} finally {
    $env:PSModulePath = $previousModulePath
    Remove-Item -LiteralPath $startupTemp -Recurse -Force -ErrorAction SilentlyContinue
}
$module=Import-Module (Join-Path $root 'src/LastOutput/LastOutput.psm1') -ArgumentList $true -PassThru -Force
& $module {
    function Assert-LO($Condition,[string]$Name) { if (-not $Condition) { throw "FAIL: $Name" }; Write-Host "PASS: $Name" }
    # Reproduce a same-name PSReadLine function in the module scope. The exact
    # hook resolver used by the profile loader must still return our own code.
    # Test key decisions without requiring a real terminal or changing its bindings.
    Assert-LO (Test-LOMenuCancelKey ([ConsoleKeyInfo]::new([char]27,[ConsoleKey]::Escape,$false,$false,$false))) 'Escape cancels menu'
    Assert-LO (Test-LOMenuCancelKey ([ConsoleKeyInfo]::new([char]'o',[ConsoleKey]::O,$false,$true,$false))) 'Alt+O cancels menu'
    Assert-LO (-not (Test-LOMenuCancelKey ([ConsoleKeyInfo]::new([char]'o',[ConsoleKey]::O,$false,$false,$false)))) 'plain O does not cancel menu'
    Assert-LO (-not (Test-LOMenuCancelKey ([ConsoleKeyInfo]::new([char]24,[ConsoleKey]::X,$false,$false,$true)))) 'Ctrl+X no longer cancels menu'
    Assert-LO (Test-LOMenuCancelKey ([ConsoleKeyInfo]::new([char]3,[ConsoleKey]::C,$false,$false,$true))) 'Ctrl+C still cancels menu'
    Assert-LO (-not (Test-LOMenuCancelKey ([ConsoleKeyInfo]::new([char]13,[ConsoleKey]::Enter,$false,$false,$false)))) 'Enter does not cancel menu'
    Assert-LOMenuKeyAvailable @()
    Assert-LOMenuKeyAvailable @([pscustomobject]@{Function='Unbound'})
    $rejected = $false
    try { Assert-LOMenuKeyAvailable @([pscustomobject]@{Function='CustomHandler'}) } catch { $rejected = $_.Exception.Message -like '*Alt+O is already bound*' }
    Assert-LO $rejected 'existing Alt+O binding rejected'
    Write-Host 'PASS: unbound Alt+O accepted'
    $privateHook = Get-LOHostReadLineHook
    Assert-LO ($privateHook -is [scriptblock] -and $privateHook.ToString() -match 'Complete-LOCapture') 'private host hook identity'
    & {
        function PSConsoleHostReadLine { 'stock host function simulation' }
        $resolvedHook = Get-LOHostReadLineHook
        Assert-LO ([object]::ReferenceEquals($privateHook,$resolvedHook)) 'stock name cannot replace private host hook'
    }
    $savedHook = $script:LOHostReadLineHook
    try {
        $script:LOHostReadLineHook = { 'stock host function simulation' }
        $rejected = $false
        try { $null = Get-LOHostReadLineHook } catch { $rejected = $_.Exception.Message -like '*private input hook*' }
        Assert-LO $rejected 'invalid host hook rejected before global registration'
    } finally { $script:LOHostReadLineHook = $savedHook }
    $script:state.Items=@(New-LOCandidates @('README.md  experiments','pyproject.toml','uv.lock'))
    Assert-LO ($script:state.Items.Count -eq 4) 'whitespace split'
    Assert-LO ((last 2) -ceq 'experiments') 'one-based index'
    Assert-LO ((last -1) -ceq 'uv.lock') 'negative index'
    Assert-LO (((last 1,3) -join ',') -ceq 'README.md,pyproject.toml') 'multiple index'
    Assert-LO (((last (1..3)) -join ',') -ceq 'README.md,experiments,pyproject.toml') 'range index'
    Assert-LO (@(last -All).Count -eq 4) 'all'
    # Temporarily replace the private menu in the module scope, then restore it.
    $originalMenu = (Get-Command Select-LOMenu -CommandType Function).ScriptBlock
    try {
        Set-Item Function:script:Select-LOMenu -Value { 'experiments' }
        Assert-LO ((last) -ceq 'experiments') 'no index uses selected menu value'
        Set-Item Function:script:Select-LOMenu -Value { return }
        $before = (Get-Location).Path
        $failed = $false
        try { Set-Location (last) } catch { $failed = $_.Exception.Message -like '*selection cancelled*' }
        Assert-LO ($failed -and (Get-Location).Path -ceq $before) 'cancel does not change location'
        # Simulate the actual interactive capture lifecycle for a nested lo.
        # Merely checking the location is insufficient: the host can send the
        # terminating ErrorRecord through Out-Default before the next prompt.
        $script:state.Raw = @('README.md  experiments','pyproject.toml','uv.lock')
        $script:state.Source = 'pipeline'
        $script:state.Truncated = $true
        $oldItems = $script:state.Items
        $oldRaw = $script:state.Raw
        for ($attempt=0; $attempt -lt 2; $attempt++) {
            $script:state.Pending = $true
            $script:state.Preserve = Test-LOManagementLine 'cd (lo)'
            $script:state.Objects.Clear()
            Add-LOObject 'buffered output before cancellation'
            $failed = $false
            try { Set-Location (last) } catch {
                $failed = $_.Exception.Message -like '*selection cancelled*'
                # Model the error reaching the capture proxy, as reported on 7.7.
                Add-LOObject $_
            }
            Assert-LO ($failed -and $script:state.Preserve) 'nested cancellation marks capture for preservation'
            Complete-LOCapture
            Assert-LO ((Get-Location).Path -ceq $before -and -not $script:state.Pending -and $script:state.Objects.Count -eq 0) 'cancel finalization leaves location and discards pending output'
            Assert-LO ([object]::ReferenceEquals($oldItems,$script:state.Items) -and [object]::ReferenceEquals($oldRaw,$script:state.Raw) -and $script:state.Source -eq 'pipeline' -and $script:state.Truncated) 'cancel retains original candidates, raw output and metadata'
        }
        Set-Item Function:script:Select-LOMenu -Value { $script:state.Items[1].Value }
        Assert-LO ((last) -ceq 'experiments') 'retry after repeated cancellation returns original candidate'
        Set-Item Function:script:Select-LOMenu -Value { throw 'simulated menu failure' }
        $script:state.Pending = $true; $script:state.Preserve = $false
        try { $null = last } catch { Add-LOObject $_ }
        Complete-LOCapture
        Assert-LO ([object]::ReferenceEquals($oldItems,$script:state.Items)) 'menu failure preserves candidates'
        $script:state.Pending = $true; $script:state.Preserve = $false
        try { $null = last 99 } catch { Add-LOObject $_ }
        Complete-LOCapture
        Assert-LO ([object]::ReferenceEquals($oldItems,$script:state.Items)) 'invalid index preserves candidates'
        # Verify preservation does not prevent the following ordinary command from updating.
        $script:state.Pending = $true
        $script:state.Preserve = Test-LOManagementLine 'Write-Output fresh'
        $script:state.Overflow = $false
        Add-LOObject 'fresh output'
        Complete-LOCapture
        Assert-LO (((last -All) -join ',') -ceq 'fresh,output') 'next ordinary command replaces preserved candidates'
        $script:state.Items = $oldItems
        $script:state.Raw = $oldRaw
        $script:state.Truncated = $false
    } finally { Set-Item Function:script:Select-LOMenu -Value $originalMenu }
    $savedItems = $script:state.Items
    try {
        $script:state.Items = @()
        $before = (Get-Location).Path
        $failed = $false
        try { Set-Location (last) } catch { $failed = $_.Exception.Message -like '*No captured output*' }
        Assert-LO ($failed -and (Get-Location).Path -ceq $before) 'no candidates does not change location'
        $script:state.Items = @($savedItems[1])
        Assert-LO ((last) -ceq 'experiments') 'single candidate without menu'
        Assert-LO (@(last -List).Count -eq 0) 'list produces no success output'
    } finally { $script:state.Items = $savedItems }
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
            $child = New-Item -ItemType Directory -Path 'child'
            Push-Location $child.FullName
            try {
                $candidate = @(New-LOCandidates @((Get-Item -LiteralPath $dir.FullName)))
                Assert-LO ($candidate.Count -eq 1 -and $candidate[0].Value -ceq $dir.FullName) 'parent listing returns absolute path'
            } finally { Pop-Location }
            $lower = New-Item -ItemType Directory -Path 'lower'
            $upper = New-Item -ItemType Directory -Path 'LOWER'
            $file = New-Item -ItemType File -Path (Join-Path $upper.FullName 'file')
            Push-Location $lower.FullName
            try {
                $candidate = @(New-LOCandidates @($file))
                Assert-LO ($candidate[0].Value -ceq $file.FullName) 'case sensitive Linux path'
            } finally { Pop-Location }
        } finally { Pop-Location }
    } finally { Remove-Item -LiteralPath $temp -Recurse -Force }
    $script:state.Pending=$true; $script:state.Preserve=$false
    $script:state.Objects.Clear(); Add-LOObject 'one two'; Add-LOObject 'three'
    Complete-LOCapture
    Assert-LO (((last -All) -join ',') -ceq 'one,two,three') 'capture finalization'
    $script:state.Pending=$true; $script:state.Preserve=$true; Add-LOObject 'do not replace'; Complete-LOCapture
    Assert-LO ((last 1) -ceq 'one') 'management preservation'
    $script:state.Pending=$true; $script:state.Preserve=$false; $script:state.Objects.Clear()
    'proxy test' | Out-Default
    Complete-LOCapture
    Assert-LO (((last -All) -join ',') -ceq 'proxy,test') 'Out-Default proxy input capture'
    $script:state.Pending=$true; $script:state.Preserve=$false; $script:state.Objects.Clear()
    & /bin/echo 'native output' | Out-Default
    Complete-LOCapture
    Assert-LO (((last -All) -join ',') -ceq 'native,output') 'explicit native stdout pipeline capture'
    $script:state.Pending=$true; $script:state.Preserve=$false; $script:state.Objects.Clear(); Complete-LOCapture
    Assert-LO ($script:state.Source -eq 'none' -and $script:state.Items.Count -eq 0) 'no pipeline output clears candidates'
    last -Clear; Assert-LO (@(last -All).Count -eq 0) 'clear'
}
. (Join-Path $root 'scripts/ProfileTools.ps1')
$sample="before`n# >>> WslLastOutput managed block >>>`n& 'load.ps1'`n# <<< WslLastOutput managed block <<<`nafter`n"
if ((Remove-LOProfileBlock $sample) -cne "before`nafter`n") { throw 'FAIL: profile markers' }
Write-Host 'PASS: profile markers'
$pkg = Get-LOPackageInfo
if ($pkg.Version -ne '0.1.1' -or -not (Test-LOOwnedModule $pkg.Source $pkg.Guid)) { throw 'FAIL: package identity' }
Write-Host 'PASS: package identity'
if ((Get-LOInstallRoot) -ne (Join-Path $HOME '.local/share/powershell/Modules/LastOutput')) { throw 'FAIL: module path' }
Write-Host 'PASS: module path'
Remove-Module $module.Name
Write-Host 'All noninteractive unit checks passed. Run the separate interactive smoke tests in README.md.'
