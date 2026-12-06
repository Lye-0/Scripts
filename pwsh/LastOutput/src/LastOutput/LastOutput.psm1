#Requires -Version 7.2
# LastOutput 0.2.8 — Windows PowerShell 7 output completion
param([bool]$TestMode = $false)
if (-not $IsWindows) { throw 'LastOutput 0.2.8 is the Windows edition.' }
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

function Get-LOSelection {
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

# Keep argument selection in Get-LOSelection. The public function is deliberately
# a simple function: unknown option tokens can be forwarded to native commands
# without letting the advanced parameter binder consume them as our options.
function last {
    $arguments = @($args)
    $selection = @{}
    $offset = 0
    $management = $false
    try {
        if ($arguments.Count -gt 0) {
            $first = $arguments[0]
            if ($first -is [string] -and $first -in @('-List','-Raw','-Status','-Clear')) {
                $management = $true
                if ($arguments.Count -ne 1) { throw "$first does not accept a command or additional arguments." }
                $selection[$first.Substring(1)] = $true
                $offset = 1
            } elseif ($first -is [string] -and $first -eq '-All') {
                $selection.All = $true
                $offset = 1
            } elseif ($first -is [string] -and $first -eq '-Pick') {
                $offset = 1
            } elseif ($first -is [string] -and $first -eq '-Index') {
                if ($arguments.Count -lt 2) { throw '-Index requires at least one index.' }
                $selection.Index = [int[]]$arguments[1]
                if ($selection.Index.Count -eq 0) { throw '-Index requires at least one index.' }
                $offset = 2
            } elseif ($first -is [array] -or $first -is [ValueType] -or
                      ($first -is [string] -and $first -match '^[+-]?\d+$')) {
                $indices = [System.Collections.Generic.List[int]]::new()
                foreach ($n in @($first)) {
                    $number = 0
                    if ($null -eq $n -or -not [int]::TryParse([string]$n, [ref]$number)) {
                        throw "Invalid candidate index: $n"
                    }
                    $indices.Add($number)
                }
                if ($indices.Count -eq 0) { throw 'At least one candidate index is required.' }
                $selection.Index = $indices.ToArray()
                $offset = 1
            } elseif ($first -isnot [string] -or [string]::IsNullOrWhiteSpace($first) -or $first.StartsWith('-')) {
                throw "Invalid LastOutput argument: $first"
            }
        }
        if ($offset -eq $arguments.Count) {
            # Stream raw objects directly: do not accidentally enumerate a raw array.
            Get-LOSelection @selection
            return
        }
        $command = $arguments[$offset]
        if ($management -or $command -isnot [string] -or [string]::IsNullOrWhiteSpace($command) -or $command.StartsWith('-')) {
            throw 'Specify a command name after the selection.'
        }
        # Resolve every candidate before invoking anything. Never execute a
        # command after empty selection, invalid index, or menu cancellation.
        $selectedValues = @(Get-LOSelection @selection)
        if ($selectedValues.Count -eq 0) { throw 'No captured output. Run a command first.' }
        $commandArgs = @()
        for ($i = $offset + 1; $i -lt $arguments.Count; $i++) {
            $commandArgs += ,$arguments[$i]
        }
    } catch {
        $script:state.Preserve = $true
        throw
    }
    # The call operator invokes a command directly. Values are arguments, not
    # PowerShell source. No eval, extra shell, or input hook is required.
    & $command @commandArgs @selectedValues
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
