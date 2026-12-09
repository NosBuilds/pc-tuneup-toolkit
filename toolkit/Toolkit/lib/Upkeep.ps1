# =====================================================================
#  Upkeep.ps1 - 2.2.0 batch 1 checks. Built-in Windows tools only.
#    - Antivirus report (read-only): Windows Security Center's product
#      list and Microsoft Defender's own status.
#    - Clock check (read-only, offline): "Set time automatically", the
#      Windows Time service, time zone, and the last successful sync from
#      the System log. No time server is asked in the health check.
#      Optional, unticked: "Compare clock with internet time" (w32tm
#      /stripchart, one sample, read-only) and "Sync the clock now"
#      (admin, w32tm /resync). Nothing to undo for either.
#    - Pending restart and failed updates (read-only): registry flags
#      and the System log (WindowsUpdateClient events 19 and 20).
#    - Storage Sense Downloads warning (read-only).
#    - USB selective suspend: shows it; optional "turn it off while
#      plugged in" for the active power plan, with exact undo. The
#      on-battery value is never changed.
#  2.2.0 batch 2 (laptops only, read-only): power mode (registry), the
#    charge / drain rate only where Windows reports it (root/wmi
#    BatteryStatus), and vent/dust advice labelled as not measured.
#    Nothing is shown on desktops.
#  2.9.0: battery health (design vs full-charge capacity) on the Laptop
#    power card, labeled as an estimate or "not read". Optional official
#    powercfg /batteryreport is saved to Reports only (never auto-opened,
#    never uploaded). No replacement cutoff, no /energy, no power-plan
#    changes. Battery serials and IDs stay out of the card, share text,
#    and raw values.
#  Detailed view (window): plain by default; "Show raw values" adds the
#    raw readings under each of these cards. Nothing else changes.
#  Every reader says "not read" rather than guessing. Only numbers,
#  registry values, event ids and EventData field names are used, so the
#  results do not depend on the Windows language.
# =====================================================================
$global:TK.UsbSubGuid        = '2a737441-1930-4402-8d77-b2bebba308a3'
$global:TK.UsbSuspendGuid    = '48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
$global:TK.TimeProbeServer   = 'time.windows.com'
$global:TK.TimeProbeTimeout  = 8
$global:TK.TimeLookSec       = 5
$global:TK.TimeBadSec        = 120
$global:TK.TimeSyncOldDays   = 14
$global:TK.UpdateFailDays    = 30
$global:TK.AvSigOldDays      = 7
$global:TK.StorageSenseKey   = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\StorageSense\Parameters\StoragePolicy'
$global:TK.StorageSensePolicy = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\StorageSense'
$global:TK.W32TimeParams     = 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Parameters'
$global:TK.TzAutoKey         = 'HKLM:\SYSTEM\CurrentControlSet\Services\tzautoupdate'

# ---------------------------------------------------------------------
#  Small readers
# ---------------------------------------------------------------------
# Reads one registry value (or just checks the key when Name is empty).
# Status: OK | Missing (key or value not there) | Denied | Error. Never guesses.
function Read-RegProbe([string]$PsPath, [string]$Name = '') {
    $sub = ''; $key = $null
    try {
        $base = Get-RegBaseKey $PsPath ([ref]$sub)
        $key = $base.OpenSubKey($sub, $false)
    } catch {
        $m = [string]$_.Exception.Message
        if ($_.Exception -is [System.Security.SecurityException] -or $_.Exception -is [System.UnauthorizedAccessException] -or (Test-DeniedText $m)) { return [pscustomobject]@{ Status = 'Denied'; KeyExists = $null; Value = $null; Kind = '' } }
        return [pscustomobject]@{ Status = 'Error'; KeyExists = $null; Value = $null; Kind = '' }
    }
    if ($null -eq $key) { return [pscustomobject]@{ Status = 'Missing'; KeyExists = $false; Value = $null; Kind = '' } }
    try {
        if (-not $Name) { return [pscustomobject]@{ Status = 'OK'; KeyExists = $true; Value = $null; Kind = '' } }
        if (@($key.GetValueNames()) -notcontains $Name) { return [pscustomobject]@{ Status = 'Missing'; KeyExists = $true; Value = $null; Kind = '' } }
        return [pscustomobject]@{ Status = 'OK'; KeyExists = $true; Value = $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames); Kind = [string]$key.GetValueKind($Name) }
    } catch {
        return [pscustomobject]@{ Status = $(if (Test-DeniedText ([string]$_.Exception.Message)) { 'Denied' } else { 'Error' }); KeyExists = $true; Value = $null; Kind = '' }
    } finally { $key.Close() }
}

# Runs a Windows program with a time limit. Never throws.
function Invoke-NativeTimed([string]$Exe, [string[]]$Arguments, [int]$TimeoutSec = 10) {
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $Exe
        $psi.Arguments = (@($Arguments | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' ')
        $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit($TimeoutSec * 1000)) {
            try { $p.Kill() } catch { }
            return [pscustomobject]@{ Status = 'TimedOut'; ExitCode = $null; Lines = @() }
        }
        $p.WaitForExit()
        $lines = @(([string]$o.Result + "`n" + [string]$e.Result) -split "`r?`n" | Where-Object { $_.Trim() })
        return [pscustomobject]@{ Status = 'OK'; ExitCode = [int]$p.ExitCode; Lines = $lines }
    } catch { return [pscustomobject]@{ Status = 'Error'; ExitCode = $null; Lines = @(((([string]$_.Exception.Message) -split "`r?`n")[0])) } }
}

function Get-System32Exe([string]$Name) {
    $sr = $env:SystemRoot; if (-not $sr) { $sr = $env:windir }; if (-not $sr) { return $Name }
    $p = Join-Path $sr ('System32\' + $Name)
    $sn = Join-Path $sr ('Sysnative\' + $Name)
    if (-not [Environment]::Is64BitProcess -and (Test-Path -LiteralPath $sn)) { return $sn }
    return $p
}

function Format-Days([double]$D) {
    $n = [int][math]::Floor($D)
    if ($n -le 0) { return 'today' }
    if ($n -eq 1) { return '1 day ago' }
    return ([string]$n + ' days ago')
}

# =====================================================================
#  Antivirus report (read-only)
# =====================================================================
# Windows Security Center's productState is not documented by Microsoft. The two
# parts read here are the widely used ones: bits 12-15 = 1 means real-time on,
# bits 4-7 = 1 means its signatures are out of date. They are shown as
# "Windows Security Center says", never as our own measurement.
function ConvertFrom-AvProductState($State) {
    if ($null -eq $State -or [string]$State -notmatch '^\d+$') { return [pscustomobject]@{ On = $null; SigUpToDate = $null } }
    $s = [int64]$State
    $rt = ($s -shr 12) -band 0xF
    $sig = ($s -shr 4) -band 0xF
    return [pscustomobject]@{ On = ($rt -eq 1); SigUpToDate = ($sig -eq 0) }
}

function Read-SecurityCenterAv {
    try {
        $p = @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct -OperationTimeoutSec 10 -ErrorAction Stop)
        $items = @(foreach ($x in $p) {
            $st = ConvertFrom-AvProductState $x.productState
            [pscustomobject]@{ Name = ([string]$x.displayName).Trim(); On = $st.On; SigUpToDate = $st.SigUpToDate; IsDefender = ([string]$x.displayName -match 'Windows Defender|Microsoft Defender') }
        })
        return [pscustomobject]@{ Status = 'OK'; Products = @($items | Where-Object { $_.Name }); Message = '' }
    } catch {
        $m = Get-SafeErrorLine $_
        $st = $(if (Test-DeniedText $m) { 'NeedsAdmin' } elseif ($m -match 'Invalid namespace|0x8004100e') { 'Unavailable' } else { 'Error' })
        return [pscustomobject]@{ Status = $st; Products = @(); Message = $m }
    }
}

function Read-DefenderStatus {
    if (-not (Get-Command -Name Get-MpComputerStatus -ErrorAction SilentlyContinue)) { return [pscustomobject]@{ Status = 'Unavailable'; Message = 'Microsoft Defender''s status is not available on this PC.' } }
    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
        $age = $null; try { if ($null -ne $mp.AntivirusSignatureAge -and [int]$mp.AntivirusSignatureAge -lt 65535) { $age = [int]$mp.AntivirusSignatureAge } } catch { }
        $qs = $null; try { if ($null -ne $mp.QuickScanAge -and [int]$mp.QuickScanAge -lt 65535) { $qs = [int]$mp.QuickScanAge } } catch { }
        $tp = $null; try { if ($null -ne $mp.PSObject.Properties['IsTamperProtected']) { $tp = [bool]$mp.IsTamperProtected } } catch { }
        # 3.8.0: full-scan age (readable without admin) and recent detections.
        # A standard account may be shown an empty detection list, so only a
        # positive count is ever reported; "none" is never claimed.
        $fs = $null; try { if ($null -ne $mp.FullScanAge -and [int]$mp.FullScanAge -lt 65535) { $fs = [int]$mp.FullScanAge } } catch { }
        $thr = $null
        try {
            if (Get-Command -Name Get-MpThreatDetection -ErrorAction SilentlyContinue) {
                $cut = (Get-Date).AddDays(-30)
                $thr = @(Get-MpThreatDetection -ErrorAction Stop | Where-Object { $_.InitialDetectionTime -and ([datetime]$_.InitialDetectionTime) -ge $cut }).Count
            }
        } catch { $thr = $null }
        return [pscustomobject]@{
            Status = 'OK'; Message = ''
            Mode = [string]$mp.AMRunningMode
            AvOn = [bool]$mp.AntivirusEnabled
            RealTime = [bool]$mp.RealTimeProtectionEnabled
            SigAgeDays = $age
            QuickScanAgeDays = $qs
            FullScanAgeDays = $fs
            RecentThreats = $thr
            Tamper = $tp
        }
    } catch {
        $m = Get-SafeErrorLine $_
        return [pscustomobject]@{ Status = $(if (Test-DeniedText $m) { 'NeedsAdmin' } else { 'NotActive' }); Message = $m }
    }
}

function Get-AvScan { return [pscustomobject]@{ Center = (Read-SecurityCenterAv); Defender = (Read-DefenderStatus); TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') } }

function Get-AvVerdict($Scan) {
    $sub = 'Read from Windows Security Center and Microsoft Defender. Read-only, nothing was changed. Security Center''s on/off and up-to-date flags are shown as Windows reports them.'
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Lines = @('The antivirus check did not run.'); Sub = $sub; NeedsAdmin = $false; Label = '' } }
    $lines = @(); $level = 'Good'
    $c = $Scan.Center; $d = $Scan.Defender
    $prods = @(); if ($c -and $c.Status -eq 'OK') { $prods = @($c.Products) }
    $defActive = ($d -and $d.Status -eq 'OK' -and $d.Mode -match '^Normal' -and $d.AvOn)
    $defPassive = ($d -and $d.Status -eq 'OK' -and $d.Mode -match 'Passive|EDR')
    $others = @($prods | Where-Object { -not $_.IsDefender })
    $othersOn = @($others | Where-Object { $_.On -eq $true })
    # Who is in charge
    if ($othersOn.Count -ge 1) {
        $lines += ((Join-AndList @($othersOn | ForEach-Object { $_.Name })) + $(if ($othersOn.Count -eq 1) { ' is your antivirus (Windows Security Center says it is on).' } else { ' are ' + $(if ($othersOn.Count -eq 2) { 'both' } else { 'all' }) + ' turned on as antivirus (Windows Security Center says so).' }))
        if ($othersOn.Count -ge 2) { $level = 'Look'; $lines += 'More than one antivirus with real-time protection on can slow the PC and get in each other''s way. Keep one and uninstall the others with their own uninstallers.' }
        if ($defPassive) { $lines += 'Microsoft Defender is in passive mode, which is normal when another antivirus is in charge.' }
        elseif ($defActive -and $d.RealTime) { $level = 'Look'; $lines += 'Microsoft Defender''s real-time protection is also on. Normally Windows turns it off when another antivirus is in charge, so check Windows Security.' }
        $stale = @($othersOn | Where-Object { $_.SigUpToDate -eq $false })
        if ($stale.Count -gt 0) { $level = 'Look'; $lines += ((Join-AndList @($stale | ForEach-Object { $_.Name })) + ': Windows Security Center says its virus definitions are out of date. Open the app and update it.') }
    } elseif ($d -and $d.Status -eq 'OK') {
        if ($d.AvOn -and $d.RealTime) { $lines += 'Microsoft Defender is your antivirus and real-time protection is on.' }
        elseif ($d.AvOn -and -not $d.RealTime) { $level = 'Attention'; $lines += 'Microsoft Defender is your antivirus, but real-time protection is OFF. Turn it on in Windows Security > Virus & threat protection.' }
        elseif ($defPassive) { $level = 'Look'; $lines += 'Microsoft Defender is in passive mode, but no other antivirus is reported as on. Check Windows Security.' }
        else { $level = 'Attention'; $lines += 'No antivirus is reported as on. Open Windows Security > Virus & threat protection.' }
        if ($d.AvOn -and $null -ne $d.SigAgeDays) {
            if ($d.SigAgeDays -gt $global:TK.AvSigOldDays) { if ($level -eq 'Good') { $level = 'Look' }; $lines += ('Defender''s virus definitions are ' + $d.SigAgeDays + ' days old. Windows Update normally refreshes them every day; check that it is working.') }
            else { $lines += ('Virus definitions updated ' + (Format-Days $d.SigAgeDays) + '.') }
        }
        if ($d.AvOn -and $null -ne $d.QuickScanAgeDays) { $lines += ('Last quick scan: ' + (Format-Days $d.QuickScanAgeDays) + '.') }
        if ($d.AvOn -and $null -ne $d.PSObject.Properties['FullScanAgeDays'] -and $null -ne $d.FullScanAgeDays) { $lines += ('Last full scan: ' + (Format-Days $d.FullScanAgeDays) + '.') }
        if ($null -ne $d.PSObject.Properties['RecentThreats'] -and $null -ne $d.RecentThreats -and [int]$d.RecentThreats -gt 0) {
            if ($level -eq 'Good') { $level = 'Look' }
            $lines += ('Defender found ' + (Format-Count ([int]$d.RecentThreats) 'threat') + ' in the last 30 days. Open Windows Security > Protection history to see what was found and what was done.')
        }
        if ($null -ne $d.Tamper -and $d.AvOn) { $lines += $(if ($d.Tamper) { 'Tamper Protection is on.' } else { 'Tamper Protection is off (Windows Security > Virus & threat protection settings).' }) }
    } elseif ($prods.Count -gt 0 -and @($prods | Where-Object { $_.On -eq $true }).Count -eq 0) {
        $level = 'Attention'; $lines += ('Windows Security Center lists ' + (Join-AndList @($prods | ForEach-Object { $_.Name })) + ', but says real-time protection is off.')
    } else {
        $level = 'Unknown'
        $why = @(); if ($c) { $why += ('Security Center: ' + $c.Status) }; if ($d) { $why += ('Defender: ' + $d.Status) }
        $lines += ('Not checked: Windows did not say which antivirus is on (' + ($why -join ', ') + ').')
        return [pscustomobject]@{ Level = $level; Lines = $lines; Sub = $sub; NeedsAdmin = $false; Label = '' }
    }
    if ($c -and $c.Status -ne 'OK' -and $c.Status -ne 'Unavailable') { $lines += 'Windows Security Center''s product list was not read, so another antivirus may be missing from this list.' }
    return [pscustomobject]@{ Level = $level; Lines = $lines; Sub = $sub; NeedsAdmin = $false; Label = '' }
}

# =====================================================================
#  Time check
# =====================================================================
# w32tm /stripchart /dataonly prints "hh:mm:ss, +00.0123456s" per sample (the same
# in every language); failed samples print "hh:mm:ss, error: 0x...".
function ConvertFrom-StripChart($Lines) {
    $vals = @()
    foreach ($l in @($Lines)) {
        $s = ([string]$l).Trim()
        if ($s -match ',\s*([+-]\d+(?:[.,]\d+)?)s\s*$') {
            $n = $matches[1] -replace ',', '.'
            $v = 0.0
            if ([double]::TryParse($n, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { $vals += $v }
        }
    }
    if ($vals.Count -eq 0) { return $null }
    $sorted = @($vals | Sort-Object)
    return [double]$sorted[[int][math]::Floor(($sorted.Count - 1) / 2)]
}

function Measure-ClockOffset([int]$TimeoutSec = $global:TK.TimeProbeTimeout) {
    $r = Invoke-NativeTimed (Get-System32Exe 'w32tm.exe') @('/stripchart', ('/computer:' + $global:TK.TimeProbeServer), '/samples:1', '/dataonly') $TimeoutSec
    if ($r.Status -eq 'TimedOut') { return [pscustomobject]@{ Status = 'TimedOut'; Seconds = $null; Message = ('no answer within ' + $TimeoutSec + ' s') } }
    if ($r.Status -ne 'OK') { return [pscustomobject]@{ Status = 'Failed'; Seconds = $null; Message = (@($r.Lines) -join ' ') } }
    $o = ConvertFrom-StripChart $r.Lines
    if ($null -eq $o) { return [pscustomobject]@{ Status = 'Failed'; Seconds = $null; Message = 'the internet time server did not answer (offline or blocked)' } }
    return [pscustomobject]@{ Status = 'OK'; Seconds = $o; Message = '' }
}

# "Set time automatically" = W32Time Parameters\Type: NTP / AllSync on, NT5DS domain, NoSync off.
function Get-TimeSyncSetting {
    $t = Read-RegProbe $global:TK.W32TimeParams 'Type'
    if ($t.Status -ne 'OK') { return [pscustomobject]@{ State = $(if ($t.Status -eq 'Denied') { 'NeedsAdmin' } else { 'Unknown' }); Type = '' } }
    $v = ([string]$t.Value).Trim()
    $st = switch -Regex ($v) { '^(?i)NoSync$' { 'Off' } '^(?i)NT5DS$' { 'Domain' } '^(?i)(NTP|AllSync)$' { 'On' } default { 'Unknown' } }
    return [pscustomobject]@{ State = $st; Type = $v }
}

# Last successful sync, offline: newest Time-Service event 35 (now synchronizing with a
# time source) or 37 (receiving valid time data) in the System log. Event ids only, so
# it reads the same in every language. The time source name is not kept.
function Read-LastTimeSync {
    $xp = "*[System[Provider[@Name='Microsoft-Windows-Time-Service'] and (EventID=35 or EventID=37)]]"
    try {
        $ev = @(Get-WinEvent -LogName System -FilterXPath $xp -MaxEvents 1 -ErrorAction Stop)
        if ($ev.Count -eq 0) { return [pscustomobject]@{ Status = 'None'; Time = $null; Message = '' } }
        return [pscustomobject]@{ Status = 'OK'; Time = $ev[0].TimeCreated; Message = '' }
    } catch {
        if (Test-RelNoEvents $_) { return [pscustomobject]@{ Status = 'None'; Time = $null; Message = '' } }
        $m = Get-SafeErrorLine $_
        return [pscustomobject]@{ Status = $(if (Test-DeniedText $m) { 'NeedsAdmin' } else { 'Error' }); Time = $null; Message = $m }
    }
}

# Offline: no time server is asked here. The internet comparison is the separate,
# unticked "Compare clock with internet time" option (Invoke-TimeCompare).
function Get-TimeScan {
    $svc = 'Unknown'
    try { $s = Get-Service -Name W32Time -ErrorAction Stop; $svc = [string]$s.Status } catch { $svc = 'Missing' }
    $tzAuto = 'Unknown'
    $tz = Read-RegProbe $global:TK.TzAutoKey 'Start'
    if ($tz.Status -eq 'OK') { $tzAuto = $(if ([int]$tz.Value -eq 4) { 'Off' } else { 'On' }) }
    $zone = ''; try { $zone = [string][TimeZoneInfo]::Local.Id } catch { }
    return [pscustomobject]@{ Sync = (Get-TimeSyncSetting); Service = $svc; TimeZone = $zone; AutoTimeZone = $tzAuto; LastSync = (Read-LastTimeSync); TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') }
}

# How far off, without saying ahead or behind (w32tm's sign is not used, to avoid guessing).
function Format-Offset([double]$S) {
    $a = [math]::Abs($S)
    if ($a -lt 1) { return 'less than 1 second off' }
    if ($a -lt 120) { return ([string][math]::Round($a) + ' seconds off') }
    if ($a -lt 7200) { return ([string][math]::Round($a / 60) + ' minutes off') }
    return ([string][math]::Round($a / 3600, 1) + ' hours off')
}

function Test-TimeCanResync($Scan) { return ($Scan -and $Scan.Sync.State -eq 'On') }

function Get-TimeVerdict($Scan, [datetime]$Now = (Get-Date)) {
    $sub = 'Read from Windows'' time settings and the System log (last successful sync). Offline: no time server was asked. Nothing was changed.'
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Lines = @('The clock check did not run.'); Sub = $sub; NeedsAdmin = $false; Label = ''; CanResync = $false } }
    $lines = @(); $level = 'Good'; $na = $false
    $ls = $Scan.LastSync
    switch ($Scan.Sync.State) {
        'On' { $lines += '"Set time automatically" is on.' }
        'Off' { $level = 'Look'; $lines += '"Set time automatically" is off, so Windows never corrects the clock. Turn it on in Settings > Time & language > Date & time.' }
        'Domain' { $level = 'Info'; $lines += 'The time comes from your work or school network (domain), so leave this setting as it is.' }
        'NeedsAdmin' { $level = 'Unknown'; $na = $true; $lines += '"Set time automatically": not read (needs admin).' }
        default { $level = 'Unknown'; $lines += '"Set time automatically": not read.' }
    }
    if ($ls -and $ls.Status -eq 'OK') {
        $days = ($Now - [datetime]$ls.Time).TotalDays
        if ($days -lt 0) { $days = 0 }
        $lines += ('Windows last synced the clock with its time server ' + (Format-Days $days) + '.')
        if ($Scan.Sync.State -eq 'On' -and $days -gt $global:TK.TimeSyncOldDays) { $level = 'Look'; $lines += ('That is more than ' + $global:TK.TimeSyncOldDays + ' days ago. Windows normally syncs about once a week when the PC is online.') }
    } elseif ($ls -and $ls.Status -eq 'None') {
        if ($level -eq 'Good') { $level = 'Info' }
        $lines += 'The System log has no record of a successful sync (it may have been cleared, or the PC has been offline).'
    } elseif ($ls -and $ls.Status -eq 'NeedsAdmin') {
        if ($level -eq 'Good') { $level = 'Info' }
        $na = $true; $lines += 'Last sync: not read (needs admin).'
    } else {
        if ($level -eq 'Good') { $level = 'Info' }
        $lines += 'Last sync: not read.'
    }
    if ($Scan.Service -eq 'Missing') { $lines += 'The Windows Time service is missing, so Windows cannot correct the clock.'; if ($level -ne 'Attention') { $level = 'Look' } }
    if ($Scan.AutoTimeZone -eq 'On') { $lines += 'Time zone is set automatically.' } elseif ($Scan.AutoTimeZone -eq 'Off') { $lines += 'Time zone is set by hand.' }
    $can = Test-TimeCanResync $Scan
    $lines += ('Optional in Clean & speed up (off unless you tick them): "Compare clock with internet time" (read-only, asks ' + $global:TK.TimeProbeServer + ' once)' + $(if ($can) { ' and "Sync the clock now" (needs admin)' } else { '' }) + '; nothing to undo.')
    return [pscustomobject]@{ Level = $level; Lines = $lines; Sub = $sub; NeedsAdmin = $na; Label = ''; CanResync = $can }
}

function Get-TimeCard($Scan) {
    $v = Get-TimeVerdict $Scan
    $btns = @(@{ Text = 'Open Date & time'; Action = 'open:ms-settings:dateandtime'; Kind = 'outline' }, @{ Text = 'Clean & speed up'; Action = 'go-clean'; Kind = 'outline' })
    return @{ Title = 'Clock'; Level = $v.Level; Text = ($v.Lines -join ' '); Sub = $v.Sub; Buttons = $btns; NeedsAdmin = [bool]$v.NeedsAdmin }
}

# Optional, unticked: compare the clock with the internet time server once (read-only).
# Returns @{ Result = 'done' | 'failed'; Level; Text }.
function Invoke-TimeCompare {
    Write-Title 'Optional: compare clock with internet time'
    Write-Info ('Asks ' + $global:TK.TimeProbeServer + ' for the time once with Windows'' own w32tm. Read-only: the clock is not changed.')
    $o = Measure-ClockOffset
    if ($o.Status -ne 'OK') {
        $t = 'Not compared: ' + $o.Message + '.'
        Write-Warn $t
        return [pscustomobject]@{ Result = 'failed'; Level = 'Info'; Text = $t }
    }
    $a = [math]::Abs([double]$o.Seconds)
    $lvl = 'Good'; $t = 'The clock is right (' + (Format-Offset $o.Seconds) + ').'
    if ($a -ge $global:TK.TimeBadSec) { $lvl = 'Attention'; $t = 'The clock is ' + (Format-Offset $o.Seconds) + '. Sign-ins, secure websites and online games can fail when the clock is this far off.' }
    elseif ($a -ge $global:TK.TimeLookSec) { $lvl = 'Look'; $t = 'The clock is ' + (Format-Offset $o.Seconds) + '. Windows corrects small drifts by itself from time to time.' }
    Add-Action 'Clock' ('Compared the clock with ' + $global:TK.TimeProbeServer + ': ' + (Format-Offset $o.Seconds)) 'Nothing to undo: it only read the time.'
    if ($lvl -eq 'Good') { Write-Good $t } else { Write-Warn $t }
    return [pscustomobject]@{ Result = 'done'; Level = $lvl; Text = $t }
}

function Invoke-TimeResync([switch]$SkipPrompt) {
    Write-Title 'Optional: sync the clock now'
    Write-Info 'Asks Windows'' own time service to set the clock from its time server (w32tm /resync). Nothing to undo: it only puts the right time on the clock.'
    $sync = Get-TimeSyncSetting
    if ($sync.State -eq 'Off') { Write-Warn '"Set time automatically" is off, so Windows has no time server to sync with. Turn it on in Settings > Time & language > Date & time.'; return 'sync-off' }
    if ($sync.State -eq 'Domain') { Write-Info 'The time comes from your work or school network, so it was left alone.'; return 'domain' }
    if (-not (Test-IsAdmin)) { Write-Warn ('Syncing the clock needs administrator rights, so it was skipped. ' + $global:TK.NeedsAdminHow); return 'needs-admin' }
    $before = Measure-ClockOffset
    if ($before.Status -eq 'OK' -and [math]::Abs([double]$before.Seconds) -lt 1) { Write-Good 'The clock is already right. Nothing to do.'; return 'already' }
    if (-not $SkipPrompt -and -not (Read-YesNo 'Sync the clock now?' $false)) { Write-Info 'Left alone.'; return 'cancelled' }
    $started = $false
    try {
        $s = Get-Service -Name W32Time -ErrorAction Stop
        if ([string]$s.Status -ne 'Running') { Start-Service -Name W32Time -ErrorAction Stop; $started = $true }
    } catch { Write-Bad ('The Windows Time service could not be started: ' + (Get-SafeErrorLine $_)); return 'failed' }
    $r = Invoke-NativeTimed (Get-System32Exe 'w32tm.exe') @('/resync') 30
    if ($r.Status -ne 'OK' -or $r.ExitCode -ne 0) { Write-Bad ('Windows did not sync the clock' + $(if ($r.Status -eq 'TimedOut') { ' within 30 seconds' } else { ' (exit code ' + $r.ExitCode + ')' }) + '. It may be offline, or the time server is blocked.'); return 'failed' }
    $after = Measure-ClockOffset
    $what = 'Synced the clock with Windows'' time server (w32tm /resync)' + $(if ($before.Status -eq 'OK') { '; it was ' + (Format-Offset $before.Seconds) } else { '' }) + $(if ($after.Status -eq 'OK') { ', now ' + (Format-Offset $after.Seconds) } else { '' }) + $(if ($started) { '. The Windows Time service was started for this; Windows stops it again by itself when it is not needed' } else { '' })
    Add-Action 'Clock' $what 'Nothing to undo: it only set the clock to the right time.'
    Write-Good 'The clock was synced.'
    return 'done'
}

function Show-TimeText {
    Write-Title 'Clock check (offline)'
    $s = Get-TimeScan
    $v = Get-TimeVerdict $s
    Write-Info ('Result: ' + (Get-LevelText $v.Level))
    foreach ($l in $v.Lines) { Write-Info $l }
    Write-Info $v.Sub
    if (Read-YesNo ('Optional: compare the clock with internet time? (asks ' + $global:TK.TimeProbeServer + ' once, read-only)') $false) { [void](Invoke-TimeCompare) }
    if ($v.CanResync -and (Read-YesNo 'Optional: sync the clock now? (needs admin, nothing to undo)' $false)) { [void](Invoke-TimeResync -SkipPrompt) }
}

# =====================================================================
#  Pending restart and failed updates (read-only)
# =====================================================================
function Get-PendingRestartReasons {
    $out = @(); $notRead = 0
    $probes = @(
        @{ Kind = 'updates'; Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'; Name = '' },
        @{ Kind = 'servicing'; Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'; Name = '' },
        @{ Kind = 'servicing'; Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\PackagesPending'; Name = '' },
        @{ Kind = 'files'; Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager'; Name = 'PendingFileRenameOperations' },
        @{ Kind = 'files'; Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager'; Name = 'PendingFileRenameOperations2' }
    )
    foreach ($p in $probes) {
        $r = Read-RegProbe $p.Path $p.Name
        if ($r.Status -eq 'OK') {
            if ($p.Name -and @($r.Value | Where-Object { $_ }).Count -eq 0) { continue }
            if ($out -notcontains $p.Kind) { $out += $p.Kind }
        } elseif ($r.Status -ne 'Missing') { $notRead++ }
    }
    $a = Read-RegProbe 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ActiveComputerName' 'ComputerName'
    $n = Read-RegProbe 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName' 'ComputerName'
    if ($a.Status -eq 'OK' -and $n.Status -eq 'OK') { if ([string]$a.Value -ne [string]$n.Value) { $out += 'rename' } } elseif ($a.Status -ne 'Missing' -or $n.Status -ne 'Missing') { $notRead++ }
    return [pscustomobject]@{ Reasons = @($out); NotRead = $notRead }
}

function ConvertFrom-UpdateEvent($LogEvent) {
    $title = ''; $code = ''
    try {
        $x = [xml]$LogEvent.ToXml()
        foreach ($dn in @($x.Event.EventData.Data)) {
            if ($dn.Name -eq 'updateTitle') { $title = [string]$dn.'#text' }
            elseif ($dn.Name -eq 'errorCode') { $code = [string]$dn.'#text' }
        }
    } catch { }
    return [pscustomobject]@{ Id = [int]$LogEvent.Id; Time = $LogEvent.TimeCreated; Title = $title.Trim(); Code = $code.Trim() }
}

function Read-UpdateEvents([int]$Days = $global:TK.UpdateFailDays) {
    $ms = [int64]$Days * 86400000
    $xp = "*[System[Provider[@Name='Microsoft-Windows-WindowsUpdateClient'] and (EventID=19 or EventID=20) and TimeCreated[timediff(@SystemTime) <= $ms]]]"
    try {
        $ev = @(Get-WinEvent -LogName System -FilterXPath $xp -MaxEvents 500 -ErrorAction Stop)
        return [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @($ev | ForEach-Object { ConvertFrom-UpdateEvent $_ }) }
    } catch {
        if (Test-RelNoEvents $_) { return [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @() } }
        $m = Get-SafeErrorLine $_
        return [pscustomobject]@{ Status = $(if (Test-DeniedText $m) { 'NeedsAdmin' } else { 'Error' }); Message = $m; Events = @() }
    }
}

# Failed = event 20 with no later event 19 for the same update title.
function Group-UpdateFailures($Events) {
    $byTitle = @{}
    foreach ($e in @($Events | Where-Object { $_ -and $_.Title })) {
        if (-not $byTitle.ContainsKey($e.Title)) { $byTitle[$e.Title] = New-Object System.Collections.ArrayList }
        [void]$byTitle[$e.Title].Add($e)
    }
    $out = @()
    foreach ($t in $byTitle.Keys) {
        $all = @($byTitle[$t] | Sort-Object Time)
        $fails = @($all | Where-Object { $_.Id -eq 20 })
        if ($fails.Count -eq 0) { continue }
        $lastFail = $fails[-1]
        $okAfter = @($all | Where-Object { $_.Id -eq 19 -and $_.Time -gt $lastFail.Time }).Count -gt 0
        $out += [pscustomobject]@{ Title = $t; Fails = $fails.Count; LastFail = $lastFail.Time; Code = $lastFail.Code; Fixed = $okAfter }
    }
    return @($out | Sort-Object LastFail -Descending)
}

# Microsoft Store app updates arrive through the same Windows Update client; their titles
# start with the 12-character Store product id, e.g. "9MV0B5HZVK9Z-Microsoft.GamingApp".
function Test-StoreAppUpdateTitle([string]$Title) { return ([string]$Title -cmatch '^[0-9A-Z]{12}-[A-Za-z0-9]') }
function Get-UpdateDisplayName([string]$Title) { if (Test-StoreAppUpdateTitle $Title) { return ($Title.Substring(13)) }; return $Title }

function Get-RestartUpdateScan { return [pscustomobject]@{ Pending = (Get-PendingRestartReasons); Updates = (Read-UpdateEvents); Days = $global:TK.UpdateFailDays; TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') } }

function Get-RestartUpdateVerdict($Scan) {
    $sub = ('Read from the registry and the System log (Windows Update events, last ' + $Scan.Days + ' days). Read-only; this toolkit never installs updates.')
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Lines = @('The restart and update check did not run.'); Sub = ''; NeedsAdmin = $false; Label = '' } }
    $lines = @(); $level = 'Good'
    $rs = @($Scan.Pending.Reasons)
    if ($rs -contains 'updates' -or $rs -contains 'servicing') { $level = 'Look'; $lines += 'A restart is waiting to finish installing Windows updates or Windows features. Restart the PC (Restart, not Shut down).' }
    if ($rs -contains 'files') { $lines += 'An app, driver or antivirus install left files to replace at the next restart. Some apps leave this flag for a long time, so on its own it is not a problem.' }
    if ($rs -contains 'rename') { $level = $(if ($level -eq 'Good') { 'Look' } else { $level }); $lines += 'The PC''s name was changed and the new name starts working after a restart.' }
    if ($rs.Count -eq 0 -and $Scan.Pending.NotRead -eq 0) { $lines += 'No restart is waiting.' }
    elseif ($rs.Count -eq 0) { $lines += 'Restart flags: some could not be read, and none of the readable ones are set.' }
    $u = $Scan.Updates
    if ($u.Status -eq 'OK') {
        $g = @(Group-UpdateFailures $u.Events)
        $open = @($g | Where-Object { -not $_.Fixed })
        $fixed = @($g | Where-Object { $_.Fixed })
        $openWin = @($open | Where-Object { -not (Test-StoreAppUpdateTitle $_.Title) })
        $openApp = @($open | Where-Object { Test-StoreAppUpdateTitle $_.Title })
        $fmt = { param($x) (Get-UpdateDisplayName $x.Title) + ' (' + (Format-Count $x.Fails 'failed try' 'failed tries') + ', last ' + ([datetime]$x.LastFail).ToString('MMM d', [Globalization.CultureInfo]::InvariantCulture) + $(if ($x.Code) { ', error ' + $x.Code } else { '' }) + ')' }
        if ($openWin.Count -gt 0) {
            if ($level -eq 'Good') { $level = 'Look' }
            $txt = @($openWin | Select-Object -First 3 | ForEach-Object { & $fmt $_ })
            $lines += ((Format-Count $openWin.Count 'Windows update') + ' failed to install and ' + (Select-Plural $openWin.Count 'has' 'have') + ' not installed since: ' + ($txt -join '; ') + $(if ($openWin.Count -gt 3) { '; and ' + ($openWin.Count - 3) + ' more' } else { '' }) + '. Open Windows Update and try again; if one keeps failing, search Microsoft''s site for its error code.')
        } else { $lines += ('No failed Windows updates in the last ' + $Scan.Days + ' days' + $(if (@($fixed | Where-Object { -not (Test-StoreAppUpdateTitle $_.Title) }).Count -gt 0) { ' (' + (Format-Count @($fixed | Where-Object { -not (Test-StoreAppUpdateTitle $_.Title) }).Count 'update') + ' failed once and then installed)' } else { '' }) + '.') }
        if ($openApp.Count -gt 0) {
            if ($level -eq 'Good') { $level = 'Info' }
            $txt = @($openApp | Select-Object -First 3 | ForEach-Object { & $fmt $_ })
            $lines += ('Store app updates failed (usually fixes itself): ' + (Format-Count $openApp.Count 'Microsoft Store app') + ' not updated since: ' + ($txt -join '; ') + $(if ($openApp.Count -gt 3) { '; and ' + ($openApp.Count - 3) + ' more' } else { '' }) + '.' + $(if (@($openApp | Where-Object { $_.Code -match '^0x80073d02$' }).Count -gt 0) { ' Error 0x80073D02 means the app was in use while it tried to update; it usually installs on a later try.' } else { '' }) + ' To retry now: Microsoft Store > Library > Get updates. These are apps, not Windows itself.')
        }
    } elseif ($u.Status -eq 'NeedsAdmin') { $lines += 'Failed updates: not read (needs admin).' }
    else { $lines += ('Failed updates: not read (' + $u.Message + ').'); if ($level -eq 'Good' -and $rs.Count -eq 0) { $level = 'Unknown' } }
    return [pscustomobject]@{ Level = $level; Lines = $lines; Sub = $sub; NeedsAdmin = ($u.Status -eq 'NeedsAdmin'); Label = '' }
}

function Get-RestartUpdateSimpleText($Scan, $Verdict) {
    if (-not $Scan -or -not $Verdict) { return 'The restart and update check did not run.' }
    $rs = @()
    try { if ($Scan.Pending) { $rs = @($Scan.Pending.Reasons) } } catch { }
    if ($rs -contains 'updates' -or $rs -contains 'servicing') {
        return 'Windows is waiting for a restart to finish updates. Save your work first. This toolkit restarts only after you confirm, and it never installs updates.'
    }
    if ($Verdict.Level -eq 'Look' -or $Verdict.Level -eq 'Attention') {
        return 'A Windows update failed recently, or a restart is waiting. Open Windows Update to review it. This toolkit never installs updates.'
    }
    if ($Verdict.Level -eq 'Unknown') { return 'Pending restarts and failed updates were not fully read.' }
    return 'No restart is waiting to finish updates.'
}

function Get-RestartUpdateCard($Scan) {
    $v = Get-RestartUpdateVerdict $Scan
    $kind = $(if ($v.Level -eq 'Look' -or $v.Level -eq 'Attention') { 'red' } else { 'outline' })
    $rs = @(); try { if ($Scan -and $Scan.Pending) { $rs = @($Scan.Pending.Reasons) } } catch { }
    $pendingFinish = ($rs -contains 'updates' -or $rs -contains 'servicing' -or $rs -contains 'rename')
    $btns = @()
    if ($pendingFinish) { $btns += @{ Text = 'Restart now'; Action = 'confirm-restart'; Kind = 'red' } }
    $btns += @{ Text = 'Open Windows Update'; Action = 'open:ms-settings:windowsupdate'; Kind = $(if ($pendingFinish) { 'outline' } else { $kind }) }
    if (Test-Path -LiteralPath 'function:Get-OfficialTroubleshooterButtons') {
        $btns += @(Get-OfficialTroubleshooterButtons 'WindowsUpdate')
    }
    $opt = 'ms-settings:windowsupdate-optionalupdates'
    if ($global:TK -and $global:TK.PSObject.Properties['OptionalUpdatesUri'] -and $global:TK.OptionalUpdatesUri) { $opt = [string]$global:TK.OptionalUpdatesUri }
    $btns += @{ Text = 'Open optional updates'; Action = ('open:' + $opt); Kind = 'outline' }
    $sub = [string]$v.Sub
    $add = 'The official Windows Update troubleshooter (Settings or Get Help) can help when updates fail. Optional updates is the official page where some drivers appear; this toolkit never installs updates. A restart happens only if you choose Restart now and confirm.'
    if ($sub -notmatch 'optional updates') { $sub = ($sub.Trim() + ' ' + $add).Trim() }
    $simple = Get-RestartUpdateSimpleText $Scan $v
    return @{ Title = 'Restart and failed updates'; Level = $v.Level; Text = ($v.Lines -join ' '); SimpleText = $simple; ShareText = $simple; Sub = $sub; Buttons = $btns; NeedsAdmin = [bool]$v.NeedsAdmin }
}

function Show-RestartUpdateText {
    Write-Title 'Pending restart and failed updates (read-only)'
    $v = Get-RestartUpdateVerdict (Get-RestartUpdateScan)
    Write-Info ('Result: ' + (Get-LevelText $v.Level))
    foreach ($l in $v.Lines) { Write-Info $l }
    Write-Info $v.Sub
}

# =====================================================================
#  Storage Sense: Downloads warning (read-only)
# =====================================================================
# Settings app values (per user, not documented by Microsoft): "01" Storage Sense on,
# "32" Downloads cleanup on, "512" days. Group Policy (documented): AllowStorageSenseGlobal,
# ConfigStorageSenseDownloadsCleanupThreshold (days, 0 = never). Policy wins.
function Read-DwordProbe([string]$Path, [string]$Name) {
    $r = Read-RegProbe $Path $Name
    if ($r.Status -ne 'OK') { return [pscustomobject]@{ Status = $r.Status; Value = $null } }
    if ($r.Kind -ne 'DWord') { return [pscustomobject]@{ Status = 'BadType'; Value = $null } }
    return [pscustomobject]@{ Status = 'OK'; Value = [int]$r.Value }
}

function Get-StorageSenseScan {
    $k = $global:TK.StorageSenseKey; $p = $global:TK.StorageSensePolicy
    return [pscustomobject]@{
        On = (Read-DwordProbe $k '01'); Downloads = (Read-DwordProbe $k '32'); Days = (Read-DwordProbe $k '512')
        PolicyOn = (Read-DwordProbe $p 'AllowStorageSenseGlobal'); PolicyDays = (Read-DwordProbe $p 'ConfigStorageSenseDownloadsCleanupThreshold')
        TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    }
}

function Get-StorageSenseVerdict($Scan) {
    $sub = 'Read from Windows'' Storage Sense settings (this user) and Group Policy. Read-only. If Settings > System > Storage shows something else, Settings is right.'
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Lines = @('The Storage Sense check did not run.'); Sub = $sub; NeedsAdmin = $false; Label = ''; DeletesDownloads = $false } }
    $bad = @($Scan.On, $Scan.Downloads, $Scan.Days, $Scan.PolicyOn, $Scan.PolicyDays | Where-Object { $_.Status -ne 'OK' -and $_.Status -ne 'Missing' })
    $on = $null; $days = $null; $byPolicy = $false
    if ($Scan.PolicyOn.Status -eq 'OK') { $on = ($Scan.PolicyOn.Value -eq 1); $byPolicy = $true } elseif ($Scan.On.Status -eq 'OK') { $on = ($Scan.On.Value -eq 1) } elseif ($Scan.On.Status -eq 'Missing') { $on = $false }
    if ($Scan.PolicyDays.Status -eq 'OK') { $days = $Scan.PolicyDays.Value; $byPolicy = $true }
    elseif ($Scan.Downloads.Status -eq 'OK' -and $Scan.Downloads.Value -eq 0) { $days = 0 }
    elseif ($Scan.Days.Status -eq 'OK' -and ($Scan.Downloads.Status -eq 'OK' -or $Scan.Downloads.Status -eq 'Missing')) { $days = $Scan.Days.Value }
    elseif ($Scan.Days.Status -eq 'Missing' -and $Scan.Downloads.Status -ne 'OK') { $days = 0 }
    if ($null -eq $on -or ($on -and $null -eq $days) -or ($bad.Count -gt 0 -and $null -eq $days)) {
        return [pscustomobject]@{ Level = 'Unknown'; Lines = @('Not checked: Storage Sense''s settings could not be read as expected, so nothing is said rather than a guess. Check Settings > System > Storage > Storage Sense.'); Sub = $sub; NeedsAdmin = $false; Label = ''; DeletesDownloads = $false }
    }
    $pol = $(if ($byPolicy) { ' (set by your organisation''s policy)' } else { '' })
    if (-not $on) { return [pscustomobject]@{ Level = 'Good'; Lines = @('Storage Sense is off' + $pol + ', so Windows never deletes files from Downloads by itself.'); Sub = $sub; NeedsAdmin = $false; Label = ''; DeletesDownloads = $false } }
    if ($days -le 0) { return [pscustomobject]@{ Level = 'Good'; Lines = @('Storage Sense is on' + $pol + ', but it does not touch the Downloads folder.'); Sub = $sub; NeedsAdmin = $false; Label = ''; DeletesDownloads = $false } }
    $l = @('Storage Sense is on' + $pol + ' and deletes files in Downloads that have not been opened for ' + (Format-Count $days 'day') + '. Anything you keep in Downloads (installers, documents, photos) can disappear without a warning. Move files you want to keep, or set "Delete files in my Downloads folder" to Never in Settings > System > Storage > Storage Sense.')
    return [pscustomobject]@{ Level = 'Look'; Lines = $l; Sub = $sub; NeedsAdmin = $false; Label = ''; DeletesDownloads = $true }
}

function Get-StorageSenseCard($Scan) {
    $v = Get-StorageSenseVerdict $Scan
    $btns = @(@{ Text = 'Open Storage Sense'; Action = 'open:ms-settings:storagepolicies'; Kind = $(if ($v.DeletesDownloads) { 'red' } else { 'outline' }) })
    return @{ Title = 'Storage Sense and Downloads'; Level = $v.Level; Text = ($v.Lines -join ' '); Sub = $v.Sub; Buttons = $btns; NeedsAdmin = $false }
}

function Show-StorageSenseText {
    Write-Title 'Storage Sense and Downloads (read-only)'
    $v = Get-StorageSenseVerdict (Get-StorageSenseScan)
    Write-Info ('Result: ' + (Get-LevelText $v.Level))
    foreach ($l in $v.Lines) { Write-Info $l }
    Write-Info $v.Sub
}

# =====================================================================
#  USB selective suspend (active power plan, plugged in only)
# =====================================================================
# powercfg /q prints the scheme GUID first and the current AC and DC indexes as
# the only two "0x..." numbers (labels are translated, the numbers are not).
function ConvertFrom-UsbSuspendQuery($Lines) {
    $txt = (@($Lines) -join "`n")
    $g = [regex]::Match($txt, '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}')
    $hex = @([regex]::Matches($txt, '0x([0-9a-fA-F]{8})\b') | ForEach-Object { [Convert]::ToInt32($_.Groups[1].Value, 16) })
    if (-not $g.Success -or $txt -notmatch [regex]::Escape($global:TK.UsbSuspendGuid) -or $hex.Count -ne 2) { return $null }
    return [pscustomobject]@{ Scheme = $g.Value.ToLower(); Ac = $hex[0]; Dc = $hex[1] }
}

function Get-UsbSuspendInfo {
    $ErrorActionPreference = 'Continue'
    $pc = Get-System32Exe 'powercfg.exe'
    foreach ($q in @('/q', '/qh')) {
        $r = Invoke-NativeTimed $pc @($q, 'SCHEME_CURRENT', $global:TK.UsbSubGuid, $global:TK.UsbSuspendGuid) 15
        if ($r.Status -eq 'OK' -and $r.ExitCode -eq 0) {
            $v = ConvertFrom-UsbSuspendQuery $r.Lines
            if ($v) {
                $name = ''; try { $name = [string](Get-ActivePowerPlan).Name } catch { }
                return [pscustomobject]@{ Status = 'OK'; Scheme = $v.Scheme; PlanName = $name; Ac = $v.Ac; Dc = $v.Dc; Message = '' }
            }
        }
    }
    return [pscustomobject]@{ Status = 'NotAvailable'; Scheme = ''; PlanName = ''; Ac = $null; Dc = $null; Message = 'this power plan has no USB selective suspend setting, or powercfg did not answer as expected' }
}

function Get-UsbSuspendText([int]$V) { if ($V -eq 1) { return 'on' } elseif ($V -eq 0) { return 'off' } else { return ('value ' + $V) } }

function Get-UsbSuspendVerdict($Info, [bool]$IsLaptop = $false) {
    $sub = 'Read with Windows'' own powercfg for the active power plan. Read-only, nothing was changed.'
    if (-not $Info -or $Info.Status -ne 'OK') { return [pscustomobject]@{ Level = 'Info'; Lines = @('USB selective suspend: not read (' + $(if ($Info) { $Info.Message } else { 'the check did not run' }) + ').'); Sub = $sub; NeedsAdmin = $false; Label = ''; CanTurnOff = $false } }
    $l = @()
    $l += ('USB selective suspend is ' + (Get-UsbSuspendText $Info.Ac) + $(if ($IsLaptop -and $Info.Dc -eq $Info.Ac) { ' both plugged in and on battery' } elseif ($IsLaptop) { ' when plugged in and ' + (Get-UsbSuspendText $Info.Dc) + ' on battery' } else { ' when plugged in' }) + '. It lets Windows put idle USB devices to sleep to save power; on is Windows'' default.')
    $can = ($Info.Ac -eq 1)
    if ($can) { $l += 'Only worth turning off if a USB device (headset, mouse, audio interface) drops out or stutters after being idle. Optional: "Turn off USB selective suspend while plugged in" in Clean & speed up (off unless you tick it, can be undone' + $(if ($IsLaptop) { '; the on-battery setting is left alone' } else { '' }) + ').' }
    return [pscustomobject]@{ Level = 'Info'; Lines = $l; Sub = $sub; NeedsAdmin = $false; Label = ''; CanTurnOff = $can }
}

function Get-UsbSuspendCard($Info, [bool]$IsLaptop = $false) {
    $v = Get-UsbSuspendVerdict $Info $IsLaptop
    $btns = @(); if ($v.CanTurnOff) { $btns += @{ Text = 'Clean & speed up'; Action = 'go-clean'; Kind = 'outline' } }
    return @{ Title = 'USB power saving'; Level = $v.Level; Text = ($v.Lines -join ' '); Sub = $v.Sub; Buttons = $btns; NeedsAdmin = $false }
}

function Set-UsbSuspendAc([string]$Scheme, [int]$Value) {
    $pc = Get-System32Exe 'powercfg.exe'
    $r = Invoke-NativeTimed $pc @('/setacvalueindex', $Scheme, $global:TK.UsbSubGuid, $global:TK.UsbSuspendGuid, [string]$Value) 15
    if ($r.Status -ne 'OK' -or $r.ExitCode -ne 0) { throw ('powercfg did not change it' + $(if ($r.Lines) { ': ' + (@($r.Lines)[0]) } else { '' })) }
    $act = ''; try { $act = [string](Get-ActivePowerPlan).Guid } catch { }
    if ($act -eq $Scheme) { [void](Invoke-NativeTimed $pc @('/setactive', $Scheme) 15) }
}

# Returns 'done', 'already', 'not-available', 'needs-admin', 'cancelled' or 'failed'.
function Set-UsbSuspendOff([switch]$SkipPrompt) {
    Write-Title 'Optional: turn off USB selective suspend while plugged in'
    Write-Info 'Changes only the active power plan''s plugged-in value. The on-battery value is left alone. Undo puts back the exact old value.'
    $i = Get-UsbSuspendInfo
    if ($i.Status -ne 'OK') { Write-Warn ('USB selective suspend was not read (' + $i.Message + '), so nothing was changed.'); return 'not-available' }
    if ($i.Ac -eq 0) { Write-Good 'USB selective suspend is already off while plugged in. Nothing to change.'; return 'already' }
    if (-not $SkipPrompt -and -not (Read-YesNo 'Turn off USB selective suspend while plugged in?' $false)) { Write-Info 'Left alone.'; return 'cancelled' }
    $e = [pscustomobject]@{ Type = 'UsbSelectiveSuspend'; Label = ('USB selective suspend off while plugged in (' + $(if ($i.PlanName) { $i.PlanName } else { 'active power plan' }) + ')'); Scheme = $i.Scheme; PlanName = $i.PlanName; OriginalAc = [int]$i.Ac; NewAc = 0 }
    try { Add-UndoEntry $e } catch { Write-Bad ('Could not save the undo record, so nothing was changed. ' + $_.Exception.Message); return 'failed' }
    try {
        Set-UsbSuspendAc $i.Scheme 0
        $chk = Get-UsbSuspendInfo
        if ($chk.Status -ne 'OK' -or $chk.Ac -ne 0) { throw 'Windows did not keep the new value.' }
    } catch {
        $m = Get-SafeErrorLine $_
        try { Set-UsbSuspendAc $i.Scheme ([int]$i.Ac) } catch { }
        Remove-UndoEntryById $e.Id
        if (Test-DeniedText $m) { Write-Warn ('Windows needs administrator rights for this power setting, so it was skipped. ' + $global:TK.NeedsAdminHow); return 'needs-admin' }
        Write-Bad ('USB selective suspend was not changed: ' + $m)
        return 'failed'
    }
    Add-Action 'Optional tweak' ('Turned off USB selective suspend while plugged in for power plan "' + $i.PlanName + '" (was ' + (Get-UsbSuspendText $i.Ac) + '; on battery left ' + (Get-UsbSuspendText $i.Dc) + ')') 'Undo option in this toolkit (puts back the exact old value), or Control Panel > Power Options > Change plan settings > Change advanced power settings > USB settings'
    Write-Good 'USB selective suspend is off while plugged in.'
    return 'done'
}

function Restore-UsbSuspend($E) {
    $scheme = [string]$E.Scheme
    if ($scheme -notmatch '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') { throw 'The undo record has no valid power plan id.' }
    $plans = @(); try { $plans = @(Get-PowerPlans | ForEach-Object { [string]$_.Guid }) } catch { }
    if ($plans.Count -gt 0 -and $plans -notcontains $scheme) { throw ('The power plan "' + $E.PlanName + '" is no longer on this PC, so there is nothing to put back.') }
    Set-UsbSuspendAc $scheme ([int]$E.OriginalAc)
}

function Show-UsbSuspendText {
    Write-Title 'USB selective suspend'
    $i = Get-UsbSuspendInfo
    $lap = $false; try { $lap = (@(Get-CimInstance Win32_Battery -OperationTimeoutSec 10 -ErrorAction Stop).Count -gt 0) } catch { }
    $v = Get-UsbSuspendVerdict $i $lap
    foreach ($l in $v.Lines) { Write-Info $l }
    if ($v.CanTurnOff -and (Read-YesNo 'Optional: turn it off while plugged in? (can be undone)' $false)) { [void](Set-UsbSuspendOff -SkipPrompt) }
}

# =====================================================================
#  2.2.0 batch 2: laptop power (laptops only, read-only)
# =====================================================================
$global:TK.PowerSchemesKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes'
$global:TK.BalancedPlanGuid = '381b4222-f694-41f0-9685-ff5bb260df2e'
# The Settings > System > Power & battery "Power mode" choices (overlay schemes).
$global:TK.PowerModeNames = @{
    '961cc777-2547-4f9d-8174-7d86181b8a7a' = 'Best power efficiency'
    '00000000-0000-0000-0000-000000000000' = 'Balanced'
    'ded574b5-45a0-4f42-8737-46345c09c238' = 'Best performance'
}
$global:TK.MaxSaneBatteryMw = 400000   # above 400 W the reading is treated as not reported

# One power mode value (AC or DC). Status: OK | Missing | Denied | Error | BadType. Name is '' when the GUID is not one of the three.
function Read-PowerModeSide([string]$Side) {
    $r = Read-RegProbe $global:TK.PowerSchemesKey ('ActiveOverlay' + $Side + 'PowerScheme')
    if ($r.Status -ne 'OK') { return [pscustomobject]@{ Status = $r.Status; Guid = ''; Name = '' } }
    $g = ([string]$r.Value).Trim().ToLower()
    if ($g -notmatch '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') { return [pscustomobject]@{ Status = 'BadType'; Guid = ''; Name = '' } }
    $n = ''; if ($global:TK.PowerModeNames.ContainsKey($g)) { $n = $global:TK.PowerModeNames[$g] }
    return [pscustomobject]@{ Status = 'OK'; Guid = $g; Name = $n }
}

function Test-SaneMw($V) { if ($null -eq $V) { return $false }; try { $d = [double]$V } catch { return $false }; return ($d -gt 0 -and $d -le $global:TK.MaxSaneBatteryMw) }

# Windows' battery status (root/wmi BatteryStatus). Rates are in milliwatts. Status: OK | None | NotRead.
function Read-BatteryStatus {
    $b = @()
    try { $b = @(Get-CimInstance -Namespace 'root/wmi' -ClassName 'BatteryStatus' -OperationTimeoutSec 10 -ErrorAction Stop | Where-Object { $_ }) }
    catch { return [pscustomobject]@{ Status = 'NotRead'; PowerOnline = $null; Charging = $null; Discharging = $null; ChargeRateMw = $null; DischargeRateMw = $null; Count = 0 } }
    if ($b.Count -eq 0) { return [pscustomobject]@{ Status = 'None'; PowerOnline = $null; Charging = $null; Discharging = $null; ChargeRateMw = $null; DischargeRateMw = $null; Count = 0 } }
    $cr = $null; $dr = $null
    foreach ($x in $b) {
        if (Test-SaneMw $x.ChargeRate) { $cr = [double]$cr + [double]$x.ChargeRate }
        if (Test-SaneMw $x.DischargeRate) { $dr = [double]$dr + [double]$x.DischargeRate }
    }
    $one = $b[0]
    return [pscustomobject]@{
        Status = 'OK'; Count = $b.Count
        PowerOnline = $(if ($null -ne $one.PowerOnline) { [bool]$one.PowerOnline } else { $null })
        Charging = [bool](@($b | Where-Object { $_.Charging }).Count -gt 0)
        Discharging = [bool](@($b | Where-Object { $_.Discharging }).Count -gt 0)
        ChargeRateMw = $cr; DischargeRateMw = $dr
    }
}

function Protect-BatterySecretText([string]$Text) {
    if (-not $Text) { return $Text }
    $t = [string]$Text
    $t = [regex]::Replace($t, '(?i)\b(serial(?:\s*number)?|serialnumber|barcode|unique ?id|device ?id|manufacturer(?: id)?|battery id)\s*[=:]\s*\S+', '${1}=[hidden]')
    $t = [regex]::Replace($t, '(?i)<(SerialNumber|BatterySerial|UniqueID|Manufacturer|Serial)>\s*[^<]+</\1>', '<$1>[hidden]</$1>')
    return $t
}

function Test-LooksLikeBatterySecret([string]$Text) {
    if (-not $Text) { return $false }
    if ($Text -match '(?i)\b(serial(?:\s*number)?|serialnumber|barcode|unique ?id)\s*[=:]\s*(?!\[hidden\])\S+') { return $true }
    return $false
}

function Read-BatteryHealth {
    # Official Windows.Devices.Power BatteryReport when it is available.
    # Never copies serials or IDs. Missing numbers stay not read.
    $r = [pscustomobject]@{ Status = 'NotRead'; DesignMwh = $null; FullMwh = $null }
    try {
        $null = [Windows.Devices.Power.Battery, Windows.Devices.Power, ContentType = WindowsRuntime]
        $agg = [Windows.Devices.Power.Battery]::AggregateBattery
        if (-not $agg) { return $r }
        $rep = $agg.GetReport()
        if (-not $rep) { return $r }
        $d = $null; $f = $null
        try {
            $dv = $rep.DesignCapacityInMilliwattHours
            if ($null -ne $dv) {
                if ($dv.PSObject.Properties['Value']) { $d = [int]$dv.Value } else { $d = [int]$dv }
            }
        } catch { }
        try {
            $fv = $rep.FullChargeCapacityInMilliwattHours
            if ($null -ne $fv) {
                if ($fv.PSObject.Properties['Value']) { $f = [int]$fv.Value } else { $f = [int]$fv }
            }
        } catch { }
        if (($null -ne $d -and $d -gt 0) -or ($null -ne $f -and $f -gt 0)) {
            $r.Status = 'OK'
            $r.DesignMwh = $d
            $r.FullMwh = $f
        }
    } catch { }
    return $r
}

function Get-BatteryHealthLine($Health) {
    if (-not $Health -or $Health.Status -ne 'OK' -or $null -eq $Health.DesignMwh -or $null -eq $Health.FullMwh -or [int]$Health.DesignMwh -le 0) {
        return [pscustomobject]@{ Read = $false; Text = 'Battery health: not read. Windows did not report both the design capacity and the current full-charge capacity.' }
    }
    $d = [int]$Health.DesignMwh
    $f = [int]$Health.FullMwh
    if ($f -gt $d) {
        return [pscustomobject]@{ Read = $true; Text = ('Windows reported a full-charge capacity of ' + $f + ' mWh and a design capacity of ' + $d + ' mWh. That can happen; this toolkit does not treat it as better than new. This is an estimate.') }
    }
    $pct = [int][math]::Round((100.0 * $f) / $d)
    return [pscustomobject]@{ Read = $true; Text = ('This battery now holds about ' + $pct + '% of the charge it held when new, as Windows reports it. This is an estimate.') }
}

function Invoke-BatteryReport {
    # Official powercfg /batteryreport, saved under Reports only.
    # Never opens the file, never uploads it, never uses /energy, never changes a power plan.
    $r = [pscustomobject]@{ Ok = $false; Path = ''; Message = 'The battery report was not made.'; NeedsAdmin = $false }
    $dir = $null
    if ($global:TK -and $global:TK.Reports) { $dir = [string]$global:TK.Reports }
    if (-not $dir -or -not (Test-Path -LiteralPath $dir -PathType Container)) {
        $r.Message = 'The Reports folder was not available, so the battery report was not made.'
        return $r
    }
    $name = 'battery-report_' + (Get-Date -Format 'yyyy-MM-dd_HHmm') + '.html'
    $out = Join-Path $dir $name
    $exe = $null
    try {
        if (Get-Command Get-PowercfgPath -ErrorAction SilentlyContinue) { $exe = Get-PowercfgPath }
        elseif (Get-Command Get-System32Exe -ErrorAction SilentlyContinue) { $exe = Get-System32Exe 'powercfg.exe' }
    } catch { }
    if (-not $exe) { $exe = Join-Path $env:SystemRoot 'System32\powercfg.exe' }
    if (-not (Test-Path -LiteralPath $exe)) {
        $r.Message = 'Windows'' powercfg tool was not found, so the battery report was not made.'
        return $r
    }
    try {
        $run = Invoke-NativeTimed $exe @('/batteryreport', '/output', $out) 60
        if ((Test-Path -LiteralPath $out) -and $run -and $run.Status -eq 'OK') {
            $r.Ok = $true
            $r.Path = $out
            $r.Message = 'The battery report was saved in the Reports folder as ' + $name + '. This toolkit did not open it and did not upload it.'
            return $r
        }
        $msg = ''
        if ($run -and $run.Lines) { $msg = ((@($run.Lines) | ForEach-Object { [string]$_ }) -join ' ') }
        if ($msg -match '(?i)access is denied|administrator|elevat') {
            $r.NeedsAdmin = $true
            $r.Message = 'Making the battery report needs administrator rights, so it was not saved.'
            return $r
        }
        if (Test-Path -LiteralPath $out) {
            # File appeared but the command was not a clean OK: still treat as saved, do not open it.
            $r.Ok = $true
            $r.Path = $out
            $r.Message = 'The battery report was saved in the Reports folder as ' + $name + '. This toolkit did not open it and did not upload it.'
            return $r
        }
        $r.Message = 'The battery report was not made.'
        return $r
    } catch {
        $r.Message = 'The battery report was not made.'
        return $r
    }
}

function Get-LaptopPowerScan {
    $plan = $null; try { $plan = Get-ActivePowerPlan } catch { }
    return [pscustomobject]@{
        PlanGuid = $(if ($plan) { [string]$plan.Guid } else { '' }); PlanName = $(if ($plan) { [string]$plan.Name } else { '' })
        ModeAc = (Read-PowerModeSide 'Ac'); ModeDc = (Read-PowerModeSide 'Dc')
        Battery = (Read-BatteryStatus)
        Health = (Read-BatteryHealth)
        TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    }
}

function Format-Watts($Mw) { $w = [double]$Mw / 1000; if ($w -lt 10) { return ([math]::Round($w, 1).ToString([Globalization.CultureInfo]::InvariantCulture) + ' W') }; return ([string][int][math]::Round($w) + ' W') }
function Get-PowerModeText($M) { if (-not $M -or $M.Status -ne 'OK') { return 'not read' }; if ($M.Name) { return $M.Name }; return 'a setting this toolkit does not recognise' }

# $IsLaptop = $false returns $null: nothing is shown on desktops.
function Get-LaptopPowerVerdict($Scan, [bool]$IsLaptop) {
    if (-not $IsLaptop -or -not $Scan) { return $null }
    $level = 'Good'; $l = @()
    $acOk = ($Scan.ModeAc -and $Scan.ModeAc.Status -eq 'OK'); $dcOk = ($Scan.ModeDc -and $Scan.ModeDc.Status -eq 'OK')
    if ($acOk -or $dcOk) {
        $l += ('Power mode: ' + (Get-PowerModeText $Scan.ModeAc) + ' when plugged in, ' + (Get-PowerModeText $Scan.ModeDc) + ' on battery.')
        if ($Scan.PlanGuid -and $Scan.PlanGuid -ne $global:TK.BalancedPlanGuid) { $l += ('Windows only uses the power mode with the Balanced power plan; this laptop uses "' + $Scan.PlanName + '", which sets its own speed.') }
        elseif ($acOk -and $Scan.ModeAc.Name -eq 'Best power efficiency') { $level = 'Info'; $l += 'Best power efficiency while plugged in keeps the laptop slower than it needs to be. Balanced or Best performance is usually better on the charger.' }
        if ($dcOk -and $Scan.ModeDc.Name -eq 'Best performance' -and (-not $Scan.PlanGuid -or $Scan.PlanGuid -eq $global:TK.BalancedPlanGuid)) { if ($level -eq 'Good') { $level = 'Info' }; $l += 'Best performance on battery runs the battery down faster.' }
    } else {
        $level = 'Info'
        $l += 'Power mode: not read (Windows did not keep it where this toolkit looks). See it in Settings > System > Power & battery.'
    }
    $b = $Scan.Battery
    if ($b -and $b.Status -eq 'OK') {
        if ($b.PowerOnline -eq $true -and $b.Discharging -and (Test-SaneMw $b.DischargeRateMw)) {
            $level = 'Look'
            $l += ('Plugged in, but the battery is draining (about ' + (Format-Watts $b.DischargeRateMw) + ', as Windows reports it). The charger may be too weak for what the laptop is doing (for example a phone or low-watt USB-C charger), or the plug is not fully in.')
        } elseif ($b.PowerOnline -eq $true -and (Test-SaneMw $b.ChargeRateMw)) {
            $l += ('Charging at about ' + (Format-Watts $b.ChargeRateMw) + ' right now, as Windows reports it. That is what goes into the battery, not the charger''s rating.')
        } elseif ($b.PowerOnline -eq $false -and (Test-SaneMw $b.DischargeRateMw)) {
            $l += ('On battery, using about ' + (Format-Watts $b.DischargeRateMw) + ' right now, as Windows reports it.')
        }
    }
    $hh = Get-BatteryHealthLine $(if ($Scan.PSObject.Properties['Health']) { $Scan.Health } else { $null })
    $l += $hh.Text
    if (-not $hh.Read -and $level -eq 'Good') { $level = 'Unknown' }
    $l += 'Not measured, advice only: this toolkit can''t see fan speed or dust. If the laptop runs hot or loud, use it on a hard, flat surface and clean the vents with short bursts of compressed air while it is off.'
    return [pscustomobject]@{ Level = $level; Lines = $l; Sub = 'Read from the registry (power mode), Windows'' battery status, and Windows'' battery capacity report when it is available. Charge rate and battery health are shown only when Windows reports them, and health is an estimate. Fans and dust are not measured. Read-only, nothing was changed. The optional battery report is saved in the Reports folder only; this toolkit does not open it or upload it.'; NeedsAdmin = $false }
}

function Get-LaptopPowerCard($Scan, [bool]$IsLaptop) {
    $v = Get-LaptopPowerVerdict $Scan $IsLaptop
    if (-not $v) { return $null }
    $btns = @(
        @{ Text = 'Open Power & battery'; Action = 'open:ms-settings:powersleep'; Kind = 'outline' },
        @{ Text = 'Make a battery report'; Action = 'battery-report'; Kind = 'outline' }
    )
    $share = ($v.Lines -join ' ')
    $share = Protect-BatterySecretText $share
    return @{ Title = 'Laptop power'; Level = $v.Level; Text = $share; ShareText = $share; Sub = $v.Sub; Buttons = $btns; NeedsAdmin = $false }
}

function Show-LaptopPowerText {
    Write-Title 'Laptop power'
    $lap = $false; try { $lap = (@(Get-CimInstance Win32_Battery -OperationTimeoutSec 10 -ErrorAction Stop | Where-Object { $_ }).Count -gt 0) } catch { }
    if (-not $lap) { Write-Info 'No battery found, so this is not a laptop. Nothing to check.'; return }
    $v = Get-LaptopPowerVerdict (Get-LaptopPowerScan) $true
    foreach ($x in $v.Lines) { Write-Info $x }
    Write-Info $v.Sub
    Write-Info 'Optional: Make a battery report saves Windows'' official report in the Reports folder only. It is not opened and not uploaded.'
    if (Get-Command Read-YesNo -ErrorAction SilentlyContinue) {
        if (Read-YesNo 'Make a battery report now?' $false) {
            $br = Invoke-BatteryReport
            if ($br.Ok) { Write-Good $br.Message } else { Write-Info $br.Message }
        }
    }
}

function New-LaptopPowerSample([string]$Kind) {
    $bal = [pscustomobject]@{ Status = 'OK'; Guid = '00000000-0000-0000-0000-000000000000'; Name = 'Balanced' }
    $eff = [pscustomobject]@{ Status = 'OK'; Guid = '961cc777-2547-4f9d-8174-7d86181b8a7a'; Name = 'Best power efficiency' }
    $perf = [pscustomobject]@{ Status = 'OK'; Guid = 'ded574b5-45a0-4f42-8737-46345c09c238'; Name = 'Best performance' }
    $miss = [pscustomobject]@{ Status = 'Missing'; Guid = ''; Name = '' }
    $charging = [pscustomobject]@{ Status = 'OK'; Count = 1; PowerOnline = $true; Charging = $true; Discharging = $false; ChargeRateMw = 45210; DischargeRateMw = $null }
    $healthOk = [pscustomobject]@{ Status = 'OK'; DesignMwh = 60000; FullMwh = 54000 }
    $healthMissing = [pscustomobject]@{ Status = 'NotRead'; DesignMwh = $null; FullMwh = $null }
    $healthOver = [pscustomobject]@{ Status = 'OK'; DesignMwh = 60000; FullMwh = 62000 }
    switch ($Kind) {
        'drain' { return [pscustomobject]@{ PlanGuid = $global:TK.BalancedPlanGuid; PlanName = 'Balanced'; ModeAc = $perf; ModeDc = $bal; Battery = [pscustomobject]@{ Status = 'OK'; Count = 1; PowerOnline = $true; Charging = $false; Discharging = $true; ChargeRateMw = $null; DischargeRateMw = 18400 }; Health = $healthOk; TakenAt = '' } }
        'slowac' { return [pscustomobject]@{ PlanGuid = $global:TK.BalancedPlanGuid; PlanName = 'Balanced'; ModeAc = $eff; ModeDc = $eff; Battery = [pscustomobject]@{ Status = 'OK'; Count = 1; PowerOnline = $false; Charging = $false; Discharging = $true; ChargeRateMw = $null; DischargeRateMw = 9300 }; Health = $healthOk; TakenAt = '' } }
        'notread' { return [pscustomobject]@{ PlanGuid = ''; PlanName = ''; ModeAc = $miss; ModeDc = $miss; Battery = [pscustomobject]@{ Status = 'NotRead'; Count = 0; PowerOnline = $null; Charging = $null; Discharging = $null; ChargeRateMw = $null; DischargeRateMw = $null }; Health = $healthMissing; TakenAt = '' } }
        'hpplan' { return [pscustomobject]@{ PlanGuid = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'; PlanName = 'High performance'; ModeAc = $bal; ModeDc = $eff; Battery = [pscustomobject]@{ Status = 'OK'; Count = 1; PowerOnline = $true; Charging = $false; Discharging = $false; ChargeRateMw = $null; DischargeRateMw = $null }; Health = $healthOk; TakenAt = '' } }
        'healthmissing' { return [pscustomobject]@{ PlanGuid = $global:TK.BalancedPlanGuid; PlanName = 'Balanced'; ModeAc = $bal; ModeDc = $eff; Battery = $charging; Health = $healthMissing; TakenAt = '' } }
        'healthover' { return [pscustomobject]@{ PlanGuid = $global:TK.BalancedPlanGuid; PlanName = 'Balanced'; ModeAc = $bal; ModeDc = $eff; Battery = $charging; Health = $healthOver; TakenAt = '' } }
        'healthleaky' {
            $h = [pscustomobject]@{ Status = 'OK'; DesignMwh = 60000; FullMwh = 54000 }
            $h | Add-Member -NotePropertyName Serial -NotePropertyValue 'BAT-SERIAL-XYZ-999' -Force
            $h | Add-Member -NotePropertyName UniqueId -NotePropertyValue 'AA:BB:CC:11:22:33' -Force
            return [pscustomobject]@{ PlanGuid = $global:TK.BalancedPlanGuid; PlanName = 'Balanced'; ModeAc = $bal; ModeDc = $eff; Battery = $charging; Health = $h; TakenAt = '' }
        }
        default { return [pscustomobject]@{ PlanGuid = $global:TK.BalancedPlanGuid; PlanName = 'Balanced'; ModeAc = $bal; ModeDc = $eff; Battery = $charging; Health = $healthOk; TakenAt = '' } }
    }
}

# =====================================================================
#  2.2.0 batch 2: raw values for the detailed view (window only)
# =====================================================================
function Format-RawProbe($P) { if (-not $P) { return 'not read' }; if ($P.Status -eq 'OK') { return [string]$P.Value }; return ('not read (' + $P.Status + ')') }
function Format-RawVal($V) { if ($null -eq $V -or [string]$V -eq '') { return 'none' }; return [string]$V }

# Plain "name = value" text from the scan behind each card. No IP addresses, user names or update titles.
function Get-V220RawText([string]$Kind, $Scan) {
    if (-not $Scan) { return 'not read' }
    try {
        switch ($Kind) {
            'av' {
                $p = @(@($Scan.Center.Products) | Where-Object { $_ } | ForEach-Object { $_.Name + ' (on=' + $_.On + ', up to date=' + $_.SigUpToDate + ')' })
                $d = $Scan.Defender
                return ('Security Center: ' + [string]$Scan.Center.Status + $(if ($p.Count) { '; ' + ($p -join '; ') } else { '' }) + '. Defender: ' + [string]$d.Status + ', mode=' + (Format-RawVal $d.Mode) + ', antivirus on=' + (Format-RawVal $d.AvOn) + ', real-time=' + (Format-RawVal $d.RealTime) + ', signature age days=' + (Format-RawVal $d.SigAgeDays) + ', quick scan age days=' + (Format-RawVal $d.QuickScanAgeDays) + ', tamper protection=' + (Format-RawVal $d.Tamper) + '.')
            }
            'clock' {
                $ls = $Scan.LastSync
                return ('W32Time Type=' + (Format-RawVal $Scan.Sync.Type) + ' (' + [string]$Scan.Sync.State + '); service=' + (Format-RawVal $Scan.Service) + '; time zone=' + (Format-RawVal $Scan.TimeZone) + '; automatic time zone=' + (Format-RawVal $Scan.AutoTimeZone) + '; last sync event=' + [string]$ls.Status + $(if ($ls.Time) { ' ' + ([datetime]$ls.Time).ToString('yyyy-MM-dd HH:mm') } else { '' }) + '.')
            }
            'ru' {
                $ev = @($Scan.Updates.Events)
                $codes = @($ev | Where-Object { $_.Id -eq 20 -and $_.Code } | ForEach-Object { [string]$_.Code } | Sort-Object -Unique)
                return ('restart reasons=' + $(if (@($Scan.Pending.Reasons).Count) { @($Scan.Pending.Reasons) -join ',' } else { 'none' }) + ' (not read: ' + [int]$Scan.Pending.NotRead + '); update events ' + [string]$Scan.Updates.Status + ': 19 (installed)=' + @($ev | Where-Object { $_.Id -eq 19 }).Count + ', 20 (failed)=' + @($ev | Where-Object { $_.Id -eq 20 }).Count + ' in ' + [int]$Scan.Days + ' days; error codes=' + $(if ($codes.Count) { $codes -join ',' } else { 'none' }) + '.')
            }
            'ss' { return ('StoragePolicy 01=' + (Format-RawProbe $Scan.On) + ', 32=' + (Format-RawProbe $Scan.Downloads) + ', 512=' + (Format-RawProbe $Scan.Days) + '; policy AllowStorageSenseGlobal=' + (Format-RawProbe $Scan.PolicyOn) + ', ConfigStorageSenseDownloadsCleanupThreshold=' + (Format-RawProbe $Scan.PolicyDays) + '.') }
            'usb' { return ('powercfg ' + [string]$Scan.Status + '; scheme=' + (Format-RawVal $Scan.Scheme) + '; AC=' + (Format-RawVal $Scan.Ac) + ', DC=' + (Format-RawVal $Scan.Dc) + ' (1 = on, 0 = off).') }
            'laptop' {
                $b = $Scan.Battery
                $bt = 'not read'; if ($b -and $b.Status -eq 'OK') { $bt = ('PowerOnline=' + (Format-RawVal $b.PowerOnline) + ', Charging=' + (Format-RawVal $b.Charging) + ', Discharging=' + (Format-RawVal $b.Discharging) + ', ChargeRate=' + $(if ($null -ne $b.ChargeRateMw) { [string][int]$b.ChargeRateMw + ' mW' } else { 'not reported' }) + ', DischargeRate=' + $(if ($null -ne $b.DischargeRateMw) { [string][int]$b.DischargeRateMw + ' mW' } else { 'not reported' })) } elseif ($b) { $bt = ([string]$b.Status) }
                $hh = $null; if ($Scan.PSObject.Properties['Health']) { $hh = $Scan.Health }
                $ht = 'not read'
                if ($hh -and $hh.Status -eq 'OK') { $ht = ('designMwh=' + (Format-RawVal $hh.DesignMwh) + ', fullChargeMwh=' + (Format-RawVal $hh.FullMwh)) }
                elseif ($hh) { $ht = [string]$hh.Status }
                return ('plan=' + (Format-RawVal $Scan.PlanGuid) + '; ActiveOverlayAcPowerScheme=' + $(if ($Scan.ModeAc.Status -eq 'OK') { $Scan.ModeAc.Guid } else { 'not read (' + $Scan.ModeAc.Status + ')' }) + '; ActiveOverlayDcPowerScheme=' + $(if ($Scan.ModeDc.Status -eq 'OK') { $Scan.ModeDc.Guid } else { 'not read (' + $Scan.ModeDc.Status + ')' }) + '; BatteryStatus: ' + $bt + '; batteryHealth: ' + $ht + '.')
            }
        }
    } catch { return 'not read' }
    return 'not read'
}

# =====================================================================
#  2.2.0 health cards and samples
# =====================================================================
# Detailed = $true adds a "Raw values:" line to each card's small print (window "Show raw values").
function Get-V220HealthCards($S, [bool]$Detailed = $false) {
    $cards = @()
    if (-not $S) { return $cards }
    $lap = $false; if ($null -ne $S.PSObject.Properties['IsLaptop']) { $lap = [bool]$S.IsLaptop }
    $pairs = @()
    if ($null -ne $S.PSObject.Properties['RestartUpdates']) { $pairs += ,@((Get-RestartUpdateCard $S.RestartUpdates), 'ru', $S.RestartUpdates) }
    if ($null -ne $S.PSObject.Properties['Antivirus']) { $pairs += ,@((Get-AvCard $S.Antivirus), 'av', $S.Antivirus) }
    if ($null -ne $S.PSObject.Properties['Clock']) { $pairs += ,@((Get-TimeCard $S.Clock), 'clock', $S.Clock) }
    if ($null -ne $S.PSObject.Properties['StorageSense']) { $pairs += ,@((Get-StorageSenseCard $S.StorageSense), 'ss', $S.StorageSense) }
    if ($null -ne $S.PSObject.Properties['UsbSuspend']) { $pairs += ,@((Get-UsbSuspendCard $S.UsbSuspend $lap), 'usb', $S.UsbSuspend) }
    if ($lap -and $null -ne $S.PSObject.Properties['LaptopPower'] -and $S.LaptopPower) { $pairs += ,@((Get-LaptopPowerCard $S.LaptopPower $true), 'laptop', $S.LaptopPower) }
    foreach ($p in $pairs) {
        $c = $p[0]; if (-not $c) { continue }
        if ($Detailed) { $c.Sub = (([string]$c.Sub).TrimEnd() + "`n" + 'Raw values: ' + (Get-V220RawText $p[1] $p[2])) }
        $cards += $c
    }
    return $cards
}

function Get-V220Verdicts($S) {
    $v = @()
    if (-not $S) { return $v }
    $lap = $false; if ($null -ne $S.PSObject.Properties['IsLaptop']) { $lap = [bool]$S.IsLaptop }
    if ($null -ne $S.PSObject.Properties['RestartUpdates']) { $v += ,@('Restart and failed updates', (Get-RestartUpdateVerdict $S.RestartUpdates)) }
    if ($null -ne $S.PSObject.Properties['Antivirus']) { $v += ,@('Antivirus', (Get-AvVerdict $S.Antivirus)) }
    if ($null -ne $S.PSObject.Properties['Clock']) { $v += ,@('Clock', (Get-TimeVerdict $S.Clock)) }
    if ($null -ne $S.PSObject.Properties['StorageSense']) { $v += ,@('Storage Sense and Downloads', (Get-StorageSenseVerdict $S.StorageSense)) }
    if ($null -ne $S.PSObject.Properties['UsbSuspend']) { $v += ,@('USB power saving', (Get-UsbSuspendVerdict $S.UsbSuspend $lap)) }
    if ($lap -and $null -ne $S.PSObject.Properties['LaptopPower'] -and $S.LaptopPower) { $lv = Get-LaptopPowerVerdict $S.LaptopPower $true; if ($lv) { $v += ,@('Laptop power', $lv) } }
    return $v
}

function New-AvSample([string]$Kind) {
    $defOn = [pscustomobject]@{ Status = 'OK'; Message = ''; Mode = 'Normal'; AvOn = $true; RealTime = $true; SigAgeDays = 0; QuickScanAgeDays = 2; Tamper = $true }
    $def = [pscustomobject]@{ Name = 'Windows Defender'; On = $true; SigUpToDate = $true; IsDefender = $true }
    switch ($Kind) {
        'two' { return [pscustomobject]@{ Center = [pscustomobject]@{ Status = 'OK'; Message = ''; Products = @([pscustomobject]@{ Name = 'Avast Antivirus'; On = $true; SigUpToDate = $true; IsDefender = $false }, [pscustomobject]@{ Name = 'Norton 360'; On = $true; SigUpToDate = $false; IsDefender = $false }, [pscustomobject]@{ Name = 'Windows Defender'; On = $false; SigUpToDate = $true; IsDefender = $true }) }; Defender = [pscustomobject]@{ Status = 'OK'; Message = ''; Mode = 'Passive Mode'; AvOn = $true; RealTime = $false; SigAgeDays = 1; QuickScanAgeDays = $null; Tamper = $true }; TakenAt = '' } }
        'rtoff' { return [pscustomobject]@{ Center = [pscustomobject]@{ Status = 'OK'; Message = ''; Products = @($def) }; Defender = [pscustomobject]@{ Status = 'OK'; Message = ''; Mode = 'Normal'; AvOn = $true; RealTime = $false; SigAgeDays = 9; QuickScanAgeDays = 30; Tamper = $false }; TakenAt = '' } }
        'third' { return [pscustomobject]@{ Center = [pscustomobject]@{ Status = 'OK'; Message = ''; Products = @([pscustomobject]@{ Name = 'Bitdefender Antivirus'; On = $true; SigUpToDate = $true; IsDefender = $false }, [pscustomobject]@{ Name = 'Windows Defender'; On = $false; SigUpToDate = $true; IsDefender = $true }) }; Defender = [pscustomobject]@{ Status = 'OK'; Message = ''; Mode = 'Passive Mode'; AvOn = $true; RealTime = $false; SigAgeDays = 0; QuickScanAgeDays = $null; Tamper = $true }; TakenAt = '' } }
        default { return [pscustomobject]@{ Center = [pscustomobject]@{ Status = 'OK'; Message = ''; Products = @($def) }; Defender = $defOn; TakenAt = '' } }
    }
}

function New-TimeSample([string]$Kind) {
    $on = [pscustomobject]@{ State = 'On'; Type = 'NTP' }
    $now = Get-Date
    switch ($Kind) {
        'off' { return [pscustomobject]@{ Sync = [pscustomobject]@{ State = 'Off'; Type = 'NoSync' }; Service = 'Stopped'; TimeZone = 'Pacific Standard Time'; AutoTimeZone = 'Off'; LastSync = [pscustomobject]@{ Status = 'OK'; Time = $now.AddDays(-60); Message = '' }; TakenAt = '' } }
        'stale' { return [pscustomobject]@{ Sync = $on; Service = 'Stopped'; TimeZone = 'Pacific Standard Time'; AutoTimeZone = 'On'; LastSync = [pscustomobject]@{ Status = 'OK'; Time = $now.AddDays(-40); Message = '' }; TakenAt = '' } }
        'nolog' { return [pscustomobject]@{ Sync = $on; Service = 'Stopped'; TimeZone = 'Pacific Standard Time'; AutoTimeZone = 'On'; LastSync = [pscustomobject]@{ Status = 'None'; Time = $null; Message = '' }; TakenAt = '' } }
        default { return [pscustomobject]@{ Sync = $on; Service = 'Stopped'; TimeZone = 'Pacific Standard Time'; AutoTimeZone = 'On'; LastSync = [pscustomobject]@{ Status = 'OK'; Time = $now.AddHours(-8); Message = '' }; TakenAt = '' } }
    }
}

function New-RestartUpdateSample([string]$Kind) {
    $now = Get-Date
    $none = [pscustomobject]@{ Reasons = @(); NotRead = 0 }
    switch ($Kind) {
        'failed' {
            $ev = @(
                [pscustomobject]@{ Id = 20; Time = $now.AddDays(-9); Title = '2026-11 Cumulative Update for Windows 11 Version 24H2 for x64-based Systems (KB5070001)'; Code = '0x800f0922' },
                [pscustomobject]@{ Id = 20; Time = $now.AddDays(-2); Title = '2026-11 Cumulative Update for Windows 11 Version 24H2 for x64-based Systems (KB5070001)'; Code = '0x800f0922' },
                [pscustomobject]@{ Id = 20; Time = $now.AddDays(-5); Title = 'Security Intelligence Update for Microsoft Defender Antivirus - KB2267602 (Version 1.441.2.0)'; Code = '0x80070643' },
                [pscustomobject]@{ Id = 19; Time = $now.AddDays(-4); Title = 'Security Intelligence Update for Microsoft Defender Antivirus - KB2267602 (Version 1.441.2.0)'; Code = '' },
                [pscustomobject]@{ Id = 20; Time = $now.AddDays(-1); Title = '9MV0B5HZVK9Z-Microsoft.GamingApp'; Code = '0x80073d02' }
            )
            return [pscustomobject]@{ Pending = [pscustomobject]@{ Reasons = @('updates', 'files'); NotRead = 0 }; Updates = [pscustomobject]@{ Status = 'OK'; Message = ''; Events = $ev }; Days = 30; TakenAt = '' }
        }
        'store' {
            $ev = @(
                [pscustomobject]@{ Id = 20; Time = $now.AddDays(-6); Title = '9MV0B5HZVK9Z-Microsoft.GamingApp'; Code = '0x80073d02' },
                [pscustomobject]@{ Id = 20; Time = $now.AddDays(-1); Title = '9MV0B5HZVK9Z-Microsoft.GamingApp'; Code = '0x80073d02' },
                [pscustomobject]@{ Id = 19; Time = $now.AddDays(-2); Title = 'Security Intelligence Update for Microsoft Defender Antivirus - KB2267602 (Version 1.463.366.0)'; Code = '' }
            )
            return [pscustomobject]@{ Pending = [pscustomobject]@{ Reasons = @('files'); NotRead = 0 }; Updates = [pscustomobject]@{ Status = 'OK'; Message = ''; Events = $ev }; Days = 30; TakenAt = '' }
        }
        'files' { return [pscustomobject]@{ Pending = [pscustomobject]@{ Reasons = @('files'); NotRead = 0 }; Updates = [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @() }; Days = 30; TakenAt = '' } }
        default { return [pscustomobject]@{ Pending = $none; Updates = [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @([pscustomobject]@{ Id = 19; Time = $now.AddDays(-3); Title = '2026-11 Cumulative Update (KB5070001)'; Code = '' }) }; Days = 30; TakenAt = '' } }
    }
}

function New-StorageSenseSample([string]$Kind) {
    $ok = { param($v) [pscustomobject]@{ Status = 'OK'; Value = $v } }
    $miss = [pscustomobject]@{ Status = 'Missing'; Value = $null }
    switch ($Kind) {
        'downloads' { return [pscustomobject]@{ On = (& $ok 1); Downloads = (& $ok 1); Days = (& $ok 30); PolicyOn = $miss; PolicyDays = $miss; TakenAt = '' } }
        'policy' { return [pscustomobject]@{ On = (& $ok 0); Downloads = $miss; Days = $miss; PolicyOn = (& $ok 1); PolicyDays = (& $ok 14); TakenAt = '' } }
        'onsafe' { return [pscustomobject]@{ On = (& $ok 1); Downloads = (& $ok 0); Days = (& $ok 0); PolicyOn = $miss; PolicyDays = $miss; TakenAt = '' } }
        default { return [pscustomobject]@{ On = (& $ok 0); Downloads = $miss; Days = $miss; PolicyOn = $miss; PolicyDays = $miss; TakenAt = '' } }
    }
}

function New-UsbSuspendSample([string]$Kind) {
    switch ($Kind) {
        'off' { return [pscustomobject]@{ Status = 'OK'; Scheme = '381b4222-f694-41f0-9685-ff5bb260df2e'; PlanName = 'Balanced'; Ac = 0; Dc = 1; Message = '' } }
        'na' { return [pscustomobject]@{ Status = 'NotAvailable'; Scheme = ''; PlanName = ''; Ac = $null; Dc = $null; Message = 'this power plan has no USB selective suspend setting, or powercfg did not answer as expected' } }
        default { return [pscustomobject]@{ Status = 'OK'; Scheme = '381b4222-f694-41f0-9685-ff5bb260df2e'; PlanName = 'Balanced'; Ac = 1; Dc = 1; Message = '' } }
    }
}
