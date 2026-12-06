# =====================================================================
#  JobState.ps1 - 2.7.0 batch 1. Crash-safe job state, resume / retry
#  planning, and saved Check this PC listing. Built-in tools only.
#  Windows PowerShell 5.1 compatible. ASCII only on purpose.
#  Never auto-resumes a cleanup; the caller must ask the user first.
# =====================================================================

# Steps that delete things and cannot be undone. On resume or retry the
# window must ask again before running them (Recycle Bin and Windows.old
# already have their own must-ask dialogs; the others need a confirm).
$global:TK.IrreversibleStepKeys = @('temp', 'browser', 'updates', 'shaders', 'crash', 'recycle', 'windowsold', 'bloat', 'chromeai')
# These would otherwise AutoYes through in the window version, so resume
# has to show a confirm. Recycle Bin, Windows.old, SMBv1 and the slow
# component-store part already bypass AutoYes.
$global:TK.ResumeConfirmKeys = @('temp', 'browser', 'updates', 'shaders', 'crash', 'chromeai')

$global:TK.LiteSkippedLabels = @(
    'running-app sample',
    'leftover cache sizing',
    'extra-app list',
    'rough speed benchmark'
)

# ---------------------------------------------------------------------
#  Log scrubbing (no recovery keys, key IDs, or protector IDs)
# ---------------------------------------------------------------------
function Protect-LogText([string]$Text) {
    if (-not $Text) { return $Text }
    $t = [string]$Text
    if (Get-Command Protect-BitLockerSecretText -ErrorAction SilentlyContinue) {
        $t = Protect-BitLockerSecretText $t
    }
    return $t
}

function Get-FolderEstimateLabel([string]$Reason) {
    if ($Reason -eq 'files') { return 'This is an estimate: the count stopped after a large number of files so this PC stays usable.' }
    if ($Reason -eq 'time') { return 'This is an estimate: the count stopped so this PC stays usable.' }
    return 'This is an estimate: the count stopped so this PC stays usable.'
}

function Format-MeasuredBytes($Bytes, [bool]$Estimate) {
    if ($null -eq $Bytes) {
        if ($Estimate) { return 'not fully counted (estimate)' }
        return 'not read'
    }
    $t = Format-Bytes ([double]$Bytes)
    if ($Estimate) { $t = $t + ' (estimate)' }
    return $t
}

# ---------------------------------------------------------------------
#  Job state (steps.json in the session folder)
# ---------------------------------------------------------------------
function Get-JobStatePath([string]$Dir) {
    if (-not $Dir) { $Dir = [string]$global:TK.Session }
    if (-not $Dir) { return '' }
    return (Join-Path $Dir 'steps.json')
}

function New-JobState($Keys, [string]$ComputerName, [string]$ToolkitVersion) {
    $steps = New-Object System.Collections.ArrayList
    foreach ($k in @($Keys)) {
        [void]$steps.Add([pscustomobject]@{
            Key       = [string]$k
            Title     = [string]$k
            State     = 'pending'
            Detail    = ''
            UpdatedAt = ''
        })
    }
    return [pscustomobject]@{
        ComputerName   = [string]$ComputerName
        ToolkitVersion = [string]$ToolkitVersion
        StartedAt      = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        Status         = 'in-progress'
        Keys           = @($Keys | ForEach-Object { [string]$_ })
        RestoreMade    = $false
        Steps          = @($steps)
    }
}

function Save-JobState($State, [string]$Dir) {
    if (-not $Dir) { $Dir = [string]$global:TK.Session }
    $p = Get-JobStatePath $Dir
    if (-not $p) { return }
    Save-Json $State $p
}

function Read-JobState([string]$Dir) {
    $p = Get-JobStatePath $Dir
    if (-not $p -or -not (Test-Path -LiteralPath $p)) { return $null }
    return (Read-Json $p)
}

# match | mismatch-pc | mismatch-version | missing
function Test-JobStateIdentity($State, [string]$ComputerName, [string]$ToolkitVersion) {
    if (-not $State) { return 'missing' }
    $pc = [string]$State.ComputerName
    $ver = [string]$State.ToolkitVersion
    if (-not $pc -or $pc -ne $ComputerName) { return 'mismatch-pc' }
    if (-not $ver -or $ver -ne $ToolkitVersion) { return 'mismatch-version' }
    return 'match'
}

function Get-JobStateMismatchNote([string]$Kind) {
    if ($Kind -eq 'mismatch-pc') {
        return 'An unfinished cleanup was found, but it was started on a different PC, so a new job was started. The old folder was left alone.'
    }
    if ($Kind -eq 'mismatch-version') {
        return 'An unfinished cleanup was found, but it was started with a different toolkit version, so a new job was started. The old folder was left alone.'
    }
    return 'An unfinished cleanup could not be continued, so a new job was started.'
}

# A step that was mid-run when the app died is incomplete, not done.
function Convert-InterruptedJobSteps($State) {
    if (-not $State) { return $State }
    $changed = $false
    $steps = @($State.Steps)
    foreach ($s in $steps) {
        if ([string]$s.State -eq 'running') {
            $s.State = 'incomplete'
            if (-not $s.Detail) { $s.Detail = 'Stopped partway through, so it is not marked as done.' }
            $s.UpdatedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
            $changed = $true
        }
    }
    if ($changed -and [string]$State.Status -eq 'finished') { $State.Status = 'in-progress' }
    $State.Steps = @($steps)
    return $State
}

function Test-JobStateUnfinished($State) {
    if (-not $State) { return $false }
    $st = [string]$State.Status
    if ($st -eq 'finished') { return $false }
    $steps = @($State.Steps)
    if ($steps.Count -eq 0) { return $false }
    foreach ($s in $steps) {
        $k = [string]$s.State
        if ($k -eq 'running' -or $k -eq 'incomplete' -or $k -eq 'pending' -or $k -eq 'failed') { return $true }
    }
    return ($st -eq 'in-progress' -or $st -eq 'stopped')
}

function Get-JobStep($State, [string]$Key) {
    if (-not $State) { return $null }
    return @($State.Steps | Where-Object { [string]$_.Key -eq $Key }) | Select-Object -First 1
}

function Set-JobStepRecord($State, [string]$Key, [string]$StepState, [string]$Detail, [string]$Title) {
    if (-not $State) { return $State }
    $s = Get-JobStep $State $Key
    if (-not $s) {
        $s = [pscustomobject]@{ Key = $Key; Title = $(if ($Title) { $Title } else { $Key }); State = $StepState; Detail = [string]$Detail; UpdatedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') }
        $State.Steps = @($State.Steps) + @($s)
    } else {
        $s.State = $StepState
        $s.Detail = [string]$Detail
        $s.UpdatedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        if ($Title) { $s.Title = $Title }
    }
    return $State
}

function Test-RestorePointAlreadyMade([string]$Dir) {
    if (-not $Dir) { $Dir = [string]$global:TK.Session }
    if (-not $Dir) { return $false }
    $rp = Read-Json (Join-Path $Dir 'restorepoint.json')
    if ($rp -and ($rp.Created -or ($rp.PSObject.Properties['Reused'] -and $rp.Reused))) { return $true }
    $st = Read-JobState $Dir
    if ($st -and $st.RestoreMade) { return $true }
    return $false
}

function Test-IsIrreversibleStep([string]$Key) {
    return (@($global:TK.IrreversibleStepKeys) -contains $Key)
}

function Test-StepNeedsResumeConfirm([string]$Key) {
    return (@($global:TK.ResumeConfirmKeys) -contains $Key)
}

# Pure plan used by the window and by tests. Never starts work itself.
# Each row: Key, Action (skip-done, skip-restore, run, reask, retry), Detail
function Get-JobResumePlan($State, $Keys, [string]$Dir, [switch]$RetryFailed) {
    $rows = New-Object System.Collections.ArrayList
    foreach ($k in @($Keys)) {
        $key = [string]$k
        $prior = Get-JobStep $State $key
        $pst = ''; if ($prior) { $pst = [string]$prior.State }
        $det = ''; if ($prior) { $det = [string]$prior.Detail }
        $action = 'run'
        $why = ''
        if ($key -eq 'restore' -and (Test-RestorePointAlreadyMade $Dir)) {
            $action = 'skip-restore'
            $why = 'A restore point was already made for this job.'
        } elseif ($RetryFailed) {
            if ($pst -eq 'failed' -or $pst -eq 'incomplete') {
                $action = $(if (Test-StepNeedsResumeConfirm $key) { 'reask' } else { 'retry' })
                $why = $det
            } else {
                $action = 'skip-done'
                $why = $(if ($det) { $det } else { 'Already finished.' })
            }
        } elseif ($pst -eq 'done' -or $pst -eq 'skipped') {
            $action = 'skip-done'
            $why = $(if ($det) { $det } else { 'Already finished.' })
        } elseif (Test-StepNeedsResumeConfirm $key) {
            $action = 'reask'
            $why = 'This step cannot be undone, so it will be asked again.'
        } elseif ($pst -eq 'incomplete' -or $pst -eq 'running') {
            $action = 'retry'
            $why = 'Stopped partway through, so it is not marked as done.'
        }
        [void]$rows.Add([pscustomobject]@{ Key = $key; Action = $action; Detail = $why; PriorState = $pst })
    }
    return @($rows)
}

# Scan Reports for an unfinished job. Returns the newest candidate:
# @{ Kind = match|mismatch-pc|mismatch-version; Dir; State; Note }
# Does not start a cleanup. The caller must ask before Continue.
function Find-UnfinishedJob([string]$ReportsDir, [string]$ComputerName, [string]$ToolkitVersion) {
    $out = $null
    if (-not $ReportsDir -or -not (Test-Path -LiteralPath $ReportsDir)) { return $null }
    $dirs = @(Get-ChildItem -LiteralPath $ReportsDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
    foreach ($d in $dirs) {
        $st = Read-JobState $d.FullName
        if (-not $st) { continue }
        $st = Convert-InterruptedJobSteps $st
        if (-not (Test-JobStateUnfinished $st)) { continue }
        $kind = Test-JobStateIdentity $st $ComputerName $ToolkitVersion
        $cand = [pscustomobject]@{ Kind = $kind; Dir = $d.FullName; Name = $d.Name; State = $st; Note = $(if ($kind -eq 'match') { '' } else { Get-JobStateMismatchNote $kind }) }
        if ($kind -eq 'match') { return $cand }
        if (-not $out) { $out = $cand }
    }
    return $out
}

function Get-ResumePromptText($Candidate) {
    $when = ''
    if ($Candidate -and $Candidate.State -and $Candidate.State.StartedAt) { $when = [string]$Candidate.State.StartedAt }
    $t = 'A cleanup on this PC did not finish'
    if ($when) { $t += ' (started ' + $when + ')' }
    $t += '. You can continue it from the last finished step. Steps that were partway through are not marked as done. You will be asked again before anything that cannot be undone. A restore point already made for this job is not made again.'
    $t += [Environment]::NewLine + [Environment]::NewLine + 'Nothing starts until you choose Continue the cleanup.'
    return $t
}

# ---------------------------------------------------------------------
#  Saved Check this PC reports (local, under Reports)
# ---------------------------------------------------------------------
function Get-SnapshotKindLabel($Snap, [string]$File) {
    $leaf = [IO.Path]::GetFileName([string]$File).ToLower()
    if ($leaf -eq 'check.json') { return $(if ($Snap -and $Snap.Lite) { 'Check this PC (quick check)' } else { 'Check this PC' }) }
    if ($leaf -eq 'before.json') { return 'Cleanup before report' }
    if ($leaf -eq 'after.json') { return 'Cleanup after report' }
    return $leaf
}

function Get-SavedCheckItems([string]$ReportsDir, [string]$ComputerName) {
    $list = New-Object System.Collections.ArrayList
    if (-not $ReportsDir -or -not (Test-Path -LiteralPath $ReportsDir)) { return @() }
    foreach ($d in @(Get-ChildItem -LiteralPath $ReportsDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)) {
        foreach ($leaf in @('check.json', 'before.json', 'after.json')) {
            $p = Join-Path $d.FullName $leaf
            if (-not (Test-Path -LiteralPath $p)) { continue }
            $snap = $null
            try { $snap = Read-Json $p } catch { }
            $pc = ''; $at = ''; $ver = ''; $lite = $false
            if ($snap) {
                if ($snap.PSObject.Properties['ComputerName']) { $pc = [string]$snap.ComputerName }
                if ($snap.PSObject.Properties['TakenAt']) { $at = [string]$snap.TakenAt }
                if ($snap.PSObject.Properties['ToolkitVersion']) { $ver = [string]$snap.ToolkitVersion }
                if ($snap.PSObject.Properties['Lite']) { $lite = [bool]$snap.Lite }
            }
            if ($ComputerName -and $pc -and $pc -ne $ComputerName) { continue }
            $canDelete = ($leaf -eq 'check.json')
            $label = (Get-SnapshotKindLabel $snap $p)
            if ($at) { $label = $label + ' - ' + $at }
            [void]$list.Add([pscustomobject]@{
                Dir          = $d.FullName
                Folder       = $d.Name
                File         = $p
                HtmlFile     = [IO.Path]::ChangeExtension($p, '.html')
                Kind         = $leaf
                TakenAt      = $at
                ComputerName = $pc
                ToolkitVersion = $ver
                Lite         = $lite
                Label        = $label
                CanDelete    = $canDelete
                Snapshot     = $snap
            })
        }
    }
    return @($list)
}

# Newest Check this PC report for this PC that is not in $ExcludeDir (the run just finished).
function Get-PreviousSavedCheck([string]$ReportsDir, [string]$ComputerName, [string]$ExcludeDir = '') {
    $items = @(Get-SavedCheckItems $ReportsDir $ComputerName | Where-Object { $_.Kind -eq 'check.json' -and $_.Snapshot })
    if ($ExcludeDir) {
        $ex = $ExcludeDir.TrimEnd('\')
        $items = @($items | Where-Object { ([string]$_.Dir).TrimEnd('\') -ne $ex })
    }
    if ($items.Count -eq 0) { return $null }
    $sorted = @($items | Sort-Object {
        $k = ''
        if ($_.TakenAt) { $k = [string]$_.TakenAt }
        if (-not $k) { $k = [string]$_.Folder }
        $k
    } -Descending)
    return $sorted[0]
}

# Never throws. If there is no earlier check, returns a plain message (not an error).
function Get-CompareWithLastResult($Current, [string]$ReportsDir, [string]$ComputerName, [string]$ExcludeDir = '') {
    $r = [pscustomobject]@{
        Ok = $false
        Message = 'There is no earlier Check this PC report on this PC to compare with. Run Check this PC again later to compare.'
        Previous = $null
        Current = $Current
    }
    if (-not $ComputerName) { $r.Message = 'There is no earlier Check this PC report on this PC to compare with.'; return $r }
    $prev = $null
    try { $prev = Get-PreviousSavedCheck $ReportsDir $ComputerName $ExcludeDir } catch { $prev = $null }
    if (-not $prev -or -not $prev.Snapshot) { return $r }
    if ($Current -and $Current.PSObject.Properties['ComputerName'] -and $prev.ComputerName -and ([string]$Current.ComputerName -ne [string]$prev.ComputerName)) {
        $r.Message = 'The earlier check belongs to a different PC, so it was not compared.'
        return $r
    }
    $r.Ok = $true
    $r.Previous = $prev
    $r.Message = 'This check will be compared with the earlier Check this PC report from ' + $(if ($prev.TakenAt) { [string]$prev.TakenAt } else { [string]$prev.Folder }) + '.'
    return $r
}

# Deletes a Check this PC report (check.json and check.html) only.
# Cleanup before/after, undo, and the job log are left alone.
# If the folder then has no check/before/after/undo/actions/steps/log, the folder is removed.
function Remove-SavedCheckItem($Item) {
    $r = [pscustomobject]@{ Ok = $false; DeletedFolder = $false; Message = 'Nothing was deleted.' }
    if (-not $Item) { return $r }
    if (-not $Item.CanDelete) {
        $r.Message = 'Only a Check this PC report can be deleted here. Cleanup before/after reports stay with the job folder so Undo still works.'
        return $r
    }
    $dir = [string]$Item.Dir
    foreach ($p in @([string]$Item.File, [string]$Item.HtmlFile)) {
        if ($p -and (Test-Path -LiteralPath $p)) {
            try { Remove-Item -LiteralPath $p -Force -ErrorAction Stop } catch {
                $r.Message = 'Could not delete the saved check: ' + (([string]$_.Exception.Message) -split "`r?`n")[0]
                return $r
            }
        }
    }
    $r.Ok = $true
    $r.Message = 'The saved check was deleted.'
    $keep = @('check.json', 'check.html', 'before.json', 'before.html', 'after.json', 'after.html', 'undo.json', 'actions.json', 'steps.json', 'changes.log', 'restorepoint.json', 'cleanup-start.json', 'visit.json', 'visit-receipt.html', 'health-trend.html')
    $left = $false
    if (Test-Path -LiteralPath $dir) {
        foreach ($f in @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue)) {
            if (@($keep) -contains $f.Name) { $left = $true; break }
        }
        if (-not $left) {
            try { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction Stop; $r.DeletedFolder = $true; $r.Message = 'The saved check was deleted, and the empty report folder was removed.' } catch { }
        }
    }
    return $r
}

function Get-LiteSkippedLabels($Snap) {
    if ($Snap -and $Snap.PSObject.Properties['Lite'] -and [bool]$Snap.Lite) { return @($global:TK.LiteSkippedLabels) }
    return @()
}

# Two health-card levels: better, worse, same, or skipped (not measured).
function Get-LevelChange([string]$Before, [string]$After) {
    $rank = @{ Attention = 0; Look = 1; NotRead = 2; Info = 3; Good = 4; Skip = -1 }
    $b = Get-GlanceKind $Before
    $a = Get-GlanceKind $After
    if ($b -eq 'Skip' -or $a -eq 'Skip') { return 'skipped' }
    if ($b -eq 'NotRead' -or $a -eq 'NotRead') { return 'not-read' }
    if (-not $rank.ContainsKey($b) -or -not $rank.ContainsKey($a)) { return 'same' }
    if ($rank[$a] -gt $rank[$b]) { return 'better' }
    if ($rank[$a] -lt $rank[$b]) { return 'worse' }
    return 'same'
}

function Get-TwoCheckPlain($A, $B) {
    $r = [ordered]@{
        FirstAt = ''; SecondAt = ''; FirstLite = $false; SecondLite = $false
        GlanceFirst = $null; GlanceSecond = $null
        GlanceFirstText = ''; GlanceSecondText = ''
        Better = @(); Worse = @(); Same = @(); NotRead = @()
        FreeBefore = $null; FreeAfter = $null; FreeEstimate = $false; FreeText = ''
        StartupBefore = $null; StartupAfter = $null; StartupText = ''
        Skipped = @(); Note = ''
        FirstKind = ''; SecondKind = ''
    }
    if ($A) {
        $r.FirstAt = [string]$A.TakenAt
        $r.FirstLite = [bool]$(if ($A.PSObject.Properties['Lite']) { $A.Lite } else { $false })
        $r.FirstKind = $(if ($r.FirstLite) { 'quick check' } else { 'full report' })
    }
    if ($B) {
        $r.SecondAt = [string]$B.TakenAt
        $r.SecondLite = [bool]$(if ($B.PSObject.Properties['Lite']) { $B.Lite } else { $false })
        $r.SecondKind = $(if ($r.SecondLite) { 'quick check' } else { 'full report' })
    }
    $r.GlanceFirst = Get-GlanceSummary @($A.Health)
    $r.GlanceSecond = Get-GlanceSummary @($B.Health)
    $r.GlanceFirstText = Get-GlanceText $r.GlanceFirst
    $r.GlanceSecondText = Get-GlanceText $r.GlanceSecond

    $areas = @()
    foreach ($h in @($A.Health) + @($B.Health)) {
        if ($h -and $h.Area -and ($areas -notcontains [string]$h.Area)) { $areas += [string]$h.Area }
    }
    foreach ($area in $areas) {
        $ha = @($A.Health | Where-Object { [string]$_.Area -eq $area }) | Select-Object -First 1
        $hb = @($B.Health | Where-Object { [string]$_.Area -eq $area }) | Select-Object -First 1
        $lvA = $(if ($ha) { [string]$ha.Level } else { 'NA' })
        $lvB = $(if ($hb) { [string]$hb.Level } else { 'NA' })
        $chg = Get-LevelChange $lvA $lvB
        $line = $area + ': ' + (Get-LevelWord $lvA) + ' -> ' + (Get-LevelWord $lvB)
        switch ($chg) {
            'better'  { $r.Better += $line }
            'worse'   { $r.Worse += $line }
            'not-read'{ $r.NotRead += $line }
            default   { $r.Same += $line }
        }
    }

    $sysA = @(@($A.Disks) | Where-Object { $_ -and $_.Drive -eq $(if ($A.SystemDrive) { $A.SystemDrive } else { $env:SystemDrive }) }) | Select-Object -First 1
    $sysB = @(@($B.Disks) | Where-Object { $_ -and $_.Drive -eq $(if ($B.SystemDrive) { $B.SystemDrive } else { $env:SystemDrive }) }) | Select-Object -First 1
    if ($sysA) { $r.FreeBefore = [double]$sysA.FreeBytes }
    if ($sysB) { $r.FreeAfter = [double]$sysB.FreeBytes }
    if ($null -ne $r.FreeBefore -and $null -ne $r.FreeAfter) {
        $drive = $(if ($sysB -and $sysB.Drive) { [string]$sysB.Drive } elseif ($sysA) { [string]$sysA.Drive } else { 'the system drive' })
        $r.FreeText = $drive + ' free space: ' + (Format-Bytes $r.FreeBefore) + ' -> ' + (Format-Bytes $r.FreeAfter) + '.'
    } else {
        $r.FreeText = 'Free space was not read on one of the checks.'
    }

    if ($A.PSObject.Properties['StartupEnabledCount']) { $r.StartupBefore = [int]$A.StartupEnabledCount }
    if ($B.PSObject.Properties['StartupEnabledCount']) { $r.StartupAfter = [int]$B.StartupEnabledCount }
    if ($null -ne $r.StartupBefore -and $null -ne $r.StartupAfter) {
        $r.StartupText = 'Apps starting with Windows: ' + $r.StartupBefore + ' -> ' + $r.StartupAfter + '.'
    } else {
        $r.StartupText = 'Startup app counts were not available on one of the checks.'
    }

    $skip = @()
    foreach ($x in @((Get-LiteSkippedLabels $A) + (Get-LiteSkippedLabels $B))) {
        if ($skip -notcontains $x) { $skip += $x }
    }
    $r.Skipped = @($skip)
    if ($r.Skipped.Count -gt 0) {
        $r.Note = 'Not measured on the quick check, so they are not compared: ' + ($r.Skipped -join ', ') + '.'
    }
    return [pscustomobject]$r
}

function Get-LevelWord([string]$Level) {
    $k = Get-GlanceKind $Level
    switch ($k) {
        'Attention' { return 'needs attention' }
        'Look'      { return 'look at' }
        'Good'      { return 'looks fine' }
        'Info'      { return 'information' }
        'NotRead'   { return 'not read' }
        default     { return 'not compared' }
    }
}

function ConvertTo-TwoCheckHtml($Plain, $Secrets) {
    $b = New-Object Text.StringBuilder
    $h = { param($t) if ($null -eq $Secrets) { return (ConvertTo-HtmlText $t) }; return (ConvertTo-HtmlText (Protect-ShareSafe $t $Secrets)) }
    [void]$b.Append('<h1>What changed between two checks</h1>')
    $sub = 'First: ' + $Plain.FirstAt + ' (' + $Plain.FirstKind + '). Second: ' + $Plain.SecondAt + ' (' + $Plain.SecondKind + ').'
    [void]$b.Append('<p class="sub">' + (& $h $sub) + '</p>')
    [void]$b.Append('<p>' + (& $h $Plain.GlanceFirstText) + ' (first check)</p>')
    [void]$b.Append('<p>' + (& $h $Plain.GlanceSecondText) + ' (second check)</p>')
    [void]$b.Append('<h2>What got worse</h2>')
    if (@($Plain.Worse).Count -eq 0) { [void]$b.Append('<p>Nothing moved to a worse level.</p>') }
    else { [void]$b.Append('<ul>'); foreach ($i in @($Plain.Worse)) { [void]$b.Append('<li>' + (& $h $i) + '</li>') }; [void]$b.Append('</ul>') }
    [void]$b.Append('<h2>What got better</h2>')
    if (@($Plain.Better).Count -eq 0) { [void]$b.Append('<p>Nothing moved to a better level.</p>') }
    else { [void]$b.Append('<ul>'); foreach ($i in @($Plain.Better)) { [void]$b.Append('<li>' + (& $h $i) + '</li>') }; [void]$b.Append('</ul>') }
    if (@($Plain.NotRead).Count -gt 0) {
        [void]$b.Append('<h2>Not read on one or both checks</h2><ul>')
        foreach ($i in @($Plain.NotRead)) { [void]$b.Append('<li>' + (& $h $i) + '</li>') }
        [void]$b.Append('</ul>')
    }
    [void]$b.Append('<h2>Free space</h2><p>' + (& $h $Plain.FreeText) + '</p>')
    [void]$b.Append('<h2>Apps starting with Windows</h2><p>' + (& $h $Plain.StartupText) + '</p>')
    $sameFine = @()
    $sameOther = @()
    foreach ($i in @($Plain.Same)) {
        $s = [string]$i
        $title = $s
        if ($s -match '^(.*?):') { $title = $matches[1] }
        if ($s -match 'looks fine -> looks fine') { $sameFine += $title } else { $sameOther += $title }
    }
    [void]$b.Append('<h2>These looked fine both times</h2>')
    if ($sameFine.Count -eq 0) { [void]$b.Append('<p>No cards looked fine both times.</p>') }
    else {
        [void]$b.Append('<p>' + (& $h ([string]$sameFine.Count + ' looked fine both times.')) + '</p><ul>')
        foreach ($i in $sameFine) { [void]$b.Append('<li>' + (& $h $i) + '</li>') }
        [void]$b.Append('</ul>')
    }
    if ($sameOther.Count -gt 0) {
        [void]$b.Append('<h2>Also unchanged</h2><ul>')
        foreach ($i in $sameOther) { [void]$b.Append('<li>' + (& $h $i) + '</li>') }
        [void]$b.Append('</ul>')
    }
    [void]$b.Append('<h2>Full details</h2>')
    [void]$b.Append('<h3>What stayed the same (full lines)</h3>')
    if (@($Plain.Same).Count -eq 0) { [void]$b.Append('<p>No other cards stayed at the same level.</p>') }
    else { [void]$b.Append('<ul>'); foreach ($i in @($Plain.Same)) { [void]$b.Append('<li>' + (& $h $i) + '</li>') }; [void]$b.Append('</ul>') }
    if ($Plain.Note) { [void]$b.Append('<p class="note">' + (& $h $Plain.Note) + '</p>') }
    [void]$b.Append('<p class="note">This page only compares what was actually measured both times. There is deliberately no overall rating.</p>')
    return $b.ToString()
}

function Protect-ShareSafe([string]$Text, $Secrets) {
    $t = [string]$Text
    if (Get-Command Protect-ShareText -ErrorAction SilentlyContinue) { $t = Protect-ShareText $t $Secrets }
    if (Get-Command Protect-BitLockerSecretText -ErrorAction SilentlyContinue) { $t = Protect-BitLockerSecretText $t }
    return $t
}

function New-TwoCheckComparison($A, $B, [string]$OutDir, $Secrets) {
    if (-not $A -or -not $B) { return $null }
    if ($A.PSObject.Properties['ComputerName'] -and $B.PSObject.Properties['ComputerName']) {
        if ([string]$A.ComputerName -and [string]$B.ComputerName -and [string]$A.ComputerName -ne [string]$B.ComputerName) {
            throw 'These two checks are from different PCs, so they were not compared.'
        }
    }
    $plain = Get-TwoCheckPlain $A $B
    if ($null -eq $Secrets) { $Secrets = @(); if (Get-Command Get-ShareSecrets -ErrorAction SilentlyContinue) { $Secrets = @(Get-ShareSecrets 0) } }
    $body = ConvertTo-TwoCheckHtml $plain $Secrets
    if (-not $OutDir) { $OutDir = [string]$global:TK.Session }
    if (-not $OutDir) { $OutDir = [string]$global:TK.Reports }
    New-Item -ItemType Directory -Path $OutDir -Force -ErrorAction SilentlyContinue | Out-Null
    $html = Join-Path $OutDir 'two-check-compare.html'
    $title = 'What changed between two checks'
    if (Get-Command Get-HtmlPage -ErrorAction SilentlyContinue) {
        (Get-HtmlPage $title $body) | Out-File -FilePath $html -Encoding utf8
    } else {
        $body | Out-File -FilePath $html -Encoding utf8
    }
    Save-Json $plain (Join-Path $OutDir 'two-check-compare.json')
    return $html
}

function Get-TwoCheckShareText($Plain, $Secrets) {
    $lines = @(
        (Get-ShareHeader),
        ('First check: ' + $Plain.FirstAt + ' (' + $Plain.FirstKind + ').'),
        ('Second check: ' + $Plain.SecondAt + ' (' + $Plain.SecondKind + ').'),
        $Plain.GlanceFirstText,
        $Plain.GlanceSecondText
    )
    if (@($Plain.Better).Count -gt 0) { $lines += 'Got better: ' + (@($Plain.Better) -join '; ') + '.' }
    if (@($Plain.Worse).Count -gt 0) { $lines += 'Got worse: ' + (@($Plain.Worse) -join '; ') + '.' }
    $lines += $Plain.FreeText
    $lines += $Plain.StartupText
    if ($Plain.Note) { $lines += $Plain.Note }
    $t = $lines -join [Environment]::NewLine
    return (Protect-ShareSafe $t $Secrets)
}

function Show-CompareWithLastText {
    Write-Title 'Compare with the last check'
    $current = $null
    $pc = $env:COMPUTERNAME
    $exclude = ''
    if ($global:TK.Session) { $exclude = [string]$global:TK.Session }
    # Prefer the check just written in this session, if any.
    try {
        if ($exclude) {
            $here = Join-Path $exclude 'check.json'
            if (Test-Path -LiteralPath $here) {
                $current = Get-Content -LiteralPath $here -Raw -ErrorAction Stop | ConvertFrom-Json
                if ($current -and $current.PSObject.Properties['ComputerName'] -and $current.ComputerName) { $pc = [string]$current.ComputerName }
            }
        }
    } catch { $current = $null }
    $plan = Get-CompareWithLastResult $current $global:TK.Reports $pc $exclude
    if (-not $plan.Ok) { Write-Info [string]$plan.Message; return }
    if (-not $current) { Write-Info [string]$plan.Message; return }
    try {
        $outDir = $global:TK.Session
        if (-not $outDir) { $outDir = $global:TK.Reports }
        $html = New-TwoCheckComparison $plan.Previous.Snapshot $current $outDir
        Write-Good ('Saved: ' + $html)
        Write-Info [string]$plan.Message
        if ($html -and (Read-YesNo 'Open the comparison page?' $true)) { Start-Process $html }
    } catch {
        $m = (([string]$_.Exception.Message) -split "`r?`n")[0]
        if ($m -match 'different PCs') { Write-Info 'The earlier check belongs to a different PC, so it was not compared.' }
        else { Write-Info 'The comparison could not be shown.' }
    }
}

function Show-TwoCheckText {
    Write-Title 'Compare two saved checks'
    Write-Info 'Reports stay in the Reports folder. The page uses the same hiding rules as the shareable summary. It does not invent a score, and items skipped on the quick check are not treated as measured.'
    $items = @(Get-SavedCheckItems $global:TK.Reports $env:COMPUTERNAME)
    if ($items.Count -lt 2) { Write-Info 'You need two saved checks to compare. Run the health check or a report, then run it again later.'; return }
    $n = 1
    foreach ($it in $items) { Write-Info ('  ' + $n + '. ' + $it.Label); $n++ }
    $a = 0; $b = 0
    try { $a = [int](Read-Host 'First check number') } catch { }
    try { $b = [int](Read-Host 'Second check number') } catch { }
    if ($a -lt 1 -or $b -lt 1 -or $a -gt $items.Count -or $b -gt $items.Count -or $a -eq $b) { Write-Warn 'Pick two different numbers from the list.'; return }
    try {
        $outDir = $global:TK.Session
        if (-not $outDir) { $outDir = $global:TK.Reports }
        $html = New-TwoCheckComparison $items[$a - 1].Snapshot $items[$b - 1].Snapshot $outDir
        Write-Good ('Saved: ' + $html)
        if ($html -and (Read-YesNo 'Open the comparison page?' $true)) { Start-Process $html }
    } catch { Write-Bad (([string]$_.Exception.Message) -split "`r?`n")[0] }
}

function Show-SavedChecksText {
    Write-Title 'Saved checks'
    Write-Info 'Check this PC reports are kept in the Reports folder. You can delete those here. Cleanup before/after reports stay with the job folder so Undo still works.'
    $items = @(Get-SavedCheckItems $global:TK.Reports $env:COMPUTERNAME)
    if ($items.Count -eq 0) { Write-Info 'No saved checks were found.'; return }
    $n = 1
    foreach ($it in $items) {
        $tag = $(if ($it.CanDelete) { '' } else { '  (kept with the cleanup job)' })
        Write-Info ('  ' + $n + '. ' + $it.Label + $tag)
        $n++
    }
    $pick = 0
    try { $pick = [int](Read-Host 'Number to delete (0 = none)') } catch { }
    if ($pick -le 0) { return }
    if ($pick -gt $items.Count) { Write-Warn 'That number is not on the list.'; return }
    $one = $items[$pick - 1]
    if (-not $one.CanDelete) { Write-Warn 'Only a Check this PC report can be deleted here.'; return }
    if (-not (Read-YesNo ('Delete this saved check? ' + $one.Label) $false)) { Write-Info 'Left alone.'; return }
    $r = Remove-SavedCheckItem $one
    if ($r.Ok) { Write-Good $r.Message } else { Write-Bad $r.Message }
}
