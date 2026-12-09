# =====================================================================
#  Crashes.ps1 - game and app crash finder (1.9.0). READ-ONLY.
#  Reads the last 14 days of Windows' own logs and Reliability Monitor:
#    Application log: Application Error 1000 (crash), Application Hang 1002
#    System log:      Kernel-Power 41, EventLog 6008 (unexpected shutdown),
#                     WER-SystemErrorReporting 1001 (blue screen),
#                     Display 4101 + nvlddmkm / amdkmdag / igfx (GPU driver
#                     reset), WHEA-Logger (hardware errors)
#    Reliability:     Win32_ReliabilityRecords (when Windows collects it)
#  Repeats are grouped (app + fault module, stop code, driver) with a count
#  and the last date. Nothing is changed, deleted or sent anywhere.
#  If a log or the Reliability data can't be read, the verdict is
#  "Not checked", never Good.
# =====================================================================
$global:TK.CrashDays          = 14
$global:TK.CrashAppRepeatLook = 3     # one app crashing or freezing this often in 14 days is worth a look
$global:TK.CrashAppTotalLook  = 8     # this many app crashes and freezes in total is worth a look
$global:TK.CrashPowerAttn     = 3     # sudden power cuts at or above this count need attention
$global:TK.CrashGpuAttn       = 3     # GPU driver resets at or above this count need attention
$global:TK.CrashMaxEvents     = 3000  # per log read, newest first

# Game folders: an app under one of these is labelled a game.
$global:TK.CrashGamePathRx = '\\steamapps\\|\\Epic Games\\|\\Riot Games\\|\\Battle\.net\\|\\Blizzard\\|\\EA Games\\|\\Electronic Arts\\|\\Ubisoft\\|\\XboxGames\\|\\GOG Galaxy\\Games\\|\\GOG Games\\|\\Rockstar Games\\|\\Battlestate Games\\|\\Escape from Tarkov\\|\\Minecraft|\\Games\\'
# 1.9.0: store apps and launchers sit in game folders but are not games (seen on a real PC: EADesktop.exe).
$global:TK.CrashLauncherRx = '\\(EADesktop|EABackgroundService|EALauncher|EpicGamesLauncher|EpicWebHelper|steam|steamwebhelper|steamservice|RiotClientServices|RiotClientUx|RiotClientUxRender|RiotClientCrashHandler|BsgLauncher|Battle\.net|GalaxyClient|GalaxyClientService|upc|UbisoftConnect|UplayWebCore|RockstarService|Launcher|LauncherPatcher|SocialClubHelper|XboxPcApp|XboxPcTray|XboxAppServices|GamingServices)\.exe$'

# Fault modules that point somewhere useful (regex on the module file name).
$global:TK.CrashModuleHints = @(
    @{ Rx = '^(nvwgf2umx|nvwgf2um|nvd3dumx|nvd3dum|nvoglv64|nvoglv32|nvlddmkm|nvcuda|nvapi64|nvgpucomp64)'; Hint = 'the NVIDIA graphics driver' }
    @{ Rx = '^(atiumd|atidxx|amdxx|amdxc|atig6pxx|atio6axx|amdvlk|aticfx)'; Hint = 'the AMD graphics driver' }
    @{ Rx = '^(igd|igc64|igxelpicd|igdumdim|igvk|intel_gfx)'; Hint = 'the Intel graphics driver' }
    @{ Rx = '^(d3d11|d3d12|d3d12core|dxgi|d3d9|dxcore)\.dll$'; Hint = 'DirectX, usually the game or the graphics driver' }
    @{ Rx = '^(ntdll|kernelbase|kernel32|ucrtbase|msvcrt|vcruntime140|vcruntime140_1|msvcp140)\.dll$'; Hint = 'a common Windows or runtime file, so usually a bug in the app itself' }
    @{ Rx = '^(clr|coreclr|clrjit|mscorwks)\.dll$'; Hint = 'the .NET runtime, usually a bug in the app itself' }
    @{ Rx = '^(gameoverlayrenderer64|gameoverlayrenderer)\.dll$'; Hint = 'the Steam overlay' }
    @{ Rx = '^(discordhook64|discord_overlay)'; Hint = 'the Discord overlay' }
    @{ Rx = '^(rtsshooks64|rtsshooks)\.dll$'; Hint = 'RivaTuner / MSI Afterburner''s overlay' }
    @{ Rx = '^(unityplayer|unity)\.dll$'; Hint = 'the Unity game engine, usually a bug in the game' }
)

# Common app exception codes in plain words.
$global:TK.CrashExceptionNames = @{
    'c0000005' = 'a memory access error'
    'c0000409' = 'a failed safety check inside the app'
    'c0000374' = 'damaged app memory (heap)'
    'c00000fd' = 'a stack overflow'
    'e0434352' = 'an unhandled .NET error'
    '80000003' = 'a breakpoint left in the app'
    'c000041d' = 'an error inside a callback'
    'c0000142' = 'a start-up failure'
    'c0000906' = 'a missing or damaged file'
}

# Blue screen stop codes in plain words (the common ones).
$global:TK.BugcheckNames = @{
    0x0A  = @('IRQL_NOT_LESS_OR_EQUAL', 'usually a driver')
    0x1A  = @('MEMORY_MANAGEMENT', 'often memory (RAM) or an unstable memory overclock')
    0x1E  = @('KMODE_EXCEPTION_NOT_HANDLED', 'usually a driver')
    0x3B  = @('SYSTEM_SERVICE_EXCEPTION', 'usually a driver')
    0x50  = @('PAGE_FAULT_IN_NONPAGED_AREA', 'often a driver or memory')
    0x7A  = @('KERNEL_DATA_INPAGE_ERROR', 'Windows could not read from the drive in time; check the drive and its cable')
    0x7E  = @('SYSTEM_THREAD_EXCEPTION_NOT_HANDLED', 'usually a driver')
    0x7F  = @('UNEXPECTED_KERNEL_MODE_TRAP', 'often hardware or an unstable overclock')
    0x9F  = @('DRIVER_POWER_STATE_FAILURE', 'a driver did not handle sleep or wake properly')
    0xC2  = @('BAD_POOL_CALLER', 'usually a driver')
    0xD1  = @('DRIVER_IRQL_NOT_LESS_OR_EQUAL', 'usually a driver')
    0xEF  = @('CRITICAL_PROCESS_DIED', 'a core Windows process stopped')
    0x116 = @('VIDEO_TDR_FAILURE', 'the graphics driver stopped responding and could not recover')
    0x117 = @('VIDEO_TDR_TIMEOUT_DETECTED', 'the graphics driver stopped responding')
    0x119 = @('VIDEO_SCHEDULER_INTERNAL_ERROR', 'usually the graphics driver')
    0x124 = @('WHEA_UNCORRECTABLE_ERROR', 'a hardware error, often from an unstable overclock, heat or power')
    0x133 = @('DPC_WATCHDOG_VIOLATION', 'a driver or device took too long to respond')
    0x139 = @('KERNEL_SECURITY_CHECK_FAILURE', 'usually a driver')
    0x154 = @('UNEXPECTED_STORE_EXCEPTION', 'often the drive or its driver')
    0x101 = @('CLOCK_WATCHDOG_TIMEOUT', 'often the processor, an unstable overclock or heat')
    0x109 = @('CRITICAL_STRUCTURE_CORRUPTION', 'often a driver or memory')
    0x19  = @('BAD_POOL_HEADER', 'usually a driver')
    0x1000007E = @('SYSTEM_THREAD_EXCEPTION_NOT_HANDLED', 'usually a driver')
    0x1000008E = @('KERNEL_MODE_EXCEPTION_NOT_HANDLED', 'usually a driver')
}

# ---------------------------------------------------------------------
#  Small pure helpers
# ---------------------------------------------------------------------
function Format-CrashDate($When) {
    if (-not $When) { return 'unknown date' }
    try { return ([datetime]$When).ToString('MMM d', [Globalization.CultureInfo]::InvariantCulture) } catch { return [string]$When }
}
function Format-Times([int]$N) { if ($N -eq 1) { return 'once' }; if ($N -eq 2) { return 'twice' }; return ([string]$N + ' times') }

function Get-CrashModuleHint([string]$Module) {
    $m = ([string]$Module).Trim().ToLower()
    if (-not $m) { return '' }
    foreach ($h in $global:TK.CrashModuleHints) { if ($m -match $h.Rx) { return [string]$h.Hint } }
    return ''
}

function ConvertTo-HexCode([string]$Code) {
    $c = ([string]$Code).Trim().ToLower() -replace '^0x', ''
    if ($c -notmatch '^[0-9a-f]+$') { return '' }
    return $c.PadLeft(8, '0').Substring([math]::Max(0, $c.PadLeft(8, '0').Length - 8))
}

function Get-CrashExceptionText([string]$Code) {
    $c = ConvertTo-HexCode $Code
    if (-not $c) { return '' }
    if ($global:TK.CrashExceptionNames.ContainsKey($c)) { return [string]$global:TK.CrashExceptionNames[$c] }
    return ''
}

# Stop code (number) -> 'stop code 0x133 (DPC_WATCHDOG_VIOLATION: a driver or device took too long to respond)'
function Get-BugcheckText([long]$Code) {
    $hex = '0x' + ('{0:X}' -f $Code)
    $k = $null
    foreach ($key in $global:TK.BugcheckNames.Keys) { if ([long]$key -eq $Code) { $k = $key; break } }
    if ($null -ne $k) { $n = $global:TK.BugcheckNames[$k]; return ('stop code ' + $hex + ' (' + $n[0] + ': ' + $n[1] + ')') }
    return ('stop code ' + $hex)
}

# '0x00000133 (0x0000000000000001, ...)' or '307' -> 307
function ConvertFrom-BugcheckValue($Value) {
    $s = ([string]$Value).Trim()
    if (-not $s) { return $null }
    if ($s -match '0x([0-9a-fA-F]+)') { try { return [Convert]::ToInt64($matches[1], 16) } catch { return $null } }
    if ($s -match '^\d+$') { try { return [long]$s } catch { return $null } }
    return $null
}

function Get-GpuVendorFromDriver([string]$Name) {
    $n = ([string]$Name).ToLower()
    if ($n -match 'nvlddmkm|nvidia') { return 'NVIDIA' }
    if ($n -match 'amdkmd|atikmd|amd|radeon') { return 'AMD' }
    if ($n -match 'igfx|intel') { return 'Intel' }
    return ''
}

# ---------------------------------------------------------------------
#  Reading (the only part that touches Windows)
# ---------------------------------------------------------------------
# One event -> plain object. Props are the event's data values in order.
function ConvertFrom-CrashWinEvent($E) {
    $props = @()
    try { $props = @($E.Properties | ForEach-Object { [string]$_.Value }) } catch { }
    return [pscustomobject]@{ Time = $E.TimeCreated; Log = [string]$E.LogName; Provider = [string]$E.ProviderName; Id = [int]$E.Id; Level = [int]$E.Level; Props = $props }
}

# Get-WinEvent throws when nothing matches; that is "zero events", not a failure.
function Test-NoEventsError($Err) {
    $id = ''; try { $id = [string]$Err.FullyQualifiedErrorId } catch { }
    $msg = ''; try { $msg = [string]$Err.Exception.Message } catch { }
    return ($id -match 'NoMatchingEventsFound' -or $msg -match 'No events were found')
}

function Read-CrashLog([string]$Log, [int[]]$Ids, [int[]]$Levels, [datetime]$Since) {
    $f = @{ LogName = $Log; StartTime = $Since }
    if ($Ids) { $f.Id = $Ids }
    if ($Levels) { $f.Level = $Levels }
    try {
        $ev = @(Get-WinEvent -FilterHashtable $f -MaxEvents $global:TK.CrashMaxEvents -ErrorAction Stop)
        return [pscustomobject]@{ Ok = $true; Error = ''; Events = @($ev | ForEach-Object { ConvertFrom-CrashWinEvent $_ }) }
    } catch {
        if (Test-NoEventsError $_) { return [pscustomobject]@{ Ok = $true; Error = ''; Events = @() } }
        return [pscustomobject]@{ Ok = $false; Error = ((([string]$_.Exception.Message) -split "`r?`n")[0]); Events = @() }
    }
}

# WMI date text, e.g. 20261104120000.000000-480 (local time + offset in minutes).
function ConvertTo-DmtfTime([datetime]$When) {
    $off = [int][math]::Round(([TimeZoneInfo]::Local.GetUtcOffset($When)).TotalMinutes)
    $sign = $(if ($off -lt 0) { '-' } else { '+' })
    return ($When.ToString('yyyyMMddHHmmss', [Globalization.CultureInfo]::InvariantCulture) + '.000000' + $sign + ([string][math]::Abs($off)).PadLeft(3, '0'))
}

# Reliability Monitor. Status: OK | Off (Windows is not collecting it) | Error.
function Read-ReliabilityRecords([datetime]$Since) {
    $out = [pscustomobject]@{ Status = 'Error'; Reason = ''; Records = @() }
    try {
        $dmtf = ConvertTo-DmtfTime $Since
        $recs = @(Get-CimInstance -ClassName Win32_ReliabilityRecords -Filter ("TimeGenerated >= '" + $dmtf + "'") -OperationTimeoutSec 45 -ErrorAction Stop)
        $metrics = @()
        try { $metrics = @(Get-CimInstance -ClassName Win32_ReliabilityStabilityMetrics -Filter ("TimeGenerated >= '" + $dmtf + "'") -OperationTimeoutSec 30 -ErrorAction Stop) } catch { }
        $out.Records = @($recs | ForEach-Object { [pscustomobject]@{ Time = $_.TimeGenerated; Source = [string]$_.SourceName; Id = [int]$_.EventIdentifier; Product = [string]$_.ProductName } })
        if ($recs.Count -gt 0 -or $metrics.Count -gt 0) { $out.Status = 'OK' }
        else { $out.Status = 'Off'; $out.Reason = 'Reliability Monitor has no data for the last ' + $global:TK.CrashDays + ' days, so Windows is probably not collecting it on this PC.' }
    } catch {
        $m = ((([string]$_.Exception.Message) -split "`r?`n")[0])
        if ($m -match 'Invalid class|not found|Invalid namespace') { $out.Status = 'Off'; $out.Reason = 'Reliability Monitor is not available on this PC.' }
        else { $out.Status = 'Error'; $out.Reason = ('Reliability Monitor could not be read: ' + $m) }
    }
    return $out
}

function Get-CrashScan([int]$Days = $global:TK.CrashDays) {
    $since = (Get-Date).AddDays(-$Days)
    $app = Read-CrashLog 'Application' @(1000, 1002) $null $since
    $sys = Read-CrashLog 'System' $null @(1, 2, 3) $since
    $rel = Read-ReliabilityRecords $since
    return [pscustomobject]@{ Days = $Days; TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); Application = $app; System = $sys; Reliability = $rel }
}

# ---------------------------------------------------------------------
#  Grouping (pure: tests feed it sample events)
# ---------------------------------------------------------------------
function Get-CrashEventKind($E) {
    $p = [string]$E.Provider; $id = [int]$E.Id
    if ($E.Log -eq 'Application' -or $p -match '^Application (Error|Hang)$') {
        if ($p -eq 'Application Error' -and $id -eq 1000) { return 'AppCrash' }
        if ($p -eq 'Application Hang' -and $id -eq 1002) { return 'AppHang' }
        return ''
    }
    if ($p -eq 'Microsoft-Windows-Kernel-Power' -and $id -eq 41) { return 'KP41' }
    if ($p -eq 'EventLog' -and $id -eq 6008) { return 'Unexpected' }
    if ($p -match 'WER-SystemErrorReporting|^BugCheck$' -and $id -eq 1001) { return 'Bugcheck' }
    if ($p -eq 'Display' -and $id -eq 4101) { return 'GpuReset' }
    if ($p -match '^(nvlddmkm|amdkmdag|amdkmdap|atikmdag|igfx\w*)$' -and [int]$E.Level -le 3) { return 'GpuDriver' }
    if ($p -eq 'Microsoft-Windows-WHEA-Logger') { if ([int]$E.Level -le 2) { return 'Whea' }; return 'WheaCorrected' }
    return ''
}

# Splits sorted times into incidents: a new incident starts after $GapSec quiet seconds.
function Get-IncidentTimes($Times, [int]$GapSec) {
    $out = @(); $last = $null
    foreach ($t in @($Times | Where-Object { $_ } | Sort-Object)) {
        if ($null -eq $last -or (([datetime]$t) - $last).TotalSeconds -gt $GapSec) { $out += [datetime]$t }
        $last = [datetime]$t
    }
    return $out
}

function Get-CrashGroups($Scan) {
    $apps = @{}; $bsod = @{}; $gpu = @{}; $gpuDrv = @()
    $kp0 = @(); $kpButton = 0; $unexpected = @(); $wheaErr = @(); $wheaCor = @()
    $bugTimes = @()
    $events = @()
    if ($Scan.Application) { $events += @($Scan.Application.Events) }
    if ($Scan.System) { $events += @($Scan.System.Events) }
    foreach ($e in @($events | Where-Object { $_ })) {
        $k = Get-CrashEventKind $e
        $p = @($e.Props)
        switch ($k) {
            { $_ -eq 'AppCrash' -or $_ -eq 'AppHang' } {
                $name = $(if ($p.Count -gt 0) { [string]$p[0] } else { '' }); if (-not $name) { $name = 'Unknown app' }
                $mod = ''; $code = ''; $path = ''
                if ($k -eq 'AppCrash') {
                    if ($p.Count -gt 3) { $mod = [string]$p[3] }
                    if ($p.Count -gt 6) { $code = [string]$p[6] }
                    if ($p.Count -gt 10) { $path = [string]$p[10] }
                } else {
                    $path = [string](@($p | Where-Object { [string]$_ -match '\\[^\\]+\.exe$' }) | Select-Object -First 1)
                }
                $key = ($k + '|' + $name.ToLower() + '|' + $mod.ToLower())
                if (-not $apps.ContainsKey($key)) { $apps[$key] = [pscustomobject]@{ Kind = $k; App = $name; Module = $mod; Code = $code; Path = $path; Count = 0; Last = $null; IsGame = $false; IsLauncher = $false } }
                $g = $apps[$key]; $g.Count++
                if ($null -eq $g.Last -or [datetime]$e.Time -gt [datetime]$g.Last) { $g.Last = $e.Time; if ($code) { $g.Code = $code }; if ($path) { $g.Path = $path } }
                if ($g.Path -match $global:TK.CrashGamePathRx) { $g.IsGame = $true }
                if ($g.IsGame -and (('\' + $g.App) -match $global:TK.CrashLauncherRx -or $g.Path -match $global:TK.CrashLauncherRx)) { $g.IsGame = $false; $g.IsLauncher = $true }
            }
            'KP41' {
                $code = $null; if ($p.Count -gt 0) { $code = ConvertFrom-BugcheckValue $p[0] }
                if ($null -eq $code -or $code -eq 0) {
                    $kp0 += $e.Time
                    if ($p.Count -gt 6 -and ([string]$p[6]) -match '^\d+$' -and [long]$p[6] -ne 0) { $kpButton++ }
                } else { $bugTimes += [pscustomobject]@{ Time = $e.Time; Code = $code; Src = 'KP41' } }
            }
            'Unexpected' { $unexpected += $e.Time }
            'Bugcheck' {
                $code = $null; if ($p.Count -gt 0) { $code = ConvertFrom-BugcheckValue $p[0] }
                if ($null -ne $code) { $bugTimes += [pscustomobject]@{ Time = $e.Time; Code = $code; Src = '1001' } }
            }
            { $_ -eq 'GpuReset' -or $_ -eq 'GpuDriver' } {
                $drv = $(if ($k -eq 'GpuReset' -and $p.Count -gt 0) { [string]$p[0] } else { [string]$e.Provider })
                $v = Get-GpuVendorFromDriver $drv; if (-not $v) { $v = 'graphics' }
                if ($k -eq 'GpuReset') { if (-not $gpu.ContainsKey($v)) { $gpu[$v] = @() }; $gpu[$v] += $e.Time }
                else { $gpuDrv += [pscustomobject]@{ Vendor = $v; Time = $e.Time } }
            }
            'Whea' { $wheaErr += $e.Time }
            'WheaCorrected' { $wheaCor += $e.Time }
        }
    }
    # Blue screens: a 1001 and a Kernel-Power 41 with the same code within 30 minutes are one crash.
    $bugList = @()
    foreach ($b in @($bugTimes | Sort-Object { [datetime]$_.Time })) {
        $dup = @($bugList | Where-Object { $_.Code -eq $b.Code -and [math]::Abs((([datetime]$_.Time) - ([datetime]$b.Time)).TotalMinutes) -le 30 })
        if ($dup.Count -eq 0) { $bugList += $b }
    }
    foreach ($b in $bugList) {
        $key = [string]$b.Code
        if (-not $bsod.ContainsKey($key)) { $bsod[$key] = [pscustomobject]@{ Code = [long]$b.Code; Count = 0; Last = $null } }
        $g = $bsod[$key]; $g.Count++; if ($null -eq $g.Last -or [datetime]$b.Time -gt [datetime]$g.Last) { $g.Last = $b.Time }
    }
    # Sudden power cuts: Kernel-Power 41 with code 0, plus 6008 with no Kernel-Power 41 within 15 minutes.
    $allKp = @($kp0) + @($bugTimes | Where-Object { $_.Src -eq 'KP41' } | ForEach-Object { $_.Time })
    $cuts = @($kp0)
    foreach ($u in $unexpected) {
        $near = @($allKp | Where-Object { [math]::Abs((([datetime]$_) - ([datetime]$u)).TotalMinutes) -le 15 })
        if ($near.Count -eq 0) { $cuts += $u }
    }
    # 1.10.0: only Display 4101 is a full GPU driver reset (Windows restarted the driver). The
    # driver's own events (e.g. nvlddmkm 153) with no 4101 within 120 s are only "the driver logged a reset".
    $gpuGroups = @()
    $all4101 = @(); foreach ($v in $gpu.Keys) { $all4101 += @($gpu[$v]) }
    foreach ($v in $gpu.Keys) {
        $inc = @(Get-IncidentTimes $gpu[$v] 120)
        $gpuGroups += [pscustomobject]@{ Vendor = $v; Count = $inc.Count; Last = ($inc | Sort-Object | Select-Object -Last 1) }
    }
    $drvLone = @{}
    foreach ($d in $gpuDrv) {
        $near = @($all4101 | Where-Object { [math]::Abs((([datetime]$_) - ([datetime]$d.Time)).TotalSeconds) -le 120 })
        if ($near.Count -gt 0) { continue }
        if (-not $drvLone.ContainsKey($d.Vendor)) { $drvLone[$d.Vendor] = @() }
        $drvLone[$d.Vendor] += $d.Time
    }
    $drvGroups = @()
    foreach ($v in $drvLone.Keys) {
        $inc = @(Get-IncidentTimes $drvLone[$v] 120)
        $drvGroups += [pscustomobject]@{ Vendor = $v; Count = $inc.Count; Last = ($inc | Sort-Object | Select-Object -Last 1) }
    }
    return [pscustomobject]@{
        Apps       = @($apps.Values | Sort-Object @{ Expression = { $_.Count }; Descending = $true }, @{ Expression = { [datetime]$_.Last }; Descending = $true }, @{ Expression = { [string]$_.App }; Descending = $false })
        BlueScreens = @($bsod.Values | Sort-Object @{ Expression = { $_.Count }; Descending = $true }, @{ Expression = { [long]$_.Code }; Descending = $false })
        PowerCuts  = [pscustomobject]@{ Count = $cuts.Count; Last = (@($cuts) | Sort-Object | Select-Object -Last 1); PowerButton = $kpButton }
        GpuResets  = @($gpuGroups | Sort-Object @{ Expression = { $_.Count }; Descending = $true }, @{ Expression = { [string]$_.Vendor }; Descending = $false })
        GpuDriverLogs = @($drvGroups | Sort-Object @{ Expression = { $_.Count }; Descending = $true }, @{ Expression = { [string]$_.Vendor }; Descending = $false })
        Whea       = [pscustomobject]@{ Errors = $wheaErr.Count; Corrected = $wheaCor.Count; Last = (@($wheaErr) | Sort-Object | Select-Object -Last 1) }
    }
}

# ---------------------------------------------------------------------
#  Plain words
# ---------------------------------------------------------------------
function Get-AppCrashLine($G) {
    $what = $(if ($G.Kind -eq 'AppHang') { 'froze and was closed' } else { 'crashed' })
    $tag = ''
    if ($G.IsGame) { $tag = ' (game)' } elseif ($null -ne $G.PSObject.Properties['IsLauncher'] -and $G.IsLauncher) { $tag = ' (game launcher)' }
    $t = ($G.App + $tag + ' ' + $what + ' ' + (Format-Times $G.Count))
    if ($G.Kind -eq 'AppCrash' -and $G.Module) {
        $t += (' in ' + $G.Module)
        if ($G.Module -ieq $G.App) { $t += ' (its own code)' }
        else { $h = Get-CrashModuleHint $G.Module; if ($h) { $t += (' (' + $h + ')') } }
    }
    $x = Get-CrashExceptionText $G.Code
    if ($x) { $t += (' with ' + $x) }
    $t += (', last on ' + (Format-CrashDate $G.Last) + '.')
    return $t
}

function Get-BlueScreenLine($G) {
    return ('Windows crashed with a blue screen ' + (Format-Times $G.Count) + ', last on ' + (Format-CrashDate $G.Last) + ': ' + (Get-BugcheckText $G.Code) + '.')
}

function Get-PowerCutLine($P) {
    $t = ('The PC turned off without shutting down ' + (Format-Times $P.Count) + ', last on ' + (Format-CrashDate $P.Last) + '. Windows logged no crash code, which means a power loss, a hard reset, or the power button held down.')
    if ($P.PowerButton -gt 0) { $t += (' The power button was pressed ' + (Format-Times $P.PowerButton) + ' just before.') }
    $t += ' If nobody did that, check the power cable and outlet and watch the temperatures; the logs can''t show the exact cause.'
    return $t
}

function Get-GpuResetLine($G) {
    $who = $(if ($G.Vendor -and $G.Vendor -ne 'graphics') { $G.Vendor + ' ' } else { '' })
    return ('The ' + $who + 'GPU driver reset ' + (Format-Times $G.Count) + ', last on ' + (Format-CrashDate $G.Last) + '. The screen may go black for a moment or a game may close. Likely causes: an outdated or buggy driver, overheating, an unstable overclock, or a bug in the game.')
}

function Get-GpuDriverLogLine($G) {
    $who = $(if ($G.Vendor -and $G.Vendor -ne 'graphics') { $G.Vendor + ' ' } else { 'graphics ' })
    return ('The ' + $who + 'driver logged a reset ' + (Format-Times $G.Count) + ', last on ' + (Format-CrashDate $G.Last) + ', but Windows did not record a full GPU driver reset, so this is only a note. If a game froze or closed around then, updating the graphics driver is a good first step.')
}

# 1.10.0: "2 app freezes", "3 app crashes", "2 app crashes and 1 freeze".
function Get-AppMixText([int]$Crashes, [int]$Freezes) {
    if ($Crashes -gt 0 -and $Freezes -gt 0) { return ((Format-Count $Crashes 'app crash' 'app crashes') + ' and ' + (Format-Count $Freezes 'freeze')) }
    if ($Freezes -gt 0) { return (Format-Count $Freezes 'app freeze') }
    return (Format-Count $Crashes 'app crash' 'app crashes')
}

function Get-WheaLine($W) {
    return ('Windows logged ' + (Format-Count $W.Errors 'hardware error') + ' (WHEA), last on ' + (Format-CrashDate $W.Last) + '. These come from the processor, memory or a PCIe device; an unstable overclock or overheating are common causes.')
}

# Verdict: Level, Text (short, for the card), Lines (everything), Sub, Checked.
function Get-CrashVerdict($Scan) {
    $days = 14; if ($Scan -and $Scan.Days) { $days = [int]$Scan.Days }
    $notRead = @()
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Text = 'The crash finder did not run.'; Lines = @(); Sub = ''; Groups = $null; NotChecked = @('everything') } }
    if (-not $Scan.Application -or -not $Scan.Application.Ok) { $notRead += 'the Application log' }
    if (-not $Scan.System -or -not $Scan.System.Ok) { $notRead += 'the System log' }
    $relOk = ($Scan.Reliability -and $Scan.Reliability.Status -eq 'OK')
    $g = Get-CrashGroups $Scan

    $lines = @(); $level = 'Good'
    function Up([string]$L) { if ($L -eq 'Attention' -or ($L -eq 'Look' -and $script:cvLevel -ne 'Attention')) { $script:cvLevel = $L } }
    $script:cvLevel = 'Good'
    foreach ($b in @($g.BlueScreens)) { $lines += (Get-BlueScreenLine $b); Up 'Attention' }
    if ($g.PowerCuts.Count -gt 0) { $lines += (Get-PowerCutLine $g.PowerCuts); if ($g.PowerCuts.Count -ge $global:TK.CrashPowerAttn) { Up 'Attention' } else { Up 'Look' } }
    foreach ($r in @($g.GpuResets)) { $lines += (Get-GpuResetLine $r); if ($r.Count -ge $global:TK.CrashGpuAttn) { Up 'Attention' } else { Up 'Look' } }
    if ($g.Whea.Errors -gt 0) { $lines += (Get-WheaLine $g.Whea); if ($g.Whea.Errors -ge 3) { Up 'Attention' } else { Up 'Look' } }
    $drvLogs = @(); if ($null -ne $g.PSObject.Properties['GpuDriverLogs']) { $drvLogs = @($g.GpuDriverLogs | Where-Object { $_ }) }
    $apps = @($g.Apps)
    $appTotal = [int](($apps | Measure-Object Count -Sum).Sum)
    $repeat = @($apps | Where-Object { $_.Count -ge $global:TK.CrashAppRepeatLook })
    if ($repeat.Count -gt 0 -or $appTotal -ge $global:TK.CrashAppTotalLook) { Up 'Look' }
    $appLines = @($apps | Select-Object -First 8 | ForEach-Object { Get-AppCrashLine $_ })
    if ($apps.Count -gt 8) { $appLines += ('...and ' + (Format-Count ($apps.Count - 8) 'more app') + '.') }
    $level = $script:cvLevel

    $sysQuiet = (@($g.BlueScreens).Count -eq 0 -and $g.PowerCuts.Count -eq 0 -and @($g.GpuResets).Count -eq 0 -and $g.Whea.Errors -eq 0)
    $head = ''
    if ($sysQuiet -and $appTotal -eq 0) {
        $head = ('No game or app crashes, blue screens, sudden power cuts or GPU driver resets in the last ' + $days + ' days.')
    } elseif ($sysQuiet) {
        $nCrash = [int](@($apps | Where-Object { $_.Kind -eq 'AppCrash' }) | Measure-Object Count -Sum).Sum
        $nFreeze = [int](@($apps | Where-Object { $_.Kind -eq 'AppHang' }) | Measure-Object Count -Sum).Sum
        $head = ('No blue screens, sudden power cuts or GPU driver resets in the last ' + $days + ' days. ' + (Get-AppMixText $nCrash $nFreeze) + ' ' + (Select-Plural $appTotal 'was' 'were') + ' logged')
        if ($level -eq 'Good') { $head += ', which is not unusual.' } else { $head += '.' }
    } else {
        $head = ('Last ' + $days + ' days:')
    }
    foreach ($dl in $drvLogs) { $lines += (Get-GpuDriverLogLine $dl) }
    if ($g.Whea.Corrected -gt 0) { $lines += ((Format-Count $g.Whea.Corrected 'corrected hardware error') + ' (WHEA) ' + (Select-Plural $g.Whea.Corrected 'was' 'were') + ' logged and fixed by Windows; that is usually harmless unless it keeps growing.') }

    # Not checked: never Good when something could not be read.
    $nc = @()
    if ($notRead.Count -gt 0) { $nc += ('Could not read ' + ($notRead -join ' or ') + $(if ($Scan.System -and $Scan.System.Error) { ' (' + $Scan.System.Error + ')' } elseif ($Scan.Application -and $Scan.Application.Error) { ' (' + $Scan.Application.Error + ')' } else { '' }) + '.') }
    if (-not $relOk) {
        $why = $(if ($Scan.Reliability -and $Scan.Reliability.Reason) { [string]$Scan.Reliability.Reason } else { 'Reliability Monitor data is missing.' })
        $nc += $why
    }
    if ($nc.Count -gt 0 -and $level -eq 'Good') {
        $level = 'Unknown'
        if ($notRead.Count -gt 0) {
            $head = ('Not checked: ' + ($nc -join ' '))
            if ($appTotal -gt 0) { $head += ' What could be read is listed below.' }
        } elseif ($appTotal -eq 0) {
            $head = ('Nothing showed up in the event logs for the last ' + $days + ' days, but this is not fully checked: ' + ($nc -join ' '))
        } else {
            $head = ('No blue screens, sudden power cuts or GPU driver resets in the event logs for the last ' + $days + ' days, but this is not fully checked: ' + ($nc -join ' '))
        }
    } elseif ($nc.Count -gt 0) {
        $lines += ('Not fully checked: ' + ($nc -join ' '))
    }

    $all = @(); if ($head -and $head -ne ('Last ' + $days + ' days:')) { $all += $head }
    $all += $lines
    if ($appLines.Count -gt 0) { $all += ('Crashes and freezes by app: ' + ($appLines -join ' ')) }
    # Card text: the headline plus the system lines, then the top 3 apps.
    $short = @(); if ($head -and $head -ne ('Last ' + $days + ' days:')) { $short += $head }
    $short += $lines
    if ($appLines.Count -gt 0) { $short += ('By app: ' + ((@($appLines | Select-Object -First 3)) -join ' ')) ; if ($appLines.Count -gt 3) { $short += ('Show all lists ' + (Format-Count ($apps.Count - 3) 'more app') + '.') } }
    $sub = ('Read from Windows'' own event logs' + $(if ($relOk) { ' and Reliability Monitor' } else { '' }) + ', last ' + $days + ' days. Repeats are grouped. Read-only, nothing was changed.')
    return [pscustomobject]@{ Level = $level; Text = ($short -join "`n"); Lines = @($all); Sub = $sub; Groups = $g; NotChecked = @($nc) }
}

function Get-CrashCard($Scan) {
    $v = Get-CrashVerdict $Scan
    $btns = @()
    if (@($v.Lines).Count -gt 1 -or $v.Level -eq 'Look' -or $v.Level -eq 'Attention') { $btns += @{ Text = 'Show all'; Action = 'crash-details'; Kind = 'outline' } }
    if ($v.Level -eq 'Look' -or $v.Level -eq 'Attention') { $btns += @{ Text = 'Open Reliability Monitor'; Action = 'reliability'; Kind = 'outline' } }
    return @{ Title = 'Crashes and freezes'; Level = $v.Level; Text = $v.Text; Sub = $v.Sub; Buttons = $btns; NeedsAdmin = $false }
}

function Show-CrashFinderText {
    Write-Title 'Game and app crash finder (read-only)'
    Write-Info 'Reading the last 14 days of Windows'' own logs. Nothing is changed.'
    $s = Get-CrashScan
    $v = Get-CrashVerdict $s
    Write-Host ''
    $color = 'Gray'
    if ($v.Level -eq 'Good') { $color = 'Green' } elseif ($v.Level -eq 'Look') { $color = 'Yellow' } elseif ($v.Level -eq 'Attention') { $color = 'Red' }
    Write-Host ('  Result: ' + (Get-LevelText $v.Level)) -ForegroundColor $color
    foreach ($l in @($v.Lines)) { Write-Info $l }
    Write-Info $v.Sub
}

# ---------------------------------------------------------------------
#  Sample data (self-test and box tests only; nothing is read)
# ---------------------------------------------------------------------
function New-CrashEvent([string]$Log, [string]$Provider, [int]$Id, [datetime]$Time, $Props = @(), [int]$Level = 2) {
    return [pscustomobject]@{ Time = $Time; Log = $Log; Provider = $Provider; Id = $Id; Level = $Level; Props = @($Props | ForEach-Object { [string]$_ }) }
}
function New-CrashScanSample($AppEvents = @(), $SysEvents = @(), [string]$Reliability = 'OK', [bool]$AppOk = $true, [bool]$SysOk = $true) {
    $rel = [pscustomobject]@{ Status = $Reliability; Reason = ''; Records = @() }
    if ($Reliability -eq 'Off') { $rel.Reason = 'Reliability Monitor has no data for the last 14 days, so Windows is probably not collecting it on this PC.' }
    if ($Reliability -eq 'Error') { $rel.Reason = 'Reliability Monitor could not be read: Access denied.' }
    return [pscustomobject]@{
        Days = 14; TakenAt = '2026-11-18 18:00:00'
        Application = [pscustomobject]@{ Ok = $AppOk; Error = $(if ($AppOk) { '' } else { 'Access is denied' }); Events = @($AppEvents) }
        System = [pscustomobject]@{ Ok = $SysOk; Error = $(if ($SysOk) { '' } else { 'Access is denied' }); Events = @($SysEvents) }
        Reliability = $rel
    }
}
function New-AppCrashEvent([datetime]$Time, [string]$App, [string]$Module, [string]$Code = 'c0000005', [string]$Path = '') {
    if (-not $Path) { $Path = 'C:\Program Files\' + $App }
    return (New-CrashEvent 'Application' 'Application Error' 1000 $Time @($App, '1.0.0.0', '00000000', $Module, '10.0.0.1', '00000000', $Code, '0000000000012345', '1a2b', '01dabc', $Path, ('C:\Windows\System32\' + $Module), 'abcd-1234'))
}
function Get-CrashSamples {
    $now = Get-Date
    $quiet = New-CrashScanSample @() @() 'OK'
    $game = 'C:\Program Files (x86)\Steam\steamapps\common\SampleGame\SampleGame.exe'
    $app = @(
        (New-AppCrashEvent $now.AddDays(-1) 'SampleGame.exe' 'nvwgf2umx.dll' 'c0000005' $game),
        (New-AppCrashEvent $now.AddDays(-3) 'SampleGame.exe' 'nvwgf2umx.dll' 'c0000005' $game),
        (New-AppCrashEvent $now.AddDays(-6) 'SampleGame.exe' 'nvwgf2umx.dll' 'c0000005' $game),
        (New-AppCrashEvent $now.AddDays(-2) 'Discord.exe' 'ntdll.dll' 'c0000409'),
        (New-CrashEvent 'Application' 'Application Hang' 1002 $now.AddDays(-4) @('chrome.exe', '120.0', '4f2c', '01dabc', '4294967295', 'C:\Program Files\Google\Chrome\Application\chrome.exe', 'r-1', '', ''))
    )
    $sys = @(
        (New-CrashEvent 'System' 'Microsoft-Windows-Kernel-Power' 41 $now.AddDays(-5) @('0', '0', '0', '0', '0', 'false', '0') 1),
        (New-CrashEvent 'System' 'EventLog' 6008 $now.AddDays(-5).AddMinutes(1) @('3:14:22 AM', '11/13/2026')),
        (New-CrashEvent 'System' 'Microsoft-Windows-WER-SystemErrorReporting' 1001 $now.AddDays(-2) @('0x00000133 (0x0000000000000001, 0x0000000000001e00, 0xfffff80000000000, 0x0000000000000000)', 'C:\Windows\MEMORY.DMP', 'r-2')),
        (New-CrashEvent 'System' 'Microsoft-Windows-Kernel-Power' 41 $now.AddDays(-2).AddMinutes(-1) @('307', '1', '7680', '0', '0', 'false', '0') 1),
        (New-CrashEvent 'System' 'Display' 4101 $now.AddDays(-1).AddHours(2) @('nvlddmkm', '') 3),
        (New-CrashEvent 'System' 'nvlddmkm' 153 $now.AddDays(-1).AddHours(2).AddSeconds(5) @('\Device\Video3', 'Error occurred on GPUID: 100') 2)
    )
    $mixed = New-CrashScanSample $app $sys 'OK'
    $norel = New-CrashScanSample @() @() 'Off'
    # 1.10.0: two freezes of one game plus a lone NVIDIA driver event (no Display 4101) = Good with a note.
    $rob = 'C:\Program Files (x86)\Steam\steamapps\common\Sample Game\SAMPLE GAME.exe'
    $fz = @(
        (New-CrashEvent 'Application' 'Application Hang' 1002 $now.AddDays(-12) @('SAMPLE GAME.exe', '6000.3', '750', '01dd', '3', $rob, 'r-3', '', '', 'Unknown') 2),
        (New-CrashEvent 'Application' 'Application Hang' 1002 $now.AddDays(-12).AddHours(-6) @('SAMPLE GAME.exe', '6000.3', '28a4', '01dd', '0', $rob, 'r-4', '', '', 'Unknown') 2)
    )
    $lone = @((New-CrashEvent 'System' 'nvlddmkm' 153 $now.AddDays(-8) @('\Device\Video3', 'Error occurred on GPUID: 2b00') 2))
    $freezes = New-CrashScanSample $fz $lone 'OK'
    return @($quiet, $mixed, $norel, $freezes)
}
