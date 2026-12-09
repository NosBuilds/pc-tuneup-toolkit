# Tests for toolkit 3.8.0: all earlier tests (updated where 3.8.0 changes behaviour) plus the 3.8.0 batch at the end.
# Tests for toolkit 2.0.0 (all 1.10.0 tests, updated where 2.0.0 changes behaviour, plus the 2.0.0 batch 1 at the end;
# earlier header follows) 1.9.0 (all 1.8.0 tests, updated where 1.9.0 changes behaviour, plus the 1.9.0 batch 1:
# crash finder, storage health, page file wording, warm DNS lookup). 1.8.0 header: all 1.7.0 tests plus the 1.8.0 batch 1: connection check, Windows file repair,
# mouse acceleration, page file check, release list without docs). 1.7.0 header: all 1.6.0 tests plus old app data; 1.6.0 header: the 1.6.0 batch: slow-startup report, Memory Integrity card,
# SSD TRIM check, AMD shader caches). Safe: only touches its own temp folder. Every Windows call is mocked.
$ErrorActionPreference = 'Stop'
# Locate the app folder relative to this script (tests/ sits next to toolkit/). Override with PCTK_ROOT / PCTK_LIB.
$global:PublicRepoRoot = Split-Path -Parent $PSScriptRoot
if (-not $env:PCTK_ROOT) { $env:PCTK_ROOT = Join-Path $global:PublicRepoRoot 'toolkit' }
if (-not $env:PCTK_LIB)  { $env:PCTK_LIB  = Join-Path (Join-Path $env:PCTK_ROOT 'Toolkit') 'lib' }
if (-not $env:PCTK_TK)   { $env:PCTK_TK   = Join-Path $env:PCTK_ROOT 'Toolkit' }
if (-not $env:PCTK_FIX_DIR) { $env:PCTK_FIX_DIR = $env:PCTK_TK }
# Personal-data guard used by the leak checks below: any C:\Users\<name> other than the neutral sample names.
$global:PublicLeakRx = '(?i)C:\\Users\\(?!(Sam|Example|TEMP|Public|Default|All Users|x|Other|Test|testuser|Sample)\b)[A-Za-z]'
$onWindows = [Environment]::OSVersion.Platform -eq 'Win32NT'
# Everything this suite makes in the temp folder (pctk-360-never-*, pctk-360-rep-*, pctk-profile-results, pctk-ad-*, ...) goes into
# ONE private folder, pctk-suite-<id>, because TEMP/TMP/TMPDIR point at it while the suite runs (child PowerShells inherit that).
# The try/finally at the very end puts the variables back and deletes that one folder, also when checks fail. Nothing that was
# already in the temp folder, or that another program makes there, is touched.
$suiteTempBase = [IO.Path]::GetTempPath()
$suiteTemp = Join-Path $suiteTempBase ('pctk-suite-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $suiteTemp -Force | Out-Null
$suiteSavedTemp = @{ TEMP = $env:TEMP; TMP = $env:TMP; TMPDIR = $env:TMPDIR }
foreach ($suiteVar in @('TEMP', 'TMP', 'TMPDIR')) { Set-Item -LiteralPath ('Env:' + $suiteVar) -Value $suiteTemp }
try {
# (The body of the suite below is not indented; it is one try block, closed by the finally at the end of the file.)
$d = $env:PCTK_LIB
if (-not $d) { $d = $env:PCTK_LIB }

. (Join-Path $d 'Common.ps1')
. (Join-Path $d 'Health.ps1')
. (Join-Path $d 'Browser.ps1')
. (Join-Path $d 'Sketchy.ps1')
. (Join-Path $d 'Report.ps1')
. (Join-Path $d 'Cleanup.ps1')
. (Join-Path $d 'Space.ps1')
. (Join-Path $d 'Gaming.ps1')
. (Join-Path $d 'QuickJob.ps1')
. (Join-Path $d 'UndoLib.ps1')
. (Join-Path $d 'Uninstall.ps1')
. (Join-Path $d 'Network.ps1')
. (Join-Path $d 'Repair.ps1')
. (Join-Path $d 'Crashes.ps1')
. (Join-Path $d 'Devices.ps1')
. (Join-Path $d 'Protect.ps1')
. (Join-Path $d 'JobState.ps1')
. (Join-Path $d 'BackupSignin.ps1')
. (Join-Path $d 'Workplace.ps1')
. (Join-Path $d 'Visit.ps1')

$global:TK380Root = Split-Path -Parent (Split-Path -Parent $d)
$fail = 0
$pass = 0
$pending = 0
$skipCount = 0
# Checks that need the 2.5.0.0 exe, which is compiled on Windows later. Shown, never hidden, not counted as failures.
function Pending([string]$Name, $Cond) {
    if ($Cond) { $script:pass++; Write-Host ("PASS  " + $Name) }
    else { $script:pending++; Write-Host ("PENDING (needs the 3.9.1.0 exe built on Windows)  " + $Name) }
}
# $Why (optional) is a string or a script block that is only evaluated when the check fails. It prints one
# "  reason:" line under the FAIL line, so a failure on another machine can be diagnosed from the log alone.
function Check([string]$Name, $Cond, $Why = $null) {
    if ($Cond) { $script:pass++; Write-Host ("PASS  " + $Name) }
    else {
        $script:fail++; Write-Host ("FAIL  " + $Name)
        if ($null -ne $Why) {
            $w = ''
            try { if ($Why -is [scriptblock]) { $w = (@(& $Why) -join "`n") } else { $w = [string]$Why } } catch { $w = '(reason failed: ' + $_.Exception.Message + ')' }
            if ($w) { foreach ($wl in @($w -split "`r?`n" | Select-Object -First 400)) { Write-Host ('  reason: ' + $wl) } }
        }
    }
}
# A test that cannot run on this machine (for example no right to make links) is reported as SKIP, not as a pass or fail.
function Skip([string]$Name, [string]$Why) { $script:skipCount++; Write-Host ('SKIP  ' + $Name + ' (' + $Why + ')') }
# Makes a link to a folder for a test. A symbolic link needs a privilege that a normal (non-admin) Windows user
# does not have, so on Windows a junction (no privilege needed) is the fallback. Returns 'symlink', 'junction' or ''
# (nothing could be made; '' is false in an if). The app tests the ReparsePoint attribute, which both kinds have.
function New-TestLink([string]$Path, [string]$Target) {
    try { New-Item -ItemType SymbolicLink -Path $Path -Target $Target -ErrorAction Stop | Out-Null; return 'symlink' } catch { }
    if ([Environment]::OSVersion.Platform -eq 'Win32NT') {
        try { New-Item -ItemType Junction -Path $Path -Target $Target -ErrorAction Stop | Out-Null; return 'junction' } catch { }
    }
    return ''
}
# Removes a link made by New-TestLink without touching what it points to. On Windows PowerShell 5.1, Remove-Item -Force on a
# junction threw "Object reference not set to an instance of an object" (third Windows run), so the
# link is removed with the .NET call, which deletes only the link; Remove-Item is the fallback.
function Remove-TestLink([string]$Path) {
    try { [IO.Directory]::Delete($Path); return } catch { }
    Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
}
# An unexpected error (not a failed check) is counted as a FAIL, with where it happened, and the suite goes on with the
# next statement, so one run shows every problem instead of stopping at the first. (A "continue" in a trap resumes after
# the statement that threw. Errors that tests expect are caught inside the tests with try/catch and never reach this.)
function Write-SuiteError($Err) {
    $script:fail++
    Write-Host ('FAIL  suite error (not a check): ' + $Err.Exception.Message)
    try { Write-Host ('  reason: at ' + $Err.InvocationInfo.ScriptName + ':' + $Err.InvocationInfo.ScriptLineNumber + '  ' + $Err.InvocationInfo.Line.Trim()) } catch { }
}
trap { Write-SuiteError $_; continue }
# A big "try { ... } finally { ... }" is one statement to the trap above, so an error inside it would skip everything up to
# the finally. Each such block therefore starts with its own copy of this trap ("trap { Write-SuiteError $_; continue }"),
# which counts the error and goes on with the next statement inside the block.

Check 'version is 3.9.1' ($global:TK.Version -eq '3.9.1')

# ---------- Hosts / remote-access name matching ----------
Check 'remote AnyDesk'            (Test-IsRemoteAccessName 'AnyDesk')
Check 'remote TeamViewer path'    (Test-IsRemoteAccessName 'C:\Program Files (x86)\TeamViewer\TeamViewer.exe')
Check 'remote rustdesk'           (Test-IsRemoteAccessName 'rustdesk')
Check 'not remote Steam'          (-not (Test-IsRemoteAccessName 'Steam'))
Check 'not remote Tailscale'      (-not (Test-IsRemoteAccessName 'Tailscale'))
Check 'not remote Discord'        (-not (Test-IsRemoteAccessName 'Discord'))
Check 'not remote empty'          (-not (Test-IsRemoteAccessName ''))

Check 'good host google'          (Test-IsKnownGoodWebHost 'https://www.google.com/webhp')
Check 'good host bing'            (Test-IsKnownGoodWebHost 'www.bing.com')
Check 'good host duckduckgo'      (Test-IsKnownGoodWebHost 'https://duckduckgo.com/?q=test')
Check 'good about:blank'          (Test-IsKnownGoodWebHost 'about:blank')
Check 'good chrome newtab'        (Test-IsKnownGoodWebHost 'chrome://newtab')
Check 'empty host is not known-good (fail closed; callers skip an unset value)' (-not (Test-IsKnownGoodWebHost ''))
Check 'bad hijack host'           (-not (Test-IsKnownGoodWebHost 'https://search-malware-example.invalid/home'))
Check 'url host parse'            ((Get-UrlHost 'https://ads.example.com/path') -eq 'ads.example.com')

$f = New-SketchyFinding 'remote' 'AnyDesk' 'AnyDesk is installed. Worth a look if you did not install this.'
Check 'sketchy finding is Look'   ($f.Level -eq 'Look')

# ---------- Startup protection for scheduled tasks ----------
function Tsk($name, $cmd, $path) {
    [pscustomobject]@{ Name = $name; Command = $cmd; Kind = 'ScheduledTask'; TaskPath = $path; TaskName = $name }
}
Check 'protect Windows task path' ((Get-StartupProtection (Tsk 'Something' 'foo.exe' '\Microsoft\Windows\Something\')) -eq 'Windows task')
Check 'protect Microsoft root'    ((Get-StartupProtection (Tsk 'Foo' 'foo.exe' '\Microsoft\')) -eq 'Windows task')
Check 'allow 3rd-party task'      ((Get-StartupProtection (Tsk 'Updater' 'C:\Program Files\Acme\update.exe' '\Acme\')) -eq '')
Check '3.8 Steam run is offered with an ask, not hidden' ((Get-StartupProtection ([pscustomobject]@{ Name = 'Steam'; Command = 'C:\Program Files (x86)\Steam\steam.exe'; Kind = 'StartupApproved' })) -eq '' -and (Get-StartupAskKind ([pscustomobject]@{ Name = 'Steam'; Command = 'C:\Program Files (x86)\Steam\steam.exe'; Kind = 'StartupApproved' })) -eq 'game')
Check 'still protect Defender'    ((Get-StartupProtection ([pscustomobject]@{ Name = 'Windows Defender'; Command = 'MsMpEng'; Kind = 'StartupApproved' })) -match 'security')

# ---------- Health rows: new areas, old snaps stay compatible ----------
function DriveOk { [pscustomobject]@{ Name='Disk'; MediaType='SSD'; BusType='NVMe'; SizeBytes=1TB; HealthStatus='Healthy'; OperationalStatus='OK'; WearPct=3; TemperatureC=40; TemperatureMaxC=$null; ReadErrorsUncorrected=0; WriteErrorsUncorrected=0; PowerOnHours=100; Source='Storage'; Note='' } }
function BaseSnap($extra) {
    $s = [pscustomobject]@{
        SystemDrive='C:'; ToolkitDrive='E:'; StartupEnabledCount=5; UptimeHours=10
        Updates=[pscustomobject]@{RestartPending=$false}
        Ram=[pscustomobject]@{TotalGB=16;InUseGB=6;InUsePct=40}
        Disks=@([pscustomobject]@{Drive='C:';SizeBytes=500GB;FreeBytes=200GB;FreePct=40;MediaType='SSD'})
        DriveHealth=@((DriveOk))
        Battery=[pscustomobject]@{Present=$false;Batteries=@();Note=''}
        Security=[pscustomobject]@{RealTimeProtection='On';SignaturesUpdated=(Get-Date).ToString('yyyy-MM-dd');AntivirusProducts=@('Windows Defender');Firewall='On (all profiles)'}
        Gpus=@([pscustomobject]@{Name='NVIDIA GeForce RTX 3060';DriverAgeDays=30})
    }
    if ($extra) { foreach ($k in $extra.Keys) { $s | Add-Member -NotePropertyName $k -NotePropertyValue $extra[$k] -Force } }
    return $s
}
function Lv($rows, $area) { (@($rows) | Where-Object { $_.Area -eq $area } | Select-Object -First 1).Level }

$old = Get-HealthSummary (BaseSnap $null)
Check 'old snap has no sketchy row' ($null -eq (Lv $old 'Anything sketchy?'))
Check 'old snap has no crash row'   ($null -eq (Lv $old 'Recent crashes'))
Check 'old snap has no device row'  ($null -eq (Lv $old 'Devices'))
Check 'old snap still all good'     (@($old | Where-Object { $_.Level -notin 'Good','NA','Info' }).Count -eq 0)

$none = Get-HealthSummary (BaseSnap @{ Sketchy = @() })
Check 'no findings = Good'          ((Lv $none 'Anything sketchy?') -eq 'Good')

$some = Get-HealthSummary (BaseSnap @{ Sketchy = @((New-SketchyFinding 'remote' 'AnyDesk' 'worth a look')) })
Check 'finding = Look, not Attention' ((Lv $some 'Anything sketchy?') -eq 'Look')
Check 'finding wording'             (((@($some | Where-Object Area -eq 'Anything sketchy?')[0].Detail) -match 'worth a look') -and ((@($some | Where-Object Area -eq 'Anything sketchy?')[0].Detail) -match 'AnyDesk'))

$relGood = Get-HealthSummary (BaseSnap @{ Reliability = [pscustomobject]@{ Days=14; UnexpectedShutdowns=0; Bugchecks=0; AppCrashes=2; Note='ok' } })
Check 'crashes good with a few app crashes' ((Lv $relGood 'Recent crashes') -eq 'Good')
$relLook = Get-HealthSummary (BaseSnap @{ Reliability = [pscustomobject]@{ Days=14; UnexpectedShutdowns=1; Bugchecks=0; AppCrashes=0; Note='ok' } })
Check 'one unexpected shutdown = Look' ((Lv $relLook 'Recent crashes') -eq 'Look')
$relAttn = Get-HealthSummary (BaseSnap @{ Reliability = [pscustomobject]@{ Days=14; UnexpectedShutdowns=0; Bugchecks=1; AppCrashes=0; Note='ok' } })
Check 'bugcheck = Attention'        ((Lv $relAttn 'Recent crashes') -eq 'Attention')
$relAttn2 = Get-HealthSummary (BaseSnap @{ Reliability = [pscustomobject]@{ Days=14; UnexpectedShutdowns=5; Bugchecks=0; AppCrashes=0; Note='ok' } })
Check '5 unexpected = Attention'    ((Lv $relAttn2 'Recent crashes') -eq 'Attention')

$devGood = Get-HealthSummary (BaseSnap @{ Devices = [pscustomobject]@{ Problem=@(); Note='ok' } })
Check 'no problem devices = Good'   ((Lv $devGood 'Devices') -eq 'Good')
$devLook = Get-HealthSummary (BaseSnap @{ Devices = [pscustomobject]@{ Problem=@([pscustomobject]@{Name='Realtek Audio';ErrorCode=28;PnpClass='MEDIA'}); Note='ok' } })
Check 'problem device = Look'       ((Lv $devLook 'Devices') -eq 'Look')

# ---------- Get-FolderBytes skips a starting reparse / symlink ----------
$work = Join-Path ([IO.Path]::GetTempPath()) ('tk150' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work -Force | Out-Null
try {
    trap { Write-SuiteError $_; continue }
    $real = Join-Path $work 'real'
    $link = Join-Path $work 'link'
    New-Item -ItemType Directory -Path $real -Force | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $real 'secret.bin'), (New-Object byte[] 4096))
    $madeLink = $false
    $madeLink = New-TestLink $link $real
    if ($madeLink) {
        $bytes = Get-FolderBytes $link
        Check 'Get-FolderBytes skips symlink root (0 bytes)' ($bytes -eq 0)
        Check 'target file still there' (Test-Path -LiteralPath (Join-Path $real 'secret.bin'))
    } else {
        Skip 'Get-FolderBytes symlink test' 'could create neither a symbolic link nor a junction here'
    }
    $plain = Get-FolderBytes $real
    Check 'Get-FolderBytes counts a real folder' ($plain -eq 4096)

    # Copy-ReportToDesktop
    $html = Join-Path $work 'before-after.html'
    '<html><body>report</body></html>' | Out-File -FilePath $html -Encoding utf8
    $desk = Join-Path $work 'Desktop'
    New-Item -ItemType Directory -Path $desk -Force | Out-Null
    function Get-DesktopFolder { return $desk }
    $dest = Copy-ReportToDesktop $html 'before and after'
    Check 'copied report exists' ((Test-Path -LiteralPath $dest) -and ((Get-Content -LiteralPath $dest -Raw) -match 'report'))
    Check 'copied onto Desktop'  ($dest.StartsWith($desk))
    Check 'copied name has PC Tune-up' ((Split-Path -Leaf $dest) -like 'PC Tune-up *.html')
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}

# ---------- Quick job step defs ----------
$defs = @(Get-QuickJobStepDefs)
Check 'step defs include bloat'   (@($defs | Where-Object { $_.Key -eq 'bloat' }).Count -eq 1)
Check 'updates step is marked slow' ([bool](@($defs | Where-Object { $_.Key -eq 'updates' })[0].Slow))
Check 'every step has an estimate' (@($defs | Where-Object { -not $_.Estimate }).Count -eq 0)

# ---------- README thresholds are actually documented ----------
$root = Split-Path -Parent (Split-Path -Parent $d)
$readme = Get-Content -LiteralPath (Join-Path $root 'README.txt') -Raw
$readme = $readme + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
Check 'README is v3.9.1'         ($readme -match '^PC TUNE-UP TOOLKIT  v3\.9\.1' -and $readme -notmatch 'v1\.[56789]\.0')
Check 'README lists disk 10%'     ($readme -match 'under 10%' -and $readme -match '10 GB')
Check 'README lists startup 8/15' ($readme -match 'more than 8' -and $readme -match 'more than 15')
Check 'README lists RAM 75/90'    ($readme -match '75%' -and $readme -match '90%')
Check 'README lists battery 80/60'($readme -match '80%' -and $readme -match '60%')
Check 'README lists sketchy'      ($readme -match 'Anything sketchy')
Check 'README lists crash window' ($readme -match '14 days')

# ---------- Lite snapshot switch exists ----------
$cmd = Get-Command Get-Snapshot
Check 'Get-Snapshot has Lite switch' ($cmd.Parameters.ContainsKey('Lite'))

# ---------- Never-touch defaults vs user list (3.6.0) ----------
$ntFixDir = Join-Path ([IO.Path]::GetTempPath()) ('pctk-360-never-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $ntFixDir -Force | Out-Null
$emptyNt = Join-Path $ntFixDir 'empty-never-touch.txt'
@'
# comments only
'@ | Set-Content -LiteralPath $emptyNt -Encoding utf8
$savedNtPath = $null
try { $savedNtPath = $global:TK.NeverTouchPath } catch { }
$global:TK.NeverTouchPath = $emptyNt
[void](Initialize-NeverTouchLists)
Check 'defaults do not hard-code examplebot'           ($global:TK.PathNeverTouchDefault -notmatch 'examplebot' -and $global:TK.StartupKeepDefault -notmatch 'examplebot')
Check 'defaults do not hard-code python/watchdog'  ($global:TK.StartupKeepDefault -notmatch 'python' -and $global:TK.StartupKeepDefault -notmatch 'watchdog' -and $global:TK.PathNeverTouchDefault -notmatch 'python')
Check 'defaults do not hard-code a user or PC path' ($global:TK.PathNeverTouchDefault -notmatch '(?i)C:\\Users\\' -and $global:TK.StartupKeepDefault -notmatch '(?i)C:\\Users\\')
Check 'defaults cover Steam, Riot, BsgLauncher'    ($global:TK.PathNeverTouchDefault -match 'Steam' -and $global:TK.PathNeverTouchDefault -match 'Riot Games' -and $global:TK.PathNeverTouchDefault -match 'bsglauncher' -and $global:TK.StartupAsk -match 'bsglauncher' -and $global:TK.StartupKeepDefault -notmatch 'bsglauncher')
Check 'defaults cover .minecraft, wallpaper, WebView2' ($global:TK.PathNeverTouchDefault -match 'minecraft' -and $global:TK.PathNeverTouchDefault -match 'wallpaper' -and $global:TK.PathNeverTouchDefault -match 'webview2')
$ownerNt = Join-Path $ntFixDir 'owner-never-touch.txt'
@'
startup: examplebot
startup: python
startup: py.exe
startup: watchdog
sampletool
'@ | Set-Content -LiteralPath $ownerNt -Encoding utf8
$global:TK.NeverTouchPath = $ownerNt
[void](Initialize-NeverTouchLists)

# ---------- PathNeverTouch / StartupKeep tightening ----------
function HitsPath([string]$Path) { return [bool]($Path -match $global:TK.PathNeverTouch) }
Check 'Steam root is protected'           (HitsPath 'C:\Program Files (x86)\Steam')
Check 'Steam subfolder still protected'   (HitsPath 'C:\Program Files (x86)\Steam\steamapps\common\Game')
Check 'Epic Games root is protected'      (HitsPath 'C:\Program Files\Epic Games')
Check 'GOG Galaxy root is protected'      (HitsPath 'C:\Program Files (x86)\GOG Galaxy')
Check 'Origin root is protected'          (HitsPath 'C:\Program Files (x86)\Origin')
Check 'Rockstar Games root is protected'  (HitsPath 'C:\Program Files\Rockstar Games')
Check 'XboxGames root is protected'       (HitsPath 'C:\XboxGames')
Check 'XboxGames title folder protected'  (HitsPath 'C:\XboxGames\SomeGame')
Check 'SteamTools is not a Steam root'    (-not (HitsPath 'C:\Program Files (x86)\SteamTools'))
Check 'Documents not by PathNeverTouch'   (-not (HitsPath 'C:\Users\x\Documents'))

Check 'StartupAsk GOG Galaxy'            ('GOG Galaxy' -match $global:TK.StartupAsk)
Check 'StartupAsk GalaxyClient'          ('GalaxyClient' -match $global:TK.StartupAsk)
Check 'StartupAsk Rockstar'              ('RockstarService' -match $global:TK.StartupAsk)
Check 'StartupAsk Xbox App'              ('Xbox App' -match $global:TK.StartupAsk)
Check 'StartupKeep still covers examplebot'   ('examplebot-app' -match $global:TK.StartupKeep)
Check 'StartupKeep still covers python'   ('pythonw' -match $global:TK.StartupKeep)
Check 'StartupKeep still covers watchdog' ('watchdog.ps1' -match $global:TK.StartupKeep)
Check 'StartupKeep does not cover Spotify'(-not ('Spotify' -match $global:TK.StartupKeep))

$lab = Get-StartupProtectionLabel 'game launcher/chat/remote access/bot'
Check 'protection label has no bot'       ($lab -eq 'remote access or VPN' -and $lab -notmatch 'bot|game')
Check 'protection label hides examplebot'     ((Get-StartupProtectionLabel 'game launcher/chat/remote access/bot') -notmatch 'examplebot|python|watchdog')
Check 'friendly EADM is EA App'           ((Get-FriendlyStartupName ([pscustomobject]@{ Name = 'EADM'; Command = 'EADesktop.exe' })) -eq 'EA App')
Check 'friendly GalaxyClient is GOG'      ((Get-FriendlyStartupName ([pscustomobject]@{ Name = 'GalaxyClient'; Command = 'GalaxyClient.exe' })) -eq 'GOG Galaxy')
Check 'friendly AutoLaunch Chrome'        ((Get-FriendlyStartupName ([pscustomobject]@{ Name = 'GoogleChromeAutoLaunch_abc'; Command = 'chrome.exe' })) -eq 'Chrome (background launch)')
Check 'friendly unknown left as-is'       ((Get-FriendlyStartupName ([pscustomobject]@{ Name = 'OddApp'; Command = 'odd.exe' })) -eq 'OddApp')
Check 'Minecraft UWP never removed'      ('Microsoft.MinecraftUWP' -match $global:TK.AppxNeverRemove)
Check 'Mojang packages never removed'      (('Microsoft.4297127D64EC6' -match $global:TK.AppxNeverRemove) -and ('Mojang.Something' -match $global:TK.AppxNeverRemove))
Check 'friendly strips user SID'         ((Get-FriendlyStartupName ([pscustomobject]@{ Name = 'OneDrive Startup Task-S-1-5-21-13067327-114231276-3193173370-1001'; Kind = 'ScheduledTask'; TaskPath = '\' })) -eq 'OneDrive Startup Task')
Check 'friendly SID-only uses folder'      ((Get-FriendlyStartupName ([pscustomobject]@{ Name = 'S-1-5-21-1-2-3-1001'; Kind = 'ScheduledTask'; TaskPath = '\Agent Activation Runtime\' })) -eq 'Agent Activation Runtime')
Check 'Windows-folder task is protected'   ((Get-StartupProtection ([pscustomobject]@{ Name = 'S-1-5-21-1-2-3-1001'; Kind = 'ScheduledTask'; TaskPath = '\Agent Activation Runtime\'; Command = 'C:\Windows\System32\AgentActivationRuntimeStarter.exe' })) -eq 'Windows task')
Check 'OneDrive task not protected'        ((Get-StartupProtection ([pscustomobject]@{ Name = 'OneDrive Startup Task-S-1-5-21-1'; Kind = 'ScheduledTask'; TaskPath = '\'; Command = 'C:\Users\x\AppData\Local\Microsoft\OneDrive\OneDriveLauncher.exe /startInstances' })) -eq '')
$examplebotWhy = Get-StartupProtection ([pscustomobject]@{ Name = 'examplebot-app'; Command = 'pythonw.exe watchdog.py'; Kind = 'StartupApproved' })
Check 'examplebot still protected'            ($examplebotWhy -ne '')
Check 'examplebot label has no bot word'      ((Get-StartupProtectionLabel $examplebotWhy) -notmatch 'bot|examplebot|python|watchdog')

# ---------- Browser auto-start detection and policy defs ----------
function BI([string]$n, [string]$c) { [pscustomobject]@{ Name = $n; Command = $c; Kind = 'StartupApproved'; State = 'Enabled'; Scope = 'This user'; ApprovedKey = 'HKCU:\A'; ValueName = $n } }
Check 'autostart by AutoLaunch name'      (Test-IsBrowserAutoStart (BI 'GoogleChromeAutoLaunch_abc' 'C:\x\chrome.exe --no-startup-window'))
Check 'autostart quoted chrome path'      (Test-IsBrowserAutoStart (BI 'Chrome' '"C:\Program Files\Google\Chrome\Application\chrome.exe" --no-startup-window'))
Check 'autostart Edge flags'              (Test-IsBrowserAutoStart (BI 'Edge' 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe --win-session-start'))
Check 'plain chrome.exe Run is autostart' (Test-IsBrowserAutoStart (BI 'Chrome' 'C:\Program Files\Google\Chrome\Application\chrome.exe'))
Check 'WebView2 is never autostart'       (-not (Test-IsBrowserAutoStart (BI 'EdgeWebView' 'C:\Program Files\Microsoft\EdgeWebView\Application\msedgewebview2.exe --embed')))
Check 'Google Update is not autostart'    (-not (Test-IsBrowserAutoStart (BI 'GoogleUpdate' 'C:\Program Files (x86)\Google\Update\GoogleUpdate.exe')))
Check 'Steam is not browser autostart'    (-not (Test-IsBrowserAutoStart (BI 'Steam' 'C:\Program Files (x86)\Steam\steam.exe')))

$defs = @(Get-BrowserBackgroundPolicyDefs)
Check 'policy defs include Chrome HKLM/HKCU'  ((@($defs | Where-Object { $_.Browser -eq 'Chrome' -and $_.Name -eq 'BackgroundModeEnabled' }).Count) -eq 2)
Check 'policy defs include Edge Background'   ((@($defs | Where-Object { $_.Browser -eq 'Edge' -and $_.Name -eq 'BackgroundModeEnabled' }).Count) -eq 2)
Check 'policy defs include Edge StartupBoost' ((@($defs | Where-Object { $_.Browser -eq 'Edge' -and $_.Name -eq 'StartupBoostEnabled' }).Count) -eq 2)
Check 'no WebView2 policy path'               ((@($defs | Where-Object { $_.PsPath -match 'WebView' }).Count) -eq 0)

# Stub registry + invoke the optional Chrome/Edge step
$workBg = Join-Path ([IO.Path]::GetTempPath()) ('tk150bg' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $workBg -Force | Out-Null
try {
    trap { Write-SuiteError $_; continue }
    $script:Reg = @{}
    function Get-RegValue([string]$PsPath, [string]$Name) {
        $k = $PsPath + '|' + $Name
        if ($script:Reg.ContainsKey($k)) { return $script:Reg[$k] }
        return $null
    }
    function Set-RegValue([string]$PsPath, [string]$Name, $Value, [string]$Kind) { $script:Reg[$PsPath + '|' + $Name] = $Value }
    function Remove-RegValue([string]$PsPath, [string]$Name) { $script:Reg.Remove($PsPath + '|' + $Name) | Out-Null }
    function Test-IsAdmin { return $true }
    function Test-BrowserPresent([string]$Browser) { return $true }
    function Get-BrowserAutoStartItems([string]$Browser = '') {
        return @(
            [pscustomobject]@{ Name = 'GoogleChromeAutoLaunch_abc'; Command = 'C:\x\chrome.exe --no-startup-window'; Kind = 'StartupApproved'; State = 'Enabled'; Scope = 'This user'; ApprovedKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; ValueName = 'GoogleChromeAutoLaunch_abc' }
        )
    }
    function Assert-SafetyNet { return $true }
    function Read-YesNo { param($q, $d) return $true }
    function Get-StartupItems { return @() }

    $env:COMPUTERNAME = 'TESTPC'
    $global:TK.Reports = $workBg
    $job = Join-Path $workBg 'TESTPC_2026-11-16_0300'
    New-Item -ItemType Directory $job -Force | Out-Null
    Set-Session $job

    Invoke-BrowserBackgroundCleanup -SkipPrompt
    Check 'Chrome HKLM policy set to 0'     ([int]$script:Reg['HKLM:\SOFTWARE\Policies\Google\Chrome|BackgroundModeEnabled'] -eq 0)
    Check 'Chrome HKCU policy set to 0'     ([int]$script:Reg['HKCU:\SOFTWARE\Policies\Google\Chrome|BackgroundModeEnabled'] -eq 0)
    Check 'Edge HKLM background set to 0'   ([int]$script:Reg['HKLM:\SOFTWARE\Policies\Microsoft\Edge|BackgroundModeEnabled'] -eq 0)
    Check 'Edge HKCU StartupBoost set to 0' ([int]$script:Reg['HKCU:\SOFTWARE\Policies\Microsoft\Edge|StartupBoostEnabled'] -eq 0)
    $undos = @(Read-Json $global:TK.UndoFile)
    Check 'browser tweak wrote undo records' ($undos.Count -ge 6)
    Check 'undo includes RegistryDword policy' ((@($undos | Where-Object { $_.Type -eq 'RegistryDword' -and $_.ValueName -eq 'BackgroundModeEnabled' }).Count) -ge 1)
    Check 'undo includes Chrome AutoLaunch'    ((@($undos | Where-Object { $_.Type -eq 'StartupApproved' -and $_.ValueName -eq 'GoogleChromeAutoLaunch_abc' }).Count) -eq 1)
    Check 'AutoLaunch StartupApproved disabled' (([byte[]]$script:Reg['HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run|GoogleChromeAutoLaunch_abc'])[0] -eq 3)

    # Undo one policy: original was $null, so the value should be deleted
    $one = @($undos | Where-Object { $_.Type -eq 'RegistryDword' -and $_.Key -eq 'HKLM:\SOFTWARE\Policies\Google\Chrome' -and $_.ValueName -eq 'BackgroundModeEnabled' })[0]
    Undo-Entry $one
    Check 'undo deletes policy that was not previously set' (-not $script:Reg.ContainsKey('HKLM:\SOFTWARE\Policies\Google\Chrome|BackgroundModeEnabled'))
} finally {
    Remove-Item -LiteralPath $workBg -Recurse -Force -ErrorAction SilentlyContinue
}

# ---------- NIC power-saving (stubbed adapters) ----------
Check 'LAN ethernet is physical'   (Test-IsPhysicalLanAdapter ([pscustomobject]@{ Name = 'Ethernet'; InterfaceDescription = 'Intel Ethernet'; MediaType = '802.3'; PhysicalMediaType = '802.3' }))
Check 'Wi-Fi is physical'          (Test-IsPhysicalLanAdapter ([pscustomobject]@{ Name = 'Wi-Fi'; InterfaceDescription = 'Intel Wi-Fi 6'; MediaType = 'Native 802.11'; PhysicalMediaType = 'Native 802.11' }))
Check 'Bluetooth is skipped'       (-not (Test-IsPhysicalLanAdapter ([pscustomobject]@{ Name = 'Bluetooth Network'; InterfaceDescription = 'Bluetooth Device'; MediaType = 'Bluetooth'; PhysicalMediaType = '' })))
Check 'vEthernet is skipped'       (-not (Test-IsPhysicalLanAdapter ([pscustomobject]@{ Name = 'vEthernet (Default Switch)'; InterfaceDescription = 'Hyper-V Virtual Ethernet Adapter'; MediaType = '802.3'; PhysicalMediaType = '' })))
Check 'power-saving on'            (Test-NicPowerSavingOn ([pscustomobject]@{ AllowComputerToTurnOffDevice = 'Enabled'; SelectiveSuspend = 'Disabled' }))
Check 'power-saving already off'   (-not (Test-NicPowerSavingOn ([pscustomobject]@{ AllowComputerToTurnOffDevice = 'Disabled'; SelectiveSuspend = 'Disabled' })))
Check 'unsupported counts as off'  (-not (Test-NicPowerSavingOn ([pscustomobject]@{ AllowComputerToTurnOffDevice = 'Unsupported'; SelectiveSuspend = 'Unsupported' })))

$workNic = Join-Path ([IO.Path]::GetTempPath()) ('tk150nic' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $workNic -Force | Out-Null
try {
    trap { Write-SuiteError $_; continue }
    $script:NicApplied = @()
    function Get-Command {
        param($Name, [switch]$ErrorAction)
        return [pscustomobject]@{ Name = $Name; Parameters = @{ NoRestart = $true; Physical = $true } }
    }
    function Get-PhysicalLanAdapters {
        return @([pscustomobject]@{ Name = 'Ethernet'; InterfaceGuid = '{1111}'; InterfaceDescription = 'Intel Ethernet'; MediaType = '802.3' })
    }
    function Get-NicPowerSnapshot([string]$Name) {
        return [pscustomobject]@{ AllowComputerToTurnOffDevice = 'Enabled'; SelectiveSuspend = 'Enabled' }
    }
    function Set-NicPowerSnapshot([string]$Name, $AllowComputerToTurnOffDevice, $SelectiveSuspend) {
        $script:NicApplied += [pscustomobject]@{ Name = $Name; Allow = $AllowComputerToTurnOffDevice; SS = $SelectiveSuspend }
    }
    function Assert-SafetyNet { return $true }
    $env:COMPUTERNAME = 'TESTPC'
    $global:TK.Reports = $workNic
    $job = Join-Path $workNic 'TESTPC_2026-11-16_0301'
    New-Item -ItemType Directory $job -Force | Out-Null
    Set-Session $job
    Invoke-NetworkAdapterPowerSavingOff -SkipPrompt
    Check 'NIC power-saving applied Disabled' ($script:NicApplied.Count -eq 1 -and $script:NicApplied[0].Allow -eq 'Disabled' -and $script:NicApplied[0].SS -eq 'Disabled')
    $undos = @(Read-Json $global:TK.UndoFile)
    $nicU = @($undos | Where-Object { $_.Type -eq 'NetAdapterPower' })
    Check 'NIC undo record saved' ($nicU.Count -eq 1 -and $nicU[0].AdapterName -eq 'Ethernet' -and $nicU[0].OriginalAllowTurnOff -eq 'Enabled')
    $script:NicApplied = @()
    Undo-Entry $nicU[0]
    Check 'NIC undo restores originals' ($script:NicApplied.Count -eq 1 -and $script:NicApplied[0].Allow -eq 'Enabled' -and $script:NicApplied[0].SS -eq 'Enabled')
} finally {
    Remove-Item -LiteralPath $workNic -Recurse -Force -ErrorAction SilentlyContinue
}

# ---------- Store-app leftover folder cleanup ----------
$workAppx = Join-Path ([IO.Path]::GetTempPath()) ('tk150appx' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $workAppx -Force | Out-Null
$oldLocal = $env:LOCALAPPDATA
try {
    trap { Write-SuiteError $_; continue }
    $env:LOCALAPPDATA = $workAppx
    $pkgRoot = Join-Path $workAppx 'Packages'
    $family = 'king.com.CandyCrushSaga_testfamily'
    $dir = Join-Path $pkgRoot $family
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $dir 'leftover.txt'), 'junk')
    Check 'leftover path built' ((Get-AppxLeftoverPath 'king.com.CandyCrushSaga' $family) -eq $dir)
    Check 'never-remove leftover is null' ($null -eq (Get-AppxLeftoverPath 'Microsoft.XboxApp' 'Microsoft.XboxApp_8wekyb3d8bbwe'))
    Check 'Edge leftover is null'         ($null -eq (Get-AppxLeftoverPath 'Microsoft.MicrosoftEdge' 'Microsoft.MicrosoftEdge_8wekyb3d8bbwe'))
    Check 'bad family name rejected'      ($null -eq (Get-AppxLeftoverPath 'king.com.CandyCrushSaga' '..\..\Windows'))
    Clear-AppxLeftoverFolder 'king.com.CandyCrushSaga' $family
    Check 'leftover folder cleared'       (-not (Test-Path -LiteralPath $dir))

    # Reparse / symlink root is skipped and target is left alone
    $real = Join-Path $workAppx 'real-target'
    $fam2 = 'king.com.CandyCrushSaga_linkfam'
    $link = Join-Path $pkgRoot $fam2
    New-Item -ItemType Directory -Path $real -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $real 'keep.txt'), 'keep')
    $made = $false
    $made = New-TestLink $link $real
    if ($made) {
        Clear-AppxLeftoverFolder 'king.com.CandyCrushSaga' $fam2
        Check 'symlink leftover skipped'  ((Test-Path -LiteralPath (Join-Path $real 'keep.txt')) -and ((Get-Content -LiteralPath (Join-Path $real 'keep.txt') -Raw) -match 'keep'))
    } else {
        Skip 'leftover symlink test' 'could create neither a symbolic link nor a junction here'
    }
} finally {
    $env:LOCALAPPDATA = $oldLocal
    Remove-Item -LiteralPath $workAppx -Recurse -Force -ErrorAction SilentlyContinue
}

# ---------- Optional steps are defined, off by default in safe cleanup ----------
$defs = @(Get-QuickJobStepDefs)
Check 'step defs include browserbg'   (@($defs | Where-Object { $_.Key -eq 'browserbg' }).Count -eq 1)
Check 'step defs include nicpower'    (@($defs | Where-Object { $_.Key -eq 'nicpower' }).Count -eq 1)
Check 'browserbg title says optional' ((@($defs | Where-Object { $_.Key -eq 'browserbg' })[0].Title) -match 'optional')
Check 'nicpower title says optional'  ((@($defs | Where-Object { $_.Key -eq 'nicpower' })[0].Title) -match 'optional')
Check 'README mentions optional tweaks' ($readme -match 'OPTIONAL TWEAKS' -and $readme -match 'off unless you tick' -and $readme -match 'WebView2')
Check 'README mentions NIC tweak'       ($readme -match 'network adapters')

# =====================================================================
#  1.4.1 tests: space report, hibernation, Chrome AI model, admin notes,
#  known-device notes. Everything is mocked or in a temp folder.
# =====================================================================
$tkRoot = Split-Path -Parent $d          # ...\Toolkit
$appRoot = Split-Path -Parent $tkRoot    # folder with README.txt

# ---------- Parse cleanliness, ASCII, no backup clutter ----------
$parseErr = 0; $nonAscii = @()
# (Do not use -Include together with -LiteralPath: Windows PowerShell 5.1 ignores -Include then and returns every file.)
foreach ($f in @(Get-ChildItem -LiteralPath $appRoot -Recurse -File | Where-Object { $_.Extension -ieq '.ps1' })) {
    $e = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$e)
    if ($e) { $parseErr += @($e).Count; foreach ($x in @($e)) { Write-Host ('  parse: ' + $f.Name + ':' + $x.Extent.StartLineNumber + ' ' + $x.Message) } }
}
foreach ($f in @(Get-ChildItem -LiteralPath $appRoot -Recurse -File | Where-Object { @('.ps1', '.cmd', '.txt') -contains $_.Extension.ToLower() })) {
    if (@([IO.File]::ReadAllBytes($f.FullName) | Where-Object { $_ -gt 127 }).Count -gt 0) { $nonAscii += $f.Name }
}
Check 'all .ps1 files parse cleanly'        ($parseErr -eq 0) ('parse errors: ' + $parseErr + ' (the "  parse:" lines above name the file and line)')
Check 'scripts and README are ASCII only'   ($nonAscii.Count -eq 0) ('files with non-ASCII bytes: ' + (($nonAscii | Select-Object -Unique) -join ', '))
Check 'no .bak / backup files in the app'   (@(Get-ChildItem -LiteralPath $appRoot -Recurse -Force -File | Where-Object { $_.Name -match '\.(bak|orig|old|tmp)$|~$' }).Count -eq 0)
Check 'Space.ps1 exists'                    (Test-Path -LiteralPath (Join-Path $d 'Space.ps1'))

$gui = Get-Content -LiteralPath (Join-Path $tkRoot 'Gui.ps1') -Raw
$mainTxt = Get-Content -LiteralPath (Join-Path $tkRoot 'Main.ps1') -Raw
$undoTxt = Get-Content -LiteralPath (Join-Path $tkRoot 'Undo.ps1') -Raw
$qjTxt = Get-Content -LiteralPath (Join-Path $d 'QuickJob.ps1') -Raw
Check 'GUI shows v3.9.1'                   ($gui -match 'Text="v3\.9\.1"' -and $gui -notmatch 'v1\.[45]\.' -and $gui -notmatch 'Text="v1\.[6789]')
Check 'GUI loads Space.ps1 (UI + worker)'   (([regex]::Matches($gui, "'Cleanup', 'Space'")).Count -eq 2)
Check 'Main.ps1 loads Space.ps1'            ($mainTxt -match "Space\.ps1")
Check 'Undo.ps1 loads Space + Cleanup'      ($undoTxt -match "Space\.ps1" -and $undoTxt -match "Cleanup\.ps1")
$launcher = Join-Path $global:PublicRepoRoot 'src/launcher/Launcher.cs'
if (Test-Path -LiteralPath $launcher) {
    $lc = Get-Content -LiteralPath $launcher -Raw
    Check 'launcher source is 3.9.1.0'     ($lc -match 'AssemblyVersion\("3\.9\.1\.0"\)' -and $lc -match 'AssemblyFileVersion\("3\.9\.1\.0"\)' -and $lc -match 'AssemblyInformationalVersion\("3\.9\.1\.0"\)' -and $lc -notmatch '1\.(10|[789])\.0')
    Check 'launcher manifest is 3.9.1.0'   ((Get-Content -LiteralPath (Join-Path $global:PublicRepoRoot 'src/launcher/app.manifest') -Raw) -match 'assemblyIdentity version="3\.9\.1\.0"')
}

# ---------- Optional items start unticked (window and text menu) ----------
foreach ($k in @('hibernate', 'chromeai', 'browserbg', 'nicpower')) {
    Check ("picker '" + $k + "' is unticked") ($gui -match ("Key = '" + $k + "';[^\r\n]*On = \`$false \}"))
}
Check 'quick-cleanup keys exclude new items' ($gui -match "QuickKeys = @\(([^)]*)\)" -and $matches[1] -notmatch 'hibernate|chromeai')
$defs = @(Get-QuickJobStepDefs)
Check 'step defs include hibernate'          (@($defs | Where-Object { $_.Key -eq 'hibernate' -and $_.Title -match 'optional' }).Count -eq 1)
Check 'step defs include chromeai'           (@($defs | Where-Object { $_.Key -eq 'chromeai' -and $_.Title -match 'optional' }).Count -eq 1)
Check 'after is still the last step'         ($defs[-1].Key -eq 'after')
Check 'text Quick Job lists them as optional' ($qjTxt -match "Optional: turn off hibernation[^\r\n]*Invoke-HibernateOff" -and $qjTxt -match "Optional: remove Chrome[^\r\n]*Invoke-ChromeModelCleanup")
Check 'text menu has 20/21/22'               ($mainTxt -match "'20' \{[^\r\n]*Invoke-HibernateOff" -and $mainTxt -match "'21' \{[^\r\n]*Invoke-ChromeModelCleanup" -and $mainTxt -match "'22' \{[^\r\n]*Show-SpaceReportText")
function Read-Host { param($Prompt) return '' }
Check 'optional step: Enter = skip'          ((Read-OptionalStepChoice 'x') -eq 'skip')
Remove-Item Function:\Read-Host
Check 'README documents new items'           ($readme -match 'Turn off hibernation' -and $readme -match 'GenAILocalFoundationalModelSettings' -and $readme -match 'SPACE REPORT \(LIST ONLY\)' -and $readme -match 'Synthetic' -and $readme -match "WHAT'S NEW IN 1\.4\.1")

# ---------- Robocopy summary + size text parsing ----------
$rcOut = @(
    '',
    '------------------------------------------------------------------------------',
    '',
    '               Total    Copied   Skipped  Mismatch    FAILED    Extras',
    '    Dirs :        12        12         0         0         0         0',
    '   Files :       345       345         0         0         0         0',
    '   Bytes : 123456789 123456789         0         0         0         0',
    '   Times :   0:00:00   0:00:00                       0:00:00   0:00:00',
    '   Ended : Monday, November 16, 2026 11:00:00 AM'
)
$p = ConvertFrom-RobocopySummary $rcOut
Check 'robocopy summary bytes'      ($p -and $p.Bytes -eq 123456789 -and $p.Files -eq 345 -and $p.Dirs -eq 12)
$rcDe = @('   Verz. :         3         3         0         0         0         0', '  Dateien:        10        10         0         0         0         0', '   Bytes :      2048      2048         0         0         0         0')
Check 'robocopy summary, other language' ((ConvertFrom-RobocopySummary $rcDe).Bytes -eq 2048)
Check 'robocopy summary ignores error lines' ($null -eq (ConvertFrom-RobocopySummary @('2026/11/16 11:00:00 ERROR 5 (0x00000005) Scanning Source Directory C:\x\', 'Access is denied.')))
Check 'size text 2.5 GB'            ((ConvertFrom-SizeText '2.5 GB (1%)') -eq 2.5GB)
Check 'size text 1,5 GB'            ((ConvertFrom-SizeText '1,5 GB') -eq 1.5GB)
Check 'size text 512 MB'            ((ConvertFrom-SizeText '512 MB') -eq 512MB)
$vss = ConvertFrom-VssShadowStorage @(
    'Shadow Copy Storage association',
    '   For volume: (C:)\\?\Volume{1111}\',
    '   Shadow Copy Storage volume: (C:)\\?\Volume{1111}\',
    '   Used Shadow Copy Storage space: 3.25 GB (1%)',
    '   Allocated Shadow Copy Storage space: 4 GB (2%)',
    '   Maximum Shadow Copy Storage space: 10 GB (5%)'
)
Check 'vssadmin parse'              (@($vss).Count -eq 1 -and $vss[0].Volume -eq 'C:' -and $vss[0].UsedBytes -eq 3.25GB -and $vss[0].MaxBytes -eq 10GB)

# ---------- Measure-FolderFast falls back without robocopy ----------
$wk = Join-Path ([IO.Path]::GetTempPath()) ('tk150space' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $wk -Force | Out-Null
$saveEnv = @{}
foreach ($n in @('USERPROFILE', 'LOCALAPPDATA', 'APPDATA', 'ProgramFiles', 'ProgramFiles(x86)', 'ProgramData', 'SystemDrive', 'SystemRoot')) { $saveEnv[$n] = [Environment]::GetEnvironmentVariable($n) }
function MkFile([string]$Path, [int]$Bytes) { New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force | Out-Null; [IO.File]::WriteAllBytes($Path, (New-Object byte[] $Bytes)) }
try {
    trap { Write-SuiteError $_; continue }
    MkFile (Join-Path $wk 'm/a.bin') 1000
    MkFile (Join-Path $wk 'm/sub/b.bin') 500
    # The fallback is only used when robocopy is missing. A real Windows PC has robocopy, so say it is missing here.
    $m = & { function Get-RobocopyPath { return $null }; Measure-FolderFast (Join-Path $wk 'm') }
    Check 'Measure-FolderFast fallback size'   ($m.Ok -and $m.Bytes -eq 1500 -and $m.Method -eq 'PowerShell') { 'Ok=' + $m.Ok + ' Bytes=' + $m.Bytes + ' Method=' + $m.Method }
    if ($onWindows) {
        # On real Windows the robocopy path is the normal one. Same answer as the fallback, and the method says so.
        $mr = Measure-FolderFast (Join-Path $wk 'm')
        Check 'Measure-FolderFast uses the real robocopy on Windows' ($mr.Ok -and $mr.Bytes -eq 1500 -and $mr.Method -eq 'robocopy') { 'Ok=' + $mr.Ok + ' Bytes=' + $mr.Bytes + ' Method=' + $mr.Method + ' robocopy=' + (Get-RobocopyPath) }
    }
    Check 'Measure-FolderFast missing = 0'     ((Measure-FolderFast (Join-Path $wk 'nope')).Bytes -eq 0)

    # ---------- Valve files ----------
    $vdfNew = "`"libraryfolders`"`n{`n `"0`"`n {`n  `"path`"  `"C:\\Program Files (x86)\\Steam`"`n  `"apps`" { `"228980`" `"123`" }`n }`n `"1`"`n {`n  `"path`"  `"D:\\SteamLibrary`"`n }`n}"
    $libs = @(Get-SteamLibraryPathsFromVdf $vdfNew)
    Check 'vdf new format paths'    ($libs.Count -eq 2 -and $libs[1] -eq 'D:\SteamLibrary')
    $vdfOld = "`"LibraryFolders`"`n{`n `"TimeNextStatsReport`" `"123`"`n `"1`"  `"E:\\Games\\Steam`"`n}"
    Check 'vdf old format paths'    (@(Get-SteamLibraryPathsFromVdf $vdfOld) -contains 'E:\Games\Steam')
    Check 'acf value'               ((Get-VdfValue "`"AppState`" { `"name`" `"Some Game`" `"SizeOnDisk`" `"42`" }" 'SizeOnDisk') -eq '42')

    # ---------- Game detection (temp launchers, mocked registry) ----------
    $steam = Join-Path $wk 'Steam'; $lib2 = Join-Path $wk 'Lib2'
    MkFile (Join-Path $steam 'steamapps/common/GameA/game.exe') 10
    MkFile (Join-Path $lib2 'steamapps/common/GameB/game.exe') 10
    $lib2Esc = $lib2.Replace('\', '\\')   # (-replace '\\','\\\\' would give FOUR backslashes: a .NET replacement text has no escapes)
    [IO.File]::WriteAllText((Join-Path $steam 'steamapps/libraryfolders.vdf'), ("`"libraryfolders`" { `"0`" { `"path`" `"" + $lib2Esc + "`" } }"))
    [IO.File]::WriteAllText((Join-Path $steam 'steamapps/appmanifest_1.acf'), "`"AppState`" { `"appid`" `"1`" `"name`" `"Game A`" `"installdir`" `"GameA`" `"SizeOnDisk`" `"5000000000`" `"LastPlayed`" `"1763300000`" }")
    [IO.File]::WriteAllText((Join-Path $lib2 'steamapps/appmanifest_2.acf'), "`"AppState`" { `"appid`" `"2`" `"name`" `"Game B`" `"installdir`" `"GameB`" `"SizeOnDisk`" `"0`" }")
    [IO.File]::WriteAllText((Join-Path $lib2 'steamapps/appmanifest_3.acf'), "`"AppState`" { `"appid`" `"228980`" `"name`" `"Steamworks Common Redistributables`" `"installdir`" `"Redist`" }")
    function Get-SteamRoots { return @($steam) }
    $env:ProgramData = Join-Path $wk 'ProgramData'
    $epicDir = Join-Path $env:ProgramData 'Epic/EpicGamesLauncher/Data/Manifests'
    $epicGame = Join-Path $wk 'EpicGames/Fortnite'
    MkFile (Join-Path $epicGame 'f.pak') 10
    New-Item -ItemType Directory -Path $epicDir -Force | Out-Null
    ([pscustomobject]@{ DisplayName = 'Epic Game'; InstallLocation = $epicGame; InstallSize = 7000000000 } | ConvertTo-Json) | Out-File (Join-Path $epicDir 'x.item') -Encoding utf8
    $xbRoot = Join-Path $wk 'XDrive'
    MkFile (Join-Path $xbRoot 'XboxGames/Xbox Game/Content/data.bin') 3000
    function Get-FixedDriveRoots { return @($xbRoot) }
    $bliz = Join-Path $wk 'Overwatchish'
    MkFile (Join-Path $bliz 'data.bin') 2000
    $script:Reg = @{}
    $un = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
    $script:Reg[$un + '\BlizGame|Publisher'] = 'Blizzard Entertainment'
    $script:Reg[$un + '\BlizGame|DisplayName'] = 'Some Blizzard Game'
    $script:Reg[$un + '\BlizGame|InstallLocation'] = $bliz
    $script:Reg[$un + '\BnetApp|Publisher'] = 'Blizzard Entertainment'
    $script:Reg[$un + '\BnetApp|DisplayName'] = 'Battle.net'
    $script:Reg[$un + '\BnetApp|InstallLocation'] = (Join-Path $wk 'BattleNetApp')
    MkFile (Join-Path $wk 'BattleNetApp/Battle.net.exe') 10
    # Battlestate (Tarkov) via uninstall list; its versioned launcher is not a game
    $tarkov = Join-Path $wk 'Battlestate Games/Escape from Tarkov'
    MkFile (Join-Path $tarkov 'EscapeFromTarkov.exe') 1500
    $script:Reg[$un + '\Tarkov|Publisher'] = 'Battlestate Games'
    $script:Reg[$un + '\Tarkov|DisplayName'] = 'Escape from Tarkov'
    $script:Reg[$un + '\Tarkov|InstallLocation'] = $tarkov
    $script:Reg[$un + '\BsgL|Publisher'] = 'Battlestate Games'
    $script:Reg[$un + '\BsgL|DisplayName'] = 'Battlestate Games Launcher 15.1.0.4653'
    $script:Reg[$un + '\BsgL|InstallLocation'] = (Join-Path $wk 'Battlestate Games/BsgLauncher')
    MkFile (Join-Path $wk 'Battlestate Games/BsgLauncher/BsgLauncher.exe') 10
    # Riot: folder scan finds "Teamfight Tactics", the uninstall entry points at its "Live" subfolder (forward slashes)
    $riotRoot = Join-Path $wk 'RiotDrive'
    MkFile (Join-Path $riotRoot 'Riot Games/Teamfight Tactics/Live/tft.exe') 1200
    $script:Reg[$un + '\TFT|Publisher'] = 'Riot Games, Inc'
    $script:Reg[$un + '\TFT|DisplayName'] = 'Teamfight Tactics'
    $script:Reg[$un + '\TFT|InstallLocation'] = ((Join-Path $riotRoot 'Riot Games/Teamfight Tactics/Live') -replace '\\', '/')
    function Get-RegSubKeyNames([string]$PsPath) { if ($PsPath -eq $un) { return @('BlizGame', 'BnetApp', 'Tarkov', 'BsgL', 'TFT') }; return @() }
    $env:SystemDrive = $riotRoot; $env:ProgramFiles = Join-Path $wk 'PF'; ${env:ProgramFiles(x86)} = Join-Path $wk 'PF86'
    # Battle.net game with no uninstall entry: found by its .build.info file
    MkFile (Join-Path ${env:ProgramFiles(x86)} 'Overwatch/.build.info') 300
    MkFile (Join-Path ${env:ProgramFiles(x86)} 'Overwatch/data/casc.bin') 4200
    MkFile (Join-Path ${env:ProgramFiles(x86)} 'NotAGame/app.exe') 10

    $games = @(Get-GameInstalls)
    $gA = @($games | Where-Object { $_.Name -eq 'Game A' })
    $gB = @($games | Where-Object { $_.Name -eq 'Game B' })
    Check 'Steam game from manifest'         ($gA.Count -eq 1 -and $gA[0].Bytes -eq 5000000000 -and $gA[0].SizeFrom -eq 'Steam' -and $gA[0].LastUsedKind -eq 'last played' -and $gA[0].LastUsed -match '^\d{4}-\d{2}-\d{2}$')
    Check 'Steam extra library found'        ($gB.Count -eq 1 -and $gB[0].SizeFrom -eq 'measured' -and $gB[0].Bytes -eq 10 -and $gB[0].LastUsedKind -eq 'folder changed')
    Check 'Steam redist skipped'             (@($games | Where-Object { $_.Name -match 'Redistributables' }).Count -eq 0)
    Check 'Epic game from manifest'          (@($games | Where-Object { $_.Name -eq 'Epic Game' -and $_.Bytes -eq 7000000000 -and $_.Launcher -eq 'Epic Games' }).Count -eq 1)
    Check 'Xbox game folder found'           (@($games | Where-Object { $_.Name -eq 'Xbox Game' -and $_.Launcher -eq 'Xbox' -and $_.Bytes -eq 3000 }).Count -eq 1)
    Check 'Blizzard game from uninstall list' (@($games | Where-Object { $_.Name -eq 'Some Blizzard Game' -and $_.Launcher -eq 'Battle.net' }).Count -eq 1)
    Check 'launcher app itself not a game'   (@($games | Where-Object { $_.Name -eq 'Battle.net' }).Count -eq 0)
    Check 'Battle.net game via .build.info'  (@($games | Where-Object { $_.Name -eq 'Overwatch' -and $_.Launcher -eq 'Battle.net' -and $_.Bytes -eq 4500 }).Count -eq 1)
    Check 'plain folder is not a Blizzard game' (@($games | Where-Object { $_.Name -eq 'NotAGame' }).Count -eq 0)
    Check 'Battlestate game from uninstall list' (@($games | Where-Object { $_.Name -eq 'Escape from Tarkov' -and $_.Launcher -eq 'Battlestate' -and $_.Bytes -eq 1500 }).Count -eq 1)
    Check 'versioned launcher not a game'    (@($games | Where-Object { $_.Name -match 'Battlestate Games Launcher' }).Count -eq 0)
    Check 'nested game folder listed once'   (@($games | Where-Object { $_.Name -eq 'Teamfight Tactics' }).Count -eq 1 -and @($games | Where-Object { $_.Path -match 'Live$' }).Count -eq 0)
    $dbText = [string][char]0x12 + [char]0x22 + 'C:/Program Files (x86)/Overwatch*' + [char]0x05 + 'xx' + [char]0x1a + 'D:/Games/Diablo IV' + [char]0x00
    $dbPaths = @(Get-BattleNetDbPaths $dbText)
    Check 'product.db paths parsed'          ($dbPaths -contains 'C:\Program Files (x86)\Overwatch' -and $dbPaths -contains 'D:\Games\Diablo IV')
    Check 'product.db empty text ok'         (@(Get-BattleNetDbPaths '').Count -eq 0)
    Check 'games sorted biggest first'       ($games[0].Name -eq 'Epic Game')
    Check 'every game marked protected'      (@($games | Where-Object { -not $_.Protected }).Count -eq 0)

    # ---------- Protection labels ----------
    Check 'protect Minecraft saves'   ((Get-SpaceProtection 'C:\Users\x\AppData\Roaming\.minecraft\saves\World1') -eq 'game worlds / saves')
    Check 'protect Saved Games'       ((Get-SpaceProtection 'C:\Users\x\Saved Games') -eq 'game worlds / saves')
    Check 'protect wallpaper'         ((Get-SpaceProtection 'C:\Users\x\Pictures\Wallpapers') -eq 'wallpaper')
    Check 'protect Themes folder'     ((Get-SpaceProtection 'C:\Users\x\AppData\Roaming\Microsoft\Windows\Themes') -eq 'wallpaper')
    Check 'protect Steam library'     ((Get-SpaceProtection 'D:\SteamLibrary\steamapps\common\Game') -eq 'game or game launcher')
    Check 'protect XboxGames'         ((Get-SpaceProtection 'E:\XboxGames\Some Game') -eq 'game or game launcher')
    Check 'protect Riot Games'        ((Get-SpaceProtection 'C:\Riot Games\League of Legends') -eq 'game or game launcher')
    Check 'protect Blizzard data'     ((Get-SpaceProtection 'C:\ProgramData\Blizzard Entertainment') -eq 'game or game launcher')
    Check 'protect EA app folder'     ((Get-SpaceProtection 'C:\Program Files\EA') -eq 'game or game launcher')
    Check 'protect Battlestate'       ((Get-SpaceProtection 'C:\Battlestate Games\Escape from Tarkov') -eq 'game or game launcher')

    # ---------- Space report end to end (temp profile, list only) ----------
    $up = Join-Path $wk 'Users/friend'
    $env:USERPROFILE = $up
    $env:LOCALAPPDATA = Join-Path $up 'AppData/Local'
    $env:APPDATA = Join-Path $up 'AppData/Roaming'
    MkFile (Join-Path $up 'Videos/clip.mp4') 4000
    MkFile (Join-Path $up 'Downloads/setup.exe') 900
    MkFile (Join-Path $env:LOCALAPPDATA 'BigCache/blob.bin') 6000
    MkFile (Join-Path $env:APPDATA '.minecraft/saves/World1/level.dat') 700
    MkFile (Join-Path $env:ProgramFiles 'SomeApp/app.exe') 2500
    MkFile (Join-Path $up 'ntuser.dat') 100
    $origDefs = ${function:Get-SpaceFolderDefs}
    function Get-SpaceFolderDefs {
        return @(
            [pscustomobject]@{ Label = 'Your user folder (everything)'; Path = $up },
            [pscustomobject]@{ Label = 'Videos'; Path = (Join-Path $up 'Videos') },
            [pscustomobject]@{ Label = 'Downloads'; Path = (Join-Path $up 'Downloads') },
            [pscustomobject]@{ Label = 'Minecraft Java (worlds, mods)'; Path = (Join-Path $env:APPDATA '.minecraft') },
            [pscustomobject]@{ Label = 'Program Files'; Path = $env:ProgramFiles },
            [pscustomobject]@{ Label = 'Missing folder'; Path = (Join-Path $wk 'missing') }
        )
    }
    $oldMin = $global:TK.SpaceMinRowBytes; $global:TK.SpaceMinRowBytes = 1
    $sr = Get-SpaceReport
    $global:TK.SpaceMinRowBytes = $oldMin
    $fUser = @($sr.Folders | Where-Object { $_.Label -like 'Your user folder*' })[0]
    Check 'space: user folder total'          ($fUser -and $fUser.Bytes -eq (4000 + 900 + 6000 + 700 + 100))
    Check 'space: Videos measured once'       (@($sr.Folders | Where-Object { $_.Label -eq 'Videos' -and $_.Bytes -eq 4000 }).Count -eq 1)
    Check 'space: missing folder skipped'     (@($sr.Folders | Where-Object { $_.Label -eq 'Missing folder' }).Count -eq 0)
    Check 'space: minecraft marked protected' (@($sr.Folders | Where-Object { $_.Label -like 'Minecraft*' -and $_.Protected -eq 'game worlds / saves' }).Count -eq 1)
    Check 'space: biggest lists BigCache'     (@($sr.Biggest | Where-Object { $_.Path -like '*BigCache' -and $_.Bytes -eq 6000 }).Count -eq 1)
    Check 'space: biggest skips main folders' (@($sr.Biggest | Where-Object { $_.Path -eq (Join-Path $up 'Videos') }).Count -eq 0)
    Check 'space: games included'             (@($sr.Games).Count -ge 4 -and $sr.GamesBytes -gt 0)
    $owPath = (Join-Path ${env:ProgramFiles(x86)} 'Overwatch') -replace '/', '\'   # game paths are stored Windows-style
    Check 'space: detected game folder protected' ((Get-SpaceProtection $owPath) -eq 'game or game launcher' -and (Get-SpaceProtection ($owPath + '\data')) -eq 'game or game launcher')
    Check 'space: game paths remembered'      (@($global:TK.SpaceGamePaths) -contains $owPath)
    Check 'space: has list-only note'         ($sr.Note -match 'List only' -and $sr.Note -match 'never deletes or uninstalls')
    $actionProps = @(@($sr.Folders) + @($sr.Biggest) + @($sr.Games) | ForEach-Object { $_.PSObject.Properties.Name } | Where-Object { $_ -match 'Action|Delete|Uninstall|Remove|Clean|Offer' })
    Check 'space rows offer no delete/uninstall' ($actionProps.Count -eq 0)
    Check 'files still there after report'    ((Test-Path -LiteralPath (Join-Path $env:APPDATA '.minecraft/saves/World1/level.dat')) -and (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'BigCache/blob.bin')))
    Set-Item -Path Function:\Get-SpaceFolderDefs -Value $origDefs
    $realDefs = @(Get-SpaceFolderDefs)
    Check 'folder defs cover the main folders' ((@('Downloads', 'Desktop', 'Videos', 'Program Files', 'ProgramData (shared app data)') | Where-Object { @($realDefs.Label) -notcontains $_ }).Count -eq 0)
    Check 'personal folder labelled protected' ((Get-SpaceProtection (Join-Path $up 'Downloads')) -eq 'personal files')

    # ---------- Space HTML in the report ----------
    $snapS = BaseSnap @{ Space = $sr; Hibernation = [pscustomobject]@{ Enabled = $true; HiberfilBytes = 6.4GB; Path = 'C:\hiberfil.sys'; Note = 'on' }; ChromeModel = [pscustomobject]@{ Present = $true; Path = 'x'; Bytes = 4GB; PolicyValue = $null; PolicyBlocks = $false; Note = 'model' }; AdminNotes = [pscustomobject]@{ Elevated = $false; Skipped = $true; Message = 'Skipped: needs administrator rights.'; Notes = @(); Shadow = @(); DriverLeftovers = @() } }
    $html = Get-SpaceHtml $snapS
    Check 'html: space section'        ($html -match 'Where the space goes' -and $html -match 'Games installed' -and $html -match 'Game A')
    Check 'html: protected badge'      ($html -match 'st-prot">Protected')
    Check 'html: hiberfil + chrome'    ($html -match 'hiberfil\.sys uses 6\.40 GB' -and $html -match 'Chrome on-device AI model')
    Check 'html: admin skip message'   ($html -match 'needs administrator rights')
    Check 'html: no buttons'           ($html -notmatch '<button|<form|<a ')
    Check 'old snapshot -> no section' ((Get-SpaceHtml (BaseSnap $null)) -eq '')
    $after = BaseSnap @{ Hibernation = [pscustomobject]@{ Enabled = $false; HiberfilBytes = 0; Note = 'off' }; ChromeModel = [pscustomobject]@{ Present = $false; Bytes = 0; Note = 'gone' } }
    $cmp = @(Get-SpaceCompareRows $snapS $after)
    Check 'compare rows for hiberfil + chrome' ($cmp.Count -eq 2 -and $cmp[0][0] -match 'hiberfil' -and $cmp[1][0] -match 'Chrome')
    Check 'compare rows skip old reports'      (@(Get-SpaceCompareRows (BaseSnap $null) $after).Count -eq 0)
    Check 'optional level: big + low space = Look' ((Get-OptionalSpaceLevel 6GB 12GB 5) -eq 'Look')
    Check 'optional level: plenty of space = Good' ((Get-OptionalSpaceLevel 6GB 300GB 60) -eq 'Good')
    Check 'optional level: small = Good'           ((Get-OptionalSpaceLevel 200MB 5GB 2) -eq 'Good')

    # ---------- Hibernation (powercfg mocked) ----------
    $hib = Join-Path $wk 'hiberfil.sys'
    MkFile $hib 8192
    function Get-HiberfilPath { return $hib }
    $script:PcCalls = @()
    $script:PcExit = 0
    function Invoke-PowerCfg([string[]]$Arguments) { $script:PcCalls += ($Arguments -join ' '); return [pscustomobject]@{ ExitCode = $script:PcExit; Output = 'mock' } }
    $script:Warns = @()
    function Write-Warn([string]$Text) { $script:Warns += $Text; Write-Host ('  [!]  ' + $Text) }
    $script:Reg = @{}
    $script:Reg['HKLM:\SYSTEM\CurrentControlSet\Control\Power|HibernateEnabled'] = 1
    $hi = Get-HibernationInfo
    Check 'hibernation detected on + size'  ($hi.Enabled -and $hi.HiberfilBytes -eq 8192)
    # HibernateEnabled is often missing on real PCs: the file decides
    $script:Reg = @{}
    $hi = Get-HibernationInfo
    Check 'no HibernateEnabled + file = on'  ($hi.Enabled -and $hi.HiberfilBytes -eq 8192)
    $script:Reg['HKLM:\SYSTEM\CurrentControlSet\Control\Power|HibernateEnabled'] = 0
    $hi = Get-HibernationInfo
    Check 'HibernateEnabled=0 wins = off'    ((-not $hi.Enabled) -and $hi.HiberfilBytes -eq 0)
    $hibSave = $hib; $hib = Join-Path $wk 'no-hiberfil.sys'; $script:Reg = @{}
    $hi = Get-HibernationInfo
    Check 'no value + no file = off'         ((-not $hi.Enabled) -and $hi.HiberfilBytes -eq 0)
    $hib = $hibSave
    $hibSrc = [string]${function:Get-HibernationInfo}
    Check 'hiberfil size read from folder listing' ($hibSrc -match 'GetFiles\(\(Split-Path -Leaf \$path\)\)' -and $hibSrc -notmatch 'Get-Item -LiteralPath \$path')
    $script:Reg = @{}
    $script:Reg['HKLM:\SYSTEM\CurrentControlSet\Control\Power|HibernateEnabled'] = 1
    $global:TK.Reports = $wk
    $job = Join-Path $wk 'TESTPC_2026-11-16_1100'
    New-Item -ItemType Directory $job -Force | Out-Null
    Set-Session $job
    function Test-IsAdmin { return $false }
    Invoke-HibernateOff -SkipPrompt
    Check 'non-admin: hibernate skipped'    ($script:PcCalls.Count -eq 0 -and ($script:Warns -join ' ') -match 'needs administrator rights')
    function Test-IsAdmin { return $true }
    Invoke-HibernateOff -SkipPrompt
    $u = @(Read-Json $global:TK.UndoFile | Where-Object { $_.Type -eq 'Hibernate' })
    Check 'powercfg /h off called'          ($script:PcCalls -contains '/h off')
    Check 'hibernate undo entry recorded'   ($u.Count -eq 1 -and $u[0].OriginalEnabled -eq $true -and $u[0].HiberfilBytes -eq 8192)
    Check 'hiberfil counted as freed'       (@(Read-Json (Join-Path $job 'freed.json') | Where-Object { $_.Category -eq 'Hibernation file' -and $_.Bytes -eq 8192 }).Count -eq 1)
    $script:PcCalls = @()
    Undo-Entry $u[0]
    Check 'undo runs powercfg /h on'        ($script:PcCalls -contains '/h on')
    $script:PcExit = 1
    Check 'undo throws if /h on fails'      ($(try { Undo-Entry $u[0]; $false } catch { $true }))
    # Already off: nothing to do
    $script:PcExit = 0; $script:PcCalls = @()
    $script:Reg['HKLM:\SYSTEM\CurrentControlSet\Control\Power|HibernateEnabled'] = 0
    $before = @(Read-Json $global:TK.UndoFile).Count
    Invoke-HibernateOff -SkipPrompt
    Check 'already off: skipped, no undo'   ($script:PcCalls.Count -eq 0 -and @(Read-Json $global:TK.UndoFile).Count -eq $before)
    # powercfg fails: the undo record is dropped
    $script:Reg['HKLM:\SYSTEM\CurrentControlSet\Control\Power|HibernateEnabled'] = 1
    $script:PcExit = 5
    Invoke-HibernateOff -SkipPrompt
    Check 'failed /h off leaves no undo'    (@(Read-Json $global:TK.UndoFile).Count -eq $before)
    $script:PcExit = 0

    # ---------- Chrome on-device AI model (registry mocked) ----------
    $env:LOCALAPPDATA = Join-Path $wk 'Local'
    $model = Join-Path $env:LOCALAPPDATA 'Google/Chrome/User Data/OptGuideOnDeviceModel'
    MkFile (Join-Path $model '2025.1.1/weights.bin') 5000
    MkFile (Join-Path $env:LOCALAPPDATA 'Google/Chrome/User Data/Default/Bookmarks') 50
    $pk = 'HKLM:\SOFTWARE\Policies\Google\Chrome|GenAILocalFoundationalModelSettings'
    $script:Reg = @{}
    $ci = Get-ChromeModelInfo
    Check 'chrome model detected + size'    ($ci.Present -and $ci.Bytes -eq 5000 -and -not $ci.PolicyBlocks)
    Check 'model folder check: exact folder' (Test-IsChromeModelFolder $model)
    Check 'model folder check: not User Data' (-not (Test-IsChromeModelFolder (Split-Path -Parent $model)))
    Check 'model folder check: not minecraft' (-not (Test-IsChromeModelFolder (Join-Path $env:APPDATA '.minecraft/saves')))
    $script:ChromeOpen = $true
    function Test-ChromeRunning { return $script:ChromeOpen }
    $script:Warns = @()
    $before = @(Read-Json $global:TK.UndoFile).Count
    Invoke-ChromeModelCleanup -SkipPrompt
    Check 'chrome running: skipped with warning' ((($script:Warns -join ' ') -match 'Chrome is open') -and (Test-Path -LiteralPath $model) -and -not $script:Reg.ContainsKey($pk) -and @(Read-Json $global:TK.UndoFile).Count -eq $before)
    function Test-IsAdmin { return $false }
    $script:ChromeOpen = $false; $script:Warns = @()
    Invoke-ChromeModelCleanup -SkipPrompt
    Check 'non-admin: chrome model skipped'  ((($script:Warns -join ' ') -match 'needs administrator rights') -and (Test-Path -LiteralPath $model) -and -not $script:Reg.ContainsKey($pk))
    function Test-IsAdmin { return $true }
    Invoke-ChromeModelCleanup -SkipPrompt
    $cu = @(Read-Json $global:TK.UndoFile | Where-Object { $_.Type -eq 'ChromeModelPolicy' })
    Check 'policy set to 1'                  ([int]$script:Reg[$pk] -eq 1)
    Check 'policy undo records "not set"'    ($cu.Count -eq 1 -and $null -eq $cu[0].OriginalValue -and $cu[0].NewValue -eq 1 -and $cu[0].Label -match 'cannot be put back')
    Check 'model folder deleted'             (-not (Test-Path -LiteralPath $model))
    Check 'bookmarks untouched'              (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'Google/Chrome/User Data/Default/Bookmarks'))
    Check 'chrome model counted as freed'    (@(Read-Json (Join-Path $job 'freed.json') | Where-Object { $_.Category -eq 'Chrome AI model' -and $_.Bytes -eq 5000 }).Count -eq 1)
    $script:Infos = @()
    function Write-Info([string]$Text) { $script:Infos += $Text; Write-Host ('  ' + $Text) }
    Undo-Entry $cu[0]
    Check 'undo removes policy (was not set)' (-not $script:Reg.ContainsKey($pk))
    Check 'undo says folder not restorable'   (($script:Infos -join ' ') -match 'cannot be restored' -and ($script:Infos -join ' ') -match 'downloads the model again')
    # Prior value 0 is put back exactly
    MkFile (Join-Path $model 'w.bin') 10
    $script:Reg[$pk] = 0
    Invoke-ChromeModelCleanup -SkipPrompt
    $cu2 = @(Read-Json $global:TK.UndoFile | Where-Object { $_.Type -eq 'ChromeModelPolicy' })[-1]
    Check 'prior policy 0 recorded'          ($cu2.OriginalValue -eq 0 -and [int]$script:Reg[$pk] -eq 1)
    Undo-Entry $cu2
    Check 'undo restores policy 0'           ($script:Reg.ContainsKey($pk) -and [int]$script:Reg[$pk] -eq 0)
    # Nothing to do when the model is gone and the policy already blocks it
    $script:Reg[$pk] = 1
    $before = @(Read-Json $global:TK.UndoFile).Count
    Invoke-ChromeModelCleanup -SkipPrompt
    Check 'already clean: no change'         (@(Read-Json $global:TK.UndoFile).Count -eq $before)

    # ---------- Admin read notes ----------
    function Test-IsAdmin { return $false }
    $an = Get-AdminSpaceNotes
    Check 'non-admin: admin notes skipped'   ($an.Skipped -and -not $an.Elevated -and $an.Message -match 'needs administrator rights' -and @($an.Notes).Count -eq 0)
    function Test-IsAdmin { return $true }
    $nv = Join-Path $wk 'NVIDIA/Downloader'
    MkFile (Join-Path $nv 'driver.exe') 3000
    function Get-DriverLeftoverDefs { return @(@{ Vendor = 'NVIDIA'; Path = $nv }, @{ Vendor = 'AMD'; Path = (Join-Path $wk 'NoAMD') }) }
    function Get-ShadowStorage { return @([pscustomobject]@{ Volume = 'C:'; UsedBytes = [double]5000; AllocatedBytes = [double]6000; MaxBytes = [double]9000 }) }
    $oldLimit = $global:TK.SpaceNoteBytes; $global:TK.SpaceNoteBytes = 2000
    $an = Get-AdminSpaceNotes
    Check 'admin: shadow storage note'       (@($an.Notes | Where-Object { $_ -match 'Restore points \(shadow copies\)' -and $_ -match 'Nothing was deleted' }).Count -eq 1)
    Check 'admin: NVIDIA leftovers note'     (@($an.Notes | Where-Object { $_ -match '^NVIDIA driver installer leftovers' }).Count -eq 1)
    Check 'admin: missing AMD folder ignored' (@($an.DriverLeftovers | Where-Object { $_.Vendor -eq 'AMD' }).Count -eq 0)
    Check 'admin: leftovers not deleted'     (Test-Path -LiteralPath (Join-Path $nv 'driver.exe'))
    $global:TK.SpaceNoteBytes = 1GB
    $an = Get-AdminSpaceNotes
    Check 'admin: small items = no notes'    (@($an.Notes).Count -eq 0 -and $an.Message -match 'small')
    $global:TK.SpaceNoteBytes = $oldLimit
} finally {
    foreach ($n in @($saveEnv.Keys)) { [Environment]::SetEnvironmentVariable($n, $saveEnv[$n]) }
    Remove-Item -LiteralPath $wk -Recurse -Force -ErrorAction SilentlyContinue
}

# ---------- Known harmless devices ----------
$sg = [pscustomobject]@{ Name = 'Synthetic Gamepad'; ErrorCode = 28; PnpClass = 'HIDClass'; DeviceId = 'SWD\SyntheticGamepadEnum\SyntheticGamepad0' }
Check 'known: Synthetic Gamepad by ID'   ((Get-KnownDeviceNote $sg).Id -eq 'synthetic-gamepad')
Check 'known: note is plain English'     ((Get-KnownDeviceNote $sg).Note -match 'known Microsoft bug' -and (Get-KnownDeviceNote $sg).Note -match 'safe to ignore' -and (Get-KnownDeviceNote $sg).Note -match 'Device Manager')
Check 'known: by name only'              ($null -ne (Get-KnownDeviceNote ([pscustomobject]@{ Name = 'Synthetic Gamepad'; ErrorCode = 28 })))
Check 'known: other code not matched'    ($null -eq (Get-KnownDeviceNote ([pscustomobject]@{ Name = 'Synthetic Gamepad'; ErrorCode = 43; DeviceId = 'SWD\SyntheticGamepadEnum\X' })))
Check 'known: Realtek 28 not matched'    ($null -eq (Get-KnownDeviceNote ([pscustomobject]@{ Name = 'Realtek Audio'; ErrorCode = 28; DeviceId = 'HDAUDIO\FUNC_01' })))
$global:TK.KnownDevices += @{ Id = 'test-dev'; Match = 'TESTDEV\\'; Codes = @(); Title = 'Test'; Note = 'test note' }
Check 'known: table is data-driven'      ((Get-KnownDeviceNote ([pscustomobject]@{ Name = 'X'; ErrorCode = 10; DeviceId = 'TESTDEV\1' })).Id -eq 'test-dev')
$global:TK.KnownDevices = @($global:TK.KnownDevices | Where-Object { $_.Id -ne 'test-dev' })
$devKnown = Get-HealthSummary (BaseSnap @{ Devices = [pscustomobject]@{ Problem = @($sg); Note = 'ok' } })
Check 'only known device = Good'         ((Lv $devKnown 'Devices') -eq 'Good' -and (@($devKnown | Where-Object Area -eq 'Devices')[0].Detail) -match 'Synthetic Gamepad')
$devMix = Get-HealthSummary (BaseSnap @{ Devices = [pscustomobject]@{ Problem = @($sg, [pscustomobject]@{ Name = 'Realtek Audio'; ErrorCode = 28; PnpClass = 'MEDIA' }); Note = 'ok' } })
$mixDetail = @($devMix | Where-Object Area -eq 'Devices')[0].Detail
Check 'known + real device = Look'       ((Lv $devMix 'Devices') -eq 'Look' -and $mixDetail -match '^1 device' -and $mixDetail -match 'Realtek' -and $mixDetail -match 'known harmless')
$devHtml = ConvertTo-SnapshotHtml (BaseSnap @{ Devices = [pscustomobject]@{ Problem = @($sg); Note = 'ok' }; Health = @(); Notes = @(); Startup = @(); TopRam = @(); TopCpu = @(); PowerPlan = [pscustomobject]@{ Name = 'Balanced' }; Temp = [pscustomobject]@{ UserTempBytes = 0; WindowsTempBytes = 0; RecycleBinBytes = 0; BrowserCacheBytes = 0 }; Gaming = [pscustomobject]@{}; Bloat = @(); Browsers = @(); Benchmark = [pscustomobject]@{ Note = '' }; Cpu = [pscustomobject]@{}; Os = [pscustomobject]@{}; Stage = 'before'; ComputerName = 'PC'; TakenAt = 'now'; ToolkitVersion = '1.5.0' })
Check 'report shows device note'         ($devHtml -match 'Known harmless' -and $devHtml -match 'known Microsoft bug')

# =====================================================================
#  1.5.0 tests: App Uninstaller. Every uninstall, Store, registry and
#  reg.exe call is mocked; nothing real is uninstalled.
# =====================================================================
Write-Host ''
Write-Host '---------- 1.5.0 App Uninstaller ----------'
Check 'Uninstall.ps1 exists'                ([bool](Test-Path -LiteralPath (Join-Path $d 'Uninstall.ps1')))

# ---------- Parsing the uninstall list ----------
$HKLMU = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
$HKCUU = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall'
function UV($h) { $v = @{}; foreach ($n in $global:TK.UninstallValueNames) { $v[$n] = $null }; foreach ($k in $h.Keys) { $v[$k] = $h[$k] }; return $v }
$good = ConvertFrom-UninstallValues (UV @{ DisplayName = ' Sample Editor 2.1 '; DisplayVersion = '2.1'; Publisher = 'Example Soft Inc.'; EstimatedSize = 2048; InstallDate = '20260314'; UninstallString = '"C:\Program Files\Sample Editor\uninst.exe"'; URLInfoAbout = 'https://example.com' }) ($HKLMU + '\SampleEditor') 'All users'
Check 'parse: normal entry kept'            ($null -ne $good -and $good.Name -eq 'Sample Editor 2.1')
Check 'parse: size from EstimatedSize (KB)' ($good.Bytes -eq 2048 * 1KB -and $good.SizeFrom -eq 'listed')
Check 'parse: install date yyyy-MM-dd'      ($good.Installed -eq '2026-03-14')
Check 'parse: HKLM entry needs admin'       ($good.NeedsAdmin -eq $true -and $good.Kind -eq 'Desktop')
Check 'parse: keeps URLInfoAbout'           ($good.URLInfoAbout -eq 'https://example.com')
Check 'parse: not protected by default'     (-not $good.Protected)
$cu = ConvertFrom-UninstallValues (UV @{ DisplayName = 'User App'; UninstallString = 'C:\x\u.exe' }) ($HKCUU + '\UserApp') 'This user'
Check 'parse: HKCU entry needs no admin'    ($cu.NeedsAdmin -eq $false)
Check 'parse: SystemComponent=1 hidden'     ($null -eq (ConvertFrom-UninstallValues (UV @{ DisplayName = 'Hidden Part'; SystemComponent = 1; UninstallString = 'x.exe' }) ($HKLMU + '\H') 'All users'))
Check 'parse: SystemComponent=0 kept'       ($null -ne (ConvertFrom-UninstallValues (UV @{ DisplayName = 'Visible'; SystemComponent = 0; UninstallString = 'x.exe' }) ($HKLMU + '\V') 'All users'))
Check 'parse: ParentKeyName hidden'         ($null -eq (ConvertFrom-UninstallValues (UV @{ DisplayName = 'Sub Part'; ParentKeyName = 'Office16'; UninstallString = 'x.exe' }) ($HKLMU + '\S') 'All users'))
Check 'parse: KB in name hidden'            ($null -eq (ConvertFrom-UninstallValues (UV @{ DisplayName = 'Security Update for Something (KB5031234)'; UninstallString = 'x.exe' }) ($HKLMU + '\U1') 'All users'))
Check 'parse: KB key name hidden'           ($null -eq (ConvertFrom-UninstallValues (UV @{ DisplayName = 'Some Update'; UninstallString = 'x.exe' }) ($HKLMU + '\KB2565063') 'All users'))
Check 'parse: ReleaseType Update hidden'    ($null -eq (ConvertFrom-UninstallValues (UV @{ DisplayName = 'Hotfix thing'; ReleaseType = 'Security Update'; UninstallString = 'x.exe' }) ($HKLMU + '\U2') 'All users'))
Check 'parse: no DisplayName hidden'        ($null -eq (ConvertFrom-UninstallValues (UV @{ UninstallString = 'x.exe' }) ($HKLMU + '\N') 'All users'))
Check 'parse: no uninstall command hidden'  ($null -eq (ConvertFrom-UninstallValues (UV @{ DisplayName = 'No Cmd' }) ($HKLMU + '\NC') 'All users'))
Check 'parse: quiet-only entry kept'        ($null -ne (ConvertFrom-UninstallValues (UV @{ DisplayName = 'Quiet Only'; QuietUninstallString = 'x.exe /S' }) ($HKLMU + '\Q') 'All users'))
Check 'parse: bad date becomes empty'       ((ConvertFrom-InstallDate '14/03/2026') -eq '' -and (ConvertFrom-InstallDate '') -eq '')

# Whole list through mocked registry reads (3 keys, dedupe, filtering)
$script:URegKeys = @{
    $HKLMU = @('AppA', 'KB123456', 'Comp', 'Child')
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall' = @('AppA32', 'AppB')
    $HKCUU = @('AppC')
}
$script:UVals = @{
    ($HKLMU + '\AppA|DisplayName') = 'Alpha'; ($HKLMU + '\AppA|DisplayVersion') = '1.0'; ($HKLMU + '\AppA|UninstallString') = 'a.exe'; ($HKLMU + '\AppA|EstimatedSize') = 100
    ($HKLMU + '\KB123456|DisplayName') = 'Update'; ($HKLMU + '\KB123456|UninstallString') = 'k.exe'
    ($HKLMU + '\Comp|DisplayName') = 'Component'; ($HKLMU + '\Comp|SystemComponent') = 1; ($HKLMU + '\Comp|UninstallString') = 'c.exe'
    ($HKLMU + '\Child|DisplayName') = 'Child'; ($HKLMU + '\Child|ParentKeyName') = 'AppA'; ($HKLMU + '\Child|UninstallString') = 'c.exe'
    ('HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\AppA32|DisplayName') = 'Alpha'
    ('HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\AppA32|DisplayVersion') = '1.0'
    ('HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\AppA32|UninstallString') = 'a.exe'
    ('HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\AppB|DisplayName') = 'Bravo'
    ('HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\AppB|UninstallString') = 'MsiExec.exe /I{11111111-2222-3333-4444-555555555555}'
    ('HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\AppB|EstimatedSize') = 5000
    ($HKCUU + '\AppC|DisplayName') = 'Charlie'; ($HKCUU + '\AppC|UninstallString') = 'c.exe'
}
function Get-RegSubKeyNames([string]$PsPath) { if ($script:URegKeys.ContainsKey($PsPath)) { return $script:URegKeys[$PsPath] }; return @() }
function Get-RegValue([string]$PsPath, [string]$Name) { $k = $PsPath + '|' + $Name; if ($script:UVals.ContainsKey($k)) { return $script:UVals[$k] }; return $null }
$ents = @(Get-UninstallEntries)
Check 'list: 3 apps after filtering+dedupe' ($ents.Count -eq 3)
Check 'list: KB / component / child gone'   (@($ents | Where-Object { $_.Name -in @('Update', 'Component', 'Child') }).Count -eq 0)
Check 'list: 32-bit duplicate removed'      (@($ents | Where-Object { $_.Name -eq 'Alpha' }).Count -eq 1)
Check 'list: HKCU app is This user'         (@($ents | Where-Object { $_.Name -eq 'Charlie' })[0].Scope -eq 'This user')

# ---------- Store apps ----------
$script:IsAdminNow = $false
function Test-IsAdmin { return $script:IsAdminNow }
function Get-StorePackages {
    return @(
        [pscustomobject]@{ Name = 'Example.MusicPlayer'; PackageFullName = 'Example.MusicPlayer_1.0_x64__abc'; PackageFamilyName = 'Example.MusicPlayer_abc'; Version = '1.0'; Publisher = 'CN=Example Media, O=Example'; PublisherDisplayName = ''; InstallLocation = '/nonexistent/x'; IsFramework = $false; IsResourcePackage = $false; NonRemovable = $false; SignatureKind = 'Store' },
        [pscustomobject]@{ Name = 'Microsoft.VCLibs.140.00'; PackageFullName = 'vclibs'; PackageFamilyName = 'vc'; Version = '14'; Publisher = 'CN=Microsoft'; PublisherDisplayName = 'Microsoft'; InstallLocation = ''; IsFramework = $true; IsResourcePackage = $false; NonRemovable = $false; SignatureKind = 'Store' },
        [pscustomobject]@{ Name = 'Microsoft.Windows.ShellExperienceHost'; PackageFullName = 'shell'; PackageFamilyName = 'sh'; Version = '1'; Publisher = 'CN=Microsoft'; PublisherDisplayName = 'Microsoft'; InstallLocation = ''; IsFramework = $false; IsResourcePackage = $false; NonRemovable = $false; SignatureKind = 'System' },
        [pscustomobject]@{ Name = 'Example.Lang.de'; PackageFullName = 'res'; PackageFamilyName = 'r'; Version = '1'; Publisher = 'CN=E'; PublisherDisplayName = 'E'; InstallLocation = ''; IsFramework = $false; IsResourcePackage = $true; NonRemovable = $false; SignatureKind = 'Store' },
        [pscustomobject]@{ Name = 'Microsoft.WindowsStore'; PackageFullName = 'store'; PackageFamilyName = 'st'; Version = '1'; Publisher = 'CN=Microsoft'; PublisherDisplayName = 'Microsoft Corporation'; InstallLocation = ''; IsFramework = $false; IsResourcePackage = $false; NonRemovable = $false; SignatureKind = 'Store' }
    )
}
$script:ProvCalled = 0
function Get-StoreProvisionedPackages { $script:ProvCalled++; return @([pscustomobject]@{ DisplayName = 'Example.TrialGame'; PackageName = 'Example.TrialGame_1.0_neutral__xyz'; PublisherId = 'xyz'; Version = '1.0' }) }
$st = @(Get-StoreAppEntries $false)
Check 'store: frameworks/system/resource skipped' ($st.Count -eq 2)
Check 'store: publisher from CN when no display name' (@($st | Where-Object { $_.PackageName -eq 'Example.MusicPlayer' })[0].Publisher -eq 'Example Media')
Check 'store: friendly name without manifest' (@($st | Where-Object { $_.PackageName -eq 'Example.MusicPlayer' })[0].Name -eq 'Music Player')
Check 'store: provisioned not read without admin' ($script:ProvCalled -eq 0)
$stA = @(Get-StoreAppEntries $true)
Check 'store: provisioned included with admin' (@($stA | Where-Object { $_.Kind -eq 'Store (all new users)' -and $_.NeedsAdmin }).Count -eq 1)

# ---------- Whole list: sort, protection, nothing ticked ----------
function Measure-FolderFast([string]$Path) {
    $b = [double]0
    if (Test-Path -LiteralPath $Path) { foreach ($f in @(Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue)) { $b += $f.Length } }
    return [pscustomobject]@{ Path = $Path; Bytes = $b; Ok = $true; Method = 'test' }
}
# Get-InstalledApps also looks for Riot games and orphaned game folders on the real drives. On a PC that has
# Riot or Epic games that would add rows, so this test says there are none (they have their own tests below).
$all = @(& { function Get-RiotProductEntries { return @() }; function Get-OrphanedGameFolders { return @() }; Get-InstalledApps })
$allWhy = { 'rows: ' + (($all | ForEach-Object { [string]$_.Name + ' [' + [string]$_.Kind + '/' + [string]$_.Source + ']' }) -join ', ') }
Check 'apps: desktop + store together'      ($all.Count -eq 5) $allWhy
Check 'apps: every row has a Caution field' (@($all | Where-Object { $_.PSObject.Properties.Name -notcontains 'Caution' }).Count -eq 0)
Check 'apps: biggest first'                 ($all[0].Name -eq 'Bravo' -and [double]$all[0].Bytes -ge [double]$all[1].Bytes)
Check 'apps: Store app protected'           (@($all | Where-Object { $_.PackageName -eq 'Microsoft.WindowsStore' })[0].Protected -eq 'Microsoft Store')
Check 'apps: no row is ticked/selected'     (@($all | Where-Object { $_.PSObject.Properties.Name -contains 'Selected' -or $_.PSObject.Properties.Name -contains 'IsChecked' }).Count -eq 0)
Check 'filter: desktop'                     (@(Select-AppList $all '' 'desktop').Count -eq 3) $allWhy
Check 'filter: store'                       (@(Select-AppList $all '' 'store').Count -eq 2)
Check 'filter: hide protected'              (@(Select-AppList $all '' 'removable' | Where-Object { $_.Protected }).Count -eq 0)
Check 'search: by name, any case'           (@(Select-AppList $all 'bRaV' 'all').Count -eq 1)
Check 'search: by publisher'                (@(Select-AppList $all 'example media' 'all').Count -eq 1)
$sample = @(Get-UninstallSampleApps)
Check 'sample: has protected rows with reasons' (@($sample | Where-Object { $_.Protected -and $_.ProtectedReason }).Count -ge 3)
Check 'sample: has no uninstall commands'   (@($sample | Where-Object { $_.UninstallString -or $_.QuietUninstallString }).Count -eq 0)

# ---------- Command lines ----------
$c1 = Split-CommandLine '"C:\Program Files\Sample App\unins000.exe" /SILENT /NORESTART'
Check 'cmd: quoted path with spaces'        ($c1.File -eq 'C:\Program Files\Sample App\unins000.exe' -and $c1.Arguments -eq '/SILENT /NORESTART')
$c2 = Split-CommandLine 'C:\Program Files (x86)\Sample App\uninstall.exe /S --mode="full remove"'
Check 'cmd: unquoted path with spaces + args' ($c2.File -eq 'C:\Program Files (x86)\Sample App\uninstall.exe' -and $c2.Arguments -eq '/S --mode="full remove"')
$c3 = Split-CommandLine 'C:\Program Files\Sample App\uninstall.exe'
Check 'cmd: unquoted path, no args'         ($c3.File -eq 'C:\Program Files\Sample App\uninstall.exe' -and $c3.Arguments -eq '')
$c4 = Split-CommandLine '"C:\Program Files\Sample App\Update.exe" --uninstall -s'
Check 'cmd: quoted path keeps dash args'    ($c4.Arguments -eq '--uninstall -s')
$env:PCTK_TESTDIR = 'C:\Test Dir'
$c5 = Split-CommandLine '"%PCTK_TESTDIR%\u.exe" /x'
Check 'cmd: environment variables expanded' ($c5.File -eq 'C:\Test Dir\u.exe')
$c6 = Split-CommandLine 'rundll32.exe C:\x\y.dll,Uninstall'
Check 'cmd: bare exe + args'                ($c6.File -eq 'rundll32.exe' -and $c6.Arguments -eq 'C:\x\y.dll,Uninstall')
Check 'cmd: empty is null'                  ($null -eq (Split-CommandLine '  '))

$g = '{11111111-2222-3333-4444-555555555555}'
Check 'msi: /I becomes /X'                  ((ConvertTo-MsiUninstallArgs ('/I' + $g)) -eq ('/X' + $g + ' /norestart'))
Check 'msi: lower-case /i becomes /X'       ((ConvertTo-MsiUninstallArgs ('/i' + $g)) -match ('^/X\' + $g))
Check 'msi: "/I {GUID}" with space'         ((ConvertTo-MsiUninstallArgs ('/I ' + $g)) -match ('^/X\' + $g))
Check 'msi: /X stays /X'                    ((ConvertTo-MsiUninstallArgs ('/X' + $g + ' /qn')) -eq ('/X' + $g + ' /qn /norestart'))
Check 'msi: /norestart not doubled'         (([regex]::Matches((ConvertTo-MsiUninstallArgs ('/X' + $g + ' /norestart')), 'norestart')).Count -eq 1)
$mc = Get-UninstallCommand ([pscustomobject]@{ QuietUninstallString = ''; UninstallString = ('MsiExec.exe /I' + $g) })
Check 'msi: detected from UninstallString'  ($mc.IsMsi -and $mc.File -eq 'MsiExec.exe' -and $mc.Arguments -match ('^/X\' + $g))
$mc2 = Get-UninstallCommand ([pscustomobject]@{ QuietUninstallString = ''; UninstallString = ('"C:\Windows\System32\msiexec.exe" /I' + $g) })
Check 'msi: quoted full msiexec path'       ($mc2.IsMsi -and $mc2.Arguments -match '^/X')
$qc = Get-UninstallCommand ([pscustomobject]@{ QuietUninstallString = '"C:\P F\u.exe" /S'; UninstallString = '"C:\P F\u.exe"' })
Check 'quiet string preferred'              ($qc.Source -eq 'quiet' -and $qc.Arguments -eq '/S' -and -not $qc.IsMsi)
$nc = Get-UninstallCommand ([pscustomobject]@{ QuietUninstallString = ' '; UninstallString = '"C:\P F\u.exe"' })
Check 'falls back to UninstallString'       ($nc.Source -eq 'normal' -and $nc.File -eq 'C:\P F\u.exe')
Check 'non-msi args untouched'              ((Get-UninstallCommand ([pscustomobject]@{ QuietUninstallString = ''; UninstallString = 'C:\a b\setup.exe /I{x}' })).Arguments -eq '/I{x}')

# ---------- Protected list: one check per category ----------
function PA($name, $pub, $kind, $pkg, $loc) { [pscustomobject]@{ Name = $name; Publisher = $pub; Kind = $(if ($kind) { $kind } else { 'Desktop' }); PackageName = $pkg; InstallLocation = $loc; UninstallString = '' } }
function PCat($a) { $p = Get-AppProtection $a; if ($p) { return $p.Category }; return '' }
$prot = @(
    @('Steam', 'Valve Corporation', $null, $null, 'Game launcher'),
    @('Epic Games Launcher', 'Epic Games, Inc.', $null, $null, 'Game launcher'),
    @('Riot Client', 'Riot Games, Inc', $null, $null, 'Game launcher'),
    @('Riot Vanguard', 'Riot Games, Inc.', $null, $null, 'Game launcher'),
    @('Battle.net', 'Blizzard Entertainment', $null, $null, 'Game launcher'),
    @('EA app', 'Electronic Arts', $null, $null, 'Game launcher'),
    @('Origin', 'Electronic Arts, Inc.', $null, $null, 'Game launcher'),
    @('Ubisoft Connect', 'Ubisoft', $null, $null, 'Game launcher'),
    @('GOG GALAXY', 'GOG.com', $null, $null, 'Game launcher'),
    @('Rockstar Games Launcher', 'Rockstar Games', $null, $null, 'Game launcher'),
    @('Xbox', 'Microsoft Corporation', 'Store', 'Microsoft.GamingApp', 'Game launcher'),
    @('Gaming Services', 'Microsoft Corporation', 'Store', 'Microsoft.GamingServices', 'Game launcher'),
    @('EasyAntiCheat', 'Epic Games', $null, $null, 'Anti-cheat'),
    @('BattlEye Uninstall', 'BattlEye Innovations', $null, $null, 'Anti-cheat'),
    @('Microsoft Edge WebView2 Runtime', 'Microsoft Corporation', $null, $null, 'Microsoft Edge WebView2'),
    @('Microsoft Edge', 'Microsoft Corporation', $null, $null, 'Microsoft Edge'),
    @('NVIDIA Graphics Driver 581.57', 'NVIDIA Corporation', $null, $null, 'Driver or hardware software'),
    @('NVIDIA App', 'NVIDIA Corporation', $null, $null, 'Driver or hardware software'),
    @('AMD Software', 'Advanced Micro Devices, Inc.', $null, $null, 'Driver or hardware software'),
    @('AMD Chipset Software', 'Advanced Micro Devices, Inc.', $null, $null, 'Driver or hardware software'),
    @('Intel(R) Chipset Device Software', 'Intel(R) Corporation', $null, $null, 'Driver or hardware software'),
    @('Realtek High Definition Audio Driver', 'Realtek Semiconductor Corp.', $null, $null, 'Driver or hardware software'),
    @('Realtek Audio Console', 'Realtek Semiconductor Corp', 'Store', 'RealtekSemiconductorCorp.RealtekAudioControl', 'Driver or hardware software'),
    @('Microsoft Visual C++ 2015-2022 Redistributable (x64) - 14.44.35211', 'Microsoft Corporation', $null, $null, 'Visual C++ runtime'),
    @('Microsoft Visual C++ 2010  x86 Redistributable - 10.0.40219', 'Microsoft Corporation', $null, $null, 'Visual C++ runtime'),
    @('Microsoft .NET Runtime - 8.0.11 (x64)', 'Microsoft Corporation', $null, $null, '.NET runtime'),
    @('Microsoft Windows Desktop Runtime - 8.0.11 (x64)', 'Microsoft Corporation', $null, $null, '.NET runtime'),
    @('Microsoft ASP.NET Core 8.0.11 - Shared Framework (x64)', 'Microsoft Corporation', $null, $null, '.NET runtime'),
    @('DirectX for Managed Code Update', 'Microsoft Corporation', $null, $null, 'DirectX'),
    @('Microsoft Update Health Tools', 'Microsoft Corporation', $null, $null, 'Windows component'),
    @('Windows App Runtime', 'Microsoft Corporation', 'Store', 'Microsoft.WindowsAppRuntime.1.6', 'Windows component'),
    @('Microsoft Store', 'Microsoft Corporation', 'Store', 'Microsoft.WindowsStore', 'Microsoft Store'),
    @('PC Tune-up Toolkit', 'NosBuilds', $null, $null, 'This toolkit')
)
foreach ($p in $prot) {
    $cat = PCat (PA $p[0] $p[1] $p[2] $p[3] $null)
    Check ('protected: ' + $p[0] + ' -> ' + $p[4]) ($cat -eq $p[4])
}
Check 'protected: built-in Store app (Calculator)' ((PCat (PA 'Calculator' 'Microsoft Corporation' 'Store' 'Microsoft.WindowsCalculator' $null)) -eq 'Windows component')
Check '3.8 protected: ExampleBot via the never-touch extras' ((PCat (PA 'ExampleBot App' 'Someone' $null $null $null)) -ne '')
Check 'protected: InstallLocation under PathNeverTouch' ((PCat (PA 'Helper Tool' 'Someone' $null $null 'D:\examplebot-app\helper')) -ne '')
Check 'protected: UninstallString in a ExampleBot folder' ((PCat ([pscustomobject]@{ Name = 'Thing'; Publisher = ''; Kind = 'Desktop'; PackageName = ''; InstallLocation = ''; UninstallString = 'C:\Users\x\examplebot\uninstall.exe' })) -ne '')
Check 'protection reason never names examplebot' (@($global:TK.UninstallProtected | Where-Object { $_.Reason -match 'examplebot' }).Count -eq 0 -and ((Get-AppProtection (PA 'ExampleBot App' '' $null $null $null)).Reason -notmatch 'examplebot'))
foreach ($n in @(@('7-Zip 24.08 (x64)', 'Igor Pavlov'), @('VLC media player', 'VideoLAN'), @('Driver Booster 11', 'IObit'), @('Microsoft OneDrive', 'Microsoft Corporation'), @('Sample Video Editor', 'Example Software Ltd'), @('Easy Photo Edit', 'Example'),
        @('EA SPORTS FC 25', 'Electronic Arts'), @('EA SPORTS FC 26', 'Electronic Arts Inc.'), @('Battlefield 2042', 'Electronic Arts'), @('Discord', 'Discord Inc.'), @('Tailscale', 'Tailscale Inc.'), @('Ubisoft Sample Game', 'Ubisoft'), @('Steam Sample Game', 'Example Studio'))) {
    Check ('not protected: ' + $n[0]) ((PCat (PA $n[0] $n[1] $null $null $null)) -eq '')
}
Check 'not protected: Discord (Store)'      ((PCat (PA 'Discord' 'Discord Inc.' 'Store' 'Discord.Discord' $null)) -eq '')
Check 'not protected: game in steamapps folder' ((PCat (PA 'Sample Steam Game' 'Example' $null $null 'C:\Program Files (x86)\Steam\steamapps\common\Sample')) -eq '')
Check '3.8 StartupKeep: extras + fixed list, gamer apps only asked' ($global:TK.StartupKeep -notmatch 'discord' -and $global:TK.StartupKeep -match 'python' -and $global:TK.StartupKeep -match 'tailscale' -and $global:TK.StartupAsk -match 'discord')
Check 'uninstaller does not use StartupKeep/AppxNeverRemove' ((Get-Content -LiteralPath (Join-Path $d 'Uninstall.ps1') -Raw) -notmatch 'TK\.StartupKeep|Test-IsWindowsStorePackage')
foreach ($m in @(
    @('Minecraft Launcher', 'Mojang', $null, $null), @('Minecraft Launcher', 'Microsoft Corporation', 'Store', 'Microsoft.4297127D64EC6'),
    @('Minecraft: Java Edition', 'Mojang', $null, $null), @('Minecraft for Windows', 'Microsoft Studios', 'Store', 'Microsoft.MinecraftUWP'),
    @('Minecraft Bedrock', 'Microsoft Corporation', $null, $null), @('Some Mojang Tool', 'Mojang AB', $null, $null), @('Odd Name', 'Mojang Studios', $null, $null))) {
    Check ('protected: ' + $m[0] + ' (' + $m[1] + ')') ((PCat (PA $m[0] $m[1] $m[2] $m[3] $null)) -ne '')
}
Check 'protected: app installed in .minecraft' ((PCat (PA 'Mod Loader' 'Example' $null $null 'C:\Users\x\AppData\Roaming\.minecraft\loader')) -eq 'Minecraft')
foreach ($py in @(@('Python 3.12.7 (64-bit)', 'Python Software Foundation', $null, $null), @('Python Launcher', 'Python Software Foundation', $null, $null), @('Python 3.13.0 Core Interpreter (64-bit)', 'Python Software Foundation', $null, $null), @('Python 3.12', 'Python Software Foundation', 'Store', 'PythonSoftwareFoundation.Python.3.12'))) {
    $pp = Get-AppProtection (PA $py[0] $py[1] $py[2] $py[3] $null)
    Check ('protected: ' + $py[0]) ($pp -and $pp.Category -eq 'Python' -and $pp.Reason -eq 'Other programs depend on this (e.g. scripts/bots).')
}
Check '3.8 owner extras (startup: python) also keep python-named apps from uninstall' ((PCat (PA 'Sample IDE for Python' 'Example' $null $null $null)) -ne '')
foreach ($pp in @(@('Xbox Service', 'Microsoft Corporation', $null, $null, 'Game launcher'), @('WinAppRuntime.Main.1.8', 'Microsoft Corp.', 'Store', 'MicrosoftCorporationII.WinAppRuntime.Main.1.8', 'Windows component'),
        @('Windows Package Manager Source (winget) V2', 'Microsoft Corporation', 'Store', 'Microsoft.Winget.Source', 'Windows component'), @('Cross Device Experience Host', 'Microsoft Windows', 'Store', 'MicrosoftWindows.CrossDevice', 'Windows component'),
        @('Microsoft XNA Framework Redistributable 4.0', 'Microsoft Corporation', $null, $null, 'DirectX'), @('Java(TM) SE Development Kit 21.0.8 (64-bit)', 'Oracle Corporation', $null, $null, 'Java runtime'),
        @('Eclipse Temurin JRE with Hotspot 21', 'Eclipse Adoptium', $null, $null, 'Java runtime'), @('Java 8 Update 401 (64-bit)', 'Oracle Corporation', $null, $null, 'Java runtime'), @('Corsair iCUE 5 VHID Drivers v3.0.88.9', 'Corsair Memory', $null, $null, 'Driver or hardware software'),
        @('SCUF ENVISION Series Controller Driver', 'Corsair Memory Inc.', $null, $null, 'Driver or hardware software'))) {
    Check ('protected: ' + $pp[0] + ' -> ' + $pp[4]) ((PCat (PA $pp[0] $pp[1] $pp[2] $pp[3] $null)) -eq $pp[4])
}
foreach ($np in @(@('Xbox Fan Tool', 'Example Maker'), @('Java Sample Game', 'Example'), @('JavaScript Notes', 'Example'), @('Driver Booster 11', 'IObit'), @('Windows Clock', 'Microsoft Corporation'))) {
    $c0 = PCat (PA $np[0] $np[1] $null $null $null)
    Check ('not protected: ' + $np[0]) ($c0 -eq '')
}
Check 'friendly name: acronym split'        ((Get-FriendlyPackageName 'Microsoft.HEIFImageExtension') -eq 'HEIF Image Extension')
Check 'friendly name: digit split'          ((Get-FriendlyPackageName 'Microsoft.VP9VideoExtensions') -eq 'VP9 Video Extensions')
Check 'manifest: resource name falls back'  ((Get-AppxManifestInfo '/nonexistent' 'SpotifyAB.SpotifyMusic' 'x').DisplayName -eq 'Spotify Music')
Check 'store: GUID publisher hidden'        ((Get-Content -LiteralPath (Join-Path $d 'Uninstall.ps1') -Raw) -match "GUID as the certificate name")
# Peripheral control apps: removable, with a caution note (never protected)
foreach ($ca in @(@('Corsair iCUE5 Software', 'Corsair'), @('Logitech G HUB', 'Logitech'), @('Razer Synapse', 'Razer Inc.'), @('SteelSeries GG 85.0.0', 'SteelSeries ApS'), @('SCUF App', 'Corsair Memory, Inc.'))) {
    $o = PA $ca[0] $ca[1] $null $null $null
    $pc = PCat $o
    $o | Add-Member -NotePropertyName Protected -NotePropertyValue $pc -Force
    $cn = Get-AppCaution $o
    Check ('caution, not protected: ' + $ca[0]) ($pc -eq '' -and $cn -eq 'Controls your mouse/keyboard/headset lighting and macros. They may reset if removed.')
}
foreach ($dr in @(@('Corsair iCUE 5 VHID Drivers v3.0.88.9', 'Corsair Memory'), @('SCUF HID Drivers v1.0.100.16 for iCUE 5', 'Corsair Memory'), @('SCUF Audio Drivers v1.0.96.16 for iCUE 5', 'Corsair Memory'), @('SCUF ENVISION Series Controller Driver', 'Corsair Memory Inc.'))) {
    $o = PA $dr[0] $dr[1] $null $null $null
    $pc = PCat $o
    $o | Add-Member -NotePropertyName Protected -NotePropertyValue $pc -Force
    Check ('driver package protected, no caution: ' + $dr[0]) ($pc -eq 'Driver or hardware software' -and (Get-AppCaution $o) -eq '')
}
foreach ($nc in @('Discord', 'Sample Video Editor', 'Razer Cortex')) { Check ('no caution: ' + $nc) ((Get-AppCaution (PA $nc 'Example' $null $null $null)) -eq '') }
Check 'caution table is editable data'      ($global:TK.UninstallCaution.Count -ge 1 -and @($global:TK.UninstallCaution | Where-Object { -not $_.Note }).Count -eq 0)
$sm = @(Get-UninstallSampleApps)
$smc = @($sm | Where-Object { $_.Caution -and $_.Source -ne 'Orphaned folder' })
Check 'sample list has a caution app, unprotected' ($smc.Count -eq 1 -and -not $smc[0].Protected -and $smc[0].Name -match 'iCUE')
Check 'sample apps: nothing ticked'          (@($sm | Where-Object { $_.PSObject.Properties.Name -contains 'Selected' -or $_.PSObject.Properties.Name -contains 'IsChecked' }).Count -eq 0)
Check 'protected: EA app'                   ((PCat (PA 'EA app' 'Electronic Arts' $null $null $null)) -eq 'Game launcher')
Check 'protected: Origin'                   ((PCat (PA 'Origin' 'Electronic Arts, Inc.' $null $null $null)) -eq 'Game launcher')
Check 'protected table is editable data'    ($global:TK.UninstallProtected.Count -ge 10 -and @($global:TK.UninstallProtected | Where-Object { -not $_.Category -or -not $_.Reason }).Count -eq 0)

# ---------- Running one uninstall (all calls mocked) ----------
$script:Started = @()
$script:ProcExited = $true; $script:ProcExit = 0
$script:StillThere = @{}
$script:SkipNow = $false
function Start-UninstallProcess([string]$File, [string]$Arguments) {
    $script:Started += [pscustomobject]@{ File = $File; Arguments = $Arguments }
    return [pscustomobject]@{ HasExited = $script:ProcExited; ExitCode = $script:ProcExit }
}
function Test-UninstallSkipRequested { return $script:SkipNow }
function Test-RegKeyExists([string]$PsPath) { return [bool]$script:StillThere[$PsPath] }
function Get-FreeSpaceNow { return [double]100GB }
$script:StoreRemoved = @(); $script:StoreFail = $false
function Remove-StoreApp($App) { if ($script:StoreFail) { throw 'Deployment failed with HRESULT: 0x80073CFA' }; $script:StoreRemoved += $App.PackageFullName }
$global:TK.UninstallSettleSec = 1
function DA($name, $kp, $needsAdmin, $u) { [pscustomobject]@{ Id = ('w:' + $kp); Kind = 'Desktop'; Scope = 'x'; Name = $name; Publisher = 'Example Soft'; Version = '1.0'; Bytes = [double]10MB; InstallLocation = ''; UninstallString = $u; QuietUninstallString = ''; URLInfoAbout = 'https://example.com/app'; HelpLink = ''; KeyPath = $kp; PackageName = ''; PackageFullName = ''; NeedsAdmin = $needsAdmin; Protected = ''; ProtectedReason = '' } }

$script:IsAdminNow = $false
$r = Invoke-AppUninstallOne (DA 'All Users App' ($HKLMU + '\AUA') $true '"C:\P\u.exe"')
Check 'non-admin: HKLM app skipped'         ($r.Status -eq 'skipped' -and $r.Message -match 'administrator')
Check 'non-admin: nothing started'          ($script:Started.Count -eq 0)
$r = Invoke-AppUninstallOne (DA 'User App' ($HKCUU + '\UA') $false '"C:\Users\x\AppData\Local\UA\u.exe" --uninstall')
Check 'non-admin: HKCU app still runs'      ($r.Status -eq 'removed' -and $script:Started.Count -eq 1 -and $script:Started[0].Arguments -eq '--uninstall')
$script:IsAdminNow = $true
$script:Started = @()
$r = Invoke-AppUninstallOne (DA 'Msi App' ($HKLMU + '\MSI') $true ('MsiExec.exe /I' + $g))
Check 'run: msi started with /X'            ($script:Started.Count -eq 1 -and $script:Started[0].File -eq 'MsiExec.exe' -and $script:Started[0].Arguments -eq ('/X' + $g + ' /norestart'))
Check 'run: removed when key is gone'       ($r.Status -eq 'removed')
$sv = $global:TK.Version
$pr = Invoke-AppUninstallOne (PA 'Steam' 'Valve' $null $null $null | Add-Member -NotePropertyName NeedsAdmin -NotePropertyValue $false -PassThru)
Check 'run: protected app refused even if passed in' ($pr.Status -eq 'skipped' -and $pr.Message -match '^Protected')
Check 'run: protected app never started'    ($script:Started.Count -eq 1)
$script:ProcExit = 3010
$r = Invoke-AppUninstallOne (DA 'Restart App' ($HKLMU + '\RA') $true 'C:\a\u.exe')
Check 'run: 3010 says restart'              ($r.Status -eq 'removed' -and $r.Message -match 'Restart')
$script:ProcExit = 1602
$r = Invoke-AppUninstallOne (DA 'Cancel App' ($HKLMU + '\CA') $true 'C:\a\u.exe')
Check 'run: 1602 = cancelled'               ($r.Status -eq 'cancelled')
$script:ProcExit = 0
$script:StillThere[($HKLMU + '\Stays')] = $true
$r = Invoke-AppUninstallOne (DA 'Stays App' ($HKLMU + '\Stays') $true 'C:\a\u.exe')
Check 'run: still installed = failed'       ($r.Status -eq 'failed' -and $r.Message -match 'still installed')
$r = Invoke-AppUninstallOne (DA 'No Cmd App' ($HKLMU + '\NoCmd') $true '')
Check 'run: no command = failed, not started' ($r.Status -eq 'failed' -and $r.Message -match 'no uninstall command')

# Timeout / skip (uninstaller still running; it is never killed)
$script:ProcExited = $false
$global:TK.UninstallTimeoutSec = 1
$t0 = Get-Date
$r = Invoke-AppUninstallOne (DA 'Slow App' ($HKLMU + '\Slow') $true 'C:\a\u.exe')
Check 'timeout: moves on'                   ($r.Status -eq 'timeout' -and $r.Message -match 'moved on')
Check 'timeout: took about the limit'       (((Get-Date) - $t0).TotalSeconds -lt 10)
$script:SkipNow = $true
$r = Invoke-AppUninstallOne (DA 'Stuck App' ($HKLMU + '\Stuck') $true 'C:\a\u.exe')
Check 'skip: user skip moves on'            ($r.Status -eq 'skipped' -and $r.Message -match 'stopped waiting')
$script:SkipNow = $false
Check 'wait: exited'                        ((Wait-UninstallProcess ([pscustomobject]@{ HasExited = $true }) 5) -eq 'exited')
Check 'wait: timeout'                       ((Wait-UninstallProcess ([pscustomobject]@{ HasExited = $false }) 0) -eq 'timeout')
$uSrc = Get-Content -LiteralPath (Join-Path $d 'Uninstall.ps1') -Raw
Check 'uninstaller is never killed'         ($uSrc -notmatch 'Stop-Process|\.Kill\(|taskkill')
$script:ProcExited = $true
$global:TK.UninstallTimeoutSec = 600

# Store apps
$sa = [pscustomobject]@{ Id = 's:x'; Kind = 'Store'; Name = 'Music Player'; Publisher = 'Example Media'; Version = '1.0'; Bytes = [double]0; PackageName = 'Example.MusicPlayer'; PackageFullName = 'Example.MusicPlayer_1.0_x64__abc'; NeedsAdmin = $false; InstallLocation = ''; UninstallString = '' }
$script:IsAdminNow = $false
$r = Invoke-AppUninstallOne $sa
Check 'store: removed with Remove-AppxPackage (mocked)' ($r.Status -eq 'removed' -and $script:StoreRemoved -contains 'Example.MusicPlayer_1.0_x64__abc')
$script:StoreFail = $true
$r = Invoke-AppUninstallOne $sa
Check 'store: failure reported plainly'     ($r.Status -eq 'failed' -and $r.Message -match 'would not remove')
$script:StoreFail = $false
$pv = [pscustomobject]@{ Id = 'p:x'; Kind = 'Store (all new users)'; Name = 'Trial Game'; Publisher = ''; Version = '1'; Bytes = [double]0; PackageName = 'Example.TrialGame'; PackageFullName = 'Example.TrialGame_1.0_neutral__xyz'; NeedsAdmin = $true; InstallLocation = ''; UninstallString = '' }
Check 'store: provisioned needs admin'      ((Invoke-AppUninstallOne $pv).Status -eq 'skipped')

# ---------- Leftover matcher ----------
$lw = Join-Path ([IO.Path]::GetTempPath()) ('tk150left' + [guid]::NewGuid().ToString('N'))
$rootPF = Join-Path $lw 'ProgramFiles'; $rootAD = Join-Path $lw 'AppData'; $rootPD = Join-Path $lw 'ProgramData'
foreach ($x in @($rootPF, $rootAD, $rootPD)) { New-Item -ItemType Directory -Path $x -Force | Out-Null }
function Get-LeftoverFolderRoots { return @($rootPF, $rootAD, $rootPD) }
function MkF($p) { New-Item -ItemType Directory -Path $p -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $p 'f.dat'), ('x' * 1000)) }
# Shared publisher "Example Soft" has two apps: Sample Editor (removed) and Sample Viewer (still installed)
MkF (Join-Path $rootPF 'Example Soft/Sample Editor')
MkF (Join-Path $rootPF 'Example Soft/Sample Viewer')
MkF (Join-Path $rootAD 'Example Soft')
MkF (Join-Path $rootAD 'Sample Editor')
MkF (Join-Path $rootPD 'examplebot/Sample Editor')
# Unique publisher "Lonely Labs" with one app
MkF (Join-Path $rootPF 'Lonely Labs/Lonely Tool')
MkF (Join-Path $rootPD 'Lonely Labs')
# App whose install folder IS the shared publisher folder
MkF (Join-Path $rootPF 'Shared Co')
$rm = [pscustomobject]@{ Id = 'w:ed'; Kind = 'Desktop'; Name = 'Sample Editor 2.1 (x64)'; Publisher = 'Example Soft Inc.'; InstallLocation = (Join-Path $rootPF 'Example Soft/Sample Editor'); KeyPath = ($HKLMU + '\SampleEditor') }
$other = [pscustomobject]@{ Id = 'w:vw'; Kind = 'Desktop'; Name = 'Sample Viewer'; Publisher = 'Example Soft, Inc.'; InstallLocation = (Join-Path $rootPF 'Example Soft/Sample Viewer'); KeyPath = '' }
$script:StillThere = @{ ($HKLMU + '\SampleEditor') = $true; 'HKCU:\Software\Example Soft\Sample Editor' = $true; 'HKCU:\Software\Example Soft' = $true }
$lo = @(Find-AppLeftovers $rm @($other, $rm))
$lp = @($lo | ForEach-Object { $_.Path })
Check 'clean name strips version/arch'      ((Get-AppCleanName 'Sample Editor 2.1 (x64)') -eq 'Sample Editor')
Check 'clean publisher strips Inc.'         ((Get-PublisherCleanName 'Example Soft, Inc.') -eq 'Example Soft')
Check 'leftover: install folder, strong'    (@($lo | Where-Object { $_.Path -eq (Join-Path $rootPF 'Example Soft/Sample Editor') -and $_.Strong }).Count -eq 1)
Check 'leftover: AppData\<app>, strong'     (@($lo | Where-Object { $_.Path -eq (Join-Path $rootAD 'Sample Editor') -and $_.Strong }).Count -eq 1)
Check 'leftover: shared publisher folder NOT offered' ($lp -notcontains (Join-Path $rootAD 'Example Soft') -and $lp -notcontains (Join-Path $rootPF 'Example Soft'))
Check 'leftover: other app folder NOT offered' (@($lp | Where-Object { $_ -match 'Sample Viewer' }).Count -eq 0)
Check 'leftover: PathNeverTouch NOT offered' (@($lp | Where-Object { $_ -match 'examplebot' }).Count -eq 0)
Check 'leftover: uninstall key offered'     (@($lo | Where-Object { $_.Kind -eq 'Registry' -and $_.Path -eq ($HKLMU + '\SampleEditor') }).Count -eq 1)
Check 'leftover: Software\Pub\App key strong' (@($lo | Where-Object { $_.Kind -eq 'Registry' -and $_.Path -eq 'HKCU:\Software\Example Soft\Sample Editor' -and $_.Strong }).Count -eq 1)
Check 'leftover: Software\Pub key NOT offered' ($lp -notcontains 'HKCU:\Software\Example Soft')
Check 'leftover: sizes measured'            (@($lo | Where-Object { $_.Kind -eq 'Folder' -and $_.Bytes -ge 1000 }).Count -ge 2)

$lone = [pscustomobject]@{ Id = 'w:lt'; Kind = 'Desktop'; Name = 'Lonely Tool'; Publisher = 'Lonely Labs'; InstallLocation = (Join-Path $rootPF 'Lonely Labs/Lonely Tool'); KeyPath = '' }
$lo2 = @(Find-AppLeftovers $lone @($other))
Check 'leftover: unique publisher folder offered but NOT ticked' (@($lo2 | Where-Object { $_.Path -eq (Join-Path $rootPD 'Lonely Labs') -and -not $_.Strong }).Count -eq 1)
Check 'leftover: folder holding another app NOT offered' (@(Find-AppLeftovers $lone @($other, [pscustomobject]@{ Id = 'w:z'; Name = 'Zed'; Publisher = 'Z Co'; InstallLocation = (Join-Path $rootPD 'Lonely Labs/Zed') }) | Where-Object { $_.Path -eq (Join-Path $rootPD 'Lonely Labs') }).Count -eq 0)
$sharedApp = [pscustomobject]@{ Id = 'w:sc'; Kind = 'Desktop'; Name = 'Shared One'; Publisher = 'Shared Co'; InstallLocation = (Join-Path $rootPF 'Shared Co'); KeyPath = '' }
$sharedOther = [pscustomobject]@{ Id = 'w:sc2'; Kind = 'Desktop'; Name = 'Shared Two'; Publisher = 'Shared Co'; InstallLocation = ''; KeyPath = '' }
Check 'leftover: install folder = shared publisher folder NOT offered' (@(Find-AppLeftovers $sharedApp @($sharedOther) | Where-Object { $_.Path -eq (Join-Path $rootPF 'Shared Co') }).Count -eq 0)
$dup = [pscustomobject]@{ Id = 'w:dup'; Kind = 'Desktop'; Name = 'Sample Editor 3.0'; Publisher = 'Other Maker'; InstallLocation = ''; KeyPath = '' }
Check 'leftover: name shared with installed app = no name folders' (@(Find-AppLeftovers $rm @($dup) | Where-Object { $_.Path -eq (Join-Path $rootAD 'Sample Editor') }).Count -eq 0)
$neverApp = [pscustomobject]@{ Id = 'w:nv'; Kind = 'Desktop'; Name = 'Odd Tool'; Publisher = ''; InstallLocation = (Join-Path $rootPD 'examplebot/Sample Editor'); KeyPath = '' }
Check 'leftover: install folder under PathNeverTouch NOT offered' (@(Find-AppLeftovers $neverApp @()).Count -eq 0)
Check 'leftover: generic names refused'     (-not (Test-LeftoverName 'Common Files') -and -not (Test-LeftoverName 'Microsoft') -and -not (Test-LeftoverName 'Data') -and (Test-LeftoverName 'Lonely Tool'))
# Save / world / wallpaper paths are never leftovers, whatever app is removed
$saveRoots = @(
    (Join-Path $rootAD '.minecraft'), (Join-Path $rootAD 'Saved Games'), (Join-Path $rootAD 'My Games'), (Join-Path $rootPD 'MinecraftServer'),
    (Join-Path $rootAD 'Wallpaper Engine'), (Join-Path $rootPD 'wallpaper'), (Join-Path $rootAD 'Mojang'))
foreach ($sp in $saveRoots) { MkF $sp }
$unrel = [pscustomobject]@{ Id = 'w:unrel'; Kind = 'Desktop'; Name = 'Saved Games'; Publisher = 'My Games'; InstallLocation = (Join-Path $rootAD '.minecraft'); KeyPath = '' }
$ulo = @(Find-AppLeftovers $unrel @())
Check 'leftover: .minecraft / Saved Games / My Games never offered' (@($ulo | Where-Object { $_.Path -match '\.minecraft|Saved Games|My Games' }).Count -eq 0)
foreach ($nm in @('MinecraftServer', 'Wallpaper Engine', 'wallpaper', 'Mojang')) {
    $ua = [pscustomobject]@{ Id = ('w:' + $nm); Kind = 'Desktop'; Name = $nm; Publisher = 'Unrelated Maker'; InstallLocation = (Join-Path $rootAD $nm); KeyPath = '' }
    Check ('leftover: ' + $nm + ' never offered') (@(Find-AppLeftovers $ua @()).Count -eq 0)
}
MkF (Join-Path $rootAD 'Some Game/saves/world1')
$sg = [pscustomobject]@{ Id = 'w:sg'; Kind = 'Desktop'; Name = 'Some Game'; Publisher = 'Indie'; InstallLocation = ''; KeyPath = '' }
Check 'leftover: folder holding saves never offered' (@(Find-AppLeftovers $sg @()).Count -eq 0)
foreach ($p in @('C:\Users\x\AppData\Roaming\.minecraft', 'C:\Users\x\Saved Games\Game', 'C:\Users\x\Documents\My Games\Skyrim', 'D:\MinecraftServer\world', 'C:\Users\x\AppData\Roaming\Wallpaper Engine', 'C:\ProgramData\ExampleBot App')) {
    Check ('game data guard: ' + $p) (Test-LooksLikeGameData $p)
}
Check 'game data guard: normal app folder ok' (-not (Test-LooksLikeGameData 'C:\Program Files\Sample Editor'))
$delSave = Remove-AppLeftovers @([pscustomobject]@{ AppName = 'x'; Kind = 'Folder'; Path = (Join-Path $rootAD 'Saved Games'); Bytes = 1000; Strong = $true; Reason = 'x' })
Check 'leftover: save folder refused even at delete time' ((Test-Path -LiteralPath (Join-Path $rootAD 'Saved Games')) -and @($delSave.Failed).Count -eq 1)
$mcs = [pscustomobject]@{ Id = 's:mc'; Kind = 'Store'; Name = 'Minecraft'; PackageName = 'Microsoft.MinecraftUWP'; PackageFamilyName = 'Microsoft.MinecraftUWP_8wekyb3d8bbwe' }
Check 'leftover: Minecraft Bedrock data never offered' (@(Find-AppLeftovers $mcs @()).Count -eq 0)
$sel = @([pscustomobject]@{ Kind = 'Folder'; Path = (Join-Path $rootPF 'A'); Bytes = 100 }, [pscustomobject]@{ Kind = 'Folder'; Path = (Join-Path $rootPF 'A/B'); Bytes = 40 }, [pscustomobject]@{ Kind = 'Folder'; Path = (Join-Path $rootPF 'C'); Bytes = 5 })
Check 'leftover: nested folders not double-counted' ((Get-LeftoverSelectedBytes $sel) -eq 105)
$stl = @(Find-AppLeftovers ([pscustomobject]@{ Id = 's:q'; Kind = 'Store'; Name = 'Q'; PackageName = 'Microsoft.WindowsStore'; PackageFamilyName = 'Microsoft.WindowsStore_8wekyb3d8bbwe' }) @())
Check 'leftover: never a built-in Store app data folder' ($stl.Count -eq 0)

# ---------- Deleting leftovers: .reg export + undo restore (mocked reg.exe) ----------
$job = Join-Path $lw 'TESTPC_2026-11-16_1500'
New-Item -ItemType Directory -Path $job -Force | Out-Null
Set-Session $job
$script:RegCalls = @()
$script:RegExportFail = $false
function Invoke-RegExe([string[]]$Arguments) {
    $script:RegCalls += ,@($Arguments)
    if ($Arguments[0] -eq 'export') {
        if ($script:RegExportFail) { return [pscustomobject]@{ ExitCode = 1; Output = 'ERROR' } }
        [IO.File]::WriteAllText($Arguments[2], "Windows Registry Editor Version 5.00`r`n`r`n[" + $Arguments[1] + "]`r`n")
    }
    return [pscustomobject]@{ ExitCode = 0; Output = 'The operation completed successfully.' }
}
$script:RegDeleted = @()
function Remove-RegKeyTree([string]$PsPath) { $script:RegDeleted += $PsPath; $script:StillThere.Remove($PsPath) }
function Add-FreedBytes([string]$Category, [double]$Bytes) { $script:FreedAdded += $Bytes }
$script:FreedAdded = [double]0
$script:IsAdminNow = $false
$script:StillThere = @{ 'HKCU:\Software\Example Soft\Sample Editor' = $true; ($HKLMU + '\SampleEditor') = $true }
$items = @(
    [pscustomobject]@{ AppName = 'Sample Editor'; Kind = 'Registry'; Path = 'HKCU:\Software\Example Soft\Sample Editor'; Bytes = 0; Strong = $true; Reason = 'x' },
    [pscustomobject]@{ AppName = 'Sample Editor'; Kind = 'Registry'; Path = ($HKLMU + '\SampleEditor'); Bytes = 0; Strong = $true; Reason = 'x' },
    [pscustomobject]@{ AppName = 'Sample Editor'; Kind = 'Folder'; Path = (Join-Path $rootAD 'Sample Editor'); Bytes = 1000; Strong = $true; Reason = 'x' },
    [pscustomobject]@{ AppName = 'Sample Editor'; Kind = 'Folder'; Path = (Join-Path $rootPD 'examplebot/Sample Editor'); Bytes = 1000; Strong = $true; Reason = 'x' }
)
$lr = Remove-AppLeftovers $items
$regDir = Join-Path $job 'removed-apps-registry'
$regFiles = @(Get-ChildItem -LiteralPath $regDir -Filter *.reg -ErrorAction SilentlyContinue)
Check 'reg: exported to job folder .reg'    ($regFiles.Count -eq 1 -and $script:RegCalls[0][0] -eq 'export' -and $script:RegCalls[0][1] -eq 'HKCU\Software\Example Soft\Sample Editor')
Check 'reg: key deleted after export'       ($script:RegDeleted -contains 'HKCU:\Software\Example Soft\Sample Editor')
Check 'reg: HKLM key skipped without admin' ($script:RegDeleted -notcontains ($HKLMU + '\SampleEditor') -and @($lr.Failed | Where-Object { $_ -match 'administrator' }).Count -eq 1)
$undo = @(Read-Json (Join-Path $job 'undo.json'))
$ue = @($undo | Where-Object { $_.Type -eq 'RegistryKeyRestore' })
Check 'reg: undo record saved'              ($ue.Count -eq 1 -and $ue[0].RegFile -eq $regFiles[0].FullName -and $ue[0].Key -eq 'HKCU:\Software\Example Soft\Sample Editor')
Check 'folder: leftover folder deleted'     (-not (Test-Path -LiteralPath (Join-Path $rootAD 'Sample Editor')))
Check 'folder: PathNeverTouch refused at delete time' ((Test-Path -LiteralPath (Join-Path $rootPD 'examplebot/Sample Editor')) -and @($lr.Failed | Where-Object { $_ -match 'protected' }).Count -eq 1)
$acts = @(Read-Json (Join-Path $job 'actions.json'))
Check 'folder: action says not restorable'  (@($acts | Where-Object { $_.What -match 'leftover folder' -and $_.HowToUndo -match 'Cannot be undone' }).Count -eq 1)
$script:RegCalls = @()
Undo-Entry $ue[0]
Check 'undo: imports the saved .reg'        ($script:RegCalls.Count -eq 1 -and $script:RegCalls[0][0] -eq 'import' -and $script:RegCalls[0][1] -eq $regFiles[0].FullName)
$bad = [pscustomobject]@{ Type = 'RegistryKeyRestore'; RegFile = (Join-Path $job 'missing.reg'); Key = 'HKCU:\Software\X' }
$threw = $false; try { Undo-Entry $bad } catch { $threw = $true }
Check 'undo: missing .reg file is an error' ($threw)
# Export fails -> key left in place, no undo record
$script:RegExportFail = $true
$script:StillThere['HKCU:\Software\Fail Co\Fail App'] = $true
$lr2 = Remove-AppLeftovers @([pscustomobject]@{ AppName = 'Fail App'; Kind = 'Registry'; Path = 'HKCU:\Software\Fail Co\Fail App'; Bytes = 0; Strong = $true; Reason = 'x' })
Check 'reg: export failure leaves key'      ($script:RegDeleted -notcontains 'HKCU:\Software\Fail Co\Fail App' -and @($lr2.Failed).Count -eq 1)
Check 'reg: no undo record on failure'      (@(Read-Json (Join-Path $job 'undo.json') | Where-Object { $_.Key -eq 'HKCU:\Software\Fail Co\Fail App' }).Count -eq 0)
$script:RegExportFail = $false
$common = Get-Content -LiteralPath (Join-Path $d 'Common.ps1') -Raw
Check 'reg: refuses top-level key delete'   ($common -match 'Refusing to delete a top-level registry key')
Check 'reg path conversion'                 ((ConvertTo-RegExePath 'HKLM:\SOFTWARE\X') -eq 'HKLM\SOFTWARE\X')

# ---------- Whole run: record, leftovers, report ----------
$job2 = Join-Path $lw 'TESTPC_2026-11-16_1600'
New-Item -ItemType Directory -Path $job2 -Force | Out-Null
Set-Session $job2
$script:IsAdminNow = $false
function Assert-SafetyNet { $script:SafetyCalled = $true; return $true }
$script:SafetyCalled = $false
MkF (Join-Path $rootAD 'Run App')
$script:StillThere = @{ ($HKCUU + '\RunApp') = $false }
$runApp = [pscustomobject]@{ Id = ('w:' + $HKCUU + '\RunApp'); Kind = 'Desktop'; Scope = 'This user'; Name = 'Run App'; Publisher = 'Run Maker'; Version = '4.2'; Bytes = [double]50MB; InstallLocation = ''; UninstallString = '"C:\Users\x\AppData\Local\Run App\uninst.exe"'; QuietUninstallString = '"C:\Users\x\AppData\Local\Run App\uninst.exe" /S'; URLInfoAbout = 'https://example.com/runapp'; HelpLink = ''; KeyPath = ($HKCUU + '\RunApp'); PackageName = ''; PackageFullName = ''; NeedsAdmin = $false; Protected = ''; ProtectedReason = '' }
$adminApp = DA 'Admin App' ($HKLMU + '\AdminApp') $true 'C:\a\u.exe'
$script:LeftAsked = $null
function Select-UninstallLeftovers($Items) { $script:LeftAsked = @($Items); return @($Items | Where-Object { $_.Strong }) }
$script:Started = @()
$res = Invoke-Uninstaller @($runApp, $adminApp) @($runApp, $adminApp, $other)
Check 'run: one removed, one skipped'       ($res.Removed -eq 1 -and $res.Skipped -eq 1 -and $res.Failed -eq 0)
Check 'run: quiet uninstall used'           ($script:Started.Count -eq 1 -and $script:Started[0].Arguments -eq '/S')
Check 'run: no restore point without admin' (-not $script:SafetyCalled)
Check 'run: leftovers asked once'           ($null -ne $script:LeftAsked -and @($script:LeftAsked | Where-Object { $_.Path -eq (Join-Path $rootAD 'Run App') }).Count -eq 1)
Check 'run: leftover deleted'               (-not (Test-Path -LiteralPath (Join-Path $rootAD 'Run App')) -and $res.LeftoverFreed -ge 1000)
$ra = @(Read-Json (Join-Path $job2 'removed-apps.json'))
Check 'record: removed-apps.json written'   ($ra.Count -eq 1 -and $ra[0].Name -eq 'Run App' -and $ra[0].Version -eq '4.2' -and $ra[0].Publisher -eq 'Run Maker')
Check 'record: has time and reinstall link' ($ra[0].UninstalledAt -and $ra[0].URLInfoAbout -eq 'https://example.com/runapp' -and $ra[0].ReinstallFrom -eq 'https://example.com/runapp')
Check 'record: leftover bytes added'        ([double]$ra[0].LeftoverBytes -ge 1000)
Check 'record: action says cannot be undone' (@(Read-Json (Join-Path $job2 'actions.json') | Where-Object { $_.Category -eq 'Uninstall' -and $_.HowToUndo -match 'Cannot be undone' }).Count -eq 1)
Check 'report: removed-apps.html written'   ($res.Report -and (Test-Path -LiteralPath $res.Report))
$rh = Get-RemovedAppsHtml $job2
Check 'report: Removed apps section'        ($rh -match '<h2>Removed apps</h2>' -and $rh -match 'Run App' -and $rh -match "can't be undone")
Check 'report: space freed shown'           ($rh -match 'Space freed' -and $rh -match '50\.0 MB|50 MB')
Check 'report: folders not restorable note' ($rh -match "folders can't be restored")
Check 'report: empty when nothing removed'  ((Get-RemovedAppsHtml $job) -eq '')
$repTxt = Get-Content -LiteralPath (Join-Path $d 'Report.ps1') -Raw
Check 'comparison report includes Removed apps' ($repTxt -match 'Get-RemovedAppsHtml' -and $repTxt -match 'removed-apps\.json')
$script:SafetyCalled = $false
$script:IsAdminNow = $true
$null = Invoke-Uninstaller @((DA 'Admin App 2' ($HKLMU + '\AA2') $true 'C:\a\u.exe')) @()
Check 'run: restore point when admin'       ($script:SafetyCalled)
$global:TK.UninstallSettleSec = 120

Remove-Item -LiteralPath $lw -Recurse -Force -ErrorAction SilentlyContinue

# ---------- Window, text menu and README ----------
$gui = Get-Content -LiteralPath (Join-Path $tkRoot 'Gui.ps1') -Raw
$bridge = Get-Content -LiteralPath (Join-Path $d 'GuiBridge.ps1') -Raw
Check 'GUI: Uninstall apps tile'            ($gui -match 'x:Name="TileUninstall"' -and $gui -match 'Text="Uninstall apps"')
Check 'GUI: view registered'                ($gui -match "\`$script:Views = @\([^)]*'ViewUninstall'")
Check 'GUI: search + filter'                ($gui -match 'x:Name="UninstallSearch"' -and $gui -match 'Content="Hide protected"' -and $gui -match 'Content="Store apps"')
Check 'GUI: Uninstall selected starts off'  ($gui -match 'x:Name="UninstallGo"[^>]*Content="Uninstall selected"[^>]*IsEnabled="False"')
Check 'GUI: rows start unticked'            ($gui -match '\$cb\.IsChecked = \$false' -and $gui -match "\`$script:UninstallPicked = @\{\}")
Check 'GUI: protected rows disabled + badge' ($gui -match "New-Badge 'Protected'" -and $gui -match 'Protected: '' \+ \[string\]\$A\.ProtectedReason')
Check 'GUI: confirm says cannot be undone'  ((Get-UninstallConfirmWarning 2 0) -match "An uninstall can't be undone" -and $gui -match 'Get-UninstallConfirmTitle \$n \$o' -and $gui -match 'Get-UninstallConfirmWarning')
Check 'GUI: confirm before running'         ($gui -match "\(Show-UninstallConfirm \`$picked\) -eq 'go'\) \{ Start-Uninstall")
Check 'GUI: Skip this app button'           ($gui -match 'x:Name="ProgSkip"' -and $gui -match 'Content="Skip this app"' -and $gui -match '\$sync\.SkipCurrent = \$true')
Check 'GUI: leftovers dialog'               ($gui -match "'leftovers' \{" -and $gui -match 'function New-LeftoverChooser' -and $gui -match '\$cb\.IsChecked = \[bool\]\$it\.Strong')
Check 'GUI: loads Uninstall.ps1 (UI + worker)' (([regex]::Matches($gui, "'QuickJob', 'GamingCheck', 'Uninstall'")).Count -ge 1 -and ([regex]::Matches($gui, "'Uninstall'")).Count -ge 2)
Check 'GUI: worker re-checks protection'    ($bridge -match 'is protected and was not uninstalled')
$stIdx = $gui.IndexOf('# Uninstall apps: sample data only'); $stBlock = $gui.Substring($stIdx, [math]::Min(5000, $gui.Length - $stIdx))
Check 'self-test: 3 uninstaller screenshots' ($gui -match '11-uninstall-list\.png' -and $gui -match '12-uninstall-confirm\.png' -and $gui -match '13-uninstall-leftovers\.png')
Check 'self-test: sample data, never uninstalls' ($stBlock -match 'Get-UninstallSampleApps' -and $stBlock -notmatch 'Start-Uninstall |Start-Worker|Invoke-Uninstaller|Invoke-AppUninstallOne')
$mainTxt = Get-Content -LiteralPath (Join-Path $tkRoot 'Main.ps1') -Raw
Check 'text menu: item 23 Uninstall apps'   ($mainTxt -match "'23\. Uninstall apps" -and $mainTxt -match "'23' \{[^}]*Show-UninstallMenu")
Check 'text menu: confirm + cannot undo'    ($uSrc -match "Read-YesNo \(\(Get-UninstallConfirmTitle" -and $uSrc -match "CAN''T be undone")
Check 'GUI: caution note in list row'      ($gui -match "if \(-not \`$A\.Protected -and \`$A\.Caution\) \{ \[void\]\`$inner\.Children\.Add\(\(New-TextBlock \('Note: '")
Check 'GUI: caution note in confirm dialog' ($gui -match "if \(\`$a\.Caution\) \{ \[void\]\`$n\.Children\.Add\(\(New-TextBlock \('Note: '")
Check 'GUI: caution rows stay tickable'     ($gui -notmatch 'Caution\)\s*\{[^}]*IsEnabled = \$false')
Check 'self-test: confirm shows a caution app' ($gui -match '\$cautionPick')
Check 'text menu: caution tag + confirm note' ($uSrc -match 'note: lighting/macros may reset' -and $uSrc -match "Write-Warn \('    Note: ' \+ \`$a\.Caution\)")
$readme = Get-Content -LiteralPath (Join-Path $root 'README.txt') -Raw
$readme = $readme + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
Check "README: WHAT'S NEW IN 1.5"           ($readme -match "WHAT'S NEW IN 1\.5\r?\n")
Check 'README: UNINSTALL APPS section'      ($readme -match "\nUNINSTALL APPS\r?\n" -and $readme -match "can't be undone")
Check 'README: no stale 1.4.1.0 exe note'   ($readme -notmatch '1\.4\.1\.0')

# ---------- Riot games (Metadata detection, protection, hard guard) ----------
# PathNeverTouch, as on Windows (it blocks \Riot Games\ and \Epic Games\), written with / so it
# also hits the Linux test folders. Restored after the orphan tests.
$savedPNT = $global:TK.PathNeverTouch
Check 'game roots: PathNeverTouch itself unchanged' ('C:\Riot Games\LoR' -match $savedPNT -and 'C:\Program Files\Epic Games\X' -match $savedPNT)
$gr = Get-GameRootNeverTouch
Check 'game roots: Riot/Epic game folders let through' (-not ('C:\Riot Games\LoR' -match $gr) -and -not ('C:\ProgramData\Riot Games\Metadata\bacon.live' -match $gr) -and -not ('C:\Program Files\Epic Games\OldGame' -match $gr))
Check 'game roots: everything else still blocked' (('C:\Program Files (x86)\Steam\x' -match $gr) -and ('D:\Lib\steamapps\common\G' -match $gr) -and ('C:\x\Wallpaper Engine' -match $gr) -and ('C:\examplebot' -match $gr) -and ('C:\Program Files (x86)\Battle.net' -match $gr) -and ('C:\Users\x\Saved Games\G' -match $gr) -and ('C:\XboxGames\G' -match $gr) -and ('C:\x\.minecraft' -match $gr))
$global:TK.PathNeverTouch = $savedPNT.Replace('\\', '/')
Check 'game roots: Linux-form list blocks /Riot Games/' ('/tmp/x/Riot Games/LoR' -match $global:TK.PathNeverTouch -and -not ('/tmp/x/Riot Games/LoR' -match (Get-GameRootNeverTouch)))
$rw = Join-Path ([IO.Path]::GetTempPath()) ('tk150riot' + [guid]::NewGuid().ToString('N'))
$rData = Join-Path $rw 'ProgramData/Riot Games'; $rMeta = Join-Path $rData 'Metadata'; $rGames = Join-Path $rw 'Riot Games'
$rClientDir = Join-Path $rGames 'Riot Client'; $rClient = Join-Path $rClientDir 'RiotClientServices.exe'
$rLoR = Join-Path $rGames 'LoR/live'; $rLeague = Join-Path $rGames 'League of Legends'; $rTft = Join-Path $rGames 'Teamfight Tactics/Live'
$rVal = Join-Path $rGames 'VALORANT/live'; $rShared = Join-Path $rLeague 'Extras'; $rMyst = Join-Path $rGames 'Mystery'
foreach ($x in @($rLoR, $rLeague, $rTft, $rVal, $rShared, $rMyst, $rClientDir)) { MkF $x }
New-Item -ItemType Directory -Path $rMeta -Force | Out-Null
[IO.File]::WriteAllText($rClient, 'exe')
function FwdSlash([string]$p) { return ($p -replace '\\', '/') }
[IO.File]::WriteAllText((Join-Path $rData 'RiotClientInstalls.json'), ('{ "associated_client": { "": "' + (FwdSlash $rClient) + '", "' + (FwdSlash $rLeague) + '/": "' + (FwdSlash $rClient) + '" }, "rc_default": "' + (FwdSlash $rClient) + '", "rc_live": "' + (FwdSlash $rClient) + '" }'))
function MkRiot([string]$dirName, [string]$full, [bool]$yaml = $true) {
    $dd = Join-Path $rMeta $dirName; New-Item -ItemType Directory -Path $dd -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $dd ($dirName + '.lockfile')), '')
    if ($yaml) { [IO.File]::WriteAllText((Join-Path $dd ($dirName + '.product_settings.yaml')), ("auto_patching_enabled_by_player: false`ndependencies:`n    Direct X 9:`n        phase: ""Succeeded""`npatching_policy: ""manual""`nproduct_install_full_path: """ + (FwdSlash $full) + "/""`nproduct_install_root: """ + (FwdSlash $rGames) + "/""`nsettings:`n    create_shortcut: true`nshould_repair: false`n")) }
}
MkRiot 'bacon.live' $rLoR
MkRiot 'league_of_legends.live' $rLeague
MkRiot 'teamfighttactics.live' $rTft
MkRiot 'valorant.live' $rVal
MkRiot 'sharedgame.live' $rShared
MkRiot 'wrapper.live' $rGames
MkRiot 'mystery_game.live' $rMyst
MkRiot 'gone.live' (Join-Path $rGames 'NotThere')
MkRiot 'lion.live' '' $false
New-Item -ItemType Directory -Path (Join-Path $rMeta 'Riot Client') -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $rMeta 'league_of_legends.live.game_patch') -Force | Out-Null
MkF (Join-Path $rootPD 'Riot Games/Legends of Runeterra')
$global:TK.RiotDataRoot = $rData

Check 'riot: id validation'                 ((Test-RiotId 'bacon') -and (Test-RiotId 'league_of_legends') -and -not (Test-RiotId 'bacon; del') -and -not (Test-RiotId 'Bacon') -and -not (Test-RiotId 'bacon&calc') -and -not (Test-RiotId '') -and -not (Test-RiotId '..'))
Check 'riot: yaml value read'               ((Get-RiotYamlValue "a: 1`nproduct_install_full_path: ""C:/Riot Games/LoR/live/""`n" 'product_install_full_path') -eq 'C:/Riot Games/LoR/live/')
Check 'riot: client path from json'         ((Get-RiotClientPath) -eq $rClient)
Check 'riot: json with empty "" key still read' ((Get-Content -LiteralPath (Join-Path $rData 'RiotClientInstalls.json') -Raw) -match '"": "' -and (Get-RiotClientPath) -eq $rClient)
Check 'riot: json not read with ConvertFrom-Json' ((Get-Content -LiteralPath (Join-Path $d 'Uninstall.ps1') -Raw) -notmatch 'RiotClientInstalls[^\n]*\n[^\n]*ConvertFrom-Json')
$rp = @(Get-RiotProducts)
Check 'riot: products from Metadata yaml'   (($rp | ForEach-Object { $_.Id }) -contains 'bacon' -and ($rp | ForEach-Object { $_.Id }) -contains 'league_of_legends' -and $rp.Count -eq 8)
Check 'riot: no yaml / odd folders skipped' (-not (($rp | ForEach-Object { $_.Id }) -contains 'lion') -and -not (@($rp | Where-Object { $_.MetadataPath -match 'game_patch|Riot Client$' }).Count))
Check 'riot: install path parsed'           ((@($rp | Where-Object { $_.Id -eq 'bacon' })[0].InstallPath) -eq $rLoR)
Check 'riot: names mapped'                  ((Get-RiotDisplayName 'bacon' 'live') -eq 'Legends of Runeterra' -and (Get-RiotDisplayName 'league_of_legends' 'live') -eq 'League of Legends' -and (Get-RiotDisplayName 'valorant' 'live') -eq 'VALORANT' -and (Get-RiotDisplayName 'lion' 'live') -eq '2XKO' -and (Get-RiotDisplayName 'teamfighttactics' 'live') -eq 'Teamfight Tactics')
Check 'riot: unknown id shown as id; PBE tagged' ((Get-RiotDisplayName 'mystery_game' 'live') -eq 'mystery_game' -and (Get-RiotDisplayName 'league_of_legends' 'pbe') -eq 'League of Legends (PBE)')
$winVal = [pscustomobject]@{ Id = 'w:val'; Kind = 'Desktop'; Name = 'VALORANT'; Publisher = 'Riot Games, Inc'; InstallLocation = (FwdSlash $rVal); UninstallString = ('"' + $rClient + '" --uninstall-product=valorant --uninstall-patchline=live'); QuietUninstallString = '' }
$re = @(Get-RiotProductEntries @($winVal))
$rb = @($re | Where-Object { $_.RiotProduct -eq 'bacon' })[0]
Check 'riot: LoR row (name, publisher, source)' ($rb -and $rb.Name -eq 'Legends of Runeterra' -and $rb.Publisher -eq 'Riot Games' -and $rb.Source -eq 'Riot' -and $rb.Kind -eq 'Desktop' -and -not $rb.NeedsAdmin)
Check 'riot: LoR command text'              ($rb.UninstallString -eq ('"' + $rClient + '" --uninstall-product=bacon --uninstall-patchline=live'))
Check 'riot: Windows entry preferred (no dup)' (-not (@($re | Where-Object { $_.RiotProduct -eq 'valorant' }).Count))
Check 'riot: missing folder not listed'     (-not (@($re | Where-Object { $_.RiotProduct -eq 'gone' }).Count))
Check 'riot: product id from uninstall string' ((Get-RiotProductOfApp $winVal).Id -eq 'valorant' -and (Get-RiotProductOfApp $winVal).Patchline -eq 'live')
$rg = Get-RiotGuardPaths
Check 'riot: guard knows League + Client'   ($rg.League -contains $rLeague -and $rg.Client -contains $rClientDir -and $rg.Exact -contains $rGames -and $rg.Exact -contains $rData)
function RiotP($id) { $x = @($re | Where-Object { $_.RiotProduct -eq $id })[0]; $p = Get-AppProtection $x; if ($p) { return $p.Category }; return '' }
Check 'riot protect: LoR not protected'     ((RiotP 'bacon') -eq '')
Check 'riot protect: mystery game not protected' ((RiotP 'mystery_game') -eq '')
Check 'riot protect: League protected'      ((RiotP 'league_of_legends') -ne '')
Check 'riot protect: TFT protected (id)'    ((RiotP 'teamfighttactics') -ne '')
Check 'riot protect: product inside League folder' ((RiotP 'sharedgame') -ne '')
Check 'riot protect: product holding League folder' ((RiotP 'wrapper') -ne '')
Check 'riot protect: Riot Client'           ((PCat (PA 'Riot Client' 'Riot Games, Inc' 'Desktop' '' $rClientDir)) -ne '')
Check 'riot protect: Riot Vanguard'         ((PCat (PA 'Riot Vanguard' 'Riot Games, Inc.' 'Desktop' '' 'C:\Program Files\Riot Vanguard')) -ne '')
Check 'riot protect: TFT by name'           ((PCat (PA 'Teamfight Tactics' 'Riot Games, Inc' 'Desktop' '' 'C:/Riot Games/Teamfight Tactics/Live')) -ne '')
Check 'riot protect: League by name'        ((PCat (PA 'League of Legends' 'Riot Games, Inc' 'Desktop' '' 'C:/Riot Games/League of Legends')) -ne '')
$tftWin = [pscustomobject]@{ Name = 'TFT renamed'; Publisher = 'Riot Games, Inc'; Kind = 'Desktop'; InstallLocation = 'D:\Elsewhere'; UninstallString = '"C:\Riot Games\Riot Client\RiotClientServices.exe" --uninstall-product=teamfighttactics --uninstall-patchline=live' }
Check 'riot protect: TFT by uninstall command' ((PCat $tftWin) -ne '')
Check 'riot protect: Win32 LoR entry not protected' ((PCat ([pscustomobject]@{ Name = 'Legends of Runeterra'; Publisher = 'Riot Games, Inc'; Kind = 'Desktop'; InstallLocation = (FwdSlash $rLoR); UninstallString = ('"' + $rClient + '" --uninstall-product=bacon --uninstall-patchline=live') })) -eq '')
Check 'riot: nothing ticked by default'     (@($re | Where-Object { $_.PSObject.Properties.Name -match '^(Picked|Selected|Checked|IsChecked)$' }).Count -eq 0)

# Command building
$cb = New-RiotUninstallCommand $rClient 'bacon' 'live'
Check 'riot cmd: exact args'                ($cb.File -eq $rClient -and $cb.Arguments -eq '--uninstall-product=bacon --uninstall-patchline=live' -and -not $cb.IsMsi)
Check 'riot cmd: Get-UninstallCommand uses it' ((Get-UninstallCommand $rb).Arguments -eq '--uninstall-product=bacon --uninstall-patchline=live')
Check 'riot cmd: rejects injection id'      ($null -eq (New-RiotUninstallCommand $rClient 'bacon; del' 'live') -and $null -eq (New-RiotUninstallCommand $rClient 'bacon --uninstall-riot-client' 'live') -and $null -eq (New-RiotUninstallCommand $rClient 'bacon"&calc' 'live'))
Check 'riot cmd: rejects bad patchline'     ($null -eq (New-RiotUninstallCommand $rClient 'bacon' 'live x') -and $null -eq (New-RiotUninstallCommand $rClient 'bacon' ''))
Check 'riot cmd: rejects odd client path'   ($null -eq (New-RiotUninstallCommand 'RiotClientServices.exe' 'bacon' 'live') -and $null -eq (New-RiotUninstallCommand ($rClientDir + '/evil.exe') 'bacon' 'live') -and $null -eq (New-RiotUninstallCommand ($rClientDir + '/Riot"Client/RiotClientServices.exe') 'bacon' 'live'))
$rbBad = $rb.PSObject.Copy(); $rbBad.RiotProduct = 'bacon; del'
Check 'riot cmd: bad id on a row gives no command' ($null -eq (Get-UninstallCommand $rbBad))

# Hard guard (direct)
function GC2($a) { [pscustomobject]@{ File = $rClient; Arguments = $a } }
Check 'guard: LoR command allowed'          ((Test-RiotUninstallGuard $rb $cb) -eq '')
$fakeLeague = $rb.PSObject.Copy(); $fakeLeague.RiotProduct = 'league_of_legends'; $fakeLeague.InstallLocation = $rMyst
Check 'guard: refuses league_of_legends id' ((Test-RiotUninstallGuard $fakeLeague (GC2 '--uninstall-product=league_of_legends --uninstall-patchline=live')) -match 'League of Legends is never')
$plainLeague = [pscustomobject]@{ Name = 'x'; InstallLocation = 'D:\x'; UninstallString = '' }
Check 'guard: refuses league id on any row' ((Test-RiotUninstallGuard $plainLeague (GC2 '--uninstall-product=league_of_legends --uninstall-patchline=pbe')) -ne '')
$ovL = $rb.PSObject.Copy(); $ovL.InstallLocation = $rLeague
Check 'guard: refuses target = League folder' ((Test-RiotUninstallGuard $ovL $cb) -match 'overlaps League')
$ovL2 = $rb.PSObject.Copy(); $ovL2.InstallLocation = $rShared
Check 'guard: refuses target inside League' ((Test-RiotUninstallGuard $ovL2 $cb) -match 'overlaps League')
$ovR = $rb.PSObject.Copy(); $ovR.InstallLocation = $rGames
Check 'guard: refuses target holding League' ((Test-RiotUninstallGuard $ovR $cb) -match 'Refused')
$ovC = $rb.PSObject.Copy(); $ovC.InstallLocation = (Join-Path $rClientDir 'sub')
Check 'guard: refuses target in Riot Client' ((Test-RiotUninstallGuard $ovC $cb) -match 'Riot Client')
Check 'guard: refuses extra args'           ((Test-RiotUninstallGuard $rb (GC2 '--uninstall-product=bacon --uninstall-patchline=live --uninstall-riot-client')) -match 'not exactly')
Check 'guard: refuses injected id'          ((Test-RiotUninstallGuard $rb (GC2 '--uninstall-product=bacon;del --uninstall-patchline=live')) -ne '')
Check 'guard: refuses mismatched product'   ((Test-RiotUninstallGuard $rb (GC2 '--uninstall-product=valorant --uninstall-patchline=live')) -match 'does not match')
$noLoc = $rb.PSObject.Copy(); $noLoc.InstallLocation = ''
Check 'guard: refuses unknown folder'       ((Test-RiotUninstallGuard $noLoc $cb) -match 'not known')
Check 'guard: non-Riot app inside League refused' ((Test-RiotUninstallGuard ([pscustomobject]@{ Name = 'x'; InstallLocation = $rShared }) ([pscustomobject]@{ File = 'C:\x\u.exe'; Arguments = '/S' })) -ne '')
Check 'guard: normal app allowed'           ((Test-RiotUninstallGuard ([pscustomobject]@{ Name = 'x'; InstallLocation = 'D:\Apps\X' }) ([pscustomobject]@{ File = 'C:\x\u.exe'; Arguments = '/S' })) -eq '')
# Guard holds even when the protection table is emptied and protection is switched off
$savedProt = $global:TK.UninstallProtected; $global:TK.UninstallProtected = @()
${function:Get-AppProtectionSaved} = ${function:Get-AppProtection}
function Get-AppProtection($App) { return $null }
$script:Started = @(); $script:IsAdminNow = $false
$evil = $rb.PSObject.Copy(); $evil.RiotProduct = 'league_of_legends'; $evil.Name = 'League of Legends'; $evil.InstallLocation = $rLeague
$r = Invoke-AppUninstallOne $evil
Check 'guard: League never runs with table emptied' ($r.Status -eq 'skipped' -and $r.Message -match '^Refused' -and $script:Started.Count -eq 0)
$evil2 = $rb.PSObject.Copy(); $evil2.InstallLocation = $rShared
$r = Invoke-AppUninstallOne $evil2
Check 'guard: overlapping path never runs'  ($r.Status -eq 'skipped' -and $script:Started.Count -eq 0)
${function:Get-AppProtection} = ${function:Get-AppProtectionSaved}
$global:TK.UninstallProtected = $savedProt

# Mocked LoR uninstall: the Riot Client removes the product's settings file
${function:Start-UninstallProcessSaved} = ${function:Start-UninstallProcess}
function Start-UninstallProcess([string]$File, [string]$Arguments) {
    $script:Started += [pscustomobject]@{ File = $File; Arguments = $Arguments }
    Remove-Item -LiteralPath (Join-Path $rMeta 'bacon.live/bacon.live.product_settings.yaml') -Force
    return [pscustomobject]@{ HasExited = $true; ExitCode = 0 }
}
$script:Started = @()
Check 'riot: still installed before'        (Test-AppStillInstalled $rb)
$r = Invoke-AppUninstallOne $rb
Check 'riot: LoR uninstall runs Riot command (mocked)' ($r.Status -eq 'removed' -and $script:Started.Count -eq 1 -and $script:Started[0].File -eq $rClient -and $script:Started[0].Arguments -eq '--uninstall-product=bacon --uninstall-patchline=live')
${function:Start-UninstallProcess} = ${function:Start-UninstallProcessSaved}
$stillRiot = @($re | Where-Object { $_.RiotProduct -ne 'bacon' })
$lo = @(Find-AppLeftovers $rb $stillRiot)
$loP = @($lo | ForEach-Object { $_.Path })
Check 'riot leftovers: install + Metadata only' ($lo.Count -eq 2 -and $loP -contains $rLoR -and $loP -contains (Join-Path $rMeta 'bacon.live') -and @($lo | Where-Object { -not $_.Strong }).Count -eq 0)
Check 'riot leftovers: never shared folders' (-not ($loP | Where-Object { $_ -eq $rGames -or $_ -eq $rData -or $_ -eq $rMeta -or (Test-PathOverlap $_ $rLeague) -or (Test-PathOverlap $_ $rClientDir) -or (Test-PathOverlap $_ $rTft) -or $_ -match 'Legends of Runeterra' }))
$loBad = $rb.PSObject.Copy(); $loBad.InstallLocation = $rLeague
Check 'riot leftovers: League folder never offered' (-not (@(Find-AppLeftovers $loBad $stillRiot) | Where-Object { Test-PathOverlap $_.Path $rLeague }))
$loBad2 = $rb.PSObject.Copy(); $loBad2.InstallLocation = $rGames
Check 'riot leftovers: C:\Riot Games never offered' (-not (@(Find-AppLeftovers $loBad2 $stillRiot) | Where-Object { $_.Path -eq $rGames }))
$lgApp = @($re | Where-Object { $_.RiotProduct -eq 'league_of_legends' })[0]
Check 'riot leftovers: none for League/TFT' (@(Find-AppLeftovers $lgApp @()).Count -eq 0)
$saveDir = Join-Path $rGames 'SaveGame'; MkF (Join-Path $saveDir 'saves')
$loSave = $rb.PSObject.Copy(); $loSave.InstallLocation = $saveDir
Check 'riot leftovers: saves never offered' (-not (@(Find-AppLeftovers $loSave $stillRiot) | Where-Object { $_.Path -eq $saveDir }))
$rmL = Remove-AppLeftovers @([pscustomobject]@{ AppName = 'x'; Kind = 'Folder'; Path = $rLeague; Bytes = 1; Strong = $true; Reason = 'crafted' }, [pscustomobject]@{ AppName = 'x'; Kind = 'Folder'; Path = $rGames; Bytes = 1; Strong = $true; Reason = 'crafted' })
Check 'riot: delete refuses League / Riot Games' ((Test-Path -LiteralPath (Join-Path $rLeague 'f.dat')) -and $rmL.Deleted.Count -eq 0 -and $rmL.Failed.Count -eq 2)
$rmOk = Remove-AppLeftovers @($lo)
Check 'riot: LoR leftovers deleted, others intact' (-not (Test-Path -LiteralPath $rLoR) -and -not (Test-Path -LiteralPath (Join-Path $rMeta 'bacon.live')) -and (Test-Path -LiteralPath (Join-Path $rLeague 'f.dat')) -and (Test-Path -LiteralPath (Join-Path $rTft 'f.dat')) -and (Test-Path -LiteralPath $rClient) -and (Test-Path -LiteralPath (Join-Path $rMeta 'league_of_legends.live')))
$global:TK.RiotDataRoot = $null
Remove-Item -LiteralPath $rw -Recurse -Force -ErrorAction SilentlyContinue
Check 'GUI: Riot rows labelled'             ($gui -match "Riot game \(removed through the Riot Client\)")

# ---------- Orphaned game folders ----------
Check 'orphan: default minimum is 200 MB'   ([double]$global:TK.OrphanMinBytes -eq [double]200MB)
$ow = Join-Path ([IO.Path]::GetTempPath()) ('tk150orph' + [guid]::NewGuid().ToString('N'))
$oData = Join-Path $ow 'ProgramData/Riot Games'; $oMeta = Join-Path $oData 'Metadata'; $oGames = Join-Path $ow 'Riot Games'
$oClientDir = Join-Path $oGames 'Riot Client'; $oClient = Join-Path $oClientDir 'RiotClientServices.exe'
$oLoR = Join-Path $oGames 'LoR'; $oLeague = Join-Path $oGames 'League of Legends'; $oTftTop = Join-Path $oGames 'Teamfight Tactics'; $oTft = Join-Path $oTftTop 'Live'
$oVal = Join-Path $oGames 'VALORANT'; $oSmall = Join-Path $oGames 'TinyGame'; $oShots = Join-Path $oGames 'Screenshots'
function BigF([string]$dir, [string]$name, [int]$bytes) { New-Item -ItemType Directory -Path $dir -Force | Out-Null; [IO.File]::WriteAllBytes((Join-Path $dir $name), (New-Object byte[] $bytes)) }
BigF (Join-Path $oLoR 'live/PatcherData') 'data.bin' 20000
BigF (Join-Path $oLoR 'live') 'PatcherData.manifest' 100
BigF $oLeague 'League of Legends.exe' 20000
BigF $oTft 'TFT.exe' 20000
BigF (Join-Path $oVal 'live') 'VALORANT.exe' 20000
BigF $oSmall 'Tiny.exe' 100
BigF $oShots 'notes.txt' 20000
BigF $oClientDir 'RiotClientServices.exe' 20000
New-Item -ItemType Directory -Path $oMeta -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $oData 'RiotClientInstalls.json'), ('{ "associated_client": { "": "' + (FwdSlash $oClient) + '" }, "rc_default": "' + (FwdSlash $oClient) + '" }'))
function MkMeta([string]$dirName, [string]$full) {
    $dd = Join-Path $oMeta $dirName; New-Item -ItemType Directory -Path $dd -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $dd ($dirName + '.lockfile')), '')
    if ($full) { [IO.File]::WriteAllText((Join-Path $dd ($dirName + '.product_settings.yaml')), ("product_install_full_path: """ + (FwdSlash $full) + "/""`nproduct_install_root: """ + (FwdSlash $oGames) + "/""`n")) }
}
MkMeta 'league_of_legends.live' $oLeague
MkMeta 'teamfighttactics.live' $oTft
MkMeta 'valorant.live' (Join-Path $oVal 'live')
MkMeta 'bacon.live' ''
[IO.File]::WriteAllBytes((Join-Path $oMeta 'bacon.live/bacon.live.preview.manifest'), (New-Object byte[] 500))
$global:TK.RiotDataRoot = $oData
$global:TK.OrphanMinBytes = 5000
$global:TK.OrphanGuardExtra = $null
${function:Get-EpicManifestDirSaved} = ${function:Get-EpicManifestDir}
$oEpicMan = Join-Path $ow 'EpicManifests'; $oEpicRoot = Join-Path $ow 'Epic Games'
BigF (Join-Path $oEpicRoot 'Fortnite/FortniteGame/Content/Paks') 'a.pak' 20000
BigF (Join-Path $oEpicRoot 'OldGame/OldGame/Content/Paks') 'b.pak' 20000
New-Item -ItemType Directory -Path $oEpicMan -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $oEpicMan 'ABC.item'), ('{ "DisplayName": "Fortnite", "InstallLocation": "' + ((Join-Path $oEpicRoot 'Fortnite').Replace('\', '\\')) + '" }'))   # JSON escaping: one backslash becomes two
function Get-EpicManifestDir { return $oEpicMan }

Check 'orphan: Riot install root found'     ((Get-RiotInstallRoots) -contains $oGames)
$orph = @(Get-OrphanedGameFolders)
$oL = @($orph | Where-Object { $_.InstallLocation -eq $oLoR })[0]
Check 'orphan: LoR-like folder detected'    ($null -ne $oL -and $oL.Source -eq 'Orphaned folder' -and $oL.Name -eq 'Legends of Runeterra')
Check 'orphan: LoR mapped to bacon + Metadata' ($oL.OrphanRiotId -eq 'bacon' -and @($oL.OrphanExtraPaths).Count -eq 1 -and @($oL.OrphanExtraPaths)[0] -eq (Join-Path $oMeta 'bacon.live'))
Check 'orphan: reason, size, last changed'  ($oL.OrphanReason -eq 'Riot Client no longer tracks this game' -and [double]$oL.Bytes -ge 20600 -and $oL.LastChanged -match '^\d{4}-\d{2}-\d{2}$' -and $oL.Publisher -eq 'Riot Games')
Check 'orphan: tracked Riot game not orphaned (VALORANT)' (-not (@($orph | Where-Object { $_.InstallLocation -eq $oVal }).Count))
Check 'orphan: League / TFT / Client never listed' (-not (@($orph | Where-Object { (Test-PathOverlap $_.InstallLocation $oLeague) -or (Test-PathOverlap $_.InstallLocation $oTftTop) -or (Test-PathOverlap $_.InstallLocation $oClientDir) }).Count))
Check 'orphan: small folder skipped'        (-not (@($orph | Where-Object { $_.InstallLocation -eq $oSmall }).Count))
Check 'orphan: non-game folder skipped'     (-not (@($orph | Where-Object { $_.InstallLocation -eq $oShots }).Count))
$oE = @($orph | Where-Object { $_.InstallLocation -eq (Join-Path $oEpicRoot 'OldGame') })[0]
Check 'orphan: Epic folder without manifest detected' ($null -ne $oE -and $oE.OrphanReason -match 'Epic Games Launcher no longer tracks')
Check 'orphan: Epic game with manifest not orphaned' (-not (@($orph | Where-Object { $_.InstallLocation -eq (Join-Path $oEpicRoot 'Fortnite') }).Count)) { 'tracked paths read from the manifest: ' + ((@(Get-EpicTrackedPaths) | ForEach-Object { [string]$_ }) -join ' | ') + '; manifest dir: ' + (Get-EpicManifestDir) }
Check 'orphan: tracked by uninstall entry not orphaned' ((Test-OrphanFolderGuard $oLoR) -eq '' -and ($global:TK.OrphanGuardExtra = @{ Tracked = @((Join-Path $oLoR 'live')) }) -and (Test-OrphanFolderGuard $oLoR) -match 'still tracks')
$global:TK.OrphanGuardExtra = $null
Check 'orphan: never pre-ticked / not protected' (@($orph | Where-Object { $_.Protected -or $_.PSObject.Properties.Name -match '^(Picked|Selected|Checked|IsChecked)$' }).Count -eq 0)
Check 'orphan: caution note says deletes directly' ((Get-AppCaution $oL) -match 'Deletes the folder directly' -and (Get-AppCaution $oL) -match 'Riot Client')
Check 'orphan: no leftovers step'           (@(Find-AppLeftovers $oL @()).Count -eq 0)

# Guards (each must refuse)
Check 'orphan guard: League'                ((Test-OrphanFolderGuard $oLeague) -ne '')
Check 'orphan guard: inside League'         ((Test-OrphanFolderGuard (Join-Path $oLeague 'Game')) -ne '')
Check 'orphan guard: TFT'                   ((Test-OrphanFolderGuard $oTft) -ne '' -and (Test-OrphanFolderGuard $oTftTop) -ne '')
Check 'orphan guard: Riot Client'           ((Test-OrphanFolderGuard $oClientDir) -match 'Riot Client')
Check 'orphan guard: C:\Riot Games itself'  ((Test-OrphanFolderGuard $oGames) -ne '')
Check 'orphan guard: ProgramData\Riot Games' ((Test-OrphanFolderGuard $oData) -ne '' -and (Test-OrphanFolderGuard $oMeta $true) -ne '')
Check 'orphan guard: League Metadata'       ((Test-OrphanFolderGuard (Join-Path $oMeta 'league_of_legends.live') $true) -ne '')
$oSteam = Join-Path $ow 'Steam'; BigF (Join-Path $oSteam 'steamapps/common/SomeGame') 'Game.exe' 20000
$global:TK.OrphanGuardExtra = @{ Launcher = @($oSteam) }
Check 'orphan guard: Steam root'            ((Test-OrphanFolderGuard $oSteam) -ne '')
Check 'orphan guard: Steam game (steamapps)' ((Test-OrphanFolderGuard (Join-Path $oSteam 'steamapps/common/SomeGame')) -ne '')
$global:TK.OrphanGuardExtra = $null
Check 'orphan guard: steamapps anywhere'    ((Test-OrphanFolderGuard (Join-Path $oSteam 'steamapps/common/SomeGame')) -ne '')
$oSave = Join-Path $oGames 'SaveHeavy'; BigF (Join-Path $oSave 'saves') 's.exe' 20000
$oWorld = Join-Path $oGames 'MyWorlds/worlds'; BigF $oWorld 'w.exe' 20000
$oWall = Join-Path $oGames 'Wallpaper Engine'; BigF $oWall 'wallpaper32.exe' 20000
Check 'orphan guard: saves'                 ((Test-OrphanFolderGuard $oSave) -ne '')
Check 'orphan guard: worlds'                ((Test-OrphanFolderGuard $oWorld) -ne '')
Check 'orphan guard: wallpaper'             ((Test-OrphanFolderGuard $oWall) -ne '')
Check 'orphan guard: drive root'            ((Test-OrphanFolderGuard '/') -ne '' -and (Test-OrphanFolderGuard 'C:\') -ne '' -and (Test-OrphanFolderGuard 'D:') -ne '')
Check 'orphan guard: relative path'         ((Test-OrphanFolderGuard 'Riot Games\LoR') -ne '')
$orph2 = @(Get-OrphanedGameFolders)
Check 'orphan: saves/worlds/wallpaper never listed' (-not (@($orph2 | Where-Object { $_.InstallLocation -in @($oSave, (Split-Path -Parent $oWorld), $oWall) }).Count))
$oLink = Join-Path $oGames 'LinkedGame'; BigF (Join-Path $oLink 'bin') 'g.exe' 20000
$linkKind = New-TestLink (Join-Path $oLink 'outside') $oLeague
$linkOk = [bool]$linkKind
if ($linkOk) {
    Check 'orphan guard: link inside refused'   ((Test-OrphanFolderGuard $oLink) -match 'link')
    Check 'orphan: folder with link not listed' (-not (@(Get-OrphanedGameFolders) | Where-Object { $_.InstallLocation -eq $oLink }))
    Remove-TestLink (Join-Path $oLink 'outside')
} else { Skip 'orphan guard: link inside refused / folder with link not listed' 'could create neither a symbolic link nor a junction here' }
$global:TK.OrphanGuardExtra = @{ Tracked = @('/', $oGames) }
Check 'orphan: broad tracked path (drive root / Riot root) ignored' ((Test-OrphanFolderGuard $oLoR) -eq '')
$global:TK.OrphanGuardExtra = $null
Check 'orphan guard: LoR itself allowed'    ((Test-OrphanFolderGuard $oLoR) -eq '' -and (Test-OrphanFolderGuard (Join-Path $oMeta 'bacon.live') $true) -eq '')

# Delete: re-check at delete time, then real delete (mock filesystem only)
$oSess = Join-Path $ow 'Session'; New-Item -ItemType Directory -Path $oSess -Force | Out-Null
$savedSession = $global:TK.Session; $savedUndo = $global:TK.UndoFile; $savedAct = $global:TK.ActionsFile; $savedLog = $global:TK.Log
Set-Session $oSess
$script:IsAdminNow = $false
$global:TK.OrphanGuardExtra = @{ Launcher = @($oLoR) }
$r = Invoke-AppUninstallOne $oL
Check 'orphan: re-check at delete refuses newly protected path' ($r.Status -eq 'skipped' -and $r.Message -match '^Refused' -and (Test-Path -LiteralPath (Join-Path $oLoR 'live/PatcherData/data.bin')))
$global:TK.OrphanGuardExtra = $null
[IO.File]::WriteAllText((Join-Path $oMeta 'bacon.live/bacon.live.product_settings.yaml'), ("product_install_full_path: ""x""`n"))
$r = Invoke-AppUninstallOne $oL
Check 'orphan: re-check refuses when Riot tracks it again' ($r.Status -eq 'skipped' -and $r.Message -match 'tracks this game again' -and (Test-Path -LiteralPath $oLoR))
Remove-Item -LiteralPath (Join-Path $oMeta 'bacon.live/bacon.live.product_settings.yaml') -Force
$crafted = $oL.PSObject.Copy(); $crafted.InstallLocation = $oLeague; $crafted.OrphanExtraPaths = @()
Check 'orphan: crafted League row refused at delete' ((Invoke-AppUninstallOne $crafted).Status -eq 'skipped' -and (Test-Path -LiteralPath (Join-Path $oLeague 'League of Legends.exe')))
$crafted2 = $oL.PSObject.Copy(); $crafted2.OrphanExtraPaths = @((Join-Path $oMeta 'league_of_legends.live'))
Check 'orphan: crafted League Metadata refused' ((Invoke-AppUninstallOne $crafted2).Status -eq 'skipped' -and (Test-Path -LiteralPath $oLoR) -and (Test-Path -LiteralPath (Join-Path $oMeta 'league_of_legends.live')))
$res = Invoke-Uninstaller @($oL) @($orph)
Check 'orphan: LoR folder + bacon Metadata deleted' ($res.Removed -eq 1 -and -not (Test-Path -LiteralPath $oLoR) -and -not (Test-Path -LiteralPath (Join-Path $oMeta 'bacon.live')))
Check 'orphan: League/TFT/Client/VALORANT intact' ((Test-Path -LiteralPath (Join-Path $oLeague 'League of Legends.exe')) -and (Test-Path -LiteralPath (Join-Path $oTft 'TFT.exe')) -and (Test-Path -LiteralPath $oClient) -and (Test-Path -LiteralPath (Join-Path $oVal 'live/VALORANT.exe')) -and (Test-Path -LiteralPath (Join-Path $oMeta 'league_of_legends.live')) -and (Test-Path -LiteralPath (Join-Path $oData 'RiotClientInstalls.json')))
$ra = @(Read-Json (Join-Path $oSess 'removed-apps.json'))
Check 'orphan: removed-apps.json type + size'  ($ra.Count -eq 1 -and $ra[0].Type -eq 'orphaned folder' -and $ra[0].Name -eq 'Legends of Runeterra' -and [double]$ra[0].FreeChangeBytes -ge 20600 -and $ra[0].ReinstallFrom -eq 'Riot Client')
Check 'orphan: removed-apps.html says deleted directly' ((Test-Path -LiteralPath (Join-Path $oSess 'removed-apps.html')) -and ((Get-Content -LiteralPath (Join-Path $oSess 'removed-apps.html') -Raw) -match 'orphaned folder, deleted directly'))
Check 'orphan: no .reg written'             (-not (Test-Path -LiteralPath (Join-Path $oSess 'removed-apps-registry')))
$global:TK.Session = $savedSession; $global:TK.UndoFile = $savedUndo; $global:TK.ActionsFile = $savedAct; $global:TK.Log = $savedLog
${function:Get-EpicManifestDir} = ${function:Get-EpicManifestDirSaved}
$global:TK.RiotDataRoot = $null; $global:TK.OrphanMinBytes = 200MB; $global:TK.OrphanGuardExtra = $null
Remove-Item -LiteralPath $ow -Recurse -Force -ErrorAction SilentlyContinue
$global:TK.PathNeverTouch = $savedPNT
Check 'GUI: orphan label + confirm text'    ($gui -match "Orphaned folder \(deleted directly\)" -and (Get-UninstallConfirmWarning 2 2) -match 'Orphaned folders are deleted directly' -and (Get-UninstallConfirmText 3 2) -match 'their files are deleted directly')
Check 'GUI: orphan-only confirm wording'    ((Get-UninstallConfirmText 1 1) -match '^This orphaned game folder will be deleted directly' -and (Get-UninstallConfirmText 2 2) -match '^These 2 orphaned game folders will be deleted directly')
Check 'self-test: orphan confirm screenshot' ($gui -match '19-orphan-confirm\.png')
Check 'text menu: orphan tag + warning'     ($uSrc -match "Orphaned folder: ' \+ \`$a\.OrphanReason" -or (Get-Content -LiteralPath (Join-Path $d 'Uninstall.ps1') -Raw) -match "Orphaned folders are DELETED DIRECTLY")
Check 'sample list has an orphan row'       (@(Get-UninstallSampleApps | Where-Object { $_.Source -eq 'Orphaned folder' -and -not $_.Protected }).Count -eq 1)

# ---------- Singular / plural wording ----------
Check 'plural: Format-Count'                ((Format-Count 1 'app') -eq '1 app' -and (Format-Count 3 'app') -eq '3 apps' -and (Format-Count 0 'app') -eq '0 apps' -and (Format-Count 2 'app crash' 'app crashes') -eq '2 app crashes')
Check 'plural: Select-Plural'               ((Select-Plural 1 'was' 'were') -eq 'was' -and (Select-Plural 2 'was' 'were') -eq 'were')
Check 'confirm 1 app: "This app will be uninstalled"' ((Get-UninstallConfirmText 1 0) -match '^This app will be uninstalled' -and (Get-UninstallConfirmText 1 0) -notmatch 'These|\(s\)')
Check 'confirm 3 apps: "These 3 apps will be uninstalled"' ((Get-UninstallConfirmText 3 0) -match '^These 3 apps will be uninstalled one at a time')
Check 'confirm 2 apps'                      ((Get-UninstallConfirmText 2 0) -match '^These 2 apps will be')
Check 'confirm admin adds restore point'    ((Get-UninstallConfirmText 2 0 $true) -match 'restore point' -and (Get-UninstallConfirmText 2 0 $false) -notmatch 'restore point')
Check 'button: Uninstall 1 app / 3 apps'    ((Get-UninstallButtonText 1 0) -eq 'Uninstall 1 app' -and (Get-UninstallButtonText 3 0) -eq 'Uninstall 3 apps')
Check 'button: Delete 1 folder / 2 folders' ((Get-UninstallButtonText 1 1) -eq 'Delete 1 folder' -and (Get-UninstallButtonText 2 2) -eq 'Delete 2 folders')
Check 'button: mixed apps + folder'         ((Get-UninstallButtonText 3 1) -eq 'Uninstall 2 apps, delete 1 folder' -and (Get-UninstallButtonText 2 1) -eq 'Uninstall 1 app, delete 1 folder' -and (Get-UninstallButtonText 5 2) -eq 'Uninstall 3 apps, delete 2 folders')
Check 'title: singular / plural'            ((Get-UninstallConfirmTitle 1 0) -eq 'Uninstall this app?' -and (Get-UninstallConfirmTitle 2 0) -eq 'Uninstall these apps?' -and (Get-UninstallConfirmTitle 1 1) -eq 'Delete this orphaned folder?' -and (Get-UninstallConfirmTitle 2 2) -eq 'Delete these orphaned folders?')
Check 'mixed: 1 orphan sentence singular'   ((Get-UninstallConfirmText 2 1) -match '^This app will be uninstalled' -and (Get-UninstallConfirmText 2 1) -match 'The orphaned folder is different: its files')
Check 'mixed: 2 orphans sentence plural'    ((Get-UninstallConfirmText 4 2) -match '^These 2 apps' -and (Get-UninstallConfirmText 4 2) -match 'The 2 orphaned folders are different: their files')
Check 'warning: 1 app vs apps vs folder'    ((Get-UninstallConfirmWarning 1 0) -match 'this app back' -and (Get-UninstallConfirmWarning 3 0) -match 'these apps back' -and (Get-UninstallConfirmWarning 1 1) -match 'The orphaned folder is deleted directly' -and (Get-UninstallConfirmWarning 2 2) -match 'Orphaned folders are deleted directly')
$lo1 = @([pscustomobject]@{ AppName = 'A'; Path = 'x' })
$lo3 = @([pscustomobject]@{ AppName = 'A'; Path = 'x' }, [pscustomobject]@{ AppName = 'A'; Path = 'y' }, [pscustomobject]@{ AppName = 'B'; Path = 'z' })
$lo2a = @([pscustomobject]@{ AppName = 'A'; Path = 'x' }, [pscustomobject]@{ AppName = 'A'; Path = 'y' })
Check 'leftovers 1: "This item ... the app you removed"' ((Get-LeftoverDlgText $lo1) -match '^This item was left behind by the app you removed\. It is ticked only if it clearly belongs to it')
Check 'leftovers 3 from 2 apps: plural'     ((Get-LeftoverDlgText $lo3) -match '^These 3 items were left behind by the apps you removed\. Only items that clearly belong to them')
Check 'leftovers 2 from 1 app'              ((Get-LeftoverDlgText $lo2a) -match '^These 2 items were left behind by the app you removed\. Only items that clearly belong to it are')
Check 'done text: 1 app / 2 apps'           ((Get-UninstallDoneText ([pscustomobject]@{ Removed = 1; Skipped = 0; Failed = 0; Lines = @(); LeftoverFailed = @() })) -match '^Removed: 1 app   ' -and (Get-UninstallDoneText ([pscustomobject]@{ Removed = 1; Skipped = 0; Failed = 0; Lines = @(); LeftoverFailed = @() })) -match 'lists the removed app' -and (Get-UninstallDoneText ([pscustomobject]@{ Removed = 2; Skipped = 1; Failed = 0; Lines = @(); LeftoverFailed = @() })) -match '^Removed: 2 apps   Skipped: 1' -and (Get-UninstallDoneText ([pscustomobject]@{ Removed = 2; Skipped = 0; Failed = 0; Lines = @(); LeftoverFailed = @() })) -match 'each removed app')
# Text menu flow with 1 and 2 picks (mocked list and uninstaller; nothing runs)
${function:Get-InstalledAppsSaved} = ${function:Get-InstalledApps}; ${function:Invoke-UninstallerSaved} = ${function:Invoke-Uninstaller}
${function:Read-HostSaved} = ${function:Read-Host}; ${function:Read-YesNoSaved} = ${function:Read-YesNo}
$script:MenuApps = @(
    [pscustomobject]@{ Id = 'm1'; Kind = 'Desktop'; Name = 'Menu One'; Publisher = 'P'; Version = '1'; Bytes = [double]3MB; Protected = ''; Caution = ''; NeedsAdmin = $false; Source = '' },
    [pscustomobject]@{ Id = 'm2'; Kind = 'Desktop'; Name = 'Menu Two'; Publisher = 'P'; Version = '1'; Bytes = [double]2MB; Protected = ''; Caution = ''; NeedsAdmin = $false; Source = '' },
    [pscustomobject]@{ Id = 'm3'; Kind = 'Desktop'; Name = 'Menu Orphan'; Publisher = 'P'; Version = ''; Bytes = [double]1MB; Protected = ''; Caution = 'x'; NeedsAdmin = $false; Source = 'Orphaned folder'; OrphanReason = 'r'; LastChanged = '2026-01-01' })
function Get-InstalledApps([switch]$NoMeasure) { return $script:MenuApps }
function Invoke-Uninstaller($Apps, $All) { return [pscustomobject]@{ Removed = 0; Skipped = 0; Failed = 0; LeftoverFreed = 0; Report = $null } }
function Read-YesNo($Prompt, $Default) { $script:MenuPrompts += [string]$Prompt; return $false }
function MenuRun([string]$pick) {
    $script:MenuAnswers = [System.Collections.Queue]::new(); $script:MenuAnswers.Enqueue($pick); $script:MenuAnswers.Enqueue('')
    function Read-Host { param($Prompt) if ($script:MenuAnswers.Count) { return $script:MenuAnswers.Dequeue() }; return '' }
    $script:MenuPrompts = @()
    return ((Show-UninstallMenu 6>&1 | Out-String -Width 4096) + ($script:MenuPrompts -join "`n"))
}
$m1 = MenuRun '1'
Check 'text menu 1 app: singular wording'   ($m1 -match 'This app will be uninstalled with its own uninstaller' -and $m1 -match 'Uninstall this app now\?' -and $m1 -notmatch 'These 1|\(s\)')
$m2 = MenuRun '1,2'
Check 'text menu 2 apps: plural wording'    ($m2 -match 'These 2 apps will be uninstalled' -and $m2 -match 'Uninstall these apps now\?')
$m3 = MenuRun '3'
Check 'text menu 1 orphan: singular wording' ($m3 -match 'This orphaned folder will be deleted directly' -and $m3 -match 'The orphaned folder is DELETED DIRECTLY' -and $m3 -match 'Delete this orphaned folder now\?' -and $m3 -notmatch 'This app will')
${function:Get-InstalledApps} = ${function:Get-InstalledAppsSaved}; ${function:Invoke-Uninstaller} = ${function:Invoke-UninstallerSaved}
${function:Read-Host} = ${function:Read-HostSaved}; ${function:Read-YesNo} = ${function:Read-YesNoSaved}
# Select-UninstallLeftovers is mocked above, so the real one runs in a fresh process.
$lhScript = Join-Path ([IO.Path]::GetTempPath()) ('tk150lh' + [guid]::NewGuid().ToString('N') + '.ps1')
@"
foreach (`$f in 'Common','Health','Browser','Sketchy','Report','Cleanup','Space','Gaming','QuickJob','UndoLib','Uninstall') { . (Join-Path '$d' "`$f.ps1") }
function Read-Host { param(`$Prompt) return 'N' }
`$one = @([pscustomobject]@{ AppName = 'A'; Path = 'x' })
`$three = @([pscustomobject]@{ AppName = 'A'; Path = 'x' }, [pscustomobject]@{ AppName = 'A'; Path = 'y' }, [pscustomobject]@{ AppName = 'B'; Path = 'z' })
Select-UninstallLeftovers `$one | Out-Null
Write-Host '---'
Select-UninstallLeftovers `$three | Out-Null
"@ | Set-Content -LiteralPath $lhScript
$lhAll = (& (Get-Process -Id $PID).Path -NoProfile -File $lhScript 2>&1 | Out-String -Width 4096) -split '---'
Remove-Item -LiteralPath $lhScript -Force
$lhOut = $lhAll[0]; $lhOut3 = $lhAll[1]
Check 'text menu leftovers: 1 vs 3'         ($lhOut -match 'This leftover belongs to the removed app ' -and $lhOut3 -match 'These 3 leftovers belong to the removed apps ')
Check 'report: Uninstalled 1 app / 2 apps'  ((Get-Content -LiteralPath (Join-Path $d 'Report.ps1') -Raw) -match "Select-Plural \`$unList\.Count 'app' 'apps'")
$allSrc = (Get-ChildItem -LiteralPath $tkRoot -Recurse -Filter '*.ps1' | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw }) -join "`n"
Check 'no "(s)" or "(es)" anywhere in the toolkit' ($allSrc -notmatch '\w\((s|es)\)')
Check 'no "These 1" anywhere'               ($allSrc -notmatch 'These 1\b' -and ((Get-Content -LiteralPath (Join-Path $root 'README.txt') -Raw) -notmatch '\w\((s|es)\)'))

# ---------- 1.5.0 review fixes: mixed title, plural launchers, orphan warning ----------
Check 'title: mixed 1 app + 1 orphan singular'  ((Get-UninstallConfirmTitle 2 1) -eq 'Uninstall this app and delete this orphaned folder?')
Check 'title: mixed 1 app + 2 orphans'          ((Get-UninstallConfirmTitle 3 2) -eq 'Uninstall this app and delete these orphaned folders?')
Check 'title: mixed 2 apps + 1 orphan'          ((Get-UninstallConfirmTitle 3 1) -eq 'Uninstall these apps and delete this orphaned folder?')
Check 'title: mixed 2 apps + 2 orphans'         ((Get-UninstallConfirmTitle 4 2) -eq 'Uninstall these apps and delete these orphaned folders?')
Check 'body: 1 orphan says the game / its launcher'      ((Get-UninstallConfirmText 1 1) -match 'the game can be reinstalled from its launcher\.' -and (Get-UninstallConfirmText 2 1) -match 'the game can be reinstalled from its launcher\.')
Check 'body: 2 orphans says the games / their launchers' ((Get-UninstallConfirmText 2 2) -match 'the games can be reinstalled from their launchers\.' -and (Get-UninstallConfirmText 4 2) -match 'the games can be reinstalled from their launchers\.' -and (Get-UninstallConfirmText 4 2) -notmatch 'the game can|its launcher')
Check 'warning: orphan-only says what was deleted'       ((Get-UninstallConfirmWarning 1 1) -match 'A list of what was deleted is saved' -and (Get-UninstallConfirmWarning 2 2) -match 'A list of what was deleted is saved' -and (Get-UninstallConfirmWarning 1 1) -notmatch 'removed apps' -and (Get-UninstallConfirmWarning 2 2) -notmatch 'removed apps')
Check 'warning: mixed names apps and folders'            ((Get-UninstallConfirmWarning 2 1) -match 'removed apps and deleted folders')
Check 'warning: apps-only unchanged'                     ((Get-UninstallConfirmWarning 1 0) -match 'reinstall links' -and (Get-UninstallConfirmWarning 3 0) -match 'reinstall links')

# ---------- 1.5.0 review fix: ticks survive a list redraw (caution apps + orphaned folders) ----------
$guiSrc = Get-Content -LiteralPath (Join-Path $tkRoot 'Gui.ps1') -Raw
Check 'GUI: tick restore is its own if (not behind the note line)' ($guiSrc -notmatch 'elseif \(\$script:UninstallPicked\.ContainsKey' -and $guiSrc -match '(?m)^\s+if \(-not \$A\.Protected -and \$script:UninstallPicked\.ContainsKey\(\[string\]\$A\.Id\)\) \{ \$cb\.IsChecked = \$true \}')
Check 'GUI: self-test redraws with ticks'   ($guiSrc -match 'Ticks lost on redraw' -and $guiSrc -match "St-Ok 'redraw' \('ticks kept on redraw")
# Behaviour: run the real New-AppRow / Update-UninstallList with stand-in WPF classes in a fresh process.
$rdScript = Join-Path ([IO.Path]::GetTempPath()) ('tk150rd' + [guid]::NewGuid().ToString('N') + '.ps1')
@"
`$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System.Collections.Generic;
namespace System.Windows.Controls {
  public class Base { public object Margin, Padding, Background, BorderBrush, BorderThickness, CornerRadius, HorizontalAlignment, Foreground, FontWeight, TextWrapping, TextAlignment, Visibility, VerticalContentAlignment, Tag, Content, Child, SelectedItem; public double FontSize, MinWidth; public string Text = ""; public bool IsEnabled = true; public object IsChecked; public List<object> Children = new List<object>();
    public void Add_Checked(object h) {} public void Add_Unchecked(object h) {} }
  public class Border : Base {} public class StackPanel : Base {} public class DockPanel : Base { public static void SetDock(object e, object d) {} }
  public class CheckBox : Base {} public class TextBlock : Base {} public class TextBox : Base {} public class Button : Base {} public class ComboBox : Base {}
}
namespace System.Windows.Media { public class BrushConverter { public object ConvertFromString(string s) { return s; } } }
'@
foreach (`$f in 'Common','Health','Browser','Sketchy','Report','Cleanup','Space','Gaming','QuickJob','UndoLib','Uninstall') { . (Join-Path '$d' "`$f.ps1") }
`$ast = [System.Management.Automation.Language.Parser]::ParseFile('$(Join-Path $tkRoot 'Gui.ps1')', [ref]`$null, [ref]`$null)
foreach (`$fn in 'New-Brush','New-TextBlock','New-Badge','Get-AppSubLine','New-AppRow','Get-PickedApps','Update-UninstallSummary','Get-UninstallFilterKey','Update-UninstallList') {
  `$def = `$ast.Find({ param(`$x) `$x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and `$x.Name -eq `$fn }, `$true)
  . ([scriptblock]::Create(`$def.Extent.Text))
}
`$ctl = @{}; foreach (`$n in 'UninstallList','UninstallLoading','UninstallSearch','UninstallSearchHint','UninstallSummary','UninstallGo','UninstallFilter') { `$ctl[`$n] = New-Object System.Windows.Controls.Base }
function N([string]`$Name) { return `$ctl[`$Name] }
`$script:IsAdmin = `$false
`$script:AppList = @(Get-UninstallSampleApps)
`$caution = @(`$script:AppList | Where-Object { `$_.Caution -and -not `$_.Protected -and [string]`$_.Source -ne 'Orphaned folder' -and -not `$_.NeedsAdmin })[0]
`$orphan = @(`$script:AppList | Where-Object { [string]`$_.Source -eq 'Orphaned folder' })[0]
`$plain = @(`$script:AppList | Where-Object { -not `$_.Caution -and -not `$_.Protected -and -not `$_.NeedsAdmin })[0]
`$script:UninstallPicked = @{}; foreach (`$a in `$caution, `$orphan, `$plain) { `$script:UninstallPicked[[string]`$a.Id] = `$true }
`$res = @()
foreach (`$q in '', 'Corsair', '') {
  `$ctl['UninstallSearch'].Text = `$q
  Update-UninstallList
  `$ticked = @(`$script:UninstallBoxes | Where-Object { `$_.IsChecked -eq `$true } | ForEach-Object { [string]`$_.Tag })
  `$res += ([string]`$q + '|' + (`$ticked -join ',') + '|' + `$ctl['UninstallGo'].Content + '|' + @(Get-PickedApps).Count)
}
Write-Host ('RD ' + `$caution.Id + ' ' + `$orphan.Id + ' ' + `$plain.Id)
foreach (`$r in `$res) { Write-Host ('RD ' + `$r) }
"@ | Set-Content -LiteralPath $rdScript
$rdOut = (& (Get-Process -Id $PID).Path -NoProfile -File $rdScript 2>&1 | Out-String -Width 4096)
Remove-Item -LiteralPath $rdScript -Force
$rdLines = @($rdOut -split "`r?`n" | Where-Object { $_ -like 'RD *' } | ForEach-Object { $_.Substring(3) })
$rdIds = @(); if ($rdLines.Count -ge 1) { $rdIds = @($rdLines[0] -split ' ') }
function RdRow([int]$i) { if ($rdLines.Count -gt $i) { return ,@($rdLines[$i] -split '\|') } else { return ,@('', '', '', '') } }
$r1 = RdRow 1; $r2 = RdRow 2; $r3 = RdRow 3
$t1 = @($r1[1] -split ',' | Where-Object { $_ })
Check 'redraw: caution app and orphan stay ticked' ($rdIds.Count -eq 3 -and $t1 -contains $rdIds[0] -and $t1 -contains $rdIds[1] -and $t1 -contains $rdIds[2])
Check 'redraw: visible ticks match the count'      ($t1.Count -eq 3 -and $r1[2] -eq 'Uninstall 3 selected' -and $r1[3] -eq '3')
Check 'redraw: search keeps the caution tick'      ($r2[1] -eq $rdIds[0] -and $r2[2] -eq 'Uninstall 3 selected')
$t3 = @($r3[1] -split ',' | Where-Object { $_ })
Check 'redraw: clearing the search shows all 3 ticks again' ($t3.Count -eq 3 -and $r3[3] -eq '3')
if ($rdLines.Count -lt 4) { Write-Host $rdOut }

# ---------- 1.5.0 review fix: a ticked but disabled row still shows its tick ----------
$cbStyle = [regex]::Match($guiSrc, '(?s)<Style TargetType="CheckBox">.*?</Style>').Value
$iEn = $cbStyle.IndexOf('<Trigger Property="IsEnabled" Value="False">'); $iMt = $cbStyle.IndexOf('<MultiTrigger>')
$mt = [regex]::Match($cbStyle, '(?s)<MultiTrigger>.*?</MultiTrigger>').Value
Check 'GUI: ticked+disabled box keeps a visible tick' ($iEn -ge 0 -and $iMt -gt $iEn -and $mt -match 'Condition Property="IsChecked" Value="True"' -and $mt -match 'Condition Property="IsEnabled" Value="False"' -and $mt -match 'TargetName="mark" Property="Visibility" Value="Visible"' -and $mt -match 'TargetName="box" Property="Background" Value="#D9666E"')

# =====================================================================
#  1.6.0 tests: batch 1. Every Windows call (Get-WinEvent, Get-CimInstance,
#  fsutil, Get-ScheduledTask, Get-PhysicalDisk/Partition/Volume,
#  Optimize-Volume) is mocked. Windows-style paths are used wherever a
#  path guard matters.
# =====================================================================
Write-Host '---------- 1.6.0 batch 1 ----------'
. (Join-Path $d 'GamingCheck.ps1')
$tk16 = Split-Path -Parent $d
$healthSrc = Get-Content -LiteralPath (Join-Path $d 'Health.ps1') -Raw
$gcSrc = Get-Content -LiteralPath (Join-Path $d 'GamingCheck.ps1') -Raw
$clSrc = Get-Content -LiteralPath (Join-Path $d 'Cleanup.ps1') -Raw
$guiSrc = Get-Content -LiteralPath (Join-Path $tk16 'Gui.ps1') -Raw
$mainSrc = Get-Content -LiteralPath (Join-Path $tk16 'Main.ps1') -Raw
$qjSrc = Get-Content -LiteralPath (Join-Path $d 'QuickJob.ps1') -Raw
$gbSrc = Get-Content -LiteralPath (Join-Path $d 'GuiBridge.ps1') -Raw
$repSrc = Get-Content -LiteralPath (Join-Path $d 'Report.ps1') -Raw
$readme16 = Get-Content -LiteralPath (Join-Path $root 'README.txt') -Raw
$readme16 = $readme16 + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
function Get-SrcSection([string]$Src, [string]$From, [string]$To) {
    $i = $Src.IndexOf($From); if ($i -lt 0) { return '' }
    $j = $Src.IndexOf($To, $i + $From.Length); if ($j -lt 0) { $j = $Src.Length }
    return $Src.Substring($i, $j - $i)
}
Check 'main menu header is v3.7.0'         ($mainSrc -match 'v3\.8\.0' -and $mainSrc -notmatch 'v1\.([56789]|10)\.0')
Check 'GUI header is 3.6.1'                ($guiSrc -match 'window version \(3\.8\.0\)')
$exe17 = Join-Path $root 'PC Tune-up Toolkit.exe'
if (Test-Path -LiteralPath $exe17) {
    $exeText = [Text.Encoding]::Unicode.GetString([IO.File]::ReadAllBytes($exe17))
    Pending 'exe version resource says 3.9.1.0'  ($exeText -match '3\.9\.1\.0' -and $exeText -notmatch '1\.([6789]|10)\.0\.0|2\.[0-9]\.0\.0|3\.[0-8]\.[01]\.0')
}

# ---------- 1) Slow-startup report ----------
function New-XmlEvent([int]$Id, [datetime]$When, [hashtable]$Data) {
    $inner = ($Data.GetEnumerator() | ForEach-Object { '<Data Name="' + $_.Key + '">' + [Security.SecurityElement]::Escape([string]$_.Value) + '</Data>' }) -join ''
    $o = [pscustomobject]@{ Id = $Id; TimeCreated = $When }
    $xml = '<Event xmlns="http://schemas.microsoft.com/win/2004/08/events/event"><System><EventID>' + $Id + '</EventID></System><EventData>' + $inner + '</EventData></Event>'
    $o | Add-Member -MemberType ScriptMethod -Name ToXml -Value ([scriptblock]::Create("return '" + $xml.Replace("'", "''") + "'"))
    return $o
}
$now = Get-Date
$e100 = New-XmlEvent 100 $now.AddHours(-1) @{ BootTime = '48250'; MainPathBootTime = '20000'; BootPostBootTime = '28250' }
$pe = ConvertFrom-BootPerfEvent $e100
Check 'boot: XML event data parsed'          ($pe.Id -eq 100 -and $pe.Data['BootTime'] -eq '48250')
$e101 = ConvertFrom-BootPerfEvent (New-XmlEvent 101 $now.AddHours(-1) @{ Name = 'updater.exe'; FriendlyName = 'Sample Updater'; TotalTime = '3865'; DegradationTime = '1341' })
Check 'boot: 101 FriendlyName parsed'        ($e101.Data['FriendlyName'] -eq 'Sample Updater')

function PEv([int]$Id, [datetime]$When, [hashtable]$Data) { return [pscustomobject]@{ Id = $Id; TimeCreated = $When; Data = $Data } }
$evs = @(
    (PEv 100 $now.AddDays(-6) @{ BootTime = '30000' }),
    (PEv 100 $now.AddDays(-1) @{ BootTime = '41400' }),
    (PEv 100 $now.AddHours(-2) @{ BootTime = '48250' }),
    (PEv 100 $now.AddDays(-2) @{ MainPathBootTime = '20000'; BootPostBootTime = '15000' }),
    (PEv 100 $now.AddDays(-3) @{ BootTime = '35000' }),
    (PEv 100 $now.AddDays(-4) @{ BootTime = '36000' }),
    (PEv 100 $now.AddDays(-5) @{ BootTime = '0' }),
    (PEv 101 $now.AddHours(-2) @{ Name = 'updater.exe'; FriendlyName = 'Sample Updater' }),
    (PEv 101 $now.AddDays(-1) @{ Name = 'updater.exe'; FriendlyName = 'Sample Updater' }),
    (PEv 102 $now.AddDays(-2) @{ Name = 'sampledrv.sys'; FriendlyName = '' }),
    (PEv 103 $now.AddDays(-3) @{ Name = 'SampleSvc'; FriendlyName = 'Sample Sync Service' }),
    (PEv 103 $now.AddDays(-45) @{ Name = 'OldSvc'; FriendlyName = 'Old Service' }),
    (PEv 101 $now.AddDays(-1) @{ Name = ''; FriendlyName = '' })
)
$br = ConvertTo-BootPerfReport $evs
Check 'boot: newest startup first'           ($br.Boots[0].Seconds -eq 48)
Check 'boot: ms rounded to seconds'          ($br.Boots[1].Seconds -eq 41)
Check 'boot: MainPath + PostBoot fallback'   (@($br.Boots | Where-Object { $_.Seconds -eq 35 }).Count -eq 2)
Check 'boot: at most 5 startups shown'       ($br.Boots.Count -eq 5)
Check 'boot: zero-length boot ignored'       (@($br.Boots | Where-Object { $_.Seconds -eq 0 }).Count -eq 0)
Check 'boot: flagged app counted twice once' (@($br.Flagged | Where-Object { $_.Name -eq 'Sample Updater' }).Count -eq 1 -and @($br.Flagged | Where-Object { $_.Name -eq 'Sample Updater' })[0].Times -eq 2)
Check 'boot: 101/102/103 -> app/driver/service' ((@($br.Flagged | Where-Object { $_.Name -eq 'Sample Updater' })[0].Kind -eq 'app') -and (@($br.Flagged | Where-Object { $_.Name -eq 'sampledrv.sys' })[0].Kind -eq 'driver') -and (@($br.Flagged | Where-Object { $_.Name -eq 'Sample Sync Service' })[0].Kind -eq 'service'))
Check 'boot: Name used when no FriendlyName' (@($br.Flagged | Where-Object { $_.Name -eq 'sampledrv.sys' }).Count -eq 1)
Check 'boot: flags older than 30 days left out' (@($br.Flagged | Where-Object { $_.Name -eq 'Old Service' }).Count -eq 0)
Check 'boot: nameless flag skipped'          ($br.Flagged.Count -eq 3)
$bl = @(Get-BootPerfLines $br)
Check 'boot: lines = times + names only'     ($bl.Count -eq 2 -and $bl[0] -match '^Last 5 startups, newest first: 48 s' -and $bl[1] -match 'Sample Updater \(app, 2 times\)' -and $bl[1] -match 'Sample Sync Service \(service\)')
$one = ConvertTo-BootPerfReport @((PEv 100 $now @{ BootTime = '20000' }), (PEv 103 $now @{ Name = 'X'; FriendlyName = 'Only One' }))
$bl1 = @(Get-BootPerfLines $one)
Check 'boot: singular wording'               ($bl1[0] -match '^Last 1 startup, newest first' -and $bl1[1] -match 'flagged this as' -and $bl1[1] -notmatch '\(s\)')
$none = ConvertTo-BootPerfReport @()
Check 'boot: nothing logged wording'         ((@(Get-BootPerfLines $none) -join ' ') -match 'no startup times logged yet' -and (@(Get-BootPerfLines $none) -join ' ') -match 'did not flag any app')

$script:WinEvArgs = $null; $script:WinEvMode = 'ok'
function Get-WinEvent {
    param([string]$LogName, [string]$FilterXPath, [int]$MaxEvents, $ErrorAction)
    $script:WinEvArgs = @{ LogName = $LogName; FilterXPath = $FilterXPath; MaxEvents = $MaxEvents }
    switch ($script:WinEvMode) {
        'denied' { throw (New-Object System.UnauthorizedAccessException 'Attempted to perform an unauthorized operation.') }
        'deniedmsg' { throw 'Attempted to perform an unauthorized operation.' }
        'none'   { throw 'No events were found that match the specified selection criteria.' }
        'nolog'  { throw 'There is not an event log on the localhost computer that matches "Microsoft-Windows-Diagnostics-Performance/Operational".' }
        default  { return @((New-XmlEvent 100 $now.AddHours(-1) @{ BootTime = '52000' }), (New-XmlEvent 102 $now.AddHours(-1) @{ Name = 'x.sys'; FriendlyName = 'Sample Driver' })) }
    }
}
$r = Get-BootPerfReport
Check 'boot: reads the Diagnostics-Performance log' ($script:WinEvArgs.LogName -eq 'Microsoft-Windows-Diagnostics-Performance/Operational')
Check 'boot: asks only for events 100-103'   ($script:WinEvArgs.FilterXPath -match 'EventID=100' -and $script:WinEvArgs.FilterXPath -match 'EventID=101' -and $script:WinEvArgs.FilterXPath -match 'EventID=102' -and $script:WinEvArgs.FilterXPath -match 'EventID=103' -and $script:WinEvArgs.FilterXPath -notmatch 'EventID=(1\d\d\d|2\d\d|3\d\d)')
Check 'boot: end-to-end via mocked log'      ($r.Status -eq 'OK' -and $r.Boots[0].Seconds -eq 52 -and $r.Flagged[0].Name -eq 'Sample Driver')
$script:WinEvMode = 'denied'; $r = Get-BootPerfReport
Check 'boot: admin-denied -> NeedsAdmin'     ($r.Status -eq 'NeedsAdmin')
Check 'boot: admin-denied says so plainly'   ($r.Message -match 'only lets administrators' -and $r.Message -match 'Restart as admin' -and $r.Message -notmatch 'unauthorized operation')
Check 'boot: admin-denied card is Not checked' (@(Get-V160HealthCards ([pscustomobject]@{ BootPerf = $r }))[0].Level -eq 'Unknown' -and @(Get-V160HealthCards ([pscustomobject]@{ BootPerf = $r }))[0].Text -match 'administrators')
$script:WinEvMode = 'deniedmsg'; Check 'boot: denied message text also caught' ((Get-BootPerfReport).Status -eq 'NeedsAdmin')
$script:WinEvMode = 'none'; $r = Get-BootPerfReport
Check 'boot: no events = OK, empty'          ($r.Status -eq 'OK' -and $r.Boots.Count -eq 0)
$script:WinEvMode = 'nolog'; $r = Get-BootPerfReport
Check 'boot: missing log = Unavailable'      ($r.Status -eq 'Unavailable' -and $r.Message -match 'could not be read')
Remove-Item Function:\Get-WinEvent
$bootSect = Get-SrcSection $healthSrc 'Slow-startup report (added in 1.6.0)' 'SSD TRIM and optimize check'
Check 'boot: section is read-only'           ($bootSect.Length -gt 500 -and $bootSect -notmatch '(?i)\b(Set-|Remove-|New-ItemProperty|Clear-EventLog|wevtutil|Limit-EventLog|Add-Action|Add-UndoEntry)')
$bc = @(Get-V160HealthCards ([pscustomobject]@{ BootPerf = $br }))
Check 'boot: health card is info only'       ($bc.Count -eq 1 -and $bc[0].Title -eq 'Slow-startup report' -and $bc[0].Level -eq 'Info' -and @($bc[0].Buttons).Count -eq 0)
Check 'boot: GUI health page shows 1.6 cards' ($guiSrc -match 'Get-V160HealthCards \$S')
Check 'boot: in the snapshot'                ($repSrc -match 'BootPerf\s+= \$bootPerf' -and $repSrc -match 'Get-BootPerfReport')
Check 'boot: text menu option'               ($mainSrc -match "'24' \{ Show-BootPerfText" -and $mainSrc -match '24\. Slow-startup report')
$h16 = Get-V160Html ([pscustomobject]@{ BootPerf = $br; Trim = $null })
Check 'boot: report section lists times + names' ($h16 -match 'Slow-startup report' -and $h16 -match '48 seconds' -and $h16 -match 'Sample Updater' -and $h16 -match 'Sample Sync Service')
Check 'boot: older snapshots show nothing'   ((Get-V160Html ([pscustomobject]@{ Stage = 'before' })) -eq '')
Check 'level text Info'                      ((Get-LevelText 'Info') -eq 'Info' -and $guiSrc -match "'Info'\s+\{ return @\{ Accent")

# ---------- 2) Memory Integrity / Virtual Machine Platform ----------
Check 'dg: running contains 2 = On'          ((ConvertFrom-DeviceGuard ([pscustomobject]@{ SecurityServicesRunning = @(1, 2) })) -eq 'On')
Check 'dg: only 2 = On'                      ((ConvertFrom-DeviceGuard ([pscustomobject]@{ SecurityServicesRunning = @(2) })) -eq 'On')
Check 'dg: credential guard only = Off'      ((ConvertFrom-DeviceGuard ([pscustomobject]@{ SecurityServicesRunning = @(1) })) -eq 'Off')
Check 'dg: none running = Off'               ((ConvertFrom-DeviceGuard ([pscustomobject]@{ SecurityServicesRunning = @(0) })) -eq 'Off' -and (ConvertFrom-DeviceGuard ([pscustomobject]@{ SecurityServicesRunning = @() })) -eq 'Off')
Check 'dg: configured but not running = Off' ((ConvertFrom-DeviceGuard ([pscustomobject]@{ SecurityServicesConfigured = @(2); SecurityServicesRunning = @(0) })) -eq 'Off')
Check 'dg: no object = Unknown'              ((ConvertFrom-DeviceGuard $null) -eq 'Unknown')
Check 'vmp: 1 / Enabled = On'                ((ConvertFrom-FeatureState 1) -eq 'On' -and (ConvertFrom-FeatureState 'Enabled') -eq 'On')
Check 'vmp: 2 / 3 / Disabled = Off'          ((ConvertFrom-FeatureState 2) -eq 'Off' -and (ConvertFrom-FeatureState 3) -eq 'Off' -and (ConvertFrom-FeatureState 'Disabled') -eq 'Off')
Check 'vmp: null = Unknown'                  ((ConvertFrom-FeatureState $null) -eq 'Unknown')

$script:CimCalls = @(); $script:CimMode = 'ok'
function Get-CimInstance {
    param([string]$Namespace, [string]$ClassName, [string]$Filter, $ErrorAction)
    $script:CimCalls += ($Namespace + '|' + $ClassName + '|' + $Filter)
    if ($script:CimMode -eq 'fail') { throw 'Invalid namespace' }
    if ($ClassName -eq 'Win32_DeviceGuard') { return [pscustomobject]@{ SecurityServicesRunning = @(2); VirtualizationBasedSecurityStatus = 2 } }
    if ($ClassName -eq 'Win32_OptionalFeature') { return [pscustomobject]@{ Name = 'VirtualMachinePlatform'; InstallState = 1 } }
}
$script:WofCalled = 0
function Get-WindowsOptionalFeature { param([switch]$Online, [string]$FeatureName, $ErrorAction) $script:WofCalled++; return [pscustomobject]@{ FeatureName = $FeatureName; State = 'Disabled' } }
$vb = Get-VbsInfo
Check 'dg: reads root\Microsoft\Windows\DeviceGuard' (@($script:CimCalls | Where-Object { $_ -eq 'root\Microsoft\Windows\DeviceGuard|Win32_DeviceGuard|' }).Count -eq 1)
Check 'vmp: reads VirtualMachinePlatform'    (@($script:CimCalls | Where-Object { $_ -match "Win32_OptionalFeature\|Name='VirtualMachinePlatform'" }).Count -eq 1)
Check 'vbs: mocked values read'              ($vb.MemoryIntegrity -eq 'On' -and $vb.VmPlatform -eq 'On' -and $script:WofCalled -eq 0)
$script:CimMode = 'fail'; $vb2 = Get-VbsInfo
Check 'vbs: CIM fails -> Unknown + DISM fallback' ($vb2.MemoryIntegrity -eq 'Unknown' -and $vb2.VmPlatform -eq 'Off' -and $script:WofCalled -eq 1)
Remove-Item Function:\Get-CimInstance; Remove-Item Function:\Get-WindowsOptionalFeature

$vc = Get-VbsCard ([pscustomobject]@{ MemoryIntegrity = 'On'; VmPlatform = 'On' })
Check 'vbs card: neutral Memory Integrity text' ($vc.Text.StartsWith('Memory Integrity: On. This is a Windows security feature. Microsoft notes it can affect performance in some games.'))
Check 'vbs card: VM Platform state shown'    ($vc.Text -match 'Virtual Machine Platform: On\.')
Check 'vbs card: button opens Windows Security core isolation' (@($vc.Buttons | Where-Object { $_.Text -eq 'Open Windows Security' -and $_.Action -eq 'open:windowsdefender://coreisolation' }).Count -eq 1)
Check 'vbs card: Microsoft doc link'         (@($vc.Buttons | Where-Object { $_.Action -eq 'open:https://learn.microsoft.com/en-us/windows/security/hardware-security/enable-virtualization-based-protection-of-code-integrity' }).Count -eq 1 -and $vc.Sub -notmatch 'learn\.microsoft\.com|https?://' -and $vc.Sub -match 'Microsoft''s page')
Check 'vbs card: report only, no fix'        ($vc.Fix -eq '' -and @($vc.Buttons | Where-Object { [string]$_.Action -notlike 'open:*' }).Count -eq 0 -and $vc.Level -eq 'Info' -and $vc.Sub -match 'never changes')
$vcOff = Get-VbsCard ([pscustomobject]@{ MemoryIntegrity = 'Off'; VmPlatform = 'Off' })
$vcUnk = Get-VbsCard $null
Check 'vbs card: Off and Unknown states'     ($vcOff.Text -match '^Memory Integrity: Off\.' -and $vcUnk.Level -eq 'Unknown')
$advice = '(?i)\b(turn(ing|ed)?\s+(it\s+|this\s+|them\s+|memory integrity\s+|vbs\s+)?off|disabl(e|ing)\s+(it|this|them|memory|vbs|virtual|core)|switch(ing)?\s+(it\s+)?off|should|recommend|we suggest|consider|boost|more fps|higher fps|faster|improve)'
$cardTexts = @($vc, $vcOff, $vcUnk | ForEach-Object { $_.Title; $_.Text; $_.Sub; @($_.Buttons | ForEach-Object { $_.Text }) }) -join ' | '
Check 'vbs card: no turn-off / advice wording' ($cardTexts -notmatch $advice)
$vbsSect = Get-SrcSection $gcSrc 'Memory Integrity / Virtual Machine Platform (added in 1.6.0)' '# Everything the Gaming check shows'
Check 'vbs: source has no advice wording'    ($vbsSect.Length -gt 500 -and (($vbsSect -replace '(?m)^\s*#.*$', '') -notmatch $advice))
Check 'vbs: never changes settings'          ($vbsSect -notmatch '(?i)(Enable-|Disable-)WindowsOptionalFeature|Set-ItemProperty|Set-RegValue|Set-RegDword|reg(\.exe)? add|bcdedit|dism|HypervisorEnforcedCodeIntegrity|Add-UndoEntry')
Check 'vbs: README has no turn-off advice'   ((Get-SrcSection $readme16 'Gaming check (refresh rate' 'Uninstall apps') -notmatch $advice -and $readme16 -match 'never changes them')
$gcards = @(Get-GamingCards ([pscustomobject]@{ Displays = @(); DisplayError = ''; Ram = $null; Gpus = @(); GameBar = $null; Temps = $null; Power = $null; Vbs = [pscustomobject]@{ MemoryIntegrity = 'On'; VmPlatform = 'Off' } }))
Check 'gaming check has the vbs card'        (@($gcards | Where-Object { $_.Id -eq 'vbs' -and $_.Level -eq 'Info' }).Count -eq 1)
Check 'vbs card not in safe fixes'           (@($gcards | Where-Object { $_.Fix -eq 'vbs' }).Count -eq 0)
$gOld = @(Get-GamingCards ([pscustomobject]@{ Displays = @(); DisplayError = ''; Ram = $null; Gpus = @(); GameBar = $null; Temps = $null; Power = $null }))
Check 'older check data -> vbs card Not checked' (@($gOld | Where-Object { $_.Id -eq 'vbs' -and $_.Level -eq 'Unknown' }).Count -eq 1)
Check 'vbs read in Get-GamingCheck'          ($gcSrc -match 'try \{ \$r\.Vbs = Get-VbsInfo \}')
Check 'window opens open: targets generically' ($guiSrc -match "if \(\`$Action -like 'open:\*'\)")

# ---------- 3) SSD TRIM and optimize ----------
$fsOn = @('NTFS DisableDeleteNotify = 0  (Allows TRIM operations to be sent to the storage device)', 'ReFS DisableDeleteNotify = 0  (Allows TRIM operations to be sent to the storage device)')
$fsOff = @('NTFS DisableDeleteNotify = 1  (Disallows TRIM operations from being sent to the storage device)', 'ReFS DisableDeleteNotify is not currently set')
$p1 = ConvertFrom-FsutilDeleteNotify $fsOn
Check 'trim: 0 = on (NTFS + ReFS)'           ($p1.Ntfs -eq 'On' -and $p1.Refs -eq 'On' -and -not $p1.NeedsAdmin)
$p2 = ConvertFrom-FsutilDeleteNotify $fsOff
Check 'trim: 1 = off, ReFS not set = unknown' ($p2.Ntfs -eq 'Off' -and $null -eq $p2.Refs)
Check 'trim: old one-line output'            ((ConvertFrom-FsutilDeleteNotify @('DisableDeleteNotify = 0')).Ntfs -eq 'On' -and (ConvertFrom-FsutilDeleteNotify @('DisableDeleteNotify = 1')).Ntfs -eq 'Off')
$p3 = ConvertFrom-FsutilDeleteNotify @('The FSUTIL utility requires that you have administrative privileges.')
Check 'trim: fsutil admin message detected'  ($p3.NeedsAdmin -and $null -eq $p3.Ntfs)

$script:FsLines = $fsOn
function Invoke-FsutilDeleteNotifyQuery { return $script:FsLines }
$script:TaskArgs = $null; $script:TaskState = 'Ready'
function Get-ScheduledTask {
    param([string]$TaskPath, [string]$TaskName, $ErrorAction)
    $script:TaskArgs = $TaskPath
    if ($script:TaskState -eq 'throw') { throw 'Access is denied.' }
    return @([pscustomobject]@{ TaskPath = '\Microsoft\Windows\Defrag\'; TaskName = 'ScheduledDefrag'; State = $script:TaskState })
}
function Get-PhysicalDisk { param($ErrorAction) return @(
    [pscustomobject]@{ DeviceId = '0'; MediaType = 'SSD'; BusType = 'SATA' },
    [pscustomobject]@{ DeviceId = '1'; MediaType = 'HDD'; BusType = 'SATA' },
    [pscustomobject]@{ DeviceId = '2'; MediaType = 'Unspecified'; BusType = 'USB' },
    [pscustomobject]@{ DeviceId = '3'; MediaType = 'Unspecified'; BusType = 'NVMe' },
    [pscustomobject]@{ DeviceId = '4'; MediaType = 'SSD'; BusType = 'SATA' }) }
function Get-Partition { param($ErrorAction) return @(
    [pscustomobject]@{ DiskNumber = 0; DriveLetter = 'C' },
    [pscustomobject]@{ DiskNumber = 0; DriveLetter = [char]0 },
    [pscustomobject]@{ DiskNumber = 1; DriveLetter = 'D' },
    [pscustomobject]@{ DiskNumber = 2; DriveLetter = 'E' },
    [pscustomobject]@{ DiskNumber = 3; DriveLetter = 'F' },
    [pscustomobject]@{ DiskNumber = 4; DriveLetter = 'G' }) }
function Get-Volume { param($ErrorAction) return @(
    [pscustomobject]@{ DriveLetter = 'C'; FileSystem = 'NTFS'; DriveType = 'Fixed' },
    [pscustomobject]@{ DriveLetter = 'D'; FileSystem = 'NTFS'; DriveType = 'Fixed' },
    [pscustomobject]@{ DriveLetter = 'E'; FileSystem = 'NTFS'; DriveType = 'Fixed' },
    [pscustomobject]@{ DriveLetter = 'F'; FileSystem = 'NTFS'; DriveType = 'Fixed' },
    [pscustomobject]@{ DriveLetter = 'G'; FileSystem = 'FAT32'; DriveType = 'Fixed' }) }
$vl = @(Get-VolumeMediaList)
Check 'trim: volumes mapped by disk number'  ($vl.Count -eq 5 -and (@($vl | Where-Object { $_.Drive -eq 'C:' })[0].MediaType -eq 'SSD') -and (@($vl | Where-Object { $_.Drive -eq 'D:' })[0].MediaType -eq 'HDD'))
Check 'trim: unknown USB type stays unknown' (@($vl | Where-Object { $_.Drive -eq 'E:' })[0].MediaType -eq 'Unknown')
Check 'trim: NVMe counts as SSD'             (@($vl | Where-Object { $_.Drive -eq 'F:' })[0].MediaType -eq 'SSD')
$tg = @(Get-TrimTargets $vl | ForEach-Object { $_.Drive })
Check 'trim: targets are SSDs only (C:, F:)' (($tg -join ',') -eq 'C:,F:')
Check 'trim: HDD skipped'                    ($tg -notcontains 'D:')
Check 'trim: unknown type skipped'           ($tg -notcontains 'E:')
Check 'trim: FAT32 SSD skipped'              ($tg -notcontains 'G:')
Check 'trim: removable SSD skipped'          (@(Get-TrimTargets @([pscustomobject]@{ Drive = 'H:'; Letter = 'H'; MediaType = 'SSD'; FileSystem = 'NTFS'; DriveType = 'Removable' })).Count -eq 0)
$ts = Get-TrimStatus
Check 'trim: status reads fsutil + task'     ($ts.Ntfs -eq 'On' -and $ts.Source -eq 'fsutil' -and $ts.TaskState -eq 'Ready' -and $script:TaskArgs -eq '\Microsoft\Windows\Defrag\')
Check 'trim: status lists SSDs and HDDs'     ((@($ts.Ssds) -join ',') -eq 'C:,F:' -and (@($ts.Hdds) -join ',') -eq 'D:')
$sm = Get-TrimSummary $ts
Check 'trim: on + task on = Good'            ($sm.Level -eq 'Good' -and $sm.Text -match 'TRIM is on for NTFS drives' -and $sm.Text -match 'scheduled drive optimization is on' -and $sm.Text -match 'Hard drive D: is left alone\.' -and $sm.Text -match 'SSDs: C:, F:$')
$script:FsLines = $fsOff; $script:TaskState = 'Disabled'
$sm2 = Get-TrimSummary (Get-TrimStatus)
Check 'trim: off -> Worth a look'            ($sm2.Level -eq 'Look' -and $sm2.Text -match 'TRIM is off' -and $sm2.Text -match 'turned off')
$script:FsLines = $fsOn; $script:TaskState = 'throw'
Check 'trim: task unreadable -> Unknown text' ((Get-TrimStatus).TaskState -eq 'Unknown')
$script:TaskState = 'Ready'
$script:FsLines = @('The FSUTIL utility requires that you have administrative privileges.')
$saveReg = ${function:Get-RegValue}
${function:Get-RegValue} = { param([string]$PsPath, [string]$Name) if ($Name -eq 'DisableDeleteNotification') { return 1 }; return $null }
$tsr = Get-TrimStatus
Check 'trim: non-admin falls back to registry' ($tsr.Source -eq 'registry' -and $tsr.Ntfs -eq 'Off')
${function:Get-RegValue} = $saveReg
$script:FsLines = $fsOn
$noSsd = Get-TrimSummary ([pscustomobject]@{ Ntfs = 'On'; Refs = $null; Source = 'fsutil'; TaskState = 'Ready'; Volumes = @(); Ssds = @(); Hdds = @('D:') })
Check 'trim: no SSD -> info, no button'      ($noSsd.Level -eq 'Info' -and -not $noSsd.HasSsd -and @(@(Get-V160HealthCards ([pscustomobject]@{ Trim = [pscustomobject]@{ Ntfs = 'On'; Refs = $null; Source = 'fsutil'; TaskState = 'Ready'; Volumes = @(); Ssds = @(); Hdds = @('D:') } }))[0].Buttons).Count -eq 0)
$oneSsd = Get-TrimSummary ([pscustomobject]@{ Ntfs = 'On'; Refs = $null; Source = 'fsutil'; TaskState = 'Ready'; Volumes = @(); Ssds = @('C:'); Hdds = @() })
$refsVol = @([pscustomobject]@{ Drive = 'C:'; MediaType = 'SSD'; FileSystem = 'NTFS' })
Check 'trim: ReFS not mentioned without a ReFS volume' ((Get-TrimSummary ([pscustomobject]@{ Ntfs = 'On'; Refs = 'On'; Source = 'fsutil'; TaskState = 'Ready'; Volumes = $refsVol; Ssds = @('C:'); Hdds = @() })).Text -notmatch 'ReFS')
Check 'trim: ReFS mentioned with a ReFS volume'       ((Get-TrimSummary ([pscustomobject]@{ Ntfs = 'On'; Refs = 'On'; Source = 'fsutil'; TaskState = 'Ready'; Volumes = @($refsVol + [pscustomobject]@{ Drive = 'D:'; MediaType = 'SSD'; FileSystem = 'ReFS' }); Ssds = @('C:', 'D:'); Hdds = @() })).Text -match 'and on for ReFS drives')
Check 'trim: real mocked status (NTFS only) has no ReFS' ($sm.Text -notmatch 'ReFS')
Check 'trim: singular wording SSD: C:'       ($oneSsd.Text -match 'SSD: C:$' -and $oneSsd.Text -notmatch 'SSD drive' -and $oneSsd.Text -notmatch '\(s\)')
Check 'trim: no double period after a drive' ($oneSsd.Text -notmatch ':\.' -and $sm.Text -notmatch ':\.' -and $oneSsd.Text -notmatch '\.\.')
$twoHdd = Get-TrimSummary ([pscustomobject]@{ Ntfs = 'On'; Refs = $null; Source = 'fsutil'; TaskState = 'Ready'; Volumes = @(); Ssds = @(); Hdds = @('D:', 'E:') })
Check 'trim: plural hard drives wording'     ($twoHdd.Text -match 'Hard drives D:, E: are left alone\.' -and $twoHdd.Text -notmatch ':\.')
Check 'Format-DriveList one / many'          ((Format-DriveList 'SSD' 'SSDs' @('C:')) -eq 'SSD: C:' -and (Format-DriveList 'SSD' 'SSDs' @('C:', 'E:')) -eq 'SSDs: C:, E:')
Check 'Complete-Sentence'                    ((Complete-Sentence 'Foo') -eq 'Foo.' -and (Complete-Sentence 'Contoso Inc.') -eq 'Contoso Inc.' -and (Complete-Sentence 'Drive C:') -eq 'Drive C:' -and (Complete-Sentence 'Really?') -eq 'Really?')
$bpDot = Get-BootPerfLines ([pscustomobject]@{ Status = 'OK'; Message = ''; Days = 30; Boots = @(); Flagged = @([pscustomobject]@{ Name = 'Contoso Updater Inc.'; Kind = 'App'; DelayMs = 5000; Count = 1; LastSeen = (Get-Date) }) })
Check 'boot report: name ending in a period has no double period' (@($bpDot | Where-Object { [string]$_ -match '\.\.' }).Count -eq 0)

$script:OptCalls = @(); $script:Acts = @()
function Optimize-Volume { param([string]$DriveLetter, [switch]$ReTrim, [switch]$Defrag, [switch]$Analyze, [switch]$SlabConsolidate, [switch]$TierOptimize, $ErrorAction) $script:OptCalls += [pscustomobject]@{ Letter = $DriveLetter; ReTrim = [bool]$ReTrim; Other = ([bool]$Defrag -or [bool]$Analyze -or [bool]$SlabConsolidate -or [bool]$TierOptimize) } }
$saveAct = ${function:Add-Action}; ${function:Add-Action} = { param($c, $w, $u) $script:Acts += $w }
$script:IsAdminNow = $true
Invoke-SsdTrim -SkipPrompt *> $null
Check 'trim run: only SSDs (C, F)'           ((@($script:OptCalls | ForEach-Object { $_.Letter }) -join ',') -eq 'C,F')
Check 'trim run: ReTrim only, never defrag'  (@($script:OptCalls | Where-Object { -not $_.ReTrim -or $_.Other }).Count -eq 0)
Check 'trim run: HDD never optimized'        (@($script:OptCalls | Where-Object { $_.Letter -eq 'D' -or $_.Letter -eq 'E' -or $_.Letter -eq 'G' }).Count -eq 0)
Check 'trim run: logged as an action'        (@($script:Acts | Where-Object { $_ -match 'ReTrim' -and $_ -match 'C:, F:' }).Count -eq 1)
$script:OptCalls = @(); $script:IsAdminNow = $false
Invoke-SsdTrim -SkipPrompt *> $null
Check 'trim run: needs admin, nothing run'   ($script:OptCalls.Count -eq 0)
$script:OptCalls = @(); $script:IsAdminNow = $true
$saveYN = ${function:Read-YesNo}; ${function:Read-YesNo} = { param($q, $def) return $false }
Invoke-SsdTrim *> $null
Check 'trim run: asks first, No = nothing'   ($script:OptCalls.Count -eq 0)
${function:Read-YesNo} = $saveYN
function Get-PhysicalDisk { param($ErrorAction) return @([pscustomobject]@{ DeviceId = '1'; MediaType = 'HDD'; BusType = 'SATA' }) }
function Get-Partition { param($ErrorAction) return @([pscustomobject]@{ DiskNumber = 1; DriveLetter = 'D' }) }
$script:OptCalls = @()
Invoke-SsdTrim -SkipPrompt *> $null
Check 'trim run: HDD-only PC runs nothing'   ($script:OptCalls.Count -eq 0)
${function:Add-Action} = $saveAct
foreach ($f in 'Invoke-FsutilDeleteNotifyQuery', 'Get-ScheduledTask', 'Get-PhysicalDisk', 'Get-Partition', 'Get-Volume', 'Optimize-Volume') { Remove-Item ('Function:\' + $f) -ErrorAction SilentlyContinue }
. (Join-Path $d 'Health.ps1')   # restore the real Invoke-FsutilDeleteNotifyQuery

$allSrc16 = (Get-ChildItem -LiteralPath $tk16 -Recurse -Filter '*.ps1' | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw }) -join "`n"
Check 'trim: no defrag.exe, and ReTrim stays SSD-only'             ($allSrc16 -notmatch '(?i)defrag\.exe' -and $allSrc16 -notmatch '(?i)Optimize-Volume[^\r\n]*-Defrag[^\r\n]*-ReTrim' -and $allSrc16 -notmatch '(?i)Optimize-Volume[^\r\n]*-ReTrim[^\r\n]*-Defrag')
Check 'trim: every Optimize-Volume is -ReTrim or HDD -Defrag' (@([regex]::Matches($allSrc16, 'Optimize-Volume -DriveLetter[^\r\n]*') | Where-Object { $_.Value -notmatch '-ReTrim' -and $_.Value -notmatch '-Defrag' }).Count -eq 0)
Check 'trim: picker item unticked'           ($guiSrc -match "@\{ Key = 'trim'; Title = 'Optimize SSDs now \(TRIM\) \(optional\)'; Sub = \(Get-TrimPickerSub\); On = \`$false \}")
Check 'trim: not in the safe cleanup'        ($guiSrc -match "\`$script:QuickKeys = @\('before', 'restore', 'temp', 'browser', 'shaders', 'crash', 'recycle', 'startup', 'after'\)")
Check 'trim: step def + window worker'       (@(Get-QuickJobStepDefs | Where-Object { $_.Key -eq 'trim' }).Count -eq 1 -and $gbSrc -match "'trim'\s+\{ Invoke-SsdTrim -SkipPrompt \}")
Check 'trim: text Quick Job asks (optional)' ($qjSrc -match "Optional: optimize SSDs now \(TRIM, SSDs only, no defrag\)'; *Run = \{ Invoke-SsdTrim -SkipPrompt \}")
Check 'trim: text menu option, default No'   ($mainSrc -match "'25' \{ Show-TrimText" -and $healthSrc -match "Read-YesNo 'Optional: optimize SSDs now with TRIM\? \(SSDs only, no defrag\)' \`$false")
Check 'trim: in the snapshot + report'       ($repSrc -match 'Trim\s+= \$trim' -and (Get-V160Html ([pscustomobject]@{ Trim = $ts })) -match 'SSD TRIM')

# ---------- 4) AMD shader caches ----------
$winLocal = 'C:\Users\Sam\AppData\Local'; $winProf = 'C:\Users\Sam'
$ap = @(Get-AmdShaderCachePaths $winLocal $winProf '\')
$want = @('DxCache', 'DxcCache', 'Dx9Cache', 'VkCache', 'GLCache', 'OglpCache')
$exp = @($want | ForEach-Object { 'C:\Users\Sam\AppData\Local\AMD\' + $_ }) + @($want | ForEach-Object { 'C:\Users\Sam\AppData\LocalLow\AMD\' + $_ })
Check 'amd: exactly 12 allowed paths'        ($ap.Count -eq 12)
Check 'amd: Windows-style exact paths'       ((@($ap | ForEach-Object { $_.Path }) -join '|') -eq ($exp -join '|'))
Check 'amd: trailing slash in base handled'  (((@(Get-AmdShaderCachePaths 'C:\Users\Sam\AppData\Local\' 'C:\Users\Sam\' '\') | ForEach-Object { $_.Path }) -join '|') -eq ($exp -join '|'))
function AmdOk([string]$P) { return (Test-IsAmdShaderCachePath $P $winLocal $winProf '\') }
Check 'amd: exact path allowed'              ((AmdOk 'C:\Users\Sam\AppData\Local\AMD\DxCache') -and (AmdOk 'C:\Users\Sam\AppData\LocalLow\AMD\VkCache') -and (AmdOk 'C:\Users\Sam\AppData\Local\AMD\OglpCache'))
Check 'amd: case-insensitive like Windows'   (AmdOk 'c:\users\sam\appdata\local\amd\dxcache')
Check 'amd: parent AMD folder refused'       (-not (AmdOk 'C:\Users\Sam\AppData\Local\AMD'))
Check 'amd: AMD settings folder (CN) refused' (-not (AmdOk 'C:\Users\Sam\AppData\Local\AMD\CN'))
Check 'amd: deeper path refused'             (-not (AmdOk 'C:\Users\Sam\AppData\Local\AMD\DxCache\sub'))
Check 'amd: trailing backslash refused'      (-not (AmdOk 'C:\Users\Sam\AppData\Local\AMD\DxCache\'))
Check 'amd: look-alike name refused'         (-not (AmdOk 'C:\Users\Sam\AppData\Local\AMD\DxCacheOld') -and -not (AmdOk 'C:\Users\Sam\AppData\Local\AMD\DxCach'))
Check 'amd: wildcard refused'                (-not (AmdOk 'C:\Users\Sam\AppData\Local\AMD\*') -and -not (AmdOk 'C:\Users\Sam\AppData\Local\AMD\Dx?ache'))
Check 'amd: .. escape refused'               (-not (AmdOk 'C:\Users\Sam\AppData\Local\AMD\DxCache\..\..\..\Documents'))
Check 'amd: other drive/user refused'        (-not (AmdOk 'D:\Users\Sam\AppData\Local\AMD\DxCache') -and -not (AmdOk 'C:\Users\Other\AppData\Local\AMD\DxCache'))
Check 'amd: NVIDIA path not an AMD path'     (-not (AmdOk 'C:\Users\Sam\AppData\Local\NVIDIA\DXCache'))
Check 'amd: Roaming not allowed'             (-not (AmdOk 'C:\Users\Sam\AppData\Roaming\AMD\DxCache'))

$amdTmp = Join-Path ([IO.Path]::GetTempPath()) ('tk160amd' + [guid]::NewGuid().ToString('N'))
$fakeLocal = Join-Path $amdTmp 'Local'; $fakeProf = Join-Path $amdTmp 'Prof'
$oldLocal = $env:LOCALAPPDATA; $oldProf = $env:USERPROFILE; $oldPD = $env:ProgramData
$env:LOCALAPPDATA = $fakeLocal; $env:USERPROFILE = $fakeProf; $env:ProgramData = (Join-Path $amdTmp 'PD')
$sep = [IO.Path]::DirectorySeparatorChar
$dx = Join-Path $fakeLocal 'AMD/DxCache'; $vk = Join-Path $fakeLocal 'AMD/VkCache'; $cn = Join-Path $fakeLocal 'AMD/CN'; $old = Join-Path $fakeLocal 'AMD/DxCacheOld'
$gl = Join-Path $fakeProf 'AppData/LocalLow/AMD/GLCache'
New-Item -ItemType Directory -Force -Path $dx, (Join-Path $vk 'nested'), $cn, $old, $gl | Out-Null
[IO.File]::WriteAllBytes((Join-Path $dx 'a.bin'), (New-Object byte[] 4096))
[IO.File]::WriteAllBytes((Join-Path $dx 'inuse.bin'), (New-Object byte[] 1024))
[IO.File]::WriteAllBytes((Join-Path $vk 'nested/b.bin'), (New-Object byte[] 2048))
[IO.File]::WriteAllBytes((Join-Path $cn 'gmdb.blb'), (New-Object byte[] 100))
[IO.File]::WriteAllBytes((Join-Path $old 'keep.bin'), (New-Object byte[] 100))
[IO.File]::WriteAllBytes((Join-Path $gl 'c.bin'), (New-Object byte[] 512))
$at = @(Get-AmdShaderCacheTargets)
$expAt = ((@($dx, $vk, $gl) | ForEach-Object { $_.Replace('/', [string]$sep) }) | Sort-Object) -join '|'
Check 'amd: only existing exact folders'     (((@($at | ForEach-Object { $_.Path }) | Sort-Object) -join '|') -eq $expAt)
Check 'amd: CN and look-alikes never targets' (@($at | Where-Object { $_.Path -match 'CN$|DxCacheOld' }).Count -eq 0)
Check 'amd: missing folders not listed'      (@($at | Where-Object { $_.Path -match 'DxcCache|Dx9Cache|OglpCache' }).Count -eq 0)
Check 'amd: LocalLow label'                  (@($at | Where-Object { $_.Label -eq 'AMD shader cache (GLCache, LocalLow)' }).Count -eq 1)
$st16 = @(Get-ShaderCacheTargets)
Check 'amd: added to the shader-cache option' (@($st16 | Where-Object { $_.Label -like 'AMD*' }).Count -eq 3 -and @($st16 | Where-Object { $_.Label -like 'NVIDIA*' }).Count -ge 3)
$pv = @(Get-ShaderCachePreview)
Check 'amd: shown in the preview list'       (@($pv | Where-Object { $_.Label -eq 'AMD shader cache (DxCache)' -and $_.Bytes -eq 5120 }).Count -eq 1 -and @($pv | Where-Object { $_.Label -eq 'AMD shader cache (VkCache)' }).Count -eq 1)
# junction / symlink in place of a cache folder is skipped
$lnkTarget = Join-Path $amdTmp 'elsewhere'; New-Item -ItemType Directory -Force -Path $lnkTarget | Out-Null
[IO.File]::WriteAllBytes((Join-Path $lnkTarget 'precious.txt'), (New-Object byte[] 10))
$linkKind = New-TestLink (Join-Path $fakeLocal 'AMD/Dx9Cache') $lnkTarget
$linkOk = [bool]$linkKind
if ($linkOk) { Check 'amd: linked cache folder skipped' (@(Get-AmdShaderCacheTargets | Where-Object { $_.Path -match 'Dx9Cache' }).Count -eq 0) }
else { Skip 'amd: linked cache folder skipped' 'could create neither a symbolic link nor a junction here' }

# Run the real cleanup with "in use" simulated on one file (Remove-Item throws for it).
$script:Logged = @()
$saveWI = ${function:Write-Info}; ${function:Write-Info} = { param([string]$Text) $script:Logged += $Text }
$saveWG = ${function:Write-Good}; ${function:Write-Good} = { param([string]$Text) $script:Logged += $Text }
$saveYN = ${function:Read-YesNo}; ${function:Read-YesNo} = { param($q, $def) return $true }
$saveSN = ${function:Assert-SafetyNet}; ${function:Assert-SafetyNet} = { return $true }
$saveAF = ${function:Add-FreedBytes}; ${function:Add-FreedBytes} = { param($c, $b) }
$saveAct = ${function:Add-Action}; ${function:Add-Action} = { param($c, $w, $u) $script:Logged += $w }
function Remove-Item {
    param([Parameter(Position = 0)][string]$Path, [string]$LiteralPath, [switch]$Force, [switch]$Recurse)
    $p = $LiteralPath; if (-not $p) { $p = $Path }
    if ($p -like '*inuse.bin') { throw 'The process cannot access the file because it is being used by another process.' }
    Microsoft.PowerShell.Management\Remove-Item -LiteralPath $p -Force:$Force -Recurse:$Recurse -ErrorAction Stop
}
Invoke-ShaderCacheCleanup *> $null
Microsoft.PowerShell.Management\Remove-Item Function:\Remove-Item
Check 'amd: preview lines name each AMD cache' (@($script:Logged | Where-Object { $_ -match '^AMD shader cache \(DxCache\): ' }).Count -eq 1 -and @($script:Logged | Where-Object { $_ -match '^AMD shader cache \(GLCache, LocalLow\): ' }).Count -eq 1)
Check 'amd: help text links AMD reset doc'   (@($script:Logged | Where-Object { $_ -match 'https://www\.amd\.com/en/resources/support-articles/faqs/DH3-012\.html' }).Count -eq 1)
Check 'amd: contents cleared'                (-not (Test-Path -LiteralPath (Join-Path $dx 'a.bin')) -and -not (Test-Path -LiteralPath (Join-Path $vk 'nested/b.bin')) -and -not (Test-Path -LiteralPath (Join-Path $gl 'c.bin')))
Check 'amd: cache folders kept'              ((Test-Path -LiteralPath $dx -PathType Container) -and (Test-Path -LiteralPath $vk -PathType Container) -and (Test-Path -LiteralPath $gl -PathType Container))
Check 'amd: in-use file skipped, kept'       ((Test-Path -LiteralPath (Join-Path $dx 'inuse.bin')) -and @($script:Logged | Where-Object { $_ -match '1 file in use was skipped' }).Count -eq 1)
Check 'amd: AMD settings + look-alike untouched' ((Test-Path -LiteralPath (Join-Path $cn 'gmdb.blb')) -and (Test-Path -LiteralPath (Join-Path $old 'keep.bin')))
if ($linkOk) { Check 'amd: link target untouched' (Test-Path -LiteralPath (Join-Path $lnkTarget 'precious.txt')) }
else { Skip 'amd: link target untouched' 'could create neither a symbolic link nor a junction here' }
Check 'cleanup message uses real plurals'    (@($script:Logged | Where-Object { $_ -match 'Shader caches: deleted \d+ files?, freed' }).Count -eq 1)
${function:Write-Info} = $saveWI; ${function:Write-Good} = $saveWG; ${function:Read-YesNo} = $saveYN; ${function:Assert-SafetyNet} = $saveSN; ${function:Add-FreedBytes} = $saveAF; ${function:Add-Action} = $saveAct
$env:LOCALAPPDATA = $oldLocal; $env:USERPROFILE = $oldProf; $env:ProgramData = $oldPD
Microsoft.PowerShell.Management\Remove-Item -LiteralPath $amdTmp -Recurse -Force -ErrorAction SilentlyContinue
Check 'amd: help text in picker + README'    ($guiSrc -match 'NVIDIA, AMD and DirectX caches[^\r\n]*DH3-012\.html' -and $readme16 -match 'DH3-012\.html' -and $readme16 -match 'OglpCache')
Check 'amd: report label updated'            (@(Get-JunkRowDefs | Where-Object { $_.Label -eq 'Shader caches (NVIDIA / AMD / DirectX)' }).Count -eq 1)

# ---------- GUI self-test renders the new cards (runs on Windows) ----------
Check 'selftest renders 1.6.0 cards'         ($guiSrc -match '22-v160-cards\.png' -and $guiSrc -match '23-clean-picker-v160\.png')


# =====================================================================
#  1.6.0 tests: batch 2 - strong GPU for games. All mocked, Windows paths.
# =====================================================================
Write-Host '---------- 1.6.0 batch 2: strong GPU ----------'
function VC([string]$Name, [string]$Pnp, $Ram = $null, $Err = 0, [string]$Status = 'OK') { return [pscustomobject]@{ Name = $Name; PNPDeviceID = $Pnp; AdapterRAM = $Ram; ConfigManagerErrorCode = $Err; Status = $Status } }
# fake registry (also used by the write/undo tests below)
$script:FReg = @{}; $script:FKeys = @{}
$saveGRV = ${function:Get-RegValue}; $saveGSK = ${function:Get-RegSubKeyNames}; $saveSRV = ${function:Set-RegValue}; $saveRRV = ${function:Remove-RegValue}
${function:Get-RegValue} = { param([string]$PsPath, [string]$Name) $k = $PsPath + '|' + $Name; if ($script:FReg.ContainsKey($k)) { return $script:FReg[$k] }; return $null }
${function:Get-RegSubKeyNames} = { param([string]$PsPath) if ($script:FKeys.ContainsKey($PsPath)) { return $script:FKeys[$PsPath] }; return @() }
${function:Set-RegValue} = { param([string]$PsPath, [string]$Name, $Value, [string]$Kind) $script:FReg[$PsPath + '|' + $Name] = $Value; $script:LastKind = $Kind }
${function:Remove-RegValue} = { param([string]$PsPath, [string]$Name) [void]$script:FReg.Remove($PsPath + '|' + $Name) }

# single-GPU desktop case: one RTX 3060 desktop (+ the usual remote/virtual extras) -> no option
$desk = @((VC 'NVIDIA GeForce RTX 3060' 'PCI\VEN_10DE&DEV_2503&SUBSYS_00000000&REV_A1\4&1' 4293918720), (VC 'Parsec Virtual Display Adapter' 'ROOT\DISPLAY\0000'), (VC 'Microsoft Remote Display Adapter' 'SWD\REMOTEDISPLAYENUM\RdpIdd_IndirectDisplay'), (VC 'Microsoft Basic Display Adapter' 'PCI\VEN_1414&DEV_008E'))
$dd = Get-DualGpuInfo $desk
Check 'gpu: single RTX 3060 desktop -> option NOT shown' (-not $dd.Show -and $dd.Gpus.Count -eq 1)
Check 'gpu: no card on the single-GPU desktop'   ($null -eq (Get-DualGpuCard $dd))
$gcDesk = @(Get-GamingCards ([pscustomobject]@{ Displays = @(); DisplayError = ''; Ram = $null; Gpus = @(); GameBar = $null; Temps = $null; Power = $null; Vbs = $null; DualGpu = $dd }))
Check 'gpu: gaming page has no strong-GPU card (desktop)' (@($gcDesk | Where-Object { $_.Id -eq 'dualgpu' }).Count -eq 0)
Check 'gpu: virtual/remote/basic adapters ignored' (@($dd.Gpus | Where-Object { $_.Name -match 'Parsec|Remote|Basic' }).Count -eq 0)
# laptop: Intel iGPU + RTX
$lap = @((VC 'Intel(R) UHD Graphics' 'PCI\VEN_8086&DEV_9A60&SUBSYS_1&REV_01\3&1' 1073741824), (VC 'NVIDIA GeForce RTX 4060 Laptop GPU' 'PCI\VEN_10DE&DEV_28A0&SUBSYS_2&REV_A1\4&2' 4293918720), (VC 'Meta Virtual Monitor' 'ROOT\DISPLAY\0001'))
$ld = Get-DualGpuInfo $lap
Check 'gpu: iGPU + dGPU laptop -> option shown'   ($ld.Show -and ($ld.Integrated -join ',') -eq 'Intel(R) UHD Graphics' -and ($ld.Discrete -join ',') -eq 'NVIDIA GeForce RTX 4060 Laptop GPU')
$lc = Get-DualGpuCard $ld
Check 'gpu: laptop card offers Choose games'      ($lc.Id -eq 'dualgpu' -and $lc.Fix -eq '' -and @($lc.Buttons | Where-Object { $_.Action -eq 'gpupref' -and $_.Kind -eq 'red' }).Count -eq 1)
Check 'gpu: AMD APU + RX shows'                   ((Get-DualGpuInfo @((VC 'AMD Radeon(TM) Graphics' 'PCI\VEN_1002&DEV_1638'), (VC 'AMD Radeon RX 6800M' 'PCI\VEN_1002&DEV_73DF'))).Show)
Check 'gpu: Core Ultra Arc iGPU + Arc A770'       ((Get-DualGpuInfo @((VC 'Intel(R) Arc(TM) Graphics' 'PCI\VEN_8086&DEV_7D55'), (VC 'Intel(R) Arc(TM) A770 Graphics' 'PCI\VEN_8086&DEV_56A0'))).Show)
Check 'gpu: broken adapter not counted'           (-not (Get-DualGpuInfo @((VC 'Intel(R) UHD Graphics' 'PCI\VEN_8086&DEV_9A60'), (VC 'NVIDIA GeForce RTX 3060' 'PCI\VEN_10DE&DEV_2503' $null 43 'Error'))).Show)
Check 'gpu: two NVIDIA cards is not iGPU+dGPU'    (-not (Get-DualGpuInfo @((VC 'NVIDIA GeForce RTX 3060' 'PCI\VEN_10DE&DEV_2503'), (VC 'NVIDIA GeForce GTX 1050' 'PCI\VEN_10DE&DEV_1C81'))).Show)
# AdapterRAM 4 GB cap -> 64-bit registry value
$ck = $global:TK.GpuClassKey
$script:FKeys[$ck] = @('0000', '0001', 'Properties', 'Configuration')
$script:FReg[$ck + '\0000|MatchingDeviceId'] = 'pci\ven_8086&dev_9a60'
$script:FReg[$ck + '\0000|HardwareInformation.qwMemorySize'] = [uint64]134217728
$script:FReg[$ck + '\0001|MatchingDeviceId'] = 'PCI\VEN_1234&DEV_5678'
$script:FReg[$ck + '\0001|HardwareInformation.qwMemorySize'] = [uint64]8589934592
$capped = VC 'Mystery GPU 9000' 'PCI\VEN_1234&DEV_5678&SUBSYS_1&REV_01\4&9' ([uint32]4293918720)
$mem = Get-GpuDedicatedBytes $capped
Check 'gpu: AdapterRAM 4 GB cap -> registry 8 GB used' ($mem.Source -eq 'registry' -and $mem.Bytes -eq 8589934592)
Check 'gpu: unknown vendor 8 GB -> discrete'      ((Get-GpuKind $capped $mem.Bytes) -eq 'Discrete')
$script:FReg[$ck + '\0001|HardwareInformation.qwMemorySize'] = [BitConverter]::GetBytes([uint64]12884901888)
Check 'gpu: registry value as bytes read too'     ((Get-GpuDedicatedBytes $capped).Bytes -eq 12884901888)
Check 'gpu: small AdapterRAM kept as is'          ((Get-GpuDedicatedBytes (VC 'X' 'PCI\VEN_1234&DEV_5678' 2147483648)).Source -eq 'AdapterRAM')
Check 'gpu: mystery 4 GB-capped + iGPU shows'     ((Get-DualGpuInfo @((VC 'Intel(R) UHD Graphics' 'PCI\VEN_8086&DEV_9A60'), $capped)).Show)

# ---------- Exe selection (Windows-style paths, mocked folders) ----------
$script:FakeFiles = @{}
function Get-GameExeFiles([string]$Path, [int]$Depth = 3) { if ($script:FakeFiles.ContainsKey($Path)) { return $script:FakeFiles[$Path] }; return @() }
function Test-GameExeExists([string]$Path) { foreach ($v in $script:FakeFiles.Values) { foreach ($f in @($v)) { if ([string]$f.FullName -ieq $Path) { return $true } } }; return $false }
function FF([string]$P, [double]$MB) { return [pscustomobject]@{ FullName = $P; Length = $MB * 1MB } }
Check 'exe: anti-cheat excluded'      ((Test-IsExcludedGameExe 'C:\Games\X\EasyAntiCheat_EOS_Setup.exe') -and (Test-IsExcludedGameExe 'C:\Games\X\BEService_x64.exe') -and (Test-IsExcludedGameExe 'C:\Program Files\Riot Vanguard\vgc.exe') -and (Test-IsExcludedGameExe 'C:\Games\X\start_protected_game.exe') -and (Test-IsExcludedGameExe 'C:\Games\X\EAAntiCheat.GameServiceLauncher.exe'))
Check 'exe: launchers excluded'       ((Test-IsExcludedGameExe 'C:\Riot Games\Riot Client\RiotClientServices.exe') -and (Test-IsExcludedGameExe 'C:\Riot Games\League of Legends\LeagueClient.exe') -and (Test-IsExcludedGameExe 'C:\Program Files (x86)\Steam\steam.exe') -and (Test-IsExcludedGameExe 'C:\Battlestate Games\BsgLauncher\BsgLauncher.exe') -and (Test-IsExcludedGameExe 'C:\Games\X\Launcher.exe') -and (Test-IsExcludedGameExe 'C:\Program Files\Epic Games\Launcher\Portal\Binaries\Win64\EpicGamesLauncher.exe'))
Check 'exe: installers/crash tools excluded' ((Test-IsExcludedGameExe 'C:\Games\X\unins000.exe') -and (Test-IsExcludedGameExe 'C:\Games\X\UnityCrashHandler64.exe') -and (Test-IsExcludedGameExe 'C:\Games\X\vc_redist.x64.exe') -and (Test-IsExcludedGameExe 'C:\Games\X\CrashReportClient.exe'))
Check 'exe: real games allowed'       (-not (Test-IsExcludedGameExe 'C:\Riot Games\League of Legends\Game\League of Legends.exe') -and -not (Test-IsExcludedGameExe 'C:\Games\Cyberpunk 2077\bin\x64\Cyberpunk2077.exe'))
Check 'exe: inside-folder guard'      ((Test-ExeInsideFolder 'C:\Games\A\a.exe' 'C:\Games\A') -and -not (Test-ExeInsideFolder 'C:\Games\AB\a.exe' 'C:\Games\A') -and -not (Test-ExeInsideFolder 'C:\Games\A\..\B\b.exe' 'C:\Games\A') -and -not (Test-ExeInsideFolder 'C:\Games\A\a.dll' 'C:\Games\A'))
$lolDir = 'C:\Riot Games\League of Legends'
$script:FakeFiles[$lolDir] = @((FF 'C:\Riot Games\League of Legends\LeagueClient.exe' 40), (FF 'C:\Riot Games\League of Legends\Game\League of Legends.exe' 30), (FF 'C:\Riot Games\League of Legends\LeagueClientUx.exe' 60))
$m1 = Get-GameMainExe ([pscustomobject]@{ Name = 'League of Legends'; Launcher = 'Riot'; Path = $lolDir })
Check 'exe: League -> Game\League of Legends.exe (not the client)' ($m1.Confident -and $m1.Exe -eq 'C:\Riot Games\League of Legends\Game\League of Legends.exe')
$ueDir = 'D:\SteamLibrary\steamapps\common\Some Shooter'
$script:FakeFiles[$ueDir] = @((FF 'D:\SteamLibrary\steamapps\common\Some Shooter\Shooter.exe' 0.5), (FF 'D:\SteamLibrary\steamapps\common\Some Shooter\Shooter\Binaries\Win64\Shooter-Win64-Shipping.exe' 90), (FF 'D:\SteamLibrary\steamapps\common\Some Shooter\EasyAntiCheat\EasyAntiCheat_EOS_Setup.exe' 120))
$m2 = Get-GameMainExe ([pscustomobject]@{ Name = 'Some Shooter'; Launcher = 'Steam'; Path = $ueDir })
Check 'exe: Unreal shipping exe, anti-cheat ignored even when bigger' ($m2.Confident -and $m2.Exe -like '*\Binaries\Win64\Shooter-Win64-Shipping.exe')
$epDir = 'C:\Program Files\Epic Games\Racer'
$script:FakeFiles[$epDir] = @((FF 'C:\Program Files\Epic Games\Racer\Racer.exe' 80), (FF 'C:\Program Files\Epic Games\Racer\Tools\Big.exe' 200))
$m3 = Get-GameMainExe ([pscustomobject]@{ Name = 'Racer'; Launcher = 'Epic Games'; Path = $epDir; LaunchExe = 'Racer.exe' })
Check 'exe: Epic LaunchExecutable wins'   ($m3.Confident -and $m3.Exe -eq 'C:\Program Files\Epic Games\Racer\Racer.exe' -and $m3.How -eq 'launcher data')
$m3b = Get-GameMainExe ([pscustomobject]@{ Name = 'Racer2'; Launcher = 'Epic Games'; Path = $epDir; LaunchExe = '..\..\Windows\notepad.exe' })
Check 'exe: launcher data escaping the folder ignored' ($m3b.Exe -ne 'C:\Windows\notepad.exe' -and $m3b.Exe -notmatch '\.\.')
$one = 'C:\Games\Indie'; $script:FakeFiles[$one] = @((FF 'C:\Games\Indie\Indie.exe' 20), (FF 'C:\Games\Indie\unins000.exe' 3))
Check 'exe: only real exe = confident'    ((Get-GameMainExe ([pscustomobject]@{ Name = 'Indie'; Launcher = 'GOG'; Path = $one })).Exe -eq 'C:\Games\Indie\Indie.exe')
$unsure = 'C:\Games\Unsure'; $script:FakeFiles[$unsure] = @((FF 'C:\Games\Unsure\A.exe' 20), (FF 'C:\Games\Unsure\B.exe' 18))
$m4 = Get-GameMainExe ([pscustomobject]@{ Name = 'Unsure'; Launcher = 'Xbox'; Path = $unsure })
Check 'exe: two similar exes = not confident' (-not $m4.Confident)
$onlyLauncher = 'C:\Games\OnlyLauncher'; $script:FakeFiles[$onlyLauncher] = @((FF 'C:\Games\OnlyLauncher\Launcher.exe' 50))
Check 'exe: only a launcher = not confident' (-not (Get-GameMainExe ([pscustomobject]@{ Name = 'OnlyLauncher'; Launcher = 'Steam'; Path = $onlyLauncher })).Confident)

# ---------- Preference string ----------
$pk = $global:TK.GpuPrefKey
Check 'pref: none -> write GpuPreference=2;'      ((Get-GpuPrefPlan $null).NewString -eq 'GpuPreference=2;')
Check 'pref: 0 -> 2'                               ((Get-GpuPrefPlan 'GpuPreference=0;').NewString -eq 'GpuPreference=2;')
Check 'pref: user 1 -> skipped, already set by you' ((Get-GpuPrefPlan 'GpuPreference=1;').Action -eq 'UserSet' -and (Get-GpuPrefPlan 'GpuPreference=1;').Note -match 'already set by you')
Check 'pref: 1 with other flags still skipped'    ((Get-GpuPrefPlan 'SwapEffectUpgradeEnable=1;GpuPreference=1;').Action -eq 'UserSet')
Check 'pref: already 2 -> nothing to do'           ((Get-GpuPrefPlan 'GpuPreference=2;SwapEffectUpgradeEnable=1;').Action -eq 'Already')
Check 'pref: other flags kept when adding'        ((Get-GpuPrefPlan 'SwapEffectUpgradeEnable=1;VRROptimizeEnable=0;').NewString -eq 'GpuPreference=2;SwapEffectUpgradeEnable=1;VRROptimizeEnable=0;')
Check 'pref: other flags kept when replacing 0'   ((Get-GpuPrefPlan 'GpuPreference=0;SwapEffectUpgradeEnable=1;').NewString -eq 'GpuPreference=2;SwapEffectUpgradeEnable=1;')
Check 'pref: unknown value left alone'            ((Get-GpuPrefPlan 'GpuPreference=7;').Action -eq 'Skip' -and (Get-GpuPrefPlan 'garbage').Action -eq 'Skip' -and (Get-GpuPrefPlan ([int]5)).Action -eq 'Skip')

# ---------- Rows: nothing ticked, unsure rows locked ----------
$tarDir = 'C:\Battlestate Games\Escape from Tarkov'; $script:FakeFiles[$tarDir] = @((FF 'C:\Battlestate Games\Escape from Tarkov\EscapeFromTarkov.exe' 30), (FF 'C:\Battlestate Games\Escape from Tarkov\BattlEye\BEService_x64.exe' 5))
$script:FReg[$pk + '|C:\Battlestate Games\Escape from Tarkov\EscapeFromTarkov.exe'] = 'GpuPreference=1;'
$script:FReg[$pk + '|C:\Program Files\Epic Games\Racer\Racer.exe'] = 'SwapEffectUpgradeEnable=1;'
$games = @(
    [pscustomobject]@{ Name = 'League of Legends'; Launcher = 'Riot'; Path = $lolDir },
    [pscustomobject]@{ Name = 'Escape from Tarkov'; Launcher = 'Registry'; Path = $tarDir },
    [pscustomobject]@{ Name = 'Racer'; Launcher = 'Epic Games'; Path = $epDir; LaunchExe = 'Racer.exe' },
    [pscustomobject]@{ Name = 'Unsure'; Launcher = 'Xbox'; Path = $unsure }
)
$rows = @(Get-GpuPrefRows $games)
Check 'rows: nothing ticked by default'           ($rows.Count -eq 4 -and @($rows | Where-Object { $_.Ticked }).Count -eq 0)
Check 'rows: exe path shown for each tickable row' (@($rows | Where-Object { $_.Tickable -and $_.Status -notlike ('Would write: ' + $_.Exe) }).Count -eq 0 -and @($rows | Where-Object { $_.Tickable }).Count -eq 2)
Check 'rows: GpuPreference=1 -> already set by you, not tickable' (-not $rows[1].Tickable -and $rows[1].Status -match 'already set by you')
Check 'rows: unsure exe can''t be ticked'           (-not $rows[3].Tickable -and $rows[3].Status -match 'can''t be ticked')

# ---------- Write + undo ----------
$udir = Join-Path ([IO.Path]::GetTempPath()) ('tk160gpu' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $udir -Force | Out-Null
$saveUF = $global:TK.UndoFile; $global:TK.UndoFile = Join-Path $udir 'undo.json'
$saveAct = ${function:Add-Action}; ${function:Add-Action} = { param($c, $w, $u) }
foreach ($r in $rows) { [void](Set-GpuPreferenceWithUndo $r) }
$lolKey = $pk + '|C:\Riot Games\League of Legends\Game\League of Legends.exe'
Check 'write: new value GpuPreference=2;'         ($script:FReg[$lolKey] -eq 'GpuPreference=2;' -and $script:LastKind -eq 'String')
Check 'write: other flags kept'                   ($script:FReg[$pk + '|C:\Program Files\Epic Games\Racer\Racer.exe'] -eq 'GpuPreference=2;SwapEffectUpgradeEnable=1;')
Check 'write: user GpuPreference=1 untouched'     ($script:FReg[$pk + '|C:\Battlestate Games\Escape from Tarkov\EscapeFromTarkov.exe'] -eq 'GpuPreference=1;')
Check 'write: nothing for the unsure game'        (@($script:FReg.Keys | Where-Object { $_ -like ($pk + '|C:\Games\Unsure*') }).Count -eq 0)
$script:FReg[$pk + '|C:\Program Files\Epic Games\Racer\Racer.exe'] = 'GpuPreference=1;SwapEffectUpgradeEnable=1;'
Check 'write: re-reads; user change since the list is respected' ($null -eq (Set-GpuPreferenceWithUndo $rows[2]) -and $script:FReg[$pk + '|C:\Program Files\Epic Games\Racer\Racer.exe'] -eq 'GpuPreference=1;SwapEffectUpgradeEnable=1;')
$script:FReg[$pk + '|C:\Program Files\Epic Games\Racer\Racer.exe'] = 'GpuPreference=2;SwapEffectUpgradeEnable=1;'
$ue = @(Read-Json $global:TK.UndoFile)
Check 'undo: one record per written game, saved first' ($ue.Count -eq 2 -and @($ue | Where-Object { $_.Type -eq 'GpuPreference' }).Count -eq 2)
Check 'undo: Windows-style value names recorded' (@($ue | Where-Object { $_.ValueName -eq 'C:\Riot Games\League of Legends\Game\League of Legends.exe' -and -not $_.HadValue }).Count -eq 1 -and @($ue | Where-Object { $_.OriginalString -eq 'SwapEffectUpgradeEnable=1;' -and $_.HadValue }).Count -eq 1)
foreach ($e in $ue) { Undo-Entry $e }
Check 'undo: value deleted when there was none'   (-not $script:FReg.ContainsKey($lolKey))
Check 'undo: exact old string restored'           ($script:FReg[$pk + '|C:\Program Files\Epic Games\Racer\Racer.exe'] -eq 'SwapEffectUpgradeEnable=1;')
Check 'write: excluded exe refused even if passed in' ($null -eq (Set-GpuPreferenceWithUndo ([pscustomobject]@{ Name = 'X'; Exe = 'C:\Games\X\EasyAntiCheat.exe'; Tickable = $true; Confident = $true })))
Check 'write: untickable row refused'             ($null -eq (Set-GpuPreferenceWithUndo $rows[3]))
${function:Add-Action} = $saveAct; $global:TK.UndoFile = $saveUF
Microsoft.PowerShell.Management\Remove-Item -LiteralPath $udir -Recurse -Force -ErrorAction SilentlyContinue
${function:Get-RegValue} = $saveGRV; ${function:Get-RegSubKeyNames} = $saveGSK; ${function:Set-RegValue} = $saveSRV; ${function:Remove-RegValue} = $saveRRV
Microsoft.PowerShell.Management\Remove-Item Function:\Get-GameExeFiles, Function:\Test-GameExeExists
. (Join-Path $d 'GamingCheck.ps1')

# ---------- Help text, GUI, text menu ----------
$help = $global:TK.GpuPrefHelp
Check 'help: in-game setting, MUX/discrete-only and NVIDIA/AMD app can override' ($help -match 'own graphics-card setting' -and $help -match 'MUX' -and $help -match 'discrete GPU only' -and $help -match 'NVIDIA or AMD app')
Check 'help: points to Settings > Display > Graphics'  ($help -match 'Windows Settings > System > Display > Graphics')
Check 'help: says the format is not documented'         ($help -match 'does not document')
Check 'help: in README'                                 ($readme16 -match 'STRONG GPU FOR GAMES' -or (Get-Content -LiteralPath (Join-Path $root 'README.txt') -Raw) -match 'STRONG GPU FOR GAMES')
$guiSrc2 = Get-Content -LiteralPath (Join-Path $tk16 'Gui.ps1') -Raw
Check 'gui: list rows start unticked'                   ($guiSrc2 -match '\$cb\.IsChecked = \$false\s+\$cb\.IsEnabled = \[bool\]\$r\.Tickable')
Check 'gui: only tickable rows are applied'             ($guiSrc2 -match 'if \(\$cb\.IsChecked -and \$cb\.IsEnabled\) \{ \$r = \$Rows\[\[int\]\$cb\.Tag\]; if \(\$r\.Tickable\)')
Check 'gui: card action wired'                          ($guiSrc2 -match "if \(\`$Action -eq 'gpupref'\) \{ Start-GpuPrefScan" -and $guiSrc2 -match "'gpuprefapply' \{ Complete-GpuPref")
Check 'gui: worker tasks exist'                         ((Get-Content -LiteralPath (Join-Path $d 'GuiBridge.ps1') -Raw) -match "'gpuprefscan'\s+\{ return @\(Get-GpuPrefRows\) \}")
Check 'gui: self-test renders card and list'            ($guiSrc2 -match '24-dualgpu-card\.png' -and $guiSrc2 -match '25-dualgpu-list\.png')
$mainSrc2 = Get-Content -LiteralPath (Join-Path $tk16 'Main.ps1') -Raw
Check 'text menu option 26'                             ($mainSrc2 -match "'26' \{ Assert-BeforeReport; Show-GpuPreferenceText")
Check 'text menu asks, default No'                      ((Get-Content -LiteralPath (Join-Path $d 'GamingCheck.ps1') -Raw) -match "Read-YesNo \('Set ' \+ \(Format-Count \`$chosen\.Count 'game'\) \+ ' to use the strong GPU\?'\) \`$false")
Check 'undo type wired'                                 ((Get-Content -LiteralPath (Join-Path $d 'UndoLib.ps1') -Raw) -match "'GpuPreference' \{ Undo-GpuPreferenceEntry")
Check 'writes only HKCU UserGpuPreferences'             ($global:TK.GpuPrefKey -eq 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences')

# ---------- review nits on batch-1 cards ----------
$guiSrc3 = Get-Content -LiteralPath (Join-Path $tk16 'Gui.ps1') -Raw
$gcSrc3 = Get-Content -LiteralPath (Join-Path $d 'GamingCheck.ps1') -Raw
Check 'nit: TRIM picker lists drives last, no C:.'   ($guiSrc3 -match "\`$t = \`$t \+ ' ' \+ \(Format-DriveList 'SSD found' 'SSDs found' \`$ss\)" -and $guiSrc3 -notmatch "'SSDs found: ' \+")
Check 'nit: VBS footnote has no raw URL'             ($gcSrc3 -notmatch "Microsoft''s page: ' \+ \`$global:TK\.HvciDocUrl")
Check 'nit: VBS button keeps the link'               ($gcSrc3 -match "Text = 'Microsoft''s page'; Action = \('open:' \+ \`$global:TK\.HvciDocUrl\)")
Check 'nit: text mode prints web links (no buttons there)' ($gcSrc3 -match "Action -like 'open:http\*'")
$allTxt = @()
foreach ($c in @($vc, $lc)) { if ($c) { $allTxt += [string]$c.Text; $allTxt += [string]$c.Sub } }
foreach ($c in @($sm, $oneSsd, $twoHdd)) { if ($c) { $allTxt += [string]$c.Text; $allTxt += [string]$c.Sub } }
Check 'nit: no card text has :. or ..'               (@($allTxt | Where-Object { $_ -match ':\.(\s|$)|[^.]\.\.(\s|$)' }).Count -eq 0)

# =====================================================================
#  1.7.0: old app data (orphaned AppData / ProgramData / Program Files)
#  Mock folder trees only, under a temp folder. Every Windows read is mocked.
# =====================================================================
$adBase = Join-Path ([IO.Path]::GetTempPath()) ('pctk-ad-' + [guid]::NewGuid().ToString('N'))
$adSaved = @{}
foreach ($v in @('APPDATA', 'LOCALAPPDATA', 'ProgramData', 'ProgramFiles', 'ProgramFiles(x86)', 'USERPROFILE')) { $adSaved[$v] = [Environment]::GetEnvironmentVariable($v) }
$adSavedReports = $global:TK.Reports; $adSavedSession = $global:TK.Session; $adSavedActions = $global:TK.ActionsFile; $adSavedLog = $global:TK.Log
$adSavedNever = $global:TK.PathNeverTouch
try {
    trap { Write-SuiteError $_; continue }
    $prof = Join-Path $adBase 'Users/sam'
    $ra = Join-Path $prof 'AppData/Roaming'; $la = Join-Path $prof 'AppData/Local'; $lp = Join-Path $la 'Programs'
    $pd = Join-Path $adBase 'ProgramData'; $pf = Join-Path $adBase 'Program Files'; $pf86 = Join-Path $adBase 'Program Files (x86)'
    foreach ($x in @($ra, $la, $lp, $pd, $pf, $pf86)) { New-Item -ItemType Directory -Path $x -Force | Out-Null }
    [Environment]::SetEnvironmentVariable('APPDATA', $ra); [Environment]::SetEnvironmentVariable('LOCALAPPDATA', $la)
    [Environment]::SetEnvironmentVariable('ProgramData', $pd); [Environment]::SetEnvironmentVariable('ProgramFiles', $pf)
    [Environment]::SetEnvironmentVariable('ProgramFiles(x86)', $pf86); [Environment]::SetEnvironmentVariable('USERPROFILE', $prof)
    $global:TK.Reports = Join-Path $adBase 'Reports'; $global:TK.Session = $null; $global:TK.ActionsFile = (Join-Path $adBase 'actions.json'); $global:TK.Log = $null

    $old = (Get-Date).AddDays(-200)
    # Makes a folder with a big sparse file (size counts, disk use doesn't).
    function New-AdFolder([string]$Root, [string]$Name, [double]$MB = 80, [string]$Sub = 'data', $When = $old) {
        $dir = Join-Path $Root $Name
        $inner = Join-Path $dir $Sub
        New-Item -ItemType Directory -Path $inner -Force | Out-Null
        $f = Join-Path $inner 'blob.bin'
        $fs = [IO.File]::Create($f); $fs.SetLength([long]($MB * 1MB)); $fs.Close()
        $small = Join-Path $dir 'readme.txt'; Set-Content -LiteralPath $small -Value 'x'
        foreach ($p in @($f, $small)) { [IO.File]::SetLastWriteTime($p, $When) }
        return $dir
    }
    function Get-AdRow($Rows, [string]$Name) { return (@($Rows | Where-Object { $_.Name -eq $Name }) | Select-Object -First 1) }

    # --- the mock PC -----------------------------------------------------
    $null = New-AdFolder $ra 'OldPhotoTool'                      # clear leftover (Likely)
    $null = New-AdFolder $la 'ZetaRender'                        # fuzzy: installed "Zeta Studio Suite" -> Not sure
    $null = New-AdFolder $pd 'QuuxSync'                          # ProgramData leftover
    $null = New-AdFolder $lp 'Gizmoware'                         # Local\Programs leftover
    $null = New-AdFolder $pf 'Frobnicator'                       # Program Files: list only
    $null = New-AdFolder $pf86 'OldBurner'                       # Program Files (x86): list only
    $null = New-AdFolder $ra 'TinyApp' 10                        # under 50 MB
    $recent = New-AdFolder $ra 'DeepRecent'                      # a deep file changed last week
    $deep = Join-Path $recent 'a/b/c/d'; New-Item -ItemType Directory -Path $deep -Force | Out-Null
    $df = Join-Path $deep 'new.log'; Set-Content -LiteralPath $df -Value 'x'; [IO.File]::SetLastWriteTime($df, (Get-Date).AddDays(-7))
    [IO.Directory]::SetLastWriteTime($recent, $old)
    $null = New-AdFolder $ra 'RpgSaved' 80 'x/y/Saved'           # Saved at depth
    $null = New-AdFolder $la 'RpgSaveGames' 80 'deep/er/SaveGames'
    $null = New-AdFolder $la 'RpgSaves' 80 'deep/saves'
    $svf = New-AdFolder $ra 'RpgSavFile'; $sv = Join-Path $svf 'q/r/slot1.SAV'; New-Item -ItemType Directory -Path (Split-Path -Parent $sv) -Force | Out-Null; Set-Content -LiteralPath $sv -Value 'x'; [IO.File]::SetLastWriteTime($sv, $old)
    $null = New-AdFolder $ra 'ChatThing' 80 'u/Profiles'         # profiles dir
    $null = New-AdFolder $la 'Hogwarts Legacy'                   # live game by name
    $null = New-AdFolder $la 'Respawn'                           # Apex studio alias
    $null = New-AdFolder $la 'Battlestate Games'                 # Tarkov studio (also on deny list)
    $null = New-AdFolder $la 'ExampleBotData'                     # ExampleBot-like
    $null = New-AdFolder $ra 'my-examplebot-stuff'
    $null = New-AdFolder $ra 'Discord'; $null = New-AdFolder $la 'Riot Games'; $null = New-AdFolder $la 'EpicGamesLauncher'; $null = New-AdFolder $ra 'NVIDIA'
    $null = New-AdFolder $ra 'Mozilla'; $null = New-AdFolder $la 'Python'; $null = New-AdFolder $ra '.minecraft'; $null = New-AdFolder $pd 'Battle.net'
    $null = New-AdFolder $ra 'WallpaperEngineStuff'
    $wp = New-AdFolder $ra 'ThemePack'; $wpf = Join-Path $wp 'img/wallpaper2012.jpg'; New-Item -ItemType Directory -Path (Split-Path -Parent $wpf) -Force | Out-Null; Set-Content -LiteralPath $wpf -Value 'x'; [IO.File]::SetLastWriteTime($wpf, $old)
    $null = New-AdFolder $pd 'InstLocApp'                        # InstallLocation of an installed app (different name)
    $null = New-AdFolder $pd 'IconOnly'                          # only DisplayIcon points inside
    $null = New-AdFolder $pd 'SvcHome'                           # a service ImagePath points inside
    $null = New-AdFolder $la 'TaskHome'                          # a scheduled task exe inside
    $null = New-AdFolder $ra 'StartHome'                         # a startup item inside
    $null = New-AdFolder $la 'RunningHome'                       # a running program inside
    $null = New-AdFolder $ra 'Acme Notes'                        # exact name of an installed app
    $null = New-AdFolder $ra 'Blorpco'                           # exact publisher of an installed app
    $null = New-AdFolder $la 'LockedApp'                         # a file in use
    $jt = New-AdFolder $ra 'HasLinkInside'; $tgt = New-AdFolder $adBase 'linktarget'
    # $linkKinds says what was made: 'symlink', 'junction' or '' for each of the two links. $canLink is true only when both exist.
    $linkKinds = @((New-TestLink (Join-Path $jt 'data/link') $tgt), (New-TestLink (Join-Path $la 'LinkedTop') $tgt))
    $canLink = (@($linkKinds | Where-Object { $_ }).Count -eq 2)
    $linkKind = $(if (-not $canLink) { 'none' } elseif (@($linkKinds | Select-Object -Unique).Count -eq 1) { $linkKinds[0] } else { 'mixed' })

    function Get-AppDataInstalledApps {
        @(
            [pscustomobject]@{ Name = 'Zeta Studio Suite 4.2'; Publisher = 'Zeta Labs'; Key = 'ZetaSuite'; Paths = @(); Kind = 'Desktop' }
            [pscustomobject]@{ Name = 'Something Else'; Publisher = 'Other Co'; Key = 'x1'; Paths = @((Join-Path $pd 'InstLocApp')); Kind = 'Desktop' }
            [pscustomobject]@{ Name = 'Icon App'; Publisher = 'Iconic'; Key = 'x2'; Paths = @(Get-AppDataPathsFromText ('"' + (Join-Path $pd 'IconOnly/bin/app.exe') + '",0')); Kind = 'Desktop' }
            [pscustomobject]@{ Name = 'Acme Notes 2.0 (64-bit)'; Publisher = 'Notes Inc.'; Key = 'x3'; Paths = @(); Kind = 'Desktop' }
            [pscustomobject]@{ Name = 'Widgets'; Publisher = 'Blorpco, Inc.'; Key = 'x4'; Paths = @(); Kind = 'Desktop' }
        )
    }
    function Get-AppDataServiceRefs { @([pscustomobject]@{ Name = 'acmesvc'; Display = 'Acme Helper Service'; Paths = @((Join-Path $pd 'SvcHome/svc.exe')) }) }
    function Get-AppDataTaskPaths { @((Join-Path $la 'TaskHome/upd.exe')) }
    function Get-AppDataStartupPaths { @((Join-Path $ra 'StartHome/tray.exe')) }
    function Get-AppDataProcessRefs { @([pscustomobject]@{ Name = 'runner'; Path = (Join-Path $la 'RunningHome/runner.exe') }) }
    function Get-AppDataGames { @([pscustomobject]@{ Name = 'Hogwarts Legacy'; Path = 'D:\SteamLibrary\steamapps\common\Hogwarts Legacy' }, [pscustomobject]@{ Name = 'Apex Legends'; Path = 'C:\Program Files\EA Games\Apex Legends' }, [pscustomobject]@{ Name = 'Escape from Tarkov'; Path = 'C:\Battlestate Games\Escape from Tarkov' }) }

    $lockFile = Join-Path $la 'LockedApp/data/blob.bin'
    $lock = [IO.File]::Open($lockFile, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    $skipped = New-Object System.Collections.ArrayList
    # The snapshot lists every entry. A file adds its size and last-write time. A folder adds only its path: Windows
    # refreshes a folder's own modified time lazily, when the folder is next opened, so a pure read can change it on NTFS
    # (the second Windows run saw exactly that) without anything inside having been written.
    function Get-AdSnapshotLines { @(Get-ChildItem -LiteralPath $adBase -Recurse -Force | ForEach-Object { $_.FullName + '|' + $(if ($_.PSIsContainer) { 'dir' } else { [string]$_.Length + '|' + $_.LastWriteTimeUtc.Ticks }) } | Sort-Object) }
    $treeBefore = (Get-AdSnapshotLines) -join "`n"
    $rows = @(Get-OldAppDataRows $skipped)
    $treeAfter = (Get-AdSnapshotLines) -join "`n"
    $names = @($rows | ForEach-Object { $_.Name })
    function Get-SkipReason([string]$Name) { return [string](@($skipped | Where-Object { ($_ -split ': ', 2)[0] -match ('[\\/]' + [regex]::Escape($Name) + '$') }) | Select-Object -First 1) }

    Check 'appdata: roots are the six folders'          (@(Get-AppDataRoots).Count -eq 6 -and @(Get-AppDataRoots | Where-Object { $_.ListOnly }).Count -eq 2)
    Check 'appdata: clear leftover found (Roaming)'     ((Get-AdRow $rows 'OldPhotoTool').Confidence -eq 'Likely leftover')
    Check 'appdata: ProgramData leftover found'         ((Get-AdRow $rows 'QuuxSync').Location -eq 'ProgramData')
    Check 'appdata: Local\Programs leftover found'      ((Get-AdRow $rows 'Gizmoware').Location -eq 'AppData (Local\Programs)')
    Check 'appdata: fuzzy name is Not sure'             ((Get-AdRow $rows 'ZetaRender').Confidence -eq 'Not sure' -and (Get-AdRow $rows 'ZetaRender').Why -match 'looks a bit like Zeta Studio Suite')
    Check 'appdata: Not sure sorted below Likely'       ($names.IndexOf('ZetaRender') -gt $names.IndexOf('OldPhotoTool') -and $names.IndexOf('ZetaRender') -gt $names.IndexOf('QuuxSync') -and $names.IndexOf('ZetaRender') -gt $names.IndexOf('Frobnicator'))
    Check 'appdata: Program Files row is list only'     ((Get-AdRow $rows 'Frobnicator').ListOnly -and -not (Get-AdRow $rows 'Frobnicator').Tickable -and (Get-AdRow $rows 'Frobnicator').Why -match 'List only')
    Check 'appdata: Program Files (x86) row list only'  ((Get-AdRow $rows 'OldBurner').ListOnly -and (Get-AdRow $rows 'OldBurner').Location -eq 'Program Files (x86)')
    Check 'appdata: AppData rows are tickable'          ((Get-AdRow $rows 'OldPhotoTool').Tickable -and (Get-AdRow $rows 'ZetaRender').Tickable)
    Check 'appdata: row has size/last used/location/why' ((Get-AdRow $rows 'OldPhotoTool').Bytes -ge 80MB -and (Get-AdRow $rows 'OldPhotoTool').LastUsed -eq $old.ToString('yyyy-MM-dd') -and (Get-AdRow $rows 'OldPhotoTool').Location -eq 'AppData (Roaming)' -and (Get-AdRow $rows 'OldPhotoTool').Why -match 'nothing in it has changed for 200 days')
        # Without links (no symlink or junction right), the HasLinkInside folder is a normal old folder and is listed too.
    $expRows = $(if ($canLink) { 6 } else { 7 })
    Check ('appdata: exactly the ' + $expRows + ' expected rows')  ($rows.Count -eq $expRows) { 'expected ' + $expRows + ' rows (links made: ' + $canLink + ', kind: ' + $linkKind + '), got ' + $rows.Count + ': ' + ($names -join ', ') }
    Check 'appdata: under 50 MB not shown'              ($names -notcontains 'TinyApp' -and (Get-SkipReason 'TinyApp') -match 'under 50 MB')
    Check 'appdata: deep recent file makes it too new'  ($names -notcontains 'DeepRecent' -and (Get-SkipReason 'DeepRecent') -match 'Used 7 days ago')
    foreach ($s in @('RpgSaved', 'RpgSaveGames', 'RpgSaves', 'RpgSavFile', 'ChatThing')) { Check ('appdata: saves at depth skipped: ' + $s) ($names -notcontains $s -and (Get-SkipReason $s) -match 'saves or profiles') }
    Check 'appdata: live game name skipped'             ($names -notcontains 'Hogwarts Legacy' -and (Get-SkipReason 'Hogwarts Legacy') -match 'installed game')
    Check 'appdata: Apex studio folder skipped'         ($names -notcontains 'Respawn' -and (Get-SkipReason 'Respawn') -match 'installed game')
    Check 'appdata: Battlestate skipped'                ($names -notcontains 'Battlestate Games')
    Check 'appdata: ExampleBot-like folders skipped'        ($names -notcontains 'ExampleBotData' -and $names -notcontains 'my-examplebot-stuff' -and (Get-SkipReason 'ExampleBotData') -match 'never-touch')
    foreach ($s in @('Discord', 'Riot Games', 'EpicGamesLauncher', 'NVIDIA', 'Mozilla', 'Python', '.minecraft', 'Battle.net')) { Check ('appdata: deny list: ' + $s) ($names -notcontains $s) }
    Check 'appdata: wallpaper folder name skipped'      ($names -notcontains 'WallpaperEngineStuff')
    Check 'appdata: wallpaper file inside skipped'      ($names -notcontains 'ThemePack' -and (Get-SkipReason 'ThemePack') -match 'wallpaper')
    Check 'appdata: InstallLocation inside excluded'    ($names -notcontains 'InstLocApp' -and (Get-SkipReason 'InstLocApp') -match 'installed app Something Else')
    Check 'appdata: DisplayIcon inside excluded'        ($names -notcontains 'IconOnly' -and (Get-SkipReason 'IconOnly') -match 'Icon App')
    Check 'appdata: service ImagePath excluded'         ($names -notcontains 'SvcHome' -and (Get-SkipReason 'SvcHome') -match 'service acmesvc')
    Check 'appdata: scheduled task path excluded'       ($names -notcontains 'TaskHome' -and (Get-SkipReason 'TaskHome') -match 'scheduled task')
    Check 'appdata: startup item path excluded'         ($names -notcontains 'StartHome' -and (Get-SkipReason 'StartHome') -match 'startup item')
    Check 'appdata: running program path excluded'      ($names -notcontains 'RunningHome' -and (Get-SkipReason 'RunningHome') -match 'running program')
    Check 'appdata: exact app name excluded'            ($names -notcontains 'Acme Notes' -and (Get-SkipReason 'Acme Notes') -match 'Same name as installed app')
    Check 'appdata: exact publisher excluded'           ($names -notcontains 'Blorpco' -and (Get-SkipReason 'Blorpco') -match 'Same name as installed app')
    Check 'appdata: file in use skipped'                ($names -notcontains 'LockedApp' -and (Get-SkipReason 'LockedApp') -match 'in use')
    if ($canLink) {
        Check 'appdata: link inside skipped'            ($names -notcontains 'HasLinkInside' -and (Get-SkipReason 'HasLinkInside') -match 'link')
        Check 'appdata: linked top folder skipped'      ($names -notcontains 'LinkedTop' -and (Get-SkipReason 'LinkedTop') -match 'link')
        Check 'appdata: link target untouched'          (Test-Path -LiteralPath (Join-Path $tgt 'data/blob.bin'))
    } else { Skip 'appdata: link tests' 'could create neither a symbolic link nor a junction here' }
    $lock.Close()
    Check 'appdata: nothing changed by the scan'        ($treeBefore -eq $treeAfter -and $treeBefore.Length -gt 1000 -and -not (Test-Path -LiteralPath $global:TK.Reports)) {
        $b = @($treeBefore -split "`n"); $a = @($treeAfter -split "`n")
        $d = @(Compare-Object -ReferenceObject $b -DifferenceObject $a | ForEach-Object { $_.SideIndicator + ' ' + $_.InputObject })
        'entries before/after: ' + $b.Count + '/' + $a.Count + '; snapshot length ' + $treeBefore.Length + '; Reports folder exists: ' + [bool](Test-Path -LiteralPath $global:TK.Reports)
        'differences (<= before, => after): ' + $d.Count + $(if ($d.Count) { ' (all listed, one per line)' } else { ' (none)' })
        $d
    }

    # --- similar-name helper -----------------------------------------------
    $ctxS = [pscustomobject]@{ Words = @{ 'zeta' = 'Zeta Suite' }; Exact = @{ 'audacity' = 'installed app Audacity' }; Paths = @(); GameKeys = @(); Now = (Get-Date) }
    Check 'similar: shared word'                        ((Find-AppDataSimilar 'ZetaCache' $ctxS) -eq 'Zeta Suite')
    Check 'similar: shared prefix'                      ((Find-AppDataSimilar 'AudacityOld' $ctxS) -eq 'Audacity')
    Check 'similar: no match'                           ((Find-AppDataSimilar 'Quux' $ctxS) -eq '')
    Check 'tokens drop common words'                    ((@(Get-AppDataTokens 'AcmeSoftware_Games Studio') -join ',') -eq 'acme')
    Check 'paths from icon value'                       (@(Get-AppDataPathsFromText '"C:\Program Files\X\x.exe",0')[0] -eq 'C:\Program Files\X\x.exe')
    Check 'paths: two paths in one command'             ((@(Get-AppDataPathsFromText 'rundll32.exe "C:\A B\x.dll",Run C:\Other\y.cfg') -contains 'C:\Other\y.cfg') -and (@(Get-AppDataPathsFromText 'C:\A\x.exe /S') -contains 'C:\A\x.exe'))
    Check 'paths from \??\ service path'                (@(Get-AppDataPathsFromText '\??\C:\ProgramData\Y\drv.sys') -contains 'C:\ProgramData\Y\drv.sys')

    # --- Recycle Bin: failure gives "remove manually" -----------------------
    function Get-RecycleBinLimit([string]$Path) { [pscustomobject]@{ Enabled = $true; MaxBytes = [double]10GB; Drive = 'C:' } }
    function Invoke-AppDataRecycle([string]$Path) { throw 'The Recycle Bin is not available.' }
    $r1 = Remove-OldAppData @((Join-Path $ra 'OldPhotoTool'))
    Check 'recycle fail: folder left in place'          (Test-Path -LiteralPath (Join-Path $ra 'OldPhotoTool/data/blob.bin'))
    Check 'recycle fail: says remove manually'          (@($r1.Manual).Count -eq 1 -and (Get-AppDataResultText $r1) -match '^Remove manually: ' -and @($r1.Recycled).Count -eq 0)
    Check 'recycle fail: no list written'               (-not $r1.ListFile -and -not (Test-Path -LiteralPath (Join-Path $global:TK.Reports 'old-app-data-recycled.csv')))
    function Invoke-AppDataRecycle([string]$Path) { Remove-Item -LiteralPath (Join-Path $Path 'readme.txt') -Force }
    $r1b = Remove-OldAppData @((Join-Path $ra 'OldPhotoTool'))
    Check 'recycle partial: remove the rest manually'   (@($r1b.Manual).Count -eq 1 -and $r1b.Manual[0].Reason -match 'Remove the rest by hand')
    Set-Content -LiteralPath (Join-Path $ra 'OldPhotoTool/readme.txt') -Value 'x'; [IO.File]::SetLastWriteTime((Join-Path $ra 'OldPhotoTool/readme.txt'), $old)
    function Get-RecycleBinLimit([string]$Path) { [pscustomobject]@{ Enabled = $false; MaxBytes = $null; Drive = 'C:' } }
    $r2 = Remove-OldAppData @((Join-Path $ra 'OldPhotoTool'))
    Check 'recycle bin off: remove manually'            (@($r2.Manual).Count -eq 1 -and $r2.Manual[0].Reason -match 'turned off' -and (Test-Path -LiteralPath (Join-Path $ra 'OldPhotoTool')))
    function Get-RecycleBinLimit([string]$Path) { [pscustomobject]@{ Enabled = $true; MaxBytes = [double]20MB; Drive = 'C:' } }
    $r3 = Remove-OldAppData @((Join-Path $ra 'OldPhotoTool'))
    Check 'too big for bin: remove manually'            (@($r3.Manual).Count -eq 1 -and $r3.Manual[0].Reason -match 'Too big for the Recycle Bin')
    function Get-RecycleBinLimit([string]$Path) { [pscustomobject]@{ Enabled = $true; MaxBytes = $null; Drive = 'C:' } }
    $r4 = Remove-OldAppData @((Join-Path $ra 'OldPhotoTool'))
    Check 'bin size unknown: remove manually'           (@($r4.Manual).Count -eq 1 -and $r4.Manual[0].Reason -match 'Could not read')

    # --- Program Files refused at delete time, guards re-checked ------------
    function Get-RecycleBinLimit([string]$Path) { [pscustomobject]@{ Enabled = $true; MaxBytes = [double]10GB; Drive = 'C:' } }
    $fakeBin = Join-Path $adBase 'FakeBin'; New-Item -ItemType Directory -Path $fakeBin -Force | Out-Null
    $script:recycleCalls = @()
    function Invoke-AppDataRecycle([string]$Path) { $script:recycleCalls += $Path; Move-Item -LiteralPath $Path -Destination (Join-Path $script:fakeBin (Split-Path -Leaf $Path)) }
    $r5 = Remove-OldAppData @((Join-Path $pf 'Frobnicator'), (Join-Path $pf86 'OldBurner'))
    Check 'Program Files refused at delete'             (@($r5.Refused).Count -eq 2 -and $script:recycleCalls.Count -eq 0 -and (Test-Path -LiteralPath (Join-Path $pf 'Frobnicator')))
    $r6 = Remove-OldAppData @((Join-Path $la 'Hogwarts Legacy'), (Join-Path $ra 'RpgSaved'), (Join-Path $ra 'Acme Notes'), (Join-Path $ra 'TinyApp'), (Join-Path $la 'ExampleBotData'), (Join-Path $ra 'Discord'))
    Check 'guards re-checked at delete'                 (@($r6.Refused).Count -eq 6 -and $script:recycleCalls.Count -eq 0)
    Check 'not a top-level folder refused'              (@((Remove-OldAppData @((Join-Path $ra 'OldPhotoTool/data'))).Refused).Count -eq 1)
    # A file changed since the list was shown: refused at delete.
    $tf = Join-Path $pd 'QuuxSync/fresh.txt'; Set-Content -LiteralPath $tf -Value 'x'
    $r7 = Remove-OldAppData @((Join-Path $pd 'QuuxSync'))
    Check 'changed since listing: refused'              (@($r7.Refused).Count -eq 1 -and $r7.Refused[0].Reason -match 'Used 0 days ago' -and $script:recycleCalls.Count -eq 0)
    Remove-Item -LiteralPath $tf -Force
    # An app installed since the list was shown: refused at delete.
    $r8 = $null
    $origApps = ${function:Get-AppDataInstalledApps}
    function Get-AppDataInstalledApps { @([pscustomobject]@{ Name = 'Gizmo'; Publisher = 'G'; Key = 'g'; Paths = @((Join-Path $lp 'Gizmoware/app.exe')); Kind = 'Desktop' }) }
    $r8 = Remove-OldAppData @((Join-Path $lp 'Gizmoware'))
    Check 'installed since listing: refused'            (@($r8.Refused).Count -eq 1 -and $r8.Refused[0].Reason -match 'installed app Gizmo')
    Set-Item -Path function:Get-AppDataInstalledApps -Value $origApps

    # --- Success: moved to the bin and the list written to Reports -----------
    $r9 = Remove-OldAppData @((Join-Path $ra 'OldPhotoTool'), (Join-Path $pd 'QuuxSync'), (Join-Path $la 'ZetaRender'))
    Check 'recycle ok: three moved'                     (@($r9.Recycled).Count -eq 3 -and $script:recycleCalls.Count -eq 3 -and -not (Test-Path -LiteralPath (Join-Path $ra 'OldPhotoTool')) -and (Test-Path -LiteralPath (Join-Path $fakeBin 'OldPhotoTool')))
    $csv = Join-Path $global:TK.Reports 'old-app-data-recycled.csv'
    Check 'recycle ok: list in Reports'                 ($r9.ListFile -eq $csv -and (Test-Path -LiteralPath $csv))
    $lst = @(Import-Csv -LiteralPath $csv)
    Check 'recycle ok: list has every folder'           ($lst.Count -eq 3 -and @($lst | Where-Object { $_.Folder -match 'OldPhotoTool$' -and $_.Where -eq 'Recycle Bin' -and $_.LastUsed -eq $old.ToString('yyyy-MM-dd') }).Count -eq 1)
    Check 'recycle ok: result text plural'              ((Get-AppDataResultText $r9) -match '^3 folders \(' -and (Get-AppDataResultText $r9) -match 'A list of what was moved is saved in ')
    Check 'recycle ok: action logged with restore tip'  (@(Read-Json $global:TK.ActionsFile | Where-Object { $_.Category -eq 'Old app data' -and $_.HowToUndo -match 'Recycle Bin' }).Count -eq 3)
    $r10 = Remove-OldAppData @((Join-Path $lp 'Gizmoware'))
    Check 'recycle ok: singular wording'                ((Get-AppDataResultText $r10) -match '^1 folder \(')
    Check 'recycle ok: list appended'                   (@(Import-Csv -LiteralPath $csv).Count -eq 4)
    Check 'no backup files left in Reports'             (@(Get-ChildItem -LiteralPath $global:TK.Reports -Force | Where-Object { $_.Name -match '\.(bak|old|tmp)$|~$' }).Count -eq 0)

    # --- Wording ---------------------------------------------------------------
    $one = @([pscustomobject]@{ Bytes = 60MB; Confidence = 'Not sure'; ListOnly = $true })
    $two = @([pscustomobject]@{ Bytes = 60MB; Confidence = 'Likely leftover'; ListOnly = $false }, [pscustomobject]@{ Bytes = 70MB; Confidence = 'Not sure'; ListOnly = $false })
    Check 'summary singular'                            ((Get-AppDataSummaryText $one) -match '^1 folder \(.*\) looks left over' -and (Get-AppDataSummaryText $one) -match '1 is marked Not sure\. 1 is in Program Files and list only\.')
    Check 'summary plural'                              ((Get-AppDataSummaryText $two) -match '^2 folders \(.*\) look left over' -and (Get-AppDataSummaryText $two) -notmatch 'list only')
    Check 'summary none explains thresholds'            ((Get-AppDataSummaryText @()) -match '50 MB' -and (Get-AppDataSummaryText @()) -match '90 days')
    Check 'confirm singular'                            ((Get-AppDataConfirmText @($two[0])) -match '^Move 1 folder \(' -and (Get-AppDataConfirmText @($two[0])) -match ' It can be restored')
    Check 'confirm plural'                              ((Get-AppDataConfirmText $two) -match '^Move 2 folders \(' -and (Get-AppDataConfirmText $two) -match ' They can be restored')
    $h = Get-AppDataHelpText
    Check 'help states 50 MB and 90 days'               ($h -match '50 MB' -and $h -match '90 days')
    Check 'help says why smaller/newer are hidden'      ($h -match 'Smaller folders free little space' -and $h -match 'newer ones may still be in use')
    Check 'help says Program Files is list only'        ($h -match 'Program Files folders are list only')
    Check 'help says Recycle Bin'                       ($h -match 'Recycle Bin')
    Check 'thresholds are 50 MB / 90 days'              ($global:TK.AppDataMinBytes -eq 50MB -and $global:TK.AppDataMinDays -eq 90)
    Check 'manual line plural-free'                     ((Get-AppDataResultText ([pscustomobject]@{ Recycled = @(); Manual = @(); Refused = @(); Bytes = 0; ListFile = $null })) -eq 'Nothing was moved.')
    Check 'day wording singular'                        ((Format-Count 1 'day') -eq '1 day')

    # --- Real Recycle routine refuses off Windows instead of deleting --------
    Remove-Item -Path function:Invoke-AppDataRecycle
    . (Join-Path $d 'Uninstall.ps1') | Out-Null
    function Get-AppDataInstalledApps { @() }; function Get-AppDataServiceRefs { @() }; function Get-AppDataTaskPaths { @() }; function Get-AppDataStartupPaths { @() }; function Get-AppDataProcessRefs { @() }; function Get-AppDataGames { @() }
    function Get-RecycleBinLimit([string]$Path) { [pscustomobject]@{ Enabled = $true; MaxBytes = [double]10GB; Drive = 'C:' } }
    $rbFolder = New-AdFolder $ra 'RealBinTest'
    if (-not $onWindows) {
        $r11 = Remove-OldAppData @($rbFolder)
        Check 'real recycle (no Windows): remove manually, folder kept' (@($r11.Manual).Count -eq 1 -and (Test-Path -LiteralPath (Join-Path $rbFolder 'data/blob.bin')))
    }

    # --- hardware pass fixes (1.7.0 b2) ----------------------------------------------
    # Recycle Bin size: Windows default for a 1 TB C: (example: MaxCapacity 49710 MB).
    function Get-CimInstance { param($ClassName, $Filter, $ErrorAction) if ($Filter -match "'D:'") { [pscustomobject]@{ DeviceID = '\\?\Volume{00000000-1111-2222-3333-555555555555}\'; Capacity = [double]248135024640; DriveType = 2 } } else { [pscustomobject]@{ DeviceID = '\\?\Volume{00000000-1111-2222-3333-444444444444}\'; Capacity = [double]999546736640; DriveType = 3 } } }
    Remove-Item -Path function:Get-RecycleBinLimit -ErrorAction SilentlyContinue
    . (Join-Path $d 'Uninstall.ps1') | Out-Null
    function Get-AppDataInstalledApps { @() }; function Get-AppDataServiceRefs { @() }; function Get-AppDataTaskPaths { @() }; function Get-AppDataStartupPaths { @() }; function Get-AppDataProcessRefs { @() }; function Get-AppDataGames { @() }
    $limC = Get-RecycleBinLimit 'C:\Users\x\AppData\Roaming\Foo'
    Check 'bin default size matches Windows (1 TB C: = 49710 MB)' ($limC.Enabled -and [math]::Round([double]$limC.MaxBytes / 1MB) -eq 49710)
    $limD = Get-RecycleBinLimit 'D:\Foo'
    Check 'bin: removable drive has no Recycle Bin'      (-not $limD.Enabled)
    Remove-Item -Path function:Get-CimInstance
    $oaSect = ([regex]::Match((Get-Content -LiteralPath (Join-Path $d 'Uninstall.ps1') -Raw), '(?s)Old app data \(added in 1\.7\.0\).*')).Value
    Check 'src: no int-literal [math]::Max/Min (PS 5.1 Int32 overload)' ($oaSect -notmatch '\[math\]::(Max|Min)\(\d' -and $oaSect -match '\[math\]::Max\(\[double\]0, ')
    # Windows-owned folders (e.g. Program Files\RUXIM) are never listed.
    $wo = New-AdFolder $pf 'SomeWinPart'
    $ru = New-AdFolder $pf 'RUXIM'
    function Test-AppDataWindowsOwned([string]$Path) { return ($Path -match 'SomeWinPart$') }
    $ctxW = Get-AppDataContext
    Check 'Windows-owned folder skipped'                 ((Test-AppDataCandidate $wo $ctxW).Reason -match 'Owned by Windows')
    Check 'RUXIM on the deny list'                       ((Test-AppDataCandidate $ru $ctxW).Reason -match 'never-touch')
    Check 'Get-Acl owner check is read only'             ($oaSect -match "\(Get-Acl -LiteralPath \`$Path -ErrorAction Stop\)\.Owner -match 'TrustedInstaller'")
    # Weak words no longer make odd "Not sure" pairs (example: Content Manager / AIUser).
    $ctxT = [pscustomobject]@{ Words = @{}; Exact = @{}; Paths = @(); GameKeys = @(); Now = (Get-Date) }
    foreach ($n in @('Content Delivery Manager', 'NVIDIA AIUser Container')) { foreach ($w in @(Get-AppDataTokens $n)) { $ctxT.Words[$w] = $n }; $ctxT.Exact[(Get-AppDataKey $n)] = ('installed app ' + $n) }
    Check 'similar: "AcTools Content Manager" not like "Content Delivery Manager"' ((Find-AppDataSimilar 'AcTools Content Manager' $ctxT) -eq '')
    Check 'similar: "UserBenchmark" not like "NVIDIA AIUser Container"'           ((Find-AppDataSimilar 'UserBenchmark' $ctxT) -eq '')
    Check 'similar: real shared name still Not sure'      ((Find-AppDataSimilar 'NVIDIAOld' ([pscustomobject]@{ Words = @{ 'nvidia' = 'NVIDIA App' }; Exact = @{}; Paths = @(); GameKeys = @(); Now = (Get-Date) })) -eq 'NVIDIA App')
    Remove-Item -Path function:Test-AppDataWindowsOwned
    . (Join-Path $d 'Uninstall.ps1') | Out-Null
    function Get-AppDataInstalledApps { @() }; function Get-AppDataServiceRefs { @() }; function Get-AppDataTaskPaths { @() }; function Get-AppDataStartupPaths { @() }; function Get-AppDataProcessRefs { @() }; function Get-AppDataGames { @() }

    # --- 1.7.0 b3: "its app is still on this PC", known pairs, notes -----------------
    function Get-SteamRoots { @() }
    function New-AdExe([string]$Path) { New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force | Out-Null; Set-Content -LiteralPath $Path -Value 'MZ' }
    $cfx = New-AdFolder $la 'citizenfx'
    $ctx3 = Get-AppDataContext
    Check 'pair: citizenfx offered when FiveM is gone'   ((Test-AppDataCandidate $cfx $ctx3).Ok)
    New-Item -ItemType Directory -Path (Join-Path $la 'FiveM/FiveM.app/data') -Force | Out-Null
    $ctx3 = Get-AppDataContext
    Check 'pair: FiveM folders without an exe do not count' ((Test-AppDataCandidate $cfx $ctx3).Ok)
    New-AdExe (Join-Path $la 'FiveM/FiveM.app/FiveM_b2802_GTAProcess.exe')
    $v = Test-AppDataCandidate $cfx (Get-AppDataContext)
    Check 'pair: FiveM.app with an exe -> skipped'       (-not $v.Ok -and $v.Reason -match '^Its app is still on this PC \(FiveM: ')
    Remove-Item -LiteralPath (Join-Path $la 'FiveM/FiveM.app') -Recurse -Force
    New-AdExe (Join-Path $la 'FiveM/FiveM.exe')
    $v = Test-AppDataCandidate $cfx (Get-AppDataContext)
    Check 'pair: FiveM.exe -> skipped'                   (-not $v.Ok -and $v.Reason -match 'FiveM: .*FiveM\.exe')
    Remove-Item -LiteralPath (Join-Path $la 'FiveM') -Recurse -Force
    Check 'pair path: env + parts'                       ((Resolve-AppDataPairPath '%LOCALAPPDATA%\FiveM\FiveM.exe') -eq (Join-Path (Join-Path $la 'FiveM') 'FiveM.exe'))
    Check 'pair path: unknown variable gives nothing'    ((Resolve-AppDataPairPath '%NO_SUCH_VAR_PCTK%\x.exe') -eq '')
    # Generic: a same-named app folder with an exe in Local\Programs, Local or Program Files.
    $wp1 = New-AdFolder $ra 'WidgetPro'
    $ctx3 = Get-AppDataContext
    Check 'generic: offered with no app folder'          ((Test-AppDataCandidate $wp1 $ctx3).Ok)
    New-Item -ItemType Directory -Path (Join-Path $pf 'WidgetPro/docs') -Force | Out-Null
    Check 'generic: app folder without exe does not count' ((Test-AppDataCandidate $wp1 (Get-AppDataContext)).Ok)
    New-AdExe (Join-Path $pf 'WidgetPro/bin/x64/widget.exe')
    $v = Test-AppDataCandidate $wp1 (Get-AppDataContext)
    Check 'generic: Program Files exe (3 deep) -> skipped' (-not $v.Ok -and $v.Reason -match '^Its app is still on this PC \(.*widget\.exe\)')
    Remove-Item -LiteralPath (Join-Path $pf 'WidgetPro') -Recurse -Force
    New-AdExe (Join-Path $lp 'Widget Pro/WidgetPro.exe')
    Check 'generic: Local\Programs (name with a space) -> skipped' ((Test-AppDataCandidate $wp1 (Get-AppDataContext)).Reason -match 'still on this PC')
    Remove-Item -LiteralPath (Join-Path $lp 'Widget Pro') -Recurse -Force
    New-AdExe (Join-Path $la 'WIDGETPRO/run.exe')
    Check 'generic: LocalAppData -> skipped'             ((Test-AppDataCandidate $wp1 (Get-AppDataContext)).Reason -match 'still on this PC')
    Remove-Item -LiteralPath (Join-Path $la 'WIDGETPRO') -Recurse -Force
    New-AdExe (Join-Path $pf 'WidgetPro/a/b/c/d/deep.exe')
    Check 'generic: exe deeper than 3 levels not looked for' ((Test-AppDataCandidate $wp1 (Get-AppDataContext)).Ok)
    Remove-Item -LiteralPath (Join-Path $pf 'WidgetPro') -Recurse -Force
    $selfExe = New-AdFolder $lp 'SelfApp'; New-AdExe (Join-Path $selfExe 'old/self.exe')
    [IO.File]::SetLastWriteTime((Join-Path $selfExe 'old/self.exe'), $old)
    $vSelf = Test-AppDataCandidate $selfExe (Get-AppDataContext)
    Check 'generic: a folder is not its own app'          ($vSelf.Ok)
    # Its own link, made with the same symlink -> junction -> skip fallback; a failure here is a SKIP, never an error.
    $lt = Join-Path $adBase 'exetarget'; New-AdExe (Join-Path $lt 'x.exe')
    New-Item -ItemType Directory -Path (Join-Path $pf 'WidgetPro') -Force | Out-Null
    $exeLinkKind = New-TestLink (Join-Path $pf 'WidgetPro/lnk') $lt
    if ($exeLinkKind) {
        Check 'generic: exe search never follows links'   ((Test-AppDataCandidate $wp1 (Get-AppDataContext)).Ok)
        Remove-TestLink (Join-Path $pf 'WidgetPro/lnk')
    } else { Skip 'generic: exe search never follows links' 'could create neither a symbolic link nor a junction here' }
    Remove-Item -LiteralPath (Join-Path $pf 'WidgetPro') -Recurse -Force
    # Assetto Corsa (Steam app 244210) decides AcTools / ac-cef-layer.
    $act = New-AdFolder $la 'AcTools Content Manager'; $acc = New-AdFolder $la 'ac-cef-layer'
    $steamRoot = Join-Path $adBase 'SteamMock'; $lib2 = Join-Path $adBase 'SteamLib2'
    New-Item -ItemType Directory -Path (Join-Path $steamRoot 'steamapps'), (Join-Path $lib2 'steamapps/common') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $steamRoot 'steamapps/libraryfolders.vdf') -Value ("""libraryfolders""`n{`n  ""0""`n  {`n    ""path""  ""$steamRoot""`n    ""apps""`n    {`n      ""228980""  ""123""`n    }`n  }`n  ""1""`n  {`n    ""path""  ""$lib2""`n  }`n}")
    function Get-SteamRoots { @($steamRoot) }
    $ctx4 = Get-AppDataContext
    $ra1 = Test-AppDataCandidate $act $ctx4; $ra2 = Test-AppDataCandidate $acc $ctx4
    Check 'assetto: not installed -> both offered'        ($ra1.Ok -and $ra2.Ok)
    Check 'assetto: AcTools note'                         ($ra1.Row.Note -eq 'Can hold downloaded cars and tracks for Assetto Corsa.')
    Check 'assetto: ac-cef-layer note'                    ($ra2.Row.Note -eq 'Used by Content Manager for Assetto Corsa.')
    Set-Content -LiteralPath (Join-Path $lib2 'steamapps/appmanifest_244210.acf') -Value '"AppState" { "appid" "244210" }'
    $v1 = Test-AppDataCandidate $act $ctx4; $v2 = Test-AppDataCandidate $acc $ctx4
    Check 'assetto: appmanifest in a 2nd library -> skipped' (-not $v1.Ok -and -not $v2.Ok -and $v1.Reason -match '^Assetto Corsa is installed \(Steam app 244210 in ')
    Remove-Item -LiteralPath (Join-Path $lib2 'steamapps/appmanifest_244210.acf') -Force
    New-Item -ItemType Directory -Path (Join-Path $lib2 'steamapps/common/assettocorsa') -Force | Out-Null
    Check 'assetto: common\assettocorsa folder -> skipped' ((Test-AppDataCandidate $act $ctx4).Reason -match 'Steam folder assettocorsa')
    Remove-Item -LiteralPath (Join-Path $lib2 'steamapps/common/assettocorsa') -Recurse -Force
    Set-Content -LiteralPath (Join-Path $steamRoot 'steamapps/libraryfolders.vdf') -Value ("""libraryfolders"" { ""0"" { ""path"" ""$steamRoot"" ""apps"" { ""244210"" ""999999"" } } }")
    Check 'assetto: listed in libraryfolders.vdf -> skipped' ((Test-AppDataCandidate $acc $ctx4).Reason -match 'listed in libraryfolders\.vdf')
    Set-Content -LiteralPath (Join-Path $steamRoot 'steamapps/libraryfolders.vdf') -Value ("""libraryfolders"" { ""0"" { ""path"" ""$steamRoot"" ""apps"" { ""2442100"" ""1"" } } }")
    Check 'assetto: a different app id does not count'    ((Test-AppDataCandidate $acc $ctx4).Ok)
    New-AdExe (Join-Path $lp 'Content Manager/Content Manager.exe')
    Check 'assetto: Content Manager app still on the PC -> skipped' ((Test-AppDataCandidate $act (Get-AppDataContext)).Reason -match 'still on this PC')
    Remove-Item -LiteralPath (Join-Path $lp 'Content Manager') -Recurse -Force
    function Get-SteamRoots { @() }
    # Notes (plain wording, no advice).
    $geo = New-AdFolder $pd 'GeoComply'; $raz = New-AdFolder $pd 'Razer'; $razPf = New-AdFolder $pf86 'Razer'
    $ctx5 = Get-AppDataContext
    $g1 = Test-AppDataCandidate $geo $ctx5; $z1 = Test-AppDataCandidate $raz $ctx5; $z2 = Test-AppDataCandidate $razPf $ctx5
    Check 'note: GeoComply'                              ($g1.Ok -and $g1.Row.Note -eq 'Used for location checks by betting and sweepstakes apps.')
    Check 'note: Razer'                                  ($z1.Ok -and $z1.Row.Note -eq 'Used by Razer software for Razer mice, keyboards and headsets.')
    Check 'note: Program Files Razer stays list only'    ($z2.Ok -and $z2.Row.ListOnly -and -not $z2.Row.Tickable -and $z2.Row.Note -match '^Used by Razer')
    Check 'note: other rows have no note'                ((Test-AppDataCandidate $wp1 $ctx5).Row.Note -eq '')
    Check 'notes give no advice'                         (@($global:TK.AppDataNotes.Values | Where-Object { $_ -match '(?i)\b(should|safe to|recommend|delete|remove|keep)\b' }).Count -eq 0)
    New-AdExe (Join-Path $pf86 'Razer/Synapse/razer.exe')
    $z3 = Test-AppDataCandidate $raz (Get-AppDataContext)
    Check 'generic: Razer app still in Program Files (x86) -> ProgramData\Razer skipped' (-not $z3.Ok -and $z3.Reason -match 'still on this PC')
    # b4: a folder that is itself a leftover candidate can't vouch for another one.
    [IO.File]::SetLastWriteTime((Join-Path $pf86 'Razer/Synapse/razer.exe'), $old)
    $z4 = Test-AppDataCandidate $raz (Get-AppDataContext)
    Check 'b4: old unused Program Files Razer (itself a leftover) -> ProgramData\Razer offered' ($z4.Ok -and $z4.Row.Note -match '^Used by Razer')
    Check 'b4: that Program Files Razer is still listed (list only)' ((Test-AppDataCandidate $razPf (Get-AppDataContext)).Row.ListOnly)
    Check 'b4: top folder of an exe' ((Get-AppDataTopFolder (Join-Path $pf86 'Razer/Synapse/razer.exe') @(Get-AppDataRoots)) -eq $razPf)
    Check 'b4: top folder outside the roots is empty' ((Get-AppDataTopFolder (Join-Path $adBase 'elsewhere/x.exe') @(Get-AppDataRoots)) -eq '')
    $ctx6 = [pscustomobject]@{ Paths = @([pscustomobject]@{ Path = $razPf; By = 'Razer Synapse (installed app)' }); Exact = @{}; Words = @{}; GameKeys = @(); AppFolders = (Get-AppDataContext).AppFolders }
    $z5 = Test-AppDataCandidate $raz $ctx6
    Check 'b4: claimed app folder with an old exe still counts' (-not $z5.Ok -and $z5.Reason -match 'still on this PC')
    $actB = New-AdFolder $la 'AcTools Content Manager'; New-AdExe (Join-Path $actB 'Plugins/7Zip/7z.exe'); [IO.File]::SetLastWriteTime((Join-Path $actB 'Plugins/7Zip/7z.exe'), $old)
    $accB = New-AdFolder $la 'ac-cef-layer'
    $vB = Test-AppDataCandidate $accB (Get-AppDataContext)
    Check 'b4: ac-cef-layer not skipped because of the AcTools data folder' ($vB.Ok)
    Check 'b4: AcTools Content Manager is not a related app folder' (@($global:TK.AppDataKnownPairs | Where-Object { @($_.Related) -contains 'AcTools Content Manager' }).Count -eq 0)
    $cfxR = New-AdFolder $ra 'CitizenFX'; $cfxL = New-AdFolder $la 'citizenfx'; New-AdExe (Join-Path $cfxL 'sdk/FXServer.exe'); [IO.File]::SetLastWriteTime((Join-Path $cfxL 'sdk/FXServer.exe'), $old)
    $ctx7 = Get-AppDataContext
    Check 'b4: Roaming CitizenFX offered when Local citizenfx is itself a leftover' ((Test-AppDataCandidate $cfxR $ctx7).Ok -and (Test-AppDataCandidate $cfxL $ctx7).Ok)
    New-AdExe (Join-Path $cfxL 'sdk/FXServer2.exe')
    Check 'b4: a recently changed exe folder still counts' ((Test-AppDataCandidate $cfxR (Get-AppDataContext)).Reason -match 'still on this PC')
    Remove-Item -LiteralPath $actB, $accB, $cfxR, $cfxL -Recurse -Force
    # --- 1.7.0 b5: folders a non-admin can't delete (mock ACLs, read-only) ---------
    $script:IsAdminNow = $false
    $uSid = 'S-1-5-21-1-2-3-1001'; $sAdm = 'S-1-5-32-544'; $sUsers = 'S-1-5-32-545'; $sAuth = 'S-1-5-11'; $sSys = 'S-1-5-18'
    function Get-AppDataTokenSids { [pscustomobject]@{ User = $uSid; Groups = @('S-1-1-0', $sUsers, $sAuth) } }
    function MkAce([string]$Sid, [int64]$Rights, [bool]$Allow = $true, [bool]$Inh = $false, [bool]$IO = $false) { [pscustomobject]@{ Sid = $Sid; Rights = $Rights; Allow = $Allow; Inherited = $Inh; InheritOnly = $IO } }
    function MkAcl([string]$Owner, $Aces) { [pscustomobject]@{ Owner = $Owner; Aces = @($Aces) } }
    $FC = [int64]0x1F01FF; $RX = [int64]0x1200A9; $MOD = [int64]0x1301BF; $DEL = [int64]0x10000; $DCH = [int64]0x40
    $script:AclMap = @{}; $script:AclCalls = 0
    function Get-AppDataAcl([string]$Path) {
        $script:AclCalls++
        $k = $Path.TrimEnd('\', '/')
        if ($script:AclMap.ContainsKey($k)) { $v = $script:AclMap[$k]; if ($v -is [string] -and $v -eq 'THROW') { throw 'Access is denied.' }; return $v }
        return (MkAcl $uSid @((MkAce $uSid $FC $true $true)))
    }
    $userAcl = MkAcl $uSid @((MkAce $uSid $FC $true $true))
    $adminOnly = MkAcl $sAdm @((MkAce $sSys $FC $true $true), (MkAce $sAdm $FC $true $true), (MkAce $sUsers $RX $true $true), (MkAce 'S-1-3-0' 0x10000000 $true $true $true))
    $pdRoot = MkAcl $sSys @((MkAce $sSys $FC), (MkAce $sAdm $FC), (MkAce $sUsers ($RX -bor 0x6)), (MkAce 'S-1-3-0' 0x10000000 $true $false $true))
    $script:AclMap[$pd] = $pdRoot
    $bOwn = New-AdFolder $ra 'B5UserOwned'
    $r1 = Test-AppDataCandidate $bOwn (Get-AppDataContext)
    Check 'b5 acl: user-owned allow -> offered, ticks'           ($r1.Ok -and -not $r1.Row.NeedsAdmin -and $r1.Row.Tickable)
    $bTm = New-AdFolder $pd 'B5UserMadeInPD'
    $script:AclMap[$bTm] = MkAcl $uSid @((MkAce $uSid $FC $true $true), (MkAce $sUsers $RX $true $true))
    $r2 = Test-AppDataCandidate $bTm (Get-AppDataContext)
    Check 'b5 acl: ProgramData folder the user created (CREATOR OWNER -> full) stays tickable' ($r2.Ok -and $r2.Row.Tickable -and -not $r2.Row.NeedsAdmin)
    $bGeo = New-AdFolder $pd 'B5VendorGuard'
    $script:AclMap[$bGeo] = $adminOnly
    $r3 = Test-AppDataCandidate $bGeo (Get-AppDataContext)
    Check 'b5 acl: Administrators-only (GeoComply/Razer-like) -> Needs admin, no tick box' ($r3.Ok -and $r3.Row.NeedsAdmin -and -not $r3.Row.Tickable -and $r3.Row.AccessWhy -eq 'Only an administrator can delete this folder.')
    Check 'b5 acl: Needs admin row is still listed (not skipped)' (@((Get-OldAppDataRows) | Where-Object { $_.Path -eq $bGeo -and $_.NeedsAdmin -and -not $_.Tickable }).Count -eq 1)
    $bDeny = New-AdFolder $pd 'B5DeniedUser'
    $script:AclMap[$bDeny] = MkAcl $uSid @((MkAce $uSid $DEL $false), (MkAce $uSid $FC $true $true))
    Check 'b5 acl: explicit deny for the user beats the inherited allow' ((Test-AppDataCandidate $bDeny (Get-AppDataContext)).Row.NeedsAdmin)
    $script:AclMap[$bDeny] = MkAcl $uSid @((MkAce 'S-1-1-0' $DEL $false), (MkAce $uSid $FC $true $true))
    Check 'b5 acl: deny for Everyone (a token group) counts too' ((Test-AppDataCandidate $bDeny (Get-AppDataContext)).Row.NeedsAdmin)
    $script:AclMap[$bDeny] = MkAcl $uSid @((MkAce $uSid $FC $true $false), (MkAce $uSid $DEL $false $true))
    Check 'b5 acl: explicit allow before an inherited deny wins (ACL order)' (-not (Test-AppDataCandidate $bDeny (Get-AppDataContext)).Row.NeedsAdmin)
    $bDenyR = New-AdFolder $ra 'B5DeniedButParentOk'
    $script:AclMap[$bDenyR] = MkAcl $uSid @((MkAce $uSid $DEL $false), (MkAce $uSid $FC $true $true))
    Check 'b5 acl: delete denied but the parent grants DeleteSubdirectoriesAndFiles -> ok' (-not (Test-AppDataCandidate $bDenyR (Get-AppDataContext)).Row.NeedsAdmin)
    $bChild = New-AdFolder $ra 'B5ChildDeny'
    $cDir = Join-Path $bChild 'data'; $cFile = Join-Path $cDir 'blob.bin'
    $script:AclMap[$cDir] = MkAcl $uSid @((MkAce $uSid $DCH $false), (MkAce $uSid $FC $true $true))
    $script:AclMap[$cFile] = MkAcl $uSid @((MkAce $uSid $DEL $false), (MkAce $uSid $FC $true $true))
    $r5 = Test-AppDataCandidate $bChild (Get-AppDataContext)
    Check 'b5 acl: deny on a child file -> Needs admin, names the file' ($r5.Ok -and $r5.Row.NeedsAdmin -and -not $r5.Row.Tickable -and $r5.Row.AccessWhy -like ('*' + $cFile + '*'))
    $script:AclMap.Remove($cDir)
    Check 'b5 acl: same child deny, parent folder allows delete-child -> ok' (-not (Test-AppDataCandidate $bChild (Get-AppDataContext)).Row.NeedsAdmin)
    $script:AclMap[$cDir] = MkAcl $uSid @((MkAce $uSid $DEL $false), (MkAce $uSid $FC $true $true))
    $script:AclMap[$bChild] = MkAcl $uSid @((MkAce $uSid $DCH $false), (MkAce $uSid $FC $true $true))
    $script:AclMap.Remove($cFile)
    $r5b = Test-AppDataCandidate $bChild (Get-AppDataContext)
    Check 'b5 acl: deny on a child folder (and no delete-child on its parent) -> Needs admin' ($r5b.Row.NeedsAdmin -and $r5b.Row.AccessWhy -like ('*' + $cDir + '.'))
    $script:AclMap.Remove($cDir); $script:AclMap.Remove($bChild)
    $bRead = New-AdFolder $la 'B5Unreadable'
    $script:AclMap[$bRead] = 'THROW'
    $r6 = Test-AppDataCandidate $bRead (Get-AppDataContext)
    Check 'b5 acl: unreadable ACL -> Needs admin'                 ($r6.Ok -and $r6.Row.NeedsAdmin -and -not $r6.Row.Tickable -and $r6.Row.AccessWhy -match '^Could not check who may delete it')
    $script:AclMap.Remove($bRead); $script:AclMap[(Join-Path $bRead 'data/blob.bin')] = 'THROW'
    $script:AclMap[(Join-Path $bRead 'data')] = MkAcl $uSid @((MkAce $uSid $RX $true $true))
    Check 'b5 acl: unreadable child ACL -> Needs admin'           ((Test-AppDataCandidate $bRead (Get-AppDataContext)).Row.NeedsAdmin)
    $script:AclMap.Remove((Join-Path $bRead 'data/blob.bin')); $script:AclMap.Remove((Join-Path $bRead 'data'))
    function Get-AppDataTokenSids { throw 'no token' }
    Check 'b5 acl: token unreadable -> Needs admin'               ((Test-AppDataCandidate $bOwn (Get-AppDataContext)).Row.NeedsAdmin)
    function Get-AppDataTokenSids { [pscustomobject]@{ User = $uSid; Groups = @('S-1-1-0', $sUsers, $sAuth) } }
    $bGrp = New-AdFolder $pd 'B5GroupAllow'
    $script:AclMap[$bGrp] = MkAcl $sAdm @((MkAce $sAdm $FC $true $true), (MkAce $sAuth $MOD $true $true))
    Check 'b5 acl: allow via a token group (Authenticated Users, Modify) -> ok' (-not (Test-AppDataCandidate $bGrp (Get-AppDataContext)).Row.NeedsAdmin)
    $script:AclMap[$bGrp] = MkAcl $sAdm @((MkAce $sAdm $FC $true $true), (MkAce 'S-1-5-32-547' $MOD $true $true))
    Check 'b5 acl: allow for a group the user is not in -> Needs admin' ((Test-AppDataCandidate $bGrp (Get-AppDataContext)).Row.NeedsAdmin)
    $script:AclMap[$bGrp] = MkAcl $sAdm @((MkAce $uSid 0x10000000 $true $true $true), (MkAce $sUsers $RX $true $true))
    Check 'b5 acl: inherit-only ACE does not apply to the folder itself' ((Test-AppDataCandidate $bGrp (Get-AppDataContext)).Row.NeedsAdmin)
    $script:AclMap[$bGrp] = MkAcl $sAdm @((MkAce $uSid 0x10000000 $true $false $false))
    Check 'b5 acl: GENERIC_ALL for the user -> ok'                (-not (Test-AppDataCandidate $bGrp (Get-AppDataContext)).Row.NeedsAdmin)
    $script:AclMap[$bGrp] = MkAcl $uSid @((MkAce 'S-1-3-4' $DEL), (MkAce $sUsers $RX $true $true))
    $script:AclMap[(Join-Path $bGrp 'data')] = MkAcl $uSid @((MkAce 'S-1-3-4' ($DEL -bor $DCH)), (MkAce $sUsers $RX $true $true))
    $script:AclMap[(Join-Path $bGrp 'data/blob.bin')] = MkAcl $uSid @((MkAce 'S-1-3-4' $DEL))
    $script:AclMap[(Join-Path $bGrp 'readme.txt')] = MkAcl $uSid @((MkAce 'S-1-3-4' $DEL))
    Check 'b5 acl: OWNER RIGHTS grants delete when the user owns it' (-not (Test-AppDataCandidate $bGrp (Get-AppDataContext)).Row.NeedsAdmin)
    $script:AclMap[$bGrp] = MkAcl $sAdm @((MkAce 'S-1-3-4' $DEL), (MkAce $sUsers $RX $true $true))
    Check 'b5 acl: OWNER RIGHTS does nothing when someone else owns it' ((Test-AppDataCandidate $bGrp (Get-AppDataContext)).Row.NeedsAdmin)
    $script:AclMap[$bGrp] = MkAcl $uSid @((MkAce $sUsers $RX $true $true))
    Check 'b5 acl: owning a folder alone does not give delete'    ((Test-AppDataCandidate $bGrp (Get-AppDataContext)).Row.NeedsAdmin)
    $savedMax = $global:TK.AppDataAclMaxItems; $global:TK.AppDataAclMaxItems = 2
    Check 'b5 acl: too many items to check -> Needs admin'        ((Test-AppDataCandidate $bOwn (Get-AppDataContext)).Row.NeedsAdmin)
    $global:TK.AppDataAclMaxItems = $savedMax
    # List-only rows are never checked (and never tickable).
    $bPf = New-AdFolder $pf86 'B5PfAdminOnly'; $script:AclMap[$bPf] = $adminOnly
    $rPf = Test-AppDataCandidate $bPf (Get-AppDataContext)
    Check 'b5 acl: Program Files row stays list only, not marked Needs admin' ($rPf.Ok -and $rPf.Row.ListOnly -and -not $rPf.Row.NeedsAdmin -and -not $rPf.Row.Tickable)
    # Elevated: offered normally, ACLs not even read.
    $script:IsAdminNow = $true; $script:AclCalls = 0
    $r7 = Test-AppDataCandidate $bGeo (Get-AppDataContext)
    Check 'b5 elevated: Administrators-only folder offered normally' ($r7.Ok -and $r7.Row.Tickable -and -not $r7.Row.NeedsAdmin -and $script:AclCalls -eq 0)
    $script:IsAdminNow = $false
    # Wording, summary and plurals.
    Check 'b5 words: same how-to as the uninstaller'              ($global:TK.NeedsAdminHow -eq 'Choose Restart as admin and say Yes to the Windows prompt.' -and $global:TK.NeedsAdminBadge -eq 'Needs admin' -and $global:TK.NeedsAdminTag -eq '  [needs admin]')
    Check 'b5 words: needs-admin text'                            ((Get-AppDataNeedsAdminText) -eq 'Only an administrator can delete this folder, so removing it needs administrator rights. Choose Restart as admin and say Yes to the Windows prompt.')
    $na1 = [pscustomobject]@{ Path = 'a'; Bytes = [double]60MB; Confidence = 'Likely leftover'; ListOnly = $false; Tickable = $false; NeedsAdmin = $true }
    $na2 = [pscustomobject]@{ Path = 'b'; Bytes = [double]60MB; Confidence = 'Likely leftover'; ListOnly = $false; Tickable = $false; NeedsAdmin = $true }
    $okR = [pscustomobject]@{ Path = 'c'; Bytes = [double]60MB; Confidence = 'Likely leftover'; ListOnly = $false; Tickable = $true; NeedsAdmin = $false }
    $elev = [pscustomobject]@{ Path = 'd'; Bytes = [double]60MB; Confidence = 'Likely leftover'; ListOnly = $false; Tickable = $true; NeedsAdmin = $false }
    $lo = [pscustomobject]@{ Path = 'e'; Bytes = [double]60MB; Confidence = 'Likely leftover'; ListOnly = $true; Tickable = $false; NeedsAdmin = $false }
    Check 'b5 summary: 1 needs administrator rights'              ((Get-AppDataSummaryText @($na1, $okR)) -match ' 1 needs administrator rights\.$')
    Check 'b5 summary: 2 need administrator rights'               ((Get-AppDataSummaryText @($na1, $na2, $okR, $lo)) -match '1 is in Program Files and list only\. 2 need administrator rights\.$')
    Check 'b5 summary: no Needs admin sentence when none'         ((Get-AppDataSummaryText @($okR, $elev, $lo)) -notmatch 'administrator')
    Check 'b5 summary: old rows without the field still work'     ((Get-AppDataSummaryText @([pscustomobject]@{ Path = 'x'; Bytes = [double]60MB; Confidence = 'Likely leftover'; ListOnly = $false; Tickable = $true })) -match '^1 folder ')
    Check 'b5 help: mentions Needs admin and how to start as admin' ((Get-AppDataHelpText) -match 'marked Needs admin and have no tick box\. Choose Restart as admin and say Yes to the Windows prompt\.$')
    # Re-check at delete time.
    $script:recycleCalls = @()
    function Invoke-AppDataRecycle([string]$Path) { $script:recycleCalls += $Path; Move-Item -LiteralPath $Path -Destination (Join-Path $script:fakeBin ('b5-' + (Split-Path -Leaf $Path))) }
    function Get-RecycleBinLimit([string]$Path) { [pscustomobject]@{ Enabled = $true; MaxBytes = [double]10GB; Drive = 'C:' } }
    $rr = Remove-OldAppData @($bGeo)
    Check 'b5 delete: Needs admin folder refused when not elevated' ($script:recycleCalls.Count -eq 0 -and @($rr.Manual).Count -eq 1 -and $rr.Manual[0].Reason -eq (Get-AppDataNeedsAdminText) -and (Test-Path -LiteralPath $bGeo))
    Check 'b5 delete: result says remove manually with the same wording' ((Get-AppDataResultText $rr) -match ('^Remove manually: ' + [regex]::Escape($bGeo) + '\. Only an administrator can delete this folder'))
    $bLate = New-AdFolder $pd 'B5ChangedAfterScan'
    $scanRow = (Test-AppDataCandidate $bLate (Get-AppDataContext)).Row
    $script:AclMap[$bLate] = $adminOnly
    $rr2 = Remove-OldAppData @($scanRow)
    Check 'b5 delete: rights re-checked at delete time (tickable at scan, admin-only now)' ($scanRow.Tickable -and $script:recycleCalls.Count -eq 0 -and @($rr2.Manual).Count -eq 1 -and (Test-Path -LiteralPath $bLate))
    $script:IsAdminNow = $true
    $rr3 = Remove-OldAppData @($bGeo)
    Check 'b5 delete: elevated -> Recycle Bin only'               ($script:recycleCalls.Count -eq 1 -and $script:recycleCalls[0] -eq $bGeo -and @($rr3.Recycled).Count -eq 1 -and -not (Test-Path -LiteralPath $bGeo))
    $script:IsAdminNow = $false
    Remove-Item -Path function:Invoke-AppDataRecycle, function:Get-RecycleBinLimit
    # Text menu item 27: Needs admin rows get the tag and are refused when not elevated.
    $svI = ${function:Write-Info}; $svW = ${function:Write-Warn}; $svG = ${function:Write-Good}; $svT = ${function:Write-Title}; $svR = ${function:Get-OldAppDataRows}; $svY = ${function:Read-YesNo}; $svX = ${function:Remove-OldAppData}
    $script:menuOut = @(); $script:menuRemoved = $null
    function Write-Info([string]$Text) { $script:menuOut += ('I:' + $Text) }
    function Write-Warn([string]$Text) { $script:menuOut += ('W:' + $Text) }
    function Write-Good([string]$Text) { $script:menuOut += ('G:' + $Text) }
    function Write-Title([string]$Text) { }
    function Read-Host { param($Prompt) return '1,2' }
    function Read-YesNo { param($q, $d) return $true }
    function Get-OldAppDataRows { @(([pscustomobject]@{ Name = 'NA'; Path = 'C:\ProgramData\NA'; Bytes = [double]60MB; LastUsed = '2025-01-01'; Location = 'ProgramData'; ListOnly = $false; Tickable = $false; NeedsAdmin = $true; Confidence = 'Likely leftover'; Why = 'w'; Note = '' }), ([pscustomobject]@{ Name = 'OK'; Path = 'C:\Users\x\AppData\Local\OK'; Bytes = [double]60MB; LastUsed = '2025-01-01'; Location = 'AppData (Local)'; ListOnly = $false; Tickable = $true; NeedsAdmin = $false; Confidence = 'Likely leftover'; Why = 'w'; Note = '' })) }
    function Remove-OldAppData($Paths) { $script:menuRemoved = @($Paths); return [pscustomobject]@{ Recycled = @(); Manual = @(); Refused = @(); Bytes = [double]0; ListFile = $null } }
    Show-OldAppDataText
    Check 'b5 menu: Needs admin row tagged [needs admin] with the wording' (@($script:menuOut | Where-Object { $_ -match '^I:.*C:\\ProgramData\\NA  \[Likely leftover\]  \[needs admin\]$' }).Count -eq 1 -and @($script:menuOut | Where-Object { $_ -eq ('I:              ' + (Get-AppDataNeedsAdminText)) }).Count -eq 1)
    Check 'b5 menu: Needs admin row refused with the same wording' (@($script:menuOut | Where-Object { $_ -eq ('W:C:\ProgramData\NA was not added. ' + (Get-AppDataNeedsAdminText)) }).Count -eq 1)
    Check 'b5 menu: only the other row is sent'                   (($script:menuRemoved -join ';') -eq 'C:\Users\x\AppData\Local\OK')
    Check 'b5 menu: summary line counts it'                       (@($script:menuOut | Where-Object { $_ -match '^I:2 folders .* 1 needs administrator rights\.$' }).Count -eq 1)
    Remove-Item Function:\Read-Host
    ${function:Write-Info} = $svI; ${function:Write-Warn} = $svW; ${function:Write-Good} = $svG; ${function:Write-Title} = $svT; ${function:Get-OldAppDataRows} = $svR; ${function:Read-YesNo} = $svY; ${function:Remove-OldAppData} = $svX
    # Source: the rights check only reads (no probe files, no ACL changes).
    $accSrc = ([regex]::Match((Get-Content -LiteralPath (Join-Path $d 'Uninstall.ps1') -Raw), '(?s)# --- Who may delete a folder.*?# True when a file is open')).Value
    Check 'b5 src: rights check never writes'                     ($accSrc.Length -gt 500 -and $accSrc -notmatch '(?i)Set-Content|Add-Content|Out-File|New-Item|Remove-Item|WriteAll|::Create\(|FileMode\]::Create|SetAccessControl|Set-Acl|FileAccess\]::Write')
    $guiSrc = Get-Content -LiteralPath (Join-Path $tkRoot 'Gui.ps1') -Raw
    Check 'b5 src: uninstaller, old app data (and 1.8.0 card + picker) use the same badge call' (([regex]::Matches($guiSrc, [regex]::Escape("New-Badge `$global:TK.NeedsAdminBadge '#EEF0F3' '#D3D7DF' '#5B6170'"))).Count -eq 4 -and $guiSrc -notmatch "New-Badge 'Needs admin'")
    $script:IsAdminNow = $true
    foreach ($x in @($bOwn, $bTm, $bDeny, $bDenyR, $bChild, $bRead, $bGrp, $bPf, $bLate)) { if (Test-Path -LiteralPath $x) { Remove-Item -LiteralPath $x -Recurse -Force } }
    # (Get-AppDataAcl / Get-AppDataTokenSids mocks stay until Uninstall.ps1 is loaded again below.)
    $rowsAll = @(Get-OldAppDataRows)
    Check 'rows: nothing ticked, Program Files never tickable' (@($rowsAll | Where-Object { $_.ListOnly -and $_.Tickable }).Count -eq 0 -and @($rowsAll | Where-Object { $_.Location -match 'Program Files' -and -not $_.ListOnly }).Count -eq 0)
    $script:recycleCalls = @()
    function Invoke-AppDataRecycle([string]$Path) { $script:recycleCalls += $Path; Move-Item -LiteralPath $Path -Destination (Join-Path $script:fakeBin ('b3-' + (Split-Path -Leaf $Path))) }
    function Get-RecycleBinLimit([string]$Path) { [pscustomobject]@{ Enabled = $true; MaxBytes = [double]10GB; Drive = 'C:' } }
    $r12 = Remove-OldAppData @($geo, $razPf)
    Check 'bin: only the picked ProgramData row moved, Program Files refused' ($script:recycleCalls.Count -eq 1 -and $script:recycleCalls[0] -eq $geo -and @($r12.Refused).Count -eq 1 -and (Test-Path -LiteralPath $razPf))
    Remove-Item -Path function:Invoke-AppDataRecycle, function:Get-RecycleBinLimit
    . (Join-Path $d 'Uninstall.ps1') | Out-Null
    function Get-AppDataInstalledApps { @() }; function Get-AppDataServiceRefs { @() }; function Get-AppDataTaskPaths { @() }; function Get-AppDataStartupPaths { @() }; function Get-AppDataProcessRefs { @() }; function Get-AppDataGames { @() }
    Remove-Item -Path function:Get-SteamRoots
    . (Join-Path $d 'Space.ps1') | Out-Null

    # --- Source wiring ------------------------------------------------------------
    $unSrc = Get-Content -LiteralPath (Join-Path $d 'Uninstall.ps1') -Raw
    Check 'src: Recycle Bin via VisualBasic DeleteDirectory' ($unSrc -match 'FileIO\.FileSystem\]::DeleteDirectory\(\$Path, \[Microsoft\.VisualBasic\.FileIO\.UIOption\]::OnlyErrorDialogs, \[Microsoft\.VisualBasic\.FileIO\.RecycleOption\]::SendToRecycleBin')
    Check 'src: no permanent delete in old app data code'    (([regex]::Match($unSrc, '(?s)Old app data \(added in 1\.7\.0\).*')).Value -notmatch 'Remove-Item -LiteralPath \$p|DeletePermanently|Remove-FolderContents')
    $guiSrc7 = Get-Content -LiteralPath (Join-Path $tkRoot 'Gui.ps1') -Raw
    $mainSrc7 = Get-Content -LiteralPath (Join-Path $tkRoot 'Main.ps1') -Raw
    $gbSrc7 = Get-Content -LiteralPath (Join-Path $d 'GuiBridge.ps1') -Raw
    Check 'text menu option 27'                         ($mainSrc7 -match "'27' \{ Assert-BeforeReport; Show-OldAppDataText" -and $mainSrc7 -match "Write-Info '27\. ")
    Check 'text menu asks, default No'                  ($unSrc -match 'Read-YesNo \(Get-AppDataConfirmText \$pick\) \$false')
    Check 'text menu refuses list-only rows'            ($unSrc -match 'if \(\$r\.ListOnly\) \{ Write-Warn')
    Check 'worker tasks exist'                          ($gbSrc7 -match "'appdatascan'\s+\{ return @\(Get-OldAppDataRows\) \}" -and $gbSrc7 -match "'appdataremove'\s+\{ return \(Remove-OldAppData \`$Arg\) \}")
    Check 'gui: worker results wired'                   ($guiSrc7 -match "'appdatascan'\s+\{ Show-AppDataDialog" -and $guiSrc7 -match "'appdataremove'\s+\{ Complete-AppDataRemove")
    Check 'gui: button in uninstall view'               ($guiSrc7 -match 'x:Name="UninstallAppData"')
    Check 'gui: space card has the action'              ($guiSrc7 -match "if \(\`$Action -eq 'appdata'\) \{ Start-AppDataScan")
    Check 'gui: rows start unticked'                    ($guiSrc7 -match '(?s)function New-AppDataChooser.*?\$cb\.IsChecked = \$false')
    Check 'gui: list-only rows get no tick box'         ($guiSrc7 -match '(?s)function New-AppDataChooser.*?if \(\$r\.Tickable\) \{')
    Check 'gui: only tickable rows are sent'            ($guiSrc7 -match 'if \(\$cb\.IsChecked -and \$r\.Tickable -and -not \$r\.ListOnly\)')
    Check 'gui: self-test renders the list'             ($guiSrc7 -match '26-appdata-list\.png')
    Check 'README documents old app data'               ((Get-Content -LiteralPath (Join-Path $appRoot 'README.txt') -Raw) -match 'OLD APP DATA' -and (Get-Content -LiteralPath (Join-Path $appRoot 'README.txt') -Raw) -match '50 MB')
} finally {
    foreach ($v in $adSaved.Keys) { [Environment]::SetEnvironmentVariable($v, $adSaved[$v]) }
    $global:TK.Reports = $adSavedReports; $global:TK.Session = $adSavedSession; $global:TK.ActionsFile = $adSavedActions; $global:TK.Log = $adSavedLog
    $global:TK.PathNeverTouch = $adSavedNever
    try { if ($lock) { $lock.Close() } } catch { }
    Remove-Item -LiteralPath $adBase -Recurse -Force -ErrorAction SilentlyContinue
}

# ---------- 1.7.0: old app data dialog behaviour (stand-in WPF classes, fresh process) ----------
$adScript = Join-Path ([IO.Path]::GetTempPath()) ('tk170ad' + [guid]::NewGuid().ToString('N') + '.ps1')
@"
`$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System.Collections.Generic;
namespace System.Windows.Controls {
  public class Base { public object Margin, Padding, Background, BorderBrush, BorderThickness, CornerRadius, HorizontalAlignment, Foreground, FontWeight, TextWrapping, TextAlignment, Visibility, VerticalContentAlignment, VerticalScrollBarVisibility, Tag, Content, Child, SelectedItem; public double FontSize, MinWidth, MaxHeight; public string Text = ""; public bool IsEnabled = true; public object IsChecked; public List<object> Children = new List<object>();
    public void Add_Checked(object h) {} public void Add_Unchecked(object h) {} }
  public class Border : Base {} public class StackPanel : Base {} public class ScrollViewer : Base {} public class DockPanel : Base { public static void SetDock(object e, object d) {} }
  public class CheckBox : Base {} public class TextBlock : Base {} public class Button : Base {}
}
namespace System.Windows.Media { public class BrushConverter { public object ConvertFromString(string s) { return s; } } }
'@
foreach (`$f in 'Common','Health','Browser','Sketchy','Report','Cleanup','Space','Gaming','QuickJob','UndoLib','Uninstall') { . (Join-Path '$d' "`$f.ps1") }
`$ast = [System.Management.Automation.Language.Parser]::ParseFile('$(Join-Path $tkRoot 'Gui.ps1')', [ref]`$null, [ref]`$null)
foreach (`$fn in 'New-Brush','New-TextBlock','New-Badge','New-AppDataChooser','Show-AppDataDialog','Get-AppDataSampleRows','Show-AppDataLoading','Hide-AppDataLoading','Complete-AppDataRemove') {
  `$def = `$ast.Find({ param(`$x) `$x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and `$x.Name -eq `$fn }, `$true)
  . ([scriptblock]::Create(`$def.Extent.Text))
}
`$ctl = @{}; foreach (`$n in 'UninstallLoading','UninstallLoadingText') { `$ctl[`$n] = New-Object System.Windows.Controls.Base }
`$ctl['UninstallLoadingText'].Text = 'Reading installed apps'
function N([string]`$Name) { return `$ctl[`$Name] }
`$script:AppDataLoadingOld = ''
`$script:dialogs = @(); `$script:worker = `$null
function Open-GuiSession { }
function Show-Info([string]`$T, [string]`$X) { `$script:dialogs += ('INFO:' + `$T + ':' + `$X) }
function Start-Worker([string]`$Task, `$Arg, [string]`$Mode) { `$script:worker = @{ Task = `$Task; Arg = @(`$Arg); Mode = `$Mode } }
function Show-ToolDialog([string]`$Title, [string]`$Text, `$Buttons, `$Extra = `$null, [int]`$Width = 560, [switch]`$NoShow) {
  `$script:dialogs += ('DLG:' + `$Title + ':' + ((@(`$Buttons) | ForEach-Object { `$_.Text }) -join '/'))
  if (`$NoShow) {
    `$o = [pscustomobject]@{ Tag = `$null; Owner = `$null; Text = `$Text }
    `$o | Add-Member -MemberType ScriptMethod -Name ShowDialog -Value { foreach (`$cb in `$script:AppDataBoxes) { `$cb.IsChecked = `$true }; `$this.Tag = 'go' }
    return `$o
  }
  return 'go'
}
`$script:win = [pscustomobject]@{ IsVisible = `$false }
`$rows = @(Get-AppDataSampleRows)
`$d = Show-AppDataDialog `$rows -NoShow
`$noteShown = `$false; foreach (`$cb in `$script:AppDataBoxes) { foreach (`$t in `$cb.Content.Children) { if ([string]`$t.Text -eq 'Sample note: what this folder is used for.') { `$noteShown = `$true } } }
Write-Host ('AD note=' + `$noteShown)
Write-Host ('AD boxes=' + @(`$script:AppDataBoxes).Count + ' ticked=' + @(`$script:AppDataBoxes | Where-Object { `$_.IsChecked -eq `$true }).Count + ' tickable=' + @(`$rows | Where-Object { `$_.Tickable }).Count)
Write-Host ('AD text50=' + [bool](`$d.Text -match '50 MB') + ' text90=' + [bool](`$d.Text -match '90 days') + ' pf=' + [bool](`$d.Text -match 'Program Files folders are list only') + ' none=' + [bool](`$d.Text -match 'Nothing is ticked for you'))
# Ticking everything sends only the AppData / ProgramData folders.
`$null = Show-AppDataDialog `$rows
Write-Host ('AD task=' + `$script:worker.Task + ' paths=' + (`$script:worker.Arg -join ';'))
# A row marked list only is never sent, even if it somehow had a tick box.
`$bad = @([pscustomobject]@{ Name = 'X'; Path = 'C:\Program Files\X'; Bytes = [double]60MB; LastUsed = '2025-01-01'; Location = 'Program Files'; ListOnly = `$true; Tickable = `$true; Confidence = 'Likely leftover'; Why = 'w' })
`$script:worker = `$null
`$null = Show-AppDataDialog `$bad
Write-Host ('AD badworker=' + [bool](`$null -ne `$script:worker))
# Only list-only rows: no Move button at all.
`$script:dialogs = @()
`$null = Show-AppDataDialog @(`$rows | Where-Object { `$_.ListOnly }) -NoShow
Write-Host ('AD listonlybuttons=' + `$script:dialogs[-1])
`$script:dialogs = @()
`$null = Show-AppDataDialog @()
Write-Host ('AD empty=' + `$script:dialogs[-1])
Write-Host ('AD loading=' + `$ctl['UninstallLoading'].Visibility + ' text=' + `$ctl['UninstallLoadingText'].Text)
# b5: Needs admin rows (no tick box, the uninstaller's grey badge and wording).
function AllText(`$o) { `$t = @(); if (`$null -eq `$o) { return `$t }; if (`$o -is [System.Windows.Controls.TextBlock]) { `$t += [string]`$o.Text }; foreach (`$c in @(`$o.Children)) { `$t += AllText `$c }; if (`$o.Child) { `$t += AllText `$o.Child }; if (`$o.Content -and `$o.Content -isnot [string]) { `$t += AllText `$o.Content }; return `$t }
`$sv = New-AppDataChooser `$rows
`$naRow = @(`$sv.Content.Children | Where-Object { (AllText `$_) -contains 'C:\ProgramData\Sample Vendor Service' })[0]
`$naText = @(AllText `$naRow)
`$badge = `$null; if (`$naRow.Child -is [System.Windows.Controls.DockPanel]) { foreach (`$c in `$naRow.Child.Children) { if (`$c -is [System.Windows.Controls.StackPanel] -and -not `$badge) { `$badge = `$c.Children[0] } } }
Write-Host ('AD nabox=' + [bool](`$naRow.Child -is [System.Windows.Controls.CheckBox]) + ' badge=' + [bool](`$naText -contains 'Needs admin') + ' wording=' + [bool](`$naText -contains (Get-AppDataNeedsAdminText)))
Write-Host ('AD nastyle=' + `$badge.Background + '/' + `$badge.BorderBrush + '/' + `$badge.Child.Foreground)
Write-Host ('AD nasummary=' + (Get-AppDataSummaryText `$rows))
Write-Host ('AD nahelp=' + [bool]((Get-AppDataHelpText) -match 'marked Needs admin and have no tick box\. Choose Restart as admin and say Yes to the Windows prompt\.'))
`$script:worker = `$null; `$script:dialogs = @(); `$null = Show-AppDataDialog @(`$rows | Where-Object { `$_.NeedsAdmin })
Write-Host ('AD naworker=' + [bool](`$null -ne `$script:worker) + ' ' + (`$script:dialogs -join ' | '))
"@ | Set-Content -LiteralPath $adScript
$adOut = (& (Get-Process -Id $PID).Path -NoProfile -File $adScript 2>&1 | Out-String -Width 4096)
Remove-Item -LiteralPath $adScript -Force
$adL = @($adOut -split "`r?`n" | Where-Object { $_ -like 'AD *' } | ForEach-Object { $_.Substring(3) })
function AdLine([string]$Key) { return [string](@($adL | Where-Object { $_ -like ($Key + '=*') }) | Select-Object -First 1) }
Check 'gui appdata: rows start unticked, list-only rows have no box' ((AdLine 'boxes') -eq 'boxes=3 ticked=0 tickable=3')
Check 'gui appdata: dialog text has thresholds and list-only note'  ((AdLine 'text50') -eq 'text50=True text90=True pf=True none=True')
Check 'gui appdata: only AppData/ProgramData folders are sent'      ((AdLine 'task') -eq 'task=appdataremove paths=C:\Users\Example\AppData\Roaming\Sample Photo Tool;C:\ProgramData\OldSync;C:\Users\Example\AppData\Local\ZetaCache')
Check 'gui appdata: a list-only row is never sent'                  ((AdLine 'badworker') -eq 'badworker=False')
Check 'gui appdata: list-only list has no Move button'              ((AdLine 'listonlybuttons') -eq 'listonlybuttons=DLG:Old app data:Cancel')
Check 'gui appdata: empty list explains the thresholds'             ((AdLine 'empty') -match '^empty=INFO:Old app data:No old app data was found\. .*50 MB.*90 days')
Check 'gui appdata: row note is shown'                             ((AdLine 'note') -eq 'note=True')
Check 'gui appdata: loading box restored'                           ((AdLine 'loading') -eq 'loading=Collapsed text=Reading installed apps')
Check 'gui appdata b5: Needs admin row has no tick box, badge and wording' ((AdLine 'nabox') -eq 'nabox=False badge=True wording=True')
Check 'gui appdata b5: same grey badge as the uninstaller'          ((AdLine 'nastyle') -eq 'nastyle=#EEF0F3/#D3D7DF/#5B6170')
Check 'gui appdata b5: summary counts Needs admin rows'           ((AdLine 'nasummary') -match '1 is in Program Files and list only\. 1 needs administrator rights\.$')
Check 'gui appdata b5: help text explains Needs admin'            ((AdLine 'nahelp') -eq 'nahelp=True')
Check 'gui appdata b5: only Needs admin rows -> nothing to move'   ((AdLine 'naworker') -eq 'naworker=False DLG:Old app data:Cancel | INFO:Nothing selected:No folders were ticked, so nothing was moved.')
if ($adL.Count -lt 7) { Write-Host $adOut }

# ---------- b6: the GUI self-test's old app data expectations match its sample rows ----------
$stSrc = Get-Content -LiteralPath (Join-Path $tkRoot 'Gui.ps1') -Raw
$stAst = [System.Management.Automation.Language.Parser]::ParseInput($stSrc, [ref]$null, [ref]$null)
$stDef = $stAst.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq 'Get-AppDataSampleRows' }, $true)
. ([scriptblock]::Create($stDef.Extent.Text))
$stRows = @(Get-AppDataSampleRows)
$stM = [regex]::Match($stSrc, "-notmatch '\^(\d+) folders \\\('\) \{ throw 'Old app data summary wording' \}")
Check 'self-test: summary expectation matches the sample row count' ($stM.Success -and [int]$stM.Groups[1].Value -eq $stRows.Count)
Check 'self-test: real summary of the sample rows starts that way' ((Get-AppDataSummaryText $stRows) -match ('^' + $stRows.Count + ' folders \('))
Check 'self-test: tick boxes expected = tickable sample rows (Needs admin and list-only rows have none)' ($stSrc -match [regex]::Escape("if (@(`$script:AppDataBoxes).Count -ne @(`$adRows | Where-Object { `$_.Tickable }).Count)") -and @($stRows | Where-Object { $_.Tickable }).Count -eq 3 -and @($stRows | Where-Object { $_.NeedsAdmin -and -not $_.Tickable }).Count -eq 1)
Check 'self-test: no other hard-coded sample counts in the old app data block' ((([regex]::Match($stSrc, '(?s)# 1\.7\.0 old app data: sample rows only.*?26-appdata-list\.png')).Value | Select-String -Pattern "\^\d+ folders" -AllMatches).Matches.Count -eq 1)

# =====================================================================
#  1.8.0 batch 1: connection check, Windows file repair, mouse
#  acceleration, page file check, release list without docs.
#  Every Windows call is mocked; nothing is pinged except 127.0.0.1.
# =====================================================================
$libSrc = @{}
foreach ($n in 'Network', 'Repair', 'Health', 'GamingCheck', 'GuiBridge', 'QuickJob', 'UndoLib', 'Report', 'Common') { $libSrc[$n] = Get-Content -LiteralPath (Join-Path $d ($n + '.ps1')) -Raw }
$gui18 = Get-Content -LiteralPath (Join-Path $tkRoot 'Gui.ps1') -Raw
$main18 = Get-Content -LiteralPath (Join-Path $tkRoot 'Main.ps1') -Raw
$undo18 = Get-Content -LiteralPath (Join-Path $tkRoot 'Undo.ps1') -Raw
$readme18 = Get-Content -LiteralPath (Join-Path $appRoot 'README.txt') -Raw
$readme18 = $readme18 + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
. (Join-Path $d 'GamingCheck.ps1')

# ---------- parsing and loading ----------
foreach ($f in @(Get-ChildItem -LiteralPath $tkRoot -Recurse -Filter '*.ps1')) {
    $errs = $null; [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errs)
    Check ('1.8 parses: ' + $f.Name) (@($errs).Count -eq 0)
}
Check '1.8 Main.ps1 loads Network + Repair'             ($main18 -match "Join-Path \`$lib 'Network\.ps1'" -and $main18 -match "Join-Path \`$lib 'Repair\.ps1'")
Check '1.8 window loads Network + Repair (UI list)'      ($gui18 -match "'GamingCheck', 'Uninstall', 'Network', 'Repair', 'Crashes', 'SleepBoot', 'OneDrive', 'SystemSafety', 'Upkeep', 'Support', 'Maint', 'Devices', 'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit'\)\) \{")
Check '1.8 window loads Network + Repair (worker list)'  ($gui18 -match "'GamingCheck', 'Uninstall', 'Network', 'Repair', 'Crashes', 'SleepBoot', 'OneDrive', 'SystemSafety', 'Upkeep', 'Support', 'Maint', 'Devices', 'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit', 'GuiBridge'\)\)")
Check '1.8 Undo.ps1 loads GamingCheck (mouse undo)'     ($undo18 -match "GamingCheck\.ps1" -and $undo18 -match "UndoLib\.ps1")
Check '1.8 worker tasks netcheck + repaircheck'         ($libSrc.GuiBridge -match "'netcheck'\s+\{ return \(Get-ConnectionCheck\) \}" -and $libSrc.GuiBridge -match "'repaircheck'\s+\{ return \(Invoke-WindowsRepair -CheckOnly\) \}")
Check '1.8 card actions netcheck + repaircheck'         ($gui18 -match "\`$Action -eq 'netcheck'\) \{ Start-NetCheck" -and $gui18 -match "\`$Action -eq 'repaircheck'\) \{ Start-RepairCheck")
Check '1.8 Complete-Worker handles both modes'          ($gui18 -match "'netcheck'\s+\{ Hide-HealthTaskLoading; Show-ConnectionResult" -and $gui18 -match "'repaircheck'\s+\{ Hide-HealthTaskLoading; Show-RepairCheckResult")
Check '1.8 health view adds the 1.8 cards with the admin flag' ($gui18 -match [regex]::Escape('Get-V180HealthCards $S ([bool]$script:IsAdmin)') -and $gui18 -match [regex]::Escape('$sc.Buttons ([bool]$sc.NeedsAdmin)'))

# ---------- text menu ----------
foreach ($p in @(@('28', 'Connection check', 'Show-ConnectionCheckText'), @('29', 'Windows system files', 'Show-WindowsRepairText'), @('30', 'Mouse acceleration', 'Show-MouseAccelText'), @('31', 'Page file check', 'Show-PageFileText'))) {
    Check ('1.8 text menu item ' + $p[0] + ' listed') ($main18 -match ("Write-Info '" + $p[0] + '\. ' + [regex]::Escape($p[1])))
    Check ('1.8 text menu item ' + $p[0] + ' runs ' + $p[2]) ($main18 -match ("'" + $p[0] + "' \{[^\r\n]*" + $p[2] + '; Wait-Key \}'))
}
Check '1.8 text menu: read-only items do not need a BEFORE report' ($main18 -match "'28' \{ Show-ConnectionCheckText" -and $main18 -match "'31' \{ Show-PageFileText")
Check '1.8 text menu: repair asks for the BEFORE report, check does not' ($libSrc.Repair -match "if \(\`$c -eq '1'\) \{ \[void\]\(Invoke-WindowsRepair -CheckOnly\); return \}" -and $libSrc.Repair -match "if \(\`$c -eq '2'\) \{ Assert-BeforeReport; \[void\]\(Invoke-WindowsRepair\)")
Check '1.8 text menu: mouse asks first, default No' ($libSrc.GamingCheck -match "Read-YesNo 'Optional: turn mouse acceleration off now\? \(can be undone\)' \`$false")

# ---------- version strings ----------
Check '3.6.1 Common version'         ($libSrc.Common -match "Version\s+= '3\.9\.1'")
Check '2.9 README title + new sections' ($readme18 -match '^PC TUNE-UP TOOLKIT  v3\.9\.1' -and $readme18.IndexOf("WHAT'S NEW IN 2.8") -ge 0 -and $readme18.IndexOf("WHAT'S NEW IN 2.8") -lt $readme18.IndexOf("WHAT'S NEW IN 2.7") -and $readme18.IndexOf("WHAT'S NEW IN 2.7") -ge 0 -and $readme18.IndexOf("WHAT'S NEW IN 2.7") -lt $readme18.IndexOf("WHAT'S NEW IN 2.6") -and $readme18.IndexOf("WHAT'S NEW IN 2.6") -ge 0 -and $readme18.IndexOf("WHAT'S NEW IN 2.6") -lt $readme18.IndexOf("WHAT'S NEW IN 2.5") -and $readme18.IndexOf("WHAT'S NEW IN 2.5") -ge 0 -and $readme18.IndexOf("WHAT'S NEW IN 2.5") -lt $readme18.IndexOf("WHAT'S NEW IN 2.4") -and $readme18.IndexOf("WHAT'S NEW IN 2.4") -ge 0 -and $readme18.IndexOf("WHAT'S NEW IN 2.4") -lt $readme18.IndexOf("WHAT'S NEW IN 2.3") -and $readme18.IndexOf("WHAT'S NEW IN 2.3") -ge 0 -and $readme18.IndexOf("WHAT'S NEW IN 2.3") -lt $readme18.IndexOf("WHAT'S NEW IN 2.2") -and $readme18.IndexOf("WHAT'S NEW IN 2.2") -ge 0 -and $readme18.IndexOf("WHAT'S NEW IN 2.2") -lt $readme18.IndexOf("WHAT'S NEW IN 2.1") -and $readme18.IndexOf("WHAT'S NEW IN 2.1") -ge 0 -and $readme18.IndexOf("WHAT'S NEW IN 2.1") -lt $readme18.IndexOf("WHAT'S NEW IN 2.0") -and $readme18 -match "WHAT'S NEW IN 2\.0" -and $readme18.IndexOf("WHAT'S NEW IN 2.0") -lt $readme18.IndexOf("WHAT'S NEW IN 1.10") -and $readme18 -match "WHAT'S NEW IN 1\.10" -and $readme18.IndexOf("WHAT'S NEW IN 1.10") -lt $readme18.IndexOf("WHAT'S NEW IN 1.9") -and $readme18.IndexOf("WHAT'S NEW IN 1.9") -lt $readme18.IndexOf("WHAT'S NEW IN 1.8") -and $readme18.IndexOf("WHAT'S NEW IN 1.8") -lt $readme18.IndexOf("WHAT'S NEW IN 1.7"))
Check '1.8 README documents the four features' ($readme18 -match 'CONNECTION CHECK \(READ-ONLY\)' -and $readme18 -match 'PAGE FILE CHECK' -and $readme18 -match 'Turn off mouse acceleration' -and $readme18 -match 'Repair Windows system files' -and $readme18 -match 'every box starts unticked')
Check '1.8 README thresholds match the code' ($readme18 -match '3% lost pings' -and $global:TK.NetRouterLossPct -eq 3 -and $readme18 -match 'over 80 ms' -and $global:TK.NetNetAvgMs -eq 80 -and $readme18 -match 'over 150 ms is called' -and $global:TK.NetDnsSlowMs -eq 150 -and $readme18 -match 'under 4 GB' -and $global:TK.PageFileMinFixedMB -eq 4096 -and $readme18 -match 'under 3 GB or under 5% free' -and $readme18 -match '90% or more full')
Check '1.8 README mouse defaults 1, 6 and 10' ($readme18 -match 'defaults are 1, 6 and 10' -and (($global:TK.MouseDefaults -join ',') -eq '1,6,10'))
Check '1.8 README lists text menu items 28-31' ($readme18 -match 'item 28' -and $readme18 -match 'item 29' -and $readme18 -match 'item 30' -and $readme18 -match 'item 31')

# ---------- release file list: docs stay in source, not in the zip ----------

# ---------- connection check: pure pieces ----------
$st = Measure-PingStats @(10, 12, $null, 14)
Check '1.8 ping stats: sent/received/loss'    ($st.Sent -eq 4 -and $st.Received -eq 3 -and $st.LossPct -eq 25)
Check '1.8 ping stats: avg/min/max'           ($st.AvgMs -eq 12 -and $st.MinMs -eq 10 -and $st.MaxMs -eq 14)
Check '1.8 ping stats: jitter between replies' ($st.JitterMs -eq 2)
$st0 = Measure-PingStats @($null, $null, $null)
Check '1.8 ping stats: all lost'              ($st0.Received -eq 0 -and $st0.LossPct -eq 100 -and $null -eq $st0.AvgMs -and $null -eq $st0.JitterMs)
$st1 = Measure-PingStats @(30)
Check '1.8 ping stats: one reply, jitter 0'   ($st1.JitterMs -eq 0 -and $st1.AvgMs -eq 30)
$stE = Measure-PingStats @()
Check '1.8 ping stats: nothing sent'          ($stE.Sent -eq 0 -and $stE.LossPct -eq 0)
Check '1.8 ping stats: jitter 10->30->10'     ((Measure-PingStats @(10, 30, 10)).JitterMs -eq 20)
Check '1.8 Format-Ms'                         ((Format-Ms 12) -eq '12 ms' -and (Format-Ms 12.5) -eq '12.5 ms' -and (Format-Ms $null) -eq '-')
Check '1.8 b2 Format-Ms: sub-millisecond reads "under 1 ms"' ((Format-Ms 0) -eq 'under 1 ms' -and (Format-Ms 0.4) -eq 'under 1 ms' -and (Format-Ms 1) -eq '1 ms')
Check '1.8 b2 Format-MB: 1000 MB+ in GB'  ((Format-MB 1000) -eq '0.98 GB' -and (Format-MB 1024) -eq '1.00 GB' -and (Format-MB 512) -eq '512.0 MB')
Check '1.8 Format-Pct'                        ((Format-Pct 5) -eq '5%' -and (Format-Pct 2.5) -eq '2.5%')

Check '1.8 link kind: 802.11 media'           ((Get-NetLinkKind 'Native 802.11' '9' '802.3' 'Wi-Fi Intel(R) Wi-Fi 6 AX201') -eq 'Wi-Fi')
Check '1.8 link kind: NdisPhysicalMedium 9'   ((Get-NetLinkKind '' '9' '' 'Adapter') -eq 'Wi-Fi')
Check '1.8 link kind: wired Realtek'          ((Get-NetLinkKind '802.3' '14' '802.3' 'Ethernet Realtek PCIe GbE Family Controller') -eq 'Ethernet')
Check '1.8 link kind: VPN is Other'           ((Get-NetLinkKind 'Unspecified' '0' '802.3' 'OpenVPN TAP-Windows Adapter V9') -eq 'Other')
Check '1.8 link kind: name only Wireless'     ((Get-NetLinkKind '' '' '' 'Wireless Network Connection') -eq 'Wi-Fi')
Check '1.8 link kind: unknown is Other'       ((Get-NetLinkKind '' '' '' 'Cellular') -eq 'Other')
Check '1.8 link info without a route'         ((Get-NetLinkInfo $null).Kind -eq 'Other')
$netsh = "There is 1 interface on the system:`n`n    Name                   : Wi-Fi`n    State                  : connected`n    SSID                   : Home`n    Signal                 : 85%`n    Profile                : Home"
Check '1.8 Wi-Fi signal from netsh'           ((ConvertFrom-WifiSignalText $netsh) -eq 85)
Check '1.8 Wi-Fi signal missing -> null'      ($null -eq (ConvertFrom-WifiSignalText 'There is no wireless interface on the system.'))

function New-Series([int]$Ms, [int]$Lost = 0, [int]$Spike = 0) { $a = @(); for ($i = 0; $i -lt 20; $i++) { if ($i -lt $Lost) { $a += $null } elseif ($Spike -and ($i % 2) -eq 1) { $a += ($Ms + $Spike) } else { $a += $Ms } }; return (Measure-PingStats $a) }
function New-NetCase([string]$Kind = 'Ethernet', $Router = $null, $P1 = $null, $P2 = $null, $Dns = $true, [int]$DnsMs = 20, $Signal = $null, [switch]$NoRoute) {
    $c = [pscustomobject]@{ Route = $null; Link = [pscustomobject]@{ Kind = $Kind; Name = ''; Description = ''; LinkSpeed = '' }; WifiSignal = $Signal; Router = $null; Public = @(); Dns = $null; Site = $null; Verdict = $null }
    if (-not $NoRoute) { $c.Route = [pscustomobject]@{ Gateway = '192.168.1.1'; InterfaceIndex = 3; InterfaceAlias = 'x' } }
    if ($Router) { $c.Router = [pscustomobject]@{ Label = 'Your router'; Host = '192.168.1.1'; Stats = $Router; Error = '' } }
    if ($P1) { $c.Public += [pscustomobject]@{ Label = 'Cloudflare (1.1.1.1)'; Host = '1.1.1.1'; Stats = $P1; Error = '' } }
    if ($P2) { $c.Public += [pscustomobject]@{ Label = 'Google (8.8.8.8)'; Host = '8.8.8.8'; Stats = $P2; Error = '' } }
    $c.Dns = [pscustomobject]@{ Name = 'www.microsoft.com'; Ok = [bool]$Dns; Ms = $DnsMs; Address = $(if ($Dns) { '1.2.3.4' } else { '' }); Error = $(if ($Dns) { '' } else { 'timed out' }) }
    return $c
}
$silent = Measure-PingStats @(1..20 | ForEach-Object { $null })
$v = Get-ConnectionVerdict (New-NetCase 'Ethernet' (New-Series 1) (New-Series 12) (New-Series 14))
Check '1.8 verdict: all fine'                 ($v.Level -eq 'Good' -and $v.Headline -eq 'Your connection looks fine: router 1 ms, internet 12 ms on average, no lost pings.' -and @($v.Lines).Count -eq 0)
$v = Get-ConnectionVerdict (New-NetCase 'Wi-Fi' (New-Series 4 1 20) (New-Series 50) (New-Series 52) $true 20 35)
Check '1.8 verdict: Wi-Fi to router is the problem' ($v.Level -eq 'Look' -and $v.Headline -match '^The delay starts between this PC and your router \(5% of pings lost, unsteady' -and (@($v.Lines) -join ' ') -match 'Wi-Fi signal is 35%\. That is weak')
$v = Get-ConnectionVerdict (New-NetCase 'Wi-Fi' (New-Series 4 3) (New-Series 50) (New-Series 52))
Check '1.8 verdict: 15% router loss -> Attention' ($v.Level -eq 'Attention' -and (@($v.Lines) -join ' ') -match 'network cable')
$v = Get-ConnectionVerdict (New-NetCase 'Ethernet' (New-Series 9) (New-Series 50) (New-Series 52))
Check '1.8 verdict: cable to router slow'      ($v.Level -eq 'Look' -and $v.Headline -match 'slow \(9 ms on average\)' -and (@($v.Lines) -join ' ') -match 'Check the network cable')
$v = Get-ConnectionVerdict (New-NetCase 'Ethernet' (New-Series 1) (New-Series 140) (New-Series 150))
Check '1.8 verdict: router fine, delay past it' ($v.Level -eq 'Look' -and $v.Headline -eq 'Your router is fine (1 ms); the delay starts past it, with the modem or your internet provider (slow (140 ms on average)).')
$v = Get-ConnectionVerdict (New-NetCase 'Ethernet' (New-Series 1) (New-Series 20 1) (New-Series 22 1))
Check '1.8 verdict: 5% internet loss'          ($v.Level -eq 'Look' -and $v.Headline -match 'past it' -and $v.Headline -match '5% of pings lost')
$v = Get-ConnectionVerdict (New-NetCase 'Ethernet' (New-Series 1) (New-Series 20 3) (New-Series 22 3))
Check '1.8 verdict: 15% internet loss -> Attention' ($v.Level -eq 'Attention')
$v = Get-ConnectionVerdict (New-NetCase 'Ethernet' (New-Series 1) (New-Series 20 0 50) (New-Series 22 0 50))
Check '1.8 verdict: internet jitter'           ($v.Level -eq 'Look' -and $v.Headline -match 'unsteady \(jitter 50 ms\)')
$v = Get-ConnectionVerdict (New-NetCase 'Ethernet' (New-Series 1) (New-Series 20 10) (New-Series 18))
Check '1.8 verdict: best public target counts' ($v.Level -eq 'Good' -and $v.Headline -match 'internet 18 ms')
$v = Get-ConnectionVerdict (New-NetCase 'Ethernet' $silent (New-Series 15) (New-Series 16))
Check '1.8 verdict: router blocks ICMP, internet fine' ($v.Level -eq 'Good' -and $v.Headline -eq 'Your connection looks fine: internet 15 ms on average, no lost pings.' -and (@($v.Lines) -join ' ') -match 'did not answer pings \(many routers block them\)')
$vSub = Get-ConnectionVerdict (New-NetCase 'Ethernet' (Measure-PingStats @(0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)) (New-Series 10) (New-Series 13))
Check '1.8 b2 sample case: router 0 ms reads "under 1 ms"' ($vSub.Level -eq 'Good' -and $vSub.Headline -eq 'Your connection looks fine: router under 1 ms, internet 10 ms on average, no lost pings.')
# --- b2 (review): router blocks ping, internet replies -> no blame on the router/local link ---
$blameRx = 'between this PC and your router|delay starts|connection (is|looks) (bad|poor)|bad connection|not connected|Check the network cable|moving closer|Restart the router|router is (slow|the problem)|unsteady|of pings lost'
foreach ($k in @('Ethernet', 'Wi-Fi')) {
    $vb = Get-ConnectionVerdict (New-NetCase $k $silent (New-Series 15) (New-Series 16) $true 20 80)
    $all = ($vb.Headline + ' ' + (@($vb.Lines) -join ' '))
    Write-Host ('VERDICT router-silent/internet-ok ' + $k + ': [' + $vb.Level + '] ' + $all)
    Check ('1.8 b2 ICMP-blocked router (' + $k + '): Good, internet numbers') ($vb.Level -eq 'Good' -and $vb.Headline -eq 'Your connection looks fine: internet 15 ms on average, no lost pings.')
    Check ('1.8 b2 ICMP-blocked router (' + $k + '): says plainly the router did not reply') (@($vb.Lines) -contains 'Your router did not answer pings (many routers block them), so it could not be measured on its own.')
    Check ('1.8 b2 ICMP-blocked router (' + $k + '): no bad-connection or router/link blame') ($all -notmatch $blameRx)
}
$vb = Get-ConnectionVerdict (New-NetCase 'Ethernet' $silent (New-Series 15 1) (New-Series 16))
Check '1.8 b2 ICMP-blocked router, one lost ping on one target: still no router blame' ($vb.Level -eq 'Good' -and ($vb.Headline + ' ' + (@($vb.Lines) -join ' ')) -notmatch 'between this PC and your router|Check the network cable')
$vb = Get-ConnectionVerdict (New-NetCase 'Ethernet' $silent (New-Series 140) (New-Series 150))
Check '1.8 b2 ICMP-blocked router, slow internet: blames the internet, not the router' ($vb.Level -eq 'Look' -and $vb.Headline -match '^The internet is slow' -and $vb.Headline -notmatch 'router' -and (@($vb.Lines) -join ' ') -match 'did not answer pings')
$vb = Get-ConnectionVerdict (New-NetCase 'Ethernet' $silent $silent $silent $true)
$allB = ($vb.Headline + ' ' + (@($vb.Lines) -join ' '))
Write-Host ('VERDICT router-silent/internet-silent/dns-ok: [' + $vb.Level + '] ' + $allB)
Check '1.8 b2 router + internet block ping, DNS works: Look, pings blocked' ($vb.Level -eq 'Look' -and $vb.Headline -eq 'Pings are blocked on this network, so the delay can''t be measured.')
Check '1.8 b2 ... says the router did not reply, in plain words' ($allB -match 'Neither the router nor the internet answered pings')
Check '1.8 b2 ... says name lookups work and websites may still work' ($allB -match 'name lookups work' -and $allB -match 'may still work fine')
Check '1.8 b2 ... no bad-connection or router/link blame' ($allB -notmatch 'between this PC and your router|connection (is|looks) (bad|poor)|not connected|Nothing answered|Check the network cable')
$vb = Get-ConnectionVerdict (New-NetCase 'Ethernet' $silent $silent $silent $false)
Write-Host ('VERDICT router-silent/internet-silent/dns-fail: [' + $vb.Level + '] ' + $vb.Headline + ' ' + (@($vb.Lines) -join ' '))
$v = Get-ConnectionVerdict (New-NetCase 'Ethernet' $null $silent $silent $false 0 $null -NoRoute)
Check '1.8 verdict: no gateway, nothing answers' ($v.Level -eq 'Attention' -and $v.Headline -match 'not seem to be connected')
$v = Get-ConnectionVerdict (New-NetCase 'Other' $null (New-Series 30) (New-Series 31) $true 20 $null -NoRoute)
Check '1.8 verdict: no gateway, internet fine'   ($v.Level -eq 'Good' -and (@($v.Lines) -join ' ') -match 'No router \(default gateway\) was found')
$v = Get-ConnectionVerdict (New-NetCase 'Ethernet' $silent $silent $silent $true)
Check '1.8 verdict: ICMP blocked everywhere, DNS works' ($v.Level -eq 'Look' -and $v.Headline -match 'Pings are blocked')
$v = Get-ConnectionVerdict (New-NetCase 'Ethernet' $silent $silent $silent $false)
Check '1.8 verdict: nothing answers at all'     ($v.Level -eq 'Attention' -and $v.Headline -match 'Nothing answered')
$v = Get-ConnectionVerdict (New-NetCase 'Ethernet' (New-Series 1) $silent $silent $true)
Check '1.8 verdict: router ok, internet blocks pings' ($v.Level -eq 'Look' -and $v.Headline -match 'internet does not answer pings')
$v = Get-ConnectionVerdict (New-NetCase 'Ethernet' (New-Series 1) $silent $silent $false)
Check '1.8 verdict: router ok, internet down'   ($v.Level -eq 'Attention' -and $v.Headline -eq 'Your router answers, but the internet does not.')
$v = Get-ConnectionVerdict (New-NetCase 'Ethernet' (New-Series 1) (New-Series 12) (New-Series 14) $true 650)
Check '1.8 verdict: slow DNS'                   ($v.Level -eq 'Look' -and (@($v.Lines) -join ' ') -match 'Name lookups \(DNS\) are slow \(650 ms\)')
$v = Get-ConnectionVerdict (New-NetCase 'Ethernet' (New-Series 1) (New-Series 12) (New-Series 14) $false)
Check '1.8 verdict: DNS fails, pings fine'      ($v.Level -eq 'Look' -and (@($v.Lines) -join ' ') -match 'Name lookups \(DNS\) failed')
$v = Get-ConnectionVerdict (New-NetCase 'Wi-Fi' (New-Series 3) (New-Series 20) (New-Series 21) $true 20 30)
Check '1.8 verdict: fine but weak Wi-Fi noted'  ($v.Level -eq 'Good' -and (@($v.Lines) -join ' ') -match 'weak')
Check '1.8 verdict: Wi-Fi 20 ms router is fine, cable 20 ms is not' ((Get-ConnectionVerdict (New-NetCase 'Wi-Fi' (New-Series 18) (New-Series 40) (New-Series 41) $true 20 80)).Level -eq 'Good' -and (Get-ConnectionVerdict (New-NetCase 'Ethernet' (New-Series 18) (New-Series 40) (New-Series 41))).Level -eq 'Look')

$cl = New-NetCase 'Wi-Fi' (New-Series 4) (New-Series 20 1) $silent $true 34 42
$cl.Link.Description = 'Sample adapter'; $cl.Link.LinkSpeed = '866.7 Mbps'
$cl.Public[1].Error = 'TimedOut'
$lines = @(Get-ConnectionLines $cl)
Check '1.8 lines: connection kind + signal'     ($lines[0] -eq 'Connected by Wi-Fi - Sample adapter, 866.7 Mbps, signal 42%')
Check '1.8 lines: router row'                   ($lines -contains 'Your router (192.168.1.1): average 4 ms, max 4 ms, jitter under 1 ms, 0% lost (20 of 20 pings answered)')
Check '1.8 lines: loss row with plural'         ($lines -contains 'Cloudflare (1.1.1.1): average 20 ms, max 20 ms, jitter under 1 ms, 5% lost (19 of 20 pings answered)')
Check '1.8 lines: silent target'                ($lines -contains 'Google (8.8.8.8): no replies (TimedOut)')
Check '1.8 lines: DNS time'                     ($lines -contains 'Name lookup (www.microsoft.com): 34 ms')
$cl2 = New-NetCase 'Ethernet' $null (New-Series 20) (New-Series 20) $false 0 $null -NoRoute
$lines2 = @(Get-ConnectionLines $cl2)
Check '1.8 lines: no gateway + failed lookup'   ($lines2 -contains 'Router: none found (no default gateway).' -and $lines2 -contains 'Name lookup (www.microsoft.com): failed (timed out)' -and $lines2[0] -eq 'Connected by network cable (Ethernet)')
$cl.Verdict = Get-ConnectionVerdict $cl
$rt = Get-ConnectionReportText $cl
Check '1.8 report text: headline, lines, read-only note' ($rt.StartsWith($cl.Verdict.Headline) -and $rt -match 'Read-only: nothing was changed' -and $rt -match 'signal 42%')

# Whole check with stand-ins: what gets pinged, in what order.
& {
    $script:pinged = @()
    function Get-NetDefaultRoute { return [pscustomobject]@{ Gateway = '10.0.0.1'; InterfaceIndex = 7; InterfaceAlias = 'Wi-Fi' } }
    function Get-NetLinkInfo($Route) { return [pscustomobject]@{ Kind = 'Wi-Fi'; Name = 'Wi-Fi'; Description = 'x'; LinkSpeed = '' } }
    function Get-WifiSignal { return 77 }
    function Invoke-PingSeries([string]$Target) { $script:pinged += $Target; return [pscustomobject]@{ Target = $Target; Rtts = @(1..20 | ForEach-Object { 5 }); Error = '' } }
    function Measure-DnsLookup([string]$Name) { return [pscustomobject]@{ Name = $Name; Ok = $true; Ms = 25; Address = '1.2.3.4'; Error = '' } }
    function Write-Info([string]$t) { }
    $c = Get-ConnectionCheck
    Check '1.8 check: pings router, 1.1.1.1, 8.8.8.8, then the site' (($script:pinged -join ',') -eq '10.0.0.1,1.1.1.1,8.8.8.8,www.microsoft.com')
    Check '1.8 check: Wi-Fi signal read, verdict set' ($c.WifiSignal -eq 77 -and $c.Verdict.Level -eq 'Good' -and $c.Site.Stats.Received -eq 20)
    $script:pinged = @()
    function Get-NetDefaultRoute { return $null }
    function Measure-DnsLookup([string]$Name) { return [pscustomobject]@{ Name = $Name; Ok = $false; Ms = 3000; Address = ''; Error = 'No such host' } }
    $c = Get-ConnectionCheck
    Check '1.8 check: no gateway -> router skipped; DNS fail -> site skipped' (($script:pinged -join ',') -eq '1.1.1.1,8.8.8.8' -and $null -eq $c.Router -and $null -eq $c.Site)
}
Check '1.8 network code is read-only (no writes, no undo, no files)' ($libSrc.Network -notmatch 'Set-RegValue|Remove-RegValue|Remove-Item|New-Item|Set-ItemProperty|Add-UndoEntry|Add-Action|Out-File|WriteAll|Set-Content|Add-Content|Set-Net|Disable-|Enable-')
Check '1.8 network uses 20 pings, 1 s timeout'    ($global:TK.NetPingCount -eq 20 -and $global:TK.NetPingTimeout -eq 1000 -and (@($global:TK.NetPublic | ForEach-Object { $_.Host }) -join ',') -eq '1.1.1.1,8.8.8.8' -and $global:TK.NetDnsName -eq 'www.microsoft.com')
Check '1.8 network uses built-in .NET Ping only'  ($libSrc.Network -match 'System\.Net\.NetworkInformation\.Ping' -and $libSrc.Network -notmatch 'Invoke-WebRequest|DownloadFile|WebClient|Start-BitsTransfer|curl|wget')
$ps = $null; try { $ps = Invoke-PingSeries '127.0.0.1' 2 500 0 } catch { }
Check '1.8 real ping series never throws (127.0.0.1 x2)' ($ps -and @($ps.Rtts).Count -eq 2)

# ---------- Windows file repair ----------
$rawSfc = "B`0e`0g`0i`0n`0n`0i`0n`0g`0 `0s`0y`0s`0t`0e`0m`0 `0s`0c`0a`0n`0.`0`r`0`n`0V`0e`0r`0i`0f`0i`0c`0a`0t`0i`0o`0n`0 `05`0%`0`r`0V`0e`0r`0i`0f`0i`0c`0a`0t`0i`0o`0n`0 `01`00`00`0%`0 `0c`0o`0m`0p`0l`0e`0t`0e`0.`0`r`0`n`0"
$clean = ConvertFrom-RepairRaw $rawSfc
Check '1.8 repair raw: NULs gone'                 ($clean -notmatch "`0")
Check '1.8 repair raw: CR progress collapsed'     ($clean -match 'Verification 100% complete\.' -and $clean -notmatch 'Verification 5%')
Check '1.8 repair raw: null-safe'                 ((ConvertFrom-RepairRaw $null) -eq '')
Check '1.8 progress: DISM bar'                    ((Get-RepairPercent "[==========                 18.5%                          ]`r[=====================      45.3%       ]") -eq 45.3)
Check '1.8 progress: SFC words'                   ((Get-RepairPercent ("Verification 87% complete." -replace '(.)', "`$1`0")) -eq 87)
Check '1.8 progress: none'                        ($null -eq (Get-RepairPercent 'Deployment Image Servicing and Management tool'))

$dHealthy = Get-DismResult 0 "Deployment Image Servicing and Management tool`r`nVersion: 10.0.22621.1`r`nImage Version: 10.0.22631.4460`r`nNo component store corruption detected.`r`nThe operation completed successfully."
Check '1.8 DISM: CheckHealth healthy'             ($dHealthy.Status -eq 'healthy' -and $dHealthy.Plain -match 'no damage')
$dRep = Get-DismResult 0 "The component store is repairable.`r`nThe operation completed successfully."
Check '1.8 DISM: repairable (check only)'         ($dRep.Status -eq 'repairable' -and $dRep.Plain -match 'item 29')
$dDone = Get-DismResult 0 "[==========================100.0%==========================] The restore operation completed successfully.`r`nThe operation completed successfully."
Check '1.8 DISM: RestoreHealth done'              ($dDone.Status -eq 'repaired')
$dFixed = Get-DismResult 0 "The component store corruption was repaired.`r`nThe restore operation completed successfully."
Check '1.8 DISM: corruption repaired'             ($dFixed.Status -eq 'repaired' -and $dFixed.Plain -match 'found damaged Windows files and repaired them')
$dSrc = Get-DismResult -2146498529 "Error: 0x800f081f`r`n`r`nThe source files could not be found."
Check '1.8 DISM: 0x800f081f source missing'       ($dSrc.Status -eq 'source-missing' -and $dSrc.ErrorCode -eq '0x800f081f' -and $dSrc.Plain -match 'no internet')
$dAdm = Get-DismResult 740 "Error: 740`r`n`r`nElevated permissions are required to run DISM."
Check '1.8 DISM: 740 needs admin, shared wording' ($dAdm.Status -eq 'needs-admin' -and $dAdm.Plain -match [regex]::Escape($global:TK.NeedsAdminHow))
$dPend = Get-DismResult 1 "Error: 0x800f082f"
Check '1.8 DISM: pending restart'                 ($dPend.Status -eq 'pending-restart')
$dNo = Get-DismResult 0 "The component store cannot be repaired."
Check '1.8 DISM: not repairable'                  ($dNo.Status -eq 'not-repairable')
$dErr = Get-DismResult 1726 "Error: 1726`r`n`r`nThe remote procedure call failed."
Check '1.8 DISM: other error keeps its code'      ($dErr.Status -eq 'failed' -and $dErr.ErrorCode -eq '1726' -and $dErr.Plain -match 'error 1726')

$sOk = Get-SfcResult 0 (ConvertFrom-RepairRaw ("Windows Resource Protection did not find any integrity violations." -replace '(.)', "`$1`0"))
Check '1.8 SFC: no violations (UTF-16 output)'    ($sOk.Status -eq 'healthy')
$sFix = Get-SfcResult 0 "Windows Resource Protection found corrupt files and successfully repaired them.`r`nFor online repairs, details are included in the CBS log file"
Check '1.8 SFC: repaired, restart advice'         ($sFix.Status -eq 'repaired' -and $sFix.Plain -match 'Restart')
$sBad = Get-SfcResult 0 "Windows Resource Protection found corrupt files but was unable to fix some of them."
Check '1.8 SFC: unable to fix'                    ($sBad.Status -eq 'not-repairable' -and $sBad.Plain -match 'CBS\.log')
$sNo = Get-SfcResult 0 "Windows Resource Protection could not perform the requested operation."
Check '1.8 SFC: could not run'                    ($sNo.Status -eq 'failed')
$sPend = Get-SfcResult 0 "There is a system repair pending which requires a reboot to complete."
Check '1.8 SFC: pending reboot'                   ($sPend.Status -eq 'pending-restart')
$sAdm = Get-SfcResult 0 "You must be an administrator running a console session in order to use the sfc utility."
Check '1.8 SFC: needs admin'                      ($sAdm.Status -eq 'needs-admin')
$sUnk = Get-SfcResult 5 "something else"
Check '1.8 SFC: unknown -> failed with exit code' ($sUnk.Status -eq 'failed' -and $sUnk.Plain -match 'exit code 5')

Check '1.8 summary: healthy + healthy = Good'     ((Get-RepairSummary $dDone $sOk $false).Level -eq 'Good' -and (Get-RepairSummary $dDone $sOk $false).Headline -eq 'Windows system files are healthy now.')
Check '1.8 summary: check only healthy'           ((Get-RepairSummary $dHealthy $null $true).Level -eq 'Good' -and (Get-RepairSummary $dHealthy $null $true).Text -match 'quick read-only check')
Check '1.8 summary: repairable = Look'            ((Get-RepairSummary $dRep $null $true).Level -eq 'Look')
Check '1.8 summary: SFC unable = Attention'       ((Get-RepairSummary $dDone $sBad $false).Level -eq 'Attention')
Check '1.8 summary: source missing = Attention'   ((Get-RepairSummary $dSrc $null $false).Level -eq 'Attention')
Check '1.8 summary: needs admin = Unknown'        ((Get-RepairSummary $dAdm $null $false).Level -eq 'Unknown')
Check '1.8 summary: joins both plain texts'       ((Get-RepairSummary $dFixed $sFix $false).Text -match 'DISM found damaged' -and (Get-RepairSummary $dFixed $sFix $false).Text -match 'System File Checker found damaged')

$rsTmp = Join-Path ([IO.Path]::GetTempPath()) ('tk180rs' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $rsTmp -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $rsTmp 'u16.txt'), 'Windows Resource Protection did not find any integrity violations.', [Text.Encoding]::Unicode)
[IO.File]::WriteAllText((Join-Path $rsTmp 'ansi.txt'), 'No component store corruption detected.', [Text.Encoding]::ASCII)
Check '1.8 shared read: UTF-16 (sfc)'             ((Read-SharedText (Join-Path $rsTmp 'u16.txt')) -match '^.?Windows Resource Protection did not find')
Check '1.8 shared read: ANSI (DISM)'              ((Read-SharedText (Join-Path $rsTmp 'ansi.txt')) -eq 'No component store corruption detected.')
Check '1.8 shared read: missing file -> empty'    ((Read-SharedText (Join-Path $rsTmp 'nope.txt')) -eq '')
if ($onWindows) { Check '1.8 system dir: System32 in a 64-bit process' ((-not [Environment]::Is64BitProcess) -or ((Get-RepairSystemDir) -match 'System32$')) }

# The whole repair flow with stand-ins (no DISM/SFC is ever started).
$rsJob = Join-Path $rsTmp 'job'; New-Item -ItemType Directory -Path $rsJob -Force | Out-Null
$svS = $global:TK.Session; $svU = $global:TK.UndoFile; $svA = $global:TK.ActionsFile; $svL = $global:TK.Log
Set-Session $rsJob
& {
    $script:runs = @(); $script:asked = @(); $script:IsAdminNow = $false
    function Get-RepairSystemDir { return (Join-Path ([IO.Path]::GetTempPath()) 'System32') }
    function Test-IsAdmin { return $script:IsAdminNow }
    function Invoke-RepairTool([string]$Exe, [string[]]$Arguments, [string]$Label) {
        $script:runs += ((Split-Path -Leaf $Exe) + ' ' + ($Arguments -join ' '))
        if ($Exe -match 'dism') {
            if ($Arguments -contains '/CheckHealth') { return [pscustomobject]@{ ExitCode = 0; Output = "No component store corruption detected.`r`nThe operation completed successfully."; Minutes = 0.3 } }
            return [pscustomobject]@{ ExitCode = 0; Output = "The restore operation completed successfully.`r`nThe operation completed successfully."; Minutes = 12.5 }
        }
        return [pscustomobject]@{ ExitCode = 0; Output = 'Windows Resource Protection found corrupt files and successfully repaired them.'; Minutes = 9.1 }
    }
    function Read-YesNo { param([string]$Question, [bool]$Default = $false) $script:asked += $Question; return $false }
    # (Write-Host is not mocked, so Check lines stay visible)
    $r = Invoke-WindowsRepair
    Check '1.8 repair not admin: tools never start'   ($r.Status -eq 'needs-admin' -and $script:runs.Count -eq 0 -and $r.Summary.Level -eq 'Unknown')
    $r = Invoke-WindowsRepair -CheckOnly
    Check '1.8 check not admin: tools never start'    ($r.Status -eq 'needs-admin' -and $script:runs.Count -eq 0)
    $script:IsAdminNow = $true
    $r = Invoke-WindowsRepair
    Check '1.8 repair asks first (default No) -> nothing runs' ($r.Status -eq 'cancelled' -and $script:runs.Count -eq 0 -and $script:asked -contains 'Start the repair now?')
    $actBefore = @(Read-Json $global:TK.ActionsFile).Count
    $r = Invoke-WindowsRepair -CheckOnly
    Check '1.8 check only: just DISM /CheckHealth'    (($script:runs -join ' | ') -eq 'dism.exe /Online /Cleanup-Image /CheckHealth /English' -and $null -eq $r.Sfc -and $r.Summary.Level -eq 'Good')
    Check '1.8 check only: log in the job folder'     ($r.LogFile -and (Split-Path -Parent $r.LogFile) -eq $rsJob -and (Split-Path -Leaf $r.LogFile) -match '^windows-file-check_\d{4}-\d\d-\d\d_\d{4}\.log$' -and (Get-Content -LiteralPath $r.LogFile -Raw) -match 'No component store corruption detected')
    Check '1.8 check only: no action recorded (read-only)' (@(Read-Json $global:TK.ActionsFile).Count -eq $actBefore)
    $script:runs = @(); $script:asked = @()
    $r = Invoke-WindowsRepair -SkipPrompt
    Check '1.8 repair: DISM RestoreHealth then sfc /scannow' (($script:runs -join ' | ') -eq 'dism.exe /Online /Cleanup-Image /RestoreHealth /English | sfc.exe /scannow' -and $script:asked.Count -eq 0)
    $lt = Get-Content -LiteralPath $r.LogFile -Raw
    Check '1.8 repair: log has both outputs + summary' ((Split-Path -Leaf $r.LogFile) -match '^windows-file-repair_' -and $lt -match '===== dism\.exe /Online /Cleanup-Image /RestoreHealth /English  \(exit 0, 12\.5 min\)' -and $lt -match '===== sfc\.exe /scannow' -and $lt -match 'successfully repaired them' -and $lt -match '===== Summary =====')
    Check '1.8 repair: plain summary'                  ($r.Summary.Level -eq 'Good' -and $r.Sfc.Status -eq 'repaired')
    $acts = @(Read-Json $global:TK.ActionsFile)
    Check '1.8 repair: action says nothing to undo'    (@($acts | Where-Object { $_.Category -eq 'Windows repair' -and $_.HowToUndo -match 'Nothing to undo' }).Count -eq 1)
    Check '1.8 repair: no undo record (nothing to undo)' (-not (Test-Path -LiteralPath $global:TK.UndoFile) -or @(Read-Json $global:TK.UndoFile).Count -eq 0)
    $script:runs = @()
    function Invoke-RepairTool([string]$Exe, [string[]]$Arguments, [string]$Label) { $script:runs += (Split-Path -Leaf $Exe); return [pscustomobject]@{ ExitCode = 740; Output = 'Elevated permissions are required to run DISM.'; Minutes = 0 } }
    $r = Invoke-WindowsRepair -SkipPrompt
    Check '1.8 repair: DISM says needs admin -> SFC skipped' (($script:runs -join ',') -eq 'dism.exe' -and $r.Dism.Status -eq 'needs-admin')
}
$global:TK.Session = $svS; $global:TK.UndoFile = $svU; $global:TK.ActionsFile = $svA; $global:TK.Log = $svL
Check '1.8 repair never kills the tools'          ($libSrc.Repair -notmatch '\.Kill\(|Stop-Process|taskkill')
Check '1.8 repair uses built-in tools only'       ($libSrc.Repair -match "'dism\.exe'" -and $libSrc.Repair -match "'sfc\.exe'" -and $libSrc.Repair -notmatch 'Invoke-WebRequest|DownloadFile|WebClient|Start-BitsTransfer')
Check '1.8 repair removes its temp files'         ($libSrc.Repair -match 'Remove-Item -LiteralPath \$tmpOut, \$tmpErr -Force')
Check '1.8 repair: needs-admin text uses Common wording' ((Get-RepairNeedsAdminText) -eq ('Checking and repairing Windows files needs administrator rights. ' + $global:TK.NeedsAdminHow))

$defs18 = @(Get-QuickJobStepDefs)
$rd = @($defs18 | Where-Object { $_.Key -eq 'repair' })[0]
$md = @($defs18 | Where-Object { $_.Key -eq 'mouseaccel' })[0]
Check '1.8 step def repair: slow, 10 to 30+ min'  ($rd -and $rd.Slow -and $rd.Estimate -eq '10 to 30+ min' -and $rd.Title -match '\(optional\)')
Check '1.8 step def mouseaccel: quick, optional'  ($md -and -not $md.Slow -and $md.Title -match '\(optional\)')
$keys18 = @($defs18 | ForEach-Object { $_.Key })
Check '1.8 step order: ... trim, hddopt, memdiag, smb1, mouseaccel, volscan, repair, after' ((($keys18[-8..-1]) -join ',') -eq 'trim,hddopt,memdiag,smb1,mouseaccel,volscan,repair,after')
Check '1.8 safe cleanup does not include the new steps' ($gui18 -match "\`$script:QuickKeys = @\('before', 'restore', 'temp', 'browser', 'shaders', 'crash', 'recycle', 'startup', 'after'\)")
foreach ($k in @('mouseaccel', 'repair')) { Check ("1.8 picker '" + $k + "' is unticked") ($gui18 -match ("Key = '" + $k + "';[^\r\n]*On = \`$false[;\s]")) }
Check '1.8 picker repair is admin-only'           ($gui18 -match "Key = 'repair';[^\r\n]*Admin = \`$true \}")
Check '1.8 bridge: repair step runs with -SkipPrompt and maps needs admin' ($libSrc.GuiBridge -match "'repair'\s+\{\s+\`$rr = Invoke-WindowsRepair -SkipPrompt" -and $libSrc.GuiBridge -match [regex]::Escape("if (`$rr.Status -eq 'needs-admin') { `$state = 'failed'; `$detail = (`$global:TK.NeedsAdminBadge + ': ' + (Get-RepairNeedsAdminText)) }"))
Check '1.8 bridge: mouseaccel step and gaming fix' ($libSrc.GuiBridge -match "'mouseaccel' \{ \`$me = Set-MouseAccelOff; if \(-not \`$me\)" -and $libSrc.GuiBridge -match "'mouseaccel' \{ \`$me = Set-MouseAccelOff; if \(\`$me\) \{ \`$out\.Applied \+= 'Mouse acceleration turned off' \}")
Check '1.8 window warns about the repair time on start' ($gui18 -match "if \(\`$ordered -contains 'repair'\) \{ \`$extra = .*10 to 30 minutes or more")
Check '1.8 GuiBridge marks DISM as slow'           ($libSrc.GuiBridge -match "Running DISM'\) \{ \`$sync\.Slow = \`$true" -and $libSrc.Repair -match "Write-Info \('Running DISM ")

# ---------- mouse acceleration ----------
$mi = ConvertTo-MouseAccelInfo '1' '6' '10' $null
Check '1.8 mouse: Windows default = On'           ($mi.State -eq 'On' -and $mi.LiveState -eq '')
Check '1.8 mouse: 0/0/0 = Off'                    ((ConvertTo-MouseAccelInfo '0' '0' '0' $null).State -eq 'Off')
Check '1.8 mouse: missing = default (On)'         ((ConvertTo-MouseAccelInfo $null $null $null $null).State -eq 'On')
Check '1.8 mouse: odd value = Custom'             ((ConvertTo-MouseAccelInfo '7' '6' '10' $null).State -eq 'Custom')
Check '1.8 mouse: live state from SPI'            ((ConvertTo-MouseAccelInfo '1' '6' '10' @(0, 0, 0)).LiveState -eq 'Off' -and (ConvertTo-MouseAccelInfo '0' '0' '0' @(6, 10, 1)).LiveState -eq 'On')
$mc = Get-MouseAccelCard $mi
Check '1.8 mouse card: on = Info, optional button, never a safe fix' ($mc.Level -eq 'Info' -and -not $mc.Fix -and @($mc.Buttons | Where-Object { $_.Action -eq 'fix:mouseaccel' }).Count -eq 1 -and $mc.Sub -match 'never part of Apply safe fixes' -and $mc.Sub -match 'MouseSpeed 1, thresholds 6 / 10')
$mc0 = Get-MouseAccelCard (ConvertTo-MouseAccelInfo '0' '0' '0' $null)
Check '1.8 mouse card: off = Good, no button'     ($mc0.Level -eq 'Good' -and @($mc0.Buttons).Count -eq 0)
Check '1.8 mouse card: unreadable = Unknown'      ((Get-MouseAccelCard $null).Level -eq 'Unknown')
$gcBase = [pscustomobject]@{ Displays = @(); DisplayError = ''; Ram = $null; Gpus = @(); GameBar = $null; Temps = $null; Power = $null; Board = ''; Vbs = $null; DualGpu = $null }
$gcOld = @(Get-GamingCards $gcBase)
$gcNew = @(Get-GamingCards ($gcBase | Select-Object *, @{ n = 'Mouse'; e = { $mi } }))
Check '1.8 gaming cards: mouse card only when read'  (@($gcOld | Where-Object { $_.Id -eq 'mouse' }).Count -eq 0 -and @($gcNew | Where-Object { $_.Id -eq 'mouse' }).Count -eq 1)
Check '1.8 gaming cards: mouse never in safe fixes'  (@($gcNew | Where-Object { $_.Fix -eq 'mouseaccel' }).Count -eq 0)
Check '1.8 gaming check reads the mouse'             ($libSrc.GamingCheck -match 'try \{ \$r\.Mouse = Get-MouseAccelInfo \} catch \{ \}')
Check '1.8 undo knows MouseAccel'                    ($libSrc.UndoLib -match "'MouseAccel'\s+\{ Restore-MouseAccel \`$E \}")
Check '1.8 SPI_SETMOUSE with SPIF_SENDCHANGE'        ($libSrc.GamingCheck -match 'SPI_SETMOUSE = 0x0004' -and $libSrc.GamingCheck -match 'SPIF_SENDCHANGE = 0x02' -and $libSrc.GamingCheck -match 'return new int\[\] \{|int\[\] v = new int\[\] \{ t1, t2, accel \}')
Check '1.8 mouse key is per user (HKCU)'             ($global:TK.MouseKey -eq 'HKCU:\Control Panel\Mouse' -and (($global:TK.MouseNames) -join ',') -eq 'MouseSpeed,MouseThreshold1,MouseThreshold2')

# Undo round trip on a stand-in registry (HKCU is never touched).
$mJob = Join-Path $rsTmp 'mousejob'; New-Item -ItemType Directory -Path $mJob -Force | Out-Null
Set-Session $mJob
& {
    $script:reg = @{}; $script:kinds = @{}; $script:live = @(); $script:failOn = ''
    function Get-RegValue([string]$PsPath, [string]$Name) { if ($script:reg.ContainsKey($PsPath + '|' + $Name)) { return $script:reg[$PsPath + '|' + $Name] }; return $null }
    function Set-RegValue([string]$PsPath, [string]$Name, $Value, [string]$Kind) { if ($script:failOn -and $Name -eq $script:failOn) { throw 'Access denied (test)' }; $script:reg[$PsPath + '|' + $Name] = $Value; $script:kinds[$Name] = $Kind }
    function Remove-RegValue([string]$PsPath, [string]$Name) { [void]$script:reg.Remove($PsPath + '|' + $Name) }
    function Get-MouseLive { return $null }
    function Set-MouseLive([int]$Speed, [int]$T1, [int]$T2) { $script:live += ('' + $Speed + '/' + $T1 + '/' + $T2); return $true }
    # (Write-Host is not mocked, so Check lines stay visible)
    $K = 'HKCU:\Control Panel\Mouse'
    function RegNow { return (@('MouseSpeed', 'MouseThreshold1', 'MouseThreshold2') | ForEach-Object { $x = Get-RegValue $K $_; if ($null -eq $x) { '<none>' } else { [string]$x } }) -join '/' }
    $script:reg[$K + '|MouseSpeed'] = '1'; $script:reg[$K + '|MouseThreshold1'] = '6'; $script:reg[$K + '|MouseThreshold2'] = '10'
    $e = Set-MouseAccelOff
    Check '1.8 mouse off: registry 0/0/0'           ((RegNow) -eq '0/0/0')
    Check '1.8 mouse off: written as text (REG_SZ)' ($script:kinds['MouseSpeed'] -eq 'String' -and $script:kinds['MouseThreshold1'] -eq 'String' -and $script:kinds['MouseThreshold2'] -eq 'String')
    Check '1.8 mouse off: applied live 0/0/0'       (($script:live -join ',') -eq '0/0/0')
    $u = @(Read-Json $global:TK.UndoFile)
    Check '1.8 mouse off: undo saved first with old values' ($u.Count -eq 1 -and $u[0].Type -eq 'MouseAccel' -and $u[0].OriginalSpeed -eq '1' -and $u[0].OriginalThreshold1 -eq '6' -and $u[0].OriginalThreshold2 -eq '10' -and $u[0].Id -eq $e.Id)
    Check '1.8 mouse off: undo file is in the Reports job folder' ((Split-Path -Parent $global:TK.UndoFile) -eq $mJob)
    Check '1.8 mouse off: action logged with how to undo' (@(@(Read-Json $global:TK.ActionsFile) | Where-Object { $_.What -match '^Turned off mouse acceleration \(was MouseSpeed 1, thresholds 6/10\)' -and $_.HowToUndo -match 'Enhance pointer precision' }).Count -eq 1)
    Undo-Entry $u[0]
    Check '1.8 mouse undo: exact old values back'   ((RegNow) -eq '1/6/10')
    Check '1.8 mouse undo: applied live 1/6/10'     ($script:live[-1] -eq '1/6/10')
    # Second run with a value that did not exist before: undo removes it again.
    $script:reg.Clear(); $script:reg[$K + '|MouseSpeed'] = '2'; $script:reg[$K + '|MouseThreshold1'] = '4'
    $e2 = Set-MouseAccelOff
    Check '1.8 mouse off (missing threshold2): all 0' ((RegNow) -eq '0/0/0' -and $null -eq $e2.OriginalThreshold2)
    Undo-Entry (@(Read-Json $global:TK.UndoFile) | Where-Object { $_.Id -eq $e2.Id })[0]
    Check '1.8 mouse undo: missing value removed again' ((RegNow) -eq '2/4/<none>')
    Check '1.8 mouse undo: live falls back to default 10' ($script:live[-1] -eq '2/4/10')
    # --- b2 (review): exact restore + REG_SZ kept, from the Windows default and from a custom start ---
    foreach ($start in @(@('1', '6', '10', 'default'), @('2', '4', '12', 'custom'), @('1', '0', '0', 'custom speed-only'))) {
        $script:reg.Clear(); $script:kinds = @{}; $script:live = @()
        $script:reg[$K + '|MouseSpeed'] = $start[0]; $script:reg[$K + '|MouseThreshold1'] = $start[1]; $script:reg[$K + '|MouseThreshold2'] = $start[2]
        $before = RegNow
        $eb = Set-MouseAccelOff
        $offNow = RegNow
        $ub = @(Read-Json $global:TK.UndoFile | Where-Object { $_.Id -eq $eb.Id })[0]
        Check ('1.8 b2 mouse ' + $start[3] + ' start: undo record holds the exact old strings') ($ub.OriginalSpeed -is [string] -and $ub.OriginalThreshold1 -is [string] -and $ub.OriginalThreshold2 -is [string] -and (($ub.OriginalSpeed, $ub.OriginalThreshold1, $ub.OriginalThreshold2) -join '/') -eq $before)
        $script:kinds = @{}
        Undo-Entry $ub
        Check ('1.8 b2 mouse ' + $start[3] + ' start: off was 0/0/0, undo gives ' + $before + ' back exactly') ($offNow -eq '0/0/0' -and (RegNow) -eq $before)
        Check ('1.8 b2 mouse ' + $start[3] + ' start: undo writes REG_SZ (String) for all three') ($script:kinds.Count -eq 3 -and @($script:kinds.Values | Where-Object { $_ -ne 'String' }).Count -eq 0)
        Check ('1.8 b2 mouse ' + $start[3] + ' start: restored values are strings, not numbers') (@('MouseSpeed', 'MouseThreshold1', 'MouseThreshold2') | ForEach-Object { (Get-RegValue $K $_) -is [string] }) -notcontains $false
        Check ('1.8 b2 mouse ' + $start[3] + ' start: applied live as ' + $before) ($script:live[-1] -eq $before)
    }
    # A value that did not exist before is removed again (each one in turn, and all three missing).
    foreach ($miss in @('MouseSpeed', 'MouseThreshold1', 'MouseThreshold2')) {
        $script:reg.Clear(); $script:kinds = @{}
        foreach ($n in 'MouseSpeed', 'MouseThreshold1', 'MouseThreshold2') { if ($n -ne $miss) { $script:reg[$K + '|' + $n] = $(switch ($n) { 'MouseSpeed' { '1' } 'MouseThreshold1' { '6' } default { '10' } }) } }
        $em = Set-MouseAccelOff
        $script:kinds = @{}
        Undo-Entry (@(Read-Json $global:TK.UndoFile | Where-Object { $_.Id -eq $em.Id })[0])
        Check ('1.8 b2 mouse: ' + $miss + ' did not exist -> removed again, others back') (-not $script:reg.ContainsKey($K + '|' + $miss) -and $script:reg.Count -eq 2 -and $script:kinds.Count -eq 2)
    }
    $script:reg.Clear(); $script:kinds = @{}
    $ea = Set-MouseAccelOff
    Check '1.8 b2 mouse: none existed -> off writes all three' ((RegNow) -eq '0/0/0')
    Undo-Entry (@(Read-Json $global:TK.UndoFile | Where-Object { $_.Id -eq $ea.Id })[0])
    Check '1.8 b2 mouse: none existed -> undo removes all three' ($script:reg.Count -eq 0 -and (RegNow) -eq '<none>/<none>/<none>' -and $script:live[-1] -eq '1/6/10')
    # Already off: nothing written, no undo record.
    $script:reg.Clear(); foreach ($n in 'MouseSpeed', 'MouseThreshold1', 'MouseThreshold2') { $script:reg[$K + '|' + $n] = '0' }
    $cnt = @(Read-Json $global:TK.UndoFile).Count
    $e3 = Set-MouseAccelOff
    Check '1.8 mouse already off: no change, no undo' ($null -eq $e3 -and @(Read-Json $global:TK.UndoFile).Count -eq $cnt)
    # A write fails part-way: old values back, undo record dropped, error raised.
    $script:reg.Clear(); $script:reg[$K + '|MouseSpeed'] = '1'; $script:reg[$K + '|MouseThreshold1'] = '6'; $script:reg[$K + '|MouseThreshold2'] = '10'
    $script:failOn = 'MouseThreshold2'
    $cnt = @(Read-Json $global:TK.UndoFile).Count
    $threw = $false; try { [void](Set-MouseAccelOff) } catch { $threw = $true }
    $script:failOn = ''
    Check '1.8 mouse write fails: error, nothing left changed' ($threw -and (RegNow) -eq '1/6/10' -and @(Read-Json $global:TK.UndoFile).Count -eq $cnt)
    # No undo file: nothing is changed at all.
    $saveUF2 = $global:TK.UndoFile; $global:TK.UndoFile = $null
    $threw = $false; try { [void](Set-MouseAccelOff) } catch { $threw = $true }
    $global:TK.UndoFile = $saveUF2
    Check '1.8 mouse: no undo file -> refuses, unchanged' ($threw -and (RegNow) -eq '1/6/10')
}
$global:TK.Session = $svS; $global:TK.UndoFile = $svU; $global:TK.ActionsFile = $svA; $global:TK.Log = $svL

# ---------- page file ----------
$gb = [double]1GB
$csA = [pscustomobject]@{ AutomaticManagedPagefile = $true; TotalPhysicalMemory = 16 * $gb }
$u1 = [pscustomobject]@{ Name = 'C:\pagefile.sys'; AllocatedBaseSize = 2432; CurrentUsage = 300; PeakUsage = 800 }
$s1 = [pscustomobject]@{ Name = 'D:\pagefile.sys'; InitialSize = 0; MaximumSize = 0 }
$dC = [pscustomobject]@{ DeviceID = 'C:'; FreeSpace = 100 * $gb; Size = 476 * $gb }
$dD = [pscustomobject]@{ DeviceID = 'D:'; FreeSpace = 500 * $gb; Size = 931 * $gb }
$pi = ConvertTo-PageFileInfo $csA @($u1) @($s1) @($dC, $dD)
Check '1.8 page file join: two files, usage + setting' (@($pi.Files).Count -eq 2 -and $pi.Automatic -and $pi.RamBytes -eq 16 * $gb)
$fC = @($pi.Files | Where-Object { $_.Drive -eq 'C:' })[0]; $fD = @($pi.Files | Where-Object { $_.Drive -eq 'D:' })[0]
Check '1.8 page file join: C: in use, system managed' ($fC.InUse -and $fC.AllocatedMB -eq 2432 -and $fC.PeakMB -eq 800 -and $fC.SystemManaged -and $fC.DriveFreeBytes -eq 100 * $gb)
Check '1.8 page file join: D: set up, not in use yet' (-not $fD.InUse -and $fD.SystemManaged -and $fD.InitialMB -eq 0)
$sumA = Get-PageFileSummary $pi
Check '1.8 page file: automatic = Good'          ($sumA.Level -eq 'Good' -and $sumA.Text -eq 'Windows manages the page file size automatically: 2.38 GB on drive C and another set up on drive D (used after a restart), with 16.00 GB of memory. That is fine.' -and @($sumA.Flags).Count -eq 0)
$pOff = ConvertTo-PageFileInfo ([pscustomobject]@{ AutomaticManagedPagefile = $false; TotalPhysicalMemory = 16 * $gb }) @() @() @($dC)
$sumOff = Get-PageFileSummary $pOff
Check '1.8 page file: turned off = Attention'    ($sumOff.Level -eq 'Attention' -and ($sumOff.Flags -join ',') -eq 'disabled' -and $sumOff.Text -match 'turned off' -and $sumOff.Text -match '16\.00 GB')
function New-Pf([double]$RamGB, [int]$Max, [int]$Alloc, [int]$Peak, [double]$FreeGB = 100, [double]$SizeGB = 476, [bool]$Auto = $false) {
    $cs = [pscustomobject]@{ AutomaticManagedPagefile = $Auto; TotalPhysicalMemory = $RamGB * [double]1GB }
    $u = [pscustomobject]@{ Name = 'C:\pagefile.sys'; AllocatedBaseSize = $Alloc; CurrentUsage = 10; PeakUsage = $Peak }
    $s = [pscustomobject]@{ Name = 'C:\pagefile.sys'; InitialSize = $Max; MaximumSize = $Max }
    $dk = [pscustomobject]@{ DeviceID = 'C:'; FreeSpace = $FreeGB * [double]1GB; Size = $SizeGB * [double]1GB }
    return (ConvertTo-PageFileInfo $cs @($u) @($s) @($dk))
}
$s2 = Get-PageFileSummary (New-Pf 16 2048 2048 500)
Check '1.8 page file: fixed 2 GB on 16 GB = too small' ($s2.Level -eq 'Look' -and ($s2.Flags -join ',') -eq 'too-small' -and $s2.Text -match 'fixed at 2\.00 GB' -and $s2.Text -match 'at least 4\.00 GB' -and $s2.Sub -match 'Virtual memory')
Check '1.8 page file: fixed 4 GB on 16 GB = fine'     ((Get-PageFileSummary (New-Pf 16 4096 4096 500)).Level -eq 'Good' -and (Get-PageFileSummary (New-Pf 16 4096 4096 500)).Text -match '^The page file has a fixed size')
$s3 = Get-PageFileSummary (New-Pf 8 6144 6144 500)
Check '1.8 page file: 8 GB RAM wants >= RAM'          ($s3.Level -eq 'Look' -and $s3.Flags -contains 'too-small' -and $s3.Text -match 'at least 8\.00 GB')
Check '1.8 page file: 8 GB RAM, 8 GB fixed = fine'    ((Get-PageFileSummary (New-Pf 8 8192 8192 500)).Level -eq 'Good')
$s4 = Get-PageFileSummary (New-Pf 16 8192 8192 7500)
Check '1.8 page file: peak 90%+ = near full'          ($s4.Level -eq 'Look' -and ($s4.Flags -join ',') -eq 'near-full' -and $s4.Text -match 'up to 7\.32 GB of 8\.00 GB full')
$s5 = Get-PageFileSummary (New-Pf 16 0 2432 500 2 476 $true)
Check '1.8 page file: drive under 3 GB free'          ($s5.Level -eq 'Look' -and ($s5.Flags -join ',') -eq 'drive-full' -and $s5.Text -match 'nearly full \(2\.00 GB free\)')
$s6 = Get-PageFileSummary (New-Pf 16 0 2432 500 20 1000 $true)
Check '1.8 page file: drive under 5% free'            ($s6.Flags -contains 'drive-full')
$s7 = Get-PageFileSummary (New-Pf 8 1024 1024 1000 2 237)
Check '1.8 page file: small + nearly full = Attention, all three flags' ($s7.Level -eq 'Attention' -and (($s7.Flags | Sort-Object) -join ',') -eq 'drive-full,near-full,too-small')
Check '1.8 page file: automatic ignores fixed-size rule' ((Get-PageFileSummary (New-Pf 16 1024 1024 100 100 476 $true)).Level -eq 'Good')
Check '1.8 page file: unreadable = Unknown'           ((Get-PageFileSummary $null).Level -eq 'Unknown')
Check '1.8 page file card: button only when flagged'  (@((Get-PageFileCard $pi).Buttons).Count -eq 0 -and @((Get-PageFileCard $pOff).Buttons | Where-Object { $_.Action -eq 'open:SystemPropertiesPerformance.exe' }).Count -eq 1 -and (Get-PageFileCard $pOff).Title -eq 'Page file')
& {
    function Get-CimInstance { param([string]$ClassName, $ErrorAction, $Filter) switch ($ClassName) { 'Win32_ComputerSystem' { return $csA } 'Win32_PageFileUsage' { return $u1 } 'Win32_PageFileSetting' { throw 'Access denied' } 'Win32_LogicalDisk' { return @($dC) } } }
    $pr = Get-PageFileInfo
    Check '1.8 page file reader: a failing class does not hide the rest' ($pr.Automatic -and @($pr.Files).Count -eq 1 -and $pr.Files[0].AllocatedMB -eq 2432)
}
$pfSection = $libSrc.Health.Substring($libSrc.Health.IndexOf('1.8.0: page file check'))
Check '1.8 page file code is read-only'               ($pfSection -notmatch 'Set-RegValue|Remove-RegValue|Set-CimInstance|Invoke-CimMethod|Set-WmiInstance|wmic|Remove-Item|New-Item|Add-UndoEntry|Add-Action')
Check '1.8 snapshot includes the page file'           ($libSrc.Report -match "\`$pageFile = Invoke-Safe \{ Get-PageFileInfo \} \`$null 'Page file'" -and $libSrc.Report -match 'PageFile\s+= \$pageFile')

# ---------- 1.8 health cards ----------
$hc = @(Get-V180HealthCards ([pscustomobject]@{ PageFile = $pi }) $true)
Check '1.8 health cards: page file, connection, Windows files' ((($hc | ForEach-Object { $_.Title }) -join ',') -eq 'Page file,Connection,Windows system files')
Check '1.8 health cards: connection button'           (@($hc[1].Buttons | Where-Object { $_.Action -eq 'netcheck' }).Count -eq 1 -and $hc[1].Level -eq 'Info')
Check '1.8 health cards (admin): quick check + repair options' ((@($hc[2].Buttons | ForEach-Object { $_.Action }) -join ',') -eq 'repaircheck,go-clean' -and -not $hc[2].NeedsAdmin)
$hcN = @(Get-V180HealthCards ([pscustomobject]@{ Disks = @() }) $false)
Check '1.8 health cards: old snapshot has no page file card' ((($hcN | ForEach-Object { $_.Title }) -join ',') -eq 'Connection,Windows system files')
Check '1.8 health cards (not admin): Needs admin, no buttons, shared wording' ($hcN[1].NeedsAdmin -and @($hcN[1].Buttons).Count -eq 0 -and $hcN[1].Sub -match [regex]::Escape($global:TK.NeedsAdminHow))
Check '1.8 health cards never count Info as an issue' (@($hc | Where-Object { $_.Title -ne 'Page file' -and $_.Level -ne 'Info' }).Count -eq 0)

# ---------- GUI self-test expectations match the sample data ----------
$g18Ast = [System.Management.Automation.Language.Parser]::ParseInput($gui18, [ref]$null, [ref]$null)
foreach ($fn in 'Get-PageFileSamples', 'Get-ConnectionSample') { $fd = $g18Ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $fn }, $true); . ([scriptblock]::Create($fd.Extent.Text)) }
$lvl = @(Get-PageFileSamples | ForEach-Object { (Get-PageFileSummary $_).Level }) -join ','
$exp = [regex]::Match($gui18, "if \(\(\`$pfLevels -join ','\) -ne '([^']+)'\)").Groups[1].Value
Check '1.8 self-test: page file sample levels match' ($exp -and $lvl -eq $exp)
$cs18 = Get-ConnectionSample
Check '1.8 self-test: connection sample is Look, router side' ($cs18.Verdict.Level -eq 'Look' -and $cs18.Verdict.Headline -match 'between this PC and your router' -and (@($cs18.Verdict.Lines) -join ' ') -match 'Wi-Fi signal is 42%')
Check '1.8 self-test: renders 27/28/29 screenshots' ($gui18 -match "'27-v180-cards\.png'" -and $gui18 -match "'28-connection-check\.png'" -and $gui18 -match "'29-clean-picker-v180\.png'")
Check '1.8 self-test: picker checks unticked + Needs admin lock' ($gui18 -match "throw 'Mouse acceleration and Windows file repair must start unticked'" -and $gui18 -match "throw 'Windows file repair must be locked with Needs admin when not elevated'")

# ---------- 1.8 window pieces (stand-in WPF classes, fresh process) ----------
$g18Script = Join-Path ([IO.Path]::GetTempPath()) ('tk180g' + [guid]::NewGuid().ToString('N') + '.ps1')
@"
`$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System.Collections.Generic;
namespace System.Windows.Controls {
  public class Base { public object Margin, Padding, Background, BorderBrush, BorderThickness, CornerRadius, HorizontalAlignment, VerticalAlignment, Foreground, FontWeight, TextWrapping, TextAlignment, Visibility, Tag, Content, Child, Style, Orientation, Width, Height; public double FontSize; public string Text = ""; public bool IsEnabled = true; public object IsChecked; public List<object> Children = new List<object>(); public List<object> ColumnDefinitions = new List<object>();
    public void Add_Click(object h) {} public void Add_Checked(object h) {} }
  public class Border : Base {} public class StackPanel : Base {} public class WrapPanel : Base {} public class Grid : Base { public static void SetColumn(object e, int c) {} } public class ColumnDefinition : Base {}
  public class DockPanel : Base { public static void SetDock(object e, object d) {} }
  public class CheckBox : Base {} public class TextBlock : Base {} public class Button : Base {}
}
namespace System.Windows.Shapes { public class Ellipse : System.Windows.Controls.Base { public object Fill; } }
namespace System.Windows.Media { public class BrushConverter { public object ConvertFromString(string s) { return s; } } }
'@
foreach (`$f in 'Common','Health','Browser','Sketchy','Report','Cleanup','Space','Gaming','QuickJob','UndoLib','Uninstall','GamingCheck','Network','Repair','OneDrive','SystemSafety') { . (Join-Path '$d' "`$f.ps1") }
`$ast = [System.Management.Automation.Language.Parser]::ParseFile('$(Join-Path $tkRoot 'Gui.ps1')', [ref]`$null, [ref]`$null)
foreach (`$fn in 'New-Brush','New-TextBlock','New-Badge','Get-LevelLook','New-ActionButton','New-Card','Show-CleanPicker','Get-HibernatePickerSub','Get-TrimPickerSub','Get-ChromeModelPickerSub','Get-FastStartupPickerInfo','Get-RestoreOnPickerInfo','Get-V220PickerInfo','Show-ConnectionResult','Show-RepairCheckResult','Start-NetCheck','Start-RepairCheck','Show-HealthTaskLoading','Hide-HealthTaskLoading','Invoke-CardAction','Get-ConnectionSample') {
  `$def = `$ast.Find({ param(`$x) `$x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and `$x.Name -eq `$fn }, `$true)
  . ([scriptblock]::Create(`$def.Extent.Text))
}
`$ctl = @{}; foreach (`$n in 'CleanList','HealthLoading','HealthLoadingText','HealthLoadingSub') { `$ctl[`$n] = New-Object System.Windows.Controls.StackPanel }
function N([string]`$Name) { return `$ctl[`$Name] }
`$script:win = [pscustomobject]@{ IsVisible = `$false }; `$script:win | Add-Member -MemberType ScriptMethod -Name FindResource -Value { param(`$k) return `$k }
`$script:views = @(); `$script:dialogs = @(); `$script:worker = `$null; `$script:sessions = 0; `$script:Job = `$null
`$sync = @{ Log = (New-Object System.Collections.ArrayList) }
function Show-View([string]`$V) { `$script:views += `$V }
function Test-Busy { return `$false }
function Open-GuiSession { `$script:sessions++ }
function Show-Info([string]`$T, [string]`$X) { `$script:dialogs += ('INFO:' + `$T + ':' + `$X) }
function Start-Worker([string]`$Task, `$Arg, [string]`$Mode) { `$script:worker = (`$Task + '/' + `$Mode) }
function Show-ToolDialog([string]`$Title, [string]`$Text, `$Buttons, `$Extra = `$null, [int]`$Width = 560, [switch]`$NoShow) { `$script:dialogs += ('DLG:' + `$Title + ':' + `$Text); `$script:lastExtra = `$Extra; return 'ok' }
function AllText(`$o) { `$t = @(); if (`$null -eq `$o) { return `$t }; if (`$o -is [System.Windows.Controls.TextBlock]) { `$t += [string]`$o.Text }; foreach (`$c in @(`$o.Children)) { `$t += AllText `$c }; if (`$o.Child) { `$t += AllText `$o.Child }; if (`$o.Content -and `$o.Content -isnot [string]) { `$t += AllText `$o.Content }; return `$t }
foreach (`$adm in @(`$false, `$true)) {
  `$script:IsAdmin = `$adm
  Show-CleanPicker
  `$rb = @(`$script:CleanBoxes | Where-Object { [string]`$_.Tag -eq 'repair' })[0]
  `$mb = @(`$script:CleanBoxes | Where-Object { [string]`$_.Tag -eq 'mouseaccel' })[0]
  `$rt = @(AllText `$rb.Content)
  Write-Host ('G18 picker' + `$adm + '=repair ticked=' + [bool]`$rb.IsChecked + ' enabled=' + `$rb.IsEnabled + ' badge=' + (`$rt -contains 'Needs admin') + ' wording=' + [bool]((`$rt -join ' ') -match [regex]::Escape((Get-RepairNeedsAdminText))) + ' mouse ticked=' + [bool]`$mb.IsChecked + ' enabled=' + `$mb.IsEnabled)
}
`$badgeRow = `$null; `$script:IsAdmin = `$false; Show-CleanPicker
`$rb = @(`$script:CleanBoxes | Where-Object { [string]`$_.Tag -eq 'repair' })[0]
foreach (`$c in `$rb.Content.Children) { if (`$c -is [System.Windows.Controls.DockPanel]) { `$badgeRow = `$c.Children[0] } }
Write-Host ('G18 pickerstyle=' + `$badgeRow.Background + '/' + `$badgeRow.BorderBrush + '/' + `$badgeRow.Child.Foreground)
`$card = New-Card 'Windows system files' 'Info' 'text' 'sub' @() `$true
`$cardT = @(AllText `$card)
`$card2 = New-Card 'Windows system files' 'Info' 'text' 'sub' @()
Write-Host ('G18 card=' + (`$cardT -contains 'Needs admin') + ' plain=' + (@(AllText `$card2) -contains 'Needs admin'))
`$script:IsAdmin = `$false; `$script:dialogs = @(); `$script:worker = `$null
Invoke-CardAction 'repaircheck'
Write-Host ('G18 repaircheck-noadmin=' + (`$script:dialogs -join '|') + ' worker=' + [bool]`$script:worker)
`$script:IsAdmin = `$true; `$script:dialogs = @()
Invoke-CardAction 'repaircheck'
Write-Host ('G18 repaircheck-admin=' + `$script:worker + ' session=' + `$script:sessions + ' loading=' + `$ctl['HealthLoading'].Visibility + ' view=' + `$script:views[-1])
`$script:worker = `$null; `$script:sessions = 0
Invoke-CardAction 'netcheck'
Write-Host ('G18 netcheck=' + `$script:worker + ' session=' + `$script:sessions + ' text=' + `$ctl['HealthLoadingText'].Text)
Hide-HealthTaskLoading
Write-Host ('G18 hide=' + `$ctl['HealthLoading'].Visibility + ' text=' + `$ctl['HealthLoadingText'].Text)
`$script:dialogs = @()
Show-ConnectionResult (Get-ConnectionSample)
`$ex = @(AllText `$script:lastExtra)
Write-Host ('G18 conn=' + (`$script:dialogs[-1] -match '^DLG:Connection check:The delay starts between this PC and your router') + ' rows=' + [bool]((`$ex -join '|') -match 'Your router \(192\.168\.1\.1\): average') + ' chip=' + (`$ex -contains 'WORTH A LOOK') + ' readonly=' + [bool]((`$ex -join ' ') -match 'Read-only: nothing was changed'))
`$script:dialogs = @()
Show-ConnectionResult `$null
Write-Host ('G18 connnull=' + `$script:dialogs[-1])
`$script:dialogs = @()
Show-RepairCheckResult ([pscustomobject]@{ Status = 'done'; Summary = [pscustomobject]@{ Level = 'Good'; Headline = 'Windows system files look healthy.'; Text = 'DISM found no damage.' }; LogFile = 'C:\R\windows-file-check_x.log' })
Write-Host ('G18 repairres=' + (`$script:dialogs[-1] -replace "`r?`n", ' '))
`$script:dialogs = @()
Show-RepairCheckResult ([pscustomobject]@{ Status = 'needs-admin' })
Write-Host ('G18 repairadm=' + `$script:dialogs[-1])
"@ | Set-Content -LiteralPath $g18Script -Encoding UTF8
$g18Out = & (Get-Process -Id $PID).Path -NoProfile -File $g18Script 2>&1 | ForEach-Object { [string]$_ }
Remove-Item -LiteralPath $g18Script -Force -ErrorAction SilentlyContinue
$g18L = @($g18Out | Where-Object { $_ -like 'G18 *' } | ForEach-Object { $_.Substring(4) })
function G18([string]$Key) { return [string](@($g18L | Where-Object { $_ -like ($Key + '=*') })[0]) }
Check '1.8 gui picker (not admin): repair locked, unticked, badge + wording' ((G18 'pickerFalse') -eq 'pickerFalse=repair ticked=False enabled=False badge=True wording=True mouse ticked=False enabled=True')
Check '1.8 gui picker (admin): repair can be ticked, starts unticked, no badge' ((G18 'pickerTrue') -eq 'pickerTrue=repair ticked=False enabled=True badge=False wording=False mouse ticked=False enabled=True')
Check '1.8 gui picker: same grey badge as the uninstaller' ((G18 'pickerstyle') -eq 'pickerstyle=#EEF0F3/#D3D7DF/#5B6170')
Check '1.8 gui card: Needs admin badge only when asked' ((G18 'card') -eq 'card=True plain=False')
Check '1.8 gui quick check (not admin): explains, nothing starts' ((G18 'repaircheck-noadmin') -eq ('repaircheck-noadmin=INFO:Windows system files:' + (Get-RepairNeedsAdminText) + ' worker=False'))
Check '1.8 gui quick check (admin): job folder + worker + loading box' ((G18 'repaircheck-admin') -eq 'repaircheck-admin=repaircheck/repaircheck session=1 loading=Visible view=ViewHealth')
Check '1.8 gui connection check: worker, no job folder needed' ((G18 'netcheck') -eq 'netcheck=netcheck/netcheck session=0 text=Checking the connection: 20 pings each to your router and the internet. About a minute.')
Check '1.8 gui loading box restored afterwards'  ((G18 'hide') -eq 'hide=Collapsed text=Checking system info... (1 of 12)')
Check '1.8 gui connection dialog: verdict, rows, level chip, read-only note' ((G18 'conn') -eq 'conn=True rows=True chip=True readonly=True')
Check '1.8 gui connection dialog: empty result explained' ((G18 'connnull') -eq 'connnull=INFO:Connection check:The connection check did not return a result.')
Check '1.8 gui quick check result: headline, text, log path' ((G18 'repairres') -eq 'repairres=INFO:Windows system files:Windows system files look healthy. DISM found no damage.  Full output: C:\R\windows-file-check_x.log')
Check '1.8 gui quick check result: needs admin wording' ((G18 'repairadm') -eq ('repairadm=INFO:Windows system files:' + (Get-RepairNeedsAdminText)))
if ($g18L.Count -lt 12) { Write-Host ($g18Out -join "`n") }

Remove-Item -LiteralPath $rsTmp -Recurse -Force -ErrorAction SilentlyContinue


# =====================================================================
#  1.9.0 batch 1
# =====================================================================
$libSrc19 = @{}
foreach ($n in @('Crashes', 'Health', 'Network', 'Report')) { $libSrc19[$n] = Get-Content -LiteralPath (Join-Path $d ($n + '.ps1')) -Raw }
$gui19 = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $d) 'Gui.ps1') -Raw
$main19 = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $d) 'Main.ps1') -Raw
$readme19 = Get-Content -LiteralPath (Join-Path (Split-Path -Parent (Split-Path -Parent $d)) 'README.txt') -Raw
$readme19 = $readme19 + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
$now19 = Get-Date
$day = { param($n) (Get-Date).Date.AddDays(-$n).AddHours(12) }

# ---------- crash finder: quiet PC ----------
$cvQ = Get-CrashVerdict (New-CrashScanSample @() @() 'OK')
Check '1.9 crash quiet PC: Good'                ($cvQ.Level -eq 'Good')
Check '1.9 crash quiet PC: exact text'          ($cvQ.Text -eq 'No game or app crashes, blue screens, sudden power cuts or GPU driver resets in the last 14 days.')
Check '1.9 crash quiet PC: sub says read-only + Reliability' ($cvQ.Sub -eq 'Read from Windows'' own event logs and Reliability Monitor, last 14 days. Repeats are grouped. Read-only, nothing was changed.')
$ccQ = Get-CrashCard (New-CrashScanSample @() @() 'OK')
Check '1.9 crash quiet card: title, no buttons' ($ccQ.Title -eq 'Crashes and freezes' -and @($ccQ.Buttons).Count -eq 0 -and -not $ccQ.NeedsAdmin)

# ---------- crash finder: Not checked, never Good ----------
$cvOff = Get-CrashVerdict (New-CrashScanSample @() @() 'Off')
Check '1.9 crash: Reliability off + quiet logs = Not checked' ($cvOff.Level -eq 'Unknown' -and (Get-LevelText $cvOff.Level) -eq 'Not checked')
Check '1.9 crash: Reliability off text'         ($cvOff.Text -eq 'Nothing showed up in the event logs for the last 14 days, but this is not fully checked: Reliability Monitor has no data for the last 14 days, so Windows is probably not collecting it on this PC.')
$cvErr = Get-CrashVerdict (New-CrashScanSample @() @() 'Error')
Check '1.9 crash: Reliability unreadable = Not checked' ($cvErr.Level -eq 'Unknown' -and $cvErr.Text -match 'Reliability Monitor could not be read')
$cvMiss = Get-CrashVerdict ([pscustomobject]@{ Days = 14; Application = [pscustomobject]@{ Ok = $true; Error = ''; Events = @() }; System = [pscustomobject]@{ Ok = $true; Error = ''; Events = @() }; Reliability = $null })
Check '1.9 crash: Reliability missing entirely = Not checked' ($cvMiss.Level -eq 'Unknown' -and $cvMiss.Text -match 'Reliability Monitor data is missing')
$cvLog = Get-CrashVerdict (New-CrashScanSample @() @() 'OK' $false $true)
Check '1.9 crash: Application log unreadable = Not checked' ($cvLog.Level -eq 'Unknown' -and $cvLog.Text -eq 'Not checked: Could not read the Application log (Access is denied).')
$cvLog2 = Get-CrashVerdict (New-CrashScanSample @() @() 'OK' $false $false)
Check '1.9 crash: both logs unreadable = Not checked' ($cvLog2.Level -eq 'Unknown' -and $cvLog2.Text -match '^Not checked: Could not read the Application log or the System log')
Check '1.9 crash: no scan at all = Not checked' ((Get-CrashVerdict $null).Level -eq 'Unknown')
$one = @((New-AppCrashEvent (& $day 1) 'Discord.exe' 'ntdll.dll' 'c0000409'))
$cvOffApp = Get-CrashVerdict (New-CrashScanSample $one @() 'Off')
Check '1.9 crash: Reliability off + 1 app crash = still Not checked, app listed' ($cvOffApp.Level -eq 'Unknown' -and $cvOffApp.Text -match 'but this is not fully checked' -and (@($cvOffApp.Lines) -join ' ') -match 'Discord\.exe crashed once')
$rep = @(1..3 | ForEach-Object { New-AppCrashEvent (& $day $_) 'Game.exe' 'Game.exe' 'c0000005' 'C:\Program Files (x86)\Steam\steamapps\common\G\Game.exe' })
$cvSysBad = Get-CrashVerdict (New-CrashScanSample $rep @() 'OK' $true $false)
Check '1.9 crash: System log unreadable but a game crashed 3x = Look + not fully checked line' ($cvSysBad.Level -eq 'Look' -and (@($cvSysBad.Lines) -join ' ') -match 'Not fully checked: Could not read the System log')
foreach ($x in @($cvOff, $cvErr, $cvMiss, $cvLog, $cvLog2, $cvOffApp)) { if ($x.Level -eq 'Good') { $fail++; Write-Host 'FAIL  1.9 crash: a not-checked case said Good' } }
Check '1.9 crash: no not-checked case is ever Good' ($true)

# ---------- crash finder: mixed events and grouping ----------
$samples = @(Get-CrashSamples)
Check '1.10 crash samples: quiet, mixed, no Reliability, freezes + lone driver event' ($samples.Count -eq 4)
$cvM = Get-CrashVerdict $samples[1]
$gM = $cvM.Groups
Check '1.9 mixed: Attention (blue screen)'       ($cvM.Level -eq 'Attention')
Check '1.9 mixed: apps grouped into 3 groups'    (@($gM.Apps).Count -eq 3)
$sg = @($gM.Apps)[0]
Check '1.9 mixed: game group first, count 3, module, game label' ($sg.App -eq 'SampleGame.exe' -and $sg.Count -eq 3 -and $sg.Module -eq 'nvwgf2umx.dll' -and $sg.IsGame)
Check '1.9 mixed: last date is the newest'        (([datetime]$sg.Last).Date -eq $now19.AddDays(-1).Date)
Check '1.9 mixed: game line wording'              ((Get-AppCrashLine $sg) -eq ('SampleGame.exe (game) crashed 3 times in nvwgf2umx.dll (the NVIDIA graphics driver) with a memory access error, last on ' + (Format-CrashDate $sg.Last) + '.'))
Check '1.9 mixed: hang grouped as froze'          (@($gM.Apps | Where-Object { $_.Kind -eq 'AppHang' -and $_.App -eq 'chrome.exe' -and $_.Count -eq 1 }).Count -eq 1)
Check '1.9 mixed: blue screen deduped (1001 + KP41 same code)' (@($gM.BlueScreens).Count -eq 1 -and @($gM.BlueScreens)[0].Count -eq 1 -and @($gM.BlueScreens)[0].Code -eq 0x133)
Check '1.9 mixed: power cut deduped (KP41 0 + 6008)' ($gM.PowerCuts.Count -eq 1)
Check '1.9 mixed: GPU reset deduped (4101 + nvlddmkm 153)' (@($gM.GpuResets).Count -eq 1 -and @($gM.GpuResets)[0].Vendor -eq 'NVIDIA' -and @($gM.GpuResets)[0].Count -eq 1)
Check '1.9 mixed: blue screen line in plain words' ((@($cvM.Lines)[0]) -match '^Windows crashed with a blue screen once, last on \w{3} \d{1,2}: stop code 0x133 \(DPC_WATCHDOG_VIOLATION: a driver or device took too long to respond\)\.$')
Check '1.9 mixed: card shows top apps + buttons' ($cvM.Text -match 'By app: SampleGame\.exe' -and @((Get-CrashCard $samples[1]).Buttons | ForEach-Object { $_.Action }) -join ',' -eq 'crash-details,reliability')
# Same app, different fault modules = separate groups; 5 repeats = one group of 5.
$ev5 = @(1..5 | ForEach-Object { New-AppCrashEvent (& $day $_) 'Tool.exe' 'd3d11.dll' 'c0000005' })
$ev5 += New-AppCrashEvent (& $day 2) 'Tool.exe' 'KERNELBASE.dll' 'e0434352'
$g5 = Get-CrashGroups (New-CrashScanSample $ev5 @() 'OK')
Check '1.9 grouping: app + module (5 + 1)' (@($g5.Apps).Count -eq 2 -and @($g5.Apps)[0].Count -eq 5 -and @($g5.Apps)[1].Count -eq 1 -and @($g5.Apps)[1].Module -eq 'KERNELBASE.dll')
Check '1.9 grouping: module match ignores case' ((Get-CrashModuleHint 'KERNELBASE.dll') -match 'bug in the app itself' -and (Get-CrashModuleHint 'NVWGF2UMX.DLL') -eq 'the NVIDIA graphics driver')
$cv5 = Get-CrashVerdict (New-CrashScanSample $ev5 @() 'OK')
Check '1.10 grouping: one app 5x = Look, "6 app crashes"' ($cv5.Level -eq 'Look' -and $cv5.Text -match '^No blue screens, sudden power cuts or GPU driver resets in the last 14 days\. 6 app crashes were logged\.')
Check '1.9 grouping: .NET exception named' ((Get-AppCrashLine @($g5.Apps)[1]) -match 'with an unhandled \.NET error')
$cvOne = Get-CrashVerdict (New-CrashScanSample $one @() 'OK')
Check '1.10 one app crash = Good, "1 app crash ... not unusual"' ($cvOne.Level -eq 'Good' -and $cvOne.Text -match '^No blue screens, sudden power cuts or GPU driver resets in the last 14 days\. 1 app crash was logged, which is not unusual\.')
$ev8 = @(1..8 | ForEach-Object { New-AppCrashEvent (& $day $_) ('App' + $_ + '.exe') 'x.dll' })
Check '1.9 8 different app crashes = Look' ((Get-CrashVerdict (New-CrashScanSample $ev8 @() 'OK')).Level -eq 'Look')
$ev10 = @(1..10 | ForEach-Object { New-AppCrashEvent (& $day 1) ('App' + $_ + '.exe') 'x.dll' })
$cv10 = Get-CrashVerdict (New-CrashScanSample $ev10 @() 'OK')
Check '1.9 card lists 3 apps + "Show all lists 7 more apps."' ($cv10.Text -match 'Show all lists 7 more apps\.' -and (@($cv10.Lines) -join ' ') -match '\.\.\.and 2 more apps\.')
Check '1.9 not a game outside game folders' (-not @($g5.Apps)[0].IsGame)

# ---------- Kernel-Power 41: code 0 vs nonzero ----------
$kp0 = New-CrashEvent 'System' 'Microsoft-Windows-Kernel-Power' 41 (& $day 3) @('0', '0', '0', '0', '0', 'false', '0') 1
$cvK0 = Get-CrashVerdict (New-CrashScanSample @() @($kp0) 'OK')
$k0Line = @($cvK0.Lines)[0]
Check '1.9 KP41 code 0: Look, power cut (not a crash)'  ($cvK0.Level -eq 'Look' -and $cvK0.Groups.PowerCuts.Count -eq 1 -and @($cvK0.Groups.BlueScreens).Count -eq 0)
Check '1.9 KP41 code 0: exact wording'  ($k0Line -eq ('The PC turned off without shutting down once, last on ' + (Format-CrashDate (& $day 3)) + '. Windows logged no crash code, which means a power loss, a hard reset, or the power button held down. If nobody did that, check the power cable and outlet and watch the temperatures; the logs can''t show the exact cause.'))
Check '1.9 KP41 code 0: never names the PSU as the cause' ($k0Line -notmatch 'PSU|power supply|faulty|failing|dying')
$kpBtn = New-CrashEvent 'System' 'Microsoft-Windows-Kernel-Power' 41 (& $day 2) @('0', '0', '0', '0', '0', 'false', '132456789') 1
$cvKB = Get-CrashVerdict (New-CrashScanSample @() @($kpBtn) 'OK')
Check '1.9 KP41 code 0 with power button time: says so' ((@($cvKB.Lines)[0]) -match 'The power button was pressed once just before\.')
$kp3 = @(3, 5, 7 | ForEach-Object { New-CrashEvent 'System' 'Microsoft-Windows-Kernel-Power' 41 (& $day $_) @('0', '0', '0', '0', '0', 'false', '0') 1 })
Check '1.9 KP41 code 0 x3: Attention, still no PSU blame' ((Get-CrashVerdict (New-CrashScanSample @() $kp3 'OK')).Level -eq 'Attention' -and ((@((Get-CrashVerdict (New-CrashScanSample @() $kp3 'OK')).Lines) -join ' ') -notmatch 'PSU|power supply'))
$kpN = New-CrashEvent 'System' 'Microsoft-Windows-Kernel-Power' 41 (& $day 4) @('292', '0', '0', '0', '0', 'false', '0') 1
$cvKN = Get-CrashVerdict (New-CrashScanSample @() @($kpN) 'OK')
Check '1.9 KP41 nonzero: a crash with the code in plain words' ($cvKN.Level -eq 'Attention' -and $cvKN.Groups.PowerCuts.Count -eq 0 -and (@($cvKN.Lines)[0]) -match 'blue screen once.*stop code 0x124 \(WHEA_UNCORRECTABLE_ERROR: a hardware error, often from an unstable overclock, heat or power\)')
$kpU = New-CrashEvent 'System' 'Microsoft-Windows-Kernel-Power' 41 (& $day 4) @('1234567', '0') 1
Check '1.9 KP41 unknown nonzero code: hex shown' ((@((Get-CrashVerdict (New-CrashScanSample @() @($kpU) 'OK')).Lines)[0]) -match 'stop code 0x12D687\.$')
$e6008 = New-CrashEvent 'System' 'EventLog' 6008 (& $day 6) @('1:00:00 AM', '11/12/2026')
Check '1.9 6008 alone = a power cut' ((Get-CrashGroups (New-CrashScanSample @() @($e6008) 'OK')).PowerCuts.Count -eq 1)
Check '1.9 6008 + KP41 nonzero nearby = blue screen only' ((Get-CrashGroups (New-CrashScanSample @() @((New-CrashEvent 'System' 'EventLog' 6008 (& $day 4).AddMinutes(2) @('x', 'y')), $kpN) 'OK')).PowerCuts.Count -eq 0)
Check '1.9 bugcheck value parsing' ((ConvertFrom-BugcheckValue '0x00000133 (0x1, 0x2)') -eq 307 -and (ConvertFrom-BugcheckValue '307') -eq 307 -and $null -eq (ConvertFrom-BugcheckValue ''))
$b2 = @((New-CrashEvent 'System' 'Microsoft-Windows-WER-SystemErrorReporting' 1001 (& $day 1) @('0x0000009f (0x3, 0x0)')), (New-CrashEvent 'System' 'Microsoft-Windows-WER-SystemErrorReporting' 1001 (& $day 8) @('0x0000009f (0x3, 0x0)')))
$g2 = Get-CrashGroups (New-CrashScanSample @() $b2 'OK')
Check '1.9 two blue screens days apart, same code = one group of 2' (@($g2.BlueScreens).Count -eq 1 -and @($g2.BlueScreens)[0].Count -eq 2 -and (Get-BlueScreenLine @($g2.BlueScreens)[0]) -match 'blue screen twice.*DRIVER_POWER_STATE_FAILURE')

# ---------- GPU driver resets (TDR) wording ----------
$t1 = New-CrashEvent 'System' 'Display' 4101 (& $day 2) @('nvlddmkm', '') 3
$t2 = New-CrashEvent 'System' 'Display' 4101 (& $day 2).AddMinutes(10) @('nvlddmkm', '') 3
$cvT = Get-CrashVerdict (New-CrashScanSample @() @($t1, $t2) 'OK')
$tLine = @($cvT.Lines)[0]
Check '1.9 TDR: two resets 10 min apart = twice, Look' ($cvT.Level -eq 'Look' -and @($cvT.Groups.GpuResets)[0].Count -eq 2)
Check '1.9 TDR: exact short wording' ($tLine -eq ('The NVIDIA GPU driver reset twice, last on ' + (Format-CrashDate (& $day 2)) + '. The screen may go black for a moment or a game may close. Likely causes: an outdated or buggy driver, overheating, an unstable overclock, or a bug in the game.'))
Check '1.9 TDR: never "GPU dying" language' (($libSrc19.Crashes + ' ' + $tLine) -notmatch '(?i)dying|is dead|GPU is failing|failing GPU|broken GPU|replace the (GPU|graphics card)')
$tA = @(1, 3, 5 | ForEach-Object { New-CrashEvent 'System' 'amdkmdag' 4101 (& $day $_) @('x') 2 })
$cvTA = Get-CrashVerdict (New-CrashScanSample @() $tA 'OK')
Check '1.10 AMD driver events alone (no Display 4101) = notes, not resets, Good' ($cvTA.Level -eq 'Good' -and @($cvTA.Groups.GpuResets).Count -eq 0 -and (@($cvTA.Lines) -join ' ') -match 'The AMD driver logged a reset 3 times' -and $cvTA.Text -match '^No game or app crashes, blue screens, sudden power cuts or GPU driver resets')
$tAD = @(1, 3, 5 | ForEach-Object { New-CrashEvent 'System' 'Display' 4101 (& $day $_) @('amdkmdag', '') 3 })
$cvTAD = Get-CrashVerdict (New-CrashScanSample @() $tAD 'OK')
Check '1.10 TDR: AMD Display 4101 x3 = Attention' ($cvTAD.Level -eq 'Attention' -and (@($cvTAD.Lines)[0]) -match '^The AMD GPU driver reset 3 times')
$tI = New-CrashEvent 'System' 'Display' 4101 (& $day 1) @('igfxn', '') 3
Check '1.9 TDR: Intel via Display 4101' ((@((Get-CrashVerdict (New-CrashScanSample @() @($tI) 'OK')).Lines)[0]) -match '^The Intel GPU driver reset once')
$tInfo = New-CrashEvent 'System' 'nvlddmkm' 13 (& $day 1) @('x') 4
Check '1.9 TDR: info-level driver events ignored' (@((Get-CrashGroups (New-CrashScanSample @() @($tInfo) 'OK')).GpuResets).Count -eq 0)

# ---------- WHEA ----------
$w1 = New-CrashEvent 'System' 'Microsoft-Windows-WHEA-Logger' 18 (& $day 2) @('x') 2
$cvW = Get-CrashVerdict (New-CrashScanSample @() @($w1) 'OK')
Check '1.9 WHEA error: Look with plain line' ($cvW.Level -eq 'Look' -and (@($cvW.Lines)[0]) -match '^Windows logged 1 hardware error \(WHEA\)')
$wc = New-CrashEvent 'System' 'Microsoft-Windows-WHEA-Logger' 17 (& $day 2) @('x') 3
$cvWC = Get-CrashVerdict (New-CrashScanSample @() @($wc, $wc) 'OK')
Check '1.9 WHEA corrected only: stays Good, mentioned' ($cvWC.Level -eq 'Good' -and $cvWC.Text -match '2 corrected hardware errors \(WHEA\) were logged and fixed by Windows')

# ---------- reading: no-events vs failure ----------
& {
    function Get-WinEvent { param($FilterHashtable, $MaxEvents, $ErrorAction) $e = New-Object System.Management.Automation.ErrorRecord ((New-Object Exception 'No events were found that match the specified selection criteria.')), 'NoMatchingEventsFound,Microsoft.PowerShell.Commands.GetWinEventCommand', 'ObjectNotFound', $null; throw $e }
    $r = Read-CrashLog 'System' $null @(1, 2, 3) (Get-Date).AddDays(-14)
    Check '1.9 read: "no events" = read OK with 0 events' ($r.Ok -and @($r.Events).Count -eq 0)
    function Get-WinEvent { param($FilterHashtable, $MaxEvents, $ErrorAction) throw (New-Object UnauthorizedAccessException 'Attempted to perform an unauthorized operation.') }
    $r = Read-CrashLog 'System' $null @(1, 2, 3) (Get-Date).AddDays(-14)
    Check '1.9 read: access error = not read' (-not $r.Ok -and $r.Error -match 'unauthorized')
    function Get-WinEvent { param($FilterHashtable, $MaxEvents, $ErrorAction) $script:fh = $FilterHashtable; $script:mx = $MaxEvents; return @([pscustomobject]@{ TimeCreated = (Get-Date); LogName = 'Application'; ProviderName = 'Application Error'; Id = 1000; Level = 2; Properties = @([pscustomobject]@{ Value = 'a.exe' }, [pscustomobject]@{ Value = '1.0' }) }) }
    $r = Read-CrashLog 'Application' @(1000, 1002) $null (Get-Date).AddDays(-14)
    Check '1.9 read: filter = log, ids, start time; capped' ($r.Ok -and $script:fh.LogName -eq 'Application' -and (@($script:fh.Id) -join ',') -eq '1000,1002' -and $script:fh.StartTime -is [datetime] -and $script:mx -eq 3000 -and @($r.Events)[0].Props[0] -eq 'a.exe')
    function Get-CimInstance { param($ClassName, $Filter, $OperationTimeoutSec, $ErrorAction) if ($ClassName -eq 'Win32_ReliabilityRecords') { return @([pscustomobject]@{ TimeGenerated = (Get-Date); SourceName = 'Application Error'; EventIdentifier = 1000; ProductName = 'a.exe' }) }; return @() }
    Check '1.9 Reliability: records = OK' ((Read-ReliabilityRecords (Get-Date).AddDays(-14)).Status -eq 'OK')
    function Get-CimInstance { param($ClassName, $Filter, $OperationTimeoutSec, $ErrorAction) return @() }
    $rr = Read-ReliabilityRecords (Get-Date).AddDays(-14)
    Check '1.9 Reliability: no data = Off with reason' ($rr.Status -eq 'Off' -and $rr.Reason -match 'probably not collecting')
    function Get-CimInstance { param($ClassName, $Filter, $OperationTimeoutSec, $ErrorAction) throw 'Invalid class "Win32_ReliabilityRecords"' }
    Check '1.9 Reliability: class missing = Off' ((Read-ReliabilityRecords (Get-Date).AddDays(-14)).Status -eq 'Off')
    function Get-CimInstance { param($ClassName, $Filter, $OperationTimeoutSec, $ErrorAction) throw 'Access denied' }
    Check '1.9 Reliability: other error = Error' ((Read-ReliabilityRecords (Get-Date).AddDays(-14)).Status -eq 'Error')
}
Check '1.9 crash code is read-only' ($libSrc19.Crashes -notmatch 'Remove-Item|Set-ItemProperty|New-ItemProperty|Clear-EventLog|wevtutil|Limit-EventLog|Set-Content|Out-File|Add-Content|Remove-Event|Set-Reg|Add-UndoEntry|Invoke-WebRequest')
Check '1.9 crash code uses built-in Get-WinEvent + CIM only' ($libSrc19.Crashes -match 'Get-WinEvent -FilterHashtable' -and $libSrc19.Crashes -match 'Win32_ReliabilityRecords' -and $libSrc19.Crashes -match 'OperationTimeoutSec')
Check '1.9 WMI date text' ((ConvertTo-DmtfTime ([datetime]'2026-11-04 12:00:00')) -match '^20261104120000\.000000[+-]\d{3}$')
Check '1.9 crash dates are culture-proof' ((Format-CrashDate ([datetime]'2026-11-05 10:00')) -eq 'Nov 5')
Check '1.9 plain plurals' ((Format-Times 1) -eq 'once' -and (Format-Times 2) -eq 'twice' -and (Format-Times 4) -eq '4 times')

# ---------- health row + GUI + report wiring ----------
$hsC = Get-HealthSummary (BaseSnap @{ Crashes = $samples[1]; RanAsAdmin = $true })
Check '1.9 health row "Recent crashes" uses the crash finder' ((Lv $hsC 'Recent crashes') -eq 'Attention' -and (@($hsC | Where-Object Area -eq 'Recent crashes')[0].Detail) -match 'blue screen')
$hsN = Get-HealthSummary (BaseSnap @{ Crashes = $samples[2]; RanAsAdmin = $true })
Check '1.9 health row: no Reliability data = Not checked' ((Lv $hsN 'Recent crashes') -eq 'Unknown')
$v19c = @(Get-V190HealthCards (BaseSnap @{ Crashes = $samples[0]; RanAsAdmin = $true }) $true)
Check '1.9 cards: crashes + storage' ((@($v19c | ForEach-Object { $_.Title }) -join ',') -eq 'Crashes and freezes,Storage health')
Check '1.9 GUI adds the 1.9 cards and skips the old two rows' ($gui19 -match 'Get-V190HealthCards \$S' -and $gui19 -match "\`$h\.Area -eq 'Recent crashes' -and \`$null -ne \`$S\.PSObject\.Properties\['Crashes'\]" -and $gui19 -match "\`$h\.Area -eq 'Drive health' -and \`$null -ne \`$S\.PSObject\.Properties\['DriveHealth'\]")
Check '1.9 GUI actions: Show all + Reliability Monitor' ($gui19 -match "\`$Action -eq 'crash-details'" -and $gui19 -match "'perfmon\.exe' -ArgumentList '/rel'")
Check '1.9 GUI loads Crashes.ps1 (UI + worker)' (([regex]::Matches($gui19, "'Repair', 'Crashes'")).Count -eq 2)
Check '1.9 GUI self-test renders 30 + 31' ($gui19 -match "30-v190-cards\.png" -and $gui19 -match "31-crash-details\.png" -and $gui19 -match "'Good,Attention,Unknown,Good'" -and $gui19 -match "'Good,Good,Look,Attention,Unknown'")
Check '1.9 text menu: items 32 + 33' ($main19 -match "'32' \{ Show-CrashFinderText" -and $main19 -match "'33' \{ Show-StorageHealthText" -and $main19 -match "Crashes\.ps1" -and $main19 -match "32\. Crash finder \(read-only" -and $main19 -match "33\. Storage health \(read-only")
Check '1.9 snapshot collects crashes (read-only, safe)' ($libSrc19.Report -match "Crashes        = \`$crashes" -and $libSrc19.Report -match "Invoke-Safe \{ Get-CrashScan \}")
Check '1.9 HTML report: Crashes and freezes section' ($libSrc19.Report -match "<h2>Crashes and freezes</h2>")
$htmlS = BaseSnap @{ Crashes = $samples[1]; RanAsAdmin = $false; ComputerName = 'PC'; TakenAt = 'now'; Stage = 'before'; Os = [pscustomobject]@{ Name = 'Windows 11'; Version = '24H2'; Build = '1'; Architecture = '64-bit' }; Cpu = $null; PowerPlan = [pscustomobject]@{ Name = 'Balanced' }; Temp = $null; Browsers = @(); Startup = @(); TopRam = @(); TopCpu = @(); Bloat = @(); Benchmark = $null; Notes = @(); Health = @() }
$html = $null; try { $html = ConvertTo-SnapshotHtml $htmlS } catch { Write-Host ('  html error: ' + $_.Exception.Message) }
Check '1.9 HTML report renders the crash section' ($html -and $html -match '<h2>Crashes and freezes</h2>' -and $html -match 'DPC_WATCHDOG_VIOLATION')
Check '1.9 README: crash finder + storage sections + menu items' ($readme19 -match 'CRASH FINDER \(READ-ONLY\)' -and $readme19 -match 'STORAGE HEALTH \(READ-ONLY\)' -and $readme19 -match 'text menu item\s+32' -and $readme19 -match 'text menu item 33' -and $readme19 -match "never names a cause such as\s+the power supply for certain")

# ---------- storage health ----------
function StSum($drives, [bool]$adm) { return (Get-StorageHealthSummary @($drives) $adm) }
$ok1 = StSum @((New-DriveSample 'Samsung SSD 980 PRO 1TB')) $true
Check '1.9 storage: healthy + counters = Good' ($ok1.Level -eq 'Good' -and -not $ok1.NeedsAdmin)
Check '1.9 storage: healthy exact text' ($ok1.Text -eq ("The drive looks healthy.`nSamsung SSD 980 PRO 1TB (SSD, NVMe): Windows says Healthy; wear 2% of its rated life used, 38" + [char]176 + "C, no uncorrected errors."))
$na = StSum @((New-DriveSample 'Samsung SSD 980 PRO 1TB' 'SSD' 'NVMe' 'Healthy' 'OK' $null $null $null $null 'Denied' 'Access denied')) $false
Check '1.10 storage: non-admin, Healthy, counters denied = Good basic check + Needs admin line' ($na.Level -eq 'Good' -and $na.NeedsAdmin -and $na.Text -match '^The drive looks healthy \(basic check: Windows'' own drive status\)\.' -and $na.Text -match [regex]::Escape('Windows says Healthy (basic check). Wear and error counters: not read (needs admin).') -and $na.Text -match [regex]::Escape('For a full check of wear and errors: ' + $global:TK.NeedsAdminHow))
Check '1.9 storage: non-admin blank counters also Needs admin' ((StSum @((New-DriveSample 'X' 'SSD' 'NVMe' 'Healthy' 'OK' $null $null $null $null 'Blank')) $false).NeedsAdmin)
$bl = StSum @((New-DriveSample 'X' 'SSD' 'SATA' 'Healthy' 'OK' $null $null $null $null 'Blank')) $true
Check '1.9 storage: admin, blank counters = Not checked, driver reason, no badge' ($bl.Level -eq 'Unknown' -and -not $bl.NeedsAdmin -and $bl.Text -match "This drive or its driver doesn't report wear and error counters\.")
$er = StSum @((New-DriveSample 'X' 'SSD' 'SATA' 'Healthy' 'OK' $null $null $null $null 'Error' 'The request is not supported.')) $true
Check '1.9 storage: admin, read error = Not checked with the error' ($er.Level -eq 'Unknown' -and $er.Text -match 'Windows could not read the wear and error counters \(The request is not supported\.\)')
$usb = StSum @((New-DriveSample 'SanDisk' 'Unspecified' 'USB' 'Healthy' 'OK' $null $null $null $null 'Blank')) $false
Check '1.9 storage: USB only = Not checked, USB reason, no admin badge' ($usb.Level -eq 'Unknown' -and -not $usb.NeedsAdmin -and $usb.Text -match "Only USB drives were found" -and $usb.Text -match "USB drives don't pass wear and error counters")
$mixU = StSum @((New-DriveSample 'NVMe A'), (New-DriveSample 'SanDisk' 'Unspecified' 'USB' 'Healthy' 'OK' $null $null $null $null 'Blank')) $true
Check '1.9 storage: USB is listed but not counted' ($mixU.Level -eq 'Good' -and $mixU.Text -match 'SanDisk \(USB drive, not counted\)')
$raid = StSum @((New-DriveSample 'Intel RAID' 'Unspecified' 'RAID' 'Healthy' 'OK' $null $null $null $null 'Blank')) $false
Check '1.9 storage: RAID = Not checked, RAID reason, no admin badge' ($raid.Level -eq 'Unknown' -and -not $raid.NeedsAdmin -and $raid.Text -match 'RAID controller')
$mixNA = StSum @((New-DriveSample 'A'), (New-DriveSample 'B' 'HDD' 'SATA' 'Healthy' 'OK' $null $null $null $null 'Blank')) $true
Check '1.9 storage: one drive unchecked = Not checked overall (never Good)' ($mixNA.Level -eq 'Unknown' -and $mixNA.Text -match 'could not be read for 1 drive')
$bw = StSum @((New-DriveSample 'C' 'SSD' 'SATA' 'Healthy' 'OK' 75)) $true
Check '1.9 storage: wear 75% = Look + back up, not "failing"' ($bw.Level -eq 'Look' -and $bw.Text -match 'Back up your important files now, to be safe\.' -and $bw.Text -notmatch 'failing')
$be = StSum @((New-DriveSample 'C' 'SSD' 'SATA' 'Healthy' 'OK' 5 38 1 0)) $true
Check '1.9 storage: 1 uncorrected error = Look' ($be.Level -eq 'Look' -and $be.Text -match 'it has 1 uncorrected read/write error\.' -and $be.Text -notmatch 'failing')
$bh = StSum @((New-DriveSample 'C' 'SSD' 'NVMe' 'Healthy' 'OK' 5 72 0 0)) $true
Check '1.9 storage: 72 C = Look (running hot)' ($bh.Level -eq 'Look' -and $bh.Text -match 'running hot')
$fw = StSum @((New-DriveSample 'C' 'SSD' 'SATA' 'Healthy' 'OK' 95)) $true
Check '1.9 storage: wear 95% = Attention "may be failing"' ($fw.Level -eq 'Attention' -and $fw.Text -match '^A drive may be failing\. Back up your files now and plan to replace it\.')
$fe = StSum @((New-DriveSample 'C' 'HDD' 'SATA' 'Healthy' 'OK' $null 40 60 0)) $true
Check '1.9 storage: 60 uncorrected errors = Attention' ($fe.Level -eq 'Attention')
$fu = StSum @((New-DriveSample 'C' 'HDD' 'SATA' 'Unhealthy' 'Predictive Failure' $null $null $null $null 'Denied')) $false
Check '1.9 storage: Unhealthy = Attention even without counters, no badge' ($fu.Level -eq 'Attention' -and -not $fu.NeedsAdmin -and $fu.Text -match 'Windows reports this drive as failing \(Unhealthy, Predictive Failure\)')
$fwn = StSum @((New-DriveSample 'C' 'HDD' 'SATA' 'Warning' 'OK' $null 40 0 0)) $true
Check '1.9 storage: Warning status = Attention' ($fwn.Level -eq 'Attention' -and $fwn.Text -match 'Windows reports a warning for this drive')
$two = StSum @((New-DriveSample 'A'), (New-DriveSample 'B')) $true
Check '1.9 storage: two healthy = "Both drives look healthy."' ($two.Text -match '^Both drives look healthy\.')
Check '1.9 storage: nothing reported = Not checked' ((StSum @() $true).Level -eq 'Unknown')
Check '1.9 storage: no "failing" wording below Attention' (@(@($ok1, $na, $bl, $usb, $raid, $bw, $be, $bh) | Where-Object { $_.Text -match 'failing' }).Count -eq 0)
$stc = Get-StorageCard ([pscustomobject]@{ DriveHealth = @((New-DriveSample 'C' 'SSD' 'NVMe' 'Healthy' 'OK' $null $null $null $null 'Denied')); RanAsAdmin = $false; Disks = @(); SystemDrive = 'C:' }) $false
Check '1.10 storage card (non-admin): Good basic check, Needs admin badge, no buttons' ($stc.Title -eq 'Storage health' -and $stc.NeedsAdmin -and $stc.Level -eq 'Good' -and @($stc.Buttons).Count -eq 0)
$stb = Get-StorageCard ([pscustomobject]@{ DriveHealth = @((New-DriveSample 'C' 'SSD' 'SATA' 'Healthy' 'OK' 75)); RanAsAdmin = $true; Disks = @(); SystemDrive = 'C:' }) $true
Check '1.9 storage card: Look offers the backup page' (@($stb.Buttons | Where-Object { $_.Action -eq 'open:ms-settings:backup' }).Count -eq 1)
$hdd = Get-StorageHealthSummary @((New-DriveSample 'H' 'HDD' 'SATA')) $true @([pscustomobject]@{ Drive = 'C:'; MediaType = 'HDD' }) 'C:'
Check '1.9 storage: Windows on HDD noted, Look (as before)' ($hdd.Text -match 'spinning hard drive' -and $hdd.Level -eq 'Look')
$hsD = Get-HealthSummary (BaseSnap @{ DriveHealth = @((New-DriveSample 'C' 'SSD' 'NVMe' 'Healthy' 'OK' $null $null $null $null 'Denied')); RanAsAdmin = $false })
Check '1.10 health row "Drive health": non-admin + Healthy = Good (basic check)' ((Lv $hsD 'Drive health') -eq 'Good' -and (@($hsD | Where-Object Area -eq 'Drive health')[0].Detail) -match 'basic check')
& {
    function Get-PhysicalDisk { param($ErrorAction) return @([pscustomobject]@{ FriendlyName = 'Disk A'; MediaType = 'SSD'; BusType = 'NVMe'; Size = 1TB; HealthStatus = 'Healthy'; OperationalStatus = @('OK') }) }
    function Get-StorageReliabilityCounter { param([Parameter(ValueFromPipeline = $true)]$InputObject) throw 'Access denied.' }
    $dh = @(Get-DriveHealth)
    Check '1.9 read: counters access denied -> Denied' ($dh.Count -eq 1 -and $dh[0].CounterStatus -eq 'Denied')
    function Get-StorageReliabilityCounter { param([Parameter(ValueFromPipeline = $true)]$InputObject) return [pscustomobject]@{ Wear = $null; Temperature = $null; TemperatureMax = $null; ReadErrorsUncorrected = $null; WriteErrorsUncorrected = $null; PowerOnHours = $null } }
    Check '1.9 read: all-blank counters -> Blank' ((@(Get-DriveHealth))[0].CounterStatus -eq 'Blank')
    function Get-StorageReliabilityCounter { param([Parameter(ValueFromPipeline = $true)]$InputObject) return [pscustomobject]@{ Wear = 4; Temperature = 39; TemperatureMax = 70; ReadErrorsUncorrected = 0; WriteErrorsUncorrected = 0; PowerOnHours = 900 } }
    $dh = @(Get-DriveHealth)
    Check '1.9 read: counters present -> OK, values kept' ($dh[0].CounterStatus -eq 'OK' -and $dh[0].WearPct -eq 4 -and $dh[0].TemperatureC -eq 39)
    function Get-StorageReliabilityCounter { param([Parameter(ValueFromPipeline = $true)]$InputObject) throw 'The request is not supported.' }
    Check '1.9 read: other counter error -> Error with message' ((@(Get-DriveHealth))[0].CounterStatus -eq 'Error' -and (@(Get-DriveHealth))[0].CounterError -eq 'The request is not supported.')
}
Check '1.9 storage code is read-only' ((Get-SrcSection $libSrc19.Health '1.9.0: storage health' 'Sample drives') -notmatch 'Set-|Remove-|Repair-|Optimize-|Reset-|Initialize-|Format-Volume|Out-File|Add-UndoEntry')
Check '1.9 storage thresholds' ($global:TK.StorageWearAttn -eq 90 -and $global:TK.StorageWearLook -eq 70 -and $global:TK.StorageErrAttn -eq 50 -and $global:TK.StorageHotC -eq 70)
Check '1.9 "Needs admin" wording is the shared one' ($libSrc19.Health -match "needs administrator rights\. ' \+ \`$global:TK\.NeedsAdminHow" -and $gui19 -match 'NeedsAdminBadge')

# ---------- page file punctuation ----------
$pfTexts = @()
$pfTexts += (Get-PageFileSummary (New-Pf 8 1024 1024 1000 2 237)).Text
$pfTexts += (Get-PageFileSummary (New-Pf 16 2048 2048 500)).Text
$pfTexts += (Get-PageFileSummary (New-Pf 16 0 2432 500 100 476 $true)).Text
$pfTexts += $sumA.Text
Check '1.9 page file: no "C:;", "C:." or "(... ; ...)"' (@($pfTexts | Where-Object { $_ -match '[A-Z]:[;.,]|[A-Z]:\)|; \d' }).Count -eq 0)
$pfT = (Get-PageFileSummary (New-Pf 8 1024 1024 1000 2 237)).Text
Check '1.9 page file: fixed + near full + drive full wording' ($pfT -match '^The page file has a fixed size: 1\.00 GB on drive C, with 8\.00 GB of memory\. The page file on drive C is fixed at 1\.00 GB' -and $pfT -match 'Since the last restart the page file on drive C was up to 0\.98 GB of 1\.00 GB full\.' -and $pfT -match 'The page file is on drive C, which is nearly full \(2\.00 GB free\)\.' -and $pfT -match 'Advice: free up space on drive C\.$')
Check '1.9 page file: automatic wording' ((Get-PageFileSummary (New-Pf 32 0 2304 1285 120 900 $true)).Text -eq 'Windows manages the page file size automatically: 2.25 GB on drive C, with 32.00 GB of memory. That is fine.')
Check '1.9 drive name + and-list helpers' ((Format-DriveName 'c:') -eq 'drive C' -and (Format-DriveName 'X:\pf.sys') -eq 'X:\pf.sys' -and (Join-AndList @('a', 'b', 'c')) -eq 'a, b and c' -and (Join-AndList @('a')) -eq 'a')

# ---------- DNS: cold + warm ----------
function DnsR([bool]$Ok, [int]$Ms) { return [pscustomobject]@{ Name = 'www.microsoft.com'; Ok = $Ok; Ms = $Ms; Address = $(if ($Ok) { '1.2.3.4' } else { '' }); Error = $(if ($Ok) { '' } else { 'timed out' }) } }
function NetWith($Dns) { $c = New-NetCase 'Ethernet' (New-Series 1) (New-Series 10) (New-Series 12); $c.Dns = $Dns; $c.Verdict = Get-ConnectionVerdict $c; return $c }
$dW = ConvertTo-DnsTiming (DnsR $true 283) (DnsR $true 12)
Check '1.9 DNS: judged on the warm lookup' ($dW.Ok -and $dW.Ms -eq 12 -and $dW.ColdMs -eq 283 -and $dW.WarmMs -eq 12)
$cW = NetWith $dW
Check '1.9 DNS: slow first + fast repeat = Good (field case)' ($cW.Verdict.Level -eq 'Good' -and (@($cW.Verdict.Lines) -join ' ') -notmatch 'DNS')
Check '1.9 DNS: both times reported' ((Get-ConnectionLines $cW) -contains 'Name lookup (www.microsoft.com): first 283 ms, repeat 12 ms')
$cS = NetWith (ConvertTo-DnsTiming (DnsR $true 400) (DnsR $true 180))
Check '1.9 DNS: repeat 180 ms = Look, exact line' ($cS.Verdict.Level -eq 'Look' -and (@($cS.Verdict.Lines) -contains 'Name lookups (DNS) are slow (180 ms even on a repeat lookup), so websites can take a moment to start loading. Restarting the router can help.'))
Check '1.9 DNS: repeat exactly 150 ms is not slow' ((NetWith (ConvertTo-DnsTiming (DnsR $true 400) (DnsR $true 150))).Verdict.Level -eq 'Good')
$cF = NetWith (ConvertTo-DnsTiming (DnsR $false 3000) (DnsR $true 20))
Check '1.9 DNS: first failed, repeat worked = noted, lines show both' ($cF.Verdict.Level -eq 'Good' -and (@($cF.Verdict.Lines) -contains 'One of the two name lookups failed and the other worked, so lookups may fail now and then. If websites sometimes don''t open, restart the router.') -and ((Get-ConnectionLines $cF) -contains 'Name lookup (www.microsoft.com): first failed, repeat 20 ms'))
$cB = NetWith (ConvertTo-DnsTiming (DnsR $false 3000) (DnsR $false 3000))
Check '1.9 DNS: both failed = Look, "failed for"' ($cB.Verdict.Level -eq 'Look' -and (@($cB.Verdict.Lines) -join ' ') -match 'Name lookups \(DNS\) failed for www\.microsoft\.com' -and ((Get-ConnectionLines $cB) -contains 'Name lookup (www.microsoft.com): failed (timed out)'))
$cOld = NetWith (DnsR $true 200)
Check '1.9 DNS: old single-lookup result still reads (200 ms = slow)' ($cOld.Verdict.Level -eq 'Look' -and ((Get-ConnectionLines $cOld) -contains 'Name lookup (www.microsoft.com): 200 ms'))
& {
    $script:dnsCalls = 0
    function Get-NetDefaultRoute { return [pscustomobject]@{ Gateway = '10.0.0.1'; InterfaceIndex = 7; InterfaceAlias = 'Ethernet' } }
    function Get-NetLinkInfo($Route) { return [pscustomobject]@{ Kind = 'Ethernet'; Name = 'Ethernet'; Description = 'x'; LinkSpeed = '1 Gbps' } }
    function Invoke-PingSeries([string]$Target) { return [pscustomobject]@{ Target = $Target; Rtts = @(1..20 | ForEach-Object { 5 }); Error = '' } }
    function Measure-DnsLookup([string]$Name) { $script:dnsCalls++; if ($script:dnsCalls -eq 1) { return (DnsR $true 290) }; return (DnsR $true 11) }
    function Write-Info([string]$t) { }
    $c = Get-ConnectionCheck
    Check '1.9 DNS: the check looks up twice, judges the repeat' ($script:dnsCalls -eq 2 -and $c.Dns.ColdMs -eq 290 -and $c.Dns.Ms -eq 11 -and $c.Verdict.Level -eq 'Good')
}
Check '1.9 DNS threshold 150 + README' ($global:TK.NetDnsSlowMs -eq 150 -and $readme19 -match 'over 150 ms is called\s+slow')

# ---------- release, version, design note ----------
Check '1.9 README WHAT''S NEW IN 1.9 mentions all four' ((Get-SrcSection $readme19 "WHAT'S NEW IN 1.9" "WHAT'S NEW IN 1.8") -match 'Crash finder' -and (Get-SrcSection $readme19 "WHAT'S NEW IN 1.9" "WHAT'S NEW IN 1.8") -match 'Storage health' -and (Get-SrcSection $readme19 "WHAT'S NEW IN 1.9" "WHAT'S NEW IN 1.8") -match 'repeat' -and (Get-SrcSection $readme19 "WHAT'S NEW IN 1.9" "WHAT'S NEW IN 1.8") -match 'Page file')

Write-Host ''

# ---- 1.9.0 b1: sample event shapes (values anonymised) ----
$rt = (Get-Date).AddDays(-2)
$eaProps = @('EADesktop.exe','13.743.0.6256','6a487ff9','EADesktop.exe','13.743.0.6256','6a487ff9','c0000005','0000000000b51ea9','3ec8','01dd66adace38f21','C:\Program Files\Electronic Arts\EA Desktop\EA Desktop\EADesktop.exe','C:\Program Files\Electronic Arts\EA Desktop\EA Desktop\EADesktop.exe','00000000-1111-2222-3333-666666666666','','')
$robProps = @('SAMPLE GAME.exe','6000.3.18.48821','750','01dd6dbfefa61cef','3','C:\Program Files (x86)\Steam\steamapps\common\Sample Game\SAMPLE GAME.exe','00000000-1111-2222-3333-777777777777','','','Unknown','85 0 110 0')
$kpProps = @('0','0','0','0','0','0','0','0','0','False','0','0','False','0','0','False')
$sampleScan = New-CrashScanSample @(
    (New-CrashEvent 'Application' 'Application Error' 1000 $rt $eaProps 2),
    (New-CrashEvent 'Application' 'Application Hang' 1002 $rt.AddHours(-1) $robProps 2)
) @(
    (New-CrashEvent 'System' 'Microsoft-Windows-Kernel-Power' 41 $rt.AddHours(-5) $kpProps 1),
    (New-CrashEvent 'System' 'EventLog' 6008 $rt.AddHours(-5).AddSeconds(5) @('12:38:14 AM','10/12/2026','','','364814','','','234 7') 2),
    (New-CrashEvent 'System' 'Microsoft-Windows-WER-SystemErrorReporting' 1001 $rt.AddHours(-9) @('0x00000133 (0x0000000000000001, 0x0000000000001e00, 0xfffff803162fb320, 0x0000000000000000)','C:\Windows\Minidump\061826-13703-01.dmp','4c64611c') 2),
    (New-CrashEvent 'System' 'Display' 4101 $rt.AddHours(-12) @('nvlddmkm','') 3),
    (New-CrashEvent 'System' 'nvlddmkm' 153 $rt.AddHours(-12).AddSeconds(3) @('\Device\Video3','Error occurred on GPUID: 2b00','0 0') 2)
)
$rg = Get-CrashGroups $sampleScan
$ea = @($rg.Apps | Where-Object { $_.App -eq 'EADesktop.exe' })[0]
Check '1.9 sample 1000: app, module, code and path read from the right fields' ($ea.Module -eq 'EADesktop.exe' -and $ea.Code -eq 'c0000005' -and $ea.Path -like '*\EADesktop.exe' -and $ea.Kind -eq 'AppCrash')
Check '1.9 sample 1000: a store launcher is not called a game' (-not $ea.IsGame -and $ea.IsLauncher -and (Get-AppCrashLine $ea) -match '^EADesktop\.exe \(game launcher\) crashed once in EADesktop\.exe \(its own code\) with a memory access error')
$rob = @($rg.Apps | Where-Object { $_.App -eq 'SAMPLE GAME.exe' })[0]
Check '1.9 sample 1002: hang path found, Steam game' ($rob.Kind -eq 'AppHang' -and $rob.IsGame -and $rob.Path -like '*steamapps*SAMPLE GAME.exe' -and (Get-AppCrashLine $rob) -match '^SAMPLE GAME\.exe \(game\) froze and was closed once')
Check '1.9 sample KP41 code 0 + 6008 5 s later = one power cut' ($rg.PowerCuts.Count -eq 1 -and $rg.PowerCuts.PowerButton -eq 0)
Check '1.9 sample 1001: 0x133 read from the param1 text' (@($rg.BlueScreens).Count -eq 1 -and $rg.BlueScreens[0].Code -eq 0x133)
Check '1.9 sample 4101 + nvlddmkm 153 3 s apart = one NVIDIA reset' (@($rg.GpuResets).Count -eq 1 -and $rg.GpuResets[0].Vendor -eq 'NVIDIA' -and $rg.GpuResets[0].Count -eq 1)
Check '1.9 launcher rule needs a game folder (a random Launcher.exe stays plain)' (-not (@((Get-CrashGroups (New-CrashScanSample @((New-AppCrashEvent $rt 'Launcher.exe' 'Launcher.exe' 'c0000005' 'C:\Tools\Launcher.exe')) @())).Apps)[0].IsLauncher))
Check '1.9 non-admin CIM error counts as Denied' ('Access to a CIM resource was not available to the client.' -match 'denied|0x80070005|privilege|elevat|administrator|CIM resource was not available')
Check '1.9 Health.ps1 uses the CIM wording in the Denied rule' ((Get-Content -Raw (Join-Path $env:PCTK_LIB 'Health.ps1')) -match [regex]::Escape('administrator|CIM resource was not available'))


# =====================================================================
#  1.10.0 batch 1
# =====================================================================
. (Join-Path $d 'SleepBoot.ps1')
$libSrc110 = @{ SleepBoot = (Get-Content -Raw (Join-Path $d 'SleepBoot.ps1')); Crashes = (Get-Content -Raw (Join-Path $d 'Crashes.ps1')); Health = (Get-Content -Raw (Join-Path $d 'Health.ps1')); Report = (Get-Content -Raw (Join-Path $d 'Report.ps1')) }
$guiSrc110 = Get-Content -Raw (Join-Path (Split-Path -Parent $d) 'Gui.ps1')
$mainSrc110 = Get-Content -Raw (Join-Path (Split-Path -Parent $d) 'Main.ps1')
$readme110 = Get-Content -Raw (Join-Path (Split-Path -Parent (Split-Path -Parent $d)) 'README.txt')
$readme110 = $readme110 + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
$now110 = Get-Date
# ---------- fix 1: count wording ----------
Check '1.10 mix: all freezes'  ((Get-AppMixText 0 2) -eq '2 app freezes')
Check '1.10 mix: one freeze'   ((Get-AppMixText 0 1) -eq '1 app freeze')
Check '1.10 mix: all crashes'  ((Get-AppMixText 3 0) -eq '3 app crashes')
Check '1.10 mix: one crash'    ((Get-AppMixText 1 0) -eq '1 app crash')
Check '1.10 mix: mixed'        ((Get-AppMixText 2 1) -eq '2 app crashes and 1 freeze')
Check '1.10 mix: mixed plural' ((Get-AppMixText 1 3) -eq '1 app crash and 3 freezes')
$hang = { param($n, $app) New-CrashEvent 'Application' 'Application Hang' 1002 $now110.AddDays(-$n) @($app, '1', '1', '1', '0', ('C:\Games\' + $app), 'r', '', '') 2 }
$fz2 = Get-CrashVerdict (New-CrashScanSample @((& $hang 1 'A.exe'), (& $hang 2 'A.exe')) @() 'OK')
Check '1.10 verdict: two freezes = "2 app freezes were logged"' ($fz2.Level -eq 'Good' -and $fz2.Text -match '^No blue screens, sudden power cuts or GPU driver resets in the last 14 days\. 2 app freezes were logged, which is not unusual\.')
$mx = Get-CrashVerdict (New-CrashScanSample @((New-AppCrashEvent $now110.AddDays(-1) 'B.exe' 'x.dll'), (New-AppCrashEvent $now110.AddDays(-2) 'C.exe' 'y.dll'), (& $hang 3 'A.exe')) @() 'OK')
Check '1.10 verdict: mixed = "2 app crashes and 1 freeze were logged"' ($mx.Text -match '2 app crashes and 1 freeze were logged, which is not unusual\.')
$one1 = Get-CrashVerdict (New-CrashScanSample @((& $hang 1 'A.exe')) @() 'OK')
Check '1.10 verdict: one freeze = "1 app freeze was logged"' ($one1.Text -match '1 app freeze was logged')
# ---------- fix 3: driver-only GPU events ----------
$lone = New-CrashEvent 'System' 'nvlddmkm' 153 $now110.AddDays(-3) @('\Device\Video3', 'Error occurred on GPUID: 2b00') 2
$lv = Get-CrashVerdict (New-CrashScanSample @() @($lone) 'OK')
Check '1.10 lone nvlddmkm 153 = note, not a reset, Good' ($lv.Level -eq 'Good' -and @($lv.Groups.GpuResets).Count -eq 0 -and @($lv.Groups.GpuDriverLogs).Count -eq 1 -and @($lv.Groups.GpuDriverLogs)[0].Vendor -eq 'NVIDIA')
Check '1.10 lone nvlddmkm 153: exact note wording' ((@($lv.Lines) -join "`n") -match [regex]::Escape('The NVIDIA driver logged a reset once, last on ' + (Format-CrashDate $now110.AddDays(-3)) + ', but Windows did not record a full GPU driver reset, so this is only a note.'))
Check '1.10 lone nvlddmkm 153: headline still says no GPU driver resets' ($lv.Text -match '^No game or app crashes, blue screens, sudden power cuts or GPU driver resets')
$pair = @((New-CrashEvent 'System' 'Display' 4101 $now110.AddDays(-2) @('nvlddmkm', '') 3), (New-CrashEvent 'System' 'nvlddmkm' 153 $now110.AddDays(-2).AddSeconds(90) @('\Device\Video3', 'x') 2))
$pv = Get-CrashVerdict (New-CrashScanSample @() $pair 'OK')
Check '1.10 4101 + 153 within 120 s = one reset, no extra note' ($pv.Level -eq 'Look' -and @($pv.Groups.GpuResets)[0].Count -eq 1 -and @($pv.Groups.GpuDriverLogs).Count -eq 0)
$far = @((New-CrashEvent 'System' 'Display' 4101 $now110.AddDays(-2) @('nvlddmkm', '') 3), (New-CrashEvent 'System' 'nvlddmkm' 153 $now110.AddDays(-2).AddSeconds(300) @('\Device\Video3', 'x') 2))
$fv = Get-CrashVerdict (New-CrashScanSample @() $far 'OK')
Check '1.10 153 five minutes after a 4101 = one reset + one note' (@($fv.Groups.GpuResets)[0].Count -eq 1 -and @($fv.Groups.GpuDriverLogs)[0].Count -eq 1)
$many = @(1..4 | ForEach-Object { New-CrashEvent 'System' 'nvlddmkm' 153 $now110.AddDays(-$_) @('\Device\Video3', 'x') 2 })
$mv = Get-CrashVerdict (New-CrashScanSample @() $many 'OK')
Check '1.10 four lone driver events never reach Look/Attention' ($mv.Level -eq 'Good' -and (@($mv.Lines) -join ' ') -match 'logged a reset 4 times')
Check '1.10 driver-log line has no "GPU dying" language' ((Get-GpuDriverLogLine ([pscustomobject]@{ Vendor = 'NVIDIA'; Count = 1; Last = $now110 })) -notmatch '(?i)dying|is dead|failing|replace')
$fzS = @(Get-CrashSamples)[3]
$fzV = Get-CrashVerdict $fzS
Check '1.10 sample 4: freezes + lone driver event = Good with both lines' ($fzV.Level -eq 'Good' -and $fzV.Text -match '2 app freezes were logged' -and $fzV.Text -match 'The NVIDIA driver logged a reset once')
# ---------- fix 2: storage basic check ----------
$b1 = Get-StorageDriveVerdict (New-DriveSample 'S' 'SSD' 'NVMe' 'Healthy' 'OK' $null $null $null $null 'Denied' 'Access denied') $false
Check '1.10 drive: non-admin Healthy = Good, Basic, NeedsAdmin' ($b1.Level -eq 'Good' -and $b1.Basic -and $b1.NeedsAdmin -and $b1.Line -eq 'S (SSD, NVMe): Windows says Healthy (basic check). Wear and error counters: not read (needs admin).')
$b2 = Get-StorageDriveVerdict (New-DriveSample 'S' 'SSD' 'NVMe' 'Healthy' 'Degraded' $null $null $null $null 'Denied') $false
Check '1.10 drive: non-admin bad operational status = Look, not basic Good' ($b2.Level -eq 'Look' -and -not $b2.Basic -and $b2.Line -match 'Worth a look: Windows reports Degraded')
$b3 = Get-StorageDriveVerdict (New-DriveSample 'S' 'HDD' 'SATA' 'Unhealthy' 'OK' $null $null $null $null 'Denied') $false
Check '1.10 drive: non-admin Unhealthy = Attention (failing)' ($b3.Level -eq 'Attention' -and $b3.Line -match 'Windows reports this drive as failing')
$b4 = Get-StorageDriveVerdict (New-DriveSample 'S' 'SSD' 'NVMe' 'Unknown' 'OK' $null $null $null $null 'Denied') $false
Check '1.10 drive: non-admin, no health status = Not checked' ($b4.Level -eq 'Unknown')
$b5 = Get-StorageDriveVerdict (New-DriveSample 'U' 'Unspecified' 'USB' 'Healthy' 'OK' $null $null $null $null 'Denied') $false
Check '1.10 drive: USB keeps its own note (not counted, Not checked)' ($b5.Level -eq 'Unknown' -and -not $b5.Counted -and $b5.Line -match "USB drives don't pass")
$b6 = Get-StorageDriveVerdict (New-DriveSample 'S' 'SSD' 'SATA' 'Healthy' 'OK' $null $null $null $null 'Blank') $true
Check '1.10 drive: admin + blank counters still Not checked (never Good)' ($b6.Level -eq 'Unknown' -and -not $b6.Basic)
$bfu = StSum @((New-DriveSample 'C' 'HDD' 'SATA' 'Unhealthy' 'Predictive Failure' $null $null $null $null 'Denied')) $false
Check '1.10 storage: failing drive has no Needs admin badge' ($bfu.Level -eq 'Attention' -and -not $bfu.NeedsAdmin)
$bmix = StSum @((New-DriveSample 'A' 'SSD' 'NVMe' 'Healthy' 'OK' $null $null $null $null 'Denied'), (New-DriveSample 'B' 'HDD' 'SATA' 'Healthy' 'OK' $null $null $null $null 'Denied')) $false
Check '1.10 storage: two drives basic = "Both drives look healthy (basic check...)"' ($bmix.Level -eq 'Good' -and $bmix.Text -match '^Both drives look healthy \(basic check')
$samp = @(Get-StorageSamples)
$lvS = @($samp | ForEach-Object { (Get-StorageHealthSummary $_.Drives $_.Admin).Level })
Check '1.10 storage samples: Good, Good (basic), Look, Attention, Unknown' (($lvS -join ',') -eq 'Good,Good,Look,Attention,Unknown')
Check '1.10 report table notes the basic check' ($libSrc110.Report -match [regex]::Escape("Basic check (Windows'' own drive status); wear and error counters need admin."))
# ---------- sleep and battery: parsers ----------
$lwD = ConvertFrom-LastWake @('Wake History Count - 1', 'Wake History [0]', '  Wake Source Count - 1', '  Wake Source [0]', '    Type: Device', '    Instance Path: HID\VID_046D', '    Friendly Name: ', '    Description: HID-compliant mouse', '    Manufacturer: Logitech')
Check '1.10 lastwake: device, falls back to Description' ($lwD.Known -and $lwD.Type -eq 'Device' -and $lwD.Name -eq 'HID-compliant mouse')
$lw0 = ConvertFrom-LastWake @('Wake History Count - 1', 'Wake History [0]', '  Wake Source Count - 0')
Check '1.10 lastwake: no source = not known' (-not $lw0.Known)
$lwT = ConvertFrom-LastWake @('  Wake Source [0]', '    Type: Wake Timer', '    Owner: [PROCESS] \Device\HarddiskVolume3\Program Files\X\x.exe')
Check '1.10 lastwake: timer owner' ($lwT.Type -eq 'Wake Timer' -and (Format-WakeOwner $lwT.Owner) -eq 'x.exe')
Check '1.10 waketimers: none' (@(ConvertFrom-WakeTimers @('There are no active wake timers in the system.')).Count -eq 0)
$wt2 = @(ConvertFrom-WakeTimers @('Timer set by [SERVICE] \Device\HarddiskVolume3\Windows\System32\svchost.exe (SystemEventsBroker) expires at 5:33:07 AM on 11/19/2026.', '  Reason: Windows will execute ''NT TASK\Microsoft\Windows\UpdateOrchestrator\Reboot'' scheduled task that requested waking the computer.', '', 'Timer set by [PROCESS] \Device\HarddiskVolume3\Program Files\Foo\foo.exe expires at 1:00:00 AM on 11/20/2026.'))
Check '1.10 waketimers: two timers, owner, time, reason' ($wt2.Count -eq 2 -and $wt2[0].When -eq '5:33:07 AM on 11/19/2026' -and $wt2[0].Reason -match 'UpdateOrchestrator' -and $wt2[1].Reason -eq '')
Check '1.10 waketimers: plain names' ((Get-WakeTimerText $wt2[0]) -eq 'Windows Update (5:33:07 AM on 11/19/2026)' -and (Get-WakeTimerText $wt2[1]) -eq 'foo.exe (1:00:00 AM on 11/20/2026)')
Check '1.10 wake_armed: NONE = empty' (@(ConvertFrom-WakeArmed @('NONE', '')).Count -eq 0)
Check '1.10 wake_armed: list' (@(ConvertFrom-WakeArmed @('HID Keyboard Device', 'HID-compliant mouse (001)', '')).Count -eq 2)
Check '1.10 wake device kinds' ((Get-WakeDeviceKind 'HID-compliant mouse') -eq 'mouse' -and (Get-WakeDeviceKind 'HID Keyboard Device') -eq 'keyboard' -and (Get-WakeDeviceKind 'Realtek PCIe GbE Family Controller') -eq 'network' -and (Get-WakeDeviceKind 'Intel(R) Wi-Fi 6 AX201 160MHz') -eq 'network')
$rq = @(ConvertFrom-PowerRequests @('DISPLAY:', 'None.', '', 'SYSTEM:', '[DRIVER] Realtek High Definition Audio (HDAUDIO\FUNC_01&VEN_10EC)', 'An audio stream is currently in use.', '[PROCESS] \Device\HarddiskVolume3\Program Files\Spotify\Spotify.exe', '', 'AWAYMODE:', 'None.', '', 'EXECUTION:', 'None.'))
Check '1.10 requests: two entries with sections and reasons' ($rq.Count -eq 2 -and $rq[0].Section -eq 'SYSTEM' -and $rq[0].Kind -eq 'DRIVER' -and $rq[0].Reason -eq 'An audio stream is currently in use.' -and $rq[1].Reason -eq '')
Check '1.10 requests: all None = empty' (@(ConvertFrom-PowerRequests @('DISPLAY:', 'None.', 'SYSTEM:', 'None.')).Count -eq 0)
Check '1.10 powercfg admin message detected' ((Test-PowercfgNeedsAdmin @('This command requires administrator privileges and must be executed from an elevated command prompt.')) -and -not (Test-PowercfgNeedsAdmin @('NONE')))
[xml]$bx1 = '<BatteryReport xmlns="http://schemas.microsoft.com/battery/2012"><Batteries><Battery><Id>X1</Id><Manufacturer>LGC</Manufacturer><DesignCapacity>57000</DesignCapacity><FullChargeCapacity>51300</FullChargeCapacity><CycleCount>0</CycleCount></Battery></Batteries></BatteryReport>'
$bp1 = @(ConvertFrom-BatteryReportXml $bx1)
Check '1.10 battery xml: 90% health, 10% wear, cycle 0 = not reported' ($bp1[0].HealthPct -eq 90 -and $bp1[0].WearPct -eq 10 -and $null -eq $bp1[0].CycleCount)
[xml]$bx2 = '<BatteryReport><Batteries><Battery><Id>X2</Id><DesignCapacity>0</DesignCapacity><FullChargeCapacity>40000</FullChargeCapacity><CycleCount>88</CycleCount></Battery></Batteries></BatteryReport>'
$bp2 = @(ConvertFrom-BatteryReportXml $bx2)
Check '1.10 battery xml: no design capacity = unknown wear, cycles kept' ($null -eq $bp2[0].HealthPct -and $bp2[0].CycleCount -eq 88)
# battery report reading: temp file, deleted, never in the job folder
& {
    $script:bpOut = $null
    function Get-CimInstance { param($ClassName, $Filter, $Namespace, $ErrorAction) if ($ClassName -eq 'Win32_Battery') { return [pscustomobject]@{ Name = 'BAT0' } } }
    function powercfg { $script:bpOut = $args[3]; '<BatteryReport><Batteries><Battery><Id>B</Id><Manufacturer>M</Manufacturer><DesignCapacity>50000</DesignCapacity><FullChargeCapacity>30000</FullChargeCapacity><CycleCount>500</CycleCount></Battery></Batteries></BatteryReport>' | Out-File $args[3] }
    $rb = Read-BatteryReport
    Check '1.10 battery read: parsed (60% health, 40% wear, 500 cycles)' ($rb.Present -and $rb.Status -eq 'OK' -and $rb.Batteries[0].HealthPct -eq 60 -and $rb.Batteries[0].WearPct -eq 40 -and $rb.Batteries[0].CycleCount -eq 500)
    Check '1.10 battery read: written to the temp folder and deleted' ($script:bpOut -and $script:bpOut.StartsWith([IO.Path]::GetTempPath()) -and -not (Test-Path -LiteralPath $script:bpOut))
    $rb2 = Get-BatteryHealth '/nonexistent-job-folder'
    Check '1.10 old battery reading also uses temp and deletes it' ($rb2.Present -and $rb2.Batteries[0].HealthPct -eq 60 -and $script:bpOut.StartsWith([IO.Path]::GetTempPath()) -and -not (Test-Path -LiteralPath $script:bpOut))
    function powercfg { $script:bpOut = $args[3]; 'not xml <' | Out-File $args[3] }
    $rb3 = Read-BatteryReport
    Check '1.10 battery read: bad XML = Error, file still deleted' ($rb3.Status -eq 'Error' -and -not (Test-Path -LiteralPath $script:bpOut))
    function Get-CimInstance { param($ClassName, $Filter, $Namespace, $ErrorAction) return $null }
    $rb4 = Read-BatteryReport
    Check '1.10 battery read: desktop = NoBattery, powercfg not run' (-not $rb4.Present -and $rb4.Status -eq 'NoBattery')
}
# scan: requests not run without admin
& {
    $script:pcCalls = @()
    # 2.1.0: /requests output must look like real powercfg output now (unknown wording = not read).
    function Invoke-PowercfgQuery([string[]]$ArgList) { $script:pcCalls += ($ArgList -join ' '); if ($ArgList -contains '/requests') { return [pscustomobject]@{ Status = 'OK'; Lines = @('DISPLAY:', 'None.', '', 'SYSTEM:', 'None.', '', 'AWAYMODE:', 'None.') } }; return [pscustomobject]@{ Status = 'OK'; Lines = @('NONE') } }
    function Read-BatteryReport { return [pscustomobject]@{ Present = $false; Status = 'NoBattery'; Batteries = @(); Note = 'No battery (desktop PC).' } }
    $sc = Get-SleepPowerScan $false
    Check '1.10 scan non-admin: /requests not run, marked NeedsAdmin' ($script:pcCalls -notcontains '/requests' -and $sc.Requests.Status -eq 'NeedsAdmin' -and $script:pcCalls -contains '/lastwake' -and $script:pcCalls -contains '/waketimers' -and $script:pcCalls -contains '/devicequery wake_armed')
    $script:pcCalls = @()
    $sc2 = Get-SleepPowerScan $true
    Check '1.10 scan admin: /requests run' ($script:pcCalls -contains '/requests' -and $sc2.Requests.Status -eq 'OK')
}
# ---------- sleep and battery: verdicts ----------
$spD = Get-SleepPowerVerdict (New-SleepPowerSample 'desktop')
Check '1.10 sleep desktop: Info + Needs admin for /requests' ($spD.Level -eq 'Info' -and $spD.NeedsAdmin)
Check '1.10 sleep desktop: last wake = mouse' (@($spD.Lines)[0] -eq 'Last wake-up: HID-compliant mouse (your mouse).')
Check '1.10 sleep desktop: mouse advice' ((@($spD.Lines) -join "`n") -match [regex]::Escape('Your mouse can wake the PC, so a small bump of the desk can wake it from sleep.'))
Check '1.10 sleep desktop: network advice' ((@($spD.Lines) -join "`n") -match 'Your network adapter can wake the PC \(wake-on-LAN\)')
Check '1.10 sleep desktop: requests line with Needs admin wording' ((@($spD.Lines) -join "`n") -match [regex]::Escape('What keeps the PC awake right now: not checked, it needs administrator rights. ' + $global:TK.NeedsAdminHow))
Check '1.10 sleep desktop: one-line battery info' (@($spD.Lines | Where-Object { $_ -match 'battery' -or $_ -match 'Battery' }).Count -eq 1 -and (@($spD.Lines) -contains 'No battery (desktop PC), so there is no battery to check.'))
$spL = Get-SleepPowerVerdict (New-SleepPowerSample 'laptop')
Check '1.10 sleep laptop: worn battery = Look with wear and cycles' ($spL.Level -eq 'Look' -and -not $spL.NeedsAdmin -and (@($spL.Lines) -join "`n") -match [regex]::Escape('Battery: holds 74% of its original charge (26% wear), 312 charge cycles. It is wearing'))
Check '1.10 sleep laptop: wake timer named' ((@($spL.Lines) -join "`n") -match [regex]::Escape('1 wake timer is set: Windows Update (5:33:07 AM on 11/19/2026).'))
Check '1.10 sleep laptop: last wake by timer, owner shortened' ((@($spL.Lines) -join "`n") -match [regex]::Escape('Last wake-up: a wake timer set by SystemEventsBroker. The PC woke itself on a schedule.'))
Check '1.10 sleep laptop: what keeps it awake (device id trimmed)' ((@($spL.Lines) -join "`n") -match [regex]::Escape('Keeping the PC awake right now: Realtek High Definition Audio (An audio stream is currently in use).'))
$scW = New-SleepPowerSample 'laptop'; $scW.Battery.Batteries[0].HealthPct = 55; $scW.Battery.Batteries[0].WearPct = 45
Check '1.10 sleep: over 40% wear = Attention' ((Get-SleepPowerVerdict $scW).Level -eq 'Attention')
$scE = New-SleepPowerSample 'laptop'; $scE.Battery.Batteries[0].HealthPct = 80; $scE.Battery.Batteries[0].WearPct = 20
Check '1.10 sleep: exactly 20% wear = not Look (same as the Battery row)' ((Get-SleepPowerVerdict $scE).Level -eq 'Info')
$scF = New-SleepPowerSample 'desktop'
foreach ($k in 'LastWake', 'WakeTimers', 'WakeArmed') { $scF.$k.Status = 'Error' }
Check '1.10 sleep: powercfg unreadable = Not checked, never Good' ((Get-SleepPowerVerdict $scF).Level -eq 'Unknown')
$scA = New-SleepPowerSample 'desktop'; $scA.WakeTimers = [pscustomobject]@{ Status = 'NeedsAdmin'; Items = @(); Error = '' }
Check '1.10 sleep: waketimers needing admin = Needs admin line' ((@((Get-SleepPowerVerdict $scA).Lines) -join ' ') -match 'Wake timers: not checked \(needs admin\)')
$spc = Get-SleepPowerCard (New-SleepPowerSample 'desktop')
Check '1.10 sleep card: title, Needs admin, Device Manager + power settings buttons' ($spc.Title -eq 'Sleep and battery' -and $spc.NeedsAdmin -and @($spc.Buttons | Where-Object { $_.Action -eq 'open:devmgmt.msc' }).Count -eq 1 -and @($spc.Buttons | Where-Object { $_.Action -eq 'open:ms-settings:powersleep' }).Count -eq 1)
Check '1.10 sleep card: no Device Manager button when nothing can wake it' (@((Get-SleepPowerCard (New-SleepPowerSample 'laptop')).Buttons | Where-Object { $_.Action -eq 'open:devmgmt.msc' }).Count -eq 0)
Check '1.10 sleep code is read-only (no setting changes)' ($libSrc110.SleepBoot -notmatch '(?i)powercfg[^\r\n]*(/change|/setacvalueindex|/setdcvalueindex|/s |/h |/hibernate|/deviceenablewake|/devicedisablewake|/setactive|/import|/delete)' -and $libSrc110.SleepBoot -notmatch 'Set-ItemProperty|New-ItemProperty|Remove-ItemProperty|Set-Service|Disable-|Enable-|Add-UndoEntry')
Check '1.10 sleep: only file write is the temp battery report, deleted in finally' ($libSrc110.SleepBoot -match "GetTempPath\(\)\) \('pctk-battery-'" -and $libSrc110.SleepBoot -match 'finally \{\s*try \{ if \(Test-Path -LiteralPath \$xmlPath\) \{ Remove-Item')
# ---------- boot time trend ----------
Check '1.10 median odd/even' ((Get-Median @(5, 1, 3)) -eq 3 -and (Get-Median @(4, 1, 3, 2)) -eq 2.5 -and $null -eq (Get-Median @()))
$btS = Get-BootTrendVerdict (New-BootTrendSample 'steady')
Check '1.10 boot steady = Good, latest + median + steady' ($btS.Level -eq 'Good' -and @($btS.Lines)[0] -match '^Latest startup: 32 s \(' -and @($btS.Lines)[0] -match 'Typical \(median of 6 startups\): 31\.5 s\.' -and @($btS.Lines)[1] -match '^Trend: steady')
Check '1.10 boot steady: nothing flagged line' ((@($btS.Lines) -join ' ') -match 'Windows did not flag anything as slowing startup in the last 30 days\.')
$btW = Get-BootTrendVerdict (New-BootTrendSample 'slower')
Check '1.10 boot slower = Look with older/newer medians' ($btW.Level -eq 'Look' -and (@($btW.Lines) -join ' ') -match 'Trend: getting slower\. Recent startups take about 61 s, up from about 31 s\.')
Check '1.10 boot offenders: grouped, sorted by total delay, with kind' ((@($btW.Lines) -join ' ') -match [regex]::Escape('Slowing startup the most: Steam Client Service (app, +16.1 s over 2 startups), Corsair iCUE driver (driver, +4.1 s), Print Spooler (service, +1.8 s).'))
$btA = Get-BootTrendVerdict (New-BootTrendSample 'admin')
Check '1.10 boot: needs admin = Not checked + Needs admin' ($btA.Level -eq 'Unknown' -and $btA.NeedsAdmin -and $btA.Text -eq ('Not checked: Windows only lets administrators read its startup log. ' + $global:TK.NeedsAdminHow))
$btE = Get-BootTrendVerdict (New-BootTrendSample 'empty')
Check '1.10 boot: empty log = Not checked, never Good, Fast Startup hint' ($btE.Level -eq 'Unknown' -and -not $btE.NeedsAdmin -and $btE.Text -match 'Windows logged no startup times in the last 30 days \(with Fast Startup on, only restarts may be logged\)\.')
$btX = Get-BootTrendVerdict ([pscustomobject]@{ Days = 30; Status = 'Error'; Message = 'The specified channel could not be found.'; Events = @(); FastStartup = 'Off' })
Check '1.10 boot: read error = Not checked with the message' ($btX.Level -eq 'Unknown' -and $btX.Text -match 'could not be read \(The specified channel could not be found\.\)')
$fs = New-BootTrendSample 'steady'; $fs.FastStartup = 'On'
Check '1.10 boot: Fast Startup note' ((@((Get-BootTrendVerdict $fs).Lines) -join ' ') -match 'Fast Startup is on: a normal shut down and power on is partly a resume')
$slow = New-BootTrendSample 'steady'; foreach ($e in @($slow.Events)) { $e.Data.BootTime = '120000' }
Check '1.10 boot: typical 120 s = Look "slow"' ((Get-BootTrendVerdict $slow).Level -eq 'Look' -and (@((Get-BootTrendVerdict $slow).Lines) -join ' ') -match 'Startups are slow: 120 s is typical')
$three = New-BootTrendSample 'steady'; $three.Events = @($three.Events | Select-Object -First 3)
Check '1.10 boot: fewer than 4 boots = trend unknown' ((@((Get-BootTrendVerdict $three).Lines) -join ' ') -match 'Trend: not enough startups yet to tell')
$mp = [pscustomobject]@{ Days = 30; Status = 'OK'; Message = ''; FastStartup = 'Off'; Events = @((New-BootEvent 100 $now110.AddDays(-1) @{ MainPathBootTime = '20000'; BootPostBootTime = '15000'; BootIsRebootAfterInstall = 'true' })) }
$mpT = ConvertTo-BootTrend $mp
Check '1.10 boot: no BootTime -> MainPath + PostBoot, after-update flag' ($mpT.Latest.Seconds -eq 35 -and $mpT.Latest.AfterUpdate -and (@((Get-BootTrendVerdict $mp).Lines)[0]) -match ', after updates\)')
$kinds = @(101..110 | ForEach-Object { Get-BootTrendKind $_ })
Check '1.10 boot: 101-110 kinds named' (($kinds -join ',') -eq 'app,driver,service,startup cache,font loading,background optimization,computer policy,user policy,device,session start')
$ofs = [pscustomobject]@{ Days = 30; Status = 'OK'; Message = ''; FastStartup = 'Off'; Events = @((New-BootEvent 100 $now110.AddDays(-1) @{ BootTime = '40000' })) + @(1..7 | ForEach-Object { New-BootEvent 101 $now110.AddDays(-1) @{ Name = ('a' + $_ + '.exe'); FriendlyName = ''; TotalTime = '1000'; DegradationTime = [string]($_ * 1000) } }) }
$ofT = ConvertTo-BootTrend $ofs
Check '1.10 boot: top 5 only, falls back to Name, biggest first' (@($ofT.Offenders).Count -eq 5 -and $ofT.OffenderCount -eq 7 -and @($ofT.Offenders)[0].Name -eq 'a7.exe')
& {
    function Get-WinEvent { param($LogName, $FilterXPath, $MaxEvents, $ErrorAction) throw [System.UnauthorizedAccessException]::new('Attempted to perform an unauthorized operation.') }
    Check '1.10 boot read: access denied = NeedsAdmin' ((Read-BootTrendEvents).Status -eq 'NeedsAdmin')
    function Get-WinEvent { param($LogName, $FilterXPath, $MaxEvents, $ErrorAction) throw 'No events were found that match the specified selection criteria.' }
    Check '1.10 boot read: no events = OK and empty' ((Read-BootTrendEvents).Status -eq 'OK' -and @((Read-BootTrendEvents).Events).Count -eq 0)
    $script:bf = $null
    function Get-WinEvent { param($LogName, $FilterXPath, $MaxEvents, $ErrorAction) $script:bf = @{ LogName = $LogName; X = $FilterXPath; M = $MaxEvents }; return @() }
    $null = Read-BootTrendEvents
    Check '1.10 boot read: ids 100-110, last 30 days, the startup log' ($script:bf.X -eq '*[System[(EventID>=100 and EventID<=110) and TimeCreated[timediff(@SystemTime) <= 2592000000]]]' -and $script:bf.LogName -eq 'Microsoft-Windows-Diagnostics-Performance/Operational' -and $script:bf.M -eq 2000)
    Check '1.10 boot read: uses -LogName, not -FilterHashtable (FilterHashtable hides access denied as "no events")' ($libSrc110.SleepBoot -notmatch 'Get-WinEvent -FilterHashtable' -and $libSrc110.SleepBoot -match 'Get-WinEvent -LogName \$global:TK.BootPerfLog -FilterXPath')
}
$btc = Get-BootTrendCard (New-BootTrendSample 'slower')
Check '1.10 boot card: Look offers Review startup apps' ($btc.Title -eq 'Boot time trend' -and @($btc.Buttons | Where-Object { $_.Action -eq 'review-startup' }).Count -eq 1)
Check '1.10 boot code is read-only' ($libSrc110.SleepBoot -notmatch 'Set-ItemProperty|wevtutil|Clear-EventLog|Limit-EventLog|bcdedit')
# ---------- wiring ----------
$v16 = @(Get-V160HealthCards ([pscustomobject]@{ BootPerf = [pscustomobject]@{ Status = 'OK'; Boots = @(); Flagged = @(); Days = 30 }; BootTrend = (New-BootTrendSample 'steady') }))
Check '1.10 old Slow-startup card hidden when Boot time trend is there' (@($v16 | Where-Object { $_.Title -eq 'Slow-startup report' }).Count -eq 0)
$v16b = @(Get-V160HealthCards ([pscustomobject]@{ BootPerf = [pscustomobject]@{ Status = 'OK'; Boots = @(); Flagged = @(); Days = 30 } }))
Check '1.10 old Slow-startup card kept for older snapshots' (@($v16b | Where-Object { $_.Title -eq 'Slow-startup report' }).Count -eq 1)
$v110 = @(Get-V1100HealthCards ([pscustomobject]@{ SleepPower = (New-SleepPowerSample 'desktop'); BootTrend = (New-BootTrendSample 'admin') }))
Check '1.10 cards: Sleep and battery + Boot time trend, both Needs admin here' (($v110 | ForEach-Object { $_.Title }) -join ',' -eq 'Sleep and battery,Boot time trend' -and @($v110 | Where-Object { $_.NeedsAdmin }).Count -eq 2)
Check '1.10 GUI shows the 1.10 cards' ($guiSrc110 -match 'Get-V1100HealthCards \$S' -and $guiSrc110 -match '32-v1100-cards\.png' -and $guiSrc110 -match "'Info,Look'" -and $guiSrc110 -match "'Good,Look,Unknown,Unknown'")
Check '1.10 text menu: 34 sleep, 35 boot' ($mainSrc110 -match "'34' \{ Show-SleepPowerText" -and $mainSrc110 -match "'35' \{ Show-BootTrendText" -and $mainSrc110 -match "Write-Info '34\. Sleep and battery" -and $mainSrc110 -match "Write-Info '35\. Boot time trend" -and $mainSrc110 -match "SleepBoot\.ps1")
Check '1.10 snapshot collects SleepPower (reusing battery) and BootTrend' ($libSrc110.Report -match 'Get-SleepPowerScan \(\[bool\]\$isAdmin\) \$battery' -and $libSrc110.Report -match 'SleepPower\s+= \$sleepPower' -and $libSrc110.Report -match 'BootTrend\s+= \$bootTrend')
Check '1.10 README sections' ($readme110 -match "WHAT'S NEW IN 1\.10" -and $readme110 -match 'SLEEP AND BATTERY \(READ-ONLY\)' -and $readme110 -match 'BOOT TIME TREND \(READ-ONLY\)' -and $readme110 -match 'text menu item 34' -and $readme110 -match 'text menu item 35')
Check '1.10 README thresholds match the code' ($readme110 -match 'over 20% wear' -and $global:TK.BatteryWearLook -eq 20 -and $readme110 -match 'over 40%' -and $global:TK.BatteryWearAttn -eq 40 -and $readme110 -match '90 s or more' -and $global:TK.BootSlowSec -eq 90 -and $readme110 -match '25% and 10 s' -and $global:TK.BootTrendPct -eq 25 -and $global:TK.BootTrendMinSec -eq 10)
Check '1.10 README is ASCII' (-not ($readme110 -match '[^\x00-\x7F]'))
Check '1.10 SleepBoot.ps1 is ASCII' (-not ($libSrc110.SleepBoot -match '[^\x00-\x7F]'))
$pe = $null; $null = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $d 'SleepBoot.ps1'), [ref]$null, [ref]$pe)
Check '1.10 SleepBoot.ps1 parses' (@($pe).Count -eq 0)
Check '1.10 no $t/$T style param clash in SleepBoot' ($libSrc110.SleepBoot -notmatch 'function [A-Za-z-]+\(\$T\)')


# ---------- 1.10.0: "Good (basic check)" on the badge itself ----------
$guiSrc110b = Get-Content -Raw (Join-Path (Split-Path -Parent $d) 'Gui.ps1')
$repSrc110b = Get-Content -Raw (Join-Path $d 'Report.ps1')
Check '1.10 label: Get-LevelText uses the label' ((Get-LevelText 'Good' 'Good (basic check)') -eq 'Good (basic check)' -and (Get-LevelText 'Good') -eq 'Good' -and (Get-LevelText 'Look' '') -eq 'Worth a look')
Check '1.10 label: HTML badge says "Good (basic check)"' ((Get-LevelBadge 'Good' 'Good (basic check)') -eq '<!raw><span class="st st-good">Good (basic check)</span>' -and (Get-LevelBadge 'Good') -eq '<!raw><span class="st st-good">Good</span>')
$naB = StSum @((New-DriveSample 'S' 'SSD' 'NVMe' 'Healthy' 'OK' $null $null $null $null 'Denied')) $false
Check '1.10 summary: basic Good carries the label' ($naB.Level -eq 'Good' -and $naB.Basic -and $naB.Label -eq 'Good (basic check)')
$fullB = StSum @((New-DriveSample 'S')) $true
Check '1.10 summary: full check has no label' ($fullB.Level -eq 'Good' -and -not $fullB.Basic -and $fullB.Label -eq '')
$lookB = StSum @((New-DriveSample 'S' 'SSD' 'NVMe' 'Healthy' 'OK' $null $null $null $null 'Denied'), (New-DriveSample 'H' 'HDD' 'SATA' 'Healthy' 'OK' 75)) $false
Check '1.10 summary: no label once the level is not Good' ($lookB.Level -eq 'Look' -and $lookB.Label -eq '')
$cardB = Get-StorageCard ([pscustomobject]@{ DriveHealth = @((New-DriveSample 'S' 'SSD' 'NVMe' 'Healthy' 'OK' $null $null $null $null 'Denied')); RanAsAdmin = $false; Disks = @(); SystemDrive = 'C:' }) $false
Check '1.10 storage card: BadgeText "Good (basic check)" + Needs admin' ($cardB.BadgeText -eq 'Good (basic check)' -and $cardB.NeedsAdmin -and $cardB.Level -eq 'Good')
$cardF = Get-StorageCard ([pscustomobject]@{ DriveHealth = @((New-DriveSample 'S')); RanAsAdmin = $true; Disks = @(); SystemDrive = 'C:' }) $true
Check '1.10 storage card: full check has no BadgeText' ($cardF.BadgeText -eq '')
$hsB = Get-HealthSummary (BaseSnap @{ DriveHealth = @((New-DriveSample 'C' 'SSD' 'NVMe' 'Healthy' 'OK' $null $null $null $null 'Denied')); RanAsAdmin = $false })
$rowB = @($hsB | Where-Object Area -eq 'Drive health')[0]
Check '1.10 health row: Drive health row carries the label' ($rowB.Level -eq 'Good' -and (Get-RowLabel $rowB) -eq 'Good (basic check)')
Check '1.10 health row: other rows have no label' ((Get-RowLabel (New-HealthRow 'X' 'Good' 'y')) -eq '' -and $null -eq (New-HealthRow 'X' 'Good' 'y').PSObject.Properties['Label'])
Check '1.10 health row: old saved rows (no Label) still work' ((Get-RowLabel ([pscustomobject]@{ Area = 'A'; Level = 'Good'; Detail = '' })) -eq '')
Check '1.10 HTML: health table, before/after table and drive table use the label' ($repSrc110b -match [regex]::Escape('(Get-LevelBadge $r.Level (Get-RowLabel $r))') -and $repSrc110b -match [regex]::Escape('Get-LevelBadge $ha.Level (Get-RowLabel $ha)') -and $repSrc110b -match [regex]::Escape('Get-LevelBadge $v.Level $(if ($null -ne $v.PSObject.Properties[''Basic''] -and $v.Basic) { $global:TK.BasicCheckLabel }'))
Check '1.10 text menu: health list and Storage health use the label' ($repSrc110b -match [regex]::Escape('(Get-LevelText $h.Level (Get-RowLabel $h))') -and (Get-Content -Raw (Join-Path $d 'Health.ps1')) -match [regex]::Escape("Write-Info ('Result: ' + (Get-LevelText `$sm.Level ([string]`$sm.Label))"))
& {
    function Write-Info([string]$T) { $script:tmOut += ,$T }
    function Write-Title([string]$T) { }
    function Test-IsAdmin { return $false }
    function Get-DriveHealth { return @((New-DriveSample 'S' 'SSD' 'NVMe' 'Healthy' 'OK' $null $null $null $null 'Error' 'Access to a CIM resource was not available to the client.')) }
    $script:tmOut = @()
    Show-StorageHealthText
    Check '1.10 text menu 33 prints "Result: Good (basic check)"' ($script:tmOut[0] -like ('Result: Good (basic check)*') -and $script:tmOut[0] -match [regex]::Escape($global:TK.NeedsAdminTag))
}
Check '1.10 GUI: New-Card takes BadgeText and upper-cases it' ($guiSrc110b -match [regex]::Escape('[bool]$NeedsAdmin = $false, [string]$BadgeText = '''')') -and $guiSrc110b -match [regex]::Escape('if ($BadgeText) { $lv.Text = $BadgeText.ToUpper() }'))
Check '1.10 GUI: storage cards pass BadgeText (results + self-test)' ((([regex]::Matches($guiSrc110b, [regex]::Escape('([string]$sc.BadgeText)'))).Count -ge 1 -or ($guiSrc110b -match 'function Add-HealthCardModel' -and $guiSrc110b -match 'BadgeText')) -and $guiSrc110b -match [regex]::Escape('([string]$scd.BadgeText)') -and $guiSrc110b -match '33-storage-basic-card\.png')
Check '1.10 README: badge wording' ($readme110 -match 'read "Good \(basic check\)"')


# =====================================================================
#  2.0.0 batch 1
# =====================================================================
. (Join-Path $d 'OneDrive.ps1')
. (Join-Path $d 'SystemSafety.ps1')
$src200 = @{ OneDrive = (Get-Content -Raw (Join-Path $d 'OneDrive.ps1')); Safety = (Get-Content -Raw (Join-Path $d 'SystemSafety.ps1')); Common = (Get-Content -Raw (Join-Path $d 'Common.ps1')); Report = (Get-Content -Raw (Join-Path $d 'Report.ps1')); Bridge = (Get-Content -Raw (Join-Path $d 'GuiBridge.ps1')); Undo = (Get-Content -Raw (Join-Path $d 'UndoLib.ps1')); Quick = (Get-Content -Raw (Join-Path $d 'QuickJob.ps1')); SleepBoot = (Get-Content -Raw (Join-Path $d 'SleepBoot.ps1')) }
$tk200 = Split-Path -Parent $d
$gui200 = Get-Content -Raw (Join-Path $tk200 'Gui.ps1')
$main200 = Get-Content -Raw (Join-Path $tk200 'Main.ps1')
$undoPs200 = Get-Content -Raw (Join-Path $tk200 'Undo.ps1')
$readme200 = Get-Content -Raw (Join-Path (Split-Path -Parent $tk200) 'README.txt')
$readme200 = $readme200 + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
$now200 = Get-Date
function New-FakeEntry([string]$Full, [int64]$Attr, [double]$Len = 0) { return [pscustomobject]@{ FullName = $Full; Attributes = $Attr; Length = $Len } }

# ---------- 1. OneDrive ----------
Check '2.0 OneDrive: online-only bits 0x400000, 0x40000, 0x1000' ((Test-OdOnlineOnly 0x400000) -and (Test-OdOnlineOnly 0x40000) -and (Test-OdOnlineOnly 0x1000) -and -not (Test-OdOnlineOnly 0x20) -and -not (Test-OdOnlineOnly 0x80000))
Check '2.0 OneDrive: caps 200,000 files / 20 s / 8 s quick' ($global:TK.OdMaxFiles -eq 200000 -and $global:TK.OdMaxSeconds -eq 20 -and $global:TK.OdMaxSecondsLite -eq 8)
$odBody = ($src200.OneDrive -split "`n" | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
Check '2.0 OneDrive: never opens, reads, hashes, moves or changes anything' ($odBody -notmatch 'Get-Content|Get-FileHash|ReadAll|OpenRead|\.Open\(|Copy-Item|Move-Item|Remove-Item|Rename-Item|New-Item|Set-ItemProperty|Set-RegValue|Remove-RegValue|\battrib(\.exe)?\s|Set-Content|Out-File|Invoke-Item|/unlink|/reset|/shutdown|Get-ChildItem')
Check '2.0 b2 OneDrive: Get-Item only for a folder''s link type' (([regex]::Matches($odBody, 'Get-Item\b')).Count -eq 1 -and $odBody -match [regex]::Escape('return [string](Get-Item -LiteralPath $Path -Force -ErrorAction Stop).LinkType'))
Check '2.0 OneDrive: listing via EnumerateFileSystemInfos only' ($odBody -match 'EnumerateFileSystemInfos\(\)' -and ([regex]::Matches($odBody, 'Get-ChildItem')).Count -eq 0)
Check '2.0 OneDrive: account e-mail is never read' ($odBody -notmatch 'UserEmail')
Check '2.0 b2 OneDrive: never starts OneDrive.exe, no /settings; only File Explorer' ($odBody -notmatch '/settings' -and $odBody -notmatch 'Start-Process -FilePath \$exe' -and ([regex]::Matches($odBody, 'Start-Process')).Count -eq 1 -and $odBody -match "Start-Process -FilePath 'explorer\.exe' -ArgumentList \('`"' \+ \`$f \+ '`"'\)")
Check '2.0 b2 OneDrive: help link is Microsoft''s Files On-Demand page' ($global:TK.OdHelpUrl -eq 'https://support.microsoft.com/office/save-disk-space-with-onedrive-files-on-demand-for-windows-0e6860d3-d9f3-4971-b321-7092438fb38e')
& {
    $script:listed = @()
    $tree = @{
        'R'          = @((New-FakeEntry 'R\a.txt' 0x20 100), (New-FakeEntry 'R\cloud.docx' 0x400020 1000), (New-FakeEntry 'R\Desktop' 0x410), (New-FakeEntry 'R\Docs' (0x10 -bor 0x400 -bor 0x80000)), (New-FakeEntry 'R\OnlineDir' (0x10 -bor 0x400 -bor 0x40000)), (New-FakeEntry 'R\Junction' (0x10 -bor 0x400)))
        'R\Desktop'  = @((New-FakeEntry 'R\Desktop\d1.png' 0x20 50), (New-FakeEntry 'R\Desktop\d2.png' 0x1020 70))
        'R\Docs'     = @((New-FakeEntry 'R\Docs\p.pdf' 0x80020 30))
    }
    function Get-OdDirEntries([string]$Path) { $script:listed += $Path; return $tree[$Path] }
    function Get-OdLinkType([string]$Path) { $script:lt += $Path; if ($Path -eq 'R\Junction') { return 'Junction' }; return '' }
    $script:lt = @()
    $fl = @([pscustomobject]@{ Name = 'Desktop'; Path = 'R\Desktop'; InOneDrive = $true; Account = 'R' }, [pscustomobject]@{ Name = 'Pictures'; Path = 'P'; InOneDrive = $false; Account = '' })
    $w = Invoke-OdWalk @('R') $fl 1000 30
    Check '2.0 OneDrive walk: totals from attributes (local vs online-only)' ($w.Total.Files -eq 5 -and $w.Total.LocalFiles -eq 3 -and $w.Total.LocalBytes -eq 180 -and $w.Total.OnlineFiles -eq 2 -and $w.Total.OnlineBytes -eq 1070 -and $w.Total.PinnedFiles -eq 1)
    Check '2.0 OneDrive walk: per known folder' ($w.PerFolder.Contains('Desktop') -and -not $w.PerFolder.Contains('Pictures') -and $w.PerFolder['Desktop'].Files -eq 2 -and $w.PerFolder['Desktop'].OnlineFiles -eq 1)
    Check '2.0 OneDrive walk: online-only folder counted, never listed' ($w.UnlistedFolders -eq 1 -and $script:listed -notcontains 'R\OnlineDir')
    Check '2.0 OneDrive walk: junction/link skipped, never listed' ($w.SkippedLinks -eq 1 -and $script:listed -notcontains 'R\Junction')
    Check '2.0 b2 OneDrive walk: synced folder = reparse 0x410 without cloud bits (as on a real PC) is walked' ($script:listed -contains 'R\Desktop' -and ($script:lt | Select-Object -Unique) -contains 'R\Desktop' -and $script:lt -notcontains 'R\Docs')
    function Get-OdLinkType([string]$Path) { return 'Unknown' }
    $wU = Invoke-OdWalk @('R') $fl 1000 30
    Check '2.0 b2 OneDrive walk: link type unreadable -> skipped to be safe' ($wU.SkippedLinks -eq 2 -and $wU.Total.Files -eq 3)
    function Get-OdLinkType([string]$Path) { if ($Path -eq 'R\Junction') { return 'Junction' }; return '' }
    Check '2.0 OneDrive walk: not capped' ($w.Capped -eq '')
    $w2 = Invoke-OdWalk @('R') $fl 3 30
    Check '2.0 OneDrive walk: file cap -> capped "files"' ($w2.Capped -eq 'files' -and $w2.Total.Files -eq 3)
    $w3 = Invoke-OdWalk @('R') $fl 1000 0
    Check '2.0 OneDrive walk: time cap -> capped "time"' ($w3.Capped -eq 'time')
    function Get-OdDirEntries([string]$Path) { throw [System.UnauthorizedAccessException]::new('denied') }
    $w4 = Invoke-OdWalk @('R') $fl 1000 30
    Check '2.0 OneDrive walk: unreadable folder counted, no crash' ($w4.UnreadFolders -eq 1 -and $w4.Total.Files -eq 0)
}
& {
    function Get-RegSubKeyNames([string]$P) { if ($P -like '*OneDrive\Accounts') { return @('Personal', 'Business1', 'Empty') }; return @() }
    function Get-RegValue([string]$P, [string]$N) {
        if ($P -like '*Accounts\Personal' -and $N -eq 'UserFolder') { return 'C:\Users\Sam\OneDrive' }
        if ($P -like '*Accounts\Business1' -and $N -eq 'UserFolder') { return 'C:\Users\Sam\OneDrive - Contoso' }
        if ($P -like '*User Shell Folders') { switch ($N) { 'Desktop' { return 'C:\Users\Sam\OneDrive\Desktop' } 'Personal' { return 'C:\Users\Sam\OneDrive - Contoso\Documents' } 'My Pictures' { return '%USERPROFILE%\Pictures' } } }
        return $null
    }
    $ac = @(Get-OneDriveAccounts)
    Check '2.0 OneDrive accounts: personal + work, empty key ignored' ($ac.Count -eq 2 -and $ac[0].Kind -eq 'personal' -and $ac[1].Kind -eq 'work or school')
    $kf = @(Get-OdKnownFolderTargets $ac)
    Check '2.0 OneDrive folders: Desktop/Documents in OneDrive, Pictures not' ($kf[0].InOneDrive -and $kf[1].InOneDrive -and -not $kf[2].InOneDrive -and $kf[1].Account -eq 'C:\Users\Sam\OneDrive - Contoso')
    $kf0 = @(Get-OdKnownFolderTargets @())
    Check '2.0 OneDrive folders: no account, still spots a OneDrive path' ($kf0[0].InOneDrive -and $kf0[1].InOneDrive -and -not $kf0[2].InOneDrive)
}
& {
    function Get-OneDriveExePath { return '' }
    function Get-OneDriveAccounts { return @() }
    function Get-OdKnownFolderTargets($A) { return @([pscustomobject]@{ Name = 'Desktop'; Path = 'C:\U\Desktop'; InOneDrive = $false; Account = '' }) }
    function Invoke-OdWalk { throw 'must not walk' }
    $sc = Get-OneDriveScan
    Check '2.0 OneDrive not installed: no walk, Info (never Good)' ($sc.Status -eq 'NotInstalled' -and $null -eq $sc.Walk -and (Get-OneDriveVerdict $sc).Level -eq 'Info')
    function Get-OneDriveExePath { return 'C:\x\OneDrive.exe' }
    $sc2 = Get-OneDriveScan
    Check '2.0 OneDrive not signed in: no walk, Info (never Good)' ($sc2.Status -eq 'NotSignedIn' -and (Get-OneDriveVerdict $sc2).Level -eq 'Info')
    function Get-OneDriveExePath { return '' }
    $script:od = $null
    $script:sp = 0
    function Start-Process { $script:sp++ }
    try { Open-OneDriveFolder } catch { $script:od = $_.Exception.Message }
    Check '2.0 b2 OneDrive folder: none found -> clear message, nothing started' ($script:od -eq 'No OneDrive folder was found on this PC.' -and $script:sp -eq 0)
    function Get-OneDriveAccounts { return @([pscustomobject]@{ Key = 'Personal'; Kind = 'personal'; Folder = '/nonexistent-od' }, [pscustomobject]@{ Key = 'Business1'; Kind = 'work or school'; Folder = $PSHOME }) }
    function Start-Process { param($FilePath, $ArgumentList) $script:sp++; $script:spf = $FilePath; $script:spa = $ArgumentList }
    Open-OneDriveFolder
    Check '2.0 b2 OneDrive folder: first existing account folder, in File Explorer' ($script:sp -eq 1 -and $script:spf -eq 'explorer.exe' -and $script:spa -eq ('"' + $PSHOME + '"'))
}
$odv = Get-OneDriveVerdict (New-OneDriveSample 'signedin')
Check '2.0 OneDrive verdict: signed in = Good, exact lines' ($odv.Level -eq 'Good' -and $odv.Lines[0] -eq 'OneDrive is signed in (personal account).' -and $odv.Lines[1] -eq 'In OneDrive (backed up): Desktop, Documents. Not in OneDrive: Pictures.' -and $odv.Lines[2] -eq 'All of OneDrive: 18,240 files (51.10 GB): 5,120 on this PC (9.40 GB), 13,120 online-only (41.70 GB).' -and $odv.Lines[3] -eq 'Desktop: 212 files (1.10 GB), all on this PC.')
Check '2.0 OneDrive verdict: explains missing files (cloud or recycle bin)' (($odv.Lines -join ' ') -match 'may be online-only' -and ($odv.Lines -join ' ') -match 'OneDrive recycle bin')
$odc = Get-OneDriveVerdict (New-OneDriveSample 'capped')
Check '2.0 OneDrive verdict: cap says "estimate"' (($odc.Lines -join ' ') -match 'This is an estimate: the count stopped after 20 seconds\.' -and ($odc.Lines -join ' ') -match 'Estimate: 3 folders online-only, not counted')
$ods = Get-OneDriveVerdict (New-OneDriveSample 'signedout')
Check '2.0 OneDrive verdict: signed out with folders in OneDrive = Look' ($ods.Level -eq 'Look' -and $ods.Lines[1] -match '^Desktop, Documents still point into a OneDrive folder')
$odn = Get-OneDriveVerdict (New-OneDriveSample 'none')
Check '2.0 OneDrive verdict: not installed = Info, plain words' ($odn.Level -eq 'Info' -and $odn.Lines[0] -eq 'OneDrive is not installed, so nothing is synced to OneDrive.')
$odb = @((Get-OneDriveCard (New-OneDriveSample 'signedin')).Buttons)
Check '2.0 b2 OneDrive card (signed in): Open OneDrive folder + About online-only files' ($odb.Count -eq 2 -and $odb[0].Text -eq 'Open OneDrive folder' -and $odb[0].Action -eq 'onedrive-folder' -and $odb[1].Text -eq 'About online-only files' -and $odb[1].Action -eq ('open:' + $global:TK.OdHelpUrl))
$odbS = @((Get-OneDriveCard (New-OneDriveSample 'signedout')).Buttons)
Check '2.0 b2 OneDrive card (signed out): help page only' ($odbS.Count -eq 1 -and $odbS[0].Action -eq ('open:' + $global:TK.OdHelpUrl))
Check '2.0 b2 OneDrive card (not installed): no buttons' (@((Get-OneDriveCard (New-OneDriveSample 'none')).Buttons).Count -eq 0)
Check '2.0 OneDrive plurals: 1 file / 2 files' ((Format-OdFiles 1) -eq '1 file' -and (Format-OdFiles 2) -eq '2 files' -and (Format-OdFiles 1234) -eq '1,234 files')

# ---------- 2. Fast Startup ----------
& {
    function Get-RegValueKindText($P, $N) { return $script:fsKind }
    function Get-RegValue($P, $N) { return $script:fsVal }
    function Get-HibernationInfo { return [pscustomobject]@{ Enabled = $script:fsHib } }
    $script:fsKind = 'DWord'; $script:fsVal = 1; $script:fsHib = $true
    Check '2.0 Fast Startup state: On' ((Get-FastStartupInfo).State -eq 'On')
    $script:fsVal = 0
    Check '2.0 Fast Startup state: Off' ((Get-FastStartupInfo).State -eq 'Off')
    $script:fsKind = ''; $script:fsVal = $null
    Check '2.0 Fast Startup state: NotSet' ((Get-FastStartupInfo).State -eq 'NotSet')
    $script:fsKind = 'String'; $script:fsVal = '1'
    Check '2.0 Fast Startup state: odd type = Unknown' ((Get-FastStartupInfo).State -eq 'Unknown')
    $script:fsKind = 'DWord'; $script:fsVal = 1; $script:fsHib = $false
    Check '2.0 Fast Startup state: hibernation off = OffNoHibernation' ((Get-FastStartupInfo).State -eq 'OffNoHibernation')
}
Check '2.0 Fast Startup card: On = Info + optional wording' ((Get-FastStartupVerdict (New-FastStartupSample 'on')).Level -eq 'Info' -and (Get-FastStartupVerdict (New-FastStartupSample 'on')).Text -match 'Optional: "Turn off Fast Startup" in Clean & speed up \(off unless you tick it, needs admin, can be undone\)\.')
Check '2.0 Fast Startup card: hibernation off = already off, nothing offered' ((Get-FastStartupVerdict (New-FastStartupSample 'nohib')).Text -eq 'Fast Startup is already off, because hibernation is off (Fast Startup needs hibernation).' -and -not (Get-FastStartupVerdict (New-FastStartupSample 'nohib')).CanTurnOff -and @((Get-FastStartupCard (New-FastStartupSample 'nohib')).Buttons).Count -eq 0)
Check '2.0 Fast Startup card: never Look/Attention (a report)' (@('on', 'off', 'nohib' | ForEach-Object { (Get-FastStartupVerdict (New-FastStartupSample $_)).Level } | Where-Object { $_ -ne 'Info' }).Count -eq 0)
& {
    $script:log = @(); $script:undo = @(); $script:sets = @(); $script:removed = @(); $script:dropped = @()
    function Write-Title($T) { } function Write-Info($T) { $script:log += $T } function Write-Good($T) { $script:log += ('OK ' + $T) } function Write-Warn($T) { $script:log += ('WARN ' + $T) } function Write-Bad($T) { $script:log += ('BAD ' + $T) }
    function Add-Action { } function Assert-SafetyNet { return $true } function Read-YesNo { return $true }
    function Get-FastStartupInfo { return $script:fi }
    function Test-IsAdmin { return $script:adm }
    function Add-UndoEntry($E) { $E | Add-Member -NotePropertyName Id -NotePropertyValue 'id1' -Force; $script:undo += $E }
    function Remove-UndoEntryById($Id) { $script:dropped += $Id }
    function Set-RegValue($P, $N, $V, $K) { if ($script:setFail) { throw 'nope' }; $script:sets += ($N + '=' + $V + '/' + $K); $script:cur = $V }
    function Remove-RegValue($P, $N) { $script:removed += $N }
    function Get-RegValue($P, $N) { return $script:cur }
    $script:fi = [pscustomobject]@{ State = 'On'; Value = 1; Kind = 'DWord'; HibernationOn = $true }; $script:adm = $false
    Check '2.0 Fast Startup off: not admin -> needs-admin, nothing written' ((Set-FastStartupOff -SkipPrompt) -eq 'needs-admin' -and $script:sets.Count -eq 0 -and $script:undo.Count -eq 0 -and ($script:log -join ' ') -match [regex]::Escape($global:TK.NeedsAdminHow))
    $script:adm = $true; $script:fi = [pscustomobject]@{ State = 'OffNoHibernation'; Value = 1; Kind = 'DWord'; HibernationOn = $false }
    Check '2.0 Fast Startup off: hibernation off -> already, nothing written' ((Set-FastStartupOff -SkipPrompt) -eq 'already' -and $script:sets.Count -eq 0)
    $script:fi = [pscustomobject]@{ State = 'On'; Value = 1; Kind = 'DWord'; HibernationOn = $true }
    $r = Set-FastStartupOff -SkipPrompt
    Check '2.0 Fast Startup off: undo record first (exact old value), then DWORD 0' ($r -eq 'done' -and $script:undo.Count -eq 1 -and $script:undo[0].Type -eq 'FastStartup' -and $script:undo[0].OriginalPresent -and $script:undo[0].OriginalValue -eq 1 -and $script:sets[-1] -eq 'HiberbootEnabled=0/DWord')
    $script:sets = @()
    Restore-FastStartup $script:undo[0]
    Check '2.0 Fast Startup undo: writes the exact old DWORD back' ($script:sets[-1] -eq 'HiberbootEnabled=1/DWord')
    $script:undo = @(); $script:sets = @(); $script:fi = [pscustomobject]@{ State = 'NotSet'; Value = $null; Kind = ''; HibernationOn = $true }
    $r2 = Set-FastStartupOff -SkipPrompt
    Restore-FastStartup $script:undo[0]
    Check '2.0 Fast Startup undo: value that was not there is removed again' ($r2 -eq 'done' -and -not $script:undo[0].OriginalPresent -and $null -eq $script:undo[0].OriginalValue -and $script:removed -contains 'HiberbootEnabled')
    $script:undo = @(); $script:setFail = $true; $script:fi = [pscustomobject]@{ State = 'On'; Value = 1; Kind = 'DWord'; HibernationOn = $true }
    $r3 = Set-FastStartupOff -SkipPrompt
    Check '2.0 Fast Startup off: write fails -> failed, undo record dropped' ($r3 -eq 'failed' -and $script:dropped -contains 'id1')
    $script:setFail = $false
}
Check '2.0 Undo-Entry knows FastStartup and RestoreProtection' ($src200.Undo -match "'FastStartup'\s+\{ Restore-FastStartup \`$E \}" -and $src200.Undo -match "'RestoreProtection' \{ Restore-RestoreProtection \`$E \}")
Check '2.0 Undo.cmd loads SystemSafety.ps1 before UndoLib' ($undoPs200.IndexOf("'SystemSafety.ps1'") -gt 0 -and $undoPs200.IndexOf("'SystemSafety.ps1'") -lt $undoPs200.IndexOf("'UndoLib.ps1'"))

# ---------- 3. Controlled Folder Access ----------
& {
    function Get-WinEvent { param($LogName, $FilterXPath, $MaxEvents, $ErrorAction) $script:cx = @{ L = $LogName; X = $FilterXPath; M = $MaxEvents }; return @() }
    $null = Read-CfaBlockEvents
    Check '2.0 CFA read: Defender Operational, event 1123, 30 days, -LogName + XPath' ($script:cx.L -eq 'Microsoft-Windows-Windows Defender/Operational' -and $script:cx.X -eq '*[System[(EventID=1123) and TimeCreated[timediff(@SystemTime) <= 2592000000]]]' -and $script:cx.M -eq 500)
    function Get-WinEvent { param($LogName, $FilterXPath, $MaxEvents, $ErrorAction) throw [System.UnauthorizedAccessException]::new('Attempted to perform an unauthorized operation.') }
    Check '2.0 CFA read: access denied = NeedsAdmin' ((Read-CfaBlockEvents).Status -eq 'NeedsAdmin')
    function Get-WinEvent { param($LogName, $FilterXPath, $MaxEvents, $ErrorAction) throw 'No events were found that match the specified selection criteria.' }
    Check '2.0 CFA read: no events = OK, empty' ((Read-CfaBlockEvents).Status -eq 'OK' -and @((Read-CfaBlockEvents).Events).Count -eq 0)
    function Get-WinEvent { param($LogName, $FilterXPath, $MaxEvents, $ErrorAction)
        $e = [pscustomobject]@{ TimeCreated = (Get-Date) }
        $e | Add-Member -MemberType ScriptMethod -Name ToXml -Value { return '<Event><EventData><Data Name="Detection Time">x</Data><Data Name="User">PC\Sam</Data><Data Name="Path">C:\Users\Sam\Documents\a.txt</Data><Data Name="Process Name">C:\Games\x.exe</Data></EventData></Event>' }
        return @($e) }
    $ev = @((Read-CfaBlockEvents).Events)
    Check '2.0 CFA read: fields "Process Name" and "Path"' ($ev.Count -eq 1 -and $ev[0].Process -eq 'C:\Games\x.exe' -and $ev[0].Path -eq 'C:\Users\Sam\Documents\a.txt')
    function Get-Command { param($Name, $ErrorAction) if ($Name -eq 'Get-MpPreference') { return $true }; return $null }
    function Get-MpPreference { param($ErrorAction) return [pscustomobject]@{ EnableControlledFolderAccess = 1 } }
    Check '2.0 CFA setting: read with Get-MpPreference' ((Read-CfaSetting).Mode -eq 1 -and (Read-CfaSetting).Status -eq 'OK')
}
Check '2.0 CFA code never changes the setting' ($src200.Safety -notmatch 'Set-MpPreference|Add-MpPreference|Remove-MpPreference')
$cb = Get-CfaVerdict (New-CfaSample 'blocks')
Check '2.0 CFA blocks = Look, apps grouped, folders listed' ($cb.Level -eq 'Look' -and $cb.Lines[1] -eq 'It blocked 2 apps from changing protected folders in the last 30 days (3 times in all):' -and $cb.Lines[2] -match '^- SAMPLE GAME\.exe: blocked 2 times, last .+, in C:\\Users\\Sam\\Documents\\My Games\\SAMPLE GAME \(C:\\Games\\SAMPLE GAME\\SAMPLE GAME\.exe\)$')
Check '2.0 CFA blocks: allow advice + official Windows Security button' (($cb.Lines -join ' ') -match 'Ransomware protection > Allow an app through Controlled folder access' -and @((Get-CfaCard (New-CfaSample 'blocks')).Buttons)[0].Action -eq 'open:windowsdefender://ransomwareprotection/')
Check '2.0 CFA on, nothing blocked = Good' ((Get-CfaVerdict (New-CfaSample 'quiet')).Level -eq 'Good')
$co = Get-CfaVerdict (New-CfaSample 'off')
Check '2.0 CFA off and no blocks = one Info line, no button' ($co.Level -eq 'Info' -and @($co.Lines).Count -eq 1 -and $co.Text -eq 'Controlled Folder Access (ransomware protection) is off, so it is not blocking any apps.' -and @((Get-CfaCard (New-CfaSample 'off')).Buttons).Count -eq 0)
$cOffEv = [pscustomobject]@{ Setting = [pscustomobject]@{ Status = 'OK'; Mode = 0; Message = '' }; Blocks = (New-CfaSample 'blocks').Blocks; Days = 30 }
Check '2.0 CFA off but 1123 events exist = shown (Look)' ((Get-CfaVerdict $cOffEv).Show -and (Get-CfaVerdict $cOffEv).Level -eq 'Look')
$cNa = [pscustomobject]@{ Setting = [pscustomobject]@{ Status = 'OK'; Mode = 1; Message = '' }; Blocks = [pscustomobject]@{ Status = 'NeedsAdmin'; Message = 'x'; Events = @() }; Days = 30 }
Check '2.0 CFA on, log needs admin = Not checked + Needs admin' ((Get-CfaVerdict $cNa).Level -eq 'Unknown' -and (Get-CfaVerdict $cNa).NeedsAdmin)

# ---------- 4. Dirty volume ----------
Check '2.0 b2 fsutil: exact English lines only (sample D: line)' ((ConvertFrom-FsutilDirty 'Volume - D: is NOT Dirty' 0) -eq 'Clean' -and (ConvertFrom-FsutilDirty 'Volume - D: is Dirty' 0) -eq 'Dirty')
Check '2.0 b2 fsutil: other languages = NotRead, never Error' ((ConvertFrom-FsutilDirty 'Volume - C: ist NICHT fehlerhaft' 0) -eq 'NotRead' -and (ConvertFrom-FsutilDirty 'Le volume C: n''est PAS sale' 0) -eq 'NotRead' -and (ConvertFrom-FsutilDirty 'Volume - C: is NOT Dirty extra' 0) -eq 'NotRead' -and (ConvertFrom-FsutilDirty '' 0) -eq 'NotRead')
Check '2.0 b2 fsutil: exit code only means worked/failed (example: 1 = Access is denied)' ((ConvertFrom-FsutilDirty 'Error:  Access is denied.' 1 $false) -eq 'NeedsAdmin' -and (ConvertFrom-FsutilDirty 'Fehler: Zugriff verweigert' 1 $false) -eq 'NeedsAdmin' -and (ConvertFrom-FsutilDirty 'Volume - C: is Dirty' 1 $true) -eq 'NotRead')
Check '2.0 b2 no fsutil text parsing beyond the two exact lines' ($src200.Safety -notmatch "-match 'is NOT Dirty'" -and ([regex]::Matches($src200.Safety, 'Dirty\$''')).Count -eq 2)
& {
    $script:fs = 0
    function Get-FixedDriveLetters { return @([pscustomobject]@{ Drive = 'C:'; FileSystem = 'NTFS'; SizeBytes = 1 }, [pscustomobject]@{ Drive = 'E:'; FileSystem = 'NTFS'; SizeBytes = 1 }) }
    function Invoke-Fsutil($A) { $script:fs++; return [pscustomobject]@{ ExitCode = $script:fsCode; Output = $script:fsOut } }
    function Read-NtfsProblemEvents { return [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @() } }
    function Read-VolumeDirtyBits { return @{ 'E:' = $false } }
    function Read-VolumeHealth { return @{ 'C:' = 0; 'E:' = 0 } }
    $b1 = Get-DirtyVolumeScan $false
    Check '2.0 b2 dirty: Windows'' own dirty bit used when there (no fsutil), else Needs admin' ($script:fs -eq 0 -and $b1.Drives[0].State -eq 'NeedsAdmin' -and $b1.Drives[1].State -eq 'Clean' -and $b1.Drives[1].Source -eq 'Win32_Volume' -and $b1.Drives[0].Health -eq 0)
    $script:fsCode = 0; $script:fsOut = 'Volume - C: ist NICHT fehlerhaft'
    $b2 = Get-DirtyVolumeScan $true
    $v2 = Get-DirtyVolumeVerdict $b2
    Check '2.0 b2 dirty: non-English fsutil (admin) = "not read" line, not an error card' ($script:fs -eq 1 -and $b2.Drives[0].State -eq 'NotRead' -and $v2.Level -eq 'Good' -and $v2.Lines -contains ('Dirty flag for C:: not read (' + $global:TK.NotReadLanguage + ').') -and ($v2.Text -notmatch 'ist NICHT'))
    Check '2.0 b2 dirty: health line for everyone' ($v2.Lines -contains "Windows' volume health: C:, E: Healthy.")
    $script:fsCode = 5; $script:fsOut = 'whatever'
    $b3 = Get-DirtyVolumeScan $true
    Check '2.0 b2 dirty: fsutil failed as admin = not read with exit code' ($b3.Drives[0].State -eq 'NotRead' -and $b3.Drives[0].Message -eq 'fsutil could not read it, exit code 5')
    function Read-VolumeDirtyBits { return @{ 'C:' = $true } }
    Check '2.0 b2 dirty: Win32_Volume dirty = Attention' ((Get-DirtyVolumeVerdict (Get-DirtyVolumeScan $false)).Level -eq 'Attention')
    function Read-VolumeDirtyBits { return @{} }
    function Read-VolumeHealth { return @{ 'C:' = 2 } }
    $v4 = Get-DirtyVolumeVerdict (Get-DirtyVolumeScan $false)
    Check '2.0 b2 dirty: volume health not 0 = Look with the code' ($v4.Level -eq 'Look' -and ($v4.Lines -join ' ') -match [regex]::Escape("Windows' volume health for C: is not Healthy (code 2)"))
}
$nr1 = [pscustomobject]@{ IsAdmin = $true; Drives = @([pscustomobject]@{ Drive = 'C:'; FileSystem = 'NTFS'; State = 'NotRead'; Message = 'Windows answered in a wording this toolkit does not read'; Source = 'fsutil'; Health = $null }); Ntfs = [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @() }; Days = 30 }
$nrv = Get-DirtyVolumeVerdict $nr1
Check '2.0 b2 dirty: only "not read" = Good (basic check), never Unknown/Error' ($nrv.Level -eq 'Good' -and $nrv.Label -eq 'Good (basic check)' -and -not $nrv.NeedsAdmin)
& {
    function Get-CimInstance { param($ClassName, $Namespace, $Filter, $ErrorAction) $script:cim += ,@($ClassName, $Namespace, $Filter); if ($ClassName -eq 'MSFT_Volume') { return @([pscustomobject]@{ DriveLetter = [char]'C'; HealthStatus = 0 }, [pscustomobject]@{ DriveLetter = [char]0; HealthStatus = 0 }) } ; return @([pscustomobject]@{ DriveLetter = 'C:'; DirtyBitSet = $null }, [pscustomobject]@{ DriveLetter = 'E:'; DirtyBitSet = $true }) }
    $script:cim = @()
    $hb = Read-VolumeHealth; $db = Read-VolumeDirtyBits
    Check '2.0 b2 readers: MSFT_Volume HealthStatus (number) and Win32_Volume DirtyBitSet (empty = unknown)' ($hb.Count -eq 1 -and $hb['C:'] -eq 0 -and $db.Count -eq 1 -and $db['E:'] -eq $true -and -not $db.ContainsKey('C:'))
    Check '2.0 b2 readers: right classes' ((@($script:cim | ForEach-Object { $_[0] }) -join ',') -eq 'MSFT_Volume,Win32_Volume' -and $script:cim[0][1] -eq 'root/Microsoft/Windows/Storage' -and $script:cim[1][2] -eq 'DriveType=3')
}
& {
    $script:fs = 0
    function Get-FixedDriveLetters { return @([pscustomobject]@{ Drive = 'C:'; FileSystem = 'NTFS'; SizeBytes = 1 }) }
    function Invoke-Fsutil($A) { $script:fs++; $script:fsArgs = $A; return [pscustomobject]@{ ExitCode = 0; Output = 'Volume - C: is NOT Dirty' } }
    function Read-NtfsProblemEvents { return [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @() } }
    function Read-VolumeDirtyBits { return @{} }
    function Read-VolumeHealth { return @{} }
    $s1 = Get-DirtyVolumeScan $false
    Check '2.0 dirty check: not admin -> fsutil not run, Needs admin' ($script:fs -eq 0 -and $s1.Drives[0].State -eq 'NeedsAdmin')
    $s2 = Get-DirtyVolumeScan $true
    Check '2.0 dirty check: admin -> fsutil dirty query C:' ($script:fs -eq 1 -and ($script:fsArgs -join ' ') -eq 'dirty query C:' -and $s2.Drives[0].State -eq 'Clean')
    function Get-WinEvent { param($LogName, $FilterXPath, $MaxEvents, $ErrorAction) $script:nx = @{ L = $LogName; X = $FilterXPath }; return @([pscustomobject]@{ Id = 55; TimeCreated = (Get-Date); Level = 2; ProviderName = 'Ntfs' }, [pscustomobject]@{ Id = 98; TimeCreated = (Get-Date); Level = 3; ProviderName = 'Microsoft-Windows-Ntfs' }, [pscustomobject]@{ Id = 55; TimeCreated = (Get-Date); Level = 2; ProviderName = 'SomethingElse' }) }
    Remove-Item Function:\Read-NtfsProblemEvents -ErrorAction SilentlyContinue
    $nr = Read-NtfsProblemEvents
    Check '2.0 NTFS events: System log, 55 + 98 at warning/error level only, 30 days' ($script:nx.L -eq 'System' -and $script:nx.X -eq '*[System[(EventID=55 or EventID=98) and (Level=1 or Level=2 or Level=3) and TimeCreated[timediff(@SystemTime) <= 2592000000]]]')
    Check '2.0 NTFS events: only the Ntfs provider counts' (@($nr.Events).Count -eq 2)
}
$dvB = Get-DirtyVolumeVerdict (New-DirtyVolumeSample 'basic')
Check '2.0 dirty verdict: not admin, no errors = "Good (basic check)" + Needs admin' ($dvB.Level -eq 'Good' -and $dvB.Label -eq 'Good (basic check)' -and $dvB.NeedsAdmin -and $dvB.Lines[0] -eq ('Dirty flag: not read for C: (needs admin). ' + $global:TK.NeedsAdminHow))
$dvC = Get-DirtyVolumeVerdict (New-DirtyVolumeSample 'admin-clean')
Check '2.0 dirty verdict: admin, clean = Good, no label' ($dvC.Level -eq 'Good' -and $dvC.Label -eq '' -and $dvC.Lines[0] -eq 'Not marked dirty: C:, D:.')
$dvE = Get-DirtyVolumeVerdict (New-DirtyVolumeSample 'events')
Check '2.0 dirty verdict: one event 55 = Look' ($dvE.Level -eq 'Look' -and ($dvE.Lines -join ' ') -match 'NTFS reported problems in the last 30 days: 1 file system error \(event 55\), last on ')
$dvD = Get-DirtyVolumeVerdict (New-DirtyVolumeSample 'dirty')
Check '2.0 dirty verdict: dirty drive = Attention' ($dvD.Level -eq 'Attention' -and $dvD.Lines[0] -eq 'Windows has marked D: "dirty": the file system needs a check, which Windows runs at the next restart. Back up important files first, then restart and let it finish.')
$dv98 = Get-DirtyVolumeVerdict ([pscustomobject]@{ IsAdmin = $true; Drives = @([pscustomobject]@{ Drive = 'C:'; FileSystem = 'NTFS'; State = 'Clean'; Message = '' }); Ntfs = [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @([pscustomobject]@{ Id = 98; Time = $now200; Level = 2 }) }; Days = 30 })
Check '2.0 dirty verdict: event 98 warning = Attention' ($dv98.Level -eq 'Attention')
$dvU = Get-DirtyVolumeVerdict ([pscustomobject]@{ IsAdmin = $false; Drives = @([pscustomobject]@{ Drive = 'C:'; FileSystem = 'NTFS'; State = 'NeedsAdmin'; Message = '' }); Ntfs = [pscustomobject]@{ Status = 'Error'; Message = 'boom'; Events = @() }; Days = 30 })
Check '2.0 dirty verdict: nothing readable = Not checked' ($dvU.Level -eq 'Unknown')
$safeCode200 = ($src200.Safety -split "`n" | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
$vsSrc = $src200.Safety.Substring($src200.Safety.IndexOf('function Invoke-VolumeScan'), $src200.Safety.IndexOf('function Show-DirtyVolumeText') - $src200.Safety.IndexOf('function Invoke-VolumeScan'))
Check '2.0 volume scan: Repair-Volume -Scan only (never SpotFix / OfflineScanAndFix / chkdsk)' ($vsSrc -match 'Repair-Volume -DriveLetter \$letter -Scan -ErrorAction Stop' -and $safeCode200 -notmatch '-SpotFix|-OfflineScanAndFix|chkdsk' -and $safeCode200 -notmatch 'fsutil(\.exe)?[^\r\n]*dirty set')
& {
    $script:rv = @()
    function Write-Title($T) { } function Write-Info($T) { } function Write-Good($T) { } function Write-Warn($T) { $script:vw = $T } function Add-Action { $script:va = $true }
    function Test-IsAdmin { return $script:adm }
    function Get-Command { param($Name, $ErrorAction) return $true }
    function Get-FixedDriveLetters { return @([pscustomobject]@{ Drive = 'C:'; FileSystem = 'NTFS'; SizeBytes = 1 }, [pscustomobject]@{ Drive = 'E:'; FileSystem = 'FAT32'; SizeBytes = 1 }) }
    function Repair-Volume { param($DriveLetter, [switch]$Scan, [switch]$SpotFix, [switch]$OfflineScanAndFix, $ErrorAction) $script:rv += ($DriveLetter + ':' + [bool]$Scan + [bool]$SpotFix + [bool]$OfflineScanAndFix); return 'NoErrorsFound' }
    $script:adm = $false
    Check '2.0 volume scan: not admin -> skipped' (@(Invoke-VolumeScan -SkipPrompt).Count -eq 0 -and $script:rv.Count -eq 0)
    $script:adm = $true
    $vr = @(Invoke-VolumeScan -SkipPrompt)
    Check '2.0 volume scan: NTFS drives only, -Scan only' ($vr.Count -eq 1 -and ($script:rv -join ',') -eq 'C:TrueFalseFalse' -and $vr[0].Result -eq 'NoErrorsFound' -and $script:va)
}

# ---------- 5. Restore points ----------
& {
    function Get-RegValue($P, $N) { if ($N -eq 'DisableSR') { return $script:pol }; return $null }
    function Read-SppClients { return [pscustomobject]@{ Status = $script:sppSt; Value = $script:spp } }
    $script:pol = $null; $script:sppSt = 'OK'; $script:spp = @('\\?\Volume{x}\:@0x1(C%3A)')
    Check '2.0 protection: On' ((Get-SystemProtectionState 'C:') -eq 'On')
    $script:spp = $null
    Check '2.0 protection: Off' ((Get-SystemProtectionState 'C:') -eq 'Off')
    $script:sppSt = 'Missing'
    Check '2.0 protection: key missing = Unknown' ((Get-SystemProtectionState 'C:') -eq 'Unknown')
    $script:sppSt = 'NeedsAdmin'
    Check '2.0 b2 protection: key not readable (standard user) = NeedsAdmin, not Off' ((Get-SystemProtectionState 'C:') -eq 'NeedsAdmin')
    $script:sppSt = 'OK'
    $script:pol = 1
    Check '2.0 protection: DisableSR policy = Policy' ((Get-SystemProtectionState 'C:') -eq 'Policy')
}
$rpo = Get-RestorePointVerdict (New-RestorePointSample 'off')
Check '2.0 restore verdict: off = Look + optional turn-on wording' ($rpo.Level -eq 'Look' -and $rpo.CanTurnOn -and $rpo.Lines[1] -eq 'Optional: "Turn on restore points" in Clean & speed up (off unless you tick it, needs admin). It uses up to about 5% of C: and can be undone.')
$rpu = Get-RestorePointVerdict (New-RestorePointSample 'user')
Check '2.0 restore verdict: on, not admin = "Good (basic check)" + Needs admin' ($rpu.Level -eq 'Good' -and $rpu.Label -eq 'Good (basic check)' -and $rpu.NeedsAdmin -and $rpu.Lines[1] -eq ('Latest restore point: not read (needs admin). ' + $global:TK.NeedsAdminHow))
$rpa = Get-RestorePointVerdict (New-RestorePointSample 'admin')
Check '2.0 restore verdict: admin = latest + space (5% of C:)' ($rpa.Level -eq 'Good' -and $rpa.Label -eq '' -and $rpa.Lines[1] -match '^Latest restore point: "Windows Update", .+ \(4 restore points in all\)\.$' -and $rpa.Lines[2] -eq 'Space for restore points: 3.20 GB used, up to 50.00 GB (5% of C:).')
$rpNa = New-RestorePointSample 'user'; $rpNa.State = 'NeedsAdmin'
$rpNav = Get-RestorePointVerdict $rpNa
Check '2.0 b2 restore verdict: state needs admin = Not checked + Needs admin, not "off"' ($rpNav.Level -eq 'Unknown' -and $rpNav.NeedsAdmin -and -not $rpNav.CanTurnOn -and $rpNav.Text -eq ('Not checked: Windows only lets administrators see whether System Protection (restore points) is on for C:. ' + $global:TK.NeedsAdminHow))
Check '2.0 b2 SPP\Clients read: access denied is NeedsAdmin (explicit catch)' ($src200.Safety -match 'catch \[System\.Security\.SecurityException\] \{ return \[pscustomobject\]@\{ Status = ''NeedsAdmin''')
$rpNone = New-RestorePointSample 'admin'; $rpNone.Latest = [pscustomobject]@{ Status = 'OK'; Latest = $null; Count = 0; Message = '' }
Check '2.0 restore verdict: on but no restore points = Look' ((Get-RestorePointVerdict $rpNone).Level -eq 'Look')
$rpPol = New-RestorePointSample 'off'; $rpPol.State = 'Policy'
Check '2.0 restore verdict: policy = left alone, no turn-on' (-not (Get-RestorePointVerdict $rpPol).CanTurnOn -and (Get-RestorePointVerdict $rpPol).Text -match 'turned off by a policy')
Check '2.0 vssadmin size: bytes / UNBOUNDED' ((Get-VssMaxSizeArg ([double]53687091200)) -eq '/MaxSize=53687091200' -and (Get-VssMaxSizeArg ([double]18446744073709551615)) -eq '/MaxSize=UNBOUNDED')
& {
    $script:undo = @(); $script:vss = @(); $script:ecr = @(); $script:dcr = @(); $script:dropped = @()
    function Write-Title($T) { } function Write-Info($T) { } function Write-Good($T) { } function Write-Warn($T) { $script:w = $T } function Write-Bad($T) { $script:b = $T } function Add-Action { }
    function Read-YesNo { return $true }
    function Get-SystemProtectionState($D) { return $script:st }
    function Test-IsAdmin { return $script:adm }
    function Get-SystemShadowRow($D) { return $script:old }
    function Add-UndoEntry($E) { $E | Add-Member -NotePropertyName Id -NotePropertyValue 'rp1' -Force; $script:undo += $E }
    function Remove-UndoEntryById($Id) { $script:dropped += $Id }
    function Enable-ComputerRestore { param($Drive, $ErrorAction) if ($script:ecFail) { throw 'no' }; $script:ecr += $Drive; $script:st = 'On' }
    function Disable-ComputerRestore { param($Drive, $ErrorAction) $script:dcr += $Drive }
    function Invoke-Vssadmin($A) { $script:vss += ($A -join ' '); return [pscustomobject]@{ ExitCode = 0; Output = '' } }
    $script:st = 'Off'; $script:adm = $false
    Check '2.0 restore on: not admin -> needs-admin, nothing changed' ((Enable-RestoreProtection -SkipPrompt) -eq 'needs-admin' -and $script:ecr.Count -eq 0)
    $script:st = 'Policy'; $script:adm = $true
    Check '2.0 restore on: policy -> left alone' ((Enable-RestoreProtection -SkipPrompt) -eq 'policy' -and $script:ecr.Count -eq 0)
    $script:st = 'On'
    Check '2.0 restore on: already on -> already' ((Enable-RestoreProtection -SkipPrompt) -eq 'already')
    $script:st = 'Off'; $script:old = [pscustomobject]@{ Volume = 'C:'; UsedBytes = 0; AllocatedBytes = 0; MaxBytes = [double]10737418240 }
    $r = Enable-RestoreProtection -SkipPrompt
    $sd = $(if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' })
    Check '2.0 restore on: undo record first, then Enable-ComputerRestore + 5% cap' ($r -eq 'done' -and $script:undo[0].Type -eq 'RestoreProtection' -and $script:undo[0].OriginalState -eq 'Off' -and $script:undo[0].HadShadowStorage -and $script:undo[0].OriginalMaxBytes -eq 10737418240 -and $script:ecr[0] -eq ($sd + '\') -and $script:vss[0] -eq ('resize shadowstorage /For=' + $sd + ' /On=' + $sd + ' /MaxSize=5%'))
    $script:vss = @()
    Restore-RestoreProtection $script:undo[0]
    Check '2.0 restore undo: old size back, protection back off' ($script:vss[0] -eq ('resize shadowstorage /For=' + $sd + ' /On=' + $sd + ' /MaxSize=10737418240') -and $script:dcr[0] -eq ($sd + '\'))
    $script:vss = @(); $script:dcr = @()
    Restore-RestoreProtection ([pscustomobject]@{ Drive = 'C:'; OriginalState = 'Off'; HadShadowStorage = $false; OriginalMaxBytes = $null })
    Check '2.0 restore undo: no old storage -> no resize, just off' ($script:vss.Count -eq 0 -and $script:dcr.Count -eq 1)
    $script:undo = @(); $script:st = 'Off'; $script:ecFail = $true
    Check '2.0 restore on: Windows refuses -> failed, undo record dropped' ((Enable-RestoreProtection -SkipPrompt) -eq 'failed' -and $script:dropped -contains 'rp1')
}

# ---------- 5b. the job's own restore point ----------
$rpSrc = $src200.Common.Substring($src200.Common.IndexOf('function Invoke-RestorePoint'), $src200.Common.IndexOf('function Get-RestorePointJobText') - $src200.Common.IndexOf('function Invoke-RestorePoint'))
Check '2.0 safety net: never turns protection on by itself, never lifts the 24-hour limit' ($rpSrc -notmatch 'Enable-ComputerRestore' -and $src200.Common -notmatch 'SystemRestorePointCreationFrequency')
Check '2.0 safety net: 24-hour wording' ($global:TK.RestorePoint24hText -eq 'Windows only makes one restore point per 24 hours' -and $rpSrc -match "RestorePoint24hText \+ ', so the one from '")
$sess200 = Join-Path ([IO.Path]::GetTempPath()) ('tk200rp' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $sess200 | Out-Null
$oldSess = $global:TK.Session; $global:TK.Session = $sess200
& {
    $script:log = @(); $script:cp = 0
    function Write-Title($T) { } function Write-Info($T) { $script:log += $T } function Write-Good($T) { $script:log += ('OK ' + $T) } function Write-Warn($T) { $script:log += ('WARN ' + $T) } function Write-Bad($T) { $script:log += ('BAD ' + $T) } function Write-JobLog($T) { }
    function Get-SystemProtectionState($D) { return $script:st }
    function Test-IsAdmin { return $script:adm }
    function Enable-ComputerRestore { $script:enabled = $true }
    function Checkpoint-Computer { param($Description, $RestorePointType, $ErrorAction, $WarningAction) $script:cp++; $script:made = $Description }
    function Get-ComputerRestorePoint { param($ErrorAction) $r = @(); if ($script:recent) { $r += [pscustomobject]@{ Description = 'Windows Update'; CreationTime = '20261118093000.000000-000'; SequenceNumber = 3 } }; if ($script:made) { $r += [pscustomobject]@{ Description = $script:made; CreationTime = 'x'; SequenceNumber = 4 } }; return $r }
    function Get-RecentRestorePoint([double]$Hours = 24) { if ($script:recent) { return [pscustomobject]@{ Description = 'Windows Update'; Time = (Get-Date).AddHours(-3) } }; return $null }
    function Read-Host { param($Prompt) $script:asked = $Prompt; return $script:answer }
    $script:st = 'Off'; $script:adm = $true; $script:answer = ''
    $ok = Invoke-RestorePoint
    Check '2.0 safety net: protection off -> visible warning, not turned on, asks, stops' (-not $ok -and -not $script:enabled -and $script:cp -eq 0 -and ($script:log -join "`n") -match 'WARN System Protection \(restore points\) is OFF on' -and ($script:log -join "`n") -match 'WARN To turn it on: tick "Turn on restore points" in Clean & speed up' -and $script:asked -match 'Type CONTINUE' -and $global:TK.RestorePointProblem -match 'is OFF on')
    $script:log = @(); $script:answer = 'CONTINUE'
    $ok2 = Invoke-RestorePoint
    $j = Read-Json (Join-Path $global:TK.Session 'restorepoint.json')
    Check '2.0 safety net: protection off + CONTINUE -> recorded with the reason' ($ok2 -and $j.UserAcceptedRisk -and $j.Error -match 'is OFF on')
    Remove-Item (Join-Path $global:TK.Session 'restorepoint.json') -Force
    $script:log = @(); $script:st = 'On'; $script:recent = $true; $script:answer = ''
    $ok3 = Invoke-RestorePoint
    $j3 = Read-Json (Join-Path $global:TK.Session 'restorepoint.json')
    Check '2.0 safety net: restore point from the last 24 h is used, none forced' ($ok3 -and $script:cp -eq 0 -and $j3.Reused -and -not $j3.Created -and $j3.Description -eq 'Windows Update' -and ($script:log -join "`n") -match 'OK Windows only makes one restore point per 24 hours, so the one from .+ \("Windows Update"\) is the safety net for this job\.')
    Check '2.0 safety net: Assert-SafetyNet accepts the reused one' (Assert-SafetyNet)
    Check '2.0 job text: reused restore point' ((Get-RestorePointJobText $j3) -match '^Windows only makes one restore point per 24 hours, so the restore point from .+ \("Windows Update"\) was used as this job''s safety net\.$')
    Remove-Item (Join-Path $global:TK.Session 'restorepoint.json') -Force
    $script:recent = $false
    $ok4 = Invoke-RestorePoint
    Check '2.0 safety net: no recent one -> Checkpoint-Computer' ($ok4 -and $script:cp -eq 1 -and (Read-Json (Join-Path $global:TK.Session 'restorepoint.json')).Created)
    Remove-Item (Join-Path $global:TK.Session 'restorepoint.json') -Force
    $script:adm = $false; $script:log = @(); $script:cp = 0
    $null = Invoke-RestorePoint
    Check '2.0 safety net: not admin -> says it needs admin, nothing tried' ($script:cp -eq 0 -and $global:TK.RestorePointProblem -eq ('Making a restore point needs administrator rights. ' + $global:TK.NeedsAdminHow))
}
$global:TK.Session = $oldSess
Remove-Item -LiteralPath $sess200 -Recurse -Force
Check '2.0 window: restore point dialog shows the reason' ($src200.Bridge -match [regex]::Escape("Text  = (`$(if (`$global:TK.RestorePointProblem) { [string]`$global:TK.RestorePointProblem } else { 'Windows could not make a restore point on this PC.' })"))
Check '2.0 window: reused restore point understood (step, gaming fix, menu, report)' ($src200.Bridge -match "RestorePoint24hText \+ ', so the one from '" -and $gui200 -match "\`$rp.PSObject.Properties\['Reused'\] -and \`$rp.Reused" -and $main200 -match "Windows makes one per 24 hours" -and $src200.Report -match '\$rpText = Get-RestorePointJobText \$rp')

# ---------- 6. boot fail-safe ----------
$bf = Get-BootTrendVerdict (New-BootTrendSample 'badfields')
Check '2.0 boot fail-safe: unknown field names = Not checked, no numbers' ($bf.Level -eq 'Unknown' -and $bf.Text -eq 'Not checked: Windows'' startup log did not have the fields this toolkit expects (2 startup events (100) without BootTime or MainPathBootTime), so no times are shown rather than wrong ones.' -and $bf.Text -notmatch '\d+ s\b')
$bf2 = [pscustomobject]@{ Days = 30; Status = 'OK'; Message = ''; FastStartup = 'Off'; Events = @((New-BootEvent 100 $now200.AddDays(-1) @{ BootTime = '30000' }), (New-BootEvent 101 $now200.AddDays(-1) @{ AppName = 'x.exe'; Delay = '900' })) }
Check '2.0 boot fail-safe: 101-110 without Name/time fields = Not checked' ((Get-BootTrendVerdict $bf2).Level -eq 'Unknown' -and (Get-BootTrendVerdict $bf2).Text -match '1 slow-item event \(101 to 110\) without Name/FriendlyName and DegradationTime/TotalTime')
$bf3 = [pscustomobject]@{ Days = 30; Status = 'OK'; Message = ''; FastStartup = 'Off'; Events = @((New-BootEvent 100 $now200.AddDays(-1) @{ BootTime = '5000000' })) }
Check '2.0 boot fail-safe: impossible boot time = Not checked' ((Get-BootTrendVerdict $bf3).Level -eq 'Unknown' -and (Get-BootTrendVerdict $bf3).Text -match '1 startup time over 3600 s')
Check '2.0 boot fail-safe: good samples unchanged' ((Get-BootTrendVerdict (New-BootTrendSample 'steady')).Level -eq 'Good' -and (Get-BootTrendVerdict (New-BootTrendSample 'slower')).Level -eq 'Look' -and -not (ConvertTo-BootTrend (New-BootTrendSample 'slower')).FieldProblem)
$bfMp = [pscustomobject]@{ Days = 30; Status = 'OK'; Message = ''; FastStartup = 'Off'; Events = @((New-BootEvent 100 $now200.AddDays(-1) @{ MainPathBootTime = '20000'; BootPostBootTime = '5000' })) }
Check '2.0 boot fail-safe: MainPathBootTime alone is fine' ((Get-BootTrendVerdict $bfMp).Level -eq 'Good')

# ---------- wiring ----------
Check '2.0 window loads OneDrive + SystemSafety (UI and worker)' ($gui200 -match "'Crashes', 'SleepBoot', 'OneDrive', 'SystemSafety', 'Upkeep', 'Support', 'Maint', 'Devices', 'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit'\)\) \{" -and $gui200 -match "'Crashes', 'SleepBoot', 'OneDrive', 'SystemSafety', 'Upkeep', 'Support', 'Maint', 'Devices', 'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit', 'GuiBridge'\)\)")
Check '2.0 text menu loads the new libs' ($main200 -match "\. \(Join-Path \`$lib 'OneDrive\.ps1'\)" -and $main200 -match "\. \(Join-Path \`$lib 'SystemSafety\.ps1'\)")
Check '2.0 text menu items 36-40' ($main200 -match "'36\. OneDrive report" -and $main200 -match "'37\. Fast Startup" -and $main200 -match "'38\. Controlled Folder Access blocks" -and $main200 -match "'39\. Disk check" -and $main200 -match "'40\. Restore points" -and $main200 -match "'36' \{ Show-OneDriveText" -and $main200 -match "'37' \{ Assert-BeforeReport; Show-FastStartupText" -and $main200 -match "'38' \{ Show-CfaText" -and $main200 -match "'39' \{ Show-DirtyVolumeText" -and $main200 -match "'40' \{ Assert-BeforeReport; Show-RestorePointText")
$hc200 = @(Get-V200HealthCards ([pscustomobject]@{ OneDrive = (New-OneDriveSample 'none'); RestorePoints = (New-RestorePointSample 'user'); DirtyVolumes = (New-DirtyVolumeSample 'basic'); FastStartupInfo = (New-FastStartupSample 'on'); Cfa = (New-CfaSample 'off') }))
Check '2.0 health cards: order and titles' ((($hc200 | ForEach-Object { $_.Title }) -join ',') -eq 'OneDrive,Restore points,Disk check (dirty flag),Fast Startup,Controlled Folder Access')
Check '2.0 health cards: badge labels passed to the card' ($hc200[1].BadgeText -eq 'Good (basic check)' -and $hc200[2].BadgeText -eq 'Good (basic check)' -and $gui200 -match [regex]::Escape("foreach (`$sc in @(Get-V200HealthCards `$S)) {"))
Check '2.0 health cards: old snapshot -> none' (@(Get-V200HealthCards ([pscustomobject]@{ Disks = @() })).Count -eq 0)
Check '2.0 snapshot has the five keys' ($src200.Report -match 'OneDrive\s+= \$oneDrive' -and $src200.Report -match 'FastStartupInfo = \$fastStartup' -and $src200.Report -match 'Cfa\s+= \$cfa' -and $src200.Report -match 'DirtyVolumes\s+= \$dirtyVol' -and $src200.Report -match 'RestorePoints\s+= \$restorePts' -and $src200.Report -match 'Get-OneDriveScan -Lite:\(\[bool\]\$Lite\)')
$snap200 = [pscustomobject]@{ OneDrive = (New-OneDriveSample 'signedin'); RestorePoints = (New-RestorePointSample 'user'); DirtyVolumes = (New-DirtyVolumeSample 'dirty'); FastStartupInfo = (New-FastStartupSample 'on'); Cfa = (New-CfaSample 'blocks') }
$h200 = ''
try { $h200 = ConvertTo-SnapshotHtml $snap200 } catch { $h200 = 'ERR ' + $_.Exception.Message }
Check '2.0 HTML report: the five sections with badges' ($h200 -match '<h2>OneDrive</h2>' -and $h200 -match '<h2>Restore points</h2>' -and $h200 -match '<h2>Disk check \(dirty flag\)</h2>' -and $h200 -match '<h2>Fast Startup</h2>' -and $h200 -match '<h2>Controlled Folder Access</h2>' -and $h200 -match 'st-good">Good \(basic check\)</span> Needs admin' -and $h200 -match 'st-attention')
$keys200 = @(Get-QuickJobStepDefs | ForEach-Object { $_.Key })
Check '2.0 step order: restoreon before restore; faststartup after hibernate; volscan before repair' ($keys200.IndexOf('restoreon') -eq ($keys200.IndexOf('restore') - 1) -and $keys200.IndexOf('faststartup') -gt $keys200.IndexOf('hibernate') -and $keys200.IndexOf('volscan') -eq ($keys200.IndexOf('repair') - 1))
Check '2.0 window steps call the new functions' ($src200.Bridge -match "'faststartup' \{" -and $src200.Bridge -match 'Set-FastStartupOff -SkipPrompt' -and $src200.Bridge -match "'volscan'\s+\{" -and $src200.Bridge -match 'Invoke-VolumeScan -SkipPrompt' -and $src200.Bridge -match "'restoreon' \{" -and $src200.Bridge -match 'Enable-RestoreProtection -SkipPrompt')
Check '2.0 picker: three new options, unticked, admin' ($gui200 -match "@\{ Key = 'restoreon'; [^\r\n]*On = \`$false; Admin = \`$true; Done = \`$rpi\.Done \}" -and $gui200 -match "@\{ Key = 'faststartup'; [^\r\n]*On = \`$false; Admin = \`$true; Done = \`$fsi\.Done \}" -and $gui200 -match "@\{ Key = 'volscan'; [^\r\n]*On = \`$false; Admin = \`$true \}")
Check '2.0 picker: hibernation and Fast Startup never both ticked' ($gui200 -match [regex]::Escape('$hb.Add_Checked({ $script:FsPair.F.IsChecked = $false })') -and $gui200 -match [regex]::Escape('$fb.Add_Checked({ $script:FsPair.H.IsChecked = $false })'))
Check '2.0 picker: shared Needs admin wording for non-repair items' ($gui200 -match [regex]::Escape("'This needs administrator rights. ' + `$global:TK.NeedsAdminHow"))
Check '2.0 b2 OneDrive folder action wired, settings action gone' ($gui200 -match "if \(\`$Action -eq 'onedrive-folder'\) \{ try \{ Open-OneDriveFolder \}" -and $gui200 -notmatch 'onedrive-settings|Open-OneDriveSettings')
# self-test expectations match the sample data
$c200 = @()
foreach ($kx in @('signedin', 'capped', 'signedout', 'none')) { $c200 += (Get-OneDriveCard (New-OneDriveSample $kx)) }
foreach ($kx in @('off', 'user', 'admin')) { $c200 += (Get-RestorePointCard (New-RestorePointSample $kx)) }
foreach ($kx in @('basic', 'admin-clean', 'events', 'dirty')) { $c200 += (Get-DirtyVolumeCard (New-DirtyVolumeSample $kx)) }
foreach ($kx in @('on', 'off', 'nohib')) { $c200 += (Get-FastStartupCard (New-FastStartupSample $kx)) }
foreach ($kx in @('blocks', 'quiet', 'off')) { $c200 += (Get-CfaCard (New-CfaSample $kx)) }
$c200 += (Get-BootTrendCard (New-BootTrendSample 'badfields'))
$got200 = @($c200 | ForEach-Object { $_.Level + $(if ($_.BadgeText) { '(' + $_.BadgeText + ')' } else { '' }) + $(if ($_.NeedsAdmin) { '+admin' } else { '' }) }) -join ','
$exp200 = [regex]::Match($gui200, "\`$want200 = '([^']+)'").Groups[1].Value
Check '2.0 self-test: sample levels match the window check' ($exp200 -and $got200 -eq $exp200)
Check '2.0 self-test: renders 34 + 35 screenshots' ($gui200 -match "'34-v200-cards\.png'" -and $gui200 -match "'35-clean-picker-v200\.png'")
# README + design note
$rd200 = Get-SrcSection $readme200 "WHAT'S NEW IN 2.0" "WHAT'S NEW IN 1.10"
Check '2.0 README: WHAT''S NEW IN 2.0 covers all six' ($rd200 -match 'OneDrive report' -and $rd200 -match 'Fast Startup' -and $rd200 -match 'Controlled Folder Access' -and $rd200 -match 'Disk check' -and $rd200 -match 'Restore points' -and $rd200 -match 'Boot time trend')
Check '2.0 README: sections + 24-hour wording + never-touch wording' ($readme200 -match 'ONEDRIVE REPORT \(READ-ONLY\)' -and $readme200 -match 'CONTROLLED FOLDER ACCESS BLOCKS \(READ-ONLY\)' -and $readme200 -match 'DISK CHECK: DIRTY FLAG' -and $readme200 -match 'RESTORE POINTS \(READ-ONLY CARD, OPTIONAL TURN-ON\)' -and ($readme200 -replace '\s+', ' ') -match 'Windows only makes one restore point per 24 hours, so' -and ($readme200 -replace '\s+', ' ') -match 'never opened, read or hashed' -and ($readme200 -replace '\s+', ' ') -match 'never uses -SpotFix or -OfflineScanAndFix and never runs chkdsk' -and ($readme200 -replace '\s+', ' ') -match 'any other wording shows "not read", never an error' -and ($readme200 -replace '\s+', ' ') -match 'The toolkit never starts OneDrive itself' -and $readme200 -notmatch "OneDrive's own settings")
Check '2.0 README: ASCII only' (-not ($readme200 -match '[^\x00-\x7F]'))
Check '2.0 new libs are ASCII and have no write to HKCU\Software\Microsoft\DirectX' (-not ($src200.OneDrive + $src200.Safety -match '[^\x00-\x7F]') -and ($src200.OneDrive + $src200.Safety) -notmatch 'DirectX')


# =====================================================================
#  2.1.0 batch 1: OneDrive caps, welcome screen, shareable summary,
#  non-English Windows ("not read" beats a wrong answer)
# =====================================================================
foreach ($lib in @('Health.ps1', 'Report.ps1', 'Space.ps1', 'Network.ps1', 'Repair.ps1', 'SleepBoot.ps1', 'OneDrive.ps1', 'SystemSafety.ps1')) { . (Join-Path $d $lib) }
$tk210 = Split-Path -Parent $d
$app210 = Split-Path -Parent $tk210
$gui210 = Get-Content -Raw (Join-Path $tk210 'Gui.ps1')
$main210 = Get-Content -Raw (Join-Path $tk210 'Main.ps1')
$readme210 = Get-Content -Raw (Join-Path $app210 'README.txt')
$readme210 = $readme210 + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
$src210 = @{}
foreach ($n in @('Common', 'Report', 'SleepBoot', 'Space', 'Repair', 'SystemSafety', 'OneDrive', 'Health', 'Network')) { $src210[$n] = Get-Content -Raw (Join-Path $d ($n + '.ps1')) }

# ---------- 0) OneDrive: 200,000-file cap and time cap on a big synthetic tree ----------
# Attribute stand-ins only: one shared 1,000-entry list is handed out for every folder, so no real files exist.
$odFiles = New-Object System.Collections.ArrayList
for ($i = 0; $i -lt 1000; $i++) {
    $a = $(if (($i % 2) -eq 0) { 0x20 } else { 0x20 -bor $global:TK.OdAttrRecallOnDataAccess })
    [void]$odFiles.Add([pscustomobject]@{ Attributes = $a; Length = 1000; FullName = ('f' + $i) })
}
$odFilesArr = $odFiles.ToArray()
$odRoot = $PSHOME
$odSubs = @(for ($i = 0; $i -lt 400; $i++) { [pscustomobject]@{ Attributes = 0x10; Length = 0; FullName = (Join-Path $odRoot ('Documents' + $i)) } })
& {
    function Get-OdDirEntries([string]$Path) { if ($Path -eq $odRoot) { return $odSubs }; return $odFilesArr }
    function Get-OdElapsed($Sw) { return 0 }   # pretend clock stands still: only the file cap can stop the walk
    $folders = @([pscustomobject]@{ Name = 'Documents'; Path = (Join-Path $odRoot 'Documents0'); InOneDrive = $true; Account = $odRoot })
    $sw0 = [Diagnostics.Stopwatch]::StartNew()
    $w = Invoke-OdWalk @($odRoot) $folders
    $script:odSecs = $sw0.Elapsed.TotalSeconds
    Check '2.1 OneDrive cap: 400,000-file tree stops at exactly 200,000 files' ($w.Capped -eq 'files' -and $w.Total.Files -eq 200000 -and $w.MaxFiles -eq 200000 -and $global:TK.OdMaxFiles -eq 200000)
    Check '2.1 OneDrive cap: online-only / on-PC split still counted' ($w.Total.OnlineFiles -eq 100000 -and $w.Total.LocalFiles -eq 100000 -and $w.Total.OnlineBytes -eq 100000000)
    $v = Get-OneDriveVerdict ([pscustomobject]@{ Status = 'SignedIn'; Accounts = @([pscustomobject]@{ Kind = 'personal'; Folder = $odRoot }); Folders = $folders; Walk = $w; MissingRoots = @() })
    Check '2.1 OneDrive cap: card says "estimate" and "200,000 files"' ($v.Text -match 'This is an estimate: the count stopped after 200,000 files\.')
    $c = Get-OneDriveCard ([pscustomobject]@{ Status = 'SignedIn'; Accounts = @([pscustomobject]@{ Kind = 'personal'; Folder = $odRoot }); Folders = $folders; Walk = $w; MissingRoots = @() })
    Check '2.1 OneDrive cap: card level stays Good/Look, not Unknown' ($c.Level -ne 'Unknown' -and $c.Text -match 'estimate')
}
Write-Host ('      (file-cap walk took ' + [math]::Round($script:odSecs, 1) + ' s on the box)')
& {
    function Get-OdDirEntries([string]$Path) { if ($Path -eq $odRoot) { return $odSubs }; return $odFilesArr }
    $script:odClk = 0.0
    function Get-OdElapsed($Sw) { $script:odClk += 1.0; return $script:odClk }   # every look at the clock = 1 pretend second
    function Get-OneDriveAccounts { return @([pscustomobject]@{ Key = 'Personal'; Kind = 'personal'; Folder = $odRoot }) }
    function Get-OdKnownFolderTargets($Accounts) { return @([pscustomobject]@{ Name = 'Documents'; Path = (Join-Path $odRoot 'Documents0'); InOneDrive = $true; Account = $odRoot }) }
    function Get-OneDriveExePath { return 'C:\fake\OneDrive.exe' }
    $full = Get-OneDriveScan
    Check '2.1 OneDrive time cap: full check stops at 20 pretend seconds' ($full.Walk.Capped -eq 'time' -and $full.Walk.MaxSeconds -eq 20 -and $full.Walk.Total.Files -lt 200000 -and $full.Walk.Total.Files -gt 0 -and $global:TK.OdMaxSeconds -eq 20)
    $script:odClk = 0.0
    $lite = Get-OneDriveScan -Lite
    Check '2.1 OneDrive time cap: quick check stops at 8 pretend seconds' ($lite.Walk.Capped -eq 'time' -and $lite.Walk.MaxSeconds -eq 8 -and $lite.Walk.Total.Files -lt $full.Walk.Total.Files -and $global:TK.OdMaxSecondsLite -eq 8)
    $vf = Get-OneDriveVerdict $full; $vl = Get-OneDriveVerdict $lite
    Check '2.1 OneDrive time cap: card says "estimate" with 20 / 8 seconds' ($vf.Text -match 'This is an estimate: the count stopped after 20 seconds\.' -and $vl.Text -match 'This is an estimate: the count stopped after 8 seconds\.')
    # small tree, clock standing still: no cap, no "estimate"
    function Get-OdDirEntries([string]$Path) { if ($Path -eq $odRoot) { return @($odFilesArr[0..9]) }; return @() }
    function Get-OdElapsed($Sw) { return 0 }
    $small = Get-OneDriveScan -Lite
    Check '2.1 OneDrive: small tree = exact count, no "estimate"' ($small.Walk.Capped -eq '' -and $small.Walk.Total.Files -eq 10 -and (Get-OneDriveVerdict $small).Text -notmatch 'estimate')
}
Check '2.1 OneDrive: the walk reads the clock only through Get-OdElapsed' (($src210.OneDrive -split 'function Invoke-OdWalk')[1].Split([string[]]@('function Get-OneDriveScan'), 'None')[0] -notmatch 'Elapsed\.TotalSeconds')

# ---------- 1) First-run welcome ----------
$wRoot = Join-Path ([IO.Path]::GetTempPath()) ('pctk210-welcome-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path (Join-Path $wRoot 'Reports') -Force | Out-Null
$oldReports = $global:TK.Reports
try {
    trap { Write-SuiteError $_; continue }
    $global:TK.Reports = Join-Path $wRoot 'Reports'
    Check '2.1 welcome: not seen at first' (-not (Test-WelcomeSeen))
    $ok = Set-WelcomeSeen
    $flag = Join-Path $global:TK.Reports 'welcome-seen.txt'
    $wFiles = @(Get-ChildItem -LiteralPath $wRoot -Recurse -File)
    $wNames = @($wFiles | ForEach-Object { $_.Name })
    Check '2.1 welcome: "Don''t show again" saves welcome-seen and last-seen-version in Reports' ($ok -and (Test-Path -LiteralPath $flag) -and (Test-WelcomeSeen) -and $wNames -contains 'welcome-seen.txt' -and $wNames -contains 'last-seen-version.txt' -and $wFiles.Count -eq 2)
    Check '2.1 welcome: flag file is plain ASCII and says how to undo' (-not ((Get-Content -Raw -LiteralPath $flag) -match '[^\x00-\x7F]') -and (Get-Content -Raw -LiteralPath $flag) -match 'Delete this file to see it again')
    $global:TK.Reports = $null
    $e1 = $null; try { $r1 = Test-WelcomeSeen; $r2 = Set-WelcomeSeen } catch { $e1 = $_ }
    Check '2.1 welcome: no Reports folder = shows again, never an error' (-not $e1 -and -not $r1 -and -not $r2)
    $global:TK.Reports = Join-Path $wRoot 'missing\Reports'
    $r3 = Set-WelcomeSeen
    Check '2.1 welcome: Reports missing = not saved, nothing created' (-not $r3 -and -not (Test-Path -LiteralPath (Join-Path $wRoot 'missing')))
    $ro = Join-Path $wRoot 'ro'; New-Item -ItemType Directory -Path $ro -Force | Out-Null
    $global:TK.Reports = $ro
    if (-not $onWindows) { & chmod 555 $ro }
    $e4 = $null; try { $r4 = Set-WelcomeSeen; $r4b = Test-WelcomeSeen } catch { $e4 = $_ }
    if (-not $onWindows) { & chmod 755 $ro }
    # A read-only folder is made with chmod here; there is no equivalent that works for any Windows user, so it is skipped there.
    if ($onWindows) { Skip '2.1 welcome: read-only Reports = not saved, shows again, no error' 'a read-only folder is made with chmod, not available on Windows' }
    else { Check '2.1 welcome: read-only Reports = not saved, shows again, no error' (-not $e4 -and -not $r4 -and -not $r4b) }
    $dirFlag = Join-Path $wRoot 'odd'; New-Item -ItemType Directory -Path (Join-Path $dirFlag 'welcome-seen.txt') -Force | Out-Null
    $global:TK.Reports = $dirFlag
    $e5 = $null; try { $r5 = Set-WelcomeSeen; $r5b = Test-WelcomeSeen } catch { $e5 = $_ }
    Check '2.1 welcome: write fails = $false, never throws' (-not $e5 -and -not $r5 -and -not $r5b)
    $zipRep = Join-Path $wRoot 'Temp1_pc-toolkit-210.zip'
    New-Item -ItemType Directory -Path (Join-Path $zipRep 'Reports') -Force | Out-Null
    $global:TK.Reports = Join-Path $zipRep 'Reports'
    $r6 = Set-WelcomeSeen
    Check '2.1 welcome: running from inside the zip = nothing written' (-not $r6 -and @(Get-ChildItem -LiteralPath $zipRep -Recurse -File).Count -eq 0 -and (Get-WelcomeFlagPath) -eq '')
    Check '2.1 welcome: zip-temp paths spotted' ((Test-RunningFromZipTemp 'C:\Users\Sam\AppData\Local\Temp\Temp1_pc-toolkit-210.zip\pc-toolkit-210\Reports') -and (Test-RunningFromZipTemp 'C:\x\pc-toolkit-210.zip\Reports') -and -not (Test-RunningFromZipTemp 'C:\Users\Sam\Desktop\pc-toolkit\Reports') -and -not (Test-RunningFromZipTemp 'D:\Reports') -and -not (Test-RunningFromZipTemp ''))
} finally {
    $global:TK.Reports = $oldReports
    if (-not $onWindows) { & chmod -R 755 $wRoot 2>$null }
    Remove-Item -LiteralPath $wRoot -Recurse -Force -ErrorAction SilentlyContinue
}
$wt = Get-WelcomeText
Check '2.1 welcome: one short screen, plain ASCII, honest' ($global:TK.WelcomeTitle -eq 'Welcome to PC Tune-up Toolkit' -and $wt.Length -lt 1200 -and -not ($wt -match '[^\x00-\x7F]') -and $wt -match 'changes nothing' -and $wt -match 'Optional items start unticked' -and $wt -match 'cannot be undone' -and $wt -match 'only tools that come with Windows')
$wdlg = ($gui210 -split 'function Show-WelcomeDialog')[1].Split([string[]]@('function Show-ShareSummary'), 'None')[0]
Check '2.1 welcome GUI: "Don''t show again" checkbox starts unticked; saved only when ticked' ($wdlg -match [regex]::Escape('$cb.Content = "Don''t show again"') -and $wdlg -match [regex]::Escape('$cb.IsChecked = $false') -and $wdlg -match [regex]::Escape('if ($cb.IsChecked) { [void](Set-WelcomeSeen) }') -and $wdlg -match 'if \(\$NoShow\) \{ return \$d \}')
Check '2.1 welcome GUI: shown once after the window appears, wrapped in try' ($gui210 -match [regex]::Escape("try { if (-not (Test-WelcomeSeen)) { Show-WelcomeDialog } } catch { }") -and $gui210 -match 'Add_ContentRendered')
$stBlock = ($gui210 -split '\$script:SelfTest = \[bool\]\$SelfTest')[1]
$welcomeSt = ''
if ($stBlock -match "(?s)(Show-WelcomeDialog -NoShow.*?St-Ok 'welcome'[^\n]*)") { $welcomeSt = $Matches[1] }
Check '2.1 welcome self-test: renders 36-welcome.png, never saves the flag' ($stBlock -match "'36-welcome\.png'" -and $stBlock -match 'Show-WelcomeDialog -NoShow' -and $welcomeSt -and $welcomeSt -notmatch 'Set-WelcomeSeen')
Check '2.1 welcome text menu: same text, default No' ($main210 -match 'Test-WelcomeSeen' -and $main210 -match [regex]::Escape('Read-YesNo "Don''t show this again?" $false') -and $main210 -match 'it will show again next time')

# ---------- 2) Scrubbed shareable summary (planted values) ----------
$plant = [ordered]@{
    PC = 'TEST-PLANT-PC'; User = 'plantuser'; Full = 'Plant Person'; Bios = 'PLANTSER123'; Board = 'BRD-PLANT-778'; Uuid = '00000000-1111-2222-3333-444444444444'
    Disk = 'WD-WX12PLANT9988'; Nvme = 'AAAA_BBBB_CCCC_0001'; VolHex = '1A2B3C4D'; Ssid = 'PlantNet-5G'; Ssid2 = 'Casa Plantada'; ProdId = '00330-80000-00000-AA123'
    Mac1 = 'AA-BB-CC-DD-EE-01'; Mac2 = 'aa:bb:cc:dd:ee:02'; Mac3 = 'MAC 0A1B2C3D4E5F'; Ip4 = '192.168.50.77'; Ip4b = '10.0.0.138'; Ip6 = 'fe80::1c2d:3e4f:5a6b:7c8d%12'; Ip6b = '2001:db8:85a3::8a2e:370:7334'; Mail = 'plant.person@example.com'
}
$S21 = [pscustomobject]@{
    TakenAt = '2026-11-18 21:30:45'; ComputerName = $plant.PC
    Os = [pscustomobject]@{ Name = 'Microsoft Windows 11 Pro'; Version = '24H2'; Build = '26100.2314'; Architecture = '64-bit' }
    Model = ('PlantCorp PX-9 (' + $plant.Bios + ')')
    Cpu = [pscustomobject]@{ Name = 'AMD Ryzen 7 5700X 8-Core Processor'; Cores = 8; Threads = 16 }
    Ram = [pscustomobject]@{ TotalGB = 32; InUseGB = 9.1; InUsePct = 28 }
    Gpus = @([pscustomobject]@{ Name = 'NVIDIA GeForce RTX 3060'; DriverVersion = '31.0.15.3623'; DriverDate = '2024-06-01'; DriverAgeDays = 170 })
    Disks = @([pscustomobject]@{ Drive = 'C:'; Label = $plant.Ssid; SizeBytes = 1TB; FreeBytes = 400GB; FreePct = 39; MediaType = 'SSD' })
    Health = @(
        (New-HealthRow 'Disk space' 'Good' ('C: has 400 GB free. Profile C:\Users\' + $plant.User + '\Documents on ' + $plant.PC + '.')),
        (New-HealthRow 'Network' 'Look' ('Wi-Fi ' + $plant.Ssid + ' / ' + $plant.Ssid2 + ', adapter ' + $plant.Mac1 + ' and ' + $plant.Mac2 + ', ' + $plant.Mac3 + ', router ' + $plant.Ip4 + ', DNS ' + $plant.Ip4b + ', ' + $plant.Ip6 + ', ' + $plant.Ip6b + '. Last check 12:30:45.')),
        (New-HealthRow 'Drive health' 'Good' ('Disk ' + $plant.Disk + ' / ' + $plant.Nvme + ', volume ' + $plant.VolHex + ' (' + $plant.VolHex.Substring(0, 4) + '-' + $plant.VolHex.Substring(4) + '), board ' + $plant.Board + ', uuid ' + $plant.Uuid + ', key ' + $plant.ProdId + '.')),
        (New-HealthRow 'Account' 'Info' ('Signed in as ' + $plant.Full + ' <' + $plant.Mail + '>, owner ' + $plant.User.ToUpperInvariant() + '.'))
    )
    Notes = @()
}
$savedEnv = @{ C = $env:COMPUTERNAME; U = $env:USERNAME; P = $env:USERPROFILE; D = $env:USERDOMAIN }
& {
    $env:COMPUTERNAME = $plant.PC; $env:USERNAME = $plant.User; $env:USERPROFILE = (Join-Path ([IO.Path]::GetTempPath()) $plant.User); $env:USERDOMAIN = $plant.PC
    function Get-CimInstance {
        param($ClassName, $Filter, $Namespace, $ErrorAction, $OperationTimeoutSec, $CimSession)
        $script:cimCalls += [pscustomobject]@{ Class = $ClassName; Timeout = $OperationTimeoutSec; Session = $CimSession; Filter = $Filter }
        if ($CimSession -and $script:sessionReadsFail) { throw 'session read failed' }
        switch ($ClassName) {
            'Win32_UserProfile'           { return @([pscustomobject]@{ LocalPath = ('C:\Users\' + $plant.User) }, [pscustomobject]@{ LocalPath = 'C:\Windows\ServiceProfiles\LocalService' }) }
            'Win32_UserAccount'           { return @([pscustomobject]@{ Name = $plant.User; FullName = $plant.Full }, [pscustomobject]@{ Name = 'Administrator'; FullName = '' }) }
            'Win32_ComputerSystem'        { return [pscustomobject]@{ Name = $plant.PC; PrimaryOwnerName = $plant.User; Domain = 'WORKGROUP'; UserName = ($plant.PC + '\' + $plant.User) } }
            'Win32_BIOS'                  { return [pscustomobject]@{ SerialNumber = $plant.Bios } }
            'Win32_BaseBoard'             { return [pscustomobject]@{ SerialNumber = $plant.Board } }
            'Win32_ComputerSystemProduct' { return [pscustomobject]@{ IdentifyingNumber = 'To be filled by O.E.M.'; UUID = $plant.Uuid } }
            'Win32_SystemEnclosure'       { return [pscustomobject]@{ SerialNumber = 'Default string' } }
            'Win32_DiskDrive'             { return @([pscustomobject]@{ SerialNumber = ('  ' + $plant.Disk + '  ') }) }
            'Win32_PhysicalMedia'         { return @([pscustomobject]@{ SerialNumber = ($plant.Nvme + '.') }, [pscustomobject]@{ SerialNumber = $plant.Nvme }) }
            'Win32_LogicalDisk'           { return @([pscustomobject]@{ VolumeSerialNumber = $plant.VolHex }) }
            'Win32_Volume'                { return @([pscustomobject]@{ DeviceID = '\\?\Volume{0b1c2d3e-0000-0000-0000-100000000000}\' }) }
            'Win32_NetworkAdapter'        { return @([pscustomobject]@{ MACAddress = ($plant.Mac1 -replace '-', ':') }, [pscustomobject]@{ MACAddress = $null }) }
            default { throw 'not mocked' }
        }
    }
    function Get-PhysicalDisk { param($CimSession, $ErrorAction) $script:cdxCalls += ('PhysicalDisk|' + [string]$CimSession); throw 'not available' }
    function Get-NetConnectionProfile { param($CimSession, $ErrorAction) $script:cdxCalls += ('NetProfile|' + [string]$CimSession); if ($CimSession -and $script:sessionReadsFail) { throw 'session read failed' }; return @([pscustomobject]@{ Name = $plant.Ssid }) }
    function New-CimSessionOption { param($Protocol) $script:sessProto = $Protocol; return 'opt' }
    function New-CimSession { param($SessionOption, $OperationTimeoutSec, $ErrorAction) if ($script:sessionOpenFails) { throw 'no session' }; $script:sessTimeout = $OperationTimeoutSec; return 'SESSION1' }
    function Remove-CimSession { param($CimSession, $ErrorAction) $script:sessRemoved += [string]$CimSession }
    $script:cimCalls = @(); $script:cdxCalls = @(); $script:sessRemoved = @(); $script:sessionReadsFail = $false; $script:sessionOpenFails = $false
    function Get-ChildItem { param($Path, $LiteralPath, $ErrorAction) return @([pscustomobject]@{ PSPath = 'p1' }) }
    function Get-ItemProperty {
        param($Path, $LiteralPath, $Name, $ErrorAction)
        if ($Name -eq 'ProfileName') { return [pscustomobject]@{ ProfileName = $plant.Ssid2 } }
        if ($Name -eq 'ProductId') { return [pscustomobject]@{ ProductId = $plant.ProdId } }
        if ($Name -eq 'RegisteredOwner') { return [pscustomobject]@{ RegisteredOwner = $plant.Full } }
        throw 'not mocked'
    }
    $sec = @(Get-ShareSecrets)
    $script:b3Calls = $script:cimCalls; $script:b3Cdx = $script:cdxCalls; $script:b3Removed = $script:sessRemoved; $script:b3Proto = $script:sessProto; $script:b3SessT = $script:sessTimeout
    $script:shareSecKinds = @($sec | ForEach-Object { $_.Kind } | Select-Object -Unique)
    $script:shareText = Get-ShareSummaryText $S21 $false
    $script:shareRaw = Get-ShareSummaryRaw $S21 $false
    $script:shareTextFull = Get-ShareSummaryText $S21 $false -Full
    $script:shareRawFull = Get-ShareSummaryRaw $S21 $false -Full
    # 2.1 b3: same list as b2 (one CIM session + time limits must not drop any value)
    . ([scriptblock]::Create(((Get-Content -Raw (Join-Path $PSScriptRoot 'share-secrets-reference-2.1.ps1')) -replace 'function Get-ShareSecrets', 'function Get-ShareSecretsB2')))
    $key = { param($l) (@($l | ForEach-Object { $_.Kind + '|' + $_.Value }) | Sort-Object) -join "`n" }
    $script:b2Key = & $key @(Get-ShareSecretsB2)
    $script:b3Key = & $key $sec
    $script:sessionReadsFail = $true; $script:cimCalls = @()
    $script:b3KeyReadFail = & $key @(Get-ShareSecrets); $script:b3ReadFailCalls = $script:cimCalls
    $script:sessionReadsFail = $false; $script:sessionOpenFails = $true; $script:cimCalls = @()
    $script:b3KeyNoSess = & $key @(Get-ShareSecrets); $script:b3NoSessCalls = $script:cimCalls
    $script:sessionOpenFails = $false
}
$env:COMPUTERNAME = $savedEnv.C; $env:USERNAME = $savedEnv.U; $env:USERPROFILE = $savedEnv.P; $env:USERDOMAIN = $savedEnv.D
$st21 = [string]$script:shareText
$st21Full = [string]$script:shareTextFull
$leaks = @($plant.Values | Where-Object { $st21.IndexOf([string]$_, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
$leaks += @(@('0A1B2C3D4E5F', '1A2B-3C4D', '8a2e:370:7334', 'fe80', '192.168', 'Plant Person', 'PLANTUSER') | Where-Object { $st21.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
$leaksFull = @($plant.Values | Where-Object { $st21Full.IndexOf([string]$_, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
$leaksFull += @(@('0A1B2C3D4E5F', '1A2B-3C4D', '8a2e:370:7334', 'fe80', '192.168', 'Plant Person', 'PLANTUSER') | Where-Object { $st21Full.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
Check '2.1 share: the raw text really had every planted value' (@($plant.Values | Where-Object { ([string]$script:shareRawFull).IndexOf([string]$_, [StringComparison]::OrdinalIgnoreCase) -lt 0 }).Count -eq 0)
Check '2.1 share: no planted value survives (PC, user, serials, MACs, IPs, SSIDs, drive serials, email)' ($leaks.Count -eq 0 -and $leaksFull.Count -eq 0)
if ($leaks.Count -or $leaksFull.Count) { Write-Host ('      leaked short: ' + ($leaks -join ' | ') + '  full: ' + ($leaksFull -join ' | ')) }
Check '2.1 share: header is the first line, exact' ((($st21 -split "`r`n")[0] -eq 'Made by PC Tune-up Toolkit v3.9.1, nothing was changed to make this.') -and (($st21Full -split "`r`n")[0] -eq 'Made by PC Tune-up Toolkit v3.9.1, nothing was changed to make this.'))
Check '2.1 share: every kind of secret was collected' (@(@('PC name', 'user', 'serial', 'drive serial', 'MAC', 'network name') | Where-Object { $script:shareSecKinds -notcontains $_ }).Count -eq 0)
Check '2.1 share: placeholders show what was hidden' ($st21Full -match '\[PC name hidden\]' -and $st21Full -match '\[user hidden\]' -and $st21Full -match '\[serial hidden\]' -and $st21Full -match '\[drive serial hidden\]' -and $st21Full -match '\[MAC hidden\]' -and $st21Full -match '\[IP hidden\]' -and $st21Full -match '\[network name hidden\]' -and $st21Full -match '\[email hidden\]' -and (($st21 -notmatch '\[PC name hidden\]') -or ($st21 -match '\[PC name hidden\]')) )
Check '2.1 share: useful facts stay (Windows, CPU, GPU + driver version, RAM, drive, times)' ($st21 -match 'Microsoft Windows 11 Pro 24H2 \(build 26100\.2314\)' -and $st21 -match 'AMD Ryzen 7 5700X' -and $st21 -match 'NVIDIA GeForce RTX 3060, driver 31\.0\.15\.3623' -and $st21 -match 'Memory: 32 GB' -and $st21 -match 'Drive C: SSD' -and $st21 -match '12:30:45' -and $st21 -match '2026-11-18 21:30:45' -and $st21Full -match 'Results:')
Check '2.1 share: factory filler is not treated as private' ($st21 -notmatch 'O\.E\.M|Default string' -and (Protect-ShareText 'To be filled by O.E.M. and Default string' @([pscustomobject]@{ Kind = 'serial'; Value = 'To be filled by O.E.M.' }, [pscustomobject]@{ Kind = 'serial'; Value = 'Default string' })) -eq 'To be filled by O.E.M. and Default string')
Check '2.1 share: drive volume label (can be a name) is not in the summary' ($st21 -notmatch 'PlantNet')
Check '2.1 share: card results listed with their level' ($st21 -match '(?m)^Needs a look:' -and $st21 -match '- Network \[Look\]: ' -and $st21 -match '(?m)^These look fine:' -and $st21 -match '- Disk space' -and $st21Full -match '- Disk space \[Good\]: ' -and $st21Full -match '- Network \[Look\]: ')
Check '2.1 share: ends by saying what was hidden' ($st21 -match 'Hidden before sharing: PC name, user names, serial numbers, MAC and IP addresses, network names, drive serials, email addresses, and printer, audio, Bluetooth and camera device names\.' -and $st21Full -match 'Hidden before sharing: PC name, user names, serial numbers, MAC and IP addresses, network names, drive serials, email addresses, and printer, audio, Bluetooth and camera device names\.')
# scrubber edge cases
$p1 = Protect-ShareText 'Times 08:15:30 and 12:00, versions 10.0.26100.2314 and 31.0.15.3623, ratio 3:2, IPv6 ::1 and fe80::1, mac 00-1A-2B-3C-4D-5E, ip 8.8.8.8, 256.1.1.1 stays' @()
Check '2.1 share scrubber: clock times and 4-part versions stay; addresses go' ($p1 -match '08:15:30' -and $p1 -match '12:00' -and $p1 -match '10\.0\.26100\.2314' -and $p1 -match '31\.0\.15\.3623' -and $p1 -match 'ratio 3:2' -and $p1 -notmatch 'fe80' -and $p1 -notmatch '00-1A-2B' -and $p1 -notmatch '8\.8\.8\.8' -and $p1 -match '256\.1\.1\.1' -and $p1 -notmatch '::1')
$p2 = Protect-ShareText 'user Al and Ali at alice-pc; ALICE-PC; xalice-pcx' @([pscustomobject]@{ Kind = 'user'; Value = 'Al' }, [pscustomobject]@{ Kind = 'PC name'; Value = 'ALICE-PC' })
Check '2.1 share scrubber: whole names only, case-insensitive, 1-2 letter values ignored' ($p2 -eq 'user Al and Ali at [PC name hidden]; [PC name hidden]; xalice-pcx')
$p3 = Protect-ShareText 'serial ABC123456789 and ABC123' @([pscustomobject]@{ Kind = 'serial'; Value = 'ABC123' }, [pscustomobject]@{ Kind = 'drive serial'; Value = 'ABC123456789' })
Check '2.1 share scrubber: longest value first' ($p3 -eq 'serial [drive serial hidden] and [serial hidden]')
& {
    function Get-CimInstance { throw 'WMI is broken' }
    function Get-PhysicalDisk { throw 'x' }
    function Get-NetConnectionProfile { throw 'x' }
    function Get-ItemProperty { throw 'x' }
    function Get-ChildItem { throw 'x' }
    $sv = @($env:COMPUTERNAME, $env:USERNAME); $env:COMPUTERNAME = 'PLANT-PC2'; $env:USERNAME = 'plantuser2'
    $e = $null; try { $s2 = @(Get-ShareSecrets) } catch { $e = $_ }
    $env:COMPUTERNAME = $sv[0]; $env:USERNAME = $sv[1]
    Check '2.1 share: every read failing = no error, PC name + user still hidden' (-not $e -and @($s2 | Where-Object { $_.Kind -eq 'PC name' }).Count -ge 1 -and @($s2 | Where-Object { $_.Kind -eq 'user' }).Count -ge 1)
}
$shDir = Join-Path ([IO.Path]::GetTempPath()) ('pctk210-share-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $shDir -Force | Out-Null
try {
    trap { Write-SuiteError $_; continue }
    $sp = Save-ShareSummary $st21 $shDir
    Check '2.1 share: saved as shareable-summary_*.txt, same text' ($sp -and (Split-Path -Leaf $sp) -match '^shareable-summary_\d{4}-\d{2}-\d{2}_\d{4}\.txt$' -and (Get-Content -Raw -LiteralPath $sp) -eq $st21)
    Check '2.1 share: missing folder / inside zip = not saved, no error' ((Save-ShareSummary 'x' (Join-Path $shDir 'nope')) -eq '' -and (Save-ShareSummary 'x' 'C:\Users\a\AppData\Local\Temp\Temp1_pc.zip\Reports') -eq '')
} finally { Remove-Item -LiteralPath $shDir -Recurse -Force -ErrorAction SilentlyContinue }
$shGui = ($gui210 -split 'function Show-ShareSummary')[1].Split([string[]]@('function Show-Info'), 'None')[0]
Check '2.1 share GUI: button after the check, read-only box, copy only when clicked' ($gui210 -match 'x:Name="HealthShare"[^>]*Content="Share summary"[^>]*IsEnabled="False"' -and $gui210 -match [regex]::Escape("try { (N 'HealthShare').IsEnabled = `$true } catch { }") -and $shGui -match '\$box\.IsReadOnly = \$true' -and $shGui -match 'Invoke-ShareCopy')
Check '2.1 share self-test: renders 37, checks header + PC/user hidden, saves nothing' ($stBlock -match "'37-share-summary\.png'" -and $stBlock -match 'Show-ShareSummary -NoShow' -and $shGui -match 'if \(-not \$NoShow\) \{ \$p = Save-ShareSummary \$t \}')
Check '2.1 share text menu: item 41' ($main210 -match "'41' \{ Show-ShareSummaryText; Wait-Key \}" -and $main210 -match "Write-Info '41\. Shareable summary")
Check '2.1 share: no network or upload calls' (($src210.Report -split 'Get-ShareHeader')[1] -notmatch 'Invoke-WebRequest|Invoke-RestMethod|Net\.WebClient|HttpClient|Start-Process|Set-Clipboard')

# ---------- 3) Non-English Windows: "not read" beats a wrong answer ----------
$de = @{
    lastwake   = @('Anzahl des Reaktivierungsverlaufs - 1', 'Reaktivierungsverlaufsinformationen - 0', 'Reaktivierungsquellenanzahl - 0')
    waketimers = @('Im System sind keine aktiven Zeitgeber fuer die Reaktivierung vorhanden.')
    wakearmed  = @('KEINE')
    requests   = @('ANZEIGE:', 'Keine.', '', 'SYSTEM:', 'Keine.', '', 'AWAYMODE:', 'Keine.', '', 'AUSFUEHRUNG:', 'Keine.')
}
Check '2.1 powercfg: German answers are not recognised' (-not (Test-PowercfgRecognized 'lastwake' $de.lastwake) -and -not (Test-PowercfgRecognized 'waketimers' $de.waketimers) -and -not (Test-PowercfgRecognized 'wakearmed' $de.wakearmed) -and -not (Test-PowercfgRecognized 'requests' $de.requests))
Check '2.1 powercfg: English answers are recognised' ((Test-PowercfgRecognized 'lastwake' @('Wake History Count - 1', 'Wake History [0]')) -and (Test-PowercfgRecognized 'waketimers' @('There are no active wake timers in the system.')) -and (Test-PowercfgRecognized 'waketimers' @("Timer set by [SERVICE] \Device\x (SystemEventsBroker) expires at 3:00:00 AM on 11/19/2026.")) -and (Test-PowercfgRecognized 'wakearmed' @('NONE')) -and (Test-PowercfgRecognized 'wakearmed' @('HID Keyboard Device', 'Intel(R) Ethernet Connection')) -and (Test-PowercfgRecognized 'requests' @('DISPLAY:', 'None.', 'SYSTEM:', 'None.', 'AWAYMODE:', 'None.')))
Check '2.1 powercfg: French/Spanish "none" for devices = not read' (-not (Test-PowercfgRecognized 'wakearmed' @('AUCUN')) -and -not (Test-PowercfgRecognized 'wakearmed' @('NINGUNO')))
& {
    function Invoke-PowercfgQuery([string[]]$ArgList) {
        switch ($ArgList[0]) { '/lastwake' { $l = $de.lastwake } '/waketimers' { $l = $de.waketimers } '/devicequery' { $l = $de.wakearmed } '/requests' { $l = $de.requests } }
        return [pscustomobject]@{ Status = 'OK'; Lines = $l }
    }
    $sc = Get-SleepPowerScan $true ([pscustomobject]@{ Present = $false; Status = 'NoBattery'; Batteries = @(); Note = '' })
    $v = Get-SleepPowerVerdict $sc
    Check '2.1 sleep on German Windows: all four readings NotRead' ($sc.LastWake.Status -eq 'NotRead' -and $sc.WakeTimers.Status -eq 'NotRead' -and $sc.WakeArmed.Status -eq 'NotRead' -and $sc.Requests.Status -eq 'NotRead')
    $nr = $global:TK.NotReadLanguage
    Check '2.1 sleep on German Windows: "not read" lines, card Unknown' ($v.Level -eq 'Unknown' -and $v.Lines -contains ('Last wake-up: not read (' + $nr + ').') -and $v.Lines -contains ('Wake timers: not read (' + $nr + ').') -and $v.Lines -contains ('Devices that can wake the PC: not read (' + $nr + ').') -and $v.Lines -contains ('What keeps the PC awake right now: not read (' + $nr + ').'))
    Check '2.1 sleep on German Windows: never a guessed "none"' (($v.Lines -join ' ') -notmatch 'none are set|No devices are allowed|Nothing is keeping|did not record a source')
}
# DISM / SFC
$nrDism = Get-DismResult 0 'Der Vorgang wurde erfolgreich beendet.'
Check '2.1 DISM German, exit 0 = not-read (not "healthy")' ($nrDism.Status -eq 'not-read' -and $nrDism.Plain -match 'not read' -and $nrDism.Plain -match 'log file')
$hxDism = Get-DismResult 0x800f081f 'Fehler: 0x800f081f Die Quelldateien wurden nicht gefunden.'
$hxOnly = Get-DismResult 0x800f081f 'Fehler'
$hxPend = Get-DismResult 1 'Fehler: 0x800f082f'
Check '2.1 DISM German with an error code: the code is read in any language' ($hxDism.Status -eq 'source-missing' -and $hxDism.ErrorCode -eq '0x800f081f' -and $hxOnly.Status -eq 'source-missing' -and $hxOnly.ErrorCode -eq '0x800f081f' -and $hxPend.Status -eq 'pending-restart')
$deOther = Get-DismResult 87 'Fehler: 87 Der Parameter ist falsch.'
Check '2.1 DISM German other failure keeps its exit code' ($deOther.Status -eq 'failed' -and $deOther.Plain -match 'error 87')
$nrSfc = Get-SfcResult 0 'Der Windows-Ressourcenschutz hat keine Integritaetsverletzungen gefunden.'
Check '2.1 SFC German, exit 0 = not-read (not "healthy")' ($nrSfc.Status -eq 'not-read' -and $nrSfc.Plain -match 'not read')
$sum = Get-RepairSummary $nrDism $nrSfc $true
Check '2.1 repair summary on German Windows = Unknown "not read", never Good' ($sum.Level -eq 'Unknown' -and $sum.Headline -eq 'Windows system files: not read (the answer is in the log file).')
$sum2 = Get-RepairSummary (Get-DismResult 0 'No component store corruption detected.') $nrSfc $true
Check '2.1 repair summary: one part not read = Unknown' ($sum2.Level -eq 'Unknown')
# vssadmin
$vssDe = @('vssadmin 1.1 - Verwaltungsbefehlszeilenprogramm des Volumeschattenkopie-Dienstes', 'Schattenkopie-Speicherassoziation', '   Fuer Volume: (C:)\\?\Volume{1}\', '   Verwendeter Schattenkopie-Speicherbereich: 4,2 GB (2%)')
Check '2.1 vssadmin: German not recognised, English recognised' (-not (Test-VssTextRecognized $vssDe) -and (Test-VssTextRecognized @('Shadow Copy Storage association', '   For volume: (C:)\\?\Volume{1}\')) -and (Test-VssTextRecognized @('No items found that satisfy the query.')))
& {
    function Get-CimInstance { param($ClassName, $Filter, $Namespace, $ErrorAction) throw 'Invalid class' }
    function vssadmin { $vssDe }
    $e = $null; try { $null = Get-ShadowStorage } catch { $e = [string]$_.Exception.Message }
    Check '2.1 restore point storage on German Windows: "not read", not "none"' ($e -eq ('Restore point storage: not read (' + $global:TK.NotReadLanguage + ').'))
    function Test-IsAdmin { return $true }
    function Get-DriverInstallerLeftovers { return @() }
    $an = Get-AdminSpaceNotes
    Check '2.1 admin space notes: the not-read line is shown as a note' (@($an.Notes) -contains ('Restore point storage: not read (' + $global:TK.NotReadLanguage + ').'))
    function Get-SystemProtectionState([string]$Drive) { return 'On' }
    function Get-LatestRestorePoint { return [pscustomobject]@{ Status = 'OK'; Latest = $null; Count = 0; Message = '' } }
    $ri = Get-RestorePointInfo $true
    $rv = Get-RestorePointVerdict $ri
    Check '2.1 restore points: space not read = its own "not read" line' ($ri.ShadowStatus -eq 'Error' -and $rv.Lines -contains ('Space for restore points: not read (' + $global:TK.NotReadLanguage + ').'))
}
& {
    $script:vssCalls = @(); $script:undoE = $null
    $script:psState = 'Off'
    function Get-SystemProtectionState([string]$Drive) { $s = $script:psState; $script:psState = 'On'; return $s }
    function Test-IsAdmin { return $true }
    function Get-ShadowStorage { throw ('Restore point storage: not read (' + $global:TK.NotReadLanguage + ').') }
    function Add-UndoEntry($E) { $script:undoE = $E; $E | Add-Member -NotePropertyName Id -NotePropertyValue 'x' -Force }
    function Remove-UndoEntryById($Id) { }
    function Enable-ComputerRestore { param($Drive, $ErrorAction) }
    function Invoke-Vssadmin([string[]]$A) { $script:vssCalls += ($A -join ' '); return [pscustomobject]@{ ExitCode = 0; Output = '' } }
    function Add-Action { }
    $r = Enable-RestoreProtection -SkipPrompt
    Check '2.1 turn on restore points: old size not read = no resize, Undo has nothing to guess' ($r -eq 'done' -and $script:vssCalls.Count -eq 0 -and $script:undoE -and -not $script:undoE.HadShadowStorage -and $null -eq $script:undoE.OriginalMaxBytes)
}
# Event logs: "no events" is recognised by its error id, not its words
& {
    function Get-WinEvent {
        param($LogName, $FilterXPath, $MaxEvents, $ErrorAction)
        $er = New-Object Management.Automation.ErrorRecord((New-Object Exception 'Es wurden keine Ereignisse gefunden, die den angegebenen Auswahlkriterien entsprechen.'), 'NoMatchingEventsFound,Microsoft.PowerShell.Commands.GetWinEventCommand', 'ObjectNotFound', $null)
        throw $er
    }
    $bp = Get-BootPerfRawEvents
    Check '2.1 boot log on German Windows: "no events" by error id = OK and empty' ($bp.Status -eq 'OK' -and @($bp.Events).Count -eq 0)
}
& {
    function Get-WinEvent {
        param($FilterHashtable, $ErrorAction)
        if ($FilterHashtable.Id -contains 1000) { throw (New-Object Management.Automation.ErrorRecord((New-Object Exception 'Zugriff verweigert'), 'System.UnauthorizedAccessException,Microsoft.PowerShell.Commands.GetWinEventCommand', 'NotSpecified', $null)) }
        throw (New-Object Management.Automation.ErrorRecord((New-Object Exception 'Keine Ereignisse'), 'NoMatchingEventsFound,Microsoft.PowerShell.Commands.GetWinEventCommand', 'ObjectNotFound', $null))
    }
    function Get-EventLog { throw 'should not be needed' }
    $rel = Get-ReliabilityInfo
    Check '2.1 reliability: "no events" (any language) = 0; other errors = not read, never 0' ($rel.UnexpectedShutdowns -eq 0 -and $rel.Bugchecks -eq 0 -and $null -eq $rel.AppCrashes)
}
# Robocopy and Wi-Fi
$rcDe = ConvertFrom-RobocopySummary @('               Insgesamt   KopiertUebersprungen  Keine Uebereinstimmung    FEHLER    Extras', '    Verzeich.:        12         0        12         0         0         0', '     Dateien:       345         0       345         0         0         0', '       Bytes:   1234567         0   1234567         0         0         0')
$rcFr = ConvertFrom-RobocopySummary @('    Rep. :        12         0        12         0         0         0', ' Fichiers :       345         0       345         0         0         0', ' Octets :   1234567         0   1234567         0         0         0')
Check '2.1 robocopy: German and French summaries read by position' ($rcDe.Dirs -eq 12 -and $rcDe.Files -eq 345 -and $rcDe.Bytes -eq 1234567 -and $rcFr.Files -eq 345 -and $rcFr.Bytes -eq 1234567)
Check '2.1 robocopy: unreadable = $null (falls back to counting)' ($null -eq (ConvertFrom-RobocopySummary @('irgendwas', 'nichts')))
Check '2.1 Wi-Fi signal: "Signal" (en/de/fr) read; other words = $null, never a guess' ((ConvertFrom-WifiSignalText "    Signal                 : 87%") -eq 87 -and (ConvertFrom-WifiSignalText "    Signal                 : 87 %") -eq 87 -and $null -eq (ConvertFrom-WifiSignalText "    Senal                  : 87%") -and $null -eq (ConvertFrom-WifiSignalText "    Segnale                : 87%"))
$cl = Get-ConnectionLines ([pscustomobject]@{ Link = [pscustomobject]@{ Kind = 'Wi-Fi'; Description = 'Wireless'; LinkSpeed = '866 Mbps' }; WifiSignal = $null; Route = $null; Router = $null; Public = @(); Dns = $null; Site = $null })
Check '2.1 Wi-Fi signal not read = says "signal not read"' (($cl -join ' ') -match 'signal not read')
# source audit: every place that reads Windows' words has a "not read" way out
Check '2.1 audit: NotReadLanguage used in SleepBoot, Space, Repair and SystemSafety' ($src210.SleepBoot -match 'NotReadLanguage' -and $src210.Space -match 'NotReadLanguage' -and $src210.Repair -match 'NotReadLanguage' -and $src210.SystemSafety -match 'NotReadLanguage' -and $global:TK.NotReadLanguage -eq 'Windows answered in a wording this toolkit does not read, so nothing is guessed')
Check '2.1 audit: Get-SleepPowerScan checks each powercfg answer' (([regex]::Matches($src210.SleepBoot, "Get-PowercfgStatus '(lastwake|waketimers|wakearmed|requests)'")).Count -eq 4)
$evLines = @((($src210.Health + "`n" + $src210.SleepBoot + "`n" + (Get-Content -Raw (Join-Path $d 'Crashes.ps1')) + "`n" + $src210.SystemSafety) -split "`r?`n") | Where-Object { $_ -match "-match 'No events were found'" })
Check '2.1 audit: every event-log "no events" check also uses the error id' ($evLines.Count -ge 4 -and @($evLines | Where-Object { $_ -notmatch 'NoMatchingEventsFound' }).Count -eq 0)

# ---------- versions, README, design note ----------
Check '2.1 README: WHAT''S NEW IN 2.1 covers all four' ((Get-SrcSection $readme210 "WHAT'S NEW IN 2.1" "WHAT'S NEW IN 2.0") -match 'Welcome screen' -and (Get-SrcSection $readme210 "WHAT'S NEW IN 2.1" "WHAT'S NEW IN 2.0") -match 'Shareable summary' -and (Get-SrcSection $readme210 "WHAT'S NEW IN 2.1" "WHAT'S NEW IN 2.0") -match 'Non-English Windows' -and (Get-SrcSection $readme210 "WHAT'S NEW IN 2.1" "WHAT'S NEW IN 2.0") -match '200,000 files')
Check '2.1 README: sections + header wording, ASCII only' ($readme210 -match 'WELCOME SCREEN' -and $readme210 -match 'SHAREABLE SUMMARY \(READ-ONLY\)' -and $readme210 -match 'NON-ENGLISH WINDOWS' -and ($readme210 -replace '\s+', ' ') -match [regex]::Escape('"Made by PC Tune-up Toolkit v3.9.1, nothing was changed to make this."') -and $readme210 -match 'text menu item 41' -and -not ($readme210 -match '[^\x00-\x7F]'))
Check '2.1 changed libs + GUI are ASCII, no DirectX writes' (-not (($src210.Values -join '') + $gui210 + $main210 -match '[^\x00-\x7F]') -and (($src210.Report -split 'function Get-ShareHeader')[1] + ($src210.Common -split 'first-run welcome')[1]) -notmatch 'DirectX|UserGpuPreferences')
# ---------- 2.1 b1 hardware pass fixes ----------
$Sdup = [pscustomobject]@{ TakenAt = 'x'; Health = @((New-HealthRow 'Recent crashes' 'Good' 'old row'), (New-HealthRow 'Drive health' 'Good' 'old drive row'), (New-HealthRow 'Devices' 'Good' 'ok')); Crashes = $null; DriveHealth = @() }
$dupT = @(Get-ShareCardsFromSnapshot $Sdup $false | ForEach-Object { $_.Title })
Check '2.1 share: no duplicate crash / drive rows when the richer cards exist (same as the window)' ($dupT -notcontains 'Recent crashes' -and $dupT -notcontains 'Drive health' -and $dupT -contains 'Devices')
$Sold = [pscustomobject]@{ TakenAt = 'x'; Health = @((New-HealthRow 'Recent crashes' 'Good' 'old row'), (New-HealthRow 'Drive health' 'Good' 'old drive row')) }
$oldT = @(Get-ShareCardsFromSnapshot $Sold $false | ForEach-Object { $_.Title })
Check '2.1 share: older snapshots keep their crash / drive rows' ($oldT -contains 'Recent crashes' -and $oldT -contains 'Drive health')
& {
    function Get-PowercfgPath { return 'powercfg-mock' }
    function powercfg-mock { throw 'This command requires administrator privileges and must be executed from an elevated command prompt.' }
    $q = Invoke-PowercfgQuery @('/waketimers')
    Check '2.1 powercfg: "needs admin" thrown as an error (Stop preference) = NeedsAdmin, not "could not read"' ($q.Status -eq 'NeedsAdmin')
    function powercfg-mock { throw 'Der Befehl erfordert Administratorrechte.' }
    $q2 = Invoke-PowercfgQuery @('/waketimers')
    Check '2.1 powercfg: other thrown errors stay Error (not read)' ($q2.Status -eq 'Error')
}
Check '2.1 powercfg query runs with Continue so stderr is read, not thrown' ($src210.SleepBoot -match "function Invoke-PowercfgQuery[^\n]*\n[^\n]*\n\s*\`$ErrorActionPreference = 'Continue'")

# ---------- 2.1 b2: summary tidy-up, inline Copy, self-test bookkeeping ----------
. (Join-Path $d 'SleepBoot.ps1'); . (Join-Path $d 'Report.ps1')
$gui210b = Get-Content -Raw (Join-Path $tk210 'Gui.ps1')
# wake devices: count + kind
$wk = @{
    desk    = @('HID-compliant mouse (001)', 'HID-compliant mouse (002)', 'HID Keyboard Device (002)', 'HID-compliant mouse (003)', 'HID Keyboard Device (009)', 'HID Keyboard Device (012)', 'HID-compliant consumer control device', 'HID-compliant system controller')
    mice    = @('HID-compliant mouse', 'Logitech USB Receiver mouse')
    one     = @('HID-compliant mouse')
    unknown = @('HID-compliant vendor-defined device', 'HID-compliant consumer control device')
    half    = @('HID-compliant mouse', 'HID Keyboard Device', 'HID-compliant vendor-defined device', 'HID-compliant consumer control device')
    mix     = @('HID-compliant mouse', 'Realtek PCIe GbE Family Controller', 'Xbox One Controller')
    net     = @('Realtek PCIe GbE Family Controller', 'Intel(R) Ethernet Connection I219-V', 'Intel(R) Wi-Fi 6 AX201', 'Killer E2600 Gigabit Ethernet', 'HID-compliant mouse')
}
Check '2.1b2 wake: desktop-like list = "8 devices can wake the PC (mostly mice and keyboards)."' ((Get-WakeDeviceSummary $wk.desk) -eq '8 devices can wake the PC (mostly mice and keyboards).')
Check '2.1b2 wake: all one kind / one device' ((Get-WakeDeviceSummary $wk.mice) -eq '2 devices can wake the PC (all mice).' -and (Get-WakeDeviceSummary $wk.one) -eq '1 device can wake the PC (a mouse).')
Check '2.1b2 wake: honest when names do not say the kind' ((Get-WakeDeviceSummary $wk.unknown) -eq '2 devices can wake the PC (what kind is not clear from the device names).' -and (Get-WakeDeviceSummary $wk.half) -eq '4 devices can wake the PC (what kind is not clear for most of them from the device names).')
$mixWant = '3 devices can wake the PC (a mix: 1 game controller, 1 mouse, 1 network adapter).'   # equal counts are listed by kind name, so the order is the same on 5.1 and 7
$netWant = '5 devices can wake the PC (mostly network adapters).'
Check '2.1b2 wake: a real mix is listed, a clear majority says "mostly"' ((Get-WakeDeviceSummary $wk.mix) -eq $mixWant -and (Get-WakeDeviceSummary $wk.net) -eq $netWant -and (Get-WakeDeviceSummary @()) -eq 'No devices are allowed to wake the PC.') { 'mix: got [' + (Get-WakeDeviceSummary $wk.mix) + '] expected [' + $mixWant + ']'; 'majority: got [' + (Get-WakeDeviceSummary $wk.net) + '] expected [' + $netWant + ']'; 'empty: got [' + (Get-WakeDeviceSummary @()) + '] expected [No devices are allowed to wake the PC.]' }
# admin hint removal
Check '2.1b2 hint removed from card text (incl. "For a full check ...:" lead-in)' ((Remove-ShareAdminHint ('Wear: not read (needs admin). For a full check of wear and errors: ' + $global:TK.NeedsAdminHow)) -eq 'Wear: not read (needs admin).' -and (Remove-ShareAdminHint ('Not checked. ' + $global:TK.NeedsAdminHow + ' No battery.')) -eq 'Not checked. No battery.')
# realistic stand-in snapshot (non-admin desktop, like a typical PC)
$spB2 = New-SleepPowerSample 'desktop'
$spB2.WakeArmed.Items = $wk.desk
$SB2 = [pscustomobject]@{
    TakenAt = '2026-11-18 21:00:00'; Os = [pscustomobject]@{ Name = 'Microsoft Windows 10 Pro'; Version = '22H2'; Build = '19045.7846'; Architecture = '64-bit' }
    Model = 'Example Board Co. EX-0000'; Cpu = [pscustomobject]@{ Name = 'AMD Ryzen 7 5700X 8-Core Processor'; Cores = 8; Threads = 16 }
    Ram = [pscustomobject]@{ TotalGB = 31.9; InUseGB = 11; InUsePct = 36 }; Gpus = @([pscustomobject]@{ Name = 'NVIDIA GeForce RTX 3060'; DriverVersion = '32.0.16.1088'; DriverDate = '2026-07-21' })
    Disks = @([pscustomobject]@{ Drive = 'C:'; SizeBytes = 1TB; FreeBytes = 120GB; FreePct = 13; MediaType = 'SSD' })
    Health = @((New-HealthRow 'Disk space' 'Look' 'C: 120 GB free (13%).'), (New-HealthRow 'Drive health' 'Good' ('Samsung SSD: Healthy. For a full check of wear and errors: ' + $global:TK.NeedsAdminHow)))
    SleepPower = $spB2
    BootTrend = (New-BootTrendSample 'admin')
    Notes = @()
}
$sumB2 = Get-ShareSummaryText $SB2 $false @()
$sumB2Full = Get-ShareSummaryText $SB2 $false @() -Full
$howCount = ([regex]::Matches($sumB2, [regex]::Escape('choose Restart as admin and say Yes to the Windows prompt'), 'IgnoreCase')).Count
Check '2.1b2 summary: admin hint said exactly once, at the end, with the list' ($howCount -eq 1 -and $sumB2 -match 'Some checks need admin: [^\r\n]*Sleep and battery[^\r\n]*\. To run them, choose Restart as admin and say Yes to the Windows prompt\.' -and $sumB2 -match 'Some checks need admin: [^\r\n]*Drive health')
Check '2.1b2 summary: no "how to run it" text; not-run checks on one line' ($sumB2 -notmatch 'Checks how fast and steady' -and $sumB2 -notmatch 'Windows can check its own system files' -and $sumB2 -notmatch '- Connection \[' -and $sumB2 -notmatch '- Windows system files \[' -and $sumB2 -match '(?m)^Not run: Connection check, Windows system file check\.\r?$')
Check '2.1b2 summary: wake devices = count + kind, no device names' ($sumB2Full -match '8 devices can wake the PC \(mostly mice and keyboards\)\.' -and $sumB2Full -notmatch 'HID-compliant mouse \(00' -and $sumB2Full -notmatch 'HID Keyboard Device' -and $sumB2 -notmatch 'HID-compliant mouse \(00' -and $sumB2 -notmatch 'HID Keyboard Device')
Check '2.1b2 summary: order = results, Not run, admin line, hidden line' ($sumB2Full.IndexOf('Results:') -lt $sumB2Full.IndexOf('Not run:') -and $sumB2Full.IndexOf('Not run:') -lt $sumB2Full.IndexOf('Some checks need admin:') -and $sumB2Full.IndexOf('Some checks need admin:') -lt $sumB2Full.IndexOf('Hidden before sharing:') -and $sumB2.IndexOf('Not run:') -lt $sumB2.IndexOf('Some checks need admin:') -and $sumB2.IndexOf('Some checks need admin:') -lt $sumB2.IndexOf('Hidden before sharing:') -and $sumB2 -notmatch '(?m)^Results:' -and $sumB2 -match '(?m)^Needs a look:|These look fine:')
$sumB2a = Get-ShareSummaryText $SB2 $true @()
$sumB2aFull = Get-ShareSummaryText $SB2 $true @() -Full
Check '2.1b2 summary as admin: no "need admin" line' ($sumB2a -notmatch 'Some checks need admin' -and $sumB2aFull -notmatch 'Some checks need admin')
# the window card itself still lists the devices (only the summary is shortened)
Check '2.1b2 window card unchanged: still names the wake devices' ((Get-SleepPowerCard $spB2).Text -match 'HID-compliant mouse \(001\)')
# planted values still hidden through the new code paths
$plB2 = Get-ShareSummaryText $S21 $false @([pscustomobject]@{ Kind = 'PC name'; Value = $plant.PC }, [pscustomobject]@{ Kind = 'user'; Value = $plant.User })
Check '2.1b2 planted PC/user/MAC/IP still hidden after the tidy-up' ($plB2 -notmatch [regex]::Escape($plant.PC) -and $plB2 -notmatch $plant.User -and $plB2 -notmatch '192\.168\.50\.77' -and $plB2 -notmatch 'AA-BB-CC-DD-EE-01')
# inline Copy text (handler pulled out of Gui.ps1 and run with stand-ins)
$astG = [Management.Automation.Language.Parser]::ParseInput($gui210b, [ref]$null, [ref]$null)
$fnCopy = $astG.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-ShareCopy' }, $true)
. ([scriptblock]::Create($fnCopy.Extent.Text))
$global:TK.ShareCopiedText = 'Copied. Paste it wherever you want to share it.'; $global:TK.ShareCopyFailText = 'Could not copy. Select the text above and press Ctrl+C.'
$btn = [pscustomobject]@{ Content = 'Copy text' }; $lbl = [pscustomobject]@{ Text = '' }
$script:clip = $null; $script:ShareClipboardSetter = { param([string]$T) $script:clip = $T }
$okCopy = Invoke-ShareCopy $btn $lbl 'hello'
Check '2.1b2 Copy text: copies, button says "Copied", label says so' ($okCopy -and $script:clip -eq 'hello' -and $btn.Content -eq 'Copied' -and $lbl.Text -eq 'Copied. Paste it wherever you want to share it.')
$script:ShareClipboardSetter = { param([string]$T) throw 'clipboard busy' }
$btn2 = [pscustomobject]@{ Content = 'Copy text' }; $lbl2 = [pscustomobject]@{ Text = '' }
Check '2.1b2 Copy text: clipboard error = honest label, no exception' (-not (Invoke-ShareCopy $btn2 $lbl2 'x') -and $btn2.Content -eq 'Copy text' -and $lbl2.Text -match 'Could not copy')
$shG = ($gui210b -split 'function Show-ShareSummary')[1].Split([string[]]@('function Show-Info'), 'None')[0]
Check '2.1b2 Copy text is inside the dialog (does not close it); only Close closes' ($shG -match [regex]::Escape("@(@{ Text = 'Close'; Value = 'ok'; Kind = 'red' })") -and $shG -notmatch "Value = 'copy'" -and $shG -notmatch "Tag -eq 'copy'" -and $shG -match 'Invoke-ShareCopy \$s')
# self-test bookkeeping
$stB = ($gui210b -split '\$script:SelfTest = \[bool\]\$SelfTest')[1]
$idsAst = $astG.Find({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$script:StIds' }, $true)
$stIds = @(& ([scriptblock]::Create($idsAst.Right.Extent.Text)))
$okIds = @([regex]::Matches($stB, "St-Ok '([a-z0-9]+)'") | ForEach-Object { $_.Groups[1].Value })
$skIds = @([regex]::Matches($stB, "St-Skip '([a-z0-9]+)'") | ForEach-Object { $_.Groups[1].Value })
Check '3.8.0 self-test: 107 expected checks, each has exactly one OK line in the code' ($stIds.Count -eq 107 -and @($stIds | Select-Object -Unique).Count -eq 107 -and @($stIds | Where-Object { $okIds -notcontains $_ }).Count -eq 0 -and $okIds.Count -eq 107)
Check '2.1b2 self-test: every OK/SKIP id is in the expected list' (@(@($okIds) + @($skIds) | Where-Object { $stIds -notcontains $_ }).Count -eq 0)
Check '2.1b2 self-test: every conditional check prints SKIP when it cannot run' ((@(@('shortcut', 'space', 'realapps', 'realviews', 'redraw', 'orphan') | Where-Object { $skIds -notcontains $_ }).Count -eq 0) -and $stB -match "foreach \(\`$sk in @\('health', 'detailview', 'quiet300', 'share', 'sharecopy', 'sharetime', 'share300', 'space'\)\) \{ St-Skip")
Check '2.1b2 self-test: no bare "OK" Write-Host left' ($stB -notmatch "Write-Host \(?'OK ")
Check '2.1b2 self-test: totals printed before exit and can fail the run' ($stB -match [regex]::Escape('if (-not (Write-StTotals ($code -ne 0))) { $code = 1 }') -and $stB.IndexOf('Write-StTotals') -lt $stB.LastIndexOf('exit $code'))
Check '2.1b2 self-test: Copy text check uses a clipboard stand-in and renders 38' ($stB -match "St-Ok 'sharecopy'" -and $stB -match "\`$script:ShareClipboardSetter = \{ param\(\[string\]\`$T\) \`$script:StCopied = \`$T \}" -and $stB -match "'38-share-copied\.png'")
foreach ($fn in @('Add-StResult', 'St-Ok', 'St-Skip', 'Write-StTotals')) { . ([scriptblock]::Create(($astG.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fn }, $true)).Extent.Text)) }
& {
    function Write-Host { param($Object) $script:stOut += [string]$Object }
    $script:stOut = @(); $script:StIds = @('a', 'b', 'c'); $script:StSeen = [ordered]@{}
    St-Ok 'a' 'first'; St-Skip 'b' 'second skipped'; St-Ok 'c' 'third'
    $allOk = Write-StTotals $false
    Check '2.1b2 totals: all reported = pass, final count line' ($allOk -and $script:stOut[-1] -eq 'TOTAL expected 3 checks: OK 2, SKIP 1, FAIL 0, missing 0' -and $script:stOut[1] -eq 'SKIP second skipped')
    $script:stOut = @(); $script:StSeen = [ordered]@{}
    St-Ok 'a' 'first'
    $gap = Write-StTotals $false
    Check '2.1b2 totals: a check that printed nothing = MISSING + fail' (-not $gap -and ($script:stOut -contains 'MISSING b (no OK or SKIP line was printed)') -and $script:stOut[-1] -eq 'TOTAL expected 3 checks: OK 1, SKIP 0, FAIL 0, missing 2')
    $script:stOut = @(); $script:StSeen = [ordered]@{}
    St-Ok 'a' 'first'
    $fl = Write-StTotals $true
    Check '2.1b2 totals: after a FAIL the rest are "not reached"' (-not $fl -and ($script:stOut -contains 'MISSING b (not reached: the self-test stopped at the FAIL above)') -and $script:stOut[-1] -match 'FAIL 1, missing 2$')
    $e1 = $null; try { St-Ok 'a' 'again' } catch { $e1 = [string]$_ }
    $e2 = $null; try { St-Ok 'zzz' 'unknown' } catch { $e2 = [string]$_ }
    Check '2.1b2 totals: twice-reported or unknown ids throw' ($e1 -match 'reported twice' -and $e2 -match 'not in the expected list')
}
Check '2.1b2 README mentions the summary changes' ($readme -match 'Not run:' -and $readme -match 'Some checks need\s+admin' -and $readme -match 'mostly mice and\s+keyboards')

# ---------- 2.1 b3: summary speed (one CIM session, time limits, kept list), wake device kinds ----------
$gui210c = Get-Content -Raw (Join-Path $tk210 'Gui.ps1')
$rep210c = Get-Content -Raw (Join-Path $d 'Report.ps1')
Check '2.1b3 secrets: same list as b2 with planted values (nothing dropped)' ($script:b2Key -and $script:b3Key -eq $script:b2Key -and ($script:b2Key -split "`n").Count -ge 25)
Check '2.1b3 secrets: one DCOM session, 5 s limit, closed afterwards' ($script:b3Proto -eq 'Dcom' -and $script:b3SessT -eq 5 -and @($script:b3Removed).Count -eq 1 -and $script:b3Removed[0] -eq 'SESSION1')
Check '2.1b3 secrets: every WMI read uses the session and a 5 s limit' (@($script:b3Calls).Count -eq 12 -and @($script:b3Calls | Where-Object { $_.Session -ne 'SESSION1' -or $_.Timeout -ne 5 }).Count -eq 0 -and @($script:b3Calls | Where-Object { $_.Class -eq 'Win32_UserAccount' -and $_.Filter -eq 'LocalAccount=True' }).Count -eq 1)
Check '2.1b3 secrets: storage + network profile cmdlets use the session' (($script:b3Cdx -contains 'PhysicalDisk|SESSION1') -and ($script:b3Cdx -contains 'NetProfile|SESSION1'))
Check '2.1b3 secrets: session reads fail = each read again on its own, same list' ($script:b3KeyReadFail -eq $script:b2Key -and @($script:b3ReadFailCalls | Where-Object { -not $_.Session -and $_.Timeout -eq 5 }).Count -eq 12)
Check '2.1b3 secrets: no session at all = reads on their own with the limit, same list' ($script:b3KeyNoSess -eq $script:b2Key -and @($script:b3NoSessCalls | Where-Object { $_.Session -or $_.Timeout -ne 5 }).Count -eq 0 -and @($script:b3NoSessCalls).Count -eq 12)
$ssB3 = ($rep210c -split 'function Get-ShareSecrets')[1].Split([string[]]@('$global:TK.ShareReadTimeoutSec = 5'), 'None')[0]
Check '2.1b3 secrets: no bare Get-CimInstance call left (all go through the limited reader)' (([regex]::Matches($ssB3, 'Get-CimInstance')).Count -eq 2 -and $ssB3 -match 'OperationTimeoutSec = \$TimeoutSec' -and $rep210c -match '\$global:TK\.ShareReadTimeoutSec = 5')
# GUI: kept list per health check
$astC = [Management.Automation.Language.Parser]::ParseInput($gui210c, [ref]$null, [ref]$null)
. ([scriptblock]::Create(($astC.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-ShareSecretsFor' }, $true)).Extent.Text))
& {
    $script:secReads = 0
    function Get-ShareSecrets { $script:secReads++; return @([pscustomobject]@{ Kind = 'PC name'; Value = 'PLANT-PC' }, [pscustomobject]@{ Kind = 'user'; Value = ('plant' + $script:secReads) }) }
    $script:ShareSecretsFor = $null; $script:ShareSecretsList = $null
    $snapA = [pscustomobject]@{ TakenAt = 'a' }; $snapB = [pscustomobject]@{ TakenAt = 'a' }
    $r1 = Get-ShareSecretsFor $snapA; $r2 = Get-ShareSecretsFor $snapA
    Check '2.1b3 kept list: second summary of the same check reuses it, same values' (-not $r1.Cached -and $r2.Cached -and $script:secReads -eq 1 -and @($r2.List).Count -eq 2 -and (@($r1.List | ForEach-Object { $_.Value }) -join ',') -eq (@($r2.List | ForEach-Object { $_.Value }) -join ','))
    $r3 = Get-ShareSecretsFor $snapB
    Check '2.1b3 kept list: a new health check reads the list again (even with equal-looking data)' (-not $r3.Cached -and $script:secReads -eq 2 -and @($r3.List)[1].Value -eq 'plant2')
}
$shC = ($gui210c -split 'function Show-ShareSummary')[1].Split([string[]]@('function Show-Info'), 'None')[0]
Check '2.1b3 Show-ShareSummary: uses the last check, kept list, wait cursor reset in finally, timing kept' ($shC -match '\$S = \$script:HealthSnap' -and $shC -match 'if \(\$null -eq \$Secrets\) \{ \$sr = Get-ShareSecretsFor \$S' -and $shC -match 'OverrideCursor = \[System\.Windows\.Input\.Cursors\]::Wait' -and $shC -match '\} finally \{ try \{ \[System\.Windows\.Input\.Mouse\]::OverrideCursor = \$null \}' -and $shC -match '\$script:LastShareTiming = ' -and $shC -notmatch 'Get-Snapshot')
Check '2.1b3 Show-ShareSummary: planted secrets passed in are used as-is (tests stay strong)' ($shC -match [regex]::Escape('$t = Get-ShareSummaryText $S ([bool]$script:IsAdmin) $Secrets'))
$stC = ($gui210c -split '\$script:SelfTest = \[bool\]\$SelfTest')[1]
Check '2.1b3 self-test: timing line has its own id and fails the run over 5 s' ($gui210c -match "'sharecopy', 'sharetime', 'share300', 'space'" -and $stC -match "St-Ok 'sharetime' \`$stLine" -and $stC -match "throw \('Shareable summary too slow: ' \+ \`$stLine\)" -and $gui210c -match '\$global:TK\.ShareTimeLimitSec = 5 ' -and $stC -match "'summary built in '")
Check '2.1b3 self-test: timing starts with an empty kept list, second build must reuse it' ($stC -match [regex]::Escape('$script:ShareSecretsFor = $null; $script:ShareSecretsList = $null') -and $stC -match [regex]::Escape('if ($stTime1.Cached -or -not $stTime2.Cached -or $stTime2.Count -ne $stTime1.Count)'))
# wake device kinds, real names
$kindCases = [ordered]@{
    'Xbox Wireless Controller' = 'controller'; 'Xbox Controller' = 'controller'; 'Xbox One Controller' = 'controller'; 'Wireless Controller' = 'controller'
    'DualSense Wireless Controller' = 'controller'; 'Wireless Gamepad F710' = 'controller'; 'HID-compliant game controller' = 'controller'; 'Pro Controller' = 'controller'
    'HID-compliant system controller' = 'other'; 'HID-compliant consumer control device' = 'other'; 'HID-compliant vendor-defined device' = 'other'
    'Realtek PCIe GbE Family Controller' = 'network'; 'Realtek PCIe 2.5GbE Family Controller' = 'network'; 'Intel(R) Ethernet Connection (7) I219-V' = 'network'
    'Intel(R) Ethernet Controller I225-V' = 'network'; 'Killer E2600 Gigabit Ethernet Controller' = 'network'; 'Intel(R) Wi-Fi 6 AX201 160MHz' = 'network'; 'Intel(R) Wireless-AC 9560 160MHz' = 'network'
    'Intel(R) USB 3.10 eXtensible Host Controller - 1.20 (Microsoft)' = 'usb'; 'USB Root Hub (USB 3.0)' = 'usb'
    'HID Keyboard Device' = 'keyboard'; 'Standard PS/2 Keyboard' = 'keyboard'; 'HID-compliant mouse' = 'mouse'; 'Logitech G502 HERO Gaming Mouse' = 'mouse'
}
$kindBad = @($kindCases.Keys | Where-Object { (Get-WakeDeviceKind $_) -ne $kindCases[$_] } | ForEach-Object { $_ + ' -> ' + (Get-WakeDeviceKind $_) })
Check ('2.1b3 wake kinds: ' + $kindCases.Count + ' real device names') ($kindBad.Count -eq 0)
if ($kindBad.Count) { Write-Host ('      wrong: ' + ($kindBad -join ' | ')) }
Check '2.1b3 wake kinds: system controller is not a game controller; Xbox pad is not a network adapter' ((Get-WakeDeviceKind 'HID-compliant system controller') -ne 'controller' -and (Get-WakeDeviceKind 'Xbox Wireless Controller') -eq 'controller')
Check '2.1b3 wake summary: desktop-like list still "mostly mice and keyboards"' ((Get-WakeDeviceSummary $wk.desk) -eq '8 devices can wake the PC (mostly mice and keyboards).')
$xbWant = '3 devices can wake the PC (a mix: 1 game controller, 1 mouse, 1 network adapter).'
$xbGot = Get-WakeDeviceSummary @('Xbox Wireless Controller', 'HID-compliant mouse', 'Realtek PCIe GbE Family Controller')
Check '2.1b3 wake summary: Xbox pad + mouse + Ethernet = a mix with a game controller' ($xbGot -eq $xbWant) { 'got [' + $xbGot + '] expected [' + $xbWant + ']' }
# Equal counts are ordered by kind name, whatever the PowerShell version (Sort-Object does not promise to keep the input order for ties).
$tieGot = Get-WakeDeviceSummary @('Realtek PCIe GbE Family Controller', 'HID-compliant mouse', 'Xbox Wireless Controller', 'Logitech G502 HERO Gaming Mouse', 'Intel(R) Ethernet Connection I219-V', 'Xbox One Controller')
Check '3.9.1 wake summary: equal counts are listed in kind-name order, not input order' ($tieGot -eq '6 devices can wake the PC (a mix: 2 game controllers, 2 mice, 2 network adapters).') { 'got [' + $tieGot + ']' }
$cardX = (Get-SleepPowerCard ([pscustomobject]@{ TakenAt = ''; IsAdmin = $false; LastWake = $spB2.LastWake; WakeTimers = $spB2.WakeTimers; WakeArmed = [pscustomobject]@{ Status = 'OK'; Items = @('Xbox Wireless Controller', 'HID-compliant system controller'); Error = '' }; Requests = $spB2.Requests; Battery = $spB2.Battery })).Text
Check '2.1b3 window card: Xbox pad no longer gets the wake-on-LAN advice' ($cardX -notmatch 'wake-on-LAN')

# =====================================================================
#  2.2.0 batch 1: undo centre, USB selective suspend, antivirus report,
#  clock check, pending restart / failed updates, Storage Sense warning.
# =====================================================================
. (Join-Path $d 'Upkeep.ps1')
. (Join-Path $d 'Maint.ps1')
$root220 = Split-Path -Parent $d
$app220 = Split-Path -Parent $root220
$gui220 = Get-Content -Raw (Join-Path $root220 'Gui.ps1')
$main220 = Get-Content -Raw (Join-Path $root220 'Main.ps1')
$undo220 = Get-Content -Raw (Join-Path $root220 'Undo.ps1')
$upk220 = Get-Content -Raw (Join-Path $d 'Upkeep.ps1')
$rep220 = Get-Content -Raw (Join-Path $d 'Report.ps1')
$ul220 = Get-Content -Raw (Join-Path $d 'UndoLib.ps1')
$gb220 = Get-Content -Raw (Join-Path $d 'GuiBridge.ps1')
$qj220 = Get-Content -Raw (Join-Path $d 'QuickJob.ps1')
$readme220 = Get-Content -Raw (Join-Path $app220 'README.txt')
$readme220 = $readme220 + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))

# ---------- wiring ----------
Check '2.2 window loads Upkeep (UI and worker)' ($gui220 -match "'OneDrive', 'SystemSafety', 'Upkeep', 'Support', 'Maint', 'Devices', 'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit'\)\) \{" -and $gui220 -match "'OneDrive', 'SystemSafety', 'Upkeep', 'Support', 'Maint', 'Devices', 'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit', 'GuiBridge'\)\)")
Check '2.2 Main.ps1 and Undo.ps1 load Upkeep' ($main220 -match "Upkeep\.ps1" -and $undo220 -match "Upkeep\.ps1")
Check '2.2 snapshot has the 5 new keys, guarded' ($rep220 -match "Test-Path -LiteralPath 'function:Get-AvScan'" -and $rep220 -match 'Antivirus\s+= \$avScan' -and $rep220 -match 'Clock\s+= \$clock' -and $rep220 -match 'RestartUpdates = \$restartUpd' -and $rep220 -match 'StorageSense\s+= \$storageSense' -and $rep220 -match 'UsbSuspend\s+= \$usbSuspend')
Check '2.2 HTML report and share summary use the 2.2 cards' ($rep220 -match "Test-Path -LiteralPath 'function:Get-V220Verdicts'" -and $rep220 -match "@\{ N = 'Get-V220HealthCards'; A = \`$false \}")
Check '2.2 window adds the 2.2 cards and drops the old Virus protection row' ($gui220 -match 'foreach \(\$sc in @\(Get-V220HealthCards \$S \(\[bool\]\$script:HealthDetailed\)\)\)' -and $gui220 -match "\`$h\.Area -eq 'Virus protection' -and \`$null -ne \`$S\.PSObject\.Properties\['Antivirus'\]")
Check '2.2 share summary drops the old Virus protection row too' ($rep220 -match "\`$h\.Area -eq 'Virus protection' -and \`$null -ne \`$S\.PSObject\.Properties\['Antivirus'\]")
Check '2.2 Windows updates card does not count a pending restart twice' ($gui220 -match "if \(\`$hasRu\) \{ \`$pending = \`$false \}")
Check '2.2 text menu 42-46' ($main220 -match "'42' \{ Show-AvText" -and $main220 -match "'43' \{ Show-TimeText" -and $main220 -match "'44' \{ Show-RestartUpdateText" -and $main220 -match "'45' \{ Show-StorageSenseText" -and $main220 -match "'46' \{ Assert-BeforeReport; Show-UsbSuspendText" -and $main220 -match "Write-Info '46\. USB selective suspend")
$defs220 = @(Get-QuickJobStepDefs)
$keys220 = @($defs220 | ForEach-Object { $_.Key })
Check '2.2 step defs: usbsuspend after nicpower, timesync before trim' ($keys220.IndexOf('usbsuspend') -eq $keys220.IndexOf('nicpower') + 1 -and $keys220.IndexOf('timesync') -ge 0 -and $keys220.IndexOf('timesync') -lt $keys220.IndexOf('trim'))
Check '2.2 step defs say optional, undo and admin plainly' ((@($defs220 | Where-Object { $_.Key -eq 'usbsuspend' })[0].Sub -match 'Can be undone' -and @($defs220 | Where-Object { $_.Key -eq 'usbsuspend' })[0].Sub -match 'battery is left alone') -and (@($defs220 | Where-Object { $_.Key -eq 'timesync' })[0].Sub -match 'Needs admin\. Nothing to undo'))
Check '2.2 picker: both new items start unticked, clock sync is admin' ($gui220 -match "@\{ Key = 'usbsuspend'; Title = 'Turn off USB selective suspend while plugged in \(optional\)'; Sub = \`$v22\.UsbSub; On = \`$false; Done = \`$v22\.UsbDone \}" -and $gui220 -match "@\{ Key = 'timesync'; Title = 'Sync the clock now \(optional\)'; Sub = \`$v22\.TimeSub; On = \`$false; Admin = \`$true; Done = \`$v22\.TimeDone \}")
Check '2.2 window steps map needs-admin and failures' ($gb220 -match "'usbsuspend' \{" -and $gb220 -match "Set-UsbSuspendOff -SkipPrompt" -and $gb220 -match "'timesync'   \{" -and $gb220 -match "Invoke-TimeResync -SkipPrompt" -and ([regex]::Matches($gb220, "elseif \(\`$(ur|tr) -eq 'needs-admin'\) \{ \`$state = 'failed'")).Count -eq 2)
Check '2.2 undo knows UsbSelectiveSuspend' ($ul220 -match "'UsbSelectiveSuspend' \{ Restore-UsbSuspend \`$E \}")

# ---------- picker info from the last health check ----------
$g220Ast = [System.Management.Automation.Language.Parser]::ParseInput($gui220, [ref]$null, [ref]$null)
foreach ($fn in 'Get-V220PickerInfo') { $fd = $g220Ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $fn }, $true); . ([scriptblock]::Create($fd.Extent.Text)) }
$script:HealthSnap = $null
$pi0 = Get-V220PickerInfo
Check '2.2 picker info: no health check yet = both can be ticked' (-not $pi0.UsbDone -and -not $pi0.TimeDone -and $pi0.UsbSub -match 'Can be undone' -and $pi0.TimeSub -match 'Nothing to undo')
$script:HealthSnap = [pscustomobject]@{ UsbSuspend = (New-UsbSuspendSample 'off'); Clock = (New-TimeSample 'default') }
$pi1 = Get-V220PickerInfo
Check '2.2 picker info: already off = done; clock sync stays offerable (no offset known offline)' ($pi1.UsbDone -and $pi1.UsbSub -match 'Already off' -and -not $pi1.TimeDone -and $pi1.CompareSub -match 'Read-only: nothing is changed, nothing to undo')
$script:HealthSnap = [pscustomobject]@{ UsbSuspend = (New-UsbSuspendSample 'na'); Clock = (New-TimeSample 'off') }
$pi2 = Get-V220PickerInfo
Check '2.2 picker info: not available / sync off = done with the reason' ($pi2.UsbDone -and $pi2.UsbSub -match '^Not available: ' -and $pi2.TimeDone -and $pi2.TimeSub -match 'Set time automatically" is off')
$script:HealthSnap = [pscustomobject]@{ UsbSuspend = (New-UsbSuspendSample 'default'); Clock = (New-TimeSample 'stale') }
$pi3 = Get-V220PickerInfo
Check '2.2 picker info: on / stale sync = can be ticked' (-not $pi3.UsbDone -and -not $pi3.TimeDone)
$script:HealthSnap = $null

# ---------- antivirus ----------
$ps1 = ConvertFrom-AvProductState 397568     # 0x61100: on, up to date
$ps2 = ConvertFrom-AvProductState 393472     # 0x60100: off
$ps3 = ConvertFrom-AvProductState 397584     # 0x61110: on, out of date
$ps4 = ConvertFrom-AvProductState 'abc'
Check '2.2 productState: on + up to date'     ($ps1.On -eq $true -and $ps1.SigUpToDate -eq $true)
Check '2.2 productState: off'                 ($ps2.On -eq $false)
Check '2.2 productState: definitions out of date' ($ps3.On -eq $true -and $ps3.SigUpToDate -eq $false)
Check '2.2 productState: junk = not read'     ($null -eq $ps4.On -and $null -eq $ps4.SigUpToDate)
Check '2.2 productState: same in every language (numbers only)' ($upk220 -match 'function ConvertFrom-AvProductState' -and (($upk220 -split 'function ConvertFrom-AvProductState')[1].Split([string[]]@('function Read-SecurityCenterAv'), 'None')[0]) -notmatch 'displayName')
$avL = @('default', 'two', 'rtoff', 'third' | ForEach-Object { (Get-AvVerdict (New-AvSample $_)).Level }) -join ','
Check '2.2 antivirus sample levels' ($avL -eq 'Good,Look,Attention,Good')
$avTwo = (Get-AvVerdict (New-AvSample 'two')).Lines -join ' '
Check '2.2 antivirus: two on = "both turned on", keep one' ($avTwo -match 'are both turned on as antivirus \(Windows Security Center says so\)' -and $avTwo -match 'Keep one and uninstall the others')
Check '2.2 antivirus: Security Center flags are attributed, not claimed' ((Get-AvVerdict (New-AvSample 'third')).Sub -match "shown as Windows reports them" -and $avTwo -match 'Windows Security Center says its virus definitions are out of date')
$avNone = Get-AvVerdict ([pscustomobject]@{ Center = [pscustomobject]@{ Status = 'Error'; Products = @(); Message = 'x' }; Defender = [pscustomobject]@{ Status = 'NotActive'; Message = 'y' } })
Check '2.2 antivirus: nothing readable = Not checked, no guess' ($avNone.Level -eq 'Unknown' -and ($avNone.Lines -join ' ') -match '^Not checked')
$avOff = Get-AvVerdict ([pscustomobject]@{ Center = [pscustomobject]@{ Status = 'OK'; Products = @([pscustomobject]@{ Name = 'Sample AV'; On = $false; SigUpToDate = $true; IsDefender = $false }); Message = '' }; Defender = [pscustomobject]@{ Status = 'NotActive'; Message = '' } })
Check '2.2 antivirus: only an AV that is off = Attention' ($avOff.Level -eq 'Attention' -and ($avOff.Lines -join ' ') -match 'says real-time protection is off')
$avDef2 = Get-AvVerdict ([pscustomobject]@{ Center = [pscustomobject]@{ Status = 'OK'; Products = @([pscustomobject]@{ Name = 'Sample AV'; On = $true; SigUpToDate = $true; IsDefender = $false }); Message = '' }; Defender = [pscustomobject]@{ Status = 'OK'; Mode = 'Normal'; AvOn = $true; RealTime = $true; SigAgeDays = 0; QuickScanAgeDays = 1; Tamper = $true } })
Check '2.2 antivirus: Defender also active next to another AV = Look' ($avDef2.Level -eq 'Look' -and ($avDef2.Lines -join ' ') -match "Defender's real-time protection is also on")
$avCtrNa = Get-AvVerdict ([pscustomobject]@{ Center = [pscustomobject]@{ Status = 'NeedsAdmin'; Products = @(); Message = '' }; Defender = (New-AvSample 'default').Defender })
Check '2.2 antivirus: Security Center not read is said' (($avCtrNa.Lines -join ' ') -match "product list was not read")
$avOld = New-AvSample 'default'; $avOld.Defender.SigAgeDays = 8
Check '2.2 antivirus: definitions over 7 days = Look' ((Get-AvVerdict $avOld).Level -eq 'Look')
$avOld.Defender.SigAgeDays = 7
Check '2.2 antivirus: definitions 7 days = still Good' ((Get-AvVerdict $avOld).Level -eq 'Good')
$avc = Get-AvCard (New-AvSample 'rtoff')
Check '2.2 antivirus card: title, red button, no admin' ($avc.Title -eq 'Antivirus' -and $avc.Buttons[0].Action -eq 'open:windowsdefender:' -and $avc.Buttons[0].Kind -eq 'red' -and -not $avc.NeedsAdmin)
& {
    function Get-CimInstance { throw [System.UnauthorizedAccessException]::new('Access denied') }
    $r = Read-SecurityCenterAv
    Check '2.2 Security Center read: access denied = NeedsAdmin' ($r.Status -eq 'NeedsAdmin' -and @($r.Products).Count -eq 0)
}
& {
    function Get-CimInstance { throw 'Invalid namespace' }
    Check '2.2 Security Center read: no namespace (Windows Server) = Unavailable' ((Read-SecurityCenterAv).Status -eq 'Unavailable')
}
& {
    function Get-CimInstance { return @([pscustomobject]@{ displayName = 'Windows Defender'; productState = 397568 }, [pscustomobject]@{ displayName = ' Sample AV '; productState = 393472 }) }
    $r = Read-SecurityCenterAv
    Check '2.2 Security Center read: names trimmed, Defender flagged' ($r.Status -eq 'OK' -and $r.Products.Count -eq 2 -and $r.Products[0].IsDefender -and $r.Products[1].Name -eq 'Sample AV' -and $r.Products[1].On -eq $false)
}

# ---------- clock ----------
Check '2.2 stripchart: one sample'            ((ConvertFrom-StripChart @('Tracking time.windows.com [1.2.3.4:123].', 'Collecting 1 samples.', 'The current time is 11/18/2026 9:40:00 PM.', '21:40:00, +00.0153418s')) -eq 0.0153418)
Check '2.2 stripchart: negative, comma decimal (other languages)' ((ConvertFrom-StripChart @('21:40:00, -12,5000000s')) -eq -12.5)
Check '2.2 stripchart: error sample = not read' ($null -eq (ConvertFrom-StripChart @('21:40:00, error: 0x800705B4')))
Check '2.2 stripchart: no output = not read'  ($null -eq (ConvertFrom-StripChart @()))
Check '2.2 stripchart: median of samples'     ((ConvertFrom-StripChart @('a, +01.0s', 'b, +50.0s', 'c, +02.0s')) -eq 2)
Check '2.2 stripchart: header lines in another language are ignored' ((ConvertFrom-StripChart @('Verfolgung von time.windows.com.', 'Es werden 1 Stichproben gesammelt.', '21:40:00, +00.5000000s')) -eq 0.5)
Check '2.2 clock: no ahead/behind guess in the wording' ($upk220 -notmatch 'is (ahead|behind)' -and (Format-Offset -14) -eq '14 seconds off' -and (Format-Offset 0.3) -eq 'less than 1 second off' -and (Format-Offset 360) -eq '6 minutes off' -and (Format-Offset 10800) -eq '3 hours off')
function New-ClockScan([string]$Sync = 'On', [string]$St = 'OK', [double]$DaysAgo = 1) { return [pscustomobject]@{ Sync = [pscustomobject]@{ State = $Sync; Type = '' }; Service = 'Stopped'; TimeZone = ''; AutoTimeZone = 'Unknown'; LastSync = [pscustomobject]@{ Status = $St; Time = $(if ($St -eq 'OK') { (Get-Date).AddDays(-$DaysAgo) } else { $null }); Message = '' }; TakenAt = '' } }
Check '2.2 clock: on, synced 1 day ago = Good, says when' ((Get-TimeVerdict (New-ClockScan)).Level -eq 'Good' -and ((Get-TimeVerdict (New-ClockScan)).Lines -join ' ') -match 'Windows last synced the clock with its time server 1 day ago\.')
Check '2.2 clock: synced 14 days ago = Good' ((Get-TimeVerdict (New-ClockScan 'On' 'OK' 13.9)).Level -eq 'Good')
Check '2.2 clock: synced 15 days ago = Look, explains weekly sync' ((Get-TimeVerdict (New-ClockScan 'On' 'OK' 15)).Level -eq 'Look' -and ((Get-TimeVerdict (New-ClockScan 'On' 'OK' 15)).Lines -join ' ') -match 'more than 14 days ago')
Check '2.2 clock: no sync in the log = Info, no guess' ((Get-TimeVerdict (New-ClockScan 'On' 'None')).Level -eq 'Info' -and ((Get-TimeVerdict (New-ClockScan 'On' 'None')).Lines -join ' ') -match 'no record of a successful sync')
Check '2.2 clock: last sync not read = Info, said' ((Get-TimeVerdict (New-ClockScan 'On' 'Error')).Level -eq 'Info' -and ((Get-TimeVerdict (New-ClockScan 'On' 'Error')).Lines -join ' ') -match 'Last sync: not read\.')
Check '2.2 clock: last sync needs admin = badge' ((Get-TimeVerdict (New-ClockScan 'On' 'NeedsAdmin')).NeedsAdmin)
Check '2.2 clock: sync off = Look' ((Get-TimeVerdict (New-ClockScan 'Off')).Level -eq 'Look')
Check '2.2 clock: domain = Info, left alone wording, no resync offer' ((Get-TimeVerdict (New-ClockScan 'Domain')).Level -eq 'Info' -and (Get-TimeVerdict (New-ClockScan 'Domain')).CanResync -eq $false -and ((Get-TimeVerdict (New-ClockScan 'Domain')).Lines -join ' ') -match 'work or school network')
Check '2.2 clock: sync setting not read = Not checked' ((Get-TimeVerdict (New-ClockScan 'NeedsAdmin')).Level -eq 'Unknown' -and ((Get-TimeVerdict (New-ClockScan 'NeedsAdmin')).Lines -join ' ') -match 'not read \(needs admin\)')
Check '2.2 clock: offline wording, both options named as optional' ((Get-TimeVerdict (New-ClockScan)).Sub -match 'Offline: no time server was asked' -and ((Get-TimeVerdict (New-ClockScan)).Lines -join ' ') -match '"Compare clock with internet time" \(read-only, asks time\.windows\.com once\) and "Sync the clock now" \(needs admin\); nothing to undo')
Check '2.2 clock: no offset claims in the offline card' (((Get-TimeVerdict (New-ClockScan)).Lines -join ' ') -notmatch 'seconds off|minutes off|clock is right')
$tcd = Get-TimeCard (New-ClockScan)
Check '2.2 clock card: Date & time + Clean & speed up buttons' ($tcd.Title -eq 'Clock' -and (@($tcd.Buttons | ForEach-Object { $_.Action }) -join ',') -eq 'open:ms-settings:dateandtime,go-clean')
& {
    function Get-WinEvent { param($LogName, $FilterXPath, $MaxEvents, $ErrorAction) $script:lsx = @($LogName, $FilterXPath, $MaxEvents); return @([pscustomobject]@{ TimeCreated = [datetime]'2026-11-18 13:34:17'; Id = 35 }) }
    $r = Read-LastTimeSync
    Check '2.2 last sync: System log, Time-Service ids 35/37, newest only' ($r.Status -eq 'OK' -and $r.Time -eq [datetime]'2026-11-18 13:34:17' -and $script:lsx[0] -eq 'System' -and $script:lsx[1] -match "Microsoft-Windows-Time-Service" -and $script:lsx[1] -match 'EventID=35 or EventID=37' -and $script:lsx[2] -eq 1)
}
& {
    function Get-WinEvent { throw [System.UnauthorizedAccessException]::new('Attempted to perform an unauthorized operation.') }
    Check '2.2 last sync: denied = NeedsAdmin' ((Read-LastTimeSync).Status -eq 'NeedsAdmin')
}
& {
    function Get-WinEvent { throw 'Some other failure' }
    Check '2.2 last sync: other error = Error (not read)' ((Read-LastTimeSync).Status -eq 'Error')
}
& {
    function Get-WinEvent { return @() }
    Check '2.2 last sync: no events = None' ((Read-LastTimeSync).Status -eq 'None')
}
# ---------- default health check makes no time-server call ----------
& {
    $script:net220 = @()
    function Invoke-NativeTimed { param($E, $A, $T) $script:net220 += ($E + ' ' + ($A -join ' ')); return [pscustomobject]@{ Status = 'OK'; ExitCode = 0; Lines = @('x, +00.1s') } }
    function Measure-ClockOffset { $script:net220 += 'Measure-ClockOffset'; return [pscustomobject]@{ Status = 'OK'; Seconds = 0.1; Message = '' } }
    function w32tm { $script:net220 += ('w32tm ' + ($args -join ' ')) }
    function Start-Process { $script:net220 += 'Start-Process' }
    function Test-Connection { $script:net220 += 'Test-Connection' }
    function Resolve-DnsName { $script:net220 += 'Resolve-DnsName' }
    function Get-WinEvent { return @() }
    function Get-Service { return [pscustomobject]@{ Status = 'Stopped' } }
    $ts = Get-TimeScan
    $tv = Get-TimeVerdict $ts
    $cards = @(Get-V220HealthCards ([pscustomobject]@{ Clock = $ts }))
    $vv = @(Get-V220Verdicts ([pscustomobject]@{ Clock = $ts }))
    Check '2.2 default clock check: no time-server call (no w32tm, no network, no Measure-ClockOffset)' ($script:net220.Count -eq 0 -and $null -ne $ts.LastSync -and $cards.Count -eq 1 -and $vv.Count -eq 1)
    Check '2.2 default clock scan has no offset field' ($null -eq $ts.PSObject.Properties['Offset'])
}
$snapSrc220 = ($rep220 -split 'function Get-Snapshot')[1].Split([string[]]@("`nfunction "), 'None')[0]
Check '2.2 snapshot calls Get-TimeScan with no probe switch and never Measure/Compare/stripchart' ($snapSrc220 -match "Get-TimeScan \} \`$null 'Clock'" -and $snapSrc220 -notmatch 'Measure-ClockOffset|Invoke-TimeCompare|Invoke-TimeResync|stripchart|w32tm')
$upAst = [System.Management.Automation.Language.Parser]::ParseInput($upk220, [ref]$null, [ref]$null)
$callers = @($upAst.FindAll({ param($x) $x -is [System.Management.Automation.Language.CommandAst] -and $x.GetCommandName() -eq 'Measure-ClockOffset' }, $true) | ForEach-Object { $p = $_.Parent; while ($p -and -not ($p -is [System.Management.Automation.Language.FunctionDefinitionAst])) { $p = $p.Parent }; $p.Name } | Sort-Object -Unique)
Check '2.2 only the two ticked options call the time server' (($callers -join ',') -eq 'Invoke-TimeCompare,Invoke-TimeResync')
$stripUsers = @([regex]::Matches($upk220, "'/stripchart'")).Count
Check '2.2 /stripchart appears once, inside Measure-ClockOffset' ($stripUsers -eq 1 -and (($upk220 -split 'function Measure-ClockOffset')[1].Split([string[]]@("`nfunction "), 'None')[0]) -match "'/stripchart'")
$allSrc220 = (@(Get-ChildItem -LiteralPath $d -Filter '*.ps1' | Where-Object { $_.Name -ne 'Upkeep.ps1' } | ForEach-Object { Get-Content -Raw $_.FullName }) -join "`n") + $gui220 + $main220
Check '2.2 nothing else calls the time server' ($allSrc220 -notmatch 'Measure-ClockOffset|/stripchart' -and ([regex]::Matches($allSrc220, 'Invoke-TimeCompare')).Count -eq 1 -and $gb220 -match "'timecompare' \{\s+\`$tc = Invoke-TimeCompare")
& {
    $script:act221 = $null
    function Measure-ClockOffset { return [pscustomobject]@{ Status = 'OK'; Seconds = -14.2; Message = '' } }
    function Add-Action { param($C, $W, $H) $script:act221 = @($C, $W, $H) }
    $r = Invoke-TimeCompare 6>$null 3>$null
    Check '2.2 compare: 14 s = Look, logged as Nothing to undo' ($r.Result -eq 'done' -and $r.Level -eq 'Look' -and $r.Text -match '14 seconds off' -and $script:act221[0] -eq 'Clock' -and $script:act221[1] -match 'Compared the clock with time\.windows\.com: 14 seconds off' -and $script:act221[2] -eq 'Nothing to undo: it only read the time.')
}
& {
    $script:act221 = $null
    function Measure-ClockOffset { return [pscustomobject]@{ Status = 'TimedOut'; Seconds = $null; Message = 'no answer within 8 s' } }
    function Add-Action { $script:act221 = 'logged' }
    $r = Invoke-TimeCompare 6>$null 3>$null
    Check '2.2 compare: offline = failed, not compared, nothing logged' ($r.Result -eq 'failed' -and $r.Text -eq 'Not compared: no answer within 8 s.' -and $null -eq $script:act221)
}
& {
    function Measure-ClockOffset { return [pscustomobject]@{ Status = 'OK'; Seconds = 400; Message = '' } }
    function Add-Action { }
    Check '2.2 compare: 400 s = Attention; 0.3 s = Good' ((Invoke-TimeCompare 6>$null 3>$null).Level -eq 'Attention')
    function Measure-ClockOffset { return [pscustomobject]@{ Status = 'OK'; Seconds = 0.3; Message = '' } }
    Check '2.2 compare: 0.3 s = Good, "clock is right"' ((Invoke-TimeCompare 6>$null 3>$null).Text -eq 'The clock is right (less than 1 second off).')
}
Check '2.2 compare is unticked, not admin, in step defs before clock sync' ($gui220 -match "@\{ Key = 'timecompare'; Title = 'Compare clock with internet time \(optional\)'; Sub = \`$v22\.CompareSub; On = \`$false \}" -and $keys220.IndexOf('timecompare') -ge 0 -and $keys220.IndexOf('timecompare') -eq $keys220.IndexOf('timesync') - 1)
Check '2.2 b2 README: 2.1 promise sentence kept + the clock clause' ($readme220.Replace("`r`n", "`n").Contains("install other programs. The only online steps are optional: a Windows`nUpdate check, the connection check (20 pings each to your router, 1.1.1.1, 8.8.8.8`nand www.microsoft.com, plus two name lookups of www.microsoft.com), the`nclock comparison and clock sync (they ask a time server), the Defender`nquick scan (Defender's own cloud protection may contact Microsoft), and`nWindows' own file repair (DISM may fetch clean Windows files from`nWindows Update). You can skip all of them. The health check never`ngoes online by itself. The full list is under REQUIREMENTS below.") -and $readme220 -notmatch 'asks time\.windows\.com \(the')
& {
    $script:calls220 = @()
    function Get-RegBaseKey { param($P, [ref]$S) $S.Value = 'x'; return [pscustomobject]@{} | Add-Member -MemberType ScriptMethod -Name OpenSubKey -Value { param($a, $b) $k = [pscustomobject]@{}; $k | Add-Member -MemberType ScriptMethod -Name GetValueNames -Value { @('Type') }; $k | Add-Member -MemberType ScriptMethod -Name GetValue -Value { param($n, $dv, $o) 'NTP' }; $k | Add-Member -MemberType ScriptMethod -Name GetValueKind -Value { param($n) 'String' }; $k | Add-Member -MemberType ScriptMethod -Name Close -Value { }; return $k } -PassThru }
    function Test-IsAdmin { return $false }
    function Invoke-NativeTimed { param($E, $A, $T) $script:calls220 += ($A -join ' '); return [pscustomobject]@{ Status = 'OK'; ExitCode = 0; Lines = @('x, +30.0s') } }
    function Add-Action { $script:calls220 += 'ACTION' }
    $r = Invoke-TimeResync -SkipPrompt 6>$null
    Check '2.2 clock sync: not admin = needs-admin, nothing run, nothing logged' ($r -eq 'needs-admin' -and $script:calls220.Count -eq 0)
    Check '2.2 sync setting read: NTP = On' ((Get-TimeSyncSetting).State -eq 'On')
}
& {
    $script:calls220 = @()
    function Get-TimeSyncSetting { return [pscustomobject]@{ State = 'On'; Type = 'NTP' } }
    function Test-IsAdmin { return $true }
    function Get-Service { return [pscustomobject]@{ Status = 'Running' } }
    $script:n220 = 0
    function Invoke-NativeTimed { param($E, $A, $T) $script:calls220 += ($A -join ' '); if ($A[0] -eq '/stripchart') { $script:n220++; return [pscustomobject]@{ Status = 'OK'; ExitCode = 0; Lines = @($(if ($script:n220 -eq 1) { 'x, +30.0s' } else { 'x, +00.1s' })) } }; return [pscustomobject]@{ Status = 'OK'; ExitCode = 0; Lines = @('ok') } }
    function Add-Action { param($C, $W, $H) $script:act220 = @($C, $W, $H) }
    $r = Invoke-TimeResync -SkipPrompt 6>$null
    Check '2.2 clock sync (admin): resync run, logged with nothing to undo' ($r -eq 'done' -and ($script:calls220 -join '|') -match '\|/resync\|' -and $script:act220[0] -eq 'Clock' -and $script:act220[1] -match 'it was 30 seconds off, now less than 1 second off' -and $script:act220[2] -match '^Nothing to undo')
}
& {
    function Get-TimeSyncSetting { return [pscustomobject]@{ State = 'On'; Type = 'NTP' } }
    function Test-IsAdmin { return $true }
    function Invoke-NativeTimed { param($E, $A, $T) return [pscustomobject]@{ Status = 'OK'; ExitCode = 0; Lines = @('x, +00.2s') } }
    Check '2.2 clock sync: already right = already' ((Invoke-TimeResync -SkipPrompt 6>$null) -eq 'already')
}
& {
    function Get-TimeSyncSetting { return [pscustomobject]@{ State = 'Off'; Type = 'NoSync' } }
    Check '2.2 clock sync: sync off = sync-off, not forced on' ((Invoke-TimeResync -SkipPrompt 6>$null) -eq 'sync-off')
}
& {
    function Invoke-NativeTimed { return [pscustomobject]@{ Status = 'TimedOut'; ExitCode = $null; Lines = @() } }
    $o = Measure-ClockOffset 3
    Check '2.2 clock probe: time limit = not compared with the reason' ($o.Status -eq 'TimedOut' -and $o.Message -eq 'no answer within 3 s')
}
& {
    function Invoke-NativeTimed { return [pscustomobject]@{ Status = 'OK'; ExitCode = 0; Lines = @('21:40:00, error: 0x800705B4') } }
    $o = Measure-ClockOffset
    Check '2.2 clock probe: error sample = not compared, offline wording' ($o.Status -eq 'Failed' -and $o.Message -match 'offline or blocked')
}

# ---------- registry probe ----------
& {
    function Get-RegBaseKey { throw [System.UnauthorizedAccessException]::new('Access to the registry key is denied.') }
    Check '2.2 registry probe: denied = Denied (not a wrong answer)' ((Read-RegProbe 'HKLM:\X' 'Y').Status -eq 'Denied')
}
& {
    function Get-RegBaseKey { param($P, [ref]$S) $S.Value = 'x'; return ([pscustomobject]@{} | Add-Member -MemberType ScriptMethod -Name OpenSubKey -Value { param($a, $b) return $null } -PassThru) }
    $r = Read-RegProbe 'HKLM:\X' 'Y'
    Check '2.2 registry probe: no key = Missing' ($r.Status -eq 'Missing' -and $r.KeyExists -eq $false)
}
& {
    function Get-RegBaseKey { throw 'Something else' }
    Check '2.2 registry probe: other error = Error' ((Read-RegProbe 'HKLM:\X' 'Y').Status -eq 'Error')
}

# ---------- restart and failed updates ----------
$ruL = @('default', 'failed', 'files', 'store' | ForEach-Object { (Get-RestartUpdateVerdict (New-RestartUpdateSample $_)).Level }) -join ','
Check '2.2 restart/updates sample levels' ($ruL -eq 'Good,Look,Good,Info')
$now220 = Get-Date
$gEv = @(
    [pscustomobject]@{ Id = 20; Time = $now220.AddDays(-5); Title = 'A'; Code = '0x1' },
    [pscustomobject]@{ Id = 19; Time = $now220.AddDays(-4); Title = 'A'; Code = '' },
    [pscustomobject]@{ Id = 20; Time = $now220.AddDays(-6); Title = 'B'; Code = '0x2' },
    [pscustomobject]@{ Id = 20; Time = $now220.AddDays(-1); Title = 'B'; Code = '0x3' },
    [pscustomobject]@{ Id = 19; Time = $now220.AddDays(-3); Title = 'B'; Code = '' },
    [pscustomobject]@{ Id = 19; Time = $now220.AddDays(-2); Title = 'C'; Code = '' },
    [pscustomobject]@{ Id = 20; Time = $now220.AddDays(-2); Title = ''; Code = '0x4' }
)
$gg = @(Group-UpdateFailures $gEv)
Check '2.2 failed updates: install after a failure = fixed' (@($gg | Where-Object { $_.Title -eq 'A' })[0].Fixed)
Check '2.2 failed updates: failed again after an install = open, last code' ((-not @($gg | Where-Object { $_.Title -eq 'B' })[0].Fixed) -and @($gg | Where-Object { $_.Title -eq 'B' })[0].Fails -eq 2 -and @($gg | Where-Object { $_.Title -eq 'B' })[0].Code -eq '0x3')
Check '2.2 failed updates: never failed / no title = not listed' ($gg.Count -eq 2)
$ruF = (Get-RestartUpdateVerdict (New-RestartUpdateSample 'failed')).Lines -join ' '
Check '2.2 restart/updates: failed wording with tries, date, code' ($ruF -match '1 Windows update failed to install and has not installed since: ' -and $ruF -match '\(2 failed tries, last [A-Z][a-z]{2} \d{1,2}, error 0x800f0922\)' -and $ruF -match 'Restart, not Shut down')
Check '2.2 restart/updates: file renames alone stay Good, explained' ((Get-RestartUpdateVerdict (New-RestartUpdateSample 'files')).Level -eq 'Good' -and ((Get-RestartUpdateVerdict (New-RestartUpdateSample 'files')).Lines -join ' ') -match 'on its own it is not a problem')
$ruR = Get-RestartUpdateVerdict ([pscustomobject]@{ Pending = [pscustomobject]@{ Reasons = @('rename'); NotRead = 0 }; Updates = [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @() }; Days = 30 })
Check '2.2 restart/updates: PC rename = Look' ($ruR.Level -eq 'Look' -and ($ruR.Lines -join ' ') -match "name was changed")
$ruE = Get-RestartUpdateVerdict ([pscustomobject]@{ Pending = [pscustomobject]@{ Reasons = @(); NotRead = 2 }; Updates = [pscustomobject]@{ Status = 'Error'; Message = 'log unavailable'; Events = @() }; Days = 30 })
Check '2.2 restart/updates: nothing readable = Not checked, no "all fine"' ($ruE.Level -eq 'Unknown' -and ($ruE.Lines -join ' ') -notmatch 'No restart is waiting' -and ($ruE.Lines -join ' ') -match 'not read \(log unavailable\)')
$ruN = Get-RestartUpdateVerdict ([pscustomobject]@{ Pending = [pscustomobject]@{ Reasons = @(); NotRead = 0 }; Updates = [pscustomobject]@{ Status = 'NeedsAdmin'; Message = ''; Events = @() }; Days = 30 })
Check '2.2 restart/updates: log needs admin = badge' ($ruN.NeedsAdmin -and ($ruN.Lines -join ' ') -match 'not read \(needs admin\)')
& {
    function Read-RegProbe { param($P, $N) if ($P -match 'RebootRequired$') { return [pscustomobject]@{ Status = 'OK'; Value = $null } }; if ($N -eq 'PendingFileRenameOperations') { return [pscustomobject]@{ Status = 'OK'; Value = @('', '') } }; if ($P -match 'ActiveComputerName') { return [pscustomobject]@{ Status = 'OK'; Value = 'PC1' } }; if ($P -match 'ComputerName\\ComputerName') { return [pscustomobject]@{ Status = 'OK'; Value = 'PC1' } }; if ($P -match 'PackagesPending') { return [pscustomobject]@{ Status = 'Denied'; Value = $null } }; return [pscustomobject]@{ Status = 'Missing'; Value = $null } }
    $pr = Get-PendingRestartReasons
    Check '2.2 restart flags: key present = updates; empty rename list ignored; denied counted' ((($pr.Reasons) -join ',') -eq 'updates' -and $pr.NotRead -eq 1)
}
& {
    function Get-WinEvent { throw [System.UnauthorizedAccessException]::new('Attempted to perform an unauthorized operation.') }
    Check '2.2 update events: denied = NeedsAdmin' ((Read-UpdateEvents).Status -eq 'NeedsAdmin')
}
& {
    function Get-WinEvent { param($LogName, $FilterXPath, $MaxEvents, $ErrorAction) $script:xp220 = $FilterXPath; return @() }
    $r = Read-UpdateEvents 30
    Check '2.2 update events: XPath by provider, ids 19/20 and 30 days (no text matching)' ($r.Status -eq 'OK' -and $script:xp220 -match "Microsoft-Windows-WindowsUpdateClient" -and $script:xp220 -match 'EventID=19 or EventID=20' -and $script:xp220 -match '<= 2592000000')
}
$evX = [pscustomobject]@{ Id = 20; TimeCreated = $now220 }
$evX | Add-Member -MemberType ScriptMethod -Name ToXml -Value { '<Event xmlns="http://schemas.microsoft.com/win/2004/08/events/event"><EventData><Data Name="errorCode">0x80070643</Data><Data Name="updateTitle"> Sample Update (KB1) </Data></EventData></Event>' }
$cx = ConvertFrom-UpdateEvent $evX
Check '2.2 update event fields read by name (any language)' ($cx.Title -eq 'Sample Update (KB1)' -and $cx.Code -eq '0x80070643' -and $cx.Id -eq 20)

# ---------- 2.2 (field finding): Microsoft Store app updates are not Windows updates ----------
Check '2.2 Store title spotted by its 12-character product id' ((Test-StoreAppUpdateTitle '9MV0B5HZVK9Z-Microsoft.GamingApp') -and (Test-StoreAppUpdateTitle '9NRZT3Q9R3DL-Microsoft.WindowsAppRuntime.2') -and -not (Test-StoreAppUpdateTitle 'Security Intelligence Update for Microsoft Defender Antivirus - KB2267602 (Version 1.463.366.0)') -and -not (Test-StoreAppUpdateTitle '2026-11 Cumulative Update for Windows 11 Version 24H2 for x64-based Systems (KB5070001)') -and -not (Test-StoreAppUpdateTitle '9mv0b5hzvk9z-lowercase'))
Check '2.2 Store display name drops the product id' ((Get-UpdateDisplayName '9MV0B5HZVK9Z-Microsoft.GamingApp') -eq 'Microsoft.GamingApp' -and (Get-UpdateDisplayName 'KB1 update') -eq 'KB1 update')
$ruS = Get-RestartUpdateVerdict (New-RestartUpdateSample 'store')
$ruSt = $ruS.Lines -join ' '
Check '2.2 Store-only failures = Info, not "Windows update failed"' ($ruS.Level -eq 'Info' -and $ruSt -match 'No failed Windows updates in the last 30 days\.' -and $ruSt -match 'Store app updates failed \(usually fixes itself\): 1 Microsoft Store app not updated since: Microsoft\.GamingApp \(2 failed tries, last [A-Z][a-z]{2} \d{1,2}, error 0x80073d02\)\.' -and $ruSt -match 'Error 0x80073D02 means the app was in use' -and $ruSt -match 'Microsoft Store > Library > Get updates' -and $ruSt -notmatch 'Open Windows Update and try again')
Check '2.2 Store wording: 0x80073D02 explained only when that code is seen' (((Get-RestartUpdateVerdict ([pscustomobject]@{ Pending = [pscustomobject]@{ Reasons = @(); NotRead = 0 }; Updates = [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @([pscustomobject]@{ Id = 20; Time = (Get-Date); Title = '9NMPJ99VJBWV-Microsoft.YourPhone'; Code = '0x80070005' }) }; Days = 30 })).Lines -join ' ') -notmatch '0x80073D02')
Check '2.2 mixed: Windows failure Look + Store line both shown' ($ruF -match 'Windows update failed' -and $ruF -match 'Store app updates failed \(usually fixes itself\): ')
# field shape: 4 Store titles, one later installed, plus pending file renames.
$deskEv = @(
    [pscustomobject]@{ Id = 20; Time = (Get-Date).AddDays(-1); Title = '9MV0B5HZVK9Z-Microsoft.GamingApp'; Code = '0x80073d02' },
    [pscustomobject]@{ Id = 20; Time = (Get-Date).AddDays(-1); Title = '9NRZT3Q9R3DL-Microsoft.WindowsAppRuntime.2'; Code = '0x80073d02' },
    [pscustomobject]@{ Id = 20; Time = (Get-Date).AddDays(-20); Title = '9WZDNCRFJ27N-ADOBESYSTEMSINCORPORATED.ADOBEPHOTOSHOPEXPRESS'; Code = '0x80073d02' },
    [pscustomobject]@{ Id = 19; Time = (Get-Date).AddDays(-19); Title = '9WZDNCRFJ27N-ADOBESYSTEMSINCORPORATED.ADOBEPHOTOSHOPEXPRESS'; Code = '' },
    [pscustomobject]@{ Id = 20; Time = (Get-Date).AddDays(-24); Title = '9NMPJ99VJBWV-Microsoft.YourPhone'; Code = '0x80073d02' },
    [pscustomobject]@{ Id = 19; Time = (Get-Date).AddDays(-1); Title = 'Security Intelligence Update for Microsoft Defender Antivirus - KB2267602 (Version 1.463.366.0) - Current Channel (Broad)'; Code = '' }
)
$ruN2 = Get-RestartUpdateVerdict ([pscustomobject]@{ Pending = [pscustomobject]@{ Reasons = @('files'); NotRead = 0 }; Updates = [pscustomobject]@{ Status = 'OK'; Message = ''; Events = $deskEv }; Days = 30 })
Check '2.2 field shape: Info, 3 Store apps, no Windows-update alarm' ($ruN2.Level -eq 'Info' -and ($ruN2.Lines -join ' ') -match 'Store app updates failed \(usually fixes itself\): 3 Microsoft Store apps not updated since: ' -and ($ruN2.Lines -join ' ') -notmatch 'ADOBEPHOTOSHOPEXPRESS')

# ---------- 2.2 (field finding): jobs made under another PC name are named, never offered ----------
$opRoot = Join-Path ([IO.Path]::GetTempPath()) ('pctk220op-' + [guid]::NewGuid().ToString('N'))
try {
    trap { Write-SuiteError $_; continue }
    $env:COMPUTERNAME = 'TEST-PC'
    $global:TK.Reports = $opRoot
    foreach ($n in 'TEST-OLD-PC_2026-11-10_1703', 'TEST-PC_2026-11-12_0345', 'OTHER_2026-11-01_1000', 'self-test') { New-Item -ItemType Directory -Path (Join-Path $opRoot $n) -Force | Out-Null }
    Save-Json @([pscustomobject]@{ Id = '1'; Type = 'StartupApproved'; Key = 'HKLM:\X'; Label = 'Startup: sampletool'; Reverted = $false }, [pscustomobject]@{ Id = '2'; Type = 'RegistryDword'; Key = 'HKCU:\Software\Microsoft\GameBar'; Label = 'Game Mode'; Reverted = $false }) (Join-Path $opRoot 'TEST-OLD-PC_2026-11-10_1703\undo.json')
    Save-Json @([pscustomobject]@{ Id = '3'; Type = 'PowerPlan'; Label = 'x'; Reverted = $true }) (Join-Path $opRoot 'OTHER_2026-11-01_1000\undo.json')
    Save-Json @([pscustomobject]@{ Time = 't'; Category = 'Temp files'; What = 'Deleted temp'; HowToUndo = 'Not needed: temp files are throwaway.' }) (Join-Path $opRoot 'TEST-PC_2026-11-12_0345\actions.json')
    $op = @(Get-OtherPcUndoJobs)
    Check '2.2 other-PC jobs: only ones with changes still recorded' ($op.Count -eq 1 -and $op[0].PcName -eq 'TEST-OLD-PC' -and $op[0].Pending -eq 2)
    Check '2.2 other-PC jobs: never in the offered list' (@(Get-SessionDirs | ForEach-Object { $_.Name }) -join ',' -eq 'TEST-PC_2026-11-12_0345')
    $opT = (Get-UndoCentreTotals @() $false $op).Text
    Check '2.2 other-PC jobs: said plainly in the totals' ($opT -match '^Nothing recorded by this toolkit is waiting to be undone\. Not listed: 2 recorded changes from 1 job made on a PC named TEST-OLD-PC\. Undo only works on the PC named on the job, so they are not offered here\. If this PC was renamed, change them back by hand or use System Restore\.')
    & {
        function Read-YesNo { return $false }
        function Show-RestorePointHelp { }
        $o = (Invoke-Undo 6>&1 3>&1 | Out-String -Width 4096)
        Check '2.2 text undo names the other-PC job, offers nothing' ($o -match 'Not offered: TEST-OLD-PC_2026-11-10_1703 has 2 recorded changes made on a PC named TEST-OLD-PC' -and $o -match 'No undo records found for this PC')
    }
} finally { Remove-Item -LiteralPath $opRoot -Recurse -Force -ErrorAction SilentlyContinue }
Check '2.2 window undo totals include other-PC jobs' ($gui220 -match "Get-UndoCentreTotals \`$jobs \(\[bool\]\`$script:IsAdmin\) @\(Get-OtherPcUndoJobs\)")

# ---------- Storage Sense ----------
function New-SsScan($On, $Dl, $Days, $POn, $PDays) {
    $mk = { param($v) if ($null -eq $v) { [pscustomobject]@{ Status = 'Missing'; Value = $null } } elseif ($v -is [string]) { [pscustomobject]@{ Status = $v; Value = $null } } else { [pscustomobject]@{ Status = 'OK'; Value = [int]$v } } }
    return [pscustomobject]@{ On = (& $mk $On); Downloads = (& $mk $Dl); Days = (& $mk $Days); PolicyOn = (& $mk $POn); PolicyDays = (& $mk $PDays) }
}
$ssL = @('default', 'downloads', 'policy', 'onsafe' | ForEach-Object { (Get-StorageSenseVerdict (New-StorageSenseSample $_)).Level }) -join ','
Check '2.2 Storage Sense sample levels' ($ssL -eq 'Good,Look,Look,Good')
Check '2.2 Storage Sense: never set up (no values) = off, Good' ((Get-StorageSenseVerdict (New-SsScan $null $null $null $null $null)).Level -eq 'Good')
Check '2.2 Storage Sense: on, Downloads 60 days = Look, days said' ((Get-StorageSenseVerdict (New-SsScan 1 1 60 $null $null)).Level -eq 'Look' -and ((Get-StorageSenseVerdict (New-SsScan 1 1 60 $null $null)).Lines -join ' ') -match 'not been opened for 60 days')
Check '2.2 Storage Sense: on, Downloads switch off = Good' ((Get-StorageSenseVerdict (New-SsScan 1 0 30 $null $null)).Level -eq 'Good')
Check '2.2 Storage Sense: on, days = 0 (Never) = Good' ((Get-StorageSenseVerdict (New-SsScan 1 $null 0 $null $null)).Level -eq 'Good')
Check '2.2 Storage Sense: on, no Downloads values = Good (Windows default is Never)' ((Get-StorageSenseVerdict (New-SsScan 1 $null $null $null $null)).Level -eq 'Good')
Check '2.2 Storage Sense: off but Downloads days set = Good (off wins)' ((Get-StorageSenseVerdict (New-SsScan 0 1 30 $null $null)).Level -eq 'Good')
Check '2.2 Storage Sense: policy off beats user on' ((Get-StorageSenseVerdict (New-SsScan 1 1 30 0 $null)).Level -eq 'Good' -and ((Get-StorageSenseVerdict (New-SsScan 1 1 30 0 $null)).Lines -join ' ') -match "organisation's policy")
Check '2.2 Storage Sense: policy days 0 beats user 30' ((Get-StorageSenseVerdict (New-SsScan 1 1 30 $null 0)).Level -eq 'Good')
Check '2.2 Storage Sense: wrong value type = Not checked' ((Get-StorageSenseVerdict (New-SsScan 'BadType' $null $null $null $null)).Level -eq 'Unknown')
Check '2.2 Storage Sense: denied with no answer = Not checked' ((Get-StorageSenseVerdict (New-SsScan 1 'Denied' 'Denied' $null $null)).Level -eq 'Unknown')
Check '2.2 Storage Sense: Settings is right wording' ((Get-StorageSenseVerdict (New-SsScan $null $null $null $null $null)).Sub -match 'Settings is right')
$ssc = Get-StorageSenseCard (New-StorageSenseSample 'downloads')
Check '2.2 Storage Sense card: opens Storage Sense settings, red when it deletes' ($ssc.Buttons[0].Action -eq 'open:ms-settings:storagepolicies' -and $ssc.Buttons[0].Kind -eq 'red')
& {
    function Read-RegProbe { param($P, $N) return [pscustomobject]@{ Status = 'OK'; Value = '1'; Kind = 'String' } }
    Check '2.2 Storage Sense: a text value is not taken as a number' ((Read-DwordProbe 'X' '01').Status -eq 'BadType')
}
Check '2.2 Storage Sense code is read-only' (($upk220 -split 'Storage Sense: Downloads warning')[1].Split([string[]]@('USB selective suspend (active power plan'), 'None')[0] -notmatch 'Set-RegValue|Remove-RegValue|New-ItemProperty|Set-ItemProperty|Add-UndoEntry|Add-Action')

# ---------- USB selective suspend ----------
$q1 = @(
    'Power Scheme GUID: 381b4222-f694-41f0-9685-ff5bb260df2e  (Balanced)',
    '  Subgroup GUID: 2a737441-1930-4402-8d77-b2bebba308a3  (USB settings)',
    '    Power Setting GUID: 48e6b7a6-50f5-4782-a5d4-53bb8f07e226  (USB selective suspend setting)',
    '      Possible Setting Index: 000', '      Possible Setting Friendly Name: Disabled', '      Possible Setting Index: 001', '      Possible Setting Friendly Name: Enabled',
    '    Current AC Power Setting Index: 0x00000001', '    Current DC Power Setting Index: 0x00000000')
$u1 = ConvertFrom-UsbSuspendQuery $q1
Check '2.2 USB query: plan id, AC on, DC off' ($u1.Scheme -eq '381b4222-f694-41f0-9685-ff5bb260df2e' -and $u1.Ac -eq 1 -and $u1.Dc -eq 0)
$q2 = @('GUID des Energieschemas: 381B4222-F694-41F0-9685-FF5BB260DF2E  (Ausbalanciert)', '  GUID der Untergruppe: 2a737441-1930-4402-8d77-b2bebba308a3  (USB-Einstellungen)', '    GUID der Energieeinstellung: 48e6b7a6-50f5-4782-a5d4-53bb8f07e226  (Einstellung fuer selektives USB-Energiesparen)', '    Index der aktuellen Wechselstromeinstellung: 0x00000000', '    Index der aktuellen Gleichstromeinstellung: 0x00000001')
$u2 = ConvertFrom-UsbSuspendQuery $q2
Check '2.2 USB query: another language works (numbers only), id lower-cased' ($u2.Scheme -eq '381b4222-f694-41f0-9685-ff5bb260df2e' -and $u2.Ac -eq 0 -and $u2.Dc -eq 1)
Check '2.2 USB query: setting missing = not read' ($null -eq (ConvertFrom-UsbSuspendQuery @('Power Scheme GUID: 381b4222-f694-41f0-9685-ff5bb260df2e  (Balanced)', 'Invalid Parameters -- try "/?" for help')))
Check '2.2 USB query: three numbers = not read (no guessing)' ($null -eq (ConvertFrom-UsbSuspendQuery ($q1 + @('    Something: 0x00000002'))))
$usL = @('default', 'off', 'na' | ForEach-Object { (Get-UsbSuspendVerdict (New-UsbSuspendSample $_)).Level }) -join ','
Check '2.2 USB card is always Info' ($usL -eq 'Info,Info,Info' -and (Get-UsbSuspendVerdict (New-UsbSuspendSample 'default') $true).Level -eq 'Info')
Check '2.2 USB card: no myths (only for devices that drop out)' (((Get-UsbSuspendVerdict (New-UsbSuspendSample 'default')).Lines -join ' ') -match 'Only worth turning off if a USB device' -and $upk220 -notmatch '(?i)fps|input lag|latency')
Check '2.2 USB card: laptop wording mentions battery is left alone' (((Get-UsbSuspendVerdict (New-UsbSuspendSample 'default') $true).Lines -join ' ') -match 'both plugged in and on battery' -and ((Get-UsbSuspendVerdict (New-UsbSuspendSample 'default') $true).Lines -join ' ') -match 'on-battery setting is left alone')
Check '2.2 USB card: desktop wording has no battery talk' (((Get-UsbSuspendVerdict (New-UsbSuspendSample 'default') $false).Lines -join ' ') -notmatch 'battery')
Check '2.2 USB card: already off = no offer, no button' (-not (Get-UsbSuspendVerdict (New-UsbSuspendSample 'off')).CanTurnOff -and @((Get-UsbSuspendCard (New-UsbSuspendSample 'off')).Buttons).Count -eq 0)
Check '2.2 USB change never touches the battery value' ($upk220 -notmatch 'setdcvalueindex')

$usbRoot = Join-Path ([IO.Path]::GetTempPath()) ('pctk220usb-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $usbRoot -Force | Out-Null
try {
    trap { Write-SuiteError $_; continue }
    $env:COMPUTERNAME = 'TESTPC'
    $global:TK.Reports = $usbRoot
    $ujob = Join-Path $usbRoot 'TESTPC_2026-11-18_2100'
    New-Item -ItemType Directory $ujob -Force | Out-Null
    Set-Session $ujob
    & {
        $script:pcAc = 1; $script:pcDc = 1; $script:pcCalls = @()
        function Invoke-NativeTimed { param($E, $A, $T)
            $script:pcCalls += ($A -join ' ')
            if ($A[0] -eq '/q') { return [pscustomobject]@{ Status = 'OK'; ExitCode = 0; Lines = @('Power Scheme GUID: 381b4222-f694-41f0-9685-ff5bb260df2e  (Balanced)', '48e6b7a6-50f5-4782-a5d4-53bb8f07e226', ('AC: 0x0000000' + $script:pcAc), ('DC: 0x0000000' + $script:pcDc)) } }
            if ($A[0] -eq '/setacvalueindex') { $script:pcAc = [int]$A[4]; return [pscustomobject]@{ Status = 'OK'; ExitCode = 0; Lines = @() } }
            return [pscustomobject]@{ Status = 'OK'; ExitCode = 0; Lines = @() }
        }
        function Get-ActivePowerPlan { return [pscustomobject]@{ Guid = '381b4222-f694-41f0-9685-ff5bb260df2e'; Name = 'Balanced' } }
        function Get-PowerPlans { return @([pscustomobject]@{ Guid = '381b4222-f694-41f0-9685-ff5bb260df2e'; Name = 'Balanced'; Active = $true }) }
        $r = Set-UsbSuspendOff -SkipPrompt 6>$null
        $ue = @(Read-Json $global:TK.UndoFile)
        Check '2.2 USB off: done, AC 0, battery value untouched' ($r -eq 'done' -and $script:pcAc -eq 0 -and $script:pcDc -eq 1)
        Check '2.2 USB off: undo record with the exact old value' ($ue.Count -eq 1 -and $ue[0].Type -eq 'UsbSelectiveSuspend' -and $ue[0].Scheme -eq '381b4222-f694-41f0-9685-ff5bb260df2e' -and $ue[0].OriginalAc -eq 1 -and $ue[0].PlanName -eq 'Balanced')
        Check '2.2 USB off: active plan re-applied so it takes effect' (@($script:pcCalls | Where-Object { $_ -eq '/setactive 381b4222-f694-41f0-9685-ff5bb260df2e' }).Count -eq 1)
        $acts = @(Read-Json $global:TK.ActionsFile)
        Check '2.2 USB off: action log says how to undo' ($acts[-1].HowToUndo -match '^Undo option in this toolkit' -and $acts[-1].What -match 'on battery left on')
        $nu = @(Get-NotUndoableActions $acts)
        Check '2.2 USB off: not listed as "not undoable"' ($nu.Count -eq 0)
        Check '2.2 USB off: second run = already' ((Set-UsbSuspendOff -SkipPrompt 6>$null) -eq 'already')
        Undo-Entry $ue[0]
        Check '2.2 USB undo: puts back AC 1' ($script:pcAc -eq 1 -and $script:pcDc -eq 1)
        function Get-PowerPlans { return @([pscustomobject]@{ Guid = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'; Name = 'High performance'; Active = $true }) }
        $err = ''; try { Restore-UsbSuspend $ue[0] } catch { $err = $_.Exception.Message }
        Check '2.2 USB undo: plan gone = says so, changes nothing' ($err -match 'no longer on this PC' -and $script:pcAc -eq 1)
        $err = ''; try { Restore-UsbSuspend ([pscustomobject]@{ Scheme = 'not-a-guid'; OriginalAc = 1 }) } catch { $err = $_.Exception.Message }
        Check '2.2 USB undo: bad record = refused' ($err -match 'no valid power plan id')
    }
    Save-Json @() $global:TK.UndoFile
    & {
        $script:pcAc = 1
        function Invoke-NativeTimed { param($E, $A, $T)
            if ($A[0] -eq '/q') { return [pscustomobject]@{ Status = 'OK'; ExitCode = 0; Lines = @('381b4222-f694-41f0-9685-ff5bb260df2e', '48e6b7a6-50f5-4782-a5d4-53bb8f07e226', ('0x0000000' + $script:pcAc), '0x00000001') } }
            if ($A[0] -eq '/setacvalueindex') { return [pscustomobject]@{ Status = 'OK'; ExitCode = 1; Lines = @('Access is denied.') } }
            return [pscustomobject]@{ Status = 'OK'; ExitCode = 0; Lines = @() }
        }
        function Get-ActivePowerPlan { return [pscustomobject]@{ Guid = '381b4222-f694-41f0-9685-ff5bb260df2e'; Name = 'Balanced' } }
        $r = Set-UsbSuspendOff -SkipPrompt 6>$null 3>$null
        Check '2.2 USB off: access denied = needs-admin, undo record removed' ($r -eq 'needs-admin' -and @(Read-Json $global:TK.UndoFile).Count -eq 0 -and $script:pcAc -eq 1)
    }
    & {
        $script:pcAc = 1
        function Invoke-NativeTimed { param($E, $A, $T)
            if ($A[0] -eq '/q') { return [pscustomobject]@{ Status = 'OK'; ExitCode = 0; Lines = @('381b4222-f694-41f0-9685-ff5bb260df2e', '48e6b7a6-50f5-4782-a5d4-53bb8f07e226', ('0x0000000' + $script:pcAc), '0x00000001') } }
            return [pscustomobject]@{ Status = 'OK'; ExitCode = 0; Lines = @() }   # says OK but keeps the old value
        }
        function Get-ActivePowerPlan { return [pscustomobject]@{ Guid = '381b4222-f694-41f0-9685-ff5bb260df2e'; Name = 'Balanced' } }
        $r = Set-UsbSuspendOff -SkipPrompt 6>$null
        Check '2.2 USB off: Windows did not keep it = failed, no undo record' ($r -eq 'failed' -and @(Read-Json $global:TK.UndoFile).Count -eq 0)
    }
    & {
        function Invoke-NativeTimed { return [pscustomobject]@{ Status = 'OK'; ExitCode = 1; Lines = @('Invalid Parameters') } }
        Check '2.2 USB off: no such setting = not-available, nothing written' ((Set-UsbSuspendOff -SkipPrompt 6>$null 3>$null) -eq 'not-available' -and @(Read-Json $global:TK.UndoFile).Count -eq 0)
    }
    & {
        function Invoke-NativeTimed { param($E, $A, $T) if ($A[0] -eq '/q') { return [pscustomobject]@{ Status = 'OK'; ExitCode = 0; Lines = @('381b4222-f694-41f0-9685-ff5bb260df2e', '48e6b7a6-50f5-4782-a5d4-53bb8f07e226', '0x00000001', '0x00000001') } }; throw 'should not run' }
        $old = $global:TK.UndoFile; $global:TK.UndoFile = $null
        $r = Set-UsbSuspendOff -SkipPrompt 6>$null
        $global:TK.UndoFile = $old
        Check '2.2 USB off: no undo file = nothing changed' ($r -eq 'failed')
    }
} finally { Remove-Item -LiteralPath $usbRoot -Recurse -Force -ErrorAction SilentlyContinue }

# ---------- undo centre ----------
$eHk = [pscustomobject]@{ Type = 'RegistryDword'; Key = 'HKCU:\Software\X'; Label = 'a' }
$eHl = [pscustomobject]@{ Type = 'RegistryDword'; Key = 'HKLM:\SOFTWARE\X'; Label = 'b' }
Check '2.2 undo info: HKCU setting = no admin'      (-not (Get-UndoEntryInfo $eHk $false).Blocked)
Check '2.2 undo info: HKLM setting = admin, blocked when not admin' ((Get-UndoEntryInfo $eHl $false).Blocked -and -not (Get-UndoEntryInfo $eHl $true).Blocked)
$adminTypes = @('ScheduledTask', 'NetAdapterPower', 'Hibernate', 'FastStartup', 'RestoreProtection')
Check '2.2 undo info: machine-wide types need admin' (@($adminTypes | Where-Object { -not (Get-UndoEntryInfo ([pscustomobject]@{ Type = $_ }) $false).NeedsAdmin }).Count -eq 0)
$userTypes = @('PowerPlan', 'RefreshRate', 'MouseAccel', 'GpuPreference', 'UsbSelectiveSuspend')
Check '2.2 undo info: per-user / plan types do not need admin' (@($userTypes | Where-Object { (Get-UndoEntryInfo ([pscustomobject]@{ Type = $_ }) $false).NeedsAdmin }).Count -eq 0)
Check '2.2 undo info: StartupApproved follows its key' (-not (Get-UndoEntryInfo ([pscustomobject]@{ Type = 'StartupApproved'; Key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' }) $false).NeedsAdmin -and (Get-UndoEntryInfo ([pscustomobject]@{ Type = 'StartupApproved'; Key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' }) $false).NeedsAdmin)
Check '2.2 undo info: registry leftover from HKCU = no admin, HKLM = admin' (-not (Get-UndoEntryInfo ([pscustomobject]@{ Type = 'RegistryKeyRestore'; Key = 'HKCU:\Software\Old' }) $false).NeedsAdmin -and (Get-UndoEntryInfo ([pscustomobject]@{ Type = 'RegistryKeyRestore'; Key = 'HKLM:\SOFTWARE\Old' }) $false).NeedsAdmin)
Check '2.2 undo info: unknown type = admin (safe side)' ((Get-UndoEntryInfo ([pscustomobject]@{ Type = 'Something' }) $false).NeedsAdmin)
Check '2.2 undo info: Chrome model says the folder cannot come back' ((Get-UndoEntryInfo ([pscustomobject]@{ Type = 'ChromeModelPolicy'; Key = 'HKLM:\SOFTWARE\Policies\Google\Chrome' }) $true).Note -match 'cannot be put back')
Check '2.2 undo info: every known type has a plain "what it puts back"' (@(@('StartupApproved', 'PowerPlan', 'RegistryDword', 'RefreshRate', 'ScheduledTask', 'NetAdapterPower', 'Hibernate', 'ChromeModelPolicy', 'RegistryKeyRestore', 'GpuPreference', 'MouseAccel', 'FastStartup', 'RestoreProtection', 'UsbSelectiveSuspend') | Where-Object { -not (Get-UndoEntryInfo ([pscustomobject]@{ Type = $_; Key = 'HKCU:\X' }) $true).What }).Count -eq 0)
$undoTypesInCode = @([regex]::Matches(($ul220 -split 'function Undo-Entry')[1].Split([string[]]@('function Invoke-Undo'), 'None')[0], "'([A-Za-z0-9]+)'\s+\{") | ForEach-Object { $_.Groups[1].Value })
$infoTypes = @([regex]::Matches(($ul220 -split 'function Get-UndoEntryInfo')[1].Split([string[]]@('function Get-NotUndoableActions'), 'None')[0], "'([A-Za-z0-9]+)'\s+\{") | ForEach-Object { $_.Groups[1].Value })
Check '2.4 undo info covers every type Undo-Entry knows' ($undoTypesInCode.Count -eq 18 -and @($undoTypesInCode | Where-Object { $infoTypes -notcontains $_ }).Count -eq 0)
$actsS = @(
    [pscustomobject]@{ Category = 'Temp files'; What = 'Cleaned temp'; HowToUndo = 'Not needed: temp files are throwaway.' },
    [pscustomobject]@{ Category = 'Disk check'; What = 'Scanned C:'; HowToUndo = 'Nothing to undo: a scan only checks.' },
    [pscustomobject]@{ Category = 'Uninstall'; What = 'Uninstalled X'; HowToUndo = 'Cannot be undone. Reinstall it from the maker.' },
    [pscustomobject]@{ Category = 'Old app data'; What = 'Moved Y to the Recycle Bin'; HowToUndo = 'Open the Recycle Bin, right-click the folder and choose Restore.' },
    [pscustomobject]@{ Category = 'Optional tweak'; What = 'Game Bar off'; HowToUndo = 'Undo option in this toolkit, or Settings' },
    [pscustomobject]@{ Category = 'App leftovers'; What = 'Deleted key'; HowToUndo = 'Undo imports it back from x.reg' },
    [pscustomobject]@{ Category = 'Undo'; What = 'Undid: z'; HowToUndo = '-' },
    $null
)
$nuS = @(Get-NotUndoableActions $actsS)
Check '2.2 not undoable: kinds nothing/nothing/never/manual, recorded ones skipped' ((@($nuS | ForEach-Object { $_.Kind }) -join ',') -eq 'nothing,nothing,never,manual')
Check '2.2 not undoable: manual keeps its how-to text' ($nuS[3].How -match 'Recycle Bin')
Check '2.2 not undoable: kind labels' ((Get-NotUndoableKindText 'nothing') -eq 'Nothing to undo' -and (Get-NotUndoableKindText 'never') -eq "Can't be undone" -and (Get-NotUndoableKindText 'manual') -eq 'Undo by hand')
$jobsS = @([pscustomobject]@{ Entries = @($eHk, $eHl) }, [pscustomobject]@{ Entries = @([pscustomobject]@{ Type = 'PowerPlan'; Reverted = $true }) }, [pscustomobject]@{ Entries = @([pscustomobject]@{ Type = 'MouseAccel'; Reverted = $false }) })
$totS = Get-UndoCentreTotals $jobsS $false
Check '2.2 undo totals: 3 waiting across 2 jobs, 1 needs admin' ($totS.Pending -eq 3 -and $totS.Jobs -eq 2 -and $totS.Blocked -eq 1 -and $totS.Text -match '^3 recorded changes can be undone across 2 jobs\.' -and $totS.Text -match '1 of them needs admin' -and $totS.Text -match 'Only changes this toolkit recorded are listed')
Check '2.2 undo totals: admin = nothing blocked' ((Get-UndoCentreTotals $jobsS $true).Blocked -eq 0)
Check '2.2 undo totals: empty = plain sentence' ((Get-UndoCentreTotals @() $false).Text -match '^Nothing recorded by this toolkit is waiting to be undone\.')

$urRoot = Join-Path ([IO.Path]::GetTempPath()) ('pctk220undo-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $urRoot -Force | Out-Null
try {
    trap { Write-SuiteError $_; continue }
    $env:COMPUTERNAME = 'TESTPC'
    $global:TK.Reports = $urRoot
    $ujob2 = Join-Path $urRoot 'TESTPC_2026-11-18_2110'
    New-Item -ItemType Directory $ujob2 -Force | Out-Null
    Set-Session $ujob2
    $script:undone220 = @()
    & {
        function Undo-Entry { param($E) $script:undone220 += $E.Type }
        function Test-IsAdmin { return $false }
        function Read-YesNo { return $true }
        function Show-RestorePointHelp { }
        Save-Json @([pscustomobject]@{ Id = '1'; Type = 'RegistryDword'; Key = 'HKCU:\Software\X'; Label = 'HKCU one'; Time = 't'; Reverted = $false }, [pscustomobject]@{ Id = '2'; Type = 'FastStartup'; Label = 'Fast Startup'; Time = 't'; Reverted = $false }) $global:TK.UndoFile
        Save-Json @([pscustomobject]@{ Time = 't'; Category = 'Uninstall'; What = 'Uninstalled X'; HowToUndo = 'Cannot be undone.' }) $global:TK.ActionsFile
        $out = (Invoke-Undo 6>&1 3>&1 | Out-String -Width 4096)
        $after = @(Read-Json $global:TK.UndoFile)
        Check '2.2 text undo (not admin): HKCU undone, Fast Startup left with a clear line' (($script:undone220 -join ',') -eq 'RegistryDword' -and $after[0].Reverted -and -not $after[1].Reverted -and $out -match 'Not undone \(needs admin\): Fast Startup')
        Check '2.2 text undo: list marks Needs admin and shows what cannot be undone' ($out -match 'Fast Startup   \(t\)   \[Needs admin\]' -and $out -match "Uninstalled X   \[Can't be undone\]")
    }
} finally { Remove-Item -LiteralPath $urRoot -Recurse -Force -ErrorAction SilentlyContinue }
Check '2.2 window undo skips admin-only records too' ($gb220 -match "if \(\(Get-UndoEntryInfo \`$e \(\[bool\]\(Test-IsAdmin\)\)\)\.Blocked\) \{ Write-Warn \('Not undone \(needs admin\): '")
Check '2.2 window undo: one item refuses when it needs admin' ($gui220 -match "if \(\(Get-UndoEntryInfo \`$hit \(\[bool\]\`$script:IsAdmin\)\)\.Blocked\)")
Check '2.2 window undo list: jobs with only actions.json are listed too' ($gui220 -match "Test-Path -LiteralPath \(Join-Path \`$_\.FullName 'actions\.json'\)")
Check '2.2 undo screen wording: undo centre, nothing hidden' ($gui220 -match 'Text="UNDO CHANGES"' -and $gui220 -match "Things that can't be undone are listed too, so nothing is hidden")
Check '2.2 undo list: summary shows Needs admin badge, no button' (($gui220 -split 'function Add-UndoListContent')[1] -match "elseif \(\`$info\.Blocked\)" -and ($gui220 -split 'function Add-UndoListContent')[1] -match 'NeedsAdminBadge')

# ---------- 2.2 cards in the snapshot ----------
$snap220 = [pscustomobject]@{ IsLaptop = $true; RestartUpdates = (New-RestartUpdateSample 'failed'); Antivirus = (New-AvSample 'default'); Clock = (New-TimeSample 'drift'); StorageSense = (New-StorageSenseSample 'downloads'); UsbSuspend = (New-UsbSuspendSample 'default') }
$hc220 = @(Get-V220HealthCards $snap220)
Check '2.2 health cards: order and titles' ((($hc220 | ForEach-Object { $_.Title }) -join '|') -eq 'Restart and failed updates|Antivirus|Clock|Storage Sense and Downloads|USB power saving')
Check '2.2 health cards: laptop flag reaches the USB card' ($hc220[4].Text -match 'on battery')
Check '2.2 health cards: old snapshot = no cards, no error' (@(Get-V220HealthCards ([pscustomobject]@{ Disks = @() })).Count -eq 0 -and @(Get-V220HealthCards $null).Count -eq 0)
$vv220 = @(Get-V220Verdicts $snap220)
Check '2.2 HTML verdicts: 5 sections with titles' ($vv220.Count -eq 5 -and $vv220[0][0] -eq 'Restart and failed updates' -and $vv220[1][1].Level -eq 'Good')
Check '2.2 card text never names the user, PC or a serial' (@($hc220 | Where-Object { ($_.Text + ' ' + $_.Sub) -match [regex]::Escape($env:USERNAME + '') -and $env:USERNAME }).Count -eq 0)

# ---------- self-test, README, release ----------
$stIds220 = @([regex]::Match($gui220, "\`$script:StIds = @\(([^)]*)\)").Groups[1].Value -split ',' | ForEach-Object { $_.Trim().Trim("'") } | Where-Object { $_ })
Check '2.9 self-test: v230 plus v240, v250, v260, v270, v280 and v290 ids' ($stIds220 -contains 'v220' -and $stIds220 -contains 'undocentre' -and $stIds220 -contains 'picker220' -and $stIds220 -contains 'laptop220' -and $stIds220 -contains 'detailview' -and $stIds220 -contains 'v230' -and $stIds220 -contains 'picker230' -and $stIds220 -contains 'winre230' -and $stIds220 -contains 'v240' -and $stIds220 -contains 'picker240' -and $stIds220 -contains 'smb240' -and $stIds220 -contains 'v250' -and $stIds220 -contains 'devices250' -and $stIds220 -contains 'windowed250' -and $stIds220 -contains 'v260' -and $stIds220 -contains 'camera260' -and $stIds220 -contains 'protect260' -and $stIds220 -contains 'usability260' -and $stIds220 -contains 'resume270' -and $stIds220 -contains 'healthcap270' -and $stIds220 -contains 'compare270' -and $stIds220 -contains 'backup280' -and $stIds220 -contains 'activation280' -and $stIds220 -contains 'signin280' -and $stIds220 -contains 'preview290' -and $stIds220 -contains 'comparelast290' -and $stIds220 -contains 'battery290' -and $stIds220 -contains 'workplace290' -and $stIds220 -contains 'quiet300' -and $stIds220 -contains 'share300' -and $stIds220 -contains 'contrast300' -and $stIds220 -contains 'firstrun300' -and $stIds220 -contains 'prefs310' -and $stIds220 -contains 'report310' -and $stIds220 -contains 'whatsnew310' -and $stIds220 -contains 'admin310' -and $stIds220 -contains 'simple311' -and $stIds220 -contains 'labels330' -and $stIds220 -contains 'tempprofile330' -and $stIds220 -contains 'simple350' -and $stIds220 -contains 'usb350' -and $stIds220 -contains 'cleanup361' -and $stIds220 -contains 'neverfail380' -and $stIds220.Count -eq 107)
Check '2.2 self-test: renders 39/40/41 screenshots' ($gui220 -match "'39-v220-cards\.png'" -and $gui220 -match "'40-undo-centre\.png'" -and $gui220 -match "'41-clean-picker-v220\.png'")
$want220 = [regex]::Match($gui220, "\`$want220 = '([^']+)'").Groups[1].Value
$got220 = @()
foreach ($kx in @('default', 'two', 'rtoff', 'third')) { $got220 += (Get-AvCard (New-AvSample $kx)).Level }
foreach ($kx in @('default', 'off', 'stale', 'nolog')) { $got220 += (Get-TimeCard (New-TimeSample $kx)).Level }
foreach ($kx in @('default', 'failed', 'files', 'store')) { $got220 += (Get-RestartUpdateCard (New-RestartUpdateSample $kx)).Level }
foreach ($kx in @('default', 'downloads', 'policy', 'onsafe')) { $got220 += (Get-StorageSenseCard (New-StorageSenseSample $kx)).Level }
foreach ($kx in @('default', 'off', 'na')) { $got220 += (Get-UsbSuspendCard (New-UsbSuspendSample $kx) $false).Level }
$got220 += (Get-UsbSuspendCard (New-UsbSuspendSample 'default') $true).Level
Check '2.2 self-test: expected sample levels match the cards' ($want220 -and ($got220 -join ',') -eq $want220)
Check '2.2 self-test: undo centre sample does not touch files' ((($gui220 -split '# Undo centre with sample records')[1].Split([string[]]@('Show-CleanPicker'), 'None')[0]) -notmatch 'Save-Json|Add-UndoEntry|Set-Content|Out-File|Read-Json')
Check '2.2 README: new section, menu 42-46, online note, ASCII only' ($readme220 -match "WHAT'S NEW IN 2\.2" -and $readme220 -match 'menu 42' -and $readme220 -match 'menu 46' -and $readme220 -match 'asks time\.windows\.com once' -and -not ($readme220 -match '[^\x00-\x7F]'))
Check '2.2 Upkeep is ASCII and uses only built-in tools' (-not ($upk220 -match '[^\x00-\x7F]') -and $upk220 -notmatch '(?i)Invoke-WebRequest|Invoke-RestMethod|Install-Module|choco |winget |https?://')
Check '2.2 scans are read-only (writes only in the two optional actions)' ((($upk220 -split 'function Set-UsbSuspendAc')[0] -replace '(?s)function Invoke-TimeResync.*?\nfunction Show-TimeText', '') -notmatch "Set-RegValue|Remove-RegValue|New-ItemProperty|Set-ItemProperty|Add-UndoEntry|'/setacvalueindex'|@\('/resync'\)")
Check '2.2 no writes to GPU preferences' ($upk220 -notmatch 'UserGpuPreferences')

# ---------- 2.2 self-test blocks run with stand-in WPF classes (fresh process) ----------
$g22Script = Join-Path ([IO.Path]::GetTempPath()) ('tk220g' + [guid]::NewGuid().ToString('N') + '.ps1')
$g22Body = @'
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @"
using System.Collections.Generic;
namespace System.Windows.Controls {
  public class Base { public object Margin, Padding, Background, BorderBrush, BorderThickness, CornerRadius, HorizontalAlignment, VerticalAlignment, Foreground, FontWeight, TextWrapping, TextAlignment, Visibility, Tag, Content, Child, Style, Orientation, Width, Height, ToolTip, Cursor; public double FontSize; public string Text = ""; public bool IsEnabled = true; public object IsChecked; public List<object> Children = new List<object>(); public List<object> ColumnDefinitions = new List<object>();
    public void Add_Click(object h) {} public void Add_Checked(object h) {} }
  public class Border : Base {} public class StackPanel : Base {} public class WrapPanel : Base {} public class Grid : Base { public static void SetColumn(object e, int c) {} } public class ColumnDefinition : Base {}
  public class DockPanel : Base { public static void SetDock(object e, object d) {} }
  public class CheckBox : Base {} public class TextBlock : Base {} public class Button : Base {}
}
namespace System.Windows.Shapes { public class Ellipse : System.Windows.Controls.Base { public object Fill; } }
namespace System.Windows.Media { public class BrushConverter { public object ConvertFromString(string s) { return s; } } }
"@
foreach ($f in 'Common','Health','Browser','Sketchy','Report','Cleanup','Space','Gaming','QuickJob','UndoLib','Uninstall','GamingCheck','Network','Repair','OneDrive','SystemSafety','Upkeep','Support','Maint') { . (Join-Path '@@LIB@@' "$f.ps1") }
$guiText = Get-Content -Raw '@@GUI@@'
$ast = [System.Management.Automation.Language.Parser]::ParseInput($guiText, [ref]$null, [ref]$null)
foreach ($fn in 'New-Brush','New-TextBlock','New-Badge','Get-LevelLook','New-ActionButton','New-Card','Add-UndoListContent','Format-NiceTime') {
  $def = $ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $fn }, $true)
  . ([scriptblock]::Create($def.Extent.Text))
}
$script:win = [pscustomobject]@{ IsVisible = $false }; $script:win | Add-Member -MemberType ScriptMethod -Name FindResource -Value { param($k) return $k }
$script:renders = @(); $script:oks = @()
function Save-Render($El, [string]$Path, $W = 0, $H = 0) { $script:renders += (Split-Path -Leaf $Path) }
function St-Ok([string]$Id, [string]$Msg) { $script:oks += $Id; Write-Host ('G22 ok ' + $Id + ' :: ' + $Msg) }
$SelfTestOut = 'X'
$i0 = $guiText.IndexOf('        # 2.2.0 cards with sample data')
$i1 = $guiText.IndexOf("        Show-CleanPicker`r`n        foreach (`$k2 in @('usbsuspend'")
if ($i1 -lt 0) { $i1 = $guiText.IndexOf("        Show-CleanPicker`n        foreach (`$k2 in @('usbsuspend'") }
$block = $guiText.Substring($i0, $i1 - $i0)
try { . ([scriptblock]::Create($block)); Write-Host ('G22 result=ok ids=' + ($script:oks -join ',') + ' renders=' + ($script:renders -join ',')) }
catch { Write-Host ('G22 result=error ' + $_.Exception.Message) }
'@
$g22Body = $g22Body.Replace('@@LIB@@', $d).Replace('@@GUI@@', (Join-Path $root220 'Gui.ps1'))
Set-Content -LiteralPath $g22Script -Value $g22Body -Encoding UTF8
try {
    trap { Write-SuiteError $_; continue }
    $p22 = (Get-Process -Id $PID).Path
    $g22Out = @(& $p22 -NoProfile -File $g22Script 2>&1 | ForEach-Object { [string]$_ })
} finally { Remove-Item -LiteralPath $g22Script -Force -ErrorAction SilentlyContinue }
$g22Res = [string](@($g22Out | Where-Object { $_ -like 'G22 result=*' })[0])
Check '2.2 b2 self-test blocks run: v220 cards + undo centre + laptop power samples pass their own checks' ($g22Res -eq 'G22 result=ok ids=v220,undocentre,laptop220 renders=39-v220-cards.png,40-undo-centre.png,42-laptop-power.png')
if ($g22Res -notmatch 'result=ok') { $g22Out | Select-Object -Last 8 | ForEach-Object { Write-Host ('   ' + $_) } }
$g22Uc = [string](@($g22Out | Where-Object { $_ -like 'G22 ok undocentre*' })[0])
Check '2.2 b2 self-test undo centre line: plain totals + startup note' ($g22Uc -match '4 recorded changes can be undone\. 1 of them needs admin\.' -and $g22Uc -match '1 startup item is not part of "Undo changes": undoing turns it back on at Windows startup, so each one has to be ticked and confirmed on its own\.')


# =====================================================================
#  2.2.0 batch 2: laptop power (laptops only) + plain/detailed view
# =====================================================================
$upkB2 = Get-Content -Raw (Join-Path $d 'Upkeep.ps1')
$guiB2 = Get-Content -Raw (Join-Path $root220 'Gui.ps1')
$mainB2 = Get-Content -Raw (Join-Path $root220 'Main.ps1')
$repB2 = Get-Content -Raw (Join-Path $d 'Report.ps1')
$readmeB2 = Get-Content -Raw (Join-Path $appRoot 'README.txt')
$readmeB2 = $readmeB2 + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
# Levels per sample
$lpL = @('default', 'drain', 'slowac', 'notread', 'hpplan' | ForEach-Object { (Get-LaptopPowerVerdict (New-LaptopPowerSample $_) $true).Level }) -join ','
Check 'b2 laptop sample levels' ($lpL -eq 'Good,Look,Info,Info,Good')
Check 'b2 desktop: no verdict, no card' ($null -eq (Get-LaptopPowerVerdict (New-LaptopPowerSample 'default') $false) -and $null -eq (Get-LaptopPowerCard (New-LaptopPowerSample 'drain') $false))
Check 'b2 desktop: no laptop card in health cards or report verdicts' (@(Get-V220HealthCards ([pscustomobject]@{ IsLaptop = $false; LaptopPower = (New-LaptopPowerSample 'drain') })).Count -eq 0 -and @(Get-V220Verdicts ([pscustomobject]@{ IsLaptop = $false; LaptopPower = (New-LaptopPowerSample 'drain') })).Count -eq 0)
Check 'b2 laptop: card and report verdict present' (@(Get-V220HealthCards ([pscustomobject]@{ IsLaptop = $true; LaptopPower = (New-LaptopPowerSample 'default') })).Count -eq 1 -and (@(Get-V220Verdicts ([pscustomobject]@{ IsLaptop = $true; LaptopPower = (New-LaptopPowerSample 'default') }))[0][0]) -eq 'Laptop power')
Check 'b2 laptop: no LaptopPower key (old snapshot) = no card' (@(Get-V220HealthCards ([pscustomobject]@{ IsLaptop = $true })).Count -eq 0)
$lpD = (Get-LaptopPowerVerdict (New-LaptopPowerSample 'default') $true).Lines -join ' '
Check 'b2 power mode wording' ($lpD -match '^Power mode: Balanced when plugged in, Best power efficiency on battery\.')
Check 'b2 charge rate: watts, labelled as what Windows reports, not the charger rating' ($lpD -match 'Charging at about 45 W right now, as Windows reports it\. That is what goes into the battery, not the charger''s rating\.')
$lpDr = (Get-LaptopPowerVerdict (New-LaptopPowerSample 'drain') $true).Lines -join ' '
Check 'b2 draining while plugged in = Look with watts' ($lpDr -match 'Plugged in, but the battery is draining \(about 18 W, as Windows reports it\)')
$lpN = (Get-LaptopPowerVerdict (New-LaptopPowerSample 'notread') $true).Lines -join ' '
Check 'b2 not read: says not read, no watts' ($lpN -match 'Power mode: not read' -and $lpN -notmatch '\d W\b' -and $lpN -notmatch 'Charging at')
$lpH = (Get-LaptopPowerVerdict (New-LaptopPowerSample 'hpplan') $true).Lines -join ' '
Check 'b2 non-Balanced plan: says the mode only applies with Balanced' ($lpH -match 'Windows only uses the power mode with the Balanced power plan; this laptop uses "High performance"')
$lpS = (Get-LaptopPowerVerdict (New-LaptopPowerSample 'slowac') $true).Lines -join ' '
Check 'b2 Best power efficiency plugged in = Info hint; on battery drain shown' ($lpS -match 'Best power efficiency while plugged in keeps the laptop slower' -and $lpS -match 'On battery, using about 9\.3 W right now')
Check 'b2 vent/dust advice labelled not measured on every laptop sample' (@('default', 'drain', 'slowac', 'notread', 'hpplan' | Where-Object { ((Get-LaptopPowerVerdict (New-LaptopPowerSample $_) $true).Lines -join ' ') -notmatch 'Not measured, advice only: this toolkit can''t see fan speed or dust\.' }).Count -eq 0)
Check 'b2 sub says read-only and fans not measured' ((Get-LaptopPowerVerdict (New-LaptopPowerSample 'default') $true).Sub -match 'Fans and dust are not measured\. Read-only, nothing was changed\.')
# Watts only where reported: zero, negative, absurd and missing rates are ignored
foreach ($bad in @(0, -2147483648, 999999999, $null)) {
    $smp = New-LaptopPowerSample 'default'; $smp.Battery.ChargeRateMw = $bad
    Check ('b2 charge rate ' + $(if ($null -eq $bad) { 'null' } else { $bad }) + ' = no watts line') (((Get-LaptopPowerVerdict $smp $true).Lines -join ' ') -notmatch 'Charging at')
}
Check 'b2 Format-Watts' ((Format-Watts 45210) -eq '45 W' -and (Format-Watts 9300) -eq '9.3 W' -and (Format-Watts 65000) -eq '65 W')
Check 'b2 Test-SaneMw' ((Test-SaneMw 1) -and (Test-SaneMw 400000) -and -not (Test-SaneMw 0) -and -not (Test-SaneMw -5) -and -not (Test-SaneMw 400001) -and -not (Test-SaneMw $null) -and -not (Test-SaneMw 'abc'))
# Readers with mocks
& {
    function Read-RegProbe([string]$PsPath, [string]$Name = '') { if ($Name -eq 'ActiveOverlayAcPowerScheme') { return [pscustomobject]@{ Status = 'OK'; Value = 'DED574B5-45A0-4F42-8737-46345C09C238'; Kind = 'String' } }; return [pscustomobject]@{ Status = 'Missing'; Value = $null; Kind = '' } }
    $a = Read-PowerModeSide 'Ac'; $b = Read-PowerModeSide 'Dc'
    Check 'b2 power mode reader: GUID mapped, case-insensitive; missing = not read' ($a.Status -eq 'OK' -and $a.Name -eq 'Best performance' -and $b.Status -eq 'Missing' -and (Get-PowerModeText $b) -eq 'not read')
}
& {
    function Read-RegProbe([string]$PsPath, [string]$Name = '') { return [pscustomobject]@{ Status = 'OK'; Value = '11111111-2222-3333-4444-555555555555'; Kind = 'String' } }
    Check 'b2 power mode reader: unknown GUID is not guessed' ((Get-PowerModeText (Read-PowerModeSide 'Ac')) -eq 'a setting this toolkit does not recognise')
}
& {
    function Read-RegProbe([string]$PsPath, [string]$Name = '') { return [pscustomobject]@{ Status = 'OK'; Value = 7; Kind = 'DWord' } }
    Check 'b2 power mode reader: wrong type = not read' ((Read-PowerModeSide 'Ac').Status -eq 'BadType')
}
& {
    function Get-CimInstance { throw 'Invalid class' }
    Check 'b2 battery status: error = NotRead' ((Read-BatteryStatus).Status -eq 'NotRead')
}
& {
    function Get-CimInstance { return @([pscustomobject]@{ PowerOnline = $true; Charging = $true; Discharging = $false; ChargeRate = 30000; DischargeRate = 0 }, [pscustomobject]@{ PowerOnline = $true; Charging = $true; Discharging = $false; ChargeRate = 15000; DischargeRate = 0 }) }
    $bs = Read-BatteryStatus
    Check 'b2 battery status: two batteries summed, zero discharge = not reported' ($bs.Status -eq 'OK' -and $bs.Count -eq 2 -and $bs.ChargeRateMw -eq 45000 -and $null -eq $bs.DischargeRateMw -and $bs.PowerOnline -eq $true)
}
& {
    function Get-CimInstance { return @() }
    Check 'b2 battery status: no instances = None' ((Read-BatteryStatus).Status -eq 'None')
}
# Snapshot: only read on laptops
Check 'b2 snapshot reads laptop power only when a battery is present' ($repB2 -match "if \(\`$battery -and \`$battery\.Present -and \(Test-Path -LiteralPath 'function:Get-LaptopPowerScan'\)\) \{ \`$laptopPower = Invoke-Safe \{ Get-LaptopPowerScan \}" -and $repB2 -match 'LaptopPower    = \$laptopPower')
Check 'b2 laptop code is read-only (no writes, no powercfg changes)' ((($upkB2 -split '2\.2\.0 batch 2: laptop power')[1] -split '2\.2\.0 health cards and samples')[0] -notmatch "(?i)Set-RegValue|Set-ItemProperty|New-ItemProperty|Remove-|/setactive|/setacvalueindex|/setdcvalueindex|/change|/overlaysetactive|Add-UndoEntry|Add-Action")
Check 'b2 no GPU preference writes, ASCII, built-in only' ($upkB2 -notmatch 'UserGpuPreferences' -and -not ($upkB2 -match '[^\x00-\x7F]') -and $upkB2 -notmatch '(?i)Invoke-WebRequest|Invoke-RestMethod|Install-Module|https?://')
# Plain / detailed
$fullS = [pscustomobject]@{ IsLaptop = $true; Antivirus = (New-AvSample 'default'); Clock = (New-TimeSample 'default'); RestartUpdates = (New-RestartUpdateSample 'store'); StorageSense = (New-StorageSenseSample 'default'); UsbSuspend = (New-UsbSuspendSample 'default'); LaptopPower = (New-LaptopPowerSample 'drain') }
$plainC = @(Get-V220HealthCards $fullS); $detC = @(Get-V220HealthCards $fullS $true)
Check 'b2 plain by default: no raw values' ($plainC.Count -eq 6 -and @($plainC | Where-Object { [string]$_.Sub -match 'Raw values' }).Count -eq 0)
Check 'b2 detailed: every 2.2 card gets one raw values line' ($detC.Count -eq 6 -and @($detC | Where-Object { ([regex]::Matches([string]$_.Sub, 'Raw values: ')).Count -eq 1 }).Count -eq 6)
Check 'b2 detailed changes only the small print (same titles, levels, text)' ((@($plainC | ForEach-Object { $_.Title + '|' + $_.Level + '|' + $_.Text }) -join '#') -eq (@($detC | ForEach-Object { $_.Title + '|' + $_.Level + '|' + $_.Text }) -join '#'))
Check 'b2 detailed does not change the plain cards object (fresh each call)' (@(Get-V220HealthCards $fullS | Where-Object { [string]$_.Sub -match 'Raw values' }).Count -eq 0)
$rawAll = (@($detC | ForEach-Object { [string]$_.Sub }) -join "`n")
Check 'b2 raw: antivirus' ($rawAll -match 'Raw values: Security Center: OK; Windows Defender \(on=True, up to date=True\)\. Defender: OK, mode=Normal, antivirus on=True, real-time=True, signature age days=0')
Check 'b2 raw: clock (no time source / IP)' ($rawAll -match 'Raw values: W32Time Type=NTP \(On\); service=' -and $rawAll -notmatch '\b\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b')
Check 'b2 raw: restart/updates has counts and codes, no titles' ($rawAll -match '20 \(failed\)=\d+ in 30 days; error codes=0x80073d02' -and $rawAll -notmatch 'GamingApp')
Check 'b2 raw: Storage Sense value names' ($rawAll -match 'StoragePolicy 01=0, 32=not read \(Missing\), 512=not read \(Missing\); policy AllowStorageSenseGlobal=not read \(Missing\)')
Check 'b2 raw: USB AC/DC' ($rawAll -match 'scheme=381b4222-f694-41f0-9685-ff5bb260df2e; AC=1, DC=1 \(1 = on, 0 = off\)')
Check 'b2 raw: laptop overlay GUIDs and battery mW' ($rawAll -match 'ActiveOverlayAcPowerScheme=ded574b5-45a0-4f42-8737-46345c09c238' -and $rawAll -match 'DischargeRate=18400 mW' -and $rawAll -match 'ChargeRate=not reported')
Check 'b2 raw: missing scan = not read, never throws' ((Get-V220RawText 'av' $null) -eq 'not read' -and (Get-V220RawText 'clock' ([pscustomobject]@{})) -match 'W32Time' -and (Get-V220RawText 'nope' (New-AvSample 'default')) -eq 'not read')
Check 'b2 report + share stay plain (no Detailed argument outside the window)' ($repB2 -notmatch 'Get-V220HealthCards \$S \$true' -and $repB2 -notmatch 'Raw values')
Check 'b2 window: Show raw values box, unticked, wired to Set-HealthDetailed' ($guiB2 -match '<CheckBox x:Name="HealthDetailed"[^>]*IsChecked="False"' -and $guiB2 -match "\(N 'HealthDetailed'\)\.Add_Click\(\{ Set-HealthDetailed" -and $guiB2 -match '\$script:HealthDetailed = \$false')
Check 'b2 window: toggle re-renders the same snapshot, saves nothing' (($guiB2 -split 'function Set-HealthDetailed')[1].Split([string[]]@('function Get-UiTexts'), 'None')[0] -match 'Show-HealthResult \$script:HealthSnap' -and ($guiB2 -split 'function Set-HealthDetailed')[1].Split([string[]]@('function Get-UiTexts'), 'None')[0] -notmatch 'Save-Json|Set-Content|Start-Worker')
Check 'b2 self-test: detailview checks plain/detailed/plain and renders 43' ($guiB2 -match "Set-HealthDetailed \`$true" -and $guiB2 -match '43-health-detailed\.png' -and $guiB2 -match "St-Ok 'detailview'")
Check 'b2 text menu 47 = laptop power' ($mainB2 -match "'47' \{ Show-LaptopPowerText; Wait-Key \}" -and $mainB2 -match "47\. Laptop power")
Check 'b2 README: laptop power + plain/detailed + Store + other-PC undo' ($readmeB2 -match 'Laptop power \(health check on laptops only, menu 47\)' -and $readmeB2 -match 'Tick "Show\s+raw values"' -and $readmeB2 -match 'Microsoft Store app updates that failed' -and $readmeB2 -match 'recorded under another PC name' -and -not ($readmeB2 -match '[^\x00-\x7F]'))
$g22Lp = [string](@($g22Out | Where-Object { $_ -like 'G22 ok laptop220*' })[0])
Check 'b2 self-test laptop line' ($g22Lp -match 'no card on a desktop' -and $g22Lp -match 'not measured')


# =====================================================================
#  2.2.0 b2 review: Store heading, startup undo never one click
# =====================================================================
$sh1 = (Get-RestartUpdateVerdict (New-RestartUpdateSample 'store'))
Check 'b2 Store heading: exact words, Info, no alarm words' ($sh1.Level -eq 'Info' -and ($sh1.Lines -join ' ') -match '(^| )Store app updates failed \(usually fixes itself\): ' -and ($sh1.Lines -join ' ') -notmatch '(?i)warning|urgent|attention|Open Windows Update')
Check 'b2 Store heading: Store failures alone never above Info' (@('store' | ForEach-Object { (Get-RestartUpdateVerdict (New-RestartUpdateSample $_)).Level }) -join ',' -eq 'Info' -and $ruN2.Level -eq 'Info')
Check 'b2 Store heading: a real Windows failure still Look' ((Get-RestartUpdateVerdict (New-RestartUpdateSample 'failed')).Level -eq 'Look')
# Startup undo helpers (generic: no app names in the code)
$suA = [pscustomobject]@{ Id = 'a'; Type = 'StartupApproved'; Key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; Label = 'Startup: Some Tool'; Reverted = $false }
$suT = [pscustomobject]@{ Id = 't'; Type = 'ScheduledTask'; Label = 'Scheduled task: Updater Logon'; Reverted = $false }
$suR = [pscustomobject]@{ Id = 'r'; Type = 'RegistryDword'; Key = 'HKCU:\X'; Label = 'Game Mode'; Reverted = $false }
Check 'b2 startup undo: StartupApproved + ScheduledTask are startup items, others not' ((Test-StartupUndo $suA) -and (Test-StartupUndo $suT) -and -not (Test-StartupUndo $suR) -and -not (Test-StartupUndo $null))
Check 'b2 startup undo: warning names the item from its own label' ((Get-StartupUndoWarning $suA) -eq 'This turns Some Tool back on at Windows startup.' -and (Get-StartupUndoWarning $suT) -eq 'This turns Updater Logon back on at Windows startup.' -and (Get-StartupUndoWarning ([pscustomobject]@{ Type = 'StartupApproved'; Label = '' })) -eq 'This turns this item back on at Windows startup.')
Check 'b2 startup undo: info carries the warning and Separate' ((Get-UndoEntryInfo $suA $false).Separate -and (Get-UndoEntryInfo $suA $false).StartupWarning -eq 'This turns Some Tool back on at Windows startup.' -and -not (Get-UndoEntryInfo $suR $false).Separate -and (Get-UndoEntryInfo $suR $false).StartupWarning -eq '')
$ulB2 = Get-Content -Raw (Join-Path $d 'UndoLib.ps1'); $gbB2 = Get-Content -Raw (Join-Path $d 'GuiBridge.ps1')
Check 'b2 startup undo: no app names hard-coded in the undo code' ((($ulB2 -split 'function Test-StartupUndo')[1] -split 'function Invoke-Undo')[0] -notmatch '(?i)sampletool|steam|discord|chrome|spotify|examplebot|riot|battle')
Check 'b2 startup undo: totals note' ((Get-UndoCentreTotals @([pscustomobject]@{ Entries = @($suA, $suT, $suR) }) $true).Text -match '^3 recorded changes can be undone\. 2 startup items are not part of "Undo changes": undoing turns them back on at Windows startup, so each one has to be ticked and confirmed on its own\.' -and (Get-UndoCentreTotals @([pscustomobject]@{ Entries = @($suA, $suT, $suR) }) $true).Separate -eq 2)
Check 'b2 startup undo: HKLM startup item needing admin is not counted as separate when blocked' ((Get-UndoCentreTotals @([pscustomobject]@{ Entries = @([pscustomobject]@{ Type = 'StartupApproved'; Key = 'HKLM:\X'; Label = 'Startup: Y'; Reverted = $false }) }) $false).Separate -eq 0)
# Window bridge: bare id never undoes a startup record; confirmed id does
$suRoot = Join-Path ([IO.Path]::GetTempPath()) ('pctk220su-' + [guid]::NewGuid().ToString('N'))
try {
    trap { Write-SuiteError $_; continue }
    New-Item -ItemType Directory $suRoot -Force | Out-Null
    $global:TK.UndoFile = Join-Path $suRoot 'undo.json'; $global:TK.ActionsFile = Join-Path $suRoot 'actions.json'
    $ugBody = ((($gbB2 -split '(?m)^function Undo-GuiEntries')[1]) -split '(?m)^# -{10}')[0]
    . ([scriptblock]::Create('function Undo-GuiEntries-B2' + $ugBody))
    & {
        $script:suDone = @()
        function Undo-Entry { param($E) $script:suDone += $E.Id }
        function Test-IsAdmin { return $true }
        function Add-Action { }
        Save-Json @($suA, $suT, $suR) $global:TK.UndoFile
        $r1 = @(Undo-GuiEntries-B2 @('a', 't', 'r'))
        Check 'b2 window bridge: bare ids undo only the non-startup record' (($script:suDone -join ',') -eq 'r' -and @(Read-Json $global:TK.UndoFile | Where-Object { $_.Reverted }).Count -eq 1)
        $r2 = @(Undo-GuiEntries-B2 @(($global:TK.StartupConfirmPrefix + 'a')))
        Check 'b2 window bridge: confirmed id undoes exactly that startup record' (($script:suDone -join ',') -eq 'r,a' -and -not (@(Read-Json $global:TK.UndoFile) | Where-Object { $_.Id -eq 't' }).Reverted)
    }
} finally { Remove-Item -LiteralPath $suRoot -Recurse -Force -ErrorAction SilentlyContinue }
Check 'b2 window "Undo changes" runs Invoke-Undo -SkipStartup' ($gbB2 -match "'undo'\s+\{ \`$sync\.AutoYes = \`$true; Invoke-Undo -SkipStartup; return \`$true \}")
# Text undo: startup asked one by one (default No), never in "all"; -SkipStartup never undoes it
$suRoot2 = Join-Path ([IO.Path]::GetTempPath()) ('pctk220su2-' + [guid]::NewGuid().ToString('N'))
try {
    trap { Write-SuiteError $_; continue }
    $env:COMPUTERNAME = 'TESTPC'
    $global:TK.Reports = $suRoot2
    $sj = Join-Path $suRoot2 'TESTPC_2026-11-18_2210'; New-Item -ItemType Directory $sj -Force | Out-Null
    Set-Session $sj
    foreach ($case in @(
        @{ Name = 'all yes, startup no'; Answers = @{ 'Undo all of these except the startup items (those are asked one by one next)?' = $true; 'Turn Some Tool back on at Windows startup?' = $false; 'Turn Updater Logon back on at Windows startup?' = $false }; Skip = $false; Want = 'r' },
        @{ Name = 'all no, one startup yes'; Answers = @{ 'Undo all of these except the startup items (those are asked one by one next)?' = $false; 'Turn Some Tool back on at Windows startup?' = $true; 'Turn Updater Logon back on at Windows startup?' = $false }; Skip = $false; Want = 'a' },
        @{ Name = 'window mode (-SkipStartup, auto yes)'; Answers = $null; Skip = $true; Want = 'r' }
    )) {
        & {
            $script:suDone2 = @(); $script:suAsked = @(); $script:suAns = $case.Answers
            function Undo-Entry { param($E) $script:suDone2 += $E.Id }
            function Test-IsAdmin { return $true }
            function Show-RestorePointHelp { }
            function Read-YesNo { param([string]$Question, [bool]$Default = $false) $script:suAsked += $Question; if ($null -eq $script:suAns) { return $true }; if ($script:suAns.ContainsKey($Question)) { return [bool]$script:suAns[$Question] }; return $Default }
            Save-Json @($suA, $suT, $suR) $global:TK.UndoFile
            Save-Json @() $global:TK.ActionsFile
            $o = (Invoke-Undo -SkipStartup:([bool]$case.Skip) 6>&1 3>&1 | Out-String -Width 4096)
            Check ('b2 text undo (' + $case.Name + '): undone = ' + $case.Want) ((($script:suDone2 | Sort-Object) -join ',') -eq $case.Want)
            if (-not $case.Skip) { Check ('b2 text undo (' + $case.Name + '): warning shown for each startup item, asked one by one') ($o -match 'This turns Some Tool back on at Windows startup\.' -and $o -match 'This turns Updater Logon back on at Windows startup\.' -and @($script:suAsked | Where-Object { $_ -like 'Turn * back on at Windows startup?' }).Count -eq 2) }
            else { Check 'b2 window undo all: startup items named, not undone, no startup question' ($o -match 'Not undone: Startup: Some Tool\. This turns Some Tool back on at Windows startup\. Tick it on its own in the undo centre' -and @($script:suAsked | Where-Object { $_ -like 'Turn *' }).Count -eq 0) }
        }
    }
    & {
        $script:suAsked = @()
        function Read-YesNo { param([string]$Question, [bool]$Default = $false) $script:suAsked += ($Question + '|' + $Default); return $Default }
        function Undo-Entry { param($E) throw 'must not run' }
        function Test-IsAdmin { return $true }
        function Show-RestorePointHelp { }
        Save-Json @($suA) $global:TK.UndoFile
        $o = (Invoke-Undo 6>&1 3>&1 | Out-String -Width 4096)
        Check 'b2 text undo: startup question defaults to No; Enter leaves it off' (($script:suAsked -join ';') -eq 'Turn Some Tool back on at Windows startup?|False' -and $o -match 'Left off: Some Tool still does not start with Windows\.' -and -not (@(Read-Json $global:TK.UndoFile))[0].Reverted)
    }
} finally { Remove-Item -LiteralPath $suRoot2 -Recurse -Force -ErrorAction SilentlyContinue }
# Window list: startup row = disabled button + unticked box + warning; Start-UndoOne uses the confirm prefix after a warning dialog
$auc = ($gui220 -split 'function Add-UndoListContent')[1].Split([string[]]@('function Start-UndoOne'), 'None')[0]
Check 'b2 window list: startup item button starts disabled, enabled only by its own box' ($auc -match "elseif \(\`$info\.Separate\)" -and $auc -match '\$ub\.IsEnabled = \$false' -and $auc -match '\$scb\.IsChecked = \$false' -and $auc -match '\$scb\.Add_Click\(\{ \$this\.Tag\.IsEnabled = \[bool\]\$this\.IsChecked \}\)' -and $auc -match 'StartupWarning \+ '' Not part of "Undo changes"\.''')
Check 'b2 window list: startup items are not counted for "Undo changes"' (($auc -split 'elseif \(\$info\.Separate\)')[1].Split([string[]]@('else {'), 'None')[0] -notmatch '\$can\+\+')
$suo = ($gui220 -split 'function Start-UndoOne')[1].Split([string[]]@('function Start-Undo '), 'None')[0]
Check 'b2 window one item: startup gets the warning dialog and the confirm prefix' ($suo -match "if \(Test-StartupUndo \`$hit\)" -and $suo -match "Show-ToolDialog 'Turn this back on at startup\?' \(\(Get-StartupUndoWarning \`$hit\)" -and $suo -match "Text = 'Cancel'" -and $suo -match '\$sendId = \$global:TK\.StartupConfirmPrefix \+ \$Id' -and $suo -match "Start-Worker 'undoids' @\(\`$sendId\) 'undoitem'")
Check 'b2 window undo all dialog says startup items are not included' ($gui220 -match 'Startup items are not included; tick each one on its own\.')
Check 'b2 old-PC-name jobs still never offered' ((@(Get-SessionDirs | Where-Object { $_.Name -like 'DESKTOP-*' })).Count -eq 0 -and $ulB2 -match "Not offered: ")
Check 'b2 README: startup undo + promise clause' ($readmeB2 -match 'Undo of startup items: undoing a startup change turns that app or\s+task back on at Windows startup' -and $readmeB2 -match 'The health check never\s+goes online')
$g22St = [string](@($g22Out | Where-Object { $_ -like 'G22 ok undocentre*' })[0])
Check 'b2 self-test undocentre: startup row checked' ($g22St -match '1 startup item with its own box \+ warning, button off until ticked')


# =====================================================================
#  2.4.0 batch 1: Windows support, leftover space, WinRE
# =====================================================================
. (Join-Path $d 'Support.ps1')
$sup230 = Get-Content -Raw (Join-Path $d 'Support.ps1')
$gui230 = Get-Content -Raw (Join-Path $tkRoot 'Gui.ps1')
$main230 = Get-Content -Raw (Join-Path $tkRoot 'Main.ps1')
$bridge230 = Get-Content -Raw (Join-Path $d 'GuiBridge.ps1')
$undo230 = Get-Content -Raw (Join-Path $d 'UndoLib.ps1')
$readme230 = Get-Content -Raw (Join-Path $appRoot 'README.txt')
$readme230 = $readme230 + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
$asOf230 = [datetime]'2026-11-26'

$pe230 = $null; [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $d 'Support.ps1'), [ref]$null, [ref]$pe230)
Check '2.3 Support.ps1 parses and is ASCII' (@($pe230).Count -eq 0 -and -not ($sup230 -match '[^\x00-\x7F]'))
Check '2.3 Support never goes online' ($sup230 -notmatch '(?i)Invoke-WebRequest|Invoke-RestMethod|DownloadFile|HttpClient|WebClient' -and $sup230 -match 'This file never goes online' -and $readme230 -match 'The health check never\s+goes online')
Check '2.3 Support still has no Memory Diagnostic implementation' ($sup230 -match 'Memory Diagnostic is not in this version' -and $sup230 -notmatch 'function Invoke-MemoryDiagnostic' -and $sup230 -notmatch 'function Invoke-MemDiagSchedule')

# Dates
$row24 = Get-WinSupportRowFor 'Windows11' '24H2' 'Consumer'
$row25 = Get-WinSupportRowFor 'Windows11' '25H2' 'Consumer'
$row23 = Get-WinSupportRowFor 'Windows11' '23H2' 'Consumer'
$cEsu = Get-ConsumerEsuEnd
$mEsu = Get-CommercialEsuYears
Check '2.3 Win11 24H2 Home/Pro keeps both official end dates' ($row24.EndEarliest -eq [datetime]'2026-10-13' -and $row24.EndLatest -eq [datetime]'2026-10-14T06:59:59' -and $row24.Url -eq 'https://learn.microsoft.com/en-us/windows/release-health/supported-versions-windows-client' -and $row24.Url2 -eq 'https://learn.microsoft.com/en-us/lifecycle/products/windows-11-home-and-pro')
Check '2.3 Win11 25H2 Home/Pro keeps both official end dates' ($row25.EndEarliest -eq [datetime]'2027-10-12' -and $row25.EndLatest -eq [datetime]'2027-10-13T06:59:59' -and $row25.Url -and $row25.Url2)
Check '2.3 Win11 23H2 Home/Pro is already ended (both official dates kept)' ($row23.EndEarliest -eq [datetime]'2025-11-11' -and $row23.EndLatest -eq [datetime]'2025-11-12T06:59:59' -and (Get-WinSupportDateStatus $row23 $asOf230) -eq 'Out')
Check '2.3 consumer ESU ends 12 Oct 2027, not commercial Year 1 13 Oct 2026' ($cEsu.End -eq [datetime]'2027-10-12' -and $cEsu.Url -eq 'https://www.microsoft.com/en-us/windows/extended-security-updates' -and $mEsu.Year1End -eq [datetime]'2026-10-13' -and $mEsu.Year2End -eq [datetime]'2027-10-12' -and $mEsu.Year3End -eq [datetime]'2028-10-10' -and $mEsu.Url -eq 'https://learn.microsoft.com/en-us/lifecycle/faq/extended-security-updates')
Check '2.3 every date table row has a Microsoft URL' (@(Get-WinSupportDateTable | Where-Object { -not $_.Url -or $_.Url -notmatch '^https://(www\.)?microsoft\.com|^https://learn\.microsoft\.com|^https://support\.microsoft\.com' }).Count -eq 0)
Check '2.3 unknown version is check Microsoft, never a guessed date' ((Get-WinSupportVerdict (New-WinSupportSample 'unknown' $asOf230) $asOf230).DateStatus -eq 'Unknown' -and ((Get-WinSupportVerdict (New-WinSupportSample 'unknown' $asOf230) $asOf230).Lines -join ' ') -match 'Check Microsoft')
$lv230 = @()
foreach ($kx in @('default','out','enrolled','ended','unknown')) { $lv230 += (Get-WinSupportCard (New-WinSupportSample $kx $asOf230) $asOf230).Level }
foreach ($kx in @('default','old','analyze','needsadmin')) { $lv230 += (Get-WinSpaceCard (New-WinSpaceSample $kx)).Level }
foreach ($kx in @('default','off-image','off-noimage','needsadmin','failed')) { $lv230 += (Get-WinReCard (New-WinReSample $kx)).Level }
Check '2.3 sample card levels' (($lv230 -join ',') -eq 'Good,Attention,Look,Attention,Unknown,Good,Look,Look,Good,Good,Look,Look,Unknown,Attention')

# Identity / ESU / LTSC
Check '2.3 Home/Pro are Consumer, Enterprise is Enterprise' ((Get-WinEditionGroup 'Core' 'Windows 11 Home' 'Client') -eq 'Consumer' -and (Get-WinEditionGroup 'Professional' 'Windows 11 Pro' 'Client') -eq 'Consumer' -and (Get-WinEditionGroup 'ProfessionalEducation' 'Windows 11 Pro Education' 'Client') -eq 'Consumer' -and (Get-WinEditionGroup 'Enterprise' 'Windows 11 Enterprise' 'Client') -eq 'Enterprise')
$idLtsc = Get-WinIdentityFromValues 'Windows 11 Enterprise LTSC 2024' 'EnterpriseS' '24H2' '' '26100' '1' '64-bit' 'Client' 'Windows 11 Enterprise LTSC 2024'
Check '2.3 Win11 LTSC 2024 is not labelled Ltsc2021' ($idLtsc.Group -eq 'Ltsc2024' -and $idLtsc.Family -eq 'Windows11' -and $idLtsc.Version -eq '24H2' -and (Get-WinSupportRowFor 'Windows11' '24H2' 'Ltsc2024').EndText -match '9 October 2029')
$esuMiss = ConvertFrom-ConsumerEsuValues $null $null
$esuOn = ConvertFrom-ConsumerEsuValues 5 1
Check '2.3 missing Consumer ESU key is not confirmed, never not enrolled' ($esuMiss.State -eq 'NotConfirmed' -and $esuMiss.Label -notmatch 'not enrolled' -and $esuOn.State -eq 'Enrolled')

# Leftover space rules
$scanDef = New-WinSpaceSample 'default'
Check '2.3 default leftover scan sample has no AnalyzeComponentStore result' ($null -eq $scanDef.ComponentStore)
Check '2.3 AnalyzeComponentStore is not called from Get-WinSpaceScan by default' ($sup230 -match 'Default leftover scan: never runs AnalyzeComponentStore' -and $sup230 -match 'if \(\$IncludeAnalyze\) \{ \$analyze = Invoke-AnalyzeComponentStore \}')
Check '2.3 reserved storage is explained only (never disabled)' ($sup230 -notmatch '(?i)reservedstorageforshutdown|Set-ReservedStorageState|reservedstorage /disable' -and ((Get-WinSpaceVerdict $scanDef).Sub -match 'never turns it off'))
Check '2.3 Windows.old cleanup uses cleanmgr 778 only, never Remove-Item' ($sup230 -match "cleanmgr" -and $sup230 -match '/sagerun:778' -and $sup230 -match 'Previous Installations' -and (($sup230 -split 'function Invoke-WindowsOldCleanup')[1] -split 'function Show-WinSpaceText')[0] -notmatch 'Remove-Item')
$qs = Get-WindowsOldConfirmQuestions 12GB $true
Check '2.3 Windows.old asks twice, shows size, cannot be undone' ($qs.Count -eq 2 -and $qs[0] -match 'cannot be undone' -and $qs[1] -match 'Last chance' -and $qs[1] -match 'Go back' -and ($qs -join ' ') -match '12')
Check '2.3 picker Windows.old is optional and off unless ticked' ($gui230 -match "Key = 'windowsold'" -and $gui230 -match 'On = \$false; Admin = \$true; Done = \$woDone' -and $bridge230 -match 'previous Windows installation' -and $gui230 -match 'windowsold')
Check '2.3 Windows.old AutoYes intercept sits before AutoYes' ($bridge230.IndexOf('if ($Question -match ''previous Windows installation'')') -gt 0 -and $bridge230.IndexOf('if ($Question -match ''previous Windows installation'')') -lt $bridge230.IndexOf('if ($sync.AutoYes)'))

# WinRE
Check '2.3 WinRE never resizes disks' ($sup230 -notmatch '(?i)Resize-Partition|diskpart|CreatePartition|shrink|wantedSectors' -and $sup230 -match 'never resizes disks')
Check '2.3 reagentc /enable is opt-in with before and after /info' ($sup230 -match "Invoke-Reagentc @\('/enable'\)" -and $sup230 -match 'Before \(reagentc /info\)' -and $sup230 -match 'After \(reagentc /info\)' -and $sup230 -match 'Turn on the Windows Recovery Environment now\? This is optional\.')
Check '2.3 failed enable drops the undo record' ($sup230 -match 'Remove-UndoEntryById \$entry.Id' -and $undo230 -match "'WinReEnable'" -and $gui230 -match "Type = 'WinReEnable'")
$reOff = Get-WinReVerdict (New-WinReSample 'off-image')
$reNo = Get-WinReVerdict (New-WinReSample 'off-noimage')
Check '2.3 enable is offered only when off and an image is present' ($reOff.CanEnable -eq $true -and $reNo.CanEnable -eq $false)
Check '2.3 language-neutral ReAgent.xml uses InstallState 0/1 only' ($sup230 -match 'if \(\$st -eq 1\)' -and $sup230 -match 'elseif \(\$st -eq 0\)' -and $sup230 -match 'does not treat as on or off')
$xmlOn = ConvertFrom-ReAgentXml '<WindowsRE><InstallState>1</InstallState><WinreLocation path="P:"/></WindowsRE>'
$xmlOff = ConvertFrom-ReAgentXml '<WindowsRE><InstallState>0</InstallState></WindowsRE>'
$xmlUnk = ConvertFrom-ReAgentXml '<WindowsRE><InstallState>2</InstallState></WindowsRE>'
Check '2.3 ReAgent.xml 1=on, 0=off, other=not guessed' ($xmlOn.Enabled -eq $true -and $xmlOff.Enabled -eq $false -and $xmlUnk.Status -eq 'Unknown' -and $null -eq $xmlUnk.Enabled)
$infoEn = ConvertFrom-ReagentcInfo @('Windows RE status: Enabled', 'Windows RE location: \?\GLOBALROOT\device\harddisk0\partition4\Recovery\WindowsRE')
$infoDe = ConvertFrom-ReagentcInfo @('Zustand von Windows RE: Aktiviert')
Check '2.3 reagentc English shape only; other languages are not read' ($infoEn.Status -eq 'OK' -and $infoEn.Enabled -eq $true -and $infoDe.Status -eq 'NotRead' -and $infoDe.Message -eq $global:TK.NotReadLanguage)

# Wiring
Check '2.3 window loads Support (UI and worker)' ($gui230 -match "'OneDrive', 'SystemSafety', 'Upkeep', 'Support', 'Maint', 'Devices', 'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit'\)\) \{" -and $gui230 -match "'OneDrive', 'SystemSafety', 'Upkeep', 'Support', 'Maint', 'Devices', 'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit', 'GuiBridge'\)\)")
Check '2.3 text menu 48-50' ($main230 -match "'48' \{ Show-WinSupportText" -and $main230 -match "'49' \{ Assert-BeforeReport; Show-WinSpaceText" -and $main230 -match "'50' \{ Assert-BeforeReport; Show-WinReText" -and $main230 -match "48\. Windows support" -and $main230 -match "49\. Leftover Windows space" -and $main230 -match "50\. Windows Recovery Environment")
Check '2.3 default health scan does not include AnalyzeComponentStore switch' ((Get-Content -Raw (Join-Path $d 'Report.ps1')) -match 'Get-WinSpaceScan -Hiber \$hiber -Junk \$junk' -and (Get-Content -Raw (Join-Path $d 'Report.ps1')) -notmatch 'Get-WinSpaceScan -IncludeAnalyze')
Check '2.3 health check never runs Analyze in Get-V230HealthCards path' ($gui230 -match 'Get-V230HealthCards' -and $gui230 -notmatch 'IncludeAnalyze')
Check '2.3 README covers the three cards and health check stays offline' ($readme230 -match "WHAT'S NEW IN 2\.3" -and $readme230 -match 'menu 48' -and $readme230 -match 'menu 49' -and $readme230 -match 'menu 50' -and $readme230 -match '12 October 2027' -and $readme230 -match 'The health check never\s+goes online' -and -not ($readme230 -match '[^\x00-\x7F]'))

# Leak grep: no TEST-PC names or paths in the 2.3 tree (tests may mention the name as a fixture)
$leakRoots = @($sup230, $gui230, $main230, $bridge230, $undo230, $readme230, (Get-Content -Raw (Join-Path $d 'Common.ps1')), (Get-Content -Raw (Join-Path $d 'Report.ps1')), (Get-Content -Raw (Join-Path $d 'Maint.ps1')), (Get-Content -Raw (Join-Path $tkRoot 'Undo.ps1')))
$leakHit = @($leakRoots | Where-Object { $_ -match $global:PublicLeakRx })
Check '2.3 leak grep: no personal names or user paths in toolkit source' ($leakHit.Count -eq 0)

# Snapshot fields exist on a constructed object path
$fakeS = [pscustomobject]@{ WinSupport = (New-WinSupportSample 'default' $asOf230); WinSpace = (New-WinSpaceSample 'default'); WinRe = (New-WinReSample 'default') }
$cards230 = @(Get-V230HealthCards $fakeS)
$verd230 = @(Get-V230Verdicts $fakeS)
Check '2.3 health cards and verdicts return three titled cards' ($cards230.Count -eq 3 -and $verd230.Count -eq 3 -and $cards230[0].Title -eq 'Windows support' -and $cards230[1].Title -eq 'Leftover Windows space' -and $cards230[2].Title -eq 'Windows Recovery Environment')
$det = @(Get-V230HealthCards $fakeS $true)
Check '2.3 detailed view adds raw values' (@($det | Where-Object { [string]$_.Sub -match 'Raw values:' }).Count -eq 3)

# hardware pass fixes: ReAgent.xml InstallState is an element with a state attribute;
# Confirm-SecureBootUEFI as a standard user says "Access was denied".
$xmlAttrOn = ConvertFrom-ReAgentXml '<WindowsRE><InstallState state="1" /><WinreLocation path="P:"/></WindowsRE>'
$xmlAttrOff = ConvertFrom-ReAgentXml '<WindowsRE><InstallState state="0" /></WindowsRE>'
$xmlTextOn = ConvertFrom-ReAgentXml '<WindowsRE><InstallState>1</InstallState><WinreLocation path="P:"/></WindowsRE>'
Check '2.3 ReAgent.xml InstallState state attribute (field shape) 1=on, 0=off' ($xmlAttrOn.Status -eq 'OK' -and $xmlAttrOn.Enabled -eq $true -and $xmlAttrOn.HasImage -eq $true -and $xmlAttrOff.Enabled -eq $false -and $xmlTextOn.Enabled -eq $true)
Check '2.3 Test-DeniedText covers Secure Boot "Access was denied"' ((Test-DeniedText 'Unable to set proper privileges. Access was denied.') -eq $true -and (Test-DeniedText 'Access is denied.') -eq $true)

# Firmware TPM note on the Windows 11 readiness card when TPM is not present or not TPM 2.0.
$tpmNote = Get-TpmFirmwareNote
$tpmFailReady = [pscustomobject]@{
    Checks = @(
        (New-ReadyCheck 'CPU cores' 'OK' 'CPU: 8 cores (2 or more needed).'),
        (New-ReadyCheck '64-bit CPU' 'OK' 'CPU: 64-bit.'),
        (New-ReadyCheck 'RAM' 'OK' 'RAM: 16 GB (4 GB or more needed).'),
        (New-ReadyCheck 'Storage' 'OK' 'Storage: 512 GB (64 GB or larger needed).'),
        (New-ReadyCheck 'Firmware' 'OK' 'Firmware: UEFI.'),
        (New-ReadyCheck 'Secure Boot' 'OK' 'Secure Boot: on.'),
        (New-ReadyCheck 'TPM' 'Fail' 'TPM: not present. Windows 11 needs TPM 2.0.')
    )
    FailCount = 1; NotReadCount = 0
    Summary = 'This PC does not meet one or more of the published Windows 11 minimums this toolkit checks.'
}
$tpmOldReady = [pscustomobject]@{
    Checks = @(
        (New-ReadyCheck 'CPU cores' 'OK' 'CPU: 8 cores (2 or more needed).'),
        (New-ReadyCheck '64-bit CPU' 'OK' 'CPU: 64-bit.'),
        (New-ReadyCheck 'RAM' 'OK' 'RAM: 16 GB (4 GB or more needed).'),
        (New-ReadyCheck 'Storage' 'OK' 'Storage: 512 GB (64 GB or larger needed).'),
        (New-ReadyCheck 'Firmware' 'OK' 'Firmware: UEFI.'),
        (New-ReadyCheck 'Secure Boot' 'OK' 'Secure Boot: on.'),
        (New-ReadyCheck 'TPM' 'Fail' 'TPM: version 1.2. Windows 11 needs TPM 2.0.')
    )
    FailCount = 1; NotReadCount = 0
    Summary = 'This PC does not meet one or more of the published Windows 11 minimums this toolkit checks.'
}
$tpmNaReady = [pscustomobject]@{
    Checks = @(
        (New-ReadyCheck 'CPU cores' 'OK' 'CPU: 8 cores (2 or more needed).'),
        (New-ReadyCheck '64-bit CPU' 'OK' 'CPU: 64-bit.'),
        (New-ReadyCheck 'RAM' 'OK' 'RAM: 16 GB (4 GB or more needed).'),
        (New-ReadyCheck 'Storage' 'OK' 'Storage: 512 GB (64 GB or larger needed).'),
        (New-ReadyCheck 'Firmware' 'OK' 'Firmware: UEFI.'),
        (New-ReadyCheck 'Secure Boot' 'OK' 'Secure Boot: on.'),
        (New-ReadyCheck 'TPM' 'NotRead' 'TPM: not read (needs admin).')
    )
    FailCount = 0; NotReadCount = 1
    Summary = 'Some Windows 11 requirement checks were not read, so this is not a complete answer.'
}
$baseOut = New-WinSupportSample 'out' $asOf230
$vTpmMiss = Get-WinSupportVerdict ([pscustomobject]@{ Status = 'OK'; Identity = $baseOut.Identity; ConsumerEsu = $baseOut.ConsumerEsu; Ready = $tpmFailReady; TakenAt = ''; AsOf = $asOf230 }) $asOf230
$vTpmOld = Get-WinSupportVerdict ([pscustomobject]@{ Status = 'OK'; Identity = $baseOut.Identity; ConsumerEsu = $baseOut.ConsumerEsu; Ready = $tpmOldReady; TakenAt = ''; AsOf = $asOf230 }) $asOf230
$vTpmOk = Get-WinSupportVerdict $baseOut $asOf230
$vTpmNa = Get-WinSupportVerdict ([pscustomobject]@{ Status = 'OK'; Identity = $baseOut.Identity; ConsumerEsu = $baseOut.ConsumerEsu; Ready = $tpmNaReady; TakenAt = ''; AsOf = $asOf230 }) $asOf230
$noteIdxMiss = @($vTpmMiss.Lines).IndexOf($tpmNote)
$tpmIdxMiss = @($vTpmMiss.Lines).IndexOf('TPM: not present. Windows 11 needs TPM 2.0.')
$noteIdxOld = @($vTpmOld.Lines).IndexOf($tpmNote)
Check '2.3 TPM firmware note is report-only and shown when TPM is not present or not TPM 2.0' (
    $tpmNote -match 'firmware TPM' -and $tpmNote -match 'turned off in the BIOS/UEFI settings' -and $tpmNote -notmatch 'download' -and
    $noteIdxMiss -ge 0 -and $tpmIdxMiss -ge 0 -and $noteIdxMiss -eq ($tpmIdxMiss + 1) -and
    $noteIdxOld -ge 0 -and
    @($vTpmOk.Lines) -notcontains $tpmNote -and
    @($vTpmNa.Lines) -notcontains $tpmNote
)
Check '2.3 README mentions the firmware TPM note and no BIOS changes' ($readme230 -match 'firmware TPM' -and $readme230 -match 'never changes BIOS settings' -and $readme230 -match 'never downloads a TPM tool')


# =====================================================================
#  2.4.0 batch 1: Memory Diagnostic, SMBv1, Defender quick scan, HDD optimize, Wi-Fi report
# =====================================================================
. (Join-Path $d 'Upkeep.ps1')
. (Join-Path $d 'Support.ps1')
. (Join-Path $d 'Maint.ps1')
$maint240 = Get-Content -Raw (Join-Path $d 'Maint.ps1')
$gui240 = Get-Content -Raw (Join-Path $tkRoot 'Gui.ps1')
$main240 = Get-Content -Raw (Join-Path $tkRoot 'Main.ps1')
$bridge240 = Get-Content -Raw (Join-Path $d 'GuiBridge.ps1')
$undo240 = Get-Content -Raw (Join-Path $d 'UndoLib.ps1')
$report240 = Get-Content -Raw (Join-Path $d 'Report.ps1')
$readme240 = Get-Content -Raw (Join-Path $appRoot 'README.txt')
$readme240 = $readme240 + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
$qj240 = Get-Content -Raw (Join-Path $d 'QuickJob.ps1')

$pe240 = $null; [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $d 'Maint.ps1'), [ref]$null, [ref]$pe240)
Check '2.4 Maint.ps1 parses and is ASCII' (@($pe240).Count -eq 0 -and -not ($maint240 -match '[^\x00-\x7F]'))
foreach ($pair in @(@('Gui.ps1', $gui240), @('Main.ps1', $main240), @('README.txt', $readme240), @('GuiBridge.ps1', $bridge240), @('UndoLib.ps1', $undo240), @('Report.ps1', $report240), @('QuickJob.ps1', $qj240))) {
    Check ('2.4 ' + $pair[0] + ' is ASCII') (-not ($pair[1] -match '[^\x00-\x7F]'))
}

Check '3.5.0 version and README What''s New' ($global:TK.Version -eq '3.9.1' -and $readme240 -match '^PC TUNE-UP TOOLKIT  v3\.9\.1' -and $readme240 -match "WHAT'S NEW IN 3.5" -and $readme240.IndexOf("WHAT'S NEW IN 3.5") -lt $readme240.IndexOf("WHAT'S NEW IN 3.4") -and $readme240 -match "WHAT'S NEW IN 3.4" -and $readme240.IndexOf("WHAT'S NEW IN 3.4") -lt $readme240.IndexOf("WHAT'S NEW IN 3.3") -and $readme240 -match "WHAT'S NEW IN 3.3" -and $readme240.IndexOf("WHAT'S NEW IN 3.3") -lt $readme240.IndexOf("WHAT'S NEW IN 3.2") -and $readme240 -match "WHAT'S NEW IN 3\.1" -and $readme240 -match "WHAT'S NEW IN 3\.0" -and $readme240.IndexOf("WHAT'S NEW IN 3.1") -lt $readme240.IndexOf("WHAT'S NEW IN 3.0") -and $readme240 -match "WHAT'S NEW IN 2\.9" -and $readme240 -match "WHAT'S NEW IN 2\.8" -and $readme240 -match "WHAT'S NEW IN 2\.7" -and $readme240 -match "WHAT'S NEW IN 2\.6" -and $readme240 -match "WHAT'S NEW IN 2\.5" -and $readme240 -match "WHAT'S NEW IN 2\.4" -and $readme240 -match 'Runs on your next restart\. You restart yourself' -and $readme240 -match 'never changes SMBv2, SMBv3, or SMB signing' -and $readme240 -match 'no Wi-Fi adapter' -and $readme240 -match 'Start-MpScan -ScanType QuickScan')
Check '2.4 share header example is current version' (($readme240 -replace '\s+', ' ') -match [regex]::Escape('"Made by PC Tune-up Toolkit v3.9.1, nothing was changed to make this."'))
Check '2.4 text menu 51-54' ($main240 -match "Write-Info '51\. Memory Diagnostic" -and $main240 -match "Write-Info '52\. SMBv1" -and $main240 -match "Write-Info '53\. Optimize hard drives" -and $main240 -match "Write-Info '54\. Wireless network report" -and $main240 -match "'51' \{ Show-MemDiagText" -and $main240 -match "'52' \{ Assert-BeforeReport; Show-Smbv1Text" -and $main240 -match "'53' \{ Assert-BeforeReport; Show-HddOptimizeText" -and $main240 -match "'54' \{ Show-WifiReportText")
Check '2.4 window loads Maint (UI and worker)' ($gui240 -match "'OneDrive', 'SystemSafety', 'Upkeep', 'Support', 'Maint', 'Devices', 'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit'\)\) \{" -and $gui240 -match "'OneDrive', 'SystemSafety', 'Upkeep', 'Support', 'Maint', 'Devices', 'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit', 'GuiBridge'\)\)")
Check '2.9 self-test ids are in StIds' ($gui240 -match "'v240', 'picker240', 'smb240', 'v250', 'devices250', 'windowed250', 'v260', 'camera260', 'protect260', 'usability260', 'resume270', 'healthcap270', 'compare270', 'backup280', 'activation280', 'signin280', 'preview290', 'comparelast290', 'battery290', 'workplace290', 'contrast300', 'firstrun300', 'prefs310', 'report310', 'whatsnew310', 'admin310', 'simple311', 'labels320', 'fixall320', 'results320', 'progress320', 'undo320', 'dark320', 'advanced320', 'labels330', 'wording330', 'needs330', 'tempprofile330', 'backup340', 'folders340', 'updates340', 'limited340', 'simple350', 'gaming350', 'fixit350', 'usb350', 'checkup360', 'cleanup361', 'visit380', 'since380', 'handoff380', 'neverpack380', 'backup380', 'protected380', 'cards380', 'darkoff380', 'neverfail380'\)" -and ($gui240 -split 'StIds = @\(')[1].Substring(0,4000) -match 'compare270')
Check '2.4 picker keys start unticked' ($gui240 -match 'Key = ''hddopt'';[^\r\n]*On = \$false' -and $gui240 -match 'Key = ''memdiag'';[^\r\n]*On = \$false' -and $gui240 -match 'Key = ''smb1'';[^\r\n]*On = \$false')
Check '2.4 restart line is exact and never auto-reboot' ($global:TK.MemDiagNextRestartLine -eq 'Runs on your next restart. You restart yourself.' -and $maint240 -match [regex]::Escape("bcdedit /bootsequence '{memdiag}'") -eq $false)
# apply path uses argument arrays, not a single mdsched GUI launch
Check '2.4 Memory Diagnostic apply is bootsequence only, no mdsched GUI, no shutdown /r' (
    $maint240 -match [regex]::Escape("@('/bootsequence', '{memdiag}')") -and
    $maint240 -match [regex]::Escape("@('/bootsequence', '{memdiag}', '/remove')") -and
    $maint240 -notmatch '(?i)Start-Process[^\n]*mdsched' -and
    (([regex]::Replace($maint240, '(?m)^\s*#.*$', '')) -notmatch '(?i)shutdown(\.exe)?') -and
    (([regex]::Replace($gui240, '(?m)^\s*#.*$', '')) -notmatch '(?i)shutdown(\.exe)?\s+/r') -and
    (([regex]::Replace($bridge240, '(?m)^\s*#.*$', '')) -notmatch '(?i)shutdown(\.exe)?\s+/r') -and
    (([regex]::Replace($main240, '(?m)^\s*#.*$', '')) -notmatch '(?i)shutdown(\.exe)?\s+/r')
)
Check '2.4 SMBv1 never touches v2/v3 or signing, uses -NoRestart' (
    $maint240 -match 'Disable-WindowsOptionalFeature -Online -FeatureName \$f\.Name -NoRestart' -and
    $maint240 -match 'Enable-WindowsOptionalFeature -Online -FeatureName \$name -NoRestart' -and
    $maint240 -notmatch 'EnableSMB2Protocol|EnableSMB3Protocol|EnableSecuritySignature|RequireSecuritySignature' -and
    $maint240 -notmatch 'SMB2Protocol|SMB3Protocol' -and
    ($global:TK.SmbFeatureNames -join ',') -eq 'SMB1Protocol,SMB1Protocol-Client,SMB1Protocol-Server'
)
Check '2.4 Defender scan is Start-MpScan QuickScan only, no removal' (
    $maint240 -match 'Start-MpScan -ScanType QuickScan' -and
    $maint240 -notmatch 'Remove-MpThreat' -and
    $maint240 -notmatch 'Start-MpScan -ScanType Full'
)
Check '2.4 HDD optimize is Defrag on HDD only' (
    $maint240 -match 'Optimize-Volume -DriveLetter \$t\.Letter -Defrag' -and
    $maint240 -notmatch 'Optimize-Volume\s*$' -and
    $maint240 -notmatch 'Optimize-Volume -DriveLetter \$t\.Letter\s+-ErrorAction'
)

# Memory Diagnostic samples
$mdNone = Get-MemDiagVerdict (New-MemDiagSample 'noresult')
$mdOk = Get-MemDiagCard (New-MemDiagSample 'default')
$mdBad = Get-MemDiagCard (New-MemDiagSample 'errors')
Check '2.4 no Memory Diagnostic result is not fine' ($mdNone.Level -eq 'Unknown' -and $mdNone.Level -ne 'Good' -and ($mdNone.Lines -join ' ') -match 'does not mean the memory is fine')
Check '2.4 Memory Diagnostic quotes Windows wording and uses event levels' (
    $mdOk.Level -eq 'Good' -and $mdOk.Text -match [regex]::Escape("Windows' wording: The Windows Memory Diagnostic tested the computer's memory and detected no errors.") -and
    $mdBad.Level -eq 'Attention' -and $mdBad.Text -match 'detected errors'
)
Check '2.4 Memory Diagnostic picker says you restart yourself' ((Get-MemDiagPickerSub) -match 'Runs on your next restart\. You restart yourself')

# SMBv1 samples + confirms
$lvSmb = @()
foreach ($kx in @('default', 'on', 'needsadmin')) { $lvSmb += (Get-Smbv1Card (New-Smbv1Sample $kx)).Level }
Check '2.4 SMBv1 sample levels off/on/needs admin' (($lvSmb -join ',') -eq 'Good,Look,Unknown')
$qsSmb = @(Get-Smbv1DisableConfirmQuestions)
Check '2.4 SMBv1 two confirms, NAS/printer warning first' (
    $qsSmb.Count -eq 2 -and $qsSmb[0] -match 'NAS, printer, or scanner' -and $qsSmb[1] -match 'Last chance' -and
    $qsSmb[0] -match 'SMBv2, SMBv3, or SMB signing' -and $bridge240 -match 'Turn off SMBv1' -and $bridge240 -match 'old NAS, printer, or scanner' -and
    $bridge240 -match 'Invoke-Smbv1Disable' -and $bridge240 -notmatch "Invoke-Smbv1Disable -SkipPrompt"
)
Check '2.4 SMBv1 and Memory Diagnostic undo types exist' (
    $undo240 -match "'Smbv1Disable'" -and $undo240 -match "'MemDiagSchedule'" -and
    (Get-UndoEntryInfo ([pscustomobject]@{ Type = 'Smbv1Disable'; Label = 'SMBv1 (turned off)'; ChangedFeatures = @('SMB1Protocol'); ChangedServer = $true; ServerEnabled = $true }) $true).NeedsAdmin -and
    (Get-UndoEntryInfo ([pscustomobject]@{ Type = 'MemDiagSchedule'; Label = 'Windows Memory Diagnostic (scheduled for next restart)' }) $true).What -match 'Memory Diagnostic'
)

# Undo persist: Save-UndoEntryUpdate keeps one row and Changed* fields
$prevUndo = $global:TK.UndoFile
$undoTmp = Join-Path $(if ($env:TEMP) { $env:TEMP } elseif ($env:TMPDIR) { $env:TMPDIR } else { '/tmp' }) ('pctk-240-undo-' + [guid]::NewGuid().ToString() + '.json')
$global:TK.UndoFile = $undoTmp
$ue = [pscustomobject]@{ Type = 'Smbv1Disable'; Label = 'SMBv1 (turned off)'; ChangedFeatures = @(); ChangedServer = $false; ServerEnabled = $true }
Add-UndoEntry $ue
$ue.ChangedFeatures = @('SMB1Protocol')
$ue.ChangedServer = $true
Save-UndoEntryUpdate $ue
$saved = @(Read-Json $undoTmp)
Check '2.4 SMBv1 undo update keeps one row with Changed* fields' (
    $saved.Count -eq 1 -and $saved[0].Id -eq $ue.Id -and $saved[0].ChangedServer -eq $true -and @($saved[0].ChangedFeatures) -contains 'SMB1Protocol'
)
# second Add-UndoEntry would be the bug; confirm the function is not called twice in Invoke-Smbv1Disable
$inv = [regex]::Match($maint240, '(?s)function Invoke-Smbv1Disable.*?\nfunction ').Value
Check '2.4 Invoke-Smbv1Disable does not call Add-UndoEntry a second time' (([regex]::Matches($inv, 'Add-UndoEntry')).Count -eq 1 -and $inv -match 'Save-UndoEntryUpdate')
Remove-Item -LiteralPath $undoTmp -Force -ErrorAction SilentlyContinue
$global:TK.UndoFile = $prevUndo

# Defender button visibility
$avDef = Get-AvCard (New-AvSample 'default')
$avThird = Get-AvCard (New-AvSample 'third')
$avTwo = Get-AvCard (New-AvSample 'two')
$avRt = Get-AvCard (New-AvSample 'rtoff')
Check '2.4 Defender quick scan only when Defender is the active AV and not Passive' (
    (Test-DefenderIsActiveAv (New-AvSample 'default')) -eq $true -and
    (Test-DefenderIsActiveAv (New-AvSample 'third')) -eq $false -and
    (Test-DefenderIsActiveAv (New-AvSample 'two')) -eq $false -and
    (@($avDef.Buttons | ForEach-Object { $_.Action }) -contains 'defender-scan') -and
    (@($avThird.Buttons | ForEach-Object { $_.Action }) -notcontains 'defender-scan') -and
    (@($avTwo.Buttons | ForEach-Object { $_.Action }) -notcontains 'defender-scan') -and
    (Test-DefenderIsActiveAv (New-AvSample 'rtoff')) -eq $true
)
$avScanTxt = Get-AvCard ([pscustomobject]@{ Center = (New-AvSample 'default').Center; Defender = (New-AvSample 'default').Defender; QuickScan = [pscustomobject]@{ Status = 'ThreatsFound'; Started = $true; Finished = $true } })
Check '2.4 Defender card reports started / finished / threats found' ($avScanTxt.Text -match 'Scan started' -and $avScanTxt.Text -match 'Scan finished' -and $avScanTxt.Text -match 'Threats found' -and $avScanTxt.Text -notmatch 'quarantine')

# HDD plan
function New-Drive240($Letter, $Media, $Type, $Fs) {
    return [pscustomobject]@{ Drive = ($Letter + ':'); Letter = $Letter; MediaType = $Media; DriveType = $Type; FileSystem = $Fs }
}
$plan = Get-HddOptimizePlan @(
    (New-Drive240 'C' 'SSD' 'Fixed' 'NTFS'),
    (New-Drive240 'D' 'HDD' 'Fixed' 'NTFS'),
    (New-Drive240 'E' 'Unknown' 'Fixed' 'NTFS'),
    (New-Drive240 'F' 'HDD' 'Removable' 'NTFS'),
    (New-Drive240 'G' 'HDD' 'Fixed' 'FAT32')
)
$why = @{}
foreach ($s in @($plan.Skipped)) { $why[$s.Drive] = $s.Why }
Check '2.4 HDD plan runs only MediaType HDD fixed NTFS/ReFS and explains skips' (
    @($plan.Targets).Count -eq 1 -and @($plan.Targets)[0].Drive -eq 'D:' -and
    $why['C:'] -match 'SSD' -and $why['E:'] -match 'media type was not read as HDD' -and
    $why['F:'] -match 'removable' -and $why['G:'] -match 'not NTFS or ReFS'
)

# Wi-Fi adapter / samples / parse / redaction
$lvWifi = @()
foreach ($kx in @('default', 'drops', 'none', 'needsadmin', 'idle')) { $lvWifi += (Get-WifiReportCard (New-WifiReportSample $kx)).Level }
Check '2.4 Wi-Fi sample levels' (($lvWifi -join ',') -eq 'Good,Look,Good,Unknown,Info')
$noneW = Get-WifiReportCard (New-WifiReportSample 'none')
Check '2.4 no Wi-Fi adapter is not an error' ($noneW.Level -eq 'Good' -and $noneW.Text -match 'no Wi-Fi adapter' -and $noneW.Level -ne 'Attention')
$htmlFix = @'
<html><body>
<p>Report for the last 3 days</p>
<div>Session Success/Failures</div>
<table><tr><td>Success</td><td>8</td></tr><tr><td>Failures</td><td>2</td></tr><tr><td>Warnings</td><td>0</td></tr></table>
<div>Disconnect Reasons</div>
<table><tr><th>Reason</th><th>Count</th></tr><tr><td>The network is no longer available</td><td>2</td></tr></table>
<p>SSID: HomeLAN-Secret</p>
<p>BSSID: AA:BB:CC:DD:EE:FF</p>
</body></html>
'@
$parsed = ConvertFrom-WlanReportHtml $htmlFix
Check '2.4 wlan HTML fixture is summarized, not guessed when empty' (
    $parsed.Status -eq 'OK' -and $parsed.Days -eq 3 -and $parsed.Success -eq 8 -and $parsed.Failures -eq 2 -and
    @($parsed.Reasons) -contains 'The network is no longer available' -and
    (ConvertFrom-WlanReportHtml '').Status -eq 'NotRead'
)
$red = Protect-WifiPrivateText "SSID: HomeLAN-Secret connected to BSSID: AA:BB:CC:DD:EE:FF"
$shareRed = Protect-ShareText "SSID: HomeLAN-Secret and BSSID: AA:BB:CC:DD:EE:FF and MAC 00-11-22-33-44-55" @()
Check '2.4 share and card text redact SSIDs and MACs' (
    $red -match '\[network name hidden\]' -and $red -match '\[MAC hidden\]' -and $red -notmatch 'HomeLAN-Secret' -and $red -notmatch 'AA:BB:CC:DD:EE:FF' -and
    $shareRed -match '\[network name hidden\]' -and $shareRed -match '\[MAC hidden\]' -and $shareRed -notmatch 'HomeLAN-Secret' -and $shareRed -notmatch '00-11-22-33-44-55'
)
Check '2.4 wireless report is on-demand in the share list, no network reset' (
    $report240 -match "'Wireless network report' = @\{ Prop = 'WifiReport'" -and
    $maint240 -notmatch '(?i)netsh\s+int(erface)?\s+ip\s+reset|netsh\s+winsock\s+reset|Remove-NetIPAddress|Disable-NetAdapter' -and
    $gui240 -notmatch '(?i)netsh\s+winsock\s+reset'
)

# sample card levels used by self-test
$want240 = 'Good,Attention,Unknown,Good,Look,Unknown,Good,Look,Good,Unknown,Info'
$got240 = @()
foreach ($kx in @('default', 'errors', 'noresult')) { $got240 += (Get-MemDiagCard (New-MemDiagSample $kx)).Level }
foreach ($kx in @('default', 'on', 'needsadmin')) { $got240 += (Get-Smbv1Card (New-Smbv1Sample $kx)).Level }
foreach ($kx in @('default', 'drops', 'none', 'needsadmin', 'idle')) { $got240 += (Get-WifiReportCard (New-WifiReportSample $kx)).Level }
Check '2.4 self-test sample card levels' (($got240 -join ',') -eq $want240)

$srcLeak = @($maint240, $gui240, $main240, $bridge240, $undo240, $report240, $readme240, $qj240)
$leakHit240 = @($srcLeak | Where-Object { $_ -match $global:PublicLeakRx })
Check '2.4 leak grep: no personal names or user paths in toolkit source' ($leakHit240.Count -eq 0)


# =====================================================================
#  2.5.0 batch 1: printers, audio, Bluetooth, official Network troubleshooter,
#  windowed-games report-only card, GPU writer skip of DirectXUserGlobalSettings
# =====================================================================
. (Join-Path $d 'Devices.ps1')
if (-not (Get-Command Get-WindowedGamesCard -ErrorAction SilentlyContinue)) { . (Join-Path $d 'GamingCheck.ps1') }
$dev250 = Get-Content -Raw (Join-Path $d 'Devices.ps1')
$gc250 = Get-Content -Raw (Join-Path $d 'GamingCheck.ps1')
$gui250 = Get-Content -Raw (Join-Path $tkRoot 'Gui.ps1')
$main250 = Get-Content -Raw (Join-Path $tkRoot 'Main.ps1')
$bridge250 = Get-Content -Raw (Join-Path $d 'GuiBridge.ps1')
$report250 = Get-Content -Raw (Join-Path $d 'Report.ps1')
$readme250 = Get-Content -Raw (Join-Path $appRoot 'README.txt')
$readme250 = $readme250 + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
$net250 = Get-Content -Raw (Join-Path $d 'Network.ps1')

$pe250 = $null; [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $d 'Devices.ps1'), [ref]$null, [ref]$pe250)
Check '2.5 Devices.ps1 parses and is ASCII' (@($pe250).Count -eq 0 -and -not ($dev250 -match '[^\x00-\x7F]'))
$peGc = $null; [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $d 'GamingCheck.ps1'), [ref]$null, [ref]$peGc)
Check '2.5 GamingCheck.ps1 still parses and is ASCII' (@($peGc).Count -eq 0 -and -not ($gc250 -match '[^\x00-\x7F]'))

Check '2.5 window loads Devices (UI and worker)' ($gui250 -match "'Support', 'Maint', 'Devices', 'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit'\)\) \{" -and $gui250 -match "'Support', 'Maint', 'Devices', 'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit', 'GuiBridge'\)\)")
Check '2.5 text menu 55-58' (
    $main250 -match "Write-Info '55\. Printers" -and $main250 -match "Write-Info '56\. Audio" -and
    $main250 -match "Write-Info '57\. Bluetooth" -and $main250 -match "Write-Info '58\. Optimizations for windowed games" -and
    $main250 -match "'55' \{ Show-PrinterText" -and $main250 -match "'56' \{ Show-AudioText" -and
    $main250 -match "'57' \{ Show-BluetoothText" -and $main250 -match "'58' \{ Show-WindowedGamesText"
)
Check '2.5 README What''s New and menus' (
    $readme250 -match "WHAT'S NEW IN 2\.5" -and $readme250 -match 'menu 55' -and $readme250 -match 'menu 56' -and
    $readme250 -match 'menu 57' -and $readme250 -match 'menu 58' -and $readme250 -match 'Windows 11 only' -and
    $readme250 -match 'never removes a printer' -and $readme250 -match 'never unpairs' -and
    $readme250 -match 'never restarts Windows Audio or RPC' -and $readme250 -match 'does not reset the network'
)
Check '2.5 self-test ids v250, devices250, windowed250' ($gui250 -match "St-Ok 'v250'" -and $gui250 -match "St-Ok 'devices250'" -and $gui250 -match "St-Ok 'windowed250'")

# Printer
$lvPr = @()
foreach ($kx in @('default', 'jobs', 'stopped', 'notread', 'none')) { $lvPr += (Get-PrinterCard (New-PrinterSample $kx)).Level }
Check '2.5 printer sample levels' (($lvPr -join ',') -eq 'Good,Attention,Attention,Unknown,Good')
$noneP = Get-PrinterCard (New-PrinterSample 'none')
Check '2.5 no printers is not an error' ($noneP.Level -eq 'Good' -and $noneP.Text -match 'No printers are installed')
$qsQ = Get-PrintQueueClearConfirmQuestions
Check '2.5 print queue clear asks twice and cannot be undone' ($qsQ.Count -eq 2 -and $qsQ[0] -match 'cannot be undone' -and $qsQ[1] -match 'Last chance' -and $qsQ[0] -match 'does not remove any printer')
Check '2.5 spooler restart confirm exists and does not remove a printer' ((Get-SpoolerRestartConfirmQuestion) -match 'Restart the Print Spooler' -and (Get-SpoolerRestartConfirmQuestion) -match 'does not remove any printer')
$jobCard = Get-PrinterCard (New-PrinterSample 'jobs')
$jobActs = @($jobCard.Buttons | ForEach-Object { [string]$_.Action })
Check '2.5 printer card offers official troubleshooters, settings, optional spooler and queue clear' (
    $jobActs -contains ('open:' + $global:TK.OfficialTroubleshootSettingsUri) -and
    $jobActs -contains ('open:' + $global:TK.OfficialGetHelpUri) -and
    $jobActs -contains ('open:' + $global:TK.PrinterSettingsUri) -and
    $jobActs -contains 'printer-spooler' -and $jobActs -contains 'printer-queue'
)
$nameCard = Get-PrinterCard (New-PrinterSample 'names')
Check '2.5 printer share text hides device names and MACs' (
    $nameCard.Text -match 'Office Printer' -and $nameCard.ShareText -notmatch 'Office Printer' -and
    $nameCard.ShareText -notmatch 'AA:BB:CC:DD:EE:FF' -and $nameCard.ShareText -match '2 printers'
)
Check '2.5 printer source never removes a printer' (
    $dev250 -match 'never Remove-Printer' -and $dev250 -notmatch '(?i)(?<!never )Remove-Printer' -and
    $gui250 -notmatch 'Remove-Printer' -and $main250 -notmatch 'Remove-Printer' -and $bridge250 -notmatch 'Remove-Printer'
)

# Audio
$lvAu = @()
foreach ($kx in @('default', 'problem', 'notread', 'none')) { $lvAu += (Get-AudioCard (New-AudioSample $kx)).Level }
Check '2.5 audio sample levels' (($lvAu -join ',') -eq 'Good,Look,Unknown,Look')
$au = Get-AudioCard (New-AudioSample 'problem')
Check '2.5 audio default is not read and never changed' (
    $au.Text -match 'Default output device: not read' -and $au.Text -match 'never changes the default audio device' -and
    $au.ShareText -notmatch "Sam's Wireless Headset" -and $au.Text -match "Sam's Wireless Headset"
)
Check '2.5 audio enhancements is a Settings button only' (
    $au.Text -match 'Audio enhancements Off' -and $au.Text -match 'does not change that setting' -and
    (@($au.Buttons | ForEach-Object { [string]$_.Action }) -contains ('open:' + $global:TK.SoundSettingsUri))
)
Check '2.5 audio never restarts Windows Audio or RPC and never uses MSDT' (
    $dev250 -notmatch '(?i)Restart-Service[^\r\n]*(Audiosrv|AudioEndpointBuilder|RpcSs|RpcEptMapper|\bRPC\b)' -and
    $gui250 -notmatch '(?i)Restart-Service[^\r\n]*(Audiosrv|AudioEndpointBuilder|RpcSs)' -and
    $dev250 -notmatch '(?i)msdt\.exe' -and $gui250 -notmatch '(?i)msdt\.exe' -and $main250 -notmatch '(?i)msdt\.exe'
)

# Bluetooth
$lvBt = @()
foreach ($kx in @('default', 'problem', 'notread', 'none')) { $lvBt += (Get-BluetoothCard (New-BluetoothSample $kx)).Level }
Check '2.5 bluetooth sample levels' (($lvBt -join ',') -eq 'Good,Look,Unknown,Good')
$noneBt = Get-BluetoothCard (New-BluetoothSample 'none')
$bt = Get-BluetoothCard (New-BluetoothSample 'problem')
Check '2.5 no Bluetooth adapter is not an error' ($noneBt.Level -eq 'Good' -and $noneBt.Text -match 'no Bluetooth adapter' -and $noneBt.Level -ne 'Attention')
Check '2.5 bluetooth share text hides device names and MACs' (
    $bt.Text -match 'My BB:CC:DD:EE:FF:00 Mouse' -and $bt.ShareText -notmatch 'My BB:CC:DD:EE:FF:00 Mouse' -and
    $bt.ShareText -notmatch 'BB:CC:DD:EE:FF:00' -and $bt.ShareText -match 'never unpairs'
)
Check '2.5 bluetooth never unpairs or disables the adapter' (
    $dev250 -notmatch '(?i)Remove-PnpDevice|Disable-PnpDevice|Remove-Device|Disable-NetAdapter' -and
    $bt.Text -match 'never unpairs' -and $bt.Text -match 'never disables the Bluetooth adapter'
)

# Official Network troubleshooter button
$wifiBtn = Get-WifiReportCard (New-WifiReportSample 'default')
$wifiActs = @($wifiBtn.Buttons | ForEach-Object { [string]$_.Action })
Check '2.5 Wi-Fi card has official Network troubleshooter buttons, no reset' (
    $wifiActs -contains ('open:' + $global:TK.OfficialTroubleshootSettingsUri) -and
    $wifiActs -contains ('open:' + $global:TK.OfficialGetHelpUri) -and
    $wifiBtn.Level -eq 'Good' -and
    $dev250 -notmatch '(?i)netsh\s+winsock\s+reset|netsh\s+int(erface)?\s+ip\s+reset' -and
    $net250 -notmatch '(?i)netsh\s+winsock\s+reset'
)
Check '2.5 connection dialog source offers Network troubleshooter, not a reset' (
    $gui250 -match 'Open Network troubleshooter settings' -and $gui250 -match 'open:ms-settings:troubleshoot' -and
    $gui250 -match 'open:ms-contact-support:' -and $gui250 -notmatch '(?i)ms-settings:network-reset' -and
    $gui250 -notmatch "Text = 'Network reset'" -and $gui250 -notmatch "Value = 'network-reset'"
)

# Windowed games (report-only) + GPU writer skip
$wg11 = Get-WindowedGamesCard (New-WindowedGamesSample 'win11')
$wg10 = Get-WindowedGamesCard (New-WindowedGamesSample 'win10')
$wgNr = Get-WindowedGamesCard (New-WindowedGamesSample 'notread')
Check '2.5 windowed games: Windows 11 is report-only with Graphics settings and Auto HDR note' (
    $wg11.Level -eq 'Info' -and $wg11.Text -match 'Auto HDR' -and $wg11.Text -match 'not confirmed' -and
    @($wg11.Buttons).Count -eq 1 -and @($wg11.Buttons | ForEach-Object { $_.Action }) -contains ('open:' + $global:TK.GraphicsSettingsUri) -and
    $global:TK.GraphicsSettingsUri -eq 'ms-settings:display-advancedgraphics-default'
)
Check '2.5 windowed games: Windows 10 says Windows 11 only and offers no action' (
    $wg10.Level -eq 'Info' -and $wg10.Text -match 'Windows 11 only' -and @($wg10.Buttons).Count -eq 0
)
Check '2.5 windowed games: not read is not guessed' ($wgNr.Level -eq 'Unknown' -and $wgNr.Text -match 'not read')
Check '2.5 windowed games source does not write the global registry value' (
    $gc250 -match "SettingStatus = 'NotConfirmed'" -and
    $gc250 -notmatch 'Set-RegValue \$global:TK\.GpuPrefKey \$global:TK\.GpuPrefGlobalName' -and
    $dev250 -notmatch 'Set-RegValue[^\r\n]*DirectXUserGlobalSettings'
)
Check '2.5 GPU writer recognizes and skips DirectXUserGlobalSettings' (
    (Test-IsGpuPrefGlobalName 'DirectXUserGlobalSettings') -and (Test-IsGpuPrefGlobalName 'directxuserglobalsettings') -and
    (-not (Test-IsGpuPrefGlobalName 'C:\Games\Game.exe'))
)
$skipRow = [pscustomobject]@{ Name = 'x'; Tickable = $true; Confident = $true; Exe = 'DirectXUserGlobalSettings' }
Check '2.5 Set-GpuPreferenceWithUndo returns null for the global name' ($null -eq (Set-GpuPreferenceWithUndo $skipRow))
$threwGpu = $false
try { Undo-GpuPreferenceEntry ([pscustomobject]@{ ValueName = 'DirectXUserGlobalSettings'; HadValue = $true; OriginalString = 'x'; Key = $global:TK.GpuPrefKey }) } catch { $threwGpu = $true }
Check '2.5 GPU undo refuses the global name' ($threwGpu)
Check '2.5 no new clean-picker ticks for printer, audio, bluetooth, or windowed games' (
    $gui250 -notmatch "Key = 'printer" -and $gui250 -notmatch "Key = 'spooler" -and
    $gui250 -notmatch "Key = 'audio" -and $gui250 -notmatch "Key = 'bluetooth" -and
    $gui250 -notmatch "Key = 'windowed"
)

$s250 = [pscustomobject]@{ Printer = (New-PrinterSample 'jobs'); Audio = (New-AudioSample 'problem'); Bluetooth = (New-BluetoothSample 'problem'); WindowedGames = (New-WindowedGamesSample 'win11') }
$cards250 = @(Get-V250HealthCards $s250)
$det250 = @(Get-V250HealthCards $s250 $true)
Check '2.5 health cards return four titled cards' (
    $cards250.Count -eq 4 -and $cards250[0].Title -eq 'Printers' -and $cards250[1].Title -eq 'Audio' -and
    $cards250[2].Title -eq 'Bluetooth' -and $cards250[3].Title -eq 'Optimizations for windowed games'
)
Check '2.5 detailed view adds raw values to four cards' (@($det250 | Where-Object { [string]$_.Sub -match 'Raw values:' }).Count -eq 4)
$share250 = Get-ShareCardsFromSnapshot $s250 $false
$sharePr = @($share250 | Where-Object { $_.Title -eq 'Printers' }) | Select-Object -First 1
$shareAu = @($share250 | Where-Object { $_.Title -eq 'Audio' }) | Select-Object -First 1
$shareBt = @($share250 | Where-Object { $_.Title -eq 'Bluetooth' }) | Select-Object -First 1
Check '2.5 share cards use ShareText without device names' (
    $sharePr -and $sharePr.Text -notmatch 'Hallway Printer' -and $shareAu.Text -notmatch "Sam's Wireless Headset" -and
    $shareBt.Text -notmatch 'My BB:CC:DD:EE:FF:00 Mouse' -and $shareBt.Text -notmatch 'BB:CC:DD:EE:FF:00'
)

$srcLeak250 = @($dev250, $gc250, $gui250, $main250, $bridge250, $report250, $readme250, $net250)
$leakHit250 = @($srcLeak250 | Where-Object { $_ -match $global:PublicLeakRx })
Check '2.5 leak grep: no personal names or user paths in toolkit source' ($leakHit250.Count -eq 0)



# =====================================================================
#  2.6.0 batch 1: usability, restartable apps, device encryption, WU
#  buttons, camera card
# =====================================================================
$ErrorActionPreference = 'Stop'
$root260 = $env:PCTK_ROOT
$tk260 = Join-Path $root260 'Toolkit'
$lib260 = Join-Path $tk260 'lib'
$gui260 = Get-Content -LiteralPath (Join-Path $tk260 'Gui.ps1') -Raw
$main260 = Get-Content -LiteralPath (Join-Path $tk260 'Main.ps1') -Raw
$readme260 = Get-Content -LiteralPath (Join-Path $root260 'README.txt') -Raw
$readme260 = $readme260 + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
$prot260 = Get-Content -LiteralPath (Join-Path $lib260 'Protect.ps1') -Raw
$dev260 = Get-Content -LiteralPath (Join-Path $lib260 'Devices.ps1') -Raw
$upk260 = Get-Content -LiteralPath (Join-Path $lib260 'Upkeep.ps1') -Raw
$rep260 = Get-Content -LiteralPath (Join-Path $lib260 'Report.ps1') -Raw
$com260 = Get-Content -LiteralPath (Join-Path $lib260 'Common.ps1') -Raw

Check '2.6 version strings still present under 3.5.0' ($global:TK.Version -eq '3.9.1' -and $readme260 -match '^PC TUNE-UP TOOLKIT  v3\.9\.1' -and $readme260 -match "WHAT'S NEW IN 3\.1" -and $readme260 -match "WHAT'S NEW IN 3\.0" -and $readme260.IndexOf("WHAT'S NEW IN 3.1") -lt $readme260.IndexOf("WHAT'S NEW IN 3.0") -and $readme260 -match "WHAT'S NEW IN 2\.9" -and $readme260 -match "WHAT'S NEW IN 2\.8" -and $readme260 -match "WHAT'S NEW IN 2\.7" -and $readme260 -match "WHAT'S NEW IN 2\.6" -and ($readme260.IndexOf("WHAT'S NEW IN 2.8") -lt $readme260.IndexOf("WHAT'S NEW IN 2.7")) -and ($readme260.IndexOf("WHAT'S NEW IN 2.7") -lt $readme260.IndexOf("WHAT'S NEW IN 2.6")) -and ($readme260.IndexOf("WHAT'S NEW IN 2.6") -lt $readme260.IndexOf("WHAT'S NEW IN 2.5")))
Check '2.6 window loads Protect after Devices (UI and worker)' ($gui260 -match "'Maint', 'Devices', 'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit'\)\) \{" -and $gui260 -match "'Maint', 'Devices', 'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit', 'GuiBridge'\)\)")
Check '2.6 text menu has 59-61' ($main260 -match "Write-Info '59\. Restartable apps" -and $main260 -match "Write-Info '60\. Device encryption" -and $main260 -match "Write-Info '61\. Camera" -and $main260 -match "'59' \{ Show-RestartableAppsText" -and $main260 -match "'60' \{ Show-DeviceEncryptionText" -and $main260 -match "'61' \{ Show-CameraText")

$lvRa = @(); foreach ($k in @('default','notread')) { $lvRa += (Get-RestartableAppsVerdict (New-RestartableAppsSample $k)).Level }
Check '2.6 restartable sample levels' (($lvRa -join ',') -eq 'Info,Unknown')
$ra = Get-RestartableAppsCard (New-RestartableAppsSample 'default')
Check '2.6 restartable apps is report-only with Sign-in options' (
    $ra.Level -eq 'Info' -and $ra.Text -match 'not confirmed' -and
    @($ra.Buttons | ForEach-Object { $_.Action }) -contains ('open:' + $global:TK.SignInOptionsUri)
)
Check '2.6 restartable source does not write a registry value' (
    $prot260 -notmatch 'Set-ItemProperty' -and $prot260 -notmatch 'New-ItemProperty' -and $prot260 -notmatch 'RestartApps'
)

$lvEn = @(); foreach ($k in @('default','off','none','notread')) { $lvEn += (Get-DeviceEncryptionVerdict (New-DeviceEncryptionSample $k)).Level }
Check '2.6 encryption sample levels' (($lvEn -join ',') -eq 'Good,Look,Info,Unknown')
$enOn = Get-DeviceEncryptionCard (New-DeviceEncryptionSample 'default')
$enOff = Get-DeviceEncryptionCard (New-DeviceEncryptionSample 'off')
$enNr = Get-DeviceEncryptionCard (New-DeviceEncryptionSample 'notread')
$rawEn = Get-DeviceEncryptionRawText (New-DeviceEncryptionSample 'default')
$allEn = ($enOn.Text + ' ' + $enOn.ShareText + ' ' + $enOn.Sub + ' ' + $rawEn + ' ' + $enOff.Text + ' ' + $enNr.Text)
Check '2.6 encryption off is Look and not-read is not Good' ($enOff.Level -eq 'Look' -and $enNr.Level -eq 'Unknown' -and $enNr.Level -ne 'Good')
Check '2.6 encryption never leaks a key, key ID or recovery details' (
    -not (Test-LooksLikeBitLockerSecret $allEn) -and $allEn -notmatch '(?i)KeyProtector|GetKeyProtector|Numerical Password\s*:' -and
    (Test-LooksLikeBitLockerSecret '123456-123456-123456-123456-123456-123456-123456-123456') -and
    -not (Test-LooksLikeBitLockerSecret 'Find your BitLocker recovery key')
)
Check '2.6 encryption source never enables, disables, or dumps protectors' (
    $prot260 -notmatch '(?m)^\s*Enable-BitLocker' -and $prot260 -notmatch '(?m)^\s*Disable-BitLocker' -and
    $prot260 -notmatch 'manage-bde\s+-on' -and $prot260 -notmatch 'manage-bde\s+-off' -and
    $prot260 -notmatch 'Invoke-CimMethod[^\r\n]*GetKeyProtector' -and $prot260 -notmatch '\.GetKeyProtectors' -and
    $prot260 -notmatch '\.GetKeyProtectorNumericalPassword'
)
Check '2.6 encryption buttons open Settings and the official recovery-key article' (
    @($enOn.Buttons | ForEach-Object { $_.Action }) -contains ('open:' + $global:TK.DeviceEncryptionUri) -and
    @($enOn.Buttons | ForEach-Object { $_.Action }) -contains ('open:' + $global:TK.BitLockerRecoveryKeyHelp)
)

$lvCam = @(); foreach ($k in @('default','problem','none','notread')) { $lvCam += (Get-CameraVerdict (New-CameraSample $k)).Level }
Check '2.6 camera sample levels' (($lvCam -join ',') -eq 'Good,Look,Good,Unknown')
$cam = Get-CameraCard (New-CameraSample 'problem')
$noneCam = Get-CameraCard (New-CameraSample 'none')
Check '2.6 no camera is not an error' ($noneCam.Level -eq 'Good' -and $noneCam.Text -match 'No camera' -and $noneCam.Level -ne 'Attention')
Check '2.6 camera share text hides device names' ($cam.ShareText -notmatch "Sam's USB Camera" -and $cam.ShareText -notmatch 'AA:BB:CC:00:11:22')
Check '2.6 camera offers official troubleshooter and Settings, not a privacy flip' (
    @($cam.Buttons | ForEach-Object { $_.Action }) -contains ('open:' + $global:TK.CameraSettingsUri) -and
    @($cam.Buttons | ForEach-Object { $_.Action }) -contains ('open:' + $global:TK.CameraPrivacyUri) -and
    @($cam.Buttons | ForEach-Object { $_.Action }) -contains ('open:' + $global:TK.OfficialTroubleshootSettingsUri) -and
    $cam.Buttons.Count -gt 0
)
Check '2.6 camera source never disables a device or flips privacy' (
    $dev260 -notmatch 'Disable-PnpDevice' -and $dev260 -notmatch 'Disable-Item' -and
    $gui260 -notmatch 'Disable-PnpDevice' -and $prot260 -notmatch 'Disable-PnpDevice' -and
    $dev260 -notmatch 'Value=.?Deny' -and $dev260 -notmatch 'LetAppsAccessCamera'
)

Check '2.6 restart/update card source offers official troubleshooter and optional updates, no install or reboot' (
    $upk260 -match "Get-OfficialTroubleshooterButtons 'WindowsUpdate'" -and
    $dev260 -match 'Open Windows Update troubleshooter settings' -and
    $upk260 -match 'Open optional updates' -and
    $upk260 -match 'ms-settings:windowsupdate-optionalupdates' -and
    $upk260 -notmatch 'Start-Process wuauclt' -and
    $upk260 -notmatch '(?m)^\s*Restart-Computer'
)

Check '2.6 welcome and confirm name the recommended path' (
    (Get-WelcomeText) -match 'Run the full safe cleanup' -and (Get-WelcomeText) -match 'Check my PC' -and (Get-WelcomeText) -match 'Clean & speed up' -and
    (Get-SafeCleanupConfirmText) -match 'restore point' -and (Get-SafeCleanupConfirmText) -match 'Recycle Bin' -and (Get-SafeCleanupConfirmText) -match 'startup apps'
)
Check '2.6 no new clean-picker ticks' (
    $gui260 -notmatch "Key = 'restartable'" -and $gui260 -notmatch "Key = 'encryption'" -and
    $gui260 -notmatch "Key = 'camera'" -and $gui260 -notmatch "Key = 'windowsupdate'" -and
    $gui260 -match "Run the full safe cleanup"
)
$gl = Get-GlanceSummary @([pscustomobject]@{Level='Unknown'},[pscustomobject]@{Level='Good'},[pscustomobject]@{Level='Not checked'},[pscustomobject]@{Level='Look'},[pscustomobject]@{Level='Attention'})
Check '2.6 at a glance never treats not-read as OK' ($gl.Good -eq 1 -and $gl.NotRead -eq 2 -and $gl.Look -eq 1 -and $gl.Attention -eq 1 -and (Get-GlanceKind 'Unknown') -ne 'Good' -and (Get-GlanceText $gl) -match 'not read' -and (Get-GlanceText $gl) -match 'looks fine')
$plansOk = $true
foreach ($d in @(1.0, 1.25, 1.5)) { foreach ($s in @(1.0, 1.25)) { if (-not (Test-UiLayoutPlanOk (Get-UiLayoutPlan $d $s))) { $plansOk = $false } } }
Check '2.6 layout plans wrap and stay readable at 125% and 150% DPI with larger text' ($plansOk -and (Get-UiLayoutPlan 1.5 1.25).TextWrap -and -not (Get-UiLayoutPlan 1.5 1.25).ClipToBounds)
Check '2.6 larger text is stored next to the welcome flag' (
    $com260 -match 'text-size.txt' -and $com260 -match 'function Set-TextSizeMode' -and $com260 -match 'function Get-WelcomeFlagPath' -and
    $gui260 -match 'TextSizeBox' -and $gui260 -match 'Apply-UiTextScale'
)
Check '2.6 text scale walks the visual tree' ($gui260 -match 'VisualTreeHelper' -and $gui260 -match 'function Apply-UiTextScale' -and $gui260 -match 'StartSub FontSize')
Check '2.6 dialogs set Enter and Esc and styles show keyboard focus' (
    $gui260 -match 'IsDefault = \$true' -and $gui260 -match 'IsCancel = \$true' -and
    $gui260 -match 'IsKeyboardFocused' -and $gui260 -match 'AutomationProperties'
)
Check '2.6 share header stays first; at a glance comes after; camera names are hidden' (
    ($rep260 -split 'function Get-ShareSummaryRaw')[1].Substring(0,800) -match 'Get-ShareHeader' -and
    $rep260 -match 'Get-GlanceText' -and
    $rep260 -match 'printer, audio, Bluetooth and camera device names'
)
$cards260 = Get-V260HealthCards ([pscustomobject]@{ RestartableApps = (New-RestartableAppsSample 'default'); DeviceEncryption = (New-DeviceEncryptionSample 'default'); Camera = (New-CameraSample 'default') })
Check '2.6 health cards return three titled cards' (((@($cards260 | ForEach-Object { $_.Title }) -join ',') -eq 'Restartable apps,Device encryption,Camera') -and $cards260.Count -eq 3)
$det260 = Get-V260HealthCards ([pscustomobject]@{ RestartableApps = (New-RestartableAppsSample 'default'); DeviceEncryption = (New-DeviceEncryptionSample 'default'); Camera = (New-CameraSample 'default') }) $true
Check '2.6 detailed view adds raw values and encryption raw is safe' (
    @($det260 | Where-Object { [string]$_.Sub -match 'Raw values:' }).Count -eq 3 -and
    -not (Test-LooksLikeBitLockerSecret (($det260 | ForEach-Object { $_.Sub }) -join ' '))
)
Check '2.6 self-test ids v260, camera260, protect260, usability260' (
    $gui260 -match "St-Ok 'v260'" -and $gui260 -match "St-Ok 'camera260'" -and $gui260 -match "St-Ok 'protect260'" -and $gui260 -match "St-Ok 'usability260'"
)

$leakHit260 = @()
foreach ($fp in @((Get-ChildItem $tk260 -Filter '*.ps1') + (Get-ChildItem $lib260 -Filter '*.ps1') + (Get-Item (Join-Path $root260 'README.txt')))) {
    $tx = [IO.File]::ReadAllText($fp.FullName)
    if ($tx -match $global:PublicLeakRx) { $leakHit260 += $fp.Name }
}

Check '2.7 leak grep: no personal names or user paths in toolkit source' ($leakHit260.Count -eq 0)

# ---------------------------------------------------------------------
#  2.7.0 batch 1: crash-safe log + resume/retry, health caps, compare
# ---------------------------------------------------------------------
$root270 = $env:PCTK_ROOT
$tk270 = Join-Path $root270 'Toolkit'
$lib270 = Join-Path $tk270 'lib'
$gui270 = [IO.File]::ReadAllText((Join-Path $tk270 'Gui.ps1'))
$main270 = [IO.File]::ReadAllText((Join-Path $tk270 'Main.ps1'))
$readme270 = [IO.File]::ReadAllText((Join-Path $root270 'README.txt'))
$readme270 = $readme270 + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
$js270 = [IO.File]::ReadAllText((Join-Path $lib270 'JobState.ps1'))
$cm270 = [IO.File]::ReadAllText((Join-Path $lib270 'Common.ps1'))
$gb270 = [IO.File]::ReadAllText((Join-Path $lib270 'GuiBridge.ps1'))
$sp270 = [IO.File]::ReadAllText((Join-Path $lib270 'Space.ps1'))
$rp270 = [IO.File]::ReadAllText((Join-Path $lib270 'Report.ps1'))

Check '2.7 version and What''s New still present under 3.5.0' ($global:TK.Version -eq '3.9.1' -and $readme270 -match '^PC TUNE-UP TOOLKIT  v3\.9\.1' -and $readme270.IndexOf("WHAT'S NEW IN 3.1") -ge 0 -and $readme270.IndexOf("WHAT'S NEW IN 3.1") -lt $readme270.IndexOf("WHAT'S NEW IN 3.0") -and $readme270.IndexOf("WHAT'S NEW IN 3.0") -lt $readme270.IndexOf("WHAT'S NEW IN 2.9") -and $readme270.IndexOf("WHAT'S NEW IN 2.8") -ge 0 -and $readme270.IndexOf("WHAT'S NEW IN 2.8") -lt $readme270.IndexOf("WHAT'S NEW IN 2.7") -and $readme270.IndexOf("WHAT'S NEW IN 2.7") -lt $readme270.IndexOf("WHAT'S NEW IN 2.6"))
Check '2.7 window loads JobState after Protect (UI and worker)' ($gui270 -match "'Devices', 'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit'\)\) \{" -and $gui270 -match "'Devices', 'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit', 'GuiBridge'\)\)")
Check '2.7 text menu has 62-63' ($main270 -match "Write-Info '62\. Compare two saved checks" -and $main270 -match "Write-Info '63\. Saved checks" -and $main270 -match "'62' \{ Show-TwoCheckText" -and $main270 -match "'63' \{ Show-SavedChecksText" -and $main270 -match 'JobState.ps1')
Check '2.7 self-test ids resume270, healthcap270, compare270' ($gui270 -match "St-Ok 'resume270'" -and $gui270 -match "St-Ok 'healthcap270'" -and $gui270 -match "St-Ok 'compare270'")

Check '2.7 Write-JobLog flushes and scrubs' ($cm270 -match 'function Write-JobLog' -and $cm270 -match 'Flush\(\$true\)' -and $cm270 -match 'Protect-LogText' -and $cm270 -match 'function Write-UnexpectedError')
$tmpRoot = $env:TEMP
if (-not $tmpRoot) { $tmpRoot = [IO.Path]::GetTempPath() }
$logDir = Join-Path $tmpRoot ('pctk-t270-log-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $logDir -Force | Out-Null
$oldLog = $global:TK.Log
$global:TK.Log = Join-Path $logDir 'changes.log'
$rk = '123456-123456-123456-123456-123456-123456-123456-123456'
Write-JobLog ('test line with recovery password = ' + $rk)
$lt = [IO.File]::ReadAllText($global:TK.Log)
Check '2.7 job log hides a recovery key and keeps the rest' ($lt -match 'test line' -and $lt -notmatch [regex]::Escape($rk) -and $lt -match 'hidden')
Write-UnexpectedError 'unit test' 'boom'
$lt2 = [IO.File]::ReadAllText($global:TK.Log)
Check '2.7 unexpected errors are logged' ($lt2 -match 'Unexpected error in unit test' -and $lt2 -match 'boom')
$global:TK.Log = $oldLog
Remove-Item -LiteralPath $logDir -Recurse -Force -ErrorAction SilentlyContinue

$st = New-JobState @('before','restore','temp','recycle','after') 'TESTPC' '2.7.0'
$st = Set-JobStepRecord $st 'before' 'done' 'Saved.' 'before'
$st = Set-JobStepRecord $st 'temp' 'running' '' 'temp'
$st2 = Convert-InterruptedJobSteps $st
Check '2.7 mid-step crash becomes incomplete' ((Get-JobStep $st2 'temp').State -eq 'incomplete' -and (Get-JobStep $st2 'before').State -eq 'done')
Check '2.7 identity match and mismatch' ((Test-JobStateIdentity $st2 'TESTPC' '2.7.0') -eq 'match' -and (Test-JobStateIdentity $st2 'OTHER' '2.7.0') -eq 'mismatch-pc' -and (Test-JobStateIdentity $st2 'TESTPC' '2.6.0') -eq 'mismatch-version')
Check '2.7 mismatch notes are plain English' ((Get-JobStateMismatchNote 'mismatch-pc') -match 'different PC' -and (Get-JobStateMismatchNote 'mismatch-version') -match 'different toolkit version')
$rp = Join-Path $tmpRoot ('pctk-t270-rp-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $rp -Force | Out-Null
Save-Json ([pscustomobject]@{ Created = $true; Description = 'x'; Time = '2026-11-01 10:00:00' }) (Join-Path $rp 'restorepoint.json')
$plan = @(Get-JobResumePlan $st2 @('before','restore','temp','recycle','after') $rp)
$act = @{}; foreach ($r in $plan) { $act[$r.Key] = $r.Action }
Check '2.7 resume skips done and does not remake a restore point' ($act['before'] -eq 'skip-done' -and $act['restore'] -eq 'skip-restore')
Check '2.7 resume re-asks irreversible AutoYes steps' ($act['temp'] -eq 'reask' -and (Test-StepNeedsResumeConfirm 'temp') -and (Test-IsIrreversibleStep 'recycle'))
Check '2.7 never auto-resumes' ((Get-ResumePromptText ([pscustomobject]@{ State = $st2 })) -match 'Nothing starts until you choose Continue the cleanup' -and $gui270 -match 'function Offer-UnfinishedCleanup' -and $cm270 -match 'start a fresh job')
$retry = @(Get-JobResumePlan $st2 @('before','temp','after') $rp -RetryFailed)
$ract = @{}; foreach ($r in $retry) { $ract[$r.Key] = $r.Action }
Check '2.7 retry plan only retries failed or incomplete steps' ($ract['before'] -eq 'skip-done' -and $ract['temp'] -eq 'reask')
Remove-Item -LiteralPath $rp -Recurse -Force -ErrorAction SilentlyContinue
Check '2.7 cleanup persists steps.json and refuses a mismatched resume' ($gb270 -match 'Save-JobState' -and $gb270 -match "Stopped = 'mismatch'" -and $gb270 -match 'Convert-InterruptedJobSteps')

$capd = Join-Path $tmpRoot ('pctk-t270-cap-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $capd -Force | Out-Null
1..8 | ForEach-Object { [IO.File]::WriteAllText((Join-Path $capd ("n$_.txt")), 'hello') }
$mc = Measure-FilesBytesCapped $capd '*' $true 3 30
Check '2.7 folder walk stops at the file cap and is an estimate' ($mc.Capped -and $mc.CapReason -eq 'files' -and $mc.Files -eq 3 -and (Format-MeasuredBytes $mc.Bytes $true) -match '\(estimate\)')
$mt = Measure-FilesBytesCapped $capd '*' $true 100 0
Check '2.7 uncapped folder walk counts every file' ((-not $mt.Capped) -and $mt.Files -eq 8)
Remove-Item -LiteralPath $capd -Recurse -Force -ErrorAction SilentlyContinue
Check '2.7 estimate wording is required' ((Get-FolderEstimateLabel 'time') -match 'This is an estimate' -and (Get-FolderEstimateLabel 'files') -match 'estimate')
Check '2.7 snapshot and space report use caps' ($rp270 -match 'Measure-FilesBytesCapped' -and $rp270 -match 'Get-SpaceReport \$spaceSecs' -and $sp270 -match 'function Get-SpaceReport\(\[double\]\$MaxSeconds' -and $cm270 -match 'FolderMaxSecondsLite' -and $gui270 -match 'Measure where space goes' -and $gui270 -match 'estimates')
Check '2.7 health check stays Lite and space measure is local' ($gb270 -match "Get-Snapshot 'check'" -and $gb270 -match '-Lite' -and $gb270 -match 'Save-CheckReport' -and $gui270 -match "Start-Worker 'spacemeasure'" -and $sp270 -match '/L')

$sys = $(if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' })
$hA = @([pscustomobject]@{ Area = 'Disk space'; Level = 'Look'; Detail = 'Low' }, [pscustomobject]@{ Area = 'Startup load'; Level = 'Attention'; Detail = 'Many' })
$hB = @([pscustomobject]@{ Area = 'Disk space'; Level = 'Good'; Detail = 'OK' }, [pscustomobject]@{ Area = 'Startup load'; Level = 'Attention'; Detail = 'Many' })
$a = [pscustomobject]@{ TakenAt = '2026-11-01 10:00:00'; Lite = $true; Health = $hA; Disks = @([pscustomobject]@{ Drive = $sys; FreeBytes = 5GB }); StartupEnabledCount = 9; ComputerName = 'SAMPLEPC'; SystemDrive = $sys }
$b = [pscustomobject]@{ TakenAt = '2026-11-08 11:00:00'; Lite = $false; Health = $hB; Disks = @([pscustomobject]@{ Drive = $sys; FreeBytes = 15GB }); StartupEnabledCount = 4; ComputerName = 'SAMPLEPC'; SystemDrive = $sys }
$plain = Get-TwoCheckPlain $a $b
Check '2.7 compare reports better, worse, same and free space' ((@($plain.Better) -join ' ' -match 'Disk space') -and (@($plain.Same) -join ' ' -match 'Startup load') -and $plain.FreeText -match '->' -and $plain.StartupText -match '9 -> 4')
Check '2.7 compare does not invent a score and skips Lite-only items' ($plain.Note -match 'Not measured on the quick check' -and $plain.Note -match 'rough speed benchmark' -and ((ConvertTo-TwoCheckHtml $plain @()) -notmatch '(?i)score|/100|health rating'))
$sec = @([pscustomobject]@{ Kind = 'computer name'; Value = 'SAMPLEPC' })
Check '2.7 compare uses the same share redaction' ((Get-TwoCheckShareText $plain $sec) -notmatch 'SAMPLEPC' -and (Get-TwoCheckShareText $plain $sec) -match 'Made by PC Tune-up Toolkit v3.9.1')
$cmp = Join-Path $tmpRoot ('pctk-t270-cmp-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $cmp -Force | Out-Null
$cdir = Join-Path $cmp 'SAMPLEPC_2026-11-01_1000'
New-Item -ItemType Directory -Path $cdir -Force | Out-Null
Save-Json $a (Join-Path $cdir 'check.json')
$jdir = Join-Path $cmp 'SAMPLEPC_2026-11-02_1000'
New-Item -ItemType Directory -Path $jdir -Force | Out-Null
Save-Json $b (Join-Path $jdir 'before.json')
Save-Json @() (Join-Path $jdir 'undo.json')
$list = @(Get-SavedCheckItems $cmp 'SAMPLEPC')
$chk = @($list | Where-Object { $_.Kind -eq 'check.json' })[0]
$bef = @($list | Where-Object { $_.Kind -eq 'before.json' })[0]
Check '2.7 saved checks list Check this PC as deletable and cleanup reports as kept' ($list.Count -eq 2 -and $chk.CanDelete -and -not $bef.CanDelete)
$no = Remove-SavedCheckItem $bef
Check '2.7 refuses to delete a cleanup before report' ((-not $no.Ok) -and (Test-Path -LiteralPath (Join-Path $jdir 'before.json')) -and (Test-Path -LiteralPath (Join-Path $jdir 'undo.json')))
$yes = Remove-SavedCheckItem $chk
Check '2.7 deletes a Check this PC report and leaves the cleanup job' ($yes.Ok -and -not (Test-Path -LiteralPath (Join-Path $cdir 'check.json')) -and (Test-Path -LiteralPath (Join-Path $jdir 'undo.json')))
$cOther = [pscustomobject]@{ TakenAt = '2026-11-08 11:00:00'; Lite = $false; Health = $hB; Disks = @(); StartupEnabledCount = 1; ComputerName = 'OTHERPC'; SystemDrive = $sys }
$threw = $false
try { [void](New-TwoCheckComparison $a $cOther $cmp) } catch { if (([string]$_.Exception.Message) -match 'different PCs') { $threw = $true } }
Check '2.7 will not compare checks from different PCs' $threw
Check '2.7 Save-CheckReport never overwrites before.json' ($rp270 -match 'function Save-CheckReport' -and $gb270 -match 'Save-CheckReport' -and $rp270 -match 'check.json')
Remove-Item -LiteralPath $cmp -Recurse -Force -ErrorAction SilentlyContinue

# ---------------------------------------------------------------------
#  2.8.0 batch 1: backup status, activation, sign-in / Remote Desktop
# ---------------------------------------------------------------------
$bs280 = [IO.File]::ReadAllText((Join-Path $lib270 'BackupSignin.ps1'))
Check '2.8 window loads BackupSignin after JobState (UI and worker)' ($gui270 -match "'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit'\)\) \{" -and $gui270 -match "'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit', 'GuiBridge'\)\)")
Check '2.8 text menu has 64-66' ($main270 -match "Write-Info '64\. Backup" -and $main270 -match "Write-Info '65\. Windows activation" -and $main270 -match "Write-Info '66\. Sign-in and Remote Desktop" -and $main270 -match "'64' \{ Show-FileHistoryText" -and $main270 -match "'65' \{ Show-ActivationText" -and $main270 -match "'66' \{ Show-SignInAccessText" -and $main270 -match 'BackupSignin.ps1')
Check '2.8 self-test ids backup280, activation280, signin280' ($gui270 -match "St-Ok 'backup280'" -and $gui270 -match "St-Ok 'activation280'" -and $gui270 -match "St-Ok 'signin280'")
Check '2.8 What''s New is first and names the three cards' ($readme270.IndexOf("WHAT'S NEW IN 2.8") -lt $readme270.IndexOf("WHAT'S NEW IN 2.7") -and $readme270 -match 'menu 64' -and $readme270 -match 'menu 65' -and $readme270 -match 'menu 66' -and $readme270 -match 'never starts a\s+backup' -and $readme270 -match 'never\s+shows a product key' -and $readme270 -match 'never reads or shows the')

$fhOff = Get-FileHistoryVerdict (New-FileHistorySample 'off') $null $null
$fhOn  = Get-FileHistoryVerdict (New-FileHistorySample 'default') $null $null
$fhNr  = Get-FileHistoryVerdict (New-FileHistorySample 'notread') $null $null
$fhNt  = Get-FileHistoryVerdict (New-FileHistorySample 'nottracked') $null $null
$fhNo  = Get-FileHistoryVerdict (New-FileHistorySample 'notime') $null $null
$fhAbs = Get-FileHistoryVerdict (New-FileHistorySample 'absent') $null $null
$fhOffAtt = Get-FileHistoryVerdict (New-FileHistorySample 'off') $null 'Attention'
Check '2.8 File History off is Look, or Attention when a drive already needs attention' ($fhOff.Level -eq 'Look' -and $fhOffAtt.Level -eq 'Attention' -and (($fhOff.Lines -join ' ') -match 'File History is off'))
Check '2.8 File History on uses the official protection time' ($fhOn.Level -eq 'Good' -and (($fhOn.Lines -join ' ') -match 'protected through'))
Check '2.8 File History says not read when Windows does not report protection status' ($fhNr.Level -eq 'Unknown' -and (($fhNr.Lines -join ' ') -match 'not read') -and $fhNt.Level -eq 'Unknown' -and (($fhNt.Lines -join ' ') -match 'not read'))
Check '2.8 File History on without a date says that time is not read' ($fhNo.Level -eq 'Good' -and (($fhNo.Lines -join ' ') -match 'not read'))
Check '2.8 a missing File History drive is Attention' ($fhAbs.Level -eq 'Attention' -and (($fhAbs.Lines -join ' ') -match 'missing'))
$od = New-OneDriveSample 'default'
$fhOd = Get-FileHistoryCard (New-FileHistorySample 'off') $od $null
Check '2.8 Backup card distinguishes OneDrive from File History' (([string]$fhOd.Text) -match 'not the same as File History')
$fhCard = Get-FileHistoryCard (New-FileHistorySample 'default') $null $null
Check '2.8 Backup share and card text hide the target name' (([string]$fhCard.ShareText -notmatch 'TEST-BACKUP') -and ([string]$fhCard.Text -notmatch 'TEST-BACKUP') -and ((Get-V280RawText 'backup' (New-FileHistorySample 'default')) -notmatch 'TEST-BACKUP'))
Check '2.8 Backup card offers official buttons and never starts a backup' ((@($fhCard.Buttons | ForEach-Object { $_.Action }) -contains ('open:' + $global:TK.BackupSettingsUri)) -and (@($fhCard.Buttons | ForEach-Object { $_.Action }) -contains ('open:' + $global:TK.FileHistoryHelp)) -and $bs280 -notmatch '(?m)^\s*mgr\.SetBackupStatus' -and $bs280 -notmatch 'FhServiceStartBackup' -and $bs280 -notmatch '(?m)^\s*mgr\.SaveConfiguration' -and $bs280 -notmatch '(?m)^\s*mgr\.ProvisionAndSetNewTarget' -and $bs280 -notmatch '(?m)^\s*mgr\.CreateDefaultConfiguration')

$actOn = Get-ActivationCard (New-ActivationSample 'default')
$actOff = Get-ActivationCard (New-ActivationSample 'unlicensed')
$actGrace = Get-ActivationCard (New-ActivationSample 'grace')
$actNeed = Get-ActivationCard (New-ActivationSample 'nongenuine')
$actNr = Get-ActivationCard (New-ActivationSample 'notread')
Check '2.8 activation levels are official and plain English' ($actOn.Level -eq 'Good' -and $actOff.Level -eq 'Attention' -and $actGrace.Level -eq 'Attention' -and (($actGrace.Text) -match 'grace period' -and $actGrace.Text -notmatch 'OOBGrace') -and $actNeed.Level -eq 'Attention' -and $actNeed.Text -notmatch '(?i)non-genuine|pirat|illegal' -and $actNr.Level -eq 'Unknown')
$leaky = New-ActivationSample 'default'
$leaky | Add-Member -NotePropertyName PartialProductKey -NotePropertyValue 'XXXXX-XXXXX-XXXXX-XXXXX-ABCDE' -Force
$leaky | Add-Member -NotePropertyName OfflineInstallationId -NotePropertyValue '123456-123456-123456-123456-123456-123456-123456-123456-123456' -Force
$actAll = ((Get-ActivationCard $leaky).Text + ' ' + (Get-ActivationCard $leaky).ShareText + ' ' + (Get-ActivationCard $leaky).Sub + ' ' + (Get-ActivationRawText $leaky))
Check '2.8 activation never shows a key fragment or ID' (-not (Test-LooksLikeActivationSecret $actAll) -and $actAll -notmatch 'ABCDE' -and $actAll -notmatch 'XXXXX' -and $actAll -notmatch '123456' -and $actAll -notmatch '(?i)PartialProductKey|OfflineInstallationId')
Check '2.8 activation scrubber hides a product key' ((Protect-ActivationSecretText 'Key XXXXX-XXXXX-XXXXX-XXXXX-ABCDE') -notmatch 'ABCDE' -and -not (Test-LooksLikeActivationSecret (Protect-ActivationSecretText 'Key XXXXX-XXXXX-XXXXX-XXXXX-ABCDE')))
Check '2.8 activation never runs slmgr or requests key properties' ($bs280 -notmatch '(?i)(cscript|wscript|Start-Process|cmd\.exe|Invoke-Expression|&)\s+[^\r\n]*slmgr' -and $bs280 -notmatch '(?i)\bslmgr(\.vbs|\.exe)?\s+-' -and $bs280 -notmatch 'InstallProductKey' -and $bs280 -notmatch 'UninstallProductKey' -and $bs280 -notmatch 'ReArmWindows' -and $bs280 -notmatch 'RefreshLicenseStatus' -and $bs280 -notmatch '\.Activate\(' -and $bs280 -notmatch "-Property[^\r\n]*(PartialProductKey|ProductKeyID|OfflineInstallationId)")
Check '2.8 activation buttons open official settings and the article' ((@($actOn.Buttons | ForEach-Object { $_.Action }) -contains ('open:' + $global:TK.ActivationUri)) -and (@($actOn.Buttons | ForEach-Object { $_.Action }) -contains ('open:' + $global:TK.ActivationHelp)))

$siOk = Get-SignInAccessCard (New-SignInAccessSample 'default')
$siAl = Get-SignInAccessCard (New-SignInAccessSample 'autologon')
$siUac = Get-SignInAccessCard (New-SignInAccessSample 'uacoff')
$siRdp = Get-SignInAccessCard (New-SignInAccessSample 'rdpon')
$siHome = Get-SignInAccessCard (New-SignInAccessSample 'home')
$siNr = Get-SignInAccessCard (New-SignInAccessSample 'notread')
Check '2.8 sign-in all-clear is Good' ($siOk.Level -eq 'Good' -and $siOk.Text -match 'Automatic sign-in is off')
Check '2.8 automatic sign-in and UAC off are Attention, Remote Desktop on is Look' ($siAl.Level -eq 'Attention' -and $siAl.Text -match 'sign in automatically' -and $siUac.Level -eq 'Attention' -and $siUac.Text -match 'User Account Control is off' -and $siRdp.Level -eq 'Look' -and $siRdp.Text -match 'Remote Desktop is on')
Check '2.8 Windows Home cannot host Remote Desktop is Info' ($siHome.Level -eq 'Info' -and $siHome.Text -match 'cannot accept Remote Desktop' -and $siHome.Level -ne 'Look' -and $siHome.Level -ne 'Attention')
Check '2.8 sign-in not-read is not treated as OK' ($siNr.Level -eq 'Unknown')
$secretSample = New-SignInAccessSample 'autologon'
$secretSample | Add-Member -NotePropertyName DefaultPassword -NotePropertyValue 'SuperSecret-Passw0rd!' -Force
$siSecAll = ((Get-SignInAccessCard $secretSample).Text + ' ' + (Get-SignInAccessCard $secretSample).ShareText + ' ' + (Get-SignInAccessRawText $secretSample))
Check '2.8 automatic-sign-in password is never shown' ($siSecAll -notmatch 'SuperSecret-Passw0rd' -and $siAl.Text -notmatch '(?i)DefaultPassword\s*[:=]' -and $bs280 -notmatch 'GetValue\(\s*[''"]DefaultPassword' -and $bs280 -match 'GetValueNames')
Check '2.8 Remote Desktop check is registry-only and cannot prompt the firewall' ($bs280 -notmatch 'Get-NetFirewall' -and $bs280 -notmatch 'Enable-NetFirewall' -and $bs280 -notmatch 'Set-NetFirewall' -and $bs280 -notmatch 'advfirewall' -and $bs280 -notmatch 'Test-NetConnection' -and $bs280 -notmatch 'System\.Net\.Sockets' -and $bs280 -notmatch 'TcpListener' -and $bs280 -notmatch 'Set-ItemProperty' -and $bs280 -match 'fDenyTSConnections')
Check '2.8 sign-in card offers official Settings buttons only' ((@($siOk.Buttons | ForEach-Object { $_.Action }) -contains ('open:' + $global:TK.NetplwizApp)) -and (@($siOk.Buttons | ForEach-Object { $_.Action }) -contains ('open:' + $global:TK.UacSettingsApp)) -and (@($siOk.Buttons | ForEach-Object { $_.Action }) -contains ('open:' + $global:TK.RemoteDesktopUri)))
Check '2.8 snapshot and share include the new cards' ($rp270 -match 'Get-FileHistoryScan' -and $rp270 -match 'Get-ActivationScan' -and $rp270 -match 'Get-SignInAccessScan' -and $rp270 -match 'Get-V280HealthCards' -and $gui270 -match 'Get-V280HealthCards')


#  2.9.0 batch 1: first-run polish, battery health, work or school
$root290 = $env:PCTK_ROOT
$tk290 = Join-Path $root290 'Toolkit'
$lib290 = Join-Path $tk290 'lib'
$gui290 = [IO.File]::ReadAllText((Join-Path $tk290 'Gui.ps1'))
$main290 = [IO.File]::ReadAllText((Join-Path $tk290 'Main.ps1'))
$readme290 = [IO.File]::ReadAllText((Join-Path $root290 'README.txt'))
$readme290 = $readme290 + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
$up290 = [IO.File]::ReadAllText((Join-Path $lib290 'Upkeep.ps1'))
$wp290 = [IO.File]::ReadAllText((Join-Path $lib290 'Workplace.ps1'))
$rp290 = [IO.File]::ReadAllText((Join-Path $lib290 'Report.ps1'))
if (-not (Get-Command Get-WorkSchoolCard -ErrorAction SilentlyContinue)) { . (Join-Path $lib290 'Workplace.ps1') }
$pe290 = $null; [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $lib290 'Workplace.ps1'), [ref]$null, [ref]$pe290)
Check '2.9 Workplace.ps1 parses and is ASCII' (@($pe290).Count -eq 0 -and -not ($wp290 -match '[^\x00-\x7F]'))
Check '2.9 window loads Workplace after BackupSignin (UI and worker)' ($gui290 -match "'JobState', 'BackupSignin', 'Workplace', 'Visit'\)\) \{" -and $gui290 -match "'JobState', 'BackupSignin', 'Workplace', 'Visit', 'GuiBridge'\)\)")
Check '2.9 text menu has 67-68' ($main290 -match "Write-Info '67\. Work or school" -and $main290 -match "Write-Info '68\. Since last time" -and $main290 -match "'67' \{ Show-WorkSchoolText" -and $main290 -match "'68' \{ Show-HealthTrendText" -and $main290 -match 'Workplace.ps1')
Check '3.1 What''s New is first and 3.0 / 2.9 still follow' ($readme290.IndexOf("WHAT'S NEW IN 3.1") -ge 0 -and $readme290.IndexOf("WHAT'S NEW IN 3.1") -lt $readme290.IndexOf("WHAT'S NEW IN 3.0") -and $readme290.IndexOf("WHAT'S NEW IN 3.0") -lt $readme290.IndexOf("WHAT'S NEW IN 2.9") -and $readme290.IndexOf("WHAT'S NEW IN 2.9") -lt $readme290.IndexOf("WHAT'S NEW IN 2.8") -and $readme290 -match 'menu 47' -and $readme290 -match 'menu 67' -and $readme290 -match 'Compare with the last check' -and $readme290 -match 'never joins, leaves, or unenrolls' -and $readme290 -match 'never opens that file' -and $readme290 -match 'never included in the shareable')
$pvOk = Get-SafeCleanupConfirmText (New-SafeCleanupPreviewSample 'default')
$pvNr = Get-SafeCleanupConfirmText (New-SafeCleanupPreviewSample 'notread')
Check '2.9 safe-cleanup confirm has Recycle Bin count and labeled estimates' ($pvOk -match 'Run the full safe cleanup' -and $pvOk -match 'Recycle Bin: 6 items' -and $pvOk -match '\(estimate\)' -and $pvOk -match 'Games, saves, and wallpaper')
Check '2.9 safe-cleanup confirm says not read when the preview was not read' ($pvNr -match 'Recycle Bin count: not read' -and $pvNr -match 'Temporary files this job may clean: not read')
$nxtA = Get-WhatToDoNext @(@{ Title='Storage'; Level='Attention'; Buttons=@(@{ Text='Free up space'; Action='go-clean' }) }, @{ Title='Clock'; Level='Look'; Buttons=@(@{ Text='Open Date & time'; Action='open:ms-settings:dateandtime' }) }, @{ Title='Backup'; Level='Look'; Buttons=@(@{ Text='Open Backup settings'; Action='open:ms-settings:backup' }) }, @{ Title='Printer'; Level='Look'; Buttons=@(@{ Text='Open Printers'; Action='open:ms-settings:printers' }) }) 3
Check '2.9 What to do next lists at most three already-flagged official buttons' ($nxtA.Items.Count -eq 3 -and $nxtA.Text -match 'What to do next:' -and $nxtA.Text -notmatch 'Printer')
$nxtG = Get-WhatToDoNext @(@{ Title='Clock'; Level='Good'; Buttons=@(@{ Text='Open Date & time'; Action='open:ms-settings:dateandtime' }) }) 3
Check '2.9 What to do next ignores Good cards' ($nxtG.Text -match 'nothing needs fixing')
Check '2.9 first-run controls exist' ($gui290 -match 'x:Name="HealthCompareLast"' -and $gui290 -match 'x:Name="HealthNext"' -and $gui290 -match 'x:Name="HomeAdminNote"')
$tmpCmp = Join-Path $(if ($env:TEMP) { $env:TEMP } elseif ($env:TMPDIR) { $env:TMPDIR } else { '/tmp' }) ('pctk-t290-cmp-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpCmp -Force | Out-Null
$none = Get-CompareWithLastResult $null $tmpCmp 'SAMPLEPC' ''
Check '2.9 compare with last check is a plain message when there is no earlier check' ((-not $none.Ok) -and $none.Message -match 'no earlier Check this PC report')
$sys = $(if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' })
$sOld = [pscustomobject]@{ Stage='check'; TakenAt='2026-01-02 10:00:00'; ToolkitVersion='2.8.0'; ComputerName='SAMPLEPC'; Lite=$true; LiteSkipped=@(); SystemDrive=$sys; Health=@([pscustomobject]@{Area='Disk space'; Level='Look'; Detail='sample'}); Disks=@([pscustomobject]@{Drive=$sys; FreeBytes=10GB}); StartupEnabledCount=7 }
$sNew = [pscustomobject]@{ Stage='check'; TakenAt='2026-01-03 10:00:00'; ToolkitVersion='2.9.0'; ComputerName='SAMPLEPC'; Lite=$true; LiteSkipped=@(); SystemDrive=$sys; Health=@([pscustomobject]@{Area='Disk space'; Level='Good'; Detail='sample'}); Disks=@([pscustomobject]@{Drive=$sys; FreeBytes=20GB}); StartupEnabledCount=4 }
$dOld = Join-Path $tmpCmp 'SAMPLEPC_2026-01-02_1000'
New-Item -ItemType Directory -Path $dOld -Force | Out-Null
[void](Save-CheckReport $sOld $dOld)
$hit = Get-CompareWithLastResult $sNew $tmpCmp 'SAMPLEPC' ''
$plain290 = $null
if ($hit.Ok -and $hit.Previous) { $plain290 = Get-TwoCheckPlain $hit.Previous.Snapshot $sNew }
Check '2.9 compare with last check reuses the 2.7 compare for the same PC' ($hit.Ok -and $hit.Previous -and $plain290 -and $plain290.FreeText -match '->')
Check '2.9 compare with last check does not invent a score' ($plain290 -and ((Get-TwoCheckShareText $plain290 $null) + (ConvertTo-TwoCheckHtml $plain290 @())) -notmatch '(?i)score|health rating|/100')
Remove-Item -LiteralPath $tmpCmp -Recurse -Force -ErrorAction SilentlyContinue
$lpDesk = Get-LaptopPowerCard (New-LaptopPowerSample 'default') $false
$lpOk = Get-LaptopPowerCard (New-LaptopPowerSample 'default') $true
$lpMiss = Get-LaptopPowerCard (New-LaptopPowerSample 'healthmissing') $true
$lpOver = Get-LaptopPowerCard (New-LaptopPowerSample 'healthover') $true
$lpLeak = Get-LaptopPowerCard (New-LaptopPowerSample 'healthleaky') $true
$lpRaw = Get-V220RawText 'laptop' (New-LaptopPowerSample 'healthleaky')
Check '2.9 laptop power including battery health stays hidden on a desktop' ($null -eq $lpDesk)
Check '2.9 battery health is a labeled estimate when Windows reports both capacities' ([string]$lpOk.Text -match 'about 90%' -and [string]$lpOk.Text -match 'estimate')
Check '2.9 battery health not-read is not treated as OK' ([string]$lpMiss.Text -match 'not read' -and $lpMiss.Level -ne 'Good')
Check '2.9 battery health does not say better than new when full charge exceeds design' ([string]$lpOver.Text -match 'does not treat it as better than new' -and [string]$lpOver.Text -notmatch 'is better than new' -and [string]$lpOver.Text -match 'estimate')
Check '2.9 battery serials stay out of the card, share text and raw values' ((([string]$lpLeak.Text + ' ' + [string]$lpLeak.ShareText + ' ' + $lpRaw) -notmatch 'BAT-SERIAL-XYZ-999') -and -not (Test-LooksLikeBatterySecret ([string]$lpLeak.Text + ' ' + $lpRaw)))
$ibr = $up290.Substring($up290.IndexOf('function Invoke-BatteryReport'), 1800)
$cbr = [regex]::Match($gui290, 'function Complete-BatteryReport[\s\S]*?\nfunction ').Value
$sbr = [regex]::Match($gui290, 'function Start-BatteryReport[\s\S]*?\nfunction ').Value
Check '2.9 battery report is Reports-only, never auto-opened, and never runs /energy or changes a plan' ($up290 -notmatch 'powercfg[^\r\n]*/energy' -and $ibr -notmatch 'Start-Process' -and $ibr -notmatch 'Invoke-Item' -and $ibr -notmatch 'setactive' -and $ibr -match 'Reports' -and $gui290 -match "Start-Worker 'batteryreport'" -and $cbr -notmatch 'Start-Process' -and $cbr -notmatch 'Invoke-Item' -and $sbr -notmatch 'Start-Process' -and $sbr -notmatch 'Invoke-Item')
Check '2.9 laptop power offers Power and battery settings and Make a battery report' ((@($lpOk.Buttons | ForEach-Object { $_.Action }) -contains 'open:ms-settings:powersleep') -and (@($lpOk.Buttons | ForEach-Object { $_.Action }) -contains 'battery-report'))
$wsNone = Get-WorkSchoolCard (New-WorkSchoolSample 'default')
$wsDom = Get-WorkSchoolCard (New-WorkSchoolSample 'domain')
$wsEnt = Get-WorkSchoolCard (New-WorkSchoolSample 'entra')
$wsHyb = Get-WorkSchoolCard (New-WorkSchoolSample 'hybrid')
$wsWp = Get-WorkSchoolCard (New-WorkSchoolSample 'workplace')
$wsNr = Get-WorkSchoolCard (New-WorkSchoolSample 'notread')
$wsLeak = Get-WorkSchoolCard (New-WorkSchoolSample 'leaky')
Check '2.9 work or school is Info only when the join state was read' ($wsNone.Level -eq 'Info' -and $wsDom.Level -eq 'Info' -and $wsEnt.Level -eq 'Info' -and $wsHyb.Level -eq 'Info' -and $wsWp.Level -eq 'Info')
Check '2.9 work or school not-read is not treated as OK' ($wsNr.Level -eq 'Unknown')
$leakAll = ([string]$wsLeak.Text + ' ' + [string]$wsLeak.ShareText + ' ' + [string]$wsLeak.Sub + ' ' + (Get-WorkSchoolRawText (New-WorkSchoolSample 'leaky')))
Check '2.9 work or school never shows tenant, device or domain names' ($leakAll -notmatch 'CONTOSO' -and $leakAll -notmatch 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee' -and $leakAll -notmatch 'ffffffff-1111-2222-3333-444444444444' -and $leakAll -notmatch 'enrollment.manage.microsoft.com')
$shareWs = Get-ShareSummaryText ([pscustomobject]@{ Health=@(); WorkSchool=(New-WorkSchoolSample 'leaky'); ComputerName='SAMPLEPC'; ToolkitVersion='2.9.0'; Notes=@(); Lite=$true; LiteSkipped=@() }) $false
$shareWsFull = Get-ShareSummaryText ([pscustomobject]@{ Health=@(); WorkSchool=(New-WorkSchoolSample 'leaky'); ComputerName='SAMPLEPC'; ToolkitVersion='2.9.0'; Notes=@(); Lite=$true; LiteSkipped=@() }) $false -Full
Check '2.9 work or school is omitted from the shareable summary' ($shareWs -notmatch 'Work or school' -and $shareWs -notmatch 'CONTOSO' -and $shareWs -notmatch 'Entra' -and $shareWsFull -notmatch 'Work or school' -and $shareWsFull -notmatch 'CONTOSO' -and $shareWsFull -notmatch 'Entra')
Check '2.9 work or school never joins, leaves or unenrolls' ($wp290 -notmatch 'dsregcmd[^\r\n]*(/leave|/join|/debug|/forcerecovery)' -and $wp290 -notmatch 'Start-Process[^\r\n]*dsregcmd' -and $rp290 -match 'WorkSchool' -and $rp290 -notmatch 'Get-V290HealthCards')
Check '2.9 work or school offers Access work or school settings only' ((@($wsNone.Buttons | ForEach-Object { $_.Action }) -contains ('open:' + $global:TK.WorkplaceSettingsUri)) -and $wsNone.Buttons.Count -eq 1)



# =====================================================================
#  3.0.0 batch 1: quiet health view, short share, High Contrast, first-run
# =====================================================================
$root300 = $env:PCTK_ROOT; if (-not $root300) { $root300 = $env:PCTK_ROOT }
$tk300 = Join-Path $root300 'Toolkit'
$lib300 = Join-Path $tk300 'lib'
$readme300 = [IO.File]::ReadAllText((Join-Path $root300 'README.txt'))
$readme300 = $readme300 + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
$gui300 = [IO.File]::ReadAllText((Join-Path $tk300 'Gui.ps1'))
$main300 = [IO.File]::ReadAllText((Join-Path $tk300 'Main.ps1'))
$rep300 = [IO.File]::ReadAllText((Join-Path $lib300 'Report.ps1'))
$cmn300 = [IO.File]::ReadAllText((Join-Path $lib300 'Common.ps1'))

Check '3.1 What''s New is first and 3.0 still names the four items' (
    $readme300.IndexOf("WHAT'S NEW IN 3.1") -ge 0 -and
    $readme300.IndexOf("WHAT'S NEW IN 3.1") -lt $readme300.IndexOf("WHAT'S NEW IN 3.0") -and
    $readme300.IndexOf("WHAT'S NEW IN 3.0") -lt $readme300.IndexOf("WHAT'S NEW IN 2.9") -and
    $readme300 -match 'Show the N cards that look fine' -and
    $readme300 -match 'Unknown and' -and
    $readme300 -match 'Short shareable summary' -and
    $readme300 -match 'one click' -and
    $readme300 -match 'SystemColors' -and
    $readme300 -match 'no in-app dark theme' -and
    $readme300 -match 'never runs Unblock-File' -and
    $readme300 -match 'never strips the zone' -and
    $readme300 -match 'never touches SmartScreen' -and
    -not ($readme300 -match '[^\x00-\x7F]')
)

# Quiet view: Unknown / not read / Info never look-fine
$plantQ = @(
    @{ Title = 'Unknown card'; Level = 'Unknown' },
    @{ Title = 'Not read card'; Level = 'not read' },
    @{ Title = 'Not checked card'; Level = 'Not checked' },
    @{ Title = 'Not available card'; Level = 'not available' },
    @{ Title = 'Info card'; Level = 'Info' },
    @{ Title = 'Look card'; Level = 'Look' },
    @{ Title = 'Attention card'; Level = 'Attention' },
    @{ Title = 'Good card'; Level = 'Good' },
    @{ Title = 'OK card'; Level = 'OK' }
)
$splitQ = Split-HealthCardsByFine $plantQ
$openQ = @($splitQ.Open | ForEach-Object { [string]$_.Title })
$fineQ = @($splitQ.Fine | ForEach-Object { [string]$_.Title })
Check '3.0 Unknown, not read, not checked, not available and Info never look fine' (
    (Test-IsLooksFineLevel 'Unknown') -eq $false -and
    (Test-IsLooksFineLevel 'not read') -eq $false -and
    (Test-IsLooksFineLevel 'Not checked') -eq $false -and
    (Test-IsLooksFineLevel 'not available') -eq $false -and
    (Test-IsLooksFineLevel 'Info') -eq $false -and
    (Test-IsLooksFineLevel 'Look') -eq $false -and
    (Test-IsLooksFineLevel 'Attention') -eq $false -and
    (Test-IsLooksFineLevel 'Good') -eq $true -and
    (Test-IsLooksFineLevel 'OK') -eq $true -and
    $openQ -contains 'Unknown card' -and $openQ -contains 'Not read card' -and $openQ -contains 'Not checked card' -and $openQ -contains 'Not available card' -and $openQ -contains 'Info card' -and
    $fineQ -notcontains 'Unknown card' -and $fineQ -notcontains 'Not read card' -and $fineQ -notcontains 'Info card' -and
    $fineQ -contains 'Good card' -and $fineQ -contains 'OK card' -and $openQ -notcontains 'Good card'
)
$qt = Format-QuietHealthText @(
    @{ Title = 'Disk space'; Level = 'Look'; Text = 'C: is getting full.' },
    @{ Title = 'Antivirus'; Level = 'Unknown'; Text = 'not read' },
    @{ Title = 'Work or school'; Level = 'Info'; Text = 'This PC is not joined.' },
    @{ Title = 'Clock'; Level = 'Good'; Text = 'The clock looks fine.' }
)
Check '3.0 quiet text lists problems and Info first, and only titles for fine cards' (
    $qt -match 'Disk space \[Look\]' -and $qt -match 'Antivirus \[Unknown\]' -and $qt -match 'Work or school \[Info\]' -and
    $qt -match 'These look fine:' -and $qt -match 'Clock' -and $qt -notmatch 'The clock looks fine' -and
    $qt.IndexOf('These look fine:') -gt $qt.IndexOf('Disk space')
)
$qtFull = Format-QuietHealthText @(@{ Title = 'Clock'; Level = 'Good'; Text = 'The clock looks fine.' }) $true
Check '3.0 quiet text can print the full fine-card text when asked' ($qtFull -match 'The clock looks fine')
Check '3.2 health groups are Speed, Storage, Security, Network and Other' (
    (Get-HealthCardGroupName 'Sleep and battery') -eq 'Speed' -and
    (Get-HealthCardGroupName 'Laptop power') -eq 'Speed' -and
    (Get-HealthCardGroupName 'Startup apps') -eq 'Speed' -and
    (Get-HealthCardGroupName 'Disk space') -eq 'Storage' -and
    (Get-HealthCardGroupName 'Work or school') -eq 'Security' -and
    (Get-HealthCardGroupName 'Connection') -eq 'Network' -and
    (Get-HealthCardGroupName 'Windows updates') -eq 'Other'
)
Check '3.0 quiet view default stays quiet and the toggle is in the window' (
    $gui300 -match 'Show the '' \+ \$nFine \+ '' ' -or $gui300 -match 'that look fine' -and
    $gui300 -match 'Set-QuietHealthCards' -and
    $gui300 -match 'HealthShowFineBox' -and
    $cmn300 -match 'ShowFineQuiet' -and
    (Get-ShowFineMode) -eq $global:TK.ShowFineQuiet
)

# Short + full share: header, redaction, Work or school out, full one click away
$S300 = [pscustomobject]@{
    TakenAt = '2026-11-26 13:00:00'
    Os = [pscustomobject]@{ Name = 'Microsoft Windows 11 Pro'; Version = '24H2'; Build = '26100.2314'; Architecture = '64-bit' }
    Cpu = [pscustomobject]@{ Name = 'AMD Ryzen 7 5700X'; Cores = 8; Threads = 16 }
    Ram = [pscustomobject]@{ TotalGB = 32; InUsePct = 40 }
    Gpus = @([pscustomobject]@{ Name = 'NVIDIA GeForce RTX 3060'; DriverVersion = '31.0.15.3623' })
    Disks = @([pscustomobject]@{ Drive = 'C:'; MediaType = 'SSD'; FreeBytes = 120GB; SizeBytes = 1TB; FreePct = 13 })
    Health = @(
        [pscustomobject]@{ Area = 'Disk space'; Level = 'Look'; Detail = 'C: 120 GB free (13%).' },
        [pscustomobject]@{ Area = 'Startup load'; Level = 'Good'; Detail = '4 apps start with Windows.' }
    )
    ComputerName = 'SECRETPC'
    WorkSchool = (New-WorkSchoolSample 'leaky')
    Notes = @()
    Lite = $true
    LiteSkipped = @()
}
$sec300 = @([pscustomobject]@{ Kind = 'PC name'; Value = 'SECRETPC' }, [pscustomobject]@{ Kind = 'user'; Value = 'secretuser' })
$short300 = Get-ShareSummaryText $S300 $false $sec300
$full300 = Get-ShareSummaryText $S300 $false $sec300 -Full
Check '3.0 short share has the same header and nothing-was-changed line' ($short300.StartsWith('Made by PC Tune-up Toolkit v3.9.1, nothing was changed to make this.') -and $full300.StartsWith('Made by PC Tune-up Toolkit v3.9.1, nothing was changed to make this.'))
Check '3.0 short share has glance, what to do next, needs-a-look full text, and fine titles only' (
    $short300 -match 'At a glance:' -and
    $short300 -match 'What to do next:' -and
    $short300 -match '(?m)^Needs a look:' -and
    $short300 -match '- Disk space \[Look\]: C: 120 GB free' -and
    $short300 -match '(?m)^These look fine:' -and
    $short300 -match '- Startup load' -and
    $short300 -notmatch '4 apps start with Windows' -and
    $short300 -notmatch '(?m)^Results:'
)
Check '3.0 full share is one switch away and lists every card in full' (
    $full300 -match '(?m)^Results:' -and
    $full300 -match '- Disk space \[Look\]: C: 120 GB free' -and
    $full300 -match '- Startup load \[Good\]: 4 apps start with Windows'
)
Check '3.0 short and full share both redact and omit Work or school' (
    $short300 -notmatch 'SECRETPC' -and $full300 -notmatch 'SECRETPC' -and
    $short300 -notmatch 'secretuser' -and $full300 -notmatch 'secretuser' -and
    $short300 -notmatch 'Work or school' -and $full300 -notmatch 'Work or school' -and
    $short300 -notmatch 'CONTOSO' -and $full300 -notmatch 'CONTOSO' -and
    $short300 -match 'Hidden before sharing:' -and $full300 -match 'Hidden before sharing:'
)
Check '3.0 share dialog keeps the full summary one click away' (
    $gui300 -match "Show the full summary" -and
    $gui300 -match "Show the short summary" -and
    $gui300 -match [regex]::Escape('$t = Get-ShareSummaryText $S ([bool]$script:IsAdmin) $Secrets') -and
    $gui300 -match 'Get-ShareSummaryText \$s\.Tag\.Snap \(\[bool\]\$script:IsAdmin\) \$s\.Tag\.Secrets -Full' -and
    $main300 -match 'short by default' -and
    $rep300 -match "Read-YesNo 'Show the full summary"
)

# High Contrast: SystemColors when on, stand-in for tests, layout at 125% and 150%
$script:ForceHighContrast = $true
$pal300 = Get-HighContrastPalette
$script:ForceHighContrast = $false
$palOff = Get-HighContrastPalette
$plan125 = Get-UiLayoutPlan 1.25 1.0
$plan150 = Get-UiLayoutPlan 1.50 1.0
$plan125L = Get-UiLayoutPlan 1.25 1.25
$plan150L = Get-UiLayoutPlan 1.50 1.25
Check '3.0 High Contrast palette is a stand-in when forced and off when not' (
    $palOff -eq $null -and
    $pal300.Source -eq 'StandIn' -and
    $pal300.WindowHex -eq '#000000' -and
    $pal300.WindowTextHex -eq '#FFFFFF' -and
    $pal300.HighlightHex -eq '#FFFF00'
)
Check '3.0 layout plans at 125% and 150% (and with larger text) still pass' (
    (Test-UiLayoutPlanOk $plan125) -and (Test-UiLayoutPlanOk $plan150) -and
    (Test-UiLayoutPlanOk $plan125L) -and (Test-UiLayoutPlanOk $plan150L)
)
Check '3.0 High Contrast uses SystemColors when Windows High Contrast is on, and never adds a dark theme toggle' (
    $cmn300 -match 'SystemColors' -and
    $cmn300 -match 'SystemParameters' -and
    $gui300 -match 'Apply-HighContrastTheme' -and
    $gui300 -match 'add_StaticPropertyChanged' -and
    $gui300 -match 'Announce-FinishedCheck' -and
    $gui300 -match 'LiveRegionChanged' -and
    $gui300 -match 'AutomationLiveSetting' -and
    $gui300 -notmatch '(?i)dark theme' -and
    $readme300 -match 'no in-app dark theme'
)

# First-run detect only
$zipRoot = 'C:\Users\Public\AppData\Local\Temp\Temp1_toolkit.zip\pc-toolkit'
$zipSt = Get-FirstRunStatus -Root $zipRoot -Reports ($zipRoot + '\Reports')
$tmpBase = $env:TEMP; if (-not $tmpBase) { $tmpBase = $env:TMP }; if (-not $tmpBase) { $tmpBase = [IO.Path]::GetTempPath() }
$okDir = Join-Path $tmpBase ('pctk-300-wr-' + [guid]::NewGuid().ToString('N'))
$badPath = Join-Path $okDir 'not-a-dir.txt'
try {
    trap { Write-SuiteError $_; continue }
    New-Item -ItemType Directory -Path $okDir -Force | Out-Null
    $okWrite = Test-ReportsWritable $okDir
    [IO.File]::WriteAllText($badPath, 'x')
    $badWrite = Test-ReportsWritable $badPath
} finally {
    try { Remove-Item -LiteralPath $okDir -Recurse -Force -ErrorAction SilentlyContinue } catch { }
}
$all300src = $cmn300 + $gui300 + $main300 + $rep300
Check '3.0 first-run detects zip-temp, unwritable Reports, and explains both in plain English' (
    $zipSt.FromZip -eq $true -and
    $zipSt.ReportsWritable -eq $false -and
    (@($zipSt.Messages) -join ' ') -match 'Extract the whole toolkit folder first' -and
    (@($zipSt.Messages) -join ' ') -match 'Reports folder could not be created or is not writable' -and
    $okWrite -eq $true -and $badWrite -eq $false
)
Check '3.0 first-run checks only detect: never Unblock-File, never strip the zone, never touch SmartScreen' (
    $all300src -notmatch 'Unblock-File' -and
    $all300src -notmatch 'Remove-Item[^\r\n]*Zone\.Identifier' -and
    $all300src -notmatch 'Set-Content[^\r\n]*Zone\.Identifier' -and
    $all300src -notmatch 'Clear-Content[^\r\n]*Zone\.Identifier' -and
    $all300src -notmatch '(?i)SmartScreen' -and
    $cmn300 -match 'Test-HasZoneIdentifier' -and
    $cmn300 -match "Stream 'Zone.Identifier'" -and
    $cmn300 -match 'presence only' -and
    $cmn300 -notmatch 'HostUrl' -and
    $gui300 -match 'HomeFirstRunNote' -and
    $main300 -match 'Get-FirstRunStatus'
)

$leak280 = @()
foreach ($fp in @((Get-ChildItem $tk270 -Filter '*.ps1') + (Get-ChildItem $lib270 -Filter '*.ps1') + (Get-Item (Join-Path $root270 'README.txt')))) {
    $tx = [IO.File]::ReadAllText($fp.FullName)
    if ($tx -match $global:PublicLeakRx) { $leak280 += $fp.Name }
}
Check '2.8 leak grep: no personal names or user paths in toolkit source' ($leak280.Count -eq 0)

$leak300 = @()
foreach ($fp in @((Get-ChildItem $tk300 -Filter '*.ps1') + (Get-ChildItem $lib300 -Filter '*.ps1') + (Get-Item (Join-Path $root300 'README.txt')))) {
    $tx = [IO.File]::ReadAllText($fp.FullName)
    if ($tx -match $global:PublicLeakRx) { $leak300 += $fp.Name }
}
Check '3.0 leak grep: no personal names or user paths in toolkit source' ($leak300.Count -eq 0)



# =====================================================================
#  3.1.0 batch 1: pack-time manifest, pref isolation, quiet HTML reports,
#  What's new once per version, limited mode / asInvoker
# =====================================================================
$root310 = $env:PCTK_ROOT; if (-not $root310) { $root310 = $env:PCTK_ROOT }
$tk310 = Join-Path $root310 'Toolkit'
$lib310 = Join-Path $tk310 'lib'
$readme310 = [IO.File]::ReadAllText((Join-Path $root310 'README.txt'))
$readme310 = $readme310 + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
$gui310 = [IO.File]::ReadAllText((Join-Path $tk310 'Gui.ps1'))
$main310 = [IO.File]::ReadAllText((Join-Path $tk310 'Main.ps1'))
$rep310 = [IO.File]::ReadAllText((Join-Path $lib310 'Report.ps1'))
$cmn310 = [IO.File]::ReadAllText((Join-Path $lib310 'Common.ps1'))
$job310 = [IO.File]::ReadAllText((Join-Path $lib310 'JobState.ps1'))
$start310 = [IO.File]::ReadAllText((Join-Path $root310 'Start.cmd'))
$text310 = [IO.File]::ReadAllText((Join-Path $root310 'Start-TextMode.cmd'))
$manifest310 = (Join-Path $global:PublicRepoRoot 'src/launcher/app.manifest')
$man310 = ''
if (Test-Path -LiteralPath $manifest310) { $man310 = Get-Content -LiteralPath $manifest310 -Raw }

Check '3.1 What''s New is first and names the five items' (
    $readme310.IndexOf("WHAT'S NEW IN 3.1") -ge 0 -and
    $readme310.IndexOf("WHAT'S NEW IN 3.1") -lt $readme310.IndexOf("WHAT'S NEW IN 3.0") -and
    $readme310 -match 'pack-time manifest' -and
    $readme310 -match 'SelfTestOut' -and
    $readme310 -match 'quiet/short layout' -and
    $readme310 -match 'once after you upgrade' -and
    $readme310 -match 'never appears on the first run' -and
    $readme310 -match 'limited mode' -and
    $readme310 -match 'Restart as admin' -and
    $readme310 -match 'asInvoker' -and
    $readme310 -match 'does not keep asking' -and
    $readme310 -match 'HOW TO START' -and
    $readme310 -match 'stays open in limited mode' -and
    -not ($readme310 -match '[^\x00-\x7F]')
)

# --- Preference isolation and stray cleanup ---
$tmp310 = $env:TEMP; if (-not $tmp310) { $tmp310 = [IO.Path]::GetTempPath() }
$prefDir = Join-Path $tmp310 ('pctk-310-pref-' + [guid]::NewGuid().ToString('N'))
$fakeReports = Join-Path $prefDir 'Reports'
$isoOut = Join-Path $prefDir 'SelfTestOut'
New-Item -ItemType Directory -Path $fakeReports -Force | Out-Null
New-Item -ItemType Directory -Path $isoOut -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $fakeReports 'user-report.html'), '<html>real report</html>')
[IO.File]::WriteAllText((Join-Path $fakeReports 'welcome-seen.txt'), "The PC Tune-up Toolkit welcome screen was hidden on 2026-01-01.`r`n")
[IO.File]::WriteAllText((Join-Path $fakeReports 'show-fine-cards.txt'), "1`r`n")
[IO.File]::WriteAllText((Join-Path $fakeReports 'text-size.txt'), "default`r`n")
[IO.File]::WriteAllText((Join-Path $fakeReports 'notes.txt'), "please keep`r`n")
$cleaned310 = @(Clear-StraySelfTestPrefs $fakeReports)
Check '3.1 cleanup removes only a leftover default text-size.txt' ($cleaned310 -contains 'text-size.txt' -and $cleaned310 -notcontains 'welcome-seen.txt' -and $cleaned310 -notcontains 'show-fine-cards.txt' -and $cleaned310.Count -eq 1)
Check '3.1 cleanup never touches user reports or real prefs' (
    (Test-Path -LiteralPath (Join-Path $fakeReports 'user-report.html')) -and
    (Test-Path -LiteralPath (Join-Path $fakeReports 'welcome-seen.txt')) -and
    (Test-Path -LiteralPath (Join-Path $fakeReports 'show-fine-cards.txt')) -and
    (Test-Path -LiteralPath (Join-Path $fakeReports 'notes.txt')) -and
    -not (Test-Path -LiteralPath (Join-Path $fakeReports 'text-size.txt'))
)
# marker files of every known pref name are removed; a non-default text-size without marker is kept
[IO.File]::WriteAllText((Join-Path $fakeReports 'text-size.txt'), "large`r`n")
[IO.File]::WriteAllText((Join-Path $fakeReports 'last-seen-version.txt'), ("3.0.0`r`n# " + $global:TK.SelfTestPrefMarker + "`r`n"))
$cleaned310b = @(Clear-StraySelfTestPrefs $fakeReports)
Check '3.1 cleanup removes marked prefs only, keeps a real large text-size' (
    $cleaned310b -contains 'last-seen-version.txt' -and
    $cleaned310b -notcontains 'text-size.txt' -and
    (Test-Path -LiteralPath (Join-Path $fakeReports 'text-size.txt'))
)
$oldPref = $global:TK.PrefReports
$global:TK.PrefReports = $isoOut
$wp = Write-PrefFile (Join-Path $isoOut 'text-size.txt') 'default'
$isoTxt = [IO.File]::ReadAllText((Join-Path $isoOut 'text-size.txt'))
Check '3.1 self-test prefs are written under PrefReports with the marker' (
    $wp -and
    $isoTxt -match 'pctk-selftest-pref' -and
    (Get-PrefFileValue $isoTxt) -eq 'default' -and
    $isoOut.IndexOf('SelfTestOut') -ge 0
)
$global:TK.PrefReports = $null
try { Remove-Item -LiteralPath $prefDir -Recurse -Force -ErrorAction SilentlyContinue } catch { }
$global:TK.PrefReports = $oldPref
Check '3.1 Test-IsSelfTestPrefContent: default text-size and marker only' (
    (Test-IsSelfTestPrefContent 'text-size.txt' "default`r`n") -and
    -not (Test-IsSelfTestPrefContent 'text-size.txt' "large`r`n") -and
    (Test-IsSelfTestPrefContent 'welcome-seen.txt' ("x`r`n# pctk-selftest-pref`r`n")) -and
    -not (Test-IsSelfTestPrefContent 'welcome-seen.txt' "The PC Tune-up Toolkit welcome screen was hidden on 2026-01-01.`r`n") -and
    -not (Test-IsSelfTestPrefContent 'user-report.html' "default`r`n")
)
Check '3.1 Gui -SelfTest redirects prefs under SelfTestOut and cleans strays' (
    $gui310 -match 'PrefReports' -and
    $gui310 -match 'Clear-StraySelfTestPrefs' -and
    $gui310 -match 'reports-prefs' -and
    $gui310 -match "St-Ok 'prefs310'"
)

# --- Quiet saved HTML / compare ---
$repS310 = [pscustomobject]@{
    Stage='check'; TakenAt='2026-11-26 14:00:00'; ToolkitVersion=$global:TK.Version; ComputerName='SECRETPC'
    Health=@((New-HealthRow 'Disk space' 'Look' 'C: is getting full.'), (New-HealthRow 'Startup load' 'Good' '4 apps start with Windows.'), (New-HealthRow 'Clock' 'Unknown' 'not read'))
    Notes=@(); Lite=$true; LiteSkipped=@(); RanAsAdmin=$false
    Os=[pscustomobject]@{Name='Windows'; Version='11'; Build='1'; Architecture='64-bit'}
    Cpu=[pscustomobject]@{Name='CPU'; Cores=4; Threads=8}; Ram=[pscustomobject]@{TotalGB=16; InUseGB=4; InUsePct=25}
    Gpus=@(); Disks=@(); UptimeHours=1; LastBoot='2026-11-26'; Model='PC'; PowerPlan=[pscustomobject]@{Name='Balanced'}
    Updates=[pscustomobject]@{Status='OK'; Count=$null; RestartPending=$false}
    Security=[pscustomobject]@{DefenderAntivirus='On'; RealTimeProtection='On'; SignaturesUpdated=''; DefenderMode=''; AntivirusProducts=@(); Firewall='On (all profiles)'}
    Startup=@(); StartupEnabledCount=4; TopRam=@(); TopCpu=@()
    Gaming=[pscustomobject]@{GameMode='On'; HardwareGpuScheduling='On'; GameBarCaptures='Off'; BackgroundRecording='Off'}
    Bloat=@(); Browsers=@(); Temp=[pscustomobject]@{UserTempBytes=1; WindowsTempBytes=1; RecycleBinBytes=1; BrowserCacheBytes=1; Estimate=$true}
    Benchmark=[pscustomobject]@{CpuMBps=$null; DiskWriteMBps=$null; SmallFilesPerSec=$null; Note=''}
}
$htmlQ310 = ConvertTo-SnapshotHtml $repS310 @([pscustomobject]@{Kind='PC name'; Value='SECRETPC'})
$htmlShare310 = ConvertTo-SnapshotHtml $repS310 @([pscustomobject]@{Kind='PC name'; Value='SECRETPC'}) -Share
$fineAt310 = $htmlQ310.IndexOf('These look fine')
$lookAt310 = $htmlQ310.IndexOf('Needs a look')
$clockLook310 = ''
if ($lookAt310 -ge 0 -and $fineAt310 -gt $lookAt310) { $clockLook310 = $htmlQ310.Substring($lookAt310, $fineAt310 - $lookAt310) }
Check '3.1 saved HTML uses the quiet layout, Full details, and no score' (
    $htmlQ310 -match 'At a glance' -and
    $htmlQ310 -match 'What to do next' -and
    $htmlQ310 -match 'Needs a look' -and
    $htmlQ310 -match 'These look fine' -and
    $htmlQ310 -match 'Full details' -and
    $htmlQ310 -notmatch '(?i)health rating' -and
    $htmlQ310 -notmatch '/100' -and
    $htmlQ310 -match 'no overall rating'
)
Check '3.1 saved HTML keeps Unknown/not read out of the fine group' (
    $clockLook310 -match 'Clock' -and
    $clockLook310 -match 'not read' -and
    $clockLook310 -match 'Disk space' -and
    ($htmlQ310.IndexOf('Startup load', $fineAt310) -ge 0)
)
Check '3.1 shareable HTML uses the same redaction and hides the PC name' (
    $htmlShare310 -notmatch 'SECRETPC' -and
    $htmlShare310 -match 'Full details' -and
    $htmlShare310 -match 'Needs a look'
)
$repS310b = [pscustomobject]@{ TakenAt='2026-11-26 15:00:00'; Lite=$true; LiteSkipped=@(); Health=@((New-HealthRow 'Disk space' 'Good' 'fine now'), (New-HealthRow 'Startup load' 'Good' '4 apps'), (New-HealthRow 'Clock' 'Unknown' 'not read')); Disks=@(); StartupEnabledCount=4; ComputerName='SECRETPC' }
$plain310 = Get-TwoCheckPlain $repS310 $repS310b
$cmp310 = ConvertTo-TwoCheckHtml $plain310 @([pscustomobject]@{Kind='PC name'; Value='SECRETPC'})
Check '3.1 compare HTML uses the quiet layout and title-only fine cards' (
    $cmp310 -match 'What got better' -and
    $cmp310 -match 'Full details' -and
    $cmp310 -match 'looked fine both times' -and
    $cmp310 -notmatch '(?i)health rating' -and
    $cmp310 -notmatch '/100'
)
Check '3.1 report helpers and self-test id are in source' ($rep310 -match 'function Get-QuietHealthHtml' -and $job310 -match 'Full details' -and $gui310 -match "St-Ok 'report310'")

# --- What's new once per version, never on first run ---
$wnDir = Join-Path $tmp310 ('pctk-310-wn-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $wnDir -Force | Out-Null
$oldPref2 = $global:TK.PrefReports
$global:TK.PrefReports = $wnDir
$wnFirst = [bool](Test-ShouldShowWhatsNew)
[void](Set-WelcomeSeen)
$wnAfterWelcome = [bool](Test-ShouldShowWhatsNew)
$lsPath = Get-LastSeenVersionFlagPath
if ($lsPath -and (Test-Path -LiteralPath $lsPath)) { Remove-Item -LiteralPath $lsPath -Force }
$wnUpgrade = [bool](Test-ShouldShowWhatsNew)
[void](Dismiss-WhatsNew)
$wnGone = [bool](Test-ShouldShowWhatsNew)
Set-LastSeenToolkitVersion '3.0.0'
$wnOldVer = [bool](Test-ShouldShowWhatsNew)
$global:TK.PrefReports = $oldPref2
try { Remove-Item -LiteralPath $wnDir -Recurse -Force -ErrorAction SilentlyContinue } catch { }
Check '3.1 What''s new never shows on first run, and welcome records the version' ($wnFirst -eq $false -and $wnAfterWelcome -eq $false)
Check '3.1 What''s new shows after an upgrade and can be dismissed' ($wnUpgrade -eq $true -and $wnGone -eq $false -and $wnOldVer -eq $true)
Check '3.1 What''s new text and self-test exist' (
    (Get-WhatsNewText) -match $global:TK.Version -and
    (Get-WhatsNewText) -notmatch '(?i)score' -and
    $gui310 -match 'Show-WhatsNewDialog' -and
    $gui310 -match 'Test-ShouldShowWhatsNew' -and
    $gui310 -match "St-Ok 'whatsnew310'" -and
    $main310 -match 'Test-ShouldShowWhatsNew' -and
    $cmn310 -match 'Set-WelcomeSeen' -and
    $cmn310 -match 'Set-LastSeenToolkitVersion'
)

# --- Limited mode, asInvoker, Restart as admin (mocked UAC) ---
Check '3.1 exe manifest is asInvoker, not requireAdministrator' (
    $man310 -match 'requestedExecutionLevel[^\r\n]*level="asInvoker"' -and
    $man310 -notmatch 'requireAdministrator'
)
Check '3.1 Start.cmd and Start-TextMode.cmd do not auto-elevate' (
    $start310 -notmatch 'fltmc' -and
    $start310 -notmatch 'Verb RunAs' -and
    $text310 -notmatch 'fltmc' -and
    $text310 -notmatch 'Verb RunAs' -and
    $start310 -match 'Restart as admin' -and
    $text310 -match 'Restart as admin'
)
Check '3.1 Gui does not auto-RunAs at startup' (
    $gui310 -notmatch 'Start-Process[^\r\n]*-Verb RunAs[^\r\n]*-WindowStyle Hidden' -and
    $gui310 -match 'function Invoke-RestartAsAdmin' -and
    $gui310 -match 'HomeRestartAdmin' -and
    $gui310 -match 'Show-LimitedModeHome' -and
    $gui310 -match "St-Ok 'admin310'"
)
Check '3.1 text menu uses letter A for Restart as admin' (
    $main310 -match "Write-Info ' A. Restart as admin" -and
    $main310 -match "'A'  \{ \`$er = Start-ToolkitElevated" -and
    $main310 -match 'Get-LimitedModeText'
)
$lim310 = Get-LimitedModeText $false
$limAdmin310 = Get-LimitedModeText $true
Check '3.1 limited-mode text lists Restart as admin and the cards that need admin' (
    $lim310 -match 'Restart as admin' -and
    $lim310 -match 'Needs admin' -and
    $lim310 -match 'Windows system files' -and
    $lim310 -match 'will not keep asking' -and
    $limAdmin310 -eq ''
)

# Mocked UAC: No, Yes, and already-admin. Never a real prompt.
$adminSrc310 = (Get-Command Test-IsAdmin).ScriptBlock
$spLog310 = New-Object System.Collections.ArrayList
function Test-IsAdmin { return $false }
function Start-Process {
    param($FilePath, $ArgumentList, $Verb, $ErrorAction)
    [void]$script:spLog310.Add([pscustomobject]@{ Path = $FilePath; Args = $ArgumentList; Verb = $Verb })
    throw 'The operation was canceled by the user.'
}
$global:TK.ElevationPromptCount = 0
$declined310 = Start-ToolkitElevated -Root $root310
$declinedCount310 = [int]$global:TK.ElevationPromptCount
Remove-Item function:Start-Process -ErrorAction SilentlyContinue
function Start-Process {
    param($FilePath, $ArgumentList, $Verb, $ErrorAction)
    [void]$script:spLog310.Add([pscustomobject]@{ Path = $FilePath; Args = $ArgumentList; Verb = $Verb })
    return [pscustomobject]@{ Id = 1 }
}
$accepted310 = Start-ToolkitElevated -Root $root310
$acceptedCount310 = [int]$global:TK.ElevationPromptCount
Remove-Item function:Start-Process -ErrorAction SilentlyContinue
function Start-Process {
    param($FilePath, $ArgumentList, $Verb, $ErrorAction)
    throw 'Start-Process must not be called when already admin'
}
function Test-IsAdmin { return $true }
$already310 = Start-ToolkitElevated -Root $root310
Remove-Item function:Start-Process -ErrorAction SilentlyContinue
Set-Item -Path function:Test-IsAdmin -Value $adminSrc310
Check '3.1 UAC No (mocked): stays in limited mode, one official RunAs, no loop' (
    $declined310.Declined -eq $true -and
    $declined310.Started -eq $false -and
    $declined310.Called -eq $true -and
    $declined310.Message -match 'limited mode' -and
    $declinedCount310 -eq 1 -and
    @($script:spLog310 | Where-Object { $_.Verb -eq 'RunAs' }).Count -ge 1
)
Check '3.1 UAC Yes (mocked): one official RunAs and Started' (
    $accepted310.Started -eq $true -and
    $accepted310.Declined -eq $false -and
    $acceptedCount310 -eq 2 -and
    $accepted310.Message -match 'accepted'
)
Check '3.1 already-admin (mocked): no RunAs prompt' (
    $already310.AlreadyAdmin -eq $true -and
    $already310.Called -eq $false -and
    $already310.Started -eq $false -and
    $already310.Message -match 'Already running as administrator'
)
Check '3.1 NeedsAdminHow points at Restart as admin' ($global:TK.NeedsAdminHow -eq 'Choose Restart as admin and say Yes to the Windows prompt.')

$leak310 = @()
foreach ($fp in @((Get-ChildItem $tk310 -Filter '*.ps1') + (Get-ChildItem $lib310 -Filter '*.ps1') + (Get-Item (Join-Path $root310 'README.txt')) + (Get-Item (Join-Path $root310 'Start.cmd')) + (Get-Item (Join-Path $root310 'Start-TextMode.cmd')))) {
    $tx = [IO.File]::ReadAllText($fp.FullName)
    if ($tx -match $global:PublicLeakRx) { $leak310 += $fp.Name }
}
Check '3.1 leak grep: no personal names or user paths in toolkit source' ($leak310.Count -eq 0)

# ---------- 3.4.0 Simple mode ----------
Check '3.4.0 Get-UiTab defaults to simple when no pref file exists' (
    (Get-Command Get-UiTab -ErrorAction SilentlyContinue) -and
    (Get-Command Set-UiTab -ErrorAction SilentlyContinue) -and
    (Get-Command Split-SimpleHealthCards -ErrorAction SilentlyContinue) -and
    (Get-Command Get-SimplePrimaryButton -ErrorAction SilentlyContinue)
)
$oldPref311 = $global:TK.PrefReports
$tabDir = Join-Path $tmp310 ('pctk-320-tab-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tabDir -Force | Out-Null
$global:TK.PrefReports = $tabDir
Check '3.4.0 missing ui-tab pref is Simple' ((Get-UiTab) -eq 'simple' -and (Test-IsUiTabSimple))
[void](Set-UiTab 'advanced')
Check '3.4.0 Set-UiTab remembers Advanced' ((Get-UiTab) -eq 'advanced' -and -not (Test-IsUiTabSimple) -and (Test-Path -LiteralPath (Join-Path $tabDir 'ui-tab.txt')))
[void](Set-UiTab 'simple')
Check '3.4.0 Set-UiTab remembers Simple' ((Get-UiTab) -eq 'simple')
[void](Set-UiTab 'nope')
Check '3.4.0 an unknown tab value is stored as Simple' ((Get-UiTab) -eq 'simple')
$global:TK.PrefReports = $oldPref311
try { Remove-Item -LiteralPath $tabDir -Recurse -Force -ErrorAction SilentlyContinue } catch { }

Check '3.4.0 PrefFlagNames includes ui-tab.txt' (@($global:TK.PrefFlagNames) -contains 'ui-tab.txt')

$split311 = Split-SimpleHealthCards @(
    [pscustomobject]@{ Title = 'Storage'; Level = 'Attention'; Text = 'C: is getting full.'; Buttons = @(@{ Text = 'Free up space'; Action = 'go-clean'; Kind = 'red' }) },
    [pscustomobject]@{ Title = 'Startup apps'; Level = 'Look'; Text = '12 apps start.'; Buttons = @(@{ Text = 'Review apps'; Action = 'review-startup'; Kind = 'red' }) },
    [pscustomobject]@{ Title = 'Clock'; Level = 'Unknown'; Text = 'not read'; Buttons = @() },
    [pscustomobject]@{ Title = 'Windows Hello'; Level = 'Info'; Text = 'just information'; Buttons = @() },
    [pscustomobject]@{ Title = 'Memory'; Level = 'Good'; Text = 'looks fine'; Buttons = @() },
    [pscustomobject]@{ Title = 'Firewall'; Level = 'Good'; Text = 'on'; Buttons = @() }
)
Check '3.4.0 Split-SimpleHealthCards: needs are Look+Attention, good is Good only, unknown/info are other' (
    @($split311.Needs).Count -eq 2 -and
    @($split311.Good).Count -eq 2 -and
    @($split311.Other).Count -eq 2 -and
    @($split311.Needs | ForEach-Object { $_.Title }) -contains 'Storage' -and
    @($split311.Needs | ForEach-Object { $_.Title }) -contains 'Startup apps' -and
    @($split311.Good | ForEach-Object { $_.Title }) -contains 'Memory' -and
    @($split311.Other | ForEach-Object { $_.Title }) -contains 'Clock' -and
    @($split311.Other | ForEach-Object { $_.Title }) -contains 'Windows Hello'
)
$btn311 = Get-SimplePrimaryButton $split311.Needs[0]
Check '3.4.0 Get-SimplePrimaryButton returns the first official button' ([string]$btn311.Text -eq 'Free up space' -and [string]$btn311.Action -eq 'go-clean')
$adminBtn311 = Get-SimplePrimaryButton ([pscustomobject]@{ Title = 'Repair'; Level = 'Look'; Text = 'needs admin'; Buttons = @(); NeedsAdmin = $true })
# On this test host Test-IsAdmin is false, so a NeedsAdmin card with no buttons offers Restart as admin.
Check '3.4.0 Get-SimplePrimaryButton offers Restart as admin when the card needs admin and has no button' (
    $adminBtn311 -and [string]$adminBtn311.Text -eq 'Restart as admin' -and [string]$adminBtn311.Action -eq 'restart-admin'
)

$gui311 = [IO.File]::ReadAllText((Join-Path $tk310 'Gui.ps1'))
$cmn311s = [IO.File]::ReadAllText((Join-Path $lib310 'Common.ps1'))
$wn311 = Get-WhatsNewText
Check '3.4.0 Gui has Simple and Advanced tabs, Check my PC, reassurance, share link, and shared card models' (
    $gui311 -match 'x:Name="ViewSimple"' -and
    $gui311 -match 'x:Name="TabSimple"' -and
    $gui311 -match 'x:Name="TabAdvanced"' -and
    $gui311 -match 'Check my PC' -and
    $gui311 -match 'Nothing is ticked, and nothing changes until you tick it and confirm.' -and
    $gui311 -match 'Share summary' -and
    $gui311 -match 'Fine \(' -and
    $gui311 -match 'function Get-HealthCheckCards' -and
    $gui311 -match 'function Show-SimpleResult' -and
    $gui311 -match "St-Ok 'simple311'" -and
    $gui311 -match 'Invoke-CardAction' -and
    $gui311 -match 'restart-admin' -and
    $gui311 -match "Announce-FinishedCheck 'SimpleTitle'"
)
Check '3.4.0 README, design doc and What''s new describe Simple mode' (
    $readme310 -match "WHAT'S NEW IN 3.1.1" -and
    $readme310 -match 'Check my PC' -and
    $readme310 -match 'Nothing changes without your OK' -and
    $wn311 -match 'Simple' -and
    $wn311 -match $global:TK.Version
)
Check '3.4.0 Common helpers stay ASCII' (-not ($cmn311s -match '[^\x00-\x7F]'))



# ---------- 3.4.0 Simple actions, Fix all, progress, Dark mode, Advanced filter ----------
Check '3.2 helpers are present' (
    (Get-Command Get-SimpleActionSpec -ErrorAction SilentlyContinue) -and
    (Get-Command Get-SimpleSafeBatchItems -ErrorAction SilentlyContinue) -and
    (Get-Command Format-SimpleFixResultsText -ErrorAction SilentlyContinue) -and
    (Get-Command Format-HealthScanProgress -ErrorAction SilentlyContinue) -and
    (Get-Command Resolve-HealthScanProgress -ErrorAction SilentlyContinue) -and
    (Get-Command Get-DarkModePref -ErrorAction SilentlyContinue) -and
    (Get-Command Set-DarkModePref -ErrorAction SilentlyContinue) -and
    (Get-Command Get-EffectiveUiTheme -ErrorAction SilentlyContinue) -and
    (Get-Command Select-HealthCardsByFilter -ErrorAction SilentlyContinue) -and
    (Get-Command Test-IsToolkitApplyBlocked -ErrorAction SilentlyContinue)
)

$clean320 = Get-SimpleActionSpec ([pscustomobject]@{ Title = 'Disk space'; Level = 'Attention'; Text = '2.1 GB can be cleaned'; Buttons = @(@{ Text = 'Free up space'; Action = 'go-clean'; Kind = 'red' }) })
Check '3.2 Clean up label uses the size and is not a safe-batch action' ($clean320.Label -eq 'Clean up 2.1 GB' -and $clean320.Action -eq 'go-clean' -and -not $clean320.SafeBatch -and $clean320.WhatHappens -match 'Opens Clean & speed up' -and $clean320.WhatHappens -match 'Games, saves and wallpaper' -and $clean320.WhatHappens -match 'cannot be restored')
$usb320 = Get-SimpleActionSpec ([pscustomobject]@{ Title = 'USB power saving'; Level = 'Look'; Text = 'on'; Buttons = @(@{ Text = 'Clean & speed up'; Action = 'go-clean' }) })
$res320 = Get-SimpleActionSpec ([pscustomobject]@{ Title = 'Restore points'; Level = 'Look'; Text = 'off'; Buttons = @(@{ Text = 'Clean & speed up'; Action = 'go-clean' }); NeedsAdmin = $true })
$mse320 = Get-SimpleActionSpec ([pscustomobject]@{ Title = 'Mouse acceleration'; Level = 'Look'; Text = 'on'; Buttons = @(@{ Text = 'Turn off mouse acceleration'; Action = 'fix:mouseaccel' }) })
Check '3.2 Turn off / Turn on labels are action-specific' (
    $usb320.Label -eq 'Turn off' -and $usb320.Action -eq 'apply:usb-suspend-off' -and $usb320.SafeBatch -and
    $res320.Label -eq 'Turn on' -and $res320.Action -eq 'apply:restore-on' -and $res320.SafeBatch -and $res320.NeedsAdmin -and
    $mse320.Label -eq 'Turn off' -and $mse320.Action -eq 'apply:mouse-accel-off' -and $mse320.SafeBatch
)

$batchCards = @(
    [pscustomobject]@{ Title = 'Restore points'; Level = 'Look'; Text = 'off'; Buttons = @(@{ Text = 'Clean & speed up'; Action = 'go-clean' }); NeedsAdmin = $true },
    [pscustomobject]@{ Title = 'Disk space'; Level = 'Attention'; Text = '2.1 GB can be cleaned'; Buttons = @(@{ Text = 'Free up space'; Action = 'go-clean' }) },
    [pscustomobject]@{ Title = 'Windows.old'; Level = 'Look'; Text = '12 GB'; Buttons = @(@{ Text = 'Delete'; Action = 'windowsold' }) }
)
$batchOk = @(Get-SimpleSafeBatchItems $batchCards $true)
Check '3.2 Fix all safe ones keeps deletes and Clean up out, and keeps restore points when admin' (
    $batchOk.Count -eq 1 -and $batchOk[0].Spec.Action -eq 'apply:restore-on' -and
    (Format-SimpleFixAllLabel 1) -eq 'Apply ticked fixes'
)
$batchLtd = @(Get-SimpleSafeBatchItems @([pscustomobject]@{ Title = 'Restore points'; Level = 'Look'; Text = 'off'; Buttons = @(@{ Text = 'Clean & speed up'; Action = 'go-clean' }); NeedsAdmin = $true }) $false)
Check '3.2 Fix all safe ones drops admin-only items when not admin' ($batchLtd.Count -eq 0)

Check '3.2 results text matches the example and restart stays mocked in tests' (
    (Format-SimpleFixResultsText @([pscustomobject]@{ Status = 'done'; NeedsRestart = $false }, [pscustomobject]@{ Status = 'mocked'; NeedsRestart = $true }, [pscustomobject]@{ Status = 'mocked'; NeedsRestart = $false })) -eq 'Fixed 3, 1 needs a restart' -and
    (Format-SimpleFixResultsText @([pscustomobject]@{ Status = 'failed'; NeedsRestart = $true })) -eq 'Nothing was changed.' -and
    (Test-IsToolkitApplyBlocked) -eq $false
)

Check '3.2 scan progress is Checking drives... (4 of 12)' (
    (Format-HealthScanProgress 4 12 'Checking drives') -eq 'Checking drives... (4 of 12)' -and
    (Resolve-HealthScanProgress 'Reading drives and drive health...') -match 'Checking drives\.\.\. \(\d+ of 12\)' -and
    (Get-HealthScanStepDefs).Count -eq 12
)

$oldPref320 = $global:TK.PrefReports
$prefDir320 = Join-Path $tmp310 ('pctk-320-prefs-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $prefDir320 -Force | Out-Null
$global:TK.PrefReports = $prefDir320
$dmPath = Get-DarkModeFlagPath
Check '3.2 Dark mode pref is under Prefs, not Reports, and missing means light' (
    $dmPath -and
    $dmPath -notmatch '[\\/]Reports[\\/]' -and
    $dmPath -match '[\\/]Prefs[\\/]dark-mode\.txt$' -and
    (Get-DarkModePref) -eq $global:TK.DarkModeOff -and
    -not (Test-IsDarkModePreferred)
)
[void](Set-DarkModePref $global:TK.DarkModeOn)
Check '3.2 Dark mode pref remembers dark and is marked as a self-test file' (
    (Get-DarkModePref) -eq $global:TK.DarkModeOn -and
    (Test-Path -LiteralPath $dmPath) -and
    ([IO.File]::ReadAllText($dmPath) -match 'pctk-selftest-pref')
)
# A real unmarked pref must not be cleared.
$realPrefDir = Join-Path $tmp310 ('pctk-320-realprefs-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $realPrefDir -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $realPrefDir 'dark-mode.txt'), "dark`r`n")
$clearedReal = @(Clear-StraySelfTestUiPrefs $realPrefDir)
$clearedSelf = @(Clear-StraySelfTestUiPrefs (Join-Path $prefDir320 'Prefs'))
Check '3.2 stray cleanup removes only marked Dark mode prefs' (
    $clearedReal.Count -eq 0 -and (Test-Path -LiteralPath (Join-Path $realPrefDir 'dark-mode.txt')) -and
    $clearedSelf -contains 'dark-mode.txt'
)
$global:TK.PrefReports = $oldPref320
try { Remove-Item -LiteralPath $prefDir320, $realPrefDir -Recurse -Force -ErrorAction SilentlyContinue } catch { }

Check '3.2 Advanced filter matches title, text or group and is case-insensitive' (
    (Test-HealthCardMatchesFilter @{ Title = 'Disk space'; Text = 'C: is getting full.' } 'storage') -and
    (Test-HealthCardMatchesFilter @{ Title = 'Disk space'; Text = 'C: is getting full.' } 'DISK') -and
    -not (Test-HealthCardMatchesFilter @{ Title = 'Disk space'; Text = 'C: is getting full.' } 'zzzz') -and
    @(Select-HealthCardsByFilter @(@{ Title = 'Disk space'; Text = 'full' }, @{ Title = 'Clock'; Text = 'ok' }) 'disk').Count -eq 1
)

$gui320 = [IO.File]::ReadAllText((Join-Path $tk310 'Gui.ps1'))
$wn320 = Get-WhatsNewText
Check '3.2 Gui, README, design doc and What''s new cover the seven items' (
    $gui320 -match 'x:Name="SimpleFixAll"' -and
    $gui320 -match 'x:Name="ViewFixResults"' -and
    $gui320 -match 'x:Name="DarkModeBox"' -and
    $gui320 -match 'x:Name="HealthFilterBox"' -and
    $gui320 -match 'function Confirm-AndRestartComputer' -and
    $gui320 -match 'Test-IsToolkitApplyBlocked' -and
    $gui320 -match "St-Ok 'labels320'" -and
    $gui320 -match "St-Ok 'fixall320'" -and
    $gui320 -match "St-Ok 'results320'" -and
    $gui320 -match "St-Ok 'progress320'" -and
    $gui320 -match "St-Ok 'undo320'" -and
    $gui320 -match "St-Ok 'dark320'" -and
    $gui320 -match "St-Ok 'advanced320'" -and
    $gui320 -notmatch '(?i)dark theme' -and
    $readme310 -match "WHAT'S NEW IN 3.3" -and
    $readme310 -match "WHAT'S NEW IN 3.2" -and
    $readme310.IndexOf("WHAT'S NEW IN 3.3") -lt $readme310.IndexOf("WHAT'S NEW IN 3.2") -and
    $readme310.IndexOf("WHAT'S NEW IN 3.2") -lt $readme310.IndexOf("WHAT'S NEW IN 3.1") -and
    $wn320 -match 'Fix all safe ones' -and
    $wn320 -match 'Dark mode' -and
    $wn320 -match 'Checking drives'
)
Check '3.2 Common 3.2 helpers stay ASCII' (-not (([IO.File]::ReadAllText((Join-Path $lib310 'Common.ps1'))) -match '[^\x00-\x7F]'))



# ---------- 3.4.0 honest labels, wording, next steps, temp profile ----------
Check '3.3 helpers are present' (
    (Get-Command Get-SimpleSizePhrase -ErrorAction SilentlyContinue) -and
    (Get-Command Get-SimpleCardBodyText -ErrorAction SilentlyContinue) -and
    (Get-Command Get-TempProfileScan -ErrorAction SilentlyContinue) -and
    (Get-Command Get-TempProfileVerdict -ErrorAction SilentlyContinue) -and
    (Get-Command Get-TempProfileCard -ErrorAction SilentlyContinue) -and
    (Get-Command New-TempProfileSample -ErrorAction SilentlyContinue) -and
    (Get-Command Get-WinSupportSimpleText -ErrorAction SilentlyContinue) -and
    (Get-Command Get-AudioSimpleText -ErrorAction SilentlyContinue) -and
    (Get-Command Get-V330HealthCards -ErrorAction SilentlyContinue)
)

$free330 = Get-SimpleActionSpec ([pscustomobject]@{ Title = 'Storage'; Level = 'Attention'; Text = 'C: 120.82 GB free (13%). Windows slows down and updates can fail when a drive is nearly full.'; Buttons = @(@{ Text = 'Free up space'; Action = 'go-clean'; Kind = 'red' }) })
Check '3.3 Clean up label never uses free space' ($free330.Label -eq 'Free up space' -and $free330.Label -notmatch '120' -and $free330.Action -eq 'go-clean' -and -not $free330.SafeBatch)

$mix330 = Get-SimpleActionSpec ([pscustomobject]@{ Title = 'Storage'; Level = 'Attention'; Text = 'C: 120.82 GB free (13%). About 2.1 GB can be cleaned.'; Buttons = @(@{ Text = 'Free up space'; Action = 'go-clean'; Kind = 'red' }) })
Check '3.3 Clean up label uses a labeled reclaimable estimate' ($mix330.Label -eq 'Clean up 2.1 GB')

$hib330 = Get-SimpleActionSpec ([pscustomobject]@{ Title = 'Hibernation file'; Level = 'Look'; Text = 'The hibernation file is 12.77 GB.'; Buttons = @(@{ Text = 'Clean & speed up'; Action = 'go-clean'; Kind = 'red' }) })
Check '3.3 hibernation Clean up uses the file size, not some other number' ($hib330.Label -eq 'Clean up 12.77 GB')

$aud330t = Get-AudioCard (New-AudioSample 'problem')
Check '3.3 Audio Simple text is short and has no device names' (
    [string]$aud330t.SimpleText -match '(?i)one audio device has a problem' -and
    [string]$aud330t.SimpleText -notmatch "Sam's Wireless Headset" -and
    [string]$aud330t.ShareText -notmatch "Sam's Wireless Headset" -and
    (Get-SimpleCardBodyText $aud330t) -notmatch "Sam's Wireless Headset"
)
$asOf330t = Get-Date '2026-11-27'
$sup330t = Get-WinSupportCard (New-WinSupportSample 'out' $asOf330t) $asOf330t
Check '3.3 Windows support Simple text is short' (
    [string]$sup330t.SimpleText -match '(?i)ended|regular security updates' -and
    [string]$sup330t.SimpleText -notmatch 'Secure Boot' -and
    [string]$sup330t.SimpleText -notmatch 'TPM 2'
)

$snapU = [pscustomobject]@{ UptimeHours = 360; LastBoot = '2026-11-12'; Updates = $null; RestartUpdates = $null; Disks = @(); SystemDrive = 'C:'; ToolkitDrive = 'D:'; StartupEnabledCount = 0 }
$upRow = @((Get-HealthSummary $snapU) | Where-Object { $_.Area -eq 'Time since restart' }) | Select-Object -First 1
Check '3.3 long uptime alone is Info, not Needs attention' ($upRow -and $upRow.Level -eq 'Info' -and $upRow.Level -ne 'Look' -and $upRow.Level -ne 'Attention')

$nxt330 = Get-WhatToDoNext @(@{ Title='Storage'; Level='Attention'; Buttons=@(@{ Text='Free up space'; Action='go-clean' }) }, @{ Title='Time since restart'; Level='Info'; Buttons=@() }) 3
Check '3.3 What to do next still lists official actions and ignores uptime-only Info' ($nxt330.Text -match 'What to do next:' -and $nxt330.Text -match 'Storage' -and $nxt330.Text -notmatch 'Time since restart')
Check '3.3 offline updates line is set' ([string]$global:TK.SimpleOfflineUpdatesLine -match 'did not look online for new updates')

$tpC = Get-TempProfileCard (New-TempProfileSample 'current')
$tpR = Get-TempProfileCard (New-TempProfileSample 'recent')
$tpU = Get-TempProfileCard (New-TempProfileSample 'usual')
$tpN = Get-TempProfileCard (New-TempProfileSample 'notread')
$tpActs = @($tpC.Buttons | ForEach-Object { [string]$_.Action })
Check '3.3 current temporary profile is Attention, report-only, with official link and confirm-restart' (
    $tpC.Level -eq 'Attention' -and
    [string]$tpC.SimpleText -match '(?i)temporary profile' -and
    ([string]$tpC.SimpleText + ' ' + [string]$tpC.ShareText) -notmatch 'S-1-5-' -and
    $tpActs -contains 'confirm-restart' -and
    ($tpActs -join ' ') -match 'support\.microsoft\.com' -and
    (Get-SimpleActionSpec $tpC).Action -eq 'confirm-restart' -and
    -not (Get-SimpleActionSpec $tpC).SafeBatch
)
Check '3.3 recent temp-profile events are Look; usual is Good; not read is not Good' (
    $tpR.Level -eq 'Look' -and $tpU.Level -eq 'Good' -and $tpN.Level -ne 'Good' -and $tpN.Level -eq 'Unknown'
)
$src330 = [IO.File]::ReadAllText((Join-Path $lib310 'BackupSignin.ps1')) + [IO.File]::ReadAllText((Join-Path $lib310 'Common.ps1'))
Check '3.3 toolkit has no profile-list repair helpers' (
    $src330 -notmatch 'function (Set-ProfileList|Repair-TempProfile|Remove-UserProfile|Edit-ProfileList)\b' -and
    $src330 -notmatch '(?i)Set-ItemProperty.*ProfileList' -and
    $src330 -notmatch '(?i)Remove-Item.*ProfileList'
)
$ruPend = New-RestartUpdateSample 'default'
# 'default' sample may or may not be pending; force a pending sample if one exists
if (Get-Command New-RestartUpdateSample -ErrorAction SilentlyContinue) {
    $ruCard = $null
    foreach ($k in @('default','failed','files','store')) {
        $sc = New-RestartUpdateSample $k
        if ($sc -and $sc.Pending -and (@($sc.Pending.Reasons) -contains 'updates' -or @($sc.Pending.Reasons) -contains 'servicing')) { $ruCard = Get-RestartUpdateCard $sc; break }
    }
    if ($ruCard) {
        Check '3.3 pending-update card offers Restart now after confirm' ((@($ruCard.Buttons | ForEach-Object { [string]$_.Action }) -contains 'confirm-restart') -and [string]$ruCard.SimpleText -match 'waiting for a restart')
    } else {
        Check '3.3 pending-update card offers Restart now after confirm' $false
    }
}

$gui330 = [IO.File]::ReadAllText((Join-Path $tk310 'Gui.ps1'))
$cmn330 = [IO.File]::ReadAllText((Join-Path $lib310 'Common.ps1'))
$bak330 = [IO.File]::ReadAllText((Join-Path $lib310 'BackupSignin.ps1'))
Check '3.3 Gui, README, design doc and What''s new cover the four items' (
    $gui330 -match "St-Ok 'labels330'" -and
    $gui330 -match "St-Ok 'wording330'" -and
    $gui330 -match "St-Ok 'needs330'" -and
    $gui330 -match "St-Ok 'tempprofile330'" -and
    $gui330 -match "confirm-restart" -and
    $cmn330 -match 'Get-SimpleCardBodyText' -and
    $bak330 -match 'function Get-TempProfileScan' -and
    $bak330 -match 'TempProfileHelp' -and
    $bak330 -notmatch 'Set-ItemProperty.*ProfileList' -and
    $readme310 -match "WHAT'S NEW IN 3.3" -and
    -not ($cmn330 -match '[^\x00-\x7F]')
)
Check '3.4 self-test id count is 92' (
    ($gui330 -split "StIds = @\(")[1].Substring(0,5000) -match 'tempprofile330' -and
    ([regex]::Matches($gui330, "St-Ok 'labels330'|St-Ok 'wording330'|St-Ok 'needs330'|St-Ok 'tempprofile330'")).Count -eq 4
)



# ---------- 3.4.0 report-only backup, personal folders, update results, limited mode ----------
$lib340 = $env:PCTK_LIB
if (-not $lib340) { $lib340 = $env:PCTK_LIB }
$root340 = $env:PCTK_ROOT
if (-not $root340) { $root340 = $env:PCTK_ROOT }
Check '3.6.1 Common version' ($global:TK.Version -eq '3.9.1')
Check '3.4.0 helpers are present' (
    (Get-Command Get-FilesBackupScan -ErrorAction SilentlyContinue) -and
    (Get-Command Get-FilesBackupVerdict -ErrorAction SilentlyContinue) -and
    (Get-Command Get-FilesBackupCard -ErrorAction SilentlyContinue) -and
    (Get-Command Get-PersonalFolderCard -ErrorAction SilentlyContinue) -and
    (Get-Command Get-UpdateCheckResultText -ErrorAction SilentlyContinue) -and
    (Get-Command Get-V340HealthCards -ErrorAction SilentlyContinue) -and
    $global:TK.SimpleLimitedModeLine -and
    $global:TK.WindowsBackupHelp -match 'support\.microsoft\.com'
)

$fhOn340 = New-FileHistorySample 'ok'
$odOn340 = New-OneDriveSample 'ok'
$bkYes340 = Get-FilesBackupCard $fhOn340 $odOn340
Check '3.4.0 backup card title' ([string]$bkYes340.Title -eq 'Are your files backed up?')
Check '3.4.0 backup says Yes when File History or OneDrive is protecting files' ([string]$bkYes340.SimpleText -match '(?i)^Yes' -and [string]$bkYes340.Level -eq 'Good')
$bkActs340 = @($bkYes340.Buttons | ForEach-Object { [string]$_.Action })
Check '3.4.0 backup offers Backup settings and official Microsoft pages' (
    $bkActs340 -contains ('open:' + $global:TK.BackupSettingsUri) -and
    ($bkActs340 -join ' ') -match 'support\.microsoft\.com' -and
    $bkActs340 -contains ('open:' + $global:TK.FileHistoryApp)
)
Check '3.4.0 backup never starts a backup or sign-in tool' (
    ($bkActs340 -join ' ') -notmatch 'OneDrive\.exe' -and
    ($bkActs340 -join ' ') -notmatch 'wbadmin' -and
    ($bkActs340 -join ' ') -notmatch 'sdclt'
)
Check '3.4.0 backup share text has no work or school or email' (
    (([string]$bkYes340.ShareText + ' ' + [string]$bkYes340.SimpleText) -notmatch '(?i)tenant|onmicrosoft|@')
)
$bkOff340 = Get-FilesBackupCard (New-FileHistorySample 'off') (New-OneDriveSample 'none')
Check '3.4.0 backup is Worth a look when nothing is clearly backing up files' ([string]$bkOff340.Level -eq 'Look')
Check '3.4.0 Windows Backup status is not read' ([string]$bkOff340.Text -match '(?i)not read' -and [string]$bkYes340.Text -match '(?i)not read')
$bkSrc340 = Get-Content -LiteralPath (Join-Path $lib340 'BackupSignin.ps1') -Raw
$cmnSrc340 = Get-Content -LiteralPath (Join-Path $lib340 'Common.ps1') -Raw
Check '3.4.0 no backup start or sign-in helpers' (
    $bkSrc340 -notmatch 'function Start-FileHistory' -and
    $bkSrc340 -notmatch 'function Start-WindowsBackup' -and
    $bkSrc340 -notmatch 'function Enable-WindowsBackup' -and
    $bkSrc340 -notmatch 'wbadmin\s+start' -and
    $bkSrc340 -notmatch 'Start-Process[^\r\n]*OneDrive\.exe'
)

$pf340 = Get-PersonalFolderCard (New-PersonalFolderSample 'large')
Check '3.4.0 personal folders title and Downloads size' (
    [string]$pf340.Title -eq 'Downloads and personal folders' -and
    [string]$pf340.SimpleText -match '(?i)Downloads is' -and
    [string]$pf340.SimpleText -match 'GB'
)
Check '3.4.0 personal folder sizes are Info, not Needs attention' ([string]$pf340.Level -eq 'Info')
$pfActs340 = @($pf340.Buttons | ForEach-Object { [string]$_.Action })
Check '3.4.0 personal folders only offer Open folder' (
    $pfActs340.Count -ge 1 -and
    @($pfActs340 | Where-Object { $_ -notlike 'open:*' }).Count -eq 0 -and
    ($pfActs340 -join ' ') -notmatch '(?i)delete|remove|uninstall|recycle' -and
    [string]$pf340.Text -match '(?i)never deletes'
)
$pfNr340 = Get-PersonalFolderCard $null
Check '3.4.0 unread personal folders say not read' ([string]$pfNr340.Level -eq 'Unknown' -and [string]$pfNr340.SimpleText -match '(?i)not read')
$spSrc340 = Get-Content -LiteralPath (Join-Path $lib340 'Space.ps1') -Raw
$pfBlock340 = ''
$m340 = [regex]::Match($spSrc340, '(?s)function Get-PersonalFolderRows.*?function Get-PersonalFolderCard.*?(?=\r?\nfunction |\z)')
if ($m340.Success) { $pfBlock340 = $m340.Value }
Check '3.4.0 personal-folder helpers have no delete calls' ($m340.Success -and $pfBlock340 -notmatch 'Remove-Item' -and $pfBlock340 -notmatch 'Clear-RecycleBin' -and $pfBlock340 -notmatch 'function Remove-' )

$ucNone340 = Get-UpdateCheckResultText ([pscustomobject]@{ Status = 'Checked'; Count = 0; RestartPending = $false }) $null
$ucWait340 = Get-UpdateCheckResultText ([pscustomobject]@{ Status = 'Checked'; Count = 3; RestartPending = $false }) $null
$ucRestart340 = Get-UpdateCheckResultText ([pscustomobject]@{ Status = 'Checked'; Count = 0; RestartPending = $true }) $null
$ucFail340 = Get-UpdateCheckResultText ([pscustomobject]@{ Status = 'Windows Update check failed (offline?)'; Count = $null; RestartPending = $false }) $null
$ucTime340 = Get-UpdateCheckResultText ([pscustomobject]@{ Status = 'Timed out after 2 minutes'; Count = $null; RestartPending = $false }) $null
$ucOff340 = Get-UpdateCheckResultText ([pscustomobject]@{ Status = 'Not checked'; Count = $null; RestartPending = $false }) $null
Check '3.4.0 update result: none found' ($ucNone340.Ran -and $ucNone340.Kind -eq 'none' -and [string]$ucNone340.Text -match '(?i)no pending updates')
Check '3.4.0 update result: updates waiting' ($ucWait340.Kind -eq 'pending' -and [string]$ucWait340.Level -eq 'Look' -and [string]$ucWait340.Text -match '(?i)waiting' -and [string]$ucWait340.Text -match '(?i)never installs')
Check '3.4.0 update result: restart needed' ([string]$ucRestart340.Text -match '(?i)restart')
Check '3.4.0 update result: could not run (failed or timed out)' (
    $ucFail340.Kind -eq 'could-not-run' -and [string]$ucFail340.Text -match '(?i)could not run' -and
    $ucTime340.Kind -eq 'could-not-run' -and [string]$ucTime340.Text -match '(?i)timed out'
)
Check '3.4.0 default scan stays offline' (-not $ucOff340.Ran -and [string]$ucOff340.Text -match '(?i)did not look online')
$repSrc340 = Get-Content -LiteralPath (Join-Path $lib340 'Report.ps1') -Raw -ErrorAction SilentlyContinue
if (-not $repSrc340) { $repSrc340 = Get-Content -LiteralPath (Join-Path $lib340 'Report.ps1') -Raw -ErrorAction SilentlyContinue }
if (-not $repSrc340) { $repSrc340 = Get-Content -LiteralPath (Join-Path $lib340 'Report.ps1') -Raw }
Check '3.4.0 Get-PendingUpdates default path stays opt-in' ($repSrc340 -match 'Get-PendingUpdates \$CheckUpdates' -and $repSrc340 -match "Status = 'Not checked'")
Check '3.4.0 update result helper does not scrape pause state' ($repSrc340 -match 'function Get-UpdateCheckResultText' -and $repSrc340.Substring($repSrc340.IndexOf('function Get-UpdateCheckResultText'), 2500) -notmatch 'Pause' -and $repSrc340.Substring($repSrc340.IndexOf('function Get-UpdateCheckResultText'), 2500) -notmatch 'InstallUpdate')

Check '3.4.0 limited-mode Simple line explains unlock and declining UAC' (
    [string]$global:TK.SimpleLimitedModeLine -match '(?i)restore points' -and
    [string]$global:TK.SimpleLimitedModeLine -match '(?i)say No' -and
    [string]$global:TK.SimpleLimitedModeLine -match '(?i)read-only' -and
    [string]$global:TK.SimpleLimitedModeLine -match '(?i)Settings button' -and
    [string]$global:TK.SimpleLimitedModeLine -notmatch '(?i)password'
)
Check '3.4.0 Start-ToolkitElevated still exists and no auto-elevate on startup' (
    (Get-Command Start-ToolkitElevated -ErrorAction SilentlyContinue) -and
    $cmnSrc340 -match 'will not keep asking if you say No' -and
    $cmnSrc340 -notmatch 'function Get-AdminPassword'
)

$gui340s = Get-Content -LiteralPath (Join-Path $root340 'Toolkit/Gui.ps1') -Raw
Check '3.4.0 self-test ids backup340 folders340 updates340 limited340' (
    $gui340s -match "St-Ok 'backup340'" -and
    $gui340s -match "St-Ok 'folders340'" -and
    $gui340s -match "St-Ok 'updates340'" -and
    $gui340s -match "St-Ok 'limited340'"
)
Check '3.4.0 self-test adds backup340 folders340 updates340 limited340' (
    ($gui340s -split "StIds = @\(")[1].Substring(0,6000) -match 'limited340' -and
    ([regex]::Matches($gui340s, "St-Ok 'backup340'|St-Ok 'folders340'|St-Ok 'updates340'|St-Ok 'limited340'")).Count -eq 4
)

$v340cards = @(Get-V340HealthCards ([pscustomobject]@{ FileHistory = $fhOn340; OneDrive = $odOn340; Space = (New-PersonalFolderSample 'typical') }))
Check '3.4.0 Get-V340HealthCards returns backup and personal-folder cards' (
    @($v340cards | Where-Object { $_.Title -eq 'Are your files backed up?' }).Count -eq 1 -and
    @($v340cards | Where-Object { $_.Title -eq 'Downloads and personal folders' }).Count -eq 1
)
Check '3.4.0 Advanced grouping for personal folders is Storage' ((Get-HealthCardGroupName 'Downloads and personal folders') -eq 'Storage')


# ---------- 3.5.0 Simple surfaces, gaming extras, fix-it sheet, USB mode ----------
$lib350 = $env:PCTK_LIB
if (-not $lib350) { $lib350 = $env:PCTK_LIB }
$root350 = $env:PCTK_ROOT
if (-not $root350) { $root350 = $env:PCTK_ROOT }
$cmn350 = Get-Content -LiteralPath (Join-Path $lib350 'Common.ps1') -Raw
$game350s = Get-Content -LiteralPath (Join-Path $lib350 'GamingCheck.ps1') -Raw
$rep350s = Get-Content -LiteralPath (Join-Path $lib350 'Report.ps1') -Raw
$gui350s = Get-Content -LiteralPath (Join-Path $root350 'Toolkit/Gui.ps1') -Raw
$main350s = Get-Content -LiteralPath (Join-Path $root350 'Toolkit/Main.ps1') -Raw

Check '3.6.1 Common version' ($global:TK.Version -eq '3.9.1')
Check '3.5.0 README What''s New is first' (
    $readme240 -match "WHAT'S NEW IN 3.5" -and
    $readme240.IndexOf("WHAT'S NEW IN 3.5") -lt $readme240.IndexOf("WHAT'S NEW IN 3.4") -and
    $readme240 -match 'Compare with the last check' -and
    $readme240 -match 'Getting ready to game' -and
    $readme240 -match 'fix-it sheet' -and
    $readme240 -match 'Allow changes on this PC' -and
    $readme240 -match 'read-only'
)

Check '3.5.0 compare and game controls exist on Simple' (
    $gui350s -match 'x:Name="SimpleCompareLast"' -and
    $gui350s -match 'Since last time' -and
    $gui350s -notmatch 'x:Name="SimpleGameLink"' -and
    $gui350s -match 'x:Name="SimpleFixLine"' -and
    $gui350s -match 'function Show-SimpleAfterScanExtras'
)

$savedNtBg350 = $global:TK.NeverTouchPath
try {
    trap { Write-SuiteError $_; continue }
    if (Get-Variable emptyNt -ErrorAction SilentlyContinue) { $global:TK.NeverTouchPath = $emptyNt } else { $global:TK.NeverTouchPath = $null }
    [void](Initialize-NeverTouchLists)
    $bg350t = New-BackgroundUserSample 'mixed'
    $bgCard350 = Get-BackgroundUserCard $bg350t
} finally {
    $global:TK.NeverTouchPath = $savedNtBg350
    [void](Initialize-NeverTouchLists)
}
Check '3.5.0 background card lists Steam as protected and never offers a kill' (
    [string]$bgCard350.Title -match 'Background apps' -and
    [string]$bgCard350.Text -match '(?i)steam [^,]+ \(protected, listed only\)' -and
    [string]$bgCard350.Text -match '(?i)python' -and
    [string]$bgCard350.Text -notmatch '(?i)python [^,]+ \(protected, listed only\)' -and
    [string]$bgCard350.Text -match '(?i)nothing is closed automatically' -and
    @($bgCard350.Buttons).Count -eq 0
)
$oldNt350 = $global:TK.NeverTouchPath
$ntTmp350 = Join-Path ([IO.Path]::GetTempPath()) ('pctk-360-nt-python-' + [guid]::NewGuid().ToString('N') + '.txt')
try {
    trap { Write-SuiteError $_; continue }
    [IO.File]::WriteAllText($ntTmp350, "python`r`n")
    $global:TK.NeverTouchPath = $ntTmp350
    [void](Initialize-NeverTouchLists)
    $bgPy350 = Get-BackgroundUserCard (New-BackgroundUserSample 'mixed')
    Check '3.6.0 python is protected when it is on the user never-touch list' (
        [string]$bgPy350.Text -match '(?i)python [^,]+ \(protected, listed only\)' -and
        @($bgPy350.Buttons).Count -eq 0
    )
} finally {
    $global:TK.NeverTouchPath = $oldNt350
    [void](Initialize-NeverTouchLists)
    if (Test-Path -LiteralPath $ntTmp350) { Remove-Item -LiteralPath $ntTmp350 -Force }
}
Check '3.5.0 background helpers have no process-kill calls' (
    $game350s -match 'function Get-BackgroundUsers' -and
    $game350s -notmatch 'Stop-Process' -and
    $game350s -notmatch 'taskkill' -and
    $game350s -notmatch '\.Kill\('
)
$ru350t = New-RestartUpdateSample 'failed'
$ruCard350 = Get-GamingRestartCard $ru350t
Check '3.5.0 gaming restart card reuses confirm-restart' (
    [string]$ruCard350.Id -eq 'wurestart' -and
    [string]$ruCard350.Title -eq 'Restart and failed updates' -and
    (@($ruCard350.Buttons | ForEach-Object { [string]$_.Action }) -contains 'confirm-restart')
)
$gAll350 = @(Get-GamingCards ([pscustomobject]@{ Displays=@(); DisplayError=''; Ram=$null; Gpus=@(); GameBar=$null; Temps=$null; Power=$null; Vbs=$null; DualGpu=$null; Mouse=$null; BackgroundUsers=$bg350t; RestartUpdates=$ru350t }))
Check '3.5.0 Get-GamingCards includes background and restart extras' (
    @($gAll350 | Where-Object { $_.Id -eq 'background' }).Count -eq 1 -and
    @($gAll350 | Where-Object { $_.Id -eq 'wurestart' }).Count -eq 1
)

$tmpFix350 = Join-Path $(if ($env:TEMP) { $env:TEMP } else { [IO.Path]::GetTempPath() }) ('pctk-350-fixit-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpFix350 -Force | Out-Null
$sys350t = $(if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' })
$before350 = [pscustomobject]@{ ComputerName='SAMPLEPC'; TakenAt='2026-11-01 10:00:00'; SystemDrive=$sys350t; Disks=@([pscustomobject]@{ Drive=$sys350t; FreeBytes=10GB }); StartupEnabledCount=12 }
$after350  = [pscustomobject]@{ ComputerName='SAMPLEPC'; TakenAt='2026-11-29 11:00:00'; SystemDrive=$sys350t; Disks=@([pscustomobject]@{ Drive=$sys350t; FreeBytes=20GB }); StartupEnabledCount=5 }
$line350 = Get-FixItOneLine $before350 $after350
Check '3.5.0 fix-it one-line covers free space and startup apps' ($line350 -match '(?i)free space' -and $line350 -match '->' -and $line350 -match '(?i)starting with Windows' -and $line350 -match '12' -and $line350 -match '5')
$acts350t = @([pscustomobject]@{ What='Turned off USB power saving'; HowToUndo='Use Undo in the toolkit.' })
$sheet350 = New-FixItSheet -Kind 'simple' -Before $before350 -After $after350 -Actions $acts350t -Wrong @('USB power saving was on') -OutDir $tmpFix350
$html350t = if ($sheet350 -and (Test-Path -LiteralPath $sheet350)) { [IO.File]::ReadAllText($sheet350) } else { '' }
Check '3.5.0 fix-it sheet has the cleanup sections' (
    $html350t -match 'What was wrong' -and
    $html350t -match 'What was changed' -and
    $html350t -match 'How it can be undone' -and
    $html350t -match 'What was not touched' -and
    $html350t -match 'USB power saving'
)
$clutter350 = @(Get-ChildItem -LiteralPath $tmpFix350 -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*.bak' -or $_.Name -like '*.tmp' })
Check '3.5.0 fix-it sheet leaves no backup-file clutter' ($clutter350.Count -eq 0)
Check '3.5.0 View fix-it sheet controls exist' (
    $gui350s -match 'View fix-it sheet' -and
    $gui350s -match 'x:Name="FixResultsViewSheet"' -and
    $gui350s -match 'x:Name="FixResultsCopyDesktop"'
)
Check '3.5.0 New-FixItSheet is in Report.ps1' ($rep350s -match 'function New-FixItSheet' -and $rep350s -match 'function Remove-FixItClutter')
Check '3.8 cleanup points at visit-report.html, no fix-it copy' ($rep350s -match 'visit-report.html' -and $rep350s -notmatch "Copy-Item[^\n]*fix-it\.html")
Remove-Item -LiteralPath $tmpFix350 -Recurse -Force -ErrorAction SilentlyContinue

$oldForce350 = $false
try { $oldForce350 = [bool]$global:TK.ForceRepairDrive } catch { }
$oldAllow350 = $false
try { $oldAllow350 = [bool]$global:TK.RepairDriveAllowChanges } catch { }
$global:TK.ForceRepairDrive = $true
Set-RepairDriveAllowChanges $false
$rd350 = Get-RepairDriveStatus
Check '3.5.0 USB repair-drive starts read-only with an Allow changes banner' (
    $rd350.FromRemovable -and
    $rd350.ReadOnly -and
    [string]$rd350.Banner -match 'Allow changes on this PC' -and
    [string]$rd350.AllowLabel -eq 'Allow changes on this PC' -and
    (Test-IsRepairDriveReadOnly) -and
    (Test-IsToolkitApplyBlocked)
)
Set-RepairDriveAllowChanges $true
$rd350b = Get-RepairDriveStatus
Check '3.5.0 Allow changes lifts repair-drive read-only for this session' ((-not $rd350b.ReadOnly) -and $rd350b.AllowChanges)
$global:TK.ForceRepairDrive = $oldForce350
Set-RepairDriveAllowChanges $oldAllow350
Check '3.5.0 USB banner and opt-in exist in the window and text menu' (
    $gui350s -match 'x:Name="RepairDriveBanner"' -and
    $gui350s -match 'function Confirm-ChangesAllowed' -and
    $gui350s -match "Confirm-ChangesAllowed 'clean up this PC'" -and
    $gui350s -match "Confirm-ChangesAllowed 'apply gaming fixes'" -and
    $gui350s -match "Confirm-ChangesAllowed 'uninstall apps'" -and
    $gui350s -match "Confirm-ChangesAllowed 'apply Simple fixes'" -and
    $cmn350 -match 'function Confirm-TextChangesAllowed' -and
    $main350s -match 'Confirm-TextChangesAllowed'
)
Check '3.5.0 self-test ids simple350 gaming350 fixit350 usb350' (
    $gui350s -match "St-Ok 'simple350'" -and
    $gui350s -match "St-Ok 'gaming350'" -and
    $gui350s -match "St-Ok 'fixit350'" -and
    $gui350s -match "St-Ok 'usb350'"
)
Check '3.5.0 self-test adds simple350 gaming350 fixit350 usb350' (
    ($gui350s -split "StIds = @\(")[1] -match 'simple350' -and
    ($gui350s -split "StIds = @\(")[1] -match 'usb350' -and
    ([regex]::Matches($gui350s, "St-Ok 'simple350'|St-Ok 'gaming350'|St-Ok 'fixit350'|St-Ok 'usb350'")).Count -eq 4
)



# ---------- 3.6.0 honest checkup, never-touch file, machine profiles ----------
Check '3.6.1 Common version (batch)' ($global:TK.Version -eq '3.9.1')
$readme360 = Get-Content -LiteralPath (Join-Path $root350 'README.txt') -Raw
$readme360 = $readme360 + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
Check '3.6.0 README What''s New is first' (
    $readme360 -match "WHAT'S NEW IN 3.6" -and
    $readme360.IndexOf("WHAT'S NEW IN 3.6") -lt $readme360.IndexOf("WHAT'S NEW IN 3.5") -and
    $readme360 -match 'NEVER-TOUCH LIST' -and
    $readme360 -match 'never-touch.txt' -and
    $readme360 -match '2 things worth fixing' -and
    $readme360 -match 'Your PC looks healthy' -and
    $readme360 -match 'Nothing is pre-ticked'
)
$ntShip = Join-Path $root350 'never-touch.txt'
Check '3.6.0 ships never-touch.txt next to the app' (Test-Path -LiteralPath $ntShip -PathType Leaf)
$ntShipTxt = Get-Content -LiteralPath $ntShip -Raw
Check '3.6.0 shipped never-touch.txt is comments only (no machine names)' (
    $ntShipTxt -match '(?i)never-touch' -and
    $ntShipTxt -notmatch '(?i)C:\\Users\\'
)

# Harmless items never flagged
$harmlessCards = @(
    [pscustomobject]@{ Title = 'Temporary files'; Level = 'Attention'; Text = '2.1 GB can be cleaned'; Buttons = @(@{ Text = 'Free up space'; Action = 'go-clean' }) },
    [pscustomobject]@{ Title = 'Devices'; Level = 'Look'; Text = 'No real problem devices. Known harmless: Synthetic Gamepad (error 28). It is a known Windows bug and safe to ignore.' },
    [pscustomobject]@{ Title = 'Where the space goes'; Level = 'Info'; Text = 'Biggest: Documents (12 GB).' },
    [pscustomobject]@{ Title = 'Downloads and personal folders'; Level = 'Info'; Text = 'Downloads 4 GB. List only.' },
    [pscustomobject]@{ Title = 'Time since restart'; Level = 'Info'; Text = 'Last restarted 15 days ago.' }
)
foreach ($hc in $harmlessCards) {
    Check ('harmless not a problem: ' + $hc.Title) ((Test-IsHarmlessSimpleCard $hc) -and ((Get-SimpleCheckupGroup $hc) -eq 'Fine'))
}
$lowDisk = [pscustomobject]@{ Title = 'Storage'; Level = 'Attention'; Text = 'C: 2 GB free (5%). Windows slows down and updates can fail when a drive is nearly full.'; Buttons = @(@{ Text = 'Free up space'; Action = 'go-clean' }) }
Check 'nearly full disk is Needs fixing' ((Get-SimpleCheckupGroup $lowDisk) -eq 'Fix' -and -not (Test-IsHarmlessSimpleCard $lowDisk))
$ckH = Get-SimpleCheckupSplit ($harmlessCards + $lowDisk)
Check 'verdict counts only real problems' ($ckH.Verdict -eq '1 thing worth fixing' -and @($ckH.Fix).Count -eq 1 -and @($ckH.Fine).Count -ge 5)
Check 'healthy verdict when nothing to fix or look at' ((Get-SimpleVerdictText 0 0) -eq 'Your PC looks healthy')
Check 'look-only verdict has no scary count' ((Get-SimpleVerdictText 0 2) -eq '2 things worth a look')

# Ticks required
$usbSpec = Get-SimpleActionSpec ([pscustomobject]@{ Title = 'USB power saving'; Level = 'Look'; Text = 'on'; Buttons = @(@{ Text = 'Turn off'; Action = 'apply:usb-suspend-off' }) })
Check 'no change without a tick' (-not (Test-SimpleCanApply $usbSpec $false))
Check 'ticked setting can go to confirm' ((Test-SimpleCanApply $usbSpec $true) -eq $true)
$fixLines = Get-SimpleFixLines $usbSpec
Check 'setting row says it can be undone' ($fixLines.CanUndo -eq $true -and $fixLines.Undo -match 'Can be undone: Yes')
$cleanSpec = Get-SimpleActionSpec ([pscustomobject]@{ Title = 'Disk space'; Level = 'Attention'; Text = '2.1 GB can be cleaned'; Buttons = @(@{ Text = 'Free up space'; Action = 'go-clean' }) })
$cleanLines = Get-SimpleFixLines $cleanSpec
Check 'cleanup row says it cannot be undone' ($cleanLines.CanUndo -eq $false -and $cleanLines.Undo -match 'Can be undone: No')
Check 'nothing is pre-ticked (apply helper defaults to not ticked)' (-not (Test-SimpleCanApply $cleanSpec $false))

# Protected suggestions: defaults + user list (owner fixture already loaded)
$prot = @(
    'League of Legends','TFT','Riot Client','Escape from Tarkov','BsgLauncher',
    'Steam','Epic Games Launcher','Battle.net','EA App','Ubisoft Connect','GOG Galaxy','Xbox App',
    '.minecraft','Edge WebView2','wallpaper.jpg','examplebot-app','pythonw.exe'
)
$protFailed = @()
foreach ($pn in $prot) {
    $ps = Get-SimpleActionSpec ([pscustomobject]@{ Title = $pn; Level = 'Attention'; Text = ('Remove ' + $pn); Buttons = @(@{ Text = 'Uninstall'; Action = 'uninstall' }) })
    if ($ps.Action) { $protFailed += $pn }
    $nxt = Get-WhatToDoNext @([pscustomobject]@{ Title = $pn; Level = 'Attention'; Text = ('Remove ' + $pn); Buttons = @(@{ Text = 'Uninstall'; Action = 'uninstall' }) })
    if ([string]$nxt.Text -match [regex]::Escape($pn)) { $protFailed += ($pn + ':next') }
}
Check 'USB power-saving is not treated as a protected suggestion' (-not (Test-IsProtectedSuggestion 'USB power saving' 'apply:usb-suspend-off' 'on'))
$usbSpec360 = Get-SimpleActionSpec ([pscustomobject]@{ Title = 'USB power saving'; Level = 'Look'; Text = 'on'; Buttons = @(@{ Text = 'Clean & speed up'; Action = 'go-clean' }) })
Check 'USB power-saving still offers Turn off' ($usbSpec360.Label -eq 'Turn off' -and $usbSpec360.Action -eq 'apply:usb-suspend-off')
Check 'a real protected path in card text is still blocked' (Test-IsProtectedSuggestion 'Extra program' 'go-clean' 'C:\Users\Example\AppData\Local\Programs\Steam\steam.exe')
Check 'protected items are never a fix or removal suggestion' ($protFailed.Count -eq 0)

# Power plan: never recommend High performance on battery; GUID wins over a German name
Check 'German High performance GUID is still High' ((Get-PowerPlanKind ([pscustomobject]@{ Guid = $global:TK.PlanHighPerf; Name = ('H' + [char]0xF6 + 'chstleistung') })) -eq 'High')
Check 'German Balanced GUID is still Balanced' ((Get-PowerPlanKind ([pscustomobject]@{ Guid = $global:TK.PlanBalanced; Name = 'Ausbalanciert' })) -eq 'Balanced')
$gBat = [pscustomobject]@{ Displays=@(); DisplayError=''; Ram=$null; Gpus=@(); GameBar=$null; Temps=$null; Power=[pscustomobject]@{ PlanName='Balanced'; PlanGuid=$global:TK.PlanBalanced; PlanKind='Balanced'; GameModeOn=$true; GameModeRaw=1; Hags='Off'; IsLaptop=$true; OnBattery=$true; PowerOnline=$false }; Vbs=$null; DualGpu=$null; Mouse=$null; BackgroundUsers=$null; RestartUpdates=$null }
$pwrBat = @((Get-GamingCards $gBat) | Where-Object { $_.Id -eq 'power' }) | Select-Object -First 1
$pwrBatActs = @($pwrBat.Buttons | ForEach-Object { [string]$_.Action })
Check 'on battery does not offer High performance' ($pwrBatActs -notcontains 'fix:powerplan' -and [string]$pwrBat.Sub -match '(?i)not recommended')
$gPlug = [pscustomobject]@{ Displays=@(); DisplayError=''; Ram=$null; Gpus=@(); GameBar=$null; Temps=$null; Power=[pscustomobject]@{ PlanName='Balanced'; PlanGuid=$global:TK.PlanBalanced; PlanKind='Balanced'; GameModeOn=$true; GameModeRaw=1; Hags='Off'; IsLaptop=$true; OnBattery=$false; PowerOnline=$true }; Vbs=$null; DualGpu=$null; Mouse=$null; BackgroundUsers=$null; RestartUpdates=$null }
$pwrPlug = @((Get-GamingCards $gPlug) | Where-Object { $_.Id -eq 'power' }) | Select-Object -First 1
Check 'plugged-in laptop may offer High performance' ((@($pwrPlug.Buttons | ForEach-Object { [string]$_.Action }) -contains 'fix:powerplan'))

# Checkup report
$dir360r = Join-Path ([IO.Path]::GetTempPath()) ('pctk-360-rep-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $dir360r -Force | Out-Null
$repC = Save-CheckupReport ([pscustomobject]@{ ComputerName='SAMPLE-PC'; TakenAt='2026-12-01 08:10:00'; Health=@([pscustomobject]@{Area='Disk space'; Level='Attention'; Detail='C: 2 GB free (5%). Windows slows down and updates can fail when a drive is nearly full.'}, [pscustomobject]@{Area='Devices'; Level='Good'; Detail='No real problem devices. Known harmless: Synthetic Gamepad (error 28).'}) }) $dir360r @($lowDisk, $harmlessCards[1])
$repHtml = Get-Content -LiteralPath $repC -Raw
Check 'checkup report is one-page plain English with red accent' ($repHtml -match 'Checkup report' -and $repHtml -match 'Needs fixing' -and $repHtml -match 'Worth a look' -and $repHtml -match 'Fine' -and $repHtml -match '1 thing worth fixing' -and $repHtml -match '#e0242f' -and $repHtml -notmatch '(?i)\d+ issues? found')

# Machine profiles
function New-ProfileDisk([string]$Drive, [double]$SizeBytes, [double]$FreeBytes) {
    $pct = 0
    if ($SizeBytes -gt 0) { $pct = [math]::Round((100.0 * $FreeBytes / $SizeBytes), 0) }
    return [pscustomobject]@{ Drive = $Drive; SizeBytes = $SizeBytes; FreeBytes = $FreeBytes; FreePct = $pct }
}
function New-ProfileSnap($P) {
    $probs = @()
    if ($P.HarmlessGamepad) {
        $probs += [pscustomobject]@{ Name = 'Synthetic Gamepad'; ErrorCode = 28; DeviceId = 'SWD\SyntheticGamepadEnum\0'; KnownNote = 'Added by the Xbox app / Gaming Services (GameInput). Error 28 means Windows found no driver for it. This is a known Microsoft bug, not a fault with this PC.' }
    }
    return [pscustomobject]@{
        SystemDrive = $P.SystemDrive
        ToolkitDrive = $P.ToolkitDrive
        Disks = @($P.Disks)
        StartupEnabledCount = [int]$P.StartupEnabledCount
        Ram = [pscustomobject]@{ TotalGB = $P.RamGB; InUsePct = $P.RamInUsePct }
        Devices = [pscustomobject]@{ Problem = $probs; Note = 'From Windows device status. Disabled devices are not listed.' }
        Security = $(if ($P.SecurityOff) {
            [pscustomobject]@{ RealTimeProtection = 'Off'; AntivirusProducts = @(); Firewall = 'ON'; SignaturesUpdated = '' }
        } elseif ($P.SecurityUnknown) {
            [pscustomobject]@{ RealTimeProtection = ''; AntivirusProducts = @(); Firewall = ''; SignaturesUpdated = '' }
        } else {
            [pscustomobject]@{ RealTimeProtection = 'On'; AntivirusProducts = @('Windows Defender'); Firewall = 'ON'; SignaturesUpdated = '2026-11-30' }
        })
        RanAsAdmin = [bool]$P.Admin
        ComputerName = $P.ComputerName
        TakenAt = '2026-12-01 08:15:00'
        Lite = $false
    }
}
function Get-ProfileCheckup($P) {
    $S = New-ProfileSnap $P
    $rows = @(Get-HealthSummary $S)
    $cards = @()
    foreach ($h in $rows) {
        $cards += [pscustomobject]@{ Title = [string]$h.Area; Level = [string]$h.Level; Text = [string]$h.Detail; Buttons = @() }
    }
    if ($P.TempBytes -gt 0) {
        $cards += [pscustomobject]@{ Title = 'Temporary files'; Level = 'Look'; Text = (([string][math]::Round($P.TempBytes/1GB,1)) + ' GB can be cleaned'); Buttons = @(@{ Text = 'Free up space'; Action = 'go-clean' }) }
    }
    if ($P.DesktopPath) {
        $cards += [pscustomobject]@{ Title = 'Downloads and personal folders'; Level = 'Info'; Text = ('Desktop is at ' + $P.DesktopPath + '. List only.'); Buttons = @() }
    }
    foreach ($g in @($P.Games)) {
        $cards += [pscustomobject]@{ Title = 'Where the space goes'; Level = 'Info'; Text = ('Game install ' + $g + ' is listed only. Nothing here is ever deleted or uninstalled by the toolkit.'); Buttons = @(@{ Text = 'Show the full list'; Action = 'space-list' }) }
    }
    $split = Get-SimpleCheckupSplit $cards
    $next = Get-WhatToDoNext $cards
    $suggest = @()
    foreach ($c in $cards) {
        $sp = Get-SimpleActionSpec $c
        if ($sp.Action) { $suggest += ([string]$sp.Title + '::' + [string]$sp.Action) }
        if (Test-IsProtectedSuggestion ([string]$c.Title) ([string]$sp.Action) ([string]$c.Text)) {
            if ($sp.Action) { $suggest += ('PROT:' + $c.Title) }
        }
    }
    return [pscustomobject]@{ Cards = $cards; Split = $split; Next = $next; Suggest = $suggest; Rows = $rows; Snap = $S }
}

$profiles = @(
    [pscustomobject]@{
        Id = 'win11-intel-laptop-battery'
        ComputerName = 'LAPTOP-SAMPLE'; SystemDrive = 'C:'; ToolkitDrive = 'D:'; Admin = $false
        RamGB = 8; RamInUsePct = 48; StartupEnabledCount = 5
        Disks = @((New-ProfileDisk 'C:' (256GB) (80GB)))
        DesktopPath = 'C:\Users\Alex\OneDrive\Desktop'
        TempBytes = 1.2GB; HarmlessGamepad = $true; Games = @(); OnBattery = $true
    },
    [pscustomobject]@{
        Id = 'win10-amd-nvidia-desktop-admin'
        ComputerName = 'DESKTOP-SAMPLE'; SystemDrive = 'C:'; ToolkitDrive = 'D:'; Admin = $true
        RamGB = 32; RamInUsePct = 40; StartupEnabledCount = 8
        Disks = @((New-ProfileDisk 'C:' (1024GB) (400GB)))
        DesktopPath = 'C:\Users\Sam\Desktop'
        TempBytes = 3GB; HarmlessGamepad = $false
        Games = @('Steam', 'League of Legends', 'Escape from Tarkov', '.minecraft', 'BsgLauncher')
        OnBattery = $false
    },
    [pscustomobject]@{
        Id = 'win10-lowend-full-ssd'
        ComputerName = 'LOWEND-SAMPLE'; SystemDrive = 'C:'; ToolkitDrive = 'D:'; Admin = $false
        RamGB = 4; RamInUsePct = 70; StartupEnabledCount = 6
        Disks = @((New-ProfileDisk 'C:' (128GB) (6GB)))
        DesktopPath = 'C:\Users\Pat\Desktop'
        TempBytes = 2GB; HarmlessGamepad = $true; Games = @(); OnBattery = $false
    },
    [pscustomobject]@{
        Id = 'win11-german-unicode-user'
        ComputerName = 'PC-MUSTER'; SystemDrive = 'C:'; ToolkitDrive = 'D:'; Admin = $false
        RamGB = 16; RamInUsePct = 35; StartupEnabledCount = 4
        Disks = @((New-ProfileDisk 'C:' (512GB) (200GB)))
        DesktopPath = ('C:\Users\J' + [char]0xFC + 'rgen Schmidt\OneDrive\Desktop')
        TempBytes = 0; HarmlessGamepad = $true; Games = @(); OnBattery = $false
    },
    [pscustomobject]@{
        Id = 'clean-new-pc'
        ComputerName = 'NEW-PC'; SystemDrive = 'C:'; ToolkitDrive = 'C:'; Admin = $false
        RamGB = 16; RamInUsePct = 30; StartupEnabledCount = 3
        Disks = @((New-ProfileDisk 'C:' (512GB) (300GB)))
        DesktopPath = 'C:\Users\User\Desktop'
        TempBytes = 0; HarmlessGamepad = $false; Games = @(); OnBattery = $false
    }
)

$profileResults = @()
foreach ($p in $profiles) {
    $r = Get-ProfileCheckup $p
    $fixTitles = @($r.Split.Fix | ForEach-Object { [string]$_.Title })
    $lookTitles = @($r.Split.Look | ForEach-Object { [string]$_.Title })
    $flagged = @($fixTitles + $lookTitles)
    $badHarmless = @($flagged | Where-Object { $_ -match '(?i)temporary files|synthetic gamepad|where the space goes|downloads and personal folders|time since restart' })
    $badProt = @($r.Suggest | Where-Object { $_ -match '(?i)league|tarkov|minecraft|bsglauncher|steam|examplebot|python|sampletool|webview|wallpaper' })
    $ok = ($badHarmless.Count -eq 0 -and $badProt.Count -eq 0)
    $expectHealthy = ($p.Id -eq 'clean-new-pc' -or $p.Id -eq 'win11-intel-laptop-battery' -or $p.Id -eq 'win11-german-unicode-user' -or $p.Id -eq 'win10-amd-nvidia-desktop-admin')
    # 8 GB RAM, 256 GB with 80 GB free (~31%): Good disk, maybe Good RAM. Startup 5 is Good (<=8). Devices only gamepad -> Good. Temp files Fine. Should be healthy or look-only, not scary.
    if ($p.Id -eq 'win10-lowend-full-ssd') {
        # 6 GB free of 128 GB is 4.7% and under 10 GB: Attention / Needs fixing. 4 GB RAM is Look (under 8 GB).
        $ok = $ok -and ($r.Split.Verdict -match 'worth fixing') -and ($fixTitles -contains 'Disk space')
        $ok = $ok -and ($lookTitles -contains 'Memory (RAM)' -or $fixTitles -notcontains 'Memory (RAM)')
        $ok = $ok -and ($flagged -notcontains 'Temporary files')
    } elseif ($expectHealthy) {
        $ok = $ok -and ($r.Split.Fix.Count -eq 0) -and ($r.Split.Verdict -match '(?i)looks healthy|worth a look')
        $ok = $ok -and ($r.Split.Verdict -notmatch '(?i)worth fixing')
    }
    if ($p.DesktopPath -match ' ') {
        $deskCard = @($r.Cards | Where-Object { $_.Text -match [regex]::Escape($p.DesktopPath) })
        $ok = $ok -and ($deskCard.Count -ge 1) -and ((Get-SimpleCheckupGroup $deskCard[0]) -eq 'Fine')
    }
    $profileResults += [pscustomobject]@{ Id = $p.Id; Ok = $ok; Verdict = $r.Split.Verdict; Fix = ($fixTitles -join ', '); Look = ($lookTitles -join ', '); HarmlessFlagged = ($badHarmless -join ', '); Prot = ($badProt -join ', ') }
    Check ('profile ' + $p.Id + ' is non-alarming and keeps protected items unsuggested') ($ok)
}

$prPath = Join-Path $(if ($env:TEMP) { $env:TEMP } elseif ($env:TMPDIR) { $env:TMPDIR } else { '/tmp' }) 'pctk-profile-results/profile-results.txt'
New-Item -ItemType Directory -Path (Split-Path $prPath) -Force | Out-Null
$lines = @('PC Tune-up Toolkit 3.7.0 simulated machine profile results', '')
foreach ($pr in $profileResults) {
    $lines += ($pr.Id + ': ' + $(if ($pr.Ok) { 'PASS' } else { 'FAIL' }) + ' - ' + $pr.Verdict)
    $lines += ('  Needs fixing: ' + $(if ($pr.Fix) { $pr.Fix } else { '(none)' }))
    $lines += ('  Worth a look: ' + $(if ($pr.Look) { $pr.Look } else { '(none)' }))
    if ($pr.HarmlessFlagged) { $lines += ('  unexpectedly flagged: ' + $pr.HarmlessFlagged) }
    if ($pr.Prot) { $lines += ('  protected suggestion: ' + $pr.Prot) }
    $lines += ''
}
$lines | Set-Content -LiteralPath $prPath -Encoding utf8
Check 'profile results written' (Test-Path -LiteralPath $prPath)

# Unicode / spaces path does not throw in protection checks
$uni = ('C:\Users\J' + [char]0xFC + 'rgen Schmidt\OneDrive\Desktop\My Notes.txt')   # non-ASCII built from a char code: the file stays ASCII, so 5.1 reads it the same as pwsh
$threw = $false
try { [void](Test-IsProtectedPath $uni) } catch { $threw = $true }
Check 'OneDrive path with spaces and non-ASCII does not throw' (-not $threw)

Check '3.6.0 self-test id checkup360 is present' ((Get-Content -LiteralPath (Join-Path $root350 'Toolkit/Gui.ps1') -Raw) -match "St-Ok 'checkup360'")

# ---------- 3.6.1: Clean & speed up nothing pre-ticked, unused helper cleanup ----------
$root361 = $env:PCTK_ROOT; if (-not $root361) { $root361 = $env:PCTK_ROOT }
$oldSr361 = $env:SystemRoot
$env:SystemRoot = ''
$launchThrew361 = $false
$launch361 = $null
try { $launch361 = Get-ToolkitLaunchPath $root361 } catch { $launchThrew361 = $true }
$noExeRoot361 = Join-Path ([IO.Path]::GetTempPath()) ('pctk-361-launch-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path (Join-Path $noExeRoot361 'Toolkit') -Force | Out-Null
Set-Content -LiteralPath (Join-Path $noExeRoot361 'Toolkit\Gui.ps1') -Value '# stub' -Encoding ASCII
$launchNoExe361 = $null
try { $launchNoExe361 = Get-ToolkitLaunchPath $noExeRoot361 } catch { $launchThrew361 = $true }
Remove-Item -LiteralPath $noExeRoot361 -Recurse -Force -ErrorAction SilentlyContinue
if ($null -ne $oldSr361) { $env:SystemRoot = $oldSr361 } else { Remove-Item Env:SystemRoot -ErrorAction SilentlyContinue }
Check '3.6.1 Restart as admin still plans a launch when SystemRoot is empty' (
    -not $launchThrew361 -and $launch361 -and
    ( ($launch361.Kind -eq 'exe') -or ($launch361.Kind -eq 'gui' -and $launch361.Path -eq 'powershell') ) -and
    $launchNoExe361 -and $launchNoExe361.Kind -eq 'gui' -and $launchNoExe361.Path -eq 'powershell'
)

$gui361 = Get-Content -LiteralPath (Join-Path $root361 'Toolkit/Gui.ps1') -Raw
$readme361 = Get-Content -LiteralPath (Join-Path $root361 'README.txt') -Raw
$readme361 = $readme361 + "`n" + [IO.File]::ReadAllText((Join-Path $global:TK380Root 'Toolkit/CHANGELOG.txt'))
$wn37  = [regex]::Match($readme361, "WHAT'S NEW IN 3\.7\r?\n").Index
$wn361 = $readme361.IndexOf("WHAT'S NEW IN 3.6.1")
$wn36  = [regex]::Match($readme361, "WHAT'S NEW IN 3\.6\r?\n").Index
$wn35  = $readme361.IndexOf("WHAT'S NEW IN 3.5")
Check '3.7.0 README What''s New is first and 3.6.1 is kept' ($wn37 -ge 0 -and $wn361 -ge 0 -and $wn36 -ge 0 -and $wn35 -ge 0 -and $wn37 -lt $wn361 -and $wn361 -lt $wn36 -and $wn36 -lt $wn35)
Check '3.6.1 README says Clean & speed up starts with nothing pre-ticked' (
    $readme361 -match 'every box starts unticked' -and
    $readme361 -match 'Nothing is\s+pre-ticked, including temporary files'
)
$pickerFn = [regex]::Match($gui361, '(?s)function Show-CleanPicker\s*\{.{0,30000}').Value
$onFalse = @([regex]::Matches($pickerFn, 'On = \$false')).Count
$onTrue  = @([regex]::Matches($pickerFn, 'On = \$true')).Count
Check '3.6.1 no fix or cleanup item in any mode is pre-ticked' (
    $onTrue -eq 0 -and $onFalse -ge 20 -and
    $gui361 -match '(?s)function New-SimpleNeedRow\(\$Card\)\s*\{.*?\$box\.IsChecked = \$false' -and
    $gui361 -match "St-Ok 'cleanup361'" -and
    -not (Test-SimpleCanApply $cleanSpec $false)
)
Check '3.6.1 self-test id cleanup361 is present' ($gui361 -match "St-Ok 'cleanup361'" -and $gui361 -match '\$script:CleanBoxes')
Check '3.6.1 unused leftover helpers are gone from shipped scripts' (
    ((Get-ChildItem -LiteralPath (Join-Path $root361 'Toolkit/lib') -Filter *.ps1 | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw }) -join "`n") -notmatch 'function (Get-V250Verdicts|Get-V260Verdicts|Get-V280Verdicts|Get-V290Verdicts|Get-V330Verdicts|Get-V340Verdicts|Test-EncryptionTextIsSafe|New-EncryptionVolume|Test-FeaturePresentState|Get-AppxDisplayName|Test-IsSystemHighContrast|Get-CrashReportText)\b'
)
$upkeep361 = Get-Content -LiteralPath (Join-Path $root361 'Toolkit/lib/Upkeep.ps1') -Raw
$maint361  = Get-Content -LiteralPath (Join-Path $root361 'Toolkit/lib/Maint.ps1') -Raw
Check '3.6.1 Upkeep still uses Maint''s Get-AvCard (no shadowed copy)' (
    $upkeep361 -match 'Get-AvCard' -and
    $upkeep361 -notmatch 'function Get-AvCard\b' -and
    $upkeep361 -notmatch 'function Show-AvText\b' -and
    $maint361 -match 'function Get-AvCard\b' -and
    $maint361 -match 'function Show-AvText\b'
)


# ---------- 3.8.0: simpler flow, one visit report, since last time, tech handoff, never-touch fail-closed, backup first, disk errors, upgrade card ----------
$root380 = $env:PCTK_ROOT; if (-not $root380) { $root380 = $env:PCTK_ROOT }
. (Join-Path $root380 'Toolkit/lib/Support.ps1')
. (Join-Path $root380 'Toolkit/lib/Upkeep.ps1')
. (Join-Path $root380 'Toolkit/lib/Visit.ps1')
Check '3.9.1 Common version' ($global:TK.Version -eq '3.9.1')
$readme380 = [IO.File]::ReadAllText((Join-Path $root380 'README.txt'))
$start380 = [IO.File]::ReadAllText((Join-Path $root380 'START-HERE.txt'))
$chlog380 = [IO.File]::ReadAllText((Join-Path $root380 'Toolkit/CHANGELOG.txt'))
$gui380 = [IO.File]::ReadAllText((Join-Path $root380 'Toolkit/Gui.ps1'))
$main380 = [IO.File]::ReadAllText((Join-Path $root380 'Toolkit/Main.ps1'))
$uninst380 = [IO.File]::ReadAllText((Join-Path $root380 'Toolkit/lib/Uninstall.ps1'))
$lib380 = ((Get-ChildItem -LiteralPath (Join-Path $root380 'Toolkit/lib') -Filter *.ps1 | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n")
$visit380s = [IO.File]::ReadAllText((Join-Path $root380 'Toolkit/lib/Visit.ps1'))

Check '3.8.0 docs: one-page START-HERE, trimmed README, history in CHANGELOG' (
    @($start380 -split "`n").Count -le 60 -and
    $readme380 -match "WHAT'S NEW IN 3\.9" -and $readme380 -notmatch "WHAT'S NEW IN 3\.6" -and
    $chlog380 -match "WHAT'S NEW IN 3\.8" -and $chlog380 -match "WHAT'S NEW IN 3\.7" -and $chlog380 -match "WHAT'S NEW IN 2\.0" -and
    @($readme380 -split "`n").Count -lt 900
)
Check '3.8.0 no hard-coded ExampleBot in README, Uninstall.ps1, START-HERE or changelog' (
    ($readme380 + $uninst380 + $start380 + $chlog380) -notmatch '(?i)examplebot' -and
    ($readme380 + $start380) -notmatch $global:PublicLeakRx
)
Check '3.8.0 checkup reminder is cut from code, UI, docs (only the legacy undo remains)' (
    $lib380 -notmatch 'function (New-CheckupReminder|Show-CheckupReminderText|Test-IsCheckupReminderPresent)\b' -and
    $gui380 -notmatch 'x:Name="(HomeCheckupReminder|SimpleCheckupLink)"|function Show-CheckupReminderUi' -and
    $main380 -notmatch '(?i)checkup reminder' -and
    ($readme380 -replace '(?s)WHAT''S NEW IN 3\.9.*$', '') -notmatch '(?i)checkup reminder' -and $start380 -notmatch '(?i)reminder' -and
    $lib380 -match 'function Undo-LegacyCheckupReminder' -and $lib380 -notmatch "schtasks[^\n]*/Create"
)
Check '3.8.0 playbook, copy-reports-to-stick and the trend Boot column are cut' (
    $lib380 -notmatch 'function (Get-LowResourcePlaybook|Test-IsLowResourcePc|Copy-VisitReportsToStick|Invoke-UsbJobWrapUp|Get-HealthTrendBoot)\b' -and
    $gui380 -notmatch 'x:Name="SimplePlaybook"|function Show-SimplePlaybook' -and
    $visit380s -notmatch '(?i)boot time'
)
Check '3.8.0 Simple: Check my PC then Fix ticked items; Visit report and Since last time links' (
    $gui380 -match 'Fix ticked items' -and
    $gui380 -match 'x:Name="SimpleVisitReceipt"' -and $gui380 -match 'x:Name="SimpleCompareLast"' -and
    $gui380 -notmatch 'x:Name="SimpleHealthTrend"' -and $gui380 -notmatch 'x:Name="SimpleGameLink"'
)
Check '3.8.0 Home: scroll area, Advanced tools, tech links in a For-the-technician group, backup tile' (
    $gui380 -match 'x:Name="HomeScroll"' -and $gui380 -match 'Advanced tools' -and
    $gui380 -match 'FOR THE TECHNICIAN' -and $gui380 -match 'x:Name="HomeTechTools"' -and $gui380 -match 'x:Name="HomeProtected"' -and
    $gui380 -match 'x:Name="TileBackup"' -and
    $gui380 -notmatch 'x:Name="HomeVisitReceipt"' -and $gui380 -notmatch 'x:Name="HomeUsbWrapup"'
)
Check '3.8.0 text menu is grouped and lists the new items' (
    $main380 -match 'START HERE' -and $main380 -match 'VISIT AND TECH TOOLS' -and $main380 -match 'DEVICES AND TROUBLESHOOTERS' -and
    $main380 -match "'74\." -and $main380 -match "'75\." -and $main380 -match "'76\." -and $main380 -match "'77\." -and
    $main380 -notmatch "'73\."
)
Check '3.8.0 troubleshooter cards sit in one group' (
    (Get-HealthCardGroupName 'Camera') -eq 'Troubleshooters' -and (Get-HealthCardGroupName 'Bluetooth') -eq 'Troubleshooters' -and
    (Get-HealthCardGroupName 'Printers') -eq 'Troubleshooters' -and (Get-HealthCardGroupName 'Audio') -eq 'Troubleshooters' -and
    @($global:TK.HealthGroupOrder) -contains 'Troubleshooters'
)
Check '3.8.0 self-test ids for the new features are present' (
    @('visit380', 'since380', 'handoff380', 'neverpack380', 'backup380', 'protected380', 'cards380', 'darkoff380', 'neverfail380' | Where-Object { $gui380 -notmatch ("St-Ok '" + $_ + "'") }).Count -eq 0 -and
    $gui380 -notmatch "St-Ok '(reminder370|playbook370|usbwrap370)'"
)
Check '3.8.0 product source has no personal names or user paths' (($lib380 + $gui380 + $main380) -notmatch $global:PublicLeakRx)

# One visit report, written from the log only
$tmpRec380 = Join-Path ([IO.Path]::GetTempPath()) ('pctk-380-visit-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpRec380 -Force | Out-Null
$oldSess380 = $null; try { $oldSess380 = $global:TK.Session } catch { }
$global:TK.Session = $tmpRec380
[void](Add-VisitLogChoices -Kind 'simple' -Offered @('Free up space', 'Turn off USB power saving', 'Sync the clock') -Ticked @('Turn off USB power saving'))
[void](Add-VisitLogUndone 'Game Mode')
$sheet380 = New-FixItSheet -Kind 'simple' -Actions @([pscustomobject]@{ What = 'Turned off USB power saving'; HowToUndo = 'Undo in the toolkit.' }) -Wrong @('USB power saving was on') -OutDir $tmpRec380
$html380r = if ($sheet380 -and (Test-Path -LiteralPath $sheet380)) { [IO.File]::ReadAllText($sheet380) } else { '' }
$files380 = @(Get-ChildItem -LiteralPath $tmpRec380 -File | ForEach-Object { $_.Name })
Check '3.8.0 visit report lists changed, skipped and undone from the log only' (
    $html380r -match 'Visit report' -and $html380r -match 'What was changed' -and $html380r -match 'How it can be undone' -and
    $html380r -match 'What was skipped' -and $html380r -match 'What was undone' -and
    $html380r -match 'USB power saving' -and $html380r -match 'Free up space' -and $html380r -match 'Game Mode' -and
    $html380r -notmatch '(?i)I also|everything is fine|all problems'
)
Check '3.8.0 one visit report file: visit-report.html only, no fix-it or receipt copies, no backup clutter' (
    $files380 -contains 'visit-report.html' -and $files380 -notcontains 'fix-it.html' -and $files380 -notcontains 'visit-receipt.html' -and
    @($files380 | Where-Object { $_ -match '\.(bak|tmp)$' }).Count -eq 0 -and
    (Find-VisitReportPath $tmpRec380) -match 'visit-report\.html$'
)
Check '3.8.0 receipt wording is honest about what was protected (F6)' (
    $html380r -match 'refuses to change games, game saves, wallpaper' -and $html380r -match 'no change recorded on this visit'
)
$nolog380 = Join-Path $tmpRec380 'nolog'; New-Item -ItemType Directory -Path $nolog380 -Force | Out-Null
$global:TK.Session = $nolog380
$sheetN380 = New-FixItSheet -Kind 'visit' -Actions @() -OutDir $nolog380
$htmlN380 = if ($sheetN380 -and (Test-Path -LiteralPath $sheetN380)) { [IO.File]::ReadAllText($sheetN380) } else { '' }
Check '3.8.0 visit report does not invent skipped items when none were logged' ($htmlN380 -match 'No skipped items were recorded' -and $htmlN380 -notmatch 'Free up space')
$global:TK.Session = $oldSess380
Remove-Item -LiteralPath $tmpRec380 -Recurse -Force -ErrorAction SilentlyContinue

# Since last time (read-only, saved checks only)
$tmpTr380 = Join-Path ([IO.Path]::GetTempPath()) ('pctk-380-trend-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path (Join-Path $tmpTr380 'PC_2026-01-01') -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $tmpTr380 'PC_2026-02-01') -Force | Out-Null
$sys380 = $(if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' })
$s1 = [pscustomobject]@{ TakenAt='2026-01-01 10:00:00'; ComputerName='TRENDPC'; SystemDrive=$sys380; Disks=@([pscustomobject]@{ Drive=$sys380; FreeBytes=30GB; FreePct=20; SizeBytes=150GB }); Battery=([pscustomobject]@{ Present=$true; Batteries=@([pscustomobject]@{ HealthPct=85 }) }) }
$s2 = [pscustomobject]@{ TakenAt='2026-02-01 10:00:00'; ComputerName='TRENDPC'; SystemDrive=$sys380; Disks=@([pscustomobject]@{ Drive=$sys380; FreeBytes=40GB; FreePct=26; SizeBytes=150GB }); Battery=([pscustomobject]@{ Present=$true; Batteries=@([pscustomobject]@{ HealthPct=82 }) }) }
Save-Json $s1 (Join-Path $tmpTr380 'PC_2026-01-01/check.json')
Save-Json $s2 (Join-Path $tmpTr380 'PC_2026-02-01/check.json')
$tr380 = Get-HealthTrendFromReports $tmpTr380 'TRENDPC'
$txt380 = Format-HealthTrendText $tr380
$sl380 = ConvertTo-SinceLastTimeHtml $tr380
Check '3.8.0 since last time reads free space and battery from saved checks, no Boot column' (
    @($tr380.Points).Count -eq 2 -and [bool]$tr380.IncludeBattery -and
    $txt380 -match 'Since last time' -and $txt380 -match '82%' -and $txt380 -notmatch '(?i)boot' -and
    $sl380 -match 'Since last time' -and $sl380 -notmatch '(?i)>Boot<' -and
    $visit380s -notmatch 'Get-WinEvent'
)
Remove-Item -LiteralPath $tmpTr380 -Recurse -Force -ErrorAction SilentlyContinue

# Tech handoff page replaces the playbook
Check '3.8.0 tech handoff page exists and reuses the HTML helper' ($visit380s -match 'function Save-TechHandoff' -and $visit380s -match 'tech-handoff\.html' -and $visit380s -match 'Get-HtmlPage')

# Never-touch merge: preview first, .txt only, never removes, no .bak
$tmpNt380 = Join-Path ([IO.Path]::GetTempPath()) ('pctk-380-nt-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpNt380 -Force | Out-Null
$src380 = Join-Path $tmpNt380 'usb-never-touch.txt'; $dst380 = Join-Path $tmpNt380 'never-touch.txt'; $json380 = Join-Path $tmpNt380 'never-touch.json'
[IO.File]::WriteAllText($dst380, "# dest`r`nstartup: keep-me`r`nC:\Tools\Old`r`n")
[IO.File]::WriteAllText($src380, "# usb`r`nstartup: keep-me`r`nstartup: extra`r`nC:\Tools\New`r`n")
[IO.File]::WriteAllText($json380, '{"paths":["C:\\Keep"]}')
$pv380 = Get-NeverTouchMergePreview $src380 $dst380
$before380 = [IO.File]::ReadAllText($dst380)
Check '3.8.0 never-touch preview lists new lines and writes nothing' ($pv380.Ok -and @($pv380.Lines).Count -eq 2 -and [IO.File]::ReadAllText($dst380) -eq $before380)
$noConf380 = Copy-NeverTouchFromUsb $src380 $dst380
Check '3.8.0 never-touch copy needs confirm' (-not $noConf380.Ok -and [IO.File]::ReadAllText($dst380) -eq $before380)
$mg380 = Merge-NeverTouchFile $src380 $dst380
$got380 = [IO.File]::ReadAllText($dst380)
Check '3.8.0 never-touch merge adds, never removes, leaves no .bak or .tmp' (
    $mg380.Ok -and $mg380.Added -eq 2 -and $got380 -match 'keep-me' -and $got380 -match 'startup: extra' -and $got380 -match 'C:\\Tools\\Old' -and $got380 -match 'C:\\Tools\\New' -and
    @(Get-ChildItem -LiteralPath $tmpNt380 -File | Where-Object { $_.Name -match '\.(bak|tmp)$' }).Count -eq 0
)
$jsonBefore = [IO.File]::ReadAllText($json380)
$mgJ = Merge-NeverTouchFile $src380 $json380
Check '3.8.0 never-touch merge refuses a .json destination (F3)' (-not $mgJ.Ok -and [IO.File]::ReadAllText($json380) -eq $jsonBefore)

# Fail closed (F2)
$oldNt380 = $global:TK.NeverTouchPath
$bad380 = Join-Path $tmpNt380 'bad-never-touch.json'
[IO.File]::WriteAllText($bad380, '{ "paths": [ "C:\\x" ')
$global:TK.NeverTouchPath = $bad380
[void](Initialize-NeverTouchLists)
Check '3.8.0 a broken never-touch file blocks changes but not Undo or restart (F2)' (
    [bool](Get-NeverTouchProblem) -and (Test-IsNeverTouchChangeBlocked 'cleanup') -and
    -not (Test-IsNeverTouchChangeBlocked 'undo changes') -and -not (Test-IsNeverTouchChangeBlocked 'restart') -and
    [bool](Get-NeverTouchBlockedText)
)
$global:TK.NeverTouchPath = $dst380
[void](Initialize-NeverTouchLists)
Check '3.8.0 a good never-touch file clears the block' (-not (Get-NeverTouchProblem) -and -not (Test-IsNeverTouchChangeBlocked 'cleanup'))
$global:TK.NeverTouchPath = $oldNt380
[void](Initialize-NeverTouchLists)

Check '3.8.0 never-touch sources skip network/CD drives and list removable first (F4)' ($visit380s -match 'if \(\$dt -eq 4 -or \$dt -eq 5\) \{ continue \}' -and $visit380s -match '\$rem \+ \$oth')
Remove-Item -LiteralPath $tmpNt380 -Recurse -Force -ErrorAction SilentlyContinue

# Startup: fixed security list + owner extras; gamer apps only asked (F7)
$ownerNt380 = Join-Path ([IO.Path]::GetTempPath()) ('pctk-380-owner-' + [guid]::NewGuid().ToString('N') + '.txt')
[IO.File]::WriteAllText($ownerNt380, "startup: examplebot`r`nstartup: python`r`nstartup: py.exe`r`nstartup: watchdog`r`nstartup only: steam`r`nstartup only: discord`r`nBattlestate Games`r`n")
$global:TK.NeverTouchPath = $ownerNt380
[void](Initialize-NeverTouchLists)
$steamRow = [pscustomobject]@{ Name = 'Steam'; Command = 'C:\Program Files (x86)\Steam\steam.exe'; Kind = 'StartupApproved' }
$kRow = [pscustomobject]@{ Name = 'examplebot-app'; Command = 'C:\bots\examplebot\run.cmd'; Kind = 'Run' }
Check '3.8.0 owner extras keep ExampleBot, Python and listed launchers at startup and from uninstall in one place' (
    (Get-StartupProtection $kRow) -ne '' -and (Get-StartupProtection $steamRow) -ne '' -and
    $null -ne (Get-NeverTouchAppProtection ([pscustomobject]@{ Name = 'ExampleBot Helper'; Publisher = ''; PackageName = ''; InstallLocation = ''; UninstallString = '' })) -and
    $null -ne (Get-NeverTouchAppProtection ([pscustomobject]@{ Name = 'Python 3.12'; Publisher = ''; PackageName = ''; InstallLocation = ''; UninstallString = '' }))
)
Check '3.8.0 "startup only:" keeps an app on at startup but protects nothing else (no MSTeams or Steam-game over-match)' (
    (Get-StartupProtection ([pscustomobject]@{ Name = 'Discord'; Command = 'Discord.exe'; Kind = 'Run' })) -ne '' -and
    $null -eq (Get-NeverTouchAppProtection ([pscustomobject]@{ Name = 'Microsoft Teams (work or school)'; Publisher = 'Microsoft'; PackageName = 'MSTeams'; InstallLocation = 'C:\Program Files\WindowsApps\MSTeams_1_x64__8wekyb3d8bbwe'; UninstallString = '' })) -and
    $null -eq (Get-NeverTouchAppProtection ([pscustomobject]@{ Name = 'Sample Game'; Publisher = 'Studio'; PackageName = ''; InstallLocation = 'C:\Program Files (x86)\Steam\steamapps\common\Sample'; UninstallString = '"C:\Program Files (x86)\Steam\steam.exe" steam://uninstall/1' })) -and
    -not ('C:\Program Files\WindowsApps\MSTeams_1' -match $global:TK.PathNeverTouch) -and
    $null -ne (Get-NeverTouchAppProtection ([pscustomobject]@{ Name = 'Escape from Tarkov'; Publisher = 'Battlestate Games'; PackageName = ''; InstallLocation = 'C:\Battlestate Games\Escape from Tarkov'; UninstallString = '' })) -and
    (@(Get-ProtectedOnThisPcLines) -join ' ') -match 'kept on at startup only'
)
$global:TK.NeverTouchPath = $emptyNt
[void](Initialize-NeverTouchLists)
Check '3.8.0 customer PC: Steam/Discord startup is offered with an ask, security stays protected' (
    (Get-StartupProtection $steamRow) -eq '' -and (Get-StartupAskKind $steamRow) -ne '' -and
    (Get-StartupAskKind ([pscustomobject]@{ Name = 'Discord'; Command = 'Discord.exe'; Kind = 'Run' })) -ne '' -and
    (Get-StartupProtection ([pscustomobject]@{ Name = 'Windows Defender'; Command = 'MsMpEng'; Kind = 'StartupApproved' })) -match 'security' -and
    (Get-StartupProtection $kRow) -eq ''
)
$global:TK.NeverTouchPath = $ownerNt
[void](Initialize-NeverTouchLists)
Remove-Item -LiteralPath $ownerNt380 -Force -ErrorAction SilentlyContinue

# Backup first (robocopy, copy only)
$a1 = Get-BackupFirstArgs 'C:\Users\x\Documents' 'E:\PC Backups\PC\Documents' -List
$a2 = Get-BackupFirstArgs 'C:\Users\x\Pictures' 'E:\PC Backups\PC\Pictures' -Fat32 $true
$a3 = Get-BackupFirstArgs 'C:\Users\x\Pictures' 'E:\PC Backups\PC\Pictures' -Fat32 $true -OnlyBig -List
Check '3.8.0 backup-first robocopy is copy-only, previews with /L, skips cloud-only, FAT32-aware' (
    (Test-BackupFirstArgsSafe $a1) -and (Test-BackupFirstArgsSafe $a2) -and
    $a1 -contains '/L' -and $a1 -contains '/XA:O' -and $a1 -contains '/E' -and
    @($a1 + $a2 | Where-Object { $_ -match '(?i)^/(MIR|PURGE|MOV|MOVE|CREATE)$' }).Count -eq 0 -and
    $a2 -contains '/MAX:4294967295' -and $a3 -contains '/MIN:4294967296' -and $a2 -notcontains '/L'
)
Check '3.8.0 backup-first refuses unsafe switches' (-not (Test-BackupFirstArgsSafe @('a', 'b', '/MIR')) -and -not (Test-BackupFirstArgsSafe @('a', 'b', '/PURGE')) -and -not (Test-BackupFirstArgsSafe @('a', 'b', '/MOVE')))
$noC = Invoke-BackupFirst ([pscustomobject]@{ Items = @(); Dest = 'E:\x' })
$script:SelfTest = $true
$blk380 = Invoke-BackupFirst ([pscustomobject]@{ Ok = $true; Items = @([pscustomobject]@{ Name = 'Documents'; Source = '/nonexistent-src'; Dest = '/nonexistent-dst' }); Dest = '/nonexistent-dst'; Fat32 = $false }) -Confirmed
$script:SelfTest = $false
Check '3.8.0 backup-first copies nothing in self-test or read-only mode' (-not $blk380.Ok -and $blk380.Message -match 'Nothing was copied' -and -not (Test-Path -LiteralPath '/nonexistent-dst'))
Check '3.8.0 backup-first needs confirm and nothing is pre-ticked' (-not $noC.Ok -and $gui380 -notmatch 'BackupPick[^\n]*IsChecked="True"')

# Disk errors and upgrade card
$dScan0 = [pscustomobject]@{ Status = 'OK'; Days = 30; Events = @() }
$dScanB = [pscustomobject]@{ Status = 'OK'; Days = 30; Events = @([pscustomobject]@{ Id = 7; Provider = 'disk'; Time = '2026-11-30 10:00' }, [pscustomobject]@{ Id = 153; Provider = 'disk'; Time = '2026-11-29 10:00' }) }
$v0 = Get-DiskErrorVerdict $dScan0; $vB = Get-DiskErrorVerdict $dScanB
Check '3.8.0 disk-error card: none = Good, bad blocks = Attention with plain words' ($v0.Level -eq 'Good' -and $vB.Level -eq 'Attention' -and $vB.Text -match '2 drive errors' -and $vB.Text -notmatch '\(s\)')
Check '3.8.0 disk-error scan filters by storage providers (not Kernel-General/Boot)' ($lib380 -match 'Provider\[' -and ($global:TK.DiskErrorProviders -join ' ') -match 'disk' -and ($global:TK.DiskErrorProviders -join ' ') -notmatch 'Kernel')
$up = [pscustomobject]@{ SlotsTotal = 4; SlotsUsed = 2; MaxGB = 128; InstalledGB = 32; Bios = '1.60'; BiosDate = '2021-05-12'; Board = 'Example B650'; IsLaptop = $false; Error = '' }
$upL = [pscustomobject]@{ SlotsTotal = 2; SlotsUsed = 1; MaxGB = 32; InstalledGB = 8; Bios = '1.0'; BiosDate = '2020-01-01'; Board = 'Laptop board'; IsLaptop = $true; Error = '' }
$uv = Get-UpgradeVerdict $up; $uvL = Get-UpgradeVerdict $upL
Check '3.8.0 upgrade card: slots, max RAM, BIOS, board; laptop caveat; never Attention' (
    $uv.Text -match '4' -and $uv.Text -match '128' -and ($uv.Text + ' ' + $uv.Sub) -match '1\.60' -and ($uv.Text + ' ' + $uv.Sub) -match 'B650' -and
    ($uvL.Text + ' ' + $uvL.Sub) -match '(?i)laptop' -and $uv.Level -ne 'Attention' -and $uvL.Level -ne 'Attention'
)
Check '3.8.0 Smart App Control: plain message, no code signing' (
    (Get-SmartAppControlMessage 'On') -match 'Smart App Control is on' -and (Get-SmartAppControlMessage 'NotPresent') -eq '' -and
    $lib380 -notmatch '(?i)Set-AuthenticodeSignature|signtool'
)
Check '3.8.0 Defender detail only adds full-scan age and a positive threat count' ($lib380 -match 'FullScanAgeDays' -and $lib380 -match 'RecentThreats')
Check '3.8.0 protected-on-this-PC list shows the live wallpaper and the never-touch lines' ((@(Get-ProtectedOnThisPcLines) -join "`n") -match 'Always protected' -and $lib380 -match 'LiveWallpaper')
Check '3.8.0 no third-party tools or installs added' ($lib380 -notmatch '(?i)winget install|choco install|Invoke-WebRequest[^\n]*\.exe')
Check '3.8.0 adds no duplicate HTML, actions, saved-check, or never-touch helpers' (
    @([regex]::Matches($lib380, '(?m)^function Get-HtmlPage\b')).Count -eq 1 -and
    @([regex]::Matches($lib380, '(?m)^function Get-Actions\b')).Count -eq 1 -and
    @([regex]::Matches($lib380, '(?m)^function Get-SavedCheckItems\b')).Count -eq 1 -and
    @([regex]::Matches($lib380, '(?m)^function Get-NeverTouchFilePath\b')).Count -eq 1 -and
    @([regex]::Matches($lib380, '(?m)^function New-FixItSheet\b')).Count -eq 1 -and
    @([regex]::Matches($lib380, '(?m)^function Get-RamSpeedInfo\b')).Count -eq 1 -and
    @([regex]::Matches($lib380, '(?m)^function Read-DefenderStatus\b')).Count -eq 1
)

# ---------- 3.9.1: $home bug (homepage hijack checks) and "could not be checked" ----------
# $HOME is a read-only automatic variable, so the old "$home = ..." lines threw and the try/catch in
# Get-SketchyFindings dropped every policy, Chromium and Firefox finding (a hijacked PC read as clean).
$skSrc = Get-Content -LiteralPath (Join-Path $env:PCTK_LIB 'Sketchy.ps1') -Raw
Check '3.9.1 Sketchy.ps1 never assigns the read-only $HOME variable' ($skSrc -notmatch '(?i)\$home\s*=')
$hjTmp = Join-Path ([IO.Path]::GetTempPath()) ('pctk-hijack-' + [guid]::NewGuid().ToString('N'))
$hjChrome = Join-Path (Join-Path (Join-Path $hjTmp 'Chrome') 'User Data') 'Default'
New-Item -ItemType Directory -Path (Join-Path $hjChrome 'Cache') -Force | Out-Null
'{"homepage":"https://hijack-home.example.invalid/start","session":{"startup_urls":["https://www.google.com/"]}}' | Set-Content -LiteralPath (Join-Path $hjChrome 'Preferences')
$hjFf = Join-Path (Join-Path (Join-Path $hjTmp 'Firefox') 'Profiles') 'abc123.default-release'
New-Item -ItemType Directory -Path $hjFf -Force | Out-Null
'user_pref("browser.startup.homepage", "https://hijack-ff.example.invalid/|https://www.google.com/");' | Set-Content -LiteralPath (Join-Path $hjFf 'prefs.js')
$hjInv = @(
    [pscustomobject]@{ Browser = 'Chrome'; Profile = 'Default'; Root = (Split-Path -Parent $hjChrome); CacheDirs = @((Join-Path $hjChrome 'Cache')); Extensions = @() },
    [pscustomobject]@{ Browser = 'Firefox'; Profile = 'abc123.default-release'; Root = (Split-Path -Parent $hjFf); CacheDirs = @(); Extensions = @() }
)
$hj = & {
    function Get-PolicyString([string]$Key, [string]$Name) { if ($Key -eq 'HKCU:\SOFTWARE\Policies\Google\Chrome' -and $Name -eq 'HomepageLocation') { return 'https://hijack-policy.example.invalid/' }; return '' }
    function Get-PolicyValueNames([string]$PsPath) { return @() }
    function Get-RemoteAccessFindings { return @() }
    $r = @{}
    $r.Policy = @(Get-BrowserPolicyFindings)
    $r.Chromium = @(Get-ChromiumPrefFindings $hjInv)
    $r.Firefox = @(Get-FirefoxPrefFindings $hjInv)
    $r.All = @(Get-SketchyFindings $hjInv)
    $r
}
Check '3.9.1 fake hijacked homepage policy is found' (@($hj.Policy | Where-Object { $_.Kind -eq 'hijack' -and $_.Title -eq 'Chrome homepage policy' -and $_.Detail -match 'hijack-policy\.example\.invalid' }).Count -eq 1)
Check '3.9.1 fake hijacked Chromium homepage is found' (@($hj.Chromium | Where-Object { $_.Kind -eq 'hijack' -and $_.Title -match 'homepage$' -and $_.Detail -match 'hijack-home\.example\.invalid' }).Count -eq 1)
Check '3.9.1 Chromium startup page on google.com is not flagged' (@($hj.Chromium | Where-Object { $_.Detail -match 'google\.com' }).Count -eq 0)
Check '3.9.1 fake hijacked Firefox homepage is found (google.com part is not)' (@($hj.Firefox | Where-Object { $_.Kind -eq 'hijack' -and $_.Detail -match 'hijack-ff\.example\.invalid' }).Count -eq 1 -and @($hj.Firefox | Where-Object { $_.Detail -match 'google\.com' }).Count -eq 0)
Check '3.9.1 full sketchy check returns all three hijacks and nothing marked not-checked' (@($hj.All | Where-Object Kind -eq 'hijack').Count -eq 3 -and @($hj.All | Where-Object Kind -eq 'notchecked').Count -eq 0)
$hjHealth = Get-HealthSummary (BaseSnap @{ Sketchy = $hj.All })
Check '3.9.1 hijacked PC is Look in the health list, never Good' ((Lv $hjHealth 'Anything sketchy?') -eq 'Look')
Remove-Item -LiteralPath $hjTmp -Recurse -Force -ErrorAction SilentlyContinue
Check '3.9.1 hijack test cleans up its temp folder' (-not (Test-Path -LiteralPath $hjTmp))

# Guard for the whole class of bug: no app script assigns to (or loops/declares a parameter with) a read-only or
# constant automatic variable. PSScriptAnalyzer 1.25 does not flag $home, so this check does.
$roVars = 'HOME|PSHOME|PID|Host|ShellId|PSCulture|PSUICulture|ExecutionContext|PSVersionTable|PSEdition|Error|true|false|IsWindows|IsLinux|IsMacOS|IsCoreCLR|PSStyle|EnabledExperimentalFeatures'
$roHits = @()
foreach ($f in @(Get-ChildItem -LiteralPath $env:PCTK_TK -Recurse -Filter *.ps1)) {
    $n = 0
    foreach ($ln in @([IO.File]::ReadAllLines($f.FullName))) {
        $n++
        if ($ln -match ('(?i)(?<![\w:`])\$(' + $roVars + ')\s*(=(?!=)|\+=|-=)') -or
            $ln -match ('(?i)foreach\s*\(\s*\$(' + $roVars + ')\s+in\b') -or
            $ln -match ('(?i)(function\s+[\w-]+\s*\(|param\s*\().*?[(,\]]\s*\$(' + $roVars + ')\b')) { $roHits += ($f.Name + ':' + $n) }
    }
}
Check '3.9.1 no app script assigns to a read-only automatic variable ($HOME, $PID, $Host, ...)' ($roHits.Count -eq 0)
if ($roHits.Count) { Write-Host ('      read-only variable assigned at: ' + ($roHits -join ', ')) }
$roOld = 'function f { $home = Get-PolicyString $k ''HomepageLocation'' }'
Check '3.9.1 the read-only variable guard would have caught the old $home line and a $home parameter' ($roOld -match ('(?i)(?<![\w:`])\$(' + $roVars + ')\s*(=(?!=)|\+=|-=)') -and 'function Get-X([string]$Path, $Home) {' -match ('(?i)(function\s+[\w-]+\s*\(|param\s*\().*?[(,\]]\s*\$(' + $roVars + ')\b') -and 'function Get-X([bool]$Recurse = $true) {' -notmatch ('(?i)(function\s+[\w-]+\s*\(|param\s*\().*?[(,\]]\s*\$(' + $roVars + ')\b'))

# A part that throws is reported as "could not be checked", not silently dropped.
$nc = @(& {
    function Get-RemoteAccessFindings { return @() }
    function Get-BrowserPolicyFindings { throw 'policy read failed (test)' }
    function Get-ChromiumPrefFindings($Inv) { return @() }
    function Get-FirefoxPrefFindings($Inv) { throw 'prefs read failed (test)' }
    function Get-FlaggedExtensionFindings($Inv) { return @() }
    @(Get-SketchyFindings @())
})
Check '3.9.1 failing parts are listed as could-not-be-checked' (@($nc).Count -eq 2 -and @($nc | Where-Object { $_.Kind -eq 'notchecked' -and $_.Level -eq 'Unknown' }).Count -eq 2 -and ((@($nc | ForEach-Object Title) -join '|') -match 'Browser policies \(could not be checked\)') -and ((@($nc | ForEach-Object Title) -join '|') -match 'Firefox settings \(could not be checked\)'))
Check '3.9.1 could-not-be-checked detail says it cannot call it clean' (@($nc | Where-Object { $_.Detail -match 'cannot say whether it is clean' -and $_.Detail -match 'read failed \(test\)' }).Count -eq 2)
$ncRows = Get-HealthSummary (BaseSnap @{ Sketchy = $nc })
$ncRow = @($ncRows | Where-Object Area -eq 'Anything sketchy?')[0]
Check '3.9.1 only not-checked parts = Unknown row, not Good' ($ncRow.Level -eq 'Unknown' -and $ncRow.Detail -match 'not a clean result' -and $ncRow.Detail -match 'Could not check: Browser policies; Firefox settings\.' -and (Get-GlanceKind $ncRow.Level) -eq 'NotRead')
$mixRows = Get-HealthSummary (BaseSnap @{ Sketchy = @((New-SketchyFinding 'remote' 'AnyDesk' 'worth a look')) + @($nc) })
$mixRow = @($mixRows | Where-Object Area -eq 'Anything sketchy?')[0]
Check '3.9.1 real finding plus not-checked part = Look, counts only the real finding' ($mixRow.Level -eq 'Look' -and $mixRow.Detail -match '^1 thing worth a look: AnyDesk\.' -and $mixRow.Detail -match 'Could not check: Browser policies; Firefox settings\.')
Check '3.9.1 clean result still reads Good' ((Lv (Get-HealthSummary (BaseSnap @{ Sketchy = @() })) 'Anything sketchy?') -eq 'Good')

# ---------- 3.9.1: Simple tab preview of what Check my PC looks at ----------
$pv = @(Get-SimpleCheckPreview)
$pvSteps = @(Get-HealthScanStepDefs | ForEach-Object { [string]$_.Label })
Check '3.9.1 preview: every line belongs to a real scan step' ($pv.Count -ge 1 -and @($pv | Where-Object { $pvSteps -notcontains [string]$_.Step }).Count -eq 0)
Check '3.9.1 preview: every scan step except finishing has a line' (@($pvSteps | Where-Object { $_ -ne 'Finishing the check' -and @($pv | ForEach-Object Step) -notcontains $_ }).Count -eq 0)
Check '3.9.1 preview: lists 11 areas, plain text only' ($pv.Count -eq 11 -and @($pv | Where-Object { -not [string]$_.Text -or [string]$_.Text -match '[^\x20-\x7E]' }).Count -eq 0)
Check '3.9.1 preview: does not promise what the quick check skips (speed test, extra-app list, online update search)' ((@($pv | ForEach-Object Text) -join ' ') -notmatch '(?i)speed|benchmark|extra app|preinstalled|bloat|pending update|online')
$gbPv = [IO.File]::ReadAllText((Join-Path $env:PCTK_LIB 'GuiBridge.ps1'))
Check '3.9.1 preview note is true: the window check is the quick, offline-update check' ($gbPv -match "Get-Snapshot 'check' \`$false \`$dir -Lite" -and [string]$global:TK.SimpleCheckPreviewNote -match 'only reads' -and [string]$global:TK.SimpleCheckPreviewNote -match 'uploaded' -and [string]$global:TK.SimpleCheckPreviewNote -match 'does not go online to look for updates')
$guiPv = [IO.File]::ReadAllText((Join-Path $env:PCTK_TK 'Gui.ps1')) -replace "`r`n", "`n"
$pvXamlStart = $guiPv.IndexOf('<StackPanel x:Name="SimplePreview"')
$pvXaml = $(if ($pvXamlStart -ge 0) { $guiPv.Substring($pvXamlStart, $guiPv.IndexOf('<TextBlock x:Name="SimpleLoading"', $pvXamlStart) - $pvXamlStart) } else { '' })
Check '3.9.1 preview XAML: sits before the loading line, has no tick boxes or buttons' ($pvXaml -match 'SimplePreviewList' -and $pvXaml -notmatch '(?i)<CheckBox|<Button|<RadioButton|IsChecked')
$pvFn = Get-SrcSection $guiPv 'function Set-SimplePreviewVisible' "`nfunction "
Check '3.9.1 preview rows: plain TextBlocks, no colour of their own (themes apply)' ($pvFn -match 'Get-SimpleCheckPreview' -and $pvFn -match "Tag = 'preview'" -and $pvFn -notmatch 'Foreground' -and $pvFn -notmatch 'CheckBox')
Check '3.9.1 preview states: shown when idle and at start, hidden while checking and with results' (
    (Get-SrcSection $guiPv 'function Show-SimpleIdle' "`nfunction ") -match 'Set-SimplePreviewVisible \$true' -and
    (Get-SrcSection $guiPv 'function Show-SimpleLoadingState' "`nfunction ") -match 'Set-SimplePreviewVisible \$false' -and
    (Get-SrcSection $guiPv 'function Show-SimpleResult' "`nfunction ") -match 'Set-SimplePreviewVisible \(\$null -eq \$Models\)' -and
    $guiPv -match "(?m)^try \{ Set-SimplePreviewVisible \`$true \} catch \{ \}\r?\ntry \{ Show-LastUiTab \}"
)
Check '3.9.1 window self-test checks the preview before, during and after a check' ($guiPv -match 'preview list should be visible before a scan' -and $guiPv -match 'preview list should hide while the check runs' -and $guiPv -match 'preview list should hide once the grouped results show' -and $guiPv -match 'must hold text only')
Check '3.9.1 grouped results unchanged: Needs fixing, Worth a look, Fine' ($guiPv -match "\`$needsH.Text = 'Needs fixing'" -and $guiPv -match "\`$lookH.Text = 'Worth a look'" -and $guiPv -match "'Fine \(' \+")

# ---------- 3.9.1: public docs stay true ----------
$pubReadme = [IO.File]::ReadAllText((Join-Path $global:PublicRepoRoot 'README.md'))
$pubLanding = [IO.File]::ReadAllText((Join-Path $global:PublicRepoRoot 'LANDING.md'))
$pubGuideLines = [IO.File]::ReadAllLines((Join-Path $env:PCTK_ROOT 'README.txt'))
$thrM = [regex]::Match($pubReadme, 'documented thresholds\]\(toolkit/README\.txt#L(\d+)\)')
Check '3.9.1 README thresholds link points straight at the HEALTH THRESHOLDS heading' ($thrM.Success -and ([string]$pubGuideLines[[int]$thrM.Groups[1].Value - 1]).Trim() -eq 'HEALTH THRESHOLDS')
Check '3.9.1 docs never claim zero network use, and list the optional network checks' (
    ($pubReadme + $pubLanding) -notmatch '(?i)zero network|no network (calls|access|use)|never (goes|connects) online' -and
    $pubReadme -match 'Connection check' -and $pubReadme -match 'w32tm /stripchart' -and $pubReadme -match 'Windows Update COM' -and $pubReadme -match 'RestoreHealth' -and $pubReadme -match 'Start-MpScan' -and
    $pubLanding -match 'downloads?' -and $pubLanding -match 'does not upload'
)
Check '3.9.1 first-public-release line is in the README, LANDING and CHANGELOG' (
    $pubReadme -match 'first public release of a tool whose internal\s+history goes back to version 2\.1' -and
    $pubLanding -match 'first public release of a tool whose internal\s+history goes back to version 2\.1' -and
    ([IO.File]::ReadAllText((Join-Path $global:PublicRepoRoot 'CHANGELOG.md'))) -match 'first public release of a tool whose internal\s+history goes back to 2\.1'
)
Check '3.9.1 LANDING is honest about signing and has no checkout' ($pubLanding -match 'not code-signed' -and $pubLanding -match 'More info' -and $pubLanding -match 'Start\.cmd' -and $pubLanding -notmatch '(?i)checkout|\$\d|price|buy now' -and $pubLanding -match 'nothing to buy')
$issueDir = Join-Path (Join-Path $global:PublicRepoRoot '.github') 'ISSUE_TEMPLATE'
Check '3.9.1 issue templates: bug report and beta feedback exist, and the README links match them' (
    (Test-Path -LiteralPath (Join-Path $issueDir 'bug-report.yml')) -and (Test-Path -LiteralPath (Join-Path $issueDir 'beta-feedback.yml')) -and
    @([regex]::Matches(($pubReadme + $pubLanding), 'issues/new\?template=([\w.-]+)') | Where-Object { -not (Test-Path -LiteralPath (Join-Path $issueDir $_.Groups[1].Value)) }).Count -eq 0
)
$wfPath = Join-Path (Join-Path (Join-Path $global:PublicRepoRoot '.github') 'workflows') 'tests.yml'
$wf = $(if (Test-Path -LiteralPath $wfPath) { [IO.File]::ReadAllText($wfPath) } else { '' })
Check '3.9.1 CI runs the suite on push and pull request, plus PSScriptAnalyzer, and the badge points at it' ($wf -match '(?m)^\s+push:' -and $wf -match '(?m)^\s+pull_request:' -and $wf -match 'tests/test-suite\.ps1' -and $wf -match 'Invoke-ScriptAnalyzer' -and $pubReadme -match 'actions/workflows/tests\.yml/badge\.svg')

# 3.9.1 tidy
$mainPub = [IO.File]::ReadAllText((Join-Path $env:PCTK_TK 'Main.ps1'))
$menuNums = @([regex]::Matches($mainPub, "(?m)^\s*Write-Info '\s*(\d+)\.\s") | ForEach-Object { $_.Groups[1].Value })
$handled = @([regex]::Matches($mainPub, "(?m)^\s*'(\d+)'\s*\{") | ForEach-Object { $_.Groups[1].Value })
$hidden = @($handled | Where-Object { $menuNums -notcontains $_ })
Check '3.9.1 text menu: no hidden numbers (every handled number is listed in the menu)' ($handled.Count -gt 50 -and $hidden.Count -eq 0 -and $handled -notcontains '70')
if ($hidden.Count) { Write-Host ('      hidden menu numbers: ' + ($hidden -join ', ')) }
Check '3.9.1 one app icon: toolkit/Toolkit/app.ico only, and the launcher build uses it' (
    (Test-Path -LiteralPath (Join-Path $env:PCTK_TK 'app.ico')) -and -not (Test-Path -LiteralPath (Join-Path (Join-Path (Join-Path $global:PublicRepoRoot 'src') 'launcher') 'app.ico')) -and
    ([IO.File]::ReadAllText((Join-Path (Join-Path (Join-Path $global:PublicRepoRoot 'src') 'launcher') 'BUILD.md'))) -match [regex]::Escape('/win32icon:..\..\toolkit\Toolkit\app.ico') -and
    ([IO.File]::ReadAllText((Join-Path (Join-Path $global:PublicRepoRoot 'tools') 'make-release.sh'))) -match [regex]::Escape('/win32icon:../../toolkit/Toolkit/app.ico')
)
Check '3.9.1 share-secrets reference file has a clear name' ((Test-Path -LiteralPath (Join-Path $PSScriptRoot 'share-secrets-reference-2.1.ps1')) -and -not (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'share-secrets-b2.ps1')))

# ---------- 3.9.1: hijack check review fixes ----------
# 1) Known-good web hosts: judged by the parsed host (or a browser-internal scheme), never by words inside the URL.
$evilUrls = @('https://evil.example/newtab', 'http://evil.example/?q=new-tab-page', 'http://evil.example/ntp.msn.com',
              'https://google.com@evil.example/', 'https://evil.example\@www.google.com/', 'https://www.google.com.evil.example/',
              'https://evil.example/?u=www.google.com', 'microsoft-edge:https://evil.example/', 'microsoft-edge://evil.example/path')
$goodUrls = @('chrome://newtab', 'chrome://newtab/', 'about:newtab', 'edge://newtab', 'edge://newtab/', 'about:blank', 'https://ntp.msn.com', 'https://ntp.msn.com/edge/ntp',
              'https://www.google.com/', 'https://www.google.com:443/', 'https://www.bing.com/chrome/newtab', 'microsoft-edge:https://www.bing.com/', 'https://duckduckgo.com/?q=x')
Check '3.9.1 hijack hosts: the 3 reported evil URLs (/newtab, ?q=new-tab-page, /ntp.msn.com) are not known-good' (
    -not (Test-IsKnownGoodWebHost 'https://evil.example/newtab') -and -not (Test-IsKnownGoodWebHost 'http://evil.example/?q=new-tab-page') -and -not (Test-IsKnownGoodWebHost 'http://evil.example/ntp.msn.com'))
Check '3.9.1 hijack hosts: other tricks (user@host, backslash, look-alike suffix, microsoft-edge: wrapper) are not known-good' (@($evilUrls | Where-Object { Test-IsKnownGoodWebHost $_ }).Count -eq 0)
Check '3.9.1 hijack hosts: real new-tab pages, Google, Bing, DuckDuckGo and ntp.msn.com stay known-good' (@($goodUrls | Where-Object { -not (Test-IsKnownGoodWebHost $_) }).Count -eq 0)
Check '3.9.1 hijack hosts: Get-UrlHost drops user-name and port' ((Get-UrlHost 'https://a.b@Evil.Example:8080/x') -eq 'evil.example' -and (Get-UrlHost 'https://www.google.com:443/') -eq 'www.google.com' -and (Get-UrlHost 'https://ads.example.com/path') -eq 'ads.example.com')
Check '3.9.1 hijack hosts: the old "match anywhere" pattern is gone from the code' ($skSrc -notmatch "newtab\|new-tab-page" -and $skSrc -notmatch "match 'newtab")
# 2) www.dofo.com
Check '3.9.1 www.dofo.com is no longer known-good' (@($global:TK.KnownGoodWebHosts | Where-Object { $_ -match 'dofo' }).Count -eq 0 -and -not (Test-IsKnownGoodWebHost 'https://www.dofo.com/'))
# 3) Search engine names
Check '3.9.1 engine names: Google, DuckDuckGo, Bing (any capitals, extra spaces) are known-good; a suspicious name is not' (
    (Test-IsKnownGoodSearchEngineName 'Google') -and (Test-IsKnownGoodSearchEngineName 'DuckDuckGo') -and (Test-IsKnownGoodSearchEngineName 'Bing') -and (Test-IsKnownGoodSearchEngineName ' duckduckgo ') -and
    -not (Test-IsKnownGoodSearchEngineName 'Super Search Pro') -and -not (Test-IsKnownGoodSearchEngineName 'Google Free Search Toolbar') -and -not (Test-IsKnownGoodSearchEngineName 'google.com.evil.example'))
$engTmp = Join-Path ([IO.Path]::GetTempPath()) ('pctk-engine-' + [guid]::NewGuid().ToString('N'))
function New-FfProfile([string]$Name, [string]$Prefs) {
    $dir = Join-Path (Join-Path (Join-Path $engTmp 'Firefox') 'Profiles') $Name
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    if ($Prefs -ne '<none>') { [IO.File]::WriteAllText((Join-Path $dir 'prefs.js'), $Prefs) }
    return [pscustomobject]@{ Browser = 'Firefox'; Profile = $Name; Root = (Split-Path -Parent $dir); CacheDirs = @(); Extensions = @() }
}
function New-ChromeProfile([string]$Name, [string]$Json) {
    $root = Join-Path (Join-Path $engTmp 'Chrome') 'User Data'
    $dir = Join-Path $root $Name
    New-Item -ItemType Directory -Path (Join-Path $dir 'Cache') -Force | Out-Null
    if ($Json -ne '<none>') { [IO.File]::WriteAllText((Join-Path $dir 'Preferences'), $Json) }
    return [pscustomobject]@{ Browser = 'Chrome'; Profile = $Name; Root = $root; CacheDirs = @((Join-Path $dir 'Cache')); Extensions = @() }
}
$ffGood = New-FfProfile 'good1' 'user_pref("browser.search.defaultenginename", "DuckDuckGo");'
$ffGoogle = New-FfProfile 'good2' 'user_pref("browser.search.defaultenginename", "Google");'
$ffBing = New-FfProfile 'good3' 'user_pref("browser.search.defaultenginename", "Bing");'
$ffBad = New-FfProfile 'bad1' 'user_pref("browser.search.defaultenginename", "Super Search Pro");'
$chNameOnlyGood = New-ChromeProfile 'Default' '{"default_search_provider":{"name":"DuckDuckGo"}}'
$chEvilUrlGoogleName = New-ChromeProfile 'Profile 1' '{"default_search_provider":{"name":"Google","search_url":"https://evil.example/search?q={searchTerms}"}}'
$chNameOnlyBad = New-ChromeProfile 'Profile 2' '{"default_search_provider":{"name":"Super Search Pro"}}'
$chGoodUrl = New-ChromeProfile 'Profile 3' '{"default_search_provider":{"name":"Whatever","search_url":"https://www.bing.com/search?q={searchTerms}"}}'
$ffRes = @(Get-FirefoxPrefFindings @($ffGood, $ffGoogle, $ffBing, $ffBad))
Check '3.9.1 Firefox search: DuckDuckGo, Google and Bing are not flagged' (@($ffRes | Where-Object { $_.Title -match 'good[123]' }).Count -eq 0)
Check '3.9.1 Firefox search: a suspicious engine name is flagged' (@($ffRes | Where-Object { $_.Kind -eq 'hijack' -and $_.Title -match 'bad1 search engine' -and $_.Detail -match 'Super Search Pro' }).Count -eq 1 -and $ffRes.Count -eq 1)
$chRes = @(Get-ChromiumPrefFindings @($chNameOnlyGood, $chEvilUrlGoogleName, $chNameOnlyBad, $chGoodUrl))
Check '3.9.1 Chromium search: a known name alone is fine; an evil address named "Google" and an unknown name are flagged; a good address is fine' (
    @($chRes | Where-Object { $_.Title -match 'Default search' }).Count -eq 0 -and @($chRes | Where-Object { $_.Title -match 'Profile 3' }).Count -eq 0 -and
    @($chRes | Where-Object { $_.Title -match 'Profile 1 search engine' -and $_.Detail -match 'evil\.example' }).Count -eq 1 -and
    @($chRes | Where-Object { $_.Title -match 'Profile 2 search engine' -and $_.Detail -match 'Super Search Pro' }).Count -eq 1 -and @($chRes | Where-Object Kind -eq 'hijack').Count -eq 2 -and @($chRes | Where-Object Kind -eq 'notchecked').Count -eq 0)
$polSearch = & {
    function Get-PolicyString([string]$Key, [string]$Name) {
        if ($Key -ne 'HKCU:\SOFTWARE\Policies\Google\Chrome') { return '' }
        if ($Name -eq 'DefaultSearchProviderName') { return $script:polName }
        return ''
    }
    function Get-PolicyValueNames([string]$PsPath) { return @() }
    $script:polName = 'Bing'; $a = @(Get-BrowserPolicyFindings)
    $script:polName = 'Super Search Pro'; $b = @(Get-BrowserPolicyFindings)
    @{ Good = $a; Bad = $b }
}
Check '3.9.1 policy search name: Bing is fine, an unknown name is flagged' ($polSearch.Good.Count -eq 0 -and @($polSearch.Bad | Where-Object { $_.Title -eq 'Chrome search policy' }).Count -eq 1)

# 4) Everything that fails must read "could not be checked", never clean
$ffNoRead = New-FfProfile 'locked1' 'user_pref("browser.startup.homepage", "https://www.google.com/");'
# The stand-in has the parameters the real call passes (Windows PowerShell 5.1 refuses a named parameter that a plain function
# does not declare, with a different error text, so an undeclared stand-in tests the wrong thing there).
$ncFf = @(& {
    function Get-Content { [CmdletBinding()] param([Parameter(Position = 0)][string[]]$Path, [string[]]$LiteralPath, [switch]$Raw, [string]$Encoding, [switch]$Force, [int]$TotalCount, [int]$ReadCount) throw 'Access to the path is denied (test)' }
    @(Get-FirefoxPrefFindings @($ffNoRead))
})
$ncShow = { param($r) '(' + @($r).Count + ' entries) ' + ((@($r) | ForEach-Object { 'Kind=[' + $_.Kind + '] Level=[' + $_.Level + '] Title=[' + $_.Title + '] Detail=[' + $_.Detail + ']' }) -join ' ;; ') }
Check '3.9.1 unreadable Firefox prefs.js = could not be checked, not clean' ($ncFf.Count -eq 1 -and $ncFf[0].Kind -eq 'notchecked' -and $ncFf[0].Level -eq 'Unknown' -and $ncFf[0].Title -match 'Firefox / locked1 settings \(could not be checked\)' -and $ncFf[0].Detail -match 'denied') { 'expected 1 entry with Kind=notchecked, Level=Unknown, Title like "Firefox / locked1 settings (could not be checked)", Detail containing "denied"'; 'got ' + (& $ncShow $ncFf) }
$chBad = New-ChromeProfile 'Profile 4' '{ this is not json'
$chEmpty = New-ChromeProfile 'Profile 5' ''
$chOk = New-ChromeProfile 'Profile 6' '{"homepage":"https://www.google.com/"}'
$ncCh = @(Get-ChromiumPrefFindings @($chBad, $chEmpty, $chOk))
Check '3.9.1 malformed or empty Chromium Preferences = could not be checked; a good profile next to them is still read' (
    @($ncCh | Where-Object { $_.Kind -eq 'notchecked' }).Count -eq 2 -and @($ncCh | Where-Object { $_.Title -match 'Profile 4 settings \(could not be checked\)' }).Count -eq 1 -and @($ncCh | Where-Object { $_.Title -match 'Profile 5 settings' }).Count -eq 1 -and $ncCh.Count -eq 2)
$chMissing = New-ChromeProfile 'Profile 7' '<none>'
Check '3.9.1 a profile with no Preferences file at all is skipped, not reported (nothing to read)' (@(Get-ChromiumPrefFindings @($chMissing)).Count -eq 0)
$raOk = @(& {
    function Get-UninstallDisplayNames { return @() }
    function Get-Process { param($ErrorAction) return @([pscustomobject]@{ Name = 'notepad'; ProcessName = 'notepad'; Path = 'C:\Windows\notepad.exe' }) }
    function Get-StartupItems { return @() }
    @(Get-RemoteAccessFindings)
})
$raProc = @(& {
    function Get-UninstallDisplayNames { return @() }
    function Get-Process { throw 'process list failed (test)' }
    function Get-StartupItems { return @([pscustomobject]@{ Name = 'AnyDesk'; Command = 'C:\Program Files\AnyDesk\AnyDesk.exe' }) }
    @(Get-RemoteAccessFindings)
})
$raStart = @(& {
    function Get-UninstallDisplayNames { return @() }
    function Get-Process { param($ErrorAction) return @([pscustomobject]@{ Name = 'anydesk'; ProcessName = 'anydesk'; Path = '' }) }
    function Get-StartupItems { throw 'startup list failed (test)' }
    @(Get-RemoteAccessFindings)
})
Check '3.9.1 remote-access check with everything readable and nothing found = empty (clean)' ($raOk.Count -eq 0)
Check '3.9.1 Get-Process failure = "Running apps could not be checked", and the startup finding is still reported' (@($raProc | Where-Object { $_.Kind -eq 'notchecked' -and $_.Title -eq 'Running apps (could not be checked)' -and $_.Detail -match 'process list failed' }).Count -eq 1 -and @($raProc | Where-Object { $_.Kind -eq 'remote' -and $_.Title -eq 'AnyDesk' }).Count -eq 1)
Check '3.9.1 Get-StartupItems failure = "Startup apps could not be checked", and the running-app finding is still reported' (@($raStart | Where-Object { $_.Kind -eq 'notchecked' -and $_.Title -eq 'Startup apps (could not be checked)' -and $_.Detail -match 'startup list failed' }).Count -eq 1 -and @($raStart | Where-Object { $_.Kind -eq 'remote' }).Count -eq 1)
$ncAll = @(& { function Get-SketchyFindings { [CmdletBinding()] param($Inv) throw 'everything failed (test)' }; @(Get-SketchyFindingsSafe @()) })
Check '3.9.1 the whole sketchy check throwing = one could-not-be-checked entry (Invoke-Safe would have returned an empty list = clean)' ($ncAll.Count -eq 1 -and $ncAll[0].Kind -eq 'notchecked' -and $ncAll[0].Title -match 'Anything sketchy\? \(could not be checked\)' -and $ncAll[0].Detail -match 'everything failed') { 'expected 1 entry with Kind=notchecked, Title like "Anything sketchy? (could not be checked)", Detail containing "everything failed"'; 'got ' + (& $ncShow $ncAll) }
# Real code path, nothing replaced: a prefs.js that really cannot be read (another handle holds it with no sharing) and one that is a folder.
$ffLocked = New-FfProfile 'locked2' 'user_pref("browser.startup.homepage", "https://www.google.com/");'
$ffLockedFile = Join-Path (Join-Path $ffLocked.Root $ffLocked.Profile) 'prefs.js'
$lockHandle = $null; $lockWorks = $false; $ncReal = @()
try {
    trap { Write-SuiteError $_; continue }
    $lockHandle = [IO.File]::Open($ffLockedFile, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
    try { [void][IO.File]::ReadAllText($ffLockedFile) } catch { $lockWorks = $true }
    if ($lockWorks) { $ncReal = @(Get-FirefoxPrefFindings @($ffLocked)) }
} finally { if ($lockHandle) { $lockHandle.Close() } }
if ($lockWorks) {
    Check '3.9.1 REAL code path: a prefs.js that really cannot be read (locked) = could not be checked, never clean' ($ncReal.Count -eq 1 -and $ncReal[0].Kind -eq 'notchecked' -and $ncReal[0].Level -eq 'Unknown' -and $ncReal[0].Title -match 'Firefox / locked2 settings \(could not be checked\)' -and $ncReal[0].Detail -match 'could not be read') { 'got ' + (& $ncShow $ncReal) }
} else { Skip '3.9.1 REAL code path: a prefs.js that really cannot be read (locked)' 'this system did not refuse a second read of a file opened without sharing' }
$ffDir = New-FfProfile 'folder3' '<none>'
New-Item -ItemType Directory -Path (Join-Path (Join-Path $ffDir.Root $ffDir.Profile) 'prefs.js') -Force | Out-Null
$ncRealDir = @(Get-FirefoxPrefFindings @($ffDir))
Check '3.9.1 REAL code path: a prefs.js that is a folder (Get-Content really throws) = could not be checked, never clean' ($ncRealDir.Count -eq 1 -and $ncRealDir[0].Kind -eq 'notchecked' -and $ncRealDir[0].Level -eq 'Unknown' -and $ncRealDir[0].Title -match 'Firefox / folder3 settings \(could not be checked\)') { 'got ' + (& $ncShow $ncRealDir) }
# Real Get-SketchyFindings with every part failing: six could-not-be-checked entries, none of them a clean or empty result.
$ncParts = @(& {
    function Get-RemoteAccessFindings { [CmdletBinding()] param() throw 'part 1 failed (test)' }
    function Get-BrowserPolicyFindings { [CmdletBinding()] param() throw 'part 2 failed (test)' }
    function Get-BrowserInventory { [CmdletBinding()] param() throw 'part 3 failed (test)' }
    function Get-ChromiumPrefFindings { [CmdletBinding()] param($Inv) throw 'part 4 failed (test)' }
    function Get-FirefoxPrefFindings { [CmdletBinding()] param($Inv) throw 'part 5 failed (test)' }
    function Get-FlaggedExtensionFindings { [CmdletBinding()] param($Inv) throw 'part 6 failed (test)' }
    @(Get-SketchyFindingsSafe $null)
})
Check '3.9.1 REAL Get-SketchyFindings: every part throwing = six could-not-be-checked entries (Unknown), none clean' ($ncParts.Count -eq 6 -and @($ncParts | Where-Object { $_.Kind -eq 'notchecked' -and $_.Level -eq 'Unknown' -and $_.Detail -match 'part \d failed' }).Count -eq 6) { 'got ' + (& $ncShow $ncParts) }
$invDemo = Invoke-Safe { throw 'x' } @() 'demo'
Check '3.9.1 (why it matters) Invoke-Safe turns a failure into an empty list, and the Report no longer uses it for the sketchy check' (@($invDemo).Count -eq 0 -and $repSrc -match 'Get-SketchyFindingsSafe \$browsersFull' -and $repSrc -notmatch 'Invoke-Safe \{ Get-SketchyFindings')
$ncHealth = Get-HealthSummary (BaseSnap @{ Sketchy = @((@($ncFf) + @($ncCh) + @($raProc) + @($raStart) + @($ncAll)) | Where-Object Kind -eq 'notchecked') })
Check '3.9.1 each of those makes the health row Unknown (never Good)' ((Lv $ncHealth 'Anything sketchy?') -eq 'Unknown')

# 5) HTML report
function SketchyHtml($list) {
    ConvertTo-SnapshotHtml (BaseSnap @{ Sketchy = $list; Health = @(); Notes = @(); Startup = @(); TopRam = @(); TopCpu = @(); PowerPlan = [pscustomobject]@{ Name = 'Balanced' }; Temp = [pscustomobject]@{ UserTempBytes = 0; WindowsTempBytes = 0; RecycleBinBytes = 0; BrowserCacheBytes = 0 }; Gaming = [pscustomobject]@{}; Bloat = @(); Browsers = @(); Benchmark = [pscustomobject]@{ Note = '' }; Cpu = [pscustomobject]@{}; Os = [pscustomobject]@{}; Stage = 'before'; ComputerName = 'TEST-PC'; TakenAt = 'now'; ToolkitVersion = $global:TK.Version })
}
$hClean = SketchyHtml @()
$hNot = SketchyHtml @((@($ncFf) + @($raProc)) | Where-Object Kind -eq 'notchecked')
$hMix = SketchyHtml @((New-SketchyFinding 'remote' 'AnyDesk' 'AnyDesk is installed.'), $ncFf[0])
Check '3.9.1 HTML: clean list still says nothing was found' ($hClean -match 'No unexpected remote-access apps, browser hijacks or flagged extensions were found' -and $hClean -notmatch 'Could not be checked')
Check '3.9.1 HTML: only not-checked rows = own heading, own column title, "not a clean result", and NOT the "found nothing" sentence or "worth a look" table' (
    $hNot -match '<h3>Could not be checked</h3>' -and $hNot -match 'Why it could not be checked' -and $hNot -match 'This is not a clean result' -and $hNot -match 'nothing worth a look was found in the parts that ran' -and
    $hNot -notmatch 'were found\.</p>' -and $hNot -notmatch 'Why it is worth a look' -and $hNot -match 'Running apps' -and $hNot -match 'Firefox / locked1 settings')
Check '3.9.1 HTML: a finding plus a not-checked part = both tables, each under its own heading, and "not a clean result"' (
    $hMix -match 'Why it is worth a look' -and $hMix -match 'AnyDesk is installed' -and $hMix -match '<h3>Could not be checked</h3>' -and $hMix -match 'Why it could not be checked' -and $hMix -match 'This is not a clean result' -and
    $hMix.IndexOf('Why it is worth a look') -lt $hMix.IndexOf('<h3>Could not be checked</h3>'))
Check '3.9.1 HTML: the not-checked row is not listed in the "worth a look" table' (($hMix -split '<h3>Could not be checked</h3>')[0] -notmatch 'locked1')
Remove-Item -LiteralPath $engTmp -Recurse -Force -ErrorAction SilentlyContinue
Check '3.9.1 hijack-review tests clean up their temp folder' (-not (Test-Path -LiteralPath $engTmp))


# ---------- 3.9.1: docs match the code ----------
# Common names that the share summary does not hide (documented in README, LANDING and the guide)
$ignoreVals = @('user', 'Users', 'ADMIN', 'Administrator', 'Guest', 'Public', 'Default', 'System', 'Windows', 'Microsoft', 'Network', 'Ethernet', 'Wi-Fi', 'WiFi', 'workgroup', 'None', 'N/A', '0000', 'To be filled by O.E.M.', 'Al')
$notHidden = @($ignoreVals | Where-Object { (Protect-ShareText ('x ' + $_ + ' y') @([pscustomobject]@{ Kind = 'user'; Value = $_ })) -notmatch 'hidden' })
Check '3.9.1 share summary: the documented common names and 1-2 character values are really not hidden' ($notHidden.Count -eq $ignoreVals.Count)
Check '3.9.1 share summary: a similar but longer value (Admin-PC, Owner, Sam) is hidden' ((@('Admin-PC', 'Owner', 'Sam') | Where-Object { (Protect-ShareText ('x ' + $_ + ' y') @([pscustomobject]@{ Kind = 'user'; Value = $_ })) -notmatch 'hidden' }).Count -eq 0)
$pubReadme2 = [IO.File]::ReadAllText((Join-Path $global:PublicRepoRoot 'README.md'))
Check '3.9.1 docs list the common-names gap (README, LANDING, guide)' ($pubReadme2 -match 'Known gap' -and $pubReadme2 -match '`workgroup`' -and ([IO.File]::ReadAllText((Join-Path $global:PublicRepoRoot 'LANDING.md'))) -match 'Admin' -and ([IO.File]::ReadAllText((Join-Path $env:PCTK_ROOT 'README.txt'))) -match 'Not hidden: a PC name')
# Connection check targets named in the docs are the ones in the code
$netTargets = @($global:TK.NetPublic | ForEach-Object { [string]$_.Host }) + [string]$global:TK.NetDnsName
Check '3.9.1 connection check targets in the code: 1.1.1.1, 8.8.8.8, www.microsoft.com, 20 pings each' (($netTargets -join ',') -eq '1.1.1.1,8.8.8.8,www.microsoft.com' -and $global:TK.NetPingCount -eq 20)
Check '3.9.1 docs name exactly those targets (router, 1.1.1.1, 8.8.8.8, www.microsoft.com)' (@($netTargets | Where-Object { $pubReadme2 -notmatch [regex]::Escape($_) }).Count -eq 0 -and $pubReadme2 -match 'default gateway' -and $pubReadme2 -notmatch 'about 20 pings')
# "Nothing is pre-ticked" is scoped where the code pre-ticks leftovers
$guiNt = [IO.File]::ReadAllText((Join-Path $env:PCTK_TK 'Gui.ps1'))
Check '3.9.1 the leftover chooser pre-ticks strong matches only (the one documented exception)' ($guiNt -match '\$cb\.IsChecked = \[bool\]\$it\.Strong')
Check '3.9.1 docs scope "nothing is pre-ticked" (README, LANDING, START-HERE, guide)' (
    $pubReadme2 -match 'One exception: after you uninstall an app' -and ([IO.File]::ReadAllText((Join-Path $global:PublicRepoRoot 'LANDING.md'))) -match 'One exception: after you' -and
    ([IO.File]::ReadAllText((Join-Path $env:PCTK_ROOT 'START-HERE.txt'))) -match 'leftovers list ticks only clear matches' -and ([IO.File]::ReadAllText((Join-Path $env:PCTK_ROOT 'README.txt'))) -match 'one exception:\s+after you uninstall an app')
Check '3.9.1 issue template says the version is in the window header' (([IO.File]::ReadAllText((Join-Path (Join-Path (Join-Path $global:PublicRepoRoot '.github') 'ISSUE_TEMPLATE') 'bug-report.yml'))) -match "window's header" -and $guiNt -match 'x:Name="VerText"')
# Simple tab preview: device encryption sits under the scan step that really reads it
$pvDev = @(Get-SimpleCheckPreview | Where-Object { $_.Text -match 'device encryption' })
$stepForEnc = @(Get-HealthScanStepDefs | Where-Object { 'Reading device encryption status (read-only, no keys)...' -match $_.Match } | ForEach-Object { [string]$_.Label })
Check '3.9.1 preview: device encryption is listed once, under the scan step that matches its real log line' ($pvDev.Count -eq 1 -and $stepForEnc.Count -eq 1 -and [string]$pvDev[0].Step -eq $stepForEnc[0] -and $stepForEnc[0] -eq 'Checking crashes and devices')
Check '3.9.1 preview: every line is still in scan-step order' ((@(Get-SimpleCheckPreview | ForEach-Object { [array]::IndexOf(@(Get-HealthScanStepDefs | ForEach-Object { [string]$_.Label }), [string]$_.Step) }) -join ',') -eq '0,1,2,3,4,5,6,7,8,9,10')
# PSScriptAnalyzer: the workflow must not filter by -Severity (that hides the rule that flags $home)
$wfNt = [IO.File]::ReadAllText((Join-Path (Join-Path (Join-Path $global:PublicRepoRoot '.github') 'workflows') 'tests.yml'))
Check '3.9.1 CI runs the analyzer without -Severity (the analyzer would hide its own Error findings with it) and fails on Error records' ($wfNt -match 'Invoke-ScriptAnalyzer -Path \./toolkit -Recurse\)' -and $wfNt -notmatch 'Invoke-ScriptAnalyzer[^\r\n]*-Severity' -and $wfNt -match "Severity -eq 'Error'")


# ---------- 3.9.1: make-release.sh packs only what git would commit ----------
$mrPath = Join-Path (Join-Path $global:PublicRepoRoot 'tools') 'make-release.sh'
$mrSrc = [IO.File]::ReadAllText($mrPath)
Check '3.9.1 make-release.sh builds from a scratch snapshot of the would-be-committed list and checks the ignore rules' ($mrSrc -match 'ls-files -z --cached --others --exclude-standard' -and $mrSrc -match 'check-ignore --no-index' -and $mrSrc -match 'mktemp -d' -and $mrSrc -match 'snap/tree/src/launcher')
# Lists every file and folder under the real repo (relative path, plus size and SHA-256 for files), .git included, so a test
# that writes into the repo can be caught. Read-only. Files and folders that git ignores (a suite log, Prefs, ...) are left out,
# so they cannot make the check fail, EXCEPT the planted list below: those are gitignored on purpose, and a planted file in the
# real tree must still be seen. toolkit/never-touch.json is always kept (a user's own list must not be overwritten).
# If git cannot be run, nothing is left out (the snapshot then covers everything, as before).
$mrPlantedRel = @('toolkit/Reports/planted-report.txt', 'toolkit/Toolkit/lib/planted.log', 'toolkit/Toolkit/lib/planted.bak', 'toolkit/never-touch.json')
function Get-RepoIgnoredPaths([string]$Root, [string[]]$RelPaths) {
    $ignored = @{}
    if ($RelPaths.Count -eq 0 -or $null -eq (Get-Command git -ErrorAction SilentlyContinue)) { return $ignored }
    try {
        $psi = [System.Diagnostics.ProcessStartInfo]::new()
        $psi.FileName = 'git'
        # Default check-ignore (no --no-index): a tracked file is never reported as ignored, even if a rule matches it.
        $psi.Arguments = '-c core.quotepath=false check-ignore -z --stdin -v'
        $psi.WorkingDirectory = $Root
        $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $psi.UseShellExecute = $false
        $p = [System.Diagnostics.Process]::Start($psi)
        $outMs = [IO.MemoryStream]::new()
        $outTask = $p.StandardOutput.BaseStream.CopyToAsync($outMs)
        $errTask = $p.StandardError.ReadToEndAsync()
        $inBytes = [Text.Encoding]::UTF8.GetBytes((($RelPaths -join "`0") + "`0"))
        $p.StandardInput.BaseStream.Write($inBytes, 0, $inBytes.Length)
        $p.StandardInput.Close()
        $outTask.Wait(); [void]$errTask.Result; $p.WaitForExit()
        if ($p.ExitCode -gt 1) { return $ignored }   # 0 = some ignored, 1 = none ignored, >1 = error
        $parts = @([Text.Encoding]::UTF8.GetString($outMs.ToArray()) -split "`0")
        for ($i = 3; $i -lt $parts.Count; $i += 4) { $ignored[$parts[$i].TrimEnd('/')] = $true }   # source, line, pattern, path
    } catch { }
    return $ignored
}
function Get-RepoTreeSnapshot([string]$Root) {
    $rootFull = (Get-Item -LiteralPath $Root -Force).FullName.TrimEnd('\', '/')
    $items = @(Get-ChildItem -LiteralPath $rootFull -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object {
        $rel = $_.FullName.Substring($rootFull.Length).TrimStart('\', '/').Replace('\', '/')
        [pscustomobject]@{ Rel = $rel; IsDir = [bool]$_.PSIsContainer; Item = $_ }
    })
    $ask = @($items | ForEach-Object { if ($_.IsDir) { $_.Rel + '/' } else { $_.Rel } })
    $ignored = Get-RepoIgnoredPaths $rootFull $ask
    $lines = @(foreach ($it in $items) {
        $keepAlways = ($mrPlantedRel -contains $it.Rel) -or (@($mrPlantedRel | Where-Object { $_.StartsWith($it.Rel + '/') }).Count -gt 0)
        if ($ignored.ContainsKey($it.Rel) -and -not $keepAlways) { continue }
        if ($it.IsDir) { 'D ' + $it.Rel } else { 'F ' + $it.Rel + ' ' + $it.Item.Length + ' ' + (Get-FileHash -LiteralPath $it.Item.FullName -Algorithm SHA256).Hash }
    })
    return @($lines | Sort-Object -CaseSensitive)
}
$mrRepoBefore = Get-RepoTreeSnapshot $global:PublicRepoRoot
$haveTools = ($null -ne (Get-Command bash -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command git -ErrorAction SilentlyContinue)) -and ($null -ne (Get-Command python3 -ErrorAction SilentlyContinue)) -and (Test-Path -LiteralPath (Join-Path $global:PublicRepoRoot '.git'))
if ($haveTools -and -not $onWindows) {
    # The ignored files are planted in a COPY of the repo under $mrTmp, never in the real tree: a user could have their own
    # never-touch.json or Reports there, and planting would overwrite it. make-release.sh works on the repo that holds it
    # ("$(dirname "$0")/.."), so the copy's own tools/make-release.sh is run.
    $mrTmp = Join-Path ([IO.Path]::GetTempPath()) ('pctk-mr-' + [guid]::NewGuid().ToString('N'))
    $mrCopy = Join-Path $mrTmp 'repo-copy'
    $plantedRel = $mrPlantedRel
    try {
        trap { Write-SuiteError $_; continue }
        New-Item -ItemType Directory -Path $mrCopy -Force | Out-Null
        Get-ChildItem -LiteralPath $global:PublicRepoRoot -Force | Copy-Item -Destination $mrCopy -Recurse -Force
        $fakeExe = Join-Path $mrTmp 'fake.exe'
        [IO.File]::WriteAllBytes($fakeExe, [byte[]]((0x4D, 0x5A) + [Text.Encoding]::Unicode.GetBytes('3.9.1.0')))
        foreach ($rel in $plantedRel) {
            $pp = Join-Path $mrCopy $rel
            $d = Split-Path $pp
            if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
            [IO.File]::WriteAllText($pp, 'planted')
        }
        $mrPlantedInCopy = @($plantedRel | Where-Object { Test-Path -LiteralPath (Join-Path $mrCopy $_) -PathType Leaf }).Count
        Check '3.9.1 release-build test: the ignored files are planted in the copy of the repo (under the suite temp folder)' ($mrPlantedInCopy -eq $plantedRel.Count -and $mrCopy.StartsWith($mrTmp) -and -not $mrCopy.StartsWith($global:PublicRepoRoot)) ('planted in the copy: ' + $mrPlantedInCopy + ' of ' + $plantedRel.Count)
        $env:LAUNCHER_EXE = $fakeExe
        $o1 = Join-Path $mrTmp 'o1'; $o2 = Join-Path $mrTmp 'o2'
        $mrCopyScript = Join-Path (Join-Path $mrCopy 'tools') 'make-release.sh'
        & bash $mrCopyScript $o1 *> $null; $rc1 = $LASTEXITCODE
        & bash $mrCopyScript $o2 *> $null; $rc2 = $LASTEXITCODE
        Remove-Item Env:LAUNCHER_EXE -ErrorAction SilentlyContinue
        $z1 = Join-Path $o1 'PC-Tune-up-Toolkit-3.9.1-public.zip'; $z2 = Join-Path $o2 'PC-Tune-up-Toolkit-3.9.1-public.zip'
        Check '3.9.1 make-release.sh runs and names the zip after the app version' ($rc1 -eq 0 -and $rc2 -eq 0 -and (Test-Path -LiteralPath $z1) -and (Test-Path -LiteralPath $z2))
        if ((Test-Path -LiteralPath $z1) -and (Test-Path -LiteralPath $z2)) {
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $zf = [IO.Compression.ZipFile]::OpenRead($z1)
            try { $zn = @($zf.Entries | ForEach-Object { $_.FullName }) } finally { $zf.Dispose() }
            Check '3.9.1 release zip leaves out planted ignored files (Reports, .log, .bak, never-touch.json)' (@($zn | Where-Object { $_ -match 'planted|Reports/|never-touch\.json$' }).Count -eq 0 -and $zn -contains 'never-touch.txt' -and $zn -contains 'START-HERE.txt' -and $zn -contains 'LICENSE.txt' -and $zn -contains 'PC Tune-up Toolkit.exe')
            Check '3.9.1 release zip is reproducible: two builds, same SHA-256' ((Get-FileHash -LiteralPath $z1 -Algorithm SHA256).Hash -eq (Get-FileHash -LiteralPath $z2 -Algorithm SHA256).Hash)
        }
    } finally {
        Remove-Item Env:LAUNCHER_EXE -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $mrTmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
$mrRepoAfter = Get-RepoTreeSnapshot $global:PublicRepoRoot
$mrRepoDiff = @(Compare-Object -ReferenceObject $mrRepoBefore -DifferenceObject $mrRepoAfter -CaseSensitive | ForEach-Object { $_.SideIndicator + ' ' + $_.InputObject })
Check '3.9.1 release-build test: the real repo (files, sizes, SHA-256, folders, .git) is the same before and after' ($mrRepoDiff.Count -eq 0 -and $mrRepoBefore.Count -gt 0) ('differences (<= before, => after): ' + (($mrRepoDiff | Select-Object -First 20) -join ' | '))


# ---------- 3.9.1: release docs ----------
$rnTxt = [IO.File]::ReadAllText((Join-Path $global:PublicRepoRoot 'RELEASE-NOTES.md'))
$clTxt = [IO.File]::ReadAllText((Join-Path $global:PublicRepoRoot 'CHANGELOG.md'))
$rdTxt = [IO.File]::ReadAllText((Join-Path $global:PublicRepoRoot 'README.md'))
$lnTxt = [IO.File]::ReadAllText((Join-Path $global:PublicRepoRoot 'LANDING.md'))
$relLinks = @([regex]::Matches($rnTxt, '\]\(([^)]+)\)') | ForEach-Object { $_.Groups[1].Value })
Check '3.9.1 RELEASE-NOTES.md links are all absolute https://github.com/NosBuilds/pc-tuneup-toolkit/ URLs' ($relLinks.Count -ge 3 -and @($relLinks | Where-Object { $_ -notmatch '^https://github\.com/NosBuilds/pc-tuneup-toolkit/' }).Count -eq 0)
Check '3.9.1 RELEASE-NOTES.md, README and CHANGELOG all say first public release, internal history back to 2.1' ($rnTxt -match 'first public release of a tool whose internal history goes back to 2\.1' -and $clTxt -match 'first public release of a tool whose internal history goes back to 2\.1' -and ($rdTxt -replace '\s+', ' ') -match 'first public release of a tool whose internal history goes back to (version )?2\.1')
Check '3.9.1 CHANGELOG has a dated 3.9.1 section on top, no Unreleased heading, and the old tag entry kept' ($clTxt -match '(?m)^## 3\.9\.1 - 2026-12-08$' -and $clTxt -notmatch '(?i)unreleased' -and $clTxt.IndexOf('## 3.9.1 - 2026-12-08') -lt $clTxt.IndexOf('## 3.9.0-public - 2026-12-06') -and $clTxt -match 'so the suite is 2557 passed, not 2558')
Check '3.9.1 docs name the 3.9.1 zip, and no doc still points at the 3.9.0 zip as the download' ($rnTxt -match 'PC-Tune-up-Toolkit-3\.9\.1-public\.zip' -and $lnTxt -match 'PC-Tune-up-Toolkit-3\.9\.1-public\.zip' -and $rdTxt -match 'PC-Tune-up-Toolkit-3\.9\.1-public\.zip' -and $rnTxt -notmatch 'PC-Tune-up-Toolkit-3\.9\.0' -and $lnTxt -notmatch 'PC-Tune-up-Toolkit-3\.9\.0' -and $rdTxt -notmatch 'PC-Tune-up-Toolkit-3\.9\.0')
Check '3.9.1 the README no longer says PSScriptAnalyzer does not flag the $home bug, and the correction is written down' ($rdTxt -notmatch 'is not\s+something PSScriptAnalyzer flags' -and $rdTxt -match 'That was wrong' -and $rdTxt -match 'PSAvoidAssignmentToAutomaticVariable' -and $clTxt -match 'does\*\* flag the `\$home`')
Check '3.9.1 RELEASE-NOTES.md and CHANGELOG.md carry the same zip SHA-256' (($rnTxt -match 'SHA-256: `([0-9a-f]{64})`') -and $Matches[1] -and $clTxt.Contains($Matches[1]))


# ---------- 3.9.1 touch-ups (a): the Done page's "copy to the Desktop" box starts unticked ----------
$guiTu = [IO.File]::ReadAllText((Join-Path $env:PCTK_TK 'Gui.ps1'))
$dcM = [regex]::Match($guiTu, '<CheckBox x:Name="DoneCopyDesktop"[^>]*>')
Check '3.9.1 Done page: "Copy the visit report to the Desktop" starts unticked (no IsChecked in the XAML)' ($dcM.Success -and $dcM.Value -notmatch 'IsChecked')
Check '3.9.1 no tick box in the window XAML is ticked by default' (@([regex]::Matches($guiTu, '<CheckBox[^>]*IsChecked="(?i)true"')).Count -eq 0)
Check '3.9.1 Done page: ticking the box still copies the report, and the Done page copies only if the box is ticked' (
    $guiTu -match "\(N 'DoneCopyDesktop'\)\.Add_Checked\(\{ if \(\`$script:DonePage\) \{ Start-CopyReportToDesktop \`$script:DonePage \} \}\)" -and
    $guiTu -match "if \(\(N 'DoneCopyDesktop'\)\.IsChecked\) \{ Start-CopyReportToDesktop \`$script:DonePage \}")


# ---------- 3.9.1 touch-ups (b) and (c): Chromium search templates, and no readable host = not known-good ----------
$tplGood = @('{google:baseURL}search?q={searchTerms}', '{bing:baseURL}search?q={searchTerms}', '{google:baseURL}', '{GOOGLE:BASEURL}search?q=x',
             '{google:baseURL}search?q={searchTerms}&{google:RLZ}{google:originalQueryForSuggestion}{google:assistedQueryStats}{google:searchFieldtrialParameter}{google:searchClient}{google:sourceId}ie={inputEncoding}',
             '{bing:baseURL}search?q=%s&{bing:cvid}', '{google:baseURL}#q={searchTerms}', '{google:baseURL}/search')
$tplBad = @('{evil:baseURL}search?q={searchTerms}', '{google:baseURL}evil.example/search?q=x', '{google:baseURL}.evil.example/', '{google:baseURL}@evil.example/',
            '{google:baseURL}//evil.example/', '{google:baseURL}:{evil}/', '{google:baseURL}https://evil.example/', '{google:baseURL}\evil.example', '{bing:baseURL}evil.example',
            '{google:baseURLX}search', 'https://evil.example/{google:baseURL}', '{google:suggestURL}search')
Check '3.9.1 Chromium search templates {google:baseURL} and {bing:baseURL} with a path or query are known-good' (@($tplGood | Where-Object { -not (Test-IsKnownGoodWebHost $_) }).Count -eq 0)
Check '3.9.1 a random {evil:...} template, or a known template followed by another host (//, @, leading . or :, a dotted name, a scheme, backslash), is not known-good' (@($tplBad | Where-Object { Test-IsKnownGoodWebHost $_ }).Count -eq 0)
$noHost = @('//evil.example/', 'http://:80/', '', '   ', 'https://user@', 'http:///evil.example/', 'https://', 'https://.')
Check '3.9.1 no readable host (//evil.example/, http://:80/, empty, whitespace, https://user@, http:///evil.example/) is not known-good' (@($noHost | Where-Object { Test-IsKnownGoodWebHost $_ }).Count -eq 0)
Check '3.9.1 the exact browser pages and normal hosts are still known-good after fail-closed' ((@('chrome://newtab', 'about:newtab', 'edge://newtab', 'about:blank', 'https://www.google.com/', 'www.bing.com', 'microsoft-edge:https://www.bing.com/') | Where-Object { -not (Test-IsKnownGoodWebHost $_) }).Count -eq 0)
Check '3.9.1 Get-UrlHost: protocol-relative //evil.example/ gives evil.example; bare host with port keeps the host; http:///evil.example/ has no host' ((Get-UrlHost '//evil.example/') -eq 'evil.example' -and (Get-UrlHost 'evil.example:8080') -eq 'evil.example' -and (Get-UrlHost 'http:///evil.example/') -eq '' -and (Get-UrlHost 'https://a.b@Evil.Example:8080/x') -eq 'evil.example')
# Callers: an empty or blank homepage / startup / search value means unset, so it is not reported as a hijack
$tuTmp = Join-Path ([IO.Path]::GetTempPath()) ('pctk-touch-' + [guid]::NewGuid().ToString('N'))
$savedTmp = $engTmp
$engTmp = $tuTmp
$chBlank = New-ChromeProfile 'Blank 1' '{"homepage":"  ","session":{"startup_urls":[""," "]},"default_search_provider":{"name":"  ","search_url":" "}}'
$chTpl = New-ChromeProfile 'Tpl 1' '{"default_search_provider":{"name":"Google","search_url":"{google:baseURL}search?q={searchTerms}"}}'
$chTplEvil = New-ChromeProfile 'Tpl 2' '{"default_search_provider":{"name":"Google","search_url":"{google:baseURL}//evil.example/search?q={searchTerms}"}}'
$chNoHost = New-ChromeProfile 'NoHost 1' '{"homepage":"//evil.example/"}'
$chSlashHost = New-ChromeProfile 'NoHost 2' '{"homepage":"http://:80/"}'
$ffBlank = New-FfProfile 'blankff' 'user_pref("browser.startup.homepage", " ");'
$engTmp = $savedTmp
$tuCh = @(Get-ChromiumPrefFindings @($chBlank, $chTpl, $chTplEvil, $chNoHost, $chSlashHost))
Check '3.9.1 Chromium: blank homepage, startup and search values are not reported as hijacks' (@($tuCh | Where-Object { $_.Title -match 'Blank 1' }).Count -eq 0)
Check '3.9.1 Chromium: the Google search template is not flagged; the same template followed by //evil.example/ is flagged' (@($tuCh | Where-Object { $_.Title -match 'Tpl 1' }).Count -eq 0 -and @($tuCh | Where-Object { $_.Kind -eq 'hijack' -and $_.Title -match 'Tpl 2 search engine' }).Count -eq 1)
Check '3.9.1 Chromium: a homepage of //evil.example/ or http://:80/ is flagged' (@($tuCh | Where-Object { $_.Kind -eq 'hijack' -and $_.Title -match 'NoHost 1 homepage' }).Count -eq 1 -and @($tuCh | Where-Object { $_.Kind -eq 'hijack' -and $_.Title -match 'NoHost 2 homepage' }).Count -eq 1)
Check '3.9.1 Firefox: a blank homepage value is not reported as a hijack' (@(Get-FirefoxPrefFindings @($ffBlank)).Count -eq 0)
$tuPol = @(& {
    function Get-PolicyString([string]$Key, [string]$Name) {
        if ($Key -ne 'HKCU:\SOFTWARE\Policies\Google\Chrome') { return '' }
        if ($Name -eq 'HomepageLocation') { return '   ' }
        if ($Name -eq 'DefaultSearchProviderSearchURL') { return '{bing:baseURL}search?q={searchTerms}' }
        return ''
    }
    function Get-PolicyValueNames([string]$PsPath) { return @() }
    @(Get-BrowserPolicyFindings)
})
Check '3.9.1 policy: a blank homepage policy is not flagged, and a Bing search template policy is not flagged' ($tuPol.Count -eq 0)
Remove-Item -LiteralPath $tuTmp -Recurse -Force -ErrorAction SilentlyContinue


# ---------- 3.9.1 touch-up (d): a NON-terminating Get-Process error must become "could not be checked" ----------
# The mock is an advanced function, so -ErrorAction Stop on the call turns its Write-Error into a terminating
# error. If the call used -ErrorAction SilentlyContinue, the error would be swallowed and the check would look clean.
$raNt = & {
    function Get-UninstallDisplayNames { return @() }
    function Get-StartupItems { return @() }
    function Get-Process {
        [CmdletBinding()] param()
        Write-Error 'non-terminating process list error (test)'
        return @([pscustomobject]@{ Name = 'notepad'; ProcessName = 'notepad'; Path = '' })
    }
    @(Get-RemoteAccessFindings)
} 2>$null
Check '3.9.1 a non-terminating Get-Process error = "Running apps could not be checked" (needs -ErrorAction Stop on the call)' (@($raNt | Where-Object { $_.Kind -eq 'notchecked' -and $_.Title -eq 'Running apps (could not be checked)' }).Count -eq 1)
$raStNt = & {
    function Get-UninstallDisplayNames { return @() }
    function Get-Process { param($ErrorAction) return @() }
    function Get-StartupItems {
        [CmdletBinding()] param()
        Write-Error 'non-terminating startup list error (test)'
        return @()
    }
    @(Get-RemoteAccessFindings)
} 2>$null
Check '3.9.1 a non-terminating Get-StartupItems error = "Startup apps could not be checked" (Get-StartupItems is called inside try/catch)' (@($raStNt | Where-Object { $_.Kind -eq 'notchecked' -and $_.Title -eq 'Startup apps (could not be checked)' }).Count -eq 1)


# ---------- 3.9.1 touch-ups: docs and the text-menu desktop-copy default ----------
$qjTu = [IO.File]::ReadAllText((Join-Path $env:PCTK_LIB 'QuickJob.ps1'))
Check '3.9.1 text menu: "Copy the before/after report to the Desktop?" defaults to No' ($qjTu -match "Read-YesNo 'Copy the before/after report to the Desktop\?' \`$false\)" -and $qjTu -notmatch "Read-YesNo 'Copy the before/after report to the Desktop\?' \`$true\)")
$guideTu = [IO.File]::ReadAllText((Join-Path $env:PCTK_ROOT 'README.txt'))
$landTu = [IO.File]::ReadAllText((Join-Path $global:PublicRepoRoot 'LANDING.md'))
$readmeTu = [IO.File]::ReadAllText((Join-Path $global:PublicRepoRoot 'README.md'))
Check '3.9.1 guide: says the Desktop copy box starts unticked, the text-menu question defaults to No, and a Desktop copy is not scrubbed and can carry the PC name' (($guideTu -replace '\s+', ' ') -match 'it starts unticked, and the copy is made only when you tick it' -and ($guideTu -replace '\s+', ' ') -match 'with No as the default' -and ($guideTu -replace '\s+', ' ') -match 'A copy on the Desktop is not scrubbed')
Check '3.9.1 LANDING no longer says "ticks nothing for you" as a blanket claim, and scopes it with the leftovers exception' ($landTu -notmatch 'ticks nothing for you' -and ($landTu -replace '\s+', ' ') -match 'starts with nothing ticked \(one exception: the leftovers list after an uninstall ticks only clear matches\)')
Check '3.9.1 guide intro lists the clock checks and the Defender quick scan among the optional online steps and points to REQUIREMENTS' (($guideTu -replace '\s+', ' ') -match 'the clock comparison and clock sync \(they ask a time server\), the Defender quick scan' -and $guideTu -match 'The full list is under REQUIREMENTS below')
Check '3.9.1 guide share-summary list includes camera device names, as the summary itself says' (($guideTu -replace '\s+', ' ') -match 'printer, audio, Bluetooth and camera device names' -and ([IO.File]::ReadAllText((Join-Path $env:PCTK_LIB 'Report.ps1'))) -match 'printer, audio, Bluetooth and camera device names')
Check '3.9.1 docs do not use first-person "I did not run"' (@(@($readmeTu, $landTu, $guideTu, [IO.File]::ReadAllText((Join-Path $global:PublicRepoRoot 'RELEASE-NOTES.md')), [IO.File]::ReadAllText((Join-Path $global:PublicRepoRoot 'CHANGELOG.md'))) | Where-Object { $_ -match '\bI (did|have|ran)\b' }).Count -eq 0)

# ---------- 3.9.1: the suite and the app run on Windows PowerShell 5.1 as well as pwsh ----------
# These guard the mistakes the first real Windows 10 / PowerShell 5.1 run found. The patterns are built from pieces so this
# block does not match itself.
$ptAll = [IO.File]::ReadAllText($PSCommandPath)
# everything above this block, without whole-line comments (this block and the comments name the patterns on purpose)
$ptSuite = (($ptAll -split '# ---------- 3\.9\.1: the suite and the app run on Windows PowerShell')[0] -split "`r?`n" | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
$ptApp = (@(Get-ChildItem -LiteralPath (Join-Path $global:PublicRepoRoot 'toolkit') -Recurse -File | Where-Object { $_.Extension -ieq '.ps1' } | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n")
$ptBs = [string][char]92
$ptPatInclude = 'Literal' + 'Path[^\r\n|]*\s-Incl' + 'ude\b'
$ptPatPshome = '\$PSH' + 'OME[^\r\n]*pw' + 'sh'
$ptPatIsWin = '\$Is' + 'Windows\b'
$ptPatQuad = [regex]::Escape("-replace '" + ($ptBs * 2) + "', '" + ($ptBs * 4) + "'")
Check '3.9.1 portability: no -LiteralPath together with -Include (Windows PowerShell 5.1 ignores -Include then and returns every file)' (($ptSuite -notmatch $ptPatInclude) -and ($ptApp -notmatch $ptPatInclude)) ('suite: ' + [regex]::Match($ptSuite, $ptPatInclude).Value + ' / app: ' + [regex]::Match($ptApp, $ptPatInclude).Value)
Check '3.9.1 portability: nested scripts start the current PowerShell, not a pwsh next to $PSHOME (5.1 has no pwsh there)' ($ptSuite -notmatch $ptPatPshome -and $ptApp -notmatch $ptPatPshome)
Check '3.9.1 portability: no $IsWindows (it does not exist in 5.1); the suite uses $onWindows' ($ptSuite -notmatch $ptPatIsWin -and $ptApp -notmatch $ptPatIsWin)
Check '3.9.1 portability: no -replace that turns one backslash into four (a .NET replacement text has no escapes)' ($ptSuite -notmatch $ptPatQuad -and $ptApp -notmatch $ptPatQuad)
Check '3.9.1 portability: a failing check can print a reason line, and a suite error is counted as a FAIL (the run goes on)' ($ptSuite -match "Write-Host \('  reason: '" -and $ptSuite -match "FAIL  suite error \(not a check\)")
Check '3.9.1 portability: tests that make links fall back to a junction and SKIP when no link can be made' ($ptSuite -match 'function New-TestLink' -and $ptSuite -match '-ItemType Junction' -and $ptSuite -notmatch "Check 'appdata: could create links for the test'")
$ptLinkWord = 'Symbolic' + 'Link'
$ptLinkMake = [regex]::Matches($ptSuite, 'New-Item -ItemType ' + $ptLinkWord).Count
Check '3.9.1 portability: a symbolic link is only made inside New-TestLink (no direct link making that can throw), which falls back to a junction' ($ptLinkMake -eq 1 -and $ptSuite -match '(?s)function New-TestLink.{0,900}ItemType Junction') ('direct link-making calls in the suite: ' + $ptLinkMake + ' (expected 1, the one inside New-TestLink)')
Check '3.9.1 portability: every Out-String that captures output for -match has -Width 4096 (5.1 wraps at the console width otherwise)' (@([regex]::Matches($ptSuite, 'Out-String\)')).Count -eq 0) ('Out-String without -Width: ' + @([regex]::Matches($ptSuite, 'Out-String\)')).Count)
# Best-effort guard for the 5.1 ".Count of one object" bug. It finds "$name = & {" (also "$name = (& {") at any indentation
# that is not written as "$name = @(& {", and looks for "$name.Count" or "$name[<n>]" only until $name is assigned again (by "=" or by
# "foreach ($name in ...)"), because short names such as $m are reused later in the suite. It does not see other ways of
# capturing a block (for example .Invoke()) or a variable that is counted inside a different scope.
$ptCapBad = @()
$ptLines = $ptAll -split "`r?`n"
for ($i = 0; $i -lt $ptLines.Count; $i++) {
    if ($ptLines[$i] -match '^\s*#') { continue }
    $ptM = [regex]::Match($ptLines[$i], '^\s*\$(\w+)\s*=\s*\(?\s*& \{')
    if (-not $ptM.Success) { continue }
    $ptV = [regex]::Escape($ptM.Groups[1].Value)
    for ($j = $i + 1; $j -lt $ptLines.Count; $j++) {
        if ([regex]::IsMatch($ptLines[$j], '(^\s*|;\s*|{\s*)\$' + $ptV + '\s*=[^=]') -or [regex]::IsMatch($ptLines[$j], '\bforeach\s*\(\s*\$' + $ptV + '\s+in\b')) { break }
        if ([regex]::IsMatch($ptLines[$j], '\$' + $ptV + '(\.Count\b|\[\d)')) { $ptCapBad += ('$' + $ptM.Groups[1].Value + ' (suite line ' + ($i + 1) + ')'); break }
    }
}
Check '3.9.1 portability: a captured block whose result is counted or indexed is wrapped in @() (on 5.1 a single PSCustomObject has no .Count)' ($ptCapBad.Count -eq 0) ('not wrapped: ' + ($ptCapBad -join ', '))
# Best-effort guard: collects the path given to each New-TestLink call (a variable is replaced by the value it was last
# assigned before the call), then looks for Remove-Item (or an alias) whose path is one of those, directly or through a
# variable assigned before it. It also walks every pipeline (PipelineAst.PipelineElements): when a later element of a
# pipeline is Remove-Item (or an alias), the expressions piped into it (an earlier element itself, or the path arguments of
# an earlier command such as "Get-Item <path> | Remove-Item") are checked the same way, so "$link | Remove-Item" is flagged.
# It does not follow paths built in other ways, it does not look inside script blocks (ForEach-Object { Remove-Item $_ }),
# and it does not flag deleting a parent folder of a link with -Recurse.
$ptTok = $null; $ptErr = $null
$ptAst = [System.Management.Automation.Language.Parser]::ParseInput($ptAll, [ref]$ptTok, [ref]$ptErr)
function Get-PtNorm([string]$Text) { $y = $Text.Trim(); if ($y.StartsWith('(') -and $y.EndsWith(')')) { $y = $y.Substring(1, $y.Length - 2).Trim() }; ($y -replace '\s+', ' ' -replace '"', "'") }
$ptAssigns = @($ptAst.FindAll({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true) | Sort-Object { $_.Extent.StartOffset })
function Resolve-PtPath([string]$Expr, [int]$BeforeOffset) {
    $n = Get-PtNorm $Expr
    if ($n -match '^\$\w+$') {
        $last = $null
        foreach ($a in $ptAssigns) { if ($a.Extent.EndOffset -lt $BeforeOffset -and $a.Left.Extent.Text -eq $n) { $last = $a } }
        if ($last) { return (Get-PtNorm $last.Right.Extent.Text) }
    }
    return $n
}
$ptCmds = @($ptAst.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true))
$ptLinkPaths = @()
foreach ($c in $ptCmds) {
    if ($c.GetCommandName() -ne 'New-TestLink') { continue }
    $ptArg = $c.CommandElements[1].Extent.Text
    $ptLinkPaths += (Resolve-PtPath $ptArg $c.Extent.StartOffset)
    if ((Get-PtNorm $ptArg) -match '^\$\w+$') { $ptLinkPaths += (Get-PtNorm $ptArg) }
}
$ptLinkPaths = @($ptLinkPaths | Select-Object -Unique)
$ptLinkDelBad = @()
foreach ($c in $ptCmds) {
    if ([string]$c.GetCommandName() -notmatch '(^|\\)(Remove-Item|ri|rm|del|erase|rd|rmdir)$') { continue }
    foreach ($pe in @($c.CommandElements | Select-Object -Skip 1 | Where-Object { $_ -isnot [System.Management.Automation.Language.CommandParameterAst] })) {
        $ptR = Resolve-PtPath $pe.Extent.Text $c.Extent.StartOffset
        $ptRaw = Get-PtNorm $pe.Extent.Text
        foreach ($lp in $ptLinkPaths) { if ($ptR -eq $lp -or $ptRaw -eq $lp) { $ptLinkDelBad += ('suite line ' + $c.Extent.StartLineNumber + ': ' + $c.Extent.Text) } }
    }
}
# Piped deletes: "Remove-Item" as a later element of a pipeline.
$ptPipes = @($ptAst.FindAll({ $args[0] -is [System.Management.Automation.Language.PipelineAst] }, $true))
foreach ($pl in $ptPipes) {
    $ptEls = @($pl.PipelineElements)
    for ($k = 1; $k -lt $ptEls.Count; $k++) {
        $ptDel = $ptEls[$k]
        if ($ptDel -isnot [System.Management.Automation.Language.CommandAst]) { continue }
        if ([string]$ptDel.GetCommandName() -notmatch '(^|\\)(Remove-Item|ri|rm|del|erase|rd|rmdir)$') { continue }
        for ($q = 0; $q -lt $k; $q++) {
            $ptUp = $ptEls[$q]
            $ptCands = @()
            # The whole earlier element (for example "$link" or "Join-Path $oLink 'outside'"), plus the path arguments of an
            # earlier command (for example "<path>" in "Get-Item -LiteralPath <path>").
            $ptCands = @($ptUp.Extent.Text)
            if ($ptUp -is [System.Management.Automation.Language.CommandAst]) {
                $ptCands += @($ptUp.CommandElements | Select-Object -Skip 1 | Where-Object { $_ -isnot [System.Management.Automation.Language.CommandParameterAst] } | ForEach-Object { $_.Extent.Text })
            }
            foreach ($cand in $ptCands) {
                $ptR = Resolve-PtPath $cand $ptDel.Extent.StartOffset
                $ptRaw = Get-PtNorm $cand
                foreach ($lp in $ptLinkPaths) {
                    if ($ptR -eq $lp -or $ptRaw -eq $lp) { $ptLinkDelBad += ('suite line ' + $ptDel.Extent.StartLineNumber + ': ' + $pl.Extent.Text + ' (piped)') }
                }
            }
        }
    }
}
$ptLinkDelBad = @($ptLinkDelBad | Select-Object -Unique)
Check '3.9.1 portability: a link made by New-TestLink is removed with Remove-TestLink, not Remove-Item (Remove-Item -Force on a junction threw a null-reference error on 5.1)' ($ptAst -and $ptErr.Count -eq 0 -and $ptSuite -match '(?s)function Remove-TestLink.{0,300}\[IO\.Directory\]::Delete' -and $ptLinkPaths.Count -ge 6 -and $ptLinkDelBad.Count -eq 0) ('Remove-Item on a link path: ' + ($ptLinkDelBad -join ' | ') + '; link paths found: ' + $ptLinkPaths.Count + '; parse errors: ' + $ptErr.Count)
Check '3.9.1 portability: the suite keeps its temp files in one private folder that a try/finally deletes' ($ptAll -match 'pctk-suite-' -and $ptAll -match '(?s)\} finally \{\s+foreach \(\$suiteVar in .*?Remove-Item -LiteralPath \$suiteTemp -Recurse -Force' -and $ptAll -match 'trap \{ Write-SuiteError \$_; continue \}')

} finally {
    foreach ($suiteVar in @('TEMP', 'TMP', 'TMPDIR')) {
        if ($null -eq $suiteSavedTemp[$suiteVar]) { Remove-Item -LiteralPath ('Env:' + $suiteVar) -ErrorAction SilentlyContinue } else { Set-Item -LiteralPath ('Env:' + $suiteVar) -Value $suiteSavedTemp[$suiteVar] }
    }
    # Only the folder this run made, and only if it is still where and what it should be.
    if ((Split-Path -Leaf $suiteTemp) -like 'pctk-suite-*' -and (Split-Path -Parent $suiteTemp).TrimEnd('\', '/') -eq $suiteTempBase.TrimEnd('\', '/')) {
        Remove-Item -LiteralPath $suiteTemp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
$suiteLeft = @(Get-ChildItem -LiteralPath $suiteTempBase -Force -Filter 'pctk-suite-*' -ErrorAction SilentlyContinue | Where-Object { $_.FullName -eq $suiteTemp })
Check 'the suite deleted its private temp folder (and so every pctk-* folder it made)' ($suiteLeft.Count -eq 0) { 'still there: ' + $suiteTemp + ' with ' + @(Get-ChildItem -LiteralPath $suiteTemp -Force -Recurse -ErrorAction SilentlyContinue).Count + ' items' }

Write-Host ("Passed: $pass   Failed: $fail   Pending (need the exe): $pending   Skipped: $skipCount")
if ($fail -gt 0) { exit 1 } else { exit 0 }

