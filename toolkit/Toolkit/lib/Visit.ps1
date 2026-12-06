# =====================================================================
#  Visit.ps1 - 3.8.0. One visit report, one "since last time" page, a
#  tech handoff page and the never-touch pack.
#  Built-in Windows tools only. ASCII on purpose. (3.8.0 removed the
#  checkup reminder, the low-resource playbook, the copy-reports-to-stick
#  step and the boot-time trend column.)
#  These helpers reuse existing session logs, snapshots, HTML chrome,
#  never-touch parsing, undo, and report-copy functions. They do not
#  invent a second log or a second protection list.
# =====================================================================


$global:TK.LowRamMaxGB = 8.0

# ---------------------------------------------------------------------
#  Visit log (session folder: visit.json). Only records what happened.
# ---------------------------------------------------------------------
function Get-VisitLogPath([string]$Dir = '') {
    if (-not $Dir) { try { $Dir = [string]$global:TK.Session } catch { $Dir = '' } }
    if (-not $Dir) { return '' }
    return (Join-Path $Dir 'visit.json')
}

function New-VisitLog([string]$Kind = '') {
    return [pscustomobject]@{
        Kind       = [string]$Kind
        StartedAt  = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        Offered    = @()
        Ticked     = @()
        Skipped    = @()
        Applied    = @()
        Undone     = @()
        Notes      = @()
    }
}

function Get-VisitLog([string]$Dir = '') {
    $p = Get-VisitLogPath $Dir
    if (-not $p -or -not (Test-Path -LiteralPath $p -PathType Leaf -ErrorAction SilentlyContinue)) { return $null }
    try { return (Read-Json $p) } catch { return $null }
}

function Save-VisitLog($Log, [string]$Dir = '') {
    $p = Get-VisitLogPath $Dir
    if (-not $p -or -not $Log) { return $null }
    $parent = Split-Path -Parent $p
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force -ErrorAction SilentlyContinue | Out-Null
    }
    Save-Json $Log $p
    return $p
}

function Ensure-VisitLog([string]$Kind = '', [string]$Dir = '') {
    $log = Get-VisitLog $Dir
    if ($log) {
        if ($Kind -and -not $log.Kind) { $log.Kind = [string]$Kind }
        return $log
    }
    return (New-VisitLog $Kind)
}

function Add-VisitLogChoices {
    param(
        [string]$Kind = '',
        $Offered = @(),
        $Ticked = @(),
        [string]$Dir = ''
    )
    $log = Ensure-VisitLog $Kind $Dir
    $off = @($Offered | ForEach-Object { [string]$_ } | Where-Object { $_ } | Select-Object -Unique)
    $tic = @($Ticked | ForEach-Object { [string]$_ } | Where-Object { $_ } | Select-Object -Unique)
    $skip = @($off | Where-Object { $tic -notcontains $_ })
    $log.Offered = @(@($log.Offered) + $off | Select-Object -Unique)
    $log.Ticked  = @(@($log.Ticked) + $tic | Select-Object -Unique)
    $log.Skipped = @(@($log.Skipped) + $skip | Select-Object -Unique)
    [void](Save-VisitLog $log $Dir)
    return $log
}

function Add-VisitLogUndone([string]$What, [string]$Dir = '') {
    if (-not $What) { return }
    $log = Ensure-VisitLog 'undo' $Dir
    $log.Undone = @(@($log.Undone) + @([string]$What))
    [void](Save-VisitLog $log $Dir)
    return $log
}

# ---------------------------------------------------------------------
#  Visit receipt. Extends the fix-it sheet: same HTML chrome, same
#  actions log, plus skipped and undone when the session recorded them.
#  Claims only what the session log actually contains.
# ---------------------------------------------------------------------
function Test-VisitActionLooksProtected($Action) {
    if (-not $Action) { return $false }
    $what = ''; $title = ''
    try { $what = [string]$Action.What } catch { }
    if (-not $what) { try { $what = [string]$Action.Title } catch { } }
    if (-not $what) { $what = [string]$Action }
    if (Get-Command Test-IsProtectedSuggestion -ErrorAction SilentlyContinue) {
        try { if (Test-IsProtectedSuggestion $what '' $what) { return $true } } catch { }
    }
    if (Get-Command Test-IsProtectedPath -ErrorAction SilentlyContinue) {
        try { if (Test-IsProtectedPath $what) { return $true } } catch { }
    }
    return $false
}

function Get-VisitReceiptModel {
    param(
        [string]$Dir = '',
        [string]$Kind = '',
        $Actions = $null,
        $Wrong = @(),
        $Before = $null,
        $After = $null
    )
    if (-not $Dir) { try { $Dir = [string]$global:TK.Session } catch { $Dir = '' } }
    $log = $null
    try { $log = Get-VisitLog $Dir } catch { $log = $null }
    if (-not $Kind) {
        if ($log -and $log.Kind) { $Kind = [string]$log.Kind } else { $Kind = 'visit' }
    }
    if ($null -eq $Actions) {
        try { $Actions = @(Get-Actions) } catch { $Actions = @() }
    }
    $applied = @()
    foreach ($a in @($Actions)) {
        $what = ''; $undo = ''
        try { $what = [string]$a.What } catch { }
        if (-not $what) { try { $what = [string]$a.Title } catch { } }
        if (-not $what) { $what = [string]$a }
        try { $undo = [string]$a.HowToUndo } catch { }
        $applied += [pscustomobject]@{ What = $what; HowToUndo = $undo }
    }
    $skipped = @()
    if ($log) { foreach ($s in @($log.Skipped)) { if ($s) { $skipped += [string]$s } } }
    $undone = @()
    if ($log) { foreach ($u in @($log.Undone)) { if ($u) { $undone += [string]$u } } }
    $hadProt = $false
    foreach ($a in @($Actions)) { if (Test-VisitActionLooksProtected $a) { $hadProt = $true; break } }
    $protLine = ''
    if (-not $hadProt) {
        $protLine = 'This toolkit refuses to change games, game saves, wallpaper and anything on this PC''s never-touch list, and no change recorded on this visit mentions one of them.'
    } else {
        $protLine = 'A recorded change mentioned a protected item. This page does not claim that protected items were left untouched.'
    }
    $oneLine = ''
    try { if (Get-Command Get-FixItOneLine -ErrorAction SilentlyContinue) { $oneLine = [string](Get-FixItOneLine $Before $After) } } catch { }
    if ($oneLine -match '(?i)comparison was not available') { $oneLine = '' }
    $checked = Get-VisitCheckedSummary $After $Dir
    return [pscustomobject]@{
        Kind            = $Kind
        Dir             = $Dir
        Wrong           = @($Wrong | Where-Object { $_ })
        Applied         = @($applied)
        Skipped         = @($skipped)
        Undone          = @($undone)
        ProtectedLine   = $protLine
        ProtectedTouched= $hadProt
        OneLine         = $oneLine
        Logged          = [bool]$log
        Checked         = $checked
    }
}

# 3.8.0: "What we checked" for the one visit report. Uses the snapshot the
# caller has, else this visit's check.json. Only Attention and Look items
# are listed by name; the rest are counted. Read-only.
function Get-VisitCheckedSummary($Snap = $null, [string]$Dir = '') {
    # Same honest grouping as the Simple tab (Get-SimpleCheckupSplit): harmless
    # items count as Fine, only real problems are listed by name.
    $r = [pscustomobject]@{ Have = $false; Needs = @(); Total = 0; FineCount = 0; TakenAt = ''; Verdict = '' }
    if (-not $Snap -and $Dir) {
        $cj = Join-Path $Dir 'check.json'
        try { if (Test-Path -LiteralPath $cj -PathType Leaf) { $Snap = Read-Json $cj } } catch { $Snap = $null }
    }
    if (-not $Snap) { return $r }
    $cards = @()
    try { if (Get-Command ConvertTo-CheckupCardList -ErrorAction SilentlyContinue) { $cards = @(ConvertTo-CheckupCardList $Snap) } } catch { $cards = @() }
    if ($cards.Count -lt 1) { return $r }
    $split = $null
    try { $split = Get-SimpleCheckupSplit $cards } catch { $split = $null }
    if (-not $split) {
        $split = [pscustomobject]@{ Fix = @($cards | Where-Object { $_.Level -eq 'Attention' }); Look = @($cards | Where-Object { $_.Level -eq 'Look' }); Fine = @($cards | Where-Object { $_.Level -ne 'Attention' -and $_.Level -ne 'Look' }); Verdict = '' }
    }
    $needs = @()
    foreach ($grp in @(@{ L = 'Needs fixing'; I = @($split.Fix) }, @{ L = 'Worth a look'; I = @($split.Look) })) {
        foreach ($c in @($grp.I)) {
            if (-not $c) { continue }
            $title = ''; $text = ''
            try { $title = [string](Get-SimpleCardTitle $c) } catch { try { $title = [string]$c.Title } catch { } }
            try { $text = [string](Get-SimpleCardBodyText $c) } catch { try { $text = [string]$c.Text } catch { } }
            if ($text.Length -gt 220) { $text = $text.Substring(0, 217) + '...' }
            $needs += [pscustomobject]@{ Title = $title; Level = [string]$grp.L; Text = $text }
        }
    }
    $r.Have = $true
    $r.Needs = @($needs)
    $r.Total = $cards.Count
    $r.FineCount = @($split.Fine).Count
    try { $r.Verdict = [string]$split.Verdict } catch { }
    try { if ($Snap.TakenAt) { $r.TakenAt = [string]$Snap.TakenAt } } catch { }
    return $r
}

function New-VisitReceiptHtml {
    param($Model, [string]$Title = '', [string]$Pc = '', [string]$When = '')
    if (-not $Model) { return '' }
    if (-not $Title) { $Title = 'Visit report' }
    if (-not $When) { $When = Get-Date -Format 'yyyy-MM-dd HH:mm:ss' }
    $b = New-Object Text.StringBuilder
    [void]$b.Append('<h1>' + (ConvertTo-HtmlText $Title) + '</h1>')
    $sub = @()
    if ($Pc) { $sub += $Pc }
    if ($When) { $sub += $When }
    if ($sub.Count -gt 0) { [void]$b.Append('<p class="sub">' + (($sub | ForEach-Object { ConvertTo-HtmlText ([string]$_) }) -join ' &middot; ') + '</p>') }
    # 3.9.0: summary strip at the top (presentation only; counts come from the same model).
    $sumTiles = @()
    try { if ($Model.Checked -and $Model.Checked.Have) { $sumTiles += ,@([string]$Model.Checked.Total, 'checks run') } } catch { }
    $sumTiles += ,@([string]@(@($Model.Applied) | Where-Object { $null -ne $_ }).Count, 'changes made')
    if ($Model.Logged) { $sumTiles += ,@([string]@(@($Model.Skipped) | Where-Object { $null -ne $_ }).Count, 'offered but skipped') }
    $sumTiles += ,@([string]@(@($Model.Undone) | Where-Object { $null -ne $_ }).Count, 'undone')
    [void]$b.Append('<div class="sum">')
    foreach ($t in $sumTiles) { [void]$b.Append('<div><b>' + (ConvertTo-HtmlText $t[0]) + '</b><span>' + (ConvertTo-HtmlText $t[1]) + '</span></div>') }
    [void]$b.Append('</div>')
    [void]$b.Append('<p class="note">One page for this visit: what was checked, what was changed, what was skipped or undone. It only lists what this toolkit recorded.</p>')

    $ck = $Model.Checked
    if ($ck -and $ck.Have) {
        [void]$b.Append('<h2>What was checked</h2>')
        $needs = @($ck.Needs)
        if ($needs.Count -eq 0) { [void]$b.Append('<p>' + (ConvertTo-HtmlText ([string]$ck.Total + ' checks were run. None needed attention.')) + '</p>') }
        else {
            [void]$b.Append('<p>' + (ConvertTo-HtmlText ([string]$ck.Total + ' checks were run. ' + [string]$needs.Count + ' worth a look, ' + [string]$ck.FineCount + ' looked fine.')) + '</p>')
            $rows = @()
            foreach ($n in $needs) { $rows += ,@([string]$n.Title, [string]$n.Level, [string]$n.Text) }
            [void]$b.Append((Get-HtmlTable @('Check', 'Result', 'What Windows reported') $rows))
        }
    }

    [void]$b.Append('<h2>What was wrong</h2>')
    $wrong = @($Model.Wrong)
    if ($wrong.Count -lt 1) { [void]$b.Append('<p>No separate problem list was recorded for this visit. The changes below are what this toolkit applied after you confirmed.</p>') }
    else {
        [void]$b.Append('<ul>')
        foreach ($w in $wrong) { [void]$b.Append('<li>' + (ConvertTo-HtmlText ([string]$w)) + '</li>') }
        [void]$b.Append('</ul>')
    }

    if ($Model.OneLine) {
        [void]$b.Append('<h2>Before and after</h2><p>' + (ConvertTo-HtmlText $Model.OneLine) + '</p>')
    }

    [void]$b.Append('<h2>What was changed</h2>')
    $applied = @($Model.Applied)
    if ($applied.Count -eq 0) { [void]$b.Append('<p>No changes were recorded.</p>') }
    else {
        $rows = @()
        foreach ($a in $applied) {
            $undo = [string]$a.HowToUndo
            if (-not $undo) { $undo = 'Use Undo in the toolkit if this change was recorded, or the official Settings page.' }
            $rows += ,@([string]$a.What, $undo)
        }
        [void]$b.Append((Get-HtmlTable @('Change', 'How it can be undone') $rows))
    }

    [void]$b.Append('<h2>What was skipped</h2>')
    $skipped = @($Model.Skipped)
    if (-not $Model.Logged) { [void]$b.Append('<p>No skipped items were recorded for this visit.</p>') }
    elseif ($skipped.Count -eq 0) { [void]$b.Append('<p>Nothing that was offered was left unticked.</p>') }
    else {
        [void]$b.Append('<ul>')
        foreach ($s in $skipped) { [void]$b.Append('<li>' + (ConvertTo-HtmlText $s) + '</li>') }
        [void]$b.Append('</ul>')
    }

    [void]$b.Append('<h2>What was undone</h2>')
    $undone = @($Model.Undone)
    if ($undone.Count -eq 0) { [void]$b.Append('<p>No undo was recorded for this visit.</p>') }
    else {
        [void]$b.Append('<ul>')
        foreach ($u in $undone) { [void]$b.Append('<li>' + (ConvertTo-HtmlText $u) + '</li>') }
        [void]$b.Append('</ul>')
    }

    [void]$b.Append('<h2>What was not touched</h2>')
    [void]$b.Append('<p>' + (ConvertTo-HtmlText $Model.ProtectedLine) + '</p>')
    $pageTitle = 'Visit report'
    if ($Pc) { $pageTitle = 'Visit report: ' + $Pc }
    return (Get-HtmlPage $pageTitle $b.ToString())
}

# 3.8.0: one visit report per visit folder. Older folders may still have
# visit-receipt.html or fix-it.html; Find-VisitReportPath reads those too.
function Get-VisitReportFileName { return 'visit-report.html' }
function Find-VisitReportPath([string]$Dir = '') {
    if (-not $Dir) { try { $Dir = [string]$global:TK.Session } catch { $Dir = '' } }
    if (-not $Dir) { return '' }
    foreach ($leaf in @((Get-VisitReportFileName), 'visit-receipt.html', 'fix-it.html')) {
        $p = Join-Path $Dir $leaf
        if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
    }
    return ''
}

function Save-VisitReceipt {
    param(
        [string]$Dir = '',
        [string]$Kind = '',
        $Actions = $null,
        $Wrong = @(),
        $Before = $null,
        $After = $null,
        [string]$Title = ''
    )
    if (-not $Dir) { try { $Dir = [string]$global:TK.Session } catch { $Dir = '' } }
    if (-not $Dir) { return $null }
    New-Item -ItemType Directory -Path $Dir -Force -ErrorAction SilentlyContinue | Out-Null
    $model = Get-VisitReceiptModel -Dir $Dir -Kind $Kind -Actions $Actions -Wrong $Wrong -Before $Before -After $After
    $pc = ''
    try { if ($After -and $After.ComputerName) { $pc = [string]$After.ComputerName } } catch { }
    if (-not $pc) { try { $pc = [string]$env:COMPUTERNAME } catch { } }
    $when = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    try { if ($After -and $After.TakenAt) { $when = [string]$After.TakenAt } } catch { }
    if (-not $Title) {
        $Title = switch ([string]$Kind) {
            'gaming'    { 'Visit report: gaming fixes' }
            'uninstall' { 'Visit report: apps you uninstalled' }
            'simple'    { 'Visit report: fixes' }
            'cleanup'   { 'Visit report: cleanup' }
            default     { 'Visit report' }
        }
    }
    $html = New-VisitReceiptHtml -Model $model -Title $Title -Pc $pc -When $when
    $out = Join-Path $Dir (Get-VisitReportFileName)
    $html | Out-File -FilePath $out -Encoding utf8
    if (Get-Command Remove-FixItClutter -ErrorAction SilentlyContinue) { Remove-FixItClutter $Dir }
    if (Get-Command Write-JobLog -ErrorAction SilentlyContinue) { Write-JobLog 'Visit report saved' }
    return $out
}

# ---------------------------------------------------------------------
#  Health trend from Reports already on this PC (read-only).
#  Reuses Get-SavedCheckItems. Does not re-read the Windows boot log.
# ---------------------------------------------------------------------
function Get-HealthTrendFree($Snap) {
    if (-not $Snap) { return $null }
    $sys = ''
    try { if ($Snap.SystemDrive) { $sys = [string]$Snap.SystemDrive } } catch { }
    $d = $null
    if ($sys) { $d = @($Snap.Disks | Where-Object { $_ -and ([string]$_.Drive -eq $sys) }) | Select-Object -First 1 }
    if (-not $d) { $d = @($Snap.Disks | Select-Object -First 1) }
    if (-not $d) { return $null }
    return [pscustomobject]@{ Drive = [string]$d.Drive; FreeBytes = [double]$d.FreeBytes; FreePct = $(if ($null -ne $d.PSObject.Properties['FreePct']) { $d.FreePct } else { $null }); SizeBytes = $(if ($null -ne $d.PSObject.Properties['SizeBytes']) { $d.SizeBytes } else { $null }) }
}

function Get-HealthTrendBattery($Snap) {
    $bat = $null
    if ($Snap -and $Snap.PSObject.Properties['Battery'] -and $Snap.Battery) { $bat = $Snap.Battery }
    elseif ($Snap -and $Snap.PSObject.Properties['SleepPower'] -and $Snap.SleepPower -and $Snap.SleepPower.PSObject.Properties['Battery']) { $bat = $Snap.SleepPower.Battery }
    if (-not $bat -or -not $bat.Present) { return $null }
    $list = @($bat.Batteries | Where-Object { $_ })
    if ($list.Count -lt 1) { return $null }
    $b = $list[0]
    return [pscustomobject]@{
        Present       = $true
        FullChargemWh = $(if ($null -ne $b.PSObject.Properties['FullChargemWh']) { $b.FullChargemWh } else { $null })
        DesignmWh     = $(if ($null -ne $b.PSObject.Properties['DesignmWh']) { $b.DesignmWh } else { $null })
        HealthPct     = $(if ($null -ne $b.PSObject.Properties['HealthPct']) { $b.HealthPct } else { $null })
    }
}

function Get-HealthTrendPoint($Snap, [string]$TakenAt = '', [string]$Source = '') {
    $free = Get-HealthTrendFree $Snap
    $bat  = Get-HealthTrendBattery $Snap
    $at = $TakenAt
    if (-not $at -and $Snap -and $Snap.PSObject.Properties['TakenAt']) { $at = [string]$Snap.TakenAt }
    return [pscustomobject]@{
        TakenAt  = $at
        Source   = $Source
        Free     = $free
        Battery  = $bat
    }
}

function Get-HealthTrendFromReports([string]$ReportsDir, [string]$ComputerName) {
    if (-not $ReportsDir) { try { $ReportsDir = [string]$global:TK.Reports } catch { $ReportsDir = '' } }
    if (-not $ComputerName) { try { $ComputerName = [string]$env:COMPUTERNAME } catch { $ComputerName = '' } }
    $items = @()
    if (Get-Command Get-SavedCheckItems -ErrorAction SilentlyContinue) {
        $items = @(Get-SavedCheckItems $ReportsDir $ComputerName | Where-Object { $_.Snapshot })
    }
    # One row per report folder: prefer check.json, else after.json, else before.json.
    $byDir = @{}
    $order = @{ 'check.json' = 0; 'after.json' = 1; 'before.json' = 2 }
    foreach ($it in $items) {
        $key = [string]$it.Dir
        $rank = 9
        if ($order.ContainsKey([string]$it.Kind)) { $rank = $order[[string]$it.Kind] }
        if (-not $byDir.ContainsKey($key) -or $rank -lt $byDir[$key].Rank) {
            $byDir[$key] = @{ Item = $it; Rank = $rank }
        }
    }
    $points = @()
    foreach ($k in @($byDir.Keys)) {
        $it = $byDir[$k].Item
        $points += (Get-HealthTrendPoint $it.Snapshot ([string]$it.TakenAt) ([string]$it.Kind))
    }
    $sorted = @($points | Sort-Object {
        if ($_.TakenAt) { [string]$_.TakenAt } else { '0000' }
    })
    $anyBat = @($sorted | Where-Object { $_.Battery -and $_.Battery.Present }).Count -gt 0
    return [pscustomobject]@{
        Points       = @($sorted)
        IncludeBattery = $anyBat
        ReportsDir   = $ReportsDir
        ComputerName = $ComputerName
    }
}

function Get-HealthTrendFreeText($P) {
    $free = 'not read'
    if ($P -and $P.Free -and $null -ne $P.Free.FreeBytes) {
        $free = (Format-Bytes ([double]$P.Free.FreeBytes))
        if ($null -ne $P.Free.FreePct) { $free = $free + ' (' + [string]$P.Free.FreePct + '%)' }
    }
    return $free
}

function Get-HealthTrendBatteryText($P) {
    $bat = 'not read'
    if ($P -and $P.Battery -and $P.Battery.Present) {
        if ($null -ne $P.Battery.HealthPct) { $bat = ([string]$P.Battery.HealthPct + '% of design') }
        elseif ($null -ne $P.Battery.FullChargemWh) { $bat = ([string][int]$P.Battery.FullChargemWh + ' mWh') }
    } elseif ($P -and $null -eq $P.Battery) { $bat = 'no battery' }
    return $bat
}

# 3.8.0: free space and battery only (the boot-time column was cut: most
# saved checks had no boot data, so every row said "not read").
function Format-HealthTrendText($Trend) {
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('Since last time: saved checks on this PC (read-only).')
    if (-not $Trend -or @($Trend.Points).Count -lt 1) {
        [void]$lines.Add('No saved checks were found on this PC.')
        return ($lines -join [Environment]::NewLine)
    }
    $hdr = 'Date                  Free space'
    if ($Trend.IncludeBattery) { $hdr = $hdr + '          Battery' }
    [void]$lines.Add($hdr)
    foreach ($p in @($Trend.Points)) {
        $when = [string]$p.TakenAt
        if (-not $when) { $when = '(date not read)' }
        $row = ($when.PadRight(20) + '  ' + (Get-HealthTrendFreeText $p).PadRight(18))
        if ($Trend.IncludeBattery) { $row = $row + '  ' + (Get-HealthTrendBatteryText $p) }
        [void]$lines.Add($row.TrimEnd())
    }
    return ($lines -join [Environment]::NewLine)
}

function ConvertTo-HealthTrendTableHtml($Trend) {
    if (-not $Trend -or @($Trend.Points).Count -lt 1) { return '<p>No saved checks were found on this PC.</p>' }
    $headers = @('Date', 'Free space')
    if ($Trend.IncludeBattery) { $headers += 'Battery' }
    $rows = @()
    foreach ($p in @($Trend.Points)) {
        $when = [string]$p.TakenAt; if (-not $when) { $when = '(date not read)' }
        $row = @($when, (Get-HealthTrendFreeText $p))
        if ($Trend.IncludeBattery) { $row += (Get-HealthTrendBatteryText $p) }
        $rows += ,$row
    }
    return (Get-HtmlTable $headers $rows)
}

# 3.8.0: ONE "since last time" page = what changed since the previous
# check (the existing two-check comparison) + the saved-check list.
function ConvertTo-SinceLastTimeHtml($Trend, $Previous = $null, $Current = $null) {
    $b = New-Object Text.StringBuilder
    [void]$b.Append('<h1>Since last time</h1>')
    [void]$b.Append('<p class="note">Read-only, from checks already saved on this PC. This is not a score.</p>')
    [void]$b.Append('<h2>What changed since the last check</h2>')
    $done = $false
    if ($Previous -and $Current -and (Get-Command Get-TwoCheckPlain -ErrorAction SilentlyContinue) -and (Get-Command ConvertTo-TwoCheckHtml -ErrorAction SilentlyContinue)) {
        try {
            $diffPc = ($Previous.PSObject.Properties['ComputerName'] -and $Current.PSObject.Properties['ComputerName'] -and [string]$Previous.ComputerName -and [string]$Current.ComputerName -and [string]$Previous.ComputerName -ne [string]$Current.ComputerName)
            if ($diffPc) { [void]$b.Append('<p>The earlier check belongs to a different PC, so it was not compared.</p>') }
            else {
                $plain = Get-TwoCheckPlain $Previous $Current
                $sec = @()
                if (Get-Command Get-ShareSecrets -ErrorAction SilentlyContinue) { try { $sec = @(Get-ShareSecrets 0) } catch { $sec = @() } }
                [void]$b.Append((ConvertTo-TwoCheckHtml $plain $sec))
            }
            $done = $true
        } catch { $done = $false }
    }
    if (-not $done) { [void]$b.Append('<p>There is no earlier check on this PC to compare with yet. Run Check my PC again on a later visit.</p>') }
    [void]$b.Append('<h2>Saved checks on this PC</h2>')
    [void]$b.Append((ConvertTo-HealthTrendTableHtml $Trend))
    return (Get-HtmlPage 'Since last time' $b.ToString())
}

function ConvertTo-HealthTrendHtml($Trend) { return (ConvertTo-SinceLastTimeHtml $Trend) }

function Save-SinceLastTimeReport([string]$Dir = '', $Current = $null) {
    if (-not $Dir) { try { $Dir = [string]$global:TK.Session } catch { $Dir = '' } }
    if (-not $Dir) { try { $Dir = [string]$global:TK.Reports } catch { $Dir = '' } }
    if (-not $Dir) { return $null }
    New-Item -ItemType Directory -Path $Dir -Force -ErrorAction SilentlyContinue | Out-Null
    $trend = Get-HealthTrendFromReports
    $prev = $null
    if ($Current -and (Get-Command Get-CompareWithLastResult -ErrorAction SilentlyContinue)) {
        try {
            $cn = ''
            try { $cn = [string]$Current.ComputerName } catch { }
            if (-not $cn) { $cn = [string]$env:COMPUTERNAME }
            $ex = ''
            try { if ($global:TK.Session) { $ex = [string]$global:TK.Session } } catch { }
            $plan = Get-CompareWithLastResult $Current ([string]$global:TK.Reports) $cn $ex
            if ($plan -and $plan.Ok -and $plan.Previous) { $prev = $plan.Previous.Snapshot }
        } catch { $prev = $null }
    }
    if (-not $prev -and -not $Current -and $trend -and @($trend.Points).Count -lt 1) { return $null }
    $html = ConvertTo-SinceLastTimeHtml $trend $prev $Current
    $out = Join-Path $Dir 'since-last-time.html'
    $html | Out-File -FilePath $out -Encoding utf8
    return $out
}

function Save-HealthTrendReport([string]$Dir = '') { return (Save-SinceLastTimeReport $Dir) }

# ---------------------------------------------------------------------
#  3.8.0: tech handoff page (replaces the low-RAM / small-SSD playbook).
#  One page for the technician: this PC in short, what needs attention,
#  what changed on this visit, what to tell the customer and what to watch.
#  Read-only; built only from the snapshot, the session log and the cards.
# ---------------------------------------------------------------------
function Get-TechHandoffModel($Snap, [string]$Dir = '') {
    if (-not $Dir) { try { $Dir = [string]$global:TK.Session } catch { $Dir = '' } }
    if (-not $Snap -and $Dir) {
        $cj = Join-Path $Dir 'check.json'
        try { if (Test-Path -LiteralPath $cj -PathType Leaf) { $Snap = Read-Json $cj } } catch { }
    }
    $pc = New-Object System.Collections.ArrayList
    if ($Snap) {
        try { if ($Snap.Model) { [void]$pc.Add('Model: ' + [string]$Snap.Model) } } catch { }
        try { if ($Snap.Windows) { [void]$pc.Add('Windows: ' + [string]$Snap.Windows) } elseif ($Snap.OS) { [void]$pc.Add('Windows: ' + [string]$Snap.OS) } } catch { }
        try { if ($Snap.Cpu -and $Snap.Cpu.Name) { [void]$pc.Add('Processor: ' + [string]$Snap.Cpu.Name) } } catch { }
        try { if ($Snap.Ram -and $null -ne $Snap.Ram.TotalGB) { [void]$pc.Add('Memory: ' + [string]$Snap.Ram.TotalGB + ' GB') } } catch { }
        try {
            foreach ($d in @($Snap.Disks)) {
                if (-not $d) { continue }
                [void]$pc.Add('Drive ' + [string]$d.Drive + ': ' + (Format-Bytes ([double]$d.FreeBytes)) + ' free of ' + (Format-Bytes ([double]$d.SizeBytes)) + $(if ($d.MediaType) { ' (' + [string]$d.MediaType + ')' } else { '' }))
            }
        } catch { }
        try {
            $bat = Get-HealthTrendBattery $Snap
            if ($bat -and $null -ne $bat.HealthPct) { [void]$pc.Add('Battery: holds ' + [string]$bat.HealthPct + '% of its original charge') }
        } catch { }
        try {
            $up = $null
            if ($Snap.PSObject.Properties['Upgrade'] -and $Snap.Upgrade) { $up = $Snap.Upgrade }
            if ($up) {
                if ($null -ne $up.SlotsTotal -and $null -ne $up.SlotsUsed) { [void]$pc.Add('Memory slots: ' + [string]$up.SlotsUsed + ' of ' + [string]$up.SlotsTotal + ' used' + $(if ($up.MaxGB) { ', Windows reports up to ' + [string]$up.MaxGB + ' GB' } else { '' })) }
                if ($up.Board) { [void]$pc.Add('Board: ' + [string]$up.Board) }
                if ($up.Bios) { [void]$pc.Add('BIOS: ' + [string]$up.Bios) }
            }
        } catch { }
    }
    $checked = Get-VisitCheckedSummary $Snap $Dir
    $applied = @()
    try { foreach ($a in @(Get-Actions)) { $w = ''; try { $w = [string]$a.What } catch { }; if ($w) { $applied += $w } } } catch { }
    $watch = New-Object System.Collections.ArrayList
    foreach ($n in @($checked.Needs)) {
        $t = [string]$n.Title
        if ($t -match '(?i)storage health|drive health|disk errors') { [void]$watch.Add('Drive: ' + [string]$n.Text + ' Back up the customer''s files first.') }
        elseif ($t -match '(?i)battery') { [void]$watch.Add('Battery: ' + [string]$n.Text) }
        elseif ($t -match '(?i)windows support') { [void]$watch.Add('Windows support: ' + [string]$n.Text) }
        elseif ($t -match '(?i)backup|file history') { [void]$watch.Add('Backups: ' + [string]$n.Text) }
        elseif ($t -match '(?i)disk space') { [void]$watch.Add('Space: ' + [string]$n.Text) }
        elseif ($t -match '(?i)memory|upgrade') { [void]$watch.Add('Upgrade: ' + [string]$n.Text) }
    }
    try {
        if ($Snap -and $Snap.Ram -and $null -ne $Snap.Ram.TotalGB -and [double]$Snap.Ram.TotalGB -le [double]$global:TK.LowRamMaxGB) {
            [void]$watch.Add('Only ' + [string]$Snap.Ram.TotalGB + ' GB of memory: more RAM (if the board allows it) or fewer startup apps is what actually helps.')
        }
    } catch { }
    $nt = ''
    try { $nt = Get-NeverTouchProblem } catch { }
    return [pscustomobject]@{
        Pc = @($pc); Checked = $checked; Applied = @($applied); Watch = @($watch)
        NeverTouchProblem = $nt; Version = [string]$global:TK.Version
        TakenAt = $(if ($Snap -and $Snap.TakenAt) { [string]$Snap.TakenAt } else { '' })
    }
}

function New-TechHandoffHtml($Model) {
    $b = New-Object Text.StringBuilder
    [void]$b.Append('<h1>Tech handoff</h1>')
    [void]$b.Append('<p class="note">For the technician. Read-only summary of this PC and this visit. Nothing on this page was applied by itself.</p>')
    [void]$b.Append('<h2>This PC</h2>')
    if (@($Model.Pc).Count -eq 0) { [void]$b.Append('<p>Run Check my PC first to fill this in.</p>') }
    else { [void]$b.Append('<ul>'); foreach ($l in @($Model.Pc)) { [void]$b.Append('<li>' + (ConvertTo-HtmlText ([string]$l)) + '</li>') }; [void]$b.Append('</ul>') }
    [void]$b.Append('<h2>Needs attention</h2>')
    $needs = @($Model.Checked.Needs)
    if (-not $Model.Checked.Have) { [void]$b.Append('<p>No check was saved on this visit yet.</p>') }
    elseif ($needs.Count -eq 0) { [void]$b.Append('<p>Nothing needed attention on the last check.</p>') }
    else {
        $rows = @(); foreach ($n in $needs) { $rows += ,@([string]$n.Title, [string]$n.Level, [string]$n.Text) }
        [void]$b.Append((Get-HtmlTable @('Check', 'Result', 'What Windows reported') $rows))
    }
    [void]$b.Append('<h2>Changed on this visit</h2>')
    if (@($Model.Applied).Count -eq 0) { [void]$b.Append('<p>No changes were recorded.</p>') }
    else { [void]$b.Append('<ul>'); foreach ($a in @($Model.Applied)) { [void]$b.Append('<li>' + (ConvertTo-HtmlText ([string]$a)) + '</li>') }; [void]$b.Append('</ul>') }
    [void]$b.Append('<h2>Tell the customer / watch next time</h2>')
    if (@($Model.Watch).Count -eq 0) { [void]$b.Append('<p>Nothing extra to watch.</p>') }
    else { [void]$b.Append('<ul>'); foreach ($w in @($Model.Watch)) { [void]$b.Append('<li>' + (ConvertTo-HtmlText ([string]$w)) + '</li>') }; [void]$b.Append('</ul>') }
    if ($Model.NeverTouchProblem) { [void]$b.Append('<h2>Never-touch file</h2><p>' + (ConvertTo-HtmlText ([string]$Model.NeverTouchProblem)) + '</p>') }
    [void]$b.Append('<p class="note">Toolkit ' + (ConvertTo-HtmlText ([string]$Model.Version)) + $(if ($Model.TakenAt) { ' &middot; check from ' + (ConvertTo-HtmlText ([string]$Model.TakenAt)) } else { '' }) + '</p>')
    return (Get-HtmlPage 'Tech handoff' $b.ToString())
}

function Save-TechHandoff($Snap = $null, [string]$Dir = '') {
    if (-not $Dir) { try { $Dir = [string]$global:TK.Session } catch { $Dir = '' } }
    if (-not $Dir) { return $null }
    New-Item -ItemType Directory -Path $Dir -Force -ErrorAction SilentlyContinue | Out-Null
    $m = Get-TechHandoffModel $Snap $Dir
    $out = Join-Path $Dir 'tech-handoff.html'
    (New-TechHandoffHtml $m) | Out-File -FilePath $out -Encoding utf8
    return $out
}

# ---------------------------------------------------------------------
#  Never-touch pack (3.8.0: .txt only, preview first, removable first)
# ---------------------------------------------------------------------
function Merge-NeverTouchText([string]$Existing, [string]$Incoming) {
    $existLines = @()
    if ($null -ne $Existing) { $existLines = @($Existing -split "`r?`n") }
    $seen = @{}
    foreach ($l in $existLines) {
        $t = ([string]$l).Trim()
        if ($t -and $t -notmatch '^\s*#') { $seen[$t.ToLowerInvariant()] = $true }
    }
    $out = New-Object System.Collections.ArrayList
    foreach ($l in $existLines) { [void]$out.Add([string]$l) }
    $added = 0
    foreach ($raw in @($Incoming -split "`r?`n")) {
        $line = [string]$raw
        $t = $line.Trim()
        if (-not $t) { continue }
        if ($t -match '^\s*#') { continue }
        if ($seen.ContainsKey($t.ToLowerInvariant())) { continue }
        $seen[$t.ToLowerInvariant()] = $true
        [void]$out.Add($line)
        $added++
    }
    $text = ($out -join "`r`n")
    if ($text -and $text -notmatch "`r`n$") { $text = $text + "`r`n" }
    return [pscustomobject]@{ Text = $text; Added = $added; Kept = $seen.Count }
}

# The lines a merge would add (preview). Nothing is written.
function Get-NeverTouchMergePreview([string]$Source, [string]$Destination) {
    $r = [pscustomobject]@{ Ok = $false; Lines = @(); Message = '' }
    if (-not $Source -or -not (Test-Path -LiteralPath $Source -PathType Leaf)) { $r.Message = 'No never-touch file was found to copy.'; return $r }
    if (-not $Destination -or $Destination -notmatch '(?i)\.txt$') { $r.Message = 'The never-touch list can only be merged into a never-touch.txt file.'; return $r }
    $incoming = ''
    try { $incoming = [IO.File]::ReadAllText($Source) } catch { $r.Message = 'The other never-touch file could not be read.'; return $r }
    $existing = ''
    if (Test-Path -LiteralPath $Destination -PathType Leaf) {
        try { $existing = [IO.File]::ReadAllText($Destination) } catch { $r.Message = 'This toolkit''s never-touch.txt could not be read, so nothing was merged.'; return $r }
    }
    $seen = @{}
    foreach ($l in @($existing -split "`r?`n")) { $t = ([string]$l).Trim(); if ($t -and $t -notmatch '^\s*#') { $seen[$t.ToLowerInvariant()] = $true } }
    $add = @()
    foreach ($raw in @($incoming -split "`r?`n")) {
        $t = ([string]$raw).Trim()
        if (-not $t -or $t -match '^\s*#') { continue }
        if ($seen.ContainsKey($t.ToLowerInvariant())) { continue }
        $seen[$t.ToLowerInvariant()] = $true
        $add += $t
    }
    $r.Ok = $true; $r.Lines = @($add)
    $r.Message = $(if ($add.Count -eq 0) { 'Nothing new to add. Every line is already in this toolkit''s never-touch.txt.' } else { (Format-Count ([int]$add.Count) 'new line') + ' would be added.' })
    return $r
}

function Merge-NeverTouchFile([string]$Source, [string]$Destination) {
    $r = [pscustomobject]@{ Ok = $false; Message = ''; Added = 0; Path = $Destination }
    if (-not $Source -or -not (Test-Path -LiteralPath $Source -PathType Leaf)) {
        $r.Message = 'No never-touch file was found to copy.'; return $r
    }
    if (-not $Destination) { $r.Message = 'No destination never-touch file was given.'; return $r }
    # 3.8.0: merge into a .txt file only. A never-touch.json is never rewritten
    # (plain lines inside JSON would break it and drop every protection).
    if ($Destination -notmatch '(?i)\.txt$') { $r.Message = 'The never-touch list can only be merged into a never-touch.txt file. Nothing was changed.'; return $r }
    $incoming = [IO.File]::ReadAllText($Source)
    $existing = ''
    if (Test-Path -LiteralPath $Destination -PathType Leaf) {
        $existing = [IO.File]::ReadAllText($Destination)
    } else {
        $parent = Split-Path -Parent $Destination
        if ($parent -and -not (Test-Path -LiteralPath $parent)) {
            New-Item -ItemType Directory -Path $parent -Force -ErrorAction SilentlyContinue | Out-Null
        }
    }
    $m = Merge-NeverTouchText $existing $incoming
    if ([int]$m.Added -gt 0) {
        # Write next to the file, then swap it in, so a failed write never leaves half a list.
        $tmp = $Destination + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
        try {
            [IO.File]::WriteAllText($tmp, $m.Text)
            if (Test-Path -LiteralPath $Destination -PathType Leaf) { [IO.File]::Copy($tmp, $Destination, $true) } else { [IO.File]::Move($tmp, $Destination) }
        } finally {
            if (Test-Path -LiteralPath $tmp) { try { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } catch { } }
        }
    }
    $r.Ok = $true; $r.Added = [int]$m.Added
    if ($m.Added -eq 0) { $r.Message = 'Nothing new was added. Existing lines were kept.' }
    else { $r.Message = ('Added ' + $m.Added + ' new lines from the other never-touch file. Existing lines were kept.') }
    return $r
}

function Get-NeverTouchPackSources([string]$CurrentRoot = '') {
    if (-not $CurrentRoot) { try { $CurrentRoot = [string]$global:TK.Root } catch { $CurrentRoot = '' } }
    $cur = ''
    if ($CurrentRoot) { $cur = [IO.Path]::GetFullPath($CurrentRoot).TrimEnd('\') }
    $found = New-Object System.Collections.ArrayList
    $drives = @()
    try { $drives = @(Get-CimInstance Win32_LogicalDisk -ErrorAction SilentlyContinue) } catch { $drives = @() }
    if ($drives.Count -eq 0) {
        try { $drives = @(Get-PSDrive -PSProvider FileSystem | ForEach-Object { [pscustomobject]@{ DeviceID = ($_.Root.TrimEnd('\')); DriveType = 3 } }) } catch { }
    }
    foreach ($d in $drives) {
        $root = ''
        try { $root = [string]$d.DeviceID } catch { }
        if ($root -and $root.Length -eq 2 -and $root[1] -eq ':') { $root = $root + '\' }
        if (-not $root) { continue }
        $full = ''
        try { $full = [IO.Path]::GetFullPath($root).TrimEnd('\') } catch { continue }
        if ($cur -and ($full -eq $cur)) { continue }
        $dt = 3
        try { $dt = [int]$d.DriveType } catch { $dt = 3 }
        # 3.8.0: never network shares (4) or CD/DVD (5); USB sticks (2) come first.
        if ($dt -eq 4 -or $dt -eq 5) { continue }
        $nt = Join-Path $full 'never-touch.txt'
        if (-not (Test-Path -LiteralPath $nt -PathType Leaf)) { continue }
        [void]$found.Add([pscustomobject]@{ Root = $full; Path = $nt; Removable = ($dt -eq 2) })
    }
    $rem = @($found | Where-Object { $_.Removable })
    $oth = @($found | Where-Object { -not $_.Removable })
    return @($rem + $oth)
}

function Copy-NeverTouchFromUsb([string]$Source, [string]$Destination, [switch]$Confirmed) {
    $r = [pscustomobject]@{ Ok = $false; Message = ''; Added = 0 }
    if (-not $Confirmed) { $r.Message = 'The never-touch list is only copied after you confirm.'; return $r }
    $m = Merge-NeverTouchFile $Source $Destination
    if ($m.Ok) {
        try { if (Get-Command Initialize-NeverTouchLists -ErrorAction SilentlyContinue) { [void](Initialize-NeverTouchLists) } } catch { }
        try { Add-Action 'Never-touch' $m.Message 'Nothing to undo automatically: extra never-touch lines were added, not removed. Edit never-touch.txt if you want to take a line out.' } catch { }
    }
    return $m
}

# Text-menu wrappers. Reuse the same helpers as the window.
function Show-VisitReceiptText {
    Write-Title 'Visit report'
    $p = $null
    try { $p = New-FixItSheet -Kind 'visit' } catch { $p = $null }
    if ($p -and (Test-Path -LiteralPath $p)) {
        Write-Info ('Saved: ' + $p)
        Write-Info 'One page for this visit: what was checked, changed, skipped and undone.'
        if (Read-YesNo 'Open the visit report now?' $false) { try { Start-Process $p } catch { } }
    } else { Write-Info 'No visit report is available yet. Run Check my PC or a fix first.' }
}

function Show-HealthTrendText {
    Write-Title 'Since last time'
    $cur = $null
    try { if ($global:TK.Session) { $cj = Join-Path ([string]$global:TK.Session) 'check.json'; if (Test-Path -LiteralPath $cj) { $cur = Read-Json $cj } } } catch { $cur = $null }
    $p = $null
    try { $p = Save-SinceLastTimeReport '' $cur } catch { $p = $null }
    $trend = $null
    try { $trend = Get-HealthTrendFromReports } catch { }
    if ($trend -and (Get-Command Format-HealthTrendText -ErrorAction SilentlyContinue)) { Write-Host (Format-HealthTrendText $trend) }
    if ($p -and (Test-Path -LiteralPath $p)) {
        Write-Info ('Saved: ' + $p)
        if (Read-YesNo 'Open the since-last-time page now?' $false) { try { Start-Process $p } catch { } }
    } else { Write-Info 'No saved checks were found on this PC.' }
}

function Show-TechHandoffText {
    Write-Title 'Tech handoff page'
    $p = $null
    try { $p = Save-TechHandoff } catch { $p = $null }
    if ($p -and (Test-Path -LiteralPath $p)) {
        Write-Info ('Saved: ' + $p)
        if (Read-YesNo 'Open the tech handoff page now?' $false) { try { Start-Process $p } catch { } }
    } else { Write-Info 'The tech handoff page could not be written.' }
}

function Show-ProtectedOnThisPcText {
    Write-Title 'Protected on this PC'
    foreach ($l in @(Get-ProtectedOnThisPcLines)) { Write-Host ('  ' + [string]$l) }
}

function Show-NeverTouchPackText {
    Write-Title 'Copy never-touch from a USB stick'
    $sources = @()
    try { $sources = @(Get-NeverTouchPackSources) } catch { $sources = @() }
    if ($sources.Count -lt 1) { Write-Info 'No never-touch.txt was found on a USB stick or another local drive.'; return }
    $src = [string]$sources[0].Path
    $dest = ''
    try { $dest = Get-NeverTouchFilePath } catch { }
    if (-not $dest -or $dest -notmatch '(?i)\.txt$') { $dest = Join-Path ([string]$global:TK.Root) 'never-touch.txt' }
    Write-Info ('Source: ' + $src + $(if ($sources[0].Removable) { ' (USB stick)' } else { ' (local drive)' }))
    Write-Info ('Destination: ' + $dest)
    $pv = Get-NeverTouchMergePreview $src $dest
    if (-not $pv.Ok) { Write-Warn $pv.Message; return }
    if (@($pv.Lines).Count -eq 0) { Write-Info $pv.Message; return }
    Write-Info 'These lines would be added (existing lines are kept, nothing is removed):'
    foreach ($l in @($pv.Lines)) { Write-Host ('    ' + [string]$l) }
    if (-not (Read-YesNo 'Add these lines now?' $false)) { Write-Info 'Nothing changed.'; return }
    $r = Copy-NeverTouchFromUsb $src $dest -Confirmed
    if ($r) { Write-Info $r.Message } else { Write-Info 'The never-touch file was not changed.' }
}
