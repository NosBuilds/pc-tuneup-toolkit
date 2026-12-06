# =====================================================================
#  Space.ps1 - where the disk space goes (added in 1.4.1)
#    - Space report: biggest folders and detected game installs.
#      LIST ONLY. Nothing here deletes or uninstalls anything.
#    - Hibernation file (hiberfil.sys): size, and an OPTIONAL
#      "Turn off hibernation" item (powercfg /h off, undo = /h on).
#    - Chrome on-device AI model (OptGuideOnDeviceModel): size, and an
#      OPTIONAL item that sets the official Chrome policy and deletes
#      the model folder (policy can be undone).
#    - Admin read notes: shadow-copy storage and graphics driver
#      installer leftovers, as notes only (never deleted).
#  Built-in Windows tools only (robocopy, powercfg, vssadmin, CIM).
#  Works on any Windows 10/11 PC; missing apps/folders are skipped.
#  Windows PowerShell 5.1 compatible. ASCII only on purpose.
# =====================================================================

# A note is added when one of these is at least this big.
$global:TK.SpaceNoteBytes = 2GB
# Biggest-folder rows smaller than this are left out of the list.
$global:TK.SpaceMinRowBytes = 100MB
# How many biggest-folder rows to show.
$global:TK.SpaceTopRows = 15
$global:TK.SpaceGamePaths = @()   # filled by Get-SpaceReport; marks game folders as protected
$script:SpaceCapSw = $null
$script:SpaceCapMax = 0
$script:SpaceCapped = $false
$script:SpaceCapReason = ''


# ---------------------------------------------------------------------
#  Fast folder sizes (robocopy /L lists without copying anything)
# ---------------------------------------------------------------------
function Get-RobocopyPath {
    if (-not $env:SystemRoot) { return $null }
    $p = Join-Path $env:SystemRoot 'System32\robocopy.exe'
    if (Test-Path -LiteralPath $p) { return $p }
    return $null
}

# Reads robocopy's job summary (/BYTES). The summary has Dirs, Files, Bytes
# lines in that order, each "<label> : <total> <copied> ...". Labels are
# translated on non-English Windows, so only the order is used.
function ConvertFrom-RobocopySummary([string[]]$Lines) {
    $nums = @()
    foreach ($l in @($Lines)) {
        if ([string]$l -match '^\s*[^:\d\s][^:]*:\s+(\d+)\s+\d+') { $nums += [double]$matches[1] }
    }
    if ($nums.Count -lt 3) { return $null }
    return [pscustomobject]@{ Dirs = $nums[0]; Files = $nums[1]; Bytes = $nums[2] }
}

# Size of one folder. Never follows junctions or folder links (/XJ), never
# copies anything (/L). Falls back to a PowerShell count if robocopy is
# missing or its output cannot be read.
function Measure-FolderFast([string]$Path, [double]$MaxSeconds = 0) {
    $r = [pscustomobject]@{ Path = $Path; Bytes = [double]0; Files = $null; Method = 'none'; Ok = $false; Capped = $false; CapReason = '' }
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $r }
    if (Test-IsReparsePoint $Path) { $r.Method = 'skipped (linked folder)'; return $r }
    $rc = Get-RobocopyPath
    if ($rc) {
        $src = $Path.TrimEnd('\')
        if ($src -match '^[A-Za-z]:$') { $src = $src + '\.' }
        $dest = Join-Path ([IO.Path]::GetTempPath()) ('pctk-size-' + [guid]::NewGuid().ToString('N'))
        try {
            $arg = @($src, $dest, '/L', '/S', '/BYTES', '/XJ', '/R:0', '/W:0', '/NFL', '/NDL', '/NJH', '/NP', '/NC')
            $out = @()
            if ($MaxSeconds -gt 0) {
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $rc
                $psi.Arguments = ((($arg) | ForEach-Object { '"' + ([string]$_).Replace('"', '""') + '"' }) -join ' ')
                $psi.UseShellExecute = $false
                $psi.RedirectStandardOutput = $true
                $psi.RedirectStandardError = $true
                $psi.CreateNoWindow = $true
                $proc = New-Object System.Diagnostics.Process
                $proc.StartInfo = $psi
                [void]$proc.Start()
                $ms = [int]([math]::Max(200, $MaxSeconds * 1000))
                if (-not $proc.WaitForExit($ms)) {
                    try { $proc.Kill() } catch { }
                    try { [void]$proc.WaitForExit(2000) } catch { }
                    $r.Capped = $true; $r.CapReason = 'time'; $r.Method = 'robocopy (stopped so this PC stays usable)'
                    try { $partial = $proc.StandardOutput.ReadToEnd(); $s = ConvertFrom-RobocopySummary ($partial -split "`r?`n"); if ($s) { $r.Bytes = [double]$s.Bytes; $r.Files = [double]$s.Files } } catch { }
                    return $r
                }
                $out = @($proc.StandardOutput.ReadToEnd() -split "`r?`n")
            } else {
                $out = @(& $rc $src $dest '/L' '/S' '/BYTES' '/XJ' '/R:0' '/W:0' '/NFL' '/NDL' '/NJH' '/NP' '/NC' 2>$null)
            }
            $s = ConvertFrom-RobocopySummary $out
            if ($s) { $r.Bytes = [double]$s.Bytes; $r.Files = [double]$s.Files; $r.Method = 'robocopy'; $r.Ok = $true; return $r }
        } catch { }
        finally {
            # /L never creates the destination; this is only a guard.
            if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
    try {
        if (Get-Command Measure-FilesBytesCapped -ErrorAction SilentlyContinue) {
            $c = Measure-FilesBytesCapped $Path '*' $true $global:TK.FolderMaxFiles $MaxSeconds
            $r.Bytes = [double]$c.Bytes; $r.Files = $c.Files; $r.Method = 'PowerShell'
            $r.Ok = [bool]$c.Ok; $r.Capped = [bool]$c.Capped; $r.CapReason = [string]$c.CapReason
        } else {
            $r.Bytes = [double](Get-FolderBytes $Path); $r.Method = 'PowerShell'; $r.Ok = $true
        }
    } catch { }
    return $r
}

function Get-FolderModified([string]$Path) {
    try { return (Get-Item -LiteralPath $Path -Force -ErrorAction Stop).LastWriteTime.ToString('yyyy-MM-dd') } catch { return '' }
}

# ---------------------------------------------------------------------
#  Protection labels for the report (the toolkit never cleans these)
# ---------------------------------------------------------------------
function Get-SpaceProtection([string]$Path) {
    if (-not $Path) { return '' }
    $p = $Path.TrimEnd('\')
    if ($p -match 'minecraft|\\Saved Games(\\|$)') { return 'game worlds / saves' }
    if ($p -match 'wallpaper|\\Microsoft\\Windows\\Themes(\\|$)|\\Windows\\Web(\\|$)') { return 'wallpaper' }
    foreach ($gp in @($global:TK.SpaceGamePaths)) {
        if (-not $gp) { continue }
        if ($p -ieq $gp -or $p.StartsWith($gp + '\', [StringComparison]::OrdinalIgnoreCase)) { return 'game or game launcher' }
    }
    if ($p -match '\\Blizzard Entertainment(\\|$)|\\Battlestate Games(\\|$)|\\EA Desktop(\\|$)|\\Program Files[^\\]*\\EA(\\|$)') { return 'game or game launcher' }
    if ($p -match '\\steamapps(\\|$)|\\Steam(\\|$)|\\Epic Games(\\|$)|\\Riot Games(\\|$)|\\Battle\.net(\\|$)|\\Ubisoft(\\|$)|\\EA Games(\\|$)|\\Electronic Arts(\\|$)|\\GOG Galaxy(\\|$)|\\GOG.com(\\|$)|\\Origin(\\|$)|\\Origin Games(\\|$)|\\Rockstar Games(\\|$)|\\XboxGames(\\|$)') { return 'game or game launcher' }
    if ($p -match $global:TK.PathNeverTouch) { return 'protected' }
    if ($env:USERPROFILE) {
        foreach ($n in @('Desktop', 'Documents', 'Downloads', 'Pictures', 'Videos', 'Music', 'OneDrive')) {
            $f = Join-Path $env:USERPROFILE $n
            if ($p -ieq $f -or $p.StartsWith($f + '\', [StringComparison]::OrdinalIgnoreCase)) { return 'personal files' }
        }
    }
    foreach ($kf in @('Desktop', 'MyDocuments', 'MyPictures', 'MyVideos', 'MyMusic')) {
        $f = ''
        try { $f = [Environment]::GetFolderPath($kf) } catch { }
        if ($f -and ($p -ieq $f.TrimEnd('\') -or $p.StartsWith($f.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase))) { return 'personal files' }
    }
    if (Test-IsProtectedPath $p) { return 'Windows or app folder' }
    return ''
}

# ---------------------------------------------------------------------
#  Biggest folders
# ---------------------------------------------------------------------
function Get-DownloadsFolder {
    $v = Get-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' '{374DE290-123F-4565-9164-39C4925E467B}'
    if ($v) { try { return [Environment]::ExpandEnvironmentVariables([string]$v) } catch { } }
    if ($env:USERPROFILE) { return (Join-Path $env:USERPROFILE 'Downloads') }
    return ''
}

# Main folders shown as totals. Personal folders may be moved (for example to
# OneDrive), so the real locations are read from Windows.
function Get-SpaceFolderDefs {
    $c = New-Object System.Collections.ArrayList
    [void]$c.Add(@('Your user folder (everything)', $env:USERPROFILE))
    $kf = @{ 'Desktop' = 'Desktop'; 'Documents' = 'MyDocuments'; 'Pictures' = 'MyPictures'; 'Videos' = 'MyVideos'; 'Music' = 'MyMusic' }
    foreach ($k in @('Desktop', 'Documents', 'Pictures', 'Videos', 'Music')) {
        $p = ''
        try { $p = [Environment]::GetFolderPath($kf[$k]) } catch { }
        if (-not $p -and $env:USERPROFILE) { $p = Join-Path $env:USERPROFILE $k }
        [void]$c.Add(@($k, $p))
    }
    [void]$c.Add(@('Downloads', (Get-DownloadsFolder)))
    [void]$c.Add(@('App data (Local)', $env:LOCALAPPDATA))
    [void]$c.Add(@('App data (Roaming)', $env:APPDATA))
    if ($env:APPDATA) { [void]$c.Add(@('Minecraft Java (worlds, mods)', (Join-Path $env:APPDATA '.minecraft'))) }
    if ($env:USERPROFILE) { [void]$c.Add(@('Saved Games', (Join-Path $env:USERPROFILE 'Saved Games'))) }
    [void]$c.Add(@('Program Files', $env:ProgramFiles))
    [void]$c.Add(@('Program Files (x86)', ${env:ProgramFiles(x86)}))
    [void]$c.Add(@('ProgramData (shared app data)', $env:ProgramData))
    $seen = @{}
    $out = @()
    foreach ($d in $c) {
        $path = [string]$d[1]
        if (-not $path) { continue }
        $path = $path.TrimEnd('\')
        $k = $path.ToLower()
        if ($seen.ContainsKey($k)) { continue }
        $seen[$k] = $true
        $out += [pscustomobject]@{ Label = [string]$d[0]; Path = $path }
    }
    return $out
}

# Folders whose total is worked out from their subfolders, so each subfolder
# is measured once and can also appear in the biggest-folder list.
function Get-SpaceDrillRoots {
    $r = @()
    foreach ($p in @($env:USERPROFILE, $env:LOCALAPPDATA, $env:APPDATA, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData)) { if ($p) { $r += ([string]$p).TrimEnd('\').ToLower() } }
    if ($env:USERPROFILE) { $r += (Join-Path $env:USERPROFILE 'AppData').TrimEnd('\').ToLower() }
    return $r
}

# Total for one folder, using $Cache (path -> bytes) and adding every measured
# leaf folder to $Leaves. Drill roots are summed from their subfolders.
function Test-SpaceBudgetHit {
    if ($script:SpaceCapped) { return $true }
    if ($script:SpaceCapMax -gt 0 -and $script:SpaceCapSw -and $script:SpaceCapSw.Elapsed.TotalSeconds -ge $script:SpaceCapMax) {
        $script:SpaceCapped = $true
        $script:SpaceCapReason = 'time'
        return $true
    }
    return $false
}

function Get-SpaceRemainSeconds {
    if (-not $script:SpaceCapMax -or $script:SpaceCapMax -le 0 -or -not $script:SpaceCapSw) { return 0 }
    $left = $script:SpaceCapMax - $script:SpaceCapSw.Elapsed.TotalSeconds
    if ($left -lt 0.2) { return 0.2 }
    return $left
}

function Get-SpaceFolderTotal([string]$Path, [hashtable]$Cache, [System.Collections.ArrayList]$Leaves, [string[]]$Drill) {
    $key = $Path.TrimEnd('\').ToLower()
    if ($Cache.ContainsKey($key)) { return [double]$Cache[$key] }
    if (Test-SpaceBudgetHit) { return [double]0 }
    if (-not (Test-Path -LiteralPath $Path)) { $Cache[$key] = [double]0; return [double]0 }
    if (Test-IsReparsePoint $Path) { $Cache[$key] = [double]0; return [double]0 }
    $total = [double]0
    if ($Drill -contains $key) {
        foreach ($f in @(Get-ChildItem -LiteralPath $Path -Force -File -ErrorAction SilentlyContinue)) { $total += [double]$f.Length }
        foreach ($d in @(Get-ChildItem -LiteralPath $Path -Force -Directory -ErrorAction SilentlyContinue)) {
            if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            $total += (Get-SpaceFolderTotal $d.FullName $Cache $Leaves $Drill)
        }
    } else {
        $m = Measure-FolderFast $Path (Get-SpaceRemainSeconds)
        $total = [double]$m.Bytes
        if ($m.Capped) { $script:SpaceCapped = $true; if ($m.CapReason) { $script:SpaceCapReason = [string]$m.CapReason } }
        [void]$Leaves.Add([pscustomobject]@{ Path = $Path.TrimEnd('\'); Bytes = $total; Method = $m.Method; Estimate = [bool]$m.Capped })
    }
    $Cache[$key] = $total
    return $total
}

# ---------------------------------------------------------------------
#  Game installs (read from each launcher's own files; all optional)
# ---------------------------------------------------------------------
function Get-FixedDriveRoots {
    $out = @()
    try {
        foreach ($d in [IO.DriveInfo]::GetDrives()) {
            try { if ($d.DriveType -eq 'Fixed' -and $d.IsReady) { $out += $d.RootDirectory.FullName } } catch { }
        }
    } catch { }
    return $out
}

function Read-SpaceText([string]$Path) {
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return '' }
        $fs = New-Object IO.FileStream($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        $sr = New-Object IO.StreamReader($fs)
        $t = $sr.ReadToEnd(); $sr.Dispose()
        return $t
    } catch { return '' }
}

# First "key" "value" pair in Valve's text format (appmanifest / libraryfolders).
function Get-VdfValue([string]$Text, [string]$Key) {
    if (-not $Text) { return '' }
    $m = [regex]::Match($Text, '"' + [regex]::Escape($Key) + '"\s+"([^"]*)"', 'IgnoreCase')
    if ($m.Success) { return ($m.Groups[1].Value -replace '\\\\', '\') }
    return ''
}

# Library folders listed in libraryfolders.vdf (new "path" format and the
# older "1" "D:\\Lib" format).
function Get-SteamLibraryPathsFromVdf([string]$Text) {
    $out = @()
    if (-not $Text) { return $out }
    foreach ($m in [regex]::Matches($Text, '"path"\s+"([^"]+)"', 'IgnoreCase')) { $out += ($m.Groups[1].Value -replace '\\\\', '\') }
    foreach ($m in [regex]::Matches($Text, '(?m)^\s*"\d+"\s+"([A-Za-z]:[^"]*)"')) { $out += ($m.Groups[1].Value -replace '\\\\', '\') }
    return $out
}

function Get-SteamRoots {
    $c = @()
    $c += [string](Get-RegValue 'HKCU:\Software\Valve\Steam' 'SteamPath')
    $c += [string](Get-RegValue 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' 'InstallPath')
    $c += [string](Get-RegValue 'HKLM:\SOFTWARE\Valve\Steam' 'InstallPath')
    if (${env:ProgramFiles(x86)}) { $c += (Join-Path ${env:ProgramFiles(x86)} 'Steam') }
    if ($env:ProgramFiles) { $c += (Join-Path $env:ProgramFiles 'Steam') }
    $out = @()
    foreach ($p in $c) {
        if (-not $p) { continue }
        $p = ($p -replace '/', '\').TrimEnd('\')
        if ((Test-Path -LiteralPath $p) -and ($out -notcontains $p)) { $out += $p }
    }
    return $out
}

function New-GameRow([string]$Name, [string]$Launcher, [string]$Path, $Bytes, [string]$SizeFrom, [string]$When, [string]$WhenKind) {
    return [pscustomobject]@{
        Name = $Name; Launcher = $Launcher; Path = $Path; Bytes = $Bytes; SizeFrom = $SizeFrom
        LastUsed = $When; LastUsedKind = $WhenKind
        Protected = 'game install (list only, never removed by the toolkit)'
    }
}

function Get-SteamGames {
    $rows = @()
    $libs = @()
    foreach ($root in @(Get-SteamRoots)) {
        $libs += $root
        $vdf = Read-SpaceText (Join-Path $root 'steamapps\libraryfolders.vdf')
        foreach ($l in @(Get-SteamLibraryPathsFromVdf $vdf)) { $libs += $l.TrimEnd('\') }
    }
    $seen = @{}
    foreach ($lib in $libs) {
        if (-not $lib -or $seen.ContainsKey($lib.ToLower())) { continue }
        $seen[$lib.ToLower()] = $true
        $apps = Join-Path $lib 'steamapps'
        if (-not (Test-Path -LiteralPath $apps)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $apps -Filter 'appmanifest_*.acf' -File -ErrorAction SilentlyContinue)) {
            $t = Read-SpaceText $f.FullName
            $name = Get-VdfValue $t 'name'
            $dir = Get-VdfValue $t 'installdir'
            if (-not $name -or -not $dir) { continue }
            if ($name -match '^Steamworks Common Redistributables$') { continue }
            $path = Join-Path (Join-Path $apps 'common') $dir
            $bytes = $null; $from = ''
            $sod = Get-VdfValue $t 'SizeOnDisk'
            if ($sod -match '^\d+$' -and [double]$sod -gt 0) { $bytes = [double]$sod; $from = 'Steam' }
            $when = ''; $kind = ''
            $lp = Get-VdfValue $t 'LastPlayed'
            if ($lp -match '^\d+$' -and [double]$lp -gt 0) {
                try { $when = ([DateTimeOffset]::FromUnixTimeSeconds([long]$lp)).LocalDateTime.ToString('yyyy-MM-dd'); $kind = 'last played' } catch { }
            }
            $rows += (New-GameRow $name 'Steam' $path $bytes $from $when $kind)
        }
    }
    return $rows
}

function Get-EpicGames {
    $rows = @()
    if (-not $env:ProgramData) { return $rows }
    $dir = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'
    if (-not (Test-Path -LiteralPath $dir)) { return $rows }
    foreach ($f in @(Get-ChildItem -LiteralPath $dir -Filter '*.item' -File -ErrorAction SilentlyContinue)) {
        $j = $null
        try { $j = (Read-SpaceText $f.FullName) | ConvertFrom-Json } catch { continue }
        if (-not $j -or -not $j.InstallLocation) { continue }
        $bytes = $null; $from = ''
        try { if ([double]$j.InstallSize -gt 0) { $bytes = [double]$j.InstallSize; $from = 'Epic' } } catch { }
        $name = [string]$j.DisplayName
        if (-not $name) { $name = Split-Path -Leaf ([string]$j.InstallLocation) }
        $row = New-GameRow $name 'Epic Games' ([string]$j.InstallLocation -replace '/', '\') $bytes $from '' ''
        if ($j.LaunchExecutable) { $row | Add-Member -NotePropertyName LaunchExe -NotePropertyValue ([string]$j.LaunchExecutable) }
        $rows += $row
    }
    return $rows
}

# Every subfolder of these folders is one game (launcher folders skipped).
function Get-FolderGames {
    $rows = @()
    $pf = $env:ProgramFiles; $pf86 = ${env:ProgramFiles(x86)}; $sd = $env:SystemDrive
    $defs = @()
    if ($sd)   { $defs += @{ Launcher = 'Riot'; Path = (Join-Path $sd 'Riot Games') } }
    if ($pf)   { $defs += @{ Launcher = 'Riot'; Path = (Join-Path $pf 'Riot Games') } }
    if ($pf)   { $defs += @{ Launcher = 'EA'; Path = (Join-Path $pf 'EA Games') } }
    if ($pf86) { $defs += @{ Launcher = 'EA'; Path = (Join-Path $pf86 'Origin Games') } }
    if ($pf)   { $defs += @{ Launcher = 'Rockstar'; Path = (Join-Path $pf 'Rockstar Games') } }
    if ($pf86) { $defs += @{ Launcher = 'Ubisoft'; Path = (Join-Path $pf86 'Ubisoft\Ubisoft Game Launcher\games') } }
    if ($pf86) { $defs += @{ Launcher = 'GOG'; Path = (Join-Path $pf86 'GOG Galaxy\Games') } }
    foreach ($root in @(Get-FixedDriveRoots)) { $defs += @{ Launcher = 'Xbox'; Path = (Join-Path $root 'XboxGames') } }
    $skip = '^(Riot Client|Launcher|Social Club|Rockstar Games Launcher|GameSave|EA Desktop|\.)'
    foreach ($d in $defs) {
        if (-not (Test-Path -LiteralPath $d.Path)) { continue }
        foreach ($g in @(Get-ChildItem -LiteralPath $d.Path -Directory -Force -ErrorAction SilentlyContinue)) {
            if ($g.Name -match $skip) { continue }
            if ($g.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            $rows += (New-GameRow $g.Name $d.Launcher $g.FullName $null '' '' '')
        }
    }
    return $rows
}

# Battle.net games. Battle.net lists install folders in its product.db, and
# every Blizzard game folder has a .build.info file. Both are checked, plus the
# top level of Program Files and each drive, because many Blizzard games have
# no uninstall entry of their own.
function Test-IsBlizzardGameFolder([string]$Path) {
    if (-not $Path) { return $false }
    if ((Split-Path -Leaf $Path) -match '^(Battle\.net|Agent)$') { return $false }
    if ($env:ProgramData -and $Path.StartsWith($env:ProgramData, [StringComparison]::OrdinalIgnoreCase)) { return $false }
    return (Test-Path -LiteralPath (Join-Path $Path '.build.info'))
}

# Folder paths found in the text of Battle.net's product.db. Strings in that
# file are length-prefixed, so a stray printable byte may follow a path; each
# path is also returned with up to two trailing characters cut off.
function Get-BattleNetDbPaths([string]$Text) {
    $out = @()
    if (-not $Text) { return $out }
    foreach ($m in [regex]::Matches($Text, '[A-Za-z]:[\\/][ -~]{1,240}')) {
        $v = ($m.Value -replace '/', '\').TrimEnd('\')
        for ($i = 0; $i -le 2 -and $v.Length -gt 3; $i++) {
            if ($out -notcontains $v) { $out += $v }
            $v = $v.Substring(0, $v.Length - 1).TrimEnd('\')
        }
    }
    return $out
}

function Get-BattleNetGames {
    $rows = @()
    $cand = @()
    if ($env:ProgramData) {
        $db = Join-Path $env:ProgramData 'Battle.net\Agent\product.db'
        $t = ''
        try {
            if (Test-Path -LiteralPath $db) {
                $fs = New-Object IO.FileStream($db, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
                $buf = New-Object byte[] ([int][math]::Min($fs.Length, 4MB)); [void]$fs.Read($buf, 0, $buf.Length); $fs.Dispose()
                $t = [Text.Encoding]::UTF8.GetString($buf)
            }
        } catch { }
        foreach ($v in @(Get-BattleNetDbPaths $t)) { if (Test-Path -LiteralPath $v) { $cand += $v } }
    }
    $tops = @()
    if ($env:ProgramFiles) { $tops += $env:ProgramFiles }
    if (${env:ProgramFiles(x86)}) { $tops += ${env:ProgramFiles(x86)} }
    $tops += @(Get-FixedDriveRoots)
    foreach ($top in $tops) {
        foreach ($d in @(Get-ChildItem -LiteralPath $top -Directory -Force -ErrorAction SilentlyContinue)) {
            if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if (Test-Path -LiteralPath (Join-Path $d.FullName '.build.info')) { $cand += $d.FullName }
        }
    }
    $seen = @{}
    foreach ($c in $cand) {
        $k = $c.ToLower()
        if ($seen.ContainsKey($k)) { continue }
        $seen[$k] = $true
        if (Test-IsBlizzardGameFolder $c) { $rows += (New-GameRow (Split-Path -Leaf $c) 'Battle.net' $c $null '' '' '') }
    }
    return $rows
}

# Games registered by launchers in the registry (GOG, Ubisoft) and in the
# Windows uninstall list (Blizzard / Battle.net, EA, Ubisoft, Rockstar, GOG, Riot).
function Get-RegistryGames {
    $rows = @()
    foreach ($base in @('HKLM:\SOFTWARE\WOW6432Node\GOG.com\Games', 'HKLM:\SOFTWARE\GOG.com\Games')) {
        foreach ($k in @(Get-RegSubKeyNames $base)) {
            $p = [string](Get-RegValue ($base + '\' + $k) 'path')
            $n = [string](Get-RegValue ($base + '\' + $k) 'gameName')
            if ($p) { if (-not $n) { $n = Split-Path -Leaf $p }; $rows += (New-GameRow $n 'GOG' $p $null '' '' '') }
        }
    }
    foreach ($base in @('HKLM:\SOFTWARE\WOW6432Node\Ubisoft\Launcher\Installs', 'HKLM:\SOFTWARE\Ubisoft\Launcher\Installs')) {
        foreach ($k in @(Get-RegSubKeyNames $base)) {
            $p = [string](Get-RegValue ($base + '\' + $k) 'InstallDir')
            if ($p) { $p = ($p -replace '/', '\').TrimEnd('\'); $rows += (New-GameRow (Split-Path -Leaf $p) 'Ubisoft' $p $null '' '' '') }
        }
    }
    $pubs = @(
        @{ Rx = 'Blizzard'; Launcher = 'Battle.net' },
        @{ Rx = 'Electronic Arts|^EA\b'; Launcher = 'EA' },
        @{ Rx = 'Ubisoft'; Launcher = 'Ubisoft' },
        @{ Rx = 'Rockstar Games'; Launcher = 'Rockstar' },
        @{ Rx = 'GOG'; Launcher = 'GOG' },
        @{ Rx = 'Riot Games'; Launcher = 'Riot' },
        @{ Rx = 'Battlestate Games'; Launcher = 'Battlestate' }
    )
    $launcherApps = '^(Battle\.net|EA app|EA|Origin|Ubisoft Connect|Uplay|Rockstar Games Launcher|Rockstar Games Social Club|GOG GALAXY|GOG Galaxy|Riot Client|Riot Vanguard|Battlestate Games Launcher)( [\d.]+)?$'
    foreach ($base in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall')) {
        foreach ($k in @(Get-RegSubKeyNames $base)) {
            $kp = $base + '\' + $k
            $pub = [string](Get-RegValue $kp 'Publisher')
            if (-not $pub) { continue }
            $hit = $null
            foreach ($pd in $pubs) { if ($pub -match $pd.Rx) { $hit = $pd; break } }
            if (-not $hit) { continue }
            $name = [string](Get-RegValue $kp 'DisplayName')
            if (-not $name -or $name -match $launcherApps) { continue }
            $loc = [string](Get-RegValue $kp 'InstallLocation')
            if (-not $loc) { continue }
            $loc = ($loc.Trim('"') -replace '/', '\').TrimEnd('\')
            $rows += (New-GameRow $name $hit.Launcher $loc $null '' '' '')
        }
    }
    return $rows
}

# All detected games, one row per folder, with sizes and last-used dates.
# -NoSize skips measuring folders (used by the strong-GPU list, which only needs paths).
function Get-GameInstalls([switch]$NoSize) {
    $all = @()
    foreach ($src in @('Get-SteamGames', 'Get-EpicGames', 'Get-BattleNetGames', 'Get-RegistryGames', 'Get-FolderGames')) {
        try { $all += @(& $src) } catch { }
    }
    foreach ($g in $all) { if ($g -and $g.Path) { $g.Path = ([string]$g.Path -replace '/', '\').TrimEnd('\') } }
    $paths = @($all | Where-Object { $_ -and $_.Path -and (Test-Path -LiteralPath $_.Path) } | ForEach-Object { $_.Path.ToLower() })
    $seen = @{}
    $out = @()
    foreach ($g in $all) {
        if (-not $g -or -not $g.Path) { continue }
        $k = $g.Path.ToLower()
        if ($seen.ContainsKey($k)) { continue }
        # One row per game: skip a folder inside another detected game folder
        # (for example Riot's "Teamfight Tactics\Live").
        $inner = $false
        foreach ($o in $paths) { if ($k.StartsWith($o + '\')) { $inner = $true; break } }
        if ($inner) { continue }
        if (-not (Test-Path -LiteralPath $g.Path)) { continue }
        $seen[$k] = $true
        if ($null -eq $g.Bytes -and -not $NoSize) {
            $m = Measure-FolderFast $g.Path
            $g.Bytes = [double]$m.Bytes; $g.SizeFrom = 'measured'
        }
        if (-not $g.LastUsed) { $g.LastUsed = Get-FolderModified $g.Path; if ($g.LastUsed) { $g.LastUsedKind = 'folder changed' } }
        $out += $g
    }
    return @($out | Sort-Object { [double]$_.Bytes } -Descending)
}

# The full space report. LIST ONLY: rows carry no delete/uninstall action.
function Get-SpaceReport([double]$MaxSeconds = 0) {
    $script:SpaceCapSw = [Diagnostics.Stopwatch]::StartNew()
    $script:SpaceCapMax = [double]$MaxSeconds
    $script:SpaceCapped = $false
    $script:SpaceCapReason = ''
    $cache = @{}
    $leaves = New-Object System.Collections.ArrayList
    $games = @(Get-GameInstalls)
    $global:TK.SpaceGamePaths = @($games | ForEach-Object { [string]$_.Path })
    $drill = @(Get-SpaceDrillRoots)
    $main = @()
    $omitted = 0
    foreach ($d in @(Get-SpaceFolderDefs)) {
        if (-not (Test-Path -LiteralPath $d.Path)) { continue }
        if (Test-SpaceBudgetHit) { $omitted++; continue }
        $bytes = Get-SpaceFolderTotal $d.Path $cache $leaves $drill
        $est = [bool]$script:SpaceCapped
        $main += [pscustomobject]@{ Label = $d.Label; Path = $d.Path; Bytes = [double]$bytes; Modified = (Get-FolderModified $d.Path); Protected = (Get-SpaceProtection $d.Path); Estimate = $est }
    }
    $mainPaths = @($main | ForEach-Object { $_.Path.ToLower() })
    $big = @()
    foreach ($l in @($leaves | Sort-Object { [double]$_.Bytes } -Descending)) {
        if ([double]$l.Bytes -lt $global:TK.SpaceMinRowBytes) { break }
        if ($mainPaths -contains $l.Path.ToLower()) { continue }
        $big += [pscustomobject]@{ Path = $l.Path; Bytes = [double]$l.Bytes; Modified = (Get-FolderModified $l.Path); Protected = (Get-SpaceProtection $l.Path); Estimate = [bool]$l.Estimate }
        if ($big.Count -ge $global:TK.SpaceTopRows) { break }
    }
    $method = 'robocopy (list only, nothing copied)'
    if (-not (Get-RobocopyPath)) { $method = 'PowerShell file count' }
    $note = 'List only. The toolkit never deletes or uninstalls anything in this list. Uninstall games from their own launcher if you want the space back.'
    if ($script:SpaceCapped) {
        $lab = Get-FolderEstimateLabel $script:SpaceCapReason
        if ($omitted -gt 0) { $lab += ' Some folders were not fully counted.' }
        $note = $lab + ' ' + $note
    }
    return [pscustomobject]@{
        Folders = $main
        Biggest = $big
        Games = $games
        GamesBytes = [double](($games | Measure-Object -Property Bytes -Sum).Sum)
        Method = $method
        Note = $note
        Estimate = [bool]$script:SpaceCapped
        CapReason = [string]$script:SpaceCapReason
    }
}

function Show-SpaceReportText {
    Write-Title 'Space report (list only)'
    Write-Info 'Measuring folders and game installs. This can take a minute on a PC with lots of files...'
    $s = Get-SpaceReport
    Write-Host ''
    Write-Info 'Main folders:'
    foreach ($f in @($s.Folders)) { Write-Info ('  {0,10}  {1}{2}' -f (Format-Bytes $f.Bytes), $f.Label, $(if ($f.Protected) { '  [protected: ' + $f.Protected + ']' } else { '' })) }
    if (@($s.Biggest).Count -gt 0) {
        Write-Host ''
        Write-Info 'Biggest folders inside them:'
        foreach ($f in @($s.Biggest)) { Write-Info ('  {0,10}  {1}{2}' -f (Format-Bytes $f.Bytes), $f.Path, $(if ($f.Protected) { '  [protected: ' + $f.Protected + ']' } else { '' })) }
    }
    Write-Host ''
    if (@($s.Games).Count -eq 0) { Write-Info 'No game installs were found.' }
    else {
        Write-Info ('Game installs (' + @($s.Games).Count + ', ' + (Format-Bytes $s.GamesBytes) + ' total):')
        foreach ($g in @($s.Games)) { Write-Info ('  {0,10}  {1} ({2}){3}' -f (Format-Bytes $g.Bytes), $g.Name, $g.Launcher, $(if ($g.LastUsed) { ', ' + $g.LastUsedKind + ' ' + $g.LastUsed } else { '' })) }
    }
    Write-Host ''
    Write-Info $s.Note
}

# ---------------------------------------------------------------------
#  Hibernation (hiberfil.sys)
# ---------------------------------------------------------------------
function Get-HiberfilPath {
    $d = [string]$env:SystemDrive; if (-not $d) { $d = 'C:' }
    return ($d.TrimEnd('\') + '\hiberfil.sys')
}

function Get-HibernationInfo {
    $path = Get-HiberfilPath
    $bytes = [double]0; $exists = $false
    # hiberfil.sys is locked by Windows, so reading the file itself fails
    # without admin. Its size is read from the folder listing instead.
    try {
        $di = New-Object IO.DirectoryInfo((Split-Path -Parent $path))
        foreach ($fi in @($di.GetFiles((Split-Path -Leaf $path)))) { $bytes = [double]$fi.Length; $exists = $true }
    } catch { }
    if (-not $exists) {
        try { $fi = Get-ChildItem -LiteralPath (Split-Path -Parent $path) -Force -Filter (Split-Path -Leaf $path) -ErrorAction Stop | Select-Object -First 1; if ($fi) { $bytes = [double]$fi.Length; $exists = $true } } catch { }
    }
    $reg = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled'
    # HibernateEnabled is often missing (Windows default). Then the file decides.
    $on = $exists
    if ($null -ne $reg) { $on = ([int]$reg -ne 0) }
    if (-not $on) { $bytes = [double]0 }
    $note = ''
    if ($on -and $bytes -gt 0) { $note = 'Hibernation is on. hiberfil.sys uses ' + (Format-Bytes $bytes) + '. Turning it off frees that space but also turns off Fast Startup and the Hibernate option.' }
    elseif ($on) { $note = 'Hibernation is on.' }
    else { $note = 'Hibernation is off, so there is no hiberfil.sys taking space.' }
    return [pscustomobject]@{ Enabled = [bool]$on; HiberfilBytes = $bytes; Path = $path; Note = $note }
}

function Invoke-HibernateOff {
    param([switch]$SkipPrompt)
    Write-Title 'Optional: turn off hibernation'
    Write-Info 'Runs the built-in "powercfg /h off". Windows deletes hiberfil.sys straight away.'
    Write-Info 'This also turns off Fast Startup and the Hibernate option in the power menu. Undo turns hibernation back on (powercfg /h on).'
    $h = Get-HibernationInfo
    if (-not $h.Enabled) { Write-Good 'Hibernation is already off. Nothing to change.'; return }
    $admin = $false
    try { $admin = Test-IsAdmin } catch { }
    if (-not $admin) { Write-Warn 'Turning off hibernation needs administrator rights, so it was skipped.'; return }
    Write-Info ('hiberfil.sys is ' + (Format-Bytes $h.HiberfilBytes) + '.')
    if (-not $SkipPrompt) {
        if (-not (Read-YesNo 'Turn off hibernation?' $false)) { return }
    }
    if (-not (Assert-SafetyNet)) { return }
    $entry = [pscustomobject]@{ Type = 'Hibernate'; Label = 'Hibernation (turned back on with powercfg /h on)'; OriginalEnabled = $true; HiberfilBytes = [double]$h.HiberfilBytes }
    try { Add-UndoEntry $entry }
    catch { Write-Bad ('Could not save the undo record, so hibernation was left on. ' + $_.Exception.Message); return }
    $r = Invoke-PowerCfg @('/h', 'off')
    if ($r.ExitCode -ne 0) {
        Remove-UndoEntryById $entry.Id
        Write-Bad ('Windows would not turn off hibernation: ' + $r.Output)
        return
    }
    Add-FreedBytes 'Hibernation file' ([double]$h.HiberfilBytes)
    Add-Action 'Optional tweak' ('Turned off hibernation (hiberfil.sys, ' + (Format-Bytes $h.HiberfilBytes) + ')') 'Undo option in this toolkit, or run "powercfg /h on" as administrator'
    Write-Good ('Hibernation turned off. About ' + (Format-Bytes $h.HiberfilBytes) + ' freed.')
}

# ---------------------------------------------------------------------
#  Chrome on-device AI model (OptGuideOnDeviceModel)
#  Policy: GenAILocalFoundationalModelSettings (REG_DWORD)
#    0 = model downloads automatically (default), 1 = do not download it.
#  Docs: https://chromeenterprise.google/policies/#GenAILocalFoundationalModelSettings
# ---------------------------------------------------------------------
$global:TK.ChromeModelPolicyKey  = 'HKLM:\SOFTWARE\Policies\Google\Chrome'
$global:TK.ChromeModelPolicyName = 'GenAILocalFoundationalModelSettings'

function Get-ChromeModelPath {
    if (-not $env:LOCALAPPDATA) { return '' }
    return (Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data\OptGuideOnDeviceModel')
}

function Test-ChromeRunning {
    try { return (@(Get-Process -Name 'chrome' -ErrorAction SilentlyContinue).Count -gt 0) } catch { return $false }
}

function Get-ChromeModelInfo {
    $p = Get-ChromeModelPath
    $present = [bool]($p -and (Test-Path -LiteralPath $p))
    $bytes = [double]0
    if ($present) { $bytes = [double](Measure-FolderFast $p).Bytes }
    $pol = Get-RegValue $global:TK.ChromeModelPolicyKey $global:TK.ChromeModelPolicyName
    $blocked = ($null -ne $pol -and [int]$pol -eq 1)
    $note = ''
    if ($present) { $note = 'Chrome''s on-device AI model uses ' + (Format-Bytes $bytes) + '.' }
    else { $note = 'Chrome''s on-device AI model is not on this PC.' }
    if ($blocked) { $note += ' The Chrome policy that stops it downloading is already set.' }
    return [pscustomobject]@{ Present = $present; Path = $p; Bytes = $bytes; PolicyValue = $pol; PolicyBlocks = $blocked; Note = $note }
}

# True only for the exact model folder under this user's Chrome profile root.
function Test-IsChromeModelFolder([string]$Path) {
    $want = Get-ChromeModelPath
    if (-not $want -or -not $Path) { return $false }
    try { $full = [IO.Path]::GetFullPath($Path).TrimEnd('\') } catch { return $false }
    if ($full -ine $want.TrimEnd('\')) { return $false }
    if ((Split-Path -Leaf $full) -ne 'OptGuideOnDeviceModel') { return $false }
    if (Test-IsReparsePoint $full) { return $false }
    if (Test-IsProtectedPath $full) { return $false }
    return $true
}

function Invoke-ChromeModelCleanup {
    param([switch]$SkipPrompt)
    Write-Title 'Optional: remove Chrome''s on-device AI model'
    Write-Info 'Sets the official Chrome policy so the on-device AI model is not downloaded again, then deletes the model folder.'
    Write-Info 'Chrome stays installed. Logins, history and bookmarks are not touched.'
    $c = Get-ChromeModelInfo
    if (-not $c.Present -and $c.PolicyBlocks) { Write-Good 'The model is not on this PC and the policy is already set. Nothing to change.'; return }
    if (-not $c.Present) { Write-Info 'Chrome''s on-device AI model is not on this PC. Nothing to change.'; return }
    $admin = $false
    try { $admin = Test-IsAdmin } catch { }
    if (-not $admin) { Write-Warn 'Setting the Chrome policy needs administrator rights, so this was skipped.'; return }
    if (Test-ChromeRunning) { Write-Warn 'Chrome is open, so this was skipped. Close Chrome (also from the tray icon by the clock) and run it again.'; return }
    Write-Info ('Model folder: ' + (Format-Bytes $c.Bytes))
    if (-not $SkipPrompt) {
        if (-not (Read-YesNo 'Remove Chrome''s on-device AI model?' $false)) { return }
    }
    if (-not (Assert-SafetyNet)) { return }
    $key = $global:TK.ChromeModelPolicyKey; $name = $global:TK.ChromeModelPolicyName
    if (-not $c.PolicyBlocks) {
        $orig = Get-RegValue $key $name
        $entry = [pscustomobject]@{
            Type = 'ChromeModelPolicy'
            Label = 'Chrome on-device AI model policy (the deleted model folder itself cannot be put back)'
            Key = $key; ValueName = $name; OriginalValue = $orig; NewValue = 1
            FolderPath = $c.Path; FolderBytes = [double]$c.Bytes
        }
        try { Add-UndoEntry $entry }
        catch { Write-Bad ('Could not save the undo record, so nothing was changed. ' + $_.Exception.Message); return }
        try { Set-RegValue $key $name 1 'DWord' }
        catch { Remove-UndoEntryById $entry.Id; Write-Bad ('Could not set the Chrome policy, so nothing was deleted: ' + $_.Exception.Message); return }
        Add-Action 'Optional tweak' 'Set the Chrome policy so the on-device AI model is not downloaded' 'Undo option in this toolkit (removes or restores the policy)'
        Write-Good 'Chrome policy set: the on-device AI model will not download again.'
    }
    if (Test-ChromeRunning) { Write-Warn 'Chrome was opened again, so the model folder was not deleted. Close Chrome and run this again.'; return }
    if (-not (Test-IsChromeModelFolder $c.Path)) { Write-Warn ('Refusing to delete an unexpected folder: ' + $c.Path); return }
    $r = Remove-FolderContents $c.Path
    try { if (@(Get-ChildItem -LiteralPath $c.Path -Force -ErrorAction SilentlyContinue).Count -eq 0) { Remove-Item -LiteralPath $c.Path -Force -ErrorAction SilentlyContinue } } catch { }
    Add-FreedBytes 'Chrome AI model' ([double]$r.Freed)
    Add-Action 'Optional tweak' ('Deleted Chrome''s on-device AI model folder (' + (Format-Bytes $r.Freed) + ')') 'Cannot be put back. If the policy is undone, Chrome downloads the model again by itself.'
    $msg = 'Chrome AI model deleted: ' + (Format-Bytes $r.Freed) + ' freed.'
    if ($r.Skipped) { $msg += ' ' + $r.Skipped + ' files in use were skipped.' }
    Write-Good $msg
}

# ---------------------------------------------------------------------
#  Admin read notes (notes only, nothing is deleted)
# ---------------------------------------------------------------------
# Folders where graphics driver installers leave copies behind.
function Get-DriverLeftoverDefs {
    $d = @()
    if ($env:ProgramData)  { $d += @{ Vendor = 'NVIDIA'; Path = (Join-Path $env:ProgramData 'NVIDIA Corporation\Downloader') } }
    if ($env:ProgramData)  { $d += @{ Vendor = 'NVIDIA'; Path = (Join-Path $env:ProgramData 'NVIDIA Corporation\Installer2') } }
    if ($env:ProgramFiles) { $d += @{ Vendor = 'NVIDIA'; Path = (Join-Path $env:ProgramFiles 'NVIDIA Corporation\Installer2') } }
    if ($env:SystemDrive)  { $d += @{ Vendor = 'NVIDIA'; Path = ($env:SystemDrive.TrimEnd('\') + '\NVIDIA') } }
    if ($env:SystemDrive)  { $d += @{ Vendor = 'AMD'; Path = ($env:SystemDrive.TrimEnd('\') + '\AMD') } }
    return $d
}

# "2.5 GB (1%)" / "512 MB" / "1,5 GB" -> bytes, or $null.
function ConvertFrom-SizeText([string]$Text) {
    if ($Text -notmatch '([\d][\d.,]*)\s*(bytes|B|KB|MB|GB|TB)\b') { return $null }
    $n = $matches[1]; $u = $matches[2].ToUpper()
    if ($n -match ',' -and $n -notmatch '\.') { $n = $n -replace ',', '.' } else { $n = $n -replace ',', '' }
    $v = 0.0
    if (-not [double]::TryParse($n, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return $null }
    switch ($u) { 'KB' { $v *= 1KB } 'MB' { $v *= 1MB } 'GB' { $v *= 1GB } 'TB' { $v *= 1TB } }
    return [double]$v
}

# Parses "vssadmin list shadowstorage" (English wording). Returns one row per volume.
# 2.1.0: the caller only trusts it when the English shape is there (Test-VssTextRecognized).
function Test-VssTextRecognized([string[]]$Lines) {
    $t = (@($Lines) -join "`n")
    return ($t -match 'For volume:\s*\(' -or $t -match 'No items found that satisfy the query')
}
function ConvertFrom-VssShadowStorage([string[]]$Lines) {
    $rows = @(); $cur = $null
    foreach ($l in @($Lines)) {
        $t = [string]$l
        if ($t -match 'For volume:\s*\(([^)]*)\)') { if ($cur) { $rows += $cur }; $cur = [pscustomobject]@{ Volume = $matches[1]; UsedBytes = $null; AllocatedBytes = $null; MaxBytes = $null } ; continue }
        if (-not $cur) { continue }
        if ($t -match 'Used Shadow Copy Storage space:\s*(.+)$') { $cur.UsedBytes = ConvertFrom-SizeText $matches[1] }
        elseif ($t -match 'Allocated Shadow Copy Storage space:\s*(.+)$') { $cur.AllocatedBytes = ConvertFrom-SizeText $matches[1] }
        elseif ($t -match 'Maximum Shadow Copy Storage space:\s*(.+)$') { $cur.MaxBytes = ConvertFrom-SizeText $matches[1] }
    }
    if ($cur) { $rows += $cur }
    return $rows
}

function Get-ShadowStorage {
    # Locale-independent first (CIM), then the vssadmin text as a fallback.
    $rows = @()
    try {
        $vols = @{}
        foreach ($v in @(Get-CimInstance Win32_Volume -ErrorAction Stop)) { $vols[[string]$v.DeviceID] = [string]$v.DriveLetter }
        foreach ($s in @(Get-CimInstance Win32_ShadowStorage -ErrorAction Stop)) {
            $id = ''
            try { $id = [string]$s.Volume.DeviceID } catch { }
            if (-not $id -and [string]$s.Volume -match 'DeviceID="([^"]+)"') { $id = $matches[1] -replace '\\\\', '\' }
            $letter = $id; if ($vols.ContainsKey($id) -and $vols[$id]) { $letter = $vols[$id] }
            $rows += [pscustomobject]@{ Volume = $letter; UsedBytes = [double]$s.UsedSpace; AllocatedBytes = [double]$s.AllocatedSpace; MaxBytes = [double]$s.MaxSpace }
        }
        return $rows
    } catch { }
    try {
        $out = @(& vssadmin list shadowstorage 2>$null | ForEach-Object { [string]$_ })
    } catch { $out = @() }
    if (Test-VssTextRecognized $out) { return @(ConvertFrom-VssShadowStorage $out) }
    # Another Windows language (or no answer): not read, never "no restore point storage".
    throw ('Restore point storage: not read (' + $global:TK.NotReadLanguage + ').')
}

function Get-AdminSpaceNotes {
    $admin = $false
    try { $admin = Test-IsAdmin } catch { }
    if (-not $admin) {
        return [pscustomobject]@{
            Elevated = $false; Skipped = $true; Shadow = @(); DriverLeftovers = @(); Notes = @()
            Message = 'Skipped: checking restore-point (shadow copy) storage and graphics driver installer leftovers needs administrator rights. Run the toolkit as administrator to include them.'
        }
    }
    $limit = [double]$global:TK.SpaceNoteBytes
    $notes = @()
    $shadow = @()
    try { $shadow = @(Get-ShadowStorage) } catch { $notes += ([string]$_.Exception.Message) }
    foreach ($s in $shadow) {
        if ($null -ne $s.UsedBytes -and [double]$s.UsedBytes -ge $limit) {
            $max = ''; if ($null -ne $s.MaxBytes -and [double]$s.MaxBytes -gt 0) { $max = ' (limit ' + (Format-Bytes $s.MaxBytes) + ')' }
            $notes += ('Restore points (shadow copies) use ' + (Format-Bytes $s.UsedBytes) + ' on ' + $s.Volume + $max + '. This is Windows'' own System Restore storage. To change the limit: Control Panel > System > System Protection > Configure. Nothing was deleted.')
        }
    }
    $left = @()
    foreach ($d in @(Get-DriverLeftoverDefs)) {
        if (-not (Test-Path -LiteralPath $d.Path)) { continue }
        $m = Measure-FolderFast $d.Path
        $left += [pscustomobject]@{ Vendor = $d.Vendor; Path = $d.Path; Bytes = [double]$m.Bytes }
    }
    foreach ($g in @($left | Group-Object Vendor)) {
        $sum = [double](($g.Group | Measure-Object -Property Bytes -Sum).Sum)
        if ($sum -ge $limit) {
            $paths = (@($g.Group | Where-Object { $_.Bytes -gt 0 } | ForEach-Object { $_.Path + ' (' + (Format-Bytes $_.Bytes) + ')' }) -join '; ')
            $notes += ($g.Name + ' driver installer leftovers use ' + (Format-Bytes $sum) + ': ' + $paths + '. These are copies of old driver installers. Nothing was deleted; a clean driver install from the maker''s app can clear them.')
        }
    }
    $msg = 'Restore-point storage and driver installer leftovers are small.'
    if ($notes.Count -gt 0) { $msg = ((Format-Count $notes.Count 'large item') + ' noted.') }
    return [pscustomobject]@{ Elevated = $true; Skipped = $false; Shadow = $shadow; DriverLeftovers = $left; Notes = $notes; Message = $msg }
}

# Level for an optional space item: worth a look only when it is big AND the
# system drive is getting full (same 25 GB / 20% line as the Storage card).
function Get-OptionalSpaceLevel([double]$Bytes, $FreeBytes, $FreePct) {
    if ($Bytes -lt 1GB) { return 'Good' }
    if ($null -ne $FreeBytes -and ([double]$FreeBytes -lt 25GB -or ($null -ne $FreePct -and [double]$FreePct -lt 20))) { return 'Look' }
    return 'Good'
}


# ---------------------------------------------------------------------
#  3.4.0: Downloads and large personal folders, report-only.
#  Sizes only, with Open folder buttons. Never deletes or bulk-selects.
#  Reuses the existing space report when it already measured the folders.
# ---------------------------------------------------------------------
function Get-PersonalFolderRows($Space) {
    $want = @('Downloads', 'Desktop', 'Documents', 'Pictures', 'Videos', 'Music')
    try {
        if ($global:TK -and $null -ne $global:TK.PSObject.Properties['PersonalFolderLabels'] -and $global:TK.PersonalFolderLabels) {
            $want = @($global:TK.PersonalFolderLabels)
        }
    } catch { }
    $rows = @()
    if (-not $Space) { return $rows }
    $folders = @()
    if ($Space -is [hashtable] -and $Space.ContainsKey('Folders')) { $folders = @($Space.Folders) }
    elseif ($Space.PSObject -and $null -ne $Space.PSObject.Properties['Folders']) { $folders = @($Space.Folders) }
    foreach ($name in $want) {
        $hit = @($folders | Where-Object { $_ -and [string]$_.Label -eq $name }) | Select-Object -First 1
        if ($hit) { $rows += $hit }
    }
    return @($rows)
}

function New-PersonalFolderSample([string]$Kind = 'typical') {
    $row = {
        param($Label, $Path, $Bytes, $Est = $false)
        [pscustomobject]@{ Label = $Label; Path = $Path; Bytes = [double]$Bytes; Protected = 'personal files'; Estimate = [bool]$Est }
    }
    switch ($Kind) {
        'empty' {
            return [pscustomobject]@{ Folders = @(); Estimate = $false; Note = 'List only.' }
        }
        'notread' {
            return $null
        }
        'large' {
            return [pscustomobject]@{
                Folders = @(
                    (& $row 'Downloads' 'C:\Users\Sam\Downloads' 12.3GB $false),
                    (& $row 'Desktop' 'C:\Users\Sam\Desktop' 800MB $false),
                    (& $row 'Documents' 'C:\Users\Sam\Documents' 4.1GB $false),
                    (& $row 'Pictures' 'C:\Users\Sam\Pictures' 20GB $false),
                    (& $row 'Videos' 'C:\Users\Sam\Videos' 500MB $false),
                    (& $row 'Music' 'C:\Users\Sam\Music' 100MB $false)
                )
                Estimate = $false
                Note = 'List only. The toolkit never deletes or uninstalls anything in this list.'
            }
        }
        default {
            return [pscustomobject]@{
                Folders = @(
                    (& $row 'Downloads' 'C:\Users\Sam\Downloads' 2.1GB $false),
                    (& $row 'Desktop' 'C:\Users\Sam\Desktop' 120MB $false),
                    (& $row 'Documents' 'C:\Users\Sam\Documents' 800MB $false),
                    (& $row 'Pictures' 'C:\Users\Sam\Pictures' 3.2GB $true)
                )
                Estimate = $true
                Note = 'List only. The toolkit never deletes or uninstalls anything in this list.'
            }
        }
    }
}

function Get-PersonalFolderVerdict($Space) {
    $sub = 'These are your personal folders. This toolkit never deletes them, never bulk-selects them, and never uninstalls anything from this list. Open a folder to look around. Games, saves and wallpaper stay protected. Storage Sense only deletes files in Downloads if you turn that option on (see Storage Sense and Downloads).'
    $rows = @(Get-PersonalFolderRows $Space)
    if (-not $Space) {
        $t = 'Downloads and personal folder sizes were not read. Open the folder to look; this toolkit never deletes those files.'
        $btn = @()
        $dl = ''
        try { if (Get-Command Get-DownloadsFolder -ErrorAction SilentlyContinue) { $dl = [string](Get-DownloadsFolder) } } catch { }
        if ($dl) { $btn += @{ Text = 'Open Downloads'; Action = ('open:' + $dl); Kind = 'outline' } }
        return [pscustomobject]@{ Level = 'Unknown'; Lines = @($t); SimpleText = $t; ShareLines = @('Personal folders: not read.'); Buttons = $btn; Sub = $sub; NeedsAdmin = $false; Rows = @() }
    }
    if ($rows.Count -eq 0) {
        $t = 'Downloads and the usual personal folders were not measured on this check. This toolkit never deletes those files.'
        return [pscustomobject]@{ Level = 'Info'; Lines = @($t); SimpleText = $t; ShareLines = @('Personal folders: not measured.'); Buttons = @(); Sub = $sub; NeedsAdmin = $false; Rows = @() }
    }
    $lines = @()
    $share = @()
    $btns = @()
    foreach ($r in $rows) {
        $size = 'not read'
        if ($null -ne $r.Bytes) {
            try { $size = Format-Bytes ([double]$r.Bytes) } catch { $size = [string]$r.Bytes }
        }
        $est = ''
        if ($r.PSObject.Properties['Estimate'] -and [bool]$r.Estimate) { $est = ' (estimate)' }
        $lines += ($r.Label + ' is ' + $size + $est + '.')
        $share += ($r.Label + ': ' + $size + $est + '.')
        if ($r.Path) {
            $btns += @{ Text = ('Open ' + $r.Label); Action = ('open:' + [string]$r.Path); Kind = 'outline' }
        }
    }
    $lines += 'This toolkit never deletes these folders. Games, saves and wallpaper stay protected.'
    $dl = @($lines | Where-Object { $_ -like 'Downloads is *' } | Select-Object -First 1)
    $simple = ($lines -join ' ')
    if ($dl) { $simple = [string]$dl[0] + ' ' + (($lines | Where-Object { $_ -ne $dl[0] }) -join ' ') }
    return [pscustomobject]@{
        Level = 'Info'; Lines = $lines; SimpleText = $simple; ShareLines = $share
        Buttons = $btns; Sub = $sub; NeedsAdmin = $false; Rows = $rows
    }
}

function Get-PersonalFolderCard($Space) {
    $v = Get-PersonalFolderVerdict $Space
    return @{
        Title = 'Downloads and personal folders'
        Level = $v.Level
        Text = ($v.Lines -join ' ')
        SimpleText = $v.SimpleText
        ShareText = ($v.ShareLines -join ' ')
        Sub = $v.Sub
        Buttons = $v.Buttons
        NeedsAdmin = $false
    }
}

