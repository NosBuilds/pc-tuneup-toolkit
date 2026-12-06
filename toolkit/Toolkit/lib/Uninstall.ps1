# =====================================================================
#  Uninstall.ps1 - App Uninstaller (added in 1.5.0)
#  Lists installed apps (desktop apps from the Windows uninstall list, and
#  Store apps), runs each chosen app's OWN uninstaller one at a time, and
#  then offers to delete leftovers that clearly belong to that app.
#  Nothing is ticked by default. Protected apps can't be ticked.
#  An uninstall can't be undone. Registry leftovers are exported to a .reg
#  file in the job folder first, so Undo can put them back. Deleted leftover
#  folders can't be restored.
# =====================================================================

# Seconds to wait for one app's uninstaller before moving on (it is never killed).
$global:TK.UninstallTimeoutSec = 600
# After the uninstaller closes, seconds to wait for the app to disappear from
# the list (some uninstallers hand over to a second copy of themselves).
$global:TK.UninstallSettleSec = 120

# ---------------------------------------------------------------------
#  Protected apps: can't be ticked. Edit this table to add more.
#  Name      = regex on the app name (Store apps: also the package name)
#  Publisher = regex on the publisher (optional; both must match if both set)
#  Path      = regex on the install folder or uninstall command (optional;
#              a hit here protects the app on its own)
#  This table protects an app on any PC. 3.8.0: this PC's own never-touch
#  lines (never-touch.txt / .json next to the app, both "startup:" and path
#  lines) also protect an app, in one place for startup and uninstall (see
#  Get-NeverTouchAppProtection). The built-in startup keep list is NOT used
#  here, so apps like Discord can be uninstalled on a customer PC.
# ---------------------------------------------------------------------
$global:TK.UninstallProtected = @(
    @{ Category = 'Game launcher';          Name = '^(Steam|Epic Games Launcher|Epic Online Services|Riot Client|Riot Vanguard|Battle\.net|EA app|EA Desktop|Origin|Ubisoft Connect|Uplay|GOG GALAXY|Rockstar Games Launcher|Rockstar Games Social Club|Rockstar Games SDK|Xbox|Gaming Services|Battlestate Games Launcher|Minecraft Launcher)( v?[\d.]+)?( \(x64\)| \(x86\))?$|^Microsoft\.4297127D64EC6|Microsoft\.(GamingApp|GamingServices|XboxApp|XboxIdentityProvider|XboxGamingOverlay|XboxGameOverlay|XboxSpeechToTextOverlay|Xbox\.TCUI)'; Reason = 'Game launcher. Uninstall games from inside the launcher instead.' }
    @{ Category = 'Game launcher';          Name = '^Xbox\b'; Publisher = 'Microsoft'; Reason = 'Part of the Xbox app and Game Pass. Uninstall games from inside the launcher instead.' }
    @{ Category = 'Riot game (League / TFT)'; Name = '^(League of Legends|Teamfight Tactics)\b|^(league_of_legends|teamfighttactics)$'; Path = '--uninstall-product=(league_of_legends|teamfighttactics)\b'; Reason = 'League of Legends and Teamfight Tactics share files. Uninstall them from the Riot Client instead.' }
    @{ Category = 'Anti-cheat';             Name = 'EasyAntiCheat|Easy Anti-Cheat|BattlEye|FACEIT|Denuvo Anti-Cheat|Vanguard'; Reason = 'Anti-cheat used by games. Games stop working without it.' }
    @{ Category = 'Microsoft Edge WebView2'; Name = 'Edge WebView2'; Reason = 'Many apps need the WebView2 Runtime to show their window.' }
    @{ Category = 'Microsoft Edge';         Name = '^Microsoft Edge( Update| Beta| Dev| Canary)?$|^Microsoft\.MicrosoftEdge'; Reason = 'Part of Windows. Windows and some apps need Edge.' }
    @{ Category = 'Driver or hardware software'; Publisher = 'NVIDIA|Advanced Micro Devices|^AMD\b|^Intel\b|Intel Corporation|Realtek'; Reason = 'Driver or hardware software from the graphics, chipset or audio maker.' }
    @{ Category = 'Driver or hardware software'; Name = 'Driver Package|\bchipset\b|^NVIDIA |^AMD (Chipset|Software|Radeon)|^Intel\(R\)|^Realtek |Radeon Software|RealtekSemiconductorCorp|NVIDIACorp|AdvancedMicroDevicesInc|AppUp\.Intel|DolbyLaboratories|\b(V?HID|Audio|Controller|Camera|Printer|Scanner|Ethernet|LAN|Wi-?Fi|Wireless|Bluetooth|USB|Touchpad|Mouse|Keyboard|Headset) Drivers?\b'; Reason = 'Driver or hardware software (graphics, chipset or audio).' }
    @{ Category = 'Visual C++ runtime';     Name = 'Visual C\+\+.*(Redistributable|Runtime)|Microsoft\.VCLibs'; Reason = 'Shared runtime. Many apps and games need it.' }
    @{ Category = '.NET runtime';           Name = '\.NET (Runtime|Desktop Runtime|Framework|Core|Host|SDK)|ASP\.NET Core|Windows Desktop Runtime|Microsoft\.NET\.|^Microsoft \.NET'; Reason = 'Shared runtime. Many apps need it.' }
    @{ Category = 'Java runtime';           Name = '^Java(\(TM\))? (SE\b|\d)|^Java Auto Updater|OpenJDK|Eclipse Temurin|Amazon Corretto|Zulu JDK|Azul Zulu'; Reason = 'Shared runtime. Games, game servers and other programs need it.' }
    @{ Category = 'DirectX';                Name = 'DirectX|XNA Framework'; Reason = 'Shared graphics runtime used by games.' }
    @{ Category = 'Windows component';      Name = '^(Microsoft Update Health Tools|Update for Windows|Windows Subsystem for|Windows PC Health Check|Microsoft Windows Desktop Runtime|Windows Software Development Kit|Windows SDK|Microsoft GameInput|Microsoft Visual Studio Installer)\b|^Microsoft\.(Windows\.|UI\.Xaml|Services\.Store|SecHealthUI|AAD\.|AccountsControl|LockApp|Win32WebViewHost|DesktopAppInstaller|Winget\.)|^MicrosoftWindows\.|WindowsAppRuntime|WinAppRuntime'; Reason = 'Part of Windows.' }
    @{ Category = 'Windows component';      Name = '^Microsoft\.(WindowsCalculator|Windows\.Photos|WindowsTerminal|WindowsNotepad|Paint|MSPaint|ScreenSketch|WindowsCamera|SecHealthUI|WindowsSecurity|Edge\.GameAssist|StartExperiencesApp|ApplicationCompatibilityEnhancements|AV1VideoExtension|HEIFImageExtension|HEVCVideoExtension|VP9VideoExtensions|WebMediaExtensions|WebpImageExtension|RawImageExtension|MPEG2VideoExtension)$'; Reason = 'Built-in Windows app or media codec. The toolkit never removes it.' }
    @{ Category = 'Minecraft';              Name = '\bMinecraft|Mojang|^Microsoft\.(MinecraftUWP|MinecraftJavaEdition|MinecraftEducationEdition|4297127D64EC6)'; Path = '[\\/]\.minecraft([\\/]|$)|Mojang'; Reason = 'Minecraft and its worlds are kept. Worlds and saves would be lost.' }
    @{ Category = 'Minecraft';              Publisher = 'Mojang'; Reason = 'Minecraft and its worlds are kept. Worlds and saves would be lost.' }
    @{ Category = 'Python';                 Name = '^Python\b|^Python Launcher|^PythonSoftwareFoundation\.|^Microsoft\.Python'; Reason = 'Other programs depend on this (e.g. scripts/bots).' }
    @{ Category = 'Python';                 Publisher = '^Python Software Foundation'; Reason = 'Other programs depend on this (e.g. scripts/bots).' }
    @{ Category = 'Microsoft Store';        Name = '^Microsoft Store$|^Microsoft\.(WindowsStore|StorePurchaseApp)'; Reason = 'Needed to install and update Store apps.' }
    @{ Category = 'This toolkit';           Name = 'PC Tune-up Toolkit|NosBuilds'; Reason = 'This toolkit itself.' }
)

# ---------------------------------------------------------------------
#  Caution notes: apps that CAN be uninstalled, but the user should know
#  what changes. Shown in the list and the confirm box; never blocks.
#  Edit this table to add more. Name / Publisher work like the table above.
# ---------------------------------------------------------------------
$global:TK.PeripheralCautionNote = 'Controls your mouse/keyboard/headset lighting and macros. They may reset if removed.'
$global:TK.UninstallCaution = @(
    @{ Name = '\biCUE ?\d*\b|Corsair Utility Engine|^Logitech G HUB|^G HUB$|Logitech Gaming Software|^Razer Synapse|^Razer Central|^SteelSeries GG|^SteelSeries Engine|^SCUF (App|Hub|Gaming)|HyperX NGENUITY|ROCCAT Swarm|Glorious Core|Wootility'; Note = $global:TK.PeripheralCautionNote }
)

# The caution note for an app, or ''. Protected apps get no note (they can't be ticked).
function Get-AppCaution($App) {
    if ($App.Protected) { return '' }
    if ([string]$App.Source -eq $global:TK.OrphanSource) { return ([string]$App.OrphanReason + '. Deletes the folder directly; reinstall from ' + [string]$App.OrphanLauncher + ' if you want it back.') }
    $name = [string]$App.Name; $pkg = [string]$App.PackageName; $pub = [string]$App.Publisher
    foreach ($row in @($global:TK.UninstallCaution)) {
        $nameHit = $true; $pubHit = $true
        if ($row.Name) { $nameHit = ($name -match $row.Name) -or ($pkg -and $pkg -match $row.Name) }
        if ($row.Publisher) { $pubHit = ($pub -match $row.Publisher) }
        if (($row.Name -or $row.Publisher) -and $nameHit -and $pubHit) { return [string]$row.Note }
    }
    return ''
}

# Returns @{ Category; Reason } when the app must not be uninstalled, else $null.
function Get-AppProtection($App) {
    $name = [string]$App.Name
    $pkg = [string]$App.PackageName
    $pub = [string]$App.Publisher
    $paths = @([string]$App.InstallLocation, [string]$App.UninstallString) | Where-Object { $_ }
    foreach ($row in @($global:TK.UninstallProtected)) {
        if ($row.Path) { foreach ($p in $paths) { if ($p -match $row.Path) { return @{ Category = $row.Category; Reason = $row.Reason } } } }
        if (-not $row.Name -and -not $row.Publisher) { continue }
        $nameHit = $true; $pubHit = $true
        if ($row.Name) { $nameHit = ($name -match $row.Name) -or ($pkg -and $pkg -match $row.Name) }
        if ($row.Publisher) { $pubHit = ($pub -match $row.Publisher) }
        if ($nameHit -and $pubHit) { return @{ Category = $row.Category; Reason = $row.Reason } }
    }
    $rp = Get-RiotProtection $App
    if ($rp) { return $rp }
    $np = Get-NeverTouchAppProtection $App
    if ($np) { return $np }
    return $null
}

# 3.8.0: an app whose name, package, publisher, folder or uninstall command
# contains a never-touch line from this PC's never-touch file is protected.
function Get-NeverTouchAppProtection($App) {
    $items = @()
    try { $items = @($global:TK.NeverTouchUserItems) } catch { $items = @() }
    if ($items.Count -eq 0) { return $null }
    $hay = (@([string]$App.Name, [string]$App.PackageName, [string]$App.Publisher, [string]$App.InstallLocation, [string]$App.UninstallString) | Where-Object { $_ }) -join ' '
    if (-not $hay) { return $null }
    foreach ($it in $items) {
        if (-not $it -or -not $it.Pattern) { continue }
        if ([string]$it.Kind -eq 'startuponly') { continue }
        if ($hay -match [regex]::Escape([string]$it.Pattern)) {
            return @{ Category = 'On this PC''s never-touch list'; Reason = 'Listed in this PC''s never-touch file, so it is kept.' }
        }
    }
    return $null
}

# ---------------------------------------------------------------------
#  Reading the uninstall list
# ---------------------------------------------------------------------
$global:TK.UninstallKeys = @(
    @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'; Scope = 'All users' },
    @{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'; Scope = 'All users' },
    @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall'; Scope = 'This user' }
)
$global:TK.UninstallValueNames = @('DisplayName', 'DisplayVersion', 'Publisher', 'EstimatedSize', 'InstallLocation', 'InstallDate', 'UninstallString', 'QuietUninstallString', 'SystemComponent', 'ParentKeyName', 'ReleaseType', 'URLInfoAbout', 'HelpLink', 'WindowsInstaller', 'NoRemove')

# yyyyMMdd (what installers write) -> yyyy-MM-dd. Anything else -> ''.
function ConvertFrom-InstallDate([string]$Text) {
    if ($Text -match '^\s*(\d{4})(\d{2})(\d{2})\s*$') {
        try { return ([datetime]::new([int]$matches[1], [int]$matches[2], [int]$matches[3])).ToString('yyyy-MM-dd') } catch { }
    }
    return ''
}

# One uninstall key (its values in a hashtable) -> an app row, or $null when it
# is hidden from Programs and Features: system components, parts of another
# product (ParentKeyName), Windows updates / KBs, or nothing to run.
function ConvertFrom-UninstallValues($V, [string]$KeyPath, [string]$Scope) {
    $name = ([string]$V['DisplayName']).Trim()
    if (-not $name) { return $null }
    if ([string]$V['SystemComponent'] -eq '1') { return $null }
    if ([string]$V['ParentKeyName']) { return $null }
    if ([string]$V['ReleaseType'] -match 'Update|Hotfix|Service Pack') { return $null }
    $leaf = Split-Path -Leaf ($KeyPath -replace '/', '\')
    if ($name -match '\bKB\d{6,8}\b' -or $leaf -match '^KB\d{6,8}') { return $null }
    $u = ([string]$V['UninstallString']).Trim()
    $q = ([string]$V['QuietUninstallString']).Trim()
    if (-not $u -and -not $q) { return $null }
    $bytes = [double]0; $from = ''
    try { if ([double]$V['EstimatedSize'] -gt 0) { $bytes = [double]$V['EstimatedSize'] * 1KB; $from = 'listed' } } catch { }
    $loc = ([string]$V['InstallLocation']).Trim().Trim('"')
    if ($loc) { $loc = [Environment]::ExpandEnvironmentVariables($loc).TrimEnd('\') }
    $app = [pscustomobject]@{
        Id = ('w:' + $KeyPath); Kind = 'Desktop'; Scope = $Scope; Name = $name
        Publisher = ([string]$V['Publisher']).Trim(); Version = ([string]$V['DisplayVersion']).Trim()
        Bytes = $bytes; SizeFrom = $from; Installed = (ConvertFrom-InstallDate ([string]$V['InstallDate']))
        InstallLocation = $loc; UninstallString = $u; QuietUninstallString = $q
        URLInfoAbout = ([string]$V['URLInfoAbout']).Trim(); HelpLink = ([string]$V['HelpLink']).Trim()
        KeyPath = $KeyPath; PackageName = ''; PackageFullName = ''
        NeedsAdmin = ($KeyPath -like 'HKLM:*'); Protected = ''; ProtectedReason = ''
    }
    return $app
}

function Get-UninstallEntries {
    $out = @()
    $seen = @{}
    foreach ($k in @($global:TK.UninstallKeys)) {
        foreach ($sub in @(Get-RegSubKeyNames $k.Path)) {
            $kp = $k.Path + '\' + $sub
            $v = @{}
            foreach ($n in $global:TK.UninstallValueNames) { $v[$n] = Get-RegValue $kp $n }
            $app = ConvertFrom-UninstallValues $v $kp $k.Scope
            if (-not $app) { continue }
            $dk = ($app.Name + '|' + $app.Version + '|' + $app.Scope).ToLower()
            if ($seen.ContainsKey($dk)) { continue }
            $seen[$dk] = $true
            $out += $app
        }
    }
    return $out
}

# "Microsoft.ZuneMusic" -> "Zune Music" when the manifest has no plain name.
function Get-FriendlyPackageName([string]$PackageName) {
    $n = $PackageName -replace '^[0-9A-F]{4,}\.', ''
    # "SpotifyAB.SpotifyMusic" -> "SpotifyMusic" (drop the publisher part).
    if ($n -match '^[^.]+\.(.+)$') { $n = $matches[1] }
    $n = $n -replace '^(Microsoft|Windows)\.', ''
    $n = $n -creplace '([a-z])([A-Z])', '$1 $2' -creplace '([A-Z]+)([A-Z][a-z])', '$1 $2' -creplace '([0-9])([A-Z][a-z])', '$1 $2' -replace '\.', ' '
    return $n.Trim()
}

# Reads an "ms-resource:..." name from the app's own resources, using the
# built-in Windows function SHLoadIndirectString (read-only). '' if it fails.
function Resolve-AppxResourceString([string]$Value, [string]$PackageName, [string]$PackageFullName) {
    if ($Value -notlike 'ms-resource:*' -or -not $PackageFullName) { return '' }
    try {
        if (-not ('NosTK.AppxRes' -as [type])) {
            Add-Type -Namespace NosTK -Name AppxRes -MemberDefinition '[DllImport("shlwapi.dll", CharSet=CharSet.Unicode)] public static extern int SHLoadIndirectString(string src, System.Text.StringBuilder outBuf, int cch, IntPtr reserved);' -ErrorAction Stop
        }
        $res = $Value.Substring(12)
        $cands = @()
        if ($Value -like 'ms-resource://*') { $cands += ('@{' + $PackageFullName + '? ' + $Value + '}') }
        elseif ($res -like '*/*') { $cands += ('@{' + $PackageFullName + '? ms-resource://' + $PackageName + '/' + $res.TrimStart('/') + '}') }
        else {
            $cands += ('@{' + $PackageFullName + '? ms-resource://' + $PackageName + '/Resources/' + $res + '}')
            $cands += ('@{' + $PackageFullName + '? ms-resource://' + $PackageName + '/' + $res + '}')
        }
        foreach ($c in $cands) {
            $sb = New-Object System.Text.StringBuilder 512
            if ([NosTK.AppxRes]::SHLoadIndirectString($c, $sb, 512, [IntPtr]::Zero) -eq 0 -and $sb.Length -gt 0) { return $sb.ToString().Trim() }
        }
    } catch { }
    return ''
}

# DisplayName and PublisherDisplayName from the app's manifest (resource names resolved).
function Get-AppxManifestInfo([string]$InstallLocation, [string]$PackageName, [string]$PackageFullName = '') {
    $info = [pscustomobject]@{ DisplayName = ''; Publisher = '' }
    try {
        $m = Join-Path $InstallLocation 'AppxManifest.xml'
        if ($InstallLocation -and (Test-Path -LiteralPath $m)) {
            $x = [xml](Get-Content -LiteralPath $m -Raw -ErrorAction Stop)
            $dn = ([string]$x.Package.Properties.DisplayName).Trim()
            $pd = ([string]$x.Package.Properties.PublisherDisplayName).Trim()
            if ($dn -like 'ms-resource:*') { $dn = Resolve-AppxResourceString $dn $PackageName $PackageFullName }
            if ($pd -like 'ms-resource:*') { $pd = Resolve-AppxResourceString $pd $PackageName $PackageFullName }
            $info.DisplayName = $dn; $info.Publisher = $pd
        }
    } catch { }
    if (-not $info.DisplayName) { $info.DisplayName = Get-FriendlyPackageName $PackageName }
    return $info
}

# Kept in one place so tests can stand in for the Store commands.
function Get-StorePackages {
    if (-not (Get-Command -Name Get-AppxPackage -ErrorAction SilentlyContinue)) { return @() }
    try { return @(Get-AppxPackage -ErrorAction Stop) } catch { return @() }
}
function Get-StoreProvisionedPackages {
    if (-not (Get-Command -Name Get-AppxProvisionedPackage -ErrorAction SilentlyContinue)) { return @() }
    try { return @(Get-AppxProvisionedPackage -Online -ErrorAction Stop) } catch { return @() }
}

function Get-StoreAppEntries([bool]$IsAdmin) {
    $out = @()
    $names = @{}
    foreach ($p in @(Get-StorePackages)) {
        if ($p.IsFramework -or $p.IsResourcePackage -or $p.NonRemovable) { continue }
        if ([string]$p.SignatureKind -eq 'System') { continue }
        $loc = [string]$p.InstallLocation
        $when = ''
        try { if ($loc -and (Test-Path -LiteralPath $loc)) { $when = (Get-Item -LiteralPath $loc -Force).CreationTime.ToString('yyyy-MM-dd') } } catch { }
        $mi = Get-AppxManifestInfo $loc ([string]$p.Name) ([string]$p.PackageFullName)
        $pub = $mi.Publisher
        if (-not $pub) { $pub = [string]$p.PublisherDisplayName }
        if (-not $pub) { $pub = ([string]$p.Publisher -replace '^CN=([^,]+).*$', '$1') }
        # Store-signed packages have a GUID as the certificate name: not a useful publisher.
        if ($pub -match '^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-') { $pub = '' }
        $out += [pscustomobject]@{
            Id = ('s:' + [string]$p.PackageFullName); Kind = 'Store'; Scope = 'This user'
            Name = $mi.DisplayName; Publisher = $pub; Version = [string]$p.Version
            Bytes = [double]0; SizeFrom = ''; Installed = $when; InstallLocation = $loc
            UninstallString = ''; QuietUninstallString = ''; URLInfoAbout = ''; HelpLink = ''; KeyPath = ''
            PackageName = [string]$p.Name; PackageFullName = [string]$p.PackageFullName; PackageFamilyName = [string]$p.PackageFamilyName
            NeedsAdmin = $false; Protected = ''; ProtectedReason = ''
        }
        $names[[string]$p.Name] = $true
    }
    if ($IsAdmin) {
        foreach ($p in @(Get-StoreProvisionedPackages)) {
            $n = [string]$p.DisplayName
            if (-not $n -or $names.ContainsKey($n)) { continue }
            $out += [pscustomobject]@{
                Id = ('p:' + [string]$p.PackageName); Kind = 'Store (all new users)'; Scope = 'New users'
                Name = (Get-FriendlyPackageName $n); Publisher = ([string]$p.PublisherId); Version = [string]$p.Version
                Bytes = [double]0; SizeFrom = ''; Installed = ''; InstallLocation = ''
                UninstallString = ''; QuietUninstallString = ''; URLInfoAbout = ''; HelpLink = ''; KeyPath = ''
                PackageName = $n; PackageFullName = [string]$p.PackageName
                NeedsAdmin = $true; Protected = ''; ProtectedReason = ''
            }
        }
    }
    return $out
}

# All installed apps, biggest first, each marked Protected or not.
# Nothing in the list is ticked; the caller decides what to remove.
# ---------------------------------------------------------------------
#  Riot games (added in 1.5.0)
#  Riot games often have no Windows uninstall entry. The Riot Client keeps
#  one folder per installed product in ProgramData\Riot Games\Metadata\
#  <product>.<patchline>\ with a <product>.<patchline>.product_settings.yaml
#  that names the install folder. RiotClientInstalls.json names the Riot
#  Client. A Riot game is uninstalled with Riot's own command:
#    "<RiotClientServices.exe>" --uninstall-product=<id> --uninstall-patchline=<patchline>
#  League of Legends, TFT and the Riot Client are never touched (see the
#  hard guard in Test-RiotUninstallGuard, which the tables can't switch off).
# ---------------------------------------------------------------------
$global:TK.RiotDataRoot = $null   # $null = %ProgramData%\Riot Games (tests point this elsewhere)
$global:TK.RiotProductNames = @{
    'bacon' = 'Legends of Runeterra'; 'league_of_legends' = 'League of Legends'; 'valorant' = 'VALORANT'
    'lion' = '2XKO'; 'teamfighttactics' = 'Teamfight Tactics'; 'riot_client' = 'Riot Client'
}
$global:TK.RiotIdRegex = '^[a-z0-9_]+$'

function Get-RiotDataRoot {
    if ($global:TK.RiotDataRoot) { return [string]$global:TK.RiotDataRoot }
    if ($env:ProgramData) { return (Join-Path $env:ProgramData 'Riot Games') }
    return ''
}
function Get-RiotMetadataRoot { $r = Get-RiotDataRoot; if (-not $r) { return '' }; return (Join-Path $r 'Metadata') }

function Test-RiotId([string]$Id) { return ([bool]$Id -and $Id.Length -le 64 -and $Id -cmatch $global:TK.RiotIdRegex) }

# "C:/Riot Games/LoR/live/" -> "C:\Riot Games\LoR\live" (on Windows).
function ConvertFrom-RiotPath([string]$Path) {
    $p = ([string]$Path).Trim().Trim('"').Trim()
    if (-not $p) { return '' }
    if ([IO.Path]::DirectorySeparatorChar -eq '\') { $p = $p -replace '/', '\' }
    if ($p.Length -gt 3) { $p = $p.TrimEnd('\', '/') }
    return $p
}

# One "key: value" line from a product_settings.yaml (top level only).
function Get-RiotYamlValue([string]$Text, [string]$Key) {
    $m = [regex]::Match([string]$Text, ('(?m)^' + [regex]::Escape($Key) + ':[ \t]*"?([^"\r\n]*)"?[ \t]*\r?$'))
    if ($m.Success) { return $m.Groups[1].Value.Trim() }
    return ''
}

function Get-RiotDisplayName([string]$Id, [string]$Patchline) {
    $n = $Id
    if ($global:TK.RiotProductNames.ContainsKey($Id)) { $n = [string]$global:TK.RiotProductNames[$Id] }
    if ($Patchline -and $Patchline -ne 'live') { $n += (' (' + $Patchline.ToUpper() + ')') }
    return $n
}

# The Riot Client (RiotClientServices.exe) from RiotClientInstalls.json, or ''.
function Get-RiotClientPath {
    $root = Get-RiotDataRoot
    if (-not $root) { return '' }
    $f = Join-Path $root 'RiotClientInstalls.json'
    if (-not (Test-Path -LiteralPath $f)) { return '' }
    $txt = ''
    try { $txt = [string](Get-Content -LiteralPath $f -Raw -ErrorAction Stop) } catch { return '' }
    # Read with a regex, not ConvertFrom-Json: the file has an empty "" key,
    # which Windows PowerShell 5.1's ConvertFrom-Json refuses.
    $cands = @()
    foreach ($k in @('rc_default', 'rc_live')) {
        $m = [regex]::Match($txt, ('"' + $k + '"\s*:\s*"((?:[^"\\]|\\.)*)"'))
        if ($m.Success) { $cands += $m.Groups[1].Value }
    }
    foreach ($m in [regex]::Matches($txt, '"((?:[^"\\]|\\.)*RiotClientServices\.exe)"', 'IgnoreCase')) { $cands += $m.Groups[1].Value }
    foreach ($c in $cands) {
        $p = ConvertFrom-RiotPath ($c -replace '\\\\', '\')
        if ($p -and [IO.Path]::IsPathRooted($p) -and (Split-Path -Leaf $p) -ieq 'RiotClientServices.exe' -and $p -notmatch '["\r\n]' -and (Test-Path -LiteralPath $p)) { return $p }
    }
    return ''
}

# Every Riot product the Riot Client lists as installed: Id, Patchline,
# InstallPath, InstallRoot, MetadataPath, SettingsFile. Names that are not a
# plain <id>.<patchline> folder (for example "Riot Client") are skipped.
function Get-RiotProducts {
    $meta = Get-RiotMetadataRoot
    $out = @()
    if (-not $meta -or -not (Test-Path -LiteralPath $meta)) { return $out }
    foreach ($d in @(Get-ChildItem -LiteralPath $meta -Force -ErrorAction SilentlyContinue | Where-Object { $_.PSIsContainer })) {
        $m = [regex]::Match($d.Name, '^([a-z0-9_]+)\.([a-z0-9_]+)$')
        if (-not $m.Success) { continue }
        $id = $m.Groups[1].Value; $pl = $m.Groups[2].Value
        if (-not (Test-RiotId $id) -or -not (Test-RiotId $pl)) { continue }
        $yaml = Join-Path $d.FullName ($d.Name + '.product_settings.yaml')
        if (-not (Test-Path -LiteralPath $yaml)) { continue }
        $txt = ''
        try { $txt = Get-Content -LiteralPath $yaml -Raw -ErrorAction Stop } catch { continue }
        $full = ConvertFrom-RiotPath (Get-RiotYamlValue $txt 'product_install_full_path')
        $root = ConvertFrom-RiotPath (Get-RiotYamlValue $txt 'product_install_root')
        $out += [pscustomobject]@{ Id = $id; Patchline = $pl; InstallPath = $full; InstallRoot = $root; MetadataPath = $d.FullName; SettingsFile = $yaml }
    }
    return $out
}

# The Riot product an app row stands for (its own data, or the
# --uninstall-product / --uninstall-patchline in its uninstall command).
function Get-RiotProductOfApp($App) {
    if ($App.RiotProduct) { return [pscustomobject]@{ Id = [string]$App.RiotProduct; Patchline = [string]$App.RiotPatchline } }
    $u = [string]$App.UninstallString + ' ' + [string]$App.QuietUninstallString
    $m = [regex]::Match($u, '--uninstall-product=("?)([^"\s]+)\1')
    if (-not $m.Success) { return $null }
    $pl = ''
    $m2 = [regex]::Match($u, '--uninstall-patchline=("?)([^"\s]+)\1')
    if ($m2.Success) { $pl = $m2.Groups[2].Value }
    return [pscustomobject]@{ Id = $m.Groups[2].Value; Patchline = $pl }
}

# Folders that Riot uninstalls must never reach, read fresh from disk:
#   League = League of Legends install folders (from Metadata and the uninstall list)
#   Client = the Riot Client folder
#   Exact  = never a target or leftover itself (C:\Riot Games, ProgramData\Riot Games, Metadata)
# $global:TK.RiotGuardExtra (League/Client/Exact lists) adds more, for tests.
function Get-RiotGuardPaths {
    $league = @(); $client = @(); $exact = @()
    foreach ($p in @(Get-RiotProducts)) {
        if ($p.Id -eq 'league_of_legends' -and $p.InstallPath) { $league += $p.InstallPath }
        if ($p.InstallRoot) { $exact += $p.InstallRoot }
    }
    try {
        foreach ($k in @($global:TK.UninstallKeys)) {
            foreach ($sub in @(Get-RegSubKeyNames $k.Path)) {
                $kp = $k.Path + '\' + $sub
                $u = [string](Get-RegValue $kp 'UninstallString'); $n = [string](Get-RegValue $kp 'DisplayName')
                $cm = [regex]::Match($u, '^\s*"?([^"]*RiotClientServices\.exe)"?', 'IgnoreCase')
                if ($cm.Success -and [IO.Path]::IsPathRooted($cm.Groups[1].Value)) { $client += (Split-Path -Parent (ConvertFrom-RiotPath $cm.Groups[1].Value)) }
                $loc = ConvertFrom-RiotPath ([string](Get-RegValue $kp 'InstallLocation'))
                if (-not $loc) { continue }
                if ($u -match '--uninstall-product=league_of_legends\b' -or $n -match '^League of Legends\b') { $league += $loc }
                if ($n -match '^Riot Client\b') { $client += $loc }
            }
        }
    } catch { }
    $rc = Get-RiotClientPath
    if ($rc) { $client += (Split-Path -Parent $rc) }
    $dr = Get-RiotDataRoot
    if ($dr) { $exact += $dr; $exact += (Join-Path $dr 'Metadata') }
    $x = $global:TK.RiotGuardExtra
    if ($x) { $league += @($x.League); $client += @($x.Client); $exact += @($x.Exact) }
    $clean = { param($l) @($l | Where-Object { $_ } | ForEach-Object { ConvertFrom-RiotPath $_ } | Where-Object { $_ } | Select-Object -Unique) }
    return [pscustomobject]@{ League = (& $clean $league); Client = (& $clean $client); Exact = (& $clean $exact) }
}

# True if two folders are the same, or one is inside the other.
function Test-PathOverlap([string]$A, [string]$B) { return ((Test-PathUnder $A $B) -or (Test-PathUnder $B $A)) }

# Riot protection (on top of the table): the Riot Client, Vanguard, League,
# and any Riot product whose folder equals, is inside, or holds League's.
function Get-RiotProtection($App, $Guard = $null) {
    if ([string]$App.Source -eq $global:TK.OrphanSource) { return $null }
    $rp = Get-RiotProductOfApp $App
    $isRiot = ([string]$App.Source -eq 'Riot') -or $rp -or ([string]$App.Publisher -match '^Riot Games') -or ([string]$App.UninstallString -match 'RiotClientServices')
    if (-not $isRiot) { return $null }
    $why = 'League of Legends and Teamfight Tactics share files. Uninstall them from the Riot Client instead.'
    if ($rp -and $rp.Id -in @('league_of_legends', 'teamfighttactics')) { return @{ Category = 'Riot game (League / TFT)'; Reason = $why } }
    if ($rp -and $rp.Id -in @('riot_client', 'vanguard')) { return @{ Category = 'Game launcher'; Reason = 'Game launcher. Uninstall games from inside the launcher instead.' } }
    if ($null -eq $Guard) { $Guard = Get-RiotGuardPaths }
    $loc = ConvertFrom-RiotPath ([string]$App.InstallLocation)
    if ($loc) {
        foreach ($l in @($Guard.League)) { if (Test-PathOverlap $loc $l) { return @{ Category = 'Riot game (League / TFT)'; Reason = 'Shares its folder with League of Legends. Uninstall it from the Riot Client instead.' } } }
        foreach ($c in @($Guard.Client)) { if (Test-PathOverlap $loc $c) { return @{ Category = 'Game launcher'; Reason = 'Shares its folder with the Riot Client. Uninstall games from inside the launcher instead.' } } }
    }
    return $null
}

# Riot's own uninstall command, built only from checked parts. $null if any part is not safe.
function New-RiotUninstallCommand([string]$ClientPath, [string]$Id, [string]$Patchline) {
    if (-not (Test-RiotId $Id) -or -not (Test-RiotId $Patchline)) { return $null }
    $c = [string]$ClientPath
    if (-not $c -or $c -match '["\r\n]' -or -not [IO.Path]::IsPathRooted($c) -or (Split-Path -Leaf $c) -ine 'RiotClientServices.exe') { return $null }
    return [pscustomobject]@{ File = $c; Arguments = ('--uninstall-product=' + $Id + ' --uninstall-patchline=' + $Patchline); Source = 'riot'; IsMsi = $false }
}

# HARD GUARD, checked right before any uninstall runs (the protection tables
# can't switch it off). Returns '' when safe, else why it was refused.
#  - A Riot Client command must be exactly --uninstall-product=<id> --uninstall-patchline=<patchline>
#    with a valid id, and the id must never be league_of_legends.
#  - The target folder must never be, be inside, or hold League's or the Riot
#    Client's folder, nor be C:\Riot Games / ProgramData\Riot Games itself.
function Test-RiotUninstallGuard($App, $Cmd, $Guard = $null) {
    if ($null -eq $Guard) { $Guard = Get-RiotGuardPaths }
    $file = ''; $argz = ''
    if ($Cmd) { $file = [string]$Cmd.File; $argz = [string]$Cmd.Arguments }
    $isRiotCmd = ((Split-Path -Leaf ($file -replace '/', '\')) -ieq 'RiotClientServices.exe') -or ($argz -match '--uninstall-') -or ([string]$App.Source -eq 'Riot')
    if ($isRiotCmd) {
        $m = [regex]::Match($argz, '^--uninstall-product=(\S+) --uninstall-patchline=(\S+)$')
        if (-not $m.Success) { return 'Refused: the Riot Client command is not exactly one product and patchline.' }
        $id = $m.Groups[1].Value; $pl = $m.Groups[2].Value
        if (-not (Test-RiotId $id) -or -not (Test-RiotId $pl)) { return 'Refused: the Riot product name is not valid.' }
        if ($id -eq 'league_of_legends') { return 'Refused: League of Legends is never uninstalled by the toolkit.' }
        if ($App.RiotProduct -and ([string]$App.RiotProduct -ne $id -or [string]$App.RiotPatchline -ne $pl)) { return 'Refused: the command does not match the chosen Riot game.' }
        if (-not ([string]$App.InstallLocation)) { return 'Refused: the Riot game''s folder is not known, so it can''t be checked.' }
    }
    $loc = ConvertFrom-RiotPath ([string]$App.InstallLocation)
    if ($loc) {
        foreach ($l in @($Guard.League)) { if (Test-PathOverlap $loc $l) { return ('Refused: its folder overlaps League of Legends (' + $l + ').') } }
        foreach ($c in @($Guard.Client)) { if (Test-PathOverlap $loc $c) { return ('Refused: its folder overlaps the Riot Client (' + $c + ').') } }
        foreach ($e in @($Guard.Exact)) { if ((Test-PathUnder $e $loc)) { return ('Refused: its folder is or holds ' + $e + '.') } }
    }
    return ''
}

# Riot products as app rows. Products that already have a Windows uninstall
# entry ($Existing) are left out, so each game shows once.
function Get-RiotProductEntries($Existing) {
    $client = Get-RiotClientPath
    $out = @()
    foreach ($p in @(Get-RiotProducts)) {
        if (-not $p.InstallPath -or -not (Test-Path -LiteralPath $p.InstallPath)) { continue }
        $dup = $false
        foreach ($e in @($Existing)) {
            $er = Get-RiotProductOfApp $e
            if ($er -and $er.Id -eq $p.Id -and (-not $er.Patchline -or $er.Patchline -eq $p.Patchline)) { $dup = $true; break }
            $el = ConvertFrom-RiotPath ([string]$e.InstallLocation)
            if ($el -and $el -ieq $p.InstallPath) { $dup = $true; break }
        }
        if ($dup) { continue }
        $cmd = $null
        if ($client) { $cmd = New-RiotUninstallCommand $client $p.Id $p.Patchline }
        $u = ''
        if ($cmd) { $u = ('"' + $cmd.File + '" ' + $cmd.Arguments) }
        $installed = ''
        try { $installed = (Get-Item -LiteralPath $p.SettingsFile).LastWriteTime.ToString('yyyy-MM-dd') } catch { }
        $out += [pscustomobject]@{
            Id = ('riot:' + $p.Id + '.' + $p.Patchline); Kind = 'Desktop'; Source = 'Riot'; Scope = 'This user'
            Name = (Get-RiotDisplayName $p.Id $p.Patchline); Publisher = 'Riot Games'; Version = ''
            Bytes = [double]0; SizeFrom = ''; Installed = $installed; InstallLocation = $p.InstallPath
            UninstallString = $u; QuietUninstallString = ''; URLInfoAbout = 'https://www.riotgames.com'; HelpLink = ''
            KeyPath = ''; PackageName = ''; PackageFullName = ''; NeedsAdmin = $false; Protected = ''; ProtectedReason = ''
            RiotProduct = $p.Id; RiotPatchline = $p.Patchline; RiotClientPath = $client; RiotMetadataPath = $p.MetadataPath; RiotSettingsFile = $p.SettingsFile
        }
    }
    return $out
}

function Get-InstalledApps([switch]$NoMeasure) {
    $admin = $false
    try { $admin = Test-IsAdmin } catch { }
    $apps = @()
    try { $apps += @(Get-UninstallEntries) } catch { }
    try { $apps += @(Get-RiotProductEntries $apps) } catch { }
    try { $apps += @(Get-StoreAppEntries $admin) } catch { }
    try { $apps += @(Get-OrphanedGameFolders) } catch { }
    foreach ($a in $apps) {
        $pr = Get-AppProtection $a
        if ($pr) { $a.Protected = $pr.Category; $a.ProtectedReason = $pr.Reason }
        $a | Add-Member -NotePropertyName Caution -NotePropertyValue (Get-AppCaution $a) -Force
        if (-not $NoMeasure -and [double]$a.Bytes -le 0 -and $a.InstallLocation -and (Test-Path -LiteralPath $a.InstallLocation) -and -not (Test-IsProtectedPath $a.InstallLocation)) {
            try { $m = Measure-FolderFast $a.InstallLocation; if ($m.Ok) { $a.Bytes = [double]$m.Bytes; $a.SizeFrom = 'measured' } } catch { }
        }
    }
    return @($apps | Sort-Object @{ Expression = { [double]$_.Bytes }; Descending = $true }, @{ Expression = { $_.Name }; Descending = $false })
}

# Search box + filter for both the window and the text menu.
# Filter: 'all', 'desktop', 'store', 'removable' (hides protected).
function Select-AppList($Apps, [string]$Search, [string]$Filter = 'all') {
    $out = @()
    $s = ([string]$Search).Trim()
    foreach ($a in @($Apps)) {
        if ($s -and -not (([string]$a.Name + ' ' + [string]$a.Publisher) -like ('*' + $s + '*'))) { continue }
        # (No switch here: "continue" inside a switch would not skip the app.)
        if ($Filter -eq 'desktop' -and $a.Kind -ne 'Desktop') { continue }
        if ($Filter -eq 'store' -and $a.Kind -notlike 'Store*') { continue }
        if ($Filter -eq 'removable' -and $a.Protected) { continue }
        $out += $a
    }
    return $out
}

# Sample rows for the window self-test (never uninstalled).
function Get-UninstallSampleApps {
    $rows = @(
        @('Sample Video Editor', 'Example Software Ltd', '24.1.0', 2.6GB, 'Desktop', 'All users', '2026-03-14', ''),
        @('Sample Photo App', 'Example Labs', '3.2.1', 812MB, 'Desktop', 'This user', '2025-11-02', ''),
        @('Steam', 'Valve Corporation', '2.10.91.91', 640MB, 'Desktop', 'All users', '2024-08-19', 'Game launcher'),
        @('NVIDIA Graphics Driver 581.57', 'NVIDIA Corporation', '581.57', 1.4GB, 'Desktop', 'All users', '2026-08-10', 'Driver or hardware software'),
        @('Microsoft Visual C++ 2015-2022 Redistributable (x64)', 'Microsoft Corporation', '14.44.35211.0', 20MB, 'Desktop', 'All users', '2026-06-01', 'Visual C++ runtime'),
        @('Sample Music Player', 'Example Media', '1.8.0', 145MB, 'Store', 'This user', '2026-01-20', ''),
        @('Sample Trial Game', 'Example Games', '1.0.3', 3.9GB, 'Desktop', 'All users', '2025-07-09', ''),
        @('Corsair iCUE5 Software', 'Corsair', '5.52.93', 857MB, 'Desktop', 'This user', '2026-02-11', ''),
        @('Legends of Runeterra', 'Riot Games', '', 3.87GB, 'Desktop', '', '', '')
    )
    $out = @()
    $i = 0
    foreach ($r in $rows) {
        $i++
        $a = [pscustomobject]@{
            Id = ('sample:' + $i); Kind = $r[4]; Scope = $r[5]; Name = $r[0]; Publisher = $r[1]; Version = $r[2]
            Bytes = [double]$r[3]; SizeFrom = 'listed'; Installed = $r[6]; InstallLocation = ''
            UninstallString = ''; QuietUninstallString = ''; URLInfoAbout = 'https://example.com'; HelpLink = ''; KeyPath = ''
            PackageName = ''; PackageFullName = ''; NeedsAdmin = ($r[5] -eq 'All users'); Protected = $r[7]; ProtectedReason = ''
        }
        if ($a.Protected) { $a.ProtectedReason = @($global:TK.UninstallProtected | Where-Object { $_.Category -eq $a.Protected })[0].Reason }
        if ($a.Name -eq 'Legends of Runeterra') {
            $a | Add-Member -NotePropertyName Source -NotePropertyValue $global:TK.OrphanSource -Force
            $a | Add-Member -NotePropertyName LastChanged -NotePropertyValue '2026-05-03' -Force
            $a | Add-Member -NotePropertyName OrphanReason -NotePropertyValue 'Riot Client no longer tracks this game' -Force
            $a | Add-Member -NotePropertyName OrphanLauncher -NotePropertyValue 'Riot Client' -Force
            $a.InstallLocation = 'C:\Riot Games\LoR'
        }
        $a | Add-Member -NotePropertyName Caution -NotePropertyValue (Get-AppCaution $a) -Force
        $out += $a
    }
    return @($out | Sort-Object { [double]$_.Bytes } -Descending)
}

# ---------------------------------------------------------------------
#  Orphaned game folders (added in 1.5.0)
#  Game folders that their launcher no longer tracks: the launcher has no
#  record of the game, and there is no Windows uninstall entry, but the
#  files are still on disk. They are offered (never ticked) and, when
#  chosen, the folder is deleted directly: no uninstaller runs, and it
#  can't be undone. The game can be reinstalled from its launcher.
#  Supported sources (only ones that can be told apart reliably):
#   - Riot: folders in a Riot install root (from Metadata, the Riot Client
#     and <drive>:\Riot Games) whose game has no product_settings.yaml and
#     no uninstall entry. The matching Metadata\<id>.<patchline> folder
#     (for example LoR -> bacon.live) is deleted with it.
#   - Epic: folders in an Epic Games install root that no launcher
#     manifest (ProgramData\Epic\EpicGamesLauncher\Data\Manifests\*.item)
#     points to. Only when that manifest folder exists.
#  Not supported (no reliable record to compare with): GOG, Ubisoft, EA,
#  Battle.net, Steam (Steam folders are never offered at all).
# ---------------------------------------------------------------------
$global:TK.OrphanMinBytes = 200MB
$global:TK.OrphanSource = 'Orphaned folder'
$global:TK.OrphanGuardExtra = $null   # tests: @{ Launcher = @(); Roots = @(); Tracked = @() }
# Folder name -> Riot product id, for names that are not just the id.
$global:TK.RiotFolderIds = @{
    'lor' = 'bacon'; 'legends of runeterra' = 'bacon'; 'valorant' = 'valorant'; '2xko' = 'lion'
    'league of legends' = 'league_of_legends'; 'teamfight tactics' = 'teamfighttactics'; 'riot client' = 'riot_client'
}
$global:TK.OrphanNeverIds = @('league_of_legends', 'teamfighttactics', 'riot_client', 'vanguard')
# Never a game folder in a launcher root.
$global:TK.OrphanSkipNames = '^(riot client|launcher|directxredist|vcredist|redist|_commonredist|commonredist|epic online services|cache|logs?|temp|tmp)$'

function Get-RiotInstallRoots {
    $out = @()
    foreach ($p in @(Get-RiotProducts)) { if ($p.InstallRoot) { $out += $p.InstallRoot } }
    $rc = Get-RiotClientPath
    if ($rc) { $out += (Split-Path -Parent (Split-Path -Parent $rc)) }
    try {
        foreach ($d in [IO.DriveInfo]::GetDrives()) {
            if ($d.DriveType -ne 'Fixed' -or -not $d.IsReady) { continue }
            $out += (Join-Path $d.RootDirectory.FullName 'Riot Games')
        }
    } catch { }
    return @($out | Where-Object { $_ } | ForEach-Object { ConvertFrom-RiotPath $_ } | Where-Object { $_ -and (Test-DirSafe $_) } | Select-Object -Unique)
}
function Test-DirSafe([string]$Path) { try { return [bool](Test-Path -LiteralPath $Path -PathType Container -ErrorAction Stop) } catch { return $false } }

function Get-EpicManifestDir { if ($env:ProgramData) { return (Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests') }; return '' }

# Install folders named by Epic's launcher manifests, or $null when there
# is no manifest folder (then Epic is not checked at all).
function Get-EpicTrackedPaths {
    $md = Get-EpicManifestDir
    if (-not $md -or -not (Test-Path -LiteralPath $md -PathType Container)) { return $null }
    $out = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $md -Filter '*.item' -Force -ErrorAction SilentlyContinue)) {
        $t = ''
        try { $t = [string](Get-Content -LiteralPath $f.FullName -Raw -ErrorAction Stop) } catch { continue }
        $m = [regex]::Match($t, '"InstallLocation"\s*:\s*"((?:[^"\\]|\\.)*)"')
        if ($m.Success) { $p = ConvertFrom-RiotPath ($m.Groups[1].Value -replace '\\\\', '\'); if ($p) { $out += $p } }
    }
    return ,@($out)
}

function Get-EpicInstallRoots($Tracked) {
    $out = @()
    if ($env:ProgramFiles) { $out += (Join-Path $env:ProgramFiles 'Epic Games') }
    foreach ($t in @($Tracked)) { if ($t) { $out += (Split-Path -Parent $t) } }
    return @($out | Where-Object { $_ -and (Test-DirSafe $_) } | Select-Object -Unique)
}

# Folders of game launchers: nothing at, inside or holding one is ever an orphan.
function Get-LauncherRoots {
    $out = @()
    $pf = @($env:ProgramFiles, ${env:ProgramFiles(x86)}) | Where-Object { $_ }
    foreach ($b in $pf) {
        foreach ($rel in @('Steam', 'Epic Games\Launcher', 'Battle.net', 'Electronic Arts\EA Desktop', 'EA Games\EA Desktop', 'Origin', 'Ubisoft\Ubisoft Game Launcher', 'GOG Galaxy', 'Rockstar Games\Launcher', 'Rockstar Games\Social Club', 'Riot Vanguard', 'WindowsApps', 'ModifiableWindowsApps')) { $out += (Join-Path $b $rel) }
    }
    try {
        $sp = [string](Get-RegValue 'HKCU:\Software\Valve\Steam' 'SteamPath')
        if ($sp) {
            $sp = ConvertFrom-RiotPath $sp; $out += $sp
            $vdf = Join-Path $sp 'steamapps\libraryfolders.vdf'
            if (Test-Path -LiteralPath $vdf) {
                foreach ($m in [regex]::Matches([string](Get-Content -LiteralPath $vdf -Raw), '"path"\s+"((?:[^"\\]|\\.)*)"')) { $out += (ConvertFrom-RiotPath ($m.Groups[1].Value -replace '\\\\', '\')) }
            }
        }
    } catch { }
    try {
        foreach ($d in [IO.DriveInfo]::GetDrives()) {
            if ($d.DriveType -ne 'Fixed' -or -not $d.IsReady) { continue }
            foreach ($n in @('XboxGames', 'WindowsApps', 'Battlestate Games\BsgLauncher', 'SteamLibrary')) { $out += (Join-Path $d.RootDirectory.FullName $n) }
        }
    } catch { }
    $g = Get-RiotGuardPaths
    $out += @($g.Client)
    # Any installed app the protected table calls a game launcher.
    try {
        foreach ($a in @(Get-UninstallEntries)) {
            if (-not $a.InstallLocation) { continue }
            $pr = $null
            try { $pr = Get-AppProtection $a } catch { }
            if ($pr -and $pr.Category -eq 'Game launcher') { $out += (ConvertFrom-RiotPath $a.InstallLocation) }
        }
    } catch { }
    $x = $global:TK.OrphanGuardExtra
    if ($x -and $x.Launcher) { $out += @($x.Launcher) }
    return @($out | Where-Object { $_ } | Select-Object -Unique)
}

# Folders that must never be deleted, nor anything holding them.
function Get-OrphanNeverRoots {
    $out = @()
    foreach ($v in @($env:SystemDrive, $env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramW6432, $env:ProgramData, $env:USERPROFILE, $env:PUBLIC, $env:APPDATA, $env:LOCALAPPDATA)) { if ($v) { $out += $v } }
    if ($env:USERPROFILE) { $out += (Split-Path -Parent $env:USERPROFILE) }
    $g = Get-RiotGuardPaths
    $out += @($g.Exact)
    $out += @(Get-RiotInstallRoots)
    $tr = Get-EpicTrackedPaths
    if ($null -ne $tr) { $out += @(Get-EpicInstallRoots $tr) }
    $x = $global:TK.OrphanGuardExtra
    if ($x -and $x.Roots) { $out += @($x.Roots) }
    return @($out | Where-Object { $_ } | ForEach-Object { ConvertFrom-RiotPath $_ } | Where-Object { $_ } | Select-Object -Unique)
}

# Install folders that some launcher or the Windows uninstall list still tracks.
function Get-TrackedGamePaths {
    $out = @()
    foreach ($p in @(Get-RiotProducts)) { if ($p.InstallPath) { $out += $p.InstallPath } }
    try { foreach ($a in @(Get-UninstallEntries)) { if ($a.InstallLocation) { $out += (ConvertFrom-RiotPath $a.InstallLocation) } } } catch { }
    $tr = Get-EpicTrackedPaths
    if ($null -ne $tr) { $out += @($tr) }
    $x = $global:TK.OrphanGuardExtra
    if ($x -and $x.Tracked) { $out += @($x.Tracked) }
    return @($out | Where-Object { $_ } | Select-Object -Unique)
}

# TFT folders (League is in the Riot guard already).
function Get-TftPaths {
    $out = @()
    foreach ($p in @(Get-RiotProducts)) { if ($p.Id -eq 'teamfighttactics' -and $p.InstallPath) { $out += $p.InstallPath } }
    try { foreach ($a in @(Get-UninstallEntries)) { if ($a.InstallLocation -and ($a.Name -match '^Teamfight Tactics\b' -or [string]$a.UninstallString -match '--uninstall-product=teamfighttactics\b')) { $out += (ConvertFrom-RiotPath $a.InstallLocation) } } } catch { }
    return @($out | Select-Object -Unique)
}

# True when a junction/symlink is anywhere inside (links are not followed).
function Test-HasReparseInside([string]$Path) {
    $stack = New-Object System.Collections.Stack
    $stack.Push($Path)
    $n = 0
    while ($stack.Count -gt 0) {
        $cur = [string]$stack.Pop()
        $kids = @()
        try { $kids = @((New-Object IO.DirectoryInfo $cur).GetDirectories()) } catch { continue }
        foreach ($k in $kids) {
            if ($k.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $true }
            $stack.Push($k.FullName)
            $n++
            if ($n -gt 200000) { return $true }
        }
    }
    return $false
}

# Looks like a game install: a program, game data pack, Riot PatcherData or a manifest, near the top.
function Test-LooksLikeGameInstall([string]$Path) {
    $queue = New-Object System.Collections.Queue
    $queue.Enqueue(@($Path, 0))
    while ($queue.Count -gt 0) {
        $it = $queue.Dequeue(); $cur = [string]$it[0]; $depth = [int]$it[1]
        $di = New-Object IO.DirectoryInfo $cur
        try {
            foreach ($f in $di.GetFiles()) { if ($f.Name -match '\.(exe|pak|ucas|utoc|manifest|wad|bundle|vpk)$|^PatcherData') { return $true } }
            foreach ($d in $di.GetDirectories()) {
                if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                if ($d.Name -match '^PatcherData$|^Paks$|^Binaries$|^Game$') { return $true }
                if ($depth -lt 3) { $queue.Enqueue(@($d.FullName, ($depth + 1))) }
            }
        } catch { }
    }
    return $false
}

# HARD GUARD for an orphaned folder (checked when listing AND again right
# before deleting). Returns '' when the folder may be deleted, else why not.
# $IsMetadata = the Riot Metadata\<id>.<patchline> folder of the item.
# Everything the guard compares with, read fresh from disk and registry.
# Listing builds it once; deleting always builds a new one.
function Get-OrphanGuardContext {
    $never = @(Get-OrphanNeverRoots)
    $isBroad = { param([string]$t) (-not $t) -or $t -match '^[A-Za-z]:\\?$' -or $t -eq '/' -or @($never | Where-Object { $_ -ieq $t.TrimEnd('\', '/') }).Count -gt 0 }
    return [pscustomobject]@{
        Riot = (Get-RiotGuardPaths); Tft = @(Get-TftPaths); Launchers = @(Get-LauncherRoots); Never = $never
        # A tracked path that is a drive root or a shared root (some installers
        # write C:\ as their folder) would hide every game, so it is ignored here.
        Tracked = @(Get-TrackedGamePaths | Where-Object { -not (& $isBroad $_) })
    }
}

# PathNeverTouch keeps every launcher root (Riot Games, Epic Games, Steam...)
# away from cleanup and leftovers. A Riot or Epic GAME folder can only be
# removed if those two roots are let through; everything else in the list
# (Steam, Battle.net, saves, wallpaper, never-touch lines...) still applies, and the
# roots themselves, the launchers, League and TFT are blocked by the guards.
$global:TK.GameRootAllow = @('Riot Games', 'Epic Games')
function Get-GameRootNeverTouch {
    $rx = [string]$global:TK.PathNeverTouch
    foreach ($n in @($global:TK.GameRootAllow)) {
        # Literal text as written in PathNeverTouch, e.g. |\\Riot Games(\\|$)
        $rx = $rx.Replace(('|\\' + $n + '(\\|$)'), '').Replace(('|/' + $n + '(/|$)'), '')
    }
    return $rx
}
# Runs $Block with PathNeverTouch narrowed as above (restored afterwards).
function Invoke-WithGameRootNeverTouch([scriptblock]$Block) {
    $saved = $global:TK.PathNeverTouch
    try { $global:TK.PathNeverTouch = Get-GameRootNeverTouch; return (& $Block) }
    finally { $global:TK.PathNeverTouch = $saved }
}

function Test-OrphanFolderGuard([string]$Path, [bool]$IsMetadata = $false, $Ctx = $null) {
    if (-not $Path) { return 'No folder.' }
    $p = ConvertFrom-RiotPath $Path
    if (-not [IO.Path]::IsPathRooted($p)) { return 'Not a full folder path.' }
    $parent = $null
    try { $parent = [IO.Path]::GetDirectoryName($p.TrimEnd('\', '/')) } catch { }
    if (-not $parent -or $p -match '^[A-Za-z]:\\?$' -or $p -eq '/') { return 'A drive root is never deleted.' }
    if ($p -match (Get-GameRootNeverTouch)) { return 'On the never-touch list.' }
    if (Invoke-WithGameRootNeverTouch { Test-LooksLikeGameData $p }) { return 'Looks like game saves, worlds or wallpaper.' }
    if (Test-IsReparsePoint $p) { return 'It is a link (junction) to another folder.' }
    if (Invoke-WithGameRootNeverTouch { Test-IsProtectedPath $p }) { return 'A protected Windows or user folder.' }
    if ($null -eq $Ctx) { $Ctx = Get-OrphanGuardContext }
    $g = $Ctx.Riot
    foreach ($l in @($g.League)) { if (Test-PathOverlap $p $l) { return ('Overlaps League of Legends (' + $l + ').') } }
    foreach ($t in @($Ctx.Tft)) { if (Test-PathOverlap $p $t) { return ('Overlaps Teamfight Tactics (' + $t + ').') } }
    foreach ($c in @($g.Client)) { if (Test-PathOverlap $p $c) { return ('Overlaps the Riot Client (' + $c + ').') } }
    foreach ($r in @($Ctx.Launchers)) { if (Test-PathOverlap $p $r) { return ('Inside or holding a game launcher folder (' + $r + ').') } }
    foreach ($r in @($Ctx.Never)) { if (Test-PathUnder $r $p) { return ('Is or holds ' + $r + ', which is never deleted.') } }
    if ($IsMetadata) {
        $meta = Get-RiotMetadataRoot
        $leaf = Split-Path -Leaf $p
        if (-not $meta -or -not (Test-PathUnder $p $meta) -or (Split-Path -Parent $p) -ine $meta.TrimEnd('\', '/')) { return 'Not a Riot Metadata game folder.' }
        $m = [regex]::Match($leaf, '^([a-z0-9_]+)\.([a-z0-9_]+)$')
        if (-not $m.Success) { return 'Not a Riot Metadata game folder.' }
        if ($global:TK.OrphanNeverIds -contains $m.Groups[1].Value) { return 'This game leftover is on the never-touch list.' }
        if (Test-Path -LiteralPath (Join-Path $p ($leaf + '.product_settings.yaml'))) { return 'The Riot Client tracks this game again.' }
    } else {
        foreach ($t in @($Ctx.Tracked)) { if (Test-PathOverlap $p $t) { return ('A launcher or Windows still tracks a game here (' + $t + ').') } }
    }
    if (Test-HasReparseInside $p) { return 'Has a link (junction) inside it.' }
    return ''
}

function New-OrphanRow([string]$Path, [string]$Name, [string]$Publisher, [string]$Reason, [string]$Launcher, [string[]]$Extra, [string]$RiotId) {
    $m = Measure-FolderFast $Path
    $bytes = [double]$m.Bytes
    foreach ($e in @($Extra)) { try { $bytes += [double](Measure-FolderFast $e).Bytes } catch { } }
    $last = ''
    try {
        $t = (Get-Item -LiteralPath $Path -Force).LastWriteTime
        foreach ($c in @(Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue)) { if ($c.LastWriteTime -gt $t) { $t = $c.LastWriteTime } }
        $last = $t.ToString('yyyy-MM-dd')
    } catch { }
    $needsAdmin = $false
    foreach ($b in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) { if ($b -and (Test-PathUnder $Path $b)) { $needsAdmin = $true } }
    return [pscustomobject]@{
        Id = ('orphan:' + $Path.ToLower()); Kind = 'Desktop'; Source = $global:TK.OrphanSource; Scope = ''
        Name = $Name; Publisher = $Publisher; Version = ''; Bytes = $bytes; SizeFrom = 'measured'; Installed = ''; LastChanged = $last
        InstallLocation = $Path; UninstallString = ''; QuietUninstallString = ''; URLInfoAbout = ''; HelpLink = ''
        KeyPath = ''; PackageName = ''; PackageFullName = ''; NeedsAdmin = $needsAdmin; Protected = ''; ProtectedReason = ''
        OrphanReason = $Reason; OrphanLauncher = $Launcher; OrphanExtraPaths = @($Extra); OrphanRiotId = $RiotId
    }
}

# Checks one candidate folder; returns $true when it can be offered.
function Test-OrphanCandidate([string]$Path, $Ctx = $null) {
    if ((Split-Path -Leaf $Path) -match $global:TK.OrphanSkipNames) { return $false }
    if (Test-OrphanFolderGuard $Path $false $Ctx) { return $false }
    if (-not (Test-LooksLikeGameInstall $Path)) { return $false }
    return $true
}

# Orphaned game folders as app rows (never ticked).
function Get-OrphanedGameFolders {
    $out = @()
    $seen = @{}
    $ctx = Get-OrphanGuardContext
    # Riot
    $meta = Get-RiotMetadataRoot
    foreach ($root in @(Get-RiotInstallRoots)) {
        foreach ($d in @(Get-ChildItem -LiteralPath $root -Force -ErrorAction SilentlyContinue | Where-Object { $_.PSIsContainer })) {
            $k = $d.FullName.ToLower(); if ($seen.ContainsKey($k)) { continue }; $seen[$k] = $true
            $leaf = $d.Name.ToLower()
            $id = ''
            if ($global:TK.RiotFolderIds.ContainsKey($leaf)) { $id = [string]$global:TK.RiotFolderIds[$leaf] }
            else { $id = ($leaf -replace '[^a-z0-9]+', '_').Trim('_') }
            if ($global:TK.OrphanNeverIds -contains $id) { continue }
            if (-not (Test-OrphanCandidate $d.FullName $ctx)) { continue }
            $extra = @()
            if ($meta -and (Test-RiotId $id) -and (Test-Path -LiteralPath $meta)) {
                foreach ($md in @(Get-ChildItem -LiteralPath $meta -Force -ErrorAction SilentlyContinue | Where-Object { $_.PSIsContainer -and $_.Name -match ('^' + [regex]::Escape($id) + '\.[a-z0-9_]+$') })) {
                    if (-not (Test-OrphanFolderGuard $md.FullName $true $ctx)) { $extra += $md.FullName }
                }
            }
            $name = $d.Name
            if ($global:TK.RiotProductNames.ContainsKey($id)) { $name = [string]$global:TK.RiotProductNames[$id] }
            $row = New-OrphanRow $d.FullName $name 'Riot Games' 'Riot Client no longer tracks this game' 'Riot Client' $extra $id
            if ([double]$row.Bytes -lt [double]$global:TK.OrphanMinBytes) { continue }
            $out += $row
        }
    }
    # Epic
    $tracked = Get-EpicTrackedPaths
    if ($null -ne $tracked) {
        foreach ($root in @(Get-EpicInstallRoots $tracked)) {
            foreach ($d in @(Get-ChildItem -LiteralPath $root -Force -ErrorAction SilentlyContinue | Where-Object { $_.PSIsContainer })) {
                $k = $d.FullName.ToLower(); if ($seen.ContainsKey($k)) { continue }; $seen[$k] = $true
                if (-not (Test-OrphanCandidate $d.FullName $ctx)) { continue }
                $row = New-OrphanRow $d.FullName $d.Name 'Epic Games' 'Epic Games Launcher no longer tracks this game' 'Epic Games Launcher' @() ''
                if ([double]$row.Bytes -lt [double]$global:TK.OrphanMinBytes) { continue }
                $out += $row
            }
        }
    }
    return $out
}

# Deletes one orphaned folder (and its Riot Metadata folder). Every path is
# checked by the hard guard again right before it is deleted.
function Remove-OrphanedFolder($App) {
    $res = [pscustomobject]@{ Ok = $false; Freed = [double]0; Message = ''; Deleted = @() }
    $main = [string]$App.InstallLocation
    $why = Test-OrphanFolderGuard $main
    if ($why) { $res.Message = ('Refused: ' + $why); return $res }
    $extra = @()
    foreach ($e in @($App.OrphanExtraPaths)) {
        if (-not $e) { continue }
        $w2 = Test-OrphanFolderGuard ([string]$e) $true
        if ($w2) { $res.Message = ('Refused: ' + $e + ': ' + $w2); return $res }
        $extra += [string]$e
    }
    foreach ($p in @($main) + $extra) {
        if (-not (Test-Path -LiteralPath $p)) { continue }
        $r = Invoke-WithGameRootNeverTouch { Remove-FolderContents $p '*' $true }
        try { if (@(Get-ChildItem -LiteralPath $p -Force -ErrorAction SilentlyContinue).Count -eq 0) { Remove-Item -LiteralPath $p -Force -ErrorAction Stop } } catch { }
        $res.Freed += [double]$r.Freed
        if (-not (Test-Path -LiteralPath $p)) { $res.Deleted += $p }
        Add-Action 'Orphaned game folder' ('Deleted orphaned folder ' + $p + ' (' + (Format-Bytes $r.Freed) + ')') 'Cannot be undone (deleted folders are not restorable). Reinstall the game from its launcher.'
    }
    if (Test-Path -LiteralPath $main) { $res.Message = 'Some files were in use and were left. Close the game and its launcher, then try again.'; return $res }
    $left = @($extra | Where-Object { Test-Path -LiteralPath $_ })
    $res.Ok = $true
    $res.Message = 'Folder deleted.'
    if ($left.Count) { $res.Message += (' Could not delete: ' + ($left -join ', ')) }
    return $res
}


# ---------------------------------------------------------------------
#  Running an app's own uninstaller
# ---------------------------------------------------------------------
# Splits a command line into the program and its arguments. Handles a quoted
# path, and an unquoted path with spaces ("C:\Program Files\X\unins000.exe /S").
function Split-CommandLine([string]$Command) {
    $c = [Environment]::ExpandEnvironmentVariables(([string]$Command).Trim())
    if (-not $c) { return $null }
    if ($c.StartsWith('"')) {
        $end = $c.IndexOf('"', 1)
        if ($end -lt 0) { return [pscustomobject]@{ File = $c.Trim('"'); Arguments = '' } }
        return [pscustomobject]@{ File = $c.Substring(1, $end - 1); Arguments = $c.Substring($end + 1).Trim() }
    }
    $m = [regex]::Match($c, '^(.+?\.(exe|cmd|bat|com))(\s+(.*))?$', 'IgnoreCase')
    if ($m.Success) { return [pscustomobject]@{ File = $m.Groups[1].Value.Trim(); Arguments = $m.Groups[4].Value.Trim() } }
    $sp = $c.IndexOf(' ')
    if ($sp -lt 0) { return [pscustomobject]@{ File = $c; Arguments = '' } }
    return [pscustomobject]@{ File = $c.Substring(0, $sp); Arguments = $c.Substring($sp + 1).Trim() }
}

# MsiExec "/I{GUID}" (install / repair) becomes "/X{GUID}" (uninstall), and
# /norestart is added so Windows never restarts in the middle of the list.
function ConvertTo-MsiUninstallArgs([string]$Arguments) {
    $a = ([string]$Arguments).Trim()
    $a = [regex]::Replace($a, '(?i)(^|\s)[/-]I\s*(\{[0-9A-F\-]{36}\})', '$1/X$2')
    $a = [regex]::Replace($a, '(?i)(^|\s)[/-]X\s+(\{[0-9A-F\-]{36}\})', '$1/X$2')
    if ($a -notmatch '(?i)(^|\s)/norestart\b') { $a = ($a + ' /norestart').Trim() }
    return $a
}

# The command to run for one app: QuietUninstallString if present, else
# UninstallString. Returns File / Arguments / Source / IsMsi, or $null.
function Get-UninstallCommand($App) {
    if ([string]$App.Source -eq 'Riot') { return (New-RiotUninstallCommand ([string]$App.RiotClientPath) ([string]$App.RiotProduct) ([string]$App.RiotPatchline)) }
    $src = 'quiet'
    $cmd = [string]$App.QuietUninstallString
    if (-not $cmd.Trim()) { $cmd = [string]$App.UninstallString; $src = 'normal' }
    $p = Split-CommandLine $cmd
    if (-not $p -or -not $p.File) { return $null }
    $isMsi = ((Split-Path -Leaf $p.File) -match '^msiexec(\.exe)?$')
    $args2 = $p.Arguments
    if ($isMsi) { $args2 = ConvertTo-MsiUninstallArgs $args2 }
    return [pscustomobject]@{ File = $p.File; Arguments = $args2; Source = $src; IsMsi = $isMsi }
}

# Kept separate so tests never start a real uninstaller.
function Start-UninstallProcess([string]$File, [string]$Arguments) {
    if ($Arguments) { return (Start-Process -FilePath $File -ArgumentList $Arguments -PassThru -ErrorAction Stop) }
    return (Start-Process -FilePath $File -PassThru -ErrorAction Stop)
}

# Text menu: press S to stop waiting for the current app. (The window version replaces this.)
function Test-UninstallSkipRequested {
    try {
        while ([Console]::KeyAvailable) { $k = [Console]::ReadKey($true); if ($k.Key -eq 'S') { return $true } }
    } catch { }
    return $false
}
# Text menu: never asked to stop. (The window version's "Stop after this app" replaces this.)
function Test-UninstallAbortRequested { return $false }
# Progress for one app. (The window version replaces this.)
function Set-UninstallProgress([int]$Index, [string]$State, [string]$Detail) { }

# Waits for an uninstaller. Returns 'exited', 'timeout' or 'skipped'.
# The uninstaller itself is never killed.
function Wait-UninstallProcess($Proc, [int]$TimeoutSec) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        $exited = $false
        try { $exited = [bool]$Proc.HasExited } catch { $exited = $true }
        if ($exited) { return 'exited' }
        if (Test-UninstallSkipRequested) { return 'skipped' }
        if ($sw.Elapsed.TotalSeconds -ge $TimeoutSec) { return 'timeout' }
        Start-Sleep -Milliseconds 400
    }
}

function Test-StorePackageInstalled([string]$PackageName) {
    try { return (@(Get-AppxPackage -Name $PackageName -ErrorAction Stop).Count -gt 0) } catch { return $false }
}

# True while the app still shows as installed.
function Test-AppStillInstalled($App) {
    if ([string]$App.Source -eq $global:TK.OrphanSource) { return [bool](Test-Path -LiteralPath $App.InstallLocation) }
    if ([string]$App.Source -eq 'Riot') { return [bool]($App.RiotSettingsFile -and (Test-Path -LiteralPath $App.RiotSettingsFile)) }
    if ($App.Kind -eq 'Desktop') { return (Test-RegKeyExists $App.KeyPath) }
    if ($App.Kind -eq 'Store') { return (Test-StorePackageInstalled $App.PackageName) }
    return $false
}

function Remove-StoreApp($App) {
    if ($App.Kind -eq 'Store') { Remove-AppxPackage -Package $App.PackageFullName -ErrorAction Stop }
    else { Remove-AppxProvisionedPackage -Online -PackageName $App.PackageFullName -ErrorAction Stop | Out-Null }
}

function Get-FreeSpaceNow {
    try { return Get-SystemDriveFree } catch { return $null }
}

# Uninstalls ONE app. Returns a result row (Status: removed, skipped, failed,
# cancelled, timeout). Never kills an uninstaller.
function Invoke-AppUninstallOne($App) {
    $r = [pscustomobject]@{
        App = $App; Name = $App.Name; Version = $App.Version; Publisher = $App.Publisher
        Status = 'failed'; Message = ''; ExitCode = $null; FreeChange = $null; Time = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    }
    $pr = Get-AppProtection $App
    if ($pr) { $r.Status = 'skipped'; $r.Message = ('Protected: ' + $pr.Reason); return $r }
    $admin = $false
    try { $admin = Test-IsAdmin } catch { }
    if ($App.NeedsAdmin -and -not $admin) {
        $r.Status = 'skipped'
        $r.Message = 'Skipped: this app is installed for all users, so removing it needs administrator rights. Choose Restart as admin (Windows will ask once) and try again.'
        return $r
    }
    $free0 = Get-FreeSpaceNow
    if ([string]$App.Source -eq $global:TK.OrphanSource) {
        $o = Remove-OrphanedFolder $App
        $r.FreeChange = [double]$o.Freed
        if ($o.Ok) { $r.Status = 'removed'; $r.Message = $o.Message } elseif ($o.Message -like 'Refused*') { $r.Status = 'skipped'; $r.Message = $o.Message } else { $r.Status = 'failed'; $r.Message = $o.Message }
        return $r
    }
    if ($App.Kind -like 'Store*') {
        try { Remove-StoreApp $App; $r.Status = 'removed'; $r.Message = 'Removed.' }
        catch { $r.Status = 'failed'; $r.Message = ('Windows would not remove it: ' + (([string]$_.Exception.Message) -split "`r?`n")[0]) }
    } else {
        $cmd = Get-UninstallCommand $App
        if (-not $cmd) { $r.Message = 'This app has no uninstall command.'; return $r }
        $guard = Test-RiotUninstallGuard $App $cmd
        if ($guard) { $r.Status = 'skipped'; $r.Message = $guard; return $r }
        $proc = $null
        try { $proc = Start-UninstallProcess $cmd.File $cmd.Arguments }
        catch { $r.Message = ('Its uninstaller could not be started: ' + (([string]$_.Exception.Message) -split "`r?`n")[0]); return $r }
        $w = Wait-UninstallProcess $proc ([int]$global:TK.UninstallTimeoutSec)
        if ($w -eq 'skipped') { $r.Status = 'skipped'; $r.Message = 'Skipped: stopped waiting for its uninstaller. If its window is still open, finish or close it yourself.'; return $r }
        if ($w -eq 'timeout') { $r.Status = 'timeout'; $r.Message = ('Still running after ' + [int]($global:TK.UninstallTimeoutSec / 60) + ' minutes, so the toolkit moved on. If its window is still open, finish or close it yourself.'); return $r }
        try { $r.ExitCode = [int]$proc.ExitCode } catch { }
        if ($r.ExitCode -in @(1602, 1223)) { $r.Status = 'cancelled'; $r.Message = 'Cancelled in the uninstaller. Nothing was removed.'; return $r }
        # Some uninstallers start a second copy and close at once: give the app time to disappear.
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $still = Test-AppStillInstalled $App
        while ($still -and $sw.Elapsed.TotalSeconds -lt [int]$global:TK.UninstallSettleSec) {
            if (Test-UninstallSkipRequested) { break }
            Start-Sleep -Milliseconds 1000
            $still = Test-AppStillInstalled $App
        }
        if ($still) {
            $r.Status = 'failed'
            $r.Message = 'The uninstaller closed, but the app is still installed. It may have been cancelled, or it needs a restart to finish.'
            if ($null -ne $r.ExitCode -and $r.ExitCode -ne 0) { $r.Message += (' (exit code ' + $r.ExitCode + ')') }
            return $r
        }
        $r.Status = 'removed'; $r.Message = 'Removed.'
        if ($r.ExitCode -eq 3010 -or $r.ExitCode -eq 1641) { $r.Message = 'Removed. Restart the PC to finish.' }
    }
    if ($r.Status -eq 'removed') {
        $free1 = Get-FreeSpaceNow
        if ($null -ne $free0 -and $null -ne $free1) { $r.FreeChange = [double]$free1 - [double]$free0 }
    }
    return $r
}

# ---------------------------------------------------------------------
#  Leftovers (only things that clearly belong to the removed app)
# ---------------------------------------------------------------------
$global:TK.LeftoverNameDeny = '^(microsoft|windows|microsoft corporation|common files|package cache|packages|programs|temp|tmp|installer|installers|cache|caches|data|logs?|config|settings|users?|default|public|google|mozilla|apple|intel|nvidia|amd|realtek|classes|policies|wow6432node|clients|uninstall information|windowsapps|app|apps|application data|software|games|setup|update|updater|tools|plugins?|shared|system|system32|crashdumps|crashpad|d3dscache|downloaded installations|the)$'

# Game worlds and saves are never offered as leftovers: a folder is refused if
# its path or one of its direct subfolders looks like game data.
# Checked for every removed app, together with PathNeverTouch (wallpaper etc.).
$global:TK.LeftoverGameDataPath = '(^|[\\/])(\.minecraft|minecraft[^\\/]*|mojang[^\\/]*|com\.mojang|saves|saved ?games|savegames?|my games|worlds|steamapps|wallpaper[^\\/]*)([\\/]|$)'
$global:TK.LeftoverGameDataChild = '^(saves|saved ?games|savegames?|my games|worlds|com\.mojang|\.minecraft|resourcepacks|steamapps)$'
function Test-LooksLikeGameData([string]$Path) {
    if (-not $Path) { return $true }
    if ($Path -match $global:TK.LeftoverGameDataPath) { return $true }
    if ($Path -match $global:TK.PathNeverTouch) { return $true }
    $kids = @()
    try { if (Test-Path -LiteralPath $Path -PathType Container) { $kids = @([IO.Directory]::GetDirectories($Path)) } } catch { }
    foreach ($c in $kids) { if ((Split-Path -Leaf $c) -match $global:TK.LeftoverGameDataChild) { return $true } }
    return $false
}

# "Audacity 3.4.2 (64-bit)" -> "Audacity".
function Get-AppCleanName([string]$Name) {
    $n = [string]$Name
    $n = $n -replace '\((x64|x86|64-bit|32-bit|64 bit|32 bit|amd64|arm64)\)', ''
    $n = $n -replace '\b(x64|x86|amd64|arm64|64-bit|32-bit)\b', ''
    $n = $n -replace '\s+-\s+[a-z]{2}-[a-z]{2}\b', ''
    $n = $n -replace '\b(version|ver\.?|v)\s*\d[\w.\-]*', ''
    $n = $n -replace '\s\d+(\.\d+)+[\w\-]*', ''
    $n = $n -replace '\s+\d{4}$', ''
    $n = $n -replace '[\\/:*?"<>|]', ''
    return ($n -replace '\s{2,}', ' ').Trim(' ', '-', '.', ',')
}

# "Example Software, Inc." -> "Example Software".
function Get-PublisherCleanName([string]$Publisher) {
    $p = [string]$Publisher
    for ($i = 0; $i -lt 3; $i++) { $p = $p -replace '[,\s]+(Inc|LLC|L\.L\.C|Ltd|Limited|Corp|Corporation|Co|Company|GmbH|AG|S\.A|SA|SAS|B\.V|BV|Pty|Srl|s\.r\.o|Oy|AB|ApS|KK|Software Foundation)\.?$', '' }
    $p = $p -replace '[\\/:*?"<>|]', ''
    return $p.Trim(' ', '.', ',')
}

function Test-LeftoverName([string]$Name, [int]$Min = 4) {
    if (-not $Name -or $Name.Length -lt $Min) { return $false }
    return ($Name -notmatch $global:TK.LeftoverNameDeny)
}

function Get-LeftoverFolderRoots {
    $out = @()
    foreach ($r in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:APPDATA, $env:LOCALAPPDATA)) { if ($r -and $out -notcontains $r) { $out += $r } }
    if ($env:LOCALAPPDATA) { $out += (Join-Path $env:LOCALAPPDATA 'Programs') }
    return $out
}

# True if $Path is $Other or inside it.
function Test-PathUnder([string]$Path, [string]$Other) {
    if (-not $Path -or -not $Other) { return $false }
    $a = $Path.TrimEnd('\', '/'); $b = $Other.TrimEnd('\', '/')
    return ($a -ieq $b -or $a.StartsWith($b + '\', [StringComparison]::OrdinalIgnoreCase) -or $a.StartsWith($b + '/', [StringComparison]::OrdinalIgnoreCase))
}

# Leftover candidates for one removed app. $Others = the apps still installed.
# Conservative: exact folder names only, never a publisher folder shared with
# another installed app, never a protected or never-touch path, never a folder
# holding (or inside) another app's install folder.
function Find-AppLeftovers($App, $Others) {
    $items = New-Object System.Collections.ArrayList
    if ($App.Kind -eq 'Store' -and $App.PackageFamilyName) {
        # The Store app's own data folder (same rule as the preinstalled-app removal).
        $d = Get-AppxLeftoverPath $App.PackageName $App.PackageFamilyName
        if ($d -and (Test-Path -LiteralPath $d) -and -not (Test-IsReparsePoint $d) -and -not (Test-IsProtectedPath $d) -and $d -notmatch $global:TK.PathNeverTouch -and -not (Test-LooksLikeGameData $d)) {
            $m = Measure-FolderFast $d
            [void]$items.Add([pscustomobject]@{ AppName = $App.Name; Kind = 'Folder'; Path = $d; Bytes = [double]$m.Bytes; Strong = $true; Reason = 'Its app data folder' })
        }
        return @($items)
    }
    if ($App.Kind -ne 'Desktop') { return @() }
    if ([string]$App.Source -eq $global:TK.OrphanSource) { return @() }
    $riot = Get-RiotProductOfApp $App
    if ($riot) { return @(Find-RiotLeftovers $App $riot) }
    $name = Get-AppCleanName $App.Name
    $pub = Get-PublisherCleanName $App.Publisher
    $others = @($Others | Where-Object { $_ -and $_.Id -ne $App.Id })
    $otherNames = @($others | ForEach-Object { (Get-AppCleanName $_.Name).ToLower() })
    $otherPubs = @($others | ForEach-Object { (Get-PublisherCleanName $_.Publisher).ToLower(); ([string]$_.Publisher).Trim().ToLower() } | Where-Object { $_ })
    $otherLocs = @($others | ForEach-Object { [string]$_.InstallLocation } | Where-Object { $_ })
    $nameShared = $otherNames -contains $name.ToLower()
    $pubShared = (-not $pub) -or ($otherPubs -contains $pub.ToLower()) -or ($otherNames -contains $pub.ToLower())
    $seen = @{}

    $addFolder = {
        param([string]$Path, [bool]$Strong, [string]$Why)
        if (-not $Path) { return }
        $k = $Path.TrimEnd('\').ToLower()
        if ($seen.ContainsKey($k)) { return }
        if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return }
        if (Test-IsReparsePoint $Path) { return }
        if (Test-IsProtectedPath $Path) { return }
        if ($Path -match $global:TK.PathNeverTouch) { return }
        if (Test-LooksLikeGameData $Path) { return }
        foreach ($ol in $otherLocs) { if ((Test-PathUnder $ol $Path) -or (Test-PathUnder $Path $ol)) { return } }
        $leaf = (Split-Path -Leaf $Path.TrimEnd('\')).ToLower()
        if ($leaf -ne $name.ToLower() -and $otherNames -contains $leaf) { return }
        $seen[$k] = $true
        $m = Measure-FolderFast $Path
        [void]$items.Add([pscustomobject]@{ AppName = $App.Name; Kind = 'Folder'; Path = $Path.TrimEnd('\'); Bytes = [double]$m.Bytes; Strong = $Strong; Reason = $Why })
    }
    $addReg = {
        param([string]$Key, [bool]$Strong, [string]$Why)
        $k = $Key.ToLower()
        if ($seen.ContainsKey($k)) { return }
        if (-not (Test-RegKeyExists $Key)) { return }
        $seen[$k] = $true
        [void]$items.Add([pscustomobject]@{ AppName = $App.Name; Kind = 'Registry'; Path = $Key; Bytes = [double]0; Strong = $Strong; Reason = $Why })
    }

    if ($App.InstallLocation) {
        # A folder named after a publisher that other installed apps share is never offered.
        # Same for a generic folder name (for example "Common Files").
        $il = (Split-Path -Leaf $App.InstallLocation.TrimEnd('\', '/')).ToLower()
        $ownPubs = @($pub.ToLower(), ([string]$App.Publisher).Trim().ToLower()) | Where-Object { $_ }
        $isPubFolder = ($ownPubs -contains $il) -or ($otherPubs -contains $il)
        if (-not ($isPubFolder -and $pubShared) -and -not ($otherPubs -contains $il) -and (Test-LeftoverName $il 2)) { & $addFolder $App.InstallLocation $true 'Its install folder' }
    }
    $names = @()
    if (-not $nameShared -and (Test-LeftoverName $name 3)) { $names += $name; if ($name -match '\s') { $names += ($name -replace '\s', '') } }
    foreach ($root in @(Get-LeftoverFolderRoots)) {
        foreach ($n in $names) {
            if ($n.Length -ge 4) { & $addFolder (Join-Path $root $n) $true 'Folder named after the app' }
            if ($pub -and (Test-LeftoverName $pub 3) -and $pub -ine $n) { & $addFolder (Join-Path (Join-Path $root $pub) $n) $true 'Folder named after the publisher and app' }
        }
        if (-not $pubShared -and $names.Count -gt 0 -and (Test-LeftoverName $pub 4) -and $pub -ine $name) {
            $pf = Join-Path $root $pub
            # Only when no subfolder is named after another installed app.
            $clash = $false
            foreach ($d in @(Get-ChildItem -LiteralPath $pf -Directory -Force -ErrorAction SilentlyContinue)) { if ($otherNames -contains $d.Name.ToLower()) { $clash = $true; break } }
            if (-not $clash) { & $addFolder $pf $false 'Publisher folder (no other installed app is from this publisher)' }
        }
    }
    # Registry
    if ($App.KeyPath) { & $addReg $App.KeyPath $true 'Its entry in the Windows uninstall list' }
    foreach ($n in $names) {
        foreach ($hive in @('HKCU:\Software', 'HKLM:\SOFTWARE', 'HKLM:\SOFTWARE\WOW6432Node')) {
            if ($pub -and (Test-LeftoverName $pub 3) -and $pub -ine $n) { & $addReg ($hive + '\' + $pub + '\' + $n) $true 'Settings key under the publisher' }
            if ($n.Length -ge 5) { & $addReg ($hive + '\' + $n) $false 'Settings key named after the app' }
        }
    }
    return @($items)
}

# Riot game leftovers: ONLY its own install folder (if still there), its
# Metadata\<id>.<patchline> folder and its uninstall-list entry. Never
# C:\Riot Games, the Riot Client, League/TFT, shared ProgramData\Riot Games
# files, saves or wallpaper.
function Find-RiotLeftovers($App, $Riot, $Guard = $null) {
    $items = New-Object System.Collections.ArrayList
    if ($null -eq $Guard) { $Guard = Get-RiotGuardPaths }
    if (-not (Test-RiotId $Riot.Id)) { return @() }
    if ($Riot.Id -in @('league_of_legends', 'teamfighttactics', 'riot_client')) { return @() }
    $ok = {
        param([string]$P)
        if (-not $P -or -not (Test-Path -LiteralPath $P -PathType Container)) { return $false }
        if (Test-IsReparsePoint $P) { return $false }
        if ($P -match (Get-GameRootNeverTouch)) { return $false }
        if (Invoke-WithGameRootNeverTouch { (Test-IsProtectedPath $P) -or (Test-LooksLikeGameData $P) }) { return $false }
        foreach ($l in @($Guard.League) + @($Guard.Client)) { if (Test-PathOverlap $P $l) { return $false } }
        foreach ($e in @($Guard.Exact)) { if (Test-PathUnder $e $P) { return $false } }
        return $true
    }
    $loc = ConvertFrom-RiotPath ([string]$App.InstallLocation)
    if ($loc -and (& $ok $loc)) {
        $m = Measure-FolderFast $loc
        [void]$items.Add([pscustomobject]@{ AppName = $App.Name; Kind = 'Folder'; Path = $loc; Bytes = [double]$m.Bytes; Strong = $true; Reason = 'Its install folder'; GameRoot = $true; IsMetadata = $false })
    }
    $meta = Get-RiotMetadataRoot
    if ($meta -and $Riot.Patchline -and (Test-RiotId $Riot.Patchline)) {
        $md = Join-Path $meta ($Riot.Id + '.' + $Riot.Patchline)
        if ((& $ok $md) -and (Split-Path -Leaf $md) -ceq ($Riot.Id + '.' + $Riot.Patchline)) {
            $m = Measure-FolderFast $md
            [void]$items.Add([pscustomobject]@{ AppName = $App.Name; Kind = 'Folder'; Path = $md; Bytes = [double]$m.Bytes; Strong = $true; Reason = 'Its Riot Client data folder (' + $Riot.Id + '.' + $Riot.Patchline + ')'; GameRoot = $true; IsMetadata = $true })
        }
    }
    if ($App.KeyPath -and (Test-RegKeyExists $App.KeyPath)) {
        [void]$items.Add([pscustomobject]@{ AppName = $App.Name; Kind = 'Registry'; Path = $App.KeyPath; Bytes = [double]0; Strong = $true; Reason = 'Its entry in the Windows uninstall list' })
    }
    return @($items)
}

# Bytes of the ticked rows, not counting a folder inside another ticked folder.
function Get-LeftoverSelectedBytes($Items) {
    $sel = @($Items | Where-Object { $_.Kind -eq 'Folder' })
    $sum = [double]0
    foreach ($i in $sel) {
        $inner = $false
        foreach ($o in $sel) { if ($o -ne $i -and $i.Path -ne $o.Path -and (Test-PathUnder $i.Path $o.Path)) { $inner = $true; break } }
        if (-not $inner) { $sum += [double]$i.Bytes }
    }
    return $sum
}

function Get-RegLeftoverFileName([int]$N, [string]$Key) {
    $safe = ($Key -replace '^(HKLM|HKCU):\\', '$1-' -replace '[\\/:*?"<>| ]+', '_')
    if ($safe.Length -gt 80) { $safe = $safe.Substring(0, 80) }
    return ('{0:D2}-{1}.reg' -f $N, $safe)
}

# Deletes the ticked leftovers. Folders are deleted for good (not restorable).
# Registry keys are exported to <job>\removed-apps-registry\*.reg first and an
# undo record is saved, so Undo can import them back.
function Remove-AppLeftovers($Items) {
    $res = [pscustomobject]@{ Freed = [double]0; Deleted = @(); Failed = @(); RegFiles = @() }
    $rg = $null
    $admin = $false
    try { $admin = Test-IsAdmin } catch { }
    $n = 0
    foreach ($it in @($Items)) {
        if ($it.Kind -eq 'Folder') {
            if (-not (Test-Path -LiteralPath $it.Path)) { continue }
            if ($it.GameRoot) {
                # Riot game folder / Metadata folder: the hard orphan guard, checked now.
                $gw = Test-OrphanFolderGuard $it.Path ([bool]$it.IsMetadata)
                if ($gw) { $res.Failed += ($it.Path + ' (protected: ' + $gw + ')'); continue }
            }
            elseif ((Test-IsProtectedPath $it.Path) -or $it.Path -match $global:TK.PathNeverTouch -or (Test-LooksLikeGameData $it.Path)) { $res.Failed += ($it.Path + ' (protected)'); continue }
            if (-not $rg) { $rg = Get-RiotGuardPaths }
            $hitRiot = $false
            foreach ($l in @($rg.League) + @($rg.Client)) { if (Test-PathOverlap $it.Path $l) { $hitRiot = $true } }
            foreach ($e in @($rg.Exact)) { if (Test-PathUnder $e $it.Path) { $hitRiot = $true } }
            if ($hitRiot) { $res.Failed += ($it.Path + ' (protected: League / Riot Client / shared Riot folder)'); continue }
            if ($it.GameRoot) { $r = Invoke-WithGameRootNeverTouch { Remove-FolderContents $it.Path '*' $true } } else { $r = Remove-FolderContents $it.Path '*' $true }
            try { if (@(Get-ChildItem -LiteralPath $it.Path -Force -ErrorAction SilentlyContinue).Count -eq 0) { Remove-Item -LiteralPath $it.Path -Force -ErrorAction Stop } } catch { }
            $res.Freed += [double]$r.Freed
            if (Test-Path -LiteralPath $it.Path) { $res.Failed += ($it.Path + ' (some files were in use and were left)') } else { $res.Deleted += $it.Path }
            Add-Action 'App leftovers' ('Deleted leftover folder ' + $it.Path + ' (' + (Format-Bytes $r.Freed) + ')') 'Cannot be undone (deleted folders are not restorable).'
        }
        elseif ($it.Kind -eq 'Registry') {
            if ($it.Path -like 'HKLM:*' -and -not $admin) { $res.Failed += ($it.Path + ' (needs administrator rights)'); continue }
            if (-not (Test-RegKeyExists $it.Path)) { continue }
            $n++
            $dir = Join-Path $global:TK.Session 'removed-apps-registry'
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            $file = Join-Path $dir (Get-RegLeftoverFileName $n $it.Path)
            while (Test-Path -LiteralPath $file) { $n++; $file = Join-Path $dir (Get-RegLeftoverFileName $n $it.Path) }
            $ex = Invoke-RegExe @('export', (ConvertTo-RegExePath $it.Path), $file, '/y')
            if ($ex.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $file) -or (Get-Item -LiteralPath $file).Length -le 0) {
                $res.Failed += ($it.Path + ' (left in place: the .reg backup could not be saved)'); continue
            }
            $entry = [pscustomobject]@{ Type = 'RegistryKeyRestore'; Label = ('Registry leftover of ' + $it.AppName + ': ' + $it.Path); Key = $it.Path; RegFile = $file }
            try { Add-UndoEntry $entry } catch { $res.Failed += ($it.Path + ' (left in place: ' + $_.Exception.Message + ')'); continue }
            try { Remove-RegKeyTree $it.Path; $res.Deleted += $it.Path; $res.RegFiles += $file }
            catch { Remove-UndoEntryById $entry.Id; $res.Failed += ($it.Path + ' (' + $_.Exception.Message + ')'); continue }
            Add-Action 'App leftovers' ('Deleted leftover registry key ' + $it.Path) ('Undo imports it back from ' + (Split-Path -Leaf $file) + ' (saved in the report folder).')
        }
    }
    if ($res.Freed -gt 0) { Add-FreedBytes 'App leftovers' $res.Freed }
    return $res
}

# Text menu chooser. Returns the chosen rows. (The window version replaces this.)
function Select-UninstallLeftovers($Items) {
    Write-Host ''
    $nApps = @(@($Items) | ForEach-Object { [string]$_.AppName } | Select-Object -Unique).Count
    $nLeft = @($Items).Count
    $head = 'This leftover belongs to '
    if ($nLeft -ne 1) { $head = 'These ' + $nLeft + ' leftovers belong to ' }
    Write-Info ($head + (Select-Plural $nApps 'the removed app' 'the removed apps') + ' (* = clearly theirs, ticked):')
    for ($i = 0; $i -lt @($Items).Count; $i++) {
        $it = $Items[$i]
        $mark = ' '; if ($it.Strong) { $mark = '*' }
        $sz = ''; if ($it.Kind -eq 'Folder') { $sz = Format-Bytes $it.Bytes }
        Write-Info ('{0,3}.{1} {2,10}  {3}  ({4}; {5})' -f ($i + 1), $mark, $sz, $it.Path, $it.AppName, $it.Reason)
    }
    Write-Info 'Deleted folders can''t be restored. Registry keys are saved to a .reg file in the report folder first, so Undo can put them back.'
    $a = ([string](Read-Host '  Enter = delete the * ones, N = keep everything, or type numbers (e.g. 1,3)')).Trim()
    if ($a -match '^[Nn]') { return @() }
    if (-not $a) { return @($Items | Where-Object { $_.Strong }) }
    $nums = @(ConvertFrom-NumberList $a)
    $out = @()
    foreach ($n in $nums) { if ($n -ge 1 -and $n -le @($Items).Count) { $out += $Items[$n - 1] } }
    return $out
}

# ---------------------------------------------------------------------
#  Removed-apps record and report
# ---------------------------------------------------------------------
function Get-RemovedAppsFile { if (-not $global:TK.Session) { return $null }; return (Join-Path $global:TK.Session 'removed-apps.json') }

function Save-RemovedApp($Result, [double]$LeftoverBytes = 0) {
    $f = Get-RemovedAppsFile
    if (-not $f) { return }
    $a = $Result.App
    $list = @(Read-Json $f)
    $hint = 'its maker''s website'
    if ([string]$a.Source -eq $global:TK.OrphanSource) { $hint = [string]$a.OrphanLauncher }
    elseif ($a.Kind -like 'Store*') { $hint = 'the Microsoft Store' }
    elseif ($a.URLInfoAbout) { $hint = [string]$a.URLInfoAbout }
    elseif ($a.HelpLink) { $hint = [string]$a.HelpLink }
    $list += [pscustomobject]@{
        Name = $a.Name; Version = $a.Version; Publisher = $a.Publisher; Kind = $a.Kind; Scope = $a.Scope
        Type = $(if ([string]$a.Source -eq $global:TK.OrphanSource) { 'orphaned folder' } else { 'app' }); Path = $(if ([string]$a.Source -eq $global:TK.OrphanSource) { [string]$a.InstallLocation } else { '' })
        UninstalledAt = $Result.Time; URLInfoAbout = $a.URLInfoAbout; HelpLink = $a.HelpLink; ReinstallFrom = $hint
        SizeBytes = [double]$a.Bytes; FreeChangeBytes = $Result.FreeChange; LeftoverBytes = $LeftoverBytes; Note = $Result.Message
    }
    Save-Json $list $f
    if ([string]$a.Source -eq $global:TK.OrphanSource) { Add-Action 'Uninstall' ('Deleted orphaned game folder of ' + $a.Name + ' (' + $a.InstallLocation + ')') ('Cannot be undone. Reinstall it from ' + $hint + '.'); return }
    Add-Action 'Uninstall' ('Uninstalled ' + $a.Name + $(if ($a.Version) { ' ' + $a.Version } else { '' })) ('Cannot be undone. Reinstall it from ' + $hint + '.')
}

# Adds the deleted leftover bytes to the apps just recorded.
function Update-RemovedAppLeftovers([hashtable]$PerApp) {
    $f = Get-RemovedAppsFile
    if (-not $f) { return }
    $list = @(Read-Json $f)
    for ($i = $list.Count - 1; $i -ge 0; $i--) {
        $n = [string]$list[$i].Name
        if ($PerApp.ContainsKey($n)) { $list[$i].LeftoverBytes = [double]$PerApp[$n]; $PerApp.Remove($n) }
    }
    Save-Json $list $f
}

function Get-RemovedAppsHtml([string]$Session = $global:TK.Session) {
    if (-not $Session) { return '' }
    $list = @(Read-Json (Join-Path $Session 'removed-apps.json'))
    if ($list.Count -eq 0) { return '' }
    $rows = @()
    $tot = [double]0; $left = [double]0
    foreach ($r in $list) {
        $freed = ''
        if ($null -ne $r.FreeChangeBytes -and [double]$r.FreeChangeBytes -gt 0) { $freed = Format-Bytes ([double]$r.FreeChangeBytes); $tot += [double]$r.FreeChangeBytes }
        elseif ([double]$r.SizeBytes -gt 0) { $freed = 'about ' + (Format-Bytes ([double]$r.SizeBytes)); $tot += [double]$r.SizeBytes }
        $left += [double]$r.LeftoverBytes
        $re = [string]$r.ReinstallFrom
        if ($re -match '^https?://') { $re = '<!raw><a href="' + (ConvertTo-HtmlText $re) + '">' + (ConvertTo-HtmlText $re) + '</a>' }
        $nm = [string]$r.Name
        if ([string]$r.Type -eq 'orphaned folder') { $nm += ' (orphaned folder, deleted directly)' }
        $rows += ,@($nm, $r.Version, $r.Publisher, $r.UninstalledAt, $freed, $re)
    }
    $b = '<h2>Removed apps</h2>'
    $b += '<p class="warn"><b>An uninstall can''t be undone.</b> To get an app back, reinstall it from the link in the table (Store apps: from the Microsoft Store). The list is also saved as removed-apps.json in this report folder.</p>'
    $b += (Get-HtmlTable @('App', 'Version', 'Publisher', 'Uninstalled', 'Space freed', 'Reinstall from') $rows)
    $b += '<p>Space freed by the uninstalls: <b>' + (ConvertTo-HtmlText (Format-Bytes $tot)) + '</b>'
    if ($left -gt 0) { $b += '; leftover files deleted: <b>' + (ConvertTo-HtmlText (Format-Bytes $left)) + '</b>' }
    $b += '.</p>'
    $b += '<p class="note">"Space freed" is the measured change in free space while each app uninstalled (or the size the app listed, marked "about"). Deleted leftover folders can''t be restored. Leftover registry keys were saved as .reg files in the removed-apps-registry folder, and Undo puts them back.</p>'
    return $b
}

function New-RemovedAppsReport {
    $html = Get-RemovedAppsHtml
    if (-not $html) { return $null }
    $out = Join-Path $global:TK.Session 'removed-apps.html'
    (Get-HtmlPage ('Removed apps: ' + $env:COMPUTERNAME) ('<h1>Removed apps</h1><p class="sub">' + (ConvertTo-HtmlText ($env:COMPUTERNAME + ', ' + (Get-Date -Format 'yyyy-MM-dd HH:mm'))) + '</p>' + $html)) | Out-File -FilePath $out -Encoding utf8
    return $out
}

# ---------------------------------------------------------------------
#  The whole run (shared by the window and the text menu)
# ---------------------------------------------------------------------
# $Apps = the chosen rows; $All = every installed app (to keep leftovers safe).
function Invoke-Uninstaller($Apps, $All) {
    $out = [pscustomobject]@{ Results = @(); Removed = 0; Skipped = 0; Failed = 0; LeftoverFreed = [double]0; LeftoverFailed = @(); Report = $null; Stopped = $false }
    $todo = @($Apps | Where-Object { $_ })
    if ($todo.Count -eq 0) { return $out }
    $admin = $false
    try { $admin = Test-IsAdmin } catch { }
    if ($admin -and $global:TK.Session) {
        if (-not (Assert-SafetyNet)) { $out.Stopped = $true; return $out }
    }
    $removed = @()
    for ($i = 0; $i -lt $todo.Count; $i++) {
        if (Test-UninstallAbortRequested) {
            for ($j = $i; $j -lt $todo.Count; $j++) { Set-UninstallProgress $j 'skipped' 'Not started (you chose to stop).' }
            $out.Stopped = $true; break
        }
        $a = $todo[$i]
        Set-UninstallProgress $i 'running' 'Running its uninstaller. If a window opens, follow it.'
        Write-Info ('Uninstalling ' + $a.Name + '...')
        $r = Invoke-AppUninstallOne $a
        $out.Results += $r
        switch ($r.Status) {
            'removed' { $out.Removed++; $removed += $r; Save-RemovedApp $r 0; Write-Good ($a.Name + ': ' + $r.Message); Set-UninstallProgress $i 'done' $r.Message }
            'skipped' { $out.Skipped++; Write-Warn ($a.Name + ': ' + $r.Message); Set-UninstallProgress $i 'skipped' $r.Message }
            'timeout' { $out.Skipped++; Write-Warn ($a.Name + ': ' + $r.Message); Set-UninstallProgress $i 'skipped' $r.Message }
            'cancelled' { $out.Skipped++; Write-Warn ($a.Name + ': ' + $r.Message); Set-UninstallProgress $i 'skipped' $r.Message }
            default   { $out.Failed++; Write-Bad ($a.Name + ': ' + $r.Message); Set-UninstallProgress $i 'failed' $r.Message }
        }
    }
    # Leftovers of the removed apps, chosen in one go.
    $still = @($All | Where-Object { $rid = $_.Id; -not (@($removed | Where-Object { $_.App.Id -eq $rid }).Count) })
    $left = @()
    foreach ($r in $removed) { try { $left += @(Find-AppLeftovers $r.App $still) } catch { } }
    $perApp = @{}
    if ($left.Count -gt 0) {
        $pick = @(Select-UninstallLeftovers $left)
        if ($pick.Count -gt 0) {
            $lr = Remove-AppLeftovers $pick
            $out.LeftoverFreed = [double]$lr.Freed
            $out.LeftoverFailed = @($lr.Failed)
            foreach ($p in $pick) { if ($p.Kind -eq 'Folder' -and $lr.Deleted -contains $p.Path) { $perApp[$p.AppName] = [double]$perApp[$p.AppName] + [double]$p.Bytes } }
        }
    }
    if ($perApp.Count -gt 0) { Update-RemovedAppLeftovers $perApp }
    if ($removed.Count -gt 0) { try { $out.Report = New-RemovedAppsReport } catch { } }
    return $out
}

# ---------------------------------------------------------------------
#  Wording (shared by the window and the text menu). Singular and plural
#  are written out: "This app will be uninstalled", "These 3 apps will be
#  uninstalled", "Uninstall 1 app", "Uninstall 3 apps".
# ---------------------------------------------------------------------
function Get-UninstallConfirmTitle([int]$Count, [int]$Orphans = 0) {
    $apps = $Count - $Orphans
    if ($apps -le 0) { return (Select-Plural $Orphans 'Delete this orphaned folder?' 'Delete these orphaned folders?') }
    if ($Orphans -le 0) { return (Select-Plural $apps 'Uninstall this app?' 'Uninstall these apps?') }
    return ((Select-Plural $apps 'Uninstall this app' 'Uninstall these apps') + ' and ' + (Select-Plural $Orphans 'delete this orphaned folder?' 'delete these orphaned folders?'))
}

function Get-UninstallButtonText([int]$Count, [int]$Orphans = 0) {
    $apps = $Count - $Orphans
    if ($apps -le 0) { return ('Delete ' + (Format-Count $Orphans 'folder')) }
    if ($Orphans -le 0) { return ('Uninstall ' + (Format-Count $apps 'app')) }
    return ('Uninstall ' + (Format-Count $apps 'app') + ', delete ' + (Format-Count $Orphans 'folder'))
}

function Get-UninstallConfirmText([int]$Count, [int]$Orphans = 0, [bool]$IsAdmin = $false) {
    $apps = $Count - $Orphans
    $back = 'That can''t be undone; ' + (Select-Plural $Orphans 'the game can be reinstalled from its launcher.' 'the games can be reinstalled from their launchers.')
    if ($apps -le 0) {
        if ($Orphans -eq 1) { return ('This orphaned game folder will be deleted directly. No uninstaller runs, and there is no leftovers step. ' + $back) }
        return ('These ' + $Orphans + ' orphaned game folders will be deleted directly. No uninstaller runs, and there is no leftovers step. ' + $back)
    }
    if ($apps -eq 1) { $t = 'This app will be uninstalled with its own uninstaller. The uninstaller may open its own window: follow its steps. If it gets stuck, you can skip it.' }
    else { $t = 'These ' + $apps + ' apps will be uninstalled one at a time, each with its own uninstaller. Some uninstallers open their own window: follow its steps. If one gets stuck, you can skip it.' }
    if ($Orphans -eq 1) { $t += ' The orphaned folder is different: its files are deleted directly (no uninstaller runs). ' + $back }
    elseif ($Orphans -gt 1) { $t += ' The ' + $Orphans + ' orphaned folders are different: their files are deleted directly (no uninstaller runs). ' + $back }
    if ($IsAdmin) { $t += ' A restore point is made first.' }
    $t += ' Afterwards you choose which leftovers to delete.'
    return $t
}

# The red box under the confirm list.
function Get-UninstallConfirmWarning([int]$Count, [int]$Orphans = 0) {
    $apps = $Count - $Orphans
    if ($Orphans -le 0) {
        if ($apps -eq 1) { return 'An uninstall can''t be undone. To get this app back, you''d have to reinstall it. A list of removed apps with reinstall links is saved in the report folder.' }
        return 'An uninstall can''t be undone. To get these apps back, you''d have to reinstall them. A list of removed apps with reinstall links is saved in the report folder.'
    }
    $w = Select-Plural $Orphans 'The orphaned folder is deleted directly, with no uninstaller; reinstall the game from its launcher if you want it back.' 'Orphaned folders are deleted directly, with no uninstaller; reinstall the games from their launchers if you want them back.'
    if ($apps -le 0) { return ('This can''t be undone. ' + $w + ' A list of what was deleted is saved in the report folder.') }
    return ('This can''t be undone. ' + $w + ' A list of the removed apps and deleted folders is saved in the report folder.')
}

function Get-LeftoverDlgText($Items) {
    $n = @($Items).Count
    $apps = @(@($Items) | ForEach-Object { [string]$_.AppName } | Select-Object -Unique).Count
    $who = Select-Plural $apps 'the app you removed' 'the apps you removed'
    $own = Select-Plural $apps 'it' 'them'
    if ($n -eq 1) { $t = 'This item was left behind by ' + $who + '. It is ticked only if it clearly belongs to ' + $own + '; check it before ticking it.' }
    else { $t = 'These ' + $n + ' items were left behind by ' + $who + '. Only items that clearly belong to ' + $own + ' are ticked; check the others before ticking them.' }
    return ($t + ' Deleted folders can''t be restored. Registry keys are saved to a .reg file in the report folder first, so Undo can put them back.')
}

# "Removed: 1 app" style summary after a run.
function Get-UninstallDoneText($R) {
    $nl = [Environment]::NewLine
    if (-not $R) { return 'Nothing was uninstalled.' }
    $t = 'Removed: ' + (Format-Count ([int]$R.Removed) 'app') + '   Skipped: ' + [int]$R.Skipped + '   Failed: ' + [int]$R.Failed
    if ($R.Stopped) { $t += $nl + 'Stopped before the end, as you asked.' }
    foreach ($l in @($R.Lines)) { if ($l) { $t += $nl + [char]0x2022 + ' ' + $l } }
    if ([double]$R.LeftoverFreed -gt 0) { $t += $nl + $nl + 'Leftovers deleted: ' + (Format-Bytes $R.LeftoverFreed) + '. Deleted folders can''t be restored.' }
    if (@($R.LeftoverFailed | Where-Object { $_ }).Count -gt 0) { $t += $nl + 'Left in place: ' + (@($R.LeftoverFailed) -join '; ') }
    if ([int]$R.Removed -eq 1) { $t += $nl + $nl + 'An uninstall can''t be undone. The report lists the removed app and where to reinstall it.' }
    elseif ([int]$R.Removed -gt 1) { $t += $nl + $nl + 'An uninstall can''t be undone. The report lists each removed app and where to reinstall it.' }
    return $t
}

# ---------------------------------------------------------------------
#  Text menu
# ---------------------------------------------------------------------
function Show-UninstallMenu {
    Write-Title 'Uninstall apps'
    Write-Info 'Reading installed apps (this can take a minute)...'
    $all = @(Get-InstalledApps)
    $search = ''
    while ($true) {
        $shown = @(Select-AppList $all $search 'all')
        Write-Host ''
        $label = 'All apps'; if ($search) { $label = 'Apps matching "' + $search + '"' }
        Write-Info ($label + ' (' + $shown.Count + '), biggest first. Nothing is selected until you type a number.')
        for ($i = 0; $i -lt $all.Count; $i++) {
            $a = $all[$i]
            if ($shown -notcontains $a) { continue }
            $tag = ''
            if ($a.Protected) { $tag = '  [Protected: ' + $a.Protected + ']' }
            elseif ($a.NeedsAdmin -and -not (Test-IsAdmin)) { $tag = $global:TK.NeedsAdminTag }
            if (-not $a.Protected -and $a.Caution) { $tag += '  [note: lighting/macros may reset]' }
            if ([string]$a.Source -eq 'Riot') { $tag += '  [Riot game: removed through the Riot Client]' }
            if ([string]$a.Source -eq $global:TK.OrphanSource) { $tag += ('  [Orphaned folder: ' + $a.OrphanReason + '; last changed ' + $a.LastChanged + ']') }
            $sz = ''; if ([double]$a.Bytes -gt 0) { $sz = Format-Bytes $a.Bytes }
            Write-Info ('{0,4}. {1,10}  {2}  {3} {4}{5}' -f ($i + 1), $sz, $a.Name, $a.Version, $(if ($a.Publisher) { '(' + $a.Publisher + ')' } else { '' }), $tag)
        }
        $c = ([string](Read-Host '  Numbers to uninstall (e.g. 3,7), F = search, Enter = back')).Trim()
        if (-not $c) { return }
        if ($c -match '^[Ff]$') { $search = ([string](Read-Host '  Search for (Enter = show all)')).Trim(); continue }
        $pick = @()
        foreach ($n in @(ConvertFrom-NumberList $c)) {
            if ($n -lt 1 -or $n -gt $all.Count) { continue }
            $a = $all[$n - 1]
            if ($a.Protected) { Write-Warn ($a.Name + ' is protected (' + $a.ProtectedReason + ') and was not added.'); continue }
            if ($pick -notcontains $a) { $pick += $a }
        }
        if ($pick.Count -eq 0) { Write-Warn 'Nothing selected.'; continue }
        Write-Host ''
        $nOrph = @($pick | Where-Object { [string]$_.Source -eq $global:TK.OrphanSource }).Count
        $nApp = $pick.Count - $nOrph
        if ($nApp -eq 1) { Write-Info 'This app will be uninstalled with its own uninstaller:' }
        elseif ($nApp -gt 1) { Write-Info ('These ' + $nApp + ' apps will be uninstalled, one at a time, with their own uninstaller:') }
        if ($nOrph -eq 1) { Write-Info 'This orphaned folder will be deleted directly:' }
        elseif ($nOrph -gt 1) { Write-Info ('These ' + $nOrph + ' orphaned folders will be deleted directly:') }
        foreach ($a in $pick) {
            Write-Info ('  - ' + $a.Name + ' ' + $a.Version + $(if ([double]$a.Bytes -gt 0) { ' (' + (Format-Bytes $a.Bytes) + ')' } else { '' }))
            if ($a.Caution) { Write-Warn ('    Note: ' + $a.Caution) }
        }
        Write-Warn 'An uninstall CAN''T be undone. A list with reinstall links is saved in the report folder.'
        if ($nOrph -eq 1) { Write-Warn 'The orphaned folder is DELETED DIRECTLY (no uninstaller runs). This can''t be undone; reinstall the game from its launcher if you want it back.' }
        elseif ($nOrph -gt 1) { Write-Warn 'Orphaned folders are DELETED DIRECTLY (no uninstaller runs). This can''t be undone; reinstall the games from their launchers if you want them back.' }
        Write-Info 'Some uninstallers open their own window; follow it. Press S to stop waiting for the current one.'
        if (-not (Read-YesNo ((Get-UninstallConfirmTitle $pick.Count $nOrph).TrimEnd('?') + ' now?'))) { Write-Info 'Nothing was uninstalled.'; continue }
        $res = Invoke-Uninstaller $pick $all
        Write-Host ''
        Write-Info ('Removed: ' + (Format-Count ([int]$res.Removed) 'app') + '   Skipped: ' + [int]$res.Skipped + '   Failed: ' + [int]$res.Failed)
        if ($res.LeftoverFreed -gt 0) { Write-Info ('Leftover files deleted: ' + (Format-Bytes $res.LeftoverFreed)) }
        if ($res.Report) { Write-Info ('Report: ' + $res.Report) }
        return
    }
}

# =====================================================================
#  Old app data (added in 1.7.0)
#  Top-level folders in AppData, ProgramData and Program Files that no
#  installed or running program claims, untouched for 90+ days and 50 MB
#  or more. Nothing is ticked for you. AppData / ProgramData folders can be
#  sent to the Recycle Bin (never deleted outright); Program Files folders
#  are LIST ONLY in this version. Every guard is checked again right before
#  a folder is moved.
# =====================================================================
$global:TK.AppDataMinBytes = [double]50MB
$global:TK.AppDataMinDays = 90
$global:TK.AppDataMaxFiles = 200000
$global:TK.AppDataSource = 'Old app data'
# 1.7.0 b5: folders a non-admin can't delete. Most items a folder may hold
# before the delete-rights check gives up (and says Needs admin).
$global:TK.AppDataAclMaxItems = 50000
# Folder names that are never offered (vendors, Windows, browsers, Python,
# Minecraft, Discord and every game launcher). This PC's own never-touch
# lines are applied through PathNeverTouch.
$global:TK.AppDataDeny = '(?i)^(' + (@(
    'microsoft.*', 'windows.*', 'packages', 'package cache', 'nvidia.*', 'amd.*', 'ati technologies', 'intel.*', 'realtek.*',
    'google.*', 'chrome.*', 'chromium.*', 'edge.*', 'microsoftedge.*', 'mozilla.*', 'firefox.*', 'thunderbird.*', 'brave.*', 'bravesoftware.*', 'opera.*',
    'python.*', 'pip', 'pypa', 'pypoetry', '\.?minecraft.*', 'mojang.*', '.*discord.*',
    'riot.*', 'epic.*', 'unrealengine.*', 'unreal engine.*', 'steam.*', 'valve.*', 'battle\.net.*', 'blizzard.*',
    'ea', 'ea games', 'ea desktop', 'ea app', 'electronic arts.*', 'origin.*', 'ubisoft.*', 'uplay.*', 'gog.*', 'bsg.*', 'battlestate.*', 'escape from tarkov.*',
    'temp', 'tmp', 'programs', 'common files', 'windowsapps', 'modifiablewindowsapps', 'installer', 'crashdumps', 'd3dscache', 'comms',
    'connecteddevicesplatform', 'virtualstore', 'publishers', 'history', 'ssh', 'regid\..*', 'application data', 'reference assemblies', 'msbuild',
    'uninstall information', 'internet explorer', 'usoshared', 'usoprivate', 'softwaredistribution', 'dotnet', 'powershell', 'start menu', 'templates',
    'desktop', 'documents', 'favorites', 'iconcache.*', 'fontcache', 'placeholdertilelogofolder', 'peernetworking', 'identities', 'ssl', 'nuget', 'npm.*',
    'ruxim', 'pchealthcheck', 'windowspowershell', 'elevateddiagnostics'
) -join '|') + ')$'
$global:TK.AppDataSaveDir = '(?i)^(saved|savegames|saves|profiles)$'
# Words too common to say two names are alike.
$global:TK.AppDataCommonTokens = @('software', 'games', 'game', 'corporation', 'corp', 'systems', 'studio', 'studios', 'technologies', 'technology', 'group',
    'limited', 'update', 'updater', 'launcher', 'client', 'desktop', 'tools', 'tool', 'data', 'files', 'program', 'programs', 'apps', 'application',
    'service', 'services', 'helper', 'online', 'edition', 'media', 'player', 'windows', 'microsoft', 'free', 'plus', 'team', 'labs', 'interactive',
    'entertainment', 'digital', 'with', 'from', 'local', 'roaming', 'cache', 'common', 'shared', 'runtime', 'driver', 'drivers', 'setup', 'install', 'installer',
    'user', 'users', 'content', 'manager', 'container', 'delivery', 'center', 'centre', 'control', 'core', 'host', 'engine', 'assistant', 'agent', 'monitor',
    'settings', 'package', 'store', 'cloud', 'sync', 'backup', 'browser', 'view', 'viewer', 'connect', 'link', 'beta', 'lite', 'experience', 'framework',
    'component', 'components', 'redistributable', 'toolkit', 'suite', 'device', 'devices', 'audio', 'video', 'network', 'support', 'utility', 'utilities')
# Game names whose AppData folder is named after the studio.
$global:TK.AppDataGameAliases = @{ 'apexlegends' = @('respawn', 'respawnentertainment'); 'escapefromtarkov' = @('battlestate', 'battlestategames', 'bsg'); 'hogwartslegacy' = @('hogwartslegacy', 'avalanchesoftware', 'wbgames') }

# Cache / data folders whose app can be found another way (folder name keys).
# Exes / Folders: the app counts as present if an exe exists, or a folder
# exists with an exe inside. SteamAppId / SteamFolder: a Steam game.
$global:TK.AppDataKnownPairs = @(
    @{ Names = @('citizenfx'); App = 'FiveM'; Related = @('FiveM'); Exes = @('%LOCALAPPDATA%\FiveM\FiveM.exe'); Folders = @('%LOCALAPPDATA%\FiveM', '%LOCALAPPDATA%\FiveM\FiveM.app') },
    @{ Names = @('actoolscontentmanager', 'acceflayer'); App = 'Assetto Corsa'; Related = @('Content Manager'); SteamAppId = '244210'; SteamFolder = 'assettocorsa' }
)
# Plain notes shown on a row (what the folder is for; no advice).
$global:TK.AppDataNotes = @{
    'geocomply' = 'Used for location checks by betting and sweepstakes apps.'
    'razer' = 'Used by Razer software for Razer mice, keyboards and headsets.'
    'actoolscontentmanager' = 'Can hold downloaded cars and tracks for Assetto Corsa.'
    'acceflayer' = 'Used by Content Manager for Assetto Corsa.'
}

# "Acme Photo Studio 3" -> "acmephotostudio3"
function Get-AppDataKey([string]$Text) { return (([string]$Text).ToLowerInvariant() -replace '[^a-z0-9]', '') }

# "AcmePhoto_Studio" -> acme, photo, studio (4+ letters, common words dropped).
function Get-AppDataTokens([string]$Text) {
    $t = [string]$Text -creplace '([a-z])([A-Z])', '$1 $2' -creplace '([A-Z]+)([A-Z][a-z])', '$1 $2'
    $out = @()
    foreach ($w in @($t.ToLowerInvariant() -split '[^a-z0-9]+')) {
        if ($w.Length -lt 4 -or $w -match '^\d+$') { continue }
        if ($global:TK.AppDataCommonTokens -contains $w) { continue }
        if ($out -notcontains $w) { $out += $w }
    }
    return $out
}

# Every full path written in a command line, icon value or folder value.
function Get-AppDataPathsFromText([string]$Text) {
    $out = @()
    if (-not $Text) { return $out }
    $t = [Environment]::ExpandEnvironmentVariables([string]$Text) -replace '^\\\?\?\\', ''
    $sc = $null
    try { $sc = Split-CommandLine $t } catch { }
    if ($sc -and $sc.File) { $out += ([string]$sc.File -replace ',\s*-?\d+$', '').Trim().Trim('"') }
    foreach ($m in [regex]::Matches($t, '(?i)[a-z]:\\(?:(?! [a-z]:\\| /| -)[^"<>|*?\r\n,])+')) { $out += $m.Value.Trim() }
    $clean = @()
    foreach ($p in $out) {
        $p = ([string]$p).TrimEnd('\', ' ')
        # Windows full paths (checked as text, so it also works in the tests).
        if ($p -and $p -match '^([A-Za-z]:\\|\\\\|/)' -and $clean -notcontains $p) { $clean += $p }
    }
    return $clean
}

# --- What is installed or running (each piece is its own function so the
#     tests can swap it; all of them only READ) ---------------------------
function Get-AppDataInstalledApps {
    $out = @()
    foreach ($k in @($global:TK.UninstallKeys)) {
        foreach ($sub in @(Get-RegSubKeyNames $k.Path)) {
            $kp = $k.Path + '\' + $sub
            $paths = @()
            foreach ($n in @('InstallLocation', 'DisplayIcon', 'UninstallString', 'QuietUninstallString', 'InstallSource')) { $paths += @(Get-AppDataPathsFromText ([string](Get-RegValue $kp $n))) }
            $out += [pscustomobject]@{ Name = [string](Get-RegValue $kp 'DisplayName'); Publisher = [string](Get-RegValue $kp 'Publisher'); Key = $sub; Paths = $paths; Kind = 'Desktop' }
        }
    }
    $pk = @()
    try { $pk = @(Get-AppxPackage -AllUsers -ErrorAction Stop) } catch { try { $pk = @(Get-AppxPackage -ErrorAction SilentlyContinue) } catch { } }
    foreach ($p in $pk) {
        $pub = ''
        if ([string]$p.Publisher -match 'CN=([^,]+)') { $pub = $matches[1].Trim('"') }
        $pre = ''
        if ([string]$p.Name -match '^([^.]+)\.') { $pre = $matches[1] }
        $out += [pscustomobject]@{ Name = (Get-FriendlyPackageName ([string]$p.Name)); Publisher = $pub; Key = $pre; Paths = @([string]$p.InstallLocation | Where-Object { $_ }); Kind = 'Store' }
    }
    return $out
}

function Get-AppDataServiceRefs {
    $out = @()
    $root = 'HKLM:\SYSTEM\CurrentControlSet\Services'
    foreach ($s in @(Get-RegSubKeyNames $root)) {
        $kp = $root + '\' + $s
        $out += [pscustomobject]@{ Name = $s; Display = [string](Get-RegValue $kp 'DisplayName'); Paths = @(Get-AppDataPathsFromText ([string](Get-RegValue $kp 'ImagePath'))) }
    }
    return $out
}

function Get-AppDataTaskPaths {
    $out = @()
    $tasks = @()
    try { $tasks = @(Get-ScheduledTask -ErrorAction Stop) } catch { }
    foreach ($t in $tasks) {
        foreach ($a in @($t.Actions)) {
            try { $out += @(Get-AppDataPathsFromText ([string]$a.Execute)); $out += @(Get-AppDataPathsFromText ([string]$a.Arguments)); $out += @(Get-AppDataPathsFromText ([string]$a.WorkingDirectory)) } catch { }
        }
    }
    return $out
}

function Get-ShortcutTarget([string]$Path) {
    try { $sh = New-Object -ComObject WScript.Shell; $l = $sh.CreateShortcut($Path); return ([string]$l.TargetPath + ' ' + [string]$l.Arguments + ' ' + [string]$l.WorkingDirectory) } catch { return '' }
}

function Get-AppDataStartupPaths {
    $out = @()
    $items = @()
    try { $items = @(Get-StartupItems) } catch { }
    foreach ($i in $items) {
        $c = [string]$i.Command
        if ($c -match '\.lnk$') { $c = $c + ' ' + (Get-ShortcutTarget $c) }
        $out += @(Get-AppDataPathsFromText $c)
    }
    return $out
}

function Get-AppDataProcessRefs {
    $out = @()
    foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
        $path = ''
        try { $path = [string]$p.Path } catch { }
        $out += [pscustomobject]@{ Name = [string]$p.ProcessName; Path = $path }
    }
    return $out
}

function Get-AppDataGames {
    $out = @()
    try { $out = @(Get-GameInstalls -NoSize) } catch { }
    return $out
}

# Name keys for one installed game: its name, folder and parent folder
# (e.g. "Battlestate Games"), plus known studio names.
function Get-AppDataGameKeys($Games) {
    $keys = @()
    $generic = '^(common|steamapps|games|game|programfiles|programfilesx86|steamlibrary|epicgames|riotgames|xboxgames|gog|goggames|ea|eagames|ubisoft|origingames|)$'
    foreach ($g in @($Games)) {
        $cand = @([string]$g.Name)
        if ($g.Path) {
            $cand += (Split-Path -Leaf ([string]$g.Path))
            try { $cand += (Split-Path -Leaf (Split-Path -Parent ([string]$g.Path))) } catch { }
        }
        foreach ($c in $cand) {
            $k = Get-AppDataKey $c
            if ($k.Length -lt 4 -or $k -match $generic) { continue }
            if ($keys -notcontains $k) { $keys += $k }
            if ($global:TK.AppDataGameAliases.ContainsKey($k)) { foreach ($a in @($global:TK.AppDataGameAliases[$k])) { if ($keys -notcontains $a) { $keys += $a } } }
        }
    }
    return $keys
}

# Everything the checks compare with, read fresh. Listing builds it once;
# moving folders to the Recycle Bin always builds a new one.
function Get-AppDataContext {
    $apps = @(Get-AppDataInstalledApps | Where-Object { $_ })
    $svc = @(Get-AppDataServiceRefs | Where-Object { $_ })
    $proc = @(Get-AppDataProcessRefs | Where-Object { $_ })
    $paths = @()
    foreach ($a in $apps) { foreach ($p in @($a.Paths)) { if ($p) { $paths += [pscustomobject]@{ Path = [string]$p; By = ('installed app ' + $(if ($a.Name) { $a.Name } else { $a.Key })) } } } }
    foreach ($s in $svc) { foreach ($p in @($s.Paths)) { if ($p) { $paths += [pscustomobject]@{ Path = [string]$p; By = ('service ' + $s.Name) } } } }
    foreach ($p in @(Get-AppDataTaskPaths)) { if ($p) { $paths += [pscustomobject]@{ Path = [string]$p; By = 'a scheduled task' } } }
    foreach ($p in @(Get-AppDataStartupPaths)) { if ($p) { $paths += [pscustomobject]@{ Path = [string]$p; By = 'a startup item' } } }
    foreach ($r in $proc) { if ($r.Path) { $paths += [pscustomobject]@{ Path = [string]$r.Path; By = ('running program ' + $r.Name) } } }
    # Exact names (claimed) and words for "looks a bit like" (Not sure).
    $exact = @{}
    $words = @{}
    foreach ($a in $apps) {
        $label = $(if ($a.Name) { [string]$a.Name } else { [string]$a.Key })
        foreach ($n in @($a.Name, (Get-AppCleanName ([string]$a.Name)), $a.Publisher, (Get-PublisherCleanName ([string]$a.Publisher)), $a.Key)) {
            $k = Get-AppDataKey $n
            if ($k.Length -ge 3 -and -not $exact.ContainsKey($k)) { $exact[$k] = ('installed app ' + $label) }
            foreach ($w in @(Get-AppDataTokens $n)) { if (-not $words.ContainsKey($w)) { $words[$w] = $label } }
        }
    }
    foreach ($s in $svc) {
        foreach ($n in @($s.Name, $s.Display)) { $k = Get-AppDataKey $n; if ($k.Length -ge 3 -and -not $exact.ContainsKey($k)) { $exact[$k] = ('service ' + $s.Name) } }
    }
    foreach ($r in $proc) { $k = Get-AppDataKey $r.Name; if ($k.Length -ge 3 -and -not $exact.ContainsKey($k)) { $exact[$k] = ('running program ' + $r.Name) } }
    return [pscustomobject]@{ Paths = $paths; Exact = $exact; Words = $words; GameKeys = @(Get-AppDataGameKeys (Get-AppDataGames)); AppFolders = (Get-AppDataAppFolders); Now = (Get-Date) }
}

# The folders that are scanned (top level only).
function Get-AppDataRoots {
    $list = @(
        @($env:APPDATA, 'AppData (Roaming)', $false),
        @($env:LOCALAPPDATA, 'AppData (Local)', $false),
        @($(if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'Programs' } else { '' }), 'AppData (Local\Programs)', $false),
        @($env:ProgramData, 'ProgramData', $false),
        @($env:ProgramFiles, 'Program Files', $true),
        @(${env:ProgramFiles(x86)}, 'Program Files (x86)', $true)
    )
    $out = @()
    $seen = @{}
    foreach ($e in $list) {
        $p = [string]$e[0]
        if (-not $p -or -not (Test-Path -LiteralPath $p -PathType Container)) { continue }
        $p = $p.TrimEnd('\', '/')
        # The same folder twice (e.g. on 32-bit Windows) is listed once.
        if ($seen.ContainsKey($p.ToLower())) { continue }
        $seen[$p.ToLower()] = $true
        $out += [pscustomobject]@{ Path = $p; Type = [string]$e[1]; ListOnly = [bool]$e[2] }
    }
    return $out
}

# One walk through a folder: size, newest file, links, saves. Never follows
# a link (a junction is reported, not entered).
function Get-AppDataFolderFacts([string]$Path) {
    $f = [pscustomobject]@{ Bytes = [double]0; Newest = $null; Files = 0; FileList = (New-Object System.Collections.ArrayList); DirList = (New-Object System.Collections.ArrayList); HasLink = ''; HasSave = ''; HasWallpaper = ''; TooMany = $false; Error = '' }
    $stack = New-Object System.Collections.Stack
    $stack.Push($Path)
    while ($stack.Count -gt 0) {
        $dir = [string]$stack.Pop()
        $entries = @()
        try { $entries = @((New-Object IO.DirectoryInfo($dir)).GetFileSystemInfos()) } catch { $f.Error = ('Could not read ' + $dir); return $f }
        foreach ($e in $entries) {
            if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { $f.HasLink = $e.FullName; return $f }
            if ($e.Name -match 'wallpaper') { $f.HasWallpaper = $e.FullName; return $f }
            if ($e -is [IO.DirectoryInfo]) {
                if ($e.Name -match $global:TK.AppDataSaveDir) { $f.HasSave = $e.FullName; return $f }
                [void]$f.DirList.Add($e.FullName)
                $stack.Push($e.FullName)
            } else {
                if ($e.Name -like '*.sav') { $f.HasSave = $e.FullName; return $f }
                $f.Bytes += [double]$e.Length
                $f.Files++
                if ($null -eq $f.Newest -or $e.LastWriteTime -gt $f.Newest) { $f.Newest = $e.LastWriteTime }
                [void]$f.FileList.Add($e.FullName)
                if ($f.Files -gt $global:TK.AppDataMaxFiles) { $f.TooMany = $true; return $f }
            }
        }
    }
    return $f
}

# --- Who may delete a folder (1.7.0 b5) --------------------------------------
# Read-only: works out effective delete rights from the ACLs and the current
# user's token. Nothing is ever written (no probe files, no ACL changes).
$global:TK.AceDelete      = 0x10000      # DELETE
$global:TK.AceDeleteChild = 0x40         # FILE_DELETE_CHILD (DeleteSubdirectoriesAndFiles)
$global:TK.AceGenericAll  = 0x10000000   # GENERIC_ALL (in inherit-only templates)
$global:TK.SidOwnerRights = 'S-1-3-4'    # OWNER RIGHTS

# The current user's SID and enabled group SIDs (deny-only groups such as
# Administrators in a non-elevated token are not in Groups).
function Get-AppDataTokenSids {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $g = @()
    foreach ($x in @($id.Groups)) { try { $g += $x.Translate([Security.Principal.SecurityIdentifier]).Value } catch { } }
    return [pscustomobject]@{ User = $id.User.Value; Groups = $g }
}

# One file or folder's DACL, in ACL order: Owner (SID), Aces (Sid, Rights,
# Allow, Inherited, InheritOnly). Throws when it can't be read.
function Get-AppDataAcl([string]$Path) {
    $sec = $null
    $sections = [Security.AccessControl.AccessControlSections]::Access -bor [Security.AccessControl.AccessControlSections]::Owner
    if ([IO.Directory]::Exists($Path)) { $sec = (New-Object IO.DirectoryInfo($Path)).GetAccessControl($sections) }
    else { $sec = (New-Object IO.FileInfo($Path)).GetAccessControl($sections) }
    $owner = ''
    try { $owner = $sec.GetOwner([Security.Principal.SecurityIdentifier]).Value } catch { }
    $aces = @()
    foreach ($r in @($sec.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]))) {
        $aces += [pscustomobject]@{
            Sid = $r.IdentityReference.Value; Rights = [int64]$r.FileSystemRights
            Allow = ($r.AccessControlType -eq 'Allow'); Inherited = [bool]$r.IsInherited
            InheritOnly = [bool]($r.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly)
        }
    }
    return [pscustomobject]@{ Owner = $owner; Aces = $aces }
}

# True when the ACL grants $Bit to the token. ACEs are read in ACL order
# (explicit deny, explicit allow, inherited deny, inherited allow) and the
# first one that names the bit decides. Inherit-only ACEs don't apply to the
# item itself. OWNER RIGHTS applies when the token owns the item.
function Test-AppDataAclAllows($Acl, [int64]$Bit, $Token) {
    $sids = @{}
    foreach ($x in @($Token.User) + @($Token.Groups)) { if ($x) { $sids[[string]$x] = $true } }
    $isOwner = ($Acl.Owner -and $sids.ContainsKey([string]$Acl.Owner))
    foreach ($a in @($Acl.Aces)) {
        if ($a.InheritOnly) { continue }
        $sid = [string]$a.Sid
        if (-not ($sids.ContainsKey($sid) -or ($sid -eq $global:TK.SidOwnerRights -and $isOwner))) { continue }
        $rights = [int64]$a.Rights
        if ($rights -band $global:TK.AceGenericAll) { $rights = $rights -bor 0x1F01FF }
        if (-not ($rights -band $Bit)) { continue }
        return [bool]$a.Allow
    }
    return $false
}

# Can this user move the folder (and everything in it) to the Recycle Bin?
# Each item needs DELETE on itself or FILE_DELETE_CHILD on its parent. Any
# doubt (unreadable ACL, too many items, an error) counts as Needs admin.
function Get-AppDataDeleteAccess([string]$Path, $Facts = $null) {
    $res = [pscustomobject]@{ NeedsAdmin = $false; Reason = '' }
    try {
        $token = Get-AppDataTokenSids
        $items = New-Object System.Collections.ArrayList
        [void]$items.Add($Path)
        if ($Facts) {
            foreach ($d in @($Facts.DirList)) { [void]$items.Add([string]$d) }
            foreach ($f in @($Facts.FileList)) { [void]$items.Add([string]$f) }
        }
        if ($items.Count -gt $global:TK.AppDataAclMaxItems) { $res.NeedsAdmin = $true; $res.Reason = 'Too many items to check who may delete them.'; return $res }
        $cache = @{}
        foreach ($it in $items) {
            $parent = [IO.Path]::GetDirectoryName(([string]$it).TrimEnd('\', '/'))
            if (-not $cache.ContainsKey($it)) { $cache[$it] = Get-AppDataAcl $it }
            if (Test-AppDataAclAllows $cache[$it] $global:TK.AceDelete $token) { continue }
            if ($parent) {
                if (-not $cache.ContainsKey($parent)) { $cache[$parent] = Get-AppDataAcl $parent }
                if (Test-AppDataAclAllows $cache[$parent] $global:TK.AceDeleteChild $token) { continue }
            }
            $res.NeedsAdmin = $true
            $res.Reason = $(if ($it -eq $Path) { 'Only an administrator can delete this folder.' } else { ('Only an administrator can delete ' + $it + '.') })
            return $res
        }
    } catch {
        $res.NeedsAdmin = $true
        $res.Reason = 'Could not check who may delete it, so it counts as needing administrator rights.'
    }
    return $res
}

# True when a file is open in another program (or can't be opened at all).
function Test-AppDataFileInUse([string]$File) {
    try {
        $fs = [IO.File]::Open($File, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
        $fs.Close()
        return $false
    } catch [IO.FileNotFoundException] { return $false }
    catch { return $true }
}

# "%LOCALAPPDATA%\FiveM\FiveM.exe" -> a full path ('' if the variable is empty).
function Resolve-AppDataPairPath([string]$Text) {
    $parts = @(([string]$Text) -split '\\' | Where-Object { $_ })
    if ($parts.Count -eq 0) { return '' }
    $p = [Environment]::ExpandEnvironmentVariables($parts[0])
    if (-not $p -or $p -match '%') { return '' }
    for ($i = 1; $i -lt $parts.Count; $i++) { $p = Join-Path $p $parts[$i] }
    return $p
}

# First .exe in a folder (up to 3 levels down, links never followed), or ''.
function Find-AppDataExe([string]$Path, [int]$MaxDepth = 3, [int]$MaxEntries = 20000) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Container)) { return '' }
    if (Test-IsReparsePoint $Path) { return '' }
    $queue = New-Object System.Collections.Queue
    $queue.Enqueue(@($Path, 0))
    $seen = 0
    while ($queue.Count -gt 0) {
        $item = $queue.Dequeue(); $dir = [string]$item[0]; $depth = [int]$item[1]
        $entries = @()
        try { $entries = @((New-Object IO.DirectoryInfo($dir)).GetFileSystemInfos()) } catch { continue }
        foreach ($e in $entries) {
            $seen++; if ($seen -gt $MaxEntries) { return '' }
            if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($e -is [IO.DirectoryInfo]) { if ($depth -lt $MaxDepth) { $queue.Enqueue(@($e.FullName, ($depth + 1))) } }
            elseif ($e.Name -like '*.exe') { return $e.FullName }
        }
    }
    return ''
}

# Top-level folders where apps live (Local\Programs, Local, Program Files),
# by name key. Used for "its app is still on this PC".
function Get-AppDataAppFolders {
    $idx = @{}
    $roots = @()
    if ($env:LOCALAPPDATA) { $roots += (Join-Path $env:LOCALAPPDATA 'Programs'); $roots += $env:LOCALAPPDATA }
    foreach ($r in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) { if ($r) { $roots += $r } }
    foreach ($r in $roots) {
        foreach ($d in @(Get-ChildItem -LiteralPath $r -Directory -Force -ErrorAction SilentlyContinue)) {
            $k = Get-AppDataKey $d.Name
            if ($k.Length -lt 3) { continue }
            if (-not $idx.ContainsKey($k)) { $idx[$k] = @() }
            $idx[$k] += $d.FullName
        }
    }
    return $idx
}

# Steam library folders and the libraryfolders.vdf text (read only).
function Get-AppDataSteamLibraries {
    $libs = @(); $vdfs = ''
    foreach ($root in @(Get-SteamRoots)) {
        $libs += $root
        $vdf = Read-SpaceText (Join-Path (Join-Path $root 'steamapps') 'libraryfolders.vdf')
        $vdfs += [Environment]::NewLine + $vdf
        foreach ($l in @(Get-SteamLibraryPathsFromVdf $vdf)) { $libs += $l.TrimEnd('\') }
    }
    $seen = @{}
    $out = @()
    foreach ($l in $libs) { if (-not $l) { continue }; $k = $l.ToLower(); if ($seen.ContainsKey($k)) { continue }; $seen[$k] = $true; $out += $l }
    return [pscustomobject]@{ Libraries = $out; Vdf = $vdfs }
}

# How a Steam game shows it is installed, or '' when it isn't.
function Test-AppDataSteamApp([string]$AppId, [string]$Folder) {
    $st = Get-AppDataSteamLibraries
    foreach ($lib in @($st.Libraries)) {
        $apps = Join-Path $lib 'steamapps'
        if (Test-Path -LiteralPath (Join-Path $apps ('appmanifest_' + $AppId + '.acf'))) { return ('Steam app ' + $AppId + ' in ' + $lib) }
        if ($Folder -and (Test-Path -LiteralPath (Join-Path (Join-Path $apps 'common') $Folder) -PathType Container)) { return ('Steam folder ' + $Folder + ' in ' + $lib) }
    }
    if ($st.Vdf -match ('"' + [regex]::Escape($AppId) + '"\s+"\d+"')) { return ('Steam app ' + $AppId + ' listed in libraryfolders.vdf') }
    return ''
}

# The top-level folder (directly in one of the scanned roots) holding a path.
function Get-AppDataTopFolder([string]$Path, $Roots) {
    $cur = ([string]$Path).TrimEnd('\', '/')
    for ($i = 0; $i -lt 40 -and $cur; $i++) {
        $parent = ''
        try { $parent = [IO.Path]::GetDirectoryName($cur) } catch { }
        if (-not $parent) { return '' }
        foreach ($r in @($Roots)) { if ($parent.TrimEnd('\', '/') -ieq $r.Path) { return $cur } }
        $cur = $parent
    }
    return ''
}

# An exe proves "the app is still here" unless the top-level folder holding
# it is itself an old-app-data candidate (a leftover can't vouch for another).
function Test-AppDataExeCounts([string]$Exe, $Ctx) {
    $roots = @(Get-AppDataRoots)
    $top = Get-AppDataTopFolder $Exe $roots
    if (-not $top) { return $true }
    $v = Test-AppDataCandidate $top $Ctx $roots -NoAppCheck
    return (-not $v.Ok)
}

# '' when the folder's app is not on this PC, else why it is.
function Test-AppDataAppPresent([string]$Path, [string]$Key, $Ctx) {
    $related = @($Key)
    foreach ($pair in @($global:TK.AppDataKnownPairs)) {
        if (@($pair.Names) -notcontains $Key) { continue }
        if ($pair.SteamAppId) { $s = Test-AppDataSteamApp ([string]$pair.SteamAppId) ([string]$pair.SteamFolder); if ($s) { return ($pair.App + ' is installed (' + $s + ').') } }
        foreach ($x in @($pair.Exes)) { $f = Resolve-AppDataPairPath $x; if ($f -and (Test-Path -LiteralPath $f -PathType Leaf) -and (Test-AppDataExeCounts $f $Ctx)) { return ('Its app is still on this PC (' + $pair.App + ': ' + $f + ').') } }
        foreach ($x in @($pair.Folders)) { $f = Resolve-AppDataPairPath $x; $e = Find-AppDataExe $f; if ($e -and (Test-AppDataExeCounts $e $Ctx)) { return ('Its app is still on this PC (' + $pair.App + ': ' + $e + ').') } }
        foreach ($r in @($pair.Related)) { $related += (Get-AppDataKey $r) }
    }
    if ($Ctx -and $null -ne $Ctx.PSObject.Properties['AppFolders'] -and $Ctx.AppFolders) {
        foreach ($k in $related) {
            if (-not $Ctx.AppFolders.ContainsKey($k)) { continue }
            foreach ($f in @($Ctx.AppFolders[$k])) {
                if ($f.TrimEnd('\', '/') -ieq $Path.TrimEnd('\', '/')) { continue }
                $e = Find-AppDataExe $f
                if ($e -and (Test-AppDataExeCounts $e $Ctx)) { return ('Its app is still on this PC (' + $e + ').') }
            }
        }
    }
    return ''
}

# True for a folder owned by Windows itself (TrustedInstaller), e.g. Program
# Files\RUXIM. Read only. Unknown owner = not Windows-owned.
function Test-AppDataWindowsOwned([string]$Path) {
    try { return ([string](Get-Acl -LiteralPath $Path -ErrorAction Stop).Owner -match 'TrustedInstaller') } catch { return $false }
}

# "looks a bit like": shared word, or one name starts with the other.
function Find-AppDataSimilar([string]$Name, $Ctx) {
    $k = Get-AppDataKey $Name
    foreach ($w in @(Get-AppDataTokens $Name)) { if ($Ctx.Words.ContainsKey($w)) { return [string]$Ctx.Words[$w] } }
    if ($k.Length -ge 4) {
        foreach ($e in @($Ctx.Exact.Keys)) {
            if ($e.Length -lt 4) { continue }
            if ($e.StartsWith($k) -or $k.StartsWith($e)) { return (([string]$Ctx.Exact[$e]) -replace '^(installed app|service|running program) ', '') }
        }
    }
    return ''
}

function Get-AppDataLocation([string]$Path, $Roots = $null) {
    if ($null -eq $Roots) { $Roots = @(Get-AppDataRoots) }
    $parent = ''
    try { $parent = [IO.Path]::GetDirectoryName(([string]$Path).TrimEnd('\', '/')) } catch { }
    # The deepest matching root wins (AppData\Local\Programs over AppData\Local).
    foreach ($r in @($Roots | Sort-Object { $_.Path.Length } -Descending)) { if ($parent -and $parent.TrimEnd('\', '/') -ieq $r.Path) { return $r } }
    return $null
}

# The full check for one top-level folder. Returns Ok / Reason / Row.
# Reason says why a folder is NOT shown (used by the tests and the log).
function Test-AppDataCandidate([string]$Path, $Ctx, $Roots = $null, [switch]$NoAppCheck) {
    $res = [pscustomobject]@{ Ok = $false; Reason = ''; Row = $null }
    $loc = Get-AppDataLocation $Path $Roots
    if (-not $loc) { $res.Reason = 'Not a top-level folder of AppData, ProgramData or Program Files.'; return $res }
    $name = Split-Path -Leaf $Path
    if ($name -match $global:TK.AppDataDeny -or $name -match $global:TK.LeftoverNameDeny) { $res.Reason = 'On the never-touch list.'; return $res }
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { $res.Reason = 'Folder is gone.'; return $res }
    if (Test-IsReparsePoint $Path) { $res.Reason = 'It is a link (junction) to another folder.'; return $res }
    if ($Path -match $global:TK.PathNeverTouch) { $res.Reason = 'On the never-touch list.'; return $res }
    if (Test-LooksLikeGameData $Path) { $res.Reason = 'Looks like game saves, worlds or wallpaper.'; return $res }
    if (Test-IsProtectedPath $Path) { $res.Reason = 'A protected Windows or user folder.'; return $res }
    if (Test-AppDataWindowsOwned $Path) { $res.Reason = 'Owned by Windows (TrustedInstaller).'; return $res }
    $key = Get-AppDataKey $name
    foreach ($g in @($Ctx.GameKeys)) {
        if ($key -eq $g -or ($key.Length -ge 5 -and $g.Length -ge 5 -and ($key.StartsWith($g) -or $g.StartsWith($key)))) { $res.Reason = ('Same name as an installed game (' + $g + ').'); return $res }
    }
    foreach ($p in @($Ctx.Paths)) { if (Test-PathUnder $p.Path $Path) { $res.Reason = ('Used by ' + $p.By + ' (' + $p.Path + ').'); return $res } }
    if ($Ctx.Exact.ContainsKey($key)) { $res.Reason = ('Same name as ' + $Ctx.Exact[$key] + '.'); return $res }
    if (-not $NoAppCheck) {
        $present = Test-AppDataAppPresent $Path $key $Ctx
        if ($present) { $res.Reason = $present; return $res }
    }
    $facts = Get-AppDataFolderFacts $Path
    if ($facts.HasLink) { $res.Reason = ('Has a link (junction) inside it: ' + $facts.HasLink); return $res }
    if ($facts.HasSave) { $res.Reason = ('Holds game saves or profiles: ' + $facts.HasSave); return $res }
    if ($facts.HasWallpaper) { $res.Reason = ('Holds wallpaper: ' + $facts.HasWallpaper); return $res }
    if ($facts.Error) { $res.Reason = $facts.Error; return $res }
    if ($facts.TooMany) { $res.Reason = 'Too many files to check safely.'; return $res }
    if ($null -eq $facts.Newest) { $res.Reason = 'Empty.'; return $res }
    $days = [int][math]::Floor(($Ctx.Now - $facts.Newest).TotalDays)
    if ($days -lt $global:TK.AppDataMinDays) { $res.Reason = ('Used ' + (Format-Count $days 'day') + ' ago (newer than ' + $global:TK.AppDataMinDays + ' days).'); return $res }
    if ($facts.Bytes -lt $global:TK.AppDataMinBytes) { $res.Reason = ('Only ' + (Format-Bytes $facts.Bytes) + ' (under 50 MB).'); return $res }
    foreach ($file in $facts.FileList) { if (Test-AppDataFileInUse $file) { $res.Reason = ('A file is in use: ' + $file); return $res } }
    $similar = Find-AppDataSimilar $name $Ctx
    $conf = 'Likely leftover'
    $why = ('No installed app, service, scheduled task, startup item or running program uses it, and nothing in it has changed for ' + (Format-Count $days 'day') + '.')
    if ($similar) { $conf = 'Not sure'; $why = ('Nothing uses it, but its name looks a bit like ' + $similar + ', which is installed. Check before removing it.') }
    if ($loc.ListOnly) { $why += ' List only: Program Files folders are never removed by the toolkit in this version.' }
    # Folders a non-admin can't delete get the uninstaller's Needs admin badge
    # and no tick box. Already elevated: offered as usual.
    $needsAdmin = $false; $accessWhy = ''
    if (-not $loc.ListOnly -and -not $NoAppCheck) {
        $admin = $false
        try { $admin = [bool](Test-IsAdmin) } catch { }
        if (-not $admin) { $acc = Get-AppDataDeleteAccess $Path $facts; $needsAdmin = [bool]$acc.NeedsAdmin; $accessWhy = [string]$acc.Reason }
    }
    $res.Ok = $true
    $res.Row = [pscustomobject]@{
        Id = ('appdata:' + $Path.ToLower()); Source = $global:TK.AppDataSource; Name = $name; Path = $Path; Bytes = [double]$facts.Bytes; Files = [int]$facts.Files
        LastUsed = $facts.Newest.ToString('yyyy-MM-dd'); DaysUnused = $days; Location = $loc.Type; ListOnly = [bool]$loc.ListOnly
        Confidence = $conf; Similar = $similar; Why = $why; Tickable = ((-not $loc.ListOnly) -and (-not $needsAdmin))
        NeedsAdmin = $needsAdmin; AccessWhy = $accessWhy
        Note = $(if ($global:TK.AppDataNotes.ContainsKey($key)) { [string]$global:TK.AppDataNotes[$key] } else { '' })
    }
    return $res
}

# Every candidate: Likely leftover first, then Not sure, biggest first.
# Never ticked. $Skipped (optional list) gets "path: reason" lines.
function Get-OldAppDataRows([System.Collections.ArrayList]$Skipped = $null) {
    $ctx = Get-AppDataContext
    $roots = @(Get-AppDataRoots)
    $rows = @()
    $seen = @{}
    foreach ($r in $roots) {
        foreach ($d in @(Get-ChildItem -LiteralPath $r.Path -Directory -Force -ErrorAction SilentlyContinue)) {
            $k = $d.FullName.ToLower(); if ($seen.ContainsKey($k)) { continue }; $seen[$k] = $true
            if (@($roots | Where-Object { $_.Path -ieq $d.FullName.TrimEnd('\', '/') }).Count) { continue }
            $v = $null
            try { $v = Test-AppDataCandidate $d.FullName $ctx $roots } catch { if ($null -ne $Skipped) { [void]$Skipped.Add($d.FullName + ': ' + $_.Exception.Message) }; continue }
            if ($v.Ok) { $rows += $v.Row } elseif ($null -ne $Skipped) { [void]$Skipped.Add($d.FullName + ': ' + $v.Reason) }
        }
    }
    return @($rows | Sort-Object @{ Expression = { if ($_.Confidence -eq 'Likely leftover') { 0 } else { 1 } } }, @{ Expression = { [double]$_.Bytes }; Descending = $true })
}

# --- Recycle Bin ----------------------------------------------------------
# How much the Recycle Bin on a folder's drive can hold. Enabled = $false
# when the bin is turned off ("remove files immediately"). MaxBytes = $null
# when the size can't be read.
function Get-RecycleBinLimit([string]$Path) {
    $r = [pscustomobject]@{ Enabled = $true; MaxBytes = $null; Drive = '' }
    if ([string]$Path -match '^([A-Za-z]:)') { $r.Drive = $matches[1].ToUpper() }
    if (-not $r.Drive) { $r.MaxBytes = $null; return $r }
    $pol = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer'
    if ([string](Get-RegValue $pol 'NukeOnDelete') -eq '1') { $r.Enabled = $false; return $r }
    $vol = $null
    try { $vol = Get-CimInstance Win32_Volume -Filter ("DriveLetter='" + $r.Drive + "'") -ErrorAction Stop | Select-Object -First 1 } catch { }
    if (-not $vol) { return $r }
    # Only fixed drives have a Recycle Bin; on a USB stick Windows deletes outright.
    if ($null -ne $vol.DriveType -and [int]$vol.DriveType -ne 3) { $r.Enabled = $false; return $r }
    $guid = ''
    if ([string]$vol.DeviceID -match '(\{[0-9A-Fa-f\-]+\})') { $guid = $matches[1] }
    $kp = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\BitBucket\Volume\' + $guid
    if ($guid -and (Test-Path -LiteralPath $kp)) {
        if ([string](Get-RegValue $kp 'NukeOnDelete') -eq '1') { $r.Enabled = $false; return $r }
        $mb = Get-RegValue $kp 'MaxCapacity'
        if ($mb) { $r.MaxBytes = [double]$mb * 1MB; return $r }
    }
    # Windows' default: 10% of the first 40 GB and 5% of the rest.
    # (Doubles on purpose: Windows PowerShell 5.1 picks the Int32 overload of
    #  [math]::Max for a plain 0 and fails on a 1 TB drive.)
    $cap = [double]$vol.Capacity
    $forty = [double]40GB
    if ($cap -gt 0) { $first = [math]::Min($cap, $forty); $r.MaxBytes = [math]::Floor($first * 0.10 + [math]::Max([double]0, $cap - $forty) * 0.05) }
    return $r
}

# Sends one folder to the Recycle Bin with the built-in Windows routine.
# Throws when Windows can't do it; nothing is ever deleted another way.
function Invoke-AppDataRecycle([string]$Path) {
    Add-Type -AssemblyName Microsoft.VisualBasic
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($Path, [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs, [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin, [Microsoft.VisualBasic.FileIO.UICancelOption]::ThrowException)
}

function Get-AppDataRecycledFile {
    $dir = $global:TK.Reports
    if (-not $dir) { $dir = $global:TK.Session }
    if (-not $dir) { return $null }
    return (Join-Path $dir 'old-app-data-recycled.csv')
}

# Moves the chosen folders to the Recycle Bin. Every guard is checked again
# with a fresh read first. Program Files folders are always refused.
function Remove-OldAppData($Paths) {
    $out = [pscustomobject]@{ Recycled = @(); Manual = @(); Refused = @(); Bytes = [double]0; ListFile = $null }
    $todo = @($Paths | ForEach-Object { if ($_ -is [string]) { $_ } else { [string]$_.Path } } | Where-Object { $_ })
    if ($todo.Count -eq 0) { return $out }
    $ctx = Get-AppDataContext
    $roots = @(Get-AppDataRoots)
    $listRows = @()
    foreach ($p in $todo) {
        $loc = Get-AppDataLocation $p $roots
        if ($loc -and $loc.ListOnly) { $out.Refused += [pscustomobject]@{ Path = $p; Reason = 'Program Files folders are list only.' }; continue }
        $v = Test-AppDataCandidate $p $ctx $roots
        if (-not $v.Ok) { $out.Refused += [pscustomobject]@{ Path = $p; Reason = $v.Reason }; continue }
        $row = $v.Row
        if ($row.NeedsAdmin) { $out.Manual += [pscustomobject]@{ Path = $p; Reason = (Get-AppDataNeedsAdminText) }; continue }
        $bin = Get-RecycleBinLimit $p
        if (-not $bin.Enabled) { $out.Manual += [pscustomobject]@{ Path = $p; Reason = 'This drive has no Recycle Bin, or it is turned off, so it was left. Remove it by hand if you are sure.' }; continue }
        if ($null -eq $bin.MaxBytes) { $out.Manual += [pscustomobject]@{ Path = $p; Reason = 'Could not read how much the Recycle Bin holds, so it was left. Remove it by hand if you are sure.' }; continue }
        if ([double]$row.Bytes -gt [double]$bin.MaxBytes) { $out.Manual += [pscustomobject]@{ Path = $p; Reason = ('Too big for the Recycle Bin (it holds up to ' + (Format-Bytes $bin.MaxBytes) + '), so it was left. Remove it by hand if you are sure.') }; continue }
        $err = ''
        try { Invoke-AppDataRecycle $p } catch { $err = [string]$_.Exception.Message }
        if ($err -or (Test-Path -LiteralPath $p)) {
            $m = 'Windows could not move it to the Recycle Bin, so it was left. Remove it by hand if you are sure.'
            if (Test-Path -LiteralPath $p) { $m = 'Windows could not move all of it to the Recycle Bin. Remove the rest by hand if you are sure (anything already moved is in the Recycle Bin).' }
            $out.Manual += [pscustomobject]@{ Path = $p; Reason = $m }
            continue
        }
        $out.Recycled += $row
        $out.Bytes += [double]$row.Bytes
        $listRows += [pscustomobject]@{ Time = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); Folder = $p; Size = (Format-Bytes $row.Bytes); SizeBytes = [double]$row.Bytes; LastUsed = $row.LastUsed; Location = $row.Location; Confidence = $row.Confidence; Where = 'Recycle Bin' }
        try { Add-Action 'Old app data' ('Moved ' + $p + ' (' + (Format-Bytes $row.Bytes) + ') to the Recycle Bin') 'Open the Recycle Bin, right-click the folder and choose Restore.' } catch { }
    }
    if ($listRows.Count) {
        $f = Get-AppDataRecycledFile
        if ($f) {
            try {
                $parent = Split-Path -Parent $f
                if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
                if (Test-Path -LiteralPath $f) { $listRows | Export-Csv -LiteralPath $f -NoTypeInformation -Encoding UTF8 -Append }
                else { $listRows | Export-Csv -LiteralPath $f -NoTypeInformation -Encoding UTF8 }
                $out.ListFile = $f
            } catch { }
        }
    }
    return $out
}

# --- Wording (shared by the window and the text menu) ----------------------
# Same wording as the uninstaller's Needs admin rows.
function Get-AppDataNeedsAdminText {
    return ('Only an administrator can delete this folder, so removing it needs administrator rights. ' + $global:TK.NeedsAdminHow)
}

function Get-AppDataHelpText {
    return ('Only folders of 50 MB or more where nothing has changed for 90 days or more are shown. Smaller folders free little space, and newer ones may still be in use, so they are left out. ' +
        'A folder is never shown if an installed app, service, scheduled task, startup item or running program uses it, if it holds game saves, profiles or wallpaper, or if any file in it is in use. ' +
        'Game launchers, games, browsers, drivers and Windows folders are never shown. "Not sure" means the name looks a bit like an installed app. ' +
        'Folders go to the Recycle Bin, so you can restore them. Program Files folders are list only: the toolkit never removes them in this version. ' +
        'Folders only an administrator can delete are marked ' + $global:TK.NeedsAdminBadge + ' and have no tick box. ' + $global:TK.NeedsAdminHow)
}

function Get-AppDataSummaryText($Rows) {
    $Rows = @($Rows | Where-Object { $_ })
    if ($Rows.Count -eq 0) { return 'No old app data was found. Only folders of 50 MB or more, unused for 90 days or more, are shown.' }
    $tot = [double]0; foreach ($r in $Rows) { $tot += [double]$r.Bytes }
    $s = (Format-Count $Rows.Count 'folder') + ' (' + (Format-Bytes $tot) + ') ' + (Select-Plural $Rows.Count 'looks' 'look') + ' left over from removed apps.'
    $ns = @($Rows | Where-Object { $_.Confidence -eq 'Not sure' }).Count
    $lo = @($Rows | Where-Object { $_.ListOnly }).Count
    if ($ns) { $s += ' ' + [string]$ns + ' ' + (Select-Plural $ns 'is' 'are') + ' marked Not sure.' }
    if ($lo) { $s += ' ' + [string]$lo + ' ' + (Select-Plural $lo 'is' 'are') + ' in Program Files and list only.' }
    $na = @($Rows | Where-Object { $_.PSObject.Properties['NeedsAdmin'] -and $_.NeedsAdmin -and -not $_.Tickable -and -not $_.ListOnly }).Count
    if ($na) { $s += ' ' + [string]$na + ' ' + (Select-Plural $na 'needs' 'need') + ' administrator rights.' }
    return $s
}

function Get-AppDataConfirmText($Rows) {
    $Rows = @($Rows | Where-Object { $_ })
    $tot = [double]0; foreach ($r in $Rows) { $tot += [double]$r.Bytes }
    return ('Move ' + (Format-Count $Rows.Count 'folder') + ' (' + (Format-Bytes $tot) + ') to the Recycle Bin? ' + (Select-Plural $Rows.Count 'It' 'They') + ' can be restored from the Recycle Bin until you empty it. Every check runs again first, and anything that can''t go to the Recycle Bin is left for you to remove by hand.')
}

function Get-AppDataResultText($R) {
    $lines = @()
    $n = @($R.Recycled).Count
    if ($n) { $lines += ((Format-Count $n 'folder') + ' (' + (Format-Bytes $R.Bytes) + ') moved to the Recycle Bin.') }
    foreach ($m in @($R.Manual)) { $lines += ('Remove manually: ' + $m.Path + '. ' + $m.Reason) }
    foreach ($m in @($R.Refused)) { $lines += ('Left alone: ' + $m.Path + '. ' + (Complete-Sentence ([string]$m.Reason))) }
    if (-not $lines.Count) { $lines += 'Nothing was moved.' }
    if ($R.ListFile) { $lines += ('A list of what was moved is saved in ' + $R.ListFile + '.') }
    return ($lines -join [Environment]::NewLine)
}

# --- Text menu --------------------------------------------------------------
function Show-OldAppDataText {
    Write-Title 'Old app data (leftovers of removed apps)'
    Write-Info (Get-AppDataHelpText)
    Write-Info 'Looking through AppData, ProgramData and Program Files. This can take a few minutes...'
    $rows = @(Get-OldAppDataRows)
    Write-Host ''
    Write-Info (Get-AppDataSummaryText $rows)
    if ($rows.Count -eq 0) { return }
    for ($i = 0; $i -lt $rows.Count; $i++) {
        $r = $rows[$i]
        $tag = '[' + $r.Confidence + ']'
        if ($r.ListOnly) { $tag += ' [list only]' }
        elseif ($r.PSObject.Properties['NeedsAdmin'] -and $r.NeedsAdmin -and -not $r.Tickable) { $tag += $global:TK.NeedsAdminTag }
        Write-Info ('{0,4}. {1,10}  {2}  {3}' -f ($i + 1), (Format-Bytes $r.Bytes), $r.Path, $tag)
        Write-Info ('              Last used ' + $r.LastUsed + ', ' + $r.Location + '. ' + $r.Why)
        if ($r.Note) { Write-Info ('              ' + $r.Note) }
        if ($r.PSObject.Properties['NeedsAdmin'] -and $r.NeedsAdmin -and -not $r.Tickable) { Write-Info ('              ' + (Get-AppDataNeedsAdminText)) }
    }
    $c = ([string](Read-Host '  Numbers to move to the Recycle Bin (e.g. 1,3), Enter = none')).Trim()
    if (-not $c) { Write-Info 'Nothing was moved.'; return }
    $pick = @()
    foreach ($n in @(ConvertFrom-NumberList $c)) {
        if ($n -lt 1 -or $n -gt $rows.Count) { continue }
        $r = $rows[$n - 1]
        if ($r.ListOnly) { Write-Warn ($r.Path + ' is in Program Files and list only, so it was not added.'); continue }
        if (-not $r.Tickable) { Write-Warn ($r.Path + ' was not added. ' + (Get-AppDataNeedsAdminText)); continue }
        if ($pick -notcontains $r) { $pick += $r }
    }
    if ($pick.Count -eq 0) { Write-Warn 'Nothing selected.'; return }
    foreach ($r in $pick) { Write-Info ('  ' + (Format-Bytes $r.Bytes) + '  ' + $r.Path) }
    if (-not (Read-YesNo (Get-AppDataConfirmText $pick) $false)) { Write-Info 'Nothing was moved.'; return }
    $res = Remove-OldAppData @($pick | ForEach-Object { $_.Path })
    foreach ($l in @((Get-AppDataResultText $res) -split [Environment]::NewLine)) { if ($l -match '^(Remove manually|Left alone):') { Write-Warn $l } else { Write-Good $l } }
}
