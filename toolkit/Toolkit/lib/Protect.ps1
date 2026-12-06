#  Protect.ps1 - 2.6.0 batch 1. Built-in Windows tools only.
#  Restartable apps: report-only, with an Open Sign-in options button.
#  Microsoft does not officially document a write API, so this toolkit
#  does not change the setting. Device encryption / BitLocker: status
#  only. Never enable or disable encryption. Never show a recovery key,
#  key ID, protector ID, or recovery details in a card, report, share
#  summary, or raw values. "Not read" is never reported as Good / OK.

$global:TK.SignInOptionsUri = 'ms-settings:signinoptions'
$global:TK.DeviceEncryptionUri = 'ms-settings:deviceencryption'
$global:TK.OptionalUpdatesUri = 'ms-settings:windowsupdate-optionalupdates'
$global:TK.BitLockerRecoveryKeyHelp = 'https://support.microsoft.com/en-us/windows/security/encryption/find-your-bitlocker-recovery-key'


# ---------------------------------------------------------------------
#  Secret scrubber (defense in depth). Used on every encryption string.
# ---------------------------------------------------------------------
function Test-LooksLikeBitLockerSecret([string]$Text) {
    if (-not $Text) { return $false }
    # Only actual key material or identifiers, not the words "recovery key" in a help sentence.
    if ($Text -match '(?<!\d)(?:\d{6}-){7}\d{6}(?!\d)') { return $true }
    if ($Text -match '(?<!\d)\d{48}(?!\d)') { return $true }
    if ($Text -match '(?i)\b(numerical password|recovery password|protector id|key id|key protector id)\s*[:=]\s*\S+') { return $true }
    if ($Text -match '(?i)\{[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}\}') { return $true }
    return $false
}

function Protect-BitLockerSecretText([string]$Text) {
    if (-not $Text) { return $Text }
    $t = [string]$Text
    $t = [regex]::Replace($t, '(?<!\d)(?:\d{6}-){7}\d{6}(?!\d)', '[recovery details hidden]')
    $t = [regex]::Replace($t, '(?<!\d)\d{48}(?!\d)', '[recovery details hidden]')
    $t = [regex]::Replace($t, '(?i)\b(numerical password|recovery password|protector id|key id|key protector id)\s*[:=]\s*\S+', '[recovery details hidden]')
    $t = [regex]::Replace($t, '(?i)\{[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}\}', '[recovery details hidden]')
    return $t
}


# ---------------------------------------------------------------------
#  Restartable apps (report-only)
# ---------------------------------------------------------------------
function Get-RestartableAppsScan {
    return [pscustomobject]@{
        Status = 'OK'
        SettingStatus = 'NotConfirmed'
        TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    }
}

function Get-RestartableAppsVerdict($Scan) {
    $sub = 'This setting is at Settings > Accounts > Sign-in options: "Automatically save my restartable apps and restart them when I sign in." It is not the same as startup apps. Startup apps always launch; this setting reopens what was still open when you signed out or restarted. Turning it off can make sign-in quicker; turning it on brings your apps back, and Microsoft says it can also turn on related File Explorer restore settings. This toolkit does not change the setting: Microsoft does not officially document how it is stored, so the current on/off state is not confirmed here.'
    if (-not $Scan -or $Scan.Status -eq 'NotRead') {
        return [pscustomobject]@{
            Level = 'Unknown'
            Lines = @('Whether restartable apps are saved at sign-in was not read.')
            ShareLines = @('Restartable apps at sign-in: not read.')
            Sub = $sub
            Buttons = @()
            NeedsAdmin = $false
        }
    }
    $lines = @(
        'Windows can automatically save restartable apps and reopen them when you sign in (Settings > Accounts > Sign-in options).',
        'This is separate from startup apps. A slower desktop after sign-in is sometimes Windows reopening what was still open.',
        'The current on/off state is not confirmed here (Microsoft does not officially document how this switch is stored). Open Sign-in options to check or change it. This toolkit does not change this setting.'
    )
    $share = @(
        'Restartable apps at sign-in: on/off state not confirmed. Open Settings > Accounts > Sign-in options to check. This toolkit does not change the setting.'
    )
    $btns = @(@{ Text = 'Open Sign-in options'; Action = ('open:' + $global:TK.SignInOptionsUri); Kind = 'outline' })
    return [pscustomobject]@{ Level = 'Info'; Lines = $lines; ShareLines = $share; Sub = $sub; Buttons = $btns; NeedsAdmin = $false }
}

function Get-RestartableAppsCard($Scan) {
    $v = Get-RestartableAppsVerdict $Scan
    return @{
        Title = 'Restartable apps'
        Level = $v.Level
        Text = ($v.Lines -join ' ')
        ShareText = ($v.ShareLines -join ' ')
        Sub = $v.Sub
        Buttons = @($v.Buttons)
        NeedsAdmin = $false
    }
}

function Show-RestartableAppsText {
    Write-Title 'Restartable apps'
    $s = Get-RestartableAppsScan
    $v = Get-RestartableAppsVerdict $s
    foreach ($l in @($v.Lines)) { Write-Info $l }
    if ($v.Sub) { Write-Info $v.Sub }
    if (@($v.Buttons).Count -gt 0 -and (Test-Path -LiteralPath 'function:Read-YesNo') -and (Read-YesNo 'Open Sign-in options?' $false)) {
        try { Start-Process $global:TK.SignInOptionsUri | Out-Null } catch { }
    }
}

function New-RestartableAppsSample([string]$Kind) {
    switch ($Kind) {
        'notread' { return [pscustomobject]@{ Status = 'NotRead'; SettingStatus = 'NotConfirmed'; TakenAt = '' } }
        default   { return [pscustomobject]@{ Status = 'OK'; SettingStatus = 'NotConfirmed'; TakenAt = '' } }
    }
}


# ---------------------------------------------------------------------
#  Device encryption / BitLocker (status only)
# ---------------------------------------------------------------------

function Get-DeviceEncryptionScan {
    $taken = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $vols = @()
    $status = 'NotRead'
    $src = ''
    $needsAdmin = $false
    $message = ''

    # Official PowerShell: read only status fields. Never KeyProtector or any recovery property.
    if (Get-Command Get-BitLockerVolume -ErrorAction SilentlyContinue) {
        try {
            foreach ($v in @(Get-BitLockerVolume -ErrorAction Stop)) {
                $drive = ''
                try { $drive = [string]$v.MountPoint } catch { }
                $ptype = ''
                try { $ptype = [string]$v.VolumeType } catch { }
                $prot = ''
                try { $prot = [string]$v.ProtectionStatus } catch { }
                $vstat = ''
                try { $vstat = [string]$v.VolumeStatus } catch { }
                $isOs = ($ptype -eq 'OperatingSystem' -or $drive -eq ($env:SystemDrive + ':') -or $drive -eq $env:SystemDrive)
                $state = Get-EncryptionStateFromOfficial $prot $vstat
                $vols += [pscustomobject]@{
                    Drive = $(if ($isOs) { 'system' } else { 'data' })
                    VolumeType = $(if ($isOs) { 'OperatingSystem' } else { 'Data' })
                    Protection = $state
                }
            }
            $status = 'OK'
            $src = 'Get-BitLockerVolume'
        } catch {
            $msg = [string]$_.Exception.Message
            if ($msg -match '(?i)access is denied|unauthorized|permission|administrator') { $needsAdmin = $true }
            $status = 'NotRead'
            $vols = @()
            $message = 'not read'
        }
    }

    if ($status -ne 'OK') {
        # WMI status only. Call only GetProtectionStatus and GetConversionStatus.
        # Never GetKeyProtectors, GetKeyProtectorNumericalPassword, or any recovery method.
        try {
            foreach ($v in @(Get-CimInstance -Namespace 'root\cimv2\Security\MicrosoftVolumeEncryption' -ClassName 'Win32_EncryptableVolume' -ErrorAction Stop)) {
                $drive = ''
                try { $drive = [string]$v.DriveLetter } catch { }
                $prot = $null
                $conv = $null
                try {
                    $pr = Invoke-CimMethod -InputObject $v -MethodName GetProtectionStatus -ErrorAction Stop
                    if ($null -ne $pr -and $null -ne $pr.ProtectionStatus) { $prot = [int]$pr.ProtectionStatus }
                } catch { }
                try {
                    $cr = Invoke-CimMethod -InputObject $v -MethodName GetConversionStatus -ErrorAction Stop
                    if ($null -ne $cr -and $null -ne $cr.ConversionStatus) { $conv = [int]$cr.ConversionStatus }
                } catch { }
                $isOs = ($drive -eq ($env:SystemDrive + ':') -or $drive -eq $env:SystemDrive)
                $state = 'Unknown'
                if ($null -ne $prot) {
                    if ($prot -eq 1) { $state = 'On' }
                    elseif ($prot -eq 0) { $state = 'Off' }
                    elseif ($prot -eq 2) { $state = 'Unknown' }
                }
                if ($state -eq 'Unknown' -and $null -ne $conv) {
                    if ($conv -eq 1) { $state = 'On' }
                    elseif ($conv -eq 0) { $state = 'Off' }
                    elseif ($conv -eq 2 -or $conv -eq 3 -or $conv -eq 4 -or $conv -eq 5) { $state = 'InProgress' }
                }
                $vols += [pscustomobject]@{
                    Drive = $(if ($isOs) { 'system' } else { 'data' })
                    VolumeType = $(if ($isOs) { 'OperatingSystem' } else { 'Data' })
                    Protection = $state
                }
            }
            $status = 'OK'
            $src = 'Win32_EncryptableVolume'
            $needsAdmin = $false
            $message = ''
        } catch {
            $msg = [string]$_.Exception.Message
            if ($msg -match '(?i)access is denied|unauthorized|permission|administrator|not found|invalid namespace') {
                if ($msg -match '(?i)access is denied|unauthorized|permission|administrator') { $needsAdmin = $true }
            }
            if ($status -ne 'OK') {
                $status = 'NotRead'
                $vols = @()
                $message = 'not read'
            }
        }
    }

    return [pscustomobject]@{
        Status = $status
        Source = $src
        Volumes = @($vols)
        NeedsAdmin = [bool]$needsAdmin
        Available = $null
        Message = $message
        TakenAt = $taken
    }
}

function Get-EncryptionStateFromOfficial([string]$ProtectionStatus, [string]$VolumeStatus) {
    $p = [string]$ProtectionStatus
    $v = [string]$VolumeStatus
    if ($p -eq 'On' -or $p -eq '1') { return 'On' }
    if ($p -eq 'Off' -or $p -eq '0') {
        if ($v -eq 'EncryptionInProgress' -or $v -eq 'DecryptionInProgress') { return 'InProgress' }
        return 'Off'
    }
    if ($v -eq 'FullyEncrypted') { return 'On' }
    if ($v -eq 'FullyDecrypted') { return 'Off' }
    if ($v -eq 'EncryptionInProgress' -or $v -eq 'DecryptionInProgress') { return 'InProgress' }
    return 'Unknown'
}

function Get-DeviceEncryptionVerdict($Scan) {
    $sub = 'Shows whether Device encryption or BitLocker is on for this PC. This toolkit never turns encryption on or off. If Windows asks for a recovery key, use Microsoft''s official article "Find your BitLocker recovery key". This toolkit never shows a recovery key, key ID, or protector details. ' + 'Open Settings > Privacy & security > Device encryption to check or change it (changing it may need admin).'
    if (-not $Scan -or $Scan.Status -eq 'NotRead') {
        $need = [bool]($Scan -and $Scan.NeedsAdmin)
        $lines = @('Device encryption status was not read.')
        if ($need) { $lines += 'Reading it may need admin.' }
        return [pscustomobject]@{
            Level = 'Unknown'
            Lines = $lines
            ShareLines = @('Device encryption: not read.')
            Sub = $sub
            Buttons = @(Get-EncryptionButtons)
            NeedsAdmin = $need
        }
    }
    $vols = @($Scan.Volumes)
    $sys = @($vols | Where-Object { $_.VolumeType -eq 'OperatingSystem' -or $_.Drive -eq 'system' } | Select-Object -First 1)
    $on = @($vols | Where-Object { $_.Protection -eq 'On' -or $_.Protection -eq 'InProgress' }).Count
    $off = @($vols | Where-Object { $_.Protection -eq 'Off' }).Count
    $unk = @($vols | Where-Object { $_.Protection -eq 'Unknown' -or -not $_.Protection }).Count
    $sysState = $null
    if ($sys) { $sysState = [string]$sys.Protection }

    $level = 'Good'
    $lines = @()
    $share = @()
    if ($vols.Count -eq 0) {
        $level = 'Info'
        $lines = @('No encryptable volume was reported. Device encryption may not be available on this PC.')
        $share = @('Device encryption: not available, or no encryptable volume was reported.')
    } elseif ($sysState -eq 'Unknown' -or ($null -eq $sysState -and $unk -gt 0 -and $on -eq 0 -and $off -eq 0)) {
        $level = 'Unknown'
        $lines = @('Device encryption status was not read.')
        $share = @('Device encryption: not read.')
    } else {
        if ($sysState -eq 'On') { $lines += 'Device encryption (or BitLocker) is on for the system drive.' }
        elseif ($sysState -eq 'Off') { $lines += 'Device encryption (or BitLocker) is off for the system drive.'; $level = 'Look' }
        elseif ($sysState -eq 'InProgress') { $lines += 'Device encryption (or BitLocker) is in progress on the system drive.'; $level = 'Look' }
        elseif ($sysState) { $lines += 'The system drive encryption state was not read.'; $level = 'Unknown' }
        else { $lines += 'The system drive was not listed in the encryption status.'; $level = 'Unknown' }
        $lines += (([string]$on) + ' encrypted, ' + ([string]$off) + ' not encrypted, of ' + ([string]$vols.Count) + ' encryptable volumes (counts only; drive letters are not listed here).')
        if ($sysState -eq 'On') { $share += 'Device encryption: on for the system drive.' }
        elseif ($sysState -eq 'Off') { $share += 'Device encryption: off for the system drive.' }
        elseif ($sysState -eq 'InProgress') { $share += 'Device encryption: in progress on the system drive.' }
        else { $share += 'Device encryption: not read.' }
        $share += ([string]$on + ' encrypted, ' + [string]$off + ' not encrypted, of ' + [string]$vols.Count + ' encryptable volumes.')
    }

    foreach ($i in 0..($lines.Count - 1)) { $lines[$i] = Protect-BitLockerSecretText $lines[$i] }
    foreach ($i in 0..($share.Count - 1)) { $share[$i] = Protect-BitLockerSecretText $share[$i] }

    return [pscustomobject]@{
        Level = $level
        Lines = @($lines)
        ShareLines = @($share)
        Sub = $sub
        Buttons = @(Get-EncryptionButtons)
        NeedsAdmin = [bool]$Scan.NeedsAdmin
    }
}

function Get-EncryptionButtons {
    $btns = @(@{ Text = 'Open Device encryption'; Action = ('open:' + $global:TK.DeviceEncryptionUri); Kind = 'outline' })
    $btns += @{ Text = 'Find a recovery key (Microsoft)'; Action = ('open:' + $global:TK.BitLockerRecoveryKeyHelp); Kind = 'outline' }
    return $btns
}

function Get-DeviceEncryptionCard($Scan) {
    $v = Get-DeviceEncryptionVerdict $Scan
    return @{
        Title = 'Device encryption'
        Level = $v.Level
        Text = (Protect-BitLockerSecretText ($v.Lines -join ' '))
        ShareText = (Protect-BitLockerSecretText ($v.ShareLines -join ' '))
        Sub = $v.Sub
        Buttons = @($v.Buttons)
        NeedsAdmin = [bool]$v.NeedsAdmin
    }
}

function Get-DeviceEncryptionRawText($Scan) {
    # Safe raw values only: counts and status words. Never keys, IDs, or protector lists.
    if (-not $Scan -or $Scan.Status -eq 'NotRead') { return 'status=not read.' }
    $vols = @($Scan.Volumes)
    $on = @($vols | Where-Object { $_.Protection -eq 'On' }).Count
    $off = @($vols | Where-Object { $_.Protection -eq 'Off' }).Count
    $prog = @($vols | Where-Object { $_.Protection -eq 'InProgress' }).Count
    $unk = @($vols | Where-Object { $_.Protection -eq 'Unknown' }).Count
    $sys = @($vols | Where-Object { $_.VolumeType -eq 'OperatingSystem' -or $_.Drive -eq 'system' } | Select-Object -First 1)
    $sysState = $(if ($sys) { [string]$sys.Protection } else { 'not listed' })
    $t = 'source=' + [string]$Scan.Source + ', system=' + $sysState + ', volumes=' + $vols.Count + ', on=' + $on + ', off=' + $off + ', in progress=' + $prog + ', unknown=' + $unk + '.'
    return (Protect-BitLockerSecretText $t)
}

function Show-DeviceEncryptionText {
    Write-Title 'Device encryption'
    $s = Get-DeviceEncryptionScan
    $v = Get-DeviceEncryptionVerdict $s
    foreach ($l in @($v.Lines)) { Write-Info $l }
    if ($v.Sub) { Write-Info $v.Sub }
    if ((Test-Path -LiteralPath 'function:Read-YesNo') -and (Read-YesNo 'Open Device encryption settings?' $false)) {
        try { Start-Process $global:TK.DeviceEncryptionUri | Out-Null } catch { }
    }
}

function New-DeviceEncryptionSample([string]$Kind) {
    $on = [pscustomobject]@{ Drive = 'system'; VolumeType = 'OperatingSystem'; Protection = 'On' }
    $off = [pscustomobject]@{ Drive = 'system'; VolumeType = 'OperatingSystem'; Protection = 'Off' }
    $dataOff = [pscustomobject]@{ Drive = 'data'; VolumeType = 'Data'; Protection = 'Off' }
    switch ($Kind) {
        'off' { return [pscustomobject]@{ Status = 'OK'; Source = 'sample'; Volumes = @($off, $dataOff); NeedsAdmin = $false; Available = $true; Message = ''; TakenAt = '' } }
        'none' { return [pscustomobject]@{ Status = 'OK'; Source = 'sample'; Volumes = @(); NeedsAdmin = $false; Available = $false; Message = 'not available'; TakenAt = '' } }
        'notread' { return [pscustomobject]@{ Status = 'NotRead'; Source = ''; Volumes = @(); NeedsAdmin = $false; Available = $null; Message = 'not read'; TakenAt = '' } }
        default { return [pscustomobject]@{ Status = 'OK'; Source = 'sample'; Volumes = @($on, $dataOff); NeedsAdmin = $false; Available = $true; Message = ''; TakenAt = '' } }
    }
}


# ---------------------------------------------------------------------
#  2.6 health cards
# ---------------------------------------------------------------------
function Get-V260RawText([string]$Kind, $Scan) {
    try {
        switch ($Kind) {
            'restartable' { return ('setting=' + $(if ($Scan) { [string]$Scan.SettingStatus } else { 'not read' }) + '.') }
            'encryption'  { return (Get-DeviceEncryptionRawText $Scan) }
            'camera'      {
                if (-not $Scan -or $Scan.Status -eq 'NotRead') { return 'status=not read.' }
                $n = @($Scan.Devices).Count
                $prob = @($Scan.Devices | Where-Object { $null -ne $_.ProblemCode -and [int]$_.ProblemCode -ne 0 -and [int]$_.ProblemCode -ne 22 }).Count
                return ('status=' + [string]$Scan.Status + ', devices=' + $n + ', problem codes=' + $prob + '.')
            }
        }
    } catch { return 'not read' }
    return 'not read'
}

function Get-V260HealthCards($S, [bool]$Detailed = $false) {
    $cards = @()
    if (-not $S) { return $cards }
    $pairs = @()
    if ($null -ne $S.PSObject.Properties['RestartableApps'] -and (Get-Command Get-RestartableAppsCard -ErrorAction SilentlyContinue)) {
        $pairs += ,@((Get-RestartableAppsCard $S.RestartableApps), 'restartable', $S.RestartableApps)
    }
    if ($null -ne $S.PSObject.Properties['DeviceEncryption'] -and (Get-Command Get-DeviceEncryptionCard -ErrorAction SilentlyContinue)) {
        $pairs += ,@((Get-DeviceEncryptionCard $S.DeviceEncryption), 'encryption', $S.DeviceEncryption)
    }
    if ($null -ne $S.PSObject.Properties['Camera'] -and (Get-Command Get-CameraCard -ErrorAction SilentlyContinue)) {
        $pairs += ,@((Get-CameraCard $S.Camera), 'camera', $S.Camera)
    }
    foreach ($p in $pairs) {
        $c = $p[0]; if (-not $c) { continue }
        if ($Detailed) {
            $raw = Get-V260RawText $p[1] $p[2]
            if ($p[1] -eq 'encryption') { $raw = Protect-BitLockerSecretText $raw }
            $c.Sub = (([string]$c.Sub).TrimEnd() + "`n" + 'Raw values: ' + $raw)
        }
        $cards += $c
    }
    return $cards
}
