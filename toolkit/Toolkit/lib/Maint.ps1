#  Maint.ps1 - 2.4.0 batch 1. Built-in Windows tools only.
#  Memory Diagnostic results + optional next-restart schedule (never auto-reboot),
#  SMBv1 report + optional disable with undo (never SMBv2/v3 or signing),
#  Defender quick scan (only when Defender is the active antivirus),
#  HDD-only Optimize-Volume -Defrag, and the official wireless network report.
#  Optional changes stay off unless ticked. Language-neutral reads; "not read"
#  instead of guessing.

$global:TK.MemDiagNextRestartLine = 'Runs on your next restart. You restart yourself.'
$global:TK.SmbFeatureNames = @('SMB1Protocol', 'SMB1Protocol-Client', 'SMB1Protocol-Server')


# ---------------------------------------------------------------------
#  Shared helpers
# ---------------------------------------------------------------------
function Get-NativeText($Output) {
    return ((@($Output) | ForEach-Object { [string]$_ }) -join "`n")
}

function Protect-WifiPrivateText([string]$Text) {
    $t = [string]$Text
    if (-not $t) { return $t }
    $t = [regex]::Replace($t, '(?i)\bSSID\s*[:=]\s*("[^"]+"|[^\s,;<]+)', 'SSID: [network name hidden]')
    $t = [regex]::Replace($t, '(?i)(?<![0-9A-F:-])[0-9A-F]{2}([-:])(?:[0-9A-F]{2}\1){4}[0-9A-F]{2}(?![0-9A-F:-])', '[MAC hidden]')
    $t = [regex]::Replace($t, '(?i)(MAC\W{0,3})[0-9A-F]{12}\b', '${1}[MAC hidden]')
    $t = [regex]::Replace($t, '(?i)\bBSSID\s*[:=]\s*[0-9A-F:.-]+', 'BSSID: [MAC hidden]')
    return $t
}

function Test-FeatureEnabledState($State) {
    $s = [string]$State
    return ($s -eq 'Enabled' -or $s -eq 'EnablePending')
}

# Rewrites one already-saved undo row (same Id). Add-UndoEntry always appends a new Id, so it must not be used to refresh Changed* fields.
function Save-UndoEntryUpdate($Entry) {
    if (-not $Entry -or -not $Entry.Id -or -not $global:TK.UndoFile) { return }
    $list = @(Read-Json $global:TK.UndoFile)
    $out = @()
    $found = $false
    foreach ($e in $list) {
        if ($e.Id -eq $Entry.Id) { $out += $Entry; $found = $true }
        else { $out += $e }
    }
    if ($found) { Save-Json $out $global:TK.UndoFile }
}


# ---------------------------------------------------------------------
#  Memory Diagnostic
# ---------------------------------------------------------------------
function ConvertFrom-MemDiagEvent($LogEvent) {
    if (-not $LogEvent) { return $null }
    $msg = ''
    try { $msg = [string]$LogEvent.Message } catch { $msg = '' }
    $msg = $msg.Trim()
    $levelNum = $null
    try { $levelNum = [int]$LogEvent.Level } catch { }
    $when = $null
    try { $when = [datetime]$LogEvent.TimeCreated } catch { }
    $id = $null
    try { $id = [int]$LogEvent.Id } catch { }
    $status = 'OK'
    $resultLevel = 'Unknown'
    if (-not $msg) {
        $status = 'NotRead'
        $resultLevel = 'Unknown'
        $msg = 'The last Memory Diagnostic event had no readable wording. The result is not read.'
    } else {
        # Event Level is language-neutral: 1-3 = problem, 4 = information.
        if ($levelNum -ge 1 -and $levelNum -le 3) { $resultLevel = 'Attention' }
        elseif ($levelNum -eq 4) { $resultLevel = 'Good' }
        else { $resultLevel = 'Unknown' }
    }
    return [pscustomobject]@{
        Status = $status
        ResultLevel = $resultLevel
        Message = $msg
        EventId = $id
        EventLevel = $levelNum
        Time = $when
    }
}

function Get-MemDiagScan {
    $events = @()
    $err = ''
    $queries = @(
        @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-MemoryDiagnostics-Results' },
        @{ LogName = 'System'; ProviderName = 'MemoryDiagnostics-Results' },
        @{ LogName = 'Microsoft-Windows-MemoryDiagnostics-Results/Debug' },
        @{ LogName = 'Microsoft-Windows-MemoryDiagnostics-Results/Operational' }
    )
    foreach ($q in $queries) {
        try {
            $events += @(Get-WinEvent -FilterHashtable $q -MaxEvents 8 -ErrorAction Stop)
        } catch {
            $m = [string]$_.Exception.Message
            if (Test-DeniedText $m) { $err = 'NeedsAdmin' }
        }
    }
    $parsed = @($events | ForEach-Object { ConvertFrom-MemDiagEvent $_ } | Where-Object { $_ })
    $last = @($parsed | Sort-Object Time -Descending | Select-Object -First 1) | Select-Object -First 1
    $sched = Get-MemDiagScheduleState
    $status = 'NoResult'
    if ($err -eq 'NeedsAdmin' -and -not $last) { $status = 'NeedsAdmin' }
    elseif ($last) { $status = $last.Status }
    return [pscustomobject]@{
        Status = $status
        Last = $last
        Schedule = $sched
        TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    }
}

function Get-MemDiagScheduleState {
    $exe = Get-System32Exe 'bcdedit.exe'
    $r = $null
    try { $r = Invoke-NativeTimed $exe @('/enum', '{current}') 15 } catch {
        if (Test-DeniedText ([string]$_.Exception.Message)) { return [pscustomobject]@{ Status = 'NeedsAdmin'; Scheduled = $null; Message = 'Whether a Memory Diagnostic is scheduled was not read (needs admin).' } }
        return [pscustomobject]@{ Status = 'NotRead'; Scheduled = $null; Message = 'Whether a Memory Diagnostic is scheduled was not read.' }
    }
    if (-not $r -or ($r.ExitCode -ne 0 -and (Test-DeniedText (Get-NativeText $r.Lines)))) {
        return [pscustomobject]@{ Status = 'NeedsAdmin'; Scheduled = $null; Message = 'Whether a Memory Diagnostic is scheduled was not read (needs admin).' }
    }
    $r2 = $null
    try { $r2 = Invoke-NativeTimed $exe @('/enum', '{bootmgr}') 15 } catch { }
    $txt = ((Get-NativeText $(if ($r) { $r.Lines })) + "`n" + (Get-NativeText $(if ($r2) { $r2.Lines })))
    # bootsequence is a one-time next-boot list. The identifier is language-neutral.
    $scheduled = $false
    if ($txt -match '(?i)bootsequence') {
        if ($txt -match '(?i)\{memdiag\}') { $scheduled = $true }
        elseif ($txt -match '(?i)memdiag|memtest') { $scheduled = $true }
    }
    return [pscustomobject]@{ Status = 'OK'; Scheduled = $scheduled; Message = '' }
}

function Get-MemDiagVerdict($Scan) {
    $sub = 'This check only reads the official Memory Diagnostic log. A clean result does not prove the memory is perfect, and a problem result does not name the exact stick. Optional: schedule the built-in test for your next restart (off unless you tick it). ' + $global:TK.MemDiagNextRestartLine + ' This toolkit never restarts the PC.'
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Lines = @('The Memory Diagnostic check did not run.'); Sub = $sub; NeedsAdmin = $false } }
    $lines = @()
    $level = 'Unknown'
    $na = $false
    if ($Scan.Status -eq 'NeedsAdmin' -and -not $Scan.Last) {
        $lines += 'The Memory Diagnostic log was not read (needs admin). That does not mean the memory is fine.'
        $na = $true
    } elseif (-not $Scan.Last -or $Scan.Status -eq 'NoResult') {
        $lines += 'No Memory Diagnostic result was found. That does not mean the memory is fine.'
        $level = 'Unknown'
    } elseif ($Scan.Last.Status -eq 'NotRead') {
        $lines += $Scan.Last.Message
        $level = 'Unknown'
    } else {
        $level = $Scan.Last.ResultLevel
        if ($Scan.Last.Time) { $lines += ('Last Memory Diagnostic: ' + (Get-Date $Scan.Last.Time -Format 'yyyy-MM-dd HH:mm:ss') + '.') }
        else { $lines += 'Last Memory Diagnostic:' }
        $lines += ('Windows'' wording: ' + $Scan.Last.Message)
    }
    if ($Scan.Schedule) {
        if ($Scan.Schedule.Status -eq 'NeedsAdmin') { $lines += $Scan.Schedule.Message; $na = $true }
        elseif ($Scan.Schedule.Status -eq 'OK' -and $Scan.Schedule.Scheduled -eq $true) { $lines += ('A Memory Diagnostic is already scheduled. ' + $global:TK.MemDiagNextRestartLine) }
    }
    return [pscustomobject]@{ Level = $level; Lines = $lines; Sub = $sub; NeedsAdmin = $na }
}

function Get-MemDiagCard($Scan) {
    $v = Get-MemDiagVerdict $Scan
    return @{ Title = 'Memory Diagnostic'; Level = $v.Level; Text = ($v.Lines -join ' '); Sub = $v.Sub; Buttons = @(); NeedsAdmin = [bool]$v.NeedsAdmin }
}

function Get-MemDiagPickerSub {
    return ('Optional, off unless you tick it. Schedules Windows Memory Diagnostic (mdsched / bootsequence {memdiag}) for your next restart. ' + $global:TK.MemDiagNextRestartLine + ' This toolkit never restarts the PC. The test can take a while, and you cannot use the PC while it runs. Needs admin.')
}

function Invoke-MemDiagSchedule([switch]$SkipPrompt) {
    Write-Title 'Schedule Windows Memory Diagnostic (optional)'
    Write-Info $global:TK.MemDiagNextRestartLine
    Write-Info 'This toolkit never restarts the PC. The test can take a while, and you cannot use the PC while it runs.'
    if (-not (Test-IsAdmin)) { Write-Warn ('This needs administrator rights, so it was skipped. ' + $global:TK.NeedsAdminHow); return [pscustomobject]@{ Result = 'needs-admin' } }
    $st = Get-MemDiagScheduleState
    if ($st.Status -eq 'OK' -and $st.Scheduled -eq $true) { Write-Good ('A Memory Diagnostic is already scheduled. ' + $global:TK.MemDiagNextRestartLine); return [pscustomobject]@{ Result = 'already' } }
    if (-not $SkipPrompt) {
        $q = 'Schedule Windows Memory Diagnostic for your next restart? ' + $global:TK.MemDiagNextRestartLine + ' This toolkit will not restart the PC.'
        if (-not (Read-YesNo $q $false)) { Write-Info 'Left alone.'; return [pscustomobject]@{ Result = 'declined' } }
    }
    if (-not (Assert-SafetyNet)) { return [pscustomobject]@{ Result = 'nosafe' } }
    $exe = Get-System32Exe 'bcdedit.exe'
    $chk = Invoke-NativeTimed $exe @('/enum', '{memdiag}') 15
    $chkText = Get-NativeText $(if ($chk) { $chk.Lines })
    if (-not $chk -or $chk.ExitCode -ne 0 -or $chkText -notmatch '(?i)\{memdiag\}') {
        Write-Warn 'Windows Memory Diagnostic is not on this PC''s boot menu, so nothing was scheduled.'
        return [pscustomobject]@{ Result = 'missing' }
    }
    $entry = [pscustomobject]@{ Type = 'MemDiagSchedule'; Label = 'Windows Memory Diagnostic (scheduled for next restart)' }
    try { Add-UndoEntry $entry } catch { Write-Bad ('Could not save the undo record, so nothing was scheduled. ' + $_.Exception.Message); return [pscustomobject]@{ Result = 'noundo' } }
    # One-time next boot only. Never shutdown.exe /r, never mdsched "Restart now".
    $run = Invoke-NativeTimed $exe @('/bootsequence', '{memdiag}') 15
    $after = Get-MemDiagScheduleState
    if ($after.Status -eq 'OK' -and $after.Scheduled -eq $true) {
        Add-Action 'Memory Diagnostic' ('Scheduled Windows Memory Diagnostic for the next restart (bcdedit /bootsequence {memdiag}). ' + $global:TK.MemDiagNextRestartLine) 'Undo option in this toolkit (bcdedit /bootsequence {memdiag} /remove), if you have not already restarted'
        Write-Good ('Windows Memory Diagnostic is scheduled. ' + $global:TK.MemDiagNextRestartLine)
        return [pscustomobject]@{ Result = 'ok' }
    }
    try { Remove-UndoEntryById $entry.Id } catch { }
    Write-Bad 'Windows did not schedule Memory Diagnostic, so nothing was changed.'
    if ($run -and $run.Lines) { Write-Info (Get-NativeText $run.Lines) }
    return [pscustomobject]@{ Result = 'failed' }
}

function Restore-MemDiagSchedule($E) {
    Write-Title 'Undo: cancel the scheduled Memory Diagnostic'
    $exe = Get-System32Exe 'bcdedit.exe'
    $run = Invoke-NativeTimed $exe @('/bootsequence', '{memdiag}', '/remove') 15
    $after = Get-MemDiagScheduleState
    if ($after.Status -eq 'OK' -and $after.Scheduled -ne $true) {
        Write-Good 'The scheduled Memory Diagnostic was cancelled. It will not run at the next restart.'
        Add-Action 'Undo' 'Cancelled the scheduled Windows Memory Diagnostic (bcdedit /bootsequence {memdiag} /remove).' 'Schedule it again with this toolkit if you still want the test.'
        return $true
    }
    if ($run -and $run.ExitCode -eq 0 -and $after.Status -ne 'OK') {
        Write-Good 'The scheduled Memory Diagnostic was cancelled.'
        Add-Action 'Undo' 'Cancelled the scheduled Windows Memory Diagnostic (bcdedit /bootsequence {memdiag} /remove).' 'Schedule it again with this toolkit if you still want the test.'
        return $true
    }
    Write-Bad 'Windows did not cancel the scheduled Memory Diagnostic.'
    return $false
}

function Show-MemDiagText {
    Write-Title 'Memory Diagnostic (read-only unless you opt in)'
    $s = Get-MemDiagScan
    $v = Get-MemDiagVerdict $s
    foreach ($l in @($v.Lines)) { Write-Info $l }
    if ($v.Sub) { Write-Info $v.Sub }
    if (Read-YesNo ('Optional: schedule Windows Memory Diagnostic for your next restart? ' + $global:TK.MemDiagNextRestartLine + ' This toolkit will not restart the PC.') $false) {
        [void](Invoke-MemDiagSchedule -SkipPrompt)
    }
}


# ---------------------------------------------------------------------
#  SMBv1
# ---------------------------------------------------------------------
function Get-SmbOptionalFeature([string]$Name) {
    try {
        $f = Get-WindowsOptionalFeature -Online -FeatureName $Name -ErrorAction Stop
        if ($f) { return [pscustomobject]@{ Name = $Name; State = [string]$f.State; Status = 'OK'; RestartNeeded = $null } }
        return [pscustomobject]@{ Name = $Name; State = 'Missing'; Status = 'OK'; RestartNeeded = $null }
    } catch {
        $m = [string]$_.Exception.Message
        if (Test-DeniedText $m) { return [pscustomobject]@{ Name = $Name; State = $null; Status = 'NeedsAdmin'; RestartNeeded = $null } }
        if ($m -match '0x800f080c|0x80070490|Feature name .* is unknown|cannot find') { return [pscustomobject]@{ Name = $Name; State = 'Missing'; Status = 'OK'; RestartNeeded = $null } }
        return [pscustomobject]@{ Name = $Name; State = $null; Status = 'NotRead'; Message = 'not read'; RestartNeeded = $null }
    }
}

function Get-Smbv1Scan {
    $server = $null
    $serverStatus = 'NotRead'
    try {
        $cfg = Get-SmbServerConfiguration -ErrorAction Stop
        if ($null -ne $cfg.PSObject.Properties['EnableSMB1Protocol']) {
            $server = [bool]$cfg.EnableSMB1Protocol
            $serverStatus = 'OK'
        } else { $serverStatus = 'NotRead' }
    } catch {
        if (Test-DeniedText ([string]$_.Exception.Message)) { $serverStatus = 'NeedsAdmin' }
        else { $serverStatus = 'NotRead' }
    }
    $features = @()
    foreach ($n in @($global:TK.SmbFeatureNames)) { $features += (Get-SmbOptionalFeature $n) }
    return [pscustomobject]@{
        Status = 'OK'
        ServerEnabled = $server
        ServerStatus = $serverStatus
        Features = $features
        TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    }
}

function Test-Smbv1Present($Scan) {
    if (-not $Scan) { return $false }
    if ($Scan.ServerStatus -eq 'OK' -and $Scan.ServerEnabled -eq $true) { return $true }
    foreach ($f in @($Scan.Features)) {
        if ($f.Status -eq 'OK' -and (Test-FeatureEnabledState $f.State)) { return $true }
    }
    return $false
}

function Get-Smbv1Verdict($Scan) {
    $sub = 'SMBv1 is an old file-sharing protocol with known security issues. Microsoft recommends leaving it off. Optional: turn it off (off unless you tick it). A very old NAS, printer, or scanner that still needs SMBv1 may stop connecting. This can be undone. This toolkit never changes SMBv2, SMBv3, or SMB signing.'
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Lines = @('The SMBv1 check did not run.'); Sub = $sub; NeedsAdmin = $false; CanDisable = $false } }
    $lines = @()
    $level = 'Unknown'
    $na = $false
    $can = $false
    $featLines = @()
    $anyEnabled = $false
    $anyPresent = $false
    $anyNotRead = $false
    foreach ($f in @($Scan.Features)) {
        $label = switch ($f.Name) {
            'SMB1Protocol' { 'SMBv1 optional feature (client and server together)' }
            'SMB1Protocol-Client' { 'SMBv1 client' }
            'SMB1Protocol-Server' { 'SMBv1 server feature' }
            default { $f.Name }
        }
        if ($f.Status -eq 'NeedsAdmin') { $featLines += ($label + ': not read (needs admin).'); $na = $true; $anyNotRead = $true }
        elseif ($f.Status -ne 'OK' -or $null -eq $f.State) { $featLines += ($label + ': not read.'); $anyNotRead = $true; if ($level -eq 'Good') { $level = 'Unknown' } }
        elseif ($f.State -eq 'Missing') { $featLines += ($label + ': not present on this Windows edition.') }
        elseif (Test-FeatureEnabledState $f.State) { $featLines += ($label + ': installed and on.'); $anyEnabled = $true; $anyPresent = $true }
        else { $featLines += ($label + ': installed but off.'); $anyPresent = $true }
    }
    if ($Scan.ServerStatus -eq 'NeedsAdmin') { $lines += 'SMB server SMBv1 setting: not read (needs admin).'; $na = $true; $anyNotRead = $true }
    elseif ($Scan.ServerStatus -ne 'OK' -or $null -eq $Scan.ServerEnabled) { $lines += 'SMB server SMBv1 setting: not read.'; $anyNotRead = $true; if ($level -eq 'Good') { $level = 'Unknown' } }
    elseif ($Scan.ServerEnabled -eq $true) { $lines += 'SMB server: SMBv1 is on.'; $anyEnabled = $true }
    else { $lines += 'SMB server: SMBv1 is off.' }
    $lines += $featLines
    if ($anyEnabled) {
        $level = 'Look'
        $lines += 'Microsoft recommends turning SMBv1 off. A very old NAS, printer, or scanner that still needs it may stop connecting.'
        $can = $true
    } elseif (-not $anyNotRead) {
        $level = 'Good'
        if (-not $anyPresent) { $lines += 'SMBv1 is not installed, which is Microsoft''s usual default on recent Windows.' }
        else { $lines += 'SMBv1 is not on.' }
    }
    $can = [bool]($can -and $anyEnabled)
    return [pscustomobject]@{ Level = $level; Lines = $lines; Sub = $sub; NeedsAdmin = $na; CanDisable = $can }
}

function Get-Smbv1Card($Scan) {
    $v = Get-Smbv1Verdict $Scan
    return @{ Title = 'SMBv1'; Level = $v.Level; Text = ($v.Lines -join ' '); Sub = $v.Sub; Buttons = @(); NeedsAdmin = [bool]$v.NeedsAdmin }
}

function Get-Smbv1PickerSub($Scan) {
    $base = 'Optional, off unless you tick it. Turns SMBv1 off with Microsoft''s documented commands, and does not change SMBv2, SMBv3, or SMB signing. A very old NAS, printer, or scanner that still needs SMBv1 may stop connecting. You will be asked twice. Can be undone. A restart may be needed; this toolkit will not restart the PC. Needs admin.'
    if ($Scan -and -not (Test-Smbv1Present $Scan) -and $Scan.ServerStatus -eq 'OK') { return ($base + ' On this PC, SMBv1 already looks off.') }
    return $base
}

function Get-Smbv1DisableConfirmQuestions {
    return @(
        'Turn off SMBv1? Microsoft recommends this because SMBv1 has known security issues. A very old NAS, printer, or scanner that still needs SMBv1 may stop connecting. This can be undone. This toolkit will not change SMBv2, SMBv3, or SMB signing, and will not restart the PC.',
        'Last chance: turn off SMBv1 now? A very old NAS, printer, or scanner that still needs SMBv1 may stop connecting. This can be undone.'
    )
}

function Invoke-Smbv1Disable([switch]$SkipPrompt) {
    Write-Title 'Turn off SMBv1 (optional)'
    Write-Info 'This toolkit never changes SMBv2, SMBv3, or SMB signing, and never restarts the PC.'
    if (-not (Test-IsAdmin)) { Write-Warn ('This needs administrator rights, so it was skipped. ' + $global:TK.NeedsAdminHow); return [pscustomobject]@{ Result = 'needs-admin' } }
    $before = Get-Smbv1Scan
    if (-not (Test-Smbv1Present $before)) { Write-Good 'SMBv1 is already off (or not installed). Nothing was changed.'; return [pscustomobject]@{ Result = 'already'; Scan = $before } }
    if (-not $SkipPrompt) {
        $qs = @(Get-Smbv1DisableConfirmQuestions)
        if (-not (Read-YesNo $qs[0] $false)) { Write-Info 'Left alone.'; return [pscustomobject]@{ Result = 'declined'; Scan = $before } }
        if (-not (Read-YesNo $qs[1] $false)) { Write-Info 'Left alone.'; return [pscustomobject]@{ Result = 'declined'; Scan = $before } }
    }
    if (-not (Assert-SafetyNet)) { return [pscustomobject]@{ Result = 'nosafe'; Scan = $before } }
    $undo = [pscustomobject]@{
        Type = 'Smbv1Disable'
        Label = 'SMBv1 (turned off)'
        ServerEnabled = $before.ServerEnabled
        ServerStatus = $before.ServerStatus
        Features = @($before.Features | ForEach-Object { [pscustomobject]@{ Name = $_.Name; State = $_.State; Status = $_.Status } })
        ChangedFeatures = @()
        ChangedServer = $false
    }
    try { Add-UndoEntry $undo } catch { Write-Bad ('Could not save the undo record, so SMBv1 was left as it was. ' + $_.Exception.Message); return [pscustomobject]@{ Result = 'noundo'; Scan = $before } }
    $restart = $false
    $changed = $false
    $failed = $false
    if ($before.ServerStatus -eq 'OK' -and $before.ServerEnabled -eq $true) {
        try {
            Set-SmbServerConfiguration -EnableSMB1Protocol $false -Confirm:$false -ErrorAction Stop
            $undo.ChangedServer = $true
            $changed = $true
            Write-Info 'SMB server SMBv1 setting is now off (no restart required for this part).'
        } catch {
            Write-Bad ('Windows did not turn off the SMB server SMBv1 setting. ' + (([string]$_.Exception.Message) -split "`r?`n")[0])
            $failed = $true
        }
    }
    foreach ($f in @($before.Features)) {
        if ($f.Status -ne 'OK' -or -not (Test-FeatureEnabledState $f.State)) { continue }
        # Only Disable-WindowsOptionalFeature on the parent feature when it is enabled.
        # Disabling SMB1Protocol removes client and server together. If only a sub-feature
        # is on, disable that name only. Never pass any v2/v3 feature name.
        if ($f.Name -notin @($global:TK.SmbFeatureNames)) { continue }
        try {
            $r = Disable-WindowsOptionalFeature -Online -FeatureName $f.Name -NoRestart -ErrorAction Stop
            $undo.ChangedFeatures = @($undo.ChangedFeatures) + $f.Name
            $changed = $true
            if ($r -and $null -ne $r.PSObject.Properties['RestartNeeded'] -and [bool]$r.RestartNeeded) { $restart = $true }
            Write-Info ($f.Name + ' was turned off. A restart was not started by this toolkit.')
        } catch {
            Write-Bad ('Windows did not turn off ' + $f.Name + '. ' + (([string]$_.Exception.Message) -split "`r?`n")[0])
            $failed = $true
        }
    }
    if ($undo.ChangedFeatures.Count -gt 0 -or $undo.ChangedServer) {
        try { Save-UndoEntryUpdate $undo } catch { Write-Warn 'The undo record could not be updated with what was changed.' }
    }
    $after = Get-Smbv1Scan
    $stillOn = Test-Smbv1Present $after
    if ($changed -and -not $stillOn) {
        $msg = 'Turned off SMBv1 (Set-SmbServerConfiguration and/or Disable-WindowsOptionalFeature -NoRestart). SMBv2, SMBv3, and SMB signing were not changed.'
        if ($restart) { $msg += ' A restart is needed before this finishes. This toolkit will not restart the PC.'; Write-Warn 'A restart is needed before this finishes. This toolkit will not restart the PC. You restart yourself.' }
        Add-Action 'SMBv1' $msg 'Undo option in this toolkit (turns SMBv1 back on the same way it was turned off, without restarting the PC)'
        Write-Good 'SMBv1 is off.'
        return [pscustomobject]@{ Result = 'ok'; Scan = $after; RestartNeeded = $restart }
    }
    if ($changed -and $stillOn) {
        $msg = 'Tried to turn off SMBv1; some of it may still be on.'
        if ($restart) { $msg += ' A restart is needed before this finishes. This toolkit will not restart the PC.'; Write-Warn 'A restart is needed before this finishes. This toolkit will not restart the PC. You restart yourself.' }
        Add-Action 'SMBv1' $msg 'Undo option in this toolkit (puts back what this toolkit changed)'
        Write-Warn 'SMBv1 may still be on. Check the report after a restart if Windows said one is needed.'
        return [pscustomobject]@{ Result = 'partial'; Scan = $after; RestartNeeded = $restart }
    }
    try { Remove-UndoEntryById $undo.Id } catch { }
    if ($failed) { Write-Bad 'Windows did not turn off SMBv1, so nothing was changed.' }
    return [pscustomobject]@{ Result = 'failed'; Scan = $after }
}

function Restore-Smbv1Disable($E) {
    Write-Title 'Undo: turn SMBv1 back on'
    Write-Info 'This puts back only what this toolkit turned off. It does not change SMBv2, SMBv3, or SMB signing, and it does not restart the PC.'
    $restart = $false
    $ok = $true
    foreach ($name in @($E.ChangedFeatures)) {
        if ($name -notin @($global:TK.SmbFeatureNames)) { continue }
        try {
            $r = Enable-WindowsOptionalFeature -Online -FeatureName $name -NoRestart -ErrorAction Stop
            if ($r -and $null -ne $r.PSObject.Properties['RestartNeeded'] -and [bool]$r.RestartNeeded) { $restart = $true }
            Write-Info ($name + ' was turned back on. A restart was not started by this toolkit.')
        } catch {
            Write-Bad ('Windows did not turn ' + $name + ' back on. ' + (([string]$_.Exception.Message) -split "`r?`n")[0])
            $ok = $false
        }
    }
    if ($E.ChangedServer -and $E.ServerEnabled -eq $true) {
        try {
            Set-SmbServerConfiguration -EnableSMB1Protocol $true -Confirm:$false -ErrorAction Stop
            Write-Info 'SMB server SMBv1 setting was turned back on (no restart required for this part).'
        } catch {
            Write-Bad ('Windows did not turn the SMB server SMBv1 setting back on. ' + (([string]$_.Exception.Message) -split "`r?`n")[0])
            $ok = $false
        }
    }
    if ($ok) {
        if ($restart) { Write-Warn 'A restart is needed before this finishes. This toolkit will not restart the PC. You restart yourself.' }
        Add-Action 'Undo' 'Turned SMBv1 back on the same way this toolkit turned it off (no SMBv2/v3 or signing changes, no restart started).' 'Turn it off again with this toolkit if you still want it off.'
        Write-Good 'SMBv1 was put back.'
        return $true
    }
    Write-Bad 'Windows did not put SMBv1 back completely.'
    return $false
}

function Show-Smbv1Text {
    Write-Title 'SMBv1 (read-only unless you opt in)'
    $s = Get-Smbv1Scan
    $v = Get-Smbv1Verdict $s
    foreach ($l in @($v.Lines)) { Write-Info $l }
    if ($v.Sub) { Write-Info $v.Sub }
    if ($v.CanDisable -and (Read-YesNo (Get-Smbv1DisableConfirmQuestions)[0] $false)) {
        if (Read-YesNo (Get-Smbv1DisableConfirmQuestions)[1] $false) { [void](Invoke-Smbv1Disable -SkipPrompt) }
        else { Write-Info 'Left alone.' }
    }
}


# ---------------------------------------------------------------------
#  Defender quick scan (button only when Defender is the active AV)
# ---------------------------------------------------------------------
function Test-DefenderIsActiveAv($Scan) {
    if (-not $Scan) { return $false }
    $d = $Scan.Defender
    $c = $Scan.Center
    if (-not $d -or $d.Status -ne 'OK') { return $false }
    $mode = [string]$d.Mode
    if ($mode -match 'Passive|EDR') { return $false }
    if (-not $d.AvOn) { return $false }
    if ($mode -notmatch '^Normal') { return $false }
    $prods = @(); if ($c -and $c.Status -eq 'OK') { $prods = @($c.Products) }
    $othersOn = @($prods | Where-Object { -not $_.IsDefender -and $_.On -eq $true })
    if ($othersOn.Count -ge 1) { return $false }
    return $true
}

function Get-AvCard($Scan) {
    $v = Get-AvVerdict $Scan
    $btns = @(@{ Text = 'Open Windows Security'; Action = 'open:windowsdefender:'; Kind = $(if ($v.Level -eq 'Look' -or $v.Level -eq 'Attention') { 'red' } else { 'outline' }) })
    if (Test-DefenderIsActiveAv $Scan) {
        $btns += @{ Text = 'Quick scan'; Action = 'defender-scan'; Kind = 'outline' }
    }
    $text = ($v.Lines -join ' ')
    if ($Scan -and $null -ne $Scan.PSObject.Properties['QuickScan'] -and $Scan.QuickScan) {
        $qs = $Scan.QuickScan
        $extra = @()
        if ($qs.Started) { $extra += 'Scan started.' }
        if ($qs.Finished) { $extra += 'Scan finished.' }
        if ($qs.Status -eq 'ThreatsFound') { $extra += 'Threats found.' }
        elseif ($qs.Status -eq 'NotRead') { $extra += 'Whether threats were found was not read.' }
        elseif ($qs.Status -eq 'Failed') { $extra += 'The quick scan did not finish.' }
        elseif ($qs.Status -eq 'NeedsAdmin') { $extra += 'The quick scan needs admin.' }
        if ($extra.Count -gt 0) { $text = ($text + ' ' + ($extra -join ' ')).Trim() }
    }
    return @{ Title = 'Antivirus'; Level = $v.Level; Text = $text; Sub = $v.Sub; Buttons = $btns; NeedsAdmin = $false }
}

function Invoke-DefenderQuickScan {
    Write-Title 'Microsoft Defender quick scan'
    $scan = $null
    try { $scan = Get-AvScan } catch { $scan = $null }
    if (-not (Test-DefenderIsActiveAv $scan)) {
        Write-Info 'A Defender quick scan is only offered when Microsoft Defender is the active antivirus (not Passive, and not when another antivirus is in charge).'
        return [pscustomobject]@{ Status = 'Hidden'; Started = $false; Finished = $false }
    }
    if (-not (Get-Command -Name Start-MpScan -ErrorAction SilentlyContinue)) {
        Write-Warn 'Microsoft Defender''s scan command is not available on this PC.'
        return [pscustomobject]@{ Status = 'NotRead'; Started = $false; Finished = $false }
    }
    Write-Info 'Scan started.'
    $started = $true
    try {
        Start-MpScan -ScanType QuickScan -ErrorAction Stop
    } catch {
        $m = [string]$_.Exception.Message
        if (Test-DeniedText $m) {
            Write-Warn ('The quick scan needs administrator rights. ' + $global:TK.NeedsAdminHow)
            return [pscustomobject]@{ Status = 'NeedsAdmin'; Started = $false; Finished = $false }
        }
        Write-Warn 'The quick scan did not finish.'
        return [pscustomobject]@{ Status = 'Failed'; Started = $true; Finished = $false }
    }
    Write-Info 'Scan finished.'
    $threats = $null
    try {
        if (Get-Command -Name Get-MpThreat -ErrorAction SilentlyContinue) {
            $threats = @(Get-MpThreat -ErrorAction Stop)
        }
    } catch { $threats = $null }
    if ($null -eq $threats) {
        Write-Info 'Whether threats were found was not read.'
        Add-Action 'Antivirus' 'Started a Microsoft Defender quick scan. Whether threats were found was not read.' 'Nothing to undo: this was a scan only. Defender used its own defaults.'
        return [pscustomobject]@{ Status = 'NotRead'; Started = $true; Finished = $true }
    }
    $open = @($threats | Where-Object { $_ -and ($null -eq $_.PSObject.Properties['IsActive'] -or [bool]$_.IsActive -or [string]$_.ThreatStatus -match 'Active|Detected') })
    if ($threats.Count -gt 0 -and $open.Count -eq 0) { $open = @($threats) }
    if ($open.Count -gt 0) {
        Write-Warn 'Threats found.'
        Add-Action 'Antivirus' 'Started a Microsoft Defender quick scan. Threats found. Defender used its own defaults; this toolkit did not quarantine or remove anything itself.' 'Nothing to undo: this was a scan only.'
        return [pscustomobject]@{ Status = 'ThreatsFound'; Started = $true; Finished = $true }
    }
    Write-Good 'Scan finished.'
    Add-Action 'Antivirus' 'Started a Microsoft Defender quick scan. No threats were reported.' 'Nothing to undo: this was a scan only.'
    return [pscustomobject]@{ Status = 'Clean'; Started = $true; Finished = $true }
}

function Show-AvText {
    Write-Title 'Antivirus report (read-only unless you start a scan)'
    $s = Get-AvScan
    $v = Get-AvVerdict $s
    Write-Info ('Result: ' + (Get-LevelText $v.Level))
    foreach ($l in $v.Lines) { Write-Info $l }
    Write-Info $v.Sub
    if ((Test-DefenderIsActiveAv $s) -and (Read-YesNo 'Optional: start a Microsoft Defender quick scan now? This uses Defender''s own defaults. This toolkit will not quarantine or remove anything itself.' $false)) {
        [void](Invoke-DefenderQuickScan)
    }
}


# ---------------------------------------------------------------------
#  HDD-only Optimize
# ---------------------------------------------------------------------
function Get-HddOptimizeReason($Vol) {
    if (-not $Vol) { return 'it was not a known hard drive' }
    $dt = [string]$Vol.DriveType
    if ($dt -and $dt -ne 'Fixed') { return 'it is a removable drive' }
    $m = [string]$Vol.MediaType
    if ($m -eq 'SSD') { return 'it is an SSD' }
    if ($m -ne 'HDD') { return 'its media type was not read as HDD' }
    $fs = [string]$Vol.FileSystem
    if ($fs -and $fs -notmatch '^(NTFS|ReFS)$') { return 'its file system is not NTFS or ReFS' }
    return $null
}

function Test-IsHddOptimizeTarget($Vol) {
    return -not (Get-HddOptimizeReason $Vol)
}

function Get-HddOptimizePlan($Volumes) {
    $run = @(); $skip = @()
    foreach ($v in @($Volumes)) {
        $why = Get-HddOptimizeReason $v
        if ($why) { $skip += [pscustomobject]@{ Drive = $v.Drive; Why = $why; MediaType = $v.MediaType; DriveType = $v.DriveType } }
        else { $run += $v }
    }
    return [pscustomobject]@{ Targets = $run; Skipped = $skip }
}

function Get-HddOptimizePickerSub {
    return 'Optional, off unless you tick it. Runs Windows'' own Optimize-Volume -Defrag on hard drives only (MediaType HDD, fixed drives). SSDs, unknown media types, and removable drives are skipped, and the reason is shown. This can take a long time. Needs admin. Nothing to undo.'
}

function Invoke-HddOptimize([switch]$SkipPrompt) {
    Write-Title 'Optimize hard drives (HDDs only)'
    Write-Info 'Runs Windows'' own Optimize-Volume -Defrag on hard drives only. SSDs, unknown media types, and removable drives are skipped.'
    if (-not (Test-IsAdmin)) { Write-Warn ('This needs administrator rights, so it was skipped. ' + $global:TK.NeedsAdminHow); return [pscustomobject]@{ Result = 'needs-admin' } }
    $task = $null
    try { $task = Get-DefragTaskState } catch { }
    if ([string]$task -eq 'Running') { Write-Warn 'Windows'' scheduled drive optimization is already running, so nothing else was started.'; return [pscustomobject]@{ Result = 'running' } }
    $vols = @()
    try { $vols = @(Get-VolumeMediaList) } catch { Write-Warn ('Could not tell which drives are hard drives, so nothing was run. ' + (([string]$_.Exception.Message) -split "`r?`n")[0]); return [pscustomobject]@{ Result = 'not-read' } }
    $plan = Get-HddOptimizePlan $vols
    foreach ($s in @($plan.Skipped)) { Write-Info ($s.Drive + ' was skipped because ' + $s.Why + '.') }
    if (@($plan.Targets).Count -eq 0) { Write-Good 'No hard drives to optimize.'; return [pscustomobject]@{ Result = 'none'; Skipped = $plan.Skipped } }
    Write-Info ('Hard drives to optimize: ' + ((@($plan.Targets) | ForEach-Object { $_.Drive }) -join ', '))
    if (-not $SkipPrompt -and -not (Read-YesNo ('Run Optimize-Volume -Defrag on ' + (Format-Count @($plan.Targets).Count 'hard drive') + ' now? This can take a long time. SSDs will not be defragmented.') $false)) {
        Write-Info 'Left alone.'; return [pscustomobject]@{ Result = 'declined'; Skipped = $plan.Skipped }
    }
    $done = @()
    foreach ($t in @($plan.Targets)) {
        if (-not (Test-IsHddOptimizeTarget $t)) { Write-Info ($t.Drive + ' was skipped because ' + (Get-HddOptimizeReason $t) + '.'); continue }
        if ($t.MediaType -ne 'HDD') { Write-Info ($t.Drive + ' was skipped because its media type was not read as HDD.'); continue }
        try {
            Optimize-Volume -DriveLetter $t.Letter -Defrag -ErrorAction Stop | Out-Null
            $done += $t.Drive
            Write-Good ('Optimize finished on ' + $t.Drive)
        } catch { Write-Warn ('Optimize did not run on ' + $t.Drive + ': ' + (([string]$_.Exception.Message) -split "`r?`n")[0]) }
    }
    if ($done.Count -gt 0) {
        Add-Action 'Drives' ('Optimized hard drives (Optimize-Volume -Defrag) on ' + ($done -join ', ') + '. SSDs were not defragmented.') 'Nothing to undo: optimizing a hard drive rearranges free space and does not delete files.'
        return [pscustomobject]@{ Result = 'ok'; Done = $done; Skipped = $plan.Skipped }
    }
    return [pscustomobject]@{ Result = 'failed'; Skipped = $plan.Skipped }
}

function Show-HddOptimizeText {
    Write-Title 'Optimize hard drives (HDDs only)'
    $vols = @()
    try { $vols = @(Get-VolumeMediaList) } catch { Write-Warn ('Could not tell which drives are hard drives. ' + (([string]$_.Exception.Message) -split "`r?`n")[0]); return }
    $plan = Get-HddOptimizePlan $vols
    foreach ($s in @($plan.Skipped)) { Write-Info ($s.Drive + ' was skipped because ' + $s.Why + '.') }
    if (@($plan.Targets).Count -eq 0) { Write-Info 'No hard drives to optimize.'; return }
    Write-Info ('Hard drives: ' + ((@($plan.Targets) | ForEach-Object { $_.Drive }) -join ', '))
    Write-Info (Get-HddOptimizePickerSub)
    if (Read-YesNo ('Optional: optimize ' + (Format-Count @($plan.Targets).Count 'hard drive') + ' now? SSDs will not be defragmented.') $false) {
        [void](Invoke-HddOptimize -SkipPrompt)
    }
}


# ---------------------------------------------------------------------
#  Wireless network report
# ---------------------------------------------------------------------
function Test-HasWifiAdapter {
    # Language-neutral: NDIS 802.11 media (9) or InterfaceType 71, or Get-NetLinkKind already in Network.ps1.
    $found = $false
    $read = $false
    try {
        foreach ($a in @(Get-NetAdapter -ErrorAction Stop)) {
            $read = $true
            $phys = ''; $ifType = ''
            try { $phys = [string]$a.PhysicalMediaType } catch { }
            try { if ($a.NdisPhysicalMedium) { $phys = [string]$a.NdisPhysicalMedium } } catch { }
            try { $ifType = [string]$a.InterfaceType } catch { }
            $kind = Get-NetLinkKind $phys $ifType '' ([string]$a.Name + ' ' + [string]$a.InterfaceDescription)
            if ($kind -eq 'Wi-Fi') { $found = $true; break }
            if ($phys -eq '9' -or $phys -eq 'Native 802.11' -or $phys -eq '802.11' -or $ifType -eq '71') { $found = $true; break }
        }
    } catch { }
    if (-not $found) {
        try {
            foreach ($a in @(Get-CimInstance Win32_NetworkAdapter -ErrorAction Stop)) {
                $read = $true
                $it = ''; $name = ''
                try { $it = [string]$a.AdapterTypeId } catch { }
                try { $name = [string]$a.Name + ' ' + [string]$a.NetConnectionID } catch { }
                if ([string]$a.PNPDeviceID -match 'PCI\\VEN_' -or $name) {
                    $kind = Get-NetLinkKind '' $it '' $name
                    if ($kind -eq 'Wi-Fi' -or $it -eq '9' -or $name -match '(?i)wi-?fi|wireless|802\.11|wlan') { $found = $true; break }
                }
            }
        } catch { }
    }
    if ($found) { return [pscustomobject]@{ Status = 'OK'; HasWifi = $true } }
    if ($read) { return [pscustomobject]@{ Status = 'OK'; HasWifi = $false } }
    return [pscustomobject]@{ Status = 'NotRead'; HasWifi = $null }
}

function ConvertFrom-WlanReportHtml([string]$Html) {
    $t = [string]$Html
    if (-not $t) { return [pscustomobject]@{ Status = 'NotRead'; Days = $null; Success = $null; Failures = $null; Warnings = $null; Reasons = @(); Message = 'The wireless report was empty.' } }
    $days = $null
    if ($t -match '(?i)last\s+(\d+)\s+days') { $days = [int]$Matches[1] }
    elseif ($t -match '(?i)(\d+)\s+days') { }
    $success = $null; $fail = $null; $warn = $null
    if ($t -match '(?is)Session Success/Failures(.{0,2000})') {
        $blk = $Matches[1]
        if ($blk -match '(?i)Success[^0-9]{0,40}(\d+)') { $success = [int]$Matches[1] }
        if ($blk -match '(?i)Fail(?:ure|ures)[^0-9]{0,40}(\d+)') { $fail = [int]$Matches[1] }
        if ($blk -match '(?i)Warning[^0-9]{0,40}(\d+)') { $warn = [int]$Matches[1] }
    }
    $reasons = @()
    if ($t -match '(?is)Disconnect Reasons(.{0,4000})') {
        $blk = $Matches[1]
        foreach ($m in [regex]::Matches($blk, '(?i)>([^<]{3,120})<')) {
            $x = (Protect-WifiPrivateText $m.Groups[1].Value).Trim()
            if ($x -and $x -notmatch '(?i)^(Disconnect Reasons|Reason|Count|Session|Summary)$' -and $x -notmatch '^[0-9]+$' -and $reasons -notcontains $x) { $reasons += $x }
            if ($reasons.Count -ge 8) { break }
        }
    }
    $status = 'OK'
    if ($null -eq $success -and $null -eq $fail -and $reasons.Count -eq 0) { $status = 'NotRead' }
    return [pscustomobject]@{ Status = $status; Days = $days; Success = $success; Failures = $fail; Warnings = $warn; Reasons = $reasons; Message = $(if ($status -eq 'NotRead') { 'The report was made, but the summary was not in the expected shape, so the details were not read. Open the report to see the last three days.' } else { '' }) }
}

function Invoke-WlanReportMake {
    $exe = Get-System32Exe 'netsh.exe'
    $r = Invoke-NativeTimed $exe @('wlan', 'show', 'wlanreport') 90
    $txt = Get-NativeText $(if ($r) { $r.Lines })
    $path = $null
    if ($txt -match '(?i)([A-Z]:\\[^\r\n"]+\.html)') { $path = $Matches[1].Trim() }
    if (-not $path) {
        $guess = 'C:\ProgramData\Microsoft\Windows\WlanReport\wlan-report-latest.html'
        if (Test-Path -LiteralPath $guess) { $path = $guess }
    }
    return [pscustomobject]@{ ExitCode = $(if ($r) { $r.ExitCode } else { $null }); Output = $txt; Path = $path }
}

function Get-WifiReportScan([switch]$Generate) {
    $ad = Test-HasWifiAdapter
    if ($ad.Status -eq 'NotRead') {
        return [pscustomobject]@{ Status = 'NotRead'; HasWifi = $null; Report = $null; Path = ''; Message = 'Whether this PC has a Wi-Fi adapter was not read.'; TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') }
    }
    if ($ad.HasWifi -ne $true) {
        return [pscustomobject]@{ Status = 'NoAdapter'; HasWifi = $false; Report = $null; Path = ''; Message = 'no Wi-Fi adapter'; TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') }
    }
    if (-not $Generate) {
        return [pscustomobject]@{ Status = 'Idle'; HasWifi = $true; Report = $null; Path = ''; Message = 'A wireless network report can show the last three days of Wi-Fi sessions. This needs admin, does not reset the network, and is off until you ask for it.'; TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') }
    }
    if (-not (Test-IsAdmin)) {
        return [pscustomobject]@{ Status = 'NeedsAdmin'; HasWifi = $true; Report = $null; Path = ''; Message = 'Making the wireless network report needs administrator rights.'; TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') }
    }
    $made = $null
    try { $made = Invoke-WlanReportMake } catch {
        $m = [string]$_.Exception.Message
        if (Test-DeniedText $m) { return [pscustomobject]@{ Status = 'NeedsAdmin'; HasWifi = $true; Report = $null; Path = ''; Message = 'Making the wireless network report needs administrator rights.'; TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') } }
        return [pscustomobject]@{ Status = 'NotRead'; HasWifi = $true; Report = $null; Path = ''; Message = 'The wireless network report could not be made.'; TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') }
    }
    if (-not $made.Path -or -not (Test-Path -LiteralPath $made.Path)) {
        return [pscustomobject]@{ Status = 'NotRead'; HasWifi = $true; Report = $null; Path = ''; Message = 'The wireless network report was not found after netsh finished.'; TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') }
    }
    $dest = $made.Path
    try {
        if ($global:TK.Session) {
            $copy = Join-Path $global:TK.Session 'wlan-report.html'
            Copy-Item -LiteralPath $made.Path -Destination $copy -Force
            $dest = $copy
        }
    } catch { }
    $html = ''
    try { $html = [IO.File]::ReadAllText($made.Path) } catch { $html = '' }
    $parsed = ConvertFrom-WlanReportHtml $html
    return [pscustomobject]@{
        Status = $(if ($parsed.Status -eq 'OK') { 'OK' } else { 'Made' })
        HasWifi = $true
        Report = $parsed
        Path = $dest
        Message = $parsed.Message
        TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    }
}

function Get-WifiReportVerdict($Scan) {
    $sub = 'Uses Windows'' own "netsh wlan show wlanreport" for the last three days. This does not reset the network, and it does not change Wi-Fi settings. Network names (SSIDs) and MAC addresses are kept out of the shareable summary.'
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Lines = @('The wireless network report did not run.'); Sub = $sub; NeedsAdmin = $false; CanGenerate = $false; Path = '' } }
    $lines = @()
    $level = 'Info'
    $na = $false
    $can = $false
    if ($Scan.Status -eq 'NoAdapter' -or $Scan.HasWifi -eq $false) {
        $lines += 'no Wi-Fi adapter'
        $level = 'Good'
    } elseif ($Scan.Status -eq 'NotRead' -and $null -eq $Scan.HasWifi) {
        $lines += $(if ($Scan.Message) { $Scan.Message } else { 'Whether this PC has a Wi-Fi adapter was not read.' })
        $level = 'Unknown'
    } elseif ($Scan.Status -eq 'NeedsAdmin') {
        $lines += $(if ($Scan.Message) { $Scan.Message } else { 'Making the wireless network report needs administrator rights.' })
        $level = 'Unknown'
        $na = $true
        $can = $true
    } elseif ($Scan.Status -eq 'Idle') {
        $lines += $Scan.Message
        $level = 'Info'
        $can = $true
    } elseif ($Scan.Report) {
        $r = $Scan.Report
        $days = $(if ($r.Days) { [string]$r.Days } else { '3' })
        if ($r.Status -eq 'OK') {
            $bits = @('Wireless report for the last ' + $days + ' days.')
            if ($null -ne $r.Success -or $null -ne $r.Failures) {
                $bits += ('Sessions: ' + $(if ($null -ne $r.Success) { [string]$r.Success + ' succeeded' } else { 'success count not read' }) + ', ' + $(if ($null -ne $r.Failures) { [string]$r.Failures + ' failed' } else { 'failure count not read' }) + $(if ($null -ne $r.Warnings) { ', ' + [string]$r.Warnings + ' warning' + $(if ([int]$r.Warnings -eq 1) { '' } else { 's' }) } else { '' }) + '.')
            }
            $reasons = @(Protect-WifiPrivateText ($(@($r.Reasons) -join '; ')))
            if (@($r.Reasons).Count -gt 0) { $bits += ('Disconnect reasons: ' + $reasons + '.') }
            $lines += $bits
            $level = $(if ($r.Failures -gt 0) { 'Look' } else { 'Good' })
        } else {
            $lines += $(if ($r.Message) { $r.Message } else { 'The report was made, but the summary was not read.' })
            $level = 'Unknown'
        }
        if ($Scan.Path) { $lines += 'The full report is in the job folder. It can contain network names and addresses, so it is not placed in the shareable summary.' }
    } else {
        $lines += $(if ($Scan.Message) { $Scan.Message } else { 'The wireless network report was not read.' })
        $level = 'Unknown'
        $can = $true
    }
    return [pscustomobject]@{ Level = $level; Lines = @($lines | ForEach-Object { Protect-WifiPrivateText $_ }); Sub = $sub; NeedsAdmin = $na; CanGenerate = $can; Path = [string]$Scan.Path }
}

function Get-WifiReportCard($Scan) {
    $v = Get-WifiReportVerdict $Scan
    $btns = @()
    if ($v.CanGenerate) { $btns += @{ Text = 'Make the wireless report'; Action = 'wifi-report'; Kind = 'outline' } }
    if ($v.Path) { $btns += @{ Text = 'Open the report'; Action = ('open:' + $v.Path); Kind = 'outline' } }
    if (Test-Path -LiteralPath 'function:Get-OfficialTroubleshooterButtons') { $btns += Get-OfficialTroubleshooterButtons 'Network' }
    return @{ Title = 'Wireless network report'; Level = $v.Level; Text = ($v.Lines -join ' '); Sub = $v.Sub; Buttons = $btns; NeedsAdmin = [bool]$v.NeedsAdmin }
}

function Show-WifiReportText {
    Write-Title 'Wireless network report'
    $s = Get-WifiReportScan
    $v = Get-WifiReportVerdict $s
    foreach ($l in @($v.Lines)) { Write-Info $l }
    if ($v.Sub) { Write-Info $v.Sub }
    if ($v.CanGenerate -and (Read-YesNo 'Optional: make Windows'' wireless network report now? This needs admin, covers the last three days, and does not reset the network.' $false)) {
        $s2 = Get-WifiReportScan -Generate
        $v2 = Get-WifiReportVerdict $s2
        foreach ($l in @($v2.Lines)) { Write-Info $l }
        if ($s2.Path -and (Test-Path -LiteralPath $s2.Path) -and (Read-YesNo 'Open the wireless report?' $true)) {
            try { Start-Process -FilePath $s2.Path } catch { }
        }
    }
    if ((Test-Path -LiteralPath 'function:Open-OfficialTroubleshooter') -and (Read-YesNo 'Open official Network and Internet troubleshooter settings? This does not reset the network and does not use MSDT.' $false)) {
        [void](Open-OfficialTroubleshooter 'settings')
    }
    if ((Test-Path -LiteralPath 'function:Open-OfficialTroubleshooter') -and (Read-YesNo 'Open Get Help (search for "Network and Internet troubleshooter")?' $false)) {
        [void](Open-OfficialTroubleshooter 'help')
    }
}


# ---------------------------------------------------------------------
#  2.4.0 health cards, raw values, and samples
# ---------------------------------------------------------------------
function Get-V240RawText([string]$Kind, $Scan) {
    if (-not $Scan) { return 'not read' }
    try {
        switch ($Kind) {
            'memdiag' {
                $l = $Scan.Last
                $lt = 'none'
                if ($l) { $lt = ('status=' + (Format-RawVal $l.Status) + ', event id=' + (Format-RawVal $l.EventId) + ', event level=' + (Format-RawVal $l.EventLevel) + ', time=' + (Format-RawVal $l.Time)) }
                $sch = 'not read'
                if ($Scan.Schedule) { $sch = ('status=' + (Format-RawVal $Scan.Schedule.Status) + ', scheduled=' + (Format-RawVal $Scan.Schedule.Scheduled)) }
                return ('result=' + (Format-RawVal $Scan.Status) + '; last=' + $lt + '; schedule=' + $sch + '.')
            }
            'smb' {
                $fs = @($Scan.Features | ForEach-Object { $_.Name + '=' + (Format-RawVal $_.State) + '/' + (Format-RawVal $_.Status) })
                return ('server enabled=' + (Format-RawVal $Scan.ServerEnabled) + ', server status=' + (Format-RawVal $Scan.ServerStatus) + '; features: ' + ($fs -join ', ') + '.')
            }
            'wifi' {
                $r = $Scan.Report
                $rt = 'not made'
                if ($r) { $rt = ('status=' + (Format-RawVal $r.Status) + ', success=' + (Format-RawVal $r.Success) + ', failures=' + (Format-RawVal $r.Failures) + ', reasons=' + (Format-RawVal (@($r.Reasons).Count))) }
                return ('status=' + (Format-RawVal $Scan.Status) + ', has wifi=' + (Format-RawVal $Scan.HasWifi) + '; report=' + $rt + '.')
            }
        }
    } catch { return 'not read' }
    return 'not read'
}

function Get-V240HealthCards($S, [bool]$Detailed = $false) {
    $cards = @()
    if (-not $S) { return $cards }
    $pairs = @()
    if ($null -ne $S.PSObject.Properties['MemDiag']) { $pairs += ,@((Get-MemDiagCard $S.MemDiag), 'memdiag', $S.MemDiag) }
    if ($null -ne $S.PSObject.Properties['Smbv1']) { $pairs += ,@((Get-Smbv1Card $S.Smbv1), 'smb', $S.Smbv1) }
    if ($null -ne $S.PSObject.Properties['WifiReport']) { $pairs += ,@((Get-WifiReportCard $S.WifiReport), 'wifi', $S.WifiReport) }
    foreach ($p in $pairs) {
        $c = $p[0]; if (-not $c) { continue }
        if ($Detailed) { $c.Sub = (([string]$c.Sub).TrimEnd() + "`n" + 'Raw values: ' + (Get-V240RawText $p[1] $p[2])) }
        $cards += $c
    }
    return $cards
}

function Get-V240Verdicts($S) {
    $v = @()
    if (-not $S) { return $v }
    if ($null -ne $S.PSObject.Properties['MemDiag']) { $v += ,@('Memory Diagnostic', (Get-MemDiagVerdict $S.MemDiag)) }
    if ($null -ne $S.PSObject.Properties['Smbv1']) { $v += ,@('SMBv1', (Get-Smbv1Verdict $S.Smbv1)) }
    if ($null -ne $S.PSObject.Properties['WifiReport']) { $v += ,@('Wireless network report', (Get-WifiReportVerdict $S.WifiReport)) }
    return $v
}

function New-MemDiagSample([string]$Kind) {
    $okMsg = 'The Windows Memory Diagnostic tested the computer''s memory and detected no errors.'
    $badMsg = 'The Windows Memory Diagnostic tested the computer''s memory and detected errors.'
    $none = [pscustomobject]@{ Status = 'OK'; Scheduled = $false; Message = '' }
    switch ($Kind) {
        'errors' { return [pscustomobject]@{ Status = 'OK'; Last = [pscustomobject]@{ Status = 'OK'; ResultLevel = 'Attention'; Message = $badMsg; EventId = 1202; EventLevel = 2; Time = [datetime]'2026-11-01 08:00:00' }; Schedule = $none; TakenAt = '' } }
        'scheduled' { return [pscustomobject]@{ Status = 'OK'; Last = [pscustomobject]@{ Status = 'OK'; ResultLevel = 'Good'; Message = $okMsg; EventId = 1201; EventLevel = 4; Time = [datetime]'2026-11-01 08:00:00' }; Schedule = [pscustomobject]@{ Status = 'OK'; Scheduled = $true; Message = '' }; TakenAt = '' } }
        'noresult' { return [pscustomobject]@{ Status = 'NoResult'; Last = $null; Schedule = $none; TakenAt = '' } }
        default { return [pscustomobject]@{ Status = 'OK'; Last = [pscustomobject]@{ Status = 'OK'; ResultLevel = 'Good'; Message = $okMsg; EventId = 1201; EventLevel = 4; Time = [datetime]'2026-11-01 08:00:00' }; Schedule = $none; TakenAt = '' } }
    }
}

function New-Smbv1Sample([string]$Kind) {
    $off = [pscustomobject]@{ Name = 'SMB1Protocol'; State = 'Disabled'; Status = 'OK'; RestartNeeded = $null }
    $on = [pscustomobject]@{ Name = 'SMB1Protocol'; State = 'Enabled'; Status = 'OK'; RestartNeeded = $null }
    $cli = [pscustomobject]@{ Name = 'SMB1Protocol-Client'; State = 'Enabled'; Status = 'OK'; RestartNeeded = $null }
    $srv = [pscustomobject]@{ Name = 'SMB1Protocol-Server'; State = 'Disabled'; Status = 'OK'; RestartNeeded = $null }
    $missing = [pscustomobject]@{ Name = 'SMB1Protocol'; State = 'Missing'; Status = 'OK'; RestartNeeded = $null }
    switch ($Kind) {
        'on' { return [pscustomobject]@{ Status = 'OK'; ServerEnabled = $true; ServerStatus = 'OK'; Features = @($on, $cli, $srv); TakenAt = '' } }
        'missing' { return [pscustomobject]@{ Status = 'OK'; ServerEnabled = $false; ServerStatus = 'OK'; Features = @($missing); TakenAt = '' } }
        'needsadmin' { return [pscustomobject]@{ Status = 'OK'; ServerEnabled = $null; ServerStatus = 'NeedsAdmin'; Features = @([pscustomobject]@{ Name = 'SMB1Protocol'; State = $null; Status = 'NeedsAdmin'; RestartNeeded = $null }); TakenAt = '' } }
        default { return [pscustomobject]@{ Status = 'OK'; ServerEnabled = $false; ServerStatus = 'OK'; Features = @($off); TakenAt = '' } }
    }
}

function New-WifiReportSample([string]$Kind) {
    $okRep = [pscustomobject]@{ Status = 'OK'; Days = 3; Success = 8; Failures = 0; Warnings = 1; Reasons = @(); Message = '' }
    $failRep = [pscustomobject]@{ Status = 'OK'; Days = 3; Success = 5; Failures = 2; Warnings = 0; Reasons = @('The network is no longer available'); Message = '' }
    switch ($Kind) {
        'none' { return [pscustomobject]@{ Status = 'NoAdapter'; HasWifi = $false; Report = $null; Path = ''; Message = 'no Wi-Fi adapter'; TakenAt = '' } }
        'drops' { return [pscustomobject]@{ Status = 'OK'; HasWifi = $true; Report = $failRep; Path = 'C:\job\wlan-report.html'; Message = ''; TakenAt = '' } }
        'needsadmin' { return [pscustomobject]@{ Status = 'NeedsAdmin'; HasWifi = $true; Report = $null; Path = ''; Message = 'Making the wireless network report needs administrator rights.'; TakenAt = '' } }
        'idle' { return [pscustomobject]@{ Status = 'Idle'; HasWifi = $true; Report = $null; Path = ''; Message = 'A wireless network report can show the last three days of Wi-Fi sessions. This needs admin, does not reset the network, and is off until you ask for it.'; TakenAt = '' } }
        default { return [pscustomobject]@{ Status = 'OK'; HasWifi = $true; Report = $okRep; Path = 'C:\job\wlan-report.html'; Message = ''; TakenAt = '' } }
    }
}
