# =====================================================================
#  Health.ps1 - READ-ONLY health checks:
#    - drive health (Get-PhysicalDisk + Get-StorageReliabilityCounter)
#    - laptop battery health (powercfg /batteryreport /xml)
#    - plain-English health summary rows (Good / Worth a look /
#      Needs attention). Thresholds are listed in README.txt.
#  No scores. Every row says what was measured.
# =====================================================================

# Runs a block; on any error records a note and returns $Default.
function Invoke-Safe([scriptblock]$Block, $Default, [string]$What) {
    try {
        $r = & $Block
        if ($null -eq $r) { return $Default }
        return $r
    } catch {
        if ($What) { $global:TK.Notes += ($What + ' could not be checked: ' + (([string]$_.Exception.Message) -split "`r?`n")[0]) }
        return $Default
    }
}

# ---------------------------------------------------------------------
#  Drive health
# ---------------------------------------------------------------------
function Get-DriveHealth {
    $out = @()
    $pds = @()
    try { $pds = @(Get-PhysicalDisk -ErrorAction Stop) } catch { $pds = @() }

    if ($pds.Count -gt 0) {
        foreach ($pd in $pds) {
            $o = [ordered]@{
                Name = [string]$pd.FriendlyName; MediaType = [string]$pd.MediaType; BusType = [string]$pd.BusType
                SizeBytes = [double]$pd.Size; HealthStatus = [string]$pd.HealthStatus
                OperationalStatus = (@($pd.OperationalStatus | ForEach-Object { [string]$_ }) -join ', ')
                WearPct = $null; TemperatureC = $null; TemperatureMaxC = $null
                ReadErrorsUncorrected = $null; WriteErrorsUncorrected = $null; PowerOnHours = $null
                Source = 'Storage'; Note = ''; CounterStatus = 'Blank'; CounterError = ''
            }
            if ($o.MediaType -eq '' -or $o.MediaType -eq 'Unspecified') { $o.MediaType = 'Unknown' }
            try {
                $rc = $pd | Get-StorageReliabilityCounter -ErrorAction Stop
                if ($rc) {
                    if ($null -ne $rc.Wear) { $o.WearPct = [int]$rc.Wear }
                    if ($rc.Temperature) { $o.TemperatureC = [int]$rc.Temperature }
                    if ($rc.TemperatureMax) { $o.TemperatureMaxC = [int]$rc.TemperatureMax }
                    if ($null -ne $rc.ReadErrorsUncorrected) { $o.ReadErrorsUncorrected = [long]$rc.ReadErrorsUncorrected }
                    if ($null -ne $rc.WriteErrorsUncorrected) { $o.WriteErrorsUncorrected = [long]$rc.WriteErrorsUncorrected }
                    if ($rc.PowerOnHours) { $o.PowerOnHours = [long]$rc.PowerOnHours }
                }
                if ($null -ne $o.WearPct -or $null -ne $o.TemperatureC -or $null -ne $o.ReadErrorsUncorrected -or $null -ne $o.WriteErrorsUncorrected -or $null -ne $o.PowerOnHours) { $o.CounterStatus = 'OK' }
            } catch {
                $o.Note = 'Detailed counters unavailable (needs admin, or the drive/driver does not report them).'
                $o.CounterError = ((([string]$_.Exception.Message) -split "`r?`n")[0])
                $o.CounterStatus = $(if ($o.CounterError -match 'denied|0x80070005|privilege|elevat|administrator|CIM resource was not available') { 'Denied' } else { 'Error' })
            }
            if ($o.BusType -eq 'USB') { $o.Note = ($o.Note + ' USB drive (possibly this toolkit stick), not counted in the summary.').Trim() }
            $out += [pscustomobject]$o
        }
        return $out
    }

    # Fallback for systems without the Storage module: basic SMART status.
    foreach ($d in @(Get-CimInstance Win32_DiskDrive -ErrorAction SilentlyContinue)) {
        $status = [string]$d.Status
        $health = 'Unknown'
        if ($status -eq 'OK') { $health = 'Healthy' } elseif ($status -match 'Pred Fail') { $health = 'Unhealthy' } elseif ($status) { $health = 'Warning' }
        $out += [pscustomobject][ordered]@{
            Name = [string]$d.Model; MediaType = 'Unknown'; BusType = [string]$d.InterfaceType; SizeBytes = [double]$d.Size
            HealthStatus = $health; OperationalStatus = $status; WearPct = $null; TemperatureC = $null; TemperatureMaxC = $null
            ReadErrorsUncorrected = $null; WriteErrorsUncorrected = $null; PowerOnHours = $null; Source = 'WMI'; Note = 'Basic SMART status only.'; CounterStatus = 'Blank'; CounterError = ''
        }
    }
    return $out
}

# Returns @{ Level = Good|Look|Attention|Unknown; Text = ... } for one drive.
function Get-DriveVerdict($D) {
    $why = @()
    $level = 'Good'
    $badOp = @(([string]$D.OperationalStatus) -split ',\s*' | Where-Object { $_ -and $_ -notin @('OK', 'Online') })
    if ($D.HealthStatus -eq 'Unhealthy' -or ($D.Source -eq 'Storage' -and $badOp.Count -gt 0)) {
        $level = 'Attention'; $why += ('Windows reports ' + $D.HealthStatus + ' / ' + $D.OperationalStatus)
    } elseif ($D.HealthStatus -eq 'Warning') {
        $level = 'Attention'; $why += 'Windows reports a warning for this drive'
    }
    if ($null -ne $D.WearPct -and $D.WearPct -ge 90) { $level = 'Attention'; $why += ('wear ' + $D.WearPct + '% used') }
    elseif ($null -ne $D.WearPct -and $D.WearPct -ge 70 -and $level -eq 'Good') { $level = 'Look'; $why += ('wear ' + $D.WearPct + '% used') }
    $errs = [long]0
    if ($null -ne $D.ReadErrorsUncorrected) { $errs += $D.ReadErrorsUncorrected }
    if ($null -ne $D.WriteErrorsUncorrected) { $errs += $D.WriteErrorsUncorrected }
    if ($errs -gt 0 -and $level -eq 'Good') { $level = 'Look'; $why += ([string]$errs + ' uncorrected read/write errors') }
    if ($null -ne $D.TemperatureC -and $D.TemperatureC -ge 70 -and $level -eq 'Good') { $level = 'Look'; $why += ('running hot (' + $D.TemperatureC + ' C)') }
    if ($D.HealthStatus -eq 'Unknown' -and $why.Count -eq 0) { $level = 'Unknown' }
    return [pscustomobject]@{ Level = $level; Why = ($why -join '; ') }
}

# ---------------------------------------------------------------------
#  Battery (laptops only)
# ---------------------------------------------------------------------
function Get-BatteryHealth([string]$WorkDir) {
    $hasBattery = $false
    try { $hasBattery = (@(Get-CimInstance Win32_Battery -ErrorAction Stop | Where-Object { $_ }).Count -gt 0) } catch { }
    if (-not $hasBattery) { return [pscustomobject]@{ Present = $false; Batteries = @(); Note = 'No battery (desktop PC).' } }

    # 1.10.0: the XML goes to a temporary file that is deleted straight after reading (nothing in Reports).
    $xmlPath = Join-Path ([IO.Path]::GetTempPath()) ('pctk-battery-' + [guid]::NewGuid().ToString('N') + '.xml')
    try {
        & powercfg /batteryreport /xml /output "$xmlPath" 2>&1 | Out-Null
        if (-not (Test-Path -LiteralPath $xmlPath)) { throw 'powercfg did not create the report.' }
        [xml]$x = Get-Content -LiteralPath $xmlPath -Raw
        $list = @()
        foreach ($b in @($x.BatteryReport.Batteries.Battery)) {
            if ($null -eq $b) { continue }
            $design = [double]$b.DesignCapacity
            $full = [double]$b.FullChargeCapacity
            $pct = $null
            if ($design -gt 0) { $pct = [math]::Round(($full / $design) * 100, 0) }
            $cycles = $null
            if ($b.CycleCount -and [string]$b.CycleCount -match '^\d+$') { $cycles = [int]$b.CycleCount }
            $list += [pscustomobject]@{
                Name = ((([string]$b.Manufacturer) + ' ' + ([string]$b.Id)).Trim())
                DesignmWh = $design; FullChargemWh = $full; HealthPct = $pct; CycleCount = $cycles
            }
        }
        return [pscustomobject]@{ Present = $true; Batteries = $list; Note = 'From Windows'' battery report (read from a temporary file, then deleted).' }
    } catch {
        return [pscustomobject]@{ Present = $true; Batteries = @(); Note = ('Battery report failed: ' + $_.Exception.Message) }
    } finally {
        try { if (Test-Path -LiteralPath $xmlPath) { Remove-Item -LiteralPath $xmlPath -Force -ErrorAction SilentlyContinue } } catch { }
    }
}

# ---------------------------------------------------------------------
#  Recent crashes / unexpected shutdowns (event log, last 14 days)
# ---------------------------------------------------------------------
# 2.1.0: "no events" is known by its error id in every language; any other error is "not read", never 0.
function Test-RelNoEvents($Err) {
    $id = ''; try { $id = [string]$Err.FullyQualifiedErrorId } catch { }
    $msg = ''; try { $msg = [string]$Err.Exception.Message } catch { }
    return ($id -match 'NoMatchingEventsFound' -or $msg -match 'No events were found')
}

function Get-ReliabilityInfo {
    $days = 14
    $since = (Get-Date).AddDays(-$days)
    $r = [ordered]@{ Days = $days; UnexpectedShutdowns = $null; Bugchecks = $null; AppCrashes = $null; Note = '' }
    $any = $false
    try {
        $r.UnexpectedShutdowns = @((Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 41, 6008; StartTime = $since } -ErrorAction Stop)).Count
        $any = $true
    } catch {
        if (Test-RelNoEvents $_) { $r.UnexpectedShutdowns = 0; $any = $true }
        else { try {
            $r.UnexpectedShutdowns = @((Get-EventLog -LogName System -After $since -ErrorAction Stop | Where-Object { $_.EventID -eq 41 -or $_.EventID -eq 6008 })).Count
            $any = $true
        } catch {
            $r.Note = 'Could not read the System event log.'
        } }
    }
    try {
        $r.Bugchecks = @((Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 1001; StartTime = $since } -ErrorAction Stop | Where-Object { [string]$_.ProviderName -match 'BugCheck|WER-SystemErrorReporting|Save Dump|Kernel-Power' -or [string]$_.Message -match 'bugcheck|Blue Screen|The computer has rebooted from a bugcheck' })).Count
        $any = $true
    } catch { if ((Test-RelNoEvents $_) -and $null -eq $r.Bugchecks) { $r.Bugchecks = 0 } }
    try {
        $r.AppCrashes = @((Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = 1000; StartTime = $since } -ErrorAction Stop)).Count
        $any = $true
    } catch { if ((Test-RelNoEvents $_) -and $null -eq $r.AppCrashes) { $r.AppCrashes = 0 } }
    if (-not $any -and $r.Note) { }
    elseif ($any) { $r.Note = ('From the Windows event log, last ' + $days + ' days.') }
    return [pscustomobject]$r
}

# Known harmless Device Manager entries, with a plain-English note.
# Data-driven: add a row here to explain another one. Match is a regex tried
# against the device ID and the name; Codes empty = any error code.
$global:TK.KnownDevices = @(
    @{
        Id    = 'synthetic-gamepad'
        Match = 'SWD\\SyntheticGamepadEnum|Synthetic ?Gamepad'
        Codes = @(28)
        Title = 'Synthetic Gamepad'
        Note  = 'Added by the Xbox app / Gaming Services (GameInput). Error 28 means Windows found no driver for it. This is a known Microsoft bug, not a fault with this PC. It is safe to ignore, or you can disable it in Device Manager (right-click > Disable device). A later Xbox or Gaming Services update may fix it.'
    }
)

# Returns the known-harmless entry for a problem device, or $null.
function Get-KnownDeviceNote($Device) {
    if (-not $Device) { return $null }
    $hay = ([string]$Device.DeviceId + ' ' + [string]$Device.Name)
    $code = $null
    try { if ($null -ne $Device.ErrorCode) { $code = [int]$Device.ErrorCode } } catch { }
    foreach ($k in @($global:TK.KnownDevices)) {
        if (-not $k -or -not $k.Match) { continue }
        if ($hay -notmatch $k.Match) { continue }
        $codes = @($k.Codes | Where-Object { $null -ne $_ })
        if ($codes.Count -gt 0 -and ($null -eq $code -or $codes -notcontains $code)) { continue }
        return [pscustomobject]@{ Id = [string]$k.Id; Title = [string]$k.Title; Note = [string]$k.Note }
    }
    return $null
}

# Device Manager problem devices (ConfigManagerErrorCode not 0). Code 22 = disabled, skipped as often intentional.
function Get-ProblemDevices {
    $list = @()
    $note = ''
    try {
        foreach ($d in @(Get-CimInstance Win32_PnPEntity -ErrorAction Stop)) {
            $code = 0
            try { if ($null -ne $d.ConfigManagerErrorCode) { $code = [int]$d.ConfigManagerErrorCode } } catch { continue }
            if ($code -eq 0 -or $code -eq 22) { continue }
            $name = [string]$d.Name
            if (-not $name) { $name = [string]$d.Caption }
            if (-not $name) { continue }
            $row = [pscustomobject]@{ Name = $name; ErrorCode = $code; PnpClass = [string]$d.PNPClass; Status = [string]$d.Status; DeviceId = [string]$d.PNPDeviceID; KnownNote = '' }
            $k = Get-KnownDeviceNote $row
            if ($k) { $row.KnownNote = $k.Note }
            $list += $row
        }
        $note = 'From Windows device status. Disabled devices are not listed.'
    } catch {
        $note = 'Could not read device status.'
    }
    return [pscustomobject]@{ Problem = $list; Note = $note }
}

# ---------------------------------------------------------------------
#  Health summary (plain English). Thresholds documented in README.txt.
# ---------------------------------------------------------------------

function New-HealthRow([string]$Area, [string]$Level, [string]$Detail, [string]$Label = '') {
    if ($Label) { return [pscustomobject]@{ Area = $Area; Level = $Level; Detail = $Detail; Label = $Label } }
    return [pscustomobject]@{ Area = $Area; Level = $Level; Detail = $Detail }
}

function Get-HealthSummary($S) {
    $rows = @()

    # Disk space: worst fixed drive. The system drive is ALWAYS checked. The
    # toolkit's own drive is skipped only when it is a separate drive (e.g. a
    # USB stick that shows up as fixed), never when the toolkit runs from C:.
    $level = 'Unknown'; $detail = 'No drive info.'
    $sysDrive = ([string]$S.SystemDrive).ToUpper()
    $toolDrive = ([string]$S.ToolkitDrive).ToUpper()
    $drives = @(@($S.Disks) | Where-Object {
        $_ -and [double]$_.SizeBytes -gt 0 -and
        (([string]$_.Drive).ToUpper() -eq $sysDrive -or -not $toolDrive -or ([string]$_.Drive).ToUpper() -ne $toolDrive)
    })
    if ($drives.Count -gt 0) {
        $level = 'Good'; $parts = @()
        foreach ($d in $drives) {
            $free = [double]$d.FreeBytes; $pct = [double]$d.FreePct
            $l = 'Good'
            if ($pct -lt 10 -or $free -lt 10GB) { $l = 'Attention' } elseif ($pct -lt 20 -or $free -lt 25GB) { $l = 'Look' }
            if ($l -eq 'Attention' -or ($l -eq 'Look' -and $level -eq 'Good')) { $level = $l }
            $parts += ($d.Drive + ' ' + (Format-Bytes $free) + ' free (' + [string]$d.FreePct + '%)')
        }
        $detail = ($parts -join ', ') + '.'
        if ($level -ne 'Good') { $detail += ' Windows slows down and updates can fail when a drive is nearly full.' }
    }
    $rows += New-HealthRow 'Disk space' $level $detail

    # Startup load
    $n = [int]$S.StartupEnabledCount
    $level = 'Good'; if ($n -gt 15) { $level = 'Attention' } elseif ($n -gt 8) { $level = 'Look' }
    $rows += New-HealthRow 'Startup load' $level ([string]$n + ' apps start automatically with Windows.')

    # RAM pressure
    if ($S.Ram -and $S.Ram.TotalGB) {
        $p = [double]$S.Ram.InUsePct
        $level = 'Good'; if ($p -ge 90) { $level = 'Attention' } elseif ($p -ge 75) { $level = 'Look' }
        $detail = ('{0}% of {1} GB in use when checked.' -f $S.Ram.InUsePct, $S.Ram.TotalGB)
        if ([double]$S.Ram.TotalGB -lt 7.5) { if ($level -eq 'Good') { $level = 'Look' }; $detail += ' Under 8 GB is tight for Windows 10 and 11.' }
        $rows += New-HealthRow 'Memory (RAM)' $level $detail
    } else { $rows += New-HealthRow 'Memory (RAM)' 'Unknown' 'Could not read memory info.' }

    # Drive health (1.9.0: same verdict as the Storage health card; counters missing = Not checked, never Good)
    $adm = $false; if ($null -ne $S.PSObject.Properties['RanAsAdmin']) { $adm = [bool]$S.RanAsAdmin }
    $sm = Get-StorageHealthSummary @($S.DriveHealth) $adm $S.Disks ([string]$S.SystemDrive)
    $rows += New-HealthRow 'Drive health' $sm.Level (($sm.Text -split "`n") -join ' ') ([string]$sm.Label)

    # Battery
    if (-not $S.Battery -or -not $S.Battery.Present) { $rows += New-HealthRow 'Battery' 'NA' 'No battery (desktop PC).' }
    elseif (@($S.Battery.Batteries).Count -eq 0) { $rows += New-HealthRow 'Battery' 'Unknown' ([string]$S.Battery.Note) }
    else {
        $level = 'Good'; $parts = @()
        foreach ($b in @($S.Battery.Batteries)) {
            if ($null -eq $b.HealthPct) { if ($level -eq 'Good') { $level = 'Unknown' }; $parts += 'capacity not reported'; continue }
            $l = 'Good'; if ($b.HealthPct -lt 60) { $l = 'Attention' } elseif ($b.HealthPct -lt 80) { $l = 'Look' }
            if ($l -eq 'Attention' -or ($l -eq 'Look' -and $level -ne 'Attention')) { $level = $l }
            $t = ('holds {0}% of its original charge' -f $b.HealthPct)
            if ($null -ne $b.CycleCount) { $t += (', ' + $b.CycleCount + ' charge cycles') }
            $parts += $t
        }
        $rows += New-HealthRow 'Battery' $level (($parts -join '; ') + '.')
    }

    # Security (Defender / other antivirus / firewall)
    $sec = $S.Security
    $others = @(@($sec.AntivirusProducts) | Where-Object { $_ -and $_ -notmatch 'Defender' })
    $level = 'Unknown'; $detail = ''
    if ($sec.RealTimeProtection -eq 'On') { $level = 'Good'; $detail = 'Microsoft Defender real-time protection is on.' }
    elseif ($others.Count -gt 0) { $level = 'Good'; $detail = 'Protected by ' + ($others -join ', ') + '.' }
    elseif ($sec.RealTimeProtection -eq 'Off') { $level = 'Attention'; $detail = 'Real-time virus protection is off and no other antivirus was found.' }
    else { $level = 'Look'; $detail = 'Could not confirm antivirus status.' }
    if ($sec.RealTimeProtection -eq 'On' -and $sec.SignaturesUpdated) {
        try {
            $age = ((Get-Date) - [datetime]::ParseExact($sec.SignaturesUpdated, 'yyyy-MM-dd', $null)).TotalDays
            if ($age -gt 7) { $level = 'Look'; $detail += (' Virus definitions are ' + [int]$age + ' days old.') }
        } catch { }
    }
    if ([string]$sec.Firewall -like 'OFF*') { $level = 'Attention'; $detail += (' Firewall ' + $sec.Firewall + '.') }
    $rows += New-HealthRow 'Virus protection' $level $detail.Trim()

    # Graphics driver age
    $gpus = @(@($S.Gpus) | Where-Object { $_ -and $_.Name -notmatch 'Remote|Virtual|Parsec|Mirror' })
    if ($gpus.Count -eq 0) { $rows += New-HealthRow 'Graphics driver' 'Unknown' 'No graphics card info.' }
    else {
        $level = 'Good'; $parts = @()
        foreach ($g in $gpus) {
            $l = 'Good'
            if ($g.Name -match 'Microsoft Basic') { $l = 'Attention'; $parts += 'No real graphics driver installed (Microsoft Basic Display Adapter)' }
            elseif ($null -eq $g.DriverAgeDays) { $l = 'Unknown'; $parts += ($g.Name + ': driver date unknown') }
            else {
                if ($g.DriverAgeDays -gt 365) { $l = 'Attention' } elseif ($g.DriverAgeDays -gt 180) { $l = 'Look' }
                $mo = [int][math]::Floor($g.DriverAgeDays / 30.4); $parts += ($g.Name + ': driver is ' + $(if ($mo -lt 1) { 'under a month old' } elseif ($mo -eq 1) { 'about 1 month old' } else { 'about ' + $mo + ' months old' }))
            }
            if ($l -eq 'Attention' -or ($l -eq 'Look' -and $level -ne 'Attention') -or ($l -eq 'Unknown' -and $level -eq 'Good')) { $level = $l }
        }
        $rows += New-HealthRow 'Graphics driver' $level (($parts -join '; ') + '.')
    }

    # Uptime. Long uptime alone is not Needs attention. A pending update
    # restart is reported on the Restart and failed updates card.
    if ($null -ne $S.UptimeHours) {
        $h = [double]$S.UptimeHours
        if ($h -lt 1) { $ago = 'less than an hour ago' } elseif ($h -lt 1.5) { $ago = '1 hour ago' } elseif ($h -lt 48) { $ago = ('{0:N0} hours ago' -f $h) } else { $ago = ('{0:N0} days ago' -f ($h / 24)) }
        $detail = ('Last restarted ' + $ago + '. With Fast Startup on, Shut down does not reset this clock; a Restart does. Long uptime alone is not a problem.')
        $rows += New-HealthRow 'Time since restart' 'Info' $detail
    }

    # Anything sketchy? (only if the snapshot included a Sketchy list)
    if ($null -ne $S.PSObject.Properties['Sketchy']) {
        # 3.9.0-public: parts that could not run are listed, never counted as clean.
        $all = @($S.Sketchy | Where-Object { $_ })
        $notChecked = @($all | Where-Object { [string]$_.Kind -eq 'notchecked' })
        $findings = @($all | Where-Object { [string]$_.Kind -ne 'notchecked' })
        $ncText = ''
        if ($notChecked.Count -gt 0) { $ncText = ' Could not check: ' + ((@($notChecked | ForEach-Object { ([string]$_.Title) -replace ' \(could not be checked\)$', '' }) -join '; ') + '.') }
        if ($findings.Count -eq 0 -and $notChecked.Count -eq 0) { $rows += New-HealthRow 'Anything sketchy?' 'Good' 'No unexpected remote-access apps, browser hijacks or flagged extensions were found.' }
        elseif ($findings.Count -eq 0) {
            $rows += New-HealthRow 'Anything sketchy?' 'Unknown' ('Nothing worth a look was found in the parts that ran, but not every part could run, so this is not a clean result.' + $ncText)
        }
        else {
            $n = $findings.Count
            $word = 'thing'; if ($n -ne 1) { $word = 'things' }
            $detail = ([string]$n + ' ' + $word + ' worth a look: ' + ((@($findings | ForEach-Object { $_.Title }) -join '; ') + '.')) + $ncText
            $rows += New-HealthRow 'Anything sketchy?' 'Look' $detail
        }
    }

    # Recent crashes (1.9.0: the crash finder when it ran)
    if ($null -ne $S.PSObject.Properties['Crashes'] -and $S.Crashes -and (Get-Command -Name Get-CrashVerdict -ErrorAction SilentlyContinue)) {
        $cv = Get-CrashVerdict $S.Crashes
        $rows += New-HealthRow 'Recent crashes' $cv.Level ((@($cv.Lines)) -join ' ')
    } else {
    # Recent crashes (only if Reliability was collected)
    if ($S.Reliability) {
        $rel = $S.Reliability
        if ($null -eq $rel.UnexpectedShutdowns -and $null -eq $rel.AppCrashes -and $rel.Note) {
            $rows += New-HealthRow 'Recent crashes' 'Unknown' ([string]$rel.Note)
        } else {
            $un = 0; if ($null -ne $rel.UnexpectedShutdowns) { $un = [int]$rel.UnexpectedShutdowns }
            $bg = 0; if ($null -ne $rel.Bugchecks) { $bg = [int]$rel.Bugchecks }
            $ap = 0; if ($null -ne $rel.AppCrashes) { $ap = [int]$rel.AppCrashes }
            $level = 'Good'
            if ($bg -gt 0 -or $un -ge 5) { $level = 'Attention' } elseif ($un -gt 0 -or $ap -ge 8) { $level = 'Look' }
            $days = 14; if ($rel.Days) { $days = [int]$rel.Days }
            $detail = ('Last ' + $days + ' days: ' + (Format-Count $un 'unexpected shutdown') + ', ' + (Format-Count $bg 'crash dump') + ', ' + (Format-Count $ap 'app crash' 'app crashes') + '.')
            if ($level -eq 'Good') { $detail = 'No unexpected shutdowns or crash dumps in the last ' + $days + ' days.' + $(if ($ap -gt 0) { ' ' + (Format-Count $ap 'app crash' 'app crashes') + ' ' + (Select-Plural $ap 'was' 'were') + ' logged, which is not unusual.' } else { '' }) }
            if ($null -eq $rel.UnexpectedShutdowns -or $null -eq $rel.Bugchecks -or $null -eq $rel.AppCrashes) { $detail += ' Part of the event log was not read, so this may be incomplete.' }
            $rows += New-HealthRow 'Recent crashes' $level $detail
        }
    }

    }

    # Problem devices
    if ($S.Devices) {
        $probs = @($S.Devices.Problem)
        if ($S.Devices.Note -match '^Could not' -and $probs.Count -eq 0) {
            $rows += New-HealthRow 'Devices' 'Unknown' ([string]$S.Devices.Note)
        } elseif ($probs.Count -eq 0) {
            $rows += New-HealthRow 'Devices' 'Good' 'No problem devices were reported by Windows.'
        } else {
            # Known-harmless entries (see $global:TK.KnownDevices) do not count as problems.
            $known = @(); $unknown = @()
            foreach ($p in $probs) {
                $kn = [string]$p.KnownNote
                if (-not $kn) { $k = Get-KnownDeviceNote $p; if ($k) { $kn = $k.Note } }
                if ($kn) { $known += $p } else { $unknown += $p }
            }
            if ($unknown.Count -eq 0) {
                $kNames = @($known | ForEach-Object { $_.Name + ' (error ' + $_.ErrorCode + ')' } | Select-Object -First 3)
                $rows += New-HealthRow 'Devices' 'Good' ('No real problem devices. Known harmless: ' + ($kNames -join '; ') + '. It is a known Windows bug and safe to ignore; see the report for details.')
            } else {
                $names = @($unknown | ForEach-Object { $_.Name } | Select-Object -First 5)
                $detail = ((Format-Count $unknown.Count 'device') + ' ' + (Select-Plural $unknown.Count 'shows' 'show') + ' an error in Device Manager: ' + ($names -join '; ') + '.')
                if ($known.Count -eq 1) { $detail += ' 1 more entry is a known harmless one (safe to ignore), explained in the report.' }
                elseif ($known.Count -gt 1) { $detail += (' ' + [string]$known.Count + ' more entries are known harmless ones (safe to ignore), explained in the report.') }
                $rows += New-HealthRow 'Devices' 'Look' $detail
            }
        }
    }
    return $rows
}

# 1.10.0: $Label overrides the plain level word (e.g. "Good (basic check)" for a drive checked without admin).
$global:TK.BasicCheckLabel = 'Good (basic check)'
function Get-LevelText([string]$Level, [string]$Label = '') {
    if ($Label) { return $Label }
    switch ($Level) {
        'Good'      { return 'Good' }
        'Look'      { return 'Worth a look' }
        'Attention' { return 'Needs attention' }
        'NA'        { return 'Not applicable' }
        'Info'      { return 'Info' }
        default     { return 'Not checked' }
    }
}

function Get-LevelBadge([string]$Level, [string]$Label = '') {
    return ('<!raw><span class="st st-' + $Level.ToLower() + '">' + (ConvertTo-HtmlSafeLabel (Get-LevelText $Level $Label)) + '</span>')
}
function ConvertTo-HtmlSafeLabel([string]$T) { return ($T -replace '&', '&amp;' -replace '<', '&lt;' -replace '>', '&gt;') }
# Row label (rows saved before 1.10.0 have no Label).
function Get-RowLabel($R) { if ($R -and $null -ne $R.PSObject.Properties['Label']) { return [string]$R.Label }; return '' }

# =====================================================================
#  Slow-startup report (added in 1.6.0). READ-ONLY.
#  Reads Windows' own boot log, Microsoft-Windows-Diagnostics-Performance/
#  Operational: event 100 = how long a startup took, 101/102/103 = an app,
#  driver or service that Windows flagged as slowing startup down.
#  Shows only the recent startup times and the flagged names. Changes nothing.
# =====================================================================
$global:TK.BootPerfLog = 'Microsoft-Windows-Diagnostics-Performance/Operational'

# Event -> plain object: Id, TimeCreated, Data (name -> value from EventData).
function ConvertFrom-BootPerfEvent($LogEvent) {
    $data = @{}
    if ($null -ne $LogEvent.PSObject.Properties['Data'] -and $LogEvent.Data -is [hashtable]) { $data = $LogEvent.Data }
    else {
        try {
            [xml]$x = $LogEvent.ToXml()
            foreach ($d in @($x.Event.EventData.Data)) { if ($d -and $d.Name) { $data[[string]$d.Name] = [string]$d.'#text' } }
        } catch { }
    }
    return [pscustomobject]@{ Id = [int]$LogEvent.Id; TimeCreated = $LogEvent.TimeCreated; Data = $data }
}

# Returns @{ Status; Message; Events }. Status: OK | NeedsAdmin | Unavailable.
function Get-BootPerfRawEvents([int]$Max = 300) {
    $xp = '*[System[(EventID=100 or EventID=101 or EventID=102 or EventID=103)]]'
    try {
        $ev = @(Get-WinEvent -LogName $global:TK.BootPerfLog -FilterXPath $xp -MaxEvents $Max -ErrorAction Stop)
        return [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @($ev | ForEach-Object { ConvertFrom-BootPerfEvent $_ }) }
    } catch {
        $m = [string]$_.Exception.Message
        $denied = ($_.Exception -is [System.UnauthorizedAccessException]) -or ($m -match 'unauthorized|access is denied|access denied|not have permission|requires elevation')
        if ($denied) { return [pscustomobject]@{ Status = 'NeedsAdmin'; Message = $m; Events = @() } }
        if ($m -match 'No events were found' -or [string]$_.FullyQualifiedErrorId -match 'NoMatchingEventsFound') { return [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @() } }
        return [pscustomobject]@{ Status = 'Unavailable'; Message = (($m -split "`r?`n")[0]); Events = @() }
    }
}

function Get-BootPerfKind([int]$Id) {
    switch ($Id) { 101 { return 'app' } 102 { return 'driver' } 103 { return 'service' } default { return '' } }
}

# Pure: turns plain events into the report. Boots = newest first (max $MaxBoots).
# Flagged = names Windows flagged (101/102/103), newest first, one row per name.
function ConvertTo-BootPerfReport($Events, [int]$MaxBoots = 5, [int]$Days = 30) {
    $boots = @(); $flag = [ordered]@{}
    $since = (Get-Date).AddDays(-$Days)
    foreach ($e in @(@($Events) | Where-Object { $_ } | Sort-Object { [datetime]$_.TimeCreated } -Descending)) {
        $d = $e.Data; if (-not $d) { $d = @{} }
        if ($e.Id -eq 100) {
            $ms = $null
            foreach ($k in @('BootTime')) { if ($d.ContainsKey($k) -and [string]$d[$k] -match '^\d+$') { $ms = [double]$d[$k] } }
            if ($null -eq $ms -and [string]$d['MainPathBootTime'] -match '^\d+$') { $ms = [double]$d['MainPathBootTime'] + $(if ([string]$d['BootPostBootTime'] -match '^\d+$') { [double]$d['BootPostBootTime'] } else { 0 }) }
            if ($null -eq $ms -or $ms -le 0) { continue }
            if ($boots.Count -lt $MaxBoots) { $boots += [pscustomobject]@{ When = [datetime]$e.TimeCreated; Seconds = [int][math]::Round($ms / 1000) } }
        } elseif ($e.Id -ge 101 -and $e.Id -le 103) {
            if ([datetime]$e.TimeCreated -lt $since) { continue }
            $name = ([string]$d['FriendlyName']).Trim()
            if (-not $name) { $name = ([string]$d['Name']).Trim() }
            if (-not $name) { continue }
            $kind = Get-BootPerfKind $e.Id
            $key = ($kind + '|' + $name).ToLowerInvariant()
            if ($flag.Contains($key)) { $flag[$key].Times++ }
            else { $flag[$key] = [pscustomobject]@{ Kind = $kind; Name = $name; Times = 1; LastSeen = [datetime]$e.TimeCreated } }
        }
    }
    return [pscustomobject]@{ Status = 'OK'; Message = ''; Boots = @($boots); Flagged = @($flag.Values); Days = $Days }
}

function Get-BootPerfReport {
    $raw = Get-BootPerfRawEvents
    if ($raw.Status -eq 'NeedsAdmin') {
        return [pscustomobject]@{ Status = 'NeedsAdmin'; Message = 'Windows only lets administrators read its startup log, so this could not be checked. Choose Restart as admin and say Yes to the Windows prompt to see it.'; Boots = @(); Flagged = @(); Days = 30 }
    }
    if ($raw.Status -ne 'OK') {
        return [pscustomobject]@{ Status = 'Unavailable'; Message = ('Windows'' startup log could not be read on this PC. ' + $raw.Message).Trim(); Boots = @(); Flagged = @(); Days = 30 }
    }
    return (ConvertTo-BootPerfReport $raw.Events)
}

function Format-BootWhen($When) {
    try { return ([datetime]$When).ToString('MMM d, h:mm tt', [Globalization.CultureInfo]::InvariantCulture) } catch { return [string]$When }
}

# One line about the startup times, one about the flagged names.
function Get-BootPerfLines($B) {
    if (-not $B) { return @('The startup log was not checked.') }
    if ($B.Status -ne 'OK') { return @([string]$B.Message) }
    $lines = @()
    $boots = @($B.Boots | Where-Object { $_ })
    if ($boots.Count -eq 0) { $lines += 'Windows has no startup times logged yet.' }
    else {
        $parts = @($boots | ForEach-Object { [string]$_.Seconds + ' s (' + (Format-BootWhen $_.When) + ')' })
        $lines += ('Last ' + (Format-Count $boots.Count 'startup') + ', newest first: ' + ($parts -join ', ') + '.')
    }
    $fl = @($B.Flagged | Where-Object { $_ })
    if ($fl.Count -eq 0) { $lines += ('Windows did not flag any app, driver or service as slowing startup in the last ' + $B.Days + ' days.') }
    else {
        $names = @($fl | ForEach-Object { $_.Name + ' (' + $_.Kind + $(if ($_.Times -gt 1) { ', ' + (Format-Count $_.Times 'time') } else { '' }) + ')' })
        $lines += ('Windows flagged ' + (Select-Plural $fl.Count 'this' 'these') + ' as slowing startup in the last ' + $B.Days + ' days: ' + (Complete-Sentence ($names -join ', ')))
    }
    return $lines
}

function Show-BootPerfText {
    Write-Title 'Slow-startup report (read-only)'
    Write-Info 'Reading Windows'' own startup log. Nothing is changed.'
    $b = Get-BootPerfReport
    foreach ($l in @(Get-BootPerfLines $b)) { Write-Info $l }
}

# =====================================================================
#  SSD TRIM and optimize check (added in 1.6.0).
#  Report: fsutil behavior query DisableDeleteNotify (0 = TRIM on) and the
#  state of Windows' own \Microsoft\Windows\Defrag\ scheduled task.
#  Optional (off unless ticked): Optimize-Volume -ReTrim on SSDs ONLY.
#  Hard drives and drives of unknown type are skipped. Never runs defrag.
# =====================================================================
function ConvertFrom-FsutilDeleteNotify([string[]]$Lines) {
    $r = [ordered]@{ Ntfs = $null; Refs = $null; NeedsAdmin = $false }
    foreach ($l in @($Lines)) {
        $s = [string]$l
        if ($s -match 'administrative privileges|administrator|access is denied') { $r.NeedsAdmin = $true; continue }
        if ($s -match '^\s*(NTFS|ReFS)?\s*DisableDeleteNotify\s*=\s*(\d+)') {
            $fs = $matches[1]; $v = $(if ([int]$matches[2] -eq 0) { 'On' } else { 'Off' })
            if ($fs -eq 'ReFS') { $r.Refs = $v } else { $r.Ntfs = $v }
        }
    }
    return [pscustomobject]$r
}

function Invoke-FsutilDeleteNotifyQuery {
    $exe = 'fsutil.exe'
    if ($env:SystemRoot) { $p = Join-Path $env:SystemRoot 'System32\fsutil.exe'; if (Test-Path -LiteralPath $p) { $exe = $p } }
    return @(& $exe behavior query DisableDeleteNotify 2>&1 | ForEach-Object { [string]$_ })
}

# Ready / Disabled / Running / Missing / Unknown for Windows' drive optimization task.
function Get-DefragTaskState {
    try {
        $t = @(Get-ScheduledTask -TaskPath '\Microsoft\Windows\Defrag\' -ErrorAction Stop)
        if ($t.Count -eq 0) { return 'Missing' }
        $main = @($t | Where-Object { [string]$_.TaskName -eq 'ScheduledDefrag' }) | Select-Object -First 1
        if (-not $main) { $main = $t[0] }
        return [string]$main.State
    } catch {
        if ([string]$_.Exception.Message -match 'No MSFT_ScheduledTask objects found|cannot find') { return 'Missing' }
        return 'Unknown'
    }
}

# Fixed volumes with a drive letter and the physical disk type behind them.
function Get-VolumeMediaList {
    $pds = @(Get-PhysicalDisk -ErrorAction Stop)
    $vols = @{}
    try { foreach ($v in @(Get-Volume -ErrorAction Stop)) { if ([string]$v.DriveLetter -match '^[A-Za-z]$') { $vols[([string]$v.DriveLetter).ToUpper()] = $v } } } catch { }
    $out = @()
    foreach ($p in @(Get-Partition -ErrorAction Stop | Where-Object { [string]$_.DriveLetter -match '^[A-Za-z]$' })) {
        $letter = ([string]$p.DriveLetter).ToUpper()
        $pd = @($pds | Where-Object { [string]$_.DeviceId -eq [string]$p.DiskNumber }) | Select-Object -First 1
        $media = 'Unknown'; $bus = ''
        if ($pd) {
            $bus = [string]$pd.BusType
            $m = [string]$pd.MediaType
            if ($m -eq 'SSD' -or $m -eq '4') { $media = 'SSD' }
            elseif ($m -eq 'HDD' -or $m -eq '3') { $media = 'HDD' }
            elseif ($bus -eq 'NVMe' -or $bus -eq '17') { $media = 'SSD' }   # NVMe drives are always flash
        }
        $fs = ''; $dtype = 'Fixed'
        if ($vols.ContainsKey($letter)) { $fs = [string]$vols[$letter].FileSystem; if ($vols[$letter].DriveType) { $dtype = [string]$vols[$letter].DriveType } }
        $out += [pscustomobject]@{ Drive = ($letter + ':'); Letter = $letter; MediaType = $media; BusType = $bus; FileSystem = $fs; DriveType = $dtype }
    }
    return $out
}

# Only SSDs with NTFS or ReFS on a fixed drive. HDDs and unknown types never get here.
function Get-TrimTargets($Volumes) {
    return @(@($Volumes) | Where-Object { $_ -and $_.MediaType -eq 'SSD' -and ([string]$_.DriveType -eq '' -or [string]$_.DriveType -eq 'Fixed') -and ([string]$_.FileSystem -eq '' -or [string]$_.FileSystem -match '^(NTFS|ReFS)$') })
}

function Get-TrimStatus {
    $fs = $null
    try { $fs = ConvertFrom-FsutilDeleteNotify (Invoke-FsutilDeleteNotifyQuery) } catch { }
    $source = 'fsutil'
    if (-not $fs -or ($null -eq $fs.Ntfs -and $null -eq $fs.Refs)) {
        # Fallback that works without admin: the same setting in the registry (missing = 0 = TRIM on).
        $v = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'DisableDeleteNotification'
        $needs = [bool]($fs -and $fs.NeedsAdmin)
        $fs = [pscustomobject]@{ Ntfs = $(if ($null -eq $v -or [int]$v -eq 0) { 'On' } else { 'Off' }); Refs = $null; NeedsAdmin = $needs }
        $source = 'registry'
    }
    $task = Get-DefragTaskState
    $vols = @()
    $volErr = ''
    try { $vols = @(Get-VolumeMediaList) } catch { $volErr = (([string]$_.Exception.Message) -split "`r?`n")[0] }
    return [pscustomobject]@{ Ntfs = $fs.Ntfs; Refs = $fs.Refs; Source = $source; TaskState = $task; Volumes = @($vols); VolumeError = $volErr; Ssds = @(Get-TrimTargets $vols | ForEach-Object { $_.Drive }); Hdds = @(@($vols) | Where-Object { $_.MediaType -eq 'HDD' } | ForEach-Object { $_.Drive }) }
}

function Get-DefragTaskText([string]$State) {
    switch ($State) {
        'Ready'    { return 'Windows'' scheduled drive optimization is on' }
        'Running'  { return 'Windows'' scheduled drive optimization is running now' }
        'Queued'   { return 'Windows'' scheduled drive optimization is on' }
        'Disabled' { return 'Windows'' scheduled drive optimization is turned off' }
        'Missing'  { return 'Windows'' scheduled drive optimization task was not found' }
        default    { return 'Windows'' scheduled drive optimization could not be read' }
    }
}

# Plain-English summary: Level (Good/Look/Info/Unknown), Text, Sub.
function Get-TrimSummary($T) {
    if (-not $T) { return [pscustomobject]@{ Level = 'Unknown'; Text = 'The SSD TRIM check did not run.'; Sub = ''; HasSsd = $false } }
    $ssd = @($T.Ssds | Where-Object { $_ }); $hdd = @($T.Hdds | Where-Object { $_ })
    $bits = @()
    $trim = 'TRIM is ' + $(if ($T.Ntfs -eq 'Off') { 'off' } elseif ($T.Ntfs -eq 'On') { 'on' } else { 'unknown' }) + ' for NTFS drives'
    if ($T.Refs -and @($T.Volumes | Where-Object { $_ -and [string]$_.FileSystem -eq 'ReFS' }).Count -gt 0) { $trim += ' and ' + $T.Refs.ToLower() + ' for ReFS drives' }
    $bits += ($trim + '.')
    $bits += ((Get-DefragTaskText ([string]$T.TaskState)) + '.')
    if ($hdd.Count -gt 0) { $bits += ((Select-Plural $hdd.Count 'Hard drive ' 'Hard drives ') + ($hdd -join ', ') + (Select-Plural $hdd.Count ' is' ' are') + ' left alone.') }
    if ($ssd.Count -eq 0 -and $hdd.Count -eq 0) { $bits += 'Windows did not report which drives are SSDs.' }
    if ($ssd.Count -gt 0) { $bits += (Format-DriveList 'SSD' 'SSDs' $ssd) }   # last, so no full stop after the letter
    $level = 'Good'
    if ($ssd.Count -eq 0) { $level = 'Info' }
    elseif ($T.Ntfs -eq 'Off' -or $T.TaskState -eq 'Disabled') { $level = 'Look' }
    elseif ($T.Ntfs -ne 'On') { $level = 'Unknown' }
    $sub = 'Report only. '
    if ($ssd.Count -gt 0) { $sub += 'Optional: "Optimize SSDs now (TRIM)" in Clean & speed up (off unless you tick it). It runs on SSDs only and never defragments.' }
    else { $sub += 'TRIM only applies to SSDs.' }
    if ($T.Source -eq 'registry') { $sub += ' TRIM setting read from the registry.' }
    return [pscustomobject]@{ Level = $level; Text = ($bits -join ' '); Sub = $sub; HasSsd = ($ssd.Count -gt 0) }
}

# OPTIONAL. Runs Windows' own Optimize-Volume -ReTrim on SSDs only. No defrag, ever.
# Nothing to undo: ReTrim only tells the SSD which blocks are already free.
function Invoke-SsdTrim([switch]$SkipPrompt) {
    Write-Title 'Optimize SSDs now (TRIM)'
    Write-Info 'Runs Windows'' own Optimize-Volume -ReTrim on SSDs only. Hard drives are skipped, and nothing is defragmented.'
    if (-not (Test-IsAdmin)) { Write-Warn 'Optimizing drives needs administrator rights. Choose Restart as admin and say Yes to the Windows prompt.'; return }
    $vols = @()
    try { $vols = @(Get-VolumeMediaList) } catch { Write-Warn ('Could not tell which drives are SSDs, so nothing was run. ' + (([string]$_.Exception.Message) -split "`r?`n")[0]); return }
    $targets = @(Get-TrimTargets $vols)
    foreach ($v in @($vols | Where-Object { $_ -and $_.MediaType -ne 'SSD' })) {
        if ($v.MediaType -eq 'HDD') { Write-Info ($v.Drive + ' is a hard drive, so it was skipped.') }
        else { Write-Info ($v.Drive + ' is not a known SSD, so it was skipped.') }
    }
    if ($targets.Count -eq 0) { Write-Good 'No SSDs to optimize.'; return }
    Write-Info ('SSDs to optimize: ' + (@($targets | ForEach-Object { $_.Drive }) -join ', '))
    if (-not $SkipPrompt -and -not (Read-YesNo ('Run TRIM on ' + (Format-Count $targets.Count 'SSD') + ' now?') $false)) { Write-Info 'Left alone.'; return }
    $done = @()
    foreach ($t in $targets) {
        if ($t.MediaType -ne 'SSD') { continue }   # belt and braces: never a hard drive
        try {
            Optimize-Volume -DriveLetter $t.Letter -ReTrim -ErrorAction Stop | Out-Null
            $done += $t.Drive
            Write-Good ('TRIM finished on ' + $t.Drive)
        } catch { Write-Warn ('TRIM did not run on ' + $t.Drive + ': ' + (([string]$_.Exception.Message) -split "`r?`n")[0]) }
    }
    if ($done.Count -gt 0) { Add-Action 'Drives' ('Ran TRIM (Optimize-Volume -ReTrim) on ' + ($done -join ', ')) 'Nothing to undo: TRIM only tells the SSD which space is already free.' }
}

function Show-TrimText {
    Write-Title 'SSD TRIM and optimize check'
    $s = Get-TrimSummary (Get-TrimStatus)
    Write-Info $s.Text
    Write-Info $s.Sub
    if ($s.HasSsd -and (Read-YesNo 'Optional: optimize SSDs now with TRIM? (SSDs only, no defrag)' $false)) { Invoke-SsdTrim -SkipPrompt }
}

# Health cards for the 1.6.0 checks (used by the window; hashtables like Get-SpaceCards).
function Get-V160HealthCards($S) {
    $cards = @()
    if (-not $S) { return $cards }
    # 1.10.0: the "Boot time trend" card replaces this one when the snapshot has it.
    if ($null -ne $S.PSObject.Properties['BootPerf'] -and $null -eq $S.PSObject.Properties['BootTrend']) {
        $b = $S.BootPerf
        $lv = 'Info'; if (-not $b -or $b.Status -ne 'OK') { $lv = 'Unknown' }
        $cards += @{ Title = 'Slow-startup report'; Level = $lv; Text = ((Get-BootPerfLines $b) -join ' '); Sub = 'Read from Windows'' own startup log. Read-only.'; Buttons = @() }
    }
    if ($null -ne $S.PSObject.Properties['Trim']) {
        $t = Get-TrimSummary $S.Trim
        $btns = @(); if ($t.HasSsd) { $btns += @{ Text = 'Clean & speed up'; Action = 'go-clean'; Kind = 'outline' } }
        $cards += @{ Title = 'SSD TRIM'; Level = $t.Level; Text = $t.Text; Sub = $t.Sub; Buttons = $btns }
    }
    return $cards
}

# =====================================================================
#  1.8.0: page file check (read-only, plain advice only, never changes it)
#  Reads Win32_ComputerSystem (AutomaticManagedPagefile, RAM),
#  Win32_PageFileUsage (what is in use now), Win32_PageFileSetting (fixed
#  sizes) and the free space on each page file's drive.
# =====================================================================
$global:TK.PageFileMinFixedMB  = 4096     # a fixed page file smaller than this is flagged
$global:TK.PageFileLowRamGB    = 8        # at or under this much RAM, a fixed page file should be at least as big as RAM
$global:TK.PageFileDriveFreeGB = 3        # a page file drive with less free space than this (or under 5%) is flagged
$global:TK.PageFileDriveFreePct = 5
$global:TK.PageFilePeakPct     = 90       # peak use at or above this share of the page file is flagged
$global:TK.PageFileAdvice      = 'To change it: Start > type "Adjust the appearance and performance of Windows" > Advanced > Virtual memory > Change. "Automatically manage paging file size for all drives" is the safe choice.'

# Raw reading. Every CIM call is separate so one failure does not hide the rest.
function Get-PageFileInfo {
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
    $usage = @(); $settings = @(); $disks = @()
    try { $usage = @(Get-CimInstance Win32_PageFileUsage -ErrorAction Stop) } catch { }
    try { $settings = @(Get-CimInstance Win32_PageFileSetting -ErrorAction Stop) } catch { }
    try { $disks = @(Get-CimInstance Win32_LogicalDisk -ErrorAction Stop) } catch { }
    return (ConvertTo-PageFileInfo $cs $usage $settings $disks)
}

# Joins the raw CIM rows into one object (pure, so tests can feed it sample rows).
function ConvertTo-PageFileInfo($Cs, $Usage, $Settings, $Disks) {
    $files = @()
    $names = @()
    foreach ($u in @($Usage | Where-Object { $_ })) { $names += [string]$u.Name }
    foreach ($s in @($Settings | Where-Object { $_ })) { if ($names -notcontains [string]$s.Name) { $names += [string]$s.Name } }
    foreach ($n in $names) {
        $u = @($Usage | Where-Object { $_ -and [string]$_.Name -eq $n }) | Select-Object -First 1
        $s = @($Settings | Where-Object { $_ -and [string]$_.Name -eq $n }) | Select-Object -First 1
        $drive = ''
        if ($n -match '^([A-Za-z]:)') { $drive = $matches[1].ToUpper() }
        $dk = @($Disks | Where-Object { $_ -and ([string]$_.DeviceID).ToUpper() -eq $drive }) | Select-Object -First 1
        $init = $null; $max = $null
        if ($s) { $init = [int]$s.InitialSize; $max = [int]$s.MaximumSize }
        $files += [pscustomobject]@{
            Path           = $n
            Drive          = $drive
            InUse          = [bool]$u
            AllocatedMB    = $(if ($u) { [int]$u.AllocatedBaseSize } else { $null })
            CurrentMB      = $(if ($u) { [int]$u.CurrentUsage } else { $null })
            PeakMB         = $(if ($u) { [int]$u.PeakUsage } else { $null })
            InitialMB      = $init
            MaximumMB      = $max
            SystemManaged  = ((-not $s) -or ($init -eq 0 -and $max -eq 0))
            DriveFreeBytes = $(if ($dk) { [double]$dk.FreeSpace } else { $null })
            DriveSizeBytes = $(if ($dk) { [double]$dk.Size } else { $null })
        }
    }
    return [pscustomobject]@{
        Automatic = [bool]$Cs.AutomaticManagedPagefile
        RamBytes  = [double]$Cs.TotalPhysicalMemory
        Files     = @($files)
    }
}

# 1000 MB and up reads in GB ('0.98 GB', never '1,000.0 MB').
function Format-MB([double]$MB) { if ($MB -ge 1000) { return ('{0:N2} GB' -f ($MB / 1024)) }; return (Format-Bytes ($MB * 1MB)) }

# 'C:' -> 'drive C' (no 'C:;' or 'C:.' in sentences). A full path stays as it is.
function Format-DriveName([string]$Drive) { if ($Drive -match '^([A-Za-z]):$') { return ('drive ' + $matches[1].ToUpper()) }; return $Drive }
function Join-AndList($Items) { $a = @($Items | Where-Object { $_ }); if ($a.Count -le 1) { return ($a -join '') }; if ($a.Count -eq 2) { return ($a[0] + ' and ' + $a[1]) }; return ((($a[0..($a.Count - 2)]) -join ', ') + ' and ' + $a[-1]) }

# Plain verdict. Returns Level, Text, Sub and Flags (disabled, too-small, near-full, drive-full).
function Get-PageFileSummary($P) {
    $out = [pscustomobject]@{ Level = 'Unknown'; Text = 'Could not read the page file settings.'; Sub = ''; Flags = @() }
    if (-not $P) { return $out }
    $ramMB = [double]$P.RamBytes / 1MB
    $ramTxt = Format-Bytes ([double]$P.RamBytes)
    $files = @($P.Files | Where-Object { $_ })
    $flags = @(); $lines = @()
    if (-not $P.Automatic -and $files.Count -eq 0) {
        $out.Level = 'Attention'
        $out.Text = ('The page file is turned off. With ' + $ramTxt + ' of memory, games and big apps can crash or close with "out of memory" errors once memory fills up, even if the PC seems fine most of the time. Advice: turn on "Automatically manage paging file size for all drives".')
        $out.Sub = ('Read-only, nothing was changed. ' + $global:TK.PageFileAdvice)
        $out.Flags = @('disabled')
        return $out
    }
    $minFixed = [double]$global:TK.PageFileMinFixedMB
    if ($ramMB -gt 0 -and $ramMB -le ($global:TK.PageFileLowRamGB * 1024) -and $ramMB -gt $minFixed) { $minFixed = [math]::Round($ramMB) }
    foreach ($f in $files) {
        $where = $(if ($f.Drive) { Format-DriveName $f.Drive } else { $f.Path })
        if (-not $P.Automatic -and -not $f.SystemManaged -and $null -ne $f.MaximumMB -and [double]$f.MaximumMB -lt $minFixed) {
            $flags += 'too-small'
            $lines += ('The page file on ' + $where + ' is fixed at ' + (Format-MB $f.MaximumMB) + ', which is small for ' + $ramTxt + ' of memory (the toolkit flags fixed sizes under ' + (Format-MB $minFixed) + '). Games can run out of memory. Advice: let Windows manage the size, or make it at least ' + (Format-MB $minFixed) + '.')
        }
        if ($f.InUse -and [double]$f.AllocatedMB -gt 0 -and [double]$f.PeakMB -ge ([double]$f.AllocatedMB * $global:TK.PageFilePeakPct / 100)) {
            $flags += 'near-full'
            $lines += ('Since the last restart the page file on ' + $where + ' was up to ' + (Format-MB $f.PeakMB) + ' of ' + (Format-MB $f.AllocatedMB) + ' full. Memory ran short at some point; closing background apps or a bigger page file helps.')
        }
        if ($null -ne $f.DriveFreeBytes -and $null -ne $f.DriveSizeBytes -and [double]$f.DriveSizeBytes -gt 0) {
            $freeGB = [double]$f.DriveFreeBytes / 1GB
            $pct = 100.0 * [double]$f.DriveFreeBytes / [double]$f.DriveSizeBytes
            if ($freeGB -lt $global:TK.PageFileDriveFreeGB -or $pct -lt $global:TK.PageFileDriveFreePct) {
                $flags += 'drive-full'
                $lines += ('The page file is on ' + $where + ', which is nearly full (' + (Format-Bytes ([double]$f.DriveFreeBytes)) + ' free). Windows can''t grow the page file when it needs to, which can cause crashes. Advice: free up space on ' + $where + '.')
            }
        }
    }
    $sizes = @()
    foreach ($f in $files) {
        $where = $(if ($f.Drive) { Format-DriveName $f.Drive } else { $f.Path })
        if ($f.InUse) { $sizes += ((Format-MB $f.AllocatedMB) + ' on ' + $where) } else { $sizes += ($(if (@($files | Where-Object { $_.InUse }).Count -gt 0) { 'another set up on ' } else { 'one set up on ' }) + $where + ' (used after a restart)') }
    }
    $how = $(if ($P.Automatic) { 'Windows manages the page file size automatically' } elseif (@($files | Where-Object { -not $_.SystemManaged }).Count -gt 0) { 'The page file has a fixed size' } else { 'Windows manages the page file size' })
    $base = ($how + ': ' + (Join-AndList $sizes) + ', with ' + $ramTxt + ' of memory.')
    $out.Flags = @($flags | Select-Object -Unique)
    if ($out.Flags.Count -eq 0) {
        $out.Level = 'Good'
        $out.Text = ($base + ' That is fine.')
        $out.Sub = 'Read-only, nothing was changed.'
    } else {
        $out.Level = 'Look'
        if ($out.Flags -contains 'too-small' -and $out.Flags -contains 'near-full') { $out.Level = 'Attention' }
        $out.Text = ($base + ' ' + ($lines -join ' '))
        $out.Sub = ('Read-only, nothing was changed. ' + $global:TK.PageFileAdvice)
    }
    return $out
}

function Get-PageFileCard($P) {
    $s = Get-PageFileSummary $P
    $btns = @()
    if ($s.Level -eq 'Look' -or $s.Level -eq 'Attention') { $btns += @{ Text = 'Open Performance Options'; Action = 'open:SystemPropertiesPerformance.exe'; Kind = 'outline' } }
    return @{ Title = 'Page file'; Level = $s.Level; Text = $s.Text; Sub = $s.Sub; Buttons = $btns }
}

function Show-PageFileText {
    Write-Title 'Page file check (read-only)'
    $p = $null
    try { $p = Get-PageFileInfo } catch { Write-Bad ('Could not read the page file settings: ' + (([string]$_.Exception.Message) -split "`r?`n")[0]); return }
    $s = Get-PageFileSummary $p
    Write-Info ('Result: ' + (Get-LevelText $s.Level))
    Write-Info $s.Text
    if ($s.Sub) { Write-Info $s.Sub }
}

# 1.8.0 health cards: page file (from the snapshot), connection check, Windows file repair.
function Get-V180HealthCards($S, [bool]$IsAdmin) {
    $cards = @()
    if ($S -and $null -ne $S.PSObject.Properties['PageFile']) { $cards += (Get-PageFileCard $S.PageFile) }
    $cards += @{ Title = 'Connection'; Level = 'Info'; Text = 'Checks how fast and steady the internet is: pings your router and the internet 20 times each, and times a name lookup. About a minute. Read-only.'; Sub = 'Uses Windows'' own ping. Nothing is changed or sent anywhere except the pings.'; Buttons = @(@{ Text = 'Run connection check'; Action = 'netcheck'; Kind = 'outline' }) }
    $rt = 'Windows can check its own system files for damage and repair them from Microsoft''s copies (DISM, then System File Checker). The repair takes 10 to 30+ minutes, so it is off unless you tick it in Clean & speed up.'
    if ($IsAdmin) {
        $cards += @{ Title = 'Windows system files'; Level = 'Info'; Text = $rt; Sub = 'The quick check is read-only and takes about a minute.'; Buttons = @(@{ Text = 'Quick check (read-only)'; Action = 'repaircheck'; Kind = 'outline' }, @{ Text = 'Repair options'; Action = 'go-clean'; Kind = 'outline' }); NeedsAdmin = $false }
    } else {
        $cards += @{ Title = 'Windows system files'; Level = 'Info'; Text = $rt; Sub = ('Checking and repairing Windows files needs administrator rights. ' + $global:TK.NeedsAdminHow); Buttons = @(); NeedsAdmin = $true }
    }
    return $cards
}

# =====================================================================
#  1.9.0: storage health (read-only). Uses the Get-DriveHealth rows:
#  Get-PhysicalDisk HealthStatus / OperationalStatus / MediaType / BusType
#  and Get-StorageReliabilityCounter (wear, temperature, uncorrected
#  errors). The counters often need admin and are blank on USB and RAID
#  drives: then the drive is "Not checked" with the reason, never Good.
#  "Failing" is only said when Windows itself says the drive is not
#  Healthy, or the wear / error numbers clearly say so.
# =====================================================================
$global:TK.StorageWearAttn   = 90   # wear (% of rated life used) at or above this: clearly worn out
$global:TK.StorageWearLook   = 70   # borderline
$global:TK.StorageErrAttn    = 50   # uncorrected read+write errors at or above this: clearly failing
$global:TK.StorageHotC       = 70   # drive temperature at or above this: running hot (borderline)
$global:TK.StorageBackupTip  = 'Back up your important files now, to be safe.'

function Format-DriveKind($D) {
    $bits = @()
    if ($D.MediaType -and $D.MediaType -notin @('Unknown', 'Unspecified')) { $bits += [string]$D.MediaType }
    if ($D.BusType) { $bits += $(if ($D.BusType -eq 'NVMe') { 'NVMe' } else { [string]$D.BusType }) }
    return ($bits -join ', ')
}

function Test-DriveIsRaid($D) { return ([string]$D.BusType -match '^(RAID|Spaces|iSCSI|Virtual|File Backed Virtual)$') }

# One drive -> Level (Good|Look|Attention|Unknown), Line, Reason, NeedsAdmin, Counted.
function Get-StorageDriveVerdict($D, [bool]$IsAdmin) {
    if ($null -eq $D) { return [pscustomobject]@{ Name = ''; Level = 'Unknown'; Line = ''; Reason = 'No drive data.'; NeedsAdmin = $false; Counted = $false; Why = '' } }
    $name = [string]$D.Name; if (-not $name) { $name = 'A drive' }
    $kind = Format-DriveKind $D
    $label = $name + $(if ($kind) { ' (' + $kind + ')' } else { '' })
    if ([string]$D.BusType -eq 'USB') { $label = $name + ' (USB drive, not counted)' }
    $hs = [string]$D.HealthStatus
    $badOp = @(([string]$D.OperationalStatus) -split ',\s*' | Where-Object { $_ -and $_ -notin @('OK', 'Online') })
    $cs = $null; if ($null -ne $D.PSObject.Properties['CounterStatus']) { $cs = [string]$D.CounterStatus }
    # Older rows (before 1.9.0) have no CounterStatus: counters count as read when any value is there.
    $hasCounters = ($cs -eq 'OK') -or ($null -eq $cs -and ($null -ne $D.WearPct -or $null -ne $D.ReadErrorsUncorrected -or $null -ne $D.WriteErrorsUncorrected -or $null -ne $D.TemperatureC))
    $level = 'Good'; $why = @(); $facts = @(); $reason = ''; $needsAdmin = $false; $basic = $false
    if ($hs -eq 'Unhealthy' -or ($D.Source -eq 'Storage' -and $badOp.Count -gt 0 -and $hs -ne 'Healthy')) {
        $level = 'Attention'; $why += ('Windows reports this drive as failing (' + $hs + $(if ($badOp.Count -gt 0) { ', ' + ($badOp -join ', ') } else { '' }) + ')')
    } elseif ($hs -eq 'Warning') {
        $level = 'Attention'; $why += ('Windows reports a warning for this drive' + $(if ($badOp.Count -gt 0) { ' (' + ($badOp -join ', ') + ')' } else { '' }))
    } elseif ($D.Source -eq 'Storage' -and $badOp.Count -gt 0) {
        $level = 'Look'; $why += ('Windows reports ' + ($badOp -join ', '))
    }
    if ($hasCounters) {
        $errs = [long]0; $errKnown = $false
        if ($null -ne $D.ReadErrorsUncorrected) { $errs += [long]$D.ReadErrorsUncorrected; $errKnown = $true }
        if ($null -ne $D.WriteErrorsUncorrected) { $errs += [long]$D.WriteErrorsUncorrected; $errKnown = $true }
        if ($null -ne $D.WearPct) { $facts += ('wear ' + $D.WearPct + '% of its rated life used') }
        if ($null -ne $D.TemperatureC) { $facts += ([string]$D.TemperatureC + [string][char]176 + 'C') }
        if ($errKnown) { $facts += $(if ($errs -eq 0) { 'no uncorrected errors' } else { (Format-Count ([int][math]::Min($errs, [int]::MaxValue)) 'uncorrected read/write error') }) }
        if ($null -ne $D.WearPct -and [int]$D.WearPct -ge $global:TK.StorageWearAttn) { $level = 'Attention'; $why += ('it has used ' + $D.WearPct + '% of its rated life') }
        elseif ($null -ne $D.WearPct -and [int]$D.WearPct -ge $global:TK.StorageWearLook) { if ($level -eq 'Good') { $level = 'Look' }; $why += ('it has used ' + $D.WearPct + '% of its rated life') }
        if ($errs -ge $global:TK.StorageErrAttn) { $level = 'Attention'; $why += ('it has ' + (Format-Count ([int][math]::Min($errs, [int]::MaxValue)) 'uncorrected read/write error')) }
        elseif ($errs -gt 0) { if ($level -eq 'Good') { $level = 'Look' }; $why += ('it has ' + (Format-Count ([int]$errs) 'uncorrected read/write error')) }
        if ($null -ne $D.TemperatureC -and [int]$D.TemperatureC -ge $global:TK.StorageHotC) { if ($level -eq 'Good') { $level = 'Look' }; $why += ('it is running hot (' + $D.TemperatureC + [string][char]176 + 'C)') }
    } else {
        if ($D.BusType -eq 'USB') { $reason = 'USB drives don''t pass wear and error counters to Windows.' }
        elseif (Test-DriveIsRaid $D) { $reason = 'Drives behind a RAID controller or storage pool don''t pass wear and error counters to Windows.' }
        elseif (-not $IsAdmin) {
            # 1.10.0: without admin, Windows' own drive status (readable without admin) is a basic check.
            $reason = ('Reading wear and error counters needs administrator rights. ' + $global:TK.NeedsAdminHow); $needsAdmin = $true
            if ($level -eq 'Good' -and $hs -eq 'Healthy') { $basic = $true }
        }
        elseif ($cs -eq 'Error' -and $D.CounterError) { $reason = ('Windows could not read the wear and error counters (' + $D.CounterError + ').') }
        else { $reason = 'This drive or its driver doesn''t report wear and error counters.' }
        if ($level -eq 'Good' -and -not $basic) { $level = 'Unknown' }
    }
    if (-not $hs -or $hs -eq 'Unknown') { if ($level -eq 'Good') { $level = 'Unknown' }; if (-not $reason) { $reason = 'Windows did not report a health status for this drive.' } }
    $line = $label + ': '
    if ($hs) { $line += ('Windows says ' + $hs) } else { $line += 'no health status' }
    if ($basic) { $line += ' (basic check)' }
    if ($facts.Count -gt 0) { $line += ('; ' + ($facts -join ', ')) }
    $line += '.'
    if ($level -eq 'Attention') { $line += (' Needs attention: ' + ($why -join '; ') + '.') }
    elseif ($level -eq 'Look') { $line += (' Worth a look: ' + ($why -join '; ') + '.') }
    elseif ($level -eq 'Unknown' -and $reason) { $line += (' Not checked: ' + $reason) }
    if ($needsAdmin -and $level -ne 'Unknown') { $line += ' Wear and error counters: not read (needs admin).' }
    return [pscustomobject]@{ Name = $name; Level = $level; Line = $line; Reason = $reason; NeedsAdmin = $needsAdmin; Counted = ([string]$D.BusType -ne 'USB'); Why = ($why -join '; '); Basic = $basic }
}

# All drives -> Level, Text, Sub, NeedsAdmin, Drives. USB drives are listed but never set the level.
function Get-StorageHealthSummary($Drives, [bool]$IsAdmin, $Disks = $null, [string]$SystemDrive = '') {
    $list = @(@($Drives) | Where-Object { $_ })
    $out = [pscustomobject]@{ Level = 'Unknown'; Text = 'Windows did not report any drives, so drive health was not checked.'; Sub = 'Read-only, nothing was changed.'; NeedsAdmin = $false; Drives = @(); Basic = $false; Label = '' }
    if ($list.Count -eq 0) { return $out }
    $vs = @($list | ForEach-Object { Get-StorageDriveVerdict $_ $IsAdmin })
    $counted = @($vs | Where-Object { $_.Counted })
    $level = 'Unknown'
    if ($counted.Count -gt 0) {
        $lv = @($counted | ForEach-Object { $_.Level })
        if ($lv -contains 'Attention') { $level = 'Attention' } elseif ($lv -contains 'Look') { $level = 'Look' } elseif ($lv -contains 'Unknown') { $level = 'Unknown' } else { $level = 'Good' }
    }
    $lines = @()
    if ($level -eq 'Attention') {
        $bad = @($counted | Where-Object { $_.Level -eq 'Attention' })
        $lines += ($(if ($bad.Count -eq 1) { 'A drive may be failing.' } else { [string]$bad.Count + ' drives may be failing.' }) + ' Back up your files now and plan to replace ' + (Select-Plural $bad.Count 'it' 'them') + '.')
    } elseif ($level -eq 'Look') {
        $lines += ('A drive shows early warning signs. ' + $global:TK.StorageBackupTip)
    } elseif ($level -eq 'Good') {
        $anyBasic = (@($counted | Where-Object { $null -ne $_.PSObject.Properties['Basic'] -and $_.Basic }).Count -gt 0)
        $lines += ($(if ($counted.Count -eq 1) { 'The drive looks healthy' } elseif ($counted.Count -eq 2) { 'Both drives look healthy' } else { 'All ' + $counted.Count + ' drives look healthy' }) + $(if ($anyBasic) { ' (basic check: Windows'' own drive status).' } else { '.' }))
    } elseif ($counted.Count -eq 0) {
        $lines += 'Only USB drives were found, and they don''t report health details.'
    } else {
        $nc = @($counted | Where-Object { $_.Level -eq 'Unknown' })
        $lines += ('Windows reports the drive status, but the wear and error counters could not be read for ' + $(if ($nc.Count -eq 1 -and $counted.Count -eq 1) { 'this drive' } else { (Format-Count $nc.Count 'drive') }) + ', so drive health is not fully checked.')
    }
    foreach ($v in $vs) { $lines += $v.Line }
    $adminExtra = @($counted | Where-Object { $_.NeedsAdmin -and $_.Level -ne 'Unknown' })
    if ($adminExtra.Count -gt 0) { $lines += ('For a full check of wear and errors: ' + $global:TK.NeedsAdminHow) }
    if ($Disks -and $SystemDrive) {
        $sysHdd = @(@($Disks) | Where-Object { $_ -and $_.Drive -eq $SystemDrive -and $_.MediaType -eq 'HDD' }).Count -gt 0
        if ($sysHdd) { if ($level -eq 'Good') { $level = 'Look' }; $lines += 'Windows is on a spinning hard drive (HDD); an SSD is the biggest speed upgrade for this PC.' }
    }
    $out.Level = $level
    # 1.10.0: a Good that rests on a basic check says so on the badge itself, not only in the details.
    $out.Basic = ($level -eq 'Good' -and @($counted | Where-Object { $null -ne $_.PSObject.Properties['Basic'] -and $_.Basic }).Count -gt 0)
    if ($out.Basic) { $out.Label = $global:TK.BasicCheckLabel }
    $out.Text = ($lines -join "`n")
    # The badge is about getting a fuller check; a drive Windows already calls failing doesn't need one.
    $out.NeedsAdmin = ($level -ne 'Attention' -and @($counted | Where-Object { $_.NeedsAdmin }).Count -gt 0)
    $out.Sub = 'From Windows'' own drive status and reliability counters. Read-only, nothing was changed.'
    $out.Drives = $vs
    return $out
}

function Get-StorageCard($S, [bool]$IsAdmin) {
    $adm = $IsAdmin; if ($S -and $null -ne $S.PSObject.Properties['RanAsAdmin']) { $adm = [bool]$S.RanAsAdmin }
    $sm = Get-StorageHealthSummary @($S.DriveHealth) $adm $S.Disks ([string]$S.SystemDrive)
    $btns = @()
    if ($sm.Level -eq 'Attention' -or $sm.Level -eq 'Look') { $btns += @{ Text = 'Open File History (backup)'; Action = 'open:ms-settings:backup'; Kind = 'outline' } }
    return @{ Title = 'Storage health'; Level = $sm.Level; Text = $sm.Text; Sub = $sm.Sub; Buttons = $btns; NeedsAdmin = [bool]$sm.NeedsAdmin; BadgeText = [string]$sm.Label }
}

function Show-StorageHealthText {
    Write-Title 'Storage health (read-only)'
    $isAdmin = $false; try { $isAdmin = Test-IsAdmin } catch { }
    $d = @(Get-DriveHealth)
    $sm = Get-StorageHealthSummary $d $isAdmin
    Write-Info ('Result: ' + (Get-LevelText $sm.Level ([string]$sm.Label)) + $(if ($sm.NeedsAdmin) { $global:TK.NeedsAdminTag } else { '' }))
    foreach ($l in @($sm.Text -split "`n")) { Write-Info $l }
    Write-Info $sm.Sub
}

# 1.9.0 health cards (crash finder card comes from Crashes.ps1).
function Get-V190HealthCards($S, [bool]$IsAdmin) {
    $cards = @()
    if (-not $S) { return $cards }
    if ($null -ne $S.PSObject.Properties['Crashes'] -and (Get-Command -Name Get-CrashCard -ErrorAction SilentlyContinue)) { $cards += (Get-CrashCard $S.Crashes) }
    if ($null -ne $S.PSObject.Properties['DriveHealth']) { $cards += (Get-StorageCard $S $IsAdmin) }
    return $cards
}

# Sample drives (self-test and box tests only; nothing is read).
function New-DriveSample([string]$Name, [string]$Media = 'SSD', [string]$Bus = 'NVMe', [string]$Health = 'Healthy', [string]$Op = 'OK', $Wear = 2, $Temp = 38, $ReadErr = 0, $WriteErr = 0, [string]$Counters = 'OK', [string]$CounterError = '') {
    return [pscustomobject]@{
        Name = $Name; MediaType = $Media; BusType = $Bus; SizeBytes = [double]1TB; HealthStatus = $Health; OperationalStatus = $Op
        WearPct = $Wear; TemperatureC = $Temp; TemperatureMaxC = $null; ReadErrorsUncorrected = $ReadErr; WriteErrorsUncorrected = $WriteErr; PowerOnHours = $(if ($Counters -eq 'OK') { 5200 } else { $null })
        Source = 'Storage'; Note = ''; CounterStatus = $Counters; CounterError = $CounterError
    }
}
function Get-StorageSamples {
    return @(
        @{ Admin = $true;  Drives = @((New-DriveSample 'Samsung SSD 980 PRO 1TB'), (New-DriveSample 'WDC WD20EZAZ' 'HDD' 'SATA' 'Healthy' 'OK' $null 34 0 0)) }
        @{ Admin = $false; Drives = @((New-DriveSample 'Samsung SSD 980 PRO 1TB' 'SSD' 'NVMe' 'Healthy' 'OK' $null $null $null $null 'Denied' 'Access denied'), (New-DriveSample 'SanDisk Cruzer' 'Unspecified' 'USB' 'Healthy' 'OK' $null $null $null $null 'Blank')) }
        @{ Admin = $true;  Drives = @((New-DriveSample 'Crucial MX500 500GB' 'SSD' 'SATA' 'Healthy' 'OK' 78 41 3 0)) }
        @{ Admin = $true;  Drives = @((New-DriveSample 'Seagate ST1000DM010' 'HDD' 'SATA' 'Warning' 'Predictive Failure' $null 45 812 4)) }
        @{ Admin = $true;  Drives = @((New-DriveSample 'Generic SSD 256GB' 'SSD' 'SATA' 'Healthy' 'OK' $null $null $null $null 'Blank')) }
    )
}
