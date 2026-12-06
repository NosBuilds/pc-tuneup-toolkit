# =====================================================================
#  UndoLib.ps1 - reverts what this toolkit recorded in undo.json:
#    - startup apps turned off   (restores the exact original value)
#    - power plan                (switches back, deletes a plan we created)
#    - Game Mode / GPU scheduling / Game Bar (restores original registry value)
#    - monitor refresh rate      (switches back to the original Hz)
#    - scheduled logon/boot tasks (re-enables the task)
#    - Chrome/Edge background policies and network adapter power-saving
#    - hibernation turned off   (turns it back on: powercfg /h on)
#    - Chrome on-device AI model policy (restores the policy only; the
#      deleted model folder cannot be put back)
#    - Fast Startup turned off (puts back the exact HiberbootEnabled value)
#    - restore points turned on (turns them back off, puts back the old size)
#    - USB selective suspend turned off while plugged in (puts back the
#      exact old value for that power plan)
#    - registry leftovers of uninstalled apps (imports the .reg file saved
#      in the job folder before the key was deleted)
#  Temp files / Recycle Bin / uninstalled apps / deleted leftover folders
#  cannot be "undone" this way;
#  for everything else there is the System Restore point.
# =====================================================================

function Undo-Entry($E) {
    switch ($E.Type) {
        'StartupApproved' {
            if ([string]::IsNullOrEmpty($E.OriginalHex)) { Remove-RegValue $E.Key $E.ValueName }
            else { Set-RegValue $E.Key $E.ValueName (ConvertFrom-Hex $E.OriginalHex) 'Binary' }
        }
        'PowerPlan' {
            $target = [string]$E.OriginalGuid
            $plans = @(Get-PowerPlans)
            if ($plans.Count -eq 0) { throw 'Could not list power plans, so the original plan was left alone.' }
            $exists = @($plans | Where-Object { $_.Guid -eq $target }).Count -gt 0
            if (-not $exists) {
                $target = $global:TK.PlanBalanced
                Write-Warn 'The original power plan is no longer on this PC. Switching to Balanced instead.'
            }
            powercfg /setactive $target 2>$null | Out-Null
            if ((Get-ActivePowerPlan).Guid -ne $target) { throw 'Windows did not switch the power plan back.' }
            if ($E.CreatedGuid) { powercfg /delete $E.CreatedGuid 2>$null | Out-Null }
        }
        'RegistryDword' {
            if ($null -eq $E.OriginalValue) { Remove-RegValue $E.Key $E.ValueName }
            else { Set-RegValue $E.Key $E.ValueName ([int]$E.OriginalValue) 'DWord' }
        }
        'RefreshRate' {
            Initialize-DisplayApi
            $code = [NosTK.DisplayApi]::SetRefreshRate([string]$E.Device, [int]$E.OriginalHz)
            if ($code -ne 0 -and $code -ne 1) { throw ('Windows would not switch the monitor back to ' + $E.OriginalHz + ' Hz (code ' + $code + ').') }
        }
        'ScheduledTask' {
            if (-not (Get-Command -Name Enable-ScheduledTask -ErrorAction SilentlyContinue)) { throw 'This Windows edition cannot change scheduled tasks from this toolkit.' }
            Enable-ScheduledTask -TaskPath ([string]$E.TaskPath) -TaskName ([string]$E.TaskName) -ErrorAction Stop | Out-Null
        }
        'NetAdapterPower' {
            if (-not (Get-Command -Name Set-NetAdapterPowerManagement -ErrorAction SilentlyContinue)) { throw 'This Windows edition cannot change network adapter power settings from this toolkit.' }
            $name = [string]$E.AdapterName
            if (-not $name) { throw 'Undo record is missing the adapter name.' }
            Set-NicPowerSnapshot $name $E.OriginalAllowTurnOff $E.OriginalSelectiveSuspend
        }
        'Hibernate' {
            if ($E.OriginalEnabled) {
                $r = Invoke-PowerCfg @('/h', 'on')
                if ($r.ExitCode -ne 0) { throw ('Windows would not turn hibernation back on: ' + $r.Output) }
            }
        }
        'ChromeModelPolicy' {
            if ($null -eq $E.OriginalValue) { Remove-RegValue $E.Key $E.ValueName }
            else { Set-RegValue $E.Key $E.ValueName ([int]$E.OriginalValue) 'DWord' }
            Write-Info 'Chrome policy put back. The deleted AI model folder cannot be restored, but Chrome downloads the model again by itself now that the policy no longer blocks it.'
        }
        'RegistryKeyRestore' {
            $f = [string]$E.RegFile
            if (-not $f -or -not (Test-Path -LiteralPath $f)) { throw ('The saved .reg file is missing: ' + $f) }
            $r = Invoke-RegExe @('import', $f)
            if ($r.ExitCode -ne 0) { throw ('Windows would not import ' + (Split-Path -Leaf $f) + ': ' + $r.Output) }
            Write-Info 'Registry leftover put back. The app itself stays uninstalled; reinstall it to use it again.'
        }
        'GpuPreference' { Undo-GpuPreferenceEntry $E }
        'MouseAccel'    { Restore-MouseAccel $E }
        'CheckupReminder' { Undo-LegacyCheckupReminder $E }
        'FastStartup'   { Restore-FastStartup $E }
        'RestoreProtection' { Restore-RestoreProtection $E }
        'UsbSelectiveSuspend' { Restore-UsbSuspend $E }
        'WinReEnable' { if (-not (Restore-WinReEnable $E)) { throw 'Windows did not turn Recovery back off.' } }
        'Smbv1Disable' { if (-not (Restore-Smbv1Disable $E)) { throw 'Windows did not put SMBv1 back.' } }
        'MemDiagSchedule' { if (-not (Restore-MemDiagSchedule $E)) { throw 'Windows did not cancel the scheduled Memory Diagnostic.' } }
        default { throw ('Unknown undo type: ' + $E.Type) }
    }
}

# 2.2.0: undoing a startup change (an app or logon/boot task the toolkit stopped from
# starting with Windows) turns it back ON at startup. It is never part of "undo all":
# each one has to be picked on its own and confirmed after this warning.
function Test-StartupUndo($E) { return ($E -and @('StartupApproved', 'ScheduledTask') -contains [string]$E.Type) }
function Get-StartupUndoName($E) {
    $n = ([string]$E.Label) -replace '^\s*(Startup|Scheduled task)\s*:\s*', ''
    $n = $n.Trim(); if (-not $n) { $n = 'this item' }
    return $n
}
function Get-StartupUndoWarning($E) { return ('This turns ' + (Get-StartupUndoName $E) + ' back on at Windows startup.') }
# Ids sent by the window for a startup record must carry this prefix, which only the
# separate tick + confirm path adds. A bare id never undoes a startup record.
$global:TK.StartupConfirmPrefix = 'confirmed-startup:'

function Invoke-Undo([switch]$SkipStartup) {
    Write-Title 'Undo toolkit changes'
    # Pick which job to undo (default = current / newest).
    $dirs = @(Get-SessionDirs | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'undo.json') })
    $other = @(Get-OtherPcUndoJobs)
    foreach ($o in $other) { Write-Warn ('Not offered: ' + $o.Job + ' has ' + (Format-Count $o.Pending 'recorded change') + ' made on a PC named ' + $o.PcName + '. Undo only works on the PC named on the job.') }
    if ($dirs.Count -eq 0) { Write-Info 'No undo records found for this PC. Nothing to undo with this tool.'; Show-RestorePointHelp; return }
    $dir = $dirs[0].FullName
    if ($global:TK.Session -and (Test-Path -LiteralPath (Join-Path $global:TK.Session 'undo.json'))) { $dir = $global:TK.Session }
    if ($dirs.Count -gt 1) {
        Write-Info 'Jobs with undo records on this PC:'
        for ($i = 0; $i -lt $dirs.Count; $i++) { Write-Info ('  {0}. {1}' -f ($i + 1), $dirs[$i].Name) }
        $c = Read-Host ('  Which job? Enter = ' + (Split-Path -Leaf $dir))
        if ($c -match '^\d+$' -and [int]$c -ge 1 -and [int]$c -le $dirs.Count) { $dir = $dirs[[int]$c - 1].FullName }
    }
    if ($global:TK.Session -ne $dir) { Set-Session $dir }

    $entries = @(Read-Json $global:TK.UndoFile)
    $todo = @($entries | Where-Object { -not $_.Reverted })
    if ($todo.Count -eq 0) { Write-Good 'Everything recorded in this job has already been undone.'; Show-RestorePointHelp; return }
    Write-Info 'These changes can be put back:'
    $isAdm = [bool](Test-IsAdmin)
    foreach ($e in $todo) { $ui0 = Get-UndoEntryInfo $e $isAdm; Write-Info ('  - ' + $e.Label + '   (' + $e.Time + ')' + $(if ($ui0.Blocked) { '   [' + $global:TK.NeedsAdminBadge + ']' } elseif (Test-StartupUndo $e) { '   [startup item: asked on its own]' } else { '' })) }
    $nu = @(Get-NotUndoableActions (Get-Actions))
    if ($nu.Count -gt 0) {
        Write-Info 'Also done in this job, not undoable here:'
        foreach ($a in $nu) { Write-Info ('  - ' + $a.What + '   [' + (Get-NotUndoableKindText $a.Kind) + ']' + $(if ($a.Kind -ne 'nothing' -and $a.How) { ' ' + $a.How } else { '' })) }
    }
    $otherUser = @($todo | Where-Object { $_.User -and $_.User -ne $env:USERNAME -and ($_.Key -like 'HKCU:*' -or $_.Type -eq 'StartupApproved') })
    if ($otherUser.Count -gt 0) {
        Write-Warn ('Some changes were made while signed in as "' + $otherUser[0].User + '", but this is "' + $env:USERNAME + '".')
        Write-Warn 'Per-user settings (startup apps for "This user", Game Mode) only undo correctly from that account.'
    }
    $plain = @($todo | Where-Object { -not (Test-StartupUndo $_) })
    $startup = @($todo | Where-Object { Test-StartupUndo $_ })
    $allYes = $false
    if ($plain.Count -gt 0) {
        $q = 'Undo ALL of these?'; if ($startup.Count -gt 0) { $q = 'Undo all of these except the startup items (those are asked one by one next)?' }
        $allYes = [bool](Read-YesNo $q)
    }
    $startupYes = @{}
    foreach ($e in $startup) {
        if ((Get-UndoEntryInfo $e $isAdm).Blocked) { continue }
        if ($SkipStartup) { Write-Warn ('Not undone: ' + $e.Label + '. ' + (Get-StartupUndoWarning $e) + ' Tick it on its own in the undo centre to do that.'); continue }
        Write-Warn (Get-StartupUndoWarning $e)
        if (Read-YesNo ('Turn ' + (Get-StartupUndoName $e) + ' back on at Windows startup?') $false) { $startupYes[[string]$e.Id] = $true }
        else { Write-Info ('Left off: ' + (Get-StartupUndoName $e) + ' still does not start with Windows.') }
    }
    if (-not $allYes -and $startupYes.Count -eq 0) { Write-Info 'Nothing changed.'; Show-RestorePointHelp; return }

    # newest first (reverse of the order they were recorded)
    for ($i = $entries.Count - 1; $i -ge 0; $i--) {
        $e = $entries[$i]
        if ($e.Reverted) { continue }
        if (Test-StartupUndo $e) { if (-not $startupYes.ContainsKey([string]$e.Id)) { continue } }
        elseif (-not $allYes) { continue }
        $ui = Get-UndoEntryInfo $e $isAdm
        if ($ui.Blocked) { Write-Warn ('Not undone (needs admin): ' + $e.Label + '. ' + $global:TK.NeedsAdminHow); continue }
        try {
            Undo-Entry $e
            $e.Reverted = $true
            Write-Good ('Undone: ' + $e.Label)
            Add-Action 'Undo' ('Undid: ' + $e.Label) '-'
            try { if (Get-Command Add-VisitLogUndone -ErrorAction SilentlyContinue) { [void](Add-VisitLogUndone $e.Label) } } catch { }
        } catch {
            Write-Bad ('Could not undo ' + $e.Label + ': ' + $_.Exception.Message)
        }
    }
    Save-Json $entries $global:TK.UndoFile
    Write-Info 'Restart the PC so startup and GPU settings fully go back.'
    Show-RestorePointHelp
}

function Show-RestorePointHelp {
    Write-Host ''
    $rp = $null
    if ($global:TK.Session) { $rp = Read-Json (Join-Path $global:TK.Session 'restorepoint.json') }
    if ($rp -and ($rp.Created -or ($rp.PSObject.Properties['Reused'] -and $rp.Reused))) { Write-Info ('Full rollback: System Restore point "' + $rp.Description + '" (' + $rp.Time + ').') }
    else { Write-Info 'Full rollback: use a System Restore point (look for "PC Tune-up Toolkit before changes").' }
    Write-Info 'System Restore puts back Windows settings, apps and drivers. It does NOT touch personal files.'
    Write-Info 'Removed Store apps may need reinstalling from the Microsoft Store.'
    if (Read-YesNo 'Open System Restore now?') { Start-Process (Join-Path $env:SystemRoot 'System32\rstrui.exe') }
}

# =====================================================================
#  2.2.0 undo centre helpers (pure: tests feed them sample records)
# =====================================================================
# What undoing one record does, whether it needs admin, and what it cannot put back.
function Get-UndoEntryInfo($E, [bool]$IsAdmin) {
    $key = ''; if ($null -ne $E.PSObject.Properties['Key']) { $key = [string]$E.Key }
    $hklm = ($key -like 'HKLM:*')
    $what = ''; $note = ''; $admin = $false
    switch ([string]$E.Type) {
        'StartupApproved'   { $what = 'Lets the app start with Windows again.'; $admin = $hklm }
        'PowerPlan'         { $what = 'Switches back to the power plan you had before.' }
        'RegistryDword'     { $what = 'Puts back the exact old setting.'; $admin = $hklm }
        'RefreshRate'       { $what = 'Sets the monitor back to its old refresh rate.' }
        'ScheduledTask'     { $what = 'Turns the scheduled task back on.'; $admin = $true }
        'NetAdapterPower'   { $what = 'Puts back the network adapter''s power-saving settings.'; $admin = $true }
        'Hibernate'         { $what = 'Turns hibernation back on (Windows makes a new hiberfil.sys).'; $admin = $true }
        'ChromeModelPolicy' { $what = 'Removes or restores the Chrome policy.'; $note = 'The deleted AI model folder cannot be put back; Chrome downloads it again by itself.'; $admin = $hklm }
        'RegistryKeyRestore' { $what = 'Imports the saved registry key back.'; $note = 'The app itself stays uninstalled.'; $admin = -not ($key -like 'HKCU:*') }
        'GpuPreference'     { $what = 'Puts back the app''s old graphics setting.' }
        'MouseAccel'        { $what = 'Turns "Enhance pointer precision" back to how it was.' }
        'FastStartup'       { $what = 'Puts back the exact old Fast Startup value.'; $admin = $true }
        'RestoreProtection' { $what = 'Turns restore points back off and puts back the old size.'; $note = 'Windows can delete the restore points on that drive when it is turned off.'; $admin = $true }
        'UsbSelectiveSuspend' { $what = 'Puts back USB selective suspend for that power plan.' }
        'WinReEnable'        { $what = 'Turns the Windows Recovery Environment back off (reagentc /disable).'; $note = 'Reset this PC and Advanced startup may not work until Recovery is turned on again.'; $admin = $true }
        'Smbv1Disable'       { $what = 'Turns SMBv1 back on the same way this toolkit turned it off.'; $note = 'A very old NAS, printer, or scanner that needs SMBv1 can connect again. A restart may be needed; this toolkit will not restart the PC.'; $admin = $true }
        'MemDiagSchedule'    { $what = 'Cancels the scheduled Windows Memory Diagnostic so it does not run at the next restart.'; $note = 'If you already restarted, the test may already have run.'; $admin = $true }
        'CheckupReminder'    { $what = 'Removes the old 3.7 checkup reminder task so it no longer opens the toolkit.'; $note = '3.8 no longer has a reminder; this only cleans up one made by 3.7.' }
        default             { $what = 'Puts back the recorded old value.'; $admin = $true }
    }
    $sw = ''; if (Test-StartupUndo $E) { $sw = Get-StartupUndoWarning $E }
    return [pscustomobject]@{ What = $what; Note = $note; NeedsAdmin = $admin; Blocked = ($admin -and -not $IsAdmin); StartupWarning = $sw; Separate = [bool]$sw }
}

# Things done in a job that have no undo record: listed plainly, never hidden.
# Kind: 'nothing' (nothing to undo: caches, scans), 'never' (can't be undone), 'manual' (undo by hand).
function Get-NotUndoableActions($Actions) {
    $out = @()
    foreach ($a in @($Actions)) {
        if (-not $a) { continue }
        $how = [string]$a.HowToUndo; $cat = [string]$a.Category
        if ($cat -eq 'Undo' -or $how -match '^Undo option in this toolkit|^Undo imports') { continue }
        $kind = 'manual'
        if ($how -match '^(Not needed|Nothing to undo)') { $kind = 'nothing' }
        elseif ($how -match '^Cannot') { $kind = 'never' }
        $out += [pscustomobject]@{ What = [string]$a.What; How = $how; Kind = $kind; Time = [string]$a.Time }
    }
    return $out
}

function Get-NotUndoableKindText([string]$Kind) {
    switch ($Kind) { 'nothing' { return 'Nothing to undo' } 'never' { return 'Can''t be undone' } default { return 'Undo by hand' } }
}

# Job folders made under another PC name that still have changes recorded. They are
# never offered for undo (undo only runs on the PC named on the job); listed so nothing is hidden.
function Get-OtherPcUndoJobs {
    $out = @()
    $mine = [string]$env:COMPUTERNAME
    foreach ($d in @(Get-ChildItem -LiteralPath $global:TK.Reports -Directory -ErrorAction SilentlyContinue)) {
        if ($d.Name -notmatch '^(.+)_\d{4}-\d{2}-\d{2}_\d{4}$') { continue }
        $pc = $matches[1]
        if ($pc -eq $mine) { continue }
        $u = Join-Path $d.FullName 'undo.json'
        if (-not (Test-Path -LiteralPath $u)) { continue }
        $n = @(@(Read-Json $u) | Where-Object { $_ -and -not $_.Reverted }).Count
        if ($n -gt 0) { $out += [pscustomobject]@{ Job = $d.Name; PcName = $pc; Pending = $n } }
    }
    return $out
}

# Totals across every job folder: how many recorded changes are still in place.
function Get-UndoCentreTotals($Jobs, [bool]$IsAdmin, $OtherPc = @()) {
    $pending = 0; $blocked = 0; $jobsWith = 0; $sep = 0
    foreach ($j in @($Jobs)) {
        $p = @(@($j.Entries) | Where-Object { $_ -and -not $_.Reverted })
        if ($p.Count -gt 0) { $jobsWith++ }
        $pending += $p.Count
        $blocked += @($p | Where-Object { (Get-UndoEntryInfo $_ $IsAdmin).Blocked }).Count
        $sep += @($p | Where-Object { (Test-StartupUndo $_) -and -not (Get-UndoEntryInfo $_ $IsAdmin).Blocked }).Count
    }
    $t = ''
    if ($pending -eq 0) { $t = 'Nothing recorded by this toolkit is waiting to be undone.' }
    else {
        $t = (Format-Count $pending 'recorded change') + ' can be undone' + $(if ($jobsWith -gt 1) { ' across ' + $jobsWith + ' jobs' } else { '' }) + '.'
        if ($blocked -gt 0) { $t += ' ' + (Format-Count $blocked 'of them' 'of them') + ' ' + (Select-Plural $blocked 'needs' 'need') + ' admin. ' + $global:TK.NeedsAdminHow }
        if ($sep -gt 0) { $t += ' ' + (Format-Count $sep 'startup item') + ' ' + (Select-Plural $sep 'is' 'are') + ' not part of "Undo changes": undoing turns ' + (Select-Plural $sep 'it' 'them') + ' back on at Windows startup, so each one has to be ticked and confirmed on its own.' }
    }
    $op = @(@($OtherPc) | Where-Object { $_ })
    if ($op.Count -gt 0) {
        $on = 0; foreach ($o in $op) { $on += [int]$o.Pending }
        $names = @($op | ForEach-Object { $_.PcName } | Select-Object -Unique)
        $t += ' Not listed: ' + (Format-Count $on 'recorded change') + ' from ' + (Format-Count $op.Count 'job') + ' made on a PC named ' + (Join-AndList $names) + '. Undo only works on the PC named on the job, so ' + (Select-Plural $on 'it is' 'they are') + ' not offered here. If this PC was renamed, change ' + (Select-Plural $on 'it' 'them') + ' back by hand or use System Restore.'
    }
    $t += ' Only changes this toolkit recorded are listed; anything changed another way is not.'
    return [pscustomobject]@{ Pending = $pending; Blocked = $blocked; Separate = $sep; Jobs = $jobsWith; Text = $t }
}

# 3.8.0 removed the checkup reminder. Undo entries written by 3.7 still work:
# undoing "created a reminder" deletes that one task by its exact name.
function Undo-LegacyCheckupReminder($E) {
    $name = 'PC Tune-up Toolkit checkup reminder'
    try { if ($E -and $E.TaskName -and [string]$E.TaskName -like 'PC Tune-up Toolkit*') { $name = [string]$E.TaskName } } catch { }
    & schtasks.exe /Query /TN $name 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-Info 'The old checkup reminder is already gone.'; return }
    & schtasks.exe /Delete /TN $name /F 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Windows did not remove the old checkup reminder.' }
    Write-Info 'The old checkup reminder was removed.'
}
