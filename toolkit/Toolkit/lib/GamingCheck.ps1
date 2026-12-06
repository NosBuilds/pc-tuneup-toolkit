# =====================================================================
#  GamingCheck.ps1 - Gaming check (new in 1.3.0).
#  Get-GamingCheck is READ-ONLY: monitor refresh rate, RAM speed vs rated,
#  graphics driver, Xbox Game Bar captures, temperatures, power plan and
#  Game Mode. Get-GamingCards turns that into plain-English cards.
#  The only changes offered (each recorded in undo.json, so Undo reverts it):
#    - set a monitor to its highest refresh rate at the current resolution
#    - turn off Xbox Game Bar captures / background recording
#    - High performance power plan, Game Mode on, hardware GPU scheduling (existing Gaming.ps1 code)
#  BIOS (XMP/EXPO) and driver installs are NEVER automated - how-to only.
# =====================================================================

$global:TK.DisplayApiSource = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
namespace NosTK {
    public class DisplayInfo {
        public string DeviceName;
        public string AdapterName;
        public bool Primary;
        public int Width;
        public int Height;
        public int Bits;
        public int CurrentHz;
        public int MaxHz;
    }
    public static class DisplayApi {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        public struct DEVMODE {
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
            public short dmSpecVersion; public short dmDriverVersion; public short dmSize; public short dmDriverExtra;
            public int dmFields;
            public int dmPositionX; public int dmPositionY; public int dmDisplayOrientation; public int dmDisplayFixedOutput;
            public short dmColor; public short dmDuplex; public short dmYResolution; public short dmTTOption; public short dmCollate;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
            public short dmLogPixels; public int dmBitsPerPel; public int dmPelsWidth; public int dmPelsHeight;
            public int dmDisplayFlags; public int dmDisplayFrequency;
            public int dmICMMethod; public int dmICMIntent; public int dmMediaType; public int dmDitherType;
            public int dmReserved1; public int dmReserved2; public int dmPanningWidth; public int dmPanningHeight;
        }
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        public struct DISPLAY_DEVICE {
            public int cb;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
            public int StateFlags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
        }
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        static extern bool EnumDisplayDevices(string lpDevice, uint iDevNum, ref DISPLAY_DEVICE lpDisplayDevice, uint dwFlags);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        static extern bool EnumDisplaySettings(string deviceName, int modeNum, ref DEVMODE devMode);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        static extern int ChangeDisplaySettingsEx(string lpszDeviceName, ref DEVMODE lpDevMode, IntPtr hwnd, uint dwflags, IntPtr lParam);

        const int ENUM_CURRENT_SETTINGS = -1;
        const int DM_BITSPERPEL = 0x40000;
        const int DM_PELSWIDTH = 0x80000;
        const int DM_PELSHEIGHT = 0x100000;
        const int DM_DISPLAYFREQUENCY = 0x400000;

        static DEVMODE NewMode() {
            DEVMODE d = new DEVMODE();
            d.dmDeviceName = "";
            d.dmFormName = "";
            d.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
            return d;
        }

        public static List<DisplayInfo> GetDisplays() {
            List<DisplayInfo> list = new List<DisplayInfo>();
            for (uint i = 0; i < 32; i++) {
                DISPLAY_DEVICE dd = new DISPLAY_DEVICE();
                dd.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
                if (!EnumDisplayDevices(null, i, ref dd, 0)) break;
                if ((dd.StateFlags & 1) == 0) continue;           // not attached to the desktop
                DEVMODE cur = NewMode();
                if (!EnumDisplaySettings(dd.DeviceName, ENUM_CURRENT_SETTINGS, ref cur)) continue;
                int max = cur.dmDisplayFrequency;
                for (int m = 0; m < 20000; m++) {
                    DEVMODE dm = NewMode();
                    if (!EnumDisplaySettings(dd.DeviceName, m, ref dm)) break;
                    if (dm.dmPelsWidth != cur.dmPelsWidth || dm.dmPelsHeight != cur.dmPelsHeight) continue;
                    if (dm.dmBitsPerPel != cur.dmBitsPerPel) continue;
                    if ((dm.dmDisplayFlags & 2) != 0) continue;       // interlaced
                    if (dm.dmDisplayFrequency > max && dm.dmDisplayFrequency < 1000) max = dm.dmDisplayFrequency;
                }
                DisplayInfo info = new DisplayInfo();
                info.DeviceName = dd.DeviceName;
                info.AdapterName = dd.DeviceString;
                info.Primary = (dd.StateFlags & 4) != 0;
                info.Width = cur.dmPelsWidth;
                info.Height = cur.dmPelsHeight;
                info.Bits = cur.dmBitsPerPel;
                info.CurrentHz = cur.dmDisplayFrequency;
                info.MaxHz = max;
                list.Add(info);
            }
            return list;
        }

        // 0 = done, 1 = done but needs a restart, anything else = Windows refused (nothing changed).
        public static int SetRefreshRate(string deviceName, int hz) {
            DEVMODE cur = NewMode();
            if (!EnumDisplaySettings(deviceName, ENUM_CURRENT_SETTINGS, ref cur)) return -99;
            cur.dmDisplayFrequency = hz;
            cur.dmFields = DM_DISPLAYFREQUENCY | DM_PELSWIDTH | DM_PELSHEIGHT | DM_BITSPERPEL;
            int t = ChangeDisplaySettingsEx(deviceName, ref cur, IntPtr.Zero, 2 /* CDS_TEST */, IntPtr.Zero);
            if (t != 0) return t;
            return ChangeDisplaySettingsEx(deviceName, ref cur, IntPtr.Zero, 1 /* CDS_UPDATEREGISTRY */, IntPtr.Zero);
        }
    }
}
'@

function Initialize-DisplayApi {
    if (-not ('NosTK.DisplayApi' -as [type])) { Add-Type -TypeDefinition $global:TK.DisplayApiSource -Language CSharp }
}

# ---------------------------------------------------------------------
#  Read-only collection
# ---------------------------------------------------------------------
function Get-DisplayModes {
    Initialize-DisplayApi
    $list = @([NosTK.DisplayApi]::GetDisplays())
    $names = @()
    try {
        $names = @(Get-CimInstance -Namespace 'root/wmi' -ClassName WmiMonitorID -ErrorAction Stop | Where-Object { $_.Active } | ForEach-Object {
            (($_.UserFriendlyName | Where-Object { $_ -gt 0 } | ForEach-Object { [char]$_ }) -join '').Trim()
        })
    } catch { }
    $out = @()
    $n = 0
    foreach ($d in $list) {
        $n++
        $label = 'Display ' + $n
        if ($list.Count -eq 1 -and $names.Count -eq 1 -and $names[0]) { $label = $names[0] }
        if ($d.Primary -and $list.Count -gt 1) { $label += ' (main)' }
        $out += [pscustomobject]@{ Device = $d.DeviceName; Label = $label; Adapter = $d.AdapterName; Primary = $d.Primary; Width = $d.Width; Height = $d.Height; CurrentHz = $d.CurrentHz; MaxHz = $d.MaxHz }
    }
    return $out
}

function Get-RamSpeedInfo {
    $sticks = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction Stop)
    $rx = '(2133|2400|2666|2667|2800|2933|3000|3200|3333|3466|3600|3733|3800|4000|4133|4266|4400|4600|4800|5200|5600|6000|6200|6400|6600|6800|7000|7200|7600|8000|8400)'
    $list = @()
    foreach ($s in $sticks) {
        $part = ([string]$s.PartNumber).Trim()
        $partMHz = $null
        foreach ($m in [regex]::Matches($part, $rx)) { $v = [int]$m.Value; if ($null -eq $partMHz -or $v -gt $partMHz) { $partMHz = $v } }
        $list += [pscustomobject]@{
            Slot = ([string]$s.DeviceLocator).Trim(); Maker = ([string]$s.Manufacturer).Trim(); Part = $part
            CapacityGB = [math]::Round([double]$s.Capacity / 1GB, 0)
            RatedMHz = $(if ($s.Speed) { [int]$s.Speed } else { $null })
            CurrentMHz = $(if ($s.ConfiguredClockSpeed) { [int]$s.ConfiguredClockSpeed } else { $null })
            PartMHz = $partMHz
        }
    }
    $cur = ($list | Where-Object { $_.CurrentMHz } | Measure-Object CurrentMHz -Minimum).Minimum
    $rated = ($list | Where-Object { $_.RatedMHz } | Measure-Object RatedMHz -Minimum).Minimum
    $part = ($list | Where-Object { $_.PartMHz } | Measure-Object PartMHz -Minimum).Minimum
    return [pscustomobject]@{ Sticks = $list; CurrentMHz = $cur; RatedMHz = $rated; PartMHz = $part; TotalGB = [math]::Round((($list | Measure-Object CapacityGB -Sum).Sum), 0) }
}

function Get-NvidiaFriendlyVersion([string]$Ver) {
    $digits = ($Ver -replace '\.', '')
    if ($digits.Length -ge 5) { $last = $digits.Substring($digits.Length - 5); return ($last.Substring(0, 3) + '.' + $last.Substring(3)) }
    return ''
}

function Get-GpuDriverInfo {
    $out = @()
    foreach ($g in @(Get-CimInstance Win32_VideoController -ErrorAction Stop)) {
        $name = [string]$g.Name
        if ($name -match 'Remote|Virtual|Parsec|Mirror|Meta Virtual|Citrix|DisplayLink') { continue }
        $date = ''; $age = $null
        if ($g.DriverDate) { $date = ([datetime]$g.DriverDate).ToString('yyyy-MM-dd'); $age = [int]((Get-Date) - [datetime]$g.DriverDate).TotalDays }
        $vendor = 'Other'
        if ($name -match 'NVIDIA|GeForce|Quadro|RTX|GTX') { $vendor = 'NVIDIA' } elseif ($name -match 'AMD|Radeon') { $vendor = 'AMD' } elseif ($name -match 'Intel') { $vendor = 'Intel' }
        $friendly = ''
        if ($vendor -eq 'NVIDIA') { $friendly = Get-NvidiaFriendlyVersion ([string]$g.DriverVersion) }
        $out += [pscustomobject]@{ Name = $name; Vendor = $vendor; DriverVersion = [string]$g.DriverVersion; Friendly = $friendly; DriverDate = $date; AgeDays = $age; Url = (Get-GpuVendorUrl $name); Basic = ($name -match 'Microsoft Basic') }
    }
    return $out
}

function Get-GameBarInfo {
    $dvrKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR'
    $cfgKey = 'HKCU:\System\GameConfigStore'
    $cap  = Get-RegValue $dvrKey 'AppCaptureEnabled'
    $hist = Get-RegValue $dvrKey 'HistoricalCaptureEnabled'
    $dvr  = Get-RegValue $cfgKey 'GameDVR_Enabled'
    # Windows treats a missing value as "on" for captures and "off" for background recording.
    $capOn = ($null -eq $cap -or [int]$cap -ne 0)
    $dvrOn = ($null -eq $dvr -or [int]$dvr -ne 0)
    $bgOn  = ($null -ne $hist -and [int]$hist -eq 1)
    return [pscustomobject]@{ AppCapture = $cap; Historical = $hist; GameDVR = $dvr; CapturesOn = ($capOn -and $dvrOn); BackgroundOn = $bgOn }
}

function Find-NvidiaSmi {
    foreach ($p in @((Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'), (Join-Path $env:ProgramFiles 'NVIDIA Corporation\NVSMI\nvidia-smi.exe'))) {
        if ($p -and (Test-Path -LiteralPath $p)) { return $p }
    }
    return $null
}

function Get-TempReadings {
    $r = [ordered]@{ GpuC = $null; GpuName = ''; GpuSource = ''; CpuC = $null; CpuSource = ''; CpuNote = ''; CpuMHz = $null; CpuBaseMHz = $null }
    # CPU speed right now: the same number Task Manager shows (base clock x "% Processor Performance").
    # Built into Windows, no driver needed.
    try {
        $base = [int](@(Get-CimInstance Win32_Processor -ErrorAction Stop)[0].MaxClockSpeed)
        $perf = (Get-Counter '\Processor Information(_Total)\% Processor Performance' -SampleInterval 1 -MaxSamples 2 -ErrorAction Stop).CounterSamples[-1].CookedValue
        if ($base -gt 0 -and $perf -gt 0) { $r.CpuBaseMHz = $base; $r.CpuMHz = [int][math]::Round($base * $perf / 100) }
    } catch { }
    $smi = Find-NvidiaSmi
    if ($smi) {
        try {
            $line = @(& $smi '--query-gpu=name,temperature.gpu' '--format=csv,noheader,nounits' 2>$null) | Select-Object -First 1
            if ($line -match '^(.+),\s*(\d+)\s*$') { $r.GpuName = $matches[1].Trim(); $r.GpuC = [int]$matches[2]; $r.GpuSource = 'nvidia-smi (NVIDIA driver tool)' }
        } catch { }
    }
    # CPU: Windows has no standard CPU-core temperature API. Try the ACPI thermal zone
    # (a motherboard sensor, not the CPU cores). If that is missing, say so honestly.
    $vals = @()
    try {
        $vals = @((Get-Counter '\Thermal Zone Information(*)\Temperature' -ErrorAction Stop).CounterSamples | ForEach-Object { [double]$_.CookedValue - 273.15 })
    } catch { }
    if ($vals.Count -eq 0) {
        try { $vals = @(Get-CimInstance -Namespace 'root/wmi' -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop | ForEach-Object { ([double]$_.CurrentTemperature / 10) - 273.15 }) } catch { }
    }
    $vals = @($vals | Where-Object { $_ -gt 10 -and $_ -lt 110 })
    if ($vals.Count -gt 0) {
        $r.CpuC = [int][math]::Round(($vals | Measure-Object -Maximum).Maximum, 0)
        $r.CpuSource = 'motherboard ACPI sensor'
        $r.CpuNote = 'Approximate: read from a motherboard sensor near the CPU, not the CPU itself.'
    } else {
        $r.CpuNote = 'CPU temperature isn''t available without extra software.'
    }
    return [pscustomobject]$r
}

# Classify a power plan by its well-known GUID first so non-English
# Windows names (for example the German name of High performance) still map correctly.
function Get-PowerPlanKind($Plan) {
    if (-not $Plan) { return 'Other' }
    $guid = ''
    try { $guid = [string]$Plan.Guid } catch { }
    $guid = $guid.ToLowerInvariant()
    if ($global:TK.PlanHighPerf -and $guid -eq [string]$global:TK.PlanHighPerf) { return 'High' }
    if ($global:TK.PlanUltimate -and $guid -eq [string]$global:TK.PlanUltimate) { return 'Ultimate' }
    if ($global:TK.PlanBalanced -and $guid -eq [string]$global:TK.PlanBalanced) { return 'Balanced' }
    $name = ''
    try { $name = [string]$Plan.Name } catch { }
    if ($name -match 'High performance') { return 'High' }
    if ($name -match 'Ultimate') { return 'Ultimate' }
    if ($name -match 'Balanced') { return 'Balanced' }
    if ($name -match 'saver') { return 'Saver' }
    return 'Other'
}

function Get-PowerAndGameMode {
    $plan = Get-ActivePowerPlan
    $gs = Get-GamingStatus
    $gm = Get-RegValue 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled'
    $gameModeOn = ($null -eq $gm -or [int]$gm -eq 1)
    $kind = Get-PowerPlanKind $plan
    $isLaptop = $false
    try { $isLaptop = (@(Get-CimInstance Win32_Battery -ErrorAction Stop | Where-Object { $_ }).Count -gt 0) } catch { }
    $onBattery = $false
    $powerOnline = $null
    try {
        if (Get-Command Read-BatteryStatus -ErrorAction SilentlyContinue) {
            $bst = Read-BatteryStatus
            if ($bst -and $bst.Status -eq 'OK' -and $null -ne $bst.PowerOnline) {
                $powerOnline = [bool]$bst.PowerOnline
                $onBattery = (-not $powerOnline)
            }
        }
    } catch { }
    return [pscustomobject]@{ PlanName = $plan.Name; PlanGuid = $plan.Guid; PlanKind = $kind; GameModeOn = $gameModeOn; GameModeRaw = $gm; Hags = $gs.HardwareGpuScheduling; IsLaptop = $isLaptop; OnBattery = [bool]$onBattery; PowerOnline = $powerOnline }
}

# ---------------------------------------------------------------------
#  Memory Integrity / Virtual Machine Platform (added in 1.6.0). REPORT ONLY.
#  The toolkit never changes these Windows security settings. The card only
#  says what is on and offers a button that opens Windows Security.
# ---------------------------------------------------------------------
$global:TK.CoreIsolationUri = 'windowsdefender://coreisolation'
$global:TK.HvciDocUrl = 'https://learn.microsoft.com/en-us/windows/security/hardware-security/enable-virtualization-based-protection-of-code-integrity'

# Pure: Win32_DeviceGuard values -> On / Off / Unknown.
# SecurityServicesRunning containing 2 = Memory Integrity (HVCI) is running.
function ConvertFrom-DeviceGuard($Dg) {
    if (-not $Dg) { return 'Unknown' }
    $run = @($Dg.SecurityServicesRunning | Where-Object { $null -ne $_ } | ForEach-Object { [int]$_ })
    if ($run -contains 2) { return 'On' }
    return 'Off'
}

# Pure: optional feature install state -> On / Off / Unknown.
# Win32_OptionalFeature.InstallState: 1 = Enabled, 2 = Disabled, 3 = Absent.
# Get-WindowsOptionalFeature .State: Enabled / Disabled / EnablePending / ...
function ConvertFrom-FeatureState($State) {
    if ($null -eq $State) { return 'Unknown' }
    $s = [string]$State
    if ($s -eq '1' -or $s -eq 'Enabled') { return 'On' }
    if ($s -eq 'EnablePending') { return 'On after a restart' }
    if ($s -eq '2' -or $s -eq '3' -or $s -match '^Disabled' -or $s -eq 'DisablePending') { return 'Off' }
    return 'Unknown'
}

function Get-VbsInfo {
    $r = [ordered]@{ MemoryIntegrity = 'Unknown'; VmPlatform = 'Unknown' }
    try {
        $dg = Get-CimInstance -Namespace 'root\Microsoft\Windows\DeviceGuard' -ClassName Win32_DeviceGuard -ErrorAction Stop | Select-Object -First 1
        $r.MemoryIntegrity = ConvertFrom-DeviceGuard $dg
    } catch { }
    $st = $null
    try {
        $f = Get-CimInstance -ClassName Win32_OptionalFeature -Filter "Name='VirtualMachinePlatform'" -ErrorAction Stop | Select-Object -First 1
        if ($f) { $st = $f.InstallState }
    } catch { }
    if ($null -eq $st) {
        try { $f = Get-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -ErrorAction Stop; if ($f) { $st = [string]$f.State } } catch { }
    }
    $r.VmPlatform = ConvertFrom-FeatureState $st
    return [pscustomobject]$r
}

# Neutral wording only. Never advice to change a security setting.
function Get-VbsCard($V) {
    $btns = @(
        @{ Text = 'Open Windows Security'; Action = ('open:' + $global:TK.CoreIsolationUri); Kind = 'outline' },
        @{ Text = 'Microsoft''s page'; Action = ('open:' + $global:TK.HvciDocUrl); Kind = 'outline' }
    )
    if (-not $V) { return (New-GamingCard 'vbs' 'Memory Integrity & VM Platform' 'Unknown' 'Could not read the Memory Integrity or Virtual Machine Platform state.' 'Report only. The toolkit never changes these settings.' $btns '') }
    $mi = [string]$V.MemoryIntegrity; $vm = [string]$V.VmPlatform
    $t = @()
    if ($mi -eq 'Unknown') { $t += 'Memory Integrity: could not be read.' }
    else { $t += ('Memory Integrity: ' + $mi + '. This is a Windows security feature. Microsoft notes it can affect performance in some games.') }
    if ($vm -eq 'Unknown') { $t += 'Virtual Machine Platform: could not be read.' }
    else { $t += ('Virtual Machine Platform: ' + $vm + '. This is a Windows feature used by WSL 2 and some virtual machine tools.') }
    $sub = 'Report only. The toolkit never changes these settings. Windows Security shows them under Device security > Core isolation. The "Microsoft''s page" button opens more detail.'
    $level = 'Info'; if ($mi -eq 'Unknown' -and $vm -eq 'Unknown') { $level = 'Unknown' }
    return (New-GamingCard 'vbs' 'Memory Integrity & VM Platform' $level ($t -join ' ') $sub $btns '')
}

# Everything the Gaming check shows. Read-only; each part fails on its own.
# ---------------------------------------------------------------------
#  3.5.0 / 3.6.0: game-ready extras, report-only. Top background CPU/RAM
#  users are listed only (never closed). Built-in protected items (game
#  launchers and worlds) are marked; extra names can be added in
#  never-touch.txt. A pending Windows Update restart reuses the existing
#  restart-card logic.
# ---------------------------------------------------------------------
function Get-BackgroundUserReason([string]$Name, [string]$Path = '') {
    $hay = (([string]$Name) + ' ' + ([string]$Path))
    if ($Path -and $Path -match '^[A-Za-z]:\\' -and (Get-Command Test-IsProtectedPath -ErrorAction SilentlyContinue)) {
        try { if (Test-IsProtectedPath $Path) { return 'protected folder' } } catch { }
    }
    $hayAlready = (([string]$Name) + ' ' + ([string]$Path))
    try {
        if ($global:TK.PathNeverTouch -and $hayAlready -match $global:TK.PathNeverTouch) { return 'protected folder' }
    } catch { }
    $item = [pscustomobject]@{ Name = $Name; Command = $Path; Kind = 'Process' }
    if (Get-Command Get-StartupProtection -ErrorAction SilentlyContinue) {
        $why = [string](Get-StartupProtection $item)
        if ($why) { return $why }
    }
    try {
        if ($global:TK -and $global:TK.StartupProtected -and ($hay -match $global:TK.StartupProtected)) { return 'security/anti-cheat' }
        if ($global:TK -and $global:TK.StartupKeep -and ($hay -match $global:TK.StartupKeep)) { return 'remote access/VPN' }
        if ($global:TK -and $global:TK.StartupAsk -and ($hay -match $global:TK.StartupAsk)) { return 'game launcher or chat' }
    } catch { }
    return ''
}

function Get-BackgroundUserRows($Top) {
    $rows = New-Object System.Collections.ArrayList
    $paths = @{}
    foreach ($c in @($Top.Cpu)) {
        if (-not $c) { continue }
        $n = [string]$c.Name
        if (-not $n) { continue }
        $path = ''
        try {
            $p = @(Get-Process -Name $n -ErrorAction SilentlyContinue | Where-Object { $_ -and $_.Path }) | Select-Object -First 1
            if ($p) { $path = [string]$p.Path }
        } catch { $path = '' }
        if ($c.PSObject.Properties['Path'] -and [string]$c.Path) { $path = [string]$c.Path }
        $why = Get-BackgroundUserReason $n $path
        $pct = $null
        try { if ($c.PSObject.Properties['Pct']) { $pct = [double]$c.Pct } } catch { }
        $cnt = $null
        try { if ($c.PSObject.Properties['Count']) { $cnt = [int]$c.Count } } catch { }
        [void]$rows.Add([pscustomobject]@{
            Name = $n; Kind = 'cpu'; CpuPct = $pct; RamMB = $null; Count = $cnt
            Path = $path; Protected = [bool]$why; Reason = [string]$why
        })
        $paths[$n] = $path
    }
    $ram = New-Object System.Collections.ArrayList
    foreach ($r in @($Top.Ram)) {
        if (-not $r) { continue }
        $n = [string]$r.Name
        if (-not $n) { continue }
        $path = ''
        if ($paths.ContainsKey($n)) { $path = [string]$paths[$n] }
        elseif ($r.PSObject.Properties['Path'] -and [string]$r.Path) { $path = [string]$r.Path }
        else {
            try {
                $p = @(Get-Process -Name $n -ErrorAction SilentlyContinue | Where-Object { $_ -and $_.Path }) | Select-Object -First 1
                if ($p) { $path = [string]$p.Path }
            } catch { $path = '' }
        }
        $why = Get-BackgroundUserReason $n $path
        $mb = $null
        try { if ($r.PSObject.Properties['MB']) { $mb = [int]$r.MB } } catch { }
        $cnt = $null
        try { if ($r.PSObject.Properties['Count']) { $cnt = [int]$r.Count } } catch { }
        [void]$ram.Add([pscustomobject]@{
            Name = $n; Kind = 'ram'; CpuPct = $null; RamMB = $mb; Count = $cnt
            Path = $path; Protected = [bool]$why; Reason = [string]$why
        })
    }
    return [pscustomobject]@{ Cpu = @($rows); Ram = @($ram) }
}

function Get-BackgroundUsers($Top = $null) {
    $usedLive = $false
    if ($null -eq $Top) {
        if (Get-Command Invoke-Safe -ErrorAction SilentlyContinue) {
            $Top = Invoke-Safe { Get-TopProcesses } ([pscustomobject]@{ Ram = @(); Cpu = @() }) 'Background apps'
        } else {
            try { $Top = Get-TopProcesses } catch { $Top = [pscustomobject]@{ Ram = @(); Cpu = @() } }
        }
        $usedLive = $true
    }
    if (-not $Top) { $Top = [pscustomobject]@{ Ram = @(); Cpu = @() } }
    $split = Get-BackgroundUserRows $Top
    return [pscustomobject]@{
        TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        Cpu = @($split.Cpu)
        Ram = @($split.Ram)
        Live = [bool]$usedLive
        Note = 'Listed only. Nothing is closed automatically. Protected apps are listed and left running.'
    }
}

function New-BackgroundUserSample([string]$Kind = 'mixed') {
    $pyPath = 'C:\Users\Example\AppData\Local\ExampleBot\python.exe'
    $steamPath = 'C:\Program Files (x86)\Steam\steam.exe'
    $cpu = @(
        [pscustomobject]@{ Name = 'chrome'; Pct = 14.2; Count = 12; Path = 'C:\Program Files\Google\Chrome\Application\chrome.exe' },
        [pscustomobject]@{ Name = 'python'; Pct = 8.1; Count = 1; Path = $pyPath },
        [pscustomobject]@{ Name = 'steam'; Pct = 3.0; Count = 1; Path = $steamPath },
        [pscustomobject]@{ Name = 'explorer'; Pct = 1.1; Count = 1; Path = 'C:\Windows\explorer.exe' }
    )
    $ram = @(
        [pscustomobject]@{ Name = 'chrome'; MB = 1800; Count = 12; Path = 'C:\Program Files\Google\Chrome\Application\chrome.exe' },
        [pscustomobject]@{ Name = 'python'; MB = 420; Count = 1; Path = $pyPath },
        [pscustomobject]@{ Name = 'steam'; MB = 350; Count = 1; Path = $steamPath },
        [pscustomobject]@{ Name = 'SearchHost'; MB = 200; Count = 1; Path = 'C:\Windows\SystemApps\SearchHost.exe' }
    )
    if ($Kind -eq 'empty') { $cpu = @(); $ram = @() }
    return (Get-BackgroundUsers ([pscustomobject]@{ Cpu = @($cpu); Ram = @($ram) }))
}

function Format-BackgroundUserLine($Row, [string]$Kind) {
    if (-not $Row) { return '' }
    $n = [string]$Row.Name
    $bit = $n
    if ($Kind -eq 'cpu') {
        $pct = $null
        if ($Row.PSObject.Properties['CpuPct'] -and $null -ne $Row.CpuPct) { $pct = $Row.CpuPct }
        elseif ($Row.PSObject.Properties['Pct']) { $pct = $Row.Pct }
        if ($null -ne $pct) { $bit = $n + ' ' + ('{0:N1}' -f [double]$pct) + '%' }
    } else {
        $mb = $null
        if ($Row.PSObject.Properties['RamMB'] -and $null -ne $Row.RamMB) { $mb = $Row.RamMB }
        elseif ($Row.PSObject.Properties['MB']) { $mb = $Row.MB }
        if ($null -ne $mb) { $bit = $n + ' ' + ([string][int]$mb) + ' MB' }
    }
    $prot = $false
    try { $prot = [bool]$Row.Protected } catch { }
    if (-not $prot) {
        $why = Get-BackgroundUserReason ([string]$Row.Name) $(if ($Row.PSObject.Properties['Path']) { [string]$Row.Path } else { '' })
        if ($why) { $prot = $true }
    }
    if ($prot) { $bit += ' (protected, listed only)' }
    return $bit
}

function Get-BackgroundUserCard($Scan) {
    if (-not $Scan) {
        return (New-GamingCard 'background' 'Background apps (CPU and RAM)' 'Unknown' 'Could not read the apps using CPU and RAM right now.' 'Listed only. Nothing is closed automatically.' @() '')
    }
    $cpuParts = @(); foreach ($r in @($Scan.Cpu) | Select-Object -First 5) { $cpuParts += (Format-BackgroundUserLine $r 'cpu') }
    $ramParts = @(); foreach ($r in @($Scan.Ram) | Select-Object -First 5) { $ramParts += (Format-BackgroundUserLine $r 'ram') }
    $t = ''
    if ($cpuParts.Count -gt 0) { $t += 'Right now the top CPU users are: ' + ($cpuParts -join ', ') + '.' }
    if ($ramParts.Count -gt 0) { if ($t) { $t += ' ' }; $t += 'The top RAM users are: ' + ($ramParts -join ', ') + '.' }
    if (-not $t) { $t = 'No background apps were using measurable CPU or a large amount of RAM right now.' }
    $t += ' Listed only: nothing is closed automatically.'
    $sub = [string]$Scan.Note
    if (-not $sub) { $sub = 'Protected apps are listed and left running. You can add more in never-touch.txt next to the app. This toolkit never ends a process from this list.' }
    return (New-GamingCard 'background' 'Background apps (CPU and RAM)' 'Info' $t $sub @() '')
}

function Get-GamingRestartCard($Scan) {
    $card = $null
    if (Get-Command Get-RestartUpdateCard -ErrorAction SilentlyContinue -CommandType Function) {
        try { $card = Get-RestartUpdateCard $Scan } catch { $card = $null }
    }
    if (-not $card) {
        return (New-GamingCard 'wurestart' 'Restart and failed updates' 'Unknown' 'Could not read whether Windows is waiting to restart for updates.' 'This uses the same restart card as Check this PC. A restart happens only if you choose Restart now and confirm.' @() '')
    }
    $title = [string]$card.Title
    $level = [string]$card.Level
    $text = [string]$card.Text
    $sub = [string]$card.Sub
    $btns = @($card.Buttons)
    if (-not $title) { $title = 'Restart and failed updates' }
    return (New-GamingCard 'wurestart' $title $level $text $sub $btns '')
}

function Get-GamingCheck {
    $r = [ordered]@{ TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); Displays = @(); DisplayError = ''; Ram = $null; RamError = ''; Gpus = @(); GpuError = ''; GameBar = $null; Temps = $null; Power = $null; Board = ''; Vbs = $null; DualGpu = $null; Mouse = $null; BackgroundUsers = $null; RestartUpdates = $null }
    try { $r.Displays = @(Get-DisplayModes) } catch { $r.DisplayError = (([string]$_.Exception.Message) -split "`r?`n")[0] }
    try { $r.Ram = Get-RamSpeedInfo } catch { $r.RamError = (([string]$_.Exception.Message) -split "`r?`n")[0] }
    try { $r.Gpus = @(Get-GpuDriverInfo) } catch { $r.GpuError = (([string]$_.Exception.Message) -split "`r?`n")[0] }
    try { $r.GameBar = Get-GameBarInfo } catch { }
    try { $r.Temps = Get-TempReadings } catch { }
    try { $r.Power = Get-PowerAndGameMode } catch { }
    try { $r.Vbs = Get-VbsInfo } catch { }
    try { $r.DualGpu = Get-DualGpuInfo } catch { }
    try { $r.Mouse = Get-MouseAccelInfo } catch { }
    try { $b = Get-CimInstance Win32_BaseBoard -ErrorAction Stop; $r.Board = ((([string]$b.Manufacturer) + ' ' + ([string]$b.Product)).Trim()) } catch { }
    try { $r.BackgroundUsers = Get-BackgroundUsers } catch { $r.BackgroundUsers = $null }
    try { if (Get-Command Get-RestartUpdateScan -ErrorAction SilentlyContinue) { $r.RestartUpdates = Get-RestartUpdateScan } } catch { $r.RestartUpdates = $null }
    return [pscustomobject]$r
}

# ---------------------------------------------------------------------
#  Plain-English cards (shared by the window and the text menu)
#  Level: Good | Look | Attention | Unknown
#  Buttons: @{ Text; Action; Kind = 'red'|'outline' }
#  Fix: id used by "Apply safe fixes" ('refresh', 'gamebar') or ''
# ---------------------------------------------------------------------
function New-GamingCard([string]$Id, [string]$Title, [string]$Level, [string]$Text, [string]$Sub, $Buttons, [string]$Fix) {
    return [pscustomobject]@{ Id = $Id; Title = $Title; Level = $Level; Text = $Text; Sub = $Sub; Buttons = @($Buttons); Fix = $Fix }
}

function Get-GamingCards($C) {
    $cards = @()

    # 1) Refresh rate
    $slow = @(@($C.Displays) | Where-Object { $_ -and $_.MaxHz -gt $_.CurrentHz })
    if (@($C.Displays).Count -eq 0) {
        $t = 'Could not read the monitor settings.'; if ($C.DisplayError) { $t += ' (' + $C.DisplayError + ')' }
        $cards += New-GamingCard 'refresh' 'Monitor refresh rate' 'Unknown' $t '' @() ''
    } elseif ($slow.Count -gt 0) {
        $parts = @(); foreach ($d in $slow) { $parts += ('{0} can do {1} Hz but is running at {2} Hz.' -f $d.Label, $d.MaxHz, $d.CurrentHz) }
        $hz = ($slow | ForEach-Object { [string]$_.MaxHz + ' Hz' }) -join ' / '
        $cards += New-GamingCard 'refresh' 'Monitor refresh rate' 'Look' ($parts -join ' ') 'Checked at the current resolution. After switching, you have 15 seconds to keep the change or go back.' @(@{ Text = ('Switch to ' + $hz); Action = 'fix:refresh'; Kind = 'red' }) 'refresh'
    } else {
        $parts = @(); foreach ($d in @($C.Displays)) { $parts += ('{0}: {1} Hz at {2}x{3}' -f $d.Label, $d.CurrentHz, $d.Width, $d.Height) }
        $cards += New-GamingCard 'refresh' 'Monitor refresh rate' 'Good' ('Each monitor is running at its highest refresh rate. ' + ($parts -join '; ') + '.') '' @() ''
    }

    # 2) RAM speed / XMP
    $ram = $C.Ram
    if (-not $ram -or -not $ram.CurrentMHz) {
        $cards += New-GamingCard 'ram' 'RAM speed (XMP)' 'Unknown' 'Windows did not report the RAM speed.' '' @(@{ Text = 'How to turn on XMP'; Action = 'xmp'; Kind = 'outline' }) ''
    } else {
        $best = [int]$ram.RatedMHz; $from = 'the sticks are rated for'
        if ($ram.PartMHz -and [int]$ram.PartMHz -gt $best) { $best = [int]$ram.PartMHz; $from = 'the part number is rated for' }
        $sticks = @($ram.Sticks)
        $kit = ('{0} x {1} GB ({2} GB total)' -f $sticks.Count, $sticks[0].CapacityGB, $ram.TotalGB)
        if ($best -gt 0 -and [int]$ram.CurrentMHz -lt ($best - 50)) {
            $cards += New-GamingCard 'ram' 'RAM speed (XMP)' 'Look' ('RAM is running at {0} MHz, but {1} {2} MHz. Turning on XMP (EXPO or DOCP on some boards) in the BIOS fixes this. {3}.' -f $ram.CurrentMHz, $from, $best, $kit) 'This toolkit never changes BIOS settings for you.' @(@{ Text = 'How to turn on XMP'; Action = 'xmp'; Kind = 'outline' }) ''
        } else {
            $cards += New-GamingCard 'ram' 'RAM speed (XMP)' 'Good' ('Running at its full rated speed of {0} MHz. {1}.' -f $ram.CurrentMHz, $kit) ('Part number: ' + $sticks[0].Part) @() ''
        }
    }

    # 3) Graphics driver
    $gpus = @(@($C.Gpus) | Where-Object { $_ })
    if ($gpus.Count -eq 0) {
        $cards += New-GamingCard 'gpu' 'Graphics driver' 'Unknown' 'No graphics card info.' '' @() ''
    } else {
        $level = 'Good'; $parts = @(); $btns = @()
        foreach ($g in $gpus) {
            if ($g.Basic) { $level = 'Attention'; $parts += 'No real graphics driver is installed (Microsoft Basic Display Adapter).'; continue }
            $v = $g.DriverVersion; if ($g.Friendly) { $v = $g.Friendly }
            $t = $g.Name + ': driver ' + $v
            if ($null -ne $g.AgeDays) {
                $months = [int][math]::Floor($g.AgeDays / 30.4)
                $ageTxt = $(if ($months -lt 1) { 'under a month old' } elseif ($months -eq 1) { 'about 1 month old' } else { 'about ' + $months + ' months old' })
                $dd = [string]$g.DriverDate; try { $dd = ([datetime]::ParseExact($dd, 'yyyy-MM-dd', $null)).ToString('MMM d, yyyy', [Globalization.CultureInfo]::InvariantCulture) } catch { }
                $t += ', dated ' + $dd + ' (' + $ageTxt + ')'
                $l = 'Good'; if ($g.AgeDays -gt 365) { $l = 'Attention' } elseif ($g.AgeDays -gt 180) { $l = 'Look' }
                if ($l -eq 'Attention' -or ($l -eq 'Look' -and $level -eq 'Good')) { $level = $l }
            }
            $parts += ($t + '.')
            if ($g.Vendor -ne 'Other' -and -not (@($btns | Where-Object { $_.Action -eq ('open:' + $g.Url) }).Count)) {
                $btns += @{ Text = ('Open ' + $g.Vendor + ' download page'); Action = ('open:' + $g.Url); Kind = 'outline' }
            }
        }
        $sub = 'To check for a newer driver, open the official download page. The toolkit never installs drivers for you.'
        $cards += New-GamingCard 'gpu' 'Graphics driver' $level ($parts -join ' ') $sub $btns ''
    }

    # 4) Xbox Game Bar captures
    $gb = $C.GameBar
    if (-not $gb) {
        $cards += New-GamingCard 'gamebar' 'Overlays & recording' 'Unknown' 'Could not read the Xbox Game Bar settings.' '' @() ''
    } elseif ($gb.BackgroundOn) {
        $cards += New-GamingCard 'gamebar' 'Overlays & recording' 'Look' 'Xbox Game Bar background recording is on. Windows keeps recording your game so it can save the last few minutes, which can lower FPS and cause stutter.' 'Discord, Steam and NVIDIA overlays are not changed. You can switch it back from Undo.' @(@{ Text = 'Turn off'; Action = 'fix:gamebar'; Kind = 'red' }) 'gamebar'
    } elseif ($gb.CapturesOn) {
        $cards += New-GamingCard 'gamebar' 'Overlays & recording' 'Look' 'Xbox Game Bar captures are on. They only record when you ask (Win+Alt+R), so the impact is small. Turn them off if you never record with Game Bar.' 'Discord, Steam and NVIDIA overlays are not changed. You can switch it back from Undo.' @(@{ Text = 'Turn off'; Action = 'fix:gamebar'; Kind = 'red' }) 'gamebar'
    } else {
        $cards += New-GamingCard 'gamebar' 'Overlays & recording' 'Good' 'Xbox Game Bar captures and background recording are off.' '' @() ''
    }

    # 5) Temperatures
    $tp = $C.Temps
    if (-not $tp) {
        $cards += New-GamingCard 'temps' 'Temperatures' 'Unknown' 'Could not read any temperatures.' '' @() ''
    } else {
        $deg = [string][char]176 + 'C'
        $bits = @(); $level = 'Unknown'
        if ($null -ne $tp.GpuC) {
            $level = 'Good'; if ($tp.GpuC -ge 90) { $level = 'Attention' } elseif ($tp.GpuC -ge 83) { $level = 'Look' }
            if ($level -eq 'Good') { $bits += ('GPU is at ' + $tp.GpuC + $deg + ', which is normal.') }
            else { $bits += ('GPU is at ' + $tp.GpuC + $deg + ', which is hot. Check the fans and clean out any dust.') }
        } else { $bits += 'GPU temperature can only be read on NVIDIA cards.' }
        if ($tp.CpuMHz) { $bits += ('CPU is running at ' + ('{0:0.0}' -f ($tp.CpuMHz / 1000)) + ' GHz (base speed ' + ('{0:0.0}' -f ($tp.CpuBaseMHz / 1000)) + ' GHz).') }
        if ($null -ne $tp.CpuC) { $bits += ('A motherboard sensor near the CPU reads ' + $tp.CpuC + $deg + '.') }
        $text = $bits -join ' '
        $sub = 'Measured just now, not while gaming.'
        if ($null -ne $tp.CpuC) { $sub += ' ' + [string]$tp.CpuNote } else { $sub += ' CPU temperature can''t be read without extra software.' }
        $cards += New-GamingCard 'temps' 'Temperatures' $level $text $sub.Trim() @() ''
    }

    # 6) Power plan & Game Mode
    $pw = $C.Power
    if (-not $pw) {
        $cards += New-GamingCard 'power' 'Power plan & Game Mode' 'Unknown' 'Could not read the power plan.' '' @() ''
    } else {
        $level = 'Good'; $btns = @()
        $planTxt = 'The ' + $pw.PlanName + ' power plan is active'
        if ($pw.PlanKind -eq 'Saver') { $level = 'Look'; $planTxt += ' (it slows the PC down to save power)' }
        $gmTxt = $(if ($pw.GameModeOn) { 'Game Mode is on' } else { 'Game Mode is off' })
        if (-not $pw.GameModeOn) { $level = 'Look'; $btns += @{ Text = 'Turn on Game Mode'; Action = 'fix:gamemode'; Kind = 'red' } }
        $sub = ''
        $onBat = $false
        try { if ($pw.PSObject.Properties['OnBattery']) { $onBat = [bool]$pw.OnBattery } } catch { }
        if ($pw.PlanKind -eq 'Balanced' -or $pw.PlanKind -eq 'Saver' -or $pw.PlanKind -eq 'Other') {
            if ($onBat) {
                $sub = 'High performance is not recommended while this PC is on battery. Leave the plan as it is, or plug in first.'
            } else {
                $btns += @{ Text = 'Use High performance'; Action = 'fix:powerplan'; Kind = 'outline' }
                if ($pw.PlanKind -eq 'Balanced') { $sub = 'Balanced is fine for most PCs. High performance can help a little in games' + $(if ($pw.IsLaptop) { ', but drains a laptop battery faster. Use it when plugged in.' } else { '.' }) }
            }
        } elseif ($onBat -and $pw.PlanKind -eq 'High') {
            $sub = 'High performance uses more battery. This toolkit will not recommend it while you are on battery, and it will not change the plan by itself.'
        }
        $cards += New-GamingCard 'power' 'Power plan & Game Mode' $level ($planTxt + ', and ' + $gmTxt + '.') $sub $btns ''
    }

    # 7) Hardware-accelerated GPU scheduling
    $hags = $null
    try { $hags = Test-HagsSupport } catch { }
    $hwVal = $null
    if ($pw) { $hwVal = [string]$pw.Hags }
    if (-not $hags) {
        $cards += New-GamingCard 'hags' 'GPU scheduling' 'Unknown' 'Could not check hardware-accelerated GPU scheduling.' '' @() ''
    } elseif (-not $hags.Supported) {
        $cards += New-GamingCard 'hags' 'GPU scheduling' 'Good' ('Not turned on: ' + $hags.Reason) 'This setting needs a recent Windows 10/11 build and a WDDM 2.7 or newer driver. The toolkit never installs drivers.' @() ''
    } elseif ($hwVal -eq 'On') {
        $cards += New-GamingCard 'hags' 'GPU scheduling' 'Good' 'Hardware-accelerated GPU scheduling is on.' 'A restart is needed after you change this. Undo can turn it back off.' @() ''
    } else {
        $cards += New-GamingCard 'hags' 'GPU scheduling' 'Look' 'Hardware-accelerated GPU scheduling is off. Turning it on can smooth frame times a little on newer cards. It needs a restart.' ($hags.Reason + ' If a game stutters afterwards, use Undo and restart.') @(@{ Text = 'Turn on'; Action = 'fix:hags'; Kind = 'red' }) 'hags'
    }

    # 8) Memory Integrity / Virtual Machine Platform (1.6.0, report only)
    $vbs = $null; if ($null -ne $C.PSObject.Properties['Vbs']) { $vbs = $C.Vbs }
    $cards += Get-VbsCard $vbs

    # 9) Strong GPU for games (1.6.0 batch 2): only on PCs with both kinds of GPU
    if ($null -ne $C.PSObject.Properties['DualGpu']) { $dg = Get-DualGpuCard $C.DualGpu; if ($dg) { $cards += $dg } }
    # 10) Mouse acceleration (1.8.0): read-only state; turning it off is optional and never a safe fix.
    if ($null -ne $C.PSObject.Properties['Mouse']) { $cards += (Get-MouseAccelCard $C.Mouse) }
    # 11) 3.5.0: background CPU/RAM users, report-only (never a safe fix, never killed).
    $bg = $null
    if ($null -ne $C.PSObject.Properties['BackgroundUsers']) { $bg = $C.BackgroundUsers }
    $cards += (Get-BackgroundUserCard $bg)
    # 12) 3.5.0: pending Windows Update restart, reusing the existing restart card.
    $ru = $null
    if ($null -ne $C.PSObject.Properties['RestartUpdates']) { $ru = $C.RestartUpdates }
    $cards += (Get-GamingRestartCard $ru)
    return $cards
}

# ---------------------------------------------------------------------
#  Fixes (each one makes sure a restore point exists and records undo)
# ---------------------------------------------------------------------
# Returns the undo entry (with .Id) or $null.
function Set-DisplayMaxRefresh($D) {
    Initialize-DisplayApi
    $e = [pscustomobject]@{ Type = 'RefreshRate'; Label = ('Refresh rate ' + $D.Label + ' ' + $D.CurrentHz + ' Hz -> ' + $D.MaxHz + ' Hz'); Device = [string]$D.Device; OriginalHz = [int]$D.CurrentHz; NewHz = [int]$D.MaxHz; Width = [int]$D.Width; Height = [int]$D.Height }
    try {
        Add-UndoEntry $e
    } catch {
        Write-Bad ('Could not save the undo record, so the refresh rate was left as is. ' + $_.Exception.Message)
        return $null
    }
    $code = [NosTK.DisplayApi]::SetRefreshRate([string]$D.Device, [int]$D.MaxHz)
    if ($code -ne 0 -and $code -ne 1) {
        Remove-UndoEntryById $e.Id
        Write-Bad ('Windows would not switch ' + $D.Label + ' to ' + $D.MaxHz + ' Hz (code ' + $code + '). Nothing changed.')
        return $null
    }
    Add-Action 'Gaming' ('Set ' + $D.Label + ' to ' + $D.MaxHz + ' Hz (was ' + $D.CurrentHz + ' Hz)') 'Undo option in this toolkit, or Settings > System > Display > Advanced display > Refresh rate'
    Write-Good ($D.Label + ' is now at ' + $D.MaxHz + ' Hz.')
    return $e
}

function Disable-GameBarCaptures {
    $dvrKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR'
    $cfgKey = 'HKCU:\System\GameConfigStore'
    $done = @()
    $gb = Get-GameBarInfo
    if ($gb.BackgroundOn) { [void](Set-RegDwordWithUndo $dvrKey 'HistoricalCaptureEnabled' 0 'Game Bar background recording'); $done += 'background recording' }
    if ($null -eq $gb.AppCapture -or [int]$gb.AppCapture -ne 0) { [void](Set-RegDwordWithUndo $dvrKey 'AppCaptureEnabled' 0 'Game Bar captures'); $done += 'captures' }
    if ($null -eq $gb.GameDVR -or [int]$gb.GameDVR -ne 0) { [void](Set-RegDwordWithUndo $cfgKey 'GameDVR_Enabled' 0 'Game DVR'); if ($done -notcontains 'captures') { $done += 'captures' } }
    if ($done.Count -eq 0) { Write-Good 'Game Bar captures were already off.'; return }
    Add-Action 'Gaming' ('Turned off Xbox Game Bar ' + ($done -join ' and ')) 'Undo option in this toolkit, or Settings > Gaming > Captures'
    Write-Good ('Turned off Xbox Game Bar ' + ($done -join ' and ') + '.')
}

# ---------------------------------------------------------------------
#  Text menu version (read-only)
# ---------------------------------------------------------------------
function Show-GamingCheckText {
    Write-Title 'Gaming check (read-only)'
    Write-Info 'Reading monitor, RAM, graphics driver, Game Bar, temperatures and power settings...'
    $c = Get-GamingCheck
    foreach ($card in @(Get-GamingCards $c)) {
        $line = ('{0,-24} {1}' -f $card.Title, (Get-LevelText $card.Level))
        $color = 'Gray'
        if ($card.Level -eq 'Good') { $color = 'Green' } elseif ($card.Level -eq 'Look') { $color = 'Yellow' } elseif ($card.Level -eq 'Attention') { $color = 'Red' }
        Write-Host ''
        Write-Host ('  ' + $line) -ForegroundColor $color
        Write-Info ('  ' + $card.Text)
        if ($card.Sub) { Write-Info ('  ' + $card.Sub) }
        # Text mode has no buttons, so web links are printed instead.
        foreach ($b in @($card.Buttons | Where-Object { $_ -and [string]$_.Action -like 'open:http*' })) { Write-Info ('  ' + $b.Text + ': ' + ([string]$b.Action).Substring(5)) }
    }
    Write-Host ''
    Write-Info 'To apply the safe fixes (refresh rate, Game Bar) use the window version: Start.cmd > Gaming boost.'
}

# =====================================================================
#  Use the strong GPU for games (added in 1.6.0, batch 2).
#  Only offered when the PC has one built-in (integrated) GPU AND one
#  separate (discrete) GPU. Report first: every game is listed unticked
#  with the exact program path that would be written.
#  The change: HKCU\Software\Microsoft\DirectX\UserGpuPreferences,
#  value name = the game's .exe path, data "GpuPreference=2;" - the same
#  value Windows Settings > System > Display > Graphics writes. Microsoft
#  does not document this format; it is described by third parties only.
#  Per user, no admin. Each write records undo first. A value the user set
#  to 1 (power saving) is never touched, and other flags are kept.
# =====================================================================
$global:TK.GpuPrefKey = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
$global:TK.GpuPrefGlobalName = 'DirectXUserGlobalSettings'
$global:TK.GraphicsSettingsUri = 'ms-settings:display-advancedgraphics-default'
$global:TK.GpuClassKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
$global:TK.GpuVirtualRx = 'Remote|Virtual|Parsec|Mirror|Meta Virtual|Citrix|DisplayLink|Microsoft Basic|Hyper-V|VMware|VirtualBox|spacedesk|Duet|Splashtop|IddSample|Indirect Display|Oculus|Virtual Desktop'
# Program names never written: launchers, anti-cheat, installers, updaters, crash tools.
$global:TK.GpuExeExcludeRx = '^(steam|steamwebhelper|steamservice|epicgameslauncher|epicwebhelper|riotclientservices|riotclientux|riotclientuxrender|riotclientcrashhandler|leagueclient|leagueclientux|leagueclientuxrender|battle\.net|battle\.net launcher|agent|eadesktop|eabackgroundservice|origin|originwebhelperservice|galaxyclient|galaxyclient helper|gogalaxy|ubisoftconnect|upc|uplaywebcore|ubisoftgamelauncher|rockstarservice|launcher|launcherpatcher|playgtav|socialclubhelper|xboxpcapp|gamingservices|bsglauncher|vgc|vgtray|vgk|easyanticheat.*|start_protected_game|beservice.*|battleye.*|be_launcher|eaanticheat.*|pnkbstr.*|xigncode.*|nprotect.*|gameguard.*|gamemon.*|mhyprot.*|faceit.*|esea.*|unins.*|setup.*|.*install.*|.*update.*|.*patch.*|crashreport.*|crashpad.*|.*crashhandler.*|unitycrashhandler.*|ue4prereqsetup.*|ueprereqsetup.*|vc_?redist.*|dxsetup|dxwebsetup|dotnet.*|.*redist.*|.*benchmark.*|cefprocess|.*webhelper|.*helper|.*reporter.*|.*service)$'
# Known main programs (relative to the game folder) where the obvious exe is not the game.
$global:TK.KnownGameExes = @(
    @{ Folder = '^League of Legends$'; Rel = 'Game\League of Legends.exe' },
    @{ Folder = '^VALORANT$'; Rel = 'live\ShooterGame\Binaries\Win64\VALORANT-Win64-Shipping.exe' },
    @{ Folder = '^Fortnite$'; Rel = 'FortniteGame\Binaries\Win64\FortniteClient-Win64-Shipping.exe' },
    @{ Folder = '^Escape from Tarkov$'; Rel = 'EscapeFromTarkov.exe' },
    @{ Folder = '^Grand Theft Auto V( Legacy| Enhanced)?$'; Rel = 'GTA5.exe' },
    @{ Folder = '^Counter-Strike Global Offensive$'; Rel = 'game\bin\win64\cs2.exe' }
)

# ---------- Detecting the two GPUs ----------
function Test-IsVirtualGpu($G) {
    $name = [string]$G.Name
    if ($name -match $global:TK.GpuVirtualRx) { return $true }
    $pnp = [string]$G.PNPDeviceID
    if ($pnp -and $pnp -notmatch '^PCI\\') { return $true }
    return $false
}

function Get-GpuVendor($G) {
    $pnp = [string]$G.PNPDeviceID; $name = [string]$G.Name
    if ($pnp -match 'VEN_10DE' -or $name -match 'NVIDIA|GeForce|Quadro|RTX|GTX') { return 'NVIDIA' }
    if ($pnp -match 'VEN_1002' -or $name -match '\bAMD\b|Radeon') { return 'AMD' }
    if ($pnp -match 'VEN_8086' -or $name -match 'Intel') { return 'Intel' }
    if ($pnp -match 'VEN_5143|VEN_QCOM' -or $name -match 'Qualcomm|Adreno') { return 'Qualcomm' }
    return 'Other'
}

# 64-bit video memory from the display driver's registry key (AdapterRAM caps at 4 GB).
function Get-GpuRegistryMemory([string]$PnpId) {
    if (-not $PnpId) { return $null }
    $pnp = $PnpId.ToLowerInvariant()
    foreach ($sub in @(Get-RegSubKeyNames $global:TK.GpuClassKey)) {
        if ([string]$sub -notmatch '^\d{4}$') { continue }
        $k = $global:TK.GpuClassKey + '\' + $sub
        $mid = ([string](Get-RegValue $k 'MatchingDeviceId')).ToLowerInvariant()
        if (-not $mid -or -not $pnp.StartsWith($mid)) { continue }
        $v = Get-RegValue $k 'HardwareInformation.qwMemorySize'
        if ($null -eq $v) { $v = Get-RegValue $k 'HardwareInformation.MemorySize' }
        # A REG_BINARY comes back from a function as object[] (PowerShell unrolls byte[]).
        if ($v -is [array] -and -not ($v -is [byte[]]) -and @($v | Where-Object { $_ -isnot [byte] }).Count -eq 0) { $v = [byte[]]$v }
        if ($v -is [byte[]]) { if ($v.Length -ge 8) { $v = [BitConverter]::ToUInt64($v, 0) } elseif ($v.Length -ge 4) { $v = [BitConverter]::ToUInt32($v, 0) } else { $v = $null } }
        if ($null -ne $v) { try { return [double]$v } catch { } }
    }
    return $null
}

# Dedicated video memory in bytes. AdapterRAM is a 32-bit number, so at
# about 4 GB (or when missing) the 64-bit registry value is used instead.
function Get-GpuDedicatedBytes($G) {
    $ram = $null; try { if ($null -ne $G.AdapterRAM) { $ram = [double]$G.AdapterRAM } } catch { }
    if ($null -eq $ram -or $ram -le 0 -or $ram -ge 4290000000) {
        $reg = Get-GpuRegistryMemory ([string]$G.PNPDeviceID)
        if ($null -ne $reg -and $reg -gt 0) { return [pscustomobject]@{ Bytes = $reg; Source = 'registry' } }
    }
    return [pscustomobject]@{ Bytes = $ram; Source = 'AdapterRAM' }
}

# Integrated / Discrete / Unknown.
function Get-GpuKind($G, $DedicatedBytes) {
    $v = Get-GpuVendor $G; $n = [string]$G.Name
    switch ($v) {
        'NVIDIA'   { return 'Discrete' }
        'Qualcomm' { return 'Integrated' }
        'Intel'    { if ($n -match 'Arc(\(TM\))?\s+[AB]\d{3}') { return 'Discrete' }; return 'Integrated' }
        'AMD' {
            if ($n -match 'RX\s*\d{3,4}|Radeon\s*Pro|Radeon\s*VII|FirePro|\bR[79]\s+\d{3}') { return 'Discrete' }
            if ($n -match 'Radeon(\(TM\))?\s+Graphics\s*$|Vega\s+\d+\s+Graphics|Radeon(\(TM\))?\s+\d{3}M\b') { return 'Integrated' }
        }
    }
    if ($null -ne $DedicatedBytes -and [double]$DedicatedBytes -gt 0) { if ([double]$DedicatedBytes -ge 2GB) { return 'Discrete' } else { return 'Integrated' } }
    return 'Unknown'
}

# Read-only. Show = $true only with at least one integrated AND one discrete working GPU.
function Get-DualGpuInfo($Controllers = $null) {
    if ($null -eq $Controllers) { $Controllers = @(Get-CimInstance Win32_VideoController -ErrorAction Stop) }
    $gpus = @()
    foreach ($g in @($Controllers)) {
        if (-not $g -or (Test-IsVirtualGpu $g)) { continue }
        if ($null -ne $g.PSObject.Properties['ConfigManagerErrorCode'] -and $null -ne $g.ConfigManagerErrorCode -and [int]$g.ConfigManagerErrorCode -ne 0) { continue }
        if ($null -ne $g.PSObject.Properties['Status'] -and $g.Status -and [string]$g.Status -ne 'OK') { continue }
        $mem = Get-GpuDedicatedBytes $g
        $gpus += [pscustomobject]@{ Name = ([string]$g.Name).Trim(); Vendor = (Get-GpuVendor $g); Kind = (Get-GpuKind $g $mem.Bytes); MemoryBytes = $mem.Bytes; MemorySource = $mem.Source }
    }
    $int = @($gpus | Where-Object { $_.Kind -eq 'Integrated' }); $dis = @($gpus | Where-Object { $_.Kind -eq 'Discrete' })
    return [pscustomobject]@{ Gpus = $gpus; Show = ($int.Count -ge 1 -and $dis.Count -ge 1); Integrated = @($int | ForEach-Object { $_.Name }); Discrete = @($dis | ForEach-Object { $_.Name }) }
}

# ---------- Finding each game's main program ----------
# The global Graphics default (windowed-game optimizations / Auto HDR) lives
# on this special value name in the same key. The GPU-preference writer must
# never treat it as a game exe or write to it.
function Test-IsGpuPrefGlobalName([string]$Name) {
    return ([string]$Name -ieq $global:TK.GpuPrefGlobalName)
}

function Test-IsExcludedGameExe([string]$Path) {
    $leaf = ($Path -split '[\\/]')[-1]
    $base = [IO.Path]::GetFileNameWithoutExtension($leaf).ToLowerInvariant()
    if ($leaf -notmatch '(?i)\.exe$') { return $true }
    return [bool]($base -match $global:TK.GpuExeExcludeRx)
}

# True when $Exe is a plain .exe path inside $Folder (Windows-style, no '..').
function Test-ExeInsideFolder([string]$Exe, [string]$Folder) {
    if (-not $Exe -or -not $Folder) { return $false }
    if ($Exe -match '\.\.|[*?"<>|]' -or $Exe -notmatch '(?i)\.exe$') { return $false }
    $f = $Folder.TrimEnd('\', '/')
    return $Exe.StartsWith($f + '\', [StringComparison]::OrdinalIgnoreCase) -or $Exe.StartsWith($f + '/', [StringComparison]::OrdinalIgnoreCase)
}

# .exe files under a folder, at most $Depth levels deep, never following links.
# Returns FullName + Length. Kept separate so tests can stand in for it.
function Get-GameExeFiles([string]$Path, [int]$Depth = 3) {
    $out = @()
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $out }
    if (Test-IsReparsePoint $Path) { return $out }
    $level = @($Path)
    for ($i = 0; $i -le $Depth -and $level.Count -gt 0; $i++) {
        $next = @()
        foreach ($dir in $level) {
            foreach ($f in @(Get-ChildItem -LiteralPath $dir -Force -File -Filter '*.exe' -ErrorAction SilentlyContinue)) { $out += [pscustomobject]@{ FullName = $f.FullName; Length = [double]$f.Length } }
            if ($i -lt $Depth) { foreach ($s in @(Get-ChildItem -LiteralPath $dir -Force -Directory -ErrorAction SilentlyContinue)) { if (-not ($s.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $next += $s.FullName } } }
        }
        $level = $next
    }
    return $out
}

function Test-GameExeExists([string]$Path) { return (Test-Path -LiteralPath $Path -PathType Leaf) }

# GOG: goggame-*.info "playTasks" entry marked isPrimary. Returns a relative path or ''.
function Get-GogPrimaryExe([string]$Folder) {
    try {
        foreach ($f in @(Get-ChildItem -LiteralPath $Folder -Filter 'goggame-*.info' -File -ErrorAction Stop)) {
            $j = (Read-SpaceText $f.FullName) | ConvertFrom-Json
            foreach ($t in @($j.playTasks)) { if ($t.isPrimary -and $t.path) { return [string]$t.path } }
        }
    } catch { }
    return ''
}

function Join-WinPath([string]$Folder, [string]$Rel) { return ($Folder.TrimEnd('\') + '\' + ($Rel -replace '/', '\').TrimStart('\')) }

# @{ Exe; Confident; How }. Confident only when the source is clear and the exe is not excluded.
function Get-GameMainExe($Game) {
    $folder = ([string]$Game.Path).TrimEnd('\')
    $name = Split-Path -Leaf $folder
    if ($folder -match '[\\/]') { $name = ($folder -split '[\\/]')[-1] }
    $cands = @()
    if ($null -ne $Game.PSObject.Properties['LaunchExe'] -and $Game.LaunchExe) { $cands += @{ Exe = (Join-WinPath $folder ([string]$Game.LaunchExe)); How = 'launcher data' } }
    if ([string]$Game.Launcher -eq 'GOG') { $g = Get-GogPrimaryExe $folder; if ($g) { $cands += @{ Exe = (Join-WinPath $folder $g); How = 'launcher data' } } }
    foreach ($k in @($global:TK.KnownGameExes)) { if ($name -match $k.Folder) { $cands += @{ Exe = (Join-WinPath $folder $k.Rel); How = 'known game' } } }
    foreach ($c in $cands) {
        if ((Test-ExeInsideFolder $c.Exe $folder) -and -not (Test-IsExcludedGameExe $c.Exe) -and (Test-GameExeExists $c.Exe)) { return [pscustomobject]@{ Exe = $c.Exe; Confident = $true; How = $c.How } }
    }
    $files = @(Get-GameExeFiles $folder 3 | Where-Object { $_ -and (Test-ExeInsideFolder ([string]$_.FullName) $folder) -and -not (Test-IsExcludedGameExe ([string]$_.FullName)) })
    $ship = @($files | Where-Object { [string]$_.FullName -match '(?i)[\\/]Binaries[\\/]Win64[\\/][^\\/]+-Win64-Shipping\.exe$' } | Sort-Object { [double]$_.Length } -Descending)
    if ($ship.Count -ge 1) { return [pscustomobject]@{ Exe = [string]$ship[0].FullName; Confident = $true; How = 'Unreal game program' } }
    $sorted = @($files | Sort-Object { [double]$_.Length } -Descending)
    if ($sorted.Count -eq 1 -and [double]$sorted[0].Length -ge 1MB) { return [pscustomobject]@{ Exe = [string]$sorted[0].FullName; Confident = $true; How = 'only program in the folder' } }
    if ($sorted.Count -ge 2 -and [double]$sorted[0].Length -ge 5MB -and [double]$sorted[0].Length -ge (2 * [double]$sorted[1].Length)) { return [pscustomobject]@{ Exe = [string]$sorted[0].FullName; Confident = $true; How = 'biggest program in the folder' } }
    $best = ''; if ($sorted.Count -gt 0) { $best = [string]$sorted[0].FullName }
    return [pscustomobject]@{ Exe = $best; Confident = $false; How = 'not sure which program is the game' }
}

# ---------- The preference string ----------
# "GpuPreference=2;SwapEffectUpgradeEnable=1;" -> ordered fields. $null if it isn't key=value; pairs.
function ConvertFrom-GpuPrefString([string]$Text) {
    $f = [ordered]@{}
    if (-not $Text) { return $f }
    foreach ($part in ($Text -split ';')) {
        $p = $part.Trim()
        if (-not $p) { continue }
        $i = $p.IndexOf('=')
        if ($i -lt 1) { return $null }
        $f[$p.Substring(0, $i).Trim()] = $p.Substring($i + 1).Trim()
    }
    return $f
}

function ConvertTo-GpuPrefString($Fields) {
    $s = ''
    foreach ($k in @($Fields.Keys)) { $s += ([string]$k + '=' + [string]$Fields[$k] + ';') }
    return $s
}

# What to do with one game's existing value.
# Action: Write (with NewString) | Already (already GpuPreference=2) | UserSet (=1, never touched) | Skip (unknown value)
function Get-GpuPrefPlan($Existing) {
    if ($null -eq $Existing -or [string]$Existing -eq '') { return [pscustomobject]@{ Action = 'Write'; NewString = 'GpuPreference=2;'; Note = '' } }
    if ($Existing -isnot [string]) { return [pscustomobject]@{ Action = 'Skip'; NewString = ''; Note = 'has a setting the toolkit does not recognise, so it is left alone' } }
    $f = ConvertFrom-GpuPrefString $Existing
    if ($null -eq $f) { return [pscustomobject]@{ Action = 'Skip'; NewString = ''; Note = 'has a setting the toolkit does not recognise, so it is left alone' } }
    $key = @($f.Keys | Where-Object { [string]$_ -ieq 'GpuPreference' }) | Select-Object -First 1
    if (-not $key) {
        $n = [ordered]@{ GpuPreference = '2' }; foreach ($k in @($f.Keys)) { $n[$k] = $f[$k] }
        return [pscustomobject]@{ Action = 'Write'; NewString = (ConvertTo-GpuPrefString $n); Note = '' }
    }
    switch ([string]$f[$key]) {
        '2' { return [pscustomobject]@{ Action = 'Already'; NewString = ''; Note = 'already uses the strong GPU' } }
        '1' { return [pscustomobject]@{ Action = 'UserSet'; NewString = ''; Note = 'already set by you (power saving), left alone' } }
        '0' { $f[$key] = '2'; return [pscustomobject]@{ Action = 'Write'; NewString = (ConvertTo-GpuPrefString $f); Note = '' } }
        default { return [pscustomobject]@{ Action = 'Skip'; NewString = ''; Note = 'has a setting the toolkit does not recognise, so it is left alone' } }
    }
}

# One row per game. Nothing is ticked; Tickable says whether a tick is allowed at all.
function Get-GpuPrefRows($Games = $null) {
    if ($null -eq $Games) { $Games = @(Get-GameInstalls -NoSize) }
    $rows = @(); $seen = @{}
    foreach ($g in @($Games | Where-Object { $_ -and $_.Path })) {
        $m = Get-GameMainExe $g
        $existing = $null; $plan = $null
        if ($m.Exe -and (Test-IsGpuPrefGlobalName $m.Exe)) {
            $rows += [pscustomobject]@{ Name = [string]$g.Name; Launcher = [string]$g.Launcher; Folder = [string]$g.Path; Exe = [string]$m.Exe; Confident = $false; How = $m.How; Existing = $null; Plan = $null; Tickable = $false; Ticked = $false; Status = 'This name is reserved for Windows Graphics defaults and is never written.' }
            continue
        }
        if ($m.Exe) { $existing = Get-RegValue $global:TK.GpuPrefKey $m.Exe }
        if ($m.Confident) { $plan = Get-GpuPrefPlan $existing }
        $status = ''; $tick = $false
        if (-not $m.Confident) { $status = 'Main program not found for sure, so this game can''t be ticked.' }
        elseif ($m.Exe -and $seen.ContainsKey($m.Exe.ToLowerInvariant())) { $status = 'Same program as another game in this list.' }
        elseif ($plan.Action -eq 'Write') { $tick = $true; $status = 'Would write: ' + $m.Exe }
        else { $status = $m.Exe + ' ' + $plan.Note + '.' }
        if ($m.Exe) { $seen[$m.Exe.ToLowerInvariant()] = $true }
        $rows += [pscustomobject]@{ Name = [string]$g.Name; Launcher = [string]$g.Launcher; Folder = [string]$g.Path; Exe = [string]$m.Exe; Confident = [bool]$m.Confident; How = $m.How; Existing = $existing; Plan = $plan; Tickable = $tick; Ticked = $false; Status = $status }
    }
    return $rows
}

# Records undo FIRST, then writes. Re-reads the value so a change made since the list was shown is respected.
function Set-GpuPreferenceWithUndo($Row) {
    if (-not $Row -or -not $Row.Tickable -or -not $Row.Confident -or -not $Row.Exe) { return $null }
    if (Test-IsGpuPrefGlobalName $Row.Exe) { return $null }
    if (Test-IsExcludedGameExe $Row.Exe) { return $null }
    $key = $global:TK.GpuPrefKey
    $now = Get-RegValue $key $Row.Exe
    $plan = Get-GpuPrefPlan $now
    if ($plan.Action -ne 'Write') { Write-Info ($Row.Name + ': ' + $plan.Note + '.'); return $null }
    $e = [pscustomobject]@{ Type = 'GpuPreference'; Label = ('Graphics preference: ' + $Row.Name); Key = $key; ValueName = $Row.Exe; HadValue = ($null -ne $now); OriginalString = $(if ($null -ne $now) { [string]$now } else { $null }); NewString = $plan.NewString }
    try { Add-UndoEntry $e } catch { Write-Bad ('Could not save the undo record, so ' + $Row.Name + ' was left as is. ' + $_.Exception.Message); return $null }
    try { Set-RegValue $key $Row.Exe $plan.NewString 'String' }
    catch { Remove-UndoEntryById $e.Id; Write-Bad ('Windows would not save the setting for ' + $Row.Name + ': ' + $_.Exception.Message); return $null }
    Add-Action 'Gaming' ('Set ' + $Row.Name + ' to use the strong GPU (' + $Row.Exe + ')') 'Undo option in this toolkit, or Settings > System > Display > Graphics'
    Write-Good ($Row.Name + ' will use the strong GPU next time it starts.')
    return $e
}

function Undo-GpuPreferenceEntry($E) {
    if (Test-IsGpuPrefGlobalName $E.ValueName) { throw 'The global Graphics defaults value is never changed by the GPU-preference undo.' }
    if ($E.HadValue -and $null -ne $E.OriginalString) { Set-RegValue $E.Key $E.ValueName ([string]$E.OriginalString) 'String' }
    else { Remove-RegValue $E.Key $E.ValueName }
}

$global:TK.GpuPrefHelp = 'Windows uses this setting the next time each game starts. The same setting is in Windows Settings > System > Display > Graphics. A game''s own graphics-card setting, a laptop''s MUX switch or "discrete GPU only" mode, or the NVIDIA or AMD app can override it. Microsoft does not document this setting''s format; the toolkit writes the same value that Settings page does. Undo puts each game back exactly as it was.'

# Gaming check card (no card at all unless the PC has both kinds of GPU).
function Get-DualGpuCard($D) {
    if (-not $D -or -not $D.Show) { return $null }
    $t = 'This PC has two graphics chips: ' + ($D.Integrated -join ', ') + ' (built in) and ' + ($D.Discrete -join ', ') + ' (the strong one). Windows usually picks the right one, but you can tell it to always use the strong one for the games you choose.'
    return (New-GamingCard 'dualgpu' 'Graphics chip for games' 'Info' $t ('Optional, nothing is ticked for you. ' + $global:TK.GpuPrefHelp) @(@{ Text = 'Choose games'; Action = 'gpupref'; Kind = 'red' }) '')
}

# Text menu
function Show-GpuPreferenceText {
    Write-Title 'Use the strong GPU for games (optional)'
    $d = $null
    try { $d = Get-DualGpuInfo } catch { Write-Warn ('Could not read the graphics chips: ' + $_.Exception.Message); return }
    if (-not $d.Show) { Write-Good 'This PC does not have both a built-in and a separate graphics chip, so there is nothing to choose.'; return }
    Write-Info ((Complete-Sentence ('Built in: ' + ($d.Integrated -join ', '))) + ' ' + (Complete-Sentence ('Strong: ' + ($d.Discrete -join ', '))))
    Write-Info $global:TK.GpuPrefHelp
    Write-Info 'Finding games...'
    $rows = @(Get-GpuPrefRows)
    if ($rows.Count -eq 0) { Write-Good 'No games were found.'; return }
    Write-Host ''
    for ($i = 0; $i -lt $rows.Count; $i++) {
        $r = $rows[$i]; $c = 'Gray'; if ($r.Tickable) { $c = 'White' }
        Write-Host ('  {0,2}. {1} ({2})' -f ($i + 1), $r.Name, $r.Launcher) -ForegroundColor $c
        Write-Host ('      ' + $r.Status) -ForegroundColor DarkGray
    }
    Write-Host ''
    $pick = Read-Host '  Numbers of the games to switch to the strong GPU (e.g. 1,3). Enter = none'
    $nums = @(ConvertFrom-NumberList $pick)
    $chosen = @()
    foreach ($n in $nums) {
        if ($n -lt 1 -or $n -gt $rows.Count) { continue }
        $r = $rows[$n - 1]
        if (-not $r.Tickable) { Write-Warn ($r.Name + ' can''t be changed: ' + $r.Status); continue }
        $chosen += $r
    }
    if ($chosen.Count -eq 0) { Write-Info 'Nothing changed.'; return }
    if (-not (Read-YesNo ('Set ' + (Format-Count $chosen.Count 'game') + ' to use the strong GPU?') $false)) { Write-Info 'Nothing changed.'; return }
    foreach ($r in $chosen) { [void](Set-GpuPreferenceWithUndo $r) }
}

# =====================================================================
#  2.5.0: Optimizations for windowed games (Windows 11).
#  Microsoft documents the Settings path (System > Display > Graphics,
#  Default settings) and the Auto HDR rule, and documents the URI
#  ms-settings:display-advancedgraphics-default. Microsoft does not
#  officially document the registry value that stores the global switch
#  (DirectXUserGlobalSettings in UserGpuPreferences), so this toolkit
#  does not write that value, does not claim on/off from the registry,
#  and ships this card as report-only with an Open Graphics settings
#  button. On Windows 10 the card says "Windows 11 only" and offers
#  no action. The GPU-preference writer never uses that value name.
# =====================================================================
function Get-WindowedGamesFamily($Identity) {
    if ($Identity -and $null -ne $Identity.PSObject.Properties['Family'] -and [string]$Identity.Family) {
        return [string]$Identity.Family
    }
    if (Get-Command Get-WinIdentity -ErrorAction SilentlyContinue) {
        try {
            $id = Get-WinIdentity
            if ($id -and [string]$id.Family) { return [string]$id.Family }
        } catch { }
    }
    return $null
}

function Get-WindowedGamesScan($Identity = $null) {
    $family = Get-WindowedGamesFamily $Identity
    $is11 = $null
    $status = 'NotRead'
    if ($family -eq 'Windows11') { $is11 = $true; $status = 'OK' }
    elseif ($family -eq 'Windows10') { $is11 = $false; $status = 'OK' }
    return [pscustomobject]@{
        Status = $status
        IsWindows11 = $is11
        Family = $family
        SettingStatus = 'NotConfirmed'
        TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    }
}

function Get-WindowedGamesVerdict($Scan) {
    $sub = 'Microsoft documents this setting at Settings > System > Display > Graphics. If you turn on Auto HDR, Optimizations for windowed games stays on until Auto HDR is turned off. If a specific game stutters, Microsoft says you can turn the optimization off for that app under Custom options. This toolkit does not change the setting: Microsoft does not officially document the registry value, so the current on/off state is not confirmed here.'
    if (-not $Scan -or $Scan.Status -eq 'NotRead' -or $null -eq $Scan.IsWindows11) {
        return [pscustomobject]@{
            Level = 'Unknown'
            Lines = @('Whether this PC is running Windows 11 was not read.')
            Sub = $sub
            Buttons = @()
            NeedsAdmin = $false
        }
    }
    if (-not $Scan.IsWindows11) {
        return [pscustomobject]@{
            Level = 'Info'
            Lines = @('Windows 11 only. This setting is not available on Windows 10.')
            Sub = 'Optimizations for windowed games is a Windows 11 feature. There is nothing to change on Windows 10.'
            Buttons = @()
            NeedsAdmin = $false
        }
    }
    $lines = @(
        'Optimizations for windowed games is a Windows 11 setting at Settings > System > Display > Graphics (Default settings). Microsoft says it can reduce latency for compatible DirectX 10 and DirectX 11 games in windowed and borderless-windowed modes.',
        'If you turn on Auto HDR, Optimizations for windowed games will be turned on automatically. To turn Optimizations for windowed games off, turn off Auto HDR first.',
        'The current on/off state is not confirmed here (Microsoft does not officially document how this switch is stored). Open Graphics settings to check or change it. This toolkit does not change this setting, and it does not change per-app overrides.'
    )
    $btns = @(@{ Text = 'Open Graphics settings'; Action = ('open:' + $global:TK.GraphicsSettingsUri); Kind = 'outline' })
    return [pscustomobject]@{ Level = 'Info'; Lines = $lines; Sub = $sub; Buttons = $btns; NeedsAdmin = $false }
}

function Get-WindowedGamesCard($Scan) {
    $v = Get-WindowedGamesVerdict $Scan
    return @{ Title = 'Optimizations for windowed games'; Level = $v.Level; Text = ($v.Lines -join ' '); ShareText = ($v.Lines -join ' '); Sub = $v.Sub; Buttons = @($v.Buttons); NeedsAdmin = $false }
}

function Show-WindowedGamesText {
    Write-Title 'Optimizations for windowed games'
    $s = Get-WindowedGamesScan
    $v = Get-WindowedGamesVerdict $s
    foreach ($l in @($v.Lines)) { Write-Info $l }
    if ($v.Sub) { Write-Info $v.Sub }
    if (@($v.Buttons).Count -gt 0 -and (Read-YesNo 'Open Graphics settings?' $false)) {
        try { Start-Process $global:TK.GraphicsSettingsUri | Out-Null } catch { }
    }
}

function New-WindowedGamesSample([string]$Kind) {
    switch ($Kind) {
        'win10' { return [pscustomobject]@{ Status = 'OK'; IsWindows11 = $false; Family = 'Windows10'; SettingStatus = 'NotConfirmed'; TakenAt = '' } }
        'notread' { return [pscustomobject]@{ Status = 'NotRead'; IsWindows11 = $null; Family = $null; SettingStatus = 'NotConfirmed'; TakenAt = '' } }
        default { return [pscustomobject]@{ Status = 'OK'; IsWindows11 = $true; Family = 'Windows11'; SettingStatus = 'NotConfirmed'; TakenAt = '' } }
    }
}

# =====================================================================
#  1.8.0: mouse acceleration ("Enhance pointer precision").
#  Read-only state on the gaming check; turning it off is optional (off
#  unless ticked / clicked), per user, no admin, with undo.
#  HKCU\Control Panel\Mouse: MouseSpeed, MouseThreshold1, MouseThreshold2
#  are text (REG_SZ) values. Windows defaults are 1 / 6 / 10 (= on);
#  0 / 0 / 0 = off. The change is applied live with
#  SystemParametersInfo(SPI_SETMOUSE), so no sign-out is needed.
# =====================================================================
$global:TK.MouseKey = 'HKCU:\Control Panel\Mouse'
$global:TK.MouseNames = @('MouseSpeed', 'MouseThreshold1', 'MouseThreshold2')
$global:TK.MouseDefaults = @('1', '6', '10')

$script:MouseApiSrc = @'
using System;
using System.Runtime.InteropServices;
namespace NosTK {
  public static class MouseApi {
    [DllImport("user32.dll", SetLastError = true)]
    static extern bool SystemParametersInfo(uint uiAction, uint uiParam, int[] pvParam, uint fWinIni);
    const uint SPI_GETMOUSE = 0x0003;
    const uint SPI_SETMOUSE = 0x0004;
    const uint SPIF_SENDCHANGE = 0x02;
    // Returns threshold1, threshold2, acceleration - or null if Windows refused.
    public static int[] Get() { int[] v = new int[3]; if (!SystemParametersInfo(SPI_GETMOUSE, 0, v, 0)) return null; return v; }
    public static bool Set(int t1, int t2, int accel) { int[] v = new int[] { t1, t2, accel }; return SystemParametersInfo(SPI_SETMOUSE, 0, v, SPIF_SENDCHANGE); }
  }
}
'@

function Initialize-MouseApi {
    if (-not ('NosTK.MouseApi' -as [type])) { Add-Type -TypeDefinition $script:MouseApiSrc -Language CSharp }
}

# Live values in the order SPI uses (threshold1, threshold2, acceleration). $null if not available.
function Get-MouseLive {
    try { Initialize-MouseApi; $v = [NosTK.MouseApi]::Get(); if ($v) { return @([int]$v[0], [int]$v[1], [int]$v[2]) } } catch { }
    return $null
}

# Pushes the values to Windows now (registry was already written). True if Windows accepted.
function Set-MouseLive([int]$Speed, [int]$T1, [int]$T2) {
    Initialize-MouseApi
    return [bool]([NosTK.MouseApi]::Set($T1, $T2, $Speed))
}

# Saved values (strings, $null if missing) and a plain state: On / Off / Custom.
function Get-MouseAccelInfo {
    $v = @{}
    foreach ($n in $global:TK.MouseNames) { $x = Get-RegValue $global:TK.MouseKey $n; $v[$n] = $(if ($null -eq $x) { $null } else { ([string]$x).Trim() }) }
    return (ConvertTo-MouseAccelInfo $v['MouseSpeed'] $v['MouseThreshold1'] $v['MouseThreshold2'] (Get-MouseLive))
}

function ConvertTo-MouseAccelInfo($Speed, $T1, $T2, $Live) {
    $state = 'Custom'
    $sp = [string]$Speed
    if ($null -eq $Speed -or $sp -eq '') { $sp = '1' }   # missing = Windows default (on)
    if ($sp -eq '0') { $state = 'Off' } elseif ($sp -match '^[12]$') { $state = 'On' }
    $liveState = ''
    if ($Live) { if ([int]$Live[2] -eq 0) { $liveState = 'Off' } else { $liveState = 'On' } }
    return [pscustomobject]@{ Speed = $Speed; Threshold1 = $T1; Threshold2 = $T2; State = $state; LiveState = $liveState; Live = $Live }
}

function Get-MouseAccelCard($M) {
    if (-not $M) { return (New-GamingCard 'mouse' 'Mouse acceleration' 'Unknown' 'Could not read the mouse settings.' '' @() '') }
    $vals = ('MouseSpeed ' + $(if ($null -eq $M.Speed) { 'not set' } else { $M.Speed }) + ', thresholds ' + $(if ($null -eq $M.Threshold1) { '-' } else { $M.Threshold1 }) + ' / ' + $(if ($null -eq $M.Threshold2) { '-' } else { $M.Threshold2 }))
    if ($M.State -eq 'Off') {
        return (New-GamingCard 'mouse' 'Mouse acceleration' 'Good' 'Mouse acceleration ("Enhance pointer precision") is off, so the same hand movement always moves the aim the same distance.' ('Saved setting: ' + $vals + '.') @() '')
    }
    $t = 'Mouse acceleration ("Enhance pointer precision") is on (the Windows default). It makes fast flicks travel further than slow ones, which many players find harder to aim with.'
    if ($M.State -eq 'Custom') { $t = 'Mouse acceleration has custom values (not the Windows default and not off).' }
    $sub = ('Optional. Turning it off is a personal preference, so it is never part of Apply safe fixes. Per user, no admin, can be undone. Saved setting: ' + $vals + '.')
    return (New-GamingCard 'mouse' 'Mouse acceleration' 'Info' $t $sub @(@{ Text = 'Turn off mouse acceleration'; Action = 'fix:mouseaccel'; Kind = 'outline' }) '')
}

# Turns acceleration off: undo record first, then registry, then live.
# Returns the undo entry, or $null if it was already off.
function Set-MouseAccelOff {
    $m = Get-MouseAccelInfo
    if ($m.State -eq 'Off' -and ($m.LiveState -eq '' -or $m.LiveState -eq 'Off')) { Write-Good 'Mouse acceleration is already off.'; return $null }
    $e = [pscustomobject]@{
        Type = 'MouseAccel'; Label = 'Mouse acceleration off'; Key = $global:TK.MouseKey
        OriginalSpeed = $m.Speed; OriginalThreshold1 = $m.Threshold1; OriginalThreshold2 = $m.Threshold2
        NewSpeed = '0'; NewThreshold1 = '0'; NewThreshold2 = '0'
    }
    try { Add-UndoEntry $e } catch { throw ('Could not save the undo record, so mouse acceleration was left as is. ' + $_.Exception.Message) }
    try {
        foreach ($n in $global:TK.MouseNames) { Set-RegValue $global:TK.MouseKey $n '0' 'String' }
    } catch {
        # Put back what was there before giving up.
        try { Restore-MouseAccel $e } catch { }
        Remove-UndoEntryById $e.Id
        throw ('Windows would not save the mouse setting. Nothing was changed. ' + $_.Exception.Message)
    }
    $live = $false
    try { $live = Set-MouseLive 0 0 0 } catch { }
    Add-Action 'Gaming' ('Turned off mouse acceleration (was MouseSpeed ' + $(if ($null -eq $m.Speed) { 'not set' } else { $m.Speed }) + ', thresholds ' + $m.Threshold1 + '/' + $m.Threshold2 + ')') 'Undo option in this toolkit, or Settings > Bluetooth & devices > Mouse > Additional mouse settings > Pointer Options > Enhance pointer precision'
    if ($live) { Write-Good 'Mouse acceleration is off now.' } else { Write-Warn 'Mouse acceleration is off in the settings. Windows did not apply it live, so sign out and back in for it to take effect.' }
    return $e
}

# Undo: puts the three values back exactly (a value that did not exist is removed again), then applies them live.
function Restore-MouseAccel($E) {
    $orig = @($E.OriginalSpeed, $E.OriginalThreshold1, $E.OriginalThreshold2)
    for ($i = 0; $i -lt 3; $i++) {
        $n = $global:TK.MouseNames[$i]
        if ($null -eq $orig[$i]) { Remove-RegValue ([string]$E.Key) $n } else { Set-RegValue ([string]$E.Key) $n ([string]$orig[$i]) 'String' }
    }
    $live = @()
    for ($i = 0; $i -lt 3; $i++) { $x = [string]$orig[$i]; if ($x -notmatch '^\d+$') { $x = $global:TK.MouseDefaults[$i] }; $live += [int]$x }
    try { [void](Set-MouseLive $live[0] $live[1] $live[2]) } catch { }
}

function Show-MouseAccelText {
    Write-Title 'Mouse acceleration'
    $m = Get-MouseAccelInfo
    $c = Get-MouseAccelCard $m
    Write-Info ('Now: ' + $m.State + $(if ($m.LiveState -and $m.LiveState -ne $m.State) { ' (live: ' + $m.LiveState + ')' } else { '' }))
    Write-Info $c.Text
    if ($c.Sub) { Write-Info $c.Sub }
    if ($m.State -eq 'Off') { return }
    Write-Host ''
    if (-not (Read-YesNo 'Optional: turn mouse acceleration off now? (can be undone)' $false)) { Write-Info 'Left as is.'; return }
    [void](Set-MouseAccelOff)
}
