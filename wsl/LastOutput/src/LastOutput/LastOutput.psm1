#Requires -Version 7.2
# LastOutput 0.1.0 — WSL Linux PowerShell 7 output completion
param([bool]$TestMode = $false)
if (-not $IsLinux) { throw 'LastOutput 0.1.0 is the Linux/WSL edition.' }
foreach ($file in @('Store.ps1','Parser.ps1','Capture.ps1','Menu.ps1','KeyBindings.ps1')) {
    . (Join-Path $PSScriptRoot "Private/$file")
}

# Save the module-bound implementation before importing PSReadLine in Enable-LO.
# Its unique name cannot be overwritten by PSReadLine's exported host function.
$script:LOHostReadLineHook = ${function:Invoke-LOHostReadLine}

function Get-LOHostReadLineHook {
    $hook = $script:LOHostReadLineHook
    if ($hook -isnot [scriptblock] -or $hook.ToString() -notmatch 'Complete-LOCapture' -or
        $hook.ToString() -notmatch 'state\.Pending\s*=\s*\$true') {
        throw 'LastOutput private input hook is missing or invalid.'
    }
    $hook
}

function last {
    [CmdletBinding(DefaultParameterSetName='Index')]
    param(
        [Parameter(Position=0,ParameterSetName='Index')][ValidateNotNullOrEmpty()][int[]]$Index,
        [Parameter(Mandatory,ParameterSetName='List')][switch]$List,
        [Parameter(Mandatory,ParameterSetName='All')][switch]$All,
        [Parameter(Mandatory,ParameterSetName='Raw')][switch]$Raw,
        [Parameter(Mandatory,ParameterSetName='Clear')][switch]$Clear,
        [Parameter(Mandatory,ParameterSetName='Status')][switch]$Status
    )
    if ($Clear) { Clear-LOStore; return }
    if ($Status) {
        [pscustomobject]@{ Source=$script:state.Source; Count=$script:state.Items.Count; Truncated=$script:state.Truncated; Pending=$script:state.Pending }
        return
    }
    if ($Raw) { foreach ($value in $script:state.Raw) { $PSCmdlet.WriteObject($value, $false) }; return }
    if ($All) { foreach ($item in $script:state.Items) { $item.Value }; return }
    if ($List) {
        if ($script:state.Items.Count -eq 0) { Write-Host '(No captured output)'; return }
        for ($i=0; $i -lt $script:state.Items.Count; $i++) { Write-Host ('[{0}] {1}' -f ($i+1),$script:state.Items[$i].Label) }
        if ($script:state.Truncated) { Write-Host '(Capture limit reached)' }
        return
    }
    if (-not $PSBoundParameters.ContainsKey('Index')) {
        if ($script:state.Items.Count -eq 0) {
            $script:state.Preserve = $true
            throw 'No captured output. Run a command first.'
        }
        if ($script:state.Items.Count -eq 1) { return $script:state.Items[0].Value }
        try {
            $value = Select-LOMenu
            if ($null -eq $value) { throw 'LastOutput selection cancelled or menu unavailable.' }
        } catch {
            # This may be nested in another command (e.g. cd (lo)). Keep the
            # previous capture, including metadata, instead of treating our
            # own terminating error or alternate-screen redraw as new output.
            # Complete-LOCapture already discards pending objects when Preserve
            # is set; the next accepted command resets Preserve normally.
            $script:state.Preserve = $true
            throw
        }
        return $value
    }
    $resolved = [System.Collections.Generic.List[int]]::new()
    foreach ($n in $Index) {
        $pos = if ($n -lt 0) { $script:state.Items.Count + $n } else { $n - 1 }
        if ($n -eq 0 -or $pos -lt 0 -or $pos -ge $script:state.Items.Count) {
            $script:state.Preserve = $true
            throw "Candidate index $n is out of range (1..$($script:state.Items.Count))."
        }
        $resolved.Add($pos)
    }
    foreach ($pos in $resolved) { $script:state.Items[$pos].Value }
}

# Tests can import with -ArgumentList $true to exercise internals without interactive hooks.

if (-not $TestMode) {
    $ExecutionContext.SessionState.Module.OnRemove = { Disable-LO }
    Enable-LO
    if ($script:state.Active) {
        Set-Alias -Name lo -Value last -Scope Script
        Export-ModuleMember -Function last,Out-Default -Alias lo
    } else { Export-ModuleMember -Function @() }
} else { Export-ModuleMember -Function last }
