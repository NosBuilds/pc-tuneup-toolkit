# =====================================================================
#  GuiBridge.ps1 - loaded ONLY inside the window version's background
#  worker, AFTER the other libs. It swaps the console prompts and output
#  for messages to the window (the shared $sync table), so the existing
#  cleanup / gaming / undo code runs unchanged behind the buttons.
#  Never dot-source this in the text menu.
# =====================================================================

$script:GuiLastWarn = ''
$script:GuiLastLine = ''

function Add-GuiLog([string]$Text) {
    if ($null -eq $Text) { return }
    $t = $Text.TrimEnd()
    if ($t.Trim() -eq '' -or $t -match '^\s*=+\s*$') { return }
    [void]$sync.Log.Add($t)
    if ($t -match 'Running DISM') { $sync.Slow = $true }
    if ($t -match '\[!\]') { $script:GuiLastWarn = $t.Trim() }
    if ($t -notmatch '^\s*\?') { $script:GuiLastLine = $t.Trim() }
}

# Console output -> window log (accepts the same arguments the libs use).
function Write-Host {
    param([Parameter(Position = 0, ValueFromRemainingArguments = $true)]$Object, $ForegroundColor, $BackgroundColor, [switch]$NoNewline, $Separator)
    Add-GuiLog ((@($Object) | ForEach-Object { [string]$_ }) -join ' ')
}
function Wait-Key { }

# Asks the window a question and waits for the answer. Kinds: yesno, okskip, startup.
function Request-GuiAnswer([string]$Kind, $Data) {
    $id = [guid]::NewGuid().ToString()
    $sync.Answer = $null
    $sync.AnswerId = $null
    $sync.Ask = @{ Id = $id; Kind = $Kind; Data = $Data }
    while ($sync.AnswerId -ne $id) {
        if ($sync.Abort) { return $null }
        Start-Sleep -Milliseconds 150
    }
    return $sync.Answer
}

function Read-YesNo {
    param([string]$Question, [bool]$Default = $false)
    Add-GuiLog ('? ' + $Question)
    if ($Question -match 'Recycle Bin') {
        $size = ''
        if ($Question -match '\(([^)]*(bytes|KB|MB|GB|TB))\)') { $size = $matches[1] }
        $a = Request-GuiAnswer 'yesno' @{
            Title = 'Empty the Recycle Bin?'
            Text  = ('Your Recycle Bin holds ' + $size + ' of deleted files. Emptying it is permanent, and those files can''t be recovered.' + [Environment]::NewLine + [Environment]::NewLine + 'Only empty it if you (or the PC owner) are sure nothing in there is needed.')
            Yes = 'Empty it'; No = 'Leave it'
        }
        return [bool]$a
    }
    if ($Question -match 'previous Windows installation') {
        $a = Request-GuiAnswer 'yesno' @{
            Title = 'Delete the previous Windows installation?'
            Text  = $Question
            Yes = 'Delete it'; No = 'Leave it'
        }
        return [bool]$a
    }
    if ($Question -match 'Turn off SMBv1' -or $Question -match 'old NAS, printer, or scanner') {
        $a = Request-GuiAnswer 'yesno' @{
            Title = 'Turn off SMBv1?'
            Text  = $Question
            Yes = 'Turn it off'; No = 'Leave it'
        }
        return [bool]$a
    }
    if ($Question -match '^Also check Windows Update|^Open |Open System Restore|already exists\. Redo|Copy the before/after report') { return $false }
    if ($Question -match 'component store cleanup|Run C\) component') {
        $a = Request-GuiAnswer 'yesno' @{
            Title = 'Windows Update leftovers'
            Text  = 'The component store cleanup (DISM) can take 5 to 20 minutes. You can skip it and still clear the update download cache if you already chose that. Keep this window open while it runs.'
            Yes = 'Run it (5 to 20 min)'; No = 'Skip the slow part'
        }
        return [bool]$a
    }
    if ($sync.AutoYes) { return $true }
    return [bool](Request-GuiAnswer 'yesno' @{ Title = 'Please confirm'; Text = $Question; Yes = 'Yes'; No = 'No' })
}

function Read-Host {
    param([Parameter(Position = 0)]$Prompt, [switch]$AsSecureString)
    $p = [string]$Prompt
    Add-GuiLog ('? ' + $p.Trim())
    if ($p -match 'Type CONTINUE') {
        $a = Request-GuiAnswer 'yesno' @{
            Title = 'Restore point did not work'
            Text  = ($(if ($global:TK.RestorePointProblem) { [string]$global:TK.RestorePointProblem } else { 'Windows could not make a restore point on this PC.' }) + [Environment]::NewLine + [Environment]::NewLine + 'You can stop here (nothing has been changed) or continue without one. The toolkit''s own Undo can still reverse startup app and settings changes, but deleted files can''t be recovered.')
            Yes = 'Continue without one'; No = 'Stop'
        }
        if ($a) { return 'CONTINUE' }
        return ''
    }
    if ($p -match 'Press Enter when closed') {
        $name = 'The browser'
        if ($script:GuiLastWarn -match '\[!\]\s+(.+?) is open') { $name = $matches[1] }
        $extra = ''
        if ($name -match 'Edge|Chrome|Brave|Opera') { $extra = [Environment]::NewLine + [Environment]::NewLine + $name + ' can keep running in the background. If this message comes back, right-click its icon near the clock (^) and choose Exit.' }
        $a = Request-GuiAnswer 'okskip' @{
            Title = ($name + ' is open')
            Text  = ('Save anything open in ' + $name + ' and close it, then click I closed it. The toolkit never closes it for you.' + $extra)
            Ok = 'I closed it'; Skip = ('Skip ' + $name)
        }
        if ($a -eq 'ok') { return '' }
        return 's'
    }
    if ($p -match 'Numbers to REMOVE') {
        $found = @(Get-InstalledBloat)
        $rows = @()
        for ($i = 0; $i -lt $found.Count; $i++) {
            $it = $found[$i]
            $rows += @{ Number = ($i + 1); Label = [string]$it.Label; Name = [string]$it.Name; Ask = [bool]$it.Ask }
        }
        $a = Request-GuiAnswer 'bloat' @{ Items = $rows }
        if ($null -eq $a) { return '' }
        return [string]$a
    }
    if ($p -match 'Numbers to TURN OFF') {
        $items = @(Get-StartupItems)
        $rows = @()
        for ($i = 0; $i -lt $items.Count; $i++) {
            $it = $items[$i]
            $why = Get-StartupProtection $it
            $ask = [string](Get-StartupAskKind $it)
            $rows += @{ Number = ($i + 1); Name = (Get-FriendlyStartupName $it); Scope = [string]$it.Scope; State = [string]$it.State; Protected = [string]$why; Caution = [bool]$ask; Ask = $ask; Command = [string]$it.Command; Where = [string]$it.Where; Kind = [string]$it.Kind }
        }
        $a = Request-GuiAnswer 'startup' @{ Items = $rows }
        if ($null -eq $a) { return '' }
        return [string]$a
    }
    return ''   # every other prompt (job pick, power plan menu, app removal) = default / cancel
}

# Same as Common.ps1, plus a live "freed so far" counter for the window.
function Add-FreedBytes([string]$Category, [double]$Bytes) {
    if (-not $global:TK.Session -or -not $global:TK.ActionsFile -or $Bytes -le 0) { return }
    $p = Join-Path $global:TK.Session 'freed.json'
    $list = @(Read-Json $p)
    $list += [pscustomobject]@{ Time = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); Category = $Category; Bytes = [double]$Bytes }
    Save-Json $list $p
    $sync.Freed = [double]$sync.Freed + $Bytes
}

function Set-GuiStep([int]$Index, [string]$State, [string]$Detail) {
    $sync.Steps[$Index] = @{ State = $State; Detail = $Detail }
    if ($State -eq 'running') { $sync.StepIndex = $Index }
    if ($sync.JobState -and $sync.StepKeys -and $Index -ge 0 -and $Index -lt @($sync.StepKeys).Count) {
        $key = [string](@($sync.StepKeys)[$Index])
        $title = $key
        try { $d = @(Get-QuickJobStepDefs | Where-Object { $_.Key -eq $key } | Select-Object -First 1); if ($d) { $title = [string]$d.Title } } catch { }
        $sync.JobState = Set-JobStepRecord $sync.JobState $key $State $Detail $title
        if ($key -eq 'restore' -and $State -eq 'done' -and (Test-RestorePointAlreadyMade $global:TK.Session)) { $sync.JobState.RestoreMade = $true }
        Save-JobState $sync.JobState
    }
}

function Get-SnapValue($Snap, [string]$What) {
    if (-not $Snap) { return $null }
    if ($What -eq 'free') { $d = @($Snap.Disks) | Where-Object { $_ -and $_.Drive -eq $env:SystemDrive } | Select-Object -First 1; if ($d) { return [double]$d.FreeBytes }; return $null }
    if ($What -eq 'startup') { return $Snap.StartupEnabledCount }
    return $null
}

# Safe cleanup / Clean & speed up: runs the chosen Quick Job steps in order.
function Invoke-GuiCleanup($Keys) {
    $resume = $false
    $retryFailed = $false
    if ($Keys -is [hashtable] -or ($Keys -and $Keys.PSObject -and $Keys.PSObject.Properties['Keys'])) {
        $resume = [bool]$Keys.Resume
        $retryFailed = [bool]$Keys.RetryFailed
        $Keys = @($Keys.Keys)
    }
    $sync.AutoYes = $true
    $defs = @(Get-QuickJobStepDefs | Where-Object { @($Keys) -contains $_.Key })
    $sync.StepKeys = @($defs | ForEach-Object { $_.Key })
    $state = $null
    if ($resume -or $retryFailed) {
        $state = Read-JobState $global:TK.Session
        $ident = Test-JobStateIdentity $state $env:COMPUTERNAME $global:TK.Version
        if ($ident -ne 'match') {
            Write-JobLog ('Resume refused: ' + (Get-JobStateMismatchNote $ident))
            return [pscustomobject]@{ Stopped = 'mismatch'; Freed = [double]0; Session = $global:TK.Session; Compare = $null; FreeBefore = $null; FreeAfter = $null; FreeStartTime = ''; FreeEndTime = ''; GapNote = (Get-JobStateMismatchNote $ident); StartupBefore = $null; StartupAfter = $null; Failed = 0; MismatchNote = (Get-JobStateMismatchNote $ident) }
        }
        $state = Convert-InterruptedJobSteps $state
        Save-JobState $state
    } else {
        $state = New-JobState $sync.StepKeys $env:COMPUTERNAME $global:TK.Version
        Save-JobState $state
    }
    $sync.JobState = $state
    $plan = @()
    if ($resume -or $retryFailed) { $plan = @(Get-JobResumePlan $state $sync.StepKeys $global:TK.Session -RetryFailed:$retryFailed) }
    $stopped = ''
    $freeStart = Get-SystemDriveFree
    if (-not $resume -and -not $retryFailed) { Save-CleanupStart }
    for ($i = 0; $i -lt $defs.Count; $i++) {
        $d = $defs[$i]
        if ($sync.Abort -and -not $stopped) { $stopped = 'abort' }
        if ($stopped -or $sync.Abort) { Set-GuiStep $i 'skipped' $(if ($stopped -eq 'abort') { 'Stopped' } else { 'Not run' }); continue }
        $row = $null
        if ($plan.Count -gt $i) { $row = $plan[$i] }
        if ($row -and ($row.Action -eq 'skip-done' -or $row.Action -eq 'skip-restore')) {
            Set-GuiStep $i 'done' $row.Detail
            continue
        }
        if ($row -and $row.Action -eq 'reask') {
            $sync.AutoYes = $false
            $ask = Request-GuiAnswer 'yesno' @{
                Title = 'This step cannot be undone'
                Text  = ('"' + $d.Title + '" cannot be undone. Run it now? You can skip it and continue the rest.')
                Yes = 'Run it'; No = 'Skip it'
            }
            $sync.AutoYes = $true
            if (-not $ask) { Set-GuiStep $i 'skipped' 'Left alone (you chose to skip).'; continue }
        }
        Set-GuiStep $i 'running' ''
        $sync.Slow = $false
        $script:GuiLastLine = ''
        $f0 = [double]$sync.Freed
        $state = 'done'; $detail = ''
        Write-JobLog ('Window version: step "' + $d.Title + '"')
        try {
            switch ($d.Key) {
                'before'  {
                    if (Test-BeforeReportExists) { $detail = 'Already measured earlier in this job.' }
                    else { New-SnapshotReport 'before' $false; $detail = 'Saved in the Reports folder.' }
                }
                'restoreon' {
                    $rr = Enable-RestoreProtection -SkipPrompt
                    if ($rr -eq 'already') { $detail = 'Restore points were already on. Nothing changed.' }
                    elseif ($rr -eq 'needs-admin') { $state = 'failed'; $detail = ($global:TK.NeedsAdminBadge + ': ' + $global:TK.NeedsAdminHow) }
                    elseif ($rr -eq 'policy') { $state = 'failed'; $detail = 'Turned off by a policy on this PC, so it was left alone.' }
                    elseif ($rr -eq 'failed') { $state = 'failed' }
                }
                'restore' {
                    if (Assert-SafetyNet) {
                        $rp = Read-Json (Join-Path $global:TK.Session 'restorepoint.json')
                        if ($rp -and $rp.Created) { $detail = 'Created: ' + $rp.Description }
                        elseif ($rp -and $rp.PSObject.Properties['Reused'] -and $rp.Reused) { $detail = ($global:TK.RestorePoint24hText + ', so the one from ' + $rp.Time + ' is used.') }
                        else { $detail = ('Not made' + $(if ($global:TK.RestorePointProblem) { ': ' + $global:TK.RestorePointProblem } else { '' }) + ' You chose to continue.') }
                    } else { $state = 'failed'; $detail = ('No restore point' + $(if ($global:TK.RestorePointProblem) { ' (' + $global:TK.RestorePointProblem + ')' } else { '' }) + ', so nothing was changed.'); $stopped = 'norestore' }
                }
                'temp'    { Invoke-TempCleanup }
                'browser' { Invoke-BrowserCleanup }
                'updates' { Invoke-UpdateLeftoversCleanup }
                'shaders' { Invoke-ShaderCacheCleanup }
                'crash'   { Invoke-CrashReportCleanup }
                'recycle' { Invoke-RecycleBinEmpty }
                'startup'    { Invoke-StartupManager }
                'bloat'      { Invoke-BloatRemoval }
                'browserbg'  { Invoke-BrowserBackgroundCleanup }
                'nicpower'   { Invoke-NetworkAdapterPowerSavingOff }
                'usbsuspend' {
                    $ur = Set-UsbSuspendOff -SkipPrompt
                    if ($ur -eq 'already') { $detail = 'Already off while plugged in. Nothing changed.' }
                    elseif ($ur -eq 'not-available') { $detail = 'This power plan has no USB selective suspend setting. Nothing changed.' }
                    elseif ($ur -eq 'needs-admin') { $state = 'failed'; $detail = ($global:TK.NeedsAdminBadge + ': ' + $global:TK.NeedsAdminHow) }
                    elseif ($ur -eq 'failed') { $state = 'failed' }
                }
                'hibernate'  { Invoke-HibernateOff }
                'windowsold' {
                    $wr = Invoke-WindowsOldCleanup
                    if ($wr -eq 'missing') { $detail = 'No previous Windows installation was found.' }
                    elseif ($wr -eq 'declined') { $detail = 'Left alone.' }
                    elseif ($wr -eq 'in-progress') { $detail = 'Skipped because a Windows upgrade appears to be in progress.' }
                    elseif ($wr -eq 'needs-admin') { $state = 'failed'; $detail = ($global:TK.NeedsAdminBadge + ': ' + $global:TK.NeedsAdminHow) }
                    elseif ($wr -eq 'ok') { $detail = 'Previous Windows installation removed. Go back is no longer available.' }
                    else { $state = 'failed' }
                }
                'faststartup' {
                    $fr = Set-FastStartupOff -SkipPrompt
                    if ($fr -eq 'already') { $detail = 'Fast Startup is already off. Nothing changed.' }
                    elseif ($fr -eq 'needs-admin') { $state = 'failed'; $detail = ($global:TK.NeedsAdminBadge + ': ' + $global:TK.NeedsAdminHow) }
                    elseif ($fr -eq 'failed') { $state = 'failed' }
                }
                'volscan'    {
                    if (-not (Test-IsAdmin)) { $state = 'failed'; $detail = ($global:TK.NeedsAdminBadge + ': ' + $global:TK.NeedsAdminHow) }
                    else { $vr = @(Invoke-VolumeScan -SkipPrompt); $bad = @($vr | Where-Object { $_.Result -ne 'NoErrorsFound' }); if ($vr.Count -eq 0) { $detail = 'No fixed NTFS drives to scan.' } elseif ($bad.Count -eq 0) { $detail = ('No file system errors found on ' + (@($vr | ForEach-Object { $_.Drive }) -join ', ') + '.') } else { $state = 'failed'; $detail = ('Check ' + (@($bad | ForEach-Object { $_.Drive + ' (' + $_.Result + ')' }) -join ', ') + '. Back up important files.') } }
                }
                'chromeai'   { Invoke-ChromeModelCleanup }
                'timecompare' {
                    $tc = Invoke-TimeCompare
                    $detail = [string]$tc.Text
                    if ($tc.Result -ne 'done') { $state = 'failed' }
                }
                'timesync'   {
                    $tr = Invoke-TimeResync -SkipPrompt
                    if ($tr -eq 'already') { $detail = 'The clock was already right. Nothing changed.' }
                    elseif ($tr -eq 'needs-admin') { $state = 'failed'; $detail = ($global:TK.NeedsAdminBadge + ': ' + $global:TK.NeedsAdminHow) }
                    elseif ($tr -eq 'sync-off') { $state = 'failed'; $detail = '"Set time automatically" is off, so there is nothing to sync with. Turn it on in Settings > Time & language.' }
                    elseif ($tr -eq 'domain') { $detail = 'The time comes from your work or school network. Left alone.' }
                    elseif ($tr -eq 'failed') { $state = 'failed' }
                }
                'trim'       { Invoke-SsdTrim -SkipPrompt }
                'hddopt'     { Invoke-HddOptimize -SkipPrompt }
                'memdiag'    { [void](Invoke-MemDiagSchedule -SkipPrompt) }
                'smb1'       {
                    $sr = Invoke-Smbv1Disable
                    if ($sr.Result -eq 'already') { $detail = 'SMBv1 was already off. Nothing changed.' }
                    elseif ($sr.Result -eq 'declined') { $detail = 'Left alone.' }
                    elseif ($sr.Result -eq 'needs-admin') { $state = 'failed'; $detail = ($global:TK.NeedsAdminBadge + ': ' + $global:TK.NeedsAdminHow) }
                    elseif ($sr.Result -eq 'ok') { $detail = $(if ($sr.RestartNeeded) { 'A restart is needed before this finishes. This toolkit will not restart the PC. You restart yourself.' } else { 'SMBv1 is off.' }) }
                    elseif ($sr.Result -eq 'partial') { $detail = $(if ($sr.RestartNeeded) { 'SMBv1 may still be on. A restart is needed before this finishes. This toolkit will not restart the PC.' } else { 'Tried to turn off SMBv1; some of it may still be on.' }) }
                    elseif ($sr.Result -eq 'failed' -or $sr.Result -eq 'noundo' -or $sr.Result -eq 'nosafe') { $state = 'failed' }
                }
                'mouseaccel' { $me = Set-MouseAccelOff; if (-not $me) { $detail = 'Already off. Nothing changed.' } }
                'repair'     {
                    $rr = Invoke-WindowsRepair -SkipPrompt
                    if ($rr.Status -eq 'needs-admin') { $state = 'failed'; $detail = ($global:TK.NeedsAdminBadge + ': ' + (Get-RepairNeedsAdminText)) }
                    elseif ($rr.Summary) {
                        $detail = ($rr.Summary.Headline + $(if ($rr.LogFile) { ' Log: ' + (Split-Path -Leaf $rr.LogFile) } else { '' }))
                        if ($rr.Summary.Level -eq 'Attention') { $state = 'failed' }
                    }
                }
                'after'      { New-SnapshotReport 'after' $false; $sync.ComparePage = New-ComparisonReport; $detail = 'Before/after report saved.' }
            }
        } catch {
            $state = 'failed'
            $detail = 'Skipped because of a problem: ' + (([string]$_.Exception.Message) -split "`r?`n")[0]
            Write-JobLog ('ERROR in window step "' + $d.Title + '": ' + $_.Exception.Message)
        }
        if ($state -eq 'done' -and -not $detail) {
            $df = [double]$sync.Freed - $f0
            if ($df -gt 0) { $detail = 'Freed ' + (Format-Bytes $df) + '.' }
            else { $detail = ($script:GuiLastLine -replace '^\[(OK|!|X)\]\s*', '') }
            if (-not $detail) { $detail = 'Done.' }
        }
        Set-GuiStep $i $state $detail
    }
    if ($sync.JobState) {
        if ($stopped) { $sync.JobState.Status = 'stopped' } else { $sync.JobState.Status = 'finished' }
        Save-JobState $sync.JobState
    }
    $before = Read-Json (Join-Path $global:TK.Session 'before.json')
    $after = $null
    if (@($Keys) -contains 'after') { $after = Read-Json (Join-Path $global:TK.Session 'after.json') }
    # Free space: from the fresh reading taken when the cleanup started (never the older BEFORE report).
    $fs = $null
    if ($after) { $fs = Get-FreeSpaceSummary (Get-SnapValue $after 'free') ([string]$after.TakenAt) } else { $fs = Get-FreeSpaceSummary }
    $res = [pscustomobject]@{
        Stopped = $stopped; Freed = [double]$sync.Freed; Session = $global:TK.Session; Compare = $sync.ComparePage
        FreeBefore = $(if ($fs) { $fs.StartFree } else { $freeStart })
        FreeAfter = $(if ($fs) { $fs.EndFree } else { Get-SystemDriveFree })
        FreeStartTime = $(if ($fs) { $fs.StartTime } else { '' })
        FreeEndTime = $(if ($fs) { $fs.EndTime } else { '' })
        GapNote = $(if ($fs) { $fs.Note } else { '' })
        StartupBefore = $(if ($after) { Get-SnapValue $before 'startup' } else { $null })
        StartupAfter = $(if ($after) { Get-SnapValue $after 'startup' } else { $null })
        Failed = @(@($sync.Steps.Values) | Where-Object { $_.State -eq 'failed' }).Count
    }
    Write-JobLog 'Window version: cleanup finished'
    return $res
}

# Check this PC: becomes the job's BEFORE report if there is none yet.
function Invoke-GuiHealth {
    # Quick check: no rough speed benchmark, no leftover-cache sizing. Does not replace the full BEFORE report.
    $dir = $global:TK.Session
    if (-not $dir) { $dir = [IO.Path]::GetTempPath() }
    $snap = Get-Snapshot 'check' $false $dir -Lite
    try { [void](Save-CheckReport $snap $dir) } catch { Write-JobLog ('Could not save the Check this PC report: ' + $_.Exception.Message) }
    return $snap
}

function Invoke-GuiGamingFix($Ids) {
    $sync.AutoYes = $true
    $out = [pscustomobject]@{ Applied = @(); Failed = @(); RefreshUndo = @(); Check = $null }
    $c = Get-GamingCheck
    if (-not (Assert-SafetyNet)) { $out.Failed += 'No restore point, so nothing was changed.'; $out.Check = $c; return $out }
    foreach ($id in @($Ids)) {
        try {
            switch ($id) {
                'refresh' {
                    foreach ($d in @(@($c.Displays) | Where-Object { $_ -and $_.MaxHz -gt $_.CurrentHz })) {
                        $e = Set-DisplayMaxRefresh $d
                        if ($e) { $out.Applied += ($d.Label + ': ' + $d.CurrentHz + ' Hz -> ' + $d.MaxHz + ' Hz'); $out.RefreshUndo += [pscustomobject]@{ Id = $e.Id; Label = $d.Label; Hz = $d.MaxHz; OldHz = $d.CurrentHz } }
                        else { $out.Failed += ('Windows would not change the refresh rate of ' + $d.Label + '.') }
                    }
                }
                'gamebar'   { Disable-GameBarCaptures; $out.Applied += 'Xbox Game Bar captures turned off' }
                'gamemode'  { Enable-GameModeSetting; $out.Applied += 'Game Mode turned on' }
                'powerplan' { Switch-GamingPowerPlan $global:TK.PlanHighPerf '*High performance*'; $out.Applied += ('Power plan: ' + (Get-ActivePowerPlan).Name) }
                'hags'      { Enable-HagsSetting; $out.Applied += 'Hardware-accelerated GPU scheduling turned on (restart needed)' }
                'mouseaccel' { $me = Set-MouseAccelOff; if ($me) { $out.Applied += 'Mouse acceleration turned off' } else { $out.Applied += 'Mouse acceleration was already off' } }
            }
        } catch { $out.Failed += ('Could not apply ' + $id + ': ' + (([string]$_.Exception.Message) -split "`r?`n")[0]) }
    }
    $out.Check = Get-GamingCheck
    return $out
}

# Reverts specific undo entries (used when you click "Go back" after a refresh-rate change).
function Undo-GuiEntries($Ids) {
    $entries = @(Read-Json $global:TK.UndoFile)
    $done = @()
    foreach ($e in $entries) {
        if ($e.Reverted) { continue }
        # A startup record only goes back with the confirmed id (separate tick + warning + confirm in the window).
        if (Test-StartupUndo $e) { if (@($Ids) -notcontains ($global:TK.StartupConfirmPrefix + $e.Id)) { continue } }
        elseif (@($Ids) -notcontains $e.Id) { continue }
        if ((Get-UndoEntryInfo $e ([bool](Test-IsAdmin))).Blocked) { Write-Warn ('Not undone (needs admin): ' + $e.Label + '. ' + $global:TK.NeedsAdminHow); continue }
        try { Undo-Entry $e; $e.Reverted = $true; Add-Action 'Undo' ('Undid: ' + $e.Label) '-'; $done += $e.Label }
        catch { Write-Bad ('Could not undo ' + $e.Label + ': ' + $_.Exception.Message) }
    }
    Save-Json $entries $global:TK.UndoFile
    return $done
}

# ---------------------------------------------------------------------
#  App Uninstaller (1.5.0): window hooks for Uninstall.ps1
# ---------------------------------------------------------------------
function Test-UninstallSkipRequested {
    if ($sync.SkipCurrent) { $sync.SkipCurrent = $false; return $true }
    return $false
}
function Test-UninstallAbortRequested { return [bool]$sync.Abort }
function Set-UninstallProgress([int]$Index, [string]$State, [string]$Detail) {
    $sync.Steps[$Index] = @{ State = $State; Detail = $Detail }
    $sync.StepIndex = $Index
}
function Select-UninstallLeftovers($Items) {
    $rows = @()
    for ($i = 0; $i -lt @($Items).Count; $i++) {
        $it = $Items[$i]
        $rows += @{ Number = ($i + 1); AppName = [string]$it.AppName; Kind = [string]$it.Kind; Path = [string]$it.Path; Bytes = [double]$it.Bytes; Strong = [bool]$it.Strong; Reason = [string]$it.Reason }
    }
    $a = [string](Request-GuiAnswer 'leftovers' @{ Items = $rows })
    if (-not $a) { return @() }
    $out = @()
    foreach ($n in @($a -split ',' | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ })) { if ($n -ge 1 -and $n -le @($Items).Count) { $out += $Items[$n - 1] } }
    return $out
}

# Reads the list again in the worker, finds the ticked apps by Id, and checks
# protection again before anything runs.
function Invoke-GuiUninstall($Ids) {
    $all = @(Get-InstalledApps -NoMeasure)
    $pick = @()
    foreach ($id in @($Ids)) {
        $a = @($all | Where-Object { $_.Id -eq $id }) | Select-Object -First 1
        if (-not $a) { continue }
        if ($a.Protected) { Write-Warn ($a.Name + ' is protected and was not uninstalled.'); continue }
        $pick += $a
    }
    $res = Invoke-Uninstaller $pick $all
    $sync.StepIndex = -1
    return [pscustomobject]@{
        Removed = $res.Removed; Skipped = $res.Skipped; Failed = $res.Failed; Stopped = $res.Stopped
        LeftoverFreed = $res.LeftoverFreed; LeftoverFailed = @($res.LeftoverFailed); Report = $res.Report
        Lines = @($res.Results | ForEach-Object { $_.Name + ': ' + $_.Message })
    }
}

# Strong GPU for games (1.6.0): writes only the rows the user ticked, each with undo first.
function Invoke-GuiGpuPref($Rows) {
    $out = [pscustomobject]@{ Applied = @(); Skipped = @(); Check = $null }
    foreach ($r in @($Rows | Where-Object { $_ })) {
        $e = $null
        try { $e = Set-GpuPreferenceWithUndo $r } catch { }
        if ($e) { $out.Applied += [string]$r.Name } else { $out.Skipped += [string]$r.Name }
    }
    $out.Check = Get-GamingCheck
    return $out
}

function Invoke-GuiTask([string]$Task, $Arg) {
    if ((Get-Command Test-IsGuiChangeTask -ErrorAction SilentlyContinue) -and (Test-IsGuiChangeTask $Task)) {
        if ((Get-Command Test-IsToolkitApplyBlocked -ErrorAction SilentlyContinue) -and (Test-IsToolkitApplyBlocked)) {
            return [pscustomobject]@{ Blocked = $true; Message = 'Changes are blocked in this read-only session. Checks and reports still work.' }
        }
        if ($Task -notmatch '^undo' -and (Get-Command Test-IsNeverTouchChangeBlocked -ErrorAction SilentlyContinue) -and (Test-IsNeverTouchChangeBlocked $Task)) {
            return [pscustomobject]@{ Blocked = $true; Message = (Get-NeverTouchBlockedText) }
        }
    }
    switch ($Task) {
        'cleanup'     { return (Invoke-GuiCleanup $Arg) }
        'health'      { return (Invoke-GuiHealth) }
        'spacemeasure' { return (Get-SpaceReport ([double]$global:TK.SpaceMaxSecondsFull)) }
        'gamingcheck' { return (Get-GamingCheck) }
        'gamingfix'   { return (Invoke-GuiGamingFix $Arg) }
        'undoids'     { return (Undo-GuiEntries $Arg) }
        'undo'        { $sync.AutoYes = $true; Invoke-Undo -SkipStartup; return $true }
        'startuplist' { return @(Get-StartupItems) }
        'updatecheck' { return (Get-PendingUpdates $true) }
        'copyreport'  { return (Copy-ReportToDesktop ([string]$Arg) 'before and after') }
        'applist'     { return @(Get-InstalledApps) }
        'uninstall'   { return (Invoke-GuiUninstall $Arg) }
        'gpuprefscan'  { return @(Get-GpuPrefRows) }
        'gpuprefapply' { return (Invoke-GuiGpuPref $Arg) }
        'appdatascan'   { return @(Get-OldAppDataRows) }
        'appdataremove' { return (Remove-OldAppData $Arg) }
        'netcheck'      { return (Get-ConnectionCheck) }
        'repaircheck'   { return (Invoke-WindowsRepair -CheckOnly) }
        'analyzestore'  { return (Invoke-AnalyzeComponentStore) }
        'winreenable'   { return (Invoke-WinReEnable) }
        'defenderscan'  { return (Invoke-DefenderQuickScan) }
        'wifireport'    { return (Get-WifiReportScan -Generate) }
        'batteryreport' { return (Invoke-BatteryReport) }
        'printerspooler' { return (Invoke-SpoolerRestart -SkipPrompt) }
        'printerqueue'   { return (Invoke-PrintQueueClear -SkipPrompt) }
        'backuppreview'  { return (Get-BackupFirstPreview @($Arg.Names) ([string]$Arg.Root)) }
        'backupfirst'    { return (Invoke-BackupFirst $Arg -Confirmed) }
        default       { throw ('Unknown task: ' + $Task) }
    }
}
