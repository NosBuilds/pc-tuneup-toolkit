# =====================================================================
#  SleepBoot.ps1 - sleep and battery check, boot time trend (1.10.0).
#  READ-ONLY. Nothing here changes a setting; buttons only open
#  Windows' own Device Manager or power settings.
#
#  Sleep and battery:
#    powercfg /lastwake, /waketimers, /devicequery wake_armed (no admin
#    needed), powercfg /requests (needs admin: shown as Needs admin when
#    not elevated). Laptops: powercfg /batteryreport /xml to a temporary
#    file that is read and then deleted. Nothing is written to Reports.
#  Boot time trend:
#    Microsoft-Windows-Diagnostics-Performance/Operational event 100
#    (boot durations, last 30 days) and 101-110 (what slowed startup).
#    The log usually needs admin; unreadable or empty = Not checked.
# =====================================================================
$global:TK.BootTrendDays     = 30
$global:TK.BootSlowSec       = 90     # median boot at or above this: worth a look
$global:TK.BootTrendPct      = 25     # newer boots this much slower than older ones ...
$global:TK.BootTrendMinSec   = 10     # ... and at least this many seconds slower: worth a look
$global:TK.BootTopOffenders  = 5
$global:TK.BatteryWearLook   = 20     # wear (% of design capacity lost) above this: worth a look (same as the Battery row: under 80% left)
$global:TK.BatteryWearAttn   = 40     # above this: needs attention (under 60% left)

# ---------------------------------------------------------------------
#  powercfg (the only part that touches Windows for sleep)
# ---------------------------------------------------------------------
function Get-PowercfgPath {
    if ($env:SystemRoot) { $p = Join-Path $env:SystemRoot 'System32\powercfg.exe'; if (Test-Path -LiteralPath $p) { return $p } }
    return 'powercfg.exe'
}

function Test-PowercfgNeedsAdmin($Lines) {
    return ((@($Lines) -join ' ') -match 'administrator privileges|requires administrator|run as administrator|elevat|access is denied')
}

# 2.1.0: powercfg prints its answers in the Windows language. Each answer is only used when its
# English shape is recognised; anything else is NotRead ("not read"), never a guess such as
# "no wake timers" or "nothing keeps the PC awake".
function Test-PowercfgRecognized([string]$Kind, $Lines) {
    $ls = @(@($Lines) | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
    switch ($Kind) {
        'lastwake'   { return [bool](@($ls | Where-Object { $_ -match '^Wake History Count\s*-\s*\d+' }).Count) }
        'waketimers' { return [bool](@($ls | Where-Object { $_ -match '^Timer set by ' -or $_ -match '^There are no active wake timers in the system\.?$' }).Count) }
        'wakearmed'  {
            # A device list (names come from the drivers) or "NONE". A single all-caps word that is not
            # NONE is most likely "none" in another language, so it is not read.
            if ($ls.Count -eq 1 -and $ls[0] -cmatch '^\p{Lu}+$' -and $ls[0] -cne 'NONE') { return $false }
            return $true
        }
        'requests'   { return (@($ls | Where-Object { $_ -cmatch '^(DISPLAY|SYSTEM|AWAYMODE|EXECUTION|PERFBOOST|ACTIVELOCKSCREEN):$' }).Count -ge 3) }
    }
    return $false
}

function Get-PowercfgStatus([string]$Kind, $Q) {
    if ($Q.Status -ne 'OK') { return $Q.Status }
    if (Test-PowercfgRecognized $Kind $Q.Lines) { return 'OK' }
    return 'NotRead'
}

# -> Status (OK | NeedsAdmin | Error), Lines
function Invoke-PowercfgQuery([string[]]$ArgList) {
    # powercfg writes "needs admin" to stderr; with a caller's 'Stop' preference that would throw instead of being read.
    $ErrorActionPreference = 'Continue'
    try {
        $exe = Get-PowercfgPath
        $lines = @(& $exe @ArgList 2>&1 | ForEach-Object { [string]$_ })
        if (Test-PowercfgNeedsAdmin $lines) { return [pscustomobject]@{ Status = 'NeedsAdmin'; Lines = $lines } }
        return [pscustomobject]@{ Status = 'OK'; Lines = $lines }
    } catch {
        $m = @(((([string]$_.Exception.Message) -split "`r?`n")[0]))
        if (Test-PowercfgNeedsAdmin $m) { return [pscustomobject]@{ Status = 'NeedsAdmin'; Lines = $m } }
        return [pscustomobject]@{ Status = 'Error'; Lines = $m }
    }
}

# ---------------------------------------------------------------------
#  Parsers (pure: tests feed them sample text)
# ---------------------------------------------------------------------
# powercfg /lastwake -> Known, Type, Name, Owner
function ConvertFrom-LastWake($Lines) {
    $r = [ordered]@{ Known = $false; Type = ''; Name = ''; Owner = ''; Path = '' }
    foreach ($l in @($Lines)) {
        $s = ([string]$l).Trim()
        if ($s -match '^Type:\s*(.+)$') { if (-not $r.Type) { $r.Type = $matches[1].Trim(); $r.Known = $true } }
        elseif ($s -match '^Friendly Name:\s*(.*)$') { if (-not $r.Name -and $matches[1].Trim()) { $r.Name = $matches[1].Trim() } }
        elseif ($s -match '^Description:\s*(.*)$') { if (-not $r.Name -and $matches[1].Trim()) { $r.Name = $matches[1].Trim() } }
        elseif ($s -match '^Owner:\s*(.*)$') { if (-not $r.Owner) { $r.Owner = $matches[1].Trim() } }
        elseif ($s -match '^Instance Path:\s*(.*)$') { if (-not $r.Path) { $r.Path = $matches[1].Trim() } }
    }
    return [pscustomobject]$r
}

# powercfg /waketimers -> list of Owner, Reason, When
function ConvertFrom-WakeTimers($Lines) {
    $list = @(); $cur = $null
    foreach ($l in @($Lines)) {
        $s = ([string]$l).Trim()
        if ($s -match '^Timer set by (.+?)(?: expires at (.+?))?\.?$') {
            if ($cur) { $list += [pscustomobject]$cur }
            $cur = [ordered]@{ Owner = $matches[1].Trim(); When = $(if ($matches[2]) { $matches[2].Trim() } else { '' }); Reason = '' }
        } elseif ($cur -and $s -match '^Reason:\s*(.+)$') { $cur.Reason = $matches[1].Trim() }
    }
    if ($cur) { $list += [pscustomobject]$cur }
    return $list
}

# powercfg /devicequery wake_armed -> device names ("NONE" = none)
function ConvertFrom-WakeArmed($Lines) {
    return @(@($Lines) | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -and $_ -ne 'NONE' -and $_ -notmatch '^(-+|The following|Device)$' })
}

# powercfg /requests -> list of Section, Kind, Name, Reason
function ConvertFrom-PowerRequests($Lines) {
    $list = @(); $sec = ''; $last = $null
    foreach ($l in @($Lines)) {
        $s = ([string]$l).Trim()
        if (-not $s) { continue }
        if ($s -match '^([A-Z]+):$') { $sec = $matches[1]; $last = $null; continue }
        if ($s -eq 'None.') { continue }
        if ($s -match '^\[([A-Z]+)\]\s*(.+)$') { $last = [pscustomobject]@{ Section = $sec; Kind = $matches[1]; Name = $matches[2].Trim(); Reason = '' }; $list += $last; continue }
        if ($last -and -not $last.Reason) { $last.Reason = $s }
    }
    return $list
}

# Battery report XML -> list of Name, DesignmWh, FullChargemWh, HealthPct, WearPct, CycleCount
function ConvertFrom-BatteryReportXml([xml]$X) {
    $list = @()
    foreach ($b in @($X.BatteryReport.Batteries.Battery)) {
        if ($null -eq $b) { continue }
        $design = 0.0; $full = 0.0
        [void][double]::TryParse([string]$b.DesignCapacity, [ref]$design)
        [void][double]::TryParse([string]$b.FullChargeCapacity, [ref]$full)
        $pct = $null; $wear = $null
        if ($design -gt 0 -and $full -gt 0) { $pct = [int][math]::Round(($full / $design) * 100, 0); $wear = [int][math]::Max(0, 100 - $pct) }
        $cycles = $null
        if ([string]$b.CycleCount -match '^\d+$' -and [int]$b.CycleCount -gt 0) { $cycles = [int]$b.CycleCount }
        $list += [pscustomobject]@{ Name = ((([string]$b.Manufacturer) + ' ' + ([string]$b.Id)).Trim()); DesignmWh = $design; FullChargemWh = $full; HealthPct = $pct; WearPct = $wear; CycleCount = $cycles }
    }
    return $list
}

# Laptops only. The XML goes to a temporary file that is deleted straight after reading.
function Read-BatteryReport {
    $has = $false
    try { $has = (@(Get-CimInstance -ClassName Win32_Battery -ErrorAction Stop | Where-Object { $_ }).Count -gt 0) } catch { }
    if (-not $has) { return [pscustomobject]@{ Present = $false; Status = 'NoBattery'; Batteries = @(); Note = 'No battery (desktop PC).' } }
    $xmlPath = Join-Path ([IO.Path]::GetTempPath()) ('pctk-battery-' + [guid]::NewGuid().ToString('N') + '.xml')
    try {
        & powercfg /batteryreport /xml /output "$xmlPath" 2>&1 | Out-Null
        if (-not (Test-Path -LiteralPath $xmlPath)) { throw 'powercfg did not create the battery report.' }
        [xml]$x = Get-Content -LiteralPath $xmlPath -Raw
        $list = @(ConvertFrom-BatteryReportXml $x)
        return [pscustomobject]@{ Present = $true; Status = 'OK'; Batteries = $list; Note = 'From Windows'' battery report (read from a temporary file, then deleted).' }
    } catch {
        return [pscustomobject]@{ Present = $true; Status = 'Error'; Batteries = @(); Note = ('The battery report could not be read: ' + ((([string]$_.Exception.Message) -split "`r?`n")[0])) }
    } finally {
        try { if (Test-Path -LiteralPath $xmlPath) { Remove-Item -LiteralPath $xmlPath -Force -ErrorAction SilentlyContinue } } catch { }
    }
}

# ---------------------------------------------------------------------
#  Sleep and battery: reading
# ---------------------------------------------------------------------
function Get-SleepPowerScan([bool]$IsAdmin, $Battery = $null) {
    $lw = Invoke-PowercfgQuery @('/lastwake')
    $wt = Invoke-PowercfgQuery @('/waketimers')
    $wa = Invoke-PowercfgQuery @('/devicequery', 'wake_armed')
    $rq = $null
    if ($IsAdmin) { $rq = Invoke-PowercfgQuery @('/requests') }
    else { $rq = [pscustomobject]@{ Status = 'NeedsAdmin'; Lines = @() } }
    if (-not $Battery) { $Battery = Read-BatteryReport }
    $lw = [pscustomobject]@{ Status = (Get-PowercfgStatus 'lastwake' $lw); Lines = $lw.Lines }
    $wt = [pscustomobject]@{ Status = (Get-PowercfgStatus 'waketimers' $wt); Lines = $wt.Lines }
    $wa = [pscustomobject]@{ Status = (Get-PowercfgStatus 'wakearmed' $wa); Lines = $wa.Lines }
    $rq = [pscustomobject]@{ Status = (Get-PowercfgStatus 'requests' $rq); Lines = $rq.Lines }
    return [pscustomobject]@{
        TakenAt   = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        IsAdmin   = $IsAdmin
        LastWake  = [pscustomobject]@{ Status = $lw.Status; Value = $(if ($lw.Status -eq 'OK') { ConvertFrom-LastWake $lw.Lines } else { $null }); Error = $(if ($lw.Status -ne 'OK') { (@($lw.Lines) -join ' ') } else { '' }) }
        WakeTimers = [pscustomobject]@{ Status = $wt.Status; Items = @($(if ($wt.Status -eq 'OK') { ConvertFrom-WakeTimers $wt.Lines })); Error = $(if ($wt.Status -ne 'OK') { (@($wt.Lines) -join ' ') } else { '' }) }
        WakeArmed = [pscustomobject]@{ Status = $wa.Status; Items = @($(if ($wa.Status -eq 'OK') { ConvertFrom-WakeArmed $wa.Lines })); Error = $(if ($wa.Status -ne 'OK') { (@($wa.Lines) -join ' ') } else { '' }) }
        Requests  = [pscustomobject]@{ Status = $rq.Status; Items = @($(if ($rq.Status -eq 'OK') { ConvertFrom-PowerRequests $rq.Lines })); Error = $(if ($rq.Status -eq 'Error' -or $rq.Status -eq 'NotRead') { (@($rq.Lines) -join ' ') } else { '' }) }
        Battery   = $Battery
    }
}

# ---------------------------------------------------------------------
#  Sleep and battery: plain words
# ---------------------------------------------------------------------
function Get-WakeDeviceKind([string]$Name) {
    if ($Name -match 'mouse|pointing|trackball|touchpad') { return 'mouse' }
    if ($Name -match 'keyboard') { return 'keyboard' }
    # 2.1 b3: game controllers before network, so "Xbox Wireless Controller" is not a network adapter.
    # "HID-compliant system controller" (power/sleep buttons) and other bare "controller" names are not game controllers.
    if ($Name -match 'xbox|gamepad|game ?controller|joystick|dualsense|dualshock|^(sony )?wireless controller$|pro controller') { return 'controller' }
    if ($Name -match 'system controller|consumer control') { return 'other' }
    if ($Name -match 'ethernet|network|gbe|wi-?fi|wireless|lan|802\.11|killer|realtek pcie|intel\(r\) ethernet') { return 'network' }
    if ($Name -match 'usb|hub|host controller|root port') { return 'usb' }
    return 'other'
}

# "[SERVICE] \Device\...\svchost.exe (SystemEventsBroker)" -> "SystemEventsBroker"; "[PROCESS] \...\app.exe" -> "app.exe"
function Format-WakeOwner([string]$Owner) {
    $o = ($Owner -replace '^\[[A-Z]+\]\s*', '').Trim()
    if ($o -match '\(([^)]+)\)$') { return $matches[1] }
    if ($o -match '([^\\]+)$') { return $matches[1] }
    return $o
}

function Get-WakeTimerText($Timer) {
    $what = ''
    if ([string]$Timer.Reason -match "'(?:NT TASK)?\\?(.+?)'") { $what = $matches[1] }
    if ($what -match 'UpdateOrchestrator|WindowsUpdate|UpdateAssistant') { $what = 'Windows Update' }
    elseif ($what -match 'Maintenance') { $what = 'Windows maintenance' }
    if (-not $what) { $what = Format-WakeOwner ([string]$Timer.Owner) }
    $txt = $what
    if ($Timer.When) { $txt += (' (' + $Timer.When + ')') }
    return $txt
}

function Get-PowercfgWhy([string]$Status, [string]$It) {
    if ($Status -eq 'NeedsAdmin') { return 'needs admin' }
    if ($Status -eq 'NotRead') { return $global:TK.NotReadLanguage }
    return ('powercfg could not read ' + $It)
}

function Get-SleepPowerVerdict($Scan) {
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Lines = @('The sleep and battery check did not run.'); Text = 'The sleep and battery check did not run.'; Sub = ''; NeedsAdmin = $false; HasWakeDevices = $false } }
    $lines = @(); $level = 'Info'; $notRead = 0
    # Last wake-up
    if ($Scan.LastWake.Status -eq 'OK' -and $Scan.LastWake.Value) {
        $v = $Scan.LastWake.Value
        if (-not $v.Known) { $lines += 'Last wake-up: Windows did not record a source (usually the power button or a fresh start).' }
        elseif ($v.Type -match 'Device') {
            $nm = $(if ($v.Name) { $v.Name } else { 'a device' })
            $k = Get-WakeDeviceKind $nm
            $lines += ('Last wake-up: ' + $nm + $(if ($k -eq 'mouse') { ' (your mouse)' } elseif ($k -eq 'keyboard') { ' (your keyboard)' } elseif ($k -eq 'network') { ' (the network adapter)' } else { '' }) + '.')
        } elseif ($v.Type -match 'Timer') {
            $lines += ('Last wake-up: a wake timer' + $(if ($v.Owner) { ' set by ' + (Format-WakeOwner $v.Owner) } else { '' }) + '. The PC woke itself on a schedule.')
        } else { $lines += ('Last wake-up: ' + $v.Type + $(if ($v.Name) { ' (' + $v.Name + ')' } else { '' }) + '.') }
    } else { $notRead++; $lines += ('Last wake-up: not read (' + (Get-PowercfgWhy $Scan.LastWake.Status 'it') + ').') }
    # Wake timers
    if ($Scan.WakeTimers.Status -eq 'OK') {
        $ti = @($Scan.WakeTimers.Items)
        if ($ti.Count -eq 0) { $lines += 'Wake timers: none are set, so nothing is scheduled to wake the PC.' }
        else { $lines += ((Format-Count $ti.Count 'wake timer') + ' ' + (Select-Plural $ti.Count 'is' 'are') + ' set: ' + ((@($ti | Select-Object -First 4 | ForEach-Object { Get-WakeTimerText $_ })) -join '; ') + '. These can wake the PC from sleep on a schedule.') }
    } elseif ($Scan.WakeTimers.Status -eq 'NeedsAdmin') { $lines += 'Wake timers: not checked (needs admin).' }
    else { $notRead++; $lines += ('Wake timers: not read (' + (Get-PowercfgWhy $Scan.WakeTimers.Status 'them') + ').') }
    # Devices that can wake the PC
    $dev = @()
    if ($Scan.WakeArmed.Status -eq 'OK') {
        $dev = @($Scan.WakeArmed.Items)
        if ($dev.Count -eq 0) { $lines += 'No devices are allowed to wake the PC.' }
        else {
            $lines += ((Format-Count $dev.Count 'device') + ' can wake the PC: ' + ((@($dev | Select-Object -First 6)) -join ', ') + $(if ($dev.Count -gt 6) { ', and ' + ($dev.Count - 6) + ' more' } else { '' }) + '.')
            $kinds = @($dev | ForEach-Object { Get-WakeDeviceKind $_ })
            if ($kinds -contains 'mouse') { $lines += 'Your mouse can wake the PC, so a small bump of the desk can wake it from sleep. To stop that: Device Manager > Mice and other pointing devices > your mouse > Power Management > untick "Allow this device to wake the computer".' }
            if ($kinds -contains 'network') { $lines += 'Your network adapter can wake the PC (wake-on-LAN). If it wakes up by itself, untick the same option on the adapter in Device Manager (Network adapters).' }
        }
    } elseif ($Scan.WakeArmed.Status -eq 'NeedsAdmin') { $lines += 'Devices that can wake the PC: not checked (needs admin).' }
    else { $notRead++; $lines += ('Devices that can wake the PC: not read (' + (Get-PowercfgWhy $Scan.WakeArmed.Status 'them') + ').') }
    # What keeps it awake right now
    $needsAdmin = $false
    if ($Scan.Requests.Status -eq 'OK') {
        $rq = @($Scan.Requests.Items)
        if ($rq.Count -eq 0) { $lines += 'Nothing is keeping the PC awake right now.' }
        else { $lines += ('Keeping the PC awake right now: ' + ((@($rq | Select-Object -First 4 | ForEach-Object { ($_.Name -replace '\s*\([A-Z]+\\[^)]*\)$', '') + $(if ($_.Reason) { ' (' + $_.Reason.TrimEnd('.') + ')' } else { '' }) })) -join '; ') + '. While these run, the PC will not go to sleep on its own.') }
    } elseif ($Scan.Requests.Status -eq 'NeedsAdmin') {
        $needsAdmin = $true
        $lines += ('What keeps the PC awake right now: not checked, it needs administrator rights. ' + $global:TK.NeedsAdminHow)
    } else { $lines += ('What keeps the PC awake right now: not read (' + (Get-PowercfgWhy $Scan.Requests.Status 'it') + ').') }
    # Battery
    $b = $Scan.Battery
    if (-not $b -or -not $b.Present) { $lines += 'No battery (desktop PC), so there is no battery to check.' }
    elseif (@($b.Batteries).Count -eq 0) { $lines += ('Battery: not checked. ' + [string]$b.Note) }
    else {
        foreach ($bt in @($b.Batteries)) {
            if ($null -eq $bt.HealthPct) { $lines += 'Battery: Windows did not report its capacity.'; continue }
            $wear = $(if ($null -ne $bt.PSObject.Properties['WearPct'] -and $null -ne $bt.WearPct) { [int]$bt.WearPct } else { [int][math]::Max(0, 100 - [int]$bt.HealthPct) })
            $t = ('Battery: holds ' + $bt.HealthPct + '% of its original charge (' + $wear + '% wear)')
            if ($null -ne $bt.CycleCount) { $t += (', ' + (Format-Count ([int]$bt.CycleCount) 'charge cycle')) }
            if ($wear -gt $global:TK.BatteryWearAttn) { $level = 'Attention'; $t += '. It is well worn; expect much shorter battery life, and plan a replacement.' }
            elseif ($wear -gt $global:TK.BatteryWearLook) { if ($level -ne 'Attention') { $level = 'Look' }; $t += '. It is wearing; battery life will be shorter than when new.' }
            else { $t += '.' }
            $lines += $t
        }
    }
    if (@($Scan.LastWake.Status, $Scan.WakeTimers.Status, $Scan.WakeArmed.Status) -contains 'NeedsAdmin') { $needsAdmin = $true }
    if ($notRead -ge 3) { $level = 'Unknown' }
    $short = @($lines | Where-Object { $_ -notmatch '^Your (mouse|network adapter) can wake' })
    $tips = @($lines | Where-Object { $_ -match '^Your (mouse|network adapter) can wake' })
    $text = (@($short) + @($tips | ForEach-Object { ($_ -split '\. To stop that|\. If it wakes')[0] + '.' })) -join "`n"
    $sub = 'From Windows'' own powercfg reports. Read-only, nothing was changed.'
    return [pscustomobject]@{ Level = $level; Lines = @($lines); Text = $text; Sub = $sub; NeedsAdmin = $needsAdmin; HasWakeDevices = ($dev.Count -gt 0) }
}

function Get-SleepPowerCard($Scan) {
    $v = Get-SleepPowerVerdict $Scan
    $btns = @()
    if ($v.HasWakeDevices) { $btns += @{ Text = 'Open Device Manager'; Action = 'open:devmgmt.msc'; Kind = 'outline' } }
    $btns += @{ Text = 'Open power settings'; Action = 'open:ms-settings:powersleep'; Kind = 'outline' }
    return @{ Title = 'Sleep and battery'; Level = $v.Level; Text = $v.Text; Sub = $v.Sub; Buttons = $btns; NeedsAdmin = [bool]$v.NeedsAdmin; Lines = $v.Lines }
}

function Show-SleepPowerText {
    Write-Title 'Sleep and battery (read-only)'
    Write-Info 'Reading Windows'' own powercfg reports. Nothing is changed.'
    $adm = $false; try { $adm = [bool](Test-IsAdmin) } catch { }
    $v = Get-SleepPowerVerdict (Get-SleepPowerScan $adm)
    Write-Host ''
    Write-Info ('Result: ' + (Get-LevelText $v.Level) + $(if ($v.NeedsAdmin) { $global:TK.NeedsAdminTag } else { '' }))
    foreach ($l in @($v.Lines)) { Write-Info $l }
    Write-Info $v.Sub
}

# ---------------------------------------------------------------------
#  Boot time trend: reading
# ---------------------------------------------------------------------
function Get-BootTrendKind([int]$Id) {
    switch ($Id) {
        101 { return 'app' } 102 { return 'driver' } 103 { return 'service' } 104 { return 'startup cache' }
        105 { return 'font loading' } 106 { return 'background optimization' } 107 { return 'computer policy' }
        108 { return 'user policy' } 109 { return 'device' } 110 { return 'session start' } default { return '' }
    }
}

# -> Status (OK | NeedsAdmin | Error), Message, Events (Id, TimeCreated, Data)
function Read-BootTrendEvents([int]$Days = $global:TK.BootTrendDays) {
    try {
        # 1.10.0: -LogName + XPath, not -FilterHashtable. Found on a real PC: without admin, -FilterHashtable on this
        # log says "No events were found" (looks like an empty log), while -LogName correctly reports access denied.
        $ms = [int64]$Days * 86400000
        $xp = '*[System[(EventID>=100 and EventID<=110) and TimeCreated[timediff(@SystemTime) <= ' + $ms + ']]]'
        $ev = @(Get-WinEvent -LogName $global:TK.BootPerfLog -FilterXPath $xp -MaxEvents 2000 -ErrorAction Stop)
        return [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @($ev | ForEach-Object { ConvertFrom-BootPerfEvent $_ }) }
    } catch {
        $m = [string]$_.Exception.Message
        if ($m -match 'No events were found' -or [string]$_.FullyQualifiedErrorId -match 'NoMatchingEventsFound') { return [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @() } }
        $denied = ($_.Exception -is [System.UnauthorizedAccessException]) -or ($m -match 'unauthorized|access is denied|access denied|not have permission|requires elevation')
        if ($denied) { return [pscustomobject]@{ Status = 'NeedsAdmin'; Message = $m; Events = @() } }
        return [pscustomobject]@{ Status = 'Error'; Message = (($m -split "`r?`n")[0]); Events = @() }
    }
}

function Get-FastStartupState {
    try {
        $v = (Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -ErrorAction Stop).HiberbootEnabled
        if ([int]$v -eq 1) { return 'On' } else { return 'Off' }
    } catch { return 'Unknown' }
}

function Get-BootTrendScan {
    $r = Read-BootTrendEvents
    return [pscustomobject]@{ Days = $global:TK.BootTrendDays; Status = $r.Status; Message = $r.Message; Events = @($r.Events); FastStartup = (Get-FastStartupState); TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') }
}

# ---------------------------------------------------------------------
#  Boot time trend: maths and plain words (pure)
# ---------------------------------------------------------------------
function Get-Median($Values) {
    $v = @(@($Values) | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ } | Sort-Object)
    if ($v.Count -eq 0) { return $null }
    $m = [int][math]::Floor($v.Count / 2)
    if ($v.Count % 2 -eq 1) { return $v[$m] }
    return (($v[$m - 1] + $v[$m]) / 2)
}

function Get-DataMs($D, [string]$Key) {
    if ($D -and $D.ContainsKey($Key) -and [string]$D[$Key] -match '^\d+$') { return [double]$D[$Key] }
    return $null
}

# 2.0.0 fail-safe: the field names below were never checked against a real PC's log (it needs admin).
# If an event does not carry them, the card says Not checked instead of showing wrong numbers.
$global:TK.BootMaxPlausibleSec = 3600
function Get-BootFieldProblem($Events) {
    $bad100 = 0; $bad10x = 0; $n100 = 0; $n10x = 0; $implausible = 0
    foreach ($e in @(@($Events) | Where-Object { $_ })) {
        $d = $e.Data; if (-not $d) { $d = @{} }
        $id = [int]$e.Id
        if ($id -eq 100) {
            $n100++
            $ms = Get-DataMs $d 'BootTime'
            if ($null -eq $ms) { $ms = Get-DataMs $d 'MainPathBootTime' }
            if ($null -eq $ms) { $bad100++ } elseif ($ms / 1000 -gt $global:TK.BootMaxPlausibleSec) { $implausible++ }
        } elseif ($id -ge 101 -and $id -le 110) {
            $n10x++
            $hasName = ($d.ContainsKey('FriendlyName') -or $d.ContainsKey('Name'))
            $hasTime = (($null -ne (Get-DataMs $d 'DegradationTime')) -or ($null -ne (Get-DataMs $d 'TotalTime')))
            if (-not $hasName -or -not $hasTime) { $bad10x++ }
        }
    }
    $p = @()
    if ($bad100 -gt 0) { $p += ((Format-Count $bad100 'startup event') + ' (100) without BootTime or MainPathBootTime') }
    if ($implausible -gt 0) { $p += ((Format-Count $implausible 'startup time') + ' over ' + $global:TK.BootMaxPlausibleSec + ' s, which cannot be right') }
    if ($bad10x -gt 0) { $p += ((Format-Count $bad10x 'slow-item event') + ' (101 to 110) without Name/FriendlyName and DegradationTime/TotalTime') }
    return ($p -join '; ')
}

function ConvertTo-BootTrend($Scan) {
    $boots = @(); $off = [ordered]@{}
    foreach ($e in @(@($Scan.Events) | Where-Object { $_ } | Sort-Object { [datetime]$_.TimeCreated })) {
        $d = $e.Data; if (-not $d) { $d = @{} }
        if ([int]$e.Id -eq 100) {
            $ms = Get-DataMs $d 'BootTime'
            if ($null -eq $ms) { $mp = Get-DataMs $d 'MainPathBootTime'; if ($null -ne $mp) { $pb = Get-DataMs $d 'BootPostBootTime'; $ms = $mp + $(if ($null -ne $pb) { $pb } else { 0 }) } }
            if ($null -eq $ms -or $ms -le 0) { continue }
            $afterUpd = ([string]$d['BootIsRebootAfterInstall'] -match '^(1|true)$')
            $boots += [pscustomobject]@{ When = [datetime]$e.TimeCreated; Seconds = [math]::Round($ms / 1000, 1); AfterUpdate = $afterUpd }
        } elseif ([int]$e.Id -ge 101 -and [int]$e.Id -le 110) {
            $name = ([string]$d['FriendlyName']).Trim(); if (-not $name) { $name = ([string]$d['Name']).Trim() }
            $kind = Get-BootTrendKind ([int]$e.Id)
            if (-not $name) { $name = $kind }
            $delay = Get-DataMs $d 'DegradationTime'; if ($null -eq $delay) { $delay = Get-DataMs $d 'TotalTime' }
            $key = ($kind + '|' + $name).ToLowerInvariant()
            if (-not $off.Contains($key)) { $off[$key] = [pscustomobject]@{ Kind = $kind; Name = $name; Times = 0; DelayMs = 0.0; MaxMs = 0.0; Last = $null } }
            $o = $off[$key]; $o.Times++
            if ($null -ne $delay) { $o.DelayMs += $delay; if ($delay -gt $o.MaxMs) { $o.MaxMs = $delay } }
            if ($null -eq $o.Last -or [datetime]$e.TimeCreated -gt [datetime]$o.Last) { $o.Last = [datetime]$e.TimeCreated }
        }
    }
    $secs = @($boots | ForEach-Object { $_.Seconds })
    $median = Get-Median $secs
    $latest = $(if ($boots.Count -gt 0) { $boots[$boots.Count - 1] } else { $null })
    $trend = 'unknown'; $older = $null; $newer = $null
    if ($boots.Count -ge 4) {
        $half = [int][math]::Floor($boots.Count / 2)
        $older = Get-Median @($secs[0..($half - 1)])
        $newer = Get-Median @($secs[($boots.Count - $half)..($boots.Count - 1)])
        $diff = $newer - $older
        if ($older -gt 0 -and $diff -ge $global:TK.BootTrendMinSec -and ($diff / $older * 100) -ge $global:TK.BootTrendPct) { $trend = 'slower' }
        elseif ($older -gt 0 -and (-$diff) -ge $global:TK.BootTrendMinSec -and ((-$diff) / $older * 100) -ge $global:TK.BootTrendPct) { $trend = 'faster' }
        else { $trend = 'steady' }
    }
    $top = @($off.Values | Sort-Object @{ Expression = { $_.DelayMs }; Descending = $true }, @{ Expression = { $_.Times }; Descending = $true }, @{ Expression = { $_.Name }; Descending = $false } | Select-Object -First $global:TK.BootTopOffenders)
    return [pscustomobject]@{ Boots = @($boots); Median = $median; Latest = $latest; Trend = $trend; OlderMedian = $older; NewerMedian = $newer; Offenders = $top; OffenderCount = @($off.Values).Count; FieldProblem = (Get-BootFieldProblem $Scan.Events) }
}

function Format-Sec($S) {
    if ($null -eq $S) { return '?' }
    $v = [double]$S
    if ($v -ge 100) { return ([string][int][math]::Round($v) + ' s') }
    return (([math]::Round($v, 1)).ToString('0.#', [Globalization.CultureInfo]::InvariantCulture) + ' s')
}

function Get-BootTrendVerdict($Scan) {
    $days = $global:TK.BootTrendDays; if ($Scan -and $Scan.Days) { $days = [int]$Scan.Days }
    $sub = ('Read from Windows'' own startup log (Diagnostics-Performance), last ' + $days + ' days. Read-only, nothing was changed.')
    $fsNote = ''
    if ($Scan -and $Scan.FastStartup -eq 'On') { $fsNote = 'Fast Startup is on: a normal shut down and power on is partly a resume from hibernation, so those starts are quicker and may not be logged the same way as restarts. Compare restarts with restarts.' }
    elseif ($Scan -and $Scan.FastStartup -eq 'Unknown') { $fsNote = 'Fast Startup boots (a shut down then power on) can be quicker than restarts and may be logged differently, so the times can jump around.' }
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Text = 'The boot time check did not run.'; Lines = @(); Sub = $sub; NeedsAdmin = $false; Trend = $null } }
    if ($Scan.Status -eq 'NeedsAdmin') {
        $t = ('Not checked: Windows only lets administrators read its startup log. ' + $global:TK.NeedsAdminHow)
        return [pscustomobject]@{ Level = 'Unknown'; Text = $t; Lines = @($t); Sub = $sub; NeedsAdmin = $true; Trend = $null }
    }
    if ($Scan.Status -ne 'OK') {
        $t = ('Not checked: Windows'' startup log could not be read' + $(if ($Scan.Message) { ' (' + $Scan.Message + ')' } else { '' }) + '.')
        return [pscustomobject]@{ Level = 'Unknown'; Text = $t; Lines = @($t); Sub = $sub; NeedsAdmin = $false; Trend = $null }
    }
    $tr = ConvertTo-BootTrend $Scan
    if ($tr.FieldProblem) {
        $t = ('Not checked: Windows'' startup log did not have the fields this toolkit expects (' + $tr.FieldProblem + '), so no times are shown rather than wrong ones.')
        return [pscustomobject]@{ Level = 'Unknown'; Text = $t; Lines = @($t); Sub = $sub; NeedsAdmin = $false; Trend = $null }
    }
    if (@($tr.Boots).Count -eq 0) {
        $t = ('Not checked: Windows logged no startup times in the last ' + $days + ' days' + $(if ($Scan.FastStartup -eq 'On') { ' (with Fast Startup on, only restarts may be logged)' } else { '' }) + '.')
        return [pscustomobject]@{ Level = 'Unknown'; Text = $t; Lines = @($t); Sub = $sub; NeedsAdmin = $false; Trend = $tr }
    }
    $level = 'Good'; $lines = @()
    $n = @($tr.Boots).Count
    $head = ('Latest startup: ' + (Format-Sec $tr.Latest.Seconds) + ' (' + (Format-BootWhen $tr.Latest.When) + $(if ($tr.Latest.AfterUpdate) { ', after updates' } else { '' }) + '). Typical (median of ' + (Format-Count $n 'startup') + '): ' + (Format-Sec $tr.Median) + '.')
    $lines += $head
    switch ($tr.Trend) {
        'slower' { $level = 'Look'; $lines += ('Trend: getting slower. Recent startups take about ' + (Format-Sec $tr.NewerMedian) + ', up from about ' + (Format-Sec $tr.OlderMedian) + '. A new startup app, driver or update is the usual reason.') }
        'faster' { $lines += ('Trend: getting faster. Recent startups take about ' + (Format-Sec $tr.NewerMedian) + ', down from about ' + (Format-Sec $tr.OlderMedian) + '.') }
        'steady' { $lines += ('Trend: steady (about ' + (Format-Sec $tr.NewerMedian) + ' recently, ' + (Format-Sec $tr.OlderMedian) + ' before).') }
        default  { $lines += 'Trend: not enough startups yet to tell (needs at least 4).' }
    }
    if ($null -ne $tr.Median -and $tr.Median -ge $global:TK.BootSlowSec) { $level = 'Look'; $lines += ('Startups are slow: ' + (Format-Sec $tr.Median) + ' is typical, where ' + $global:TK.BootSlowSec + ' s or less is normal for most PCs. Fewer startup apps usually helps the most.') }
    $offs = @($tr.Offenders)
    if ($offs.Count -eq 0) { $lines += ('Windows did not flag anything as slowing startup in the last ' + $days + ' days.') }
    else {
        $parts = @($offs | ForEach-Object { $_.Name + ' (' + $_.Kind + ', +' + (Format-Sec ($_.DelayMs / 1000)) + $(if ($_.Times -gt 1) { ' over ' + (Format-Count $_.Times 'startup') } else { '' }) + ')' })
        $lines += ('Slowing startup the most: ' + ($parts -join ', ') + '.')
    }
    if ($fsNote) { $lines += $fsNote }
    return [pscustomobject]@{ Level = $level; Text = ($lines -join "`n"); Lines = @($lines); Sub = $sub; NeedsAdmin = $false; Trend = $tr }
}

function Get-BootTrendCard($Scan) {
    $v = Get-BootTrendVerdict $Scan
    $btns = @()
    if ($v.Level -eq 'Look') { $btns += @{ Text = 'Review startup apps'; Action = 'review-startup'; Kind = 'outline' } }
    return @{ Title = 'Boot time trend'; Level = $v.Level; Text = $v.Text; Sub = $v.Sub; Buttons = $btns; NeedsAdmin = [bool]$v.NeedsAdmin }
}

function Show-BootTrendText {
    Write-Title 'Boot time trend (read-only)'
    Write-Info 'Reading Windows'' own startup log. Nothing is changed.'
    $v = Get-BootTrendVerdict (Get-BootTrendScan)
    Write-Host ''
    Write-Info ('Result: ' + (Get-LevelText $v.Level) + $(if ($v.NeedsAdmin) { $global:TK.NeedsAdminTag } else { '' }))
    foreach ($l in @($v.Lines)) { Write-Info $l }
    Write-Info $v.Sub
}

# 1.10.0 health cards.
function Get-V1100HealthCards($S) {
    $cards = @()
    if (-not $S) { return $cards }
    if ($null -ne $S.PSObject.Properties['SleepPower']) { $cards += (Get-SleepPowerCard $S.SleepPower) }
    if ($null -ne $S.PSObject.Properties['BootTrend']) { $cards += (Get-BootTrendCard $S.BootTrend) }
    return $cards
}

# ---------------------------------------------------------------------
#  Sample data (self-test and box tests only; nothing is read)
# ---------------------------------------------------------------------
function New-SleepPowerSample([string]$Kind) {
    $lw = [pscustomobject]@{ Status = 'OK'; Value = (ConvertFrom-LastWake @('Wake History Count - 1', 'Wake History [0]', '  Wake Source Count - 1', '  Wake Source [0]', '    Type: Device', '    Instance Path: HID\VID_046D&PID_C08B&MI_00\7&1A2B', '    Friendly Name: HID-compliant mouse', '    Description: HID-compliant mouse', '    Manufacturer: Logitech')); Error = '' }
    $wt = [pscustomobject]@{ Status = 'OK'; Items = @(); Error = '' }
    $wa = [pscustomobject]@{ Status = 'OK'; Items = @(ConvertFrom-WakeArmed @('HID Keyboard Device', 'HID-compliant mouse', 'Realtek PCIe GbE Family Controller')); Error = '' }
    $rq = [pscustomobject]@{ Status = 'NeedsAdmin'; Items = @(); Error = '' }
    $bat = [pscustomobject]@{ Present = $false; Status = 'NoBattery'; Batteries = @(); Note = 'No battery (desktop PC).' }
    if ($Kind -eq 'laptop') {
        $lw = [pscustomobject]@{ Status = 'OK'; Value = (ConvertFrom-LastWake @('Wake History Count - 1', 'Wake History [0]', '  Wake Source Count - 1', '  Wake Source [0]', '    Type: Wake Timer', '    Owner: [SERVICE] \Device\HarddiskVolume3\Windows\System32\svchost.exe (SystemEventsBroker)')); Error = '' }
        $wt = [pscustomobject]@{ Status = 'OK'; Items = @(ConvertFrom-WakeTimers @('Timer set by [SERVICE] \Device\HarddiskVolume3\Windows\System32\svchost.exe (SystemEventsBroker) expires at 5:33:07 AM on 11/19/2026.', '  Reason: Windows will execute ''NT TASK\Microsoft\Windows\UpdateOrchestrator\Reboot'' scheduled task that requested waking the computer.')); Error = '' }
        $wa = [pscustomobject]@{ Status = 'OK'; Items = @(); Error = '' }
        $rq = [pscustomobject]@{ Status = 'OK'; Items = @(ConvertFrom-PowerRequests @('DISPLAY:', 'None.', '', 'SYSTEM:', '[DRIVER] Realtek High Definition Audio (HDAUDIO\FUNC_01&VEN_10EC)', 'An audio stream is currently in use.', '', 'AWAYMODE:', 'None.')); Error = '' }
        [xml]$bx = '<BatteryReport><Batteries><Battery><Id>DELL 7FHHV</Id><Manufacturer>SMP</Manufacturer><DesignCapacity>56000</DesignCapacity><FullChargeCapacity>41440</FullChargeCapacity><CycleCount>312</CycleCount></Battery></Batteries></BatteryReport>'
        $bat = [pscustomobject]@{ Present = $true; Status = 'OK'; Batteries = @(ConvertFrom-BatteryReportXml $bx); Note = '' }
    }
    return [pscustomobject]@{ TakenAt = ''; IsAdmin = ($Kind -eq 'laptop'); LastWake = $lw; WakeTimers = $wt; WakeArmed = $wa; Requests = $rq; Battery = $bat }
}

function New-BootEvent([int]$Id, [datetime]$When, [hashtable]$Data) { return [pscustomobject]@{ Id = $Id; TimeCreated = $When; Data = $Data } }

function New-BootTrendSample([string]$Kind) {
    $now = Get-Date
    if ($Kind -eq 'admin') { return [pscustomobject]@{ Days = 30; Status = 'NeedsAdmin'; Message = 'Attempted to perform an unauthorized operation.'; Events = @(); FastStartup = 'On'; TakenAt = '' } }
    if ($Kind -eq 'empty') { return [pscustomobject]@{ Days = 30; Status = 'OK'; Message = ''; Events = @(); FastStartup = 'On'; TakenAt = '' } }
    if ($Kind -eq 'badfields') { return [pscustomobject]@{ Days = 30; Status = 'OK'; Message = ''; Events = @((New-BootEvent 100 $now.AddDays(-2) @{ BootDuration = '31000' }), (New-BootEvent 100 $now.AddDays(-1) @{ BootDuration = '29000' })); FastStartup = 'Off'; TakenAt = '' } }
    $secs = @(31, 29, 33, 30, 34, 32)
    if ($Kind -eq 'slower') { $secs = @(30, 32, 31, 58, 61, 64) }
    $ev = @(); $i = 0
    foreach ($s in $secs) { $ev += (New-BootEvent 100 $now.AddDays(-25 + ($i * 4)) @{ BootTime = [string]($s * 1000); MainPathBootTime = [string](($s - 10) * 1000); BootPostBootTime = '10000'; BootIsRebootAfterInstall = 'false' }); $i++ }
    if ($Kind -eq 'slower') {
        $ev += (New-BootEvent 101 $now.AddDays(-9) @{ Name = 'SteamService.exe'; FriendlyName = 'Steam Client Service'; TotalTime = '9100'; DegradationTime = '8200' })
        $ev += (New-BootEvent 101 $now.AddDays(-5) @{ Name = 'SteamService.exe'; FriendlyName = 'Steam Client Service'; TotalTime = '8800'; DegradationTime = '7900' })
        $ev += (New-BootEvent 102 $now.AddDays(-1) @{ Name = 'iCUEDevicePluginHost.sys'; FriendlyName = 'Corsair iCUE driver'; TotalTime = '4300'; DegradationTime = '4100' })
        $ev += (New-BootEvent 103 $now.AddDays(-1) @{ Name = 'Spooler'; FriendlyName = 'Print Spooler'; TotalTime = '2100'; DegradationTime = '1800' })
    }
    return [pscustomobject]@{ Days = 30; Status = 'OK'; Message = ''; Events = $ev; FastStartup = 'Off'; TakenAt = '' }
}
