# =====================================================================
#  SystemSafety.ps1 - 2.0.0 checks. Built-in Windows tools only.
#    - Fast Startup: state for everyone (read-only); optional "turn off"
#      (admin, unticked) with exact undo of HiberbootEnabled.
#    - Controlled Folder Access: recent blocked apps (read-only, never
#      changes the setting).
#    - Dirty volume check: dirty flag from Win32_Volume (fsutil only as
#      an English-only fallback), volume health (MSFT_Volume) and NTFS
#      errors from the System log (anyone); optional Repair-Volume -Scan (admin,
#      unticked, scan only: never -SpotFix, -OfflineScanAndFix or chkdsk).
#    - Restore points: System Protection, latest restore point and space
#      (admin); optional "turn on" (admin, unticked, about 5% cap) with
#      exact undo.
# =====================================================================
$global:TK.FastStartupKey  = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power'
$global:TK.FastStartupName = 'HiberbootEnabled'
$global:TK.CfaLog          = 'Microsoft-Windows-Windows Defender/Operational'
$global:TK.CfaDays         = 30
$global:TK.CfaUri          = 'windowsdefender://ransomwareprotection/'
$global:TK.NtfsDays        = 30
$global:TK.RestorePctCap   = 5
$global:TK.RestoreOldDays  = 30
$global:TK.SrPolicyKey     = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\SystemRestore'

# Registry value kind as text ('DWord', 'String', ...), or '' when the value is not there.
function Get-RegValueKindText([string]$PsPath, [string]$Name) {
    $sub = ''
    try {
        $base = Get-RegBaseKey $PsPath ([ref]$sub)
        $key = $base.OpenSubKey($sub, $false)
        if ($null -eq $key) { return '' }
        try {
            if (@($key.GetValueNames()) -notcontains $Name) { return '' }
            return [string]$key.GetValueKind($Name)
        } finally { $key.Close() }
    } catch { return '' }
}

function Get-SafeErrorLine($Err) { return ((([string]$Err.Exception.Message) -split "`r?`n")[0]) }
function Test-DeniedText([string]$M) { return ($M -match 'unauthorized|access is denied|access was denied|access denied|not have permission|requires elevation|administrative privileges|administrator') }

# =====================================================================
#  Fast Startup
# =====================================================================
# State: On | Off | NotSet | OffNoHibernation | Unknown
function Get-FastStartupInfo {
    $kind = Get-RegValueKindText $global:TK.FastStartupKey $global:TK.FastStartupName
    $raw = $null
    if ($kind) { $raw = Get-RegValue $global:TK.FastStartupKey $global:TK.FastStartupName }
    $hib = $null
    try { $hib = [bool](Get-HibernationInfo).Enabled } catch { }
    $state = 'Unknown'
    if ($hib -eq $false) { $state = 'OffNoHibernation' }
    elseif (-not $kind) { $state = 'NotSet' }
    elseif ($kind -ne 'DWord') { $state = 'Unknown' }
    elseif ([int]$raw -eq 0) { $state = 'Off' }
    else { $state = 'On' }
    return [pscustomobject]@{ State = $state; Value = $raw; Kind = $kind; HibernationOn = $hib }
}

# True when the optional "turn off Fast Startup" has something to do.
function Test-FastStartupCanTurnOff($Info) { return ($Info -and ($Info.State -eq 'On' -or $Info.State -eq 'NotSet')) }

function Get-FastStartupVerdict($Info) {
    $sub = 'Read from the registry (HiberbootEnabled). Read-only, nothing was changed.'
    if (-not $Info) { return [pscustomobject]@{ Level = 'Unknown'; Text = 'The Fast Startup check did not run.'; Sub = $sub; CanTurnOff = $false } }
    $opt = ' Optional: "Turn off Fast Startup" in Clean & speed up (off unless you tick it, needs admin, can be undone).'
    switch ($Info.State) {
        'On' { $t = 'Fast Startup is on: Shut down saves part of Windows to disk so the next start is quicker, so it is not a full restart. If drivers or updates act up after a shut down, use Restart, which always starts fresh.' + $opt }
        'NotSet' { $t = 'Fast Startup has no setting stored, so Windows uses its default (usually on). Restart always starts fresh.' + $opt }
        'Off' { $t = 'Fast Startup is off: every Shut down is a full shut down.' }
        'OffNoHibernation' { $t = 'Fast Startup is already off, because hibernation is off (Fast Startup needs hibernation).' }
        default { $t = 'Not checked: the Fast Startup setting could not be read (unexpected value type ' + $(if ($Info.Kind) { $Info.Kind } else { 'unknown' }) + ').' }
    }
    $lv = $(if ($Info.State -eq 'Unknown') { 'Unknown' } else { 'Info' })
    return [pscustomobject]@{ Level = $lv; Text = $t; Sub = $sub; CanTurnOff = (Test-FastStartupCanTurnOff $Info) }
}

function Get-FastStartupCard($Info) {
    $v = Get-FastStartupVerdict $Info
    $btns = @()
    if ($v.CanTurnOff) { $btns += @{ Text = 'Clean & speed up'; Action = 'go-clean'; Kind = 'outline' } }
    return @{ Title = 'Fast Startup'; Level = $v.Level; Text = $v.Text; Sub = $v.Sub; Buttons = $btns; NeedsAdmin = $false }
}

# Optional: HiberbootEnabled = 0. Undo puts back the exact old value, or removes it if it was not there.
# Returns 'done', 'already', 'needs-admin', 'cancelled' or 'failed'.
function Set-FastStartupOff([switch]$SkipPrompt) {
    Write-Title 'Optional: turn off Fast Startup'
    Write-Info 'Sets HiberbootEnabled to 0, so every Shut down is a full shut down. Hibernation itself stays as it is. Undo puts back the exact old value.'
    $i = Get-FastStartupInfo
    if ($i.State -eq 'OffNoHibernation') { Write-Good 'Fast Startup is already off, because hibernation is off. Nothing to change.'; return 'already' }
    if ($i.State -eq 'Off') { Write-Good 'Fast Startup is already off. Nothing to change.'; return 'already' }
    if ($i.State -eq 'Unknown') { Write-Warn ('The Fast Startup setting has an unexpected type (' + $i.Kind + '), so it was left alone.'); return 'failed' }
    if (-not (Test-IsAdmin)) { Write-Warn ('Turning off Fast Startup needs administrator rights, so it was skipped. ' + $global:TK.NeedsAdminHow); return 'needs-admin' }
    if (-not $SkipPrompt -and -not (Read-YesNo 'Turn off Fast Startup?' $false)) { Write-Info 'Left alone.'; return 'cancelled' }
    if (-not (Assert-SafetyNet)) { return 'cancelled' }
    $present = [bool]$i.Kind
    $e = [pscustomobject]@{ Type = 'FastStartup'; Label = 'Fast Startup off (HiberbootEnabled)'; Key = $global:TK.FastStartupKey; ValueName = $global:TK.FastStartupName; OriginalPresent = $present; OriginalValue = $(if ($present) { [int]$i.Value } else { $null }); NewValue = 0 }
    try { Add-UndoEntry $e } catch { Write-Bad ('Could not save the undo record, so Fast Startup was left as is. ' + $_.Exception.Message); return 'failed' }
    try {
        Set-RegValue $global:TK.FastStartupKey $global:TK.FastStartupName 0 'DWord'
        if ([int](Get-RegValue $global:TK.FastStartupKey $global:TK.FastStartupName) -ne 0) { throw 'Windows did not keep the new value.' }
    } catch {
        try { Restore-FastStartup $e } catch { }
        Remove-UndoEntryById $e.Id
        Write-Bad ('Fast Startup was not changed: ' + (Get-SafeErrorLine $_))
        return 'failed'
    }
    Add-Action 'Optional tweak' ('Turned off Fast Startup (HiberbootEnabled was ' + $(if ($present) { [string]$i.Value } else { 'not set' }) + ')') 'Undo option in this toolkit (puts back the exact old value), or Control Panel > Power Options > Choose what the power buttons do > Turn on fast startup'
    Write-Good 'Fast Startup is off. The next Shut down is a full shut down.'
    return 'done'
}

function Restore-FastStartup($E) {
    if (-not $E.OriginalPresent) { Remove-RegValue ([string]$E.Key) ([string]$E.ValueName) }
    else { Set-RegValue ([string]$E.Key) ([string]$E.ValueName) ([int]$E.OriginalValue) 'DWord' }
}

function Show-FastStartupText {
    Write-Title 'Fast Startup'
    $i = Get-FastStartupInfo
    $v = Get-FastStartupVerdict $i
    Write-Info ('Result: ' + (Get-LevelText $v.Level))
    Write-Info $v.Text
    if ($v.CanTurnOff -and (Read-YesNo 'Optional: turn off Fast Startup now? (needs admin, can be undone)' $false)) { [void](Set-FastStartupOff -SkipPrompt) }
}

# =====================================================================
#  Controlled Folder Access (ransomware protection) - read-only
# =====================================================================
# Mode: 0 off, 1 on (block), 2 audit, 3 block disk changes only, 4 audit disk changes only.
function Read-CfaSetting {
    if (-not (Get-Command -Name Get-MpPreference -ErrorAction SilentlyContinue)) { return [pscustomobject]@{ Status = 'Unavailable'; Mode = $null; Message = 'Microsoft Defender''s settings are not available on this PC.' } }
    try {
        $p = Get-MpPreference -ErrorAction Stop
        $m = $p.EnableControlledFolderAccess
        if ($null -eq $m) { return [pscustomobject]@{ Status = 'Unavailable'; Mode = $null; Message = 'Windows did not report the setting.' } }
        return [pscustomobject]@{ Status = 'OK'; Mode = [int]$m; Message = '' }
    } catch { return [pscustomobject]@{ Status = 'Error'; Mode = $null; Message = (Get-SafeErrorLine $_) } }
}

# Event 1123 = an app was blocked from changing a protected folder. Fields: "Process Name", "Path".
function Read-CfaBlockEvents([int]$Days = $global:TK.CfaDays) {
    $ms = [int64]$Days * 86400000
    $xp = '*[System[(EventID=1123) and TimeCreated[timediff(@SystemTime) <= ' + $ms + ']]]'
    try {
        $ev = @(Get-WinEvent -LogName $global:TK.CfaLog -FilterXPath $xp -MaxEvents 500 -ErrorAction Stop)
        $rows = @()
        foreach ($e in $ev) {
            $d = @{}
            try { [xml]$x = $e.ToXml(); foreach ($n in @($x.Event.EventData.Data)) { if ($n -and $n.Name) { $d[[string]$n.Name] = [string]$n.'#text' } } } catch { }
            $rows += [pscustomobject]@{ Time = $e.TimeCreated; Process = [string]$d['Process Name']; Path = [string]$d['Path'] }
        }
        return [pscustomobject]@{ Status = 'OK'; Message = ''; Events = $rows }
    } catch {
        $m = [string]$_.Exception.Message
        if ($m -match 'No events were found' -or [string]$_.FullyQualifiedErrorId -match 'NoMatchingEventsFound') { return [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @() } }
        if (($_.Exception -is [System.UnauthorizedAccessException]) -or (Test-DeniedText $m)) { return [pscustomobject]@{ Status = 'NeedsAdmin'; Message = $m; Events = @() } }
        if ($m -match 'There is not an event log|could not be found') { return [pscustomobject]@{ Status = 'NoLog'; Message = $m; Events = @() } }
        return [pscustomobject]@{ Status = 'Error'; Message = (($m -split "`r?`n")[0]); Events = @() }
    }
}

function Get-CfaScan { return [pscustomobject]@{ Setting = (Read-CfaSetting); Blocks = (Read-CfaBlockEvents); Days = $global:TK.CfaDays; TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') } }

function Get-CfaModeText($Mode) {
    switch ([int]$Mode) { 1 { return 'on' } 2 { return 'in audit mode (it only logs, nothing is blocked)' } 3 { return 'on for disk changes only' } 4 { return 'in audit mode for disk changes only' } default { return 'off' } }
}

function Get-LeafName([string]$P) { if (-not $P) { return '' }; $i = $P.LastIndexOf('\'); if ($i -ge 0) { return $P.Substring($i + 1) }; return $P }
function Get-ParentPath([string]$P) { if (-not $P) { return '' }; $i = $P.LastIndexOf('\'); if ($i -gt 0) { return $P.Substring(0, $i) }; return '' }

# Groups blocks by app: Name, Process, Times, Last, Folders.
function Group-CfaBlocks($Events) {
    $g = [ordered]@{}
    foreach ($e in @(@($Events) | Where-Object { $_ } | Sort-Object { $_.Time } -Descending)) {
        $k = ([string]$e.Process).ToLowerInvariant(); if (-not $k) { $k = '?' }
        if (-not $g.Contains($k)) { $g[$k] = [pscustomobject]@{ Name = $(if ($e.Process) { Get-LeafName $e.Process } else { 'an app the log did not name' }); Process = [string]$e.Process; Times = 0; Last = $e.Time; Folders = @() } }
        $o = $g[$k]; $o.Times++
        $f = Get-ParentPath ([string]$e.Path)
        if ($f -and $o.Folders -notcontains $f) { $o.Folders += $f }
    }
    return @($g.Values | Sort-Object @{ Expression = { $_.Times }; Descending = $true }, @{ Expression = { $_.Name }; Descending = $false })
}

function Get-CfaVerdict($Scan) {
    $sub = ('Read from Microsoft Defender''s settings and its log (event 1123), last ' + $global:TK.CfaDays + ' days. The toolkit never changes Controlled Folder Access.')
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Text = 'The Controlled Folder Access check did not run.'; Lines = @('The Controlled Folder Access check did not run.'); Sub = $sub; Show = $false; NeedsAdmin = $false; Apps = @() } }
    $s = $Scan.Setting; $b = $Scan.Blocks
    $on = ($s.Status -eq 'OK' -and [int]$s.Mode -ne 0)
    $ev = @(); if ($b -and $b.Status -eq 'OK') { $ev = @($b.Events) }
    $apps = @(Group-CfaBlocks $ev)
    if (-not $on -and $ev.Count -eq 0) {
        if ($s.Status -eq 'OK') { $t = 'Controlled Folder Access (ransomware protection) is off, so it is not blocking any apps.' }
        elseif ($b -and $b.Status -eq 'OK') { $t = ('Controlled Folder Access: the setting could not be read (' + $s.Message + '), and no blocked apps were logged in the last ' + $global:TK.CfaDays + ' days.') }
        else { $t = 'Controlled Folder Access: the setting and its log could not be read, so this was not checked.' }
        return [pscustomobject]@{ Level = 'Info'; Text = $t; Lines = @($t); Sub = ''; Show = $false; NeedsAdmin = $false; Apps = @() }
    }
    $lines = @()
    $mode = $(if ($s.Status -eq 'OK') { Get-CfaModeText $s.Mode } else { 'unknown (the setting could not be read)' })
    $lines += ('Controlled Folder Access (ransomware protection) is ' + $mode + '.')
    if ($b.Status -eq 'NeedsAdmin') {
        $lines += ('Blocked apps: not read, Windows only lets administrators read this log. ' + $global:TK.NeedsAdminHow)
        return [pscustomobject]@{ Level = 'Unknown'; Text = ($lines -join "`n"); Lines = $lines; Sub = $sub; Show = $true; NeedsAdmin = $true; Apps = @() }
    }
    if ($b.Status -ne 'OK') {
        $lines += ('Blocked apps: not read (' + $(if ($b.Message) { $b.Message } else { 'the log could not be read' }) + ').')
        return [pscustomobject]@{ Level = 'Unknown'; Text = ($lines -join "`n"); Lines = $lines; Sub = $sub; Show = $true; NeedsAdmin = $false; Apps = @() }
    }
    if ($apps.Count -eq 0) {
        $lines += ('Nothing was blocked in the last ' + $global:TK.CfaDays + ' days.')
        return [pscustomobject]@{ Level = 'Good'; Text = ($lines -join "`n"); Lines = $lines; Sub = $sub; Show = $true; NeedsAdmin = $false; Apps = @() }
    }
    $lines += ('It blocked ' + (Format-Count $apps.Count 'app') + ' from changing protected folders in the last ' + $global:TK.CfaDays + ' days (' + (Format-Count $ev.Count 'time') + ' in all):')
    foreach ($a in @($apps | Select-Object -First 8)) {
        $fl = @($a.Folders | Select-Object -First 3)
        $lines += ('- ' + $a.Name + ': blocked ' + (Format-Count $a.Times 'time') + ', last ' + ([datetime]$a.Last).ToString('MMM d', [Globalization.CultureInfo]::InvariantCulture) + $(if ($fl.Count) { ', in ' + ($fl -join ', ') + $(if (@($a.Folders).Count -gt 3) { ' and more' } else { '' }) } else { '' }) + $(if ($a.Process) { ' (' + $a.Process + ')' } else { '' }))
    }
    if ($apps.Count -gt 8) { $lines += ('...and ' + (Format-Count ($apps.Count - 8) 'more app') + '.') }
    $lines += 'If one of these is an app you trust (for example a game saving to Documents), allow it in Windows Security > Virus & threat protection > Ransomware protection > Allow an app through Controlled folder access. Only allow apps you know.'
    return [pscustomobject]@{ Level = 'Look'; Text = ($lines -join "`n"); Lines = $lines; Sub = $sub; Show = $true; NeedsAdmin = $false; Apps = $apps }
}

function Get-CfaCard($Scan) {
    $v = Get-CfaVerdict $Scan
    $btns = @()
    if ($v.Show) { $btns += @{ Text = 'Open Ransomware protection'; Action = ('open:' + $global:TK.CfaUri); Kind = 'outline' } }
    return @{ Title = 'Controlled Folder Access'; Level = $v.Level; Text = $v.Text; Sub = $v.Sub; Buttons = $btns; NeedsAdmin = [bool]$v.NeedsAdmin }
}

function Show-CfaText {
    Write-Title 'Controlled Folder Access blocks (read-only)'
    $v = Get-CfaVerdict (Get-CfaScan)
    Write-Info ('Result: ' + (Get-LevelText $v.Level) + $(if ($v.NeedsAdmin) { $global:TK.NeedsAdminTag } else { '' }))
    foreach ($l in @($v.Lines)) { Write-Info $l }
    if ($v.Sub) { Write-Info $v.Sub }
    if ($v.Show -and (Read-YesNo 'Open Windows Security (Ransomware protection)?' $false)) { try { Start-Process $global:TK.CfaUri } catch { Write-Warn 'Windows could not open it.' } }
}

# =====================================================================
#  Dirty volume check
# =====================================================================
function Get-FixedDriveLetters {
    $out = @()
    try { foreach ($d in @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop)) { if ($d.DeviceID) { $out += [pscustomobject]@{ Drive = [string]$d.DeviceID; FileSystem = [string]$d.FileSystem; SizeBytes = [double]$d.Size } } } } catch { }
    return $out
}

# Runs the built-in fsutil. Kept in one place so tests can stand in for it.
function Invoke-Fsutil([string[]]$Arguments) {
    $out = @(); $code = 1
    try { $out = @(& fsutil.exe @Arguments 2>&1 | ForEach-Object { [string]$_ }); $code = $LASTEXITCODE; if ($null -eq $code) { $code = 0 } } catch { $out += $_.Exception.Message; $code = 1 }
    return [pscustomobject]@{ ExitCode = [int]$code; Output = ($out -join ' ').Trim() }
}

# Fallback only (when Windows' own volume data had no answer). fsutil's exit code only says
# whether the query worked (0) or not (for example 1 = access denied); it does not say dirty or
# clean. So: a failed query is NeedsAdmin (not admin) or NotRead; a worked query is read only when
# it is exactly the English 'Volume - C: is NOT Dirty' / 'Volume - C: is Dirty'. Any other wording
# (another Windows language) is NotRead - shown as a plain "not read" line, never an error.
function ConvertFrom-FsutilDirty([string]$Text, [int]$ExitCode, [bool]$IsAdmin = $true) {
    if ($ExitCode -ne 0) { return $(if ($IsAdmin) { 'NotRead' } else { 'NeedsAdmin' }) }
    $t = ([string]$Text).Trim()
    if ($t -cmatch '^Volume - [A-Za-z]: is NOT Dirty$') { return 'Clean' }
    if ($t -cmatch '^Volume - [A-Za-z]: is Dirty$') { return 'Dirty' }
    return 'NotRead'
}

# Language-neutral dirty bit: Win32_Volume.DirtyBitSet (True/False). Windows only fills it in for
# administrators on the system drive (a test PC, standard user: empty for C:), so empty = not known.
function Read-VolumeDirtyBits {
    $map = @{}
    try {
        foreach ($v in @(Get-CimInstance Win32_Volume -Filter 'DriveType=3' -ErrorAction Stop)) {
            $l = [string]$v.DriveLetter
            if ($l -and $null -ne $v.DirtyBitSet) { $map[$l.ToUpperInvariant()] = [bool]$v.DirtyBitSet }
        }
    } catch { }
    return $map
}

# Language-neutral volume health from Windows' storage service (MSFT_Volume.HealthStatus, a number;
# readable without admin). 0 = Healthy. Anything else means Windows wants a scan or repair.
function Read-VolumeHealth {
    $map = @{}
    try {
        foreach ($v in @(Get-CimInstance -Namespace 'root/Microsoft/Windows/Storage' -ClassName MSFT_Volume -ErrorAction Stop)) {
            $l = [string]$v.DriveLetter
            if ($l -and $l.Trim([char]0) -and $null -ne $v.HealthStatus) { $map[($l.Trim([char]0).ToUpperInvariant() + ':')] = [int]$v.HealthStatus }
        }
    } catch { }
    return $map
}

# NTFS problems in the System log (readable without admin): event 55 (file system structure is
# corrupt) and event 98 at warning/error level (the volume needs a repair). Event 98 is also
# logged as plain information ("volume is healthy") at every start; those are not counted.
function Read-NtfsProblemEvents([int]$Days = $global:TK.NtfsDays) {
    $ms = [int64]$Days * 86400000
    $xp = '*[System[(EventID=55 or EventID=98) and (Level=1 or Level=2 or Level=3) and TimeCreated[timediff(@SystemTime) <= ' + $ms + ']]]'
    try {
        $ev = @(Get-WinEvent -LogName 'System' -FilterXPath $xp -MaxEvents 500 -ErrorAction Stop | Where-Object { [string]$_.ProviderName -match 'Ntfs' })
        return [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @($ev | ForEach-Object { [pscustomobject]@{ Id = [int]$_.Id; Time = $_.TimeCreated; Level = [int]$_.Level } }) }
    } catch {
        $m = [string]$_.Exception.Message
        if ($m -match 'No events were found' -or [string]$_.FullyQualifiedErrorId -match 'NoMatchingEventsFound') { return [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @() } }
        if (($_.Exception -is [System.UnauthorizedAccessException]) -or (Test-DeniedText $m)) { return [pscustomobject]@{ Status = 'NeedsAdmin'; Message = $m; Events = @() } }
        return [pscustomobject]@{ Status = 'Error'; Message = (($m -split "`r?`n")[0]); Events = @() }
    }
}

function Get-DirtyVolumeScan([bool]$IsAdmin) {
    $drives = @()
    $bits = Read-VolumeDirtyBits
    $health = Read-VolumeHealth
    foreach ($d in @(Get-FixedDriveLetters)) {
        $st = 'NeedsAdmin'; $msg = ''; $src = ''
        $key = $d.Drive.ToUpperInvariant()
        if ($bits.ContainsKey($key)) { $st = $(if ($bits[$key]) { 'Dirty' } else { 'Clean' }); $src = 'Win32_Volume' }
        elseif ($IsAdmin) {
            $r = Invoke-Fsutil @('dirty', 'query', $d.Drive)
            $st = ConvertFrom-FsutilDirty $r.Output $r.ExitCode $true
            $src = 'fsutil'
            if ($st -eq 'NotRead') { $msg = $(if ($r.ExitCode -ne 0) { 'fsutil could not read it, exit code ' + $r.ExitCode } else { $global:TK.NotReadLanguage }) }
        }
        $h = $(if ($health.ContainsKey($key)) { [int]$health[$key] } else { $null })
        $drives += [pscustomobject]@{ Drive = $d.Drive; FileSystem = $d.FileSystem; State = $st; Message = $msg; Source = $src; Health = $h }
    }
    return [pscustomobject]@{ IsAdmin = $IsAdmin; Drives = $drives; Ntfs = (Read-NtfsProblemEvents); Days = $global:TK.NtfsDays; TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') }
}

function Get-DirtyVolumeVerdict($Scan) {
    $sub = ('From Windows'' own volume status (the dirty flag needs admin), volume health and NTFS errors in the System log (last ' + $global:TK.NtfsDays + ' days). Read-only, nothing was changed.')
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Text = 'The disk check did not run.'; Lines = @('The disk check did not run.'); Sub = $sub; NeedsAdmin = $false; Label = '' } }
    $lines = @(); $level = 'Good'; $label = ''; $needsAdmin = $false
    $drv = @($Scan.Drives)
    $dirty = @($drv | Where-Object { $_.State -eq 'Dirty' } | ForEach-Object { $_.Drive })
    $clean = @($drv | Where-Object { $_.State -eq 'Clean' } | ForEach-Object { $_.Drive })
    $na = @($drv | Where-Object { $_.State -eq 'NeedsAdmin' })
    $err = @($drv | Where-Object { $_.State -eq 'NotRead' -or $_.State -eq 'Error' })
    $sick = @($drv | Where-Object { $null -ne $_.PSObject.Properties['Health'] -and $null -ne $_.Health -and [int]$_.Health -ne 0 })
    $well = @($drv | Where-Object { $null -ne $_.PSObject.Properties['Health'] -and $null -ne $_.Health -and [int]$_.Health -eq 0 } | ForEach-Object { $_.Drive })
    if ($dirty.Count -gt 0) {
        $level = 'Attention'
        $lines += ('Windows has marked ' + ($dirty -join ' and ') + ' "dirty": the file system needs a check, which Windows runs at the next restart. Back up important files first, then restart and let it finish.')
    }
    if ($clean.Count -gt 0) { $lines += ((Format-DriveList 'Not marked dirty' 'Not marked dirty' $clean) + '.') }
    if ($na.Count -gt 0) { $needsAdmin = $true; $lines += ('Dirty flag: not read for ' + (@($na | ForEach-Object { $_.Drive }) -join ', ') + ' (needs admin). ' + $global:TK.NeedsAdminHow) }
    foreach ($e in $err) { $lines += ('Dirty flag for ' + $e.Drive + ': not read' + $(if ($e.Message) { ' (' + $e.Message + ')' } else { '' }) + '.') }
    foreach ($s in $sick) {
        if ($level -eq 'Good') { $level = 'Look' }
        $lines += ('Windows'' volume health for ' + $s.Drive + ' is not Healthy (code ' + [int]$s.Health + '): Windows wants the file system checked. Back up important files. Optional: "Scan drives for file system errors" in Clean & speed up (scan only, needs admin).')
    }
    if ($well.Count -gt 0) { $lines += ('Windows'' volume health: ' + ($well -join ', ') + ' Healthy.') }
    $n = $Scan.Ntfs
    if ($n -and $n.Status -eq 'OK') {
        $e55 = @(@($n.Events) | Where-Object { $_.Id -eq 55 }); $e98 = @(@($n.Events) | Where-Object { $_.Id -eq 98 })
        if ($e55.Count + $e98.Count -eq 0) { $lines += ('No NTFS file system errors in the System log in the last ' + $Scan.Days + ' days.') }
        else {
            $last = (@($n.Events) | Sort-Object { $_.Time } -Descending | Select-Object -First 1).Time
            $parts = @()
            if ($e55.Count) { $parts += ((Format-Count $e55.Count 'file system error') + ' (event 55)') }
            if ($e98.Count) { $parts += ((Format-Count $e98.Count 'repair warning') + ' (event 98)') }
            $lines += ('NTFS reported problems in the last ' + $Scan.Days + ' days: ' + ($parts -join ' and ') + ', last on ' + ([datetime]$last).ToString('MMM d', [Globalization.CultureInfo]::InvariantCulture) + '. Back up important files. Optional: "Scan drives for file system errors" in Clean & speed up (scan only, needs admin).')
            if ($e98.Count -gt 0 -or $e55.Count -ge 3) { if ($level -ne 'Attention') { $level = 'Attention' } } elseif ($level -eq 'Good') { $level = 'Look' }
        }
    } else {
        $lines += ('NTFS errors in the System log: not read (' + $(if ($n -and $n.Message) { $n.Message } else { 'the log could not be read' }) + ').')
        if ($level -eq 'Good') { $level = 'Unknown' }
    }
    if ($drv.Count -eq 0) { $lines += 'Windows did not list any fixed drives.'; if ($level -eq 'Good') { $level = 'Unknown' } }
    if ($level -eq 'Good' -and ($na.Count -gt 0 -or $err.Count -gt 0)) {
        if ($clean.Count -eq 0) { $label = 'Good (basic check)' }
    }
    if ($level -eq 'Attention') { $needsAdmin = $false }
    return [pscustomobject]@{ Level = $level; Text = ($lines -join "`n"); Lines = $lines; Sub = $sub; NeedsAdmin = $needsAdmin; Label = $label }
}

function Get-DirtyVolumeCard($Scan) {
    $v = Get-DirtyVolumeVerdict $Scan
    $btns = @()
    if ($v.Level -eq 'Look' -or $v.Level -eq 'Attention') { $btns += @{ Text = 'Clean & speed up'; Action = 'go-clean'; Kind = 'outline' } }
    return @{ Title = 'Disk check (dirty flag)'; Level = $v.Level; Text = $v.Text; Sub = $v.Sub; Buttons = $btns; NeedsAdmin = [bool]$v.NeedsAdmin; BadgeText = [string]$v.Label }
}

# Optional, admin, unticked: Repair-Volume -Scan on fixed NTFS drives. Scan only.
# Never -SpotFix, never -OfflineScanAndFix, never chkdsk. Nothing to undo.
function Invoke-VolumeScan([switch]$SkipPrompt) {
    Write-Title 'Optional: scan drives for file system errors'
    Write-Info 'Runs Windows'' own Repair-Volume -Scan on fixed NTFS drives. It only checks: nothing is fixed or changed, and there is no restart.'
    if (-not (Test-IsAdmin)) { Write-Warn ('Scanning drives needs administrator rights, so it was skipped. ' + $global:TK.NeedsAdminHow); return @() }
    if (-not (Get-Command -Name Repair-Volume -ErrorAction SilentlyContinue)) { Write-Warn 'This Windows edition has no Repair-Volume, so nothing was run.'; return @() }
    $targets = @(Get-FixedDriveLetters | Where-Object { $_.FileSystem -eq 'NTFS' -and $_.Drive -match '^[A-Za-z]:$' })
    if ($targets.Count -eq 0) { Write-Good 'No fixed NTFS drives to scan.'; return @() }
    if (-not $SkipPrompt -and -not (Read-YesNo ('Scan ' + (Format-Count $targets.Count 'drive') + ' now? (scan only, a few minutes each)') $false)) { Write-Info 'Left alone.'; return @() }
    $res = @()
    foreach ($t in $targets) {
        $letter = $t.Drive.Substring(0, 1)
        try {
            $r = [string](Repair-Volume -DriveLetter $letter -Scan -ErrorAction Stop)
            if ($r -match 'NoErrorsFound') { Write-Good ($t.Drive + ': no file system errors found.'); $res += [pscustomobject]@{ Drive = $t.Drive; Result = 'NoErrorsFound' } }
            else { Write-Warn ($t.Drive + ': Windows reported "' + $r + '". Back up important files; Windows offers to fix it at a restart.'); $res += [pscustomobject]@{ Drive = $t.Drive; Result = $r } }
        } catch { Write-Warn ($t.Drive + ': the scan did not run: ' + (Get-SafeErrorLine $_)); $res += [pscustomobject]@{ Drive = $t.Drive; Result = 'Error' } }
    }
    if ($res.Count) { Add-Action 'Drives' ('Scanned for file system errors (Repair-Volume -Scan): ' + (@($res | ForEach-Object { $_.Drive + ' ' + $_.Result }) -join ', ')) 'Nothing to undo: a scan only checks.' }
    return $res
}

function Show-DirtyVolumeText {
    Write-Title 'Disk check: dirty flag and NTFS errors (read-only)'
    $adm = [bool](Test-IsAdmin)
    $v = Get-DirtyVolumeVerdict (Get-DirtyVolumeScan $adm)
    Write-Info ('Result: ' + (Get-LevelText $v.Level ([string]$v.Label)) + $(if ($v.NeedsAdmin) { $global:TK.NeedsAdminTag } else { '' }))
    foreach ($l in @($v.Lines)) { Write-Info $l }
    Write-Info $v.Sub
    if ($adm -and (Read-YesNo 'Optional: scan drives for file system errors now? (scan only, nothing is fixed)' $false)) { [void](Invoke-VolumeScan -SkipPrompt) }
}

# =====================================================================
#  Restore points
# =====================================================================
# On | Off | Policy | Unknown
# System Protection's own list of protected drives. Standard users may not read this key
# (a test PC: "Requested registry access is not allowed"), which is NeedsAdmin, not "off".
function Read-SppClients {
    $k = 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\SPP\Clients'
    try {
        $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($k, $false)
        if ($null -eq $key) { return [pscustomobject]@{ Status = 'Missing'; Value = $null } }
        try { return [pscustomobject]@{ Status = 'OK'; Value = $key.GetValue('{09F7EDC5-294E-4180-AF6A-FB0E6A0E9513}', $null) } } finally { $key.Close() }
    } catch [System.Security.SecurityException] { return [pscustomobject]@{ Status = 'NeedsAdmin'; Value = $null }
    } catch [System.UnauthorizedAccessException] { return [pscustomobject]@{ Status = 'NeedsAdmin'; Value = $null }
    } catch { return [pscustomobject]@{ Status = 'Error'; Value = $null } }
}

# On | Off | Policy | NeedsAdmin | Unknown
function Get-SystemProtectionState([string]$Drive = $env:SystemDrive) {
    if (-not $Drive) { $Drive = 'C:' }
    $pol = Get-RegValue $global:TK.SrPolicyKey 'DisableSR'
    if ($null -ne $pol -and [string]$pol -match '^\d+$' -and [int]$pol -eq 1) { return 'Policy' }
    $r = Read-SppClients
    if ($r.Status -eq 'NeedsAdmin') { return 'NeedsAdmin' }
    if ($r.Status -ne 'OK') { return 'Unknown' }
    $v = $r.Value
    $drv = $Drive.TrimEnd('\').TrimEnd(':')
    foreach ($s in @($v)) { if ([string]$s -match ('\(' + [regex]::Escape($drv) + '%3A\)')) { return 'On' } }
    return 'Off'
}

# Restore points (needs admin). Kept in one place so tests can stand in for it.
function Read-RestorePoints {
    $rows = @()
    foreach ($r in @(Get-ComputerRestorePoint -ErrorAction Stop)) {
        $t = $null
        try { $t = [Management.ManagementDateTimeConverter]::ToDateTime([string]$r.CreationTime) } catch { }
        $rows += [pscustomobject]@{ Description = [string]$r.Description; Time = $t; Sequence = [int]$r.SequenceNumber }
    }
    return @($rows | Sort-Object { $_.Time } -Descending)
}

function Get-LatestRestorePoint {
    try { $all = @(Read-RestorePoints); return [pscustomobject]@{ Status = 'OK'; Latest = $(if ($all.Count) { $all[0] } else { $null }); Count = $all.Count; Message = '' } }
    catch {
        $m = Get-SafeErrorLine $_
        if (($_.Exception -is [System.UnauthorizedAccessException]) -or (Test-DeniedText $m)) { return [pscustomobject]@{ Status = 'NeedsAdmin'; Latest = $null; Count = 0; Message = $m } }
        return [pscustomobject]@{ Status = 'Error'; Latest = $null; Count = 0; Message = $m }
    }
}

function Get-SystemShadowRow([string]$Drive = $env:SystemDrive) {
    if (-not $Drive) { $Drive = 'C:' }
    $d = $Drive.TrimEnd('\')
    foreach ($r in @(Get-ShadowStorage)) { if ($r -and ([string]$r.Volume).TrimEnd('\') -ieq $d) { return $r } }
    return $null
}

function Get-RestorePointInfo([bool]$IsAdmin) {
    $drive = $(if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' })
    $state = Get-SystemProtectionState $drive
    $latest = [pscustomobject]@{ Status = 'NeedsAdmin'; Latest = $null; Count = 0; Message = '' }
    $shadow = $null; $shadowStatus = 'NeedsAdmin'; $shadowMsg = ''
    if ($IsAdmin) {
        $latest = Get-LatestRestorePoint
        try { $shadow = Get-SystemShadowRow $drive; $shadowStatus = $(if ($shadow) { 'OK' } else { 'None' }) } catch { $shadowStatus = 'Error'; $shadowMsg = [string]$_.Exception.Message }
    }
    $size = $null
    try { $ld = @(Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='" + $drive + "'") -ErrorAction Stop)[0]; if ($ld) { $size = [double]$ld.Size } } catch { }
    return [pscustomobject]@{ Drive = $drive; State = $state; IsAdmin = $IsAdmin; Latest = $latest; Shadow = $shadow; ShadowStatus = $shadowStatus; ShadowMessage = $shadowMsg; DriveBytes = $size; TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') }
}

function Test-UnboundedSize($B) { return ($null -ne $B -and [double]$B -ge 9.2e18) }

function Get-RestorePointVerdict($Info) {
    $sub = 'From System Protection settings, Get-ComputerRestorePoint and shadow storage (the last two need admin). Read-only, nothing was changed.'
    if (-not $Info) { return [pscustomobject]@{ Level = 'Unknown'; Text = 'The restore point check did not run.'; Lines = @('The restore point check did not run.'); Sub = $sub; NeedsAdmin = $false; Label = ''; CanTurnOn = $false } }
    $d = $Info.Drive; $lines = @(); $level = 'Good'; $label = ''; $needsAdmin = $false
    switch ($Info.State) {
        'Policy' {
            $t = ('System Protection (restore points) is turned off by a policy on this PC (often a work or school PC). The toolkit leaves it alone, so it cannot make its own restore point before changes.')
            return [pscustomobject]@{ Level = 'Look'; Text = $t; Lines = @($t); Sub = $sub; NeedsAdmin = $false; Label = ''; CanTurnOn = $false }
        }
        'Off' {
            $lines += ('System Protection (restore points) is off on ' + $d + ', so Windows cannot roll back a bad driver or update, and the toolkit cannot make its safety restore point before changes.')
            $lines += ('Optional: "Turn on restore points" in Clean & speed up (off unless you tick it, needs admin). It uses up to about ' + $global:TK.RestorePctCap + '% of ' + $d + ' and can be undone.')
            return [pscustomobject]@{ Level = 'Look'; Text = ($lines -join "`n"); Lines = $lines; Sub = $sub; NeedsAdmin = $false; Label = ''; CanTurnOn = $true }
        }
        'NeedsAdmin' {
            $t = ('Not checked: Windows only lets administrators see whether System Protection (restore points) is on for ' + $d + '. ' + $global:TK.NeedsAdminHow)
            return [pscustomobject]@{ Level = 'Unknown'; Text = $t; Lines = @($t); Sub = $sub; NeedsAdmin = $true; Label = ''; CanTurnOn = $false }
        }
        'Unknown' {
            $t = ('Not checked: Windows did not say whether System Protection is on for ' + $d + '.')
            return [pscustomobject]@{ Level = 'Unknown'; Text = $t; Lines = @($t); Sub = $sub; NeedsAdmin = $false; Label = ''; CanTurnOn = $false }
        }
    }
    $lines += ('System Protection (restore points) is on for ' + $d + '.')
    $l = $Info.Latest
    if ($l.Status -eq 'OK') {
        if ($l.Latest) {
            $when = $(if ($l.Latest.Time) { ([datetime]$l.Latest.Time).ToString('MMM d, yyyy h:mm tt', [Globalization.CultureInfo]::InvariantCulture) } else { 'unknown date' })
            $lines += ('Latest restore point: "' + $l.Latest.Description + '", ' + $when + ' (' + (Format-Count $l.Count 'restore point') + ' in all).')
            if ($l.Latest.Time -and ((Get-Date) - [datetime]$l.Latest.Time).TotalDays -gt $global:TK.RestoreOldDays) { $lines += ('The latest one is over ' + $global:TK.RestoreOldDays + ' days old. Windows usually makes one before updates; the toolkit makes one before its own changes.') }
        } else { $level = 'Look'; $lines += 'There are no restore points yet. Windows usually makes one before updates; the toolkit makes one before its own changes.' }
    } elseif ($l.Status -eq 'NeedsAdmin') { $needsAdmin = $true; $lines += ('Latest restore point: not read (needs admin). ' + $global:TK.NeedsAdminHow) }
    else { $lines += ('Latest restore point: not read (' + $l.Message + ').') }
    if ($Info.ShadowStatus -eq 'OK' -and $Info.Shadow) {
        $s = $Info.Shadow
        $max = $(if (Test-UnboundedSize $s.MaxBytes) { 'no limit' } elseif ($null -ne $s.MaxBytes) { 'up to ' + (Format-Bytes $s.MaxBytes) + $(if ($Info.DriveBytes) { ' (' + [math]::Round(([double]$s.MaxBytes / [double]$Info.DriveBytes) * 100) + '% of ' + $d + ')' } else { '' }) } else { 'an unknown limit' })
        $lines += ('Space for restore points: ' + (Format-Bytes ([double]$s.UsedBytes)) + ' used, ' + $max + '.')
    } elseif ($Info.ShadowStatus -eq 'NeedsAdmin') { $needsAdmin = $true; $lines += 'Space used by restore points: not read (needs admin).' }
    elseif ($Info.ShadowStatus -eq 'None') { $lines += ('Space for restore points: Windows has not set any aside on ' + $d + ' yet.') }
    elseif ($Info.ShadowStatus -eq 'Error') { $sm = $(if ($null -ne $Info.PSObject.Properties['ShadowMessage']) { [string]$Info.ShadowMessage } else { '' }); $lines += $(if ($sm -match '^Restore point storage: not read') { $sm -replace '^Restore point storage', 'Space for restore points' } else { 'Space for restore points: not read' + $(if ($sm) { ' (' + $sm + ')' } else { '' }) + '.' }) }
    if ($level -eq 'Good' -and $needsAdmin) { $label = 'Good (basic check)' }
    return [pscustomobject]@{ Level = $level; Text = ($lines -join "`n"); Lines = $lines; Sub = $sub; NeedsAdmin = $needsAdmin; Label = $label; CanTurnOn = $false }
}

function Get-RestorePointCard($Info) {
    $v = Get-RestorePointVerdict $Info
    $btns = @()
    if ($v.CanTurnOn) { $btns += @{ Text = 'Clean & speed up'; Action = 'go-clean'; Kind = 'outline' } }
    $btns += @{ Text = 'Open System Protection'; Action = 'open:SystemPropertiesProtection.exe'; Kind = 'outline' }
    return @{ Title = 'Restore points'; Level = $v.Level; Text = $v.Text; Sub = $v.Sub; Buttons = $btns; NeedsAdmin = [bool]$v.NeedsAdmin; BadgeText = [string]$v.Label }
}

# Runs the built-in vssadmin. Kept in one place so tests can stand in for it.
function Invoke-Vssadmin([string[]]$Arguments) {
    $out = @(); $code = 1
    try { $out = @(& vssadmin.exe @Arguments 2>&1 | ForEach-Object { [string]$_ }); $code = $LASTEXITCODE; if ($null -eq $code) { $code = 0 } } catch { $out += $_.Exception.Message; $code = 1 }
    return [pscustomobject]@{ ExitCode = [int]$code; Output = ($out -join ' ').Trim() }
}

function Get-VssMaxSizeArg($Bytes) {
    if (Test-UnboundedSize $Bytes) { return '/MaxSize=UNBOUNDED' }
    return ('/MaxSize=' + [string][int64][double]$Bytes)
}

# Optional, admin, unticked: turn on System Protection for the system drive with about a 5% cap.
# Undo turns it back off and puts back the old size. Returns 'done', 'already', 'needs-admin', 'policy', 'cancelled' or 'failed'.
function Enable-RestoreProtection([switch]$SkipPrompt) {
    $d = $(if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' })
    Write-Title 'Optional: turn on restore points'
    Write-Info ('Turns on System Protection for ' + $d + ' (Enable-ComputerRestore) and limits it to about ' + $global:TK.RestorePctCap + '% of the drive (vssadmin resize shadowstorage). Undo turns it back off and puts back the old size.')
    $st = Get-SystemProtectionState $d
    if ($st -eq 'On') { Write-Good ('Restore points are already on for ' + $d + '. Nothing to change.'); return 'already' }
    if ($st -eq 'Policy') { Write-Warn 'System Protection is turned off by a policy on this PC, so the toolkit leaves it alone.'; return 'policy' }
    if (-not (Test-IsAdmin)) { Write-Warn ('Turning on restore points needs administrator rights, so it was skipped. ' + $global:TK.NeedsAdminHow); return 'needs-admin' }
    if (-not $SkipPrompt -and -not (Read-YesNo ('Turn on restore points for ' + $d + '?') $false)) { Write-Info 'Left alone.'; return 'cancelled' }
    $old = $null; $oldRead = $true
    try { $old = Get-SystemShadowRow $d } catch { $oldRead = $false }
    $e = [pscustomobject]@{ Type = 'RestoreProtection'; Label = ('Restore points on for ' + $d); Drive = $d; OriginalState = $st; HadShadowStorage = [bool]$old; OriginalMaxBytes = $(if ($old) { $old.MaxBytes } else { $null }); NewMax = ([string]$global:TK.RestorePctCap + '%') }
    try { Add-UndoEntry $e } catch { Write-Bad ('Could not save the undo record, so restore points were left off. ' + $_.Exception.Message); return 'failed' }
    try {
        Enable-ComputerRestore -Drive ($d + '\') -ErrorAction Stop
    } catch {
        Remove-UndoEntryById $e.Id
        Write-Bad ('Windows would not turn on restore points: ' + (Get-SafeErrorLine $_))
        return 'failed'
    }
    # 2.1.0: if the old size could not be read, the size is left as Windows set it, so Undo never
    # has to guess what to put back.
    if (-not $oldRead) { Write-Warn ('Restore points are on. The old space limit could not be read, so the ' + $global:TK.RestorePctCap + '% limit was not set and Windows keeps its own size.'); $r = [pscustomobject]@{ ExitCode = 0; Output = '' } }
    else { $r = Invoke-Vssadmin @('resize', 'shadowstorage', ('/For=' + $d), ('/On=' + $d), ('/MaxSize=' + $global:TK.RestorePctCap + '%')) }
    if ($r.ExitCode -ne 0) { Write-Warn ('Restore points are on, but Windows did not take the ' + $global:TK.RestorePctCap + '% limit, so it keeps its own size: ' + $r.Output) }
    if ((Get-SystemProtectionState $d) -ne 'On') { Write-Warn 'Windows did not confirm the change yet; check Control Panel > System > System Protection.' }
    Add-Action 'Safety' ('Turned on restore points (System Protection) for ' + $d + ', limit about ' + $global:TK.RestorePctCap + '%') 'Undo option in this toolkit (turns it back off and puts back the old size; Windows can delete the restore points on that drive when it is turned off)'
    Write-Good ('Restore points are on for ' + $d + '.')
    return 'done'
}

function Restore-RestoreProtection($E) {
    $d = [string]$E.Drive
    if ($E.HadShadowStorage -and $null -ne $E.OriginalMaxBytes) {
        $r = Invoke-Vssadmin @('resize', 'shadowstorage', ('/For=' + $d), ('/On=' + $d), (Get-VssMaxSizeArg $E.OriginalMaxBytes))
        if ($r.ExitCode -ne 0) { Write-Warn ('The old restore point space limit could not be put back: ' + $r.Output) }
    }
    if ([string]$E.OriginalState -ne 'On') {
        Write-Info ('Turning restore points back off for ' + $d + '. Windows can delete the restore points on that drive, including the one the toolkit made.')
        Disable-ComputerRestore -Drive ($d + '\') -ErrorAction Stop
    }
}

function Show-RestorePointText {
    Write-Title 'Restore points (System Protection)'
    $adm = [bool](Test-IsAdmin)
    $i = Get-RestorePointInfo $adm
    $v = Get-RestorePointVerdict $i
    Write-Info ('Result: ' + (Get-LevelText $v.Level ([string]$v.Label)) + $(if ($v.NeedsAdmin) { $global:TK.NeedsAdminTag } else { '' }))
    foreach ($l in @($v.Lines)) { Write-Info $l }
    Write-Info $v.Sub
    if ($v.CanTurnOn -and (Read-YesNo 'Optional: turn on restore points now? (needs admin, can be undone)' $false)) { [void](Enable-RestoreProtection -SkipPrompt) }
}

# =====================================================================
#  2.0.0 health cards and samples
# =====================================================================
function Get-V200HealthCards($S) {
    $cards = @()
    if (-not $S) { return $cards }
    if ($null -ne $S.PSObject.Properties['OneDrive']) { $cards += (Get-OneDriveCard $S.OneDrive) }
    if ($null -ne $S.PSObject.Properties['RestorePoints']) { $cards += (Get-RestorePointCard $S.RestorePoints) }
    if ($null -ne $S.PSObject.Properties['DirtyVolumes']) { $cards += (Get-DirtyVolumeCard $S.DirtyVolumes) }
    if ($null -ne $S.PSObject.Properties['FastStartupInfo']) { $cards += (Get-FastStartupCard $S.FastStartupInfo) }
    if ($null -ne $S.PSObject.Properties['Cfa']) { $cards += (Get-CfaCard $S.Cfa) }
    return $cards
}

function New-FastStartupSample([string]$Kind) {
    switch ($Kind) {
        'on' { return [pscustomobject]@{ State = 'On'; Value = 1; Kind = 'DWord'; HibernationOn = $true } }
        'nohib' { return [pscustomobject]@{ State = 'OffNoHibernation'; Value = 1; Kind = 'DWord'; HibernationOn = $false } }
        default { return [pscustomobject]@{ State = 'Off'; Value = 0; Kind = 'DWord'; HibernationOn = $true } }
    }
}

function New-CfaSample([string]$Kind) {
    $now = Get-Date
    $set = [pscustomobject]@{ Status = 'OK'; Mode = 1; Message = '' }
    if ($Kind -eq 'off') { return [pscustomobject]@{ Setting = [pscustomobject]@{ Status = 'OK'; Mode = 0; Message = '' }; Blocks = [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @() }; Days = 30; TakenAt = '' } }
    if ($Kind -eq 'quiet') { return [pscustomobject]@{ Setting = $set; Blocks = [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @() }; Days = 30; TakenAt = '' } }
    $ev = @(
        [pscustomobject]@{ Time = $now.AddDays(-2); Process = 'C:\Games\SAMPLE GAME\SAMPLE GAME.exe'; Path = 'C:\Users\Sam\Documents\My Games\SAMPLE GAME\save1.dat' },
        [pscustomobject]@{ Time = $now.AddDays(-1); Process = 'C:\Games\SAMPLE GAME\SAMPLE GAME.exe'; Path = 'C:\Users\Sam\Documents\My Games\SAMPLE GAME\settings.ini' },
        [pscustomobject]@{ Time = $now.AddDays(-6); Process = 'C:\Program Files\Paint.NET\paintdotnet.exe'; Path = 'C:\Users\Sam\Pictures\banner.png' }
    )
    return [pscustomobject]@{ Setting = $set; Blocks = [pscustomobject]@{ Status = 'OK'; Message = ''; Events = $ev }; Days = 30; TakenAt = '' }
}

function New-DirtyVolumeSample([string]$Kind) {
    $now = Get-Date
    $ok = [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @() }
    switch ($Kind) {
        'admin-clean' { return [pscustomobject]@{ IsAdmin = $true; Drives = @([pscustomobject]@{ Drive = 'C:'; FileSystem = 'NTFS'; State = 'Clean'; Message = ''; Source = 'sample'; Health = 0 }, [pscustomobject]@{ Drive = 'D:'; FileSystem = 'NTFS'; State = 'Clean'; Message = ''; Source = 'sample'; Health = 0 }); Ntfs = $ok; Days = 30; TakenAt = '' } }
        'dirty' { return [pscustomobject]@{ IsAdmin = $true; Drives = @([pscustomobject]@{ Drive = 'C:'; FileSystem = 'NTFS'; State = 'Clean'; Message = ''; Source = 'sample'; Health = 0 }, [pscustomobject]@{ Drive = 'D:'; FileSystem = 'NTFS'; State = 'Dirty'; Message = ''; Source = 'sample'; Health = 0 }); Ntfs = [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @([pscustomobject]@{ Id = 55; Time = $now.AddDays(-3); Level = 2 }) }; Days = 30; TakenAt = '' } }
        'events' { return [pscustomobject]@{ IsAdmin = $false; Drives = @([pscustomobject]@{ Drive = 'C:'; FileSystem = 'NTFS'; State = 'NeedsAdmin'; Message = ''; Source = 'sample'; Health = 0 }); Ntfs = [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @([pscustomobject]@{ Id = 55; Time = $now.AddDays(-4); Level = 2 }) }; Days = 30; TakenAt = '' } }
        default { return [pscustomobject]@{ IsAdmin = $false; Drives = @([pscustomobject]@{ Drive = 'C:'; FileSystem = 'NTFS'; State = 'NeedsAdmin'; Message = ''; Source = 'sample'; Health = 0 }); Ntfs = $ok; Days = 30; TakenAt = '' } }
    }
}

function New-RestorePointSample([string]$Kind) {
    $now = Get-Date
    $na = [pscustomobject]@{ Status = 'NeedsAdmin'; Latest = $null; Count = 0; Message = '' }
    switch ($Kind) {
        'off' { return [pscustomobject]@{ Drive = 'C:'; State = 'Off'; IsAdmin = $false; Latest = $na; Shadow = $null; ShadowStatus = 'NeedsAdmin'; DriveBytes = [double]1000GB; TakenAt = '' } }
        'admin' { return [pscustomobject]@{ Drive = 'C:'; State = 'On'; IsAdmin = $true; Latest = [pscustomobject]@{ Status = 'OK'; Latest = [pscustomobject]@{ Description = 'Windows Update'; Time = $now.AddDays(-3); Sequence = 41 }; Count = 4; Message = '' }; Shadow = [pscustomobject]@{ Volume = 'C:'; UsedBytes = [double]3.2GB; AllocatedBytes = [double]3.6GB; MaxBytes = [double]50GB }; ShadowStatus = 'OK'; DriveBytes = [double]1000GB; TakenAt = '' } }
        default { return [pscustomobject]@{ Drive = 'C:'; State = 'On'; IsAdmin = $false; Latest = $na; Shadow = $null; ShadowStatus = 'NeedsAdmin'; DriveBytes = [double]1000GB; TakenAt = '' } }
    }
}
