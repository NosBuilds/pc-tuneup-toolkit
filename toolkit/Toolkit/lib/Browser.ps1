# =====================================================================
#  Browser.ps1 - Chrome / Edge / Brave / Opera / Opera GX / Firefox:
#    - finds profiles
#    - lists extensions (REPORT ONLY - never removes them)
#    - clears CACHE folders only, only while the browser is closed.
#  Never touched: cookies, passwords, history, sessions/tabs, bookmarks,
#  autofill, site storage, Local State, extensions or profiles.
#  Never closes or kills a browser.
# =====================================================================

# Only these folder names are ever emptied.
$global:TK.ChromiumProfileCaches = @('Cache', 'Code Cache', 'GPUCache', 'DawnCache', 'DawnGraphiteCache', 'DawnWebGPUCache')
$global:TK.ChromiumRootCaches    = @('ShaderCache', 'GrShaderCache', 'GraphiteDawnCache', 'GPUPersistentCache')
$global:TK.FirefoxCaches         = @('cache2', 'startupCache')

function Get-BrowserDefs {
    $defs = @()
    if ($env:LOCALAPPDATA) {
        $defs += @{ Name = 'Chrome';  Kind = 'Chromium'; Root = (Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data');              Proc = 'chrome' }
        $defs += @{ Name = 'Edge';    Kind = 'Chromium'; Root = (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data');            Proc = 'msedge' }
        $defs += @{ Name = 'Brave';   Kind = 'Chromium'; Root = (Join-Path $env:LOCALAPPDATA 'BraveSoftware\Brave-Browser\User Data'); Proc = 'brave' }
    }
    # Opera keeps its profile in Roaming and most of its cache in Local.
    if ($env:APPDATA -and $env:LOCALAPPDATA) {
        $defs += @{ Name = 'Opera';    Kind = 'Opera'; Root = (Join-Path $env:APPDATA 'Opera Software\Opera Stable');    LocalRoot = (Join-Path $env:LOCALAPPDATA 'Opera Software\Opera Stable');    Proc = 'opera' }
        $defs += @{ Name = 'Opera GX'; Kind = 'Opera'; Root = (Join-Path $env:APPDATA 'Opera Software\Opera GX Stable'); LocalRoot = (Join-Path $env:LOCALAPPDATA 'Opera Software\Opera GX Stable'); Proc = 'opera' }
    }
    if ($env:APPDATA) {
        $local = $null
        if ($env:LOCALAPPDATA) { $local = Join-Path $env:LOCALAPPDATA 'Mozilla\Firefox\Profiles' }
        $defs += @{ Name = 'Firefox'; Kind = 'Firefox'; Root = (Join-Path $env:APPDATA 'Mozilla\Firefox\Profiles'); LocalRoot = $local; Proc = 'firefox' }
    }
    return $defs
}

# Reads a small JSON file; $null on any problem (missing, locked, too big for 5.1).
function Read-JsonSafe([string]$Path) {
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return $null }
        $fs = New-Object IO.FileStream($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        $sr = New-Object IO.StreamReader($fs)
        $raw = $sr.ReadToEnd(); $sr.Dispose()
        if ($raw.Length -gt 2000000) { return $null }   # Windows PowerShell 5.1 JSON limit
        return ($raw | ConvertFrom-Json)
    } catch { return $null }
}

function Get-FolderSizeSafe([string]$Path) { return (Get-FolderBytes $Path) }

# Resolves "__MSG_appName__" style names from the extension's _locales folder.
function Resolve-ExtName([string]$Name, [string]$ExtDir, $Manifest) {
    if ($Name -notmatch '^__MSG_(.+)__$') { return $Name }
    $key = $matches[1]
    $locales = @()
    if ($Manifest.default_locale) { $locales += [string]$Manifest.default_locale }
    $locales += 'en', 'en_US'
    foreach ($loc in $locales) {
        $m = Read-JsonSafe (Join-Path $ExtDir ('_locales\' + $loc + '\messages.json'))
        if ($null -eq $m) { continue }
        foreach ($p in $m.PSObject.Properties) { if ($p.Name -ieq $key -and $p.Value.message) { return [string]$p.Value.message } }
    }
    return $Name
}

function Get-ChromiumExtensions([string]$ProfileDir) {
    $list = @()
    $extRoot = Join-Path $ProfileDir 'Extensions'
    if (-not (Test-Path -LiteralPath $extRoot)) { return $list }
    foreach ($idDir in @(Get-ChildItem -LiteralPath $extRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^[a-p]{32}$' })) {
        $verDir = Get-ChildItem -LiteralPath $idDir.FullName -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
        if (-not $verDir) { continue }
        $man = Read-JsonSafe (Join-Path $verDir.FullName 'manifest.json')
        if ($null -eq $man) { continue }
        $name = Resolve-ExtName ([string]$man.name) $verDir.FullName $man
        $upd = [string]$man.update_url
        $store = ''; $flag = ''
        if ($upd -match 'clients2\.google\.com/service/update2/crx') { $store = 'Chrome Web Store' }
        elseif ($upd -match 'edge\.microsoft\.com/extensionwebstorebase') { $store = 'Microsoft Edge Add-ons' }
        elseif ($upd) { $store = 'Other: ' + ($upd -replace '^https?://([^/]+).*$', '$1'); $flag = 'Not from an official store' }
        else { $store = 'No store link'; $flag = 'Not from an official store (side-loaded or installed by a program)' }
        $list += [pscustomobject]@{ Name = $name; Id = $idDir.Name; Version = $verDir.Name; Store = $store; Flag = $flag }
    }
    return $list
}

function Get-FirefoxExtensions([string]$ProfileDir) {
    $list = @()
    $j = Read-JsonSafe (Join-Path $ProfileDir 'extensions.json')
    if ($null -eq $j) { return $list }
    foreach ($a in @($j.addons)) {
        if ($a.type -ne 'extension') { continue }
        if ([string]$a.location -match '^app-(system|builtin)') { continue }
        $name = [string]$a.defaultLocale.name
        if (-not $name) { $name = [string]$a.id }
        $src = [string]$a.sourceURI
        $store = 'Firefox Add-ons'; $flag = ''
        if ([string]$a.location -ne 'app-profile') { $store = 'Installed by another program (' + $a.location + ')'; $flag = 'Not installed from the browser' }
        elseif ($src -and $src -notmatch 'addons\.mozilla\.org|addons\.cdn\.mozilla\.net') { $store = 'Other: ' + ($src -replace '^[a-z]+://([^/]+).*$', '$1'); $flag = 'Not from addons.mozilla.org' }
        $list += [pscustomobject]@{ Name = $name; Id = [string]$a.id; Version = [string]$a.version; Store = $store; Flag = $flag }
    }
    return $list
}

# Everything found: one entry per browser profile.
function Get-BrowserInventory {
    $result = @()
    foreach ($b in (Get-BrowserDefs)) {
        if (-not (Test-Path -LiteralPath $b.Root)) { continue }
        if ($b.Kind -eq 'Chromium') {
            $names = @{}
            $ls = Read-JsonSafe (Join-Path $b.Root 'Local State')
            if ($ls -and $ls.profile -and $ls.profile.info_cache) {
                foreach ($p in $ls.profile.info_cache.PSObject.Properties) { $names[$p.Name] = [string]$p.Value.name }
            }
            $rootCaches = @($global:TK.ChromiumRootCaches | ForEach-Object { Join-Path $b.Root $_ } | Where-Object { Test-Path -LiteralPath $_ })
            $first = $true
            foreach ($pd in @(Get-ChildItem -LiteralPath $b.Root -Directory -ErrorAction SilentlyContinue | Where-Object { ($_.Name -eq 'Default' -or $_.Name -like 'Profile *') -and (Test-Path -LiteralPath (Join-Path $_.FullName 'Preferences')) })) {
                $caches = @($global:TK.ChromiumProfileCaches | ForEach-Object { Join-Path $pd.FullName $_ } | Where-Object { Test-Path -LiteralPath $_ })
                if ($first) { $caches += $rootCaches; $first = $false }   # browser-wide caches counted once
                $display = $pd.Name; if ($names.ContainsKey($pd.Name) -and $names[$pd.Name]) { $display = $names[$pd.Name] + ' (' + $pd.Name + ')' }
                $bytes = [double]0; foreach ($c in $caches) { $bytes += Get-FolderSizeSafe $c }
                $result += [pscustomobject]@{ Browser = $b.Name; Proc = $b.Proc; Profile = $display; Root = $b.Root; CacheRoot = $b.Root; CacheDirs = $caches; CacheBytes = $bytes; Extensions = @(Get-ChromiumExtensions $pd.FullName) }
            }
        } elseif ($b.Kind -eq 'Opera') {
            # One profile; the profile folder is the root itself.
            $caches = @()
            foreach ($base in @($b.Root, $b.LocalRoot)) {
                if (-not $base) { continue }
                foreach ($c in (@($global:TK.ChromiumProfileCaches) + @($global:TK.ChromiumRootCaches))) {
                    $p = Join-Path $base $c
                    if ((Test-Path -LiteralPath $p) -and ($caches -notcontains $p)) { $caches += $p }
                }
            }
            $bytes = [double]0; foreach ($c in $caches) { $bytes += Get-FolderSizeSafe $c }
            $result += [pscustomobject]@{ Browser = $b.Name; Proc = $b.Proc; Profile = 'Default'; Root = $b.Root; CacheRoot = $b.LocalRoot; CacheDirs = $caches; CacheBytes = $bytes; Extensions = @(Get-ChromiumExtensions $b.Root) }
        } else {
            foreach ($pd in @(Get-ChildItem -LiteralPath $b.Root -Directory -ErrorAction SilentlyContinue)) {
                $caches = @()
                $cacheBase = $pd.FullName
                if ($b.LocalRoot) { $cacheBase = Join-Path $b.LocalRoot $pd.Name }
                foreach ($c in $global:TK.FirefoxCaches) { $p = Join-Path $cacheBase $c; if (Test-Path -LiteralPath $p) { $caches += $p } }
                $bytes = [double]0; foreach ($c in $caches) { $bytes += Get-FolderSizeSafe $c }
                $cacheRoot = $b.Root; if ($b.LocalRoot) { $cacheRoot = $b.LocalRoot }
                $result += [pscustomobject]@{ Browser = $b.Name; Proc = $b.Proc; Profile = $pd.Name; Root = $b.Root; CacheRoot = $cacheRoot; CacheDirs = $caches; CacheBytes = $bytes; Extensions = @(Get-FirefoxExtensions $pd.FullName) }
            }
        }
    }
    return $result
}

# A cache path is only accepted if its folder name is on our allow-list.
function Test-IsAllowedCacheDir([string]$Path) {
    $leaf = Split-Path -Leaf $Path
    $allowed = @($global:TK.ChromiumProfileCaches) + @($global:TK.ChromiumRootCaches) + @($global:TK.FirefoxCaches)
    return ($allowed -contains $leaf)
}

function Test-IsUnder([string]$Path, [string]$Root) {
    if (-not $Path -or -not $Root) { return $false }
    $full = [IO.Path]::GetFullPath($Path)
    $r = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    return ($full.Length -gt $r.Length -and $full.StartsWith($r, [StringComparison]::OrdinalIgnoreCase))
}

function Test-BrowserRunning([string]$Proc) {
    return (@(Get-Process -Name $Proc -ErrorAction SilentlyContinue | Where-Object { $_ }).Count -gt 0)
}

function Save-BrowserReport($Inv) {
    $rows = @()
    foreach ($p in $Inv) {
        foreach ($e in $p.Extensions) {
            $flag = $e.Flag; if ($flag) { $flag = '<!raw><span class="bad">' + (ConvertTo-HtmlText $flag) + '</span>' }
            $rows += ,@($p.Browser, $p.Profile, $e.Name, $e.Id, $e.Store, $flag)
        }
    }
    $body = '<h1>Browser extensions - ' + (ConvertTo-HtmlText $env:COMPUTERNAME) + '</h1><p class="sub">' + (Get-Date -Format 'yyyy-MM-dd HH:mm') + ' - report only, nothing was removed.</p>'
    if ($rows.Count -eq 0) { $body += '<p>No extensions found.</p>' } else { $body += (Get-HtmlTable @('Browser', 'Profile', 'Extension', 'ID', 'Installed from', 'Flag') $rows) }
    $body += '<p class="note">"Not from an official store" does not always mean bad (company tools, password managers installed by their app). Unknown ones that nobody remembers installing are worth removing from the browser''s Extensions page.</p>'
    $out = Join-Path $global:TK.Session 'browser-extensions.html'
    (Get-HtmlPage 'Browser extensions' $body) | Out-File -FilePath $out -Encoding utf8
    Save-Json @($Inv | Select-Object Browser, Profile, CacheBytes, Extensions) (Join-Path $global:TK.Session 'browser-extensions.json')
    return $out
}

function Invoke-BrowserCleanup {
    Write-Title 'Browsers: extension check + cache cleanup'
    Write-Info 'Clears CACHE ONLY. Cookies, saved passwords, history, open tabs and bookmarks are NOT touched.'
    Write-Info 'Extensions are only listed - nothing is removed.'
    $inv = @(Get-BrowserInventory)
    if ($inv.Count -eq 0) { Write-Info 'No Chrome, Edge, Brave, Opera or Firefox profiles found for this user.'; return }

    # 1) Extensions report
    foreach ($p in $inv) {
        Write-Host ''
        Write-Host ('  ' + $p.Browser + ' - ' + $p.Profile + '  (cache ' + (Format-Bytes $p.CacheBytes) + ')') -ForegroundColor Cyan
        if (@($p.Extensions).Count -eq 0) { Write-Info '    no extensions' }
        foreach ($e in $p.Extensions) {
            if ($e.Flag) { Write-Host ('    [!] ' + $e.Name + '  [' + $e.Id + '] - ' + $e.Flag) -ForegroundColor Yellow }
            else { Write-Info ('    ' + $e.Name + '  [' + $e.Id + '] - ' + $e.Store) }
        }
    }
    $rep = Save-BrowserReport $inv
    Write-Good ('Extension report saved: ' + $rep)
    $flagged = @($inv | ForEach-Object { $_.Extensions } | Where-Object { $_.Flag }).Count
    if ($flagged -gt 0) { Write-Warn ((Format-Count $flagged 'extension') + ' flagged. Ask the customer; remove unknown ones yourself from the browser''s Extensions page.') }

    # 2) Cache, one browser at a time
    $names = @($inv | ForEach-Object { $_.Browser } | Select-Object -Unique)
    $safetyDone = $false
    foreach ($bn in $names) {
        $profiles = @($inv | Where-Object { $_.Browser -eq $bn })
        $total = [double](($profiles | Measure-Object CacheBytes -Sum).Sum)
        Write-Host ''
        if ($total -lt 1MB) { Write-Info ($bn + ': cache is tiny, skipping.'); continue }
        if (-not (Read-YesNo ('Clear ' + $bn + ' cache (' + (Format-Bytes $total) + ')? Logins and history stay.'))) { continue }
        $proc = $profiles[0].Proc
        $skip = $false
        while (Test-BrowserRunning $proc) {
            Write-Warn ($bn + ' is open. Ask the customer to save their work and close it (I will NOT close it).')
            if ($bn -eq 'Edge') { Write-Info '  Edge can keep running in the background: also close it from the system tray (^ by the clock).' }
            $a = Read-Host '  Press Enter when closed, or type s to skip this browser'
            if ($a -match '^\s*s') { $skip = $true; break }
        }
        if ($skip) { Write-Info ($bn + ' skipped.'); continue }
        if (-not $safetyDone) { if (-not (Assert-SafetyNet)) { return }; $safetyDone = $true }

        $freed = [double]0; $skippedFiles = 0
        foreach ($p in $profiles) {
            foreach ($dir in $p.CacheDirs) {
                if (-not (Test-IsAllowedCacheDir $dir)) { Write-Warn ('Refusing non-cache folder: ' + $dir); continue }
                if (-not ((Test-IsUnder $dir $p.CacheRoot) -or (Test-IsUnder $dir $p.Root))) { Write-Warn ('Refusing folder outside the browser: ' + $dir); continue }
                $r = Remove-FolderContents $dir
                $freed += $r.Freed; $skippedFiles += $r.Skipped
            }
        }
        Write-Good ($bn + ' cache cleared: ' + (Format-Bytes $freed) + ' freed.' + $(if ($skippedFiles) { ' ' + $skippedFiles + ' files in use were skipped.' } else { '' }))
        Add-FreedBytes 'Browser caches' $freed
        Add-Action 'Browser' ('Cleared ' + $bn + ' cache only (' + (Format-Bytes $freed) + '); cookies, passwords, history and bookmarks untouched') 'Not needed: the browser rebuilds its cache as you browse (first page loads may be a bit slower).'
    }
}
