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
    if ($mode -ne 'Windows') { throw 'LastOutput currently requires PSReadLine Windows edit mode (HJKL is supported inside the menu).' }
    $binding = @(Get-PSReadLineKeyHandler -Chord 'Ctrl+x' -ErrorAction SilentlyContinue)
    if ($binding.Count -and $binding[0].Function -notin @('Cut','Unbound')) { throw "Ctrl+X is already bound to $($binding[0].Function); LastOutput not enabled." }
    Set-PSReadLineKeyHandler -Chord 'Ctrl+x' -BriefDescription 'LastOutput' -LongDescription 'Select previous command output (cut selection if present)' -ScriptBlock { param($key,$arg) Invoke-LOKey $key $arg }
    $script:state.Active = $true
}

