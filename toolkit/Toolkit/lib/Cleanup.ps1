# =====================================================================
#  Cleanup.ps1 - SAFE cleanup actions. Every action:
#    1) shows what it will do and how much,
#    2) asks y/n,
#    3) makes sure a restore point exists (Assert-SafetyNet),
#    4) logs what changed and how to undo it.
#  Nothing here deletes personal files or game files.
#  Protected startup entries and protected folders live in Common.ps1.
# =====================================================================

# Entries that are OK to disable but deserve a second look (hardware helpers, sync).
# Game launchers, Discord, Tailscale and bot/watchdog scripts are fully
# protected instead (see $global:TK.StartupKeep in Common.ps1).
$global:TK.StartupCaution = 'realtek|rtk|audio|synaptics|elan|touchpad|igfx|intel|nvidia|amd|radeon|logitech|razer|corsair|steelseries|onedrive|dropbox|google ?drive|icloud|bluetooth|wacom|hotkey|asus|lenovo|dell|\bhp\b|bsg|battlestate'

# Is this path a real temp folder? (guards against deleting the wrong thing)
function Test-IsTempPath([string]$Path) {
    if (-not $Path) { return $false }
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    if ($full.Length -lt 7) { return $false }                       # X:\Temp is 7 chars; C:\ is 3
    if ($full -notmatch '\\Temp(\\\d+)?$') { return $false }
    if ($full -ieq $env:SystemRoot -or $full -ieq $env:USERPROFILE) { return $false }
    return $true
}

# ---------------------------------------------------------------------
#  1. Temp files
# ---------------------------------------------------------------------
function Invoke-TempCleanup {
    Write-Title 'Clean temporary files'
    Write-Info 'Temp files are throwaway files Windows and apps leave behind.'
    Write-Info 'Only files older than 24 hours are removed. Files in use are skipped automatically.'
    $cutoff = (Get-Date).AddHours(-24)
    $plan = @()
    foreach ($t in (Get-TempFolders)) {
        if (-not (Test-IsTempPath $t)) { Write-Warn ('Skipping unexpected temp path: ' + $t); continue }
        if (Test-IsProtectedPath $t) { Write-Warn ('Skipping protected path: ' + $t); continue }
        if (-not (Test-Path -LiteralPath $t)) { continue }
        $files = @(Get-FilesNoLinks $t '*' $true | Where-Object { $_.LastWriteTime -lt $cutoff })
        $size = [double](($files | Measure-Object Length -Sum).Sum)
        $plan += [pscustomobject]@{ Path = $t; Files = $files; Size = $size }
        Write-Info ('{0}: {1} files, {2}' -f $t, $files.Count, (Format-Bytes $size))
    }
    $total = [double](($plan | Measure-Object Size -Sum).Sum)
    if ($total -le 0) { Write-Good 'Nothing old enough to clean.'; return }
    if (-not (Read-YesNo ('Delete about ' + (Format-Bytes $total) + ' of old temp files?'))) { return }
    if (-not (Assert-SafetyNet)) { return }

    $freed = [double]0; $count = 0; $skipped = 0
    foreach ($p in $plan) {
        foreach ($f in $p.Files) {
            if (Test-IsProtectedPath $f.DirectoryName) { $skipped++; continue }
            try { $len = $f.Length; Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $freed += $len; $count++ }
            catch { $skipped++ }
        }
        # remove now-empty old subfolders (deepest first), never the Temp folder itself
        # Get-FilesNoLinks does not follow junctions, so this cannot walk outside Temp.
        @(Get-FilesNoLinks $p.Path '*' $true -Folders) |
            Where-Object { $_.LastWriteTime -lt $cutoff } |
            Sort-Object { $_.FullName.Length } -Descending |
            ForEach-Object {
                if (Test-IsProtectedPath $_.FullName) { return }
                if (@(Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue).Count -eq 0) {
                    Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
                }
            }
    }
    Write-Good ('Deleted {0} temp files, freed {1}. Skipped {2} in use.' -f $count, (Format-Bytes $freed), $skipped)
    Add-FreedBytes 'Temp files' $freed
    Add-Action 'Cleanup' ('Deleted {0} old temporary files ({1}) from {2}' -f $count, (Format-Bytes $freed), (($plan | ForEach-Object { $_.Path }) -join ' and ')) 'Not needed: temp files are throwaway; apps recreate what they need.'
}

# ---------------------------------------------------------------------
#  2. Recycle Bin (customer must agree)
# ---------------------------------------------------------------------
function Invoke-RecycleBinEmpty {
    Write-Title 'Empty the Recycle Bin'
    $size = Get-RecycleBinBytes
    Write-Info ('Recycle Bin holds about ' + (Format-Bytes $size) + ' (signed-in user, all drives).')
    if ($size -le 0) { Write-Good 'Already empty.'; return }
    Write-Warn 'These are files the PC owner deleted. Emptying is PERMANENT. Ask them first.'
    if (-not (Read-YesNo ('Permanently empty the Recycle Bin (' + (Format-Bytes $size) + ')? Only if the owner said OK.'))) { Write-Info 'Left alone.'; return }
    if (-not (Assert-SafetyNet)) { return }
    $err = ''
    try { Clear-RecycleBin -Force -ErrorAction Stop } catch { $err = $_.Exception.Message }
    # Clear-RecycleBin sometimes reports an error even when it worked, so measure again.
    $left = Get-RecycleBinBytes
    if ($left -lt $size) {
        Write-Good ('Recycle Bin emptied (' + (Format-Bytes ($size - $left)) + ').')
        Add-FreedBytes 'Recycle Bin' ($size - $left)
        Add-Action 'Cleanup' ('Emptied the Recycle Bin (' + (Format-Bytes ($size - $left)) + '), with the customer''s OK') 'Cannot be undone (customer approved).'
    } else {
        Write-Bad ('Could not empty it. ' + $err)
    }
}

# ---------------------------------------------------------------------
#  3. Windows Disk Cleanup + component store cleanup (built-in tools)
# ---------------------------------------------------------------------
function Invoke-WindowsCleanup {
    Write-Title 'Windows built-in cleanup (optional, can be slow)'
    $sysDrive = $env:SystemDrive
    Write-Info 'A) Disk Cleanup (cleanmgr) on these safe categories only:'
    $safe = @('Temporary Files', 'Thumbnail Cache', 'Delivery Optimization Files', 'Windows Error Reporting Files',
              'Temporary Setup Files', 'Setup Log Files', 'Windows Upgrade Log Files', 'Update Cleanup',
              'Internet Cache Files', 'Old ChkDsk Files', 'Downloaded Program Files')
    Write-Info ('   ' + ($safe -join ', '))
    Write-Info '   NOT touched: Downloads folder, Recycle Bin, Previous Windows installation.'
    Write-Info '   (Shader caches and crash dumps have their own options: 15 and 16.)'
    Write-Info 'B) Component store cleanup (DISM /StartComponentCleanup) - removes old replaced Windows update files.'
    Write-Info '   Uses no /ResetBase, so installed updates can still be uninstalled. Can take 5-20 minutes.'

    $doA = Read-YesNo 'Run A) Disk Cleanup?'
    $doB = Read-YesNo 'Run B) Component store cleanup?'
    if (-not $doA -and -not $doB) { return }
    if (-not (Assert-SafetyNet)) { return }

    $freeBefore = [double](Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='" + $sysDrive + "'")).FreeSpace

    if ($doA) {
        $cleanmgr = Join-Path $env:SystemRoot 'System32\cleanmgr.exe'
        if (-not (Test-Path -LiteralPath $cleanmgr)) { Write-Warn 'cleanmgr.exe not found on this PC, skipping A.' }
        else {
            $vc = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches'
            $flag = 'StateFlags0777'   # our own preset number; removed again afterwards
            $set = @()
            foreach ($c in $safe) {
                $k = $vc + '\' + $c
                if (Test-Path -LiteralPath $k) { try { Set-RegValue $k $flag 2 'DWord'; $set += $k } catch { } }
            }
            Write-Info 'Running Disk Cleanup (a small window may appear)...'
            try { Start-Process -FilePath $cleanmgr -ArgumentList '/sagerun:777' -Wait -ErrorAction Stop } catch { Write-Bad ('Disk Cleanup failed: ' + $_.Exception.Message) }
            foreach ($k in $set) { try { Remove-RegValue $k $flag } catch { } }
            Write-Good 'Disk Cleanup finished.'
        }
    }
    if ($doB) { [void](Invoke-ComponentCleanupRun) }

    $freeAfter = [double](Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='" + $sysDrive + "'")).FreeSpace
    $freed = $freeAfter - $freeBefore
    Write-Info ('Measured free-space change on ' + $sysDrive + ' during this step: ' + (Format-Bytes $freed))
    Add-FreedBytes 'Windows Disk Cleanup / DISM (measured free-space change)' $freed
    $what = @(); if ($doA) { $what += 'Windows Disk Cleanup (safe categories)' }; if ($doB) { $what += 'Windows component store cleanup (DISM)' }
    $undo = 'Not needed: only Windows leftovers were removed.'
    if ($doB) { $undo = 'Not needed: only replaced Windows update files were removed. Installed updates can still be uninstalled (DISM was run without /ResetBase).' }
    Add-Action 'Cleanup' ('Ran ' + ($what -join ' and ') + '. Measured free-space change during this step: ' + (Format-Bytes $freed)) $undo
}

# Disables one logon/boot scheduled task. Undo re-enables it. Windows (Microsoft) tasks are refused.
function Disable-ScheduledStartup($Item) {
    $why = Get-StartupProtection $Item
    if ($why) { Write-Warn ((Get-FriendlyStartupName $Item) + ' is protected (' + (Get-StartupProtectionLabel $why) + '), skipped.'); return }
    if (-not (Get-Command -Name Disable-ScheduledTask -ErrorAction SilentlyContinue)) {
        Write-Bad 'This Windows edition cannot change scheduled tasks from this toolkit.'; return
    }
    $entry = [pscustomobject]@{
        Type = 'ScheduledTask'
        Label = ('Scheduled task: ' + $Item.Name)
        TaskPath = [string]$Item.TaskPath
        TaskName = [string]$Item.TaskName
        OriginalState = 'Enabled'
    }
    try { Add-UndoEntry $entry }
    catch { Write-Bad ('Could not save the undo record for "' + $Item.Name + '", so it was left as is. ' + $_.Exception.Message); return }
    try {
        Disable-ScheduledTask -TaskPath $Item.TaskPath -TaskName $Item.TaskName -ErrorAction Stop | Out-Null
        Add-Action 'Startup' ('Disabled scheduled task "' + $Item.Name + '" (still exists; it will not run at logon or boot)') 'Undo option in this toolkit, or Task Scheduler > Enable'
        Write-Good ('Turned off scheduled task: ' + $Item.Name)
    } catch {
        Remove-UndoEntryById $entry.Id
        Write-Bad ('Could not change scheduled task ' + $Item.Name + ': ' + $_.Exception.Message)
    }
}

# ---------------------------------------------------------------------
#  4. Startup apps (disable chosen items, reversible)
# ---------------------------------------------------------------------
function Invoke-StartupManager {
    Write-Title 'Startup apps'
    Write-Info 'Turning one off only stops it starting with Windows. Nothing is uninstalled.'
    Write-Info 'Same switch as Task Manager > Startup apps, plus logon/boot Task Scheduler items (Windows\Microsoft tasks are hidden). Undo puts it back exactly.'
    $items = @(Get-StartupItems)
    if ($items.Count -eq 0) { Write-Good 'No startup entries found.'; return }
    Write-Host ''
    for ($i = 0; $i -lt $items.Count; $i++) {
        $it = $items[$i]
        $tag = ''
        $hay = $it.Name + ' ' + $it.Command
        $why = Get-StartupProtection $it
        if ($why) { $tag = '  [PROTECTED - ' + (Get-StartupProtectionLabel $why) + ']' }
        else {
            $ask = Get-StartupAskKind $it
            if ($ask -eq 'game') { $tag = '  [ask owner - game launcher or chat]' }
            elseif ($ask -eq 'driver') { $tag = '  [ask owner - driver/sync]' }
        }
        $color = 'Gray'; if ($it.State -eq 'Enabled') { $color = 'White' }
        $shown = Get-FriendlyStartupName $it
        Write-Host ('  {0,2}. [{1,-8}] {2}  ({3}){4}' -f ($i + 1), $it.State, $shown, $it.Scope, $tag) -ForegroundColor $color
        $cmd = $it.Command; if ($cmd.Length -gt 90) { $cmd = $cmd.Substring(0, 87) + '...' }
        Write-Host ('            ' + $cmd) -ForegroundColor DarkGray
    }
    Write-Host ''
    $pick = Read-Host '  Numbers to TURN OFF (e.g. 2,5,7 or 3-6). Enter = cancel'
    $nums = @(ConvertFrom-NumberList $pick)
    if ($nums.Count -eq 0) { Write-Info 'Nothing changed.'; return }

    $chosen = @()
    foreach ($n in $nums) {
        if ($n -lt 1 -or $n -gt $items.Count) { Write-Warn ('No item ' + $n + ', skipped.'); continue }
        $it = $items[$n - 1]
        $why = Get-StartupProtection $it
        if ($why) { Write-Warn ((Get-FriendlyStartupName $it) + ' is protected (' + (Get-StartupProtectionLabel $why) + '), skipped.'); continue }
        if ($it.State -ne 'Enabled') { Write-Info ((Get-FriendlyStartupName $it) + ' is already off, skipped.'); continue }
        $chosen += $it
    }
    if ($chosen.Count -eq 0) { Write-Info 'Nothing to change.'; return }
    Write-Info 'Will turn off:'
    foreach ($c in $chosen) { Write-Info ('  - ' + (Get-FriendlyStartupName $c)) }
    if (-not (Read-YesNo 'Go ahead?')) { return }
    if (-not (Assert-SafetyNet)) { return }

    foreach ($c in $chosen) {
        if ([string]$c.Kind -eq 'ScheduledTask') {
            Disable-ScheduledStartup $c
            continue
        }
        $orig = Get-RegValue $c.ApprovedKey $c.ValueName
        $origHex = $null
        if ($null -ne $orig) { $origHex = ConvertTo-Hex ([byte[]]$orig) }
        # 12 bytes: 03 00 00 00 + FILETIME of when it was disabled (what Task Manager writes)
        $bytes = New-Object byte[] 12
        $bytes[0] = 3
        [Array]::Copy([BitConverter]::GetBytes((Get-Date).ToFileTime()), 0, $bytes, 4, 8)
        $shown = Get-FriendlyStartupName $c
        $entry = [pscustomobject]@{ Type = 'StartupApproved'; Label = ('Startup: ' + $shown); Key = $c.ApprovedKey; ValueName = $c.ValueName; OriginalHex = $origHex }
        try {
            Add-UndoEntry $entry
        } catch {
            Write-Bad ('Could not save the undo record for "' + $shown + '", so it was left as is. ' + $_.Exception.Message)
            continue
        }
        try {
            Set-RegValue $c.ApprovedKey $c.ValueName $bytes 'Binary'
            Add-Action 'Startup' ('Stopped "' + $shown + '" from starting with Windows (still installed)') 'Undo option in this toolkit, or Task Manager > Startup apps > Enable'
            Write-Good ('Turned off: ' + $shown)
        } catch {
            Remove-UndoEntryById $entry.Id
            Write-Bad ('Could not change ' + $shown + ': ' + $_.Exception.Message)
        }
    }
    Write-Info 'Takes effect at the next sign-in or restart.'
}

# ---------------------------------------------------------------------
#  5. Remove chosen preinstalled bloat apps (conservative list)
# ---------------------------------------------------------------------
function Invoke-BloatRemoval {
    Write-Title 'Remove preinstalled extra apps'
    Write-Info 'Only apps from a short, conservative list are offered. Never offered: Microsoft Store,'
    Write-Info 'Xbox / Gaming Services, Calculator, Photos, drivers, security software, game launchers.'
    $found = @(Get-InstalledBloat)
    if ($found.Count -eq 0) { Write-Good 'None of the listed extra apps are installed.'; return }
    Write-Host ''
    for ($i = 0; $i -lt $found.Count; $i++) {
        $note = ''; if ($found[$i].Ask) { $note = '  [ask customer - they may use it]' }
        Write-Host ('  {0,2}. {1}{2}' -f ($i + 1), $found[$i].Label, $note)
        Write-Host ('        ' + $found[$i].Name) -ForegroundColor DarkGray
    }
    Write-Host ''
    $pick = Read-Host '  Numbers to REMOVE (e.g. 1,3 or 1-4). Enter = cancel'
    $nums = @(ConvertFrom-NumberList $pick)
    $chosen = @()
    foreach ($n in $nums) { if ($n -ge 1 -and $n -le $found.Count) { $chosen += $found[$n - 1] } }
    if ($chosen.Count -eq 0) { Write-Info 'Nothing changed.'; return }
    Write-Info 'Will remove:'
    foreach ($c in $chosen) { Write-Info ('  - ' + $c.Label) }
    if (-not (Read-YesNo 'Go ahead?')) { return }
    if (-not (Assert-SafetyNet)) { return }

    foreach ($c in $chosen) {
        if ($c.Name -match $global:TK.AppxNeverRemove) { Write-Warn ('Refusing protected package ' + $c.Name); continue }
        $pkgs = @()
        try { $pkgs = @(Get-AppxPackage -AllUsers -Name $c.Name -ErrorAction Stop) } catch { $pkgs = @(Get-AppxPackage -Name $c.Name -ErrorAction SilentlyContinue) }
        $ok = $true
        foreach ($p in $pkgs) {
            if ($p.IsFramework -or $p.NonRemovable) { continue }
            if ([string]$p.Name -match $global:TK.AppxNeverRemove) { Write-Warn ('Refusing protected package ' + $p.Name); continue }
            $pfn = [string]$p.PackageFamilyName
            $pkgName = [string]$p.Name
            $removed = $false
            try { Remove-AppxPackage -Package $p.PackageFullName -AllUsers -ErrorAction Stop; $removed = $true }
            catch {
                try { Remove-AppxPackage -Package $p.PackageFullName -ErrorAction Stop; $removed = $true }
                catch { $ok = $false; Write-Bad ('Could not remove ' + $p.PackageFullName + ': ' + $_.Exception.Message) }
            }
            if ($removed) { Clear-AppxLeftoverFolder $pkgName $pfn }
        }
        if ($ok) {
            Write-Good ('Removed: ' + $c.Label)
            Add-Action 'Apps' ('Removed preinstalled app: ' + $c.Label) 'Reinstall it free from the Microsoft Store if wanted.'
        }
    }
}

# After a Store app is removed, clear this user's leftover package folder only.
# Never follows a junction or directory symlink; never touches AppxNeverRemove.
function Get-AppxLeftoverPath([string]$PackageName, [string]$PackageFamilyName) {
    if (-not $env:LOCALAPPDATA) { return $null }
    if ($PackageName -and $PackageName -match $global:TK.AppxNeverRemove) { return $null }
    if (-not $PackageFamilyName -or $PackageFamilyName -match '[\\/:*?"<>|]') { return $null }
    return (Join-Path $env:LOCALAPPDATA (Join-Path 'Packages' $PackageFamilyName))
}

function Clear-AppxLeftoverFolder([string]$PackageName, [string]$PackageFamilyName) {
    $dir = Get-AppxLeftoverPath $PackageName $PackageFamilyName
    if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { return }
    if (Test-IsReparsePoint $dir) { Write-Warn ('Skipping leftover folder (linked): ' + $dir); return }
    $root = Join-Path $env:LOCALAPPDATA 'Packages'
    $full = $null
    try { $full = [IO.Path]::GetFullPath($dir).TrimEnd('\') } catch { return }
    $rootFull = [IO.Path]::GetFullPath($root).TrimEnd('\')
    if ($full.Length -le $rootFull.Length -or -not $full.StartsWith($rootFull + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        Write-Warn ('Refusing leftover path outside Packages: ' + $dir)
        return
    }
    if (Test-IsProtectedPath $full) { Write-Warn ('Refusing protected leftover folder: ' + $dir); return }
    $r = Remove-FolderContents $full
    if (@(Get-ChildItem -LiteralPath $full -Force -ErrorAction SilentlyContinue).Count -eq 0) {
        try { Remove-Item -LiteralPath $full -Force -ErrorAction Stop } catch { }
    }
    if ($r.Count -gt 0) { Write-Info ('Cleared leftover app files: ' + (Format-Bytes $r.Freed)) }
}

# ---------------------------------------------------------------------
#  6. Leftover / cache targets (shared by the cleanup steps and the
#     BEFORE/AFTER reports). Each target: Label, Path, Filter, Recurse.
# ---------------------------------------------------------------------
function New-CleanTarget([string]$Label, [string]$Path, [string]$Filter = '*', [bool]$Recurse = $true) {
    return [pscustomobject]@{ Label = $Label; Path = $Path; Filter = $Filter; Recurse = $Recurse }
}

function Get-ShaderCacheTargets {
    $l = @()
    if ($env:LOCALAPPDATA) {
        $l += New-CleanTarget 'NVIDIA DirectX shader cache (DXCache)' (Join-Path $env:LOCALAPPDATA 'NVIDIA\DXCache')
        $l += New-CleanTarget 'NVIDIA OpenGL shader cache (GLCache)' (Join-Path $env:LOCALAPPDATA 'NVIDIA\GLCache')
        $l += New-CleanTarget 'Windows DirectX shader cache (D3DSCache)' (Join-Path $env:LOCALAPPDATA 'D3DSCache')
    }
    if ($env:USERPROFILE) { $l += New-CleanTarget 'NVIDIA per-driver DirectX cache' (Join-Path $env:USERPROFILE 'AppData\LocalLow\NVIDIA\PerDriverVersion\DXCache') }
    if ($env:ProgramData) { $l += New-CleanTarget 'NVIDIA NV_Cache' (Join-Path $env:ProgramData 'NVIDIA Corporation\NV_Cache') }
    $l += @(Get-AmdShaderCacheTargets)
    return $l
}

# ---------------------------------------------------------------------
#  AMD shader caches (added in 1.6.0). Only these exact folders, and only
#  when they exist. Contents are cleared; the folders themselves stay.
#  AMD's own reset guide: https://www.amd.com/en/resources/support-articles/faqs/DH3-012.html
# ---------------------------------------------------------------------
$global:TK.AmdShaderCacheNames = @('DxCache', 'DxcCache', 'Dx9Cache', 'VkCache', 'GLCache', 'OglpCache')
$global:TK.AmdShaderDocUrl = 'https://www.amd.com/en/resources/support-articles/faqs/DH3-012.html'

# Every allowed AMD cache path (exists or not). $Sep lets tests build Windows-style paths.
function Get-AmdShaderCachePaths([string]$LocalAppData = $env:LOCALAPPDATA, [string]$UserProfile = $env:USERPROFILE, [string]$Sep = [string][IO.Path]::DirectorySeparatorChar) {
    $out = @()
    $bases = @()
    if ($LocalAppData) { $bases += [pscustomobject]@{ Root = ($LocalAppData.TrimEnd('\', '/') + $Sep + 'AMD'); Where = 'Local' } }
    if ($UserProfile) { $bases += [pscustomobject]@{ Root = ($UserProfile.TrimEnd('\', '/') + $Sep + 'AppData' + $Sep + 'LocalLow' + $Sep + 'AMD'); Where = 'LocalLow' } }
    foreach ($b in $bases) {
        foreach ($n in $global:TK.AmdShaderCacheNames) {
            $out += [pscustomobject]@{ Name = $n; Path = ($b.Root + $Sep + $n); Where = $b.Where }
        }
    }
    return $out
}

# True only for one of the exact allowed paths (no wildcards, no '..', nothing deeper).
function Test-IsAmdShaderCachePath([string]$Path, [string]$LocalAppData = $env:LOCALAPPDATA, [string]$UserProfile = $env:USERPROFILE, [string]$Sep = [string][IO.Path]::DirectorySeparatorChar) {
    if (-not $Path) { return $false }
    if ($Path -match '\*|\?|\.\.|[\\/]$') { return $false }
    foreach ($p in @(Get-AmdShaderCachePaths $LocalAppData $UserProfile $Sep)) {
        if ([string]::Equals($Path, $p.Path, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

# Clean targets for the AMD caches that exist on this PC (exact paths only, never a junction).
function Get-AmdShaderCacheTargets {
    $l = @()
    foreach ($p in @(Get-AmdShaderCachePaths)) {
        if (-not (Test-IsAmdShaderCachePath $p.Path)) { continue }
        if (-not (Test-Path -LiteralPath $p.Path -PathType Container)) { continue }
        if (Test-IsReparsePoint $p.Path) { continue }
        $label = 'AMD shader cache (' + $p.Name + $(if ($p.Where -eq 'LocalLow') { ', LocalLow' } else { '' }) + ')'
        $l += New-CleanTarget $label $p.Path
    }
    return $l
}

# Preview rows (label, folder, size) for the shader-cache step. Read-only.
function Get-ShaderCachePreview {
    $rows = @()
    foreach ($t in @(Get-ShaderCacheTargets)) {
        $b = Measure-FilesBytes $t.Path $t.Filter $t.Recurse
        if ($b -le 0) { continue }
        $rows += [pscustomobject]@{ Label = $t.Label; Path = $t.Path; Bytes = $b }
    }
    return $rows
}

function Get-CrashDumpTargets {
    $l = @()
    if ($env:SystemRoot) { $l += New-CleanTarget 'Windows crash mini dumps (Minidump)' (Join-Path $env:SystemRoot 'Minidump') '*.dmp' }
    if ($env:LOCALAPPDATA) { $l += New-CleanTarget 'App crash dumps (LocalAppData\CrashDumps)' (Join-Path $env:LOCALAPPDATA 'CrashDumps') }
    return $l
}
# The single full crash dump file C:\Windows\MEMORY.DMP (handled on its own).
function Get-MemoryDumpPath { if ($env:SystemRoot) { return (Join-Path $env:SystemRoot 'MEMORY.DMP') }; return $null }

function Get-ErrorReportTargets {
    $l = @()
    if ($env:ProgramData) {
        $l += New-CleanTarget 'Windows Error Reporting archive (all users)' (Join-Path $env:ProgramData 'Microsoft\Windows\WER\ReportArchive')
        $l += New-CleanTarget 'Windows Error Reporting queue (all users)' (Join-Path $env:ProgramData 'Microsoft\Windows\WER\ReportQueue')
    }
    if ($env:LOCALAPPDATA) {
        $l += New-CleanTarget 'Windows Error Reporting archive (this user)' (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\WER\ReportArchive')
        $l += New-CleanTarget 'Windows Error Reporting queue (this user)' (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\WER\ReportQueue')
    }
    return $l
}

function Get-ThumbnailTargets {
    $l = @()
    if ($env:LOCALAPPDATA) { $l += New-CleanTarget 'Explorer thumbnail cache (thumbcache_*.db)' (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Explorer') 'thumbcache_*.db' $false }
    return $l
}

function Get-UpdateDownloadPath { return (Join-Path $env:SystemRoot 'SoftwareDistribution\Download') }

function Get-DeliveryOptimizationBytes {
    try {
        $snap = Get-DeliveryOptimizationPerfSnap -ErrorAction Stop
        if ($null -ne $snap.CacheSizeBytes) { return [double]$snap.CacheSizeBytes }
    } catch { }
    $total = [double]0
    foreach ($p in @((Join-Path $env:SystemRoot 'ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache'),
                     (Join-Path $env:SystemRoot 'SoftwareDistribution\DeliveryOptimization'))) {
        try { $total += Measure-FilesBytes $p } catch { }
    }
    return $total
}

function Measure-CleanTargets($Targets) {
    $total = [double]0
    foreach ($t in @($Targets)) { $total += Measure-FilesBytes $t.Path $t.Filter $t.Recurse }
    return $total
}

# Sizes for the BEFORE/AFTER reports (read-only).
function Get-JunkSizes {
    $mem = [double]0
    $mp = Get-MemoryDumpPath
    if ($mp -and (Test-Path -LiteralPath $mp)) { try { $mem = [double](Get-Item -LiteralPath $mp -Force -ErrorAction Stop).Length } catch { } }
    return [pscustomobject]@{
        UpdateDownloadBytes = (Measure-FilesBytes (Get-UpdateDownloadPath))
        DeliveryOptBytes    = (Get-DeliveryOptimizationBytes)
        ShaderCacheBytes    = (Measure-CleanTargets (Get-ShaderCacheTargets))
        CrashDumpBytes      = ((Measure-CleanTargets (Get-CrashDumpTargets)) + $mem)
        ErrorReportBytes    = (Measure-CleanTargets (Get-ErrorReportTargets))
        ThumbnailCacheBytes = (Measure-CleanTargets (Get-ThumbnailTargets))
    }
}

# Shows sizes, asks once, deletes (files in use skipped silently), logs and
# counts the bytes freed. Returns the bytes freed.
function Invoke-TargetCleanup([string]$Title, [string]$FreedLabel, $Targets, [string[]]$Notes, [string]$UndoText) {
    Write-Host ''
    Write-Host ('  -- ' + $Title + ' --') -ForegroundColor Cyan
    foreach ($n in @($Notes)) { Write-Info $n }
    $plan = @()
    foreach ($t in @($Targets)) {
        $b = Measure-FilesBytes $t.Path $t.Filter $t.Recurse
        if ($b -le 0) { continue }
        $plan += [pscustomobject]@{ Target = $t; Bytes = $b }
        Write-Info ('{0}: {1}' -f $t.Label, (Format-Bytes $b))
    }
    $total = [double](($plan | Measure-Object Bytes -Sum).Sum)
    if ($total -le 0) { Write-Good 'Nothing to clean here.'; return [double]0 }
    if (-not (Read-YesNo ('Delete about ' + (Format-Bytes $total) + ' of ' + $FreedLabel.ToLower() + '?'))) { Write-Info 'Left alone.'; return [double]0 }
    if (-not (Assert-SafetyNet)) { return [double]0 }
    $freed = [double]0; $count = 0; $skipped = 0
    foreach ($p in $plan) {
        $r = Remove-FolderContents $p.Target.Path $p.Target.Filter $p.Target.Recurse
        $freed += $r.Freed; $count += $r.Count; $skipped += $r.Skipped
    }
    $msg = ('{0}: deleted {1}, freed {2}.' -f $FreedLabel, (Format-Count $count 'file'), (Format-Bytes $freed))
    if ($skipped -gt 0) { $msg += (' ' + (Format-Count $skipped 'file') + ' in use ' + (Select-Plural $skipped 'was' 'were') + ' skipped.') }
    Write-Good $msg
    if ($freed -gt 0) {
        Add-FreedBytes $FreedLabel $freed
        Add-Action 'Cleanup' ('Cleared ' + $FreedLabel.ToLower() + ': ' + (Format-Count $count 'file') + ' (' + (Format-Bytes $freed) + ') from ' + ((@($plan) | ForEach-Object { $_.Target.Label }) -join ', ')) $UndoText
    }
    return $freed
}

# ---------------------------------------------------------------------
#  7. Windows Update leftovers: download cache, Delivery Optimization,
#     component store (DISM, no /ResetBase)
# ---------------------------------------------------------------------
function Test-UpdateRestartPending {
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
    )
    foreach ($k in $keys) {
        if (Test-Path -LiteralPath $k) { return $true }
    }
    return $false
}

# Stops a service and waits. Returns $true once it is stopped.
function Stop-ServiceWait([string]$Name, [int]$Seconds) {
    try { $svc = Get-Service -Name $Name -ErrorAction Stop } catch { return $false }
    if ($svc.Status -eq 'Stopped') { return $true }
    try { $svc.Stop() } catch { }
    try { $svc.WaitForStatus('Stopped', (New-TimeSpan -Seconds $Seconds)); return $true } catch { return $false }
}

# Runs DISM /StartComponentCleanup (no /ResetBase). Returns the free-space change.
function Invoke-ComponentCleanupRun {
    $sysDrive = $env:SystemDrive
    $before = [double](Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='" + $sysDrive + "'")).FreeSpace
    Write-Info 'Running DISM component cleanup. Please wait, do not close this window (5-20 minutes)...'
    $p = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\dism.exe') -ArgumentList '/Online', '/Cleanup-Image', '/StartComponentCleanup' -Wait -NoNewWindow -PassThru
    if ($p.ExitCode -eq 0) { Write-Good 'Component cleanup finished.' } else { Write-Warn ('DISM ended with code ' + $p.ExitCode + ' (often harmless, e.g. pending restart).') }
    $after = [double](Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='" + $sysDrive + "'")).FreeSpace
    return ($after - $before)
}

function Invoke-UpdateLeftoversCleanup {
    Write-Title 'Windows Update leftovers'
    Write-Info 'A) Update download cache (C:\Windows\SoftwareDistribution\Download). Windows re-downloads anything it still needs.'
    Write-Info 'B) Delivery Optimization cache (update pieces shared with other PCs).'
    Write-Info 'C) Component store cleanup (DISM /StartComponentCleanup). No /ResetBase, so installed updates can still be uninstalled.'
    $dl = Get-UpdateDownloadPath
    $dlBytes = Measure-FilesBytes $dl
    $doBytes = Get-DeliveryOptimizationBytes
    Write-Info ('   A) ' + (Format-Bytes $dlBytes) + '   B) ' + (Format-Bytes $doBytes) + '   C) size only known after it runs')

    $pending = Test-UpdateRestartPending
    $installing = (@(Get-Process -Name 'TrustedInstaller', 'TiWorker' -ErrorAction SilentlyContinue | Where-Object { $_ }).Count -gt 0)
    $doA = $false
    if ($dlBytes -le 0) { Write-Info 'A) Download cache is empty, skipping.' }
    elseif ($pending) { Write-Warn 'A) A restart is waiting to finish Windows updates. Restart first, then run this again. Skipping A for now.' }
    elseif ($installing) { Write-Warn 'A) Windows is installing something right now (TrustedInstaller is running). Skipping A - try again later.' }
    else { $doA = Read-YesNo ('Run A) clear the update download cache (' + (Format-Bytes $dlBytes) + ')?') }
    $doB = $false
    if ($doBytes -gt 0) { $doB = Read-YesNo ('Run B) clear the Delivery Optimization cache (' + (Format-Bytes $doBytes) + ')?') }
    else { Write-Info 'B) Delivery Optimization cache is empty, skipping.' }
    $doC = Read-YesNo 'Run C) component store cleanup? (slow, 5-20 minutes)'
    if (-not $doA -and -not $doB -and -not $doC) { return }
    if (-not (Assert-SafetyNet)) { return }

    if ($doA) {
        $svc = Get-Service -Name 'wuauserv' -ErrorAction SilentlyContinue
        $wasRunning = ($svc -and $svc.Status -eq 'Running')
        Write-Info 'Pausing the Windows Update service while its download cache is cleared...'
        $flag = $null
        if ($global:TK.Session) { $flag = Join-Path $global:TK.Session 'wuauserv-restart.flag' }
        $r = $null
        try {
            # Flag first, so a force-close after the stop still leaves a note to restart.
            # If the flag cannot be written, the service is left running.
            if ($flag -and $wasRunning) { [IO.File]::WriteAllText($flag, 'wuauserv') }
            if (-not (Stop-ServiceWait 'wuauserv' 60)) {
                Write-Warn 'Windows Update would not stop (it may be busy). Skipped A - nothing deleted.'
            } else {
                $r = Remove-FolderContents $dl
                $msg = ('Update download cache: deleted {0} files, freed {1}.' -f $r.Count, (Format-Bytes $r.Freed))
                if ($r.Skipped -gt 0) { $msg += (' ' + $r.Skipped + ' files in use were skipped.') }
                Write-Good $msg
                if ($r.Freed -gt 0) {
                    Add-FreedBytes 'Windows Update download cache' $r.Freed
                    Add-Action 'Cleanup' ('Cleared the Windows Update download cache (' + (Format-Bytes $r.Freed) + ')') 'Not needed: Windows downloads again anything it still needs.'
                }
            }
        } finally {
            if ($wasRunning) {
                try {
                    Start-Service -Name 'wuauserv' -ErrorAction Stop
                    Write-Good 'Windows Update service started again.'
                    if ($flag -and (Test-Path -LiteralPath $flag)) { Remove-Item -LiteralPath $flag -Force -ErrorAction SilentlyContinue }
                } catch {
                    Write-Warn ('Could not restart Windows Update right away (' + $_.Exception.Message + '). Windows starts it again on its own when needed.')
                }
            } elseif ($flag -and (Test-Path -LiteralPath $flag)) {
                Remove-Item -LiteralPath $flag -Force -ErrorAction SilentlyContinue
            }
        }
    }
    if ($doB) {
        $before = Get-DeliveryOptimizationBytes
        $err = ''
        if (Get-Command -Name 'Delete-DeliveryOptimizationCache' -ErrorAction SilentlyContinue) {
            try { Delete-DeliveryOptimizationCache -Force -ErrorAction Stop } catch { $err = $_.Exception.Message }
        } else {
            foreach ($p in @((Join-Path $env:SystemRoot 'ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache'),
                             (Join-Path $env:SystemRoot 'SoftwareDistribution\DeliveryOptimization'))) { [void](Remove-FolderContents $p) }
        }
        $freed = $before - (Get-DeliveryOptimizationBytes)
        if ($freed -gt 0) {
            Write-Good ('Delivery Optimization cache cleared: ' + (Format-Bytes $freed) + ' freed.')
            Add-FreedBytes 'Delivery Optimization cache' $freed
            Add-Action 'Cleanup' ('Cleared the Delivery Optimization cache (' + (Format-Bytes $freed) + ')') 'Not needed: Windows refills it during future updates.'
        } else { Write-Warn ('Delivery Optimization cache did not shrink. ' + $err) }
    }
    if ($doC) {
        $freed = Invoke-ComponentCleanupRun
        Write-Info ('Measured free-space change on ' + $env:SystemDrive + ' during this step: ' + (Format-Bytes $freed))
        Add-FreedBytes 'Component store (DISM, measured free-space change)' $freed
        Add-Action 'Cleanup' ('Ran Windows component store cleanup (DISM /StartComponentCleanup, no /ResetBase). Measured free-space change during this step: ' + (Format-Bytes $freed)) 'Not needed: only replaced Windows update files were removed. Installed updates can still be uninstalled.'
    }
}

# ---------------------------------------------------------------------
#  8. Shader caches (NVIDIA + AMD + DirectX)
# ---------------------------------------------------------------------
function Invoke-ShaderCacheCleanup {
    Write-Title 'Graphics shader caches'
    [void](Invoke-TargetCleanup 'NVIDIA, AMD and DirectX shader caches' 'Shader caches' (Get-ShaderCacheTargets) @(
        'Pre-built graphics shaders. Safe to delete: games and the driver rebuild them.',
        'NOTE: the FIRST launch of each game afterwards can load slower or stutter for a minute while they rebuild.',
        'Close any running games first. Files in use are skipped. Only the files inside each cache folder are deleted; the folders stay.',
        ('AMD''s own guide to resetting its shader cache: ' + $global:TK.AmdShaderDocUrl)
    ) 'Not needed: games and the graphics driver rebuild shader caches on first launch.')
}

# ---------------------------------------------------------------------
#  9. Crash dumps, error reports, thumbnail cache
# ---------------------------------------------------------------------
function Invoke-CrashReportCleanup {
    Write-Title 'Crash dumps, error reports and thumbnail cache'

    # Crash dumps (folders + the single MEMORY.DMP file)
    [void](Invoke-TargetCleanup 'Crash dumps' 'Crash dumps' (Get-CrashDumpTargets) @(
        'Memory dumps written when Windows or an app crashed. Only useful to a technician diagnosing that crash.'
    ) 'Cannot be undone: old crash dumps are only diagnostic files.')
    $mp = Get-MemoryDumpPath
    if ($mp -and (Test-Path -LiteralPath $mp)) {
        $len = [double](Get-Item -LiteralPath $mp -Force).Length
        if (Read-YesNo ('Also delete the full crash dump ' + $mp + ' (' + (Format-Bytes $len) + ')?')) {
            if (Assert-SafetyNet) {
                try {
                    Remove-Item -LiteralPath $mp -Force -ErrorAction Stop
                    Write-Good ('Deleted MEMORY.DMP (' + (Format-Bytes $len) + ').')
                    Add-FreedBytes 'Crash dumps' $len
                    Add-Action 'Cleanup' ('Deleted the full crash dump MEMORY.DMP (' + (Format-Bytes $len) + ')') 'Cannot be undone: only a diagnostic file.'
                } catch { Write-Info 'MEMORY.DMP is in use, skipped.' }
            }
        }
    }

    [void](Invoke-TargetCleanup 'Windows Error Reporting files' 'Error reports' (Get-ErrorReportTargets) @(
        'Copies of crash/error reports Windows already sent (or queued) to Microsoft.'
    ) 'Not needed: Windows makes new reports if something crashes again.')

    [void](Invoke-TargetCleanup 'Thumbnail cache' 'Thumbnail cache' (Get-ThumbnailTargets) @(
        'Small preview pictures Explorer saves for folders. Windows rebuilds them as folders are opened.',
        'Best effort: Explorer keeps most of these open, so a lot may be skipped until after a restart.'
    ) 'Not needed: Explorer rebuilds thumbnails automatically.')
}


# ---------------------------------------------------------------------
#  Optional tweaks (off by default in the window and the text menu)
# ---------------------------------------------------------------------
# Chrome: BackgroundModeEnabled is the official enterprise policy
# "Continue running background apps when Google Chrome is closed".
# Registry (HKLM or HKCU): SOFTWARE\Policies\Google\Chrome\BackgroundModeEnabled
# (REG_DWORD, 0 = disabled). Docs:
# https://chromeenterprise.google/policies/background-mode-enabled/
# Edge: BackgroundModeEnabled ("Continue running background apps after
# Microsoft Edge closes") and StartupBoostEnabled ("Enable startup boost").
# Registry: SOFTWARE\Policies\Microsoft\Edge (REG_DWORD, 0 = disabled). Docs:
# https://learn.microsoft.com/en-us/deployedge/microsoft-edge-policies/backgroundmodeenabled
# https://learn.microsoft.com/en-us/deployedge/microsoft-edge-policies/startupboostenabled
# Never uninstalls Chrome or Edge, and never touches Edge WebView2.
function Get-BrowserBackgroundPolicyDefs {
    return @(
        @{ Browser = 'Chrome'; PsPath = 'HKLM:\SOFTWARE\Policies\Google\Chrome';    Name = 'BackgroundModeEnabled'; Label = 'Chrome background mode (all users)' },
        @{ Browser = 'Chrome'; PsPath = 'HKCU:\SOFTWARE\Policies\Google\Chrome';    Name = 'BackgroundModeEnabled'; Label = 'Chrome background mode (this user)' },
        @{ Browser = 'Edge';   PsPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';   Name = 'BackgroundModeEnabled'; Label = 'Edge background mode (all users)' },
        @{ Browser = 'Edge';   PsPath = 'HKCU:\SOFTWARE\Policies\Microsoft\Edge';   Name = 'BackgroundModeEnabled'; Label = 'Edge background mode (this user)' },
        @{ Browser = 'Edge';   PsPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';   Name = 'StartupBoostEnabled';   Label = 'Edge startup boost (all users)' },
        @{ Browser = 'Edge';   PsPath = 'HKCU:\SOFTWARE\Policies\Microsoft\Edge';   Name = 'StartupBoostEnabled';   Label = 'Edge startup boost (this user)' }
    )
}

function Test-BrowserPresent([string]$Browser) {
    $paths = @()
    if ($Browser -eq 'Chrome') {
        if ($env:LOCALAPPDATA) {
            $paths += (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe')
            $paths += (Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data')
        }
        if ($env:ProgramFiles) { $paths += (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe') }
        if (${env:ProgramFiles(x86)}) { $paths += (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe') }
    } elseif ($Browser -eq 'Edge') {
        if ($env:ProgramFiles) { $paths += (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe') }
        if (${env:ProgramFiles(x86)}) { $paths += (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe') }
        if ($env:LOCALAPPDATA) { $paths += (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data') }
    }
    foreach ($p in $paths) { if ($p -and (Test-Path -LiteralPath $p)) { return $true } }
    return $false
}

# True for Chrome/Edge auto-start (background launch / Run key / task). Never WebView2 or the updater.
function Test-IsBrowserAutoStart($Item) {
    if (-not $Item) { return $false }
    $n = [string]$Item.Name
    $c = [string]$Item.Command
    $hay = $n + ' ' + $c
    if ($hay -match 'msedgewebview2|WebView2|EdgeWebView') { return $false }
    if ($hay -match 'GoogleUpdate|MicrosoftEdgeUpdate|edgeupdate') { return $false }
    if ($n -match '^(GoogleChromeAutoLaunch|MicrosoftEdgeAutoLaunch)') { return $true }
    $isExe = [bool]($c -match '(^|[\\/\s''"])(chrome|msedge)\.exe(\s|"|''|$)')
    if (-not $isExe) { return $false }
    if ($c -match '--no-startup-window|--startup-boost|--win-session-start') { return $true }
    # A Run/startup/task entry whose program is chrome.exe or msedge.exe is browser auto-start.
    return $true
}

function Get-BrowserAutoStartItems([string]$Browser = '') {
    $items = @()
    try { $items = @(Get-StartupItems) } catch { $items = @() }
    $out = @()
    foreach ($it in $items) {
        if (-not (Test-IsBrowserAutoStart $it)) { continue }
        if ($Browser -eq 'Chrome' -and (([string]$it.Name + ' ' + [string]$it.Command) -notmatch 'chrome')) { continue }
        if ($Browser -eq 'Edge' -and (([string]$it.Name + ' ' + [string]$it.Command) -notmatch 'msedge|MicrosoftEdge')) { continue }
        $out += $it
    }
    return $out
}

function Invoke-BrowserBackgroundCleanup {
    param([switch]$SkipPrompt)
    Write-Title 'Optional: stop Chrome and Edge starting in the background'
    Write-Info 'Turns off Chrome and Edge background running and startup boost (official browser policies).'
    Write-Info 'Also turns off Chrome/Edge auto-start entries (the browser stays installed). Edge WebView2 is not touched.'
    Write-Info 'This is optional. Undo can put the original settings back.'
    $chrome = Test-BrowserPresent 'Chrome'
    $edge = Test-BrowserPresent 'Edge'
    $auto = @(Get-BrowserAutoStartItems)
    if (-not $chrome) { foreach ($a in $auto) { if (([string]$a.Name + ' ' + [string]$a.Command) -match 'chrome') { $chrome = $true } } }
    if (-not $edge) { foreach ($a in $auto) { if (([string]$a.Name + ' ' + [string]$a.Command) -match 'msedge|MicrosoftEdge') { $edge = $true } } }
    if (-not $chrome -and -not $edge) { Write-Info 'Chrome and Edge are not installed on this PC. Nothing to change.'; return }
    if ($chrome) { Write-Info 'Chrome: will turn off background running and any auto-start entries.' }
    if ($edge) { Write-Info 'Edge: will turn off background running, startup boost, and any auto-start entries.' }
    if ($auto.Count -gt 0) {
        Write-Info 'Auto-start entries that will be turned off:'
        foreach ($a in $auto) { Write-Info ('  - ' + (Get-FriendlyStartupName $a) + '  (' + $a.Scope + ')') }
    }
    if (-not $SkipPrompt) {
        if (-not (Read-YesNo 'Apply this optional tweak?' $false)) { return }
    }
    if (-not (Assert-SafetyNet)) { return }

    $admin = $false
    try { $admin = Test-IsAdmin } catch { }
    $applied = 0
    foreach ($d in @(Get-BrowserBackgroundPolicyDefs)) {
        if ($d.Browser -eq 'Chrome' -and -not $chrome) { continue }
        if ($d.Browser -eq 'Edge' -and -not $edge) { continue }
        if ($d.PsPath -like 'HKLM:*' -and -not $admin) { Write-Warn ('Need administrator rights for "' + $d.Label + '", skipped.'); continue }
        $cur = Get-RegValue $d.PsPath $d.Name
        if ($null -ne $cur -and [int]$cur -eq 0) { Write-Info ($d.Label + ' is already off.'); continue }
        try {
            $null = Set-RegDwordWithUndo $d.PsPath $d.Name 0 $d.Label
            Add-Action 'Optional tweak' ('Turned off ' + $d.Label) 'Undo option in this toolkit'
            Write-Good ('Turned off: ' + $d.Label)
            $applied++
        } catch {
            Write-Warn ('Could not set ' + $d.Label + ': ' + $_.Exception.Message)
        }
    }
    foreach ($it in $auto) {
        if ([string]$it.Kind -eq 'ScheduledTask') { Disable-ScheduledStartup $it; $applied++; continue }
        if ([string]$it.State -ne 'Enabled') { Write-Info ((Get-FriendlyStartupName $it) + ' is already off, skipped.'); continue }
        $shown = Get-FriendlyStartupName $it
        $orig = Get-RegValue $it.ApprovedKey $it.ValueName
        $origHex = $null
        if ($null -ne $orig) { $origHex = ConvertTo-Hex ([byte[]]$orig) }
        $bytes = New-Object byte[] 12
        $bytes[0] = 3
        [Array]::Copy([BitConverter]::GetBytes((Get-Date).ToFileTime()), 0, $bytes, 4, 8)
        $entry = [pscustomobject]@{ Type = 'StartupApproved'; Label = ('Startup: ' + $shown); Key = $it.ApprovedKey; ValueName = $it.ValueName; OriginalHex = $origHex }
        try { Add-UndoEntry $entry }
        catch { Write-Bad ('Could not save the undo record for "' + $shown + '", so it was left as is. ' + $_.Exception.Message); continue }
        try {
            Set-RegValue $it.ApprovedKey $it.ValueName $bytes 'Binary'
            Add-Action 'Optional tweak' ('Stopped "' + $shown + '" from starting with Windows (still installed)') 'Undo option in this toolkit, or Task Manager > Startup apps > Enable'
            Write-Good ('Turned off: ' + $shown)
            $applied++
        } catch {
            Remove-UndoEntryById $entry.Id
            Write-Bad ('Could not change ' + $shown + ': ' + $_.Exception.Message)
        }
    }
    if ($applied -gt 0) { Write-Info 'A restart (or signing out) finishes this. The browsers themselves were not uninstalled.' }
    else { Write-Info 'Nothing needed changing.' }
}

# Network adapter power-saving: built-in NetAdapter cmdlets only
# (Get-NetAdapter -Physical, Get/Set-NetAdapterPowerManagement).
# Docs: https://learn.microsoft.com/en-us/powershell/module/netadapter/disable-netadapterpowermanagement
# Only physical Ethernet/Wi-Fi adapters. Virtual, Bluetooth and WAN miniports are skipped.
# Records the original AllowComputerToTurnOffDevice / SelectiveSuspend values for Undo.
function Test-IsPhysicalLanAdapter($Adapter) {
    if (-not $Adapter) { return $false }
    $hay = ([string]$Adapter.Name + ' ' + [string]$Adapter.InterfaceDescription + ' ' + [string]$Adapter.MediaType + ' ' + [string]$Adapter.PhysicalMediaType)
    if ($hay -match 'Bluetooth|WAN Miniport|Loopback|Virtual|Hyper-V|vEthernet|VPN|Teredo|isatap|6to4') { return $false }
    return $true
}

function Get-PhysicalLanAdapters {
    if (-not (Get-Command -Name Get-NetAdapter -ErrorAction SilentlyContinue)) { return @() }
    $list = @()
    try {
        $cmd = Get-Command Get-NetAdapter -ErrorAction SilentlyContinue
        if ($cmd -and $cmd.Parameters.ContainsKey('Physical')) { $list = @(Get-NetAdapter -Physical -ErrorAction Stop) }
        else { $list = @(Get-NetAdapter -ErrorAction Stop | Where-Object { $_.Virtual -eq $false }) }
    } catch { return @() }
    $out = @()
    foreach ($a in $list) { if (Test-IsPhysicalLanAdapter $a) { $out += $a } }
    return $out
}

function Get-NicPowerSnapshot([string]$Name) {
    if (-not (Get-Command -Name Get-NetAdapterPowerManagement -ErrorAction SilentlyContinue)) { return $null }
    try { return (Get-NetAdapterPowerManagement -Name $Name -ErrorAction Stop) } catch { return $null }
}

function Test-NicPowerSavingOn($Snap) {
    if (-not $Snap) { return $false }
    foreach ($k in @('AllowComputerToTurnOffDevice', 'SelectiveSuspend')) {
        try {
            $v = [string]$Snap.$k
            if ($v -eq 'Enabled') { return $true }
        } catch { }
    }
    return $false
}

function Set-NicPowerSnapshot([string]$Name, $AllowComputerToTurnOffDevice, $SelectiveSuspend) {
    $pm = Get-NetAdapterPowerManagement -Name $Name -ErrorAction Stop
    if ($null -ne $AllowComputerToTurnOffDevice -and [string]$AllowComputerToTurnOffDevice -ne '' -and [string]$AllowComputerToTurnOffDevice -ne 'Unsupported') {
        try { $pm.AllowComputerToTurnOffDevice = $AllowComputerToTurnOffDevice } catch { }
    }
    if ($null -ne $SelectiveSuspend -and [string]$SelectiveSuspend -ne '' -and [string]$SelectiveSuspend -ne 'Unsupported') {
        try { $pm.SelectiveSuspend = $SelectiveSuspend } catch { }
    }
    $cmd = Get-Command Set-NetAdapterPowerManagement -ErrorAction Stop
    if ($cmd.Parameters.ContainsKey('NoRestart')) { $pm | Set-NetAdapterPowerManagement -NoRestart -ErrorAction Stop }
    else { $pm | Set-NetAdapterPowerManagement -ErrorAction Stop }
}

function Invoke-NetworkAdapterPowerSavingOff {
    param([switch]$SkipPrompt)
    Write-Title 'Optional: keep network adapters from sleeping'
    Write-Info 'Turns off power-saving on physical Ethernet and Wi-Fi adapters, so Windows is less likely to drop the connection to save power.'
    Write-Info 'This is optional. Virtual adapters are not changed. Undo can put the original settings back. A restart may be needed.'
    if (-not (Get-Command -Name Get-NetAdapter -ErrorAction SilentlyContinue) -or -not (Get-Command -Name Get-NetAdapterPowerManagement -ErrorAction SilentlyContinue) -or -not (Get-Command -Name Set-NetAdapterPowerManagement -ErrorAction SilentlyContinue)) {
        Write-Warn 'This Windows edition cannot change network adapter power settings from this toolkit.'
        return
    }
    $adapters = @(Get-PhysicalLanAdapters)
    if ($adapters.Count -eq 0) { Write-Info 'No physical Ethernet or Wi-Fi adapters found.'; return }
    $todo = @()
    foreach ($a in $adapters) {
        $snap = Get-NicPowerSnapshot $a.Name
        if (Test-NicPowerSavingOn $snap) { $todo += [pscustomobject]@{ Adapter = $a; Snap = $snap } }
        else { Write-Info ('Already off (or not supported): ' + $a.Name) }
    }
    if ($todo.Count -eq 0) { Write-Good 'Power-saving is already off on the physical network adapters.'; return }
    Write-Info 'Will turn off power-saving on:'
    foreach ($t in $todo) { Write-Info ('  - ' + $t.Adapter.Name) }
    if (-not $SkipPrompt) {
        if (-not (Read-YesNo 'Apply this optional tweak?' $false)) { return }
    }
    if (-not (Assert-SafetyNet)) { return }

    foreach ($t in $todo) {
        $a = $t.Adapter
        $snap = $t.Snap
        $allow = $null; $ss = $null
        try { $allow = [string]$snap.AllowComputerToTurnOffDevice } catch { }
        try { $ss = [string]$snap.SelectiveSuspend } catch { }
        $guid = ''
        try { $guid = [string]$a.InterfaceGuid } catch { }
        $entry = [pscustomobject]@{
            Type                         = 'NetAdapterPower'
            Label                        = ('Network adapter power-saving: ' + $a.Name)
            AdapterName                  = [string]$a.Name
            InterfaceGuid                = $guid
            OriginalAllowTurnOff         = $allow
            OriginalSelectiveSuspend     = $ss
        }
        try { Add-UndoEntry $entry }
        catch { Write-Bad ('Could not save the undo record for "' + $a.Name + '", so it was left as is. ' + $_.Exception.Message); continue }
        try {
            Set-NicPowerSnapshot $a.Name 'Disabled' 'Disabled'
            Add-Action 'Optional tweak' ('Turned off power-saving on network adapter "' + $a.Name + '"') 'Undo option in this toolkit, or Device Manager > network adapter > Power Management'
            Write-Good ('Turned off power-saving: ' + $a.Name)
        } catch {
            Remove-UndoEntryById $entry.Id
            Write-Bad ('Could not change ' + $a.Name + ': ' + $_.Exception.Message)
        }
    }
    Write-Info 'If a connection dropped, it should return on its own. A restart finishes this for every adapter.'
}
