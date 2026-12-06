function Out-Default {
    [CmdletBinding()]
    param([switch]$Transcript, [Parameter(ValueFromPipeline=$true,Position=0)][psobject]$InputObject)
    begin {
        $wrapped = $ExecutionContext.InvokeCommand.GetCommand('Microsoft.PowerShell.Core\Out-Default', [System.Management.Automation.CommandTypes]::Cmdlet)
        $pipeline = { & $wrapped @PSBoundParameters }.GetSteppablePipeline($MyInvocation.CommandOrigin)
        $pipeline.Begin($PSCmdlet)
    }
    process {
        if (-not $Transcript) { try { Add-LOObject $InputObject } catch { } }
        $pipeline.Process($_)
    }
    end { $pipeline.End() }
}

# Only capture PowerShell success/error objects received by Out-Default.
# Linux PTYs are output streams, not readable console screen buffers.
function Complete-LOCapture {
    if (-not $script:state.Pending) { return }
    $script:state.Pending = $false
    if ($script:state.Preserve) { $script:state.Objects.Clear(); return }
    Clear-LOStore
    $raw = $script:state.Objects.ToArray()
    $script:state.Objects.Clear()
    if ($raw.Count -gt 0) {
        $script:state.Raw = $raw
        $script:state.Items = @(New-LOCandidates $raw)
        $script:state.Source = 'pipeline'
    }
    $script:state.Truncated = $script:state.Overflow -or $script:state.Items.Count -ge $script:state.MaxCandidates
}

# PSReadLine's standard host function uses the same public ReadLine overload.
# Finish capture before reading the next line, then arm capture after accepting it.
function Invoke-LOHostReadLine {
    [System.Diagnostics.DebuggerHidden()]
    param()
    $lastRunStatus = $?
    Microsoft.PowerShell.Core\Set-StrictMode -Off
    try { Complete-LOCapture } catch { Clear-LOStore }
    $line = [Microsoft.PowerShell.PSConsoleReadLine]::ReadLine($Host.Runspace,$ExecutionContext,$lastRunStatus)
    if (-not [string]::IsNullOrWhiteSpace($line)) {
        $script:state.Objects.Clear(); $script:state.Chars = 0; $script:state.Overflow = $false
        $script:state.Preserve = Test-LOManagementLine $line
        $script:state.Pending = $true
    }
    $line
}

