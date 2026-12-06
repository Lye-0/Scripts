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
        if ($script:state.Items.Count -eq 0) { return }
        $value = if ($script:state.Items.Count -eq 1) { $script:state.Items[0].Value } else { Select-LOMenu }
        if ($null -ne $value) { Insert-LOValue $value }
    } catch { [Microsoft.PowerShell.PSConsoleReadLine]::Ding() }
}

# Never replace an existing key handler. Alt+O must be unbound.
function Assert-LOMenuKeyAvailable([object[]]$Bindings) {
    foreach ($binding in $Bindings) {
        if ($null -ne $binding -and $binding.Function -ne 'Unbound') {
            throw "Alt+O is already bound to $($binding.Function); LastOutput not enabled."
        }
    }
}

function Enable-LO {
    if ($script:state.Active) { return }
    if ($Host.Name -ne 'ConsoleHost' -or [Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { return }
    Import-Module PSReadLine -ErrorAction Stop
    # External command-name checks are performed by the profile loader before import.
    $mode = (Get-PSReadLineOption).EditMode
    if ($mode -notin @('Windows','Emacs')) { throw 'LastOutput supports PSReadLine Windows or Emacs edit mode. HJKL works inside the menu.' }
    $binding = @(Get-PSReadLineKeyHandler -Chord 'Alt+o' -ErrorAction SilentlyContinue)
    Assert-LOMenuKeyAvailable $binding
    Set-PSReadLineKeyHandler -Chord 'Alt+o' -BriefDescription 'LastOutput' -LongDescription 'Select previous command output' -ScriptBlock { param($key,$arg) Invoke-LOKey $key $arg } -ErrorAction Stop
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
            $binding = @(Get-PSReadLineKeyHandler -Chord 'Alt+o' -ErrorAction SilentlyContinue)
            if ($binding.Count -eq 1 -and $binding[0].Function -eq 'LastOutput' -and
                $binding[0].Description -eq 'Select previous command output') {
                Remove-PSReadLineKeyHandler -Chord 'Alt+o' -ErrorAction Stop
            }
        } catch { Write-Warning "LastOutput key restoration failed: $_" }
    }
    $script:state.Active = $false
    $script:state.Pending = $false
    $script:state.Objects.Clear()
    Clear-LOStore
}
