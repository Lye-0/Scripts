$script:state = @{
    Items = @(); Raw = @(); Source = 'none'; Truncated = $false
    Pending = $false; Preserve = $false; Start = $null
    Objects = [System.Collections.Generic.List[object]]::new()
    Chars = 0; Overflow = $false; Active = $false
    OriginalReadLine = $null; ReadLineHook = $null; OriginalCtrlX = $null
    MaxObjects = 2000; MaxCandidates = 5000; MaxChars = 524288; MaxRows = 250
}

function Clear-LOStore {
    $script:state.Items = @(); $script:state.Raw = @(); $script:state.Source = 'none'; $script:state.Truncated = $false
}

function Add-LOObject([object]$Value) {
    if (-not $script:state.Pending -or $script:state.Preserve -or $null -eq $Value) { return }
    if ($script:state.Objects.Count -ge $script:state.MaxObjects) { $script:state.Overflow = $true; return }
    if ($Value -is [string]) {
        $remaining = $script:state.MaxChars - $script:state.Chars
        if ($remaining -le 0) { $script:state.Overflow = $true; return }
        if ($Value.Length -gt $remaining) { $Value = $Value.Substring(0, $remaining); $script:state.Overflow = $true }
        $script:state.Chars += $Value.Length
    }
    $script:state.Objects.Add($Value)
}

# Preserve the actual PowerShell formatter and streaming behavior.
