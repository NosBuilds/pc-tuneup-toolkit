# =====================================================================
#  OneDrive.ps1 - OneDrive report (2.0.0). READ-ONLY.
#  Shows whether Desktop, Documents and Pictures are redirected into
#  OneDrive (HKCU User Shell Folders) and how much of OneDrive is
#  online-only versus kept on this PC.
#  Only the directory LISTING is used (attributes and size, the same data
#  File Explorer shows). Files are never opened, read or hashed, because
#  opening an online-only file makes OneDrive download it.
#  Never signs out, unlinks, moves, pins or frees up anything, and never
#  starts OneDrive.exe. Buttons: open the OneDrive folder in File Explorer,
#  or Microsoft's Files On-Demand help page.
# =====================================================================
$global:TK.OdMaxFiles       = 200000   # walk stops after this many files (then it is an estimate)
$global:TK.OdMaxSeconds     = 20       # ... or after this many seconds
$global:TK.OdMaxSecondsLite = 8        # quick check in the window
# File attribute bits (from the directory listing; never from opening a file).
$global:TK.OdAttrRecallOnDataAccess = 0x400000   # FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS: online-only file
$global:TK.OdAttrRecallOnOpen       = 0x40000    # FILE_ATTRIBUTE_RECALL_ON_OPEN: online-only (folder or file)
$global:TK.OdAttrOffline            = 0x1000     # FILE_ATTRIBUTE_OFFLINE
$global:TK.OdAttrPinned             = 0x80000    # "Always keep on this device"
$global:TK.OdAttrUnpinned           = 0x100000   # "Free up space" was used
$global:TK.OdShellFoldersKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
$global:TK.OdAccountsKey     = 'HKCU:\Software\Microsoft\OneDrive\Accounts'
# Microsoft's own Files On-Demand page (explains online-only files and the cloud icons).
$global:TK.OdHelpUrl = 'https://support.microsoft.com/office/save-disk-space-with-onedrive-files-on-demand-for-windows-0e6860d3-d9f3-4971-b321-7092438fb38e'
# Display name -> User Shell Folders value name.
$global:TK.OdKnownFolders = @(
    [pscustomobject]@{ Name = 'Desktop';   Value = 'Desktop' },
    [pscustomobject]@{ Name = 'Documents'; Value = 'Personal' },
    [pscustomobject]@{ Name = 'Pictures';  Value = 'My Pictures' }
)

function Test-OdOnlineOnly([int64]$Attr) {
    $m = [int64]($global:TK.OdAttrRecallOnDataAccess -bor $global:TK.OdAttrRecallOnOpen -bor $global:TK.OdAttrOffline)
    return (($Attr -band $m) -ne 0)
}

# OneDrive.exe locations (checked with Test-Path only; never started here).
function Get-OneDriveExePath {
    $c = @()
    if ($env:LOCALAPPDATA) { $c += (Join-Path $env:LOCALAPPDATA 'Microsoft\OneDrive\OneDrive.exe') }
    if ($env:ProgramFiles) { $c += (Join-Path $env:ProgramFiles 'Microsoft OneDrive\OneDrive.exe') }
    $pf86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    if ($pf86) { $c += (Join-Path $pf86 'Microsoft OneDrive\OneDrive.exe') }
    foreach ($p in $c) { if (Test-Path -LiteralPath $p) { return $p } }
    return ''
}

# Signed-in accounts: HKCU\Software\Microsoft\OneDrive\Accounts\<Personal|Business1..> with a UserFolder.
# The e-mail address is not read, so it never ends up in a report.
function Get-OneDriveAccounts {
    $out = @()
    foreach ($n in @(Get-RegSubKeyNames $global:TK.OdAccountsKey)) {
        $uf = [string](Get-RegValue ($global:TK.OdAccountsKey + '\' + $n) 'UserFolder')
        if (-not $uf) { continue }
        $kind = $(if ($n -eq 'Personal') { 'personal' } elseif ($n -like 'Business*') { 'work or school' } else { 'other' })
        $out += [pscustomobject]@{ Key = [string]$n; Kind = $kind; Folder = [Environment]::ExpandEnvironmentVariables($uf).TrimEnd('\') }
    }
    return $out
}

# Where Desktop / Documents / Pictures point, and whether that is inside OneDrive.
function Get-OdKnownFolderTargets($Accounts) {
    $rows = @()
    foreach ($kf in $global:TK.OdKnownFolders) {
        $raw = [string](Get-RegValue $global:TK.OdShellFoldersKey $kf.Value)
        $path = $(if ($raw) { [Environment]::ExpandEnvironmentVariables($raw).TrimEnd('\') } else { '' })
        $inAcct = ''
        foreach ($a in @($Accounts)) { if ($path -and $a.Folder -and ($path -ieq $a.Folder -or $path.StartsWith($a.Folder + '\', [StringComparison]::OrdinalIgnoreCase))) { $inAcct = $a.Folder } }
        # No account: still notice a path inside a "OneDrive" or "OneDrive - Company" folder.
        $looks = [bool]($path -match '\\OneDrive( - [^\\]+)?(\\|$)')
        $rows += [pscustomobject]@{ Name = $kf.Name; Path = $path; InOneDrive = [bool]($inAcct -or $looks); Account = $inAcct }
    }
    return $rows
}

# Directory listing only (FindFirstFile data). Kept in one place so tests can stand in for it.
function Get-OdDirEntries([string]$Path) {
    $di = New-Object IO.DirectoryInfo($Path)
    return $di.EnumerateFileSystemInfos()
}

function New-OdTally { return [pscustomobject]@{ Files = 0; LocalFiles = 0; LocalBytes = [double]0; OnlineFiles = 0; OnlineBytes = [double]0; PinnedFiles = 0 } }

function Add-OdFile($T, [int64]$Attr, [double]$Len) {
    $T.Files++
    if (Test-OdOnlineOnly $Attr) { $T.OnlineFiles++; $T.OnlineBytes += $Len } else { $T.LocalFiles++; $T.LocalBytes += $Len }
    if ($Attr -band $global:TK.OdAttrPinned) { $T.PinnedFiles++ }
}

# Link type of a folder that is a reparse point without OneDrive's attribute bits. OneDrive's own
# synced folders look exactly like that (a test PC: OneDrive\Desktop, \Documents, \Music, \Pictures are
# 0x410 with no cloud bits), so only real junctions and symbolic links are skipped. Get-Item reads the
# folder's own entry and link data; it does not list or download anything inside it.
function Get-OdLinkType([string]$Path) {
    try { return [string](Get-Item -LiteralPath $Path -Force -ErrorAction Stop).LinkType } catch { return 'Unknown' }
}

# Seconds since the walk started. Kept in one place so tests can use a pretend clock.
function Get-OdElapsed($Sw) { return $Sw.Elapsed.TotalSeconds }

# Walks the OneDrive folders from the listing only, with a file and time cap.
# Folders marked online-only (RECALL_ON_OPEN) are not listed, because listing them
# makes OneDrive fetch their contents list; they are counted instead.
# Junctions and symbolic links are skipped (a reparse folder without cloud bits is entered only when
# Get-OdLinkType says it is not a link; if that cannot be read, it is skipped to be safe).
function Invoke-OdWalk([string[]]$Roots, $Folders, [int]$MaxFiles = $global:TK.OdMaxFiles, [double]$MaxSeconds = $global:TK.OdMaxSeconds) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $total = New-OdTally
    $per = [ordered]@{}
    foreach ($f in @($Folders)) { if ($f.InOneDrive -and $f.Path) { $per[$f.Name] = New-OdTally } }
    $capped = ''; $unlisted = 0; $skipped = 0; $denied = 0
    $cloudBits = [int64]($global:TK.OdAttrPinned -bor $global:TK.OdAttrUnpinned -bor $global:TK.OdAttrRecallOnDataAccess -bor $global:TK.OdAttrRecallOnOpen)
    $stack = New-Object System.Collections.Stack
    foreach ($r in @($Roots)) { if ($r) { $stack.Push([string]$r) } }
    while ($stack.Count -gt 0 -and -not $capped) {
        $dir = [string]$stack.Pop()
        $owner = ''
        foreach ($f in @($Folders)) { if ($per.Contains($f.Name) -and ($dir -ieq $f.Path -or $dir.StartsWith($f.Path + '\', [StringComparison]::OrdinalIgnoreCase))) { $owner = $f.Name } }
        try {
            foreach ($e in (Get-OdDirEntries $dir)) {
                $a = [int64]$e.Attributes
                if ($a -band 0x10) {
                    if (($a -band 0x400) -and -not ($a -band $cloudBits)) {
                        $lt = Get-OdLinkType ([string]$e.FullName)
                        if ($lt -eq 'Junction' -or $lt -eq 'SymbolicLink' -or $lt -eq 'Unknown') { $skipped++; continue }
                    }
                    if ($a -band $global:TK.OdAttrRecallOnOpen) { $unlisted++; continue }
                    $stack.Push([string]$e.FullName); continue
                }
                $len = [double]0; try { $len = [double]$e.Length } catch { }
                Add-OdFile $total $a $len
                if ($owner) { Add-OdFile $per[$owner] $a $len }
                if ($total.Files -ge $MaxFiles) { $capped = 'files'; break }
                if (($total.Files % 500) -eq 0 -and (Get-OdElapsed $sw) -ge $MaxSeconds) { $capped = 'time'; break }
            }
        } catch { $denied++ }
        if (-not $capped -and (Get-OdElapsed $sw) -ge $MaxSeconds -and $stack.Count -gt 0) { $capped = 'time' }
    }
    return [pscustomobject]@{
        Total = $total; PerFolder = $per; Capped = $capped; UnlistedFolders = $unlisted; SkippedLinks = $skipped; UnreadFolders = $denied
        Seconds = [math]::Round((Get-OdElapsed $sw), 1); MaxFiles = $MaxFiles; MaxSeconds = $MaxSeconds
    }
}

# Status: NotInstalled | NotSignedIn | SignedIn
function Get-OneDriveScan([switch]$Lite) {
    $exe = Get-OneDriveExePath
    $accts = @(Get-OneDriveAccounts)
    $folders = @(Get-OdKnownFolderTargets $accts)
    $status = $(if ($accts.Count -gt 0) { 'SignedIn' } elseif ($exe) { 'NotSignedIn' } else { 'NotInstalled' })
    $walk = $null; $missingRoots = @()
    if ($status -eq 'SignedIn') {
        $roots = @()
        foreach ($a in $accts) { if (Test-Path -LiteralPath $a.Folder) { $roots += $a.Folder } else { $missingRoots += $a.Folder } }
        if ($roots.Count -gt 0) {
            $secs = $(if ($Lite) { $global:TK.OdMaxSecondsLite } else { $global:TK.OdMaxSeconds })
            $walk = Invoke-OdWalk $roots $folders $global:TK.OdMaxFiles $secs
        }
    }
    return [pscustomobject]@{ Status = $status; ExePath = $exe; Accounts = $accts; Folders = $folders; Walk = $walk; MissingRoots = $missingRoots; TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') }
}

function Format-OdNum([int64]$N) { return $N.ToString('N0', [Globalization.CultureInfo]::InvariantCulture) }
function Format-OdFiles([int64]$N) { return ((Format-OdNum $N) + ' ' + (Select-Plural ([int][math]::Min($N, 2)) 'file' 'files')) }
function Format-OdSplit($T) {
    $s = (Format-OdFiles $T.Files) + ' (' + (Format-Bytes ($T.LocalBytes + $T.OnlineBytes)) + ')'
    if ($T.Files -eq 0) { return $s }
    if ($T.OnlineFiles -eq 0) { return ($s + ', all on this PC') }
    if ($T.LocalFiles -eq 0) { return ($s + ', all online-only') }
    return ($s + ': ' + (Format-OdNum $T.LocalFiles) + ' on this PC (' + (Format-Bytes $T.LocalBytes) + '), ' + (Format-OdNum $T.OnlineFiles) + ' online-only (' + (Format-Bytes $T.OnlineBytes) + ')')
}

function Get-OdMissingFilesNote {
    return 'If a file seems to be missing from Desktop, Documents or Pictures, it may be online-only (it has a cloud icon and opens when the PC is online) or in the OneDrive recycle bin on the OneDrive website (deleted files stay there for a while, 30 days for personal accounts).'
}

function Get-OneDriveVerdict($Scan) {
    $sub = 'Read from the folder listing only: no file was opened, so nothing was downloaded. Nothing was signed out, unlinked or moved. Read-only.'
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Text = 'The OneDrive report did not run.'; Lines = @('The OneDrive report did not run.'); Sub = $sub; HasFolder = $false; HasHelp = $false } }
    $lines = @()
    $inOd = @(@($Scan.Folders) | Where-Object { $_.InOneDrive })
    $notOd = @(@($Scan.Folders) | Where-Object { -not $_.InOneDrive })
    if ($Scan.Status -ne 'SignedIn') {
        $lines += $(if ($Scan.Status -eq 'NotInstalled') { 'OneDrive is not installed, so nothing is synced to OneDrive.' } else { 'OneDrive is installed but not signed in, so nothing is syncing.' })
        if ($inOd.Count -gt 0) {
            $names = (@($inOd | ForEach-Object { $_.Name }) -join ', ')
            $lines += ($names + ' still ' + (Select-Plural $inOd.Count 'points' 'point') + ' into a OneDrive folder, so ' + (Select-Plural $inOd.Count 'it is' 'they are') + ' not being backed up by OneDrive right now. Signing in to OneDrive again picks up where it left off.')
            $lines += (Get-OdMissingFilesNote)
            return [pscustomobject]@{ Level = 'Look'; Text = ($lines -join "`n"); Lines = $lines; Sub = $sub; HasFolder = $false; HasHelp = ($Scan.Status -eq 'NotSignedIn') }
        }
        $lines += 'Desktop, Documents and Pictures are ordinary folders on this PC.'
        return [pscustomobject]@{ Level = 'Info'; Text = ($lines -join "`n"); Lines = $lines; Sub = $sub; HasFolder = $false; HasHelp = ($Scan.Status -eq 'NotSignedIn') }
    }
    $kinds = @(@($Scan.Accounts) | ForEach-Object { $_.Kind } | Select-Object -Unique)
    $lines += ('OneDrive is signed in (' + ($kinds -join ' and ') + ' ' + (Select-Plural @($Scan.Accounts).Count 'account' 'accounts') + ').')
    if ($inOd.Count -eq 0) { $lines += 'Desktop, Documents and Pictures are not in OneDrive (they stay on this PC only).' }
    else {
        $lines += ('In OneDrive (backed up): ' + (@($inOd | ForEach-Object { $_.Name }) -join ', ') + '.' + $(if ($notOd.Count -gt 0) { ' Not in OneDrive: ' + (@($notOd | ForEach-Object { $_.Name }) -join ', ') + '.' } else { '' }))
    }
    $w = $Scan.Walk
    $level = 'Good'
    if (-not $w) {
        $level = 'Unknown'
        $lines += ('Not checked: the OneDrive folder was not found' + $(if (@($Scan.MissingRoots).Count) { ' (' + (@($Scan.MissingRoots) -join ', ') + ')' } else { '' }) + '.')
    } else {
        $est = ''
        if ($w.Capped -eq 'files') { $est = ' This is an estimate: the count stopped after ' + (Format-OdNum $w.MaxFiles) + ' files.' }
        elseif ($w.Capped -eq 'time') { $est = ' This is an estimate: the count stopped after ' + $w.MaxSeconds + ' seconds.' }
        $lines += ('All of OneDrive: ' + (Format-OdSplit $w.Total) + '.' + $est)
        foreach ($k in @($w.PerFolder.Keys)) { $lines += ($k + ': ' + (Format-OdSplit $w.PerFolder[$k]) + '.') }
        if ($w.Total.OnlineFiles -gt 0) { $lines += 'Online-only files take no space on this PC. They download when opened, so they need the internet.' }
        $extra = @()
        if ($w.UnlistedFolders -gt 0) { $extra += ((Format-Count $w.UnlistedFolders 'folder') + ' online-only, not counted (listing ' + (Select-Plural $w.UnlistedFolders 'it' 'them') + ' would make OneDrive fetch ' + (Select-Plural $w.UnlistedFolders 'it' 'them') + ')') }
        if ($w.SkippedLinks -gt 0) { $extra += ((Format-Count $w.SkippedLinks 'link') + ' to other folders skipped') }
        if ($w.UnreadFolders -gt 0) { $extra += ((Format-Count $w.UnreadFolders 'folder') + ' could not be listed') }
        if ($extra.Count -gt 0) { $lines += ('Estimate: ' + ($extra -join '; ') + '.') }
    }
    $lines += (Get-OdMissingFilesNote)
    return [pscustomobject]@{ Level = $level; Text = ($lines -join "`n"); Lines = $lines; Sub = $sub; HasFolder = [bool]$w; HasHelp = $true }
}

function Get-OneDriveCard($Scan) {
    $v = Get-OneDriveVerdict $Scan
    $btns = @()
    if ($v.HasFolder) { $btns += @{ Text = 'Open OneDrive folder'; Action = 'onedrive-folder'; Kind = 'outline' } }
    if ($v.HasHelp) { $btns += @{ Text = 'About online-only files'; Action = ('open:' + $global:TK.OdHelpUrl); Kind = 'outline' } }
    return @{ Title = 'OneDrive'; Level = $v.Level; Text = $v.Text; Sub = $v.Sub; Buttons = $btns; NeedsAdmin = $false }
}

# Opens the (first) OneDrive folder in File Explorer. OneDrive itself is not started,
# and opening a folder window does not download files.
function Get-OneDriveFolderToOpen {
    foreach ($a in @(Get-OneDriveAccounts)) { if ($a.Folder -and (Test-Path -LiteralPath $a.Folder)) { return [string]$a.Folder } }
    return ''
}
function Open-OneDriveFolder {
    $f = Get-OneDriveFolderToOpen
    if (-not $f) { throw 'No OneDrive folder was found on this PC.' }
    Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $f + '"')
}

function Show-OneDriveText {
    Write-Title 'OneDrive report (read-only)'
    Write-Info 'Reads the folder listing only. No file is opened, so nothing is downloaded. Nothing is unlinked or moved.'
    $v = Get-OneDriveVerdict (Get-OneDriveScan)
    Write-Host ''
    Write-Info ('Result: ' + (Get-LevelText $v.Level))
    foreach ($l in @($v.Lines)) { Write-Info $l }
    Write-Info $v.Sub
    if ($v.HasHelp) { Write-Info ('About online-only files (Microsoft): ' + $global:TK.OdHelpUrl) }
    if ($v.HasFolder -and (Read-YesNo 'Open your OneDrive folder in File Explorer?' $false)) { try { Open-OneDriveFolder } catch { Write-Warn $_.Exception.Message } }
}

# ---------------------------------------------------------------------
#  Sample data (self-test and box tests only; nothing is read)
# ---------------------------------------------------------------------
function New-OneDriveSample([string]$Kind) {
    $acct = @([pscustomobject]@{ Key = 'Personal'; Kind = 'personal'; Folder = 'C:\Users\Sam\OneDrive' })
    $f = @(
        [pscustomobject]@{ Name = 'Desktop';   Path = 'C:\Users\Sam\OneDrive\Desktop';   InOneDrive = $true;  Account = 'C:\Users\Sam\OneDrive' },
        [pscustomobject]@{ Name = 'Documents'; Path = 'C:\Users\Sam\OneDrive\Documents'; InOneDrive = $true;  Account = 'C:\Users\Sam\OneDrive' },
        [pscustomobject]@{ Name = 'Pictures';  Path = 'C:\Users\Sam\Pictures';           InOneDrive = $false; Account = '' }
    )
    $local = @(
        [pscustomobject]@{ Name = 'Desktop';   Path = 'C:\Users\Sam\Desktop';   InOneDrive = $false; Account = '' },
        [pscustomobject]@{ Name = 'Documents'; Path = 'C:\Users\Sam\Documents'; InOneDrive = $false; Account = '' },
        [pscustomobject]@{ Name = 'Pictures';  Path = 'C:\Users\Sam\Pictures';  InOneDrive = $false; Account = '' }
    )
    if ($Kind -eq 'none') { return [pscustomobject]@{ Status = 'NotInstalled'; ExePath = ''; Accounts = @(); Folders = $local; Walk = $null; MissingRoots = @(); TakenAt = '' } }
    if ($Kind -eq 'signedout') { return [pscustomobject]@{ Status = 'NotSignedIn'; ExePath = 'C:\Users\Sam\AppData\Local\Microsoft\OneDrive\OneDrive.exe'; Accounts = @(); Folders = @(@($f[0], $f[1]) | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Path = $_.Path; InOneDrive = $true; Account = '' } }) + @($f[2]); Walk = $null; MissingRoots = @(); TakenAt = '' } }
    $t = [pscustomobject]@{ Files = 18240; LocalFiles = 5120; LocalBytes = [double]9.4GB; OnlineFiles = 13120; OnlineBytes = [double]41.7GB; PinnedFiles = 0 }
    $d = [pscustomobject]@{ Files = 212; LocalFiles = 212; LocalBytes = [double]1.1GB; OnlineFiles = 0; OnlineBytes = [double]0; PinnedFiles = 0 }
    $o = [pscustomobject]@{ Files = 6400; LocalFiles = 900; LocalBytes = [double]2.3GB; OnlineFiles = 5500; OnlineBytes = [double]12.8GB; PinnedFiles = 0 }
    $per = [ordered]@{ Desktop = $d; Documents = $o }
    $capped = $(if ($Kind -eq 'capped') { 'time' } else { '' })
    $walk = [pscustomobject]@{ Total = $t; PerFolder = $per; Capped = $capped; UnlistedFolders = $(if ($Kind -eq 'capped') { 3 } else { 0 }); SkippedLinks = 0; UnreadFolders = 0; Seconds = 6.2; MaxFiles = 200000; MaxSeconds = 20 }
    return [pscustomobject]@{ Status = 'SignedIn'; ExePath = 'C:\Program Files\Microsoft OneDrive\OneDrive.exe'; Accounts = $acct; Folders = $f; Walk = $walk; MissingRoots = @(); TakenAt = '' }
}
