# =====================================================================
#  Repair.ps1 - Windows file repair (1.8.0).
#  Repair (optional, off unless ticked): DISM /Online /Cleanup-Image
#  /RestoreHealth, then sfc /scannow. Check only (read-only):
#  DISM /Online /Cleanup-Image /CheckHealth.
#  Both need admin. Both are Windows' own tools; nothing is downloaded by
#  the toolkit (DISM itself may fetch clean files from Windows Update).
#  The full output is saved to the Reports folder and summed up in plain
#  words. Takes 10 to 30+ minutes; the toolkit never stops DISM or SFC
#  part-way (that can leave Windows worse off).
# =====================================================================
$global:TK.RepairEstimate = '10 to 30+ min'
$global:TK.RepairPollSec  = 2
$global:TK.RepairBeatSec  = 60     # "still working" line at least this often

# 32-bit PowerShell on 64-bit Windows must use Sysnative, or sfc cannot start its service.
function Get-RepairSystemDir {
    $sub = 'System32'
    if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) { $sub = 'Sysnative' }
    return (Join-Path $env:SystemRoot $sub)
}

function Get-RepairNeedsAdminText { return ('Checking and repairing Windows files needs administrator rights. ' + $global:TK.NeedsAdminHow) }

# Plain text from a tool's raw output: drops NULs (sfc writes UTF-16 when
# redirected) and keeps only the last state of each carriage-return progress line.
function ConvertFrom-RepairRaw([string]$Text) {
    if ($null -eq $Text) { return '' }
    $t = $Text -replace "`0", ''
    $lines = @()
    foreach ($ln in ($t -split "`n")) {
        $parts = @($ln -split "`r" | Where-Object { $_.Trim() -ne '' })
        if ($parts.Count -gt 0) { $lines += $parts[-1].TrimEnd() } else { $lines += '' }
    }
    $out = ($lines -join [Environment]::NewLine)
    return ($out -replace '(\r?\n){3,}', ([Environment]::NewLine + [Environment]::NewLine)).Trim()
}

# Last progress percent in the raw output so far ("[=== 45.3% ===]" or "Verification 45% complete.").
function Get-RepairPercent([string]$Text) {
    if (-not $Text) { return $null }
    $t = $Text -replace "`0", ''
    $m = [regex]::Matches($t, '(\d{1,3}(?:[\.,]\d)?)\s?%')
    if ($m.Count -eq 0) { return $null }
    $v = [double](($m[$m.Count - 1].Groups[1].Value) -replace ',', '.')
    if ($v -gt 100) { return $null }
    return $v
}

# Runs one built-in tool hidden, its output going to a temp file that is read
# every few seconds for progress. Returns ExitCode, Output (plain text), Minutes.
# Kept in one place so tests can stand in for it.
function Invoke-RepairTool([string]$Exe, [string[]]$Arguments, [string]$Label) {
    $tmpOut = [IO.Path]::GetTempFileName()
    $tmpErr = [IO.Path]::GetTempFileName()
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $raw = ''; $code = 1
    try {
        $p = Start-Process -FilePath $Exe -ArgumentList $Arguments -WindowStyle Hidden -PassThru -RedirectStandardOutput $tmpOut -RedirectStandardError $tmpErr -ErrorAction Stop
        $lastPct = -1.0; $lastBeat = 0
        while (-not $p.HasExited) {
            Start-Sleep -Seconds $global:TK.RepairPollSec
            $now = Read-SharedText $tmpOut
            $pct = Get-RepairPercent $now
            $mins = [int][math]::Floor($sw.Elapsed.TotalMinutes)
            if ($null -ne $pct -and $pct -ge $lastPct + 5) {
                $lastPct = $pct; $lastBeat = $sw.Elapsed.TotalSeconds
                Write-Info ($Label + ': ' + ('{0:N0}' -f $pct) + '% (' + (Format-Count $mins 'minute') + ' so far)')
            } elseif ($sw.Elapsed.TotalSeconds - $lastBeat -ge $global:TK.RepairBeatSec) {
                $lastBeat = $sw.Elapsed.TotalSeconds
                Write-Info ($Label + ': still working (' + (Format-Count $mins 'minute') + ' so far). Please leave it running.')
            }
        }
        $p.WaitForExit()
        $code = $p.ExitCode
        if ($null -eq $code) { $code = 0 }
        $raw = (Read-SharedText $tmpOut) + [Environment]::NewLine + (Read-SharedText $tmpErr)
    } catch {
        $raw = ('Could not start ' + $Exe + ': ' + $_.Exception.Message)
        $code = -1
    } finally {
        $sw.Stop()
        Remove-Item -LiteralPath $tmpOut, $tmpErr -Force -ErrorAction SilentlyContinue
    }
    return [pscustomobject]@{ ExitCode = [int]$code; Output = (ConvertFrom-RepairRaw $raw); Minutes = [math]::Round($sw.Elapsed.TotalMinutes, 1) }
}

# Reads a file another process is still writing. Detects UTF-16 (sfc) vs. OEM/ANSI (DISM).
function Read-SharedText([string]$Path) {
    try {
        $fs = New-Object IO.FileStream($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite, Delete')
        try {
            $ms = New-Object IO.MemoryStream
            $fs.CopyTo($ms)
            $b = $ms.ToArray()
        } finally { $fs.Dispose() }
        if ($b.Length -eq 0) { return '' }
        $zeros = 0; $n = [math]::Min($b.Length, 400)
        for ($i = 1; $i -lt $n; $i += 2) { if ($b[$i] -eq 0) { $zeros++ } }
        if ($zeros -gt ($n / 4)) { return [Text.Encoding]::Unicode.GetString($b) }
        return [Text.Encoding]::Default.GetString($b)
    } catch { return '' }
}

# Pure: what DISM said. Status: healthy | repairable | repaired | not-repairable | source-missing | pending-restart | needs-admin | failed.
function Get-DismResult([int]$ExitCode, [string]$Output) {
    $o = $Output
    $code = ''
    # 2.1.0: the 0x8... code is the same in every Windows language (the "Error:" label is not).
    $m = [regex]::Match($o, '(?i)\b(0x8[0-9a-f]{7})\b')
    if ($m.Success) { $code = $m.Groups[1].Value.ToLowerInvariant() }
    elseif ($ExitCode -lt 0 -or $ExitCode -gt 0xFFFF) { $code = ('0x{0:x8}' -f ([int64]$ExitCode -band [int64]4294967295)) }
    elseif ($ExitCode -ne 0) { $code = [string]$ExitCode }
    if ($code) { $o = $o + ' ' + $code }
    $st = 'failed'; $plain = ''
    if ($ExitCode -eq 740 -or $o -match '(?i)Elevated permissions are required') { $st = 'needs-admin'; $plain = (Get-RepairNeedsAdminText) }
    elseif ($o -match '(?i)0x800f081f|0x800f0906|0x800f0907|0x800f0950|source files could not be (found|downloaded)') { $st = 'source-missing'; $plain = 'DISM found damage but could not get clean copies of the files. That usually means no internet, or Windows Update is blocked or broken on this PC. Connect to the internet and try again; if it keeps failing, Microsoft''s "repair install" (keep files and apps) fixes it.' }
    elseif ($o -match '(?i)0x800f082f|pending (system )?(changes|operations)|restart.*pending') { $st = 'pending-restart'; $plain = 'Windows has updates or changes waiting for a restart. Restart the PC and run this again.' }
    elseif ($o -match '(?i)component store cannot be repaired|is not repairable') { $st = 'not-repairable'; $plain = 'DISM says the Windows component store is damaged and cannot be repaired here. Microsoft''s "repair install" (keep files and apps) is the usual fix.' }
    elseif ($o -match '(?i)The component store is repairable') { $st = 'repairable'; $plain = 'DISM found damage it can repair. Tick "Repair Windows system files" in Clean & speed up (or text menu item 29) to fix it.' }
    elseif ($o -match '(?i)The restore operation completed successfully') {
        if ($o -match '(?i)The component store corruption was repaired') { $st = 'repaired'; $plain = 'DISM found damaged Windows files and repaired them.' }
        else { $st = 'repaired'; $plain = 'DISM finished: the Windows component store is healthy (anything damaged was repaired).' }
    }
    elseif ($o -match '(?i)No component store corruption detected') { $st = 'healthy'; $plain = 'DISM found no damage in the Windows component store.' }
    elseif ($ExitCode -eq 0 -and $o -match '(?i)The operation completed successfully') { $st = 'healthy'; $plain = 'DISM finished without finding a problem.' }
    elseif ($ExitCode -eq 0) { $st = 'not-read'; $plain = ('DISM finished (exit code 0), but its answer was not read: ' + $global:TK.NotReadLanguage + '. The full output is in the log file.') }
    else { $plain = ('DISM did not finish' + $(if ($code) { ' (error ' + $code + ')' } elseif ($ExitCode -ne 0) { ' (exit code ' + $ExitCode + ')' } else { '' }) + '. The full output is in the log file.') }
    return [pscustomobject]@{ Tool = 'DISM'; Status = $st; Plain = $plain; ExitCode = $ExitCode; ErrorCode = $code }
}

# Pure: what System File Checker said.
function Get-SfcResult([int]$ExitCode, [string]$Output) {
    $o = ($Output -replace "`0", '') -replace '\s+', ' '
    $st = 'failed'; $plain = ''
    if ($o -match '(?i)must be an administrator|requires administrator') { $st = 'needs-admin'; $plain = (Get-RepairNeedsAdminText) }
    elseif ($o -match '(?i)did not find any integrity violations') { $st = 'healthy'; $plain = 'System File Checker found no damaged Windows files.' }
    elseif ($o -match '(?i)found corrupt files and successfully repaired them') { $st = 'repaired'; $plain = 'System File Checker found damaged Windows files and repaired them. Restart the PC to finish.' }
    elseif ($o -match '(?i)found corrupt files but was unable to fix some of them') { $st = 'not-repairable'; $plain = 'System File Checker found damaged files it could not fix. Restart and run the repair once more; if it still says this, Microsoft''s "repair install" (keep files and apps) is the usual fix. Details are in C:\Windows\Logs\CBS\CBS.log.' }
    elseif ($o -match '(?i)system repair pending|requires a reboot to complete') { $st = 'pending-restart'; $plain = 'A Windows repair is waiting for a restart. Restart the PC and run this again.' }
    elseif ($o -match '(?i)could not perform the requested operation|could not start the repair service') { $st = 'failed'; $plain = 'System File Checker could not run. Restart the PC and try again.' }
    elseif ($o.Trim() -and $ExitCode -eq 0) { $st = 'not-read'; $plain = ('System File Checker finished, but its answer was not read: ' + $global:TK.NotReadLanguage + '. The full output is in the log file.') }
    else { $plain = ('System File Checker did not report a result' + $(if ($ExitCode -ne 0) { ' (exit code ' + $ExitCode + ')' } else { '' }) + '. The full output is in the log file.') }
    return [pscustomobject]@{ Tool = 'SFC'; Status = $st; Plain = $plain; ExitCode = $ExitCode }
}

# Pure: one plain summary for both. Level Good / Look / Attention / Unknown.
function Get-RepairSummary($Dism, $Sfc, [bool]$CheckOnly) {
    $parts = @(); $level = 'Good'; $notRead = $false
    foreach ($r in @($Dism, $Sfc)) {
        if (-not $r) { continue }
        $parts += $r.Plain
        switch ($r.Status) {
            'healthy'         { }
            'repaired'        { }
            'repairable'      { if ($level -eq 'Good') { $level = 'Look' } }
            'pending-restart' { if ($level -eq 'Good') { $level = 'Look' } }
            'needs-admin'     { if ($level -eq 'Good') { $level = 'Unknown' } }
            'not-read'        { if ($level -eq 'Good') { $level = 'Unknown' }; $notRead = $true }
            default           { $level = 'Attention' }
        }
    }
    $head = $(switch ($level) {
        'Good'    { if ($CheckOnly) { 'Windows system files look healthy.' } else { 'Windows system files are healthy now.' } }
        'Look'    { 'Windows system files need a little attention.' }
        'Unknown' { if ($notRead) { 'Windows system files: not read (the answer is in the log file).' } else { 'Windows system files could not be checked.' } }
        default   { 'Windows system files have a problem the repair could not fix.' }
    })
    if ($CheckOnly -and $level -eq 'Good') { $parts += 'This was the quick read-only check. The full repair (DISM + System File Checker) is optional and takes 10 to 30+ minutes.' }
    return [pscustomobject]@{ Level = $level; Headline = $head; Text = ($parts -join ' ') }
}

function Get-RepairLogPath([string]$Kind) {
    $dir = $global:TK.Session
    if (-not $dir) { $dir = $global:TK.Reports }
    if (-not $dir) { $dir = [IO.Path]::GetTempPath() }
    return (Join-Path $dir ('windows-file-' + $Kind + '_' + (Get-Date -Format 'yyyy-MM-dd_HHmm') + '.log'))
}

# The whole job. -CheckOnly = DISM /CheckHealth only (read-only, about a minute).
# Returns Status ('done'|'needs-admin'|'cancelled'), Summary, LogFile, Dism, Sfc.
function Invoke-WindowsRepair([switch]$CheckOnly, [switch]$SkipPrompt) {
    $title = $(if ($CheckOnly) { 'Windows system files: quick check (read-only)' } else { 'Repair Windows system files (DISM + System File Checker)' })
    Write-Title $title
    if (-not (Test-IsAdmin)) {
        Write-Warn (Get-RepairNeedsAdminText)
        return [pscustomobject]@{ Status = 'needs-admin'; Summary = (Get-RepairSummary ([pscustomobject]@{ Tool = 'DISM'; Status = 'needs-admin'; Plain = (Get-RepairNeedsAdminText) }) $null ([bool]$CheckOnly)); LogFile = ''; Dism = $null; Sfc = $null }
    }
    if (-not $CheckOnly) {
        Write-Warn ('This takes 10 to 30 minutes or more. Keep the PC on and plugged in, and leave this window open. It can''t be stopped part-way.')
        if (-not $SkipPrompt -and -not (Read-YesNo 'Start the repair now?' $false)) { Write-Info 'Repair not started. Nothing was changed.'; return [pscustomobject]@{ Status = 'cancelled'; Summary = $null; LogFile = ''; Dism = $null; Sfc = $null } }
    }
    $log = Get-RepairLogPath $(if ($CheckOnly) { 'check' } else { 'repair' })
    $nl = [Environment]::NewLine
    $logText = ('PC Tune-up Toolkit ' + $global:TK.Version + ' - ' + $title + $nl + 'Computer: ' + $env:COMPUTERNAME + '   Started: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + $nl)
    $dismArgs = @('/Online', '/Cleanup-Image', $(if ($CheckOnly) { '/CheckHealth' } else { '/RestoreHealth' }), '/English')
    Write-Info ('Running DISM ' + ($dismArgs -join ' ') + '...')
    Write-JobLog ('Windows file ' + $(if ($CheckOnly) { 'check' } else { 'repair' }) + ': DISM ' + ($dismArgs -join ' '))
    $dismExe = Join-Path (Get-RepairSystemDir) 'dism.exe'
    $d = Invoke-RepairTool $dismExe $dismArgs 'DISM'
    $dr = Get-DismResult $d.ExitCode $d.Output
    $logText += ($nl + '===== dism.exe ' + ($dismArgs -join ' ') + '  (exit ' + $d.ExitCode + ', ' + $d.Minutes + ' min) =====' + $nl + $d.Output + $nl)
    Write-Info $dr.Plain
    $sr = $null
    if (-not $CheckOnly -and $dr.Status -ne 'needs-admin') {
        Write-Info 'Running System File Checker (sfc /scannow)...'
        Write-JobLog 'Windows file repair: sfc /scannow'
        $sfcExe = Join-Path (Get-RepairSystemDir) 'sfc.exe'
        $s = Invoke-RepairTool $sfcExe @('/scannow') 'System File Checker'
        $sr = Get-SfcResult $s.ExitCode $s.Output
        $logText += ($nl + '===== sfc.exe /scannow  (exit ' + $s.ExitCode + ', ' + $s.Minutes + ' min) =====' + $nl + $s.Output + $nl)
        Write-Info $sr.Plain
    }
    $sum = Get-RepairSummary $dr $sr ([bool]$CheckOnly)
    $logText += ($nl + '===== Summary =====' + $nl + $sum.Headline + ' ' + $sum.Text + $nl + 'Finished: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + $nl)
    try { [IO.File]::WriteAllText($log, $logText, (New-Object Text.UTF8Encoding($true))) } catch { Write-Warn ('Could not save the log: ' + $_.Exception.Message); $log = '' }
    if (-not $CheckOnly) { Add-Action 'Windows repair' ('Ran DISM /RestoreHealth and sfc /scannow: ' + $sum.Headline) 'Nothing to undo: it only puts back damaged Windows files from Microsoft''s own copies. System Restore can roll Windows back if needed.' }
    if ($sum.Level -eq 'Good') { Write-Good $sum.Headline } else { Write-Warn $sum.Headline }
    if ($log) { Write-Info ('Full output saved: ' + $log) }
    return [pscustomobject]@{ Status = 'done'; Summary = $sum; LogFile = $log; Dism = $dr; Sfc = $sr }
}

function Show-WindowsRepairText {
    Write-Title 'Windows system files (DISM + System File Checker)'
    Write-Info ' 1. Quick check only (read-only, about a minute: DISM /CheckHealth)'
    Write-Info (' 2. Repair (DISM /RestoreHealth, then sfc /scannow; ' + $global:TK.RepairEstimate + ')')
    Write-Info ' 0. Back'
    $c = ([string](Read-Host '  Choose')).Trim()
    if ($c -eq '1') { [void](Invoke-WindowsRepair -CheckOnly); return }
    if ($c -eq '2') { Assert-BeforeReport; [void](Invoke-WindowsRepair); return }
    Write-Info 'Nothing was run.'
}
