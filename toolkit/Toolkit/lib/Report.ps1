# =====================================================================
#  Report.ps1 - measures the PC (BEFORE / AFTER) and writes JSON + HTML,
#  plus the customer-facing before/after comparison page.
#  Everything here is READ-ONLY except the benchmark's temporary test
#  file, which is deleted right away.
# =====================================================================

# Conservative list of preinstalled "bloat" apps. Shared with Cleanup.ps1.
# Pattern = Appx package name (wildcards allowed). Ask = customer may use it.
$global:TK.BloatList = @(
    @{ Pattern = 'king.com.*';                             Label = 'King games (Candy Crush, Bubble Witch...)'; Ask = $false },
    @{ Pattern = '*TikTok*';                               Label = 'TikTok';                                  Ask = $true  },
    @{ Pattern = 'Disney.37853FC22B2CE';                   Label = 'Disney+ app';                             Ask = $true  },
    @{ Pattern = 'SpotifyAB.SpotifyMusic';                 Label = 'Spotify (preinstalled)';                  Ask = $true  },
    @{ Pattern = 'Clipchamp.Clipchamp';                    Label = 'Clipchamp video editor';                  Ask = $false },
    @{ Pattern = 'Microsoft.BingNews';                     Label = 'Microsoft News';                          Ask = $false },
    @{ Pattern = 'Microsoft.BingWeather';                  Label = 'MSN Weather';                             Ask = $false },
    @{ Pattern = 'Microsoft.BingFinance';                  Label = 'MSN Money';                               Ask = $false },
    @{ Pattern = 'Microsoft.BingSports';                   Label = 'MSN Sports';                              Ask = $false },
    @{ Pattern = 'Microsoft.MicrosoftSolitaireCollection'; Label = 'Solitaire Collection';                    Ask = $true  },
    @{ Pattern = 'Microsoft.Getstarted';                   Label = 'Tips app';                                Ask = $false },
    @{ Pattern = 'Microsoft.MicrosoftOfficeHub';           Label = 'Microsoft 365 hub promo app (does NOT remove Word/Excel)'; Ask = $true },
    @{ Pattern = 'Microsoft.WindowsFeedbackHub';           Label = 'Feedback Hub';                            Ask = $false },
    @{ Pattern = 'Microsoft.MixedReality.Portal';          Label = 'Mixed Reality Portal';                    Ask = $false },
    @{ Pattern = 'Microsoft.Microsoft3DViewer';            Label = '3D Viewer';                               Ask = $false },
    @{ Pattern = 'Microsoft.549981C3F5F10';                Label = 'Cortana (old app)';                       Ask = $false },
    @{ Pattern = 'Facebook.Facebook*';                     Label = 'Facebook promo app';                      Ask = $true  },
    @{ Pattern = 'Facebook.Instagram*';                    Label = 'Instagram promo app';                     Ask = $true  },
    @{ Pattern = 'AmazonVideo.PrimeVideo';                 Label = 'Prime Video app';                         Ask = $true  },
    @{ Pattern = '4DF9E0F8.Netflix';                       Label = 'Netflix app';                             Ask = $true  },
    @{ Pattern = '9E2F88E3.Twitter';                       Label = 'Twitter/X promo app';                     Ask = $true  }
)

# Safety net: anything matching this is NEVER touched, even if a pattern above matched.
$global:TK.AppxNeverRemove = 'WindowsStore|StorePurchaseApp|Services\.Store|Xbox|Gaming|Calculator|Photos|DesktopAppInstaller|VCLibs|NET\.Native|UI\.Xaml|SecHealthUI|Defender|Security|Realtek|NVIDIA|AMD|Intel|Dolby|Steam|Epic|Battle|Blizzard|Riot|Ubisoft|ElectronicArts|EAapp|Battlestate|Tarkov|WindowsTerminal|Notepad|Paint|ScreenSketch|Camera|Edge|DirectX|Framework|Runtime|Driver|Minecraft|Mojang|4297127D64EC6'

# ---------------------------------------------------------------------
#  Small measurement helpers (each returns safe defaults on error)
# ---------------------------------------------------------------------
function Get-FolderBytes([string]$Path) {
    # Uses Get-FilesNoLinks, so junctions and directory symlinks are not followed.
    return (Measure-FilesBytes $Path '*' $true)
}

function Get-TempFolders {
    $list = @()
    if ($env:TEMP) { $list += $env:TEMP }
    $list += (Join-Path $env:SystemRoot 'Temp')
    return @($list | Select-Object -Unique)
}

function Get-RecycleBinBytes {
    # Current user's Recycle Bin on every fixed drive.
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $total = [double]0
    foreach ($d in @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue)) {
        $total += Get-FolderBytes (Join-Path $d.DeviceID ('$Recycle.Bin\' + $sid))
    }
    return $total
}

function Get-RecycleBinBytesCapped([int]$MaxFiles = 0, [double]$MaxSeconds = 0) {
    $r = [pscustomobject]@{ Bytes = [double]0; Files = 0; Capped = $false; CapReason = ''; Ok = $true }
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $sw = [Diagnostics.Stopwatch]::StartNew()
    foreach ($d in @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue)) {
        $remain = $MaxSeconds
        if ($MaxSeconds -gt 0) {
            $remain = $MaxSeconds - $sw.Elapsed.TotalSeconds
            if ($remain -le 0) { $r.Capped = $true; $r.CapReason = 'time'; break }
        }
        $leftFiles = $MaxFiles
        if ($MaxFiles -gt 0) { $leftFiles = [math]::Max(0, $MaxFiles - $r.Files) }
        $c = Measure-FilesBytesCapped (Join-Path $d.DeviceID ('$Recycle.Bin\' + $sid)) '*' $true $leftFiles $remain
        $r.Bytes += [double]$c.Bytes
        $r.Files += [int]$c.Files
        if ($c.Capped) { $r.Capped = $true; $r.CapReason = [string]$c.CapReason }
    }
    return $r
}

function Get-DriveMediaTypes {
    $map = @{}
    try {
        $pds = @(Get-PhysicalDisk -ErrorAction Stop)
        foreach ($p in @(Get-Partition -ErrorAction Stop | Where-Object { [string]$_.DriveLetter -match '^[A-Za-z]$' })) {
            $pd = $pds | Where-Object { [string]$_.DeviceId -eq [string]$p.DiskNumber } | Select-Object -First 1
            if ($pd) {
                $t = [string]$pd.MediaType
                if ([string]$pd.BusType -eq 'NVMe') { $t = 'SSD (NVMe)' }
                elseif ($t -eq '' -or $t -eq 'Unspecified') { $t = 'Unknown' }
                $map[([string]$p.DriveLetter).ToUpper() + ':'] = $t
            }
        }
    } catch { }
    return $map
}

function Get-ActivePowerPlan {
    $out = (powercfg /getactivescheme) 2>$null | Out-String
    if ($out -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\s*\((.+)\)') {
        return [pscustomobject]@{ Guid = $matches[1].ToLower(); Name = $matches[2].Trim() }
    }
    return [pscustomobject]@{ Guid = ''; Name = 'Unknown' }
}

# Startup entries (Run keys + Startup folders) with the same Enabled/Disabled
# state Task Manager shows (stored under Explorer\StartupApproved).
function Get-StartupItems {
    $items = @()
    $sa = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'
    $runSources = @(
        @{ Scope = 'This user';  Where = 'Registry Run';        Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run';             Approved = 'HKCU:\' + $sa + '\Run' },
        @{ Scope = 'All users';  Where = 'Registry Run';        Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run';             Approved = 'HKLM:\' + $sa + '\Run' },
        @{ Scope = 'All users';  Where = 'Registry Run (32-bit)'; Path = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Approved = 'HKLM:\' + $sa + '\Run32' }
    )
    foreach ($src in $runSources) {
        foreach ($name in (Get-RegValueNames $src.Path)) {
            if ([string]::IsNullOrEmpty($name)) { continue }
            $items += [pscustomobject]@{
                Name = $name; Command = [string](Get-RegValue $src.Path $name); Scope = $src.Scope; Where = $src.Where
                ApprovedKey = $src.Approved; ValueName = $name
                State = (Get-StartupState $src.Approved $name)
                Kind = 'StartupApproved'; TaskPath = ''; TaskName = ''
            }
        }
    }
    $folders = @(
        @{ Scope = 'This user'; Path = [Environment]::GetFolderPath('Startup');       Approved = 'HKCU:\' + $sa + '\StartupFolder' },
        @{ Scope = 'All users'; Path = [Environment]::GetFolderPath('CommonStartup'); Approved = 'HKLM:\' + $sa + '\StartupFolder' }
    )
    foreach ($f in $folders) {
        if (-not $f.Path -or -not (Test-Path -LiteralPath $f.Path)) { continue }
        foreach ($file in @(Get-ChildItem -LiteralPath $f.Path -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' })) {
            $items += [pscustomobject]@{
                Name = [IO.Path]::GetFileNameWithoutExtension($file.Name); Command = $file.FullName; Scope = $f.Scope; Where = 'Startup folder'
                ApprovedKey = $f.Approved; ValueName = $file.Name
                State = (Get-StartupState $f.Approved $file.Name)
                Kind = 'StartupApproved'; TaskPath = ''; TaskName = ''
            }
        }
    }
    foreach ($t in @(Get-ScheduledStartupTasks)) { $items += $t }
    return $items
}

# Logon / boot scheduled tasks that are NOT under \Microsoft\ (those stay hidden; they are Windows' own).
# Report-only by default: they appear in the list, but nothing is disabled unless the user picks one.
function Get-ScheduledStartupTasks {
    $out = @()
    if (-not (Get-Command -Name Get-ScheduledTask -ErrorAction SilentlyContinue)) { return $out }
    $tasks = @()
    try { $tasks = @(Get-ScheduledTask -ErrorAction Stop) } catch { return $out }
    foreach ($t in $tasks) {
        $path = [string]$t.TaskPath
        if ($path -match '(^|\\)Microsoft(\\|$)') { continue }
        $isBootOrLogon = $false
        foreach ($tr in @($t.Triggers)) {
            $cn = ''
            try { $cn = [string]$tr.CimClass.CimClassName } catch { }
            if (-not $cn) { try { $cn = [string]$tr.ToString() } catch { } }
            if ($cn -match 'LogonTrigger|BootTrigger') { $isBootOrLogon = $true; break }
        }
        if (-not $isBootOrLogon) { continue }
        $cmds = @()
        foreach ($a in @($t.Actions)) {
            $line = ([string]$a.Execute + ' ' + [string]$a.Arguments).Trim()
            if ($line) { $cmds += $line }
        }
        $state = 'Enabled'
        try { if ([string]$t.State -eq 'Disabled') { $state = 'Disabled' } } catch { }
        $out += [pscustomobject]@{
            Name = [string]$t.TaskName
            Command = ($cmds -join '; ')
            Scope = 'Task Scheduler'
            Where = 'Task Scheduler (logon/boot)'
            ApprovedKey = ''
            ValueName = ''
            State = $state
            Kind = 'ScheduledTask'
            TaskPath = $path
            TaskName = [string]$t.TaskName
        }
    }
    return $out
}

function Get-StartupState([string]$ApprovedKey, [string]$ValueName) {
    $bytes = Get-RegValue $ApprovedKey $ValueName
    if ($null -eq $bytes -or $bytes.Length -lt 1) { return 'Enabled' }
    if (([int]$bytes[0] -band 1) -eq 1) { return 'Disabled' }   # 03 / 07 = disabled, 02 / 06 = enabled
    return 'Enabled'
}

function Get-TopProcesses {
    # RAM: group by app name so 30 browser processes count as one app.
    $procs = @(Get-Process -ErrorAction SilentlyContinue)
    $ram = $procs | Group-Object Name | ForEach-Object {
        [pscustomobject]@{ Name = $_.Name; Count = $_.Count; MB = [math]::Round((($_.Group | Measure-Object WorkingSet64 -Sum).Sum / 1MB), 0) }
    } | Sort-Object @{ Expression = { $_.MB }; Descending = $true }, @{ Expression = { $_.Name }; Descending = $false } | Select-Object -First 8

    # CPU: CPU-time used during a 2 second window, as % of the whole CPU.
    $cores = [Environment]::ProcessorCount
    $t1 = @{}
    foreach ($p in $procs) { try { $t1[$p.Id] = $p.TotalProcessorTime.TotalMilliseconds } catch { } }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    Start-Sleep -Seconds 2
    $elapsed = $sw.Elapsed.TotalMilliseconds
    $byName = @{}
    foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
        if (-not $t1.ContainsKey($p.Id)) { continue }
        try { $d = $p.TotalProcessorTime.TotalMilliseconds - $t1[$p.Id] } catch { continue }
        if ($byName.ContainsKey($p.Name)) { $byName[$p.Name] += $d } else { $byName[$p.Name] = $d }
    }
    $cpu = $byName.GetEnumerator() | ForEach-Object {
        [pscustomobject]@{ Name = $_.Key; Pct = [math]::Round(($_.Value / $elapsed / $cores * 100), 1) }
    } | Where-Object { $_.Pct -gt 0 } | Sort-Object @{ Expression = { $_.Pct }; Descending = $true }, @{ Expression = { $_.Name }; Descending = $false } | Select-Object -First 8

    return [pscustomobject]@{ Ram = @($ram); Cpu = @($cpu) }
}

function Get-PendingUpdates([bool]$Check) {
    $restart = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or
               (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')
    if (-not $Check) { return [pscustomobject]@{ Count = $null; Status = 'Not checked'; RestartPending = $restart } }
    Write-Info 'Asking Windows Update for pending updates (up to 2 minutes, needs internet)...'
    $job = Start-Job -ScriptBlock {
        $s = New-Object -ComObject Microsoft.Update.Session
        $r = $s.CreateUpdateSearcher().Search("IsInstalled=0 and IsHidden=0 and Type='Software'")
        $r.Updates.Count
    }
    $count = $null; $status = ''
    if (Wait-Job $job -Timeout 120) {
        $res = Receive-Job $job -ErrorAction SilentlyContinue
        if ($job.State -eq 'Completed' -and $null -ne $res) { $count = [int]($res | Select-Object -Last 1); $status = 'Checked' }
        else { $status = 'Windows Update check failed (offline?)' }
    } else {
        Stop-Job $job -ErrorAction SilentlyContinue
        $status = 'Timed out after 2 minutes'
    }
    Remove-Job $job -Force -ErrorAction SilentlyContinue
    return [pscustomobject]@{ Count = $count; Status = $status; RestartPending = $restart }
}

# 3.4.0: plain-English result after the existing opt-in update check.
# The default health check still calls Get-PendingUpdates $false (offline).
function Get-UpdateCheckResultText($Updates, $RestartUpdates = $null) {
    $r = [pscustomobject]@{ Ran = $false; Level = 'Info'; Text = ''; Kind = 'not-run' }
    $offline = 'This check did not look online for new updates. Use Check for pending updates if you want to.'
    try { if ($global:TK -and $global:TK.SimpleOfflineUpdatesLine) { $offline = [string]$global:TK.SimpleOfflineUpdatesLine } } catch { }
    if (-not $Updates -or [string]$Updates.Status -eq '' -or [string]$Updates.Status -eq 'Not checked') {
        $r.Text = $offline
        return $r
    }
    $r.Ran = $true
    $parts = @()
    $st = [string]$Updates.Status
    $failed = $false
    if ($RestartUpdates -and $null -ne $RestartUpdates.PSObject.Properties['Updates'] -and $RestartUpdates.Updates -and [string]$RestartUpdates.Updates.Status -eq 'OK') {
        try {
            if (Get-Command Group-UpdateFailures -ErrorAction SilentlyContinue) {
                $g = @(Group-UpdateFailures $RestartUpdates.Updates.Events)
                $open = @($g | Where-Object { -not $_.Fixed })
                if ($open.Count -gt 0) { $failed = $true }
            }
        } catch { }
    }
    $restart = $false
    if ($Updates.PSObject.Properties['RestartPending'] -and [bool]$Updates.RestartPending) { $restart = $true }
    if ($RestartUpdates -and $RestartUpdates.Pending) {
        $rs = @($RestartUpdates.Pending.Reasons)
        if ($rs -contains 'updates' -or $rs -contains 'servicing') { $restart = $true }
    }
    if ($st -eq 'Checked' -and $null -ne $Updates.Count) {
        $n = [int]$Updates.Count
        if ($n -gt 0) {
            $r.Level = 'Look'
            $r.Kind = 'pending'
            $parts += ((Format-Count $n 'pending Windows update') + ' ' + (Select-Plural $n 'is' 'are') + ' waiting. Open Windows Update to install ' + (Select-Plural $n 'it' 'them') + '. This toolkit never installs updates.')
        } else {
            $r.Kind = 'none'
            $parts += 'Windows Update reported no pending updates.'
        }
    } else {
        $r.Kind = 'could-not-run'
        $r.Level = 'Info'
        if ($st -match 'Timed out') { $parts += 'The check for pending updates could not run (it timed out after 2 minutes). Open Windows Update to try again. This toolkit never installs updates.' }
        else { $parts += 'The check for pending updates could not run (offline, or Windows Update did not answer). Open Windows Update to try again. This toolkit never installs updates.' }
    }
    if ($restart) {
        $r.Level = 'Look'
        $parts += 'A restart is needed to finish installing updates.'
        if ($r.Kind -eq 'none') { $r.Kind = 'restart' }
    }
    if ($failed) {
        if ($r.Level -eq 'Info' -or $r.Level -eq 'Good') { $r.Level = 'Look' }
        $parts += 'A recent Windows update failed to install. Open Windows Update to try again; if it keeps failing, search Microsoft''s site for the error code. This toolkit never installs updates.'
        if ($r.Kind -eq 'none') { $r.Kind = 'failed-install' }
    }
    if ($r.Kind -eq 'none' -and -not $restart -and -not $failed) { $r.Level = 'Good' }
    $r.Text = ($parts -join ' ')
    return $r
}

function Get-SecurityStatus {
    $r = [ordered]@{ DefenderAntivirus = 'Unknown'; RealTimeProtection = 'Unknown'; SignaturesUpdated = ''; DefenderMode = ''; AntivirusProducts = @(); Firewall = 'Unknown' }
    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
        $r.DefenderAntivirus  = $(if ($mp.AntivirusEnabled) { 'On' } else { 'Off' })
        $r.RealTimeProtection = $(if ($mp.RealTimeProtectionEnabled) { 'On' } else { 'Off' })
        if ($mp.AntivirusSignatureLastUpdated) { $r.SignaturesUpdated = ([datetime]$mp.AntivirusSignatureLastUpdated).ToString('yyyy-MM-dd') }
        if ($mp.AMRunningMode) { $r.DefenderMode = [string]$mp.AMRunningMode }
    } catch { $r.DefenderAntivirus = 'Could not read (another antivirus may be in charge)' }
    try {
        $r.AntivirusProducts = @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction Stop | ForEach-Object { $_.displayName } | Select-Object -Unique)
    } catch { }
    try {
        $fw = @(Get-NetFirewallProfile -ErrorAction Stop)
        $off = @($fw | Where-Object { -not $_.Enabled } | ForEach-Object { $_.Name })
        if ($off.Count -eq 0) { $r.Firewall = 'On (all profiles)' } else { $r.Firewall = 'OFF for: ' + ($off -join ', ') }
    } catch { }
    return [pscustomobject]$r
}

function Get-GamingStatus {
    $gm  = Get-RegValue 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled'
    $hw  = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode'
    $cap = Get-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled'
    $bg  = Get-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'HistoricalCaptureEnabled'
    $gameMode = 'On (Windows default)'
    if ($null -ne $gm) { $gameMode = $(if ([int]$gm -eq 1) { 'On' } else { 'Off' }) }
    $hags = 'Not set (Windows default)'
    if ($null -ne $hw) { $hags = $(if ([int]$hw -eq 2) { 'On' } elseif ([int]$hw -eq 1) { 'Off' } else { 'Value ' + $hw }) }
    $captures = 'Not set (Windows default)'
    if ($null -ne $cap) { $captures = $(if ([int]$cap -eq 1) { 'On' } else { 'Off' }) }
    $bgRec = 'Off (default)'
    if ($null -ne $bg) { $bgRec = $(if ([int]$bg -eq 1) { 'ON - records in background, costs some FPS' } else { 'Off' }) }
    return [pscustomobject]@{ GameMode = $gameMode; HardwareGpuScheduling = $hags; GameBarCaptures = $captures; BackgroundRecording = $bgRec }
}

function Get-InstalledBloat {
    $found = @()
    foreach ($b in $global:TK.BloatList) {
        $pk = @()
        try { $pk = @(Get-AppxPackage -AllUsers -Name $b.Pattern -ErrorAction Stop) } catch { $pk = @(Get-AppxPackage -Name $b.Pattern -ErrorAction SilentlyContinue) }
        $pk = @($pk | Where-Object { $_.Name -notmatch $global:TK.AppxNeverRemove -and -not $_.IsFramework -and -not $_.NonRemovable })
        foreach ($n in @($pk | ForEach-Object { $_.Name } | Select-Object -Unique)) {
            $found += [pscustomobject]@{ Name = $n; Label = $b.Label; Ask = $b.Ask }
        }
    }
    return $found
}

# Rough speed check. Honest by design: same test before and after, same PC,
# small differences are just noise.
function Invoke-RoughBenchmark {
    $r = [ordered]@{ CpuMBps = $null; DiskWriteMBps = $null; SmallFilesPerSec = $null; Note = 'Rough check only. Results move around 5-15% run to run.' }
    Write-Info 'Running rough speed check (about 10-30 seconds)...'
    # CPU: SHA-256 hashing of a 16 MB buffer in memory, single core, best of 3 runs.
    try {
        $buf = New-Object byte[] (16MB)
        (New-Object Random 42).NextBytes($buf)
        $sha = [System.Security.Cryptography.SHA256]::Create()
        [void]$sha.ComputeHash($buf)   # warm-up
        $best = 0
        for ($run = 0; $run -lt 3; $run++) {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            for ($i = 0; $i -lt 8; $i++) { [void]$sha.ComputeHash($buf) }
            $sw.Stop()
            $mbps = 128 / $sw.Elapsed.TotalSeconds
            if ($mbps -gt $best) { $best = $mbps }
        }
        $r.CpuMBps = [math]::Round($best, 0)
    } catch { }

    # Disk: 256 MB sequential write with write-through (no cache), then 300 small files.
    $dir = Join-Path $env:TEMP ('pctk_bench_' + [guid]::NewGuid().ToString('N'))
    try {
        $sysFree = (Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='" + $env:SystemDrive + "'")).FreeSpace
        if ($sysFree -gt 3GB) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $file = Join-Path $dir 'seq.bin'
            $block = New-Object byte[] (1MB)
            (New-Object Random 7).NextBytes($block)
            $fs = New-Object IO.FileStream($file, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None, 1048576, [IO.FileOptions]::WriteThrough)
            $sw = [Diagnostics.Stopwatch]::StartNew()
            for ($i = 0; $i -lt 256; $i++) { $fs.Write($block, 0, $block.Length) }
            $fs.Flush($true)
            $sw.Stop()
            $fs.Dispose()
            $r.DiskWriteMBps = [math]::Round(256 / $sw.Elapsed.TotalSeconds, 0)
            Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue

            $small = New-Object byte[] 4096
            $sw = [Diagnostics.Stopwatch]::StartNew()
            for ($i = 0; $i -lt 300; $i++) {
                $p = Join-Path $dir ('s' + $i + '.tmp')
                [IO.File]::WriteAllBytes($p, $small)
                [void][IO.File]::ReadAllBytes($p)
                [IO.File]::Delete($p)
            }
            $sw.Stop()
            $r.SmallFilesPerSec = [math]::Round(300 / $sw.Elapsed.TotalSeconds, 0)
        } else {
            $r.Note += ' Disk test skipped: less than 3 GB free on the system drive.'
        }
    } catch {
        $r.Note += ' Disk test error: ' + $_.Exception.Message
    } finally {
        if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
    }
    return [pscustomobject]$r
}

# ---------------------------------------------------------------------
#  Full snapshot. Every section is wrapped in Invoke-Safe, so one failing
#  check (no admin, missing module, odd PC) never kills the whole report.
# ---------------------------------------------------------------------
function Get-Snapshot([string]$Stage, [bool]$CheckUpdates, [string]$WorkDir, [switch]$Lite) {
    $global:TK.Notes = @()
    if (-not $WorkDir) { $WorkDir = $global:TK.Session }
    $isAdmin = Invoke-Safe { Test-IsAdmin } $false 'Admin check'
    if (-not $isAdmin) { $global:TK.Notes += 'Run without administrator rights, so Windows temp size, the all-user app list and drive reliability counters may be incomplete.' }

    Write-Info 'Reading system info...'
    $os  = Invoke-Safe { Get-CimInstance Win32_OperatingSystem -ErrorAction Stop } $null 'Windows info'
    $cs  = Invoke-Safe { Get-CimInstance Win32_ComputerSystem -ErrorAction Stop } $null 'Computer model'
    $cpu = @(Invoke-Safe { Get-CimInstance Win32_Processor -ErrorAction Stop } @() 'Processor')
    $cv  = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $display = Get-RegValue $cv 'DisplayVersion'
    if (-not $display) { $display = Get-RegValue $cv 'ReleaseId' }
    $build = [string](Get-RegValue $cv 'CurrentBuildNumber')
    $ubr = Get-RegValue $cv 'UBR'
    $osName = 'Unknown'; $arch = ''
    if ($os) { $osName = [string]$os.Caption; $arch = [string]$os.OSArchitecture }
    $buildNum = 0; [void][int]::TryParse($build, [ref]$buildNum)
    if ($buildNum -ge 22000 -and $osName -match 'Windows 10') { $osName = $osName -replace 'Windows 10', 'Windows 11' }

    $uptimeHours = $null; $lastBoot = ''
    $ram = $null
    if ($os) {
        try { $boot = [datetime]$os.LastBootUpTime; $uptimeHours = [math]::Round(((Get-Date) - $boot).TotalHours, 1); $lastBoot = $boot.ToString('yyyy-MM-dd HH:mm') } catch { }
        $totalKB = [double]$os.TotalVisibleMemorySize; $freeKB = [double]$os.FreePhysicalMemory
        if ($totalKB -gt 0) { $ram = [pscustomobject]@{ TotalGB = [math]::Round($totalKB / 1MB, 1); InUseGB = [math]::Round(($totalKB - $freeKB) / 1MB, 1); InUsePct = [math]::Round((($totalKB - $freeKB) / $totalKB) * 100, 0) } }
    }
    $cpuObj = [pscustomobject]@{ Name = 'Unknown'; Cores = $null; Threads = $null }
    if ($cpu.Count -gt 0) { $cpuObj = [pscustomobject]@{ Name = ([string]$cpu[0].Name).Trim(); Cores = ($cpu | Measure-Object NumberOfCores -Sum).Sum; Threads = ($cpu | Measure-Object NumberOfLogicalProcessors -Sum).Sum } }

    $gpus = @(Invoke-Safe {
        @(Get-CimInstance Win32_VideoController -ErrorAction Stop | ForEach-Object {
            $age = $null; $dd = ''
            if ($_.DriverDate) { $dd = ([datetime]$_.DriverDate).ToString('yyyy-MM-dd'); $age = [int]((Get-Date) - [datetime]$_.DriverDate).TotalDays }
            [pscustomobject]@{ Name = [string]$_.Name; DriverVersion = [string]$_.DriverVersion; DriverDate = $dd; DriverAgeDays = $age }
        })
    } @() 'Graphics')

    Write-Info 'Reading drives and drive health...'
    $media = Invoke-Safe { Get-DriveMediaTypes } @{} 'Drive types'
    $disks = @(Invoke-Safe {
        @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop | ForEach-Object {
            $t = 'Unknown'
            if ($media.ContainsKey($_.DeviceID)) { $t = $media[$_.DeviceID] }
            $pct = 0
            if ($_.Size -gt 0) { $pct = [math]::Round(($_.FreeSpace / $_.Size) * 100, 0) }
            [pscustomobject]@{ Drive = $_.DeviceID; Label = [string]$_.VolumeName; SizeBytes = [double]$_.Size; FreeBytes = [double]$_.FreeSpace; FreePct = $pct; MediaType = $t }
        })
    } @() 'Drives')
    $driveHealth = @(Invoke-Safe { Get-DriveHealth } @() 'Drive health')

    Write-Info 'Reading startup apps...'
    $startup = @(Invoke-Safe { Get-StartupItems } @() 'Startup apps')
    $top = [pscustomobject]@{ Ram = @(); Cpu = @() }
    if ($Lite) { Write-Info 'Skipping the running-app sample (quick check).' }
    else {
        Write-Info 'Sampling running apps (2 seconds)...'
        $top = Invoke-Safe { Get-TopProcesses } ([pscustomobject]@{ Ram = @(); Cpu = @() }) 'Running apps'
    }
    Write-Info 'Measuring temp files...'
    $capFiles = [int]$global:TK.FolderMaxFiles
    $capSecs = $(if ($Lite) { [double]$global:TK.FolderMaxSecondsLite } else { [double]$global:TK.FolderMaxSecondsFull })
    $tempEst = $false
    $tempEstWhy = @()
    $userMeas = Invoke-Safe { if ($env:TEMP) { Measure-FilesBytesCapped $env:TEMP '*' $true $capFiles $capSecs } else { [pscustomobject]@{ Bytes = 0; Capped = $false; CapReason = ''; Ok = $true } } } $null 'User temp'
    if (-not $userMeas) { $userTemp = [double]0 } else { $userTemp = [double]$userMeas.Bytes; if ($userMeas.Capped) { $tempEst = $true; $tempEstWhy += 'User temp' } }
    if ($userMeas -and $userMeas.Capped) { Write-Info (Get-FolderEstimateLabel $userMeas.CapReason) }
    $winMeas = Invoke-Safe { Measure-FilesBytesCapped (Join-Path $env:SystemRoot 'Temp') '*' $true $capFiles $capSecs } $null 'Windows temp'
    if (-not $winMeas) { $winTemp = [double]0 } else { $winTemp = [double]$winMeas.Bytes; if ($winMeas.Capped) { $tempEst = $true; $tempEstWhy += 'Windows temp' } }
    if ($winMeas -and $winMeas.Capped) { Write-Info (Get-FolderEstimateLabel $winMeas.CapReason) }
    $recMeas = Invoke-Safe { Get-RecycleBinBytesCapped $capFiles $capSecs } $null 'Recycle Bin'
    if (-not $recMeas) { $recycle = [double]0 } else { $recycle = [double]$recMeas.Bytes; if ($recMeas.Capped) { $tempEst = $true; $tempEstWhy += 'Recycle Bin' } }
    if ($recMeas -and $recMeas.Capped) { Write-Info (Get-FolderEstimateLabel $recMeas.CapReason) }
    if ($tempEst) { $global:TK.Notes += ((Get-FolderEstimateLabel '') + ' (' + ($tempEstWhy -join ', ') + '.)') }
    Write-Info 'Checking browsers...'
    $browsersFull = @(Invoke-Safe { @(Get-BrowserInventory) } @() 'Browsers')
    $browsers = @($browsersFull | Select-Object Browser, Profile, CacheBytes, Extensions)
    $browserCache = [double](($browsers | Measure-Object CacheBytes -Sum).Sum)
    $junk = $null
    if ($Lite) { Write-Info 'Skipping leftover cache sizing (quick check).' }
    else {
        Write-Info 'Measuring Windows Update leftovers, shader caches, crash dumps and thumbnails...'
        $junk = Invoke-Safe { Get-JunkSizes } $null 'Windows leftovers / shader caches'
    }
    Write-Info 'Checking security status...'
    $sec = Invoke-Safe { Get-SecurityStatus } ([pscustomobject]@{ DefenderAntivirus = 'Unknown'; RealTimeProtection = 'Unknown'; SignaturesUpdated = ''; DefenderMode = ''; AntivirusProducts = @(); Firewall = 'Unknown' }) 'Security'
    $upd = Invoke-Safe { Get-PendingUpdates $CheckUpdates } ([pscustomobject]@{ Count = $null; Status = 'Not checked'; RestartPending = $false }) 'Windows Update'
    Write-Info 'Checking battery...'
    $battery = Invoke-Safe { Get-BatteryHealth $WorkDir } ([pscustomobject]@{ Present = $false; Batteries = @(); Note = 'Not checked' }) 'Battery'
    $bloat = @()
    if ($Lite) { Write-Info 'Skipping the extra-app list (quick check).' }
    else {
        Write-Info 'Checking installed extra apps...'
        $bloat = @(Invoke-Safe { Get-InstalledBloat } @() 'Extra apps')
    }
    $gaming = Invoke-Safe { Get-GamingStatus } ([pscustomobject]@{ GameMode = 'Unknown'; HardwareGpuScheduling = 'Unknown'; GameBarCaptures = 'Unknown'; BackgroundRecording = 'Unknown' }) 'Gaming settings'
    $plan = Invoke-Safe { Get-ActivePowerPlan } ([pscustomobject]@{ Guid = ''; Name = 'Unknown' }) 'Power plan'
    if ($Lite) {
        $bench = [pscustomobject]@{ CpuMBps = $null; DiskWriteMBps = $null; SmallFilesPerSec = $null; Note = 'Skipped in the quick check. The full before/after report includes it.' }
    } else {
        $bench = Invoke-Safe { Invoke-RoughBenchmark } ([pscustomobject]@{ CpuMBps = $null; DiskWriteMBps = $null; SmallFilesPerSec = $null; Note = 'Speed check failed.' }) 'Speed check'
    }
    Write-Info 'Checking for unexpected remote-access apps and browser hijacks...'
    # Not Invoke-Safe: it would turn a failure into an empty list, which reads as clean.
    $sketchy = @(Get-SketchyFindingsSafe $browsersFull)
    Write-Info 'Reading recent crashes and problem devices...'
    $reliability = Invoke-Safe { Get-ReliabilityInfo } $null 'Recent crashes'
    $devices = Invoke-Safe { Get-ProblemDevices } $null 'Devices'
    # 1.4.1: where the space goes (list only), hibernation file, Chrome AI model, admin-only notes.
    Write-Info 'Measuring where the disk space goes (list only, nothing is changed)...'
    $spaceSecs = $(if ($Lite) { [double]$global:TK.SpaceMaxSecondsLite } else { [double]$global:TK.SpaceMaxSecondsFull })
    $space = Invoke-Safe { Get-SpaceReport $spaceSecs } $null 'Space report'
    if ($space -and $space.Estimate) { Write-Info (Get-FolderEstimateLabel $space.CapReason) }
    $hiber = Invoke-Safe { Get-HibernationInfo } $null 'Hibernation file'
    $chromeAi = Invoke-Safe { Get-ChromeModelInfo } $null 'Chrome on-device AI model'
    $adminNotes = Invoke-Safe { Get-AdminSpaceNotes } $null 'Admin-only space checks'
    # 1.6.0: slow-startup report and SSD TRIM check (both read-only).
    Write-Info 'Reading Windows'' startup log and the SSD TRIM setting (read-only)...'
    $bootPerf = Invoke-Safe { Get-BootPerfReport } $null 'Slow-startup report'
    $trim = Invoke-Safe { Get-TrimStatus } $null 'SSD TRIM check'
    # 1.8.0: page file (read-only).
    $pageFile = Invoke-Safe { Get-PageFileInfo } $null 'Page file'
    # 1.9.0: game and app crash finder (read-only: event logs + Reliability Monitor).
    Write-Info 'Reading crashes, freezes and GPU driver resets from Windows'' logs (read-only)...'
    $crashes = $null
    if (Get-Command -Name Get-CrashScan -ErrorAction SilentlyContinue) { $crashes = Invoke-Safe { Get-CrashScan } $null 'Crash finder' }
    # 1.10.0: sleep and battery (powercfg, read-only) and boot time trend (startup log, read-only).
    $sleepPower = $null; $bootTrend = $null
    if (Get-Command -Name Get-SleepPowerScan -ErrorAction SilentlyContinue) {
        Write-Info 'Reading sleep, wake and battery details (read-only)...'
        $sleepPower = Invoke-Safe { Get-SleepPowerScan ([bool]$isAdmin) $battery } $null 'Sleep and battery'
        $bootTrend = Invoke-Safe { Get-BootTrendScan } $null 'Boot time trend'
    }
    # 2.0.0: OneDrive (folder listing only), Fast Startup, Controlled Folder Access, dirty volumes, restore points. All read-only.
    $oneDrive = $null; $fastStartup = $null; $cfa = $null; $dirtyVol = $null; $restorePts = $null
    if (Get-Command -Name Get-OneDriveScan -ErrorAction SilentlyContinue) {
        Write-Info 'Reading OneDrive folders (listing only, nothing is downloaded)...'
        $oneDrive = Invoke-Safe { Get-OneDriveScan -Lite:([bool]$Lite) } $null 'OneDrive'
    }
    if (Get-Command -Name Get-FastStartupInfo -ErrorAction SilentlyContinue) {
        Write-Info 'Reading Fast Startup, ransomware protection, disk and restore point details (read-only)...'
        $fastStartup = Invoke-Safe { Get-FastStartupInfo } $null 'Fast Startup'
        $cfa = Invoke-Safe { Get-CfaScan } $null 'Controlled Folder Access'
        $dirtyVol = Invoke-Safe { Get-DirtyVolumeScan ([bool]$isAdmin) } $null 'Disk check'
        $restorePts = Invoke-Safe { Get-RestorePointInfo ([bool]$isAdmin) } $null 'Restore points'
    }
    # 2.2.0: antivirus, clock, pending restart / failed updates, Storage Sense, USB selective suspend. All read-only.
    $avScan = $null; $clock = $null; $restartUpd = $null; $storageSense = $null; $usbSuspend = $null
    if (Test-Path -LiteralPath 'function:Get-AvScan') {
        Write-Info 'Reading antivirus, clock, restart, update history, Storage Sense and USB power details (read-only)...'
        $avScan = Invoke-Safe { Get-AvScan } $null 'Antivirus'
        $clock = Invoke-Safe { Get-TimeScan } $null 'Clock'
        $restartUpd = Invoke-Safe { Get-RestartUpdateScan } $null 'Restart and failed updates'
        $storageSense = Invoke-Safe { Get-StorageSenseScan } $null 'Storage Sense'
        $usbSuspend = Invoke-Safe { Get-UsbSuspendInfo } $null 'USB selective suspend'
    }
    # 2.2.0 batch 2: laptops only (nothing is read on a desktop).
    $laptopPower = $null
    if ($battery -and $battery.Present -and (Test-Path -LiteralPath 'function:Get-LaptopPowerScan')) { $laptopPower = Invoke-Safe { Get-LaptopPowerScan } $null 'Laptop power' }
    $winSupport = $null; $winSpace = $null; $winRe = $null
    if (Test-Path -LiteralPath 'function:Get-WinSupportScan') {
        Write-Info 'Reading Windows support status, leftover Windows folders and Recovery Environment (read-only)...'
        $winSupport = Invoke-Safe { Get-WinSupportScan } $null 'Windows support'
        $winSpace = Invoke-Safe { Get-WinSpaceScan -Hiber $hiber -Junk $junk } $null 'Leftover Windows space'
        $winRe = Invoke-Safe { Get-WinReScan } $null 'Windows Recovery Environment'
    }
    $memDiag = $null; $smbv1 = $null; $wifiReport = $null
    if (Test-Path -LiteralPath 'function:Get-MemDiagScan') {
        Write-Info 'Reading Memory Diagnostic results, SMBv1 state and Wi-Fi adapter (read-only)...'
        $memDiag = Invoke-Safe { Get-MemDiagScan } $null 'Memory Diagnostic'
        $smbv1 = Invoke-Safe { Get-Smbv1Scan } $null 'SMBv1'
        $wifiReport = Invoke-Safe { Get-WifiReportScan } $null 'Wireless network report'
    }
    $printer = $null; $audio = $null; $bluetooth = $null
    if (Test-Path -LiteralPath 'function:Get-PrinterScan') {
        Write-Info 'Reading printers, audio devices and Bluetooth (read-only)...'
        $printer = Invoke-Safe { Get-PrinterScan } $null 'Printers'
        $audio = Invoke-Safe { Get-AudioScan } $null 'Audio'
        $bluetooth = Invoke-Safe { Get-BluetoothScan } $null 'Bluetooth'
    }
    $windowedGames = $null
    if (Test-Path -LiteralPath 'function:Get-WindowedGamesScan') {
        $ident = $null
        if ($winSupport -and $null -ne $winSupport.PSObject.Properties['Identity']) { $ident = $winSupport.Identity }
        $windowedGames = Invoke-Safe { Get-WindowedGamesScan $ident } $null 'Windowed games'
    }
    $restartableApps = $null; $deviceEncryption = $null; $camera = $null
    if (Test-Path -LiteralPath 'function:Get-RestartableAppsScan') {
        $restartableApps = Invoke-Safe { Get-RestartableAppsScan } $null 'Restartable apps'
    }
    if (Test-Path -LiteralPath 'function:Get-DeviceEncryptionScan') {
        Write-Info 'Reading device encryption status (read-only, no keys)...'
        $deviceEncryption = Invoke-Safe { Get-DeviceEncryptionScan } $null 'Device encryption'
    }
    if (Test-Path -LiteralPath 'function:Get-CameraScan') {
        $camera = Invoke-Safe { Get-CameraScan } $null 'Camera'
    }
    $fileHistory = $null; $activation = $null; $signInAccess = $null; $workSchool = $null
    if (Test-Path -LiteralPath 'function:Get-FileHistoryScan') {
        Write-Info 'Reading File History, Windows activation and sign-in settings (read-only)...'
        $fileHistory = Invoke-Safe { Get-FileHistoryScan } $null 'Backup'
        $activation = Invoke-Safe { Get-ActivationScan } $null 'Windows activation'
        $signInAccess = Invoke-Safe { Get-SignInAccessScan } $null 'Sign-in and Remote Desktop'
    }
    if (Test-Path -LiteralPath 'function:Get-WorkSchoolScan') {
        Write-Info 'Reading work or school join status (read-only)...'
        $workSchool = Invoke-Safe { Get-WorkSchoolScan } $null 'Work or school'
    }
    $tempProfile = $null
    if (Test-Path -LiteralPath 'function:Get-TempProfileScan') {
        Write-Info 'Checking whether Windows signed you in with a temporary profile (read-only)...'
        $tempProfile = Invoke-Safe { Get-TempProfileScan } $null 'Temporary profile'
    }

    # 3.8.0: drive errors from the System log and the upgrade card. Read-only.
    $diskErrors = $null; $upgrade = $null
    if (Test-Path -LiteralPath 'function:Get-DiskErrorScan') {
        Write-Info 'Reading drive errors from the System log and memory slots (read-only)...'
        $diskErrors = Invoke-Safe { Get-DiskErrorScan } $null 'Disk errors'
        $upgrade = Invoke-Safe { Get-UpgradeScan } $null 'Upgrade options'
    }

    $model = ''
    if ($cs) { $model = (([string]$cs.Manufacturer + ' ' + [string]$cs.Model).Trim()) }
    $toolDrive = ''
    if ([string]$global:TK.Root -match '^([A-Za-z]:)') { $toolDrive = $matches[1].ToUpper() }

    $snap = [pscustomobject][ordered]@{
        Stage          = $Stage
        TakenAt        = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        ToolkitVersion = $global:TK.Version
        ComputerName   = $env:COMPUTERNAME
        RunAsUser      = $env:USERNAME
        RanAsAdmin     = [bool]$isAdmin
        Model          = $model
        IsLaptop       = [bool]$battery.Present
        SystemDrive    = [string]$env:SystemDrive
        ToolkitDrive   = $toolDrive
        Os             = [pscustomobject]@{ Name = $osName; Version = [string]$display; Build = ($build + $(if ($null -ne $ubr) { '.' + $ubr } else { '' })); Architecture = $arch }
        UptimeHours    = $uptimeHours
        LastBoot       = $lastBoot
        Cpu            = $cpuObj
        Gpus           = $gpus
        Ram            = $ram
        Disks          = $disks
        DriveHealth    = $driveHealth
        Battery        = $battery
        Startup        = @($startup | Select-Object Name, State, Scope, Where, Command)
        StartupEnabledCount = @($startup | Where-Object { $_.State -eq 'Enabled' }).Count
        TopRam         = @($top.Ram)
        TopCpu         = @($top.Cpu)
        PowerPlan      = $plan
        Updates        = $upd
        Temp           = [pscustomobject]@{
            UserTempBytes = $userTemp; WindowsTempBytes = $winTemp; TotalBytes = ($userTemp + $winTemp); RecycleBinBytes = $recycle; BrowserCacheBytes = $browserCache
            Estimate = [bool]$tempEst; EstimateParts = @($tempEstWhy)
            UpdateDownloadBytes = $(if ($junk) { $junk.UpdateDownloadBytes } else { $null })
            DeliveryOptBytes    = $(if ($junk) { $junk.DeliveryOptBytes } else { $null })
            ShaderCacheBytes    = $(if ($junk) { $junk.ShaderCacheBytes } else { $null })
            CrashDumpBytes      = $(if ($junk) { $junk.CrashDumpBytes } else { $null })
            ErrorReportBytes    = $(if ($junk) { $junk.ErrorReportBytes } else { $null })
            ThumbnailCacheBytes = $(if ($junk) { $junk.ThumbnailCacheBytes } else { $null })
        }
        Browsers       = $browsers
        Security       = $sec
        Gaming         = $gaming
        Bloat          = $bloat
        Benchmark      = $bench
        Sketchy        = $sketchy
        Reliability    = $reliability
        Devices        = $devices
        Space          = $space
        Hibernation    = $hiber
        ChromeModel    = $chromeAi
        AdminNotes     = $adminNotes
        BootPerf       = $bootPerf
        Trim           = $trim
        PageFile       = $pageFile
        Crashes        = $crashes
        SleepPower     = $sleepPower
        BootTrend      = $bootTrend
        OneDrive       = $oneDrive
        FastStartupInfo = $fastStartup
        Cfa            = $cfa
        DirtyVolumes   = $dirtyVol
        RestorePoints  = $restorePts
        Antivirus      = $avScan
        Clock          = $clock
        RestartUpdates = $restartUpd
        StorageSense   = $storageSense
        UsbSuspend     = $usbSuspend
        LaptopPower    = $laptopPower
        WinSupport     = $winSupport
        WinSpace       = $winSpace
        WinRe          = $winRe
        MemDiag        = $memDiag
        Smbv1          = $smbv1
        WifiReport     = $wifiReport
        Printer        = $printer
        Audio          = $audio
        Bluetooth      = $bluetooth
        WindowedGames  = $windowedGames
        RestartableApps = $restartableApps
        DeviceEncryption = $deviceEncryption
        Camera         = $camera
        FileHistory    = $fileHistory
        Activation     = $activation
        SignInAccess   = $signInAccess
        WorkSchool     = $workSchool
        TempProfile    = $tempProfile
        DiskErrors     = $diskErrors
        Upgrade        = $upgrade
        Lite           = [bool]$Lite
        LiteSkipped     = $(if ($Lite) { @($global:TK.LiteSkippedLabels) } else { @() })
        Health         = @()
        Notes          = @()
    }
    $snap.Health = @(Invoke-Safe { Get-HealthSummary $snap } @() 'Health summary')
    $snap.Notes  = @($global:TK.Notes)
    return $snap
}

# ---------------------------------------------------------------------
#  HTML helpers (plain, self-contained, prints fine)
# ---------------------------------------------------------------------
function Get-HtmlPage([string]$Title, [string]$Body) {
    $css = @'
body{font-family:Segoe UI,Arial,sans-serif;color:#1b1f2a;max-width:960px;margin:0 auto;padding:0 20px 24px;line-height:1.5;background:#fff}
.brand{display:flex;align-items:center;gap:10px;border-top:4px solid #e0242f;padding:14px 0 12px;margin-bottom:18px;border-bottom:1px solid #e6e8ee;font-size:14px;color:#5b6170}
.brand b{color:#1b1f2a;font-size:15px}.logo{display:inline-block;width:22px;height:22px;border-radius:6px;background:#e0242f;color:#fff;text-align:center;line-height:22px;font-weight:700;font-size:13px}
h1{font-size:26px;margin:0 0 4px}h2{font-size:18px;margin-top:30px;border-bottom:1px solid #e6e8ee;padding-bottom:6px}
.sub{color:#5b6170;margin-top:0}table{border-collapse:collapse;width:100%;margin:8px 0;font-size:14px}
th,td{border:1px solid #e3e6ec;padding:7px 10px;text-align:left;vertical-align:top}th{background:#f4f5f8;font-weight:600}
.good{color:#1a7f37;font-weight:600}.bad{color:#b42318;font-weight:600}.note{color:#5b6170;font-size:13px}.warn{color:#8a5a00;font-weight:600}
.box{background:#fff5f5;border:1px solid #f6c9cc;border-left:4px solid #e0242f;border-radius:6px;padding:10px 16px;margin:12px 0}code{font-size:12px;word-break:break-all}
.foot{margin-top:36px;padding-top:12px;border-top:1px solid #e6e8ee;color:#8a8f9c;font-size:12px}
@media print{.brand{border-top-color:#e0242f;-webkit-print-color-adjust:exact;print-color-adjust:exact}}
.st{display:inline-block;padding:2px 8px;border-radius:10px;font-size:13px;font-weight:600;white-space:nowrap}
.st-good{background:#e6f4ea;color:#1a7f37}.st-look{background:#fff4d6;color:#8a5a00}.st-attention{background:#fde7e7;color:#b42318}
.st-unknown,.st-na,.st-info{background:#eee;color:#555}
.st-prot{background:#fff0f0;color:#b3141e;border:1px solid #f6c9cc}
h3{font-size:15px;margin:20px 0 6px;padding-left:8px;border-left:3px solid #e0242f}
h2{border-bottom-color:#f3d3d5}ul{margin:6px 0;padding-left:22px}li{margin:2px 0}
.sum{display:flex;flex-wrap:wrap;gap:10px;margin:16px 0 8px}.sum div{flex:1 1 150px;border:1px solid #e3e6ec;border-top:3px solid #e0242f;border-radius:6px;padding:8px 12px;background:#fff}
.sum b{display:block;font-size:22px;line-height:1.2;color:#1b1f2a}.sum span{color:#5b6170;font-size:13px}
@page{margin:14mm}
@media print{body{max-width:none;padding:0;font-size:12px}h1{font-size:22px}h2{font-size:16px;margin-top:20px}table{font-size:12px}
table,tr,.box,.sum,.sum div{page-break-inside:avoid;break-inside:avoid}h2,h3{page-break-after:avoid;break-after:avoid}
.st,.box,th,.sum div,.logo{-webkit-print-color-adjust:exact;print-color-adjust:exact}a{color:inherit;text-decoration:none}}
'@
    $ver = ''; try { $ver = [string]$global:TK.Version } catch { }
    $brand = '<div class="brand"><span class="logo"><svg width="11" height="14" viewBox="0 0 11 14" style="vertical-align:-2px"><path d="M7 0L0.5 8H5L4 14L10.5 6H6L7 0Z" fill="#fff"/></svg></span><b>PC Tune-up Toolkit</b><span>by NosBuilds</span></div>'
    $foot = '<div class="foot">Created by PC Tune-up Toolkit ' + (ConvertTo-HtmlText $ver) + ' by NosBuilds. Works offline; nothing in this report was sent anywhere.</div>'
    return "<!DOCTYPE html><html><head><meta charset=`"utf-8`"><title>$(ConvertTo-HtmlText $Title)</title><style>$css</style></head><body>$brand$Body$foot</body></html>"
}

# 3.6.0: one-page plain-English checkup report (red accent, saved in Reports).
function ConvertTo-CheckupCardList($S) {
    $cards = @()
    if ($S -and $S.Health) {
        foreach ($h in @($S.Health)) {
            if (-not $h) { continue }
            $title = [string]$h.Area
            try { if (Get-Command Get-AreaLabel -ErrorAction SilentlyContinue) { $title = Get-AreaLabel $title } } catch { }
            $cards += [pscustomobject]@{ Title = $title; Level = [string]$h.Level; Text = [string]$h.Detail }
        }
    }
    return @($cards)
}

function New-CheckupReportHtml($S, $Cards = $null, [switch]$Share) {
    if (-not $Cards -or @($Cards).Count -eq 0) { $Cards = @(ConvertTo-CheckupCardList $S) }
    $split = $null
    try { if (Get-Command Get-SimpleCheckupSplit -ErrorAction SilentlyContinue) { $split = Get-SimpleCheckupSplit $Cards } } catch { }
    if (-not $split) {
        $fix = @($Cards | Where-Object { $_.Level -eq 'Attention' })
        $look = @($Cards | Where-Object { $_.Level -eq 'Look' })
        $fine = @($Cards | Where-Object { $_.Level -ne 'Attention' -and $_.Level -ne 'Look' })
        $verdict = 'Your PC looks healthy'
        try { if (Get-Command Get-SimpleVerdictText -ErrorAction SilentlyContinue) { $verdict = Get-SimpleVerdictText @($fix).Count @($look).Count } } catch { }
        $split = [pscustomobject]@{ Fix = $fix; Look = $look; Fine = $fine; Verdict = $verdict }
    }
    $h = { param($x)
        $s = [string]$x
        if ($Share) {
            try { if (Get-Command Protect-ShareSafe -ErrorAction SilentlyContinue) { $s = Protect-ShareSafe $s $null } } catch { }
        }
        if (Get-Command ConvertTo-HtmlText -ErrorAction SilentlyContinue) { return (ConvertTo-HtmlText $s) }
        return $s
    }
    $b = New-Object Text.StringBuilder
    [void]$b.Append('<h1>Checkup report</h1>')
    $who = ''
    try { if ($S.ComputerName) { $who = [string]$S.ComputerName } } catch { }
    $when = ''
    try { if ($S.TakenAt) { $when = [string]$S.TakenAt } } catch { }
    $sub = @()
    if ($who) { $sub += $who }
    if ($when) { $sub += $when }
    $sub += ('Toolkit ' + [string]$global:TK.Version)
    [void]$b.Append('<p class="sub">' + (& $h ($sub -join ' | ')) + '</p>')
    [void]$b.Append('<div class="box"><b>' + (& $h $split.Verdict) + '</b></div>')
    $sections = @(
        @{ Title = 'Needs fixing'; Items = @($split.Fix); Empty = 'Nothing needs fixing.' },
        @{ Title = 'Worth a look'; Items = @($split.Look); Empty = 'Nothing extra to look at.' },
        @{ Title = 'Fine'; Items = @($split.Fine); Empty = 'No passing checks were listed.' }
    )
    foreach ($sec in $sections) {
        [void]$b.Append('<h2>' + (& $h $sec.Title) + '</h2>')
        $items = @($sec.Items)
        if ($items.Count -eq 0) { [void]$b.Append('<p class="note">' + (& $h $sec.Empty) + '</p>'); continue }
        [void]$b.Append('<ul>')
        foreach ($c in $items) {
            $title = ''
            $text = ''
            try { $title = [string](Get-SimpleCardTitle $c) } catch { try { $title = [string]$c.Title } catch { } }
            try { if (Get-Command Get-SimpleCardBodyText -ErrorAction SilentlyContinue) { $text = Get-SimpleCardBodyText $c } else { $text = [string]$c.Text } } catch { try { $text = [string]$c.Text } catch { } }
            if (-not $title) { $title = 'Check' }
            $line = $title
            if ($text) { $line = $title + ' - ' + $text }
            [void]$b.Append('<li><b>' + (& $h $title) + '</b>')
            if ($text) { [void]$b.Append('  -  ' + (& $h $text)) }
            [void]$b.Append('</li>')
        }
        [void]$b.Append('</ul>')
    }
    [void]$b.Append('<p class="note">This is a one-page checkup. It was not sent anywhere. Nothing was changed to make this report. Harmless items such as temporary files, known-harmless devices, and normal inventories are listed under Fine, not as problems.</p>')
    $title = 'Checkup report'
    if ($split.Verdict) { $title = 'Checkup report  -  ' + [string]$split.Verdict }
    return (Get-HtmlPage $title $b.ToString())
}

function Save-CheckupReport($S, [string]$Dir, $Cards = $null, [switch]$Share) {
    if (-not $Dir) { $Dir = [string]$global:TK.Session }
    if (-not $Dir) { return $null }
    New-Item -ItemType Directory -Path $Dir -Force -ErrorAction SilentlyContinue | Out-Null
    $html = New-CheckupReportHtml $S $Cards -Share:$Share
    $path = Join-Path $Dir 'checkup.html'
    $html | Out-File -FilePath $path -Encoding utf8
    try { $script:LastCheckupPath = $path } catch { }
    return $path
}

# Rows: array of arrays of cell text. Cells are HTML-encoded unless they start with '<!raw>'.
function Get-HtmlTable([string[]]$Headers, $Rows) {
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append('<table><tr>')
    foreach ($h in $Headers) { [void]$sb.Append('<th>' + (ConvertTo-HtmlText $h) + '</th>') }
    [void]$sb.Append('</tr>')
    foreach ($r in $Rows) {
        [void]$sb.Append('<tr>')
        foreach ($c in $r) {
            $s = [string]$c
            if ($s.StartsWith('<!raw>')) { [void]$sb.Append('<td>' + $s.Substring(6) + '</td>') }
            else { [void]$sb.Append('<td>' + (ConvertTo-HtmlText $s) + '</td>') }
        }
        [void]$sb.Append('</tr>')
    }
    [void]$sb.Append('</table>')
    return $sb.ToString()
}

# Display names for health areas (the stored Area names stay the same so old reports still compare).
function Get-AreaLabel([string]$Area) {
    if ($Area -eq 'Disk space') { return 'Storage' }
    if ($Area -eq 'Startup load') { return 'Startup apps' }
    return $Area
}

# Plain-English health table (Good / Worth a look / Needs attention).
function Get-HealthHtml($Rows) {
    $t = @()
    foreach ($r in @($Rows)) { $t += ,@((Get-AreaLabel $r.Area), (Get-LevelBadge $r.Level (Get-RowLabel $r)), $r.Detail) }
    if ($t.Count -eq 0) { return '<p>Health summary not available.</p>' }
    return (Get-HtmlTable @('Area', 'Status', 'What we found') $t) + '<p class="note">Statuses use simple fixed thresholds (listed in the README). There is deliberately no overall rating.</p>'
}

function Get-BenchText($v, [string]$Unit) { if ($null -eq $v) { return 'n/a' }; return ('{0:N0} {1}' -f $v, $Unit) }


function Get-QuietHealthHtml($S, [bool]$IsAdmin = $false, $Secrets = $null, [switch]$Share) {
    $h = { param($x)
        $s = [string]$x
        if ($Share -or $null -ne $Secrets) {
            if (Get-Command Protect-ShareSafe -ErrorAction SilentlyContinue) { $s = Protect-ShareSafe $s $Secrets }
        }
        return (ConvertTo-HtmlText $s)
    }
    $cards = @()
    try { $cards = @(Get-ShareCardsFromSnapshot $S $IsAdmin) } catch { $cards = @() }
    $b = New-Object Text.StringBuilder
    [void]$b.Append('<h2>At a glance</h2>')
    $glance = ''
    try {
        if (Get-Command Get-GlanceText -ErrorAction SilentlyContinue) { $glance = Get-GlanceText (Get-GlanceSummary @($S.Health)) }
    } catch { }
    if ($glance) { [void]$b.Append('<p>' + (& $h $glance) + '</p>') }
    else { [void]$b.Append('<p>Health summary not available.</p>') }
    $next = $null
    try { if (Get-Command Get-WhatToDoNext -ErrorAction SilentlyContinue) { $next = Get-WhatToDoNext $cards } } catch { }
    [void]$b.Append('<h2>What to do next</h2>')
    if ($next -and $next.Text) { [void]$b.Append('<p>' + (& $h $next.Text) + '</p>') }
    elseif ($next -and $next.Lines) { [void]$b.Append('<ul>'); foreach ($ln in @($next.Lines)) { [void]$b.Append('<li>' + (& $h $ln) + '</li>') }; [void]$b.Append('</ul>') }
    else { [void]$b.Append('<p>Nothing needs attention right now.</p>') }
    $split = $null
    try { if (Get-Command Split-HealthCardsByFine -ErrorAction SilentlyContinue) { $split = Split-HealthCardsByFine $cards } } catch { }
    $open = @(); $fine = @()
    if ($split) { $open = @($split.Open); $fine = @($split.Fine) }
    $look = @(); $info = @()
    foreach ($c in $open) {
        $k = 'Look'
        try { if (Get-Command Get-GlanceKind -ErrorAction SilentlyContinue) { $k = Get-GlanceKind ([string]$c.Level) } } catch { }
        if ($k -eq 'Info') { $info += $c } else { $look += $c }
    }
    [void]$b.Append('<h2>Needs a look</h2>')
    if ($look.Count -eq 0) { [void]$b.Append('<p>Nothing needs a look.</p>') }
    else {
        [void]$b.Append('<ul>')
        foreach ($c in $look) {
            $title = [string]$c.Title
            $lvl = [string]$c.Level
            $txt = [string]$c.Text
            [void]$b.Append('<li><b>' + (& $h $title) + '</b> [' + (& $h $lvl) + ']: ' + (& $h $txt) + '</li>')
        }
        [void]$b.Append('</ul>')
    }
    if ($info.Count -gt 0) {
        [void]$b.Append('<h2>Also worth knowing</h2><ul>')
        foreach ($c in $info) {
            [void]$b.Append('<li><b>' + (& $h ([string]$c.Title)) + '</b>: ' + (& $h ([string]$c.Text)) + '</li>')
        }
        [void]$b.Append('</ul>')
    }
    [void]$b.Append('<h2>These look fine</h2>')
    if ($fine.Count -eq 0) { [void]$b.Append('<p>No cards were in the looks-fine group.</p>') }
    else {
        [void]$b.Append('<ul>')
        foreach ($c in $fine) { [void]$b.Append('<li>' + (& $h ([string]$c.Title)) + '</li>') }
        [void]$b.Append('</ul>')
        [void]$b.Append('<p class="note">Titles only. Full text is in Full details below.</p>')
    }
    [void]$b.Append('<p class="note">Statuses use simple fixed thresholds (listed in the README). There is deliberately no overall rating.</p>')
    return $b.ToString()
}

function ConvertTo-SnapshotHtml($S, $Secrets = $null, [switch]$Share) {
    $title = $(if ($S.Stage -eq 'after') { 'After report' } elseif ($S.Stage -eq 'before') { 'Before report' } else { 'PC check' })
    $b = New-Object Text.StringBuilder
    $isAdmin = $false
    if ($null -ne $S.PSObject.Properties['RanAsAdmin']) { $isAdmin = [bool]$S.RanAsAdmin }
    $h1 = $title
    if (-not $Share -and $S.ComputerName) { $h1 = $title + ': ' + $S.ComputerName }
    [void]$b.Append('<h1>' + (ConvertTo-HtmlText $h1) + '</h1>')
    [void]$b.Append('<p class="sub">Taken ' + (ConvertTo-HtmlText $S.TakenAt) + ' &middot; PC Tune-up Toolkit ' + (ConvertTo-HtmlText $S.ToolkitVersion) + '</p>')
    if ($Share) { [void]$b.Append('<p class="note">' + (ConvertTo-HtmlText (Get-ShareHeader)) + '</p>') }

    [void]$b.Append((Get-QuietHealthHtml $S $isAdmin $Secrets -Share:$Share))
    [void]$b.Append('<h2>Full details</h2>')
    [void]$b.Append('<h3>Health at a glance</h3>')
    [void]$b.Append((Get-HealthHtml $S.Health))
    if (@($S.Notes).Count -gt 0) {
        [void]$b.Append('<div class="box"><b>Notes about this report</b><ul>')
        foreach ($n in @($S.Notes)) { [void]$b.Append('<li>' + (ConvertTo-HtmlText $n) + '</li>') }
        [void]$b.Append('</ul></div>')
    }

    [void]$b.Append('<h2>This PC</h2>')
    $gpuText = (@(@($S.Gpus) | ForEach-Object { $_.Name + ' (driver ' + $_.DriverVersion + ', ' + $_.DriverDate + ')' }) -join '; ')
    [void]$b.Append((Get-HtmlTable @('Item', 'Value') @(
        @('Model', $S.Model),
        @('Windows', (($S.Os.Name + ' ' + $S.Os.Version).Trim() + $(if ($S.Os.Build) { ' (build ' + $S.Os.Build + ', ' + $S.Os.Architecture + ')' } else { '' }))),
        @('Processor', ($S.Cpu.Name + ', ' + $S.Cpu.Cores + ' cores / ' + $S.Cpu.Threads + ' threads')),
        @('Graphics', $gpuText),
        @('Memory (RAM)', $(if ($S.Ram) { '{0} GB total, {1} GB in use ({2}%)' -f $S.Ram.TotalGB, $S.Ram.InUseGB, $S.Ram.InUsePct } else { 'Unknown' })),
        @('Time since restart', ('{0} hours (last start {1}). With Fast Startup on, Shut down does not reset this; Restart does.' -f $S.UptimeHours, $S.LastBoot)),
        @('Power plan', $S.PowerPlan.Name)
    )))

    [void]$b.Append('<h2>Drives</h2>')
    $rows = @(); foreach ($d in @($S.Disks)) { $rows += ,@($d.Drive, $d.Label, $d.MediaType, (Format-Bytes $d.SizeBytes), (Format-Bytes $d.FreeBytes), ([string]$d.FreePct + '%')) }
    [void]$b.Append((Get-HtmlTable @('Drive', 'Name', 'Type', 'Size', 'Free', 'Free %') $rows))

    [void]$b.Append('<h2>Drive health</h2>')
    $rows = @()
    $adm = $false; if ($null -ne $S.PSObject.Properties['RanAsAdmin']) { $adm = [bool]$S.RanAsAdmin }
    foreach ($d in @(@($S.DriveHealth) | Where-Object { $_ })) {
        $v = Get-StorageDriveVerdict $d $adm
        $extra = @()
        if ($null -ne $d.WearPct) { $extra += ('wear ' + $d.WearPct + '%') }
        if ($null -ne $d.TemperatureC) { $extra += ([string]$d.TemperatureC + ' C') }
        if ($null -ne $d.PowerOnHours) { $extra += ('{0:N0} hours powered on' -f $d.PowerOnHours) }
        if ($null -ne $d.ReadErrorsUncorrected -or $null -ne $d.WriteErrorsUncorrected) { $extra += ('uncorrected errors R ' + $d.ReadErrorsUncorrected + ' / W ' + $d.WriteErrorsUncorrected) }
        $txt = ($extra -join ', '); if ($d.Note) { $txt = ($txt + ' ' + $d.Note).Trim() }
        if ($v.Level -eq 'Unknown' -and $v.Reason) { $txt = ($txt + ' Not checked: ' + $v.Reason).Trim() }
        elseif ($v.NeedsAdmin -and $v.Level -ne 'Unknown') { $txt = ($txt + ' Basic check (Windows'' own drive status); wear and error counters need admin.').Trim() }
        $rows += ,@($d.Name, ($d.MediaType + ' / ' + $d.BusType), (Format-Bytes $d.SizeBytes), (Get-LevelBadge $v.Level $(if ($null -ne $v.PSObject.Properties['Basic'] -and $v.Basic) { $global:TK.BasicCheckLabel } else { '' })), ($d.HealthStatus + ' / ' + $d.OperationalStatus), $txt)
    }
    if ($rows.Count -eq 0) { [void]$b.Append('<p>Windows did not report any drive health data.</p>') }
    else { [void]$b.Append((Get-HtmlTable @('Drive', 'Type', 'Size', 'Status', 'Windows says', 'Details') $rows)) }

    if ($S.Battery -and $S.Battery.Present) {
        [void]$b.Append('<h2>Battery</h2>')
        $rows = @()
        foreach ($bt in @($S.Battery.Batteries)) {
            $h = 'n/a'; if ($null -ne $bt.HealthPct) { $h = [string]$bt.HealthPct + '%' }
            $c = 'not reported'; if ($null -ne $bt.CycleCount) { $c = [string]$bt.CycleCount }
            $rows += ,@($bt.Name, ('{0:N0} mWh' -f $bt.DesignmWh), ('{0:N0} mWh' -f $bt.FullChargemWh), $h, $c)
        }
        if ($rows.Count -gt 0) { [void]$b.Append((Get-HtmlTable @('Battery', 'Capacity when new', 'Capacity now', 'Health', 'Charge cycles') $rows)) }
        [void]$b.Append('<p class="note">' + (ConvertTo-HtmlText $S.Battery.Note) + '</p>')
    }

    [void]$b.Append('<h2>Junk files</h2>')
    $junkRows = @(
        @('Temp files (this user)', (Format-MeasuredBytes $S.Temp.UserTempBytes ([bool]$S.Temp.Estimate))),
        @('Temp files (Windows)', (Format-MeasuredBytes $S.Temp.WindowsTempBytes ([bool]$S.Temp.Estimate))),
        @('Recycle Bin', (Format-MeasuredBytes $S.Temp.RecycleBinBytes ([bool]$S.Temp.Estimate))),
        @('Browser caches', (Format-Bytes $S.Temp.BrowserCacheBytes))
    )
    foreach ($jr in (Get-JunkRowDefs)) {
        $v = $S.Temp.($jr.Prop)
        if ($null -ne $v) { $junkRows += ,@($jr.Label, (Format-Bytes $v)) }
    }
    [void]$b.Append((Get-HtmlTable @('Where', 'Size') $junkRows))

    [void]$b.Append((Get-SpaceHtml $S))
    [void]$b.Append((Get-V160Html $S))

    [void]$b.Append('<h2>Health and security</h2>')
    $upd = $S.Updates.Status
    if ($null -ne $S.Updates.Count) { $upd = [string]$S.Updates.Count + ' pending' }
    if ($S.Updates.RestartPending) { $upd += '; a restart is waiting to finish updates' }
    [void]$b.Append((Get-HtmlTable @('Check', 'Status') @(
        @('Microsoft Defender antivirus', $S.Security.DefenderAntivirus),
        @('Real-time protection', $S.Security.RealTimeProtection),
        @('Virus definitions last updated', $S.Security.SignaturesUpdated),
        @('Antivirus registered with Windows', (@($S.Security.AntivirusProducts) -join ', ')),
        @('Firewall', $S.Security.Firewall),
        @('Windows updates', $upd)
    )))

    [void]$b.Append('<h2>Startup apps (' + $S.StartupEnabledCount + ' start automatically)</h2>')
    $rows = @(); foreach ($i in @($S.Startup)) { $rows += ,@($i.Name, $i.State, $i.Scope, $i.Where) }
    [void]$b.Append((Get-HtmlTable @('App', 'State', 'For', 'Where') $rows))

    [void]$b.Append('<h2>Busiest apps right now</h2>')
    $rows = @(); foreach ($p in @($S.TopRam)) { $rows += ,@($p.Name, $p.Count, ([string]$p.MB + ' MB')) }
    [void]$b.Append((Get-HtmlTable @('App (by memory)', 'Processes', 'Memory') $rows))
    $rows = @(); foreach ($p in @($S.TopCpu)) { $rows += ,@($p.Name, ([string]$p.Pct + '%')) }
    [void]$b.Append((Get-HtmlTable @('App (by CPU over 2 seconds)', 'CPU') $rows))

    [void]$b.Append('<h2>Gaming settings</h2>')
    [void]$b.Append((Get-HtmlTable @('Setting', 'Status') @(
        @('Game Mode', $S.Gaming.GameMode),
        @('Hardware-accelerated GPU scheduling', $S.Gaming.HardwareGpuScheduling),
        @('Game Bar captures', $S.Gaming.GameBarCaptures),
        @('Background recording', $S.Gaming.BackgroundRecording)
    )))

    [void]$b.Append('<h2>Preinstalled extra apps found</h2>')
    if (@($S.Bloat).Count -eq 0) { [void]$b.Append('<p>None from the toolkit''s list.</p>') }
    else { $rows = @(); foreach ($x in @($S.Bloat)) { $rows += ,@($x.Label, $x.Name) }; [void]$b.Append((Get-HtmlTable @('App', 'Package') $rows)) }

    [void]$b.Append('<h2>Browsers and extensions</h2>')
    $rows = @()
    foreach ($br in @($S.Browsers)) {
        foreach ($e in @($br.Extensions)) {
            $flag = ''; if ($e.Flag) { $flag = '<!raw><span class="bad">' + (ConvertTo-HtmlText $e.Flag) + '</span>' }
            $rows += ,@(($br.Browser + ' / ' + $br.Profile), $e.Name, $e.Id, $e.Store, $flag)
        }
    }
    if (@($S.Browsers).Count -eq 0) { [void]$b.Append('<p>No Chrome, Edge, Brave, Opera or Firefox profiles found for this user.</p>') }
    elseif ($rows.Count -eq 0) { [void]$b.Append('<p>No extensions installed.</p>') }
    else { [void]$b.Append((Get-HtmlTable @('Browser / profile', 'Extension', 'ID', 'Installed from', 'Flag') $rows)) }

    if (@($S.Sketchy).Count -gt 0 -or ($null -ne $S.PSObject.Properties['Sketchy'])) {
        [void]$b.Append('<h2>Anything sketchy?</h2>')
        # 3.9.1: parts that could not run have their own heading and are never counted as "clean".
        $skAll = @($S.Sketchy | Where-Object { $_ })
        $skNot = @($skAll | Where-Object { [string]$_.Kind -eq 'notchecked' })
        $skFind = @($skAll | Where-Object { [string]$_.Kind -ne 'notchecked' })
        if ($skFind.Count -eq 0 -and $skNot.Count -eq 0) { [void]$b.Append('<p>No unexpected remote-access apps, browser hijacks or flagged extensions were found.</p>') }
        if ($skFind.Count -gt 0) {
            $rows = @()
            foreach ($f in $skFind) { $rows += ,@($f.Title, $f.Detail) }
            [void]$b.Append((Get-HtmlTable @('What', 'Why it is worth a look') $rows))
            [void]$b.Append('<p class="note">This is a report only. Nothing was removed or turned off. Remote-access apps and unusual browser settings are often legitimate, and also show up in support scams.</p>')
        }
        if ($skNot.Count -gt 0) {
            [void]$b.Append('<h3>Could not be checked</h3>')
            $rows = @()
            foreach ($f in $skNot) { $rows += ,@((([string]$f.Title) -replace ' \(could not be checked\)$', ''), $f.Detail) }
            [void]$b.Append((Get-HtmlTable @('What', 'Why it could not be checked') $rows))
            $lead = 'This is not a clean result: '
            if ($skFind.Count -eq 0) { $lead += 'nothing worth a look was found in the parts that ran, but ' }
            [void]$b.Append('<p class="note">' + $lead + 'not every part of this check could run, so the toolkit cannot say these areas are clean.</p>')
        }
    }
    if ($S.Reliability) {
        [void]$b.Append('<h2>Recent crashes</h2>')
        $rel = $S.Reliability
        $days = 14; if ($rel.Days) { $days = $rel.Days }
        [void]$b.Append((Get-HtmlTable @('Check', 'Last ' + [string]$days + ' days') @(
            @('Unexpected shutdowns', $(if ($null -ne $rel.UnexpectedShutdowns) { [string]$rel.UnexpectedShutdowns } else { 'n/a' })),
            @('Crash dumps (bugcheck)', $(if ($null -ne $rel.Bugchecks) { [string]$rel.Bugchecks } else { 'n/a' })),
            @('App crashes', $(if ($null -ne $rel.AppCrashes) { [string]$rel.AppCrashes } else { 'n/a' }))
        )))
        if ($rel.Note) { [void]$b.Append('<p class="note">' + (ConvertTo-HtmlText $rel.Note) + '</p>') }
    }
    if ($null -ne $S.PSObject.Properties['Crashes'] -and $S.Crashes -and (Get-Command -Name Get-CrashVerdict -ErrorAction SilentlyContinue)) {
        $cv = Get-CrashVerdict $S.Crashes
        [void]$b.Append('<h2>Crashes and freezes</h2>')
        [void]$b.Append('<p>' + ((Get-LevelBadge $cv.Level).Substring(6)) + '</p>')
        [void]$b.Append('<ul>')
        foreach ($l in @($cv.Lines)) { [void]$b.Append('<li>' + (ConvertTo-HtmlText $l) + '</li>') }
        [void]$b.Append('</ul>')
        [void]$b.Append('<p class="note">' + (ConvertTo-HtmlText $cv.Sub) + '</p>')
    }
    foreach ($pair in @(@('SleepPower', 'Sleep and battery'), @('BootTrend', 'Boot time trend'))) {
        if ($null -eq $S.PSObject.Properties[$pair[0]] -or -not (Get-Command -Name Get-SleepPowerVerdict -ErrorAction SilentlyContinue)) { continue }
        $pv = $(if ($pair[0] -eq 'SleepPower') { Get-SleepPowerVerdict $S.SleepPower } else { Get-BootTrendVerdict $S.BootTrend })
        [void]$b.Append('<h2>' + $pair[1] + '</h2>')
        [void]$b.Append('<p>' + ((Get-LevelBadge $pv.Level).Substring(6)) + $(if ($pv.NeedsAdmin) { ' ' + (ConvertTo-HtmlText $global:TK.NeedsAdminBadge) } else { '' }) + '</p>')
        [void]$b.Append('<ul>')
        foreach ($l in @($pv.Lines)) { [void]$b.Append('<li>' + (ConvertTo-HtmlText $l) + '</li>') }
        [void]$b.Append('</ul>')
        [void]$b.Append('<p class="note">' + (ConvertTo-HtmlText $pv.Sub) + '</p>')
    }
    # 2.0.0 sections.
    if (Get-Command -Name Get-OneDriveVerdict -ErrorAction SilentlyContinue) {
        $v2 = @()
        if ($null -ne $S.PSObject.Properties['OneDrive']) { $v2 += ,@('OneDrive', (Get-OneDriveVerdict $S.OneDrive)) }
        if ($null -ne $S.PSObject.Properties['RestorePoints']) { $v2 += ,@('Restore points', (Get-RestorePointVerdict $S.RestorePoints)) }
        if ($null -ne $S.PSObject.Properties['DirtyVolumes']) { $v2 += ,@('Disk check (dirty flag)', (Get-DirtyVolumeVerdict $S.DirtyVolumes)) }
        if ($null -ne $S.PSObject.Properties['FastStartupInfo']) { $fv = Get-FastStartupVerdict $S.FastStartupInfo; $v2 += ,@('Fast Startup', [pscustomobject]@{ Level = $fv.Level; Lines = @($fv.Text); Sub = $fv.Sub; NeedsAdmin = $false; Label = '' }) }
        if ($null -ne $S.PSObject.Properties['Cfa']) { $v2 += ,@('Controlled Folder Access', (Get-CfaVerdict $S.Cfa)) }
        foreach ($pair in $v2) {
            $pv = $pair[1]
            $lbl = ''; if ($null -ne $pv.PSObject.Properties['Label']) { $lbl = [string]$pv.Label }
            [void]$b.Append('<h2>' + (ConvertTo-HtmlText $pair[0]) + '</h2>')
            [void]$b.Append('<p>' + ((Get-LevelBadge $pv.Level $lbl).Substring(6)) + $(if ($pv.NeedsAdmin) { ' ' + (ConvertTo-HtmlText $global:TK.NeedsAdminBadge) } else { '' }) + '</p>')
            [void]$b.Append('<ul>')
            foreach ($l in @($pv.Lines)) { [void]$b.Append('<li>' + (ConvertTo-HtmlText $l) + '</li>') }
            [void]$b.Append('</ul>')
            if ($pv.Sub) { [void]$b.Append('<p class="note">' + (ConvertTo-HtmlText $pv.Sub) + '</p>') }
        }
    }
    # 2.2.0 sections.
    if (Test-Path -LiteralPath 'function:Get-V220Verdicts') {
        foreach ($pair in @(Get-V220Verdicts $S)) {
            $pv = $pair[1]
            [void]$b.Append('<h2>' + (ConvertTo-HtmlText $pair[0]) + '</h2>')
            [void]$b.Append('<p>' + ((Get-LevelBadge $pv.Level).Substring(6)) + $(if ($pv.NeedsAdmin) { ' ' + (ConvertTo-HtmlText $global:TK.NeedsAdminBadge) } else { '' }) + '</p>')
            [void]$b.Append('<ul>')
            foreach ($l in @($pv.Lines)) { [void]$b.Append('<li>' + (ConvertTo-HtmlText $l) + '</li>') }
            [void]$b.Append('</ul>')
            if ($pv.Sub) { [void]$b.Append('<p class="note">' + (ConvertTo-HtmlText $pv.Sub) + '</p>') }
        }
    }
    if (Test-Path -LiteralPath 'function:Get-V230Verdicts') {
        foreach ($pair in @(Get-V230Verdicts $S)) {
            $pv = $pair[1]
            [void]$b.Append('<h2>' + (ConvertTo-HtmlText $pair[0]) + '</h2>')
            [void]$b.Append('<p>' + ((Get-LevelBadge $pv.Level).Substring(6)) + $(if ($pv.NeedsAdmin) { ' ' + (ConvertTo-HtmlText $global:TK.NeedsAdminBadge) } else { '' }) + '</p>')
            [void]$b.Append('<ul>')
            foreach ($l in @($pv.Lines)) { [void]$b.Append('<li>' + (ConvertTo-HtmlText $l) + '</li>') }
            [void]$b.Append('</ul>')
            if ($pv.Sub) { [void]$b.Append('<p class="note">' + (ConvertTo-HtmlText $pv.Sub) + '</p>') }
        }
    }
    if (Test-Path -LiteralPath 'function:Get-V240Verdicts') {
        foreach ($pair in @(Get-V240Verdicts $S)) {
            $pv = $pair[1]
            [void]$b.Append('<h2>' + (ConvertTo-HtmlText $pair[0]) + '</h2>')
            [void]$b.Append('<p>' + ((Get-LevelBadge $pv.Level).Substring(6)) + $(if ($pv.NeedsAdmin) { ' ' + (ConvertTo-HtmlText $global:TK.NeedsAdminBadge) } else { '' }) + '</p>')
            [void]$b.Append('<ul>')
            foreach ($l in @($pv.Lines)) { [void]$b.Append('<li>' + (ConvertTo-HtmlText $l) + '</li>') }
            [void]$b.Append('</ul>')
            if ($pv.Sub) { [void]$b.Append('<p class="note">' + (ConvertTo-HtmlText $pv.Sub) + '</p>') }
        }
    }
    if ($S.Devices) {
        [void]$b.Append('<h2>Problem devices</h2>')
        $probs = @($S.Devices.Problem)
        if ($probs.Count -eq 0) { [void]$b.Append('<p>No problem devices were reported by Windows.</p>') }
        else {
            $rows = @()
            foreach ($d in $probs) {
                $kn = ''
                try { $kn = [string]$d.KnownNote } catch { }
                if (-not $kn) { $k = Get-KnownDeviceNote $d; if ($k) { $kn = $k.Note } }
                if ($kn) { $kn = '<!raw><span class="good">Known harmless.</span> ' + (ConvertTo-HtmlText $kn) }
                $rows += ,@($d.Name, ('Error ' + $d.ErrorCode), $d.PnpClass, $kn)
            }
            [void]$b.Append((Get-HtmlTable @('Device', 'Windows code', 'Type', 'What it means') $rows))
        }
        if ($S.Devices.Note) { [void]$b.Append('<p class="note">' + (ConvertTo-HtmlText $S.Devices.Note) + '</p>') }
    }

    [void]$b.Append('<h2>Rough speed check</h2>')
    [void]$b.Append((Get-HtmlTable @('Test', 'Result') @(
        @('Processor (single core hashing)', (Get-BenchText $S.Benchmark.CpuMBps 'MB/s')),
        @('Drive write (256 MB, uncached)', (Get-BenchText $S.Benchmark.DiskWriteMBps 'MB/s')),
        @('Small files (write+read+delete)', (Get-BenchText $S.Benchmark.SmallFilesPerSec 'files/s'))
    )))
    [void]$b.Append('<p class="note">' + (ConvertTo-HtmlText $S.Benchmark.Note) + ' This is not a score. It is only useful for comparing this same PC before and after.</p>')

    $pageTitle = $title
    if (-not $Share -and $S.ComputerName) { $pageTitle = $title + ': ' + $S.ComputerName }
    $body = $b.ToString()
    if ($Share) {
        if ($null -eq $Secrets -and (Get-Command Get-ShareSecrets -ErrorAction SilentlyContinue)) {
            try { $Secrets = @(Get-ShareSecrets 0) } catch { $Secrets = @() }
        }
        if ($Secrets -and (Get-Command Protect-ShareSafe -ErrorAction SilentlyContinue)) { $body = Protect-ShareSafe $body $Secrets }
        if ($S.ComputerName) { $body = $body.Replace([string]$S.ComputerName, '(hidden)') }
    }
    return (Get-HtmlPage $pageTitle $body)
}

# ---------------------------------------------------------------------
#  1.4.1 space sections (list only). Older reports simply lack them.
# ---------------------------------------------------------------------
function Get-ProtectedCell([string]$Why) {
    if (-not $Why) { return '' }
    return ('<!raw><span class="st st-prot">Protected</span> ' + (ConvertTo-HtmlText $Why))
}

function Get-SpaceHtml($S, [switch]$Short) {
    if (-not $S) { return '' }
    $has = { param($n) $null -ne $S.PSObject.Properties[$n] -and $null -ne $S.$n }
    if (-not ((& $has 'Space') -or (& $has 'Hibernation') -or (& $has 'ChromeModel') -or (& $has 'AdminNotes'))) { return '' }
    $b = New-Object Text.StringBuilder
    $title = 'Where the space goes'
    if ($Short) { $title = 'Where the space goes now' }
    [void]$b.Append('<h2>' + $title + '</h2>')
    [void]$b.Append('<p class="note">List only. The toolkit never deletes or uninstalls anything in these lists. Items marked Protected (personal files, games, game worlds and saves, launchers, wallpaper) are never cleaned.</p>')
    if (& $has 'Space') {
        $sp = $S.Space
        $rows = @()
        foreach ($f in @($sp.Folders)) { if ($f) { $rows += ,@($f.Label, (Format-Bytes $f.Bytes), $f.Modified, (Get-ProtectedCell $f.Protected)) } }
        if ($rows.Count -gt 0) { [void]$b.Append((Get-HtmlTable @('Folder', 'Size', 'Last changed', 'Protected?') $rows)) }
        $big = @($sp.Biggest | Where-Object { $_ })
        if ($Short) { $big = @($big | Select-Object -First 8) }
        if ($big.Count -gt 0) {
            $rows = @(); foreach ($f in $big) { $rows += ,@($f.Path, (Format-Bytes $f.Bytes), $f.Modified, (Get-ProtectedCell $f.Protected)) }
            [void]$b.Append('<h3>Biggest folders inside them</h3>')
            [void]$b.Append((Get-HtmlTable @('Folder', 'Size', 'Last changed', 'Protected?') $rows))
        }
        $games = @($sp.Games | Where-Object { $_ })
        if ($games.Count -eq 0) { [void]$b.Append('<p>No game installs were found (Steam, Epic, Riot, Battle.net, EA, GOG, Ubisoft, Rockstar, Xbox).</p>') }
        else {
            if ($Short) { $games = @($games | Select-Object -First 10) }
            $rows = @()
            foreach ($g in $games) {
                $when = ''; if ($g.LastUsed) { $when = [string]$g.LastUsed + ' (' + [string]$g.LastUsedKind + ')' }
                $rows += ,@($g.Name, $g.Launcher, (Format-Bytes $g.Bytes), $when, (Get-ProtectedCell 'game install'))
            }
            [void]$b.Append('<h3>Games installed (' + @($sp.Games).Count + ', ' + (ConvertTo-HtmlText (Format-Bytes $sp.GamesBytes)) + ' total)</h3>')
            [void]$b.Append((Get-HtmlTable @('Game', 'Launcher', 'Size', 'Last played / changed', 'Protected?') $rows))
            [void]$b.Append('<p class="note">To get space back from a game, uninstall it from its own launcher. Game saves and worlds are never touched by this toolkit.</p>')
        }
        if ($sp.Method) { [void]$b.Append('<p class="note">Sizes measured with ' + (ConvertTo-HtmlText $sp.Method) + '. Folders linked from elsewhere (junctions) are not followed.</p>') }
    }
    $rows = @()
    if (& $has 'Hibernation') {
        $h = $S.Hibernation
        $v = 'Off'; if ($h.Enabled) { $v = 'On, hiberfil.sys uses ' + (Format-Bytes $h.HiberfilBytes) }
        $rows += ,@('Hibernation file (hiberfil.sys)', $v, [string]$h.Note)
    }
    if (& $has 'ChromeModel') {
        $c = $S.ChromeModel
        $v = 'Not on this PC'; if ($c.Present) { $v = Format-Bytes $c.Bytes }
        $rows += ,@('Chrome on-device AI model', $v, [string]$c.Note)
    }
    if ($rows.Count -gt 0) {
        [void]$b.Append('<h3>Optional space savers</h3>')
        [void]$b.Append((Get-HtmlTable @('Item', 'Now', 'Details') $rows))
        [void]$b.Append('<p class="note">Both are optional items in Clean &amp; speed up, off unless ticked, and can be undone (the deleted Chrome model itself comes back only if Chrome downloads it again).</p>')
    }
    if (& $has 'AdminNotes') {
        $a = $S.AdminNotes
        [void]$b.Append('<h3>Admin-only checks</h3>')
        if ($a.Skipped) { [void]$b.Append('<p class="note">' + (ConvertTo-HtmlText $a.Message) + '</p>') }
        elseif (@($a.Notes).Count -eq 0) { [void]$b.Append('<p>' + (ConvertTo-HtmlText $a.Message) + '</p>') }
        else {
            [void]$b.Append('<ul>')
            foreach ($n in @($a.Notes)) { [void]$b.Append('<li>' + (ConvertTo-HtmlText $n) + '</li>') }
            [void]$b.Append('</ul><p class="note">Notes only. Nothing here was deleted.</p>')
        }
    }
    return $b.ToString()
}

# 1.6.0 report sections: slow-startup report and SSD TRIM (read-only).
# Older snapshots simply lack them, so nothing is shown for those.
function Get-V160Html($S) {
    if (-not $S) { return '' }
    $b = New-Object Text.StringBuilder
    if ($null -ne $S.PSObject.Properties['BootPerf']) {
        [void]$b.Append('<h2>Slow-startup report</h2>')
        $bp = $S.BootPerf
        if (-not $bp -or $bp.Status -ne 'OK') { [void]$b.Append('<p class="note">' + (ConvertTo-HtmlText ((Get-BootPerfLines $bp) -join ' ')) + '</p>') }
        else {
            $rows = @(); foreach ($x in @($bp.Boots | Where-Object { $_ })) { $rows += ,@((Format-BootWhen $x.When), ([string]$x.Seconds + ' seconds')) }
            if ($rows.Count -gt 0) { [void]$b.Append((Get-HtmlTable @('Startup', 'How long it took') $rows)) } else { [void]$b.Append('<p>Windows has no startup times logged yet.</p>') }
            $rows = @(); foreach ($x in @($bp.Flagged | Where-Object { $_ })) { $rows += ,@($x.Name, $x.Kind, [string]$x.Times) }
            if ($rows.Count -gt 0) { [void]$b.Append((Get-HtmlTable @('Flagged by Windows as slowing startup', 'Type', 'Times') $rows)) }
            else { [void]$b.Append('<p>' + (ConvertTo-HtmlText ('Windows did not flag any app, driver or service as slowing startup in the last ' + $bp.Days + ' days.')) + '</p>') }
            [void]$b.Append('<p class="note">Read from Windows'' own startup log. Read-only.</p>')
        }
    }
    if ($null -ne $S.PSObject.Properties['Trim'] -and $S.Trim) {
        $t = Get-TrimSummary $S.Trim
        [void]$b.Append('<h2>SSD TRIM</h2>')
        [void]$b.Append('<p>' + (Get-LevelBadge $t.Level).Substring(6) + ' ' + (ConvertTo-HtmlText $t.Text) + '</p>')
        [void]$b.Append('<p class="note">' + (ConvertTo-HtmlText $t.Sub) + '</p>')
    }
    return $b.ToString()
}

# Before/after rows for the 1.4.1 space items (only when both reports have them).
function Get-SpaceCompareRows($Before, $After) {
    $out = @()
    if (-not $Before -or -not $After) { return $out }
    $bh = $null; $ah = $null
    if ($null -ne $Before.PSObject.Properties['Hibernation']) { $bh = $Before.Hibernation }
    if ($null -ne $After.PSObject.Properties['Hibernation']) { $ah = $After.Hibernation }
    if ($bh -and $ah) { $out += ,@('Hibernation file (hiberfil.sys)', (Format-Bytes $bh.HiberfilBytes), (Format-Bytes $ah.HiberfilBytes), (Get-DeltaCell $bh.HiberfilBytes $ah.HiberfilBytes $false 'bytes')) }
    $bc = $null; $ac = $null
    if ($null -ne $Before.PSObject.Properties['ChromeModel']) { $bc = $Before.ChromeModel }
    if ($null -ne $After.PSObject.Properties['ChromeModel']) { $ac = $After.ChromeModel }
    if ($bc -and $ac) { $out += ,@('Chrome on-device AI model', (Format-Bytes $bc.Bytes), (Format-Bytes $ac.Bytes), (Get-DeltaCell $bc.Bytes $ac.Bytes $false 'bytes')) }
    return $out
}

# Extra junk categories (added in 1.2.0). Older reports simply lack them.
function Get-JunkRowDefs {
    return @(
        [pscustomobject]@{ Prop = 'UpdateDownloadBytes'; Label = 'Windows Update download cache' },
        [pscustomobject]@{ Prop = 'DeliveryOptBytes';    Label = 'Delivery Optimization cache' },
        [pscustomobject]@{ Prop = 'ShaderCacheBytes';    Label = 'Shader caches (NVIDIA / AMD / DirectX)' },
        [pscustomobject]@{ Prop = 'CrashDumpBytes';      Label = 'Crash dumps' },
        [pscustomobject]@{ Prop = 'ErrorReportBytes';    Label = 'Windows error reports' },
        [pscustomobject]@{ Prop = 'ThumbnailCacheBytes'; Label = 'Thumbnail cache' }
    )
}

# Runs a snapshot and saves <stage>.json + <stage>.html in the job folder.
# -CheckUpdates $true/$false skips the question (used by -ReportOnly).
function New-SnapshotReport([string]$Stage, $CheckUpdates = $null) {
    Write-Title ($Stage.ToUpper() + ' report')
    $check = $false
    if ($null -eq $CheckUpdates) { $check = Read-YesNo 'Also check Windows Update for pending updates? (needs internet, up to 2 min)' $false }
    else { $check = [bool]$CheckUpdates }
    $snap = Get-Snapshot $Stage $check $global:TK.Session
    $json = Join-Path $global:TK.Session ($Stage + '.json')
    $html = Join-Path $global:TK.Session ($Stage + '.html')
    Save-Json $snap $json
    (ConvertTo-SnapshotHtml $snap) | Out-File -FilePath $html -Encoding utf8
    Write-JobLog ($Stage.ToUpper() + ' report saved')
    Write-Good ('Saved: ' + $html)
    foreach ($h in @($snap.Health)) {
        $line = ('{0,-20} {1,-16} {2}' -f $h.Area, (Get-LevelText $h.Level (Get-RowLabel $h)), $h.Detail)
        $color = 'Gray'
        if ($h.Level -eq 'Good') { $color = 'Green' } elseif ($h.Level -eq 'Look') { $color = 'Yellow' } elseif ($h.Level -eq 'Attention') { $color = 'Red' }
        Write-Host ('  ' + $line) -ForegroundColor $color
    }
    foreach ($n in @($snap.Notes)) { Write-Warn $n }
}

# 2.7.0: durable Check this PC report. Never overwrites a full before.json.
function Save-CheckReport($S, [string]$Dir) {
    if (-not $S) { return $null }
    if (-not $Dir) { $Dir = [string]$global:TK.Session }
    if (-not $Dir) { return $null }
    New-Item -ItemType Directory -Path $Dir -Force -ErrorAction SilentlyContinue | Out-Null
    $json = Join-Path $Dir 'check.json'
    $html = Join-Path $Dir 'check.html'
    Save-Json $S $json
    $body = ConvertTo-SnapshotHtml $S
    $body | Out-File -FilePath $html -Encoding utf8
    # 3.8.0: no separate checkup.html; the one visit report carries the checkup groups.
    if (Get-Command Write-JobLog -ErrorAction SilentlyContinue) { Write-JobLog 'Check this PC report saved (check.json).' }
    return $html
}

# ---------------------------------------------------------------------
#  Before / After comparison (customer-facing)
# ---------------------------------------------------------------------
function Get-DeltaCell([double]$Before, [double]$After, [bool]$HigherIsBetter, [string]$Kind) {
    $d = $After - $Before
    $abs = [math]::Abs($d)
    if ($Kind -eq 'bytes') { $txt = Format-Bytes $abs }
    elseif ($abs -eq [math]::Floor($abs)) { $txt = ('{0:N0}' -f $abs) }
    else { $txt = ('{0:N1}' -f $abs) }
    if ([math]::Abs($d) -lt 0.0001) { return 'no change' }
    $better = ($d -gt 0) -eq $HigherIsBetter
    $sign = $(if ($d -gt 0) { '+' } else { '-' })
    $cls = $(if ($better) { 'good' } else { 'bad' })
    return ('<!raw><span class="' + $cls + '">' + $sign + (ConvertTo-HtmlText $txt) + '</span>')
}

function New-ComparisonReport {
    $before = Read-Json (Join-Path $global:TK.Session 'before.json')
    $after  = Read-Json (Join-Path $global:TK.Session 'after.json')
    if ($null -eq $before -or $null -eq $after) { Write-Bad 'Need both before.json and after.json in the job folder.'; return }
    $actions = @(Get-Actions)

    $b = New-Object Text.StringBuilder
    [void]$b.Append('<h1>Your PC tune-up: before and after</h1>')
    # Free space is compared from the fresh reading taken when the cleanup started, not the
    # BEFORE report (which can be much older - other programs may have used space in between).
    $sysAfter = @(@($after.Disks) | Where-Object { $_ -and $_.Drive -eq $env:SystemDrive }) | Select-Object -First 1
    $fs = $null
    if ($sysAfter) { $fs = Get-FreeSpaceSummary ([double]$sysAfter.FreeBytes) ([string]$after.TakenAt) }
    $times = 'Before report: ' + (ConvertTo-HtmlText $before.TakenAt)
    if ($fs) { $times += ' &middot; Cleanup started: ' + (ConvertTo-HtmlText $fs.StartTime) }
    $times += ' &middot; After report: ' + (ConvertTo-HtmlText $after.TakenAt)
    [void]$b.Append('<p class="sub">' + (ConvertTo-HtmlText ($after.ComputerName + ', ' + $after.Model)) + '<br>' + $times + '</p>')
    $staleMin = $null
    if ($fs) { try { $staleMin = [int][math]::Floor(([datetime]::ParseExact($fs.StartTime, 'yyyy-MM-dd HH:mm:ss', $null) - [datetime]::ParseExact([string]$before.TakenAt, 'yyyy-MM-dd HH:mm:ss', $null)).TotalMinutes) } catch { } }
    if ($null -ne $staleMin -and $staleMin -gt 10) {
        [void]$b.Append('<p class="note">The before report was taken ' + $staleMin + ' minutes before the cleanup started. It is still used for the health checks, but free space is measured from when the cleanup started.</p>')
    }

    # Health at a glance, before vs after
    [void]$b.Append('<h2>Health at a glance</h2>')
    $hRows = @()
    foreach ($ha in @($after.Health)) {
        $hb = @(@($before.Health) | Where-Object { $_.Area -eq $ha.Area }) | Select-Object -First 1
        $bBadge = 'n/a'; if ($hb) { $bBadge = Get-LevelBadge $hb.Level (Get-RowLabel $hb) }
        $hRows += ,@((Get-AreaLabel $ha.Area), $bBadge, (Get-LevelBadge $ha.Level (Get-RowLabel $ha)), $ha.Detail)
    }
    if ($hRows.Count -gt 0) { [void]$b.Append((Get-HtmlTable @('Area', 'Before', 'After', 'Now') $hRows)) }
    $hw = @(@($after.Health) | Where-Object { $_.Level -eq 'Attention' -and $_.Area -in @('Drive health', 'Battery', 'Memory (RAM)') })
    if ($hw.Count -gt 0) { [void]$b.Append('<p class="bad">Some items above are hardware problems that software cleanup cannot fix: ' + (ConvertTo-HtmlText (($hw | ForEach-Object { $_.Area }) -join ', ')) + '.</p>') }

    # Headline numbers
    $freedTotal = [double]0
    foreach ($d in @($after.Disks)) {
        $bd = @(@($before.Disks) | Where-Object { $_.Drive -eq $d.Drive }) | Select-Object -First 1
        if ($bd) { $freedTotal += ([double]$d.FreeBytes - [double]$bd.FreeBytes) }
    }
    $startDiff = [int]$before.StartupEnabledCount - [int]$after.StartupEnabledCount
    [void]$b.Append('<div class="box"><b>Summary</b><ul>')
    if ($fs) {
        [void]$b.Append('<li>Deleted by the toolkit: <b>' + (Format-Bytes $fs.Deleted) + '</b>.</li>')
        [void]$b.Append('<li>' + (ConvertTo-HtmlText $fs.Drive) + ' free space: ' + (Format-Bytes $fs.StartFree) + ' &rarr; <b>' + (Format-Bytes $fs.EndFree) + '</b> (measured at ' + (ConvertTo-HtmlText (Get-TimeOnly $fs.StartTime)) + ' and ' + (ConvertTo-HtmlText (Get-TimeOnly $fs.EndTime)) + ').</li>')
        if ($fs.Note) { [void]$b.Append('<li class="warn">' + (ConvertTo-HtmlText $fs.Note) + '</li>') }
    }
    elseif ($freedTotal -gt 50MB) { [void]$b.Append('<li>Freed about <b>' + (Format-Bytes $freedTotal) + '</b> of disk space.</li>') }
    elseif ($freedTotal -lt -50MB) { [void]$b.Append('<li>Free disk space went down by ' + (Format-Bytes (-$freedTotal)) + ' (often Windows itself, for example the restore point or updates).</li>') }
    if ($startDiff -gt 0) { [void]$b.Append('<li><b>' + $startDiff + ' fewer</b> apps start automatically with Windows (' + $before.StartupEnabledCount + ' to ' + $after.StartupEnabledCount + ').</li>') }
    $bloatDiff = @($before.Bloat).Count - @($after.Bloat).Count
    if ($bloatDiff -gt 0) { [void]$b.Append('<li>Removed <b>' + $bloatDiff + '</b> preinstalled extra apps.</li>') }
    $unList = @(Read-Json (Join-Path $global:TK.Session 'removed-apps.json'))
    if ($unList.Count -gt 0) { [void]$b.Append('<li>Uninstalled <b>' + $unList.Count + '</b> ' + (Select-Plural $unList.Count 'app' 'apps') + ' you chose (see Removed apps below; an uninstall can''t be undone).</li>') }
    if ($before.PowerPlan.Name -ne $after.PowerPlan.Name) { [void]$b.Append('<li>Power plan changed from ' + (ConvertTo-HtmlText $before.PowerPlan.Name) + ' to <b>' + (ConvertTo-HtmlText $after.PowerPlan.Name) + '</b>.</li>') }
    [void]$b.Append('<li>Security left on: Defender ' + (ConvertTo-HtmlText $after.Security.DefenderAntivirus) + ', firewall ' + (ConvertTo-HtmlText $after.Security.Firewall) + '.</li>')
    [void]$b.Append('</ul></div>')

    # Detailed table
    [void]$b.Append('<h2>The numbers</h2>')
    $rows = @()
    foreach ($d in @($after.Disks)) {
        $bd = @(@($before.Disks) | Where-Object { $_.Drive -eq $d.Drive }) | Select-Object -First 1
        if ($fs -and $d.Drive -eq $fs.Drive) { $rows += ,@(('Free space on ' + $d.Drive + ' (before = when the cleanup started)'), (Format-Bytes $fs.StartFree), (Format-Bytes $d.FreeBytes), (Get-DeltaCell $fs.StartFree $d.FreeBytes $true 'bytes')) }
        elseif ($bd) { $rows += ,@(('Free space on ' + $d.Drive), (Format-Bytes $bd.FreeBytes), (Format-Bytes $d.FreeBytes), (Get-DeltaCell $bd.FreeBytes $d.FreeBytes $true 'bytes')) }
    }
    $rows += ,@('Temp files', (Format-Bytes $before.Temp.TotalBytes), (Format-Bytes $after.Temp.TotalBytes), (Get-DeltaCell $before.Temp.TotalBytes $after.Temp.TotalBytes $false 'bytes'))
    if ($null -ne $before.Temp.BrowserCacheBytes -and $null -ne $after.Temp.BrowserCacheBytes) {
        $rows += ,@('Browser caches', (Format-Bytes $before.Temp.BrowserCacheBytes), (Format-Bytes $after.Temp.BrowserCacheBytes), (Get-DeltaCell $before.Temp.BrowserCacheBytes $after.Temp.BrowserCacheBytes $false 'bytes'))
    }
    $rows += ,@('Recycle Bin', (Format-Bytes $before.Temp.RecycleBinBytes), (Format-Bytes $after.Temp.RecycleBinBytes), (Get-DeltaCell $before.Temp.RecycleBinBytes $after.Temp.RecycleBinBytes $false 'bytes'))
    foreach ($jr in (Get-JunkRowDefs)) {
        $bv = $before.Temp.($jr.Prop); $av = $after.Temp.($jr.Prop)
        if ($null -ne $bv -and $null -ne $av) { $rows += ,@($jr.Label, (Format-Bytes $bv), (Format-Bytes $av), (Get-DeltaCell $bv $av $false 'bytes')) }
    }
    foreach ($sr in @(Get-SpaceCompareRows $before $after)) { $rows += ,$sr }
    $rows += ,@('Apps that start with Windows', $before.StartupEnabledCount, $after.StartupEnabledCount, (Get-DeltaCell $before.StartupEnabledCount $after.StartupEnabledCount $false 'n'))
    $rows += ,@('Preinstalled extra apps', @($before.Bloat).Count, @($after.Bloat).Count, (Get-DeltaCell @($before.Bloat).Count @($after.Bloat).Count $false 'n'))
    if ($before.Ram -and $after.Ram) { $rows += ,@('RAM in use', ([string]$before.Ram.InUseGB + ' GB (' + $before.Ram.InUsePct + '%)'), ([string]$after.Ram.InUseGB + ' GB (' + $after.Ram.InUsePct + '%)'), (Get-DeltaCell $before.Ram.InUseGB $after.Ram.InUseGB $false 'n')) }
    $rows += ,@('Power plan', $before.PowerPlan.Name, $after.PowerPlan.Name, '')
    $rows += ,@('Game Mode', $before.Gaming.GameMode, $after.Gaming.GameMode, '')
    $rows += ,@('GPU scheduling', $before.Gaming.HardwareGpuScheduling, $after.Gaming.HardwareGpuScheduling, '')
    if ($null -ne $before.Benchmark.CpuMBps -and $null -ne $after.Benchmark.CpuMBps) {
        $rows += ,@('Rough CPU check', (Get-BenchText $before.Benchmark.CpuMBps 'MB/s'), (Get-BenchText $after.Benchmark.CpuMBps 'MB/s'), (Get-DeltaCell $before.Benchmark.CpuMBps $after.Benchmark.CpuMBps $true 'n'))
    }
    if ($null -ne $before.Benchmark.DiskWriteMBps -and $null -ne $after.Benchmark.DiskWriteMBps) {
        $rows += ,@('Rough drive write check', (Get-BenchText $before.Benchmark.DiskWriteMBps 'MB/s'), (Get-BenchText $after.Benchmark.DiskWriteMBps 'MB/s'), (Get-DeltaCell $before.Benchmark.DiskWriteMBps $after.Benchmark.DiskWriteMBps $true 'n'))
    }
    [void]$b.Append((Get-HtmlTable @('What', 'Before', 'After', 'Change') $rows))
    # Bytes freed per cleanup step, as counted while deleting (freed.json)
    $freedList = @(Read-Json (Join-Path $global:TK.Session 'freed.json'))
    if ($freedList.Count -gt 0) {
        $fRows = @(); $fTotal = [double]0
        foreach ($g in @($freedList | Group-Object Category)) {
            $sum = [double](($g.Group | Measure-Object Bytes -Sum).Sum)
            $fTotal += $sum
            $fRows += ,@($g.Name, (Format-Bytes $sum))
        }
        $fRows += ,@('<!raw><b>Total</b>', ('<!raw><b>' + (ConvertTo-HtmlText (Format-Bytes $fTotal)) + '</b>'))
        [void]$b.Append('<h2>Deleted by each cleanup step</h2>')
        [void]$b.Append((Get-HtmlTable @('Cleanup step', 'Deleted') $fRows))
        [void]$b.Append('<p class="note">Counted file by file while deleting; files in use were skipped and not counted. The DISM line is different: it is the measured change in free space during that step. Other programs (and Windows itself, for example the restore point) can use space at the same time, so the free-space change above can differ.</p>')
    }
    [void]$b.Append('<p class="note">RAM in use and the speed checks change from minute to minute, so small differences are normal and not a result of the tune-up. Startup changes and GPU scheduling take full effect after a restart.</p>')

    [void]$b.Append((Get-SpaceHtml $after -Short))
    if (Get-Command -Name Get-RemovedAppsHtml -ErrorAction SilentlyContinue) { [void]$b.Append((Get-RemovedAppsHtml $global:TK.Session)) }

    # Startup apps turned off
    $offNow = @(@($after.Startup) | Where-Object { $_.State -eq 'Disabled' } | ForEach-Object { $_.Name })
    $offBefore = @(@($before.Startup) | Where-Object { $_.State -eq 'Disabled' } | ForEach-Object { $_.Name })
    $newlyOff = @($offNow | Where-Object { $offBefore -notcontains $_ })
    if ($newlyOff.Count -gt 0) {
        [void]$b.Append('<h2>Apps that no longer start automatically</h2><p>They are still installed and work normally when you open them.</p><ul>')
        foreach ($n in $newlyOff) { [void]$b.Append('<li>' + (ConvertTo-HtmlText $n) + '</li>') }
        [void]$b.Append('</ul>')
    }

    # What was done
    [void]$b.Append('<h2>What was changed</h2>')
    if ($actions.Count -eq 0) { [void]$b.Append('<p>No changes were recorded.</p>') }
    else {
        $rows = @(); foreach ($a in $actions) { $rows += ,@($a.What, $a.HowToUndo) }
        [void]$b.Append((Get-HtmlTable @('Change', 'How it can be undone') $rows))
    }
    [void]$b.Append('<h2>What was not touched</h2><ul><li>Your documents, photos, downloads and other personal files</li><li>Games, game launchers, game files, game saves and worlds</li><li>Browser logins, saved passwords, cookies, history and bookmarks (only the cache was cleared)</li><li>Antivirus, firewall, Windows Update and account security settings</li><li>Drivers (if a driver update is recommended below, get it from the maker''s website)</li></ul>')

    # GPU driver advice
    $gpuRows = @()
    foreach ($g in @($after.Gpus)) {
        if ($g.Name -match 'Microsoft Basic|Remote|Virtual') { continue }
        $advice = 'Looks recent'
        if ($null -ne $g.DriverAgeDays -and [int]$g.DriverAgeDays -gt 180) { $advice = 'Over 6 months old; worth updating' }
        $gpuRows += ,@($g.Name, $g.DriverVersion, $g.DriverDate, $advice, (Get-GpuVendorUrl $g.Name))
    }
    if ($gpuRows.Count -gt 0) { [void]$b.Append('<h2>Graphics driver</h2>'); [void]$b.Append((Get-HtmlTable @('Graphics card', 'Driver version', 'Driver date', 'Advice', 'Official download page') $gpuRows)) }

    $rp = Read-Json (Join-Path $global:TK.Session 'restorepoint.json')
    $rpText = Get-RestorePointJobText $rp
    [void]$b.Append('<p class="note">' + (ConvertTo-HtmlText $rpText) + ' Report folder: ' + (ConvertTo-HtmlText (Split-Path -Leaf $global:TK.Session)) + '</p>')

    $out = Join-Path $global:TK.Session 'before-after.html'
    (Get-HtmlPage ('Before and after: ' + $after.ComputerName) $b.ToString()) | Out-File -FilePath $out -Encoding utf8
    try { Remove-FixItClutter $global:TK.Session } catch { }
    Write-JobLog 'Before/after comparison saved'
    Write-Good ('Saved: ' + $out)
    return $out
}


# ---------------------------------------------------------------------
#  3.5.0: printable fix-it sheet for every fix path (cleanup, gaming,
#  uninstall, Simple). Same sections as the cleanup before/after page:
#  what was wrong, what changed, how to undo it, what was not touched.
#  No leftover .bak or .tmp files are kept next to the sheet.
# ---------------------------------------------------------------------
function Remove-FixItClutter([string]$Dir) {
    if (-not $Dir -or -not (Test-Path -LiteralPath $Dir -PathType Container)) { return }
    foreach ($f in @(Get-ChildItem -LiteralPath $Dir -Force -File -ErrorAction SilentlyContinue)) {
        $n = [string]$f.Name
        if ($n -like '*.bak' -or $n -like '*.tmp' -or $n -like '*.*.tmp') {
            try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue } catch { }
        }
    }
}

function Get-FixItNotTouchedItems([string]$Kind = '') {
    $items = @(
        'Your documents, photos, downloads and other personal files',
        'Games, game launchers, game files, game saves and worlds',
        'Protected items on the never-touch list, including wallpaper',
        'Browser logins, saved passwords, cookies, history and bookmarks',
        'Antivirus, firewall, Windows Update and account security settings',
        'Drivers (if a driver update is recommended, get it from the maker''s website)'
    )
    if ($Kind -eq 'uninstall') {
        $items += 'Uninstalled apps are not put back by Undo; reinstall an app to get it back'
    }
    return @($items)
}

function Get-FixItOneLine($Before, $After) {
    if ((Get-Command Get-TwoCheckPlain -ErrorAction SilentlyContinue) -and $Before -and $After) {
        $p = Get-TwoCheckPlain $Before $After
        $parts = @()
        if ($p.FreeText -and [string]$p.FreeText -notmatch '(?i)not read') { $parts += ([string]$p.FreeText).Trim().TrimEnd('.') }
        if ($p.StartupText -and [string]$p.StartupText -notmatch '(?i)not available') { $parts += ([string]$p.StartupText).Trim().TrimEnd('.') }
        if ($parts.Count -gt 0) { return (($parts -join '. ') + '.') }
    }
    return 'A before and after comparison was not available for free space or startup apps.'
}

function New-FixItSheet {
    param(
        [string]$Kind = 'cleanup',
        $Before = $null,
        $After = $null,
        $Actions = $null,
        $Wrong = @(),
        [string]$OutDir = '',
        [string]$Title = ''
    )
    if (-not $OutDir) { try { $OutDir = [string]$global:TK.Session } catch { $OutDir = '' } }
    if (-not $OutDir) { return $null }
    New-Item -ItemType Directory -Path $OutDir -Force -ErrorAction SilentlyContinue | Out-Null

    # Cleanup with both snapshots: still write the official before/after page,
    # but the fix-it / visit receipt is a separate session-accurate page.
    if ($Kind -eq 'cleanup' -and $null -eq $Before -and $null -eq $After) {
        try { $Before = Read-Json (Join-Path $OutDir 'before.json') } catch { }
        try { $After = Read-Json (Join-Path $OutDir 'after.json') } catch { }
    }
    if ($Kind -eq 'cleanup' -and $Before -and $After -and (Get-Command New-ComparisonReport -ErrorAction SilentlyContinue) -and $global:TK.Session -and (Test-Path -LiteralPath (Join-Path $OutDir 'before.json')) -and (Test-Path -LiteralPath (Join-Path $OutDir 'after.json'))) {
        try { [void](New-ComparisonReport) } catch { }
    }
    if (Get-Command Save-VisitReceipt -ErrorAction SilentlyContinue) {
        $receipt = $null
        try { $receipt = Save-VisitReceipt -Dir $OutDir -Kind $Kind -Actions $Actions -Wrong $Wrong -Before $Before -After $After -Title $Title } catch { $receipt = $null }
        if ($receipt -and (Test-Path -LiteralPath $receipt)) { return $receipt }
        $fix = Join-Path $OutDir 'visit-report.html'
        if (Test-Path -LiteralPath $fix) { return $fix }
    }

    $h1 = [string]$Title
    if (-not $h1) {
        $h1 = switch ([string]$Kind) {
            'gaming'    { 'Your gaming fixes: what changed' }
            'uninstall' { 'Apps you uninstalled' }
            'simple'    { 'Simple fixes: what changed' }
            default     { 'Your PC tune-up: before and after' }
        }
    }
    if ($null -eq $Actions) {
        try { $Actions = @(Get-Actions) } catch { $Actions = @() }
    }
    $actions = @($Actions)
    $b = New-Object Text.StringBuilder
    [void]$b.Append('<h1>' + (ConvertTo-HtmlText $h1) + '</h1>')
    $pc = ''
    try { if ($After -and $After.ComputerName) { $pc = [string]$After.ComputerName } } catch { }
    if (-not $pc) { try { $pc = [string]$env:COMPUTERNAME } catch { } }
    $when = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    try { if ($After -and $After.TakenAt) { $when = [string]$After.TakenAt } } catch { }
    [void]$b.Append('<p class="sub">' + (ConvertTo-HtmlText $pc) + ' &middot; ' + (ConvertTo-HtmlText $when) + '</p>')

    [void]$b.Append('<h2>What was wrong</h2>')
    $wrong = @($Wrong | Where-Object { $_ })
    if ($wrong.Count -lt 1) { [void]$b.Append('<p>No separate problem list was recorded for this job. The changes below are what this toolkit applied after you confirmed.</p>') }
    else {
        [void]$b.Append('<ul>')
        foreach ($w in $wrong) { [void]$b.Append('<li>' + (ConvertTo-HtmlText ([string]$w)) + '</li>') }
        [void]$b.Append('</ul>')
    }

    [void]$b.Append('<h2>Summary</h2>')
    $line = Get-FixItOneLine $Before $After
    [void]$b.Append('<div class="box"><p>' + (ConvertTo-HtmlText $line) + '</p></div>')

    [void]$b.Append('<h2>What was changed</h2>')
    if ($actions.Count -eq 0) { [void]$b.Append('<p>No changes were recorded.</p>') }
    else {
        $rows = @()
        foreach ($a in $actions) {
            $what = ''; $undo = ''
            try { $what = [string]$a.What } catch { }
            if (-not $what) { try { $what = [string]$a.Title } catch { } }
            if (-not $what) { $what = [string]$a }
            try { $undo = [string]$a.HowToUndo } catch { }
            if (-not $undo) { $undo = 'Use Undo in the toolkit if this change was recorded, or the official Settings page.' }
            $rows += ,@($what, $undo)
        }
        [void]$b.Append((Get-HtmlTable @('Change', 'How it can be undone') $rows))
    }

    [void]$b.Append('<h2>What was not touched</h2><ul>')
    foreach ($n in @(Get-FixItNotTouchedItems $Kind)) { [void]$b.Append('<li>' + (ConvertTo-HtmlText $n) + '</li>') }
    [void]$b.Append('</ul>')
    [void]$b.Append('<p class="note">This sheet is a record of what you confirmed. Nothing else is changed by opening it. Report folder: ' + (ConvertTo-HtmlText (Split-Path -Leaf $OutDir)) + '.</p>')

    $out = Join-Path $OutDir 'visit-report.html'
    $pageTitle = 'Fix-it sheet'
    if ($pc) { $pageTitle = 'Fix-it sheet: ' + $pc }
    (Get-HtmlPage $pageTitle $b.ToString()) | Out-File -FilePath $out -Encoding utf8
    Remove-FixItClutter $OutDir
    if (Get-Command Write-JobLog -ErrorAction SilentlyContinue) { Write-JobLog 'Fix-it sheet saved' }
    return $out
}

function Copy-FixItSheetToDesktop([string]$HtmlPath) {
    return (Copy-ReportToDesktop $HtmlPath 'visit report')
}

function Get-GpuVendorUrl([string]$Name) {
    if ($Name -match 'NVIDIA|GeForce|Quadro|RTX|GTX') { return 'https://www.nvidia.com/Download/index.aspx' }
    if ($Name -match 'AMD|Radeon') { return 'https://www.amd.com/en/support' }
    if ($Name -match 'Intel') { return 'https://www.intel.com/content/www/us/en/support/detect.html' }
    return 'PC or laptop maker''s support page'
}


function Get-DesktopFolder {
    $d = ''
    try { $d = [Environment]::GetFolderPath('Desktop') } catch { }
    if (-not $d -and $env:USERPROFILE) { $d = Join-Path $env:USERPROFILE 'Desktop' }
    return $d
}

# Copies the before/after HTML (or a single snapshot HTML) to the signed-in user's Desktop.
# Returns the destination path, or throws on failure.
function Copy-ReportToDesktop([string]$HtmlPath, [string]$Label = '') {
    if (-not $HtmlPath -or -not (Test-Path -LiteralPath $HtmlPath)) { throw 'No report file was found to copy.' }
    $desktop = Get-DesktopFolder
    if (-not $desktop -or -not (Test-Path -LiteralPath $desktop)) { throw 'Could not find the Desktop folder.' }
    $stamp = Get-Date -Format 'yyyy-MM-dd'
    $pc = $env:COMPUTERNAME
    if (-not $Label) { $Label = 'before and after' }
    $safe = ($pc + ' ' + $Label + ' ' + $stamp) -replace '[\\/:*?"<>|]', ' '
    $dest = Join-Path $desktop ('PC Tune-up ' + $safe.Trim() + '.html')
    Copy-Item -LiteralPath $HtmlPath -Destination $dest -Force -ErrorAction Stop
    return $dest
}

# =====================================================================
#  2.1.0: scrubbed shareable summary. Plain text made from a check that
#  already ran. Computer name, user names, serial numbers, MAC and IP
#  addresses, Wi-Fi / network names, drive serials and email addresses
#  are replaced before anything is shown or saved.
# =====================================================================
function Get-ShareHeader { return ('Made by PC Tune-up Toolkit v' + $global:TK.Version + ', nothing was changed to make this.') }

# Values from this PC that must never appear in the summary. Each read is
# on its own, so one failed read never stops the others. Language-neutral:
# only WMI properties and registry values, no text parsing.
# 2.1 b3: every WMI read goes through ONE local CIM session (DCOM, no WinRM
# needed) with a time limit per read, so a stuck WMI provider cannot hang the
# window. If the session cannot be opened, each read runs on its own, still
# with the time limit. The list of reads is the same as before.
function Get-ShareSecrets([int]$TimeoutSec = 0) {
    if ($TimeoutSec -le 0) { $TimeoutSec = [int]$global:TK.ShareReadTimeoutSec }
    if ($TimeoutSec -le 0) { $TimeoutSec = 5 }
    $list = New-Object System.Collections.ArrayList
    $add = { param($Kind, $Value) $v = ([string]$Value).Trim(); if ($v) { [void]$list.Add([pscustomobject]@{ Kind = $Kind; Value = $v }) } }
    $cs = $null
    try { $cs = New-CimSession -SessionOption (New-CimSessionOption -Protocol Dcom) -OperationTimeoutSec $TimeoutSec -ErrorAction Stop } catch { $cs = $null }
    # Reads one WMI class; tries without the shared session if the session read fails.
    $cim = {
        param([string]$Class, [string]$Filter = '')
        $a = @{ ClassName = $Class; OperationTimeoutSec = $TimeoutSec; ErrorAction = 'Stop' }
        if ($Filter) { $a.Filter = $Filter }
        if ($cs) { try { return @(Get-CimInstance -CimSession $cs @a) } catch { } }
        return @(Get-CimInstance @a)
    }
    # Storage and network cmdlets: same session (and its time limit) when there is one.
    $cdx = {
        param([string]$Cmd)
        if ($cs) { try { return @(& $Cmd -CimSession $cs -ErrorAction Stop) } catch { } }
        return @(& $Cmd -ErrorAction Stop)
    }
    try {
        & $add 'PC name' $env:COMPUTERNAME
        try { & $add 'PC name' ([Net.Dns]::GetHostName()) } catch { }
        & $add 'user' $env:USERNAME
        & $add 'user' $env:USERDOMAIN
        if ($env:USERPROFILE) { & $add 'user' (Split-Path -Leaf $env:USERPROFILE) }
        try { foreach ($p in @(& $cim 'Win32_UserProfile')) { if ($p.LocalPath -match '\\Users\\') { & $add 'user' (Split-Path -Leaf ([string]$p.LocalPath)) } } } catch { }
        try { foreach ($u in @(& $cim 'Win32_UserAccount' 'LocalAccount=True')) { & $add 'user' $u.Name; & $add 'user' $u.FullName } } catch { }
        try { foreach ($c in @(& $cim 'Win32_ComputerSystem')) { & $add 'PC name' $c.Name; & $add 'user' $c.PrimaryOwnerName; & $add 'user' $c.Domain; if ($c.UserName) { & $add 'user' (([string]$c.UserName) -split '\\')[-1] } } } catch { }
        try { foreach ($b in @(& $cim 'Win32_BIOS')) { & $add 'serial' $b.SerialNumber } } catch { }
        try { foreach ($b in @(& $cim 'Win32_BaseBoard')) { & $add 'serial' $b.SerialNumber } } catch { }
        try { foreach ($b in @(& $cim 'Win32_ComputerSystemProduct')) { & $add 'serial' $b.IdentifyingNumber; & $add 'serial' $b.UUID } } catch { }
        try { foreach ($b in @(& $cim 'Win32_SystemEnclosure')) { & $add 'serial' $b.SerialNumber } } catch { }
        try { foreach ($d in @(& $cim 'Win32_DiskDrive')) { & $add 'drive serial' $d.SerialNumber } } catch { }
        try { foreach ($d in @(& $cim 'Win32_PhysicalMedia')) { & $add 'drive serial' $d.SerialNumber } } catch { }
        try { foreach ($d in @(& $cdx 'Get-PhysicalDisk')) { & $add 'drive serial' $d.SerialNumber; & $add 'drive serial' $d.UniqueId } } catch { }
        try {
            foreach ($v in @(& $cim 'Win32_LogicalDisk')) {
                $s = [string]$v.VolumeSerialNumber
                if ($s -match '^[0-9A-Fa-f]{8}$') { & $add 'drive serial' $s; & $add 'drive serial' ($s.Substring(0, 4) + '-' + $s.Substring(4)) }
            }
        } catch { }
        try { foreach ($v in @(& $cim 'Win32_Volume')) { if ($v.DeviceID) { & $add 'drive serial' (([string]$v.DeviceID) -replace '^\\\\\?\\Volume\{([^}]+)\}\\$', '$1') } } } catch { }
        try { foreach ($n in @(& $cim 'Win32_NetworkAdapter')) { & $add 'MAC' $n.MACAddress } } catch { }
        try { foreach ($n in @(& $cdx 'Get-NetConnectionProfile')) { & $add 'network name' $n.Name } } catch { }
        try {
            $wl = Join-Path $env:ProgramData 'Microsoft\Wlansvc\Profiles\Interfaces'
            if (Test-Path -LiteralPath $wl) {
                foreach ($f in @(Get-ChildItem -LiteralPath $wl -Recurse -Filter '*.xml' -ErrorAction Stop)) {
                    try {
                        $x = [xml](Get-Content -LiteralPath $f.FullName -Raw -ErrorAction Stop)
                        $nm = $null
                        try { $nm = [string]$x.WLANProfile.name } catch { }
                        if ($nm) { & $add 'network name' $nm }
                    } catch { }
                }
            }
        } catch { }
        try {
            foreach ($k in @(Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\NetworkList\Profiles' -ErrorAction Stop)) {
                try { & $add 'network name' (Get-ItemProperty -LiteralPath $k.PSPath -Name ProfileName -ErrorAction Stop).ProfileName } catch { }
            }
        } catch { }
        try { & $add 'serial' (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name ProductId -ErrorAction Stop).ProductId } catch { }
        try { & $add 'user' (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name RegisteredOwner -ErrorAction Stop).RegisteredOwner } catch { }
    } finally {
        if ($cs) { try { Remove-CimSession -CimSession $cs -ErrorAction Stop } catch { } }
    }
    return @($list)
}
$global:TK.ShareReadTimeoutSec = 5

# Placeholder words that are not private (factory filler) and would only blank out normal words.
$global:TK.ShareSecretIgnore = '^(?i)(to be filled by o\.?e\.?m\.?|default string|system serial number|not specified|not applicable|none|n/?a|0+|1234567890|chassis serial number|base board serial number|o\.?e\.?m\.?|workgroup|user|users|admin|administrator|guest|public|default|system|windows|microsoft|network|ethernet|wi-?fi)$'

# Replaces every secret and every address-shaped value. Longest values first,
# so a serial that contains a shorter one is removed whole.
function Protect-ShareText([string]$Text, $Secrets) {
    $t = [string]$Text
    $seen = @{}
    $items = @(@($Secrets) | Where-Object { $_ -and $_.Value } | Sort-Object { ([string]$_.Value).Length } -Descending)
    foreach ($s in $items) {
        $v = ([string]$s.Value).Trim()
        if ($v.Length -lt 3 -or $v -match $global:TK.ShareSecretIgnore) { continue }
        if ($seen.ContainsKey($v.ToLowerInvariant())) { continue }
        $seen[$v.ToLowerInvariant()] = $true
        $t = [regex]::Replace($t, ('(?i)(?<![A-Za-z0-9])' + [regex]::Escape($v) + '(?![A-Za-z0-9])'), ('[' + $s.Kind + ' hidden]'))
    }
    # Email addresses
    $t = [regex]::Replace($t, '(?i)\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b', '[email hidden]')
    # MAC addresses: 6 pairs with - or :, or 12 hex digits written together after the word MAC
    $t = [regex]::Replace($t, '(?i)(?<![0-9A-F:-])[0-9A-F]{2}([-:])(?:[0-9A-F]{2}\1){4}[0-9A-F]{2}(?![0-9A-F:-])', '[MAC hidden]')
    $t = [regex]::Replace($t, '(?i)(MAC\W{0,3})[0-9A-F]{12}\b', '$1[MAC hidden]')
    # IPv6: 3+ colons, or a '::' short form; must contain a letter a-f or '::' so clock times stay.
    $t = [regex]::Replace($t, '(?i)(?<![0-9A-F:.])(?:[0-9A-F]{0,4}:){2,7}[0-9A-F]{0,4}(?:%\w+)?(?![0-9A-F:])', {
        param($m) $x = $m.Value
        if (($x -match '::' -or ($x -split ':').Count -ge 4) -and ($x -match '::' -or $x -match '[A-Fa-f]') -and $x -match '[0-9A-Fa-f]') { return '[IP hidden]' }
        return $x
    })
    # IPv4 (also hides a version number that looks exactly like an address)
    $t = [regex]::Replace($t, '(?<![\d.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\d.])', '[IP hidden]')
    # SSIDs / BSSIDs labeled in text (wireless report)
    $t = [regex]::Replace($t, '(?i)\bBSSID\s*[:=]\s*[0-9A-F:.-]+', 'BSSID: [MAC hidden]')
    $t = [regex]::Replace($t, '(?i)\bSSID\s*[:=]\s*("[^"]+"|[^\s,;<]+)', 'SSID: [network name hidden]')
    return $t
}

function Get-ShareCardsFromSnapshot($S, [bool]$IsAdmin) {
    $out = New-Object System.Collections.ArrayList
    if (-not $S) { return @() }
    foreach ($h in @($S.Health)) {
        if (-not $h -or $h.Level -eq 'NA') { continue }
        # Same as the window: these two rows are shown by the richer "Crashes and freezes" and "Storage health" cards.
        if ($h.Area -eq 'Recent crashes' -and $null -ne $S.PSObject.Properties['Crashes']) { continue }
        if ($h.Area -eq 'Drive health' -and $null -ne $S.PSObject.Properties['DriveHealth']) { continue }
        # 2.2.0: the "Antivirus" card replaces this row.
        if ($h.Area -eq 'Virus protection' -and $null -ne $S.PSObject.Properties['Antivirus'] -and $S.Antivirus) { continue }
        $btns = @()
        if ($h.Area -eq 'Disk space') { $btns += @{ Text = 'Free up space'; Action = 'go-clean' } }
        if ($h.Area -eq 'Startup load' -or $h.Area -eq 'Startup apps') { $btns += @{ Text = 'Review apps'; Action = 'review-startup' } }
        if ($h.Area -eq 'Graphics driver') { $btns += @{ Text = 'Open Windows Update'; Action = 'open:ms-settings:windowsupdate' } }
        if ($h.Area -eq 'Devices') { $btns += @{ Text = 'Open Device Manager'; Action = 'open:devmgmt.msc' } }
        if ($h.Area -eq 'Virus protection') { $btns += @{ Text = 'Open Windows Security'; Action = 'open:windowsdefender:' } }
        [void]$out.Add([pscustomobject]@{ Title = [string]$h.Area; Level = [string]$h.Level; Text = [string]$h.Detail; NeedsAdmin = $false; NotRun = $false; Buttons = $btns })
    }
    $sets = @(
        @{ N = 'Get-V160HealthCards'; A = $false }, @{ N = 'Get-V1100HealthCards'; A = $false }, @{ N = 'Get-V200HealthCards'; A = $false }, @{ N = 'Get-V220HealthCards'; A = $false }, @{ N = 'Get-V230HealthCards'; A = $false }, @{ N = 'Get-V240HealthCards'; A = $false }, @{ N = 'Get-V250HealthCards'; A = $false }, @{ N = 'Get-V260HealthCards'; A = $false }, @{ N = 'Get-V280HealthCards'; A = $false }, @{ N = 'Get-V330HealthCards'; A = $false }, @{ N = 'Get-V340HealthCards'; A = $false }, @{ N = 'Get-V380HealthCards'; A = $false },
        @{ N = 'Get-V190HealthCards'; A = $true }, @{ N = 'Get-V180HealthCards'; A = $true }
    )
    foreach ($set in $sets) {
        if (-not (Get-Command $set.N -ErrorAction SilentlyContinue)) { continue }
        $cards = @()
        try { if ($set.A) { $cards = @(& $set.N $S $IsAdmin) } else { $cards = @(& $set.N $S) } } catch { continue }
        foreach ($c in $cards) {
            if (-not $c) { continue }
            $title0 = [string]$c.Title
            if ($title0 -eq 'Work or school') { continue }
            if ($c -is [hashtable] -and $c.ContainsKey('IncludeInShare') -and -not $c.IncludeInShare) { continue }
            if ($c.PSObject -and $null -ne $c.PSObject.Properties['IncludeInShare'] -and -not $c.IncludeInShare) { continue }
            $lvl = [string]$c.Level
            if ($c.NeedsAdmin) { $lvl = $lvl + ', needs admin' }
            $txt = [string]$c.Text
            if ($c -is [hashtable] -and $c.ContainsKey('ShareText') -and [string]$c.ShareText) { $txt = [string]$c.ShareText }
            elseif ($c.PSObject -and $null -ne $c.PSObject.Properties['ShareText'] -and [string]$c.ShareText) { $txt = [string]$c.ShareText }
            # 2.1.0 b2: the wake-device list becomes a count plus what kind of devices they are.
            if ([string]$c.Title -eq 'Sleep and battery' -and $c.Lines -and $null -ne $S.PSObject.Properties['SleepPower'] -and $S.SleepPower -and $S.SleepPower.WakeArmed -and $S.SleepPower.WakeArmed.Status -eq 'OK') {
                $devLine = @(@($c.Lines) | Where-Object { [string]$_ -match '^\d+ devices? can wake the PC: ' }) | Select-Object -First 1
                if ($devLine) { $txt = $txt.Replace([string]$devLine, (Get-WakeDeviceSummary @($S.SleepPower.WakeArmed.Items))) }
            }
            $btns = $null
            if ($c -is [hashtable] -and $c.ContainsKey('Buttons')) { $btns = $c.Buttons }
            elseif ($c.PSObject -and $null -ne $c.PSObject.Properties['Buttons']) { $btns = $c.Buttons }
            [void]$out.Add([pscustomobject]@{ Title = [string]$c.Title; Level = $lvl; Text = $txt; NeedsAdmin = [bool]$c.NeedsAdmin; NotRun = (Test-ShareCardNotRun $S ([string]$c.Title)); Buttons = $btns })
        }
    }
    return @($out)
}

# 2.1.0 b2: checks that only run when asked (they show "how to run it" text until then).
$global:TK.ShareOnDemand = [ordered]@{ 'Connection' = @{ Prop = 'Connection'; Name = 'Connection check' }; 'Windows system files' = @{ Prop = 'Repair'; Name = 'Windows system file check' }; 'Wireless network report' = @{ Prop = 'WifiReport'; Name = 'Wireless network report' } }
function Test-ShareCardNotRun($S, [string]$Title) {
    if (-not $global:TK.ShareOnDemand.Contains($Title)) { return $false }
    $p = $global:TK.ShareOnDemand[$Title].Prop
    return -not ($S -and $null -ne $S.PSObject.Properties[$p] -and $S.$p)
}

# "8 devices can wake the PC (mostly mice and keyboards)." Honest when the names do not say what they are.
function Get-WakeDeviceSummary($Items) {
    $names = @(@($Items) | Where-Object { $_ } | ForEach-Object { [string]$_ })
    $n = $names.Count
    if ($n -eq 0) { return 'No devices are allowed to wake the PC.' }
    $cnt = [ordered]@{ mouse = 0; keyboard = 0; network = 0; controller = 0; usb = 0; other = 0 }
    foreach ($x in $names) { $cnt[(Get-WakeDeviceKind $x)]++ }
    $word = @{ mouse = @('mouse', 'mice'); keyboard = @('keyboard', 'keyboards'); network = @('network adapter', 'network adapters'); controller = @('game controller', 'game controllers'); usb = @('USB device', 'USB devices'); other = @('other device', 'other devices') }
    $nm = { param($k, $c) $(if ($c -eq 1) { $word[$k][0] } else { $word[$k][1] }) }
    $known = @($cnt.Keys | Where-Object { $_ -ne 'other' -and $cnt[$_] -gt 0 } | Sort-Object @{ Expression = { $cnt[$_] }; Descending = $true }, @{ Expression = { [string]$_ }; Descending = $false })
    $head = (Format-Count $n 'device') + ' can wake the PC'
    if ($cnt['other'] -eq $n) { return ($head + ' (what kind is not clear from the device names).') }
    if ($cnt['other'] * 2 -ge $n) { return ($head + ' (what kind is not clear for most of them from the device names).') }
    if ($known.Count -eq 1 -and $cnt[$known[0]] -eq $n) { return ($head + $(if ($n -eq 1) { ' (a ' + (& $nm $known[0] 1) + ').' } else { ' (all ' + (& $nm $known[0] 2) + ').' })) }
    $mk = $cnt['mouse'] + $cnt['keyboard']
    if ($cnt['mouse'] -gt 0 -and $cnt['keyboard'] -gt 0 -and ($mk * 10) -ge ($n * 6)) { return ($head + ' (mostly mice and keyboards).') }
    if (($cnt[$known[0]] * 10) -ge ($n * 6)) { return ($head + ' (mostly ' + (& $nm $known[0] 2) + ').') }
    $parts = @($known | ForEach-Object { [string]$cnt[$_] + ' ' + (& $nm $_ $cnt[$_]) })
    if ($cnt['other'] -gt 0) { $parts += ([string]$cnt['other'] + ' ' + (& $nm 'other' $cnt['other'])) }
    return ($head + ' (a mix: ' + ($parts -join ', ') + ').')
}

# Removes the "start as admin" hint from a card text (it is said once at the end instead).
function Remove-ShareAdminHint([string]$Text) {
    $how = [regex]::Escape($global:TK.NeedsAdminHow)
    $t = [regex]::Replace($Text, ('\s*(For a full check[^:.]*:\s*)?' + $how), '')
    return ($t -replace '\s{2,}', ' ').Trim()
}

# The summary before scrubbing. Kept separate so tests can plant values.
function Get-ShareSummaryRaw($S, [bool]$IsAdmin, [switch]$Full) {
    $L = New-Object System.Collections.ArrayList
    $p = { param($o, $n) if ($o -and $null -ne $o.PSObject.Properties[$n]) { return $o.$n }; return $null }
    [void]$L.Add((Get-ShareHeader))
    $shareCards = @(Get-ShareCardsFromSnapshot $S $IsAdmin)
    if (Get-Command Get-GlanceSummary -ErrorAction SilentlyContinue) {
        $gCards = @($shareCards | Where-Object { -not $_.NotRun })
        $gl = Get-GlanceSummary $gCards
        [void]$L.Add((Get-GlanceText $gl))
    }
    $runCards = @($shareCards | Where-Object { -not $_.NotRun })
    if (Get-Command Get-WhatToDoNext -ErrorAction SilentlyContinue) {
        $next = Get-WhatToDoNext $runCards 3
        if ($next -and $next.Lines) {
            [void]$L.Add('')
            foreach ($ln in @($next.Lines)) { if ($ln) { [void]$L.Add([string]$ln) } }
        }
    }
    [void]$L.Add('')
    [void]$L.Add('Checked: ' + [string](& $p $S 'TakenAt'))
    $os = & $p $S 'Os'
    if ($os) { [void]$L.Add('Windows: ' + (([string]$os.Name + ' ' + [string]$os.Version + ' (build ' + [string]$os.Build + ') ' + [string]$os.Architecture) -replace '\s+', ' ').Trim()) }
    $m = [string](& $p $S 'Model'); if ($m) { [void]$L.Add('Model: ' + $m) }
    $cpu = & $p $S 'Cpu'; if ($cpu) { [void]$L.Add('Processor: ' + [string]$cpu.Name + $(if ($cpu.Cores) { ' (' + $cpu.Cores + ' cores, ' + $cpu.Threads + ' threads)' } else { '' })) }
    $ram = & $p $S 'Ram'; if ($ram) { [void]$L.Add('Memory: ' + $ram.TotalGB + ' GB, ' + $ram.InUsePct + '% in use') }
    foreach ($g in @(& $p $S 'Gpus')) { if ($g) { [void]$L.Add('Graphics: ' + [string]$g.Name + $(if ($g.DriverVersion) { ', driver ' + $g.DriverVersion + $(if ($g.DriverDate) { ' (' + $g.DriverDate + ')' } else { '' }) } else { '' })) } }
    foreach ($d in @(& $p $S 'Disks')) { if ($d) { [void]$L.Add('Drive ' + [string]$d.Drive + ' ' + [string]$d.MediaType + ': ' + (Format-Bytes $d.FreeBytes) + ' free of ' + (Format-Bytes $d.SizeBytes) + ' (' + $d.FreePct + '%)') } }
    [void]$L.Add('')
    $notRun = @(); $adminList = @()
    if (Get-Command Get-GlanceSortRank -ErrorAction SilentlyContinue) {
        $shareCards = @($shareCards | Sort-Object { Get-GlanceSortRank $_.Level }, Title)
    }
    $look = New-Object System.Collections.ArrayList
    $info = New-Object System.Collections.ArrayList
    $fine = New-Object System.Collections.ArrayList
    foreach ($c in @($shareCards)) {
        if ($c.NotRun) { $notRun += $(if ($global:TK.ShareOnDemand.Contains($c.Title)) { $global:TK.ShareOnDemand[$c.Title].Name } else { $c.Title }); continue }
        $raw = ([string]$c.Text -replace '\s+', ' ').Trim()
        $txt = Remove-ShareAdminHint $raw
        if ((-not $IsAdmin) -and ($c.NeedsAdmin -or $txt -ne $raw)) { $adminList += $c.Title }
        $kind = 'NotRead'
        if (Get-Command Get-GlanceKind -ErrorAction SilentlyContinue) { $kind = Get-GlanceKind $c.Level } else { $kind = [string]$c.Level }
        $line = '- ' + $c.Title + ' [' + $c.Level + ']: ' + $txt
        if ($kind -eq 'Good') { [void]$fine.Add(@{ Title = [string]$c.Title; Line = $line }) }
        elseif ($kind -eq 'Info') { [void]$info.Add(@{ Title = [string]$c.Title; Line = $line }) }
        else { [void]$look.Add(@{ Title = [string]$c.Title; Line = $line }) }
    }
    if ($Full) {
        [void]$L.Add('Results:')
        foreach ($c in @($shareCards)) {
            if ($c.NotRun) { continue }
            $raw = ([string]$c.Text -replace '\s+', ' ').Trim()
            $txt = Remove-ShareAdminHint $raw
            [void]$L.Add('- ' + $c.Title + ' [' + $c.Level + ']: ' + $txt)
        }
    } else {
        if ($look.Count -gt 0) {
            [void]$L.Add('Needs a look:')
            foreach ($x in $look) { [void]$L.Add($x.Line) }
        }
        if ($info.Count -gt 0) {
            [void]$L.Add('Also worth knowing:')
            foreach ($x in $info) { [void]$L.Add('- ' + $x.Title) }
        }
        if ($fine.Count -gt 0) {
            [void]$L.Add('These look fine:')
            foreach ($x in $fine) { [void]$L.Add('- ' + $x.Title) }
        }
    }
    if ($notRun.Count -gt 0) { [void]$L.Add('Not run: ' + ($notRun -join ', ') + '.') }
    if ($adminList.Count -gt 0) { [void]$L.Add('Some checks need admin: ' + ((@($adminList) | Select-Object -Unique) -join ', ') + '. To run them, choose Restart as admin and say Yes to the Windows prompt.') }
    [void]$L.Add('')
    [void]$L.Add('Hidden before sharing: PC name, user names, serial numbers, MAC and IP addresses, network names, drive serials, email addresses, and printer, audio, Bluetooth and camera device names.')
    return (@($L) -join "`r`n")
}

function Get-ShareSummaryText($S, [bool]$IsAdmin, $Secrets = $null, [switch]$Full) {
    if ($null -eq $Secrets) { $Secrets = @(Get-ShareSecrets) }
    $raw = Get-ShareSummaryRaw $S $IsAdmin -Full:$Full
    $out = Protect-ShareText $raw $Secrets
    if (Get-Command Protect-BitLockerSecretText -ErrorAction SilentlyContinue) { $out = Protect-BitLockerSecretText $out }
    # The header is fixed text and must stay exactly as written.
    $h = Get-ShareHeader
    if (-not $out.StartsWith($h)) { $out = $h + "`r`n" + ($out -replace '^[^\r\n]*', '') }
    return $out
}

# Saves the summary as a .txt in the Reports folder (or the job folder).
# Returns the path, or '' if it could not be saved (the text is still shown).
function Save-ShareSummary([string]$Text, [string]$Dir = '') {
    try {
        if (-not $Dir) { $Dir = [string]$global:TK.Session }
        if (-not $Dir) { $Dir = [string]$global:TK.Reports }
        if (-not $Dir -or (Test-RunningFromZipTemp $Dir) -or -not (Test-Path -LiteralPath $Dir -PathType Container)) { return '' }
        $p = Join-Path $Dir ('shareable-summary_' + (Get-Date -Format 'yyyy-MM-dd_HHmm') + '.txt')
        [IO.File]::WriteAllText($p, $Text, (New-Object Text.UTF8Encoding $false))
        return $p
    } catch { return '' }
}

function Show-ShareSummaryText {
    Write-Info 'Running the quick check (changes nothing), then hiding private details...'
    $dir = $global:TK.Session; if (-not $dir) { $dir = [IO.Path]::GetTempPath() }
    $s = Get-Snapshot 'check' $false $dir -Lite
    $isAdmin = $false; try { $isAdmin = [bool](Test-IsAdmin) } catch { }
    $t = Get-ShareSummaryText $s $isAdmin
    Write-Host ''
    foreach ($ln in ($t -split "`r`n")) { Write-Host ('  ' + $ln) }
    Write-Host ''
    if (Read-YesNo 'Show the full summary (includes the full text of cards that look fine)?' $false) {
        $t = Get-ShareSummaryText $s $isAdmin -Full
        Write-Host ''
        foreach ($ln in ($t -split "`r`n")) { Write-Host ('  ' + $ln) }
        Write-Host ''
    }
    $p = Save-ShareSummary $t
    if ($p) { Write-Good ('Saved: ' + $p) } else { Write-Warn 'Could not save the file here. Copy the text above instead.' }
    Write-Info 'Read it before you share it: names you typed into apps or file names can still show.'
}
