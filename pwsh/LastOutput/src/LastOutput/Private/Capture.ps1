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

function Get-LOScreenStart {
    try {
        $ui = $Host.UI.RawUI
        $p = $ui.CursorPosition
        # Read a single cell as a capability probe. Never alter the console.
        $null = $ui.GetBufferContents([System.Management.Automation.Host.Rectangle]::new($p.X,$p.Y,$p.X,$p.Y))
        [pscustomobject]@{ X=$p.X; Y=$p.Y; Width=$ui.BufferSize.Width; Height=$ui.BufferSize.Height }
    } catch { }
}

function Get-LOScreenLines($Start) {
    if ($null -eq $Start -or $Start.X -ne 0) { return }
    try {
        $ui = $Host.UI.RawUI; $end = $ui.CursorPosition; $size = $ui.BufferSize
        # Current prompt has already been printed. Exclude its final row.
        # Avoid guessing when buffer size changes, scrolls backwards, or output is too large.
        $rows = $end.Y - $Start.Y
        if ($size.Width -ne $Start.Width -or $size.Height -ne $Start.Height -or $rows -le 0 -or $rows -gt $script:state.MaxRows -or $rows*$size.Width -gt 524288 -or $end.Y -ge ($size.Height - 1)) { return }
        $rect = [System.Management.Automation.Host.Rectangle]::new(0,$Start.Y,$size.Width-1,$end.Y-1)
        $cells = $ui.GetBufferContents($rect)
        for ($r=0; $r -lt $cells.GetLength(0); $r++) {
            $builder = [System.Text.StringBuilder]::new()
            for ($c=0; $c -lt $cells.GetLength(1); $c++) {
                $cell = $cells[$r,$c]
                if ($cell.BufferCellType -ne [System.Management.Automation.Host.BufferCellType]::Trailing) { [void]$builder.Append($cell.Character) }
            }
            $line = (Remove-LOControl ($builder.ToString())).TrimEnd()
            if ($line.Length) { $line }
        }
    } catch { }
}

function Complete-LOCapture {
    if (-not $script:state.Pending) { return }
    $script:state.Pending = $false
    if ($script:state.Preserve) { $script:state.Objects.Clear(); return }
    Clear-LOStore
    $raw = $script:state.Objects.ToArray()
    $script:state.Objects.Clear()
    $structured = @($raw | Where-Object { $_ -is [System.IO.FileSystemInfo] })
    $simple = @($raw | Where-Object { $_ -is [string] -or $_ -is [System.ValueType] })
    # Prefer object identity for files (spaces included). Prefer actual display for complex objects
    # and native console output if the Windows host exposes a readable screen buffer.
    $screen = @()
    if ($raw.Count -eq 0 -or ($structured.Count + $simple.Count -ne $raw.Count)) {
        $screen = @(Get-LOScreenLines $script:state.Start)
    }
    if ($raw.Count -eq 0 -and $screen.Count -gt 0) {
        $script:state.Raw = $screen; $script:state.Items = @(New-LOCandidates $screen); $script:state.Source = 'screen'
    } elseif ($raw.Count -gt 0) {
        $script:state.Raw = $raw
        if ($screen.Count -gt 0 -and $structured.Count -eq 0) {
            $script:state.Items = @(New-LOCandidates $screen); $script:state.Source = 'objects+screen'
        } else {
            $script:state.Items = @(New-LOCandidates $raw); $script:state.Source = 'pipeline'
        }
    }
    $script:state.Truncated = $script:state.Overflow -or $script:state.Items.Count -ge $script:state.MaxCandidates
}

# PSReadLine's standard host function uses the same public ReadLine overload.
# Finish capture before reading the next line, then arm capture after accepting it.
function PSConsoleHostReadLine {
    [System.Diagnostics.DebuggerHidden()]
    param()
    $lastRunStatus = $?
    Microsoft.PowerShell.Core\Set-StrictMode -Off
    try { Complete-LOCapture } catch { Clear-LOStore }
    $line = [Microsoft.PowerShell.PSConsoleReadLine]::ReadLine($Host.Runspace,$ExecutionContext,$lastRunStatus)
    if (-not [string]::IsNullOrWhiteSpace($line)) {
        $script:state.Objects.Clear(); $script:state.Chars = 0; $script:state.Overflow = $false
        $script:state.Preserve = Test-LOManagementLine $line
        $script:state.Start = Get-LOScreenStart
        $script:state.Pending = $true
    }
    $line
}

