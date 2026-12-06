#Requires -Version 7.2
function Get-LOInstallRoot {
    if (-not $IsWindows) { throw 'Windows edition only.' }
    # Use the PowerShell user profile directory, including redirected Documents.
    Join-Path (Split-Path -Parent $PROFILE.CurrentUserAllHosts) 'Modules/LastOutput'
}
function Get-LOPackageInfo {
    $source = Join-Path (Split-Path -Parent $PSScriptRoot) 'src/LastOutput'
    $manifest = Import-PowerShellDataFile -LiteralPath (Join-Path $source 'LastOutput.psd1')
    [pscustomobject]@{ Source=$source; Version=[string]$manifest.ModuleVersion; Guid=[guid]$manifest.GUID }
}
function Test-LOOwnedModule([string]$Path, [guid]$Guid) {
    $manifest = Join-Path $Path 'LastOutput.psd1'
    if (-not (Test-Path -LiteralPath $manifest -PathType Leaf)) { return $false }
    try { return ([guid](Import-PowerShellDataFile -LiteralPath $manifest).GUID -eq $Guid) } catch { return $false }
}
function Get-LOProfileContent([string]$Path) {
    $encoding = [System.Text.UTF8Encoding]::new($false,$true)
    $content = ''
    if ([System.IO.File]::Exists($Path)) {
        $reader = [System.IO.StreamReader]::new($Path,$encoding,$true)
        try { $content=$reader.ReadToEnd(); $encoding=$reader.CurrentEncoding } finally { $reader.Dispose() }
    }
    [pscustomobject]@{ Content=$content; Encoding=$encoding; NewLine=if ($content.Contains("`r`n")) {"`r`n"} else {[Environment]::NewLine} }
}
function Remove-LOProfileBlock([string]$Content) {
    $begin = '# >>> PwshLastOutput managed block >>>'
    $end = '# <<< PwshLastOutput managed block <<<'
    $starts = [regex]::Matches($Content, '(?m)^'+[regex]::Escape($begin)+'\r?$')
    $ends = [regex]::Matches($Content, '(?m)^'+[regex]::Escape($end)+'\r?$')
    if ($starts.Count -ne $ends.Count -or $starts.Count -gt 1) { throw 'Invalid or duplicated LastOutput profile markers. Please inspect profile manually.' }
    if ($starts.Count -eq 0) { return $Content }
    if ($ends[0].Index -lt $starts[0].Index) { throw 'Invalid LastOutput profile marker order.' }
    $offset=$starts[0].Index; $after=$ends[0].Index+$ends[0].Length
    if ($after -lt $Content.Length -and $Content[$after] -eq "`n") { $after++ }
    $Content.Remove($offset,$after-$offset)
}
function Write-LOProfile([string]$Path,[string]$Content,[System.Text.Encoding]$Encoding) {
    $parent = Split-Path -Parent $Path
    $null=New-Item -ItemType Directory -Path $parent -Force
    $backup = $null
    if (Test-Path -LiteralPath $Path) {
        $backup = "$Path.lastoutput-backup.$([DateTime]::Now.ToString('yyyyMMdd-HHmmss-fff')).$([guid]::NewGuid().ToString('N').Substring(0,8))"
        Copy-Item -LiteralPath $Path -Destination $backup -ErrorAction Stop
    }
    $tmp=Join-Path $parent ('.lastoutput-'+[guid]::NewGuid().ToString('N')+'.tmp')
    try {
        [System.IO.File]::WriteAllText($tmp,$Content,$Encoding)
        [System.IO.File]::Move($tmp,$Path,$true)
    } finally { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force } }
    if ($backup) { Write-Host "Profile backup: $backup" }
}
