#  Devices.ps1 - 2.5.0 batch 1, plus 2.6.0 camera (report-only). Built-in Windows tools only.
#  Printer status + official troubleshooter + optional spooler restart
#  (never Remove-Printer). Print-queue clear is a separate second-confirm
#  action and cannot be undone. Audio and Bluetooth status + official
#  troubleshooters. Official Network and Internet troubleshooter buttons
#  (Get Help / Settings). No MSDT. Language-neutral reads; "not read"
#  instead of guessing. Optional changes stay off unless confirmed.
#  This toolkit never changes the default audio device, never uninstalls
#  devices, never restarts Windows Audio or RPC, never unpairs Bluetooth
#  devices, and never disables a Bluetooth adapter.

$global:TK.OfficialTroubleshootSettingsUri = 'ms-settings:troubleshoot'
$global:TK.OfficialGetHelpUri = 'ms-contact-support:'
$global:TK.PrinterSettingsUri = 'ms-settings:printers'
$global:TK.SoundSettingsUri = 'ms-settings:sound'
$global:TK.BluetoothSettingsUri = 'ms-settings:bluetooth'
$global:TK.CameraSettingsUri = 'ms-settings:camera'
$global:TK.CameraPrivacyUri = 'ms-settings:privacy-webcam'


# ---------------------------------------------------------------------
#  Official troubleshooters (Get Help / Settings only; never MSDT)
# ---------------------------------------------------------------------
function Get-OfficialTroubleshooterKindInfo([string]$Kind) {
    switch ($Kind) {
        'Printer'   { return [pscustomobject]@{ Kind = 'Printer'; SettingsLabel = 'Printer'; HelpSearch = 'printer troubleshooter'; RunName = 'Printer' } }
        'Audio'     { return [pscustomobject]@{ Kind = 'Audio'; SettingsLabel = 'Audio'; HelpSearch = 'audio troubleshooter'; RunName = 'Audio' } }
        'Bluetooth' { return [pscustomobject]@{ Kind = 'Bluetooth'; SettingsLabel = 'Bluetooth'; HelpSearch = 'Bluetooth troubleshooter'; RunName = 'Bluetooth' } }
        'Network'        { return [pscustomobject]@{ Kind = 'Network'; SettingsLabel = 'Network and Internet'; HelpSearch = 'Network and Internet troubleshooter'; RunName = 'Network and Internet' } }
        'Camera'         { return [pscustomobject]@{ Kind = 'Camera'; SettingsLabel = 'Camera'; HelpSearch = 'camera troubleshooter'; RunName = 'Camera' } }
        'WindowsUpdate'  { return [pscustomobject]@{ Kind = 'WindowsUpdate'; SettingsLabel = 'Windows Update'; HelpSearch = 'windows update troubleshooter'; RunName = 'Windows Update' } }
        default     { return $null }
    }
}

function Get-OfficialTroubleshooterSub([string]$Kind) {
    $i = Get-OfficialTroubleshooterKindInfo $Kind
    if (-not $i) { return '' }
    return ('In Settings, open Other troubleshooters and run ' + $i.RunName + '. Or open Get Help and search for "' + $i.HelpSearch + '". This uses Windows'' official troubleshooters, not the older MSDT tool Microsoft is retiring. This does not reset the network.')
}

function Get-OfficialTroubleshooterButtons([string]$Kind) {
    $i = Get-OfficialTroubleshooterKindInfo $Kind
    if (-not $i) { return @() }
    $settingsText = $(if ($Kind -eq 'Network') { 'Open Network troubleshooter settings' } elseif ($Kind -eq 'WindowsUpdate') { 'Open Windows Update troubleshooter settings' } else { 'Open ' + $i.SettingsLabel + ' troubleshooter settings' })
    return @(
        @{ Text = $settingsText; Action = ('open:' + $global:TK.OfficialTroubleshootSettingsUri); Kind = 'outline' },
        @{ Text = 'Open Get Help'; Action = ('open:' + $global:TK.OfficialGetHelpUri); Kind = 'outline' }
    )
}

function Open-OfficialTroubleshooter([string]$Target) {
    # $Target is 'settings' or 'help'. Only the documented Settings and Get Help URIs.
    $uri = $global:TK.OfficialTroubleshootSettingsUri
    if ($Target -eq 'help') { $uri = $global:TK.OfficialGetHelpUri }
    try { Start-Process $uri | Out-Null; return $true } catch { return $false }
}


# ---------------------------------------------------------------------
#  Printer
# ---------------------------------------------------------------------
# PrintManagement PrinterStatus numeric values (language-neutral).
$global:TK.PrinterStatusMap = @{
    0 = 'Normal'; 1 = 'Paused'; 2 = 'Error'; 3 = 'Pending deletion'
    4 = 'Paper jam'; 5 = 'Paper out'; 6 = 'Manual feed'; 7 = 'Paper problem'
    8 = 'Offline'; 9 = 'I/O active'; 10 = 'Busy'; 11 = 'Printing'
    12 = 'Output bin full'; 13 = 'Not available'; 14 = 'Waiting'
    15 = 'Processing'; 16 = 'Initializing'; 17 = 'Warming up'
    18 = 'Toner low'; 19 = 'No toner'; 20 = 'Page punt'
    21 = 'User intervention required'; 22 = 'Out of memory'; 23 = 'Door open'
    24 = 'Server unknown'; 25 = 'Power save'
}

function Get-PrinterStatusCode($Value) {
    if ($null -eq $Value -or [string]$Value -eq '') { return $null }
    try { return [int]$Value } catch { }
    try {
        $n = $Value.value__
        if ($null -ne $n) { return [int]$n }
    } catch { }
    return $null
}

function Get-PrinterStatusLabel($Code) {
    if ($null -eq $Code) { return 'not read' }
    $k = [int]$Code
    if ($global:TK.PrinterStatusMap.ContainsKey($k)) { return [string]$global:TK.PrinterStatusMap[$k] }
    return ('status code ' + [string]$k)
}

function Test-PrinterStatusProblem($Code) {
    if ($null -eq $Code) { return $false }
    # Attention-worthy: Error, paper issues, offline, not available, user intervention, no toner, door open, out of memory, server unknown. Toner low is Look, handled separately.
    return (@(2, 4, 5, 7, 8, 13, 21, 19, 22, 23, 24) -contains [int]$Code)
}

function Test-PrinterStatusLook($Code) {
    if ($null -eq $Code) { return $false }
    return (@(1, 3, 18) -contains [int]$Code)
}

function Test-ServiceIsRunning($Svc) {
    if (-not $Svc) { return $false }
    try {
        $c = [int]$Svc.Status
        # ServiceControllerStatus.Running = 4
        if ($c -eq 4) { return $true }
    } catch { }
    try { if ([string]$Svc.Status -eq 'Running') { return $true } } catch { }
    return $false
}

function Get-PrinterScan {
    $taken = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $spoolerStatus = 'NotRead'
    $spooler = $null
    try {
        $s = Get-Service -Name 'Spooler' -ErrorAction Stop
        $spoolerStatus = 'OK'
        $startCode = $null
        try { $startCode = [int]$s.StartType } catch { }
        $spooler = [pscustomobject]@{
            Running = [bool](Test-ServiceIsRunning $s)
            StatusCode = $(try { [int]$s.Status } catch { $null })
            StartTypeCode = $startCode
        }
    } catch {
        $spoolerStatus = 'NotRead'
    }

    $printerStatus = 'NotRead'
    $printers = @()
    if (-not (Get-Command Get-Printer -ErrorAction SilentlyContinue)) {
        return [pscustomobject]@{
            Status = $(if ($spoolerStatus -eq 'OK') { 'Partial' } else { 'NotRead' })
            SpoolerStatus = $spoolerStatus; Spooler = $spooler
            PrinterStatus = 'NotRead'; Printers = @(); Message = 'Get-Printer was not available.'; TakenAt = $taken
        }
    }
    try {
        foreach ($p in @(Get-Printer -ErrorAction Stop)) {
            $name = [string]$p.Name
            $st = Get-PrinterStatusCode $p.PrinterStatus
            $def = $false
            try { $def = [bool]$p.Default } catch { }
            $offline = $null
            try { if ($null -ne $p.PSObject.Properties['WorkOffline']) { $offline = [bool]$p.WorkOffline } } catch { }
            $jobStatus = 'NotRead'
            $jobCount = $null
            if (Get-Command Get-PrintJob -ErrorAction SilentlyContinue) {
                try {
                    $jobs = @(Get-PrintJob -PrinterName $name -ErrorAction Stop)
                    $jobStatus = 'OK'
                    $jobCount = @($jobs).Count
                } catch {
                    $jobStatus = 'NotRead'
                    $jobCount = $null
                }
            }
            $printers += [pscustomobject]@{
                Name = $name
                Default = $def
                StatusCode = $st
                WorkOffline = $offline
                JobCount = $jobCount
                JobStatus = $jobStatus
            }
        }
        $printerStatus = 'OK'
    } catch {
        $printerStatus = 'NotRead'
        $printers = @()
    }

    $overall = 'OK'
    if ($spoolerStatus -eq 'NotRead' -and $printerStatus -eq 'NotRead') { $overall = 'NotRead' }
    elseif ($spoolerStatus -eq 'NotRead' -or $printerStatus -eq 'NotRead') { $overall = 'Partial' }
    return [pscustomobject]@{
        Status = $overall
        SpoolerStatus = $spoolerStatus; Spooler = $spooler
        PrinterStatus = $printerStatus; Printers = @($printers)
        Message = ''; TakenAt = $taken
    }
}

function Get-PrinterLines($Scan, [switch]$ForShare) {
    $lines = @()
    if (-not $Scan) { return @('The printer check did not run.') }
    if ($Scan.SpoolerStatus -eq 'NotRead' -or -not $Scan.Spooler) {
        $lines += 'Print Spooler status: not read.'
    } elseif ($Scan.Spooler.Running) {
        $lines += 'Print Spooler is running.'
    } else {
        $lines += 'Print Spooler is not running.'
    }

    if ($Scan.PrinterStatus -eq 'NotRead') {
        $lines += 'Installed printers: not read.'
        return $lines
    }
    $list = @($Scan.Printers)
    if ($list.Count -eq 0) {
        $lines += 'No printers are installed.'
        return $lines
    }
    $errN = @($list | Where-Object { $_.WorkOffline -eq $true -or (Test-PrinterStatusProblem $_.StatusCode) }).Count
    $lookN = @($list | Where-Object { (Test-PrinterStatusLook $_.StatusCode) }).Count
    $jobKnown = @($list | Where-Object { $_.JobStatus -eq 'OK' })
    $jobs = 0
    foreach ($p in $jobKnown) { if ($null -ne $p.JobCount) { $jobs += [int]$p.JobCount } }
    $jobsNotRead = @($list | Where-Object { $_.JobStatus -ne 'OK' }).Count
    $lines += (([string]$list.Count) + ' printer' + $(if ($list.Count -eq 1) { '' } else { 's' }) + ' installed.')
    if ($errN -gt 0) { $lines += (([string]$errN) + ' in an error or offline state.') }
    if ($lookN -gt 0) { $lines += (([string]$lookN) + ' paused or needs a look.') }
    if ($jobsNotRead -eq $list.Count) { $lines += 'Waiting print jobs: not read.' }
    elseif ($jobs -gt 0) { $lines += (([string]$jobs) + ' waiting print job' + $(if ($jobs -eq 1) { '' } else { 's' }) + '.') }
    else { $lines += 'No waiting print jobs.' }

    if (-not $ForShare) {
        foreach ($p in $list) {
            $bits = @((Get-PrinterStatusLabel $p.StatusCode))
            if ($p.Default) { $bits += 'default' }
            if ($p.WorkOffline -eq $true) { $bits += 'set offline' }
            if ($p.JobStatus -eq 'OK') { $bits += (([string][int]$p.JobCount) + ' job' + $(if ([int]$p.JobCount -eq 1) { '' } else { 's' })) }
            else { $bits += 'jobs not read' }
            $nm = [string]$p.Name
            if (-not $nm) { $nm = 'Unnamed printer' }
            $lines += ($nm + ': ' + ($bits -join ', ') + '.')
        }
    }
    return $lines
}

function Get-PrinterVerdict($Scan) {
    $sub = 'Shows printers and the Print Spooler. Optional: restart the spooler (needs admin). Clearing the print queue is a separate step: it cancels waiting jobs, needs a second confirm, and cannot be undone. This toolkit never removes a printer. ' + (Get-OfficialTroubleshooterSub 'Printer')
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Lines = @('The printer check did not run.'); ShareLines = @('The printer check did not run.'); Sub = $sub; NeedsAdmin = $false; CanRestartSpooler = $false; CanClearQueue = $false } }
    $lines = @(Get-PrinterLines $Scan)
    $share = @(Get-PrinterLines $Scan -ForShare)
    $level = 'Good'
    $canRestart = $true
    $canClear = $false
    if ($Scan.Status -eq 'NotRead' -or ($Scan.SpoolerStatus -eq 'NotRead' -and $Scan.PrinterStatus -eq 'NotRead')) {
        $level = 'Unknown'
    } else {
        if ($Scan.SpoolerStatus -eq 'NotRead' -or $Scan.PrinterStatus -eq 'NotRead') { $level = 'Unknown' }
        if ($Scan.Spooler -and -not $Scan.Spooler.Running) { $level = 'Attention' }
        $list = @($Scan.Printers)
        foreach ($p in $list) {
            if ($p.WorkOffline -eq $true -or (Test-PrinterStatusProblem $p.StatusCode)) {
                if ($level -ne 'Attention') { $level = 'Attention' }
            } elseif ((Test-PrinterStatusLook $p.StatusCode) -and $level -eq 'Good') { $level = 'Look' }
            if ($p.JobStatus -eq 'OK' -and [int]$p.JobCount -gt 0) {
                if ($level -eq 'Good') { $level = 'Look' }
                $canClear = $true
            }
        }
        if ($list.Count -eq 0 -and $level -eq 'Good') { $level = 'Good' }
    }
    # Offer queue clear whenever jobs were read as > 0, or when jobs were not read but the spooler is running (user can still ask; the second confirm warns).
    if (-not $canClear) {
        $unreadJobs = @(@($Scan.Printers) | Where-Object { $_.JobStatus -ne 'OK' }).Count
        if ($unreadJobs -gt 0 -and $Scan.Spooler -and $Scan.Spooler.Running) { $canClear = $true }
    }
    return [pscustomobject]@{
        Level = $level; Lines = @($lines); ShareLines = @($share); Sub = $sub
        NeedsAdmin = $false; CanRestartSpooler = [bool]$canRestart; CanClearQueue = [bool]$canClear
    }
}

function Get-PrinterCard($Scan) {
    $v = Get-PrinterVerdict $Scan
    $btns = @()
    $btns += @{ Text = 'Open Printers settings'; Action = ('open:' + $global:TK.PrinterSettingsUri); Kind = 'outline' }
    $btns += Get-OfficialTroubleshooterButtons 'Printer'
    if ($v.CanRestartSpooler) { $btns += @{ Text = 'Restart Print Spooler (optional, needs admin)'; Action = 'printer-spooler'; Kind = 'outline' } }
    if ($v.CanClearQueue) { $btns += @{ Text = 'Clear the print queue (cannot be undone)'; Action = 'printer-queue'; Kind = 'outline' } }
    $text = ($v.Lines -join ' ')
    $share = ($v.ShareLines -join ' ')
    return @{ Title = 'Printers'; Level = $v.Level; Text = $text; ShareText = $share; Sub = $v.Sub; Buttons = $btns; NeedsAdmin = [bool]$v.NeedsAdmin }
}

function Get-SpoolerRestartConfirmQuestion {
    return 'Restart the Print Spooler? This is optional and needs administrator rights. Printing in progress can be interrupted, and waiting jobs may need to be sent again. This does not remove any printer.'
}

function Get-PrintQueueClearConfirmQuestions {
    return @(
        'This will cancel all waiting print jobs. That cannot be undone. The files you wanted to print are not deleted, but you will have to print them again. This does not remove any printer. Continue?',
        'Last chance: clear the print queue? Waiting jobs will be cancelled and cannot be brought back.'
    )
}

function Get-SpoolPrintersDir {
    $sys = ''
    try { $sys = [Environment]::SystemDirectory } catch { }
    if (-not $sys) {
        if ($env:SystemRoot) { $sys = Join-Path $env:SystemRoot 'System32' }
    }
    if (-not $sys) { return $null }
    try {
        $full = [IO.Path]::GetFullPath((Join-Path $sys (Join-Path 'spool' 'PRINTERS')))
        $expect = [IO.Path]::GetFullPath((Join-Path (Join-Path $sys 'spool') 'PRINTERS'))
        if ($full -ne $expect) { return $null }
        return $full
    } catch { return $null }
}

function Invoke-SpoolerRestart([switch]$SkipPrompt) {
    if (-not $SkipPrompt) {
        if (-not (Read-YesNo (Get-SpoolerRestartConfirmQuestion) $false)) {
            return [pscustomobject]@{ Status = 'Cancelled'; Message = 'Print Spooler was not restarted.' }
        }
    }
    $admin = $false
    try { $admin = [bool](Test-IsAdmin) } catch { }
    if (-not $admin) {
        return [pscustomobject]@{ Status = 'NeedsAdmin'; Message = ('Restarting the Print Spooler needs administrator rights. ' + $global:TK.NeedsAdminHow) }
    }
    try {
        Restart-Service -Name 'Spooler' -ErrorAction Stop
        $s = Get-Service -Name 'Spooler' -ErrorAction Stop
        if (Test-ServiceIsRunning $s) {
            return [pscustomobject]@{ Status = 'OK'; Message = 'Print Spooler was restarted.' }
        }
        return [pscustomobject]@{ Status = 'Failed'; Message = 'The Print Spooler restart finished, but the service is not running.' }
    } catch {
        return [pscustomobject]@{ Status = 'Failed'; Message = ('Could not restart the Print Spooler. ' + (([string]$_.Exception.Message) -split "`r?`n")[0]) }
    }
}

function Invoke-PrintQueueClear([switch]$SkipPrompt) {
    if (-not $SkipPrompt) {
        $qs = @(Get-PrintQueueClearConfirmQuestions)
        if (-not (Read-YesNo $qs[0] $false)) { return [pscustomobject]@{ Status = 'Cancelled'; Message = 'The print queue was not cleared.'; FilesRemoved = 0 } }
        if (-not (Read-YesNo $qs[1] $false)) { return [pscustomobject]@{ Status = 'Cancelled'; Message = 'The print queue was not cleared.'; FilesRemoved = 0 } }
    }
    $admin = $false
    try { $admin = [bool](Test-IsAdmin) } catch { }
    if (-not $admin) {
        return [pscustomobject]@{ Status = 'NeedsAdmin'; Message = ('Clearing the print queue needs administrator rights. ' + $global:TK.NeedsAdminHow); FilesRemoved = 0 }
    }
    $dir = Get-SpoolPrintersDir
    if (-not $dir) { return [pscustomobject]@{ Status = 'Failed'; Message = 'The print spool folder was not found.'; FilesRemoved = 0 } }
    $svc = $null
    try { $svc = Get-Service -Name 'Spooler' -ErrorAction Stop } catch {
        return [pscustomobject]@{ Status = 'Failed'; Message = 'The Print Spooler service was not read.'; FilesRemoved = 0 }
    }
    $removed = 0
    try {
        Stop-Service -Name 'Spooler' -Force -ErrorAction Stop
        if (Test-Path -LiteralPath $dir) {
            foreach ($f in @([IO.Directory]::GetFiles($dir))) {
                try { [IO.File]::Delete($f); $removed++ } catch { }
            }
        }
        try { Set-Service -Name 'Spooler' -StartupType Automatic -ErrorAction SilentlyContinue } catch { }
        Start-Service -Name 'Spooler' -ErrorAction Stop
        $s2 = Get-Service -Name 'Spooler' -ErrorAction Stop
        if (-not (Test-ServiceIsRunning $s2)) {
            return [pscustomobject]@{ Status = 'Failed'; Message = ('The print queue files were cleared (' + [string]$removed + '), but the Print Spooler is not running.'); FilesRemoved = $removed }
        }
        return [pscustomobject]@{ Status = 'OK'; Message = ('The print queue was cleared (' + [string]$removed + ' file' + $(if ($removed -eq 1) { '' } else { 's' }) + '). Waiting jobs were cancelled and cannot be brought back.'); FilesRemoved = $removed }
    } catch {
        try { Start-Service -Name 'Spooler' -ErrorAction SilentlyContinue } catch { }
        return [pscustomobject]@{ Status = 'Failed'; Message = ('Could not clear the print queue. ' + (([string]$_.Exception.Message) -split "`r?`n")[0]); FilesRemoved = $removed }
    }
}

function Show-PrinterText {
    Write-Title 'Printers'
    $s = Get-PrinterScan
    $v = Get-PrinterVerdict $s
    foreach ($l in @($v.Lines)) { Write-Info $l }
    if ($v.Sub) { Write-Info $v.Sub }
    if (Read-YesNo 'Open Printers settings?' $false) { try { Start-Process $global:TK.PrinterSettingsUri | Out-Null } catch { } }
    if (Read-YesNo 'Open official printer troubleshooter settings (Settings > System > Troubleshoot > Other troubleshooters)? This does not use MSDT and does not reset the network.' $false) { [void](Open-OfficialTroubleshooter 'settings') }
    if (Read-YesNo 'Open Get Help (search for "printer troubleshooter")?' $false) { [void](Open-OfficialTroubleshooter 'help') }
    if (Read-YesNo (Get-SpoolerRestartConfirmQuestion) $false) {
        $r = Invoke-SpoolerRestart -SkipPrompt
        Write-Info $r.Message
    }
    $qs = @(Get-PrintQueueClearConfirmQuestions)
    if ((Read-YesNo $qs[0] $false) -and (Read-YesNo $qs[1] $false)) {
        $r2 = Invoke-PrintQueueClear -SkipPrompt
        Write-Info $r2.Message
    }
}


# ---------------------------------------------------------------------
#  Audio (report + official UI only)
# ---------------------------------------------------------------------
function Get-PnpProblemCode($Dev) {
    if (-not $Dev) { return $null }
    foreach ($n in @('Problem', 'ConfigManagerErrorCode', 'ProblemCode')) {
        try {
            if ($null -ne $Dev.PSObject.Properties[$n] -and $null -ne $Dev.$n -and [string]$Dev.$n -ne '') {
                return [int]$Dev.$n
            }
        } catch { }
    }
    return $null
}

function Get-PnpClassName($Dev) {
    foreach ($n in @('Class', 'PNPClass', 'PnpClass')) {
        try { if ($Dev -and $null -ne $Dev.PSObject.Properties[$n] -and [string]$Dev.$n) { return [string]$Dev.$n } } catch { }
    }
    return ''
}

function Get-PnpDeviceName($Dev) {
    foreach ($n in @('FriendlyName', 'Name', 'Caption')) {
        try { if ($Dev -and $null -ne $Dev.PSObject.Properties[$n] -and [string]$Dev.$n) { return [string]$Dev.$n } } catch { }
    }
    return ''
}

function Get-AudioScan {
    $taken = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $devices = @()
    $status = 'NotRead'
    $src = ''
    try {
        if (Get-Command Get-PnpDevice -ErrorAction SilentlyContinue) {
            foreach ($d in @(Get-PnpDevice -ErrorAction Stop)) {
                $cls = Get-PnpClassName $d
                if ($cls -ne 'AudioEndpoint' -and $cls -ne 'MEDIA' -and $cls -ne 'MEDIADevice' -and $cls -ne 'Sound') { continue }
                $code = Get-PnpProblemCode $d
                $devices += [pscustomobject]@{ Name = (Get-PnpDeviceName $d); Class = $cls; ProblemCode = $code }
            }
            $status = 'OK'
            $src = 'Get-PnpDevice'
        }
    } catch { $status = 'NotRead'; $devices = @() }
    if ($status -ne 'OK') {
        try {
            foreach ($d in @(Get-CimInstance Win32_PnPEntity -ErrorAction Stop)) {
                $cls = Get-PnpClassName $d
                if ($cls -ne 'AudioEndpoint' -and $cls -ne 'MEDIA' -and $cls -ne 'MEDIADevice' -and $cls -ne 'Sound') { continue }
                $code = Get-PnpProblemCode $d
                $devices += [pscustomobject]@{ Name = (Get-PnpDeviceName $d); Class = $cls; ProblemCode = $code }
            }
            $status = 'OK'
            $src = 'Win32_PnPEntity'
        } catch { }
    }
    if ($status -ne 'OK') {
        try {
            foreach ($d in @(Get-CimInstance Win32_SoundDevice -ErrorAction Stop)) {
                $code = Get-PnpProblemCode $d
                $devices += [pscustomobject]@{ Name = (Get-PnpDeviceName $d); Class = 'Sound'; ProblemCode = $code }
            }
            $status = 'OK'
            $src = 'Win32_SoundDevice'
        } catch { }
    }
    # Default device and mute: no tested built-in read with undo-safe APIs, so "not read". Never guess. Never change.
    return [pscustomobject]@{
        Status = $status; Devices = @($devices); Source = $src
        DefaultStatus = 'NotRead'; DefaultName = $null; Muted = $null
        Message = ''; TakenAt = $taken
    }
}

function Get-AudioLines($Scan, [switch]$ForShare) {
    $lines = @()
    if (-not $Scan) { return @('The audio check did not run.') }
    if ($Scan.Status -eq 'NotRead') { return @('Audio devices: not read.') }
    $list = @($Scan.Devices)
    $prob = @($list | Where-Object { $null -ne $_.ProblemCode -and [int]$_.ProblemCode -ne 0 -and [int]$_.ProblemCode -ne 22 })
    $lines += (([string]$list.Count) + ' audio device' + $(if ($list.Count -eq 1) { '' } else { 's' }) + ' found.')
    if ($prob.Count -gt 0) { $lines += (([string]$prob.Count) + ' with a Device Manager problem code.') }
    else { $lines += 'No Device Manager problem codes.' }
    $lines += 'Default output device: not read. Mute state: not read. Open Sound settings to see or change them. This toolkit never changes the default audio device.'
    if (-not $ForShare) {
        foreach ($d in $list) {
            $nm = [string]$d.Name
            if (-not $nm) { $nm = 'Unnamed audio device' }
            $pc = $(if ($null -eq $d.ProblemCode) { 'problem code not read' } elseif ([int]$d.ProblemCode -eq 0) { 'no problem code' } else { 'problem code ' + [string][int]$d.ProblemCode })
            $lines += ($nm + ' (' + $pc + ').')
        }
    }
    $lines += 'To turn Audio enhancements Off, open Sound settings, select your output device, and set Audio enhancements to Off. This toolkit does not change that setting (no tested undo).'
    return $lines
}

function Get-AudioVerdict($Scan) {
    $sub = 'Lists audio devices Windows already knows about. This toolkit never changes the default audio device, never uninstalls devices, and never restarts Windows Audio or RPC. ' + (Get-OfficialTroubleshooterSub 'Audio')
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Lines = @('The audio check did not run.'); ShareLines = @('The audio check did not run.'); Sub = $sub; NeedsAdmin = $false } }
    $lines = @(Get-AudioLines $Scan)
    $share = @(Get-AudioLines $Scan -ForShare)
    $level = 'Good'
    if ($Scan.Status -eq 'NotRead') { $level = 'Unknown' }
    else {
        $prob = @(@($Scan.Devices) | Where-Object { $null -ne $_.ProblemCode -and [int]$_.ProblemCode -ne 0 -and [int]$_.ProblemCode -ne 22 })
        if ($prob.Count -gt 0) { $level = 'Look' }
        if ($Scan.Devices.Count -eq 0) { $level = 'Look'; $share = @('No audio devices were found.') + @($share | Select-Object -Skip 1) }
    }
    return [pscustomobject]@{ Level = $level; Lines = @($lines); ShareLines = @($share); Sub = $sub; NeedsAdmin = $false }
}

function Get-AudioSimpleText($Scan, $Verdict) {
    if (-not $Scan -or ($Verdict -and $Verdict.Level -eq 'Unknown') -or $Scan.Status -eq 'NotRead') { return 'Audio devices: not read.' }
    $list = @($Scan.Devices)
    $prob = @($list | Where-Object { $null -ne $_.ProblemCode -and [int]$_.ProblemCode -ne 0 -and [int]$_.ProblemCode -ne 22 })
    if ($list.Count -eq 0) { return 'No audio devices were found. Open Sound settings to check.' }
    if ($prob.Count -eq 1) { return 'One audio device has a problem in Device Manager. Open Sound settings to review it. This toolkit never changes the default audio device.' }
    if ($prob.Count -gt 1) { return (([string]$prob.Count) + ' audio devices have a problem in Device Manager. Open Sound settings to review them. This toolkit never changes the default audio device.') }
    return (([string]$list.Count) + ' audio device' + $(if ($list.Count -eq 1) { ' was' } else { 's were' }) + ' found. No Device Manager problem codes.')
}

function Get-AudioCard($Scan) {
    $v = Get-AudioVerdict $Scan
    $btns = @()
    $btns += @{ Text = 'Open Sound settings'; Action = ('open:' + $global:TK.SoundSettingsUri); Kind = 'outline' }
    $btns += Get-OfficialTroubleshooterButtons 'Audio'
    $simple = Get-AudioSimpleText $Scan $v
    return @{ Title = 'Audio'; Level = $v.Level; Text = ($v.Lines -join ' '); SimpleText = $simple; ShareText = ($v.ShareLines -join ' '); Sub = $v.Sub; Buttons = $btns; NeedsAdmin = $false }
}

function Show-AudioText {
    Write-Title 'Audio'
    $s = Get-AudioScan
    $v = Get-AudioVerdict $s
    foreach ($l in @($v.Lines)) { Write-Info $l }
    if ($v.Sub) { Write-Info $v.Sub }
    if (Read-YesNo 'Open Sound settings? You can turn Audio enhancements Off there for your output device.' $false) { try { Start-Process $global:TK.SoundSettingsUri | Out-Null } catch { } }
    if (Read-YesNo 'Open official audio troubleshooter settings (Settings > System > Troubleshoot > Other troubleshooters)? This does not use MSDT.' $false) { [void](Open-OfficialTroubleshooter 'settings') }
    if (Read-YesNo 'Open Get Help (search for "audio troubleshooter")?' $false) { [void](Open-OfficialTroubleshooter 'help') }
}


# ---------------------------------------------------------------------
#  Bluetooth (report + official UI only; never unpair or disable)
# ---------------------------------------------------------------------
function Test-IsBluetoothClass([string]$Class) {
    return ($Class -eq 'Bluetooth' -or $Class -eq 'BTHENUM' -or $Class -eq 'RFCOMM')
}

function Get-BluetoothScan {
    $taken = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $devices = @()
    $status = 'NotRead'
    try {
        if (Get-Command Get-PnpDevice -ErrorAction SilentlyContinue) {
            foreach ($d in @(Get-PnpDevice -ErrorAction Stop)) {
                $cls = Get-PnpClassName $d
                if (-not (Test-IsBluetoothClass $cls)) { continue }
                $devices += [pscustomobject]@{ Name = (Get-PnpDeviceName $d); Class = $cls; ProblemCode = (Get-PnpProblemCode $d) }
            }
            $status = 'OK'
        }
    } catch { $status = 'NotRead'; $devices = @() }
    if ($status -ne 'OK') {
        try {
            foreach ($d in @(Get-CimInstance Win32_PnPEntity -ErrorAction Stop)) {
                $cls = Get-PnpClassName $d
                if (-not (Test-IsBluetoothClass $cls)) { continue }
                $devices += [pscustomobject]@{ Name = (Get-PnpDeviceName $d); Class = $cls; ProblemCode = (Get-PnpProblemCode $d) }
            }
            $status = 'OK'
        } catch { }
    }
    $hasAdapter = $null
    if ($status -eq 'OK') { $hasAdapter = ($devices.Count -gt 0) }
    return [pscustomobject]@{
        Status = $status; HasAdapter = $hasAdapter; Devices = @($devices)
        Message = ''; TakenAt = $taken
    }
}

function Get-BluetoothLines($Scan, [switch]$ForShare) {
    $lines = @()
    if (-not $Scan) { return @('The Bluetooth check did not run.') }
    if ($Scan.Status -eq 'NotRead') { return @('Bluetooth devices: not read.') }
    if ($Scan.HasAdapter -eq $false -or @($Scan.Devices).Count -eq 0) {
        return @('no Bluetooth adapter')
    }
    $list = @($Scan.Devices)
    $prob = @($list | Where-Object { $null -ne $_.ProblemCode -and [int]$_.ProblemCode -ne 0 -and [int]$_.ProblemCode -ne 22 })
    $lines += 'Bluetooth adapter present.'
    $lines += (([string]$list.Count) + ' Bluetooth device' + $(if ($list.Count -eq 1) { '' } else { 's' }) + ' listed.')
    if ($prob.Count -gt 0) { $lines += (([string]$prob.Count) + ' with a Device Manager problem code (a device that is off or out of range can show a code; that is not always a fault).') }
    else { $lines += 'No Device Manager problem codes.' }
    if (-not $ForShare) {
        foreach ($d in $list) {
            $nm = [string]$d.Name
            if (-not $nm) { $nm = 'Unnamed Bluetooth device' }
            $pc = $(if ($null -eq $d.ProblemCode) { 'problem code not read' } elseif ([int]$d.ProblemCode -eq 0) { 'no problem code' } else { 'problem code ' + [string][int]$d.ProblemCode })
            $lines += ($nm + ' (' + $pc + ').')
        }
    }
    $lines += 'This toolkit never unpairs devices and never disables the Bluetooth adapter.'
    return $lines
}

function Get-BluetoothVerdict($Scan) {
    $sub = 'Shows whether a Bluetooth radio is present and any Device Manager problem codes. This toolkit never unpairs devices and never disables the adapter. ' + (Get-OfficialTroubleshooterSub 'Bluetooth')
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Lines = @('The Bluetooth check did not run.'); ShareLines = @('The Bluetooth check did not run.'); Sub = $sub; NeedsAdmin = $false } }
    $lines = @(Get-BluetoothLines $Scan)
    $share = @(Get-BluetoothLines $Scan -ForShare)
    $level = 'Good'
    if ($Scan.Status -eq 'NotRead') { $level = 'Unknown' }
    elseif ($Scan.HasAdapter -eq $false -or @($Scan.Devices).Count -eq 0) { $level = 'Good' }
    else {
        $prob = @(@($Scan.Devices) | Where-Object { $null -ne $_.ProblemCode -and [int]$_.ProblemCode -ne 0 -and [int]$_.ProblemCode -ne 22 })
        if ($prob.Count -gt 0) { $level = 'Look' }
    }
    return [pscustomobject]@{ Level = $level; Lines = @($lines); ShareLines = @($share); Sub = $sub; NeedsAdmin = $false }
}

function Get-BluetoothCard($Scan) {
    $v = Get-BluetoothVerdict $Scan
    $btns = @()
    $btns += @{ Text = 'Open Bluetooth settings'; Action = ('open:' + $global:TK.BluetoothSettingsUri); Kind = 'outline' }
    $btns += Get-OfficialTroubleshooterButtons 'Bluetooth'
    return @{ Title = 'Bluetooth'; Level = $v.Level; Text = ($v.Lines -join ' '); ShareText = ($v.ShareLines -join ' '); Sub = $v.Sub; Buttons = $btns; NeedsAdmin = $false }
}

function Show-BluetoothText {
    Write-Title 'Bluetooth'
    $s = Get-BluetoothScan
    $v = Get-BluetoothVerdict $s
    foreach ($l in @($v.Lines)) { Write-Info $l }
    if ($v.Sub) { Write-Info $v.Sub }
    if (Read-YesNo 'Open Bluetooth settings?' $false) { try { Start-Process $global:TK.BluetoothSettingsUri | Out-Null } catch { } }
    if (Read-YesNo 'Open official Bluetooth troubleshooter settings (Settings > System > Troubleshoot > Other troubleshooters)? This does not use MSDT.' $false) { [void](Open-OfficialTroubleshooter 'settings') }
    if (Read-YesNo 'Open Get Help (search for "Bluetooth troubleshooter")?' $false) { [void](Open-OfficialTroubleshooter 'help') }
}


# ---------------------------------------------------------------------
#  2.5.0 health cards, raw values, and samples
# ---------------------------------------------------------------------
function Get-V250RawText([string]$Kind, $Scan) {
    if (-not $Scan) { return 'not read' }
    try {
        switch ($Kind) {
            'printer' {
                $sp = 'not read'
                if ($Scan.SpoolerStatus -eq 'OK' -and $Scan.Spooler) { $sp = ('running=' + (Format-RawVal $Scan.Spooler.Running) + ', status code=' + (Format-RawVal $Scan.Spooler.StatusCode)) }
                $n = @($Scan.Printers).Count
                $jobs = 'not read'
                $known = @($Scan.Printers | Where-Object { $_.JobStatus -eq 'OK' })
                if ($known.Count -gt 0) {
                    $j = 0
                    foreach ($p in $known) { $j += [int]$p.JobCount }
                    $jobs = [string]$j
                }
                return ('spooler=' + $sp + '; printers=' + (Format-RawVal $n) + ' (names hidden here); jobs=' + $jobs + '.')
            }
            'audio' {
                $n = @($Scan.Devices).Count
                $prob = @($Scan.Devices | Where-Object { $null -ne $_.ProblemCode -and [int]$_.ProblemCode -ne 0 -and [int]$_.ProblemCode -ne 22 }).Count
                return ('status=' + (Format-RawVal $Scan.Status) + ', devices=' + (Format-RawVal $n) + ', problem codes=' + (Format-RawVal $prob) + ', default=' + (Format-RawVal $Scan.DefaultStatus) + ' (device names hidden here).')
            }
            'bluetooth' {
                $n = @($Scan.Devices).Count
                $prob = @($Scan.Devices | Where-Object { $null -ne $_.ProblemCode -and [int]$_.ProblemCode -ne 0 -and [int]$_.ProblemCode -ne 22 }).Count
                return ('status=' + (Format-RawVal $Scan.Status) + ', has adapter=' + (Format-RawVal $Scan.HasAdapter) + ', devices=' + (Format-RawVal $n) + ', problem codes=' + (Format-RawVal $prob) + ' (device names hidden here).')
            }
            'windowed' {
                return ('family=' + (Format-RawVal $Scan.Family) + ', windows 11=' + (Format-RawVal $Scan.IsWindows11) + ', setting=' + (Format-RawVal $Scan.SettingStatus) + '.')
            }
        }
    } catch { return 'not read' }
    return 'not read'
}

function Get-V250HealthCards($S, [bool]$Detailed = $false) {
    $cards = @()
    if (-not $S) { return $cards }
    $pairs = @()
    if ($null -ne $S.PSObject.Properties['Printer']) { $pairs += ,@((Get-PrinterCard $S.Printer), 'printer', $S.Printer) }
    if ($null -ne $S.PSObject.Properties['Audio']) { $pairs += ,@((Get-AudioCard $S.Audio), 'audio', $S.Audio) }
    if ($null -ne $S.PSObject.Properties['Bluetooth']) { $pairs += ,@((Get-BluetoothCard $S.Bluetooth), 'bluetooth', $S.Bluetooth) }
    if ($null -ne $S.PSObject.Properties['WindowedGames'] -and (Get-Command Get-WindowedGamesCard -ErrorAction SilentlyContinue)) {
        $pairs += ,@((Get-WindowedGamesCard $S.WindowedGames), 'windowed', $S.WindowedGames)
    }
    foreach ($p in $pairs) {
        $c = $p[0]; if (-not $c) { continue }
        if ($Detailed) { $c.Sub = (([string]$c.Sub).TrimEnd() + "`n" + 'Raw values: ' + (Get-V250RawText $p[1] $p[2])) }
        $cards += $c
    }
    return $cards
}

function New-PrinterSample([string]$Kind) {
    $running = [pscustomobject]@{ Running = $true; StatusCode = 4; StartTypeCode = 2 }
    $stopped = [pscustomobject]@{ Running = $false; StatusCode = 1; StartTypeCode = 2 }
    $okP = [pscustomobject]@{ Name = 'Office Printer'; Default = $true; StatusCode = 0; WorkOffline = $false; JobCount = 0; JobStatus = 'OK' }
    $errP = [pscustomobject]@{ Name = 'Hallway Printer'; Default = $false; StatusCode = 8; WorkOffline = $true; JobCount = 2; JobStatus = 'OK' }
    $macP = [pscustomobject]@{ Name = 'AA:BB:CC:DD:EE:FF Headset Dock'; Default = $false; StatusCode = 0; WorkOffline = $false; JobCount = 0; JobStatus = 'OK' }
    switch ($Kind) {
        'none' { return [pscustomobject]@{ Status = 'OK'; SpoolerStatus = 'OK'; Spooler = $running; PrinterStatus = 'OK'; Printers = @(); Message = ''; TakenAt = '' } }
        'jobs' { return [pscustomobject]@{ Status = 'OK'; SpoolerStatus = 'OK'; Spooler = $running; PrinterStatus = 'OK'; Printers = @($okP, $errP); Message = ''; TakenAt = '' } }
        'stopped' { return [pscustomobject]@{ Status = 'OK'; SpoolerStatus = 'OK'; Spooler = $stopped; PrinterStatus = 'OK'; Printers = @($okP); Message = ''; TakenAt = '' } }
        'notread' { return [pscustomobject]@{ Status = 'NotRead'; SpoolerStatus = 'NotRead'; Spooler = $null; PrinterStatus = 'NotRead'; Printers = @(); Message = 'not read'; TakenAt = '' } }
        'names' { return [pscustomobject]@{ Status = 'OK'; SpoolerStatus = 'OK'; Spooler = $running; PrinterStatus = 'OK'; Printers = @($okP, $macP); Message = ''; TakenAt = '' } }
        default { return [pscustomobject]@{ Status = 'OK'; SpoolerStatus = 'OK'; Spooler = $running; PrinterStatus = 'OK'; Printers = @($okP); Message = ''; TakenAt = '' } }
    }
}

function New-AudioSample([string]$Kind) {
    $okD = [pscustomobject]@{ Name = 'Speakers (Realtek)'; Class = 'AudioEndpoint'; ProblemCode = 0 }
    $badD = [pscustomobject]@{ Name = "Sam's Wireless Headset"; Class = 'AudioEndpoint'; ProblemCode = 28 }
    switch ($Kind) {
        'none' { return [pscustomobject]@{ Status = 'OK'; Devices = @(); Source = 'sample'; DefaultStatus = 'NotRead'; DefaultName = $null; Muted = $null; Message = ''; TakenAt = '' } }
        'problem' { return [pscustomobject]@{ Status = 'OK'; Devices = @($okD, $badD); Source = 'sample'; DefaultStatus = 'NotRead'; DefaultName = $null; Muted = $null; Message = ''; TakenAt = '' } }
        'notread' { return [pscustomobject]@{ Status = 'NotRead'; Devices = @(); Source = ''; DefaultStatus = 'NotRead'; DefaultName = $null; Muted = $null; Message = 'not read'; TakenAt = '' } }
        default { return [pscustomobject]@{ Status = 'OK'; Devices = @($okD); Source = 'sample'; DefaultStatus = 'NotRead'; DefaultName = $null; Muted = $null; Message = ''; TakenAt = '' } }
    }
}

function New-BluetoothSample([string]$Kind) {
    $radio = [pscustomobject]@{ Name = 'Intel Wireless Bluetooth'; Class = 'Bluetooth'; ProblemCode = 0 }
    $mouse = [pscustomobject]@{ Name = 'My BB:CC:DD:EE:FF:00 Mouse'; Class = 'Bluetooth'; ProblemCode = 0 }
    $gone = [pscustomobject]@{ Name = 'Controller'; Class = 'Bluetooth'; ProblemCode = 24 }
    switch ($Kind) {
        'none' { return [pscustomobject]@{ Status = 'OK'; HasAdapter = $false; Devices = @(); Message = 'no Bluetooth adapter'; TakenAt = '' } }
        'problem' { return [pscustomobject]@{ Status = 'OK'; HasAdapter = $true; Devices = @($radio, $mouse, $gone); Message = ''; TakenAt = '' } }
        'notread' { return [pscustomobject]@{ Status = 'NotRead'; HasAdapter = $null; Devices = @(); Message = 'not read'; TakenAt = '' } }
        default { return [pscustomobject]@{ Status = 'OK'; HasAdapter = $true; Devices = @($radio, $mouse); Message = ''; TakenAt = '' } }
    }
}


# ---------------------------------------------------------------------
#  Camera (2.6.0, report-only)
#  Official Camera troubleshooter + Camera / privacy Settings.
#  Never disable a camera, never uninstall a camera device, and never
#  flip "let apps use the camera" for all apps.
# ---------------------------------------------------------------------
function Test-IsCameraClass([string]$Class) {
    return ($Class -eq 'Camera' -or $Class -eq 'Image')
}

function Get-CameraScan {
    $taken = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $devices = @()
    $status = 'NotRead'
    $src = ''
    try {
        if (Get-Command Get-PnpDevice -ErrorAction SilentlyContinue) {
            foreach ($d in @(Get-PnpDevice -ErrorAction Stop)) {
                $cls = Get-PnpClassName $d
                if (-not (Test-IsCameraClass $cls)) { continue }
                $devices += [pscustomobject]@{ Name = (Get-PnpDeviceName $d); Class = $cls; ProblemCode = (Get-PnpProblemCode $d) }
            }
            $status = 'OK'
            $src = 'Get-PnpDevice'
        }
    } catch { $status = 'NotRead'; $devices = @() }
    if ($status -ne 'OK') {
        try {
            foreach ($d in @(Get-CimInstance Win32_PnPEntity -ErrorAction Stop)) {
                $cls = Get-PnpClassName $d
                if (-not (Test-IsCameraClass $cls)) { continue }
                $devices += [pscustomobject]@{ Name = (Get-PnpDeviceName $d); Class = $cls; ProblemCode = (Get-PnpProblemCode $d) }
            }
            $status = 'OK'
            $src = 'Win32_PnPEntity'
        } catch { }
    }
    return [pscustomobject]@{
        Status = $status; Devices = @($devices); Source = $src
        Message = ''; TakenAt = $taken
    }
}

function Get-CameraLines($Scan, [switch]$ForShare) {
    if (-not $Scan -or $Scan.Status -eq 'NotRead') { return @('Camera status was not read.') }
    $list = @($Scan.Devices)
    $lines = @()
    if ($list.Count -eq 0) {
        $lines += 'No camera or imaging device was found. That is normal on a PC that has no camera.'
    } else {
        $prob = @($list | Where-Object { $null -ne $_.ProblemCode -and [int]$_.ProblemCode -ne 0 -and [int]$_.ProblemCode -ne 22 })
        $lines += ([string]$list.Count + ' camera or imaging ' + $(if ($list.Count -eq 1) { 'device' } else { 'devices' }) + ' found.')
        if ($prob.Count -gt 0) { $lines += ([string]$prob.Count + ' with a Device Manager problem code.') }
        else { $lines += 'No Device Manager problem codes were reported.' }
    }
    if ($ForShare) { return $lines }
    return $lines
}

function Get-CameraVerdict($Scan) {
    $sub = 'Shows camera and imaging devices Windows already knows about. This toolkit never disables a camera, never uninstalls a camera device, and never changes camera privacy for all apps. ' + (Get-OfficialTroubleshooterSub 'Camera')
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Lines = @('The camera check did not run.'); ShareLines = @('The camera check did not run.'); Sub = $sub; NeedsAdmin = $false } }
    $lines = @(Get-CameraLines $Scan)
    $share = @(Get-CameraLines $Scan -ForShare)
    $level = 'Good'
    if ($Scan.Status -eq 'NotRead') { $level = 'Unknown' }
    else {
        $prob = @(@($Scan.Devices) | Where-Object { $null -ne $_.ProblemCode -and [int]$_.ProblemCode -ne 0 -and [int]$_.ProblemCode -ne 22 })
        if ($prob.Count -gt 0) { $level = 'Look' }
        if (@($Scan.Devices).Count -eq 0 -and $level -eq 'Good') { $level = 'Good' }
    }
    $btns = @(
        @{ Text = 'Open Camera settings'; Action = ('open:' + $global:TK.CameraSettingsUri); Kind = 'outline' },
        @{ Text = 'Open Camera privacy'; Action = ('open:' + $global:TK.CameraPrivacyUri); Kind = 'outline' }
    ) + @(Get-OfficialTroubleshooterButtons 'Camera')
    return [pscustomobject]@{ Level = $level; Lines = @($lines); ShareLines = @($share); Sub = $sub; Buttons = $btns; NeedsAdmin = $false }
}

function Get-CameraCard($Scan) {
    $v = Get-CameraVerdict $Scan
    return @{
        Title = 'Camera'
        Level = $v.Level
        Text = ($v.Lines -join ' ')
        ShareText = ($v.ShareLines -join ' ')
        Sub = $v.Sub
        Buttons = @($v.Buttons)
        NeedsAdmin = $false
    }
}

function Show-CameraText {
    Write-Title 'Camera'
    $s = Get-CameraScan
    $v = Get-CameraVerdict $s
    foreach ($l in @($v.Lines)) { Write-Info $l }
    if ($v.Sub) { Write-Info $v.Sub }
    if ((Test-Path -LiteralPath 'function:Read-YesNo') -and (Read-YesNo 'Open official Camera troubleshooter settings? This does not use MSDT and does not change camera privacy.' $false)) {
        [void](Open-OfficialTroubleshooter 'settings')
    }
}

function New-CameraSample([string]$Kind) {
    $ok = [pscustomobject]@{ Name = 'Integrated Camera'; Class = 'Camera'; ProblemCode = 0 }
    $bad = [pscustomobject]@{ Name = "Sam's USB Camera AA:BB:CC:00:11:22"; Class = 'Camera'; ProblemCode = 28 }
    switch ($Kind) {
        'none' { return [pscustomobject]@{ Status = 'OK'; Devices = @(); Source = 'sample'; Message = 'no camera'; TakenAt = '' } }
        'problem' { return [pscustomobject]@{ Status = 'OK'; Devices = @($ok, $bad); Source = 'sample'; Message = ''; TakenAt = '' } }
        'notread' { return [pscustomobject]@{ Status = 'NotRead'; Devices = @(); Source = ''; Message = 'not read'; TakenAt = '' } }
        default { return [pscustomobject]@{ Status = 'OK'; Devices = @($ok); Source = 'sample'; Message = ''; TakenAt = '' } }
    }
}
