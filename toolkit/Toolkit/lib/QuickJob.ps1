# =====================================================================
#  QuickJob.ps1 - the standard slow-PC flow in order, asking before each
#  step: BEFORE report > restore point > temp files > browser caches >
#  Windows Update leftovers > shader caches > crash dumps / error reports /
#  thumbnails > Recycle Bin > startup review > AFTER report.
#  Every step keeps its own previews and y/n questions. Startup review never
#  offers to turn off protected entries (see Get-StartupProtection).
# =====================================================================

# Asks before each Quick Job step. Returns 'go', 'skip' or 'stop'.
function Read-StepChoice([string]$Next) {
    Write-Host ''
    Write-Host ('  NEXT: ' + $Next) -ForegroundColor Cyan
    $a = Read-Host '  Enter = do it, s = skip this step, q = stop Quick Job'
    if ($a -match '^\s*q') { return 'stop' }
    if ($a -match '^\s*s') { return 'skip' }
    return 'go'
}

# Optional tweaks: Enter skips (never on by default on a friend's PC).
function Read-OptionalStepChoice([string]$Next) {
    Write-Host ''
    Write-Host ('  NEXT (optional): ' + $Next) -ForegroundColor Cyan
    $a = Read-Host '  This is optional and off by default. Type y to run it, Enter = skip, q = stop Quick Job'
    if ($a -match '^\s*q') { return 'stop' }
    if ($a -match '^\s*y') { return 'go' }
    return 'skip'
}

function Invoke-AfterReport {
    if (-not (Test-BeforeReportExists)) { Write-Bad 'No BEFORE report in this job folder, so there is nothing to compare with.'; return }
    New-SnapshotReport 'after'
    $out = New-ComparisonReport
    Write-FreeSpaceSummary
    if ($out -and (Read-YesNo 'Copy the before/after report to the Desktop?' $false)) {
        try {
            $dest = Copy-ReportToDesktop $out 'before and after'
            Write-Good ('Copied to ' + $dest)
        } catch { Write-Warn ('Could not copy the report to the Desktop: ' + $_.Exception.Message) }
    }
    if ($out -and (Read-YesNo 'Open the before/after page to show the customer?' $true)) { Start-Process $out }
}

# Prints the honest free-space lines (text mode), using the AFTER report's reading.
function Write-FreeSpaceSummary {
    $after = Read-Json (Join-Path $global:TK.Session 'after.json')
    $endFree = $null; $endTime = ''
    if ($after) { $d = @($after.Disks) | Where-Object { $_ -and $_.Drive -eq $env:SystemDrive } | Select-Object -First 1; if ($d) { $endFree = [double]$d.FreeBytes; $endTime = [string]$after.TakenAt } }
    $fs = Get-FreeSpaceSummary $endFree $endTime
    if (-not $fs) { return }
    Write-Host ''
    Write-Info ('Deleted by the toolkit: ' + (Format-Bytes $fs.Deleted))
    Write-Info ($fs.Drive + ' free space during the cleanup: ' + (Format-Bytes $fs.StartFree) + ' -> ' + (Format-Bytes $fs.EndFree) + ' (' + (Get-TimeOnly $fs.StartTime) + ' -> ' + (Get-TimeOnly $fs.EndTime) + ')')
    if ($fs.Note) { Write-Warn $fs.Note }
}

# Standard slow-PC flow, in order, asking before each step.
function Invoke-QuickJob {
    Write-Title 'Quick Job: BEFORE > restore point > cleanups > startup review > AFTER'
    Write-Info 'Each step still shows what it will do and asks before changing anything.'
    Write-Info 'Personal files, Downloads, games, game saves/worlds and browser logins are never touched.'
    if (Get-Command Get-SafeCleanupConfirmText -ErrorAction SilentlyContinue) { Write-Info (Get-SafeCleanupConfirmText) } else { Write-Warn (Get-CleanupTip) }

    $c = Read-StepChoice '1/10 BEFORE report'
    if ($c -eq 'stop') { return }
    if ($c -eq 'go') {
        if ((Test-BeforeReportExists) -and -not (Read-YesNo 'A BEFORE report already exists for this job. Redo it?' $false)) { Write-Info 'Keeping the existing BEFORE report.' }
        else { New-SnapshotReport 'before' }
    }

    Save-CleanupStart
    $c = Read-StepChoice '2/10 Restore point (safety net)'
    if ($c -eq 'stop') { return }
    if ($c -eq 'go') { if (-not (Assert-SafetyNet)) { Write-Info 'Quick Job stopped (no restore point).'; return } }

    $steps = @(
        @{ Name = '3/10 Clean temp files';                                     Run = { Invoke-TempCleanup } },
        @{ Name = '4/10 Browser caches (cache only - logins and passwords stay)'; Run = { Invoke-BrowserCleanup } },
        @{ Name = '5/10 Windows Update leftovers (OPTIONAL, 5-20 minutes: download cache, Delivery Optimization, DISM)'; Run = { Invoke-UpdateLeftoversCleanup } },
        @{ Name = '6/10 Graphics shader caches (NVIDIA / AMD / DirectX)';       Run = { Invoke-ShaderCacheCleanup } },
        @{ Name = '7/10 Crash dumps, error reports, thumbnail cache';           Run = { Invoke-CrashReportCleanup } },
        @{ Name = '8/10 Recycle Bin (shows size, asks first)';                  Run = { Invoke-RecycleBinEmpty } },
        @{ Name = '9/10 Review startup apps (protected ones cannot be turned off)'; Run = { Invoke-StartupManager } }
    )
    foreach ($st in $steps) {
        $c = Read-StepChoice $st.Name
        if ($c -eq 'stop') { return }
        if ($c -eq 'go') {
            # One failing step should not end the whole Quick Job.
            try { & $st.Run }
            catch {
                Write-Bad ('That step failed: ' + $_.Exception.Message)
                Write-JobLog ('ERROR in Quick Job step "' + $st.Name + '": ' + $_.Exception.Message)
            }
        }
    }

    $optional = @(
        @{ Name = 'Optional: stop Chrome and Edge starting in the background'; Run = { Invoke-BrowserBackgroundCleanup -SkipPrompt } },
        @{ Name = 'Optional: keep network adapters from sleeping';             Run = { Invoke-NetworkAdapterPowerSavingOff -SkipPrompt } },
        @{ Name = 'Optional: turn off hibernation (deletes hiberfil.sys)';     Run = { Invoke-HibernateOff -SkipPrompt } },
        @{ Name = 'Optional: remove Chrome''s on-device AI model';             Run = { Invoke-ChromeModelCleanup -SkipPrompt } },
        @{ Name = 'Optional: optimize SSDs now (TRIM, SSDs only, no defrag)';  Run = { Invoke-SsdTrim -SkipPrompt } }
    )
    foreach ($st in $optional) {
        $c = Read-OptionalStepChoice $st.Name
        if ($c -eq 'stop') { return }
        if ($c -eq 'go') {
            try { & $st.Run }
            catch {
                Write-Bad ('That step failed: ' + $_.Exception.Message)
                Write-JobLog ('ERROR in Quick Job step "' + $st.Name + '": ' + $_.Exception.Message)
            }
        }
    }

    Write-Host ''
    Write-Info 'Tip: restarting the PC first makes the AFTER report fairer (startup changes only show after a restart).'
    Write-Info 'If you restart, run Start.cmd again, continue this job and pick option 11.'
    $c = Read-StepChoice 'AFTER report + before/after page'
    if ($c -eq 'go') { Invoke-AfterReport }
    Write-Good 'Quick Job finished.'
}

# Step list used by the window version (Gui.ps1). Same steps, same order as
# Invoke-QuickJob above. Slow = the step can take 5-20 minutes (DISM).
function Get-QuickJobStepDefs {
    return @(
        [pscustomobject]@{ Key = 'before';  Title = 'Measure the PC (before)';               Sub = 'Records how the PC looks now, for the before/after report.'; Slow = $false; Estimate = '1 to 2 min' },
        [pscustomobject]@{ Key = 'restoreon'; Title = 'Turn on restore points (optional)'; Sub = 'Optional, off unless you tick it. Turns on System Protection for the system drive with about a 5% space limit, before the restore point step. Needs admin. Can be undone.'; Slow = $false; Estimate = 'under 1 min' },
        [pscustomobject]@{ Key = 'restore'; Title = 'Restore point';                          Sub = 'A safety net, so Windows can be rolled back later if needed.'; Slow = $false; Estimate = 'about 1 min' },
        [pscustomobject]@{ Key = 'temp';    Title = 'Temporary files';                        Sub = 'Old throwaway files. Files in use are skipped.'; Slow = $false; Estimate = '1 to 3 min' },
        [pscustomobject]@{ Key = 'browser'; Title = 'Browser cache';                          Sub = 'Cached files only. Passwords, bookmarks and open tabs are kept.'; Slow = $false; Estimate = '1 to 2 min' },
        [pscustomobject]@{ Key = 'updates'; Title = 'Windows Update leftovers';               Sub = 'Old replaced update files and the update download cache. Optional; can take 5 to 20 minutes.'; Slow = $true; Estimate = '5 to 20 min' },
        [pscustomobject]@{ Key = 'shaders'; Title = 'Graphics shader caches';                 Sub = 'Games rebuild these, so the first launch may load a little slower.'; Slow = $false; Estimate = 'about 1 min' },
        [pscustomobject]@{ Key = 'crash';   Title = 'Crash dumps, error reports and thumbnails'; Sub = 'Leftover diagnostic files and picture previews.'; Slow = $false; Estimate = 'about 1 min' },
        [pscustomobject]@{ Key = 'recycle'; Title = 'Recycle Bin';                            Sub = 'You''ll be asked first. Emptying it is permanent.'; Slow = $false; Estimate = 'under 1 min' },
        [pscustomobject]@{ Key = 'startup'; Title = 'Startup apps';                           Sub = 'Pauses so you can choose which apps or logon/boot tasks to turn off.'; Slow = $false; Estimate = 'you choose' },
        [pscustomobject]@{ Key = 'bloat';      Title = 'Preinstalled extra apps';                Sub = 'Only a short conservative list is offered. Nothing is removed unless you pick it.'; Slow = $false; Estimate = 'you choose' },
        [pscustomobject]@{ Key = 'browserbg';  Title = 'Stop Chrome and Edge starting in the background (optional)'; Sub = 'Optional tweak, off unless you tick it. Turns off background running and auto-start. The browsers stay installed. Edge WebView2 is not touched.'; Slow = $false; Estimate = 'under 1 min' },
        [pscustomobject]@{ Key = 'nicpower';   Title = 'Keep network adapters from sleeping (optional)'; Sub = 'Optional tweak, off unless you tick it. Turns off power-saving on physical Ethernet and Wi-Fi adapters only.'; Slow = $false; Estimate = 'under 1 min' },
        [pscustomobject]@{ Key = 'usbsuspend'; Title = 'Turn off USB selective suspend while plugged in (optional)'; Sub = 'Optional, off unless you tick it. Changes only the active power plan''s plugged-in value; on battery is left alone. Can be undone.'; Slow = $false; Estimate = 'under 1 min' },
        [pscustomobject]@{ Key = 'hibernate';  Title = 'Turn off hibernation (optional)'; Sub = 'Optional, off unless you tick it. Deletes hiberfil.sys with powercfg /h off. Also turns off Fast Startup and the Hibernate option. Skipped if hibernation is already off. Can be undone.'; Slow = $false; Estimate = 'under 1 min' },
        [pscustomobject]@{ Key = 'windowsold'; Title = 'Delete previous Windows installation (optional)'; Sub = 'Optional, off unless you tick it. Deletes Windows.old with Windows'' own Disk Cleanup. You will be asked twice, the exact size is shown first, and it cannot be undone: Go back to the previous Windows is lost.'; Slow = $false; Estimate = 'a few min'; Admin = $true },
        [pscustomobject]@{ Key = 'faststartup'; Title = 'Turn off Fast Startup (optional)'; Sub = 'Optional, off unless you tick it. Sets HiberbootEnabled to 0 so Shut down is a full shut down. Skipped if hibernation or Fast Startup is already off. Needs admin. Undo puts back the exact old value.'; Slow = $false; Estimate = 'under 1 min' },
        [pscustomobject]@{ Key = 'chromeai';   Title = 'Remove Chrome''s on-device AI model (optional)'; Sub = 'Optional, off unless you tick it. Sets the official Chrome policy so the model is not downloaded again, then deletes its folder. Chrome must be closed. The policy can be undone.'; Slow = $false; Estimate = 'under 1 min' },
        [pscustomobject]@{ Key = 'timecompare'; Title = 'Compare clock with internet time (optional)'; Sub = 'Optional, off unless you tick it. Asks time.windows.com for the time once (w32tm). Read-only, nothing to undo.'; Slow = $false; Estimate = 'under 1 min' },
        [pscustomobject]@{ Key = 'timesync';   Title = 'Sync the clock now (optional)'; Sub = 'Optional, off unless you tick it. Runs Windows'' own w32tm /resync. Needs admin. Nothing to undo: it only sets the right time.'; Slow = $false; Estimate = 'under 1 min' },
        [pscustomobject]@{ Key = 'trim';       Title = 'Optimize SSDs now (TRIM) (optional)'; Sub = 'Optional, off unless you tick it. Runs Windows'' own Optimize-Volume -ReTrim on SSDs only. Hard drives are skipped and nothing is defragmented.'; Slow = $false; Estimate = 'under 1 min' },
        [pscustomobject]@{ Key = 'hddopt';     Title = 'Optimize hard drives now (optional)'; Sub = 'Optional, off unless you tick it. Runs Windows'' own Optimize-Volume -Defrag on hard drives only. SSDs, unknown media types and removable drives are skipped. Can take a long time. Needs admin.'; Slow = $true; Estimate = 'several min to hours'; Admin = $true },
        [pscustomobject]@{ Key = 'memdiag';    Title = 'Schedule Windows Memory Diagnostic (optional)'; Sub = 'Optional, off unless you tick it. Schedules the built-in test for your next restart. Runs on your next restart. You restart yourself. This toolkit never restarts the PC. Needs admin.'; Slow = $false; Estimate = 'under 1 min'; Admin = $true },
        [pscustomobject]@{ Key = 'smb1';       Title = 'Turn off SMBv1 (optional)'; Sub = 'Optional, off unless you tick it. Turns SMBv1 off with Microsoft''s documented commands. A very old NAS, printer or scanner may stop connecting. You will be asked twice. Can be undone. Never changes SMBv2, SMBv3 or signing. Needs admin.'; Slow = $false; Estimate = 'under 1 min'; Admin = $true },
        [pscustomobject]@{ Key = 'mouseaccel'; Title = 'Turn off mouse acceleration (optional)'; Sub = 'Optional, off unless you tick it. Turns off "Enhance pointer precision" for this user (MouseSpeed and both thresholds to 0). No admin needed. Can be undone.'; Slow = $false; Estimate = 'under 1 min' },
        [pscustomobject]@{ Key = 'volscan';    Title = 'Scan drives for file system errors (optional)'; Sub = 'Optional, off unless you tick it. Runs Windows'' own Repair-Volume -Scan on fixed NTFS drives. Scan only: nothing is fixed. Needs admin.'; Slow = $true; Estimate = 'a few min per drive' },
        [pscustomobject]@{ Key = 'repair';     Title = 'Repair Windows system files (optional)'; Sub = 'Optional, off unless you tick it. Runs Windows'' own DISM /RestoreHealth, then sfc /scannow. Needs admin. Can''t be stopped part-way. The full output is saved in the Reports folder.'; Slow = $true; Estimate = '10 to 30+ min' },
        [pscustomobject]@{ Key = 'after';      Title = 'Measure the PC again (after)';          Sub = 'Creates the before/after report.'; Slow = $false; Estimate = '1 to 2 min' }
    )
}
