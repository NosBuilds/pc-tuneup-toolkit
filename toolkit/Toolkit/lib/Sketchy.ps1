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
    'ntp.msn.com', 'search.msn.com'
)

# Search engine NAMES (Firefox browser.search.defaultenginename, Chromium and policy names) that people
# normally choose on purpose. A name is only ever compared whole (case-insensitive), never searched for inside text.
$global:TK.KnownGoodSearchEngineNames = @(
    'Google', 'Google Search', 'Bing', 'Microsoft Bing', 'DuckDuckGo', 'Yahoo', 'Yahoo!', 'Yahoo! Search',
    'Ecosia', 'Startpage', 'Startpage.com', 'Brave', 'Brave Search', 'Qwant', 'Wikipedia (en)', 'Amazon.com', 'eBay'
)

# Browser-internal schemes (a new-tab page, settings pages and the like).
$global:TK.KnownGoodBrowserSchemes = 'about|chrome|edge|brave|opera|start|ms-windows-store'

function Test-IsRemoteAccessName([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) { return $false }
    return [bool]($Text -match $global:TK.RemoteAccessPattern)
}

function Get-UrlHost([string]$Url) {
    if ([string]::IsNullOrWhiteSpace($Url)) { return '' }
    $u = $Url.Trim()
    $h = ''
    $colon = $u.IndexOf(':')
    if ($colon -gt 0 -and $u.Substring(0, $colon) -match '^[a-z][a-z0-9+.-]*$') {
        # A scheme is followed by //. http:///evil.example/, https:evil.example and about:blank have no host part.
        # A bare host with a port (evil.example:8080) is not a scheme.
        $rest = $u.Substring($colon + 1)
        if ($rest.StartsWith('//')) {
            $h = (($rest.Substring(2)) -split '[/?#\\]', 2)[0].ToLower()
        } elseif ($rest -match '^\d+([/?#]|$)') {
            return $u.Substring(0, $colon).ToLower()
        } else { return '' }
    }
    elseif ($u -match '^//') { $h = (($u.Substring(2)) -split '[/?#\\]', 2)[0].ToLower() }
    elseif ($u -match '^([^/:\s]+)') { return $matches[1].ToLower() }
    # 3.9.1: drop a user-name part and a port, so https://google.com@evil.example/ is judged as evil.example
    # and https://www.google.com:443/ as www.google.com.
    if ($h.Contains('@')) { $h = $h.Substring($h.LastIndexOf('@') + 1) }
    if ($h -match '^(\[[0-9a-f:.]*\]|[^:]*):\d*$') { $h = $matches[1] }
    if ($h -notmatch '[a-z0-9]') { return '' }   # ':', '.', '[]' and the like are not a host
    return $h
}

# 3.9.1: Chromium's search-URL templates. {google:baseURL} and {bing:baseURL} stand for that engine's own
# address (which ends in /), so what follows is a path or query on Google or Bing. Only these two names count.
$global:TK.KnownGoodSearchTemplate = '^\{(google|bing):baseURL\}(.*)$'

function Test-IsKnownGoodWebHost([string]$UrlOrHost) {
    if ([string]::IsNullOrWhiteSpace($UrlOrHost)) { return $false }
    $u = $UrlOrHost.Trim()
    # 3.9.1: Chromium search template. Known-good only when what follows cannot move to another site:
    # no // or backslash (another host), no @ (user-name part), no leading . or : (joins onto the host name),
    # no scheme, and no dot before the first / ? or #.
    if ($u -match $global:TK.KnownGoodSearchTemplate) {
        $rest = $matches[2]
        if ($rest -match '://|[\\@]' -or $rest -match '^//' -or $rest -match '^[.:]') { return $false }
        $seg = ($rest -split '[/?#]', 2)[0]
        if ($seg.Contains('.')) { return $false }
        return $true
    }
    # A {name:...} token that is not one of the two above is not known-good.
    if ($u -match '^\{') { return $false }
    # 3.9.1: only the scheme decides for browser-internal pages (chrome://newtab, about:newtab, edge://newtab).
    # Text such as "newtab" or "ntp.msn.com" somewhere else in a web address no longer counts (the host does).
    if ($u -match ('^(' + $global:TK.KnownGoodBrowserSchemes + '):')) { return $true }
    # microsoft-edge:<address> only opens the address in Edge, so the address itself is judged.
    if ($u -match '^microsoft-edge:(.*)$') {
        $inner = $matches[1].Trim()
        if ($inner -match '^//') { $inner = $inner.TrimStart('/') }
        if ($inner -match '^https?://') { return (Test-IsKnownGoodWebHost $inner) }
        return $false
    }
    # No readable host (//evil.example/, http://:80/, https://user@) is not known-good. An unset value is
    # handled by the callers, which only judge a value that is there.
    $h = Get-UrlHost $u
    if (-not $h) { return $false }
    foreach ($g in $global:TK.KnownGoodWebHosts) {
        if ($h -eq $g -or $h.EndsWith('.' + $g)) { return $true }
    }
    return $false
}

# True when a search engine NAME is on the known-good name list (whole name, any capitals).
function Test-IsKnownGoodSearchEngineName([string]$Name) {
    if ([string]::IsNullOrWhiteSpace($Name)) { return $true }
    $n = ($Name.Trim() -replace '\s+', ' ')
    foreach ($g in $global:TK.KnownGoodSearchEngineNames) { if ($n -ieq $g) { return $true } }
    return $false
}

# True when a homepage / startup / search setting has a value. An empty or blank value means the setting is
# not set (the browser uses its default), so it is not judged and never reported as a hijack.
function Test-HasSettingValue($Value) {
    if ($null -eq $Value) { return $false }
    return -not [string]::IsNullOrWhiteSpace([string]$Value)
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
    $notChecked = @()
    try {
        foreach ($p in @(Get-Process -ErrorAction Stop)) {
            $hay = [string]$p.Name + ' ' + [string]$p.ProcessName
            try { if ($p.Path) { $hay += ' ' + $p.Path } } catch { }
            if (Test-IsRemoteAccessName $hay) {
                $nm = [string]$p.Name
                $hits += [pscustomobject]@{ Name = $nm; How = 'running right now' }
            }
        }
    } catch { $notChecked += New-SketchyNotChecked 'Running apps' $_ 'The list of running apps could not be read.' }
    try {
        foreach ($it in @(Get-StartupItems)) {
            $hay = [string]$it.Name + ' ' + [string]$it.Command
            if (Test-IsRemoteAccessName $hay) {
                $hits += [pscustomobject]@{ Name = [string]$it.Name; How = 'set to start with Windows' }
            }
        }
    } catch { $notChecked += New-SketchyNotChecked 'Startup apps' $_ 'The list of apps that start with Windows could not be read.' }
    $out = @()
    $seen = @{}
    foreach ($h in $hits) {
        $label = [string]$h.Name
        $k = $label.ToLower()
        if ($seen.ContainsKey($k)) { continue }
        $seen[$k] = $true
        $out += New-SketchyFinding 'remote' $label ($label + ' is ' + $h.How + '. Remote-access apps are often legitimate, but they are also used in support scams. Worth a look if you did not install this.')
    }
    return @($out) + @($notChecked)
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
        $homePage = Get-PolicyString $d.Key 'HomepageLocation'
        if ((Test-HasSettingValue $homePage) -and -not (Test-IsKnownGoodWebHost $homePage)) {
            $k = $d.Browser + '|home|' + $homePage
            if (-not $seen.ContainsKey($k)) {
                $seen[$k] = $true
                $out += New-SketchyFinding 'hijack' ($d.Browser + ' homepage policy') ($d.Browser + ' has a Windows policy setting the homepage to ' + $homePage + '. Worth a look if you did not choose this.')
            }
        }
        # An address is judged by its host; a name only by the known-good name list.
        $search = Get-PolicyString $d.Key 'DefaultSearchProviderSearchURL'
        $searchIsGood = $true
        if (Test-HasSettingValue $search) { $searchIsGood = Test-IsKnownGoodWebHost $search }
        else {
            $search = Get-PolicyString $d.Key 'DefaultSearchProviderName'
            if (Test-HasSettingValue $search) { $searchIsGood = (Test-IsKnownGoodSearchEngineName $search) -or (Test-IsKnownGoodWebHost $search) }
        }
        if ((Test-HasSettingValue $search) -and -not $searchIsGood) {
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
            if ((Test-HasSettingValue $u) -and -not (Test-IsKnownGoodWebHost $u)) { $urls += $u }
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
        if ($null -eq $pref) {
            # Read-JsonSafe gives $null for a file that is damaged, empty, too big for Windows PowerShell 5.1, or locked.
            $out += New-SketchyNotChecked ($p.Browser + ' / ' + $p.Profile + ' settings') $null 'The Preferences file could not be read (damaged, empty, too large, or in use).'
            continue
        }
        $homePage = ''
        $searchUrl = ''
        $searchName = ''
        $startupUrls = @()
        if ($pref) {
            try { $homePage = [string]$pref.homepage } catch { }
            try { if ($pref.session -and $pref.session.startup_urls) { $startupUrls = @($pref.session.startup_urls | ForEach-Object { [string]$_ }) } } catch { }
            try {
                if ($pref.default_search_provider) {
                    $searchUrl = [string]$pref.default_search_provider.search_url
                    $searchName = [string]$pref.default_search_provider.name
                }
            } catch { }
        }
        $label = $p.Browser + ' / ' + $p.Profile
        if ((Test-HasSettingValue $homePage) -and -not (Test-IsKnownGoodWebHost $homePage)) {
            $out += New-SketchyFinding 'hijack' ($label + ' homepage') ($label + ' homepage is set to ' + $homePage + '. Worth a look if you did not choose this.')
        }
        foreach ($u in $startupUrls) {
            if ((Test-HasSettingValue $u) -and -not (Test-IsKnownGoodWebHost $u)) {
                $out += New-SketchyFinding 'hijack' ($label + ' startup page') ($label + ' opens ' + $u + ' when the browser starts. Worth a look if you did not choose this.')
            }
        }
        # An address is judged by its host. The name is only used when there is no address, and then it
        # has to be on the known-good name list (a hijacker can call a bad engine "Google").
        $searchBad = $false
        if (Test-HasSettingValue $searchUrl) { $searchBad = -not (Test-IsKnownGoodWebHost $searchUrl) }
        elseif (Test-HasSettingValue $searchName) { $searchBad = -not ((Test-IsKnownGoodSearchEngineName $searchName) -or (Test-IsKnownGoodWebHost $searchName)) }
        if ($searchBad) {
            $shown = $searchName; if (-not $shown) { $shown = $searchUrl }
            if ($searchUrl -and $searchName) { $shown = $searchName + ' (' + $searchUrl + ')' }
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
        try { $raw = Get-Content -LiteralPath $prefs -Raw -ErrorAction Stop }
        catch {
            $out += New-SketchyNotChecked ('Firefox / ' + $p.Profile + ' settings') $_ 'prefs.js could not be read.'
            continue
        }
        $homePage = ''
        if ($raw -match 'user_pref\(\s*"browser\.startup\.homepage"\s*,\s*"([^"]+)"') { $homePage = $matches[1] }
        $search = ''
        if ($raw -match 'user_pref\(\s*"browser\.search\.defaultenginename"\s*,\s*"([^"]+)"') { $search = $matches[1] }
        $label = 'Firefox / ' + $p.Profile
        if ($homePage) {
            foreach ($part in @($homePage -split '\|')) {
                if ((Test-HasSettingValue $part) -and -not (Test-IsKnownGoodWebHost $part)) {
                    $out += New-SketchyFinding 'hijack' ($label + ' homepage') ($label + ' homepage is set to ' + $part + '. Worth a look if you did not choose this.')
                }
            }
        }
        # defaultenginename is a NAME ("Google", "DuckDuckGo"), so it is compared with the known-good name list.
        if ((Test-HasSettingValue $search) -and -not (Test-IsKnownGoodSearchEngineName $search) -and -not (Test-IsKnownGoodWebHost $search)) {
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
# 3.9.1: a part that errors is reported as "could not be checked"
# instead of being dropped silently (a dropped part used to read as "clean").
function New-SketchyNotChecked([string]$What, $Err, [string]$Note = '') {
    $why = ''
    try { if ($Err -and $Err.Exception) { $why = ([string]$Err.Exception.Message -split "`r?`n")[0] } } catch { }
    $d = 'This part of the check could not run, so the toolkit cannot say whether it is clean.'
    if ($Note) { $d += ' ' + $Note }
    if ($why) { $d += ' (' + $why + ')' }
    $f = New-SketchyFinding 'notchecked' ($What + ' (could not be checked)') $d
    $f.Level = 'Unknown'
    return $f
}

function Get-SketchyFindings($Inv) {
    $out = @()
    try { $out += @(Get-RemoteAccessFindings) } catch { $out += New-SketchyNotChecked 'Remote-access apps' $_ }
    try { $out += @(Get-BrowserPolicyFindings) } catch { $out += New-SketchyNotChecked 'Browser policies' $_ }
    if ($null -eq $Inv) {
        try { $Inv = @(Get-BrowserInventory) } catch { $Inv = @(); $out += New-SketchyNotChecked 'Browser profiles' $_ }
    }
    try { $out += @(Get-ChromiumPrefFindings $Inv) } catch { $out += New-SketchyNotChecked 'Chrome / Edge / Brave / Opera settings' $_ }
    try { $out += @(Get-FirefoxPrefFindings $Inv) } catch { $out += New-SketchyNotChecked 'Firefox settings' $_ }
    try { $out += @(Get-FlaggedExtensionFindings $Inv) } catch { $out += New-SketchyNotChecked 'Browser extensions' $_ }
    return @($out)
}

# The same list, but if the whole check fails it returns one "could not be checked" entry. Use this
# instead of Invoke-Safe, which returns its default (an empty list = "clean") when a check throws.
function Get-SketchyFindingsSafe($Inv) {
    try { return @(Get-SketchyFindings $Inv) }
    catch { return @(New-SketchyNotChecked 'Anything sketchy?' $_ 'The whole check failed.') }
}
