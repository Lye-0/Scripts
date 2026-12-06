function Insert-LOValue([string]$Value) {
    $line = ''; $cursor = 0
    [Microsoft.PowerShell.PSConsoleReadLine]::GetBufferState([ref]$line,[ref]$cursor)
    $tokens=$null; $errors=$null
    $null = [System.Management.Automation.Language.Parser]::ParseInput($line,[ref]$tokens,[ref]$errors)
    foreach ($token in $tokens) {
        if ($token.Kind -eq 'EndOfInput') { continue }
        if ($token.Extent.StartOffset -lt $cursor -and $cursor -lt $token.Extent.EndOffset) { [Microsoft.PowerShell.PSConsoleReadLine]::Ding(); return }
        if ($token.Kind -in @('Comment','StringLiteral','StringExpandable','HereStringLiteral','HereStringExpandable') -and $token.Extent.EndOffset -eq $cursor -and ($token.Kind -eq 'Comment' -or $errors.Count)) { [Microsoft.PowerShell.PSConsoleReadLine]::Ding(); return }
    }
    if ($cursor -gt 0 -and $line[$cursor-1] -eq [char]96) { [Microsoft.PowerShell.PSConsoleReadLine]::Ding(); return }
    $text = ConvertTo-LOLiteral $Value
    if ($cursor -gt 0 -and -not [char]::IsWhiteSpace($line[$cursor-1])) { $text = ' ' + $text }
    if ($cursor -lt $line.Length -and -not [char]::IsWhiteSpace($line[$cursor])) { $text += ' ' }
    [Microsoft.PowerShell.PSConsoleReadLine]::Insert($text)
}

function Invoke-LOKey($Key,$Arg) {
    try {
        $start=-1; $length=-1
        [Microsoft.PowerShell.PSConsoleReadLine]::GetSelectionState([ref]$start,[ref]$length)
        if ($length -gt 0) { [Microsoft.PowerShell.PSConsoleReadLine]::Cut($Key,$Arg); return }
        if ($script:state.Items.Count -eq 0) { return }
        $value = if ($script:state.Items.Count -eq 1) { $script:state.Items[0].Value } else { Select-LOMenu }
        if ($null -ne $value) { Insert-LOValue $value }
    } catch { [Microsoft.PowerShell.PSConsoleReadLine]::Ding() }
}

function Enable-LO {
    if ($script:state.Active) { return }
    if ($Host.Name -ne 'ConsoleHost' -or [Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { return }
    Import-Module PSReadLine -ErrorAction Stop
    # External command-name checks are performed by the profile loader before import.
    $mode = (Get-PSReadLineOption).EditMode
    # Emacs uses Ctrl+x as a prefix; leave its bindings untouched.
    $chord = switch ($mode.ToString()) {
        'Windows' { 'Ctrl+x' }
        'Emacs' { 'Alt+o' }
        default { throw 'LastOutput supports PSReadLine Windows or Emacs edit mode. HJKL works inside the menu.' }
    }
    $binding = @(Get-PSReadLineKeyHandler -Chord $chord -ErrorAction SilentlyContinue)
    $allowed = if ($mode -eq 'Windows') { @('Cut','Unbound') } else { @('Unbound') }
    if ($binding.Count -and $binding[0].Function -notin $allowed) { throw "$chord is already bound to $($binding[0].Function); LastOutput not enabled." }
    $script:state.MenuChord = $chord
    $script:state.OriginalCtrlX = if ($binding.Count) { $binding[0].Function } else { 'Unbound' }
    Set-PSReadLineKeyHandler -Chord $chord -BriefDescription 'LastOutput' -LongDescription 'Select previous command output (cut selection if present)' -ScriptBlock { param($key,$arg) Invoke-LOKey $key $arg }
    $script:state.Active = $true
}


# Restore only hooks still owned by this module. Never overwrite a later customization.
function Disable-LO {
    if ($null -ne $script:state.ReadLineHook) {
        try {
            # Resolve commands instead of querying a scoped Function: provider path.
            # Ignore the stock PSReadLine function imported privately in this module.
            $owned = @(Get-Command -Name PSConsoleHostReadLine -CommandType Function -ListImported -All -ErrorAction SilentlyContinue | Where-Object {
                $_.ScriptBlock -is [scriptblock] -and [object]::ReferenceEquals($_.ScriptBlock, $script:state.ReadLineHook)
            })
            if ($owned.Count -eq 1) {
                if ($null -ne $script:state.OriginalReadLine) {
                    Set-Item -Path Function:global:PSConsoleHostReadLine -Value $script:state.OriginalReadLine -Force -ErrorAction Stop
                } else {
                    Remove-Item -Path Function:global:PSConsoleHostReadLine -Force -ErrorAction Stop
                }
            }
        } catch { Write-Warning "LastOutput input hook restoration failed: $_" }
    }
    if ($script:state.Active) {
        try {
            $binding = @(Get-PSReadLineKeyHandler -Chord $script:state.MenuChord -ErrorAction SilentlyContinue)
            if ($binding.Count -and $binding[0].Function -eq 'LastOutput' -and
                $binding[0].Description -eq 'Select previous command output (cut selection if present)') {
                if ($script:state.OriginalCtrlX -eq 'Cut') {
                    Set-PSReadLineKeyHandler -Chord $script:state.MenuChord -Function Cut -ErrorAction Stop
                } else {
                    Remove-PSReadLineKeyHandler -Chord $script:state.MenuChord -ErrorAction Stop
                }
            }
        } catch { Write-Warning "LastOutput key restoration failed: $_" }
    }
    $script:state.Active = $false
    $script:state.Pending = $false
    $script:state.Objects.Clear()
    Clear-LOStore
}
