# =====================================================================
#  Main.ps1 - PC Tune-up Toolkit TEXT menu, v3.8.0 (fallback for the window
#  version). Started by Start-TextMode.cmd as admin (or by Start.cmd if the
#  window version cannot start)
#  with -ExecutionPolicy Bypass for this process only.
#
#  Headless read-only mode (no admin needed, never prompts, no changes):
#    powershell -NoProfile -ExecutionPolicy Bypass -File Main.ps1 -ReportOnly -OutDir C:\Temp\pctk
# =====================================================================
param(
    [switch]$ReportOnly,   # BEFORE report only: no restore point, no changes, no prompts, no online update check
    [string]$OutDir        # where -ReportOnly writes before.json / before.html
)
$ErrorActionPreference = 'Continue'
$lib = Join-Path $PSScriptRoot 'lib'
. (Join-Path $lib 'Common.ps1')
. (Join-Path $lib 'Health.ps1')
. (Join-Path $lib 'Browser.ps1')
. (Join-Path $lib 'Sketchy.ps1')
. (Join-Path $lib 'Report.ps1')
. (Join-Path $lib 'Cleanup.ps1')
. (Join-Path $lib 'Space.ps1')
. (Join-Path $lib 'Gaming.ps1')
. (Join-Path $lib 'GamingCheck.ps1')
. (Join-Path $lib 'UndoLib.ps1')
. (Join-Path $lib 'QuickJob.ps1')
. (Join-Path $lib 'Uninstall.ps1')
. (Join-Path $lib 'Network.ps1')
. (Join-Path $lib 'Repair.ps1')
. (Join-Path $lib 'Crashes.ps1')
. (Join-Path $lib 'SleepBoot.ps1')
. (Join-Path $lib 'OneDrive.ps1')
. (Join-Path $lib 'SystemSafety.ps1')
. (Join-Path $lib 'Upkeep.ps1')
. (Join-Path $lib 'Support.ps1')
. (Join-Path $lib 'Maint.ps1')
. (Join-Path $lib 'Devices.ps1')
. (Join-Path $lib 'Protect.ps1')
. (Join-Path $lib 'JobState.ps1')
. (Join-Path $lib 'BackupSignin.ps1')
. (Join-Path $lib 'Workplace.ps1')
. (Join-Path $lib 'Visit.ps1')

# ---------------------------------------------------------------------
#  -ReportOnly: read-only, non-interactive. Exit code 0 = report written.
# ---------------------------------------------------------------------
if ($ReportOnly) {
    $code = 0
    try {
        $global:TK.Root = Split-Path -Parent $PSScriptRoot
        try { if (Get-Command Initialize-NeverTouchLists -ErrorAction SilentlyContinue) { [void](Initialize-NeverTouchLists) } } catch { }
        if (-not $OutDir) {
            $OutDir = Join-Path (Join-Path $global:TK.Root 'Reports') ('{0}_{1}_reportonly' -f $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM-dd_HHmm'))
        }
        $OutDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)
        New-Item -ItemType Directory -Path $OutDir -Force -ErrorAction Stop | Out-Null
        Set-Session $OutDir
        $global:TK.Log = $null; $global:TK.UndoFile = $null; $global:TK.ActionsFile = $null   # nothing is changed, so nothing to log/undo
        $admin = $false
        try { $admin = Test-IsAdmin } catch { }
        if (-not $admin) { Write-Warn 'Not running as administrator - some checks will be limited (noted in the report).' }
        New-SnapshotReport 'before' $false
        Write-Info ('JSON: ' + (Join-Path $OutDir 'before.json'))
    } catch {
        Write-Bad ('Report failed: ' + $_.Exception.Message)
        Write-Info ([string]$_.ScriptStackTrace)
        $code = 1
    }
    exit $code
}

# ---------------------------------------------------------------------
#  Interactive menu
# ---------------------------------------------------------------------
try { $Host.UI.RawUI.WindowTitle = 'PC Tune-up Toolkit' } catch { }

if (-not (Test-IsAdmin)) {
    Write-Bad 'Not running as administrator. Close this window and double-click Start.cmd instead.'
    Wait-Key; exit 1
}
if ($PSVersionTable.PSVersion.Major -lt 5) {
    Write-Bad ('PowerShell ' + $PSVersionTable.PSVersion + ' is too old. Windows 10/11 has 5.1 built in.')
    Wait-Key; exit 1
}
if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
    Write-Warn 'Running 32-bit PowerShell on 64-bit Windows. Some checks may be incomplete.'
}

Initialize-Toolkit $PSScriptRoot
Write-Title ('PC Tune-up Toolkit ' + $global:TK.Version + ' - ' + $env:COMPUTERNAME)
if (Get-Command Get-FirstRunStatus -ErrorAction SilentlyContinue) {
    $fr = Get-FirstRunStatus
    foreach ($fm in @($fr.Messages)) { if ($fm) { Write-Warn $fm } }
    if ($fr.FromZip) {
        Write-Bad 'Extract the whole toolkit folder first, then run Start-TextMode.cmd from the extracted folder.'
        Wait-Key; exit 1
    }
}
if (Get-Command Get-RepairDriveStatus -ErrorAction SilentlyContinue) {
    $rd = Get-RepairDriveStatus
    if ($rd -and $rd.FromRemovable) {
        Write-Warn $rd.Banner
    }
}
# 3.8.0: an unreadable never-touch file blocks changes; Smart App Control can block the app.
try { $ntb = Get-NeverTouchBlockedText; if ($ntb) { Write-Bad $ntb } } catch { }
try { $sacm = Get-SmartAppControlMessage; if ($sacm) { Write-Warn $sacm } } catch { }
if (-not (Test-WelcomeSeen)) {
    Write-Info $global:TK.WelcomeTitle
    foreach ($wl in ((Get-WelcomeText) -split "`r?`n")) { if ($wl) { Write-Info ('  ' + $wl) } }
    if (Read-YesNo "Don't show this again?" $false) { if (-not (Set-WelcomeSeen)) { Write-Warn 'Could not save that here, so it will show again next time.' } }
}
if (Get-Command Test-ShouldShowWhatsNew -ErrorAction SilentlyContinue) {
    if (Test-ShouldShowWhatsNew) {
        Write-Info $global:TK.WhatsNewTitle
        foreach ($wl in ((Get-WhatsNewText) -split "`r?`n")) { if ($wl) { Write-Info ('  ' + $wl) } }
        if (Read-YesNo "Don't show this again?" $true) { [void](Dismiss-WhatsNew) }
    }
}
if (-not (Test-IsAdmin) -and (Get-Command Get-LimitedModeText -ErrorAction SilentlyContinue)) {
    Write-Info (Get-LimitedModeText $false)
    Write-Info 'Type A at the menu to Restart as admin. Windows will ask once. If you say No, this menu stays open in limited mode.'
}
Open-Session

# 3.9.0: one header style for every menu group (presentation only).
function Write-MenuHeader([string]$Text) {
    Write-Host ''
    Write-Info ('--- ' + $Text + ' ' + ('-' * [Math]::Max(3, 60 - $Text.Length)))
}

function Show-Menu {
    Write-Title ('PC Tune-up Toolkit - ' + $env:COMPUTERNAME)
    $b = $(if (Test-BeforeReportExists) { 'done' } else { 'not yet' })
    $rp = Read-Json (Join-Path $global:TK.Session 'restorepoint.json')
    $r = 'not yet'
    if ($rp -and $rp.Created) { $r = 'done' } elseif ($rp -and $rp.PSObject.Properties['Reused'] -and $rp.Reused) { $r = 'using the one from ' + $rp.Time + ' (Windows makes one per 24 hours)' } elseif ($rp -and $rp.UserAcceptedRisk) { $r = 'not made (you chose to continue)' }
    Write-Info ('Job folder: ' + $global:TK.Session)
    Write-Info ('Before report: ' + $b + '   |   Restore point: ' + $r)
    Write-MenuHeader 'Start here'
    Write-Info ' 1. Quick job (before report > restore point > all cleanups > startup > after report)'
    Write-Info ' 2. Before report'
    Write-Info '11. After report + before/after page for the customer'
    Write-Info '12. Undo this job''s changes / System Restore'
    Write-Info '13. Open the job folder'
    Write-Info '41. Shareable summary (short by default; full text one step away; PC name, serials, addresses and network names hidden)'
    Write-MenuHeader 'Clean up'
    Write-Info ' 3. Create restore point now (otherwise made automatically before the first change)'
    Write-Info ' 4. Clean temp files'
    Write-Info ' 5. Empty Recycle Bin (ask the customer first)'
    Write-Info ' 6. Windows Disk Cleanup / component cleanup (optional, slow)'
    Write-Info ' 7. Startup apps - turn off chosen ones'
    Write-Info '14. Windows Update leftovers (download cache, Delivery Optimization, DISM)'
    Write-Info '15. Graphics shader caches (NVIDIA / AMD / DirectX)'
    Write-Info '16. Crash dumps, error reports, thumbnail cache'
    Write-Info '22. Space report (list only: biggest folders and game installs)'
    Write-Info '27. Old app data (folders left by removed apps; 50 MB+, unused 90+ days; Recycle Bin only)'
    Write-MenuHeader 'Apps and browsers'
    Write-Info ' 8. Remove preinstalled extra apps (pick from list)'
    Write-Info ' 9. Browsers - extension report + clear cache only'
    Write-Info '18. Optional: stop Chrome and Edge starting in the background'
    Write-Info '21. Optional: remove Chrome''s on-device AI model (policy can be undone)'
    Write-Info '23. Uninstall apps (list by size, runs each app''s own uninstaller; can''t be undone)'
    Write-MenuHeader 'Gaming'
    Write-Info '10. Gaming tune-up'
    Write-Info '17. Gaming check (read-only: refresh rate, RAM speed, driver, Game Bar, temps)'
    Write-Info '26. Optional: use the strong GPU for chosen games (only on PCs with two graphics chips)'
    Write-Info '30. Mouse acceleration (shows it; optional: turn it off, can be undone)'
    Write-Info '58. Optimizations for windowed games (Windows 11: report + open Graphics settings; on Windows 10 the card says Windows 11 only)'
    Write-MenuHeader 'Checks (read-only)'
    Write-Info '24. Slow-startup report (read-only: recent startup times and what Windows flagged)'
    Write-Info '28. Connection check (read-only: ping router and internet, jitter, packet loss, DNS time)'
    Write-Info '29. Windows system files: quick check (read-only) or repair (DISM + SFC, 10 to 30+ min)'
    Write-Info '31. Page file check (read-only, advice only)'
    Write-Info '32. Crash finder (read-only: game and app crashes, blue screens, power cuts, GPU driver resets)'
    Write-Info '33. Storage health (read-only: drive status, wear and error counters)'
    Write-Info '34. Sleep and battery (read-only: what wakes the PC, wake timers, battery wear)'
    Write-Info '35. Boot time trend (read-only: startup times over 30 days, what slows them)'
    Write-Info '36. OneDrive report (read-only: which folders are in OneDrive, online-only vs on this PC)'
    Write-Info '38. Controlled Folder Access blocks (read-only: apps blocked from protected folders)'
    Write-Info '39. Disk check (dirty flag + NTFS errors; optional: scan only, needs admin)'
    Write-Info '42. Antivirus report (read-only: what Windows Security Center says is on and up to date)'
    Write-Info '43. Clock check (offline: sync setting and last sync; optional: compare with internet time, sync now)'
    Write-Info '44. Restart and failed updates (read-only: pending restart reasons, updates that failed in 30 days)'
    Write-Info '45. Storage Sense and Downloads (read-only: warns if it is set to delete files in Downloads)'
    Write-Info '48. Windows support (read-only: end of updates, ESU dates with Microsoft sources, Windows 11 readiness)'
    Write-Info '49. Leftover Windows space (Windows.old size; reserved storage explained only; optional read-only component store check)'
    Write-Info '60. Device encryption (status only; never shows a recovery key)'
    Write-Info '64. Backup (File History status; never starts a backup)'
    Write-Info '65. Windows activation (status only; never shows a product key)'
    Write-Info '66. Sign-in and Remote Desktop (automatic sign-in, UAC, Remote Desktop; report-only)'
    Write-Info '67. Work or school (join status only; never joins, leaves or unenrolls)'
    Write-Info '77. Disk errors and upgrade options (read-only: drive errors in 30 days, memory slots, BIOS, board)'
    Write-MenuHeader 'Optional settings (asks first)'
    Write-Info '19. Optional: keep network adapters from sleeping'
    Write-Info '20. Optional: turn off hibernation (deletes hiberfil.sys, undo turns it back on)'
    Write-Info '25. SSD TRIM check (report; optional: optimize SSDs now, SSDs only, no defrag)'
    Write-Info '37. Fast Startup (shows it; optional: turn it off, needs admin, can be undone)'
    Write-Info '40. Restore points (shows them; optional: turn on with about a 5% cap, can be undone)'
    Write-Info '46. USB selective suspend (shows it; optional: turn it off while plugged in, can be undone)'
    Write-Info '47. Laptop power (laptops only: power mode, charge rate and battery health if Windows reports them; health is an estimate)'
    Write-Info '50. Windows Recovery Environment (shows reagentc /info; optional /enable, never resizes disks)'
    Write-Info '51. Memory Diagnostic (last official result; optional schedule at next restart, you restart yourself)'
    Write-Info '52. SMBv1 (report client and server; optional disable with undo, never SMBv2/v3 or signing)'
    Write-Info '53. Optimize hard drives (optional: HDDs only, skip SSDs, unknown and removable)'
    Write-MenuHeader 'Devices and troubleshooters'
    Write-Info '54. Wireless network report (last 3 days, official netsh report; no network reset)'
    Write-Info '55. Printers (status + official troubleshooter; optional spooler restart; queue clear needs a second confirm)'
    Write-Info '56. Audio (devices + official troubleshooter; never changes the default device)'
    Write-Info '57. Bluetooth (status + official troubleshooter; never unpairs or disables the adapter)'
    Write-Info '59. Restartable apps (report-only; opens Sign-in options)'
    Write-Info '61. Camera (status + official troubleshooter and Settings; never disables the camera or changes privacy)'
    Write-MenuHeader 'Visit and tech tools'
    Write-Info '62. Compare two saved checks (plain English; no score)'
    Write-Info '63. Saved checks (list and delete Check this PC reports)'
    Write-Info '68. Since last time (what changed since the last check + saved-check list; read-only, no score)'
    Write-Info '69. Visit report (one page: what was checked, changed, skipped and undone on this visit)'
    Write-Info '71. Copy never-touch from a USB stick (shows the new lines first; merges into .txt only, never removes lines)'
    Write-Info '74. Back up files first (copy Desktop, Documents, Pictures to a USB drive; copy only, nothing pre-ticked)'
    Write-Info '75. Tech handoff page (this PC in short, what needs attention, what to tell the customer)'
    Write-Info '76. Protected on this PC (built-in protections, current wallpaper, never-touch.txt)'
    Write-MenuHeader 'Other'
    if (-not (Test-IsAdmin)) { Write-Info ' A. Restart as admin (Windows will ask once; if you say No, this menu stays open)' }
    Write-Info ' 0. Exit'
    if (Get-Command Get-LimitedModeText -ErrorAction SilentlyContinue) {
        $n = Get-LimitedModeText ([bool](Test-IsAdmin))
        if ($n) { Write-Info $n }
    } elseif (Get-Command Get-StandardUserNote -ErrorAction SilentlyContinue) {
        $n = Get-StandardUserNote ([bool](Test-IsAdmin))
        if ($n) { Write-Info $n }
    }
    Write-Host ''
}

while ($true) {
    Show-Menu
    $choice = ([string](Read-Host '  Choose a number')).Trim()
    try {
        $textChange = @('1','3','4','5','6','7','8','9','10','12','14','15','16','18','19','20','21','23','26','27','30','37','40','46','49','50')
        if ($textChange -contains $choice) {
            $what = $(if ($choice -eq '12') { 'undo changes' } else { 'change this PC' })
            if ((Get-Command Confirm-TextChangesAllowed -ErrorAction SilentlyContinue) -and -not (Confirm-TextChangesAllowed $what)) {
                Write-Bad 'No changes were made.'
                Wait-Key
                continue
            }
        }
        switch ($choice) {
            '1'  { Invoke-QuickJob; Wait-Key }
            '2'  { New-SnapshotReport 'before'; $h = Join-Path $global:TK.Session 'before.html'; if (Read-YesNo 'Open the report?' $true) { Start-Process $h }; Show-CompareWithLastText; Wait-Key }
            '3'  { if (Assert-SafetyNet) { Write-Good 'Restore point is in place for this job.' }; Wait-Key }
            '4'  { Assert-BeforeReport; Invoke-TempCleanup; Wait-Key }
            '5'  { Assert-BeforeReport; Invoke-RecycleBinEmpty; Wait-Key }
            '6'  { Assert-BeforeReport; Invoke-WindowsCleanup; Wait-Key }
            '7'  { Assert-BeforeReport; Invoke-StartupManager; Wait-Key }
            '8'  { Assert-BeforeReport; Invoke-BloatRemoval; Wait-Key }
            '9'  { Assert-BeforeReport; Invoke-BrowserCleanup; Wait-Key }
            '10' { Assert-BeforeReport; Invoke-GamingTuneup; Wait-Key }
            '11' { Invoke-AfterReport; Wait-Key }
            '12' { Invoke-Undo; Wait-Key }
            '13' { Start-Process explorer.exe -ArgumentList ('"' + $global:TK.Session + '"') }
            '14' { Assert-BeforeReport; Invoke-UpdateLeftoversCleanup; Wait-Key }
            '15' { Assert-BeforeReport; Invoke-ShaderCacheCleanup; Wait-Key }
            '16' { Assert-BeforeReport; Invoke-CrashReportCleanup; Wait-Key }
            '17' { Show-GamingCheckText; Wait-Key }
            '18' { Assert-BeforeReport; Invoke-BrowserBackgroundCleanup; Wait-Key }
            '19' { Assert-BeforeReport; Invoke-NetworkAdapterPowerSavingOff; Wait-Key }
            '20' { Assert-BeforeReport; Invoke-HibernateOff; Wait-Key }
            '21' { Assert-BeforeReport; Invoke-ChromeModelCleanup; Wait-Key }
            '22' { Show-SpaceReportText; Wait-Key }
            '23' { Assert-BeforeReport; Show-UninstallMenu; Wait-Key }
            '24' { Show-BootPerfText; Wait-Key }
            '25' { Show-TrimText; Wait-Key }
            '26' { Assert-BeforeReport; Show-GpuPreferenceText; Wait-Key }
            '27' { Assert-BeforeReport; Show-OldAppDataText; Wait-Key }
            '28' { Show-ConnectionCheckText; Wait-Key }
            '29' { Show-WindowsRepairText; Wait-Key }
            '30' { Assert-BeforeReport; Show-MouseAccelText; Wait-Key }
            '31' { Show-PageFileText; Wait-Key }
            '32' { Show-CrashFinderText; Wait-Key }
            '33' { Show-StorageHealthText; Wait-Key }
            '34' { Show-SleepPowerText; Wait-Key }
            '35' { Show-BootTrendText; Wait-Key }
            '36' { Show-OneDriveText; Wait-Key }
            '37' { Assert-BeforeReport; Show-FastStartupText; Wait-Key }
            '38' { Show-CfaText; Wait-Key }
            '39' { Show-DirtyVolumeText; Wait-Key }
            '40' { Assert-BeforeReport; Show-RestorePointText; Wait-Key }
            '41' { Show-ShareSummaryText; Wait-Key }
            '42' { Show-AvText; Wait-Key }
            '43' { Show-TimeText; Wait-Key }
            '44' { Show-RestartUpdateText; Wait-Key }
            '45' { Show-StorageSenseText; Wait-Key }
            '46' { Assert-BeforeReport; Show-UsbSuspendText; Wait-Key }
            '47' { Show-LaptopPowerText; Wait-Key }
            '48' { Show-WinSupportText; Wait-Key }
            '49' { Assert-BeforeReport; Show-WinSpaceText; Wait-Key }
            '50' { Assert-BeforeReport; Show-WinReText; Wait-Key }
            '51' { Show-MemDiagText; Wait-Key }
            '52' { Assert-BeforeReport; Show-Smbv1Text; Wait-Key }
            '53' { Assert-BeforeReport; Show-HddOptimizeText; Wait-Key }
            '54' { Show-WifiReportText; Wait-Key }
            '55' { Show-PrinterText; Wait-Key }
            '56' { Show-AudioText; Wait-Key }
            '57' { Show-BluetoothText; Wait-Key }
            '58' { Show-WindowedGamesText; Wait-Key }
            '59' { Show-RestartableAppsText; Wait-Key }
            '60' { Show-DeviceEncryptionText; Wait-Key }
            '61' { Show-CameraText; Wait-Key }
            '62' { Show-TwoCheckText; Wait-Key }
            '63' { Show-SavedChecksText; Wait-Key }
            '64' { Show-FileHistoryText; Wait-Key }
            '65' { Show-ActivationText; Wait-Key }
            '66' { Show-SignInAccessText; Wait-Key }
            '67' { Show-WorkSchoolText; Wait-Key }
            '68' { Show-HealthTrendText; Wait-Key }
            '69' { Show-VisitReceiptText; Wait-Key }
            '70' { Show-HealthTrendText; Wait-Key }
            '71' { Show-NeverTouchPackText; Wait-Key }
            '74' { Show-BackupFirstText; Wait-Key }
            '75' { Show-TechHandoffText; Wait-Key }
            '76' { Show-ProtectedOnThisPcText; Wait-Key }
            '77' { Show-DiskAndUpgradeText; Wait-Key }
            'A'  { $er = Start-ToolkitElevated; Write-Info $er.Message; if ($er.Started) { Write-JobLog 'Restart as admin started'; exit 0 }; Wait-Key }
            'a'  { $er = Start-ToolkitElevated; Write-Info $er.Message; if ($er.Started) { Write-JobLog 'Restart as admin started'; exit 0 }; Wait-Key }
            '0'  { Write-Info 'Bye. Reports are in the Reports folder next to the app (or on the USB stick).'; Write-JobLog 'Toolkit closed'; exit 0 }
            default { Write-Warn 'Type one of the numbers shown.' }
        }
    } catch {
        Write-Bad ('Something went wrong: ' + $_.Exception.Message)
        Write-JobLog ('ERROR: ' + $_.Exception.Message + ' at ' + $_.InvocationInfo.PositionMessage)
        Wait-Key
    }
}
