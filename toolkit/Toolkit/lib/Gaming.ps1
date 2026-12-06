# =====================================================================
#  Gaming.ps1 - gaming tune-up using only normal Windows settings.
#  Does: power plan (reversible), Game Mode on, hardware GPU scheduling
#  (only if supported), GPU driver age check, Game Bar recording status.
#  Does NOT: registry "FPS hacks", disable Defender / Windows Update /
#  UAC / firewall / services, or download anything.
# =====================================================================

$global:TK.PlanHighPerf = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
$global:TK.PlanUltimate = 'e9a42b02-d5df-448d-aa00-03f14749eb61'
$global:TK.PlanBalanced = '381b4222-f694-41f0-9685-ff5bb260df2e'

function Get-PowerPlans {
    $plans = @()
    foreach ($line in @(powercfg /list 2>$null)) {
        if ($line -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\s*\(([^)]+)\)\s*(\*)?') {
            $plans += [pscustomobject]@{ Guid = $matches[1].ToLower(); Name = $matches[2].Trim(); Active = ($matches[3] -eq '*') }
        }
    }
    return $plans
}

# Returns the GUID of a plan based on $BaseGuid, creating a copy if Windows hides it.
function Get-OrCreatePlan([string]$BaseGuid, [string]$NameLike, [ref]$Created) {
    $plans = @(Get-PowerPlans)
    $hit = $plans | Where-Object { $_.Guid -eq $BaseGuid } | Select-Object -First 1
    if (-not $hit) { $hit = $plans | Where-Object { $_.Name -like $NameLike } | Select-Object -First 1 }
    if ($hit) { return $hit.Guid }
    $out = (powercfg /duplicatescheme $BaseGuid) 2>&1 | Out-String
    if ($out -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') {
        $Created.Value = $matches[1].ToLower()
        return $Created.Value
    }
    return $null
}

function Set-GamingPowerPlan {
    $cur = Get-ActivePowerPlan
    Write-Info ('Current power plan: ' + $cur.Name)
    $isLaptop = $false
    try { $isLaptop = (@(Get-CimInstance Win32_Battery -ErrorAction Stop | Where-Object { $_ }).Count -gt 0) } catch { }
    $onBattery = $false
    try {
        if (Get-Command Read-BatteryStatus -ErrorAction SilentlyContinue) {
            $bst = Read-BatteryStatus
            if ($bst -and $bst.Status -eq 'OK' -and $null -ne $bst.PowerOnline) { $onBattery = (-not [bool]$bst.PowerOnline) }
        }
    } catch { }
    if ($onBattery) {
        Write-Warn 'High performance is not recommended while this PC is on battery. Plug in first, or leave the plan as it is.'
        Write-Info '  Enter = leave it as is'
        [void](Read-Host '  Choose')
        Write-Info 'Power plan left as is.'
        return
    }
    if ($isLaptop) { Write-Warn 'This is a laptop: High performance drains the battery faster and runs warmer. Fine when plugged in for gaming.' }
    Write-Info '  1 = High performance' + $(if ($isLaptop) { ' (only when plugged in)' } else { '' })
    Write-Info '  2 = Ultimate Performance (desktops only, uses a bit more power at idle)'
    Write-Info '  Enter = leave it as is'
    $c = Read-Host '  Choose'
    if ($c -eq '1') { Switch-GamingPowerPlan $global:TK.PlanHighPerf '*High performance*' }
    elseif ($c -eq '2') { Switch-GamingPowerPlan $global:TK.PlanUltimate '*Ultimate*' }
    else { Write-Info 'Power plan left as is.' }
}

# Switches to the plan based on $base (creating a copy if Windows hides it) and records undo.
function Test-IsOnBatteryNow {
    try {
        if (Get-Command Read-BatteryStatus -ErrorAction SilentlyContinue) {
            $bst = Read-BatteryStatus
            if ($bst -and $bst.Status -eq 'OK' -and $null -ne $bst.PowerOnline) { return (-not [bool]$bst.PowerOnline) }
        }
    } catch { }
    return $false
}

function Switch-GamingPowerPlan([string]$base, [string]$like) {
    $cur = Get-ActivePowerPlan
    if ($base -eq $global:TK.PlanHighPerf -or $like -like '*High performance*') {
        if (Test-IsOnBatteryNow) {
            Write-Warn 'High performance was not applied because this PC is on battery.'
            return
        }
    }
    if (-not (Assert-SafetyNet)) { return }

    $created = $null
    $target = Get-OrCreatePlan $base $like ([ref]$created)
    if (-not $target) { Write-Bad 'Windows would not provide that plan on this PC (common on some laptops). Left as is.'; return }
    if ($target -eq $cur.Guid) { Write-Good 'That plan is already active.'; return }

    $newName = $target
    foreach ($pl in @(Get-PowerPlans)) {
        if ($pl.Guid -eq $target) { $newName = $pl.Name; break }
    }
    $entry = [pscustomobject]@{ Type = 'PowerPlan'; Label = ('Power plan ' + $cur.Name + ' -> ' + $newName); OriginalGuid = $cur.Guid; OriginalName = $cur.Name; NewGuid = $target; CreatedGuid = $created }
    try {
        Add-UndoEntry $entry
    } catch {
        if ($created) { powercfg /delete $created 2>$null | Out-Null }
        Write-Bad ('Could not save the undo record, so the power plan was left as is. ' + $_.Exception.Message)
        return
    }

    powercfg /setactive $target 2>$null | Out-Null
    $now = Get-ActivePowerPlan
    if ($now.Guid -ne $target) {
        Write-Bad 'Windows refused to switch the plan (some Modern Standby laptops only allow Balanced). Left as is.'
        if ($created) { powercfg /delete $created 2>$null | Out-Null }
        Remove-UndoEntryById $entry.Id
        return
    }
    Add-Action 'Gaming' ('Power plan changed from ' + $cur.Name + ' to ' + $now.Name) ('Undo option in this toolkit, or Control Panel > Power Options > ' + $cur.Name)
    Write-Good ('Power plan is now: ' + $now.Name)
}

function Enable-GameModeSetting {
    $k = 'HKCU:\Software\Microsoft\GameBar'
    $v = Get-RegValue $k 'AutoGameModeEnabled'
    if ($null -ne $v -and [int]$v -eq 1) { Write-Good 'Game Mode is already on.'; return }
    if ($null -eq $v) { Write-Info 'Game Mode is not set (Windows default is on). Setting it on explicitly.' }
    else { Write-Info 'Game Mode is OFF.' }
    if (-not (Read-YesNo 'Turn Game Mode on?' $true)) { return }
    if (-not (Assert-SafetyNet)) { return }
    $orig = Set-RegDwordWithUndo $k 'AutoGameModeEnabled' 1 'Game Mode'
    Add-Action 'Gaming' ('Turned on Game Mode (was: ' + $orig + ')') 'Undo option in this toolkit, or Settings > Gaming > Game Mode'
    Write-Good 'Game Mode is on.'
}

# Hardware-accelerated GPU scheduling needs Windows 10 2004+ (build 19041) and a
# WDDM 2.7+ driver. The first part of a Windows display driver version encodes
# the WDDM level: 27 = 2.7, 30 = 3.0, 31 = 3.1, 32 = 3.2 ...
function Test-HagsSupport {
    $build = 0
    try { $build = [int](Get-RegValue 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'CurrentBuildNumber') } catch { }
    if ($build -lt 19041) { return [pscustomobject]@{ Supported = $false; Reason = ('Windows build ' + $build + ' is too old (needs 19041 / version 2004+).') } }
    $gpus = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch 'Microsoft Basic|Remote|Virtual|Parsec|Meta|Mirror' })
    foreach ($g in $gpus) {
        $first = 0
        try { $first = [int](([string]$g.DriverVersion).Split('.')[0]) } catch { }
        if ($first -ge 27) { return [pscustomobject]@{ Supported = $true; Reason = ($g.Name + ' driver ' + $g.DriverVersion + ' reports WDDM 2.7 or newer.') } }
    }
    return [pscustomobject]@{ Supported = $false; Reason = 'No graphics driver with WDDM 2.7+ found (old card or old driver).' }
}

function Enable-HagsSetting {
    $k = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
    $t = Test-HagsSupport
    Write-Info ('GPU scheduling check: ' + $t.Reason)
    if (-not $t.Supported) { Write-Info 'Skipping hardware-accelerated GPU scheduling.'; return }
    $v = Get-RegValue $k 'HwSchMode'
    if ($null -ne $v -and [int]$v -eq 2) { Write-Good 'Hardware-accelerated GPU scheduling is already on.'; return }
    Write-Info 'Turning it on can smooth frame times a little on newer cards. Very old GPUs ignore it.'
    Write-Info 'If a game stutters or crashes afterwards, use Undo (or turn it off in Settings) and restart.'
    if (-not (Read-YesNo 'Turn on hardware-accelerated GPU scheduling? (needs a restart)')) { return }
    if (-not (Assert-SafetyNet)) { return }
    $orig = Set-RegDwordWithUndo $k 'HwSchMode' 2 'Hardware-accelerated GPU scheduling'
    Add-Action 'Gaming' ('Turned on hardware-accelerated GPU scheduling (was: ' + $orig + '). Needs a restart.') 'Undo option in this toolkit, or Settings > System > Display > Graphics > Change default graphics settings'
    Write-Good 'Done. RESTART the PC for this to take effect.'
    Write-Info 'After restart, confirm it shows On in Settings > System > Display > Graphics.'
}

function Show-GpuDriverAdvice {
    Write-Info 'Graphics driver check (nothing is downloaded):'
    foreach ($g in @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue)) {
        if ($g.Name -match 'Microsoft Basic Display') { Write-Warn 'Microsoft Basic Display Adapter = NO real driver installed. Install one from the maker.'; continue }
        $date = ''; $age = $null
        if ($g.DriverDate) { $date = ([datetime]$g.DriverDate).ToString('yyyy-MM-dd'); $age = [int]((Get-Date) - [datetime]$g.DriverDate).TotalDays }
        $ver = [string]$g.DriverVersion
        $friendly = ''
        if ($g.Name -match 'NVIDIA|GeForce') {
            $digits = ($ver -replace '\.', '')
            if ($digits.Length -ge 5) { $last = $digits.Substring($digits.Length - 5); $friendly = ' (NVIDIA ' + $last.Substring(0, 3) + '.' + $last.Substring(3) + ')' }
        }
        Write-Info ('  ' + $g.Name + ' - driver ' + $ver + $friendly + ', dated ' + $date)
        if ($null -ne $age -and $age -gt 180) { Write-Warn ('  Driver is about ' + [int]($age / 30) + ' months old. Recommend updating from: ' + (Get-GpuVendorUrl $g.Name)) }
        else { Write-Info ('  Driver looks reasonably recent. Updates: ' + (Get-GpuVendorUrl $g.Name)) }
    }
    Write-Info '  Tip: download drivers ONLY from the official page above (or the NVIDIA App / AMD Adrenalin / Intel Arc software).'
}

function Show-GameBarStatus {
    $s = Get-GamingStatus
    Write-Info ('Game Bar captures: ' + $s.GameBarCaptures)
    Write-Info ('Background recording ("record what happened"): ' + $s.BackgroundRecording)
    if ($s.BackgroundRecording -like 'ON*') {
        Write-Warn 'Background recording is on. If the customer does not clip games, turning it off can save some FPS:'
        Write-Info '  Settings > Gaming > Captures > "Record what happened" = Off   (left for the customer to decide)'
    }
}

function Invoke-GamingTuneup {
    Write-Title 'Gaming tune-up'
    Write-Info 'Only normal Windows settings. No "FPS hack" tweaks, security stays on.'
    Write-Host ''
    Write-Host '  -- Step 1 of 5: Power plan --' -ForegroundColor Cyan
    Set-GamingPowerPlan
    Write-Host ''
    Write-Host '  -- Step 2 of 5: Game Mode --' -ForegroundColor Cyan
    Enable-GameModeSetting
    Write-Host ''
    Write-Host '  -- Step 3 of 5: Hardware-accelerated GPU scheduling --' -ForegroundColor Cyan
    Enable-HagsSetting
    Write-Host ''
    Write-Host '  -- Step 4 of 5: Graphics driver --' -ForegroundColor Cyan
    Show-GpuDriverAdvice
    Write-Host ''
    Write-Host '  -- Step 5 of 5: Xbox Game Bar recording --' -ForegroundColor Cyan
    Show-GameBarStatus
}
