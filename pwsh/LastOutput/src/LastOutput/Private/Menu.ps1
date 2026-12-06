function Test-LOMenuCancelKey([ConsoleKeyInfo]$Key) {
    return ($Key.Key -eq [ConsoleKey]::Escape -or
        ($Key.Key -eq [ConsoleKey]::O -and ($Key.Modifiers -band [ConsoleModifiers]::Alt) -and -not ($Key.Modifiers -band [ConsoleModifiers]::Control)) -or
        ($Key.Key -eq [ConsoleKey]::C -and ($Key.Modifiers -band [ConsoleModifiers]::Control)))
}

function Select-LOMenu {
    $items = $script:state.Items
    $selected = 0; $digits = ''; $esc = [char]27; $opened = $false
    try {
        if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected -or -not $Host.UI.SupportsVirtualTerminal) { return }
        # Alternate screen protects the existing command line and scrollback.
        [Console]::Write("$esc[?1049h$esc[?25l"); $opened = $true
        while ($true) {
            $width = [Math]::Max(12,[Console]::WindowWidth)
            $height = [Math]::Max(5,[Console]::WindowHeight)
            $cellWidth = [Math]::Min(36,[Math]::Max(12,$width-1))
            $cols = [Math]::Max(1,[int][Math]::Floor(($width-1)/$cellWidth))
            $pageRows = [Math]::Max(1,$height-4); $pageSize = $cols*$pageRows
            $first = [int][Math]::Floor($selected/$pageSize)*$pageSize
            $lastIndex = [Math]::Min($items.Count-1,$first+$pageSize-1)
            [Console]::Write("$esc[H$esc[2J")
            [Console]::WriteLine(('Last output: {0}/{1}  ({2})' -f ($selected+1),$items.Count,$script:state.Source))
            for ($r=$first; $r -le $lastIndex; $r+=$cols) {
                for ($c=0; $c -lt $cols -and ($r+$c) -le $lastIndex; $c++) {
                    $i=$r+$c; $label = '[{0}] {1}' -f ($i+1),(Remove-LOControl $items[$i].Label)
                    # Conservatively count non-ASCII UTF-16 units as double-width.
                    $display=''; $used=0
                    foreach ($ch in $label.ToCharArray()) {
                        $w=if ([int]$ch -gt 127) {2} else {1}
                        if ($used+$w -gt $cellWidth-2) { break }
                        $display += $ch; $used += $w
                    }
                    $display += ' ' * ($cellWidth-$used)
                    if ($i -eq $selected) { [Console]::Write("$esc[7m$display$esc[0m") } else { [Console]::Write($display) }
                }
                [Console]::WriteLine()
            }
            [Console]::WriteLine('Arrows/HJKL/Tab | Enter | Esc/Alt+O')
            [Console]::Write(('Number: {0} (Backspace to edit)' -f $digits))
            $k = [Console]::ReadKey($true)
            if (Test-LOMenuCancelKey $k) { return }
            if ($k.Key -eq 'Enter') {
                if ($digits.Length) {
                    $number=0
                    if (-not [int]::TryParse($digits,[ref]$number) -or $number -lt 1 -or $number -gt $items.Count) { continue }
                    $selected=$number-1
                }
                return $items[$selected].Value
            }
            if ($k.Key -eq 'Backspace') {
                if ($digits.Length) { $digits=$digits.Substring(0,$digits.Length-1) }
            } elseif ($k.KeyChar -match '^[0-9]$') {
                if ($digits.Length -lt 9) { $digits += $k.KeyChar }
            } else {
                $delta=0
                if ($k.Key -eq 'LeftArrow' -or $k.KeyChar -in @('h','H')) { $delta=-1 }
                elseif ($k.Key -eq 'RightArrow' -or $k.KeyChar -in @('l','L')) { $delta=1 }
                elseif ($k.Key -eq 'UpArrow' -or $k.KeyChar -in @('k','K')) { $delta=-$cols }
                elseif ($k.Key -eq 'DownArrow' -or $k.KeyChar -in @('j','J')) { $delta=$cols }
                elseif ($k.Key -eq 'Tab') { $delta=if ($k.Modifiers -band [ConsoleModifiers]::Shift) {-1} else {1} }
                if ($delta) { $digits=''; $selected=($selected+$delta+$items.Count*($cols+1)) % $items.Count }
            }
            if ($digits.Length) {
                $number=0
                if ([int]::TryParse($digits,[ref]$number) -and $number -ge 1 -and $number -le $items.Count) { $selected=$number-1 }
            }
        }
    } finally {
        if ($opened) { [Console]::Write("$esc[0m$esc[?25h$esc[?1049l") }
    }
}

