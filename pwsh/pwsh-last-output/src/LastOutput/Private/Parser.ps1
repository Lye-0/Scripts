function Remove-LOControl([string]$Text) {
    # Strip common ANSI CSI / OSC sequences and other control characters except whitespace.
    $Text = [regex]::Replace($Text, '\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)', '')
    $Text = [regex]::Replace($Text, '\x1b\[[0-?]*[ -/]*[@-~]', '')
    [regex]::Replace($Text, '[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]', '')
}

function New-LOCandidates {
    param([object[]]$Values)
    $result = [System.Collections.Generic.List[object]]::new()
    foreach ($v in $Values) {
        if ($null -eq $v) { continue }
        if ($v -is [System.IO.FileSystemInfo]) {
            $value = $v.FullName
            if ((Get-Location).Provider.Name -eq 'FileSystem') {
                $parent = [System.IO.Path]::GetDirectoryName($v.FullName)
                $here = (Get-Location).ProviderPath
                $comparison = [StringComparison]::OrdinalIgnoreCase
                if ([string]::Equals($parent, $here, $comparison)) { $value = $v.Name }
            }
            if ($value -notmatch '[\x00-\x1f\x7f-\x9f]') {
                $result.Add([pscustomobject]@{ Label = $v.Name; Value = $value })
            }
        } else {
            # Do not tokenize PowerShell's internal formatting directives.
            if ($v.GetType().FullName -like 'Microsoft.PowerShell.Commands.Internal.Format.*') { continue }
            try { $text = [string]$v; if ($text.Length -gt $script:state.MaxChars) { $text=$text.Substring(0,$script:state.MaxChars) }; $text = Remove-LOControl $text } catch { continue }
            foreach ($match in [regex]::Matches($text, '\S+')) {
                if ($result.Count -ge $script:state.MaxCandidates) { break }
                $result.Add([pscustomobject]@{ Label = $match.Value; Value = $match.Value })
            }
        }
        if ($result.Count -ge $script:state.MaxCandidates) { break }
    }
    $result.ToArray()
}

function Test-LOManagementLine([string]$Line) {
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Line,[ref]$tokens,[ref]$errors)
    if ($errors.Count -or $null -eq $ast.EndBlock -or $ast.EndBlock.Statements.Count -ne 1) { return $false }
    $p = $ast.EndBlock.Statements[0]
    if ($p -isnot [System.Management.Automation.Language.PipelineAst] -or $p.PipelineElements.Count -ne 1) { return $false }
    $c = $p.PipelineElements[0]
    if ($c -isnot [System.Management.Automation.Language.CommandAst]) { return $false }
    $c.GetCommandName() -in @('last','lo','LastOutput\last')
}

function ConvertTo-LOLiteral([string]$Value) {
    if ($Value -match '^[a-zA-Z_./\\][a-zA-Z0-9_./\\:@%+=-]*$') { return $Value }
    if ($Value -match '[\x00-\x1f\x7f-\x9f]') { throw 'Control characters cannot be inserted.' }
    "'" + ($Value -replace "['\u2018\u2019\u201a\u201b]", '$&$&') + "'"
}

