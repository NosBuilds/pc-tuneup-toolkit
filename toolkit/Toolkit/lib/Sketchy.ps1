# =====================================================================
#  Sketchy.ps1 - READ-ONLY "Anything sketchy?" checks.
#    - unexpected remote-access apps (AnyDesk, TeamViewer, and similar)
#    - browser homepage / search / policy hijacks
#    - extensions already flagged as not from an official store
#  Never removes or disables anything. Findings are always "worth a look"
#  (never a silent delete, never an automatic fix).
# =====================================================================

# Commercial remote-support tools often used in "tech support" scams.
# Built-in Windows Remote Desktop, Quick Assist, and Tailscale are not on this list.
$global:TK.RemoteAccessPattern = 'anydesk|teamviewer|rustdesk|splashtop|ultraviewer|ammyy|aeroadmin|getscreen|\bsupremo\b|\bremotepc\b|logmein|gotomypc|zoho.?assist|connectwise|screenconnect|\batera\b|chrome.?remote|chromeremotedesktop|tightvnc|realvnc|ultravnc|\bradmin\b|showmypc|isl ?online|litemanager|lite.?manager|remotelyanywhere'

# Search / homepage hosts that are normally chosen on purpose.
$global:TK.KnownGoodWebHosts = @(
    'google.com', 'www.google.com', 'google.co.uk', 'google.ca',
    'bing.com', 'www.bing.com', 'duckduckgo.com', 'www.duckduckgo.com',
    'yahoo.com', 'www.yahoo.com', 'search.yahoo.com',
    'startpage.com', 'www.startpage.com', 'ecosia.org', 'www.ecosia.org',
    'brave.com', 'search.brave.com', 'microsoft.com', 'www.microsoft.com',
    'msn.com', 'www.msn.com', 'outlook.com', 'office.com', 'www.office.com',
    'ntp.msn.com', 'search.msn.com', 'www.dofo.com'
)

function Test-IsRemoteAccessName([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) { return $false }
    return [bool]($Text -match $global:TK.RemoteAccessPattern)
}

function Get-UrlHost([string]$Url) {
    if ([string]::IsNullOrWhiteSpace($Url)) { return '' }
    $u = $Url.Trim()
    if ($u -match '^[a-z][a-z0-9+.-]*://([^/]+)') { return $matches[1].ToLower() }
    if ($u -match '^([^/:\s]+)') { return $matches[1].ToLower() }
    return ''
}

function Test-IsKnownGoodWebHost([string]$UrlOrHost) {
    if ([string]::IsNullOrWhiteSpace($UrlOrHost)) { return $true }
    $u = $UrlOrHost.Trim()
    if ($u -match '^(about:|chrome:|edge:|brave:|opera:|start:|ms-windows-store:|microsoft-edge:)') { return $true }
    if ($u -match 'newtab|new-tab-page|ntp\.msn\.com') { return $true }
    $h = Get-UrlHost $u
    if (-not $h) { return $true }
    foreach ($g in $global:TK.KnownGoodWebHosts) {
        if ($h -eq $g -or $h.EndsWith('.' + $g)) { return $true }
    }
    return $false
}

function New-SketchyFinding([string]$Kind, [string]$Title, [string]$Detail) {
    return [pscustomobject]@{ Kind = $Kind; Title = $Title; Detail = $Detail; Level = 'Look' }
}

# ---------------------------------------------------------------------
#  Remote-access apps (installed, running, or set to start with Windows)
# ---------------------------------------------------------------------
function Get-UninstallDisplayNames {
    $names = @()
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
    )
    foreach ($k in $keys) {
        try {
            foreach ($sub in @(Get-ChildItem -LiteralPath $k -ErrorAction SilentlyContinue)) {
                try {
                    $p = Get-ItemProperty -LiteralPath $sub.PSPath -ErrorAction SilentlyContinue
                    $n = [string]$p.DisplayName
                    if ($n) { $names += $n }
                } catch { }
            }
        } catch { }
    }
    return @($names | Select-Object -Unique)
}

function Get-RemoteAccessFindings {
    $hits = @()
    foreach ($n in @(Get-UninstallDisplayNames)) {
        if (Test-IsRemoteAccessName $n) { $hits += [pscustomobject]@{ Name = $n; How = 'installed' } }
    }
    try {
        foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
            $hay = [string]$p.Name + ' ' + [string]$p.ProcessName
            try { if ($p.Path) { $hay += ' ' + $p.Path } } catch { }
            if (Test-IsRemoteAccessName $hay) {
                $nm = [string]$p.Name
                $hits += [pscustomobject]@{ Name = $nm; How = 'running right now' }
            }
        }
    } catch { }
    try {
        foreach ($it in @(Get-StartupItems)) {
            $hay = [string]$it.Name + ' ' + [string]$it.Command
            if (Test-IsRemoteAccessName $hay) {
                $hits += [pscustomobject]@{ Name = [string]$it.Name; How = 'set to start with Windows' }
            }
        }
    } catch { }
    $out = @()
    $seen = @{}
    foreach ($h in $hits) {
        $label = [string]$h.Name
        $k = $label.ToLower()
        if ($seen.ContainsKey($k)) { continue }
        $seen[$k] = $true
        $out += New-SketchyFinding 'remote' $label ($label + ' is ' + $h.How + '. Remote-access apps are often legitimate, but they are also used in support scams. Worth a look if you did not install this.')
    }
    return $out
}

# ---------------------------------------------------------------------
#  Browser homepage / search / policy
# ---------------------------------------------------------------------
function Get-PolicyString([string]$PsPath, [string]$Name) {
    $v = Get-RegValue $PsPath $Name
    if ($null -eq $v) { return '' }
    return [string]$v
}

function Get-PolicyValueNames([string]$PsPath) {
    return @(Get-RegValueNames $PsPath)
}

function Get-BrowserPolicyFindings {
    $out = @()
    $defs = @(
        @{ Browser = 'Chrome';  Key = 'HKLM:\SOFTWARE\Policies\Google\Chrome' },
        @{ Browser = 'Chrome';  Key = 'HKCU:\SOFTWARE\Policies\Google\Chrome' },
        @{ Browser = 'Edge';    Key = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' },
        @{ Browser = 'Edge';    Key = 'HKCU:\SOFTWARE\Policies\Microsoft\Edge' },
        @{ Browser = 'Brave';   Key = 'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave' },
        @{ Browser = 'Brave';   Key = 'HKCU:\SOFTWARE\Policies\BraveSoftware\Brave' }
    )
    $seen = @{}
    foreach ($d in $defs) {
        $home = Get-PolicyString $d.Key 'HomepageLocation'
        if ($home -and -not (Test-IsKnownGoodWebHost $home)) {
            $k = $d.Browser + '|home|' + $home
            if (-not $seen.ContainsKey($k)) {
                $seen[$k] = $true
                $out += New-SketchyFinding 'hijack' ($d.Browser + ' homepage policy') ($d.Browser + ' has a Windows policy setting the homepage to ' + $home + '. Worth a look if you did not choose this.')
            }
        }
        $search = Get-PolicyString $d.Key 'DefaultSearchProviderSearchURL'
        if (-not $search) { $search = Get-PolicyString $d.Key 'DefaultSearchProviderName' }
        if ($search -and -not (Test-IsKnownGoodWebHost $search)) {
            $k = $d.Browser + '|search|' + $search
            if (-not $seen.ContainsKey($k)) {
                $seen[$k] = $true
                $out += New-SketchyFinding 'hijack' ($d.Browser + ' search policy') ($d.Browser + ' has a Windows policy setting the default search to ' + $search + '. Worth a look if you did not choose this.')
            }
        }
        $forced = @(Get-PolicyValueNames ($d.Key + '\ExtensionInstallForcelist'))
        if ($forced.Count -gt 0) {
            $k = $d.Browser + '|force|' + ($forced -join ',')
            if (-not $seen.ContainsKey($k)) {
                $seen[$k] = $true
                $out += New-SketchyFinding 'hijack' ($d.Browser + ' forced extensions') ($d.Browser + ' has a Windows policy forcing ' + (Format-Count $forced.Count 'extension') + ' to stay installed. Worth a look if you did not set this up (for example a school or work PC).')
            }
        }
        $startupUrlsKey = $d.Key + '\RestoreOnStartupURLs'
        $urls = @()
        foreach ($n in @(Get-PolicyValueNames $startupUrlsKey)) {
            $u = Get-PolicyString $startupUrlsKey $n
            if ($u -and -not (Test-IsKnownGoodWebHost $u)) { $urls += $u }
        }
        if ($urls.Count -gt 0) {
            $k = $d.Browser + '|start|' + ($urls -join ',')
            if (-not $seen.ContainsKey($k)) {
                $seen[$k] = $true
                $out += New-SketchyFinding 'hijack' ($d.Browser + ' startup page policy') ($d.Browser + ' has a Windows policy opening ' + ($urls -join ', ') + ' at startup. Worth a look if you did not choose this.')
            }
        }
    }
    return $out
}

function Get-ChromiumPrefFindings($Inv) {
    $out = @()
    foreach ($p in @($Inv)) {
        if ($p.Browser -eq 'Firefox') { continue }
        $prefPath = $null
        # Profile folder is the parent of cache, or Root itself for Opera
        if ($p.Browser -match 'Opera') { $prefPath = Join-Path $p.Root 'Preferences' }
        else {
            # CacheDirs live under the profile; Preferences sits next to Cache
            $profileDir = $null
            foreach ($c in @($p.CacheDirs)) {
                $parent = Split-Path -Parent $c
                if (Test-Path -LiteralPath (Join-Path $parent 'Preferences')) { $profileDir = $parent; break }
            }
            if (-not $profileDir -and $p.Root) {
                # Chromium: Root is User Data; profile display may include "Default"
                $cand = Join-Path $p.Root 'Default'
                if ($p.Profile -match '\((Default|Profile \d+)\)') { $cand = Join-Path $p.Root $matches[1] }
                elseif ($p.Profile -eq 'Default' -or $p.Profile -like 'Profile *') { $cand = Join-Path $p.Root $p.Profile }
                if (Test-Path -LiteralPath (Join-Path $cand 'Preferences')) { $profileDir = $cand }
            }
            if ($profileDir) { $prefPath = Join-Path $profileDir 'Preferences' }
        }
        if (-not $prefPath -or -not (Test-Path -LiteralPath $prefPath)) { continue }
        $pref = Read-JsonSafe $prefPath
        $home = ''
        $searchUrl = ''
        $searchName = ''
        $startupUrls = @()
        if ($pref) {
            try { $home = [string]$pref.homepage } catch { }
            try { if ($pref.session -and $pref.session.startup_urls) { $startupUrls = @($pref.session.startup_urls | ForEach-Object { [string]$_ }) } } catch { }
            try {
                if ($pref.default_search_provider) {
                    $searchUrl = [string]$pref.default_search_provider.search_url
                    $searchName = [string]$pref.default_search_provider.name
                }
            } catch { }
        }
        $label = $p.Browser + ' / ' + $p.Profile
        if ($home -and -not (Test-IsKnownGoodWebHost $home)) {
            $out += New-SketchyFinding 'hijack' ($label + ' homepage') ($label + ' homepage is set to ' + $home + '. Worth a look if you did not choose this.')
        }
        foreach ($u in $startupUrls) {
            if ($u -and -not (Test-IsKnownGoodWebHost $u)) {
                $out += New-SketchyFinding 'hijack' ($label + ' startup page') ($label + ' opens ' + $u + ' when the browser starts. Worth a look if you did not choose this.')
            }
        }
        $searchHay = ($searchUrl + ' ' + $searchName).Trim()
        if ($searchHay -and -not (Test-IsKnownGoodWebHost $searchUrl) -and -not (Test-IsKnownGoodWebHost $searchName)) {
            $shown = $searchName; if (-not $shown) { $shown = $searchUrl }
            $out += New-SketchyFinding 'hijack' ($label + ' search engine') ($label + ' default search is ' + $shown + '. Worth a look if you did not choose this.')
        }
    }
    return $out
}

function Get-FirefoxPrefFindings($Inv) {
    $out = @()
    foreach ($p in @($Inv)) {
        if ($p.Browser -ne 'Firefox') { continue }
        $prefs = Join-Path $p.Root 'prefs.js'
        # Firefox inventory Root is the Profiles directory; Profile is the folder name
        if ($p.Profile) { $prefs = Join-Path (Join-Path $p.Root $p.Profile) 'prefs.js' }
        # Get-BrowserInventory sets Root to the Profiles dir and Profile to the folder name
        if (-not (Test-Path -LiteralPath $prefs)) {
            $alt = Join-Path $p.Root 'prefs.js'
            if (Test-Path -LiteralPath $alt) { $prefs = $alt }
        }
        if (-not (Test-Path -LiteralPath $prefs)) { continue }
        $raw = ''
        try { $raw = Get-Content -LiteralPath $prefs -Raw -ErrorAction Stop } catch { continue }
        $home = ''
        if ($raw -match 'user_pref\(\s*"browser\.startup\.homepage"\s*,\s*"([^"]+)"') { $home = $matches[1] }
        $search = ''
        if ($raw -match 'user_pref\(\s*"browser\.search\.defaultenginename"\s*,\s*"([^"]+)"') { $search = $matches[1] }
        $label = 'Firefox / ' + $p.Profile
        if ($home) {
            foreach ($part in @($home -split '\|')) {
                if ($part -and -not (Test-IsKnownGoodWebHost $part)) {
                    $out += New-SketchyFinding 'hijack' ($label + ' homepage') ($label + ' homepage is set to ' + $part + '. Worth a look if you did not choose this.')
                }
            }
        }
        if ($search -and -not (Test-IsKnownGoodWebHost $search)) {
            $out += New-SketchyFinding 'hijack' ($label + ' search engine') ($label + ' default search is ' + $search + '. Worth a look if you did not choose this.')
        }
    }
    return $out
}

function Get-FlaggedExtensionFindings($Inv) {
    $out = @()
    foreach ($p in @($Inv)) {
        foreach ($e in @($p.Extensions)) {
            if (-not $e.Flag) { continue }
            $out += New-SketchyFinding 'extension' ($e.Name + ' (' + $p.Browser + ')') ($e.Name + ' in ' + $p.Browser + ' / ' + $p.Profile + ' is flagged: ' + $e.Flag + '. Worth a look if you do not remember installing it. Remove unknown ones from the browser''s Extensions page; this toolkit never removes extensions.')
        }
    }
    return $out
}

# Everything in one list. $Inv is the browser inventory (optional; collected if missing).
function Get-SketchyFindings($Inv) {
    $out = @()
    try { $out += @(Get-RemoteAccessFindings) } catch { }
    try { $out += @(Get-BrowserPolicyFindings) } catch { }
    if ($null -eq $Inv) {
        try { $Inv = @(Get-BrowserInventory) } catch { $Inv = @() }
    }
    try { $out += @(Get-ChromiumPrefFindings $Inv) } catch { }
    try { $out += @(Get-FirefoxPrefFindings $Inv) } catch { }
    try { $out += @(Get-FlaggedExtensionFindings $Inv) } catch { }
    return @($out)
}
