# =====================================================================
#  Common.ps1 - shared helpers for the PC Tune-up Toolkit
#  (console output, yes/no prompts, JSON files, session folder,
#   change log, undo file, registry helpers, restore point gate)
#  Windows PowerShell 5.1 compatible. ASCII only on purpose.
# =====================================================================

$global:TK = @{
    Version     = '3.9.1'
    NotReadLanguage = 'Windows answered in a wording this toolkit does not read, so nothing is guessed'
    Root        = $null   # USB root (folder that holds Start.cmd)
    Reports     = $null   # <USB>\Reports
    Session     = $null   # <USB>\Reports\<PC>_<date> for the current job
    Log         = $null   # changes.log (human readable)
    UndoFile    = $null   # undo.json  (machine readable, used by Undo)
    ActionsFile = $null   # actions.json (list of everything done, for the report)
    Notes       = @()     # limits hit while measuring (no admin, missing data...)
}

# 2.7.0: folder-size and space-walk budgets so Check this PC stays usable
# on a slow or old PC. 0 in a caller means "no cap" (cleanup deletes).
$global:TK.FolderMaxFiles        = 200000
$global:TK.FolderMaxSecondsLite  = 8
$global:TK.FolderMaxSecondsFull  = 20
$global:TK.SpaceMaxSecondsLite   = 12
$global:TK.SpaceMaxSecondsFull   = 45
# 2.9.0: short caps for the safe-cleanup confirm preview (read-only).
$global:TK.PreviewMaxFiles       = 3000
$global:TK.PreviewMaxSeconds     = 3

# ---------------------------------------------------------------------
#  Protected lists (used by the startup list and every delete helper)
#  Built-in defaults are generic: they protect common game launchers,
#  game saves/worlds, wallpaper files, Edge WebView2, drivers and
#  runtimes on any Windows PC. A user can add more with never-touch.txt
#  or never-touch.json next to the app (see Initialize-NeverTouchLists).
# ---------------------------------------------------------------------
# Startup entries that are NEVER turned off: security / anti-cheat.
$global:TK.StartupProtected = 'SecurityHealth|Windows ?Defender|MsMpEng|WindowsDefender|avast|\bavg\b|norton|mcafee|bitdefender|kaspersky|\beset\b|malwarebytes|sophos|webroot|trend ?micro|sentinel|crowdstrike|avira|f-secure|zonealarm|comodo|vanguard|vgtray|easyanticheat|battleye|faceit'
# 3.8.0: the fixed list is security / anti-cheat (above) plus VPN / remote
# access (below). Game launchers and chat apps are no longer protected by
# default: on a customer PC they are offered, never ticked, with an "ask the
# owner first" note (StartupAskDefault). A PC owner keeps them protected by
# adding "startup only: <name>" (or "startup: <name>") lines to
# never-touch.txt.
$global:TK.StartupKeepDefault = 'tailscale'
$global:TK.StartupAskDefault = 'steam|epic ?games|epicgameslauncher|battle\.net|blizzard|riot|league ?of ?legends|leagueclient|teamfight ?tactics|\bea\b|eadesktop|\bea ?app\b|electronic ?arts|\borigin\b|ubisoft|uplay|minecraft|discord|gog ?galaxy|\bgog\b|galaxyclient|rockstar|\bxbox\b|bsglauncher'
$global:TK.StartupAsk = $global:TK.StartupAskDefault
$global:TK.StartupKeepUser = ''
$global:TK.StartupKeep = $global:TK.StartupKeepDefault

# Returns why a startup entry is protected, or '' if it may be turned off.
function Get-StartupProtection($Item) {
    $hay = [string]$Item.Name + ' ' + [string]$Item.Command
    if ($hay -match $global:TK.StartupProtected) { return 'security/anti-cheat' }
    if ($global:TK.StartupKeepUser -and ($hay -match $global:TK.StartupKeepUser)) { return 'never-touch list' }
    if ($global:TK.StartupKeep -and ($hay -match $global:TK.StartupKeep)) { return 'remote access/VPN' }
    if ([string]$Item.Kind -eq 'ScheduledTask') {
        $tp = [string]$Item.TaskPath
        if ($tp -match '(^|\\)Microsoft(\\|$)' ) { return 'Windows task' }
        # Tasks that run a program from the Windows folder are part of Windows (e.g. \Agent Activation Runtime\).
        if ([string]$Item.Command -match '^\s*"?(%windir%|%systemroot%|[A-Za-z]:\\Windows)\\') { return 'Windows task' }
    }
    return ''
}

# 3.8.0: why a startup entry that MAY be turned off should be asked about
# first. 'game' = game launcher or chat app; 'driver' = driver or sync
# helper; '' = nothing to ask. Never blocks and never ticks anything.
function Get-StartupAskKind($Item) {
    $hay = [string]$Item.Name + ' ' + [string]$Item.Command
    try { if ($global:TK.StartupAsk -and ($hay -match $global:TK.StartupAsk)) { return 'game' } } catch { }
    try { if ($global:TK.StartupCaution -and ($hay -match $global:TK.StartupCaution)) { return 'driver' } } catch { }
    return ''
}

# Friend-facing reason only. Never shows the never-touch file's own words.
function Get-StartupProtectionLabel([string]$Why) {
    if (-not $Why) { return '' }
    if ($Why -match 'security') { return 'security or anti-cheat' }
    if ($Why -match 'Windows task') { return 'Windows scheduled task' }
    if ($Why -match 'never-touch') { return 'on this PC''s never-touch list' }
    if ($Why -match 'remote access') { return 'remote access or VPN' }
    return 'game launcher, chat or remote access'
}

# Common raw startup names -> a name a friend will recognise. Unknown names are left as-is.
function Get-FriendlyStartupName($Item) {
    $n = [string]$Item.Name
    # Per-user scheduled tasks end in the user's SID (e.g. 'OneDrive Startup Task-S-1-5-21-...'). Drop it;
    # if the name is only a SID, use the task's folder name instead.
    $n = ($n -replace '[-_ ]?S-1-5-21(-\d+)+$', '').Trim()
    if (-not $n) {
        $folder = ([string]$Item.TaskPath).Trim('\') -split '\\' | Select-Object -Last 1
        if ($folder) { $n = $folder } else { $n = [string]$Item.Name }
    }
    if ($n -match '^GoogleChromeAutoLaunch') { return 'Chrome (background launch)' }
    if ($n -match '^MicrosoftEdgeAutoLaunch') { return 'Edge (background launch)' }
    $map = @{
        'EADM'                = 'EA App'
        'EADesktop'           = 'EA App'
        'EALauncher'          = 'EA App'
        'GalaxyClient'        = 'GOG Galaxy'
        'GogGalaxy'           = 'GOG Galaxy'
        'RiotClient'          = 'Riot Client'
        'RiotClientServices'  = 'Riot Client'
        'SecurityHealth'      = 'Windows Security'
        'EpicGamesLauncher'   = 'Epic Games Launcher'
        'com.squirrel.Teams'  = 'Microsoft Teams'
        'Steam'               = 'Steam'
        'Discord'             = 'Discord'
        'OneDrive'            = 'OneDrive'
        'Spotify'             = 'Spotify'
    }
    foreach ($k in @($map.Keys)) {
        if ($n -ieq $k) { return $map[$k] }
    }
    return $n
}

# Folders the cleanup helpers refuse to touch, even if a path list is wrong.
# Needs admin wording, shared by the uninstaller and old app data (1.7.0 b5).
$global:TK.NeedsAdminBadge = 'Needs admin'
$global:TK.NeedsAdminTag   = '  [needs admin]'
$global:TK.NeedsAdminHow   = 'Choose Restart as admin and say Yes to the Windows prompt.'
# Folders and path fragments the cleanup helpers refuse to touch, even if a path list is wrong.
# Generic defaults only: no machine-specific names or paths.
$global:TK.PathNeverTouchDefault = 'minecraft|wallpaper|\\steamapps(\\|$)|\\Steam(\\|$)|\\Epic Games(\\|$)|\\Riot Games(\\|$)|\\Battle\.net(\\|$)|\\Ubisoft(\\|$)|\\EA Games(\\|$)|\\Electronic Arts(\\|$)|\\Saved Games(\\|$)|\\GOG Galaxy(\\|$)|\\GOG.com(\\|$)|\\Origin(\\|$)|\\Rockstar Games(\\|$)|\\XboxGames(\\|$)|bsglauncher|battlestate|escape from tarkov|msedgewebview2|webview2|edgewebview|league of legends|leagueclient|teamfight tactics'
$global:TK.PathNeverTouch = $global:TK.PathNeverTouchDefault
$global:TK.NeverTouchFileNames = @('never-touch.txt', 'never-touch.json')
$global:TK.NeverTouchUserItems = @()
$global:TK.NeverTouchError = ''
$global:TK.LiveWallpaper = ''

function Get-NeverTouchFilePath {
    try {
        if ($global:TK.NeverTouchPath) {
            $forced = [string]$global:TK.NeverTouchPath
            if ($forced -and (Test-Path -LiteralPath $forced -PathType Leaf -ErrorAction SilentlyContinue)) { return $forced }
        }
    } catch { }
    $roots = New-Object System.Collections.ArrayList
    try { if ($global:TK.Root) { [void]$roots.Add([string]$global:TK.Root) } } catch { }
    try {
        if ($PSScriptRoot) {
            $libParent = Split-Path -Parent $PSScriptRoot
            $appRoot = Split-Path -Parent $libParent
            if ($appRoot) { [void]$roots.Add($appRoot) }
        }
    } catch { }
    foreach ($root in @($roots | Select-Object -Unique)) {
        if (-not $root) { continue }
        foreach ($n in @($global:TK.NeverTouchFileNames)) {
            $p = Join-Path $root $n
            if (Test-Path -LiteralPath $p -PathType Leaf -ErrorAction SilentlyContinue) { return $p }
        }
    }
    return ''
}

function ConvertTo-NeverTouchPattern([string]$Raw) {
    $s = ([string]$Raw).Trim().Trim('"').Trim("'")
    if (-not $s) { return '' }
    if ($s.StartsWith('#')) { return '' }
    if ($s.Length -lt 3) { return '' }
    if ($s -match '^[A-Za-z]:\\?$') { return '' }
    return $s
}

function Get-NeverTouchUserItems {
    $out = New-Object System.Collections.ArrayList
    $path = ''
    try { $path = Get-NeverTouchFilePath } catch { $path = '' }
    if (-not $path) { return @() }
    $text = ''
    try { $text = [IO.File]::ReadAllText($path, (New-Object Text.UTF8Encoding $false)) } catch {
        # 3.8.0: fail closed. A never-touch file that exists but cannot be read
        # blocks every change until it is fixed (see Get-NeverTouchProblem).
        $global:TK.NeverTouchError = ('The never-touch file could not be read (' + $path + '): ' + ((([string]$_.Exception.Message) -split "`r?`n")[0]))
        return @()
    }
    $leaf = [IO.Path]::GetFileName($path)
    if ($leaf -match '(?i)\.json$') {
        $obj = $null
        try { $obj = $text | ConvertFrom-Json -ErrorAction Stop } catch {
            $global:TK.NeverTouchError = ('The never-touch file is not valid JSON (' + $path + '): ' + ((([string]$_.Exception.Message) -split "`r?`n")[0]))
            return @()
        }
        if ($text.Trim() -and $null -eq $obj) {
            $global:TK.NeverTouchError = ('The never-touch file is not valid JSON (' + $path + ').')
            return @()
        }
        $pairs = @(@('paths', 'path'), @('path', 'path'), @('names', 'path'), @('startup', 'startup'), @('startupOnly', 'startuponly'))
        foreach ($pair in $pairs) {
            $key = $pair[0]; $kind = $pair[1]
            $vals = @()
            try {
                if ($obj.PSObject.Properties[$key]) { $vals = @($obj.$key) }
            } catch { }
            foreach ($v in $vals) {
                $pat = ConvertTo-NeverTouchPattern ([string]$v)
                if ($pat) { [void]$out.Add([pscustomobject]@{ Kind = $kind; Pattern = $pat; Source = $path }) }
            }
        }
        return @($out)
    }
    foreach ($line in @($text -split '\r?\n')) {
        $raw = [string]$line
        $kind = 'path'
        if ($raw -match '(?i)^\s*startup\s+only\s*:\s*(.+)$') { $kind = 'startuponly'; $raw = $Matches[1] }
        elseif ($raw -match '(?i)^\s*startup\s*:\s*(.+)$') { $kind = 'startup'; $raw = $Matches[1] }
        elseif ($raw -match '(?i)^\s*path\s*:\s*(.+)$') { $kind = 'path'; $raw = $Matches[1] }
        elseif ($raw -match '(?i)^\s*name\s*:\s*(.+)$') { $kind = 'path'; $raw = $Matches[1] }
        $pat = ConvertTo-NeverTouchPattern $raw
        if ($pat) { [void]$out.Add([pscustomobject]@{ Kind = $kind; Pattern = $pat; Source = $path }) }
    }
    return @($out)
}

# 3.8.0: '' when the never-touch file is fine (or there is none), else a
# plain message. While it is set, every change is blocked (fail closed);
# checks, reports and Undo still work.
function Get-NeverTouchProblem {
    try { return [string]$global:TK.NeverTouchError } catch { return '' }
}

function Get-NeverTouchBlockedText {
    $p = Get-NeverTouchProblem
    if (-not $p) { return '' }
    return ($p + ' To keep protected items safe, this toolkit will not change anything until the file is fixed or removed. Checks and Undo still work.')
}

# 3.8.0: the live desktop wallpaper file (HKCU\Control Panel\Desktop
# WallPaper), or ''. Read-only; used to protect the exact file by path.
function Get-LiveWallpaperPath {
    $wp = ''
    try { $wp = [string](Get-ItemProperty -LiteralPath 'HKCU:\Control Panel\Desktop' -Name WallPaper -ErrorAction Stop).WallPaper } catch { $wp = '' }
    $wp = ([string]$wp).Trim()
    if (-not $wp -or $wp.Length -lt 4) { return '' }
    if ($wp -notmatch '^[A-Za-z]:\\|^\\\\') { return '' }
    return $wp
}

function Initialize-NeverTouchLists {
    $pathParts = New-Object System.Collections.ArrayList
    $startParts = New-Object System.Collections.ArrayList
    $userStart = New-Object System.Collections.ArrayList
    $global:TK.NeverTouchError = ''
    if ($global:TK.PathNeverTouchDefault) { [void]$pathParts.Add([string]$global:TK.PathNeverTouchDefault) }
    if ($global:TK.StartupKeepDefault) { [void]$startParts.Add([string]$global:TK.StartupKeepDefault) }
    $wp = ''
    try { $wp = Get-LiveWallpaperPath } catch { $wp = '' }
    $global:TK.LiveWallpaper = $wp
    if ($wp) { [void]$pathParts.Add([regex]::Escape($wp)) }
    $items = @()
    try { $items = @(Get-NeverTouchUserItems) } catch { $items = @() }
    $global:TK.NeverTouchUserItems = @($items)
    foreach ($it in $items) {
        if (-not $it -or -not $it.Pattern) { continue }
        $esc = [regex]::Escape([string]$it.Pattern)
        if (-not $esc) { continue }
        # 3.8.0: "startup only:" keeps an app on at startup and nothing else
        # (no file or uninstall protection), so a short name like "steam"
        # cannot over-match other apps' folders or package names.
        if ([string]$it.Kind -eq 'startuponly') { [void]$startParts.Add($esc); [void]$userStart.Add($esc); continue }
        [void]$pathParts.Add($esc)
        if ([string]$it.Kind -eq 'startup') { [void]$startParts.Add($esc); [void]$userStart.Add($esc) }
    }
    $global:TK.PathNeverTouch = (@($pathParts) -join '|')
    $global:TK.StartupKeep = (@($startParts) -join '|')
    $global:TK.StartupKeepUser = (@($userStart) -join '|')
    return $true
}

# 3.8.0: plain-English list for "Protected on this PC" (window and text
# menu). Built-in groups first, then this PC's wallpaper and never-touch
# lines. Read-only.
function Get-ProtectedOnThisPcLines {
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('Always protected by this toolkit:')
    [void]$lines.Add('- Your personal files: Desktop, Documents, Pictures, Music, Videos, Downloads')
    [void]$lines.Add('- Security and anti-cheat software (never turned off at startup or uninstalled)')
    [void]$lines.Add('- VPN / remote access at startup (Tailscale)')
    [void]$lines.Add('- Game launchers (Steam, Epic, Riot, Battle.net, EA, Ubisoft, GOG, Rockstar, Xbox, BSG launcher) and League / TFT: never uninstalled')
    [void]$lines.Add('- Game folders: never cleaned. Other games can be uninstalled only if you tick them.')
    [void]$lines.Add('- Game saves and worlds (Minecraft, Saved Games, saves and worlds folders)')
    [void]$lines.Add('- Microsoft Edge WebView2, Edge, drivers and shared runtimes (Visual C++, .NET, Java, DirectX, Python)')
    [void]$lines.Add('- Wallpaper files and Windows theme folders')
    $wp = ''
    try { $wp = [string]$global:TK.LiveWallpaper } catch { }
    if ($wp) { [void]$lines.Add('- This PC''s current wallpaper: ' + $wp) }
    [void]$lines.Add('')
    [void]$lines.Add('Game launchers and chat apps at startup: offered but never ticked, with an "ask the owner first" note. Add "startup only: <name>" to never-touch.txt to keep one on.')
    [void]$lines.Add('')
    $p = Get-NeverTouchProblem
    $src = ''
    try { $src = Get-NeverTouchFilePath } catch { }
    if ($p) {
        [void]$lines.Add('Never-touch file: PROBLEM - ' + $p)
        [void]$lines.Add('Nothing will be changed until it is fixed.')
    } elseif (@($global:TK.NeverTouchUserItems).Count -gt 0) {
        [void]$lines.Add('Also protected on this PC (from ' + $src + '):')
        foreach ($it in @($global:TK.NeverTouchUserItems)) {
            if (-not $it) { continue }
            $k = $(if ([string]$it.Kind -eq 'startup') { 'startup, files and apps' } elseif ([string]$it.Kind -eq 'startuponly') { 'kept on at startup only' } else { 'files and apps' })
            [void]$lines.Add('- ' + [string]$it.Pattern + ' (' + $k + ')')
        }
    } else {
        [void]$lines.Add('No extra never-touch lines on this PC.')
    }
    return @($lines)
}

# Apply built-in defaults now; Initialize-Toolkit reloads when the app root is known.
[void](Initialize-NeverTouchLists)

# ---------------------------------------------------------------------
#  Console output
# ---------------------------------------------------------------------
function Write-Title([string]$Text) {
    Write-Host ''
    Write-Host ('=' * 64) -ForegroundColor Cyan
    Write-Host (' ' + $Text) -ForegroundColor Cyan
    Write-Host ('=' * 64) -ForegroundColor Cyan
}
function Write-Info([string]$Text) { Write-Host ('  ' + $Text) }
function Write-Good([string]$Text) { Write-Host ('  [OK] ' + $Text) -ForegroundColor Green }
function Write-Warn([string]$Text) { Write-Host ('  [!]  ' + $Text) -ForegroundColor Yellow }
function Write-Bad([string]$Text)  { Write-Host ('  [X]  ' + $Text) -ForegroundColor Red }

function Read-YesNo {
    param([string]$Question, [bool]$Default = $false)
    $suffix = '[y/N]'
    if ($Default) { $suffix = '[Y/n]' }
    while ($true) {
        $a = Read-Host ('  ' + $Question + ' ' + $suffix)
        if ([string]::IsNullOrWhiteSpace($a)) { return $Default }
        $a = $a.Trim().ToLower()
        if ($a -eq 'y' -or $a -eq 'yes') { return $true }
        if ($a -eq 'n' -or $a -eq 'no')  { return $false }
        Write-Warn 'Please type y or n.'
    }
}

function Wait-Key {
    Write-Host ''
    [void](Read-Host '  Press Enter to go back to the menu')
}

# Parses "1,3, 5-7" into a sorted list of unique ints.
function ConvertFrom-NumberList([string]$Text) {
    $out = @()
    if ([string]::IsNullOrWhiteSpace($Text)) { return $out }
    foreach ($part in ($Text -split '[,; ]+')) {
        if ($part -match '^\s*(\d+)\s*-\s*(\d+)\s*$') {
            $a = [int]$matches[1]; $b = [int]$matches[2]
            if ($a -le $b) { $out += ($a..$b) }
        } elseif ($part -match '^\s*(\d+)\s*$') {
            $out += [int]$matches[1]
        }
    }
    return @($out | Sort-Object -Unique)
}

# ---------------------------------------------------------------------
#  Formatting
# ---------------------------------------------------------------------
function Format-Bytes([double]$Bytes) {
    if ($Bytes -lt 0) { return ('-' + (Format-Bytes (-$Bytes))) }
    if ($Bytes -ge 1TB) { return ('{0:N2} TB' -f ($Bytes / 1TB)) }
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N0} KB' -f ($Bytes / 1KB)) }
    return ('{0:N0} bytes' -f $Bytes)
}

function ConvertTo-HtmlText($Value) {
    if ($null -eq $Value) { return '' }
    return [System.Net.WebUtility]::HtmlEncode([string]$Value)
}

function ConvertTo-Hex([byte[]]$Bytes) {
    if ($null -eq $Bytes) { return $null }
    return (($Bytes | ForEach-Object { $_.ToString('X2') }) -join '')
}
function ConvertFrom-Hex([string]$Hex) {
    if ([string]::IsNullOrEmpty($Hex)) { return $null }
    $bytes = New-Object byte[] ($Hex.Length / 2)
    for ($i = 0; $i -lt $bytes.Length; $i++) { $bytes[$i] = [Convert]::ToByte($Hex.Substring($i * 2, 2), 16) }
    return ,$bytes
}

# ---------------------------------------------------------------------
#  JSON files
# ---------------------------------------------------------------------
# Writes UTF-8 with a BOM, same as Out-File -Encoding utf8 in Windows PowerShell 5.1.
# Writes a complete temp file first, then replaces the destination. On file systems
# that cannot do File.Replace (some USB sticks), the existing file is copied to
# a stable .bak first, then the new file is copied, verified, and the .bak is
# removed only after success. Read-Json can recover from a leftover .bak.
function Test-JsonFile([string]$P) {
    if (-not $P -or -not (Test-Path -LiteralPath $P)) { return $false }
    try {
        $raw = Get-Content -LiteralPath $P -Raw -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace($raw)) { return $false }
        $null = $raw | ConvertFrom-Json
        return $true
    } catch { return $false }
}

function Save-Json($Object, [string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { throw 'Save-Json: path is empty.' }
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null
    }
    $leaf = Split-Path -Leaf $Path
    $id = [guid]::NewGuid().ToString('N')
    if ($dir) {
        $tmp = Join-Path $dir ($leaf + '.' + $id + '.tmp')
        $cleanRoot = $dir
    } else {
        $tmp = $leaf + '.' + $id + '.tmp'
        $cleanRoot = (Get-Location).Path
    }
    $bak = $Path + '.bak'
    # Remove leftover .tmp from an earlier interrupted write. Do not delete .bak
    # here: it may be the only good copy if a previous write was cut off.
    Get-ChildItem -LiteralPath $cleanRoot -Force -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like ($leaf + '.*.tmp') } |
        ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }

    $json = ConvertTo-Json -InputObject $Object -Depth 8
    $utf8 = New-Object System.Text.UTF8Encoding $true
    [IO.File]::WriteAllText($tmp, $json, $utf8)
    $ok = $false
    try {
        if (Test-Path -LiteralPath $Path) {
            $replaced = $false
            try {
                [IO.File]::Replace($tmp, $Path, $bak)
                $replaced = $true
                if (-not (Test-JsonFile $Path)) { throw 'Save-Json: the new file was not readable after replace.' }
            } catch {
                if ($replaced) {
                    if (Test-Path -LiteralPath $bak) { [IO.File]::Copy($bak, $Path, $true) }
                    throw
                }
                # USB / FAT32: File.Replace is not supported.
                # Only refresh .bak from a file that parses successfully.
                # If the main file is damaged and the .bak is already good, leave the .bak alone.
                $pathGood = Test-JsonFile $Path
                $bakGood  = Test-JsonFile $bak
                if ($pathGood) {
                    [IO.File]::Copy($Path, $bak, $true)
                    if (-not (Test-JsonFile $bak)) { throw 'Save-Json: could not keep a readable backup of the existing file.' }
                } elseif (-not $bakGood) {
                    throw 'Save-Json: the existing file is damaged and there is no readable backup.'
                }
                # else: main file is damaged, .bak is good - do not overwrite the .bak.
                try {
                    [IO.File]::Copy($tmp, $Path, $true)
                    if (-not (Test-JsonFile $Path)) { throw 'Save-Json: the new file was not readable after copy.' }
                } catch {
                    if (Test-Path -LiteralPath $bak) { [IO.File]::Copy($bak, $Path, $true) }
                    throw
                }
            }
        } else {
            [IO.File]::Move($tmp, $Path)
            if (-not (Test-JsonFile $Path)) { throw 'Save-Json: the new file was not readable after save.' }
        }
        $ok = $true
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
        if ($ok -and (Test-Path -LiteralPath $bak)) {
            Remove-Item -LiteralPath $bak -Force -ErrorAction SilentlyContinue
        }
    }
}
# Returns the parsed object, or nothing if the file is missing/empty.
# Callers that expect a list should wrap the call in @( ).
# If the main file is missing or damaged, a leftover .bak is tried (and, if
# it is good, copied back over the main file). A damaged file with no
# readable backup throws a clear error (does not look like an empty list).
function Read-Json([string]$Path) {
    if (-not $Path) { return }
    $tryPaths = @()
    if (Test-Path -LiteralPath $Path) { $tryPaths += $Path }
    $bak = $Path + '.bak'
    if (Test-Path -LiteralPath $bak) { $tryPaths += $bak }
    $lastErr = $null
    foreach ($p in $tryPaths) {
        try {
            $raw = Get-Content -LiteralPath $p -Raw -ErrorAction Stop
            if ([string]::IsNullOrWhiteSpace($raw)) { continue }
            $obj = $raw | ConvertFrom-Json
            if ($p -eq $bak -and $Path -ne $bak) {
                try {
                    if (-not (Test-JsonFile $Path)) {
                        [IO.File]::Copy($bak, $Path, $true)
                        if (Test-JsonFile $Path) {
                            Remove-Item -LiteralPath $bak -Force -ErrorAction SilentlyContinue
                        }
                    }
                } catch { }
            }
            return $obj
        } catch {
            $lastErr = $_.Exception.Message
        }
    }
    if ($lastErr) { throw ('Could not read ' + $Path + ' (the file may be damaged): ' + $lastErr) }
    return
}

# ---------------------------------------------------------------------
#  Admin / environment
# ---------------------------------------------------------------------
# "1 app" / "3 apps". $Many defaults to $One + 's'.
function Format-Count([int]$N, [string]$One, [string]$Many = '') {
    if (-not $Many) { $Many = $One + 's' }
    if ($N -eq 1) { return ('1 ' + $One) }
    return ([string]$N + ' ' + $Many)
}
# Picks the singular or plural word for a count ("is"/"are", "was"/"were").
function Select-Plural([int]$N, [string]$One, [string]$Many) { if ($N -eq 1) { return $One }; return $Many }
# 'SSD: C:' / 'SSDs: C:, E:'. No full stop after a drive letter, so no 'C:.'
function Format-DriveList([string]$One, [string]$Many, $Drives) { $d = @($Drives | Where-Object { $_ }); return ((Select-Plural $d.Count $One $Many) + ': ' + ($d -join ', ')) }
# Adds a full stop unless the text already ends with one (or ?, !, or a drive-letter colon).
function Complete-Sentence([string]$Text) { $t = $Text.TrimEnd(); if ($t -match '[\.!?:]$') { return $t }; return ($t + '.') }

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p  = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Initialize-Toolkit([string]$ToolkitDir) {
    $global:TK.Root    = Split-Path -Parent $ToolkitDir
    $global:TK.Reports = Join-Path $global:TK.Root 'Reports'
    if (-not (Test-Path -LiteralPath $global:TK.Reports)) {
        try { New-Item -ItemType Directory -Path $global:TK.Reports -Force -ErrorAction Stop | Out-Null } catch { }
    }
    try { [void](Initialize-NeverTouchLists) } catch { }
    Restore-WindowsUpdateIfPaused
}

# If a previous cleanup was force-closed while Windows Update was paused,
# start the service again and clear the leftover flags for this PC.
function Restore-WindowsUpdateIfPaused {
    if (-not $global:TK.Reports -or -not (Test-Path -LiteralPath $global:TK.Reports)) { return }
    $flags = @()
    foreach ($d in @(Get-SessionDirs)) {
        $p = Join-Path $d.FullName 'wuauserv-restart.flag'
        if (Test-Path -LiteralPath $p) { $flags += $p }
    }
    if ($global:TK.Session) {
        $p = Join-Path $global:TK.Session 'wuauserv-restart.flag'
        if ((Test-Path -LiteralPath $p) -and ($flags -notcontains $p)) { $flags += $p }
    }
    if ($flags.Count -eq 0) { return }
    $started = $false
    try {
        $svc = Get-Service -Name 'wuauserv' -ErrorAction Stop
        if ($svc.Status -ne 'Running') {
            Start-Service -Name 'wuauserv' -ErrorAction Stop
            $started = $true
        }
        foreach ($f in $flags) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
        if ($started) { Write-Good 'Windows Update service was still paused from an interrupted cleanup; it has been started again.' }
    } catch {
        Write-Warn ('Windows Update was left paused by an interrupted cleanup, and could not be started: ' + $_.Exception.Message)
    }
}

# ---------------------------------------------------------------------
#  Session (= one customer job on one PC)
# ---------------------------------------------------------------------
function Get-SessionDirs {
    # Exact "<PCNAME>_yyyy-MM-dd_HHmm" (optional -N suffix if two jobs share a minute)
    # so a PC called "PC" never picks up "PC2_..." folders.
    $rx = '^' + [regex]::Escape($env:COMPUTERNAME) + '_\d{4}-\d{2}-\d{2}_\d{4}(-\d+)?$'
    return @(Get-ChildItem -LiteralPath $global:TK.Reports -Directory -ErrorAction SilentlyContinue |
             Where-Object { $_.Name -match $rx } | Sort-Object Name -Descending)
}

function Set-Session([string]$Dir) {
    $global:TK.Session     = $Dir
    $global:TK.Log         = Join-Path $Dir 'changes.log'
    $global:TK.UndoFile    = Join-Path $Dir 'undo.json'
    $global:TK.ActionsFile = Join-Path $Dir 'actions.json'
}

function New-SessionFolderPath {
    $base = '{0}_{1}' -f $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM-dd_HHmm')
    $dir = Join-Path $global:TK.Reports $base
    if (-not (Test-Path -LiteralPath $dir)) { return $dir }
    $n = 2
    while (Test-Path -LiteralPath (Join-Path $global:TK.Reports ($base + '-' + $n))) { $n++ }
    return (Join-Path $global:TK.Reports ($base + '-' + $n))
}

function Open-Session {
    # Never auto-resume. If an unfinished job on this PC and this toolkit
    # version exists, ask; default is No. A mismatch starts a fresh folder
    # and prints a plain-English note.
    if (Get-Command Find-UnfinishedJob -ErrorAction SilentlyContinue) {
        $cand = Find-UnfinishedJob $global:TK.Reports $env:COMPUTERNAME $global:TK.Version
        if ($cand -and $cand.Kind -eq 'match') {
            Write-Info ('A cleanup on this PC did not finish: ' + $cand.Name)
            if (Read-YesNo 'Continue the unfinished cleanup? (n = start a fresh job)' $false) {
                Set-Session $cand.Dir
                $st = Convert-InterruptedJobSteps $cand.State
                Save-JobState $st $cand.Dir
                Write-JobLog 'User chose to continue the unfinished cleanup.'
                return
            }
        } elseif ($cand -and $cand.Kind -ne 'match') {
            Write-Info $cand.Note
        }
    }
    $dir = New-SessionFolderPath
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Set-Session $dir
    Write-JobLog ('Job started on ' + $env:COMPUTERNAME + ' by ' + $env:USERNAME + ' (toolkit ' + $global:TK.Version + ')')
}

# ---------------------------------------------------------------------
#  Change log, action list and undo file
# ---------------------------------------------------------------------
function Write-JobLog([string]$Message) {
    if (-not $global:TK.Log) { return }
    $msg = $Message
    if (Get-Command Protect-LogText -ErrorAction SilentlyContinue) { $msg = Protect-LogText $Message }
    elseif (Get-Command Protect-BitLockerSecretText -ErrorAction SilentlyContinue) { $msg = Protect-BitLockerSecretText $Message }
    $line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg
    try {
        $utf8 = New-Object System.Text.UTF8Encoding $false
        $bytes = $utf8.GetBytes($line + [Environment]::NewLine)
        $fs = New-Object IO.FileStream($global:TK.Log, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::Read)
        try {
            $fs.Write($bytes, 0, $bytes.Length)
            $fs.Flush($true)
        } finally { $fs.Dispose() }
    } catch {
        try { [IO.File]::AppendAllText($global:TK.Log, $line + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding $false)) } catch { }
    }
}

function Write-UnexpectedError([string]$Where, $Err) {
    $m = ''
    if ($null -ne $Err) {
        if ($Err.PSObject -and $Err.PSObject.Properties['Exception']) { $m = [string]$Err.Exception.Message }
        else { $m = [string]$Err }
    }
    $m = (($m -split "`r?`n")[0])
    Write-JobLog ('Unexpected error in ' + $Where + ': ' + $m)
}

# Records one completed change: what was done and how to undo it.
function Add-Action([string]$Category, [string]$What, [string]$HowToUndo) {
    $list = @(Read-Json $global:TK.ActionsFile)
    $list += [pscustomobject]@{
        Time      = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        Category  = $Category
        What      = $What
        HowToUndo = $HowToUndo
    }
    Save-Json $list $global:TK.ActionsFile
    Write-JobLog ('[' + $Category + '] ' + $What + '  | UNDO: ' + $HowToUndo)
}

function Get-Actions { return @(Read-Json $global:TK.ActionsFile) }

# Adds one machine-readable undo record (startup value, power plan, registry dword).
# The file is saved and checked before this returns, so callers can change the PC after.
function Add-UndoEntry($Entry) {
    if (-not $global:TK.UndoFile) { throw 'No undo file is set, so nothing was changed.' }
    $list = @(Read-Json $global:TK.UndoFile)
    $Entry | Add-Member -NotePropertyName Id       -NotePropertyValue ([guid]::NewGuid().ToString()) -Force
    $Entry | Add-Member -NotePropertyName Time     -NotePropertyValue (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') -Force
    $Entry | Add-Member -NotePropertyName Reverted -NotePropertyValue $false -Force
    $Entry | Add-Member -NotePropertyName User     -NotePropertyValue $env:USERNAME -Force
    $list += $Entry
    Save-Json $list $global:TK.UndoFile
    $check = @(Read-Json $global:TK.UndoFile)
    $found = @($check | Where-Object { $_.Id -eq $Entry.Id })
    if ($found.Count -lt 1) { throw 'The undo record was not saved correctly. Nothing was changed.' }
}

# Drops an undo record that was saved before a change which then failed to apply.
function Remove-UndoEntryById([string]$Id) {
    if (-not $Id -or -not $global:TK.UndoFile -or -not (Test-Path -LiteralPath $global:TK.UndoFile)) { return }
    try {
        $list = @(Read-Json $global:TK.UndoFile | Where-Object { $_.Id -ne $Id })
        Save-Json $list $global:TK.UndoFile
    } catch { }
}

# ---------------------------------------------------------------------
#  Registry helpers (.NET, always the 64-bit view on 64-bit Windows)
#  Paths look like 'HKCU:\Software\...' or 'HKLM:\SOFTWARE\...'
# ---------------------------------------------------------------------
function Get-RegBaseKey([string]$PsPath, [ref]$SubPath) {
    $view = [Microsoft.Win32.RegistryView]::Default
    if ([Environment]::Is64BitOperatingSystem) { $view = [Microsoft.Win32.RegistryView]::Registry64 }
    if ($PsPath -match '^HKCU:\\(.*)$') {
        $SubPath.Value = $matches[1]
        return [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::CurrentUser, $view)
    }
    if ($PsPath -match '^HKLM:\\(.*)$') {
        $SubPath.Value = $matches[1]
        return [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, $view)
    }
    throw ('Unsupported registry path: ' + $PsPath)
}

function Get-RegValue([string]$PsPath, [string]$Name) {
    $sub = ''
    try {
        $base = Get-RegBaseKey $PsPath ([ref]$sub)
        $key = $base.OpenSubKey($sub, $false)
        if ($null -eq $key) { return $null }
        $v = $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $key.Close()
        return $v
    } catch { return $null }
}

function Get-RegValueNames([string]$PsPath) {
    $sub = ''
    try {
        $base = Get-RegBaseKey $PsPath ([ref]$sub)
        $key = $base.OpenSubKey($sub, $false)
        if ($null -eq $key) { return @() }
        $names = $key.GetValueNames()
        $key.Close()
        return @($names)
    } catch { return @() }
}

# Names of the subkeys under a key ('HKLM:\SOFTWARE\...'). Empty list if missing.
function Get-RegSubKeyNames([string]$PsPath) {
    $sub = ''
    try {
        $base = Get-RegBaseKey $PsPath ([ref]$sub)
        $key = $base.OpenSubKey($sub, $false)
        if ($null -eq $key) { return @() }
        $names = $key.GetSubKeyNames()
        $key.Close()
        return @($names)
    } catch { return @() }
}

# Runs the built-in powercfg.exe. Returns ExitCode and Output (one string).
# Kept in one place so tests can stand in for it.
function Invoke-PowerCfg([string[]]$Arguments) {
    $out = @()
    $code = 1
    try {
        $out = @(& powercfg @Arguments 2>&1 | ForEach-Object { [string]$_ })
        $code = $LASTEXITCODE
        if ($null -eq $code) { $code = 0 }
    } catch { $out += $_.Exception.Message; $code = 1 }
    return [pscustomobject]@{ ExitCode = [int]$code; Output = ($out -join [Environment]::NewLine) }
}

# Kind: 'DWord', 'Binary' or 'String'. Creates the key if needed.
function Set-RegValue([string]$PsPath, [string]$Name, $Value, [string]$Kind) {
    $sub = ''
    $base = Get-RegBaseKey $PsPath ([ref]$sub)
    $key = $base.CreateSubKey($sub)
    if ($Kind -eq 'Binary') {
        $key.SetValue($Name, [byte[]]$Value, [Microsoft.Win32.RegistryValueKind]::Binary)
    } elseif ($Kind -eq 'String') {
        $key.SetValue($Name, [string]$Value, [Microsoft.Win32.RegistryValueKind]::String)
    } else {
        $key.SetValue($Name, [int]$Value, [Microsoft.Win32.RegistryValueKind]::DWord)
    }
    $key.Close()
}

function Remove-RegValue([string]$PsPath, [string]$Name) {
    $sub = ''
    $base = Get-RegBaseKey $PsPath ([ref]$sub)
    $key = $base.OpenSubKey($sub, $true)
    if ($null -eq $key) { return }
    $key.DeleteValue($Name, $false)
    $key.Close()
}

# True if a registry key exists ('HKCU:\Software\...').
function Test-RegKeyExists([string]$PsPath) {
    $sub = ''
    try {
        $base = Get-RegBaseKey $PsPath ([ref]$sub)
        $key = $base.OpenSubKey($sub, $false)
        if ($null -eq $key) { return $false }
        $key.Close()
        return $true
    } catch { return $false }
}

# Deletes a whole registry key and everything under it. Callers export it first.
function Remove-RegKeyTree([string]$PsPath) {
    $sub = ''
    $base = Get-RegBaseKey $PsPath ([ref]$sub)
    if (-not $sub -or $sub.Split('\').Count -lt 2) { throw ('Refusing to delete a top-level registry key: ' + $PsPath) }
    $base.DeleteSubKeyTree($sub, $false)
}

# 'HKCU:\Software\X' -> 'HKCU\Software\X' (the form reg.exe understands).
function ConvertTo-RegExePath([string]$PsPath) {
    return (($PsPath -replace '^HKEY_LOCAL_MACHINE\\', 'HKLM\' -replace '^HKEY_CURRENT_USER\\', 'HKCU\') -replace '^(HKLM|HKCU|HKCR|HKU):\\?', '$1\')
}

# Runs the built-in reg.exe (export / import). Returns ExitCode and Output.
# Kept in one place so tests can stand in for it.
function Invoke-RegExe([string[]]$Arguments) {
    $out = @()
    $code = 1
    try {
        $out = @(& reg.exe @Arguments 2>&1 | ForEach-Object { [string]$_ })
        $code = $LASTEXITCODE
        if ($null -eq $code) { $code = 0 }
    } catch { $out += $_.Exception.Message; $code = 1 }
    return [pscustomobject]@{ ExitCode = [int]$code; Output = ($out -join [Environment]::NewLine) }
}

# Records the original DWORD in the undo file FIRST, then sets the new value.
# If the undo record cannot be saved, the registry is left alone.
function Set-RegDwordWithUndo([string]$PsPath, [string]$Name, [int]$Value, [string]$Label) {
    $orig = Get-RegValue $PsPath $Name
    $origText = 'not set'
    if ($null -ne $orig) { $origText = [string]$orig }
    $entry = [pscustomobject]@{
        Type          = 'RegistryDword'
        Label         = $Label
        Key           = $PsPath
        ValueName     = $Name
        OriginalValue = $orig
        NewValue      = $Value
    }
    try {
        Add-UndoEntry $entry
    } catch {
        throw ('Could not save the undo record, so "' + $Label + '" was left as is. ' + $_.Exception.Message)
    }
    try {
        Set-RegValue $PsPath $Name $Value 'DWord'
    } catch {
        Remove-UndoEntryById $entry.Id
        throw
    }
    return $origText
}

# ---------------------------------------------------------------------
#  Safe deletion helpers (caches and leftovers only)
# ---------------------------------------------------------------------
# True if a path is a junction, directory symlink, or other reparse point.
# Windows PowerShell 5.1 compatible (does not use .Target).
function Test-IsReparsePoint([string]$Path) {
    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        return [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
    } catch { return $false }
}

# True if a folder must never be cleaned: personal folders, wallpapers,
# game/launcher folders, Minecraft worlds, never-touch lines, or a top-level
# folder (C:\, C:\Windows, the user profile, AppData itself...).
# A starting folder that is a junction or directory symlink is also
# protected, so cleanup cannot follow it to some other place on the disk.
function Test-IsProtectedPath([string]$Path) {
    if (-not $Path) { return $true }
    try { $full = [IO.Path]::GetFullPath($Path).TrimEnd('\') } catch { return $true }
    if (Test-IsReparsePoint $full) { return $true }
    # Short paths are treated as too close to the drive root (C:\, C:\Users,
    # C:\Windows). A real X:\Temp folder is 7 characters and is a legitimate
    # temp cleanup target, so it is allowed through this length check.
    if ($full.Length -lt 12 -and $full -notmatch '^[A-Za-z]:\\Temp(\\\d+)?$') { return $true }
    foreach ($top in @($env:SystemRoot, $env:SystemDrive, $env:USERPROFILE, $env:LOCALAPPDATA, $env:APPDATA, $env:ProgramData, $env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if ($top -and $full -ieq ([string]$top).TrimEnd('\')) { return $true }
    }
    $never = @()
    if ($env:USERPROFILE) {
        foreach ($n in @('Downloads', 'Desktop', 'Documents', 'Pictures', 'Videos', 'Music', 'OneDrive', 'Saved Games', 'MinecraftServer')) { $never += (Join-Path $env:USERPROFILE $n) }
    }
    if ($env:APPDATA) { $never += (Join-Path $env:APPDATA 'Microsoft\Windows\Themes'); $never += (Join-Path $env:APPDATA '.minecraft') }
    if ($env:SystemRoot) { $never += (Join-Path $env:SystemRoot 'Web') }
    foreach ($n in $never) {
        if ($full -ieq $n -or $full.StartsWith($n + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    if ($full -match $global:TK.PathNeverTouch) { return $true }
    return $false
}

# Files under $Path matching $Filter (or its subfolders with -Folders). Never follows junctions / symlinked
# folders, so a cache folder can never lead somewhere else on the disk.
# If the starting folder itself is a reparse point, it is skipped (with a log line)
# and no files from the target are returned.
function Get-FilesNoLinks([string]$Path, [string]$Filter = '*', [bool]$Recurse = $true, [switch]$Folders) {
    $out = New-Object System.Collections.ArrayList
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return }
    if (Test-IsReparsePoint $Path) {
        Write-Warn ('Skipping junction or linked folder: ' + $Path)
        return
    }
    $stack = New-Object System.Collections.Stack
    $stack.Push($Path)
    while ($stack.Count -gt 0) {
        $d = [string]$stack.Pop()
        if (-not $Folders) {
            foreach ($f in @(Get-ChildItem -LiteralPath $d -Force -File -Filter $Filter -ErrorAction SilentlyContinue)) { [void]$out.Add($f) }
        }
        if (-not $Recurse) { continue }
        foreach ($sub in @(Get-ChildItem -LiteralPath $d -Force -Directory -ErrorAction SilentlyContinue)) {
            if (-not ($sub.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                $stack.Push($sub.FullName)
                if ($Folders) { [void]$out.Add($sub) }
            }
        }
    }
    return $out
}

function Measure-FilesBytes([string]$Path, [string]$Filter = '*', [bool]$Recurse = $true) {
    $sum = (@(Get-FilesNoLinks $Path $Filter $Recurse) | Measure-Object -Property Length -Sum).Sum
    if ($sum) { return [double]$sum }
    return [double]0
}

# Read-only size walk with a time and file cap. Does not build a full file list.
# MaxFiles/MaxSeconds of 0 means no cap. Never follows junctions / links.
function Measure-FilesBytesCapped([string]$Path, [string]$Filter = '*', [bool]$Recurse = $true, [int]$MaxFiles = 0, [double]$MaxSeconds = 0) {
    $r = [pscustomobject]@{ Bytes = [double]0; Files = 0; Capped = $false; CapReason = ''; Ok = $false }
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { $r.Ok = $true; return $r }
    if (Get-Command Test-IsReparsePoint -ErrorAction SilentlyContinue) {
        if (Test-IsReparsePoint $Path) { $r.Ok = $true; return $r }
    }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $stack = New-Object System.Collections.Stack
    $stack.Push($Path)
    try {
        while ($stack.Count -gt 0) {
            if ($MaxSeconds -gt 0 -and $sw.Elapsed.TotalSeconds -ge $MaxSeconds) { $r.Capped = $true; $r.CapReason = 'time'; break }
            if ($MaxFiles -gt 0 -and $r.Files -ge $MaxFiles) { $r.Capped = $true; $r.CapReason = 'files'; break }
            $d = [string]$stack.Pop()
            foreach ($f in @(Get-ChildItem -LiteralPath $d -Force -File -Filter $Filter -ErrorAction SilentlyContinue)) {
                $r.Bytes += [double]$f.Length
                $r.Files++
                if ($MaxFiles -gt 0 -and $r.Files -ge $MaxFiles) { $r.Capped = $true; $r.CapReason = 'files'; break }
            }
            if ($r.Capped) { break }
            if (-not $Recurse) { continue }
            foreach ($sub in @(Get-ChildItem -LiteralPath $d -Force -Directory -ErrorAction SilentlyContinue)) {
                if (-not ($sub.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $stack.Push($sub.FullName) }
            }
        }
        $r.Ok = $true
    } catch {
        if ($r.Files -gt 0 -or $r.Bytes -gt 0) { $r.Ok = $true } else { $r.Ok = $false }
    }
    return $r
}

# Deletes files INSIDE $Path (never $Path itself), then empty subfolders.
# Files in use are skipped silently. Returns Freed (bytes) / Count / Skipped.
function Remove-FolderContents([string]$Path, [string]$Filter = '*', [bool]$Recurse = $true) {
    $r = [pscustomobject]@{ Path = $Path; Freed = [double]0; Count = 0; Skipped = 0 }
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $r }
    if (Test-IsProtectedPath $Path) { Write-Warn ('Refusing protected folder: ' + $Path); return $r }
    foreach ($f in @(Get-FilesNoLinks $Path $Filter $Recurse)) {
        try { $len = [double]$f.Length; Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $r.Freed += $len; $r.Count++ }
        catch { $r.Skipped++ }
    }
    if ($Recurse -and $Filter -eq '*') {
        @(Get-FilesNoLinks $Path '*' $true -Folders) |
            Sort-Object { $_.FullName.Length } -Descending |
            ForEach-Object {
                if (@(Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue).Count -eq 0) {
                    Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
                }
            }
    }
    return $r
}

# ---------------------------------------------------------------------
#  Honest free-space numbers for a cleanup
#  cleanup-start.json = a fresh free-space reading taken when the cleanup
#  starts (NOT the BEFORE report, which may be much older). It is refreshed
#  until the first file is deleted, then kept for the rest of the job.
# ---------------------------------------------------------------------
function Get-SystemDriveFree {
    try { return [double](Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='" + $env:SystemDrive + "'") -ErrorAction Stop).FreeSpace } catch { return $null }
}

function Get-CleanupTip {
    return 'For accurate results, first close anything that''s downloading or updating, such as game launchers, Windows Update or large downloads.'
}

# What "Run the full safe cleanup" actually does. Used in the confirm dialog.
# Optional Clean & speed up items are not part of this list.
function Get-RecycleBinItemCount {
    # Item count as the Recycle Bin shows it. Never empties the Bin.
    try {
        $sh = New-Object -ComObject Shell.Application
        $ns = $sh.NameSpace(10)
        if (-not $ns) { return [pscustomobject]@{ Status = 'NotRead'; Count = $null } }
        $n = @($ns.Items()).Count
        return [pscustomobject]@{ Status = 'OK'; Count = [int]$n }
    } catch {
        return [pscustomobject]@{ Status = 'NotRead'; Count = $null }
    }
}

function Get-SafeCleanupPreview {
    # Read-only. Does not delete temp files or empty the Recycle Bin.
    $r = [pscustomobject]@{
        RecycleStatus = 'NotRead'
        RecycleCount = $null
        TempStatus = 'NotRead'
        TempBytes = $null
        TempEstimate = $true
        TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    }
    try {
        $bin = Get-RecycleBinItemCount
        if ($bin -and $bin.Status -eq 'OK' -and $null -ne $bin.Count) {
            $r.RecycleStatus = 'OK'
            $r.RecycleCount = [int]$bin.Count
        }
    } catch { }

    $maxF = 3000; $maxS = 3
    if ($global:TK -and $null -ne $global:TK.PreviewMaxFiles) { $maxF = [int]$global:TK.PreviewMaxFiles }
    if ($global:TK -and $null -ne $global:TK.PreviewMaxSeconds) { $maxS = [double]$global:TK.PreviewMaxSeconds }
    $bytes = [double]0; $any = $false; $capped = $false; $okish = $false
    $paths = @()
    if ($env:TEMP) { $paths += [string]$env:TEMP }
    if ($env:SystemRoot) { $paths += (Join-Path $env:SystemRoot 'Temp') }
    $leftF = $maxF; $sw = [Diagnostics.Stopwatch]::StartNew()
    foreach ($p in $paths) {
        if (-not $p) { continue }
        $remain = $maxS - $sw.Elapsed.TotalSeconds
        if ($remain -le 0) { $capped = $true; break }
        try {
            $c = Measure-FilesBytesCapped $p '*' $true $leftF $remain
            if ($c -and $c.Ok) {
                $okish = $true
                $bytes += [double]$c.Bytes
                $any = $true
                if ($c.Capped) { $capped = $true }
                if ($maxF -gt 0) { $leftF = [math]::Max(0, $leftF - [int]$c.Files) }
            }
        } catch { }
    }
    if ($okish -and $any) {
        $r.TempStatus = 'OK'
        $r.TempBytes = $bytes
        $r.TempEstimate = $true
        if (-not $capped -and $bytes -ge 0) { $r.TempEstimate = $true }
    } elseif ($capped) {
        $r.TempStatus = 'OK'
        $r.TempBytes = $bytes
        $r.TempEstimate = $true
    }
    # The confirm always labels the leftover size as an estimate: the preview
    # only looks at temp folders, with a short cap, and is not a full cleanup measure.
    if ($r.TempStatus -eq 'OK') { $r.TempEstimate = $true }
    return $r
}

function Format-SafeCleanupPreviewText($Preview) {
    $nl = [Environment]::NewLine
    $lines = @('Right now, as Windows reports it:')
    if ($Preview -and $Preview.RecycleStatus -eq 'OK' -and $null -ne $Preview.RecycleCount) {
        $n = [int]$Preview.RecycleCount
        if ($n -eq 1) { $lines += 'Recycle Bin: 1 item. You will still be asked before it is emptied.' }
        else { $lines += ('Recycle Bin: ' + $n + ' items. You will still be asked before it is emptied.') }
    } else {
        $lines += 'Recycle Bin count: not read. You will still be asked before it is emptied.'
    }
    if ($Preview -and $Preview.TempStatus -eq 'OK' -and $null -ne $Preview.TempBytes) {
        $sz = $null
        if (Get-Command Format-MeasuredBytes -ErrorAction SilentlyContinue) {
            $sz = Format-MeasuredBytes $Preview.TempBytes $true
        } elseif (Get-Command Format-Bytes -ErrorAction SilentlyContinue) {
            $sz = ((Format-Bytes ([double]$Preview.TempBytes)) + ' (estimate)')
        } else {
            $sz = ([string][int][math]::Round([double]$Preview.TempBytes) + ' bytes (estimate)')
        }
        $lines += ('Temporary files this job may clean: ' + $sz + '.')
    } else {
        $lines += 'Temporary files this job may clean: not read.'
    }
    $lines += 'Games, saves, and wallpaper are not touched. Optional items in Clean & speed up stay off unless you tick them.'
    return ($lines -join $nl)
}

function Get-SafeCleanupConfirmText($Preview = $null) {
    $nl = [Environment]::NewLine
    $steps = @(
        'Run the full safe cleanup does these steps in one go:',
        '1. Measure the PC (for the before/after report).',
        '2. Make a restore point, if System Protection is on.',
        '3. Clean temporary files, browser leftovers, and leftover crash reports.',
        '4. Ask before emptying the Recycle Bin.',
        '5. Let you choose startup apps (nothing is changed until you choose).',
        '6. Measure the PC again.',
        'Optional items in Clean & speed up stay off unless you tick them. This toolkit never restarts the PC.'
    )
    if ($null -eq $Preview) {
        try { $Preview = Get-SafeCleanupPreview } catch { $Preview = $null }
    }
    $prev = Format-SafeCleanupPreviewText $Preview
    return ((Get-CleanupTip) + $nl + $nl + ($steps -join $nl) + $nl + $nl + $prev)
}

function New-SafeCleanupPreviewSample([string]$Kind) {
    switch ($Kind) {
        'empty' { return [pscustomobject]@{ RecycleStatus='OK'; RecycleCount=0; TempStatus='OK'; TempBytes=[double]0; TempEstimate=$true } }
        'notread' { return [pscustomobject]@{ RecycleStatus='NotRead'; RecycleCount=$null; TempStatus='NotRead'; TempBytes=$null; TempEstimate=$true } }
        default { return [pscustomobject]@{ RecycleStatus='OK'; RecycleCount=6; TempStatus='OK'; TempBytes=125829120; TempEstimate=$true } }
    }
}

function Get-StandardUserNote([bool]$IsAdmin) {
    if ($IsAdmin) { return '' }
    return 'You are signed in without administrator rights, so some checks say Needs admin. Restart as admin asks Windows once, and it will not keep asking if you say No. This toolkit never asks for another person''s password.'
}

function Get-WhatToDoNext($Cards, [int]$Max = 3) {
    $items = New-Object System.Collections.ArrayList
    foreach ($c in @($Cards)) {
        if (-not $c) { continue }
        $lv = ''
        $title = ''
        $btns = @()
        if ($c -is [hashtable]) {
            if ($c.ContainsKey('Level')) { $lv = [string]$c.Level }
            if ($c.ContainsKey('Title')) { $title = [string]$c.Title }
            if ($c.ContainsKey('Buttons')) { $btns = @($c.Buttons) }
        } else {
            if ($c.PSObject.Properties['Level']) { $lv = [string]$c.Level }
            if ($c.PSObject.Properties['Title']) { $title = [string]$c.Title }
            if ($c.PSObject.Properties['Buttons']) { $btns = @($c.Buttons) }
        }
        $k = 'Skip'
        if (Get-Command Get-GlanceKind -ErrorAction SilentlyContinue) { $k = Get-GlanceKind $lv } else {
            if ($lv -match '^(?i)attention') { $k = 'Attention' } elseif ($lv -match '^(?i)look') { $k = 'Look' }
        }
        if ($k -ne 'Attention' -and $k -ne 'Look') { continue }
        if ($title -eq 'Work or school') { continue }
        if (Get-Command Test-IsHarmlessSimpleCard -ErrorAction SilentlyContinue) {
            if (Test-IsHarmlessSimpleCard $c) { continue }
        }
        if (Get-Command Test-IsProtectedSuggestion -ErrorAction SilentlyContinue) {
            $blob = $title
            if (Test-IsProtectedSuggestion $title '' $blob) { continue }
        }
        $pick = $null
        foreach ($b in $btns) {
            if (-not $b) { continue }
            $act = ''
            $txt = ''
            if ($b -is [hashtable]) { if ($b.ContainsKey('Action')) { $act = [string]$b.Action }; if ($b.ContainsKey('Text')) { $txt = [string]$b.Text } }
            else { if ($b.PSObject.Properties['Action']) { $act = [string]$b.Action }; if ($b.PSObject.Properties['Text']) { $txt = [string]$b.Text } }
            if (-not $act -or -not $txt) { continue }
            # Official Settings / tools, or the recommended safe cleanup. Never a generate/write action.
            if ($act -match '^(open:|go-clean$|review-startup$|msdt:|confirm-restart$|check-updates$)') { $pick = @{ Title = $title; Level = $k; Text = $txt; Action = $act }; break }
        }
        if ($pick) { [void]$items.Add([pscustomobject]$pick) }
        if ($items.Count -ge $Max) { break }
    }
    # Attention first, then Look, keeping original order within each.
    $sorted = @($items | Sort-Object @{ Expression = { if ($_.Level -eq 'Attention') { 0 } else { 1 } } }, @{ Expression = { 0 }; Ascending = $true })
    if ($sorted.Count -gt $Max) { $sorted = $sorted[0..($Max-1)] }
    $lines = @()
    if ($sorted.Count -eq 0) {
        $lines += 'What to do next: nothing needs fixing right now. The safe cleanup is still available if you want it.'
    } else {
        $lines += 'What to do next:'
        $i = 1
        foreach ($it in $sorted) {
            $lines += ([string]$i + '. ' + $it.Title + ': ' + $it.Text)
            $i++
        }
    }
    return [pscustomobject]@{ Items = @($sorted); Lines = $lines; Text = ($lines -join [Environment]::NewLine) }
}

function Save-CleanupStart {
    if (-not $global:TK.Session) { return }
    $p = Join-Path $global:TK.Session 'cleanup-start.json'
    $hasDeletes = @(Read-Json (Join-Path $global:TK.Session 'freed.json') | Where-Object { $_ }).Count -gt 0
    if ((Test-Path -LiteralPath $p) -and $hasDeletes) { return }
    $f = Get-SystemDriveFree
    if ($null -eq $f) { return }
    Save-Json ([pscustomobject]@{ Time = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); Drive = $env:SystemDrive; FreeBytes = [double]$f }) $p
}

function Get-CleanupStart {
    if (-not $global:TK.Session) { return $null }
    return (Read-Json (Join-Path $global:TK.Session 'cleanup-start.json'))
}

# Total of everything the toolkit deleted in this job (freed.json).
function Get-DeletedTotal {
    $sum = [double]0
    if (-not $global:TK.Session) { return $sum }
    foreach ($x in @(Read-Json (Join-Path $global:TK.Session 'freed.json'))) { if ($x) { $sum += [double]$x.Bytes } }
    return $sum
}

# '' unless free space went up more than 500 MB less than what was deleted.
function Get-FreeSpaceGapNote([double]$StartFree, [double]$EndFree, [double]$Deleted) {
    $gap = ($EndFree - $StartFree) - $Deleted
    if ($gap -ge -500MB) { return '' }
    return ('Other programs used about ' + ('{0:0.0}' -f ((-$gap) / 1GB)) + ' GB while the toolkit ran (for example, a download or update), so free space went up by less than the amount deleted.')
}

# Start/end free space, what was deleted, and the gap note (or $null if no cleanup-start reading).
function Get-FreeSpaceSummary($EndFree = $null, [string]$EndTime = '') {
    $s = Get-CleanupStart
    if (-not $s -or $null -eq $s.FreeBytes) { return $null }
    if ($null -eq $EndFree) { $EndFree = Get-SystemDriveFree; $EndTime = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') }
    if ($null -eq $EndFree) { return $null }
    $del = Get-DeletedTotal
    return [pscustomobject]@{
        Drive = [string]$s.Drive; StartFree = [double]$s.FreeBytes; StartTime = [string]$s.Time
        EndFree = [double]$EndFree; EndTime = $EndTime; Deleted = $del
        Note = (Get-FreeSpaceGapNote ([double]$s.FreeBytes) ([double]$EndFree) $del)
    }
}

function Get-TimeOnly([string]$Stamp) {
    if ($Stamp -match '(\d{2}):(\d{2})(:\d{2})?$') {
        try { return ([datetime]::ParseExact(($matches[1] + ':' + $matches[2]), 'HH:mm', $null)).ToString('h:mm tt', [Globalization.CultureInfo]::InvariantCulture) } catch { return ($matches[1] + ':' + $matches[2]) }
    }
    return $Stamp
}

# Records bytes freed by one cleanup step (freed.json, shown on the before/after page).
function Add-FreedBytes([string]$Category, [double]$Bytes) {
    if (-not $global:TK.Session -or -not $global:TK.ActionsFile -or $Bytes -le 0) { return }
    $p = Join-Path $global:TK.Session 'freed.json'
    $list = @(Read-Json $p)
    $list += [pscustomobject]@{ Time = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); Category = $Category; Bytes = [double]$Bytes }
    Save-Json $list $p
}

# ---------------------------------------------------------------------
#  Safety gates
# ---------------------------------------------------------------------
function Test-BeforeReportExists {
    return (Test-Path -LiteralPath (Join-Path $global:TK.Session 'before.json'))
}

# Asks to run the BEFORE report if it has not been done yet for this job.
function Assert-BeforeReport {
    if (Test-BeforeReportExists) { Save-CleanupStart; return }
    Write-Warn 'There is no BEFORE report for this job yet. Without it you cannot show the customer a before/after.'
    if (Read-YesNo 'Run the BEFORE report now? (recommended)' $true) { New-SnapshotReport -Stage 'before' }
    Save-CleanupStart
}

# True if System Protection (restore points) looks enabled on the system drive.
function Test-SystemProtection {
    try {
        $v = Get-RegValue 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SPP\Clients' '{09F7EDC5-294E-4180-AF6A-FB0E6A0E9513}'
        $drv = $env:SystemDrive.TrimEnd(':')
        foreach ($s in @($v)) { if ([string]$s -match ('\(' + $drv + '%3A\)')) { return $true } }
    } catch { }
    return $false
}

# 2.0.0: shared wording for the 24-hour limit.
$global:TK.RestorePoint24hText = 'Windows only makes one restore point per 24 hours'

# Latest restore point made in the last 24 hours, or $null (needs admin; $null on any error).
function Get-RecentRestorePoint([double]$Hours = 24) {
    try {
        foreach ($r in @(Get-ComputerRestorePoint -ErrorAction Stop)) {
            $t = $null
            try { $t = [Management.ManagementDateTimeConverter]::ToDateTime([string]$r.CreationTime) } catch { }
            if ($t -and ((Get-Date) - $t).TotalHours -lt $Hours) { return [pscustomobject]@{ Description = [string]$r.Description; Time = $t } }
        }
    } catch { }
    return $null
}

# Creates a restore point. Returns $true if one is in place (made now, or one from the last
# 24 hours is used) or the user chose to continue without one.
# 2.0.0: never turns System Protection on by itself (that is the optional, unticked
# "Turn on restore points"), WARNS visibly when it is off, and respects Windows' 24-hour
# limit instead of lifting it.
function Invoke-RestorePoint {
    Write-Title 'Safety net: System Restore point'
    $global:TK.RestorePointProblem = ''
    $drive = $(if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' })
    $desc = 'PC Tune-up Toolkit before changes ' + (Get-Date -Format 'yyyy-MM-dd HH:mm')
    $ok = $false; $reused = $null; $err = ''
    $state = 'Unknown'
    if (Get-Command -Name Get-SystemProtectionState -ErrorAction SilentlyContinue) { $state = Get-SystemProtectionState $drive }
    elseif (Test-SystemProtection) { $state = 'On' } else { $state = 'Off' }
    $admin = $false; try { $admin = [bool](Test-IsAdmin) } catch { }
    if ($state -eq 'Off' -or $state -eq 'Policy') {
        $err = ('System Protection (restore points) is OFF on ' + $drive + $(if ($state -eq 'Policy') { ' (turned off by a policy)' } else { '' }) + ', so Windows cannot make a restore point before these changes.')
        Write-Warn $err
        if ($state -eq 'Off') { Write-Warn 'To turn it on: tick "Turn on restore points" in Clean & speed up (needs admin), or Control Panel > System > System Protection.' }
    } elseif (-not $admin) {
        $err = ('Making a restore point needs administrator rights. ' + $global:TK.NeedsAdminHow)
        Write-Warn $err
    } else {
        $reused = Get-RecentRestorePoint 24
        if ($reused) {
            $ok = $true
            Write-Good ($global:TK.RestorePoint24hText + ', so the one from ' + $reused.Time.ToString('MMM d h:mm tt', [Globalization.CultureInfo]::InvariantCulture) + ' ("' + $reused.Description + '") is the safety net for this job.')
        } else {
            try {
                Write-Info 'Creating restore point, this can take a minute...'
                Checkpoint-Computer -Description $desc -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop -WarningAction SilentlyContinue
                for ($try = 0; $try -lt 5 -and -not $ok; $try++) {
                    $rp = @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue | Where-Object { $_.Description -eq $desc })
                    if ($rp.Count -gt 0) { $ok = $true } else { Start-Sleep -Seconds 2 }
                }
                if (-not $ok) {
                    $reused = Get-RecentRestorePoint 24
                    if ($reused) { $ok = $true; Write-Good ($global:TK.RestorePoint24hText + ', so the one from ' + $reused.Time.ToString('MMM d h:mm tt', [Globalization.CultureInfo]::InvariantCulture) + ' ("' + $reused.Description + '") is the safety net for this job.') }
                    else { $err = ('Windows did not list a new restore point. ' + $global:TK.RestorePoint24hText + ', so it may have skipped this one, or System Restore is limited by a policy.') }
                }
            } catch { $err = $_.Exception.Message }
        }
    }

    if ($ok -and $reused) {
        Save-Json ([pscustomobject]@{ Created = $false; Reused = $true; Description = $reused.Description; Time = $reused.Time.ToString('yyyy-MM-dd HH:mm:ss'); UserAcceptedRisk = $false }) (Join-Path $global:TK.Session 'restorepoint.json')
        Write-JobLog ('Restore point from the last 24 hours used: ' + $reused.Description)
        return $true
    }
    if ($ok) {
        Write-Good ('Restore point created: "' + $desc + '"')
        Save-Json ([pscustomobject]@{ Created = $true; Description = $desc; Time = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); UserAcceptedRisk = $false }) (Join-Path $global:TK.Session 'restorepoint.json')
        Write-JobLog ('Restore point created: ' + $desc)
        return $true
    }

    $global:TK.RestorePointProblem = $err
    Write-Bad ('Restore point NOT made: ' + $err)
    Write-Warn 'Without a restore point the only undo is this toolkit''s own Undo option.'
    $typed = Read-Host '  Type CONTINUE (in capitals) to carry on without one, or press Enter to stop'
    if ($typed -ceq 'CONTINUE') {
        Save-Json ([pscustomobject]@{ Created = $false; Description = ''; Time = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); UserAcceptedRisk = $true; Error = $err }) (Join-Path $global:TK.Session 'restorepoint.json')
        Write-JobLog ('Restore point not made (' + $err + '); user typed CONTINUE')
        return $true
    }
    Write-Info 'Stopped. No changes were made.'
    return $false
}

# One line for menus and reports about this job's restore point.
function Get-RestorePointJobText($Rp) {
    if ($Rp -and $Rp.Created) { return ('A Windows restore point ("' + $Rp.Description + '") was made before any change, so Windows settings can be rolled back.') }
    if ($Rp -and $Rp.PSObject.Properties['Reused'] -and $Rp.Reused) { return ($global:TK.RestorePoint24hText + ', so the restore point from ' + $Rp.Time + ' ("' + $Rp.Description + '") was used as this job''s safety net.') }
    if ($Rp -and $Rp.UserAcceptedRisk) { return ('No restore point was made' + $(if ($Rp.PSObject.Properties['Error'] -and $Rp.Error) { ' (' + $Rp.Error + ')' } else { '' }) + '. Settings changes are recorded so the toolkit''s Undo can reverse them.') }
    return 'No restore point was needed (no changes were made).'
}

# Call before ANY change. Makes the restore point once per job.
function Assert-SafetyNet {
    $ntBlock = ''
    try { $ntBlock = Get-NeverTouchBlockedText } catch { $ntBlock = '' }
    if ($ntBlock) {
        if (Get-Command Write-Bad -ErrorAction SilentlyContinue) { Write-Bad $ntBlock }
        return $false
    }
    $state = Read-Json (Join-Path $global:TK.Session 'restorepoint.json')
    if ($null -ne $state -and ($state.Created -or $state.UserAcceptedRisk -or ($state.PSObject.Properties['Reused'] -and $state.Reused))) { return $true }
    return (Invoke-RestorePoint)
}

# ---------------------------------------------------------------------
#  2.1.0: first-run welcome. The "seen" flag is one small text file in
#  the Reports folder. If it cannot be read or written (read-only stick,
#  running from inside a zip, no Reports folder) the welcome simply shows
#  again next time. These functions never throw.
# ---------------------------------------------------------------------
$global:TK.WelcomeFlagName = 'welcome-seen.txt'

# True when the app runs from a folder Windows unpacked from a zip
# (Explorer uses %TEMP%\Temp1_<name>.zip\...). Nothing is written there.
function Test-RunningFromZipTemp([string]$Path) {
    if (-not $Path) { return $false }
    return ($Path -match '(?i)[\\/]Temp\d+_[^\\/]*\.zip([\\/]|$)' -or $Path -match '(?i)\.zip[\\/]')
}

function Get-WelcomeFlagPath {
    try {
        $r = Get-PrefReportsRoot
        if (-not $r) { return '' }
        return (Join-Path $r $global:TK.WelcomeFlagName)
    } catch { return '' }
}

function Test-WelcomeSeen {
    try {
        $p = Get-WelcomeFlagPath
        if (-not $p) { return $false }
        return [bool](Test-Path -LiteralPath $p -PathType Leaf -ErrorAction Stop)
    } catch { return $false }
}

# Returns $true when the flag was saved, $false otherwise (then it shows again next time).
function Set-WelcomeSeen {
    try {
        $p = Get-WelcomeFlagPath
        if (-not $p) { return $false }
        $dir = Split-Path -Parent $p
        if (-not (Test-Path -LiteralPath $dir -PathType Container -ErrorAction Stop)) { return $false }
        $t = 'The PC Tune-up Toolkit welcome screen was hidden on ' + (Get-Date -Format 'yyyy-MM-dd') + '. Delete this file to see it again.'
        $ok = Write-PrefFile $p $t
        if ($ok) { try { [void](Set-LastSeenToolkitVersion $global:TK.Version) } catch { } }
        return [bool]$ok
    } catch { return $false }
}

$global:TK.WelcomeTitle = 'Welcome to PC Tune-up Toolkit'
function Get-WelcomeText([object]$IsAdmin = $null) {
    $nl = [Environment]::NewLine
    $admin = $false
    if ($null -eq $IsAdmin) {
        try { $admin = [bool](Test-IsAdmin) } catch { $admin = $false }
    } else { $admin = [bool]$IsAdmin }
    $lines = @(
        'Simple tab - Check my PC: reads how the PC is doing and changes nothing. Tick what you want fixed, then click Fix ticked items. Nothing is pre-ticked.',
        'Advanced tab - Clean & speed up: pick from a list. Optional items start unticked, and a restore point is made before the first change. Run the full safe cleanup does it all in one go and asks before emptying the Recycle Bin.',
        'Undo changes: puts back settings this toolkit changed. Uninstalling apps and emptying the Recycle Bin cannot be undone.',
        'Reports are saved in the Reports folder next to the app. Larger text and Dark mode are at the bottom of the window. Tab, Enter and Esc work too.',
        'It uses only tools that come with Windows and never installs anything.'
    )
    $note = Get-StandardUserNote $admin
    if ($note) { $lines += $note }
    return ($lines -join ($nl + $nl))
}

# ---------------------------------------------------------------------
#  2.6.0: Larger text preference, stored next to welcome-seen.txt
#  in the Reports folder. "default" or "larger". Missing file = default.
# ---------------------------------------------------------------------
$global:TK.TextSizeFlagName = 'text-size.txt'
$global:TK.TextSizeDefault = 'default'
$global:TK.TextSizeLarger = 'larger'
$global:TK.TextScaleDefault = 1.0
$global:TK.TextScaleLarger = 1.25

function Get-TextSizeFlagPath {
    try {
        $r = Get-PrefReportsRoot
        if (-not $r) { return '' }
        return (Join-Path $r $global:TK.TextSizeFlagName)
    } catch { return '' }
}

function Get-TextSizeMode {
    try {
        $p = Get-TextSizeFlagPath
        if (-not $p -or -not (Test-Path -LiteralPath $p -PathType Leaf -ErrorAction Stop)) { return $global:TK.TextSizeDefault }
        $raw = Get-PrefFileValue ([IO.File]::ReadAllText($p, (New-Object Text.ASCIIEncoding)))
        if ($raw.ToLowerInvariant() -eq $global:TK.TextSizeLarger) { return $global:TK.TextSizeLarger }
        return $global:TK.TextSizeDefault
    } catch { return $global:TK.TextSizeDefault }
}

function Get-TextScale([string]$Mode = '') {
    if (-not $Mode) { $Mode = Get-TextSizeMode }
    if ($Mode -eq $global:TK.TextSizeLarger) { return [double]$global:TK.TextScaleLarger }
    return [double]$global:TK.TextScaleDefault
}

# Returns $true when the preference was saved.
function Set-TextSizeMode([string]$Mode) {
    try {
        if ($Mode -ne $global:TK.TextSizeLarger) { $Mode = $global:TK.TextSizeDefault }
        $p = Get-TextSizeFlagPath
        if (-not $p) { return $false }
        $dir = Split-Path -Parent $p
        if (-not (Test-Path -LiteralPath $dir -PathType Container -ErrorAction Stop)) { return $false }
        return (Write-PrefFile $p $Mode)
    } catch { return $false }
}

# Layout rules used by tests and by the window. DPI is applied by WPF
# (per-monitor v2); TextScale is an extra factor on design pixels.
# Wrap stays on so 125% and 150% DPI plus larger text do not clip labels.
function Get-UiLayoutPlan([double]$DpiScale = 1.0, [double]$TextScale = 1.0) {
    if ($DpiScale -le 0) { $DpiScale = 1.0 }
    if ($TextScale -le 0) { $TextScale = 1.0 }
    $font = 13.0 * $TextScale
    $minW = [int][math]::Ceiling(880 * $TextScale)
    $minH = [int][math]::Ceiling(620 * $TextScale)
    $winW = [int][math]::Ceiling(1040 * [math]::Max(1.0, $TextScale))
    $winH = [int][math]::Ceiling(740 * [math]::Max(1.0, $TextScale))
    $dlgW = [int][math]::Ceiling(560 * $TextScale)
    $leadMax = [int][math]::Ceiling(640 * $TextScale)
    return [pscustomobject]@{
        DpiScale = $DpiScale
        TextScale = $TextScale
        FontSize = $font
        MinWidth = $minW
        MinHeight = $minH
        WindowWidth = $winW
        WindowHeight = $winH
        DialogWidth = $dlgW
        LeadMaxWidth = $leadMax
        TextWrap = $true
        ClipToBounds = $false
        FocusVisible = $true
        DpiHandledByWpf = $true
        # Combined visual size once WPF has applied DPI, for the 125% / 150% check.
        EffectiveMinWidth = [int][math]::Ceiling($minW * $DpiScale)
        EffectiveMinHeight = [int][math]::Ceiling($minH * $DpiScale)
        EffectiveFontSize = [math]::Round($font * $DpiScale, 2)
    }
}

function Test-UiLayoutPlanOk($Plan) {
    if (-not $Plan) { return $false }
    if (-not $Plan.TextWrap) { return $false }
    if ($Plan.ClipToBounds) { return $false }
    if (-not $Plan.FocusVisible) { return $false }
    if ($Plan.FontSize -lt 13) { return $false }
    if ($Plan.MinWidth -lt 880) { return $false }
    if ($Plan.MinHeight -lt 620) { return $false }
    if ($Plan.DialogWidth -lt 560) { return $false }
    if ($Plan.EffectiveFontSize -lt 13) { return $false }
    return $true
}

# ---------------------------------------------------------------------
#  At a glance. "Not read" / Unknown is never counted as Good / OK.
# ---------------------------------------------------------------------
function Get-GlanceKind([string]$Level) {
    $lv = ([string]$Level).Trim()
    if ($lv -match '^(?i)attention') { return 'Attention' }
    if ($lv -match '^(?i)look') { return 'Look' }
    if ($lv -match '(?i)not read|unknown|not checked|not available') { return 'NotRead' }
    if ($lv -match '^(?i)info') { return 'Info' }
    if ($lv -match '^(?i)good|^ok$') { return 'Good' }
    if (-not $lv -or $lv -eq 'NA') { return 'Skip' }
    # Any other level is not treated as OK.
    return 'NotRead'
}

function Get-GlanceSummary($Cards) {
    $att = 0; $look = 0; $good = 0; $info = 0; $nr = 0; $n = 0
    foreach ($c in @($Cards)) {
        if (-not $c) { continue }
        $lv = ''
        if ($c -is [string]) { $lv = $c }
        elseif ($c.PSObject.Properties['Level']) { $lv = [string]$c.Level }
        elseif ($c -is [hashtable] -and $c.ContainsKey('Level')) { $lv = [string]$c.Level }
        $k = Get-GlanceKind $lv
        if ($k -eq 'Skip') { continue }
        $n++
        switch ($k) {
            'Attention' { $att++ }
            'Look'      { $look++ }
            'Good'      { $good++ }
            'Info'      { $info++ }
            default     { $nr++ }
        }
    }
    return [pscustomobject]@{ Attention = $att; Look = $look; Good = $good; Info = $info; NotRead = $nr; Count = $n }
}

function Get-GlanceText($Summary) {
    if (-not $Summary -or [int]$Summary.Count -le 0) { return 'At a glance: no results yet.' }
    $parts = @()
    if ([int]$Summary.Attention -gt 0) { $parts += ($(if ([int]$Summary.Attention -eq 1) { '1 needs attention' } else { ([string][int]$Summary.Attention + ' need attention') })) }
    if ([int]$Summary.Look -gt 0) { $parts += ($(if ([int]$Summary.Look -eq 1) { '1 to look at' } else { ([string][int]$Summary.Look + ' to look at') })) }
    if ([int]$Summary.NotRead -gt 0) { $parts += ($(if ([int]$Summary.NotRead -eq 1) { '1 not read' } else { ([string][int]$Summary.NotRead + ' not read') })) }
    if ([int]$Summary.Info -gt 0) { $parts += ($(if ([int]$Summary.Info -eq 1) { '1 information' } else { ([string][int]$Summary.Info + ' information') })) }
    if ([int]$Summary.Good -gt 0) { $parts += ($(if ([int]$Summary.Good -eq 1) { '1 looks fine' } else { ([string][int]$Summary.Good + ' look fine') })) }
    return ('At a glance: ' + ($parts -join ', ') + '.')
}

function Get-GlanceSortRank([string]$Level) {
    switch (Get-GlanceKind $Level) {
        'Attention' { return 0 }
        'Look'      { return 1 }
        'NotRead'   { return 2 }
        'Info'      { return 3 }
        'Good'      { return 4 }
        default     { return 2 }
    }
}

# ---------------------------------------------------------------------
#  3.0.0: quiet health view. Only Good is "looks fine".
#  Unknown, not read, Info, Look and Attention stay in the open list.
# ---------------------------------------------------------------------
function Test-IsLooksFineLevel([string]$Level) {
    return ((Get-GlanceKind $Level) -eq 'Good')
}

function Split-HealthCardsByFine($Cards) {
    $open = New-Object System.Collections.ArrayList
    $fine = New-Object System.Collections.ArrayList
    foreach ($c in @($Cards)) {
        if ($null -eq $c) { continue }
        $lvl = ''
        if ($c.PSObject -and $null -ne $c.PSObject.Properties['Tag'] -and $c.PSObject.Properties['CardTitle']) { $lvl = [string]$c.Tag }
        elseif ($c -is [hashtable] -and $c.ContainsKey('Level')) { $lvl = [string]$c.Level }
        elseif ($c.PSObject -and $null -ne $c.PSObject.Properties['Level']) { $lvl = [string]$c.Level }
        else { $lvl = [string]$c }
        if (Test-IsLooksFineLevel $lvl) { [void]$fine.Add($c) } else { [void]$open.Add($c) }
    }
    return [pscustomobject]@{ Open = @($open); Fine = @($fine) }
}

$global:TK.HealthGroupOrder = @('Speed', 'Storage', 'Security', 'Network', 'Other', 'Troubleshooters')

function Get-HealthCardGroupName([string]$Title) {
    switch -Regex ($Title) {
        # 3.8.0: device and app troubleshooters sit in one collapsed group.
        '^(Camera|Bluetooth|Audio|Printers|Restartable apps|Optimizations for windowed games|Windowed games|Clock|USB power saving|Mouse acceleration)$' { return 'Troubleshooters' }
        '^(Startup load|Startup apps|Fast Startup|Boot time trend|Page file|USB power saving|Network adapter power-saving|Mouse acceleration|Game Mode|GPU scheduling|Hardware-accelerated GPU scheduling|Power plan|Laptop power|Sleep and battery)$' { return 'Speed' }
        '^(Storage|Disk space|Where the space goes|Storage health|Storage Sense and Downloads|Leftover Windows space|SSD TRIM|Hibernation file|Chrome AI model|Downloads and personal folders)$' { return 'Storage' }
        '^(Antivirus|Virus protection|Memory Integrity|Controlled Folder Access|Device encryption|Sign-in and Remote Desktop|Work or school|SMBv1)$' { return 'Security' }
        '^(Connection|Wireless network report|Wi-Fi|Network)$' { return 'Network' }
        default { return 'Other' }
    }
}

function Get-HealthGroupSortRank([string]$Group) {
    $i = [array]::IndexOf(@($global:TK.HealthGroupOrder), $Group)
    if ($i -lt 0) { return 99 }
    return $i
}

function Get-CardTitleFromObject($Card) {
    if ($null -eq $Card) { return '' }
    if ($Card.PSObject -and $null -ne $Card.PSObject.Properties['CardTitle'] -and $Card.CardTitle) { return [string]$Card.CardTitle }
    if ($Card -is [hashtable] -and $Card.ContainsKey('Title')) { return [string]$Card.Title }
    if ($Card.PSObject -and $null -ne $Card.PSObject.Properties['Title']) { return [string]$Card.Title }
    return ''
}

function Get-CardTextFromObject($Card) {
    if ($null -eq $Card) { return '' }
    if ($Card -is [hashtable] -and $Card.ContainsKey('Text')) { return [string]$Card.Text }
    if ($Card.PSObject -and $null -ne $Card.PSObject.Properties['Text']) { return [string]$Card.Text }
    return ''
}

function Format-QuietHealthText($Cards, [bool]$ShowFine = $false) {
    $items = New-Object System.Collections.ArrayList
    foreach ($c in @($Cards)) {
        if ($null -eq $c) { continue }
        $title = Get-CardTitleFromObject $c
        if (-not $title) { continue }
        $level = ''
        if ($c -is [hashtable] -and $c.ContainsKey('Level')) { $level = [string]$c.Level }
        elseif ($c.PSObject -and $null -ne $c.PSObject.Properties['Level']) { $level = [string]$c.Level }
        $text = Get-CardTextFromObject $c
        [void]$items.Add([pscustomobject]@{ Title = $title; Level = $level; Text = $text; Group = (Get-HealthCardGroupName $title) })
    }
    $split = Split-HealthCardsByFine $items
    $parts = New-Object System.Collections.ArrayList
    $openGroups = @($split.Open | Group-Object Group | Sort-Object { Get-HealthGroupSortRank $_.Name })
    foreach ($g in $openGroups) {
        [void]$parts.Add([string]$g.Name)
        foreach ($c in @($g.Group | Sort-Object { Get-GlanceSortRank $_.Level }, Title)) {
            $line = '  ' + $c.Title + ' [' + $c.Level + ']'
            if ($c.Text) { $line = $line + ': ' + (([string]$c.Text -replace '\s+', ' ').Trim()) }
            [void]$parts.Add($line)
        }
    }
    if (@($split.Fine).Count -gt 0) {
        [void]$parts.Add('')
        [void]$parts.Add('These look fine:')
        foreach ($c in @($split.Fine | Sort-Object { Get-HealthGroupSortRank $_.Group }, Title)) {
            if ($ShowFine) {
                $line = '  ' + $c.Title + ' [' + $c.Level + ']'
                if ($c.Text) { $line = $line + ': ' + (([string]$c.Text -replace '\s+', ' ').Trim()) }
                [void]$parts.Add($line)
            } else {
                [void]$parts.Add('  ' + $c.Title)
            }
        }
    }
    return (@($parts) -join [Environment]::NewLine)
}


# ---------------------------------------------------------------------
#  3.1.0: preference files go under PrefReports during -SelfTest, never
#  into a live Reports folder. A missing file still means the default.
# ---------------------------------------------------------------------
$global:TK.SelfTestPrefMarker = 'pctk-selftest-pref'
$global:TK.PrefReports = $null
$global:TK.PrefFlagNames = @('text-size.txt', 'show-fine-cards.txt', 'welcome-seen.txt', 'last-seen-version.txt', 'ui-tab.txt')

function Get-PrefReportsRoot {
    try {
        if ($global:TK.PrefReports) { return [string]$global:TK.PrefReports }
        $r = [string]$global:TK.Reports
        if (-not $r) { return '' }
        if (Test-RunningFromZipTemp $r) { return '' }
        return $r
    } catch { return '' }
}

function Get-PrefFileText([string]$Text, [string]$Value) {
    $v = [string]$Value
    if ($global:TK.PrefReports) { return ($v + "`r`n# " + $global:TK.SelfTestPrefMarker + "`r`n") }
    return ($v + "`r`n")
}

function Get-PrefFileValue([string]$Raw) {
    $t = [string]$Raw
    $lines = @($t -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch ('(?i)' + [regex]::Escape($global:TK.SelfTestPrefMarker)) })
    if ($lines.Count -eq 0) { return '' }
    return [string]$lines[0]
}

function Test-IsSelfTestPrefContent([string]$Name, [string]$Text) {
    $leaf = [IO.Path]::GetFileName($Name)
    if (@($global:TK.PrefFlagNames) -notcontains $leaf) { return $false }
    $t = [string]$Text
    if ($t -match ('(?i)' + [regex]::Escape($global:TK.SelfTestPrefMarker))) { return $true }
    $val = (Get-PrefFileValue $t)
    # Leftover from a 3.0 self-test: text-size.txt containing only "default".
    if ($leaf -eq $global:TK.TextSizeFlagName -and $val -eq $global:TK.TextSizeDefault) { return $true }
    return $false
}

function Clear-StraySelfTestPrefs([string]$Reports) {
    $removed = New-Object System.Collections.ArrayList
    if (-not $Reports) { return @() }
    try {
        if (-not (Test-Path -LiteralPath $Reports -PathType Container -ErrorAction SilentlyContinue)) { return @() }
    } catch { return @() }
    foreach ($leaf in @($global:TK.PrefFlagNames)) {
        $p = Join-Path $Reports $leaf
        try {
            if (-not (Test-Path -LiteralPath $p -PathType Leaf -ErrorAction SilentlyContinue)) { continue }
            $raw = [IO.File]::ReadAllText($p, (New-Object Text.ASCIIEncoding))
            if (-not (Test-IsSelfTestPrefContent $leaf $raw)) { continue }
            Remove-Item -LiteralPath $p -Force -ErrorAction Stop
            [void]$removed.Add($leaf)
        } catch { }
    }
    return @($removed)
}

function Write-PrefFile([string]$Path, [string]$Value) {
    if (-not $Path) { return $false }
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir -PathType Container -ErrorAction Stop)) { return $false }
    [IO.File]::WriteAllText($Path, (Get-PrefFileText $Path $Value), (New-Object Text.ASCIIEncoding))
    return [bool](Test-Path -LiteralPath $Path -PathType Leaf -ErrorAction Stop)
}

# Preference: keep the cards that look fine open. Default is quiet (file missing).
$global:TK.ShowFineFlagName = 'show-fine-cards.txt'
$global:TK.ShowFineQuiet = 'quiet'
$global:TK.ShowFineOpen = 'open'

function Get-ShowFineFlagPath {
    try {
        $r = Get-PrefReportsRoot
        if (-not $r) { return '' }
        return (Join-Path $r $global:TK.ShowFineFlagName)
    } catch { return '' }
}

function Get-ShowFineMode {
    try {
        $p = Get-ShowFineFlagPath
        if (-not $p -or -not (Test-Path -LiteralPath $p -PathType Leaf -ErrorAction Stop)) { return $global:TK.ShowFineQuiet }
        $raw = Get-PrefFileValue ([IO.File]::ReadAllText($p, (New-Object Text.ASCIIEncoding)))
        if ($raw.ToLowerInvariant() -eq $global:TK.ShowFineOpen) { return $global:TK.ShowFineOpen }
        return $global:TK.ShowFineQuiet
    } catch { return $global:TK.ShowFineQuiet }
}

function Set-ShowFineMode([string]$Mode) {
    try {
        if ($Mode -ne $global:TK.ShowFineOpen) { $Mode = $global:TK.ShowFineQuiet }
        $p = Get-ShowFineFlagPath
        if (-not $p) { return $false }
        $dir = Split-Path -Parent $p
        if (-not (Test-Path -LiteralPath $dir -PathType Container -ErrorAction Stop)) { return $false }
        return (Write-PrefFile $p $Mode)
    } catch { return $false }
}

# ---------------------------------------------------------------------
#  3.0.0: first-run reliability. Detect only: never unblocks a file,
#  never removes a zone mark, and never changes Windows security settings.
# ---------------------------------------------------------------------
function Test-HasZoneIdentifier([string]$Path) {
    if (-not $Path) { return $false }
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return $false }
        $item = Get-Item -LiteralPath $Path -Stream 'Zone.Identifier' -ErrorAction SilentlyContinue
        # Presence only. The stream content is never read.
        return ($null -ne $item)
    } catch { return $false }
}

function Test-ReportsWritable([string]$Path) {
    if (-not $Path) { return $false }
    try {
        if (Test-RunningFromZipTemp $Path) { return $false }
        if (-not (Test-Path -LiteralPath $Path)) {
            try { New-Item -ItemType Directory -Path $Path -Force -ErrorAction Stop | Out-Null } catch { return $false }
        }
        if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $false }
        $probe = Join-Path $Path ('.pctk-write-test-' + [guid]::NewGuid().ToString('N') + '.tmp')
        try {
            [System.IO.File]::WriteAllText($probe, 'ok')
            [System.IO.File]::Delete($probe)
            return $true
        } catch {
            try { if (Test-Path -LiteralPath $probe) { Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue } } catch { }
            return $false
        }
    } catch { return $false }
}

function Get-FirstRunStatus([string]$Root = '', [string]$Reports = '') {
    if (-not $Root) { try { $Root = [string]$global:TK.Root } catch { $Root = '' } }
    if (-not $Reports) { try { $Reports = [string]$global:TK.Reports } catch { $Reports = '' } }
    $fromZip = $false
    try { if ($Root -and (Test-RunningFromZipTemp $Root)) { $fromZip = $true } } catch { }
    try { if (-not $fromZip -and $Reports -and (Test-RunningFromZipTemp $Reports)) { $fromZip = $true } } catch { }
    $zone = $false
    if ($Root) {
        $sep = '\'
        if ($Root -match '/' -and $Root -notmatch '\\') { $sep = '/' }
        $base = $Root.TrimEnd('\','/')
        foreach ($leaf in @('PC Tune-up Toolkit.exe', 'Start.cmd', ('Toolkit' + $sep + 'Gui.ps1'))) {
            $p = $base + $sep + $leaf
            try { if (Test-HasZoneIdentifier $p) { $zone = $true; break } } catch { }
        }
    }
    $writable = $false
    try { $writable = Test-ReportsWritable $Reports } catch { $writable = $false }
    $msgs = New-Object System.Collections.ArrayList
    if ($fromZip) {
        [void]$msgs.Add('This copy is still inside a temporary folder that Windows makes when you open a file from a zip. Extract the whole toolkit folder first, then run Start.cmd or PC Tune-up Toolkit.exe from the extracted folder. Nothing was changed. Reports will not be saved into this temporary folder.')
    }
    if ($zone) {
        [void]$msgs.Add('Windows is still treating this copy as a file that came from the Internet (a Zone.Identifier mark is still on it). Close the toolkit, then right-click the exe or the zip, open Properties, tick Unblock, click Apply, and start again. This toolkit will not Unblock the file or change Windows security settings for you.')
    }
    if (-not $writable) {
        [void]$msgs.Add('The Reports folder could not be created or is not writable, so reports cannot be saved here. If this is a locked USB drive or a read-only folder, copy the toolkit to a folder you can write to, such as the Desktop. Nothing was changed.')
    }
    return [pscustomobject]@{
        FromZip             = [bool]$fromZip
        HasZoneIdentifier   = [bool]$zone
        ReportsWritable     = [bool]$writable
        Messages            = @($msgs)
    }
}

function Get-FirstRunStatusText($Status = $null) {
    if ($null -eq $Status) { $Status = Get-FirstRunStatus }
    if (-not $Status -or @($Status.Messages).Count -eq 0) { return '' }
    return ((@($Status.Messages) -join ([Environment]::NewLine + [Environment]::NewLine)))
}

# ---------------------------------------------------------------------
#  3.0.0: High Contrast palette. Uses SystemColors when Windows High
#  Contrast is on. A test override can force the theme without changing
#  any Windows setting. No in-app dark theme.
# ---------------------------------------------------------------------
# $script:ForceHighContrast is set by the window / self-test, not here.

function Test-IsHighContrast {
    if ($null -ne $script:ForceHighContrast) { return [bool]$script:ForceHighContrast }
    try { return [bool][System.Windows.SystemParameters]::HighContrast } catch { return $false }
}

function Get-HighContrastPalette {
    if (-not (Test-IsHighContrast)) { return $null }
    $sys = $false
    try { $sys = [bool][System.Windows.SystemParameters]::HighContrast } catch { $sys = $false }
    if ($sys) {
        try {
            return [pscustomobject]@{
                Source             = 'SystemColors'
                WindowHex          = ''
                WindowTextHex      = ''
                ControlHex         = ''
                ControlTextHex     = ''
                HighlightHex       = ''
                HighlightTextHex   = ''
                GrayTextHex        = ''
                WindowBrush        = [System.Windows.SystemColors]::WindowBrush
                WindowTextBrush    = [System.Windows.SystemColors]::WindowTextBrush
                ControlBrush       = [System.Windows.SystemColors]::ControlBrush
                ControlTextBrush   = [System.Windows.SystemColors]::ControlTextBrush
                HighlightBrush     = [System.Windows.SystemColors]::HighlightBrush
                HighlightTextBrush = [System.Windows.SystemColors]::HighlightTextBrush
                GrayTextBrush      = [System.Windows.SystemColors]::GrayTextBrush
            }
        } catch { }
    }
    # Stand-in High Contrast Black colours for tests and screenshots when
    # Windows High Contrast is not on. Nothing is changed in Windows.
    $pal = [pscustomobject]@{
        Source             = 'StandIn'
        WindowHex          = '#000000'
        WindowTextHex      = '#FFFFFF'
        ControlHex         = '#000000'
        ControlTextHex     = '#FFFFFF'
        HighlightHex       = '#FFFF00'
        HighlightTextHex   = '#000000'
        GrayTextHex        = '#00FF00'
        WindowBrush        = $null
        WindowTextBrush    = $null
        ControlBrush       = $null
        ControlTextBrush   = $null
        HighlightBrush     = $null
        HighlightTextBrush = $null
        GrayTextBrush      = $null
    }
    try {
        $conv = New-Object System.Windows.Media.BrushConverter
        $pal.WindowBrush        = $conv.ConvertFromString($pal.WindowHex)
        $pal.WindowTextBrush    = $conv.ConvertFromString($pal.WindowTextHex)
        $pal.ControlBrush       = $conv.ConvertFromString($pal.ControlHex)
        $pal.ControlTextBrush   = $conv.ConvertFromString($pal.ControlTextHex)
        $pal.HighlightBrush     = $conv.ConvertFromString($pal.HighlightHex)
        $pal.HighlightTextBrush = $conv.ConvertFromString($pal.HighlightTextHex)
        $pal.GrayTextBrush      = $conv.ConvertFromString($pal.GrayTextHex)
    } catch { }
    return $pal
}


# ---------------------------------------------------------------------
#  3.1.0: What's new, once per toolkit version. Never on first run
#  (the welcome screen is shown first; dismissing it records this
#  version so What's new does not appear right after welcome).
# ---------------------------------------------------------------------
$global:TK.LastSeenVersionFlagName = 'last-seen-version.txt'
$global:TK.WhatsNewTitle = "What's new in this version"

function Get-LastSeenVersionFlagPath {
    try {
        $r = Get-PrefReportsRoot
        if (-not $r) { return '' }
        return (Join-Path $r $global:TK.LastSeenVersionFlagName)
    } catch { return '' }
}

function Get-LastSeenToolkitVersion {
    try {
        $p = Get-LastSeenVersionFlagPath
        if (-not $p -or -not (Test-Path -LiteralPath $p -PathType Leaf -ErrorAction Stop)) { return '' }
        return (Get-PrefFileValue ([IO.File]::ReadAllText($p, (New-Object Text.ASCIIEncoding))))
    } catch { return '' }
}

function Set-LastSeenToolkitVersion([string]$Version) {
    try {
        if (-not $Version) { $Version = [string]$global:TK.Version }
        $p = Get-LastSeenVersionFlagPath
        if (-not $p) { return $false }
        return (Write-PrefFile $p $Version)
    } catch { return $false }
}

function Test-ShouldShowWhatsNew {
    # First run (welcome not yet seen) must never show What's new.
    try { if (-not (Test-WelcomeSeen)) { return $false } } catch { return $false }
    $seen = Get-LastSeenToolkitVersion
    if (-not $seen) { return $true }
    return ($seen -ne [string]$global:TK.Version)
}

function Get-WhatsNewText {
    $nl = [Environment]::NewLine
    $lines = @(
        ("What's new in PC Tune-up Toolkit v" + $global:TK.Version + '.'),
        'Simple mode now uses a specific button label on every Needs attention row, and a one-line note about what happens before you confirm. Fix all safe ones runs only low-risk, undoable settings after one confirm; deletes and other risky steps stay on their own confirms. After those fixes you get a short results screen, and you can undo an item from this session without opening Undo Centre first.',
        'The check now shows readable progress, such as Checking drives... (4 of 12), so the window does not look frozen. Advanced groups cards into Speed, Storage, Security, Network and Other, with a search box. A Dark mode toggle (red accent kept) remembers your choice in a Prefs folder next to the app, not in Reports, and High Contrast still wins when Windows High Contrast is on.',
        'Nothing was changed on this PC just to show this note. You can close it; it will not be shown again until a newer toolkit version.'
    )
    return ($lines -join ($nl + $nl))
}

function Dismiss-WhatsNew {
    return (Set-LastSeenToolkitVersion $global:TK.Version)
}

# ---------------------------------------------------------------------
#  3.1.0: limited mode when not admin. Elevation is the official
#  Run as administrator prompt only, once per click, no loop.
# ---------------------------------------------------------------------
$global:TK.ElevationPromptCount = 0

function Get-NeedsAdminFeatureList {
    return @(
        'Windows system files (DISM / SFC)',
        'Reclaimable Windows files',
        'Turning Windows Recovery on',
        'Making a wireless network report',
        'Restarting the Print Spooler',
        'Clearing the print queue',
        'Making a restore point',
        'Safe cleanup steps that need admin',
        'Some drive health counters',
        'Some boot log details'
    )
}

function Get-NeedsAdminCardTitles($Cards) {
    $names = New-Object System.Collections.ArrayList
    foreach ($c in @($Cards)) {
        if (-not $c) { continue }
        $need = $false
        $title = ''
        if ($c -is [hashtable]) {
            if ($c.ContainsKey('NeedsAdmin')) { $need = [bool]$c.NeedsAdmin }
            if ($c.ContainsKey('Title')) { $title = [string]$c.Title }
            $lvl = ''
            if ($c.ContainsKey('Level')) { $lvl = [string]$c.Level }
            if ($lvl -match '(?i)needs admin') { $need = $true }
        } else {
            if ($c.PSObject.Properties['NeedsAdmin']) { $need = [bool]$c.NeedsAdmin }
            if ($c.PSObject.Properties['Title']) { $title = [string]$c.Title }
            if ($c.PSObject.Properties['Level'] -and ([string]$c.Level -match '(?i)needs admin')) { $need = $true }
        }
        if ($need -and $title -and (@($names) -notcontains $title)) { [void]$names.Add($title) }
    }
    return @($names)
}

function Get-LimitedModeText([bool]$IsAdmin, $Cards = $null) {
    if ($IsAdmin) { return '' }
    $note = Get-StandardUserNote $false
    $fromCards = @(Get-NeedsAdminCardTitles $Cards)
    if ($fromCards.Count -gt 0) {
        $list = ($fromCards -join ', ')
        return ($note + ' These cards needed administrator rights on the last check: ' + $list + '.')
    }
    $list = (Get-NeedsAdminFeatureList) -join '; '
    return ($note + ' These checks or actions need administrator rights: ' + $list + '.')
}

function Get-ToolkitLaunchPath([string]$Root = '') {
    if (-not $Root) {
        try { $Root = [string]$global:TK.Root } catch { $Root = '' }
    }
    if (-not $Root) { return $null }
    $exe = Join-Path $Root 'PC Tune-up Toolkit.exe'
    if (Test-Path -LiteralPath $exe -PathType Leaf -ErrorAction SilentlyContinue) {
        return [pscustomobject]@{ Kind = 'exe'; Path = $exe; Arguments = '' }
    }
    $gui = Join-Path $Root 'Toolkit\Gui.ps1'
    if (-not (Test-Path -LiteralPath $gui -PathType Leaf -ErrorAction SilentlyContinue)) {
        $gui = Join-Path $Root (Join-Path 'Toolkit' 'Gui.ps1')
    }
    if ($env:SystemRoot) {
        $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    } else {
        $ps = 'powershell'
    }
    $psArgs = '-NoProfile -STA -ExecutionPolicy Bypass -File "' + $gui + '"'
    return [pscustomobject]@{ Kind = 'gui'; Path = $ps; Arguments = $psArgs }
}

# Starts one official RunAs prompt. Does not loop. Returns a result object.
# Callers must not call this again automatically after a decline.
function Start-ToolkitElevated([string]$Root = '', [switch]$Force) {
    $r = [pscustomobject]@{
        Started      = $false
        Declined     = $false
        AlreadyAdmin = $false
        Called       = $false
        Message      = ''
    }
    try { if (Test-IsAdmin) { $r.AlreadyAdmin = $true; $r.Message = 'Already running as administrator.'; return $r } } catch { }
    $plan = Get-ToolkitLaunchPath $Root
    if (-not $plan -or -not $plan.Path) {
        $r.Message = 'The toolkit folder was not found, so Restart as admin was not started.'
        return $r
    }
    $script:ElevationPromptCount = [int]$global:TK.ElevationPromptCount
    $global:TK.ElevationPromptCount = [int]$global:TK.ElevationPromptCount + 1
    $r.Called = $true
    try {
        if ($plan.Arguments) {
            Start-Process -FilePath $plan.Path -ArgumentList $plan.Arguments -Verb RunAs -ErrorAction Stop | Out-Null
        } else {
            Start-Process -FilePath $plan.Path -Verb RunAs -ErrorAction Stop | Out-Null
        }
        $r.Started = $true
        $r.Message = 'Windows accepted administrator rights. This window can close.'
    } catch {
        $r.Declined = $true
        $r.Message = 'Admin rights were not given. You can keep using the toolkit in limited mode. This toolkit will not ask again unless you choose Restart as admin.'
    }
    return $r
}


# ---------------------------------------------------------------------
#  3.1.1: Simple / Advanced tab. Missing file means Simple (first run).
# ---------------------------------------------------------------------
$global:TK.UiTabFlagName = 'ui-tab.txt'
$global:TK.UiTabSimple = 'simple'
$global:TK.UiTabAdvanced = 'advanced'

function Get-UiTabFlagPath {
    try {
        $r = Get-PrefReportsRoot
        if (-not $r) { return '' }
        return (Join-Path $r $global:TK.UiTabFlagName)
    } catch { return '' }
}

function Get-UiTab {
    try {
        $p = Get-UiTabFlagPath
        if (-not $p -or -not (Test-Path -LiteralPath $p -PathType Leaf -ErrorAction Stop)) { return $global:TK.UiTabSimple }
        $v = Get-PrefFileValue ([IO.File]::ReadAllText($p, (New-Object Text.ASCIIEncoding)))
        if ($v -eq $global:TK.UiTabAdvanced) { return $global:TK.UiTabAdvanced }
        return $global:TK.UiTabSimple
    } catch { return $global:TK.UiTabSimple }
}

function Set-UiTab([string]$Tab) {
    try {
        if ($Tab -ne $global:TK.UiTabAdvanced) { $Tab = $global:TK.UiTabSimple }
        $p = Get-UiTabFlagPath
        if (-not $p) { return $false }
        return (Write-PrefFile $p $Tab)
    } catch { return $false }
}

function Test-IsUiTabSimple {
    return ((Get-UiTab) -ne $global:TK.UiTabAdvanced)
}

# Simple-view grouping: Needs attention = Look + Attention (same count as
# "a few things to look at"). Good cards are the passing group. Unknown
# and Info are never called "looks good"; they sit in a separate list.
function Split-SimpleHealthCards($Cards) {
    $needs = New-Object System.Collections.ArrayList
    $good = New-Object System.Collections.ArrayList
    $other = New-Object System.Collections.ArrayList
    foreach ($c in @($Cards)) {
        if (-not $c) { continue }
        $lv = ''
        if ($c -is [hashtable]) {
            if ($c.ContainsKey('Level')) { $lv = [string]$c.Level }
        } elseif ($c.PSObject.Properties['Level']) { $lv = [string]$c.Level }
        elseif ($c.PSObject.Properties['Tag']) { $lv = [string]$c.Tag }
        $kind = 'Look'
        try { if (Get-Command Get-GlanceKind -ErrorAction SilentlyContinue) { $kind = Get-GlanceKind $lv } } catch { }
        if ($kind -eq 'Skip') { continue }
        elseif ($kind -eq 'Good') { [void]$good.Add($c) }
        elseif ($kind -eq 'Attention' -or $kind -eq 'Look') { [void]$needs.Add($c) }
        else { [void]$other.Add($c) }
    }
    return [pscustomobject]@{ Needs = @($needs); Good = @($good); Other = @($other) }
}

# ---------------------------------------------------------------------
#  3.6.0: honest checkup groups. Split-SimpleHealthCards above is kept
#  for older tests (Needs = Look + Attention). The Simple view uses
#  Get-SimpleCheckupSplit so harmless items never count as problems.
# ---------------------------------------------------------------------
function Test-IsReclaimOnlySpaceCard($Card) {
    $title = ''
    $text = ''
    try { $title = [string](Get-SimpleCardTitle $Card) } catch { }
    try { $text = [string](Get-SimpleCardBodyText $Card) } catch { try { $text = [string](Get-CardTextFromObject $Card) } catch { } }
    if ($title -notmatch '(?i)^(disk space|storage|temporary files|temp files)$') { return $false }
    if ($title -match '(?i)^(temporary files|temp files)$') { return $true }
    if ($text -match '(?i)nearly full|slows down|updates can fail') { return $false }
    if ($text -match '(?i)(\d+(?:\.\d+)?)\s*%') {
        try {
            $pct = [double]$Matches[1]
            if ($pct -lt 20) { return $false }
        } catch { }
    }
    if ($text -match '(?i)can be cleaned|can be reclaimed|can be removed|temporary files') { return $true }
    return $false
}

function Test-IsKnownHarmlessDeviceCard($Card) {
    $title = ''
    $text = ''
    try { $title = [string](Get-SimpleCardTitle $Card) } catch { }
    try { $text = [string](Get-SimpleCardBodyText $Card) } catch { try { $text = [string](Get-CardTextFromObject $Card) } catch { } }
    if ($title -match '(?i)synthetic gamepad') { return $true }
    $hay = ($title + ' ' + $text)
    if ($hay -match '(?i)synthetic gamepad') { return $true }
    if ($title -match '(?i)^devices$') {
        if ($hay -match '(?i)known harmless|safe to ignore|no real problem devices') { return $true }
        $kind = 'Look'
        try { if (Get-Command Get-GlanceKind -ErrorAction SilentlyContinue) { $kind = Get-GlanceKind (Get-SimpleCardOptionalString $Card 'Level') } } catch { }
        if ($kind -eq 'Good' -or $kind -eq 'Info') { return $true }
    }
    return $false
}

function Test-IsNormalInventoryCard($Card) {
    $title = ''
    $level = ''
    try { $title = [string](Get-SimpleCardTitle $Card) } catch { }
    try { $level = Get-SimpleCardOptionalString $Card 'Level' } catch { }
    $kind = 'Look'
    try { if (Get-Command Get-GlanceKind -ErrorAction SilentlyContinue) { $kind = Get-GlanceKind $level } } catch { }
    if ($title -match '(?i)^(where the space goes|downloads and personal folders|downloads|personal folders|time since (last )?restart|uptime)$') { return $true }
    if ($title -match '(?i)^(audio|printers|bluetooth|cameras?|devices|windows support)$' -and ($kind -eq 'Good' -or $kind -eq 'Info')) { return $true }
    if ($title -match '(?i)^admin-only space checks$' -and $kind -ne 'Attention') { return $true }
    return $false
}

function Test-IsHarmlessSimpleCard($Card) {
    if (-not $Card) { return $false }
    if (Test-IsKnownHarmlessDeviceCard $Card) { return $true }
    if (Test-IsReclaimOnlySpaceCard $Card) { return $true }
    if (Test-IsNormalInventoryCard $Card) { return $true }
    return $false
}

function Test-IsProtectedSuggestion([string]$Title, [string]$Action = '', [string]$Text = '') {
    $hay = (([string]$Title) + ' ' + ([string]$Action) + ' ' + ([string]$Text))
    if (-not $hay.Trim()) { return $false }
    # Built-in: common launchers, worlds, WebView2, wallpaper files (never remove).
    if ($hay -match '(?i)league of legends|leagueclient|\btft\b|teamfight tactics|riot client|riot games') { return $true }
    if ($hay -match '(?i)escape from tarkov|bsglauncher|bsg launcher|battlestate') { return $true }
    if ($hay -match '(?i)\bsteam\b|steamapps|epic games launcher|epicgameslauncher|battle\.net|blizzard') { return $true }
    if ($hay -match '(?i)ea desktop|\bea app\b|electronic arts|\borigin\b|ubisoft|\buplay\b|gog galaxy|\bgog\b|rockstar|\bxbox\b') { return $true }
    if ($hay -match '(?i)\.minecraft|\bminecraft\b') { return $true }
    if ($hay -match '(?i)webview2|edge webview') { return $true }
    if ($hay -match '(?i)wallpaper\.jpg|wallpaper\.png|\\Microsoft\\Windows\\Themes\\') { return $true }
    try {
        if ($global:TK.PathNeverTouch -and ($hay -match $global:TK.PathNeverTouch)) { return $true }
        if ($global:TK.StartupKeep -and ($hay -match $global:TK.StartupKeep)) { return $true }
    } catch { }
    try {
        foreach ($it in @($global:TK.NeverTouchUserItems)) {
            if (-not $it -or -not $it.Pattern) { continue }
            if ($hay -match [regex]::Escape([string]$it.Pattern)) { return $true }
        }
    } catch { }
    # Only real path-shaped values go to Test-IsProtectedPath. A title/action
    # haystack such as "USB power saving apply:usb-suspend-off on" is not a
    # path: GetFullPath throws on the colon, and the catch would mark every
    # apply:/open: action as protected.
    try {
        if (Get-Command Test-IsProtectedPath -ErrorAction SilentlyContinue) {
            foreach ($candidate in @($Title, $Text)) {
                $c = [string]$candidate
                if ($c -match '^[A-Za-z]:\\' -or $c -match '\\') {
                    if (Test-IsProtectedPath $c) { return $true }
                }
            }
        }
    } catch { }
    return $false
}

function Get-SimpleVerdictText([int]$FixCount, [int]$LookCount) {
    if ($FixCount -le 0 -and $LookCount -le 0) { return 'Your PC looks healthy' }
    if ($FixCount -le 0) {
        if ($LookCount -eq 1) { return '1 thing worth a look' }
        return ([string]$LookCount + ' things worth a look')
    }
    if ($FixCount -eq 1) { return '1 thing worth fixing' }
    return ([string]$FixCount + ' things worth fixing')
}

function Get-SimpleCheckupGroup($Card) {
    if (-not $Card) { return '' }
    $lv = ''
    try { $lv = Get-SimpleCardOptionalString $Card 'Level' } catch { }
    $kind = 'Look'
    try { if (Get-Command Get-GlanceKind -ErrorAction SilentlyContinue) { $kind = Get-GlanceKind $lv } } catch { }
    if ($kind -eq 'Skip') { return '' }
    if (Test-IsHarmlessSimpleCard $Card) { return 'Fine' }
    if ($kind -eq 'Attention') { return 'Fix' }
    if ($kind -eq 'Look') { return 'Look' }
    # Good, Info, and not-read/unknown stay in Fine so unread checks are not
    # counted as problems on a healthy or new PC.
    return 'Fine'
}

function Get-SimpleCheckupSplit($Cards) {
    $fix = New-Object System.Collections.ArrayList
    $look = New-Object System.Collections.ArrayList
    $fine = New-Object System.Collections.ArrayList
    foreach ($c in @($Cards)) {
        if (-not $c) { continue }
        $g = Get-SimpleCheckupGroup $c
        if ($g -eq 'Fix') { [void]$fix.Add($c) }
        elseif ($g -eq 'Look') { [void]$look.Add($c) }
        elseif ($g -eq 'Fine') { [void]$fine.Add($c) }
    }
    $verdict = Get-SimpleVerdictText @($fix).Count @($look).Count
    return [pscustomobject]@{ Fix = @($fix); Look = @($look); Fine = @($fine); Verdict = $verdict }
}

function Get-SimpleFixLines($Spec) {
    $act = ''
    $what = ''
    if ($Spec) {
        try { $act = [string]$Spec.Action } catch { }
        try { $what = [string]$Spec.WhatHappens } catch { }
    }
    $changes = $what
    if (-not $changes) { $changes = 'Nothing is changed until you confirm.' }
    if ($changes -notmatch '(?i)^what this changes:') { $changes = 'What this changes: ' + $changes }
    $canUndo = $true
    $undo = 'Can be undone: Yes. This is a setting change you can reverse from this window or from Windows Settings.'
    if ($act -match '(?i)go-clean|windowsold|recycle|uninstall|printqueue|printdelete|chromeai|hiber') {
        $canUndo = $false
        $undo = 'Can be undone: No. Deleted or uninstalled items cannot be restored.'
    } elseif ($act -match '(?i)^open:') {
        $canUndo = $true
        $undo = 'Can be undone: Nothing is changed until you change it in the Windows page that opens.'
    } elseif ($act -match '(?i)confirm-restart') {
        $canUndo = $false
        $undo = 'Can be undone: No. A restart cannot be undone, but this toolkit does not change your files.'
    } elseif ($act -match '(?i)restart-admin') {
        $canUndo = $true
        $undo = 'Can be undone: No setting is changed until you click Yes on the Windows prompt. If you click No, this window stays open in limited mode.'
    } elseif ($Spec -and $Spec.PSObject.Properties['Irreversible'] -and [bool]$Spec.Irreversible) {
        $canUndo = $false
        $undo = 'Can be undone: No.'
    }
    return [pscustomobject]@{ Changes = $changes; Undo = $undo; CanUndo = [bool]$canUndo }
}

function Test-SimpleNeedRequiresTick($Spec) {
    if (-not $Spec) { return $false }
    $act = ''
    try { $act = [string]$Spec.Action } catch { }
    if (-not $act) { return $false }
    if ($act -match '(?i)^open:') { return $false }
    if ($act -match '(?i)^restart-admin$') { return $false }
    if ($act -match '(?i)^(apply:|go-clean|review-startup|confirm-restart|uninstall|fix:)') { return $true }
    return $true
}

function Test-SimpleCanApply($Spec, [bool]$Ticked) {
    if (-not $Spec -or -not $Spec.Action) { return $false }
    if ((Test-SimpleNeedRequiresTick $Spec) -and (-not $Ticked)) { return $false }
    return $true
}

function Get-SimplePrimaryButton($Card) {
    $btns = @()
    if ($Card -is [hashtable]) {
        if ($Card.ContainsKey('Buttons')) { $btns = @($Card.Buttons) }
    } elseif ($Card -and $Card.PSObject.Properties['Buttons']) { $btns = @($Card.Buttons) }
    $btns = @($btns | Where-Object { $_ })
    if ($btns.Count -gt 0) { return $btns[0] }
    $need = $false
    if ($Card -is [hashtable]) {
        if ($Card.ContainsKey('NeedsAdmin')) { $need = [bool]$Card.NeedsAdmin }
    } elseif ($Card -and $Card.PSObject.Properties['NeedsAdmin']) { $need = [bool]$Card.NeedsAdmin }
    $isAdmin = $false
    try { $isAdmin = [bool](Test-IsAdmin) } catch { }
    if ($need -and -not $isAdmin) {
        return @{ Text = 'Restart as admin'; Action = 'restart-admin'; Kind = 'outline' }
    }
    return $null
}

# ---------------------------------------------------------------------
#  3.2.0: Simple action labels, Fix all safe ones, scan progress,
#  session undo, Dark mode prefs (not in Reports), Advanced filter.
#  3.3.0: honest Clean up labels, short Simple wording, real next steps,
#  temporary-profile check (report-only).
$global:TK.SimpleOfflineUpdatesLine = 'This check did not look online for new updates. Use Check for pending updates if you want to.'
$global:TK.SimpleLimitedModeLine = 'A few checks and fixes, such as restore points, need administrator rights. Restart as admin asks Windows once. If you say No, every read-only check and every Settings button still works.'
$global:TK.WindowsBackupHelp = 'https://support.microsoft.com/en-us/windows/experience/backup-recovery/back-up-and-restore-with-windows-backup'
$global:TK.PersonalFolderLabels = @('Downloads', 'Desktop', 'Documents', 'Pictures', 'Videos', 'Music')
$global:TK.TempProfileEventDays = 14
# ---------------------------------------------------------------------
$global:TK.UiPrefsDirName = 'Prefs'
$global:TK.DarkModeFlagName = 'dark-mode.txt'
$global:TK.DarkModeOn = 'dark'
$global:TK.DarkModeOff = 'light'
$global:TK.HealthScanStepCount = 12

function Get-UiPrefsRoot {
    try {
        if ($global:TK.PrefReports) {
            return (Join-Path ([string]$global:TK.PrefReports) $global:TK.UiPrefsDirName)
        }
        if ($global:TK.Root) { return (Join-Path $global:TK.Root $global:TK.UiPrefsDirName) }
    } catch { }
    return ''
}

function Get-DarkModeFlagPath {
    try {
        $r = Get-UiPrefsRoot
        if (-not $r) { return '' }
        return (Join-Path $r $global:TK.DarkModeFlagName)
    } catch { return '' }
}

function Get-DarkModePref {
    try {
        $p = Get-DarkModeFlagPath
        if (-not $p -or -not (Test-Path -LiteralPath $p -PathType Leaf -ErrorAction SilentlyContinue)) { return $global:TK.DarkModeOff }
        $raw = Get-PrefFileValue ([IO.File]::ReadAllText($p, (New-Object Text.ASCIIEncoding)))
        if ($raw.ToLowerInvariant() -eq $global:TK.DarkModeOn) { return $global:TK.DarkModeOn }
        return $global:TK.DarkModeOff
    } catch { return $global:TK.DarkModeOff }
}

function Set-DarkModePref([string]$Mode) {
    $want = $global:TK.DarkModeOff
    if ([string]$Mode -eq $global:TK.DarkModeOn) { $want = $global:TK.DarkModeOn }
    $p = Get-DarkModeFlagPath
    if (-not $p) { return $false }
    try {
        $dir = Split-Path -Parent $p
        if (-not (Test-Path -LiteralPath $dir -PathType Container -ErrorAction SilentlyContinue)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        return [bool](Write-PrefFile $p $want)
    } catch { return $false }
}

function Test-IsDarkModePreferred {
    return ((Get-DarkModePref) -eq $global:TK.DarkModeOn)
}

function Get-EffectiveUiTheme {
    try {
        if (Get-Command Test-IsHighContrast -ErrorAction SilentlyContinue) {
            if (Test-IsHighContrast) { return 'contrast' }
        }
    } catch { }
    try {
        $pal = $null
        if (Get-Command Get-HighContrastPalette -ErrorAction SilentlyContinue) { $pal = Get-HighContrastPalette }
        if ($pal -and $pal.WindowBrush) { return 'contrast' }
    } catch { }
    if (Test-IsDarkModePreferred) { return 'dark' }
    return 'light'
}

function Test-IsSelfTestUiPrefContent([string]$Name, [string]$Text) {
    $leaf = [IO.Path]::GetFileName($Name)
    if ($leaf -ne $global:TK.DarkModeFlagName) { return $false }
    $t = [string]$Text
    if ($t -match ('(?i)' + [regex]::Escape($global:TK.SelfTestPrefMarker))) { return $true }
    return $false
}

function Clear-StraySelfTestUiPrefs([string]$PrefsRoot) {
    $removed = New-Object System.Collections.ArrayList
    if (-not $PrefsRoot) { return @() }
    try {
        if (-not (Test-Path -LiteralPath $PrefsRoot -PathType Container -ErrorAction SilentlyContinue)) { return @() }
    } catch { return @() }
    $p = Join-Path $PrefsRoot $global:TK.DarkModeFlagName
    try {
        if (-not (Test-Path -LiteralPath $p -PathType Leaf -ErrorAction SilentlyContinue)) { return @() }
        $raw = [IO.File]::ReadAllText($p, (New-Object Text.ASCIIEncoding))
        if (-not (Test-IsSelfTestUiPrefContent $p $raw)) { return @() }
        Remove-Item -LiteralPath $p -Force -ErrorAction Stop
        [void]$removed.Add($global:TK.DarkModeFlagName)
    } catch { }
    return @($removed)
}

function Get-HealthScanStepDefs {
    return @(
        [pscustomobject]@{ Label = 'Checking system info'; Match = 'Reading system info' },
        [pscustomobject]@{ Label = 'Checking drives'; Match = 'Reading drives' },
        [pscustomobject]@{ Label = 'Checking startup apps'; Match = 'Reading startup apps' },
        [pscustomobject]@{ Label = 'Measuring temp files'; Match = 'Measuring temp files|Measuring Windows Update leftovers' },
        [pscustomobject]@{ Label = 'Checking browsers'; Match = 'Checking browsers' },
        [pscustomobject]@{ Label = 'Checking security'; Match = 'Checking security status' },
        [pscustomobject]@{ Label = 'Checking battery'; Match = 'Checking battery|Reading sleep, wake' },
        [pscustomobject]@{ Label = 'Checking apps'; Match = 'Checking installed extra apps|unexpected remote-access' },
        [pscustomobject]@{ Label = 'Checking crashes and devices'; Match = 'Reading recent crashes|Reading crashes, freezes|Reading printers|Reading device encryption' },
        [pscustomobject]@{ Label = 'Measuring disk space'; Match = 'Measuring where the disk space' },
        [pscustomobject]@{ Label = 'Checking Windows settings'; Match = "Reading Windows'|Reading Fast Startup|Reading antivirus|Reading Memory Diagnostic|Reading OneDrive|Reading File History|Reading work or school|Reading Windows support" },
        [pscustomobject]@{ Label = 'Finishing the check'; Match = 'Finished the check|Writing the report|Saving the report' }
    )
}

# 3.9.0-public: what the Simple tab's Check my PC looks at, shown before it runs. Each line names the scan
# step it belongs to (Get-HealthScanStepDefs), so the list follows the real quick check (Get-Snapshot -Lite:
# no online update search, no extra-app list, no speed test). It is a list only: nothing to tick here.
function Get-SimpleCheckPreview {
    return @(
        [pscustomobject]@{ Step = 'Checking system info'; Text = 'Windows version, processor, memory and time since the last restart' },
        [pscustomobject]@{ Step = 'Checking drives'; Text = 'Drives: free space and drive health' },
        [pscustomobject]@{ Step = 'Checking startup apps'; Text = 'Apps that start with Windows' },
        [pscustomobject]@{ Step = 'Measuring temp files'; Text = 'Temp files and browser caches (sizes only)' },
        [pscustomobject]@{ Step = 'Checking browsers'; Text = 'Browsers: extensions, homepage and search settings' },
        [pscustomobject]@{ Step = 'Checking security'; Text = 'Antivirus, real-time protection and firewall' },
        [pscustomobject]@{ Step = 'Checking battery'; Text = 'Battery, sleep and wake' },
        [pscustomobject]@{ Step = 'Checking apps'; Text = 'Unexpected remote-access apps and browser hijacks' },
        [pscustomobject]@{ Step = 'Checking crashes and devices'; Text = 'Recent crashes and freezes, problem devices, printers, audio and Bluetooth, and device encryption status (never the key)' },
        [pscustomobject]@{ Step = 'Measuring disk space'; Text = 'Where the disk space goes (a list only)' },
        [pscustomobject]@{ Step = 'Checking Windows settings'; Text = 'Windows settings such as Fast Startup, restore points, OneDrive folders, File History and support dates' }
    )
}
$global:TK.SimpleCheckPreviewHead = 'What Check my PC looks at'
$global:TK.SimpleCheckPreviewNote = 'It only reads. Nothing is changed or uploaded, and it does not go online to look for updates.'

function Format-HealthScanProgress([int]$Index, [int]$Total, [string]$Label) {
    $lab = ([string]$Label).Trim().TrimEnd('.')
    if (-not $lab) { $lab = 'Checking this PC' }
    $n = $Total
    if ($n -lt 1) { $n = $global:TK.HealthScanStepCount }
    $i = $Index
    if ($i -lt 1) { $i = 1 }
    return ($lab + '... (' + $i + ' of ' + $n + ')')
}

function Resolve-HealthScanProgress([string]$LogLine) {
    $line = ([string]$LogLine) -replace '^\[(OK|!|X)\]\s*', ''
    $defs = @(Get-HealthScanStepDefs)
    $total = $defs.Count
    for ($i = 0; $i -lt $total; $i++) {
        if ($line -match $defs[$i].Match) {
            return (Format-HealthScanProgress ($i + 1) $total $defs[$i].Label)
        }
    }
    return $null
}

function Get-SimpleCardOptionalString($Card, [string]$Name) {
    try {
        if ($Card -is [hashtable]) {
            if ($Card.ContainsKey($Name) -and $null -ne $Card[$Name] -and [string]$Card[$Name]) { return [string]$Card[$Name] }
        } elseif ($Card -and $Card.PSObject.Properties[$Name] -and $null -ne $Card.$Name -and [string]$Card.$Name) {
            return [string]$Card.$Name
        }
    } catch { }
    return ''
}

function Get-SimpleCardBodyText($Card) {
    $simple = Get-SimpleCardOptionalString $Card 'SimpleText'
    if ($simple) { return $simple }
    $share = Get-SimpleCardOptionalString $Card 'ShareText'
    if ($share) { return $share }
    try { return [string](Get-CardTextFromObject $Card) } catch { return '' }
}

function Get-SimpleSizePhrase($Card) {
    $title = ''
    try { $title = [string](Get-CardTitleFromObject $Card) } catch { }
    $parts = New-Object System.Collections.ArrayList
    try { [void]$parts.Add($title) } catch { }
    try { [void]$parts.Add((Get-CardTextFromObject $Card)) } catch { }
    $trySub = ''
    try {
        if ($Card -is [hashtable] -and $Card.ContainsKey('Sub')) { $trySub = [string]$Card.Sub }
        elseif ($Card -and $Card.PSObject.Properties['Sub']) { $trySub = [string]$Card.Sub }
    } catch { }
    if ($trySub) { [void]$parts.Add($trySub) }
    $blob = ($parts -join ' ')
    $rx = [regex]'(?i)(\d{1,3}(?:,\d{3})*(?:\.\d+)?|\d+(?:\.\d+)?)\s*(TB|GB|MB|KB)\b'
    $titleReclaim = [bool]($title -match '(?i)hibernation|chrome ai|recycle bin|leftover windows|windows\.old')
    $fallback = ''
    foreach ($m in $rx.Matches($blob)) {
        $after = ''
        $end = $m.Index + $m.Length
        if ($end -lt $blob.Length) { $after = $blob.Substring($end) }
        $isFree = [bool]($after -match '^\s*free\b')
        if ($isFree) { continue }
        $isReclaim = [bool]($after -match '(?i)^\s*(can be cleaned|can be removed|can be reclaimed)\b')
        if (-not $isReclaim) {
            $before = ''
            if ($m.Index -gt 0) { $before = $blob.Substring([Math]::Max(0, $m.Index - 40), [Math]::Min(40, $m.Index)) }
            if ($before -match '(?i)(reclaimable|labeled estimate|worth about|about)\s*$') { $isReclaim = $true }
        }
        $n = $m.Groups[1].Value -replace ',', ''
        $phrase = ($n + ' ' + $m.Groups[2].Value)
        if ($isReclaim) { return $phrase }
        if (-not $isFree -and $titleReclaim -and -not $fallback) { $fallback = $phrase }
    }
    return $fallback
}

function Get-SimpleCardTitle($Card) {
    try { return (Get-CardTitleFromObject $Card) } catch { return '' }
}

function Test-IsSimpleProtectedOrDeleteAction([string]$Action, [string]$Title) {
    $a = ([string]$Action).ToLowerInvariant()
    $t = ([string]$Title).ToLowerInvariant()
    if ($a -match 'go-clean|windowsold|recycle|uninstall|hiber|chromeai|chrome-ai|smb|printdelete|printqueue|spooler|dism|sfc|memdiag|winre') { return $true }
    if ($t -match 'windows\.old|recycle bin|hibernation|chrome ai|uninstall') { return $true }
    return $false
}

function Get-SimpleWhatHappens([string]$Action, [string]$Title) {
    switch -Regex ($Action) {
        '^apply:restore-on$' { return 'Turns System Restore on for the system drive. You can undo this from this window. Games, saves and wallpaper are not touched.' }
        '^apply:usb-suspend-off$' { return 'Turns off USB selective suspend while this PC is plugged in. You can undo this from this window.' }
        '^apply:mouse-accel-off$|^fix:mouseaccel$' { return 'Turns off Enhance pointer precision. You can undo this from this window.' }
        '^apply:fast-startup-off$' { return 'Turns off Fast Startup so Shut down is a full shut down. You can undo this from this window.' }
        '^go-clean$' { return 'Opens Clean & speed up so you can choose what to remove. Games, saves and wallpaper are not touched. Deleted files cannot be restored.' }
        '^review-startup$' { return 'Opens the startup-app list. Nothing changes until you confirm there.' }
        '^restart-admin$' { return 'Asks Windows once for administrator rights. If you say No, this window stays open in limited mode.' }
        '^open:' { return 'Opens this Windows page or tool. This toolkit does not change any setting by itself.' }
        '^confirm-restart$' { return 'Windows will restart after you confirm. Save any work from this session to another drive first; it can be lost when you sign out of a temporary profile. This toolkit never edits your user profile or accounts.' }
        default { return 'You will be asked to confirm before anything is changed.' }
    }
}

function Get-SimpleActionSpec($Card) {
    $title = Get-SimpleCardTitle $Card
    $btn = $null
    try { $btn = Get-SimplePrimaryButton $Card } catch { $btn = $null }
    $text = ''; $act = ''; $kind = 'red'
    if ($btn) {
        if ($btn -is [hashtable]) {
            if ($btn.ContainsKey('Text')) { $text = [string]$btn.Text }
            if ($btn.ContainsKey('Action')) { $act = [string]$btn.Action }
            if ($btn.ContainsKey('Kind') -and $btn.Kind) { $kind = [string]$btn.Kind }
        } else {
            if ($btn.PSObject.Properties['Text']) { $text = [string]$btn.Text }
            if ($btn.PSObject.Properties['Action']) { $act = [string]$btn.Action }
            if ($btn.PSObject.Properties['Kind'] -and $btn.Kind) { $kind = [string]$btn.Kind }
        }
    }
    $needAdmin = $false
    if ($Card -is [hashtable]) {
        if ($Card.ContainsKey('NeedsAdmin')) { $needAdmin = [bool]$Card.NeedsAdmin }
    } elseif ($Card -and $Card.PSObject.Properties['NeedsAdmin']) { $needAdmin = [bool]$Card.NeedsAdmin }
    $safe = $false
    $irreversible = $false
    $needsRestart = $false
    $label = $text
    switch ($title) {
        'Restore points' {
            $label = 'Turn on'; $act = 'apply:restore-on'; $kind = 'red'; $safe = $true; $needAdmin = $true
        }
        'USB power saving' {
            $label = 'Turn off'; $act = 'apply:usb-suspend-off'; $kind = 'red'; $safe = $true
        }
        'Fast Startup' {
            $label = 'Turn off'; $act = 'apply:fast-startup-off'; $kind = 'red'; $safe = $true; $needAdmin = $true
        }
        'Mouse acceleration' {
            $label = 'Turn off'; $act = 'apply:mouse-accel-off'; $kind = 'red'; $safe = $true
        }
        default {
            if ($act -eq 'fix:mouseaccel') { $label = 'Turn off'; $act = 'apply:mouse-accel-off'; $safe = $true }
            elseif ($act -eq 'go-clean') {
                $sz = Get-SimpleSizePhrase $Card
                if ($sz) { $label = 'Clean up ' + $sz } else { $label = 'Free up space' }
                $safe = $false
            }
            elseif ($act -eq 'confirm-restart') {
                if (-not $label -or $label -match '(?i)^clean & speed up$') { $label = 'Restart now' }
                $safe = $false
                $needsRestart = $true
            }
            elseif (-not $label) { $label = 'Review' }
        }
    }
    if (Test-IsSimpleProtectedOrDeleteAction $act $title) { $safe = $false }
    if ($act -match 'windowsold|recycle|uninstall|printqueue') { $irreversible = $true }
    $cardText = ''
    try { $cardText = [string](Get-SimpleCardBodyText $Card) } catch { }
    if (Get-Command Test-IsProtectedSuggestion -ErrorAction SilentlyContinue) {
        if (Test-IsProtectedSuggestion $title $act $cardText) {
            $act = ''
            $label = ''
            $safe = $false
        }
    }
    $what = Get-SimpleWhatHappens $act $title
    return [pscustomobject]@{
        Title          = $title
        Label          = $label
        Action         = $act
        Kind           = $kind
        WhatHappens    = $what
        SafeBatch      = [bool]$safe
        Irreversible   = [bool]$irreversible
        NeedsRestart   = [bool]$needsRestart
        NeedsAdmin     = [bool]$needAdmin
    }
}

function Get-SimpleSafeBatchItems($Cards, [bool]$IsAdmin = $true) {
    $out = New-Object System.Collections.ArrayList
    foreach ($c in @($Cards)) {
        if (-not $c) { continue }
        $lv = ''
        if ($c -is [hashtable]) { if ($c.ContainsKey('Level')) { $lv = [string]$c.Level } }
        elseif ($c.PSObject.Properties['Level']) { $lv = [string]$c.Level }
        $kind = 'Look'
        try { if (Get-Command Get-GlanceKind -ErrorAction SilentlyContinue) { $kind = Get-GlanceKind $lv } } catch { }
        if ($kind -ne 'Look' -and $kind -ne 'Attention') { continue }
        $spec = Get-SimpleActionSpec $c
        if (-not $spec -or -not $spec.SafeBatch) { continue }
        if ($spec.Irreversible) { continue }
        if (Test-IsSimpleProtectedOrDeleteAction $spec.Action $spec.Title) { continue }
        if ($spec.NeedsAdmin -and -not $IsAdmin) { continue }
        [void]$out.Add([pscustomobject]@{ Card = $c; Spec = $spec })
    }
    return @($out)
}

function Format-SimpleFixAllLabel([int]$Count) {
    if ($Count -lt 1) { return 'Apply ticked fixes' }
    return 'Apply ticked fixes'
}

function Format-SimpleFixResultsText($Results) {
    $rows = @($Results | Where-Object { $_ })
    $fixed = @($rows | Where-Object { @('done', 'mocked', 'already') -contains [string]$_.Status }).Count
    $restart = @($rows | Where-Object { $_.NeedsRestart -and @('done', 'mocked', 'already') -contains [string]$_.Status }).Count
    if ($fixed -lt 1) { return 'Nothing was changed.' }
    $t = ('Fixed ' + $fixed)
    if ($restart -eq 1) { $t += ', 1 needs a restart' }
    elseif ($restart -gt 1) { $t += (', ' + $restart + ' need a restart') }
    return $t
}


# ---------------------------------------------------------------------
#  3.5.0: USB repair-drive mode. When started from removable media,
#  checks and reports still work, but every change needs a one-time
#  "Allow changes on this PC" choice for this session. Detection only:
#  this never changes drive letters, never edits policies, and never
#  auto-allows changes.
# ---------------------------------------------------------------------
$global:TK.ForceRepairDrive = $false
$global:TK.RepairDriveAllowChanges = $false
$global:TK.RepairDriveAllowLabel = 'Allow changes on this PC'
$global:TK.RepairDriveBannerText = 'This toolkit was started from a USB drive, so it is in read-only mode. You can check this PC and save reports to the USB stick. Cleanup, gaming fixes, uninstalls, and Simple fixes stay off until you choose Allow changes on this PC. That choice lasts until you close the toolkit.'

function Test-IsRemovableToolkitRoot([string]$Root = '') {
    if (-not $Root) { try { $Root = [string]$global:TK.Root } catch { $Root = '' } }
    if (-not $Root) { return $false }
    try {
        $full = [IO.Path]::GetFullPath($Root)
        if ($full.Length -lt 2 -or $full[1] -ne [char]':') { return $false }
        $di = New-Object IO.DriveInfo (($full.Substring(0, 1)) + ':')
        return ($di.DriveType -eq [IO.DriveType]::Removable)
    } catch { return $false }
}

function Get-RepairDriveStatus([string]$Root = '', [string]$Reports = '') {
    $fromUsb = $false
    try { if ($global:TK.ForceRepairDrive) { $fromUsb = $true } } catch { }
    if (-not $fromUsb) {
        try { $fromUsb = [bool](Test-IsRemovableToolkitRoot $Root) } catch { $fromUsb = $false }
    }
    $allow = $false
    try { if ($global:TK.RepairDriveAllowChanges) { $allow = $true } } catch { }
    if (-not $Reports) { try { $Reports = [string]$global:TK.Reports } catch { $Reports = '' } }
    $writable = $true
    $fallbackText = ''
    try {
        $fr = Get-FirstRunStatus $Root $Reports
        $writable = [bool]$fr.ReportsWritable
        if (-not $writable) {
            foreach ($m in @($fr.Messages)) {
                if ([string]$m -match '(?i)Reports folder could not') { $fallbackText = [string]$m; break }
            }
            if (-not $fallbackText -and @($fr.Messages).Count -gt 0) { $fallbackText = [string]@($fr.Messages)[-1] }
        }
    } catch { }
    $readOnly = $fromUsb -and (-not $allow)
    $fallback = $fromUsb -and (-not $writable)
    $banner = ''
    if ($fromUsb -and $readOnly) { $banner = [string]$global:TK.RepairDriveBannerText }
    elseif ($fromUsb -and $allow) { $banner = 'Changes are allowed on this PC for this session. Reports still save to the USB stick when it can be written.' }
    if ($fallback -and $fallbackText) {
        $banner = ($(if ($banner) { $banner + ' ' } else { '' }) + $fallbackText).Trim()
    }
    return [pscustomobject]@{
        FromRemovable   = [bool]$fromUsb
        AllowChanges    = [bool]$allow
        ReadOnly        = [bool]$readOnly
        ReportsWritable = [bool]$writable
        Fallback        = [bool]$fallback
        Banner          = [string]$banner
        AllowLabel      = [string]$global:TK.RepairDriveAllowLabel
    }
}

function Set-RepairDriveAllowChanges([bool]$Allow = $true) {
    $global:TK.RepairDriveAllowChanges = [bool]$Allow
}

function Test-IsRepairDriveReadOnly {
    try {
        $s = Get-RepairDriveStatus
        return [bool]$s.ReadOnly
    } catch { return $false }
}

# 3.8.0: true when never-touch.txt/json cannot be read, so every change
# except Undo (and a restart the user asks for) is refused.
function Test-IsNeverTouchChangeBlocked([string]$What = '') {
    $p = ''
    try { $p = Get-NeverTouchProblem } catch { $p = '' }
    if (-not $p) { return $false }
    if ($What -match '(?i)^(undo|restart)') { return $false }
    return $true
}

function Test-IsGuiChangeTask([string]$Task) {
    $t = [string]$Task
    return (@('cleanup', 'gamingfix', 'undoids', 'undo', 'uninstall', 'gpuprefapply', 'appdataremove', 'winreenable', 'printerspooler', 'printerqueue') -contains $t)
}

function Confirm-TextChangesAllowed([string]$What = '') {
    $ntBlock = ''
    try { $ntBlock = Get-NeverTouchBlockedText } catch { $ntBlock = '' }
    if ($ntBlock -and -not ($What -match '(?i)^(undo|restart)')) {
        if (Get-Command Write-Warn -ErrorAction SilentlyContinue) { Write-Warn $ntBlock }
        return $false
    }
    if (-not (Test-IsRepairDriveReadOnly)) { return $true }
    try { if ($script:SelfTest) { return $false } } catch { }
    $st = $null
    try { $st = Get-RepairDriveStatus } catch { }
    $banner = ''
    if ($st) { $banner = [string]$st.Banner }
    if (-not $banner) { $banner = [string]$global:TK.RepairDriveBannerText }
    if (Get-Command Write-Warn -ErrorAction SilentlyContinue) { Write-Warn $banner }
    $q = 'Allow changes on this PC for this session?'
    if ($What) { $q = 'Allow changes on this PC for this session, so you can ' + $What + '?' }
    $yes = $false
    try { $yes = [bool](Read-YesNo $q $false) } catch { $yes = $false }
    if ($yes) { Set-RepairDriveAllowChanges $true; return $true }
    return $false
}

function Test-IsToolkitApplyBlocked {
    try { if ($script:SelfTest) { return $true } } catch { }
    try {
        if (Get-Variable -Name sync -Scope Script -ErrorAction SilentlyContinue) {
            if ($script:sync -and $script:sync.ContainsKey('ReadOnly') -and $script:sync.ReadOnly) { return $true }
        }
    } catch { }
    try { if ($sync -and $sync.ContainsKey('ReadOnly') -and $sync.ReadOnly) { return $true } } catch { }
    try { if (Test-IsRepairDriveReadOnly) { return $true } } catch { }
    return $false
}

function Get-LatestUndoEntry {
    try {
        if (-not $global:TK.UndoFile -or -not (Test-Path -LiteralPath $global:TK.UndoFile -PathType Leaf -ErrorAction SilentlyContinue)) { return $null }
        $list = @(Read-Json $global:TK.UndoFile | Where-Object { $_ })
        if ($list.Count -lt 1) { return $null }
        return $list[-1]
    } catch { return $null }
}

function Test-HealthCardMatchesFilter($Card, [string]$Query) {
    $q = ([string]$Query).Trim()
    if (-not $q) { return $true }
    $title = ''
    $text = ''
    try { $title = Get-CardTitleFromObject $Card } catch { }
    try { $text = Get-CardTextFromObject $Card } catch { }
    $group = ''
    try { $group = Get-HealthCardGroupName $title } catch { }
    $blob = (($title + ' ' + $text + ' ' + $group)).ToLowerInvariant()
    return $blob.Contains($q.ToLowerInvariant())
}

function Select-HealthCardsByFilter($Cards, [string]$Query) {
    $out = New-Object System.Collections.ArrayList
    foreach ($c in @($Cards)) {
        if (Test-HealthCardMatchesFilter $c $Query) { [void]$out.Add($c) }
    }
    return @($out)
}
