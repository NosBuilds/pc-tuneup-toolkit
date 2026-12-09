#  BackupSignin.ps1 - 2.8.0 batch 1. Built-in Windows tools only.
#  Backup status: File History via official IFhConfigMgr read APIs only.
#  Never start a backup, pick a drive, or call write methods.
#  Windows activation: offline SoftwareLicensingProduct LicenseStatus only.
#  Never slmgr, never Activate, never show a product key, partial key,
#  Installation ID, or Confirmation ID.
#  Sign-in and built-in remote access: AutoAdminLogon, EnableLUA, and
#  fDenyTSConnections from the registry only. Never read, show, or log
#  the automatic-sign-in password. No firewall API, no listening sockets.

$global:TK.BackupSettingsUri = 'ms-settings:backup'
$global:TK.FileHistoryApp = 'filehistory.exe'
$global:TK.FileHistoryHelp = 'https://support.microsoft.com/en-us/windows/experience/backup-recovery/backup-and-restore-with-file-history'
$global:TK.WindowsBackupHelp = 'https://support.microsoft.com/en-us/windows/experience/backup-recovery/back-up-and-restore-with-windows-backup'
$global:TK.TempProfileHelp = 'https://support.microsoft.com/en-us/windows/security/identity-signin/we-can-t-sign-in-to-your-account-error-message'
$global:TK.ActivationUri = 'ms-settings:activation'
$global:TK.ActivationHelp = 'https://support.microsoft.com/en-us/windows/activation/activate-windows'
$global:TK.RemoteDesktopUri = 'ms-settings:remotedesktop'
$global:TK.RemoteDesktopHelp = 'https://support.microsoft.com/en-us/windows/experience/connectivity-networking/how-to-use-remote-desktop'
$global:TK.UacSettingsApp = 'UserAccountControlSettings.exe'
$global:TK.UacHelp = 'https://support.microsoft.com/en-us/windows/security/user-account-control-settings'
$global:TK.NetplwizApp = 'netplwiz.exe'
$global:TK.WindowsLicenseAppId = '55c92734-d682-4d71-983e-d6ec3f16059f'


# ---------------------------------------------------------------------
#  File History COM reader (IFhConfigMgr / IFhTarget, official vtable)
#  Write methods exist only so the vtable layout matches the SDK header.
#  The helper below never calls them.
# ---------------------------------------------------------------------
function Initialize-FileHistoryReader {
    if ('Pctk.FileHistory.Reader' -as [type]) { return $true }
    $cs = @'
using System;
using System.Collections;
using System.Runtime.InteropServices;

namespace Pctk.FileHistory
{
    [ComImport, Guid("D87965FD-2BAD-4657-BD3B-9567EB300CED"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFhTarget
    {
        void GetStringProperty(int propertyType, [MarshalAs(UnmanagedType.BStr)] out string propertyValue);
        void GetNumericalProperty(int propertyType, out ulong propertyValue);
    }

    [ComImport, Guid("6A5FEA5B-BF8F-4EE5-B8C3-44D8A0D7331C"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFhConfigMgr
    {
        void LoadConfiguration();
        void CreateDefaultConfiguration(int overwriteIfExists); // vtable only; never called
        void SaveConfiguration(); // vtable only; never called
        void AddRemoveExcludeRule(int add, int category, [MarshalAs(UnmanagedType.BStr)] string item); // vtable only; never called
        void GetIncludeExcludeRules(int include, int category, out object iterator);
        void GetLocalPolicy(int localPolicyType, out ulong policyValue);
        void SetLocalPolicy(int localPolicyType, ulong policyValue); // vtable only; never called
        void GetBackupStatus(out int backupStatus);
        void SetBackupStatus(int backupStatus); // vtable only; never called
        void GetDefaultTarget(out IFhTarget defaultTarget);
        void ValidateTarget([MarshalAs(UnmanagedType.BStr)] string targetUrl, out int validationResult);
        void ProvisionAndSetNewTarget([MarshalAs(UnmanagedType.BStr)] string targetUrl, [MarshalAs(UnmanagedType.BStr)] string targetName); // vtable only; never called
        void ChangeDefaultTargetRecommendation(int recommend); // vtable only; never called
        void QueryProtectionStatus(out uint protectionState, [MarshalAs(UnmanagedType.BStr)] out string protectedUntilTime);
    }

    [ComImport, Guid("ED43BB3C-09E9-498a-9DF6-2177244C6DB4")]
    internal class FhConfigMgr { }

    public static class Reader
    {
        // FH_TARGET_NAME = 0, FH_TARGET_DRIVE_TYPE = 2. Never request FH_TARGET_URL (1).
        public static IDictionary Read()
        {
            Hashtable r = new Hashtable();
            r["ApiAvailable"] = false;
            r["Loaded"] = false;
            r["BackupStatus"] = -1;
            r["ProtectionState"] = -1;
            r["ProtectedUntil"] = "";
            r["TargetAssigned"] = false;
            r["TargetName"] = "";
            r["TargetDriveType"] = -1L;
            IFhConfigMgr mgr = null;
            try
            {
                mgr = (IFhConfigMgr)new FhConfigMgr();
                r["ApiAvailable"] = true;
            }
            catch (Exception ex)
            {
                r["Error"] = ex.GetType().Name;
                return r;
            }
            try
            {
                mgr.LoadConfiguration();
                r["Loaded"] = true;
            }
            catch (Exception ex)
            {
                r["Error"] = ex.GetType().Name;
                return r;
            }
            try
            {
                int st;
                mgr.GetBackupStatus(out st);
                r["BackupStatus"] = st;
            }
            catch { }
            try
            {
                uint state;
                string until;
                mgr.QueryProtectionStatus(out state, out until);
                r["ProtectionState"] = unchecked((int)state);
                r["ProtectedUntil"] = until == null ? "" : until;
            }
            catch { }
            try
            {
                IFhTarget target;
                mgr.GetDefaultTarget(out target);
                if (target != null)
                {
                    r["TargetAssigned"] = true;
                    try
                    {
                        string name;
                        target.GetStringProperty(0, out name);
                        r["TargetName"] = name == null ? "" : name;
                    }
                    catch { }
                    try
                    {
                        ulong dt;
                        target.GetNumericalProperty(2, out dt);
                        r["TargetDriveType"] = unchecked((long)dt);
                    }
                    catch { }
                    try { Marshal.ReleaseComObject(target); } catch { }
                }
            }
            catch { }
            try { Marshal.ReleaseComObject(mgr); } catch { }
            return r;
        }
    }
}
'@
    try {
        Add-Type -TypeDefinition $cs -Language CSharp -ErrorAction Stop | Out-Null
        return [bool]('Pctk.FileHistory.Reader' -as [type])
    } catch {
        return $false
    }
}

function Get-FileHistoryScan {
    $taken = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $r = [pscustomobject]@{
        Status           = 'NotRead'
        ApiAvailable     = $false
        Loaded           = $false
        BackupStatus     = $null
        BackupKind       = 'Unknown'
        ProtectionState  = $null
        ProtectionKind   = 'Unknown'
        ProtectionRunning = $false
        ProtectedUntil   = ''
        ProtectedUntilReported = $false
        TargetAssigned   = $false
        TargetName       = ''
        TargetDriveType  = ''
        TakenAt          = $taken
    }
    if (-not (Initialize-FileHistoryReader)) { return $r }
    $raw = $null
    try { $raw = [Pctk.FileHistory.Reader]::Read() } catch { return $r }
    if (-not $raw) { return $r }
    $r.ApiAvailable = [bool]$raw['ApiAvailable']
    $r.Loaded = [bool]$raw['Loaded']
    if (-not $r.ApiAvailable -or -not $r.Loaded) { return $r }

    $bs = [int]$raw['BackupStatus']
    if ($bs -ge 0) {
        $r.BackupStatus = $bs
        $r.BackupKind = switch ($bs) {
            0 { 'Disabled' }
            1 { 'DisabledByPolicy' }
            2 { 'Enabled' }
            3 { 'Rehydrating' }
            default { 'Unknown' }
        }
    }

    $ps = [int]$raw['ProtectionState']
    if ($ps -ge 0) {
        $r.ProtectionState = $ps
        $r.ProtectionRunning = [bool]($ps -band 0x100)
        $kindCode = ($ps -band 0xFF)
        $r.ProtectionKind = switch ($kindCode) {
            0x00 { 'NotTracked' }
            0x01 { 'Off' }
            0x02 { 'DisabledByPolicy' }
            0x03 { 'FatalConfig' }
            0x0E { 'TargetAccessDenied' }
            0x0F { 'TargetVolumeDirty' }
            0x10 { 'TargetFullRetentionMax' }
            0x11 { 'TargetFull' }
            0x12 { 'StagingFull' }
            0x13 { 'TargetLowSpaceRetentionMax' }
            0x14 { 'TargetLowSpace' }
            0x15 { 'TargetAbsent' }
            0x16 { 'TooMuchBehind' }
            0xFF { 'NoError' }
            default { 'Unknown' }
        }
    }

    $until = [string]$raw['ProtectedUntil']
    if ($until) {
        $r.ProtectedUntil = $until
        $r.ProtectedUntilReported = $true
    }
    $r.TargetAssigned = [bool]$raw['TargetAssigned']
    $r.TargetName = [string]$raw['TargetName']
    $dt = [int64]$raw['TargetDriveType']
    $r.TargetDriveType = switch ($dt) {
        2 { 'removable' }
        3 { 'fixed' }
        4 { 'network' }
        default { '' }
    }
    $r.Status = 'OK'
    return $r
}

function Get-FileHistoryProtectionLine($Scan) {
    if (-not $Scan -or $Scan.Status -ne 'OK') { return $null }
    $k = [string]$Scan.ProtectionKind
    switch ($k) {
        'Off' { return 'File History is off. Windows is not keeping backup copies of your documents, pictures, and Desktop on an external drive or network folder.' }
        'DisabledByPolicy' { return 'File History is turned off by a policy on this PC, so files are not being backed up that way.' }
        'FatalConfig' { return 'File History has a configuration problem, so files are not being backed up that way.' }
        'TargetAccessDenied' { return 'File History is on, but the backup drive is not writable, so new copies are not being saved.' }
        'TargetVolumeDirty' { return 'File History is on, but the backup drive needs a check for file system errors before new copies can be saved.' }
        'TargetFullRetentionMax' { return 'File History is on, but the backup drive is full, so protection is limited.' }
        'TargetFull' { return 'File History is on, but the backup drive is full, so protection is limited.' }
        'StagingFull' { return 'File History is on, but its temporary cache on this PC is full, so protection may be limited.' }
        'TargetLowSpaceRetentionMax' { return 'File History is on, but the backup drive is low on space.' }
        'TargetLowSpace' { return 'File History is on, but the backup drive is low on space.' }
        'TargetAbsent' { return 'File History is on, but the backup drive has been missing, so protection may be limited.' }
        'TooMuchBehind' { return 'File History is on, but it has fallen behind on copies.' }
        'NoError' {
            if ($Scan.ProtectedUntilReported) { return ('File History is on. Your files are protected through ' + [string]$Scan.ProtectedUntil + '.') }
            return 'File History is on. Windows did not report a protection date, so that time is not read.'
        }
        default { return $null }
    }
}

function Get-FileHistoryVerdict($Scan, $OneDrive, $StorageLevel) {
    $sub = 'File History can keep backup copies of your documents, pictures, and Desktop on an external drive or network folder (Control Panel > File History, or Settings > Backup). This toolkit only reads the official status. It never turns File History on, never picks a drive, and never starts a backup. Open Windows Backup settings or File History to set it up. The OneDrive card is separate: folder backup to the cloud is not the same as File History versions on a drive.'
    $btns = @(
        @{ Text = 'Open Backup settings'; Action = ('open:' + $global:TK.BackupSettingsUri); Kind = 'outline' },
        @{ Text = 'Open File History'; Action = ('open:' + $global:TK.FileHistoryApp); Kind = 'outline' },
        @{ Text = 'File History (Microsoft)'; Action = ('open:' + $global:TK.FileHistoryHelp); Kind = 'outline' }
    )
    $odNote = 'The OneDrive card reports whether Desktop, Documents and Pictures are in OneDrive. That is folder backup to the cloud, not the same as File History versions on a drive.'
    if ($OneDrive -and $OneDrive.Status -eq 'SignedIn') {
        $inOd = @($OneDrive.Folders | Where-Object { $_ -and $_.InOneDrive })
        if ($inOd.Count -gt 0) {
            $odNote = 'Some of Desktop, Documents or Pictures are in OneDrive (see the OneDrive card). That is folder backup to the cloud, not the same as File History versions on a drive.'
        }
    }

    if (-not $Scan -or $Scan.Status -eq 'NotRead') {
        $lines = @('File History status was not read.', $odNote)
        return [pscustomobject]@{ Level = 'Unknown'; Lines = $lines; ShareLines = @('File History: not read.'); Sub = $sub; Buttons = $btns; NeedsAdmin = $false }
    }

    $line = Get-FileHistoryProtectionLine $Scan
    $level = 'Unknown'
    $kind = [string]$Scan.ProtectionKind
    $backupKind = [string]$Scan.BackupKind

    # Prefer the official protection state when Windows reported one.
    # If protection status was not reported, use GetBackupStatus only for
    # clearly reported off/on values; otherwise say not read (never guess).
    if ($line -and $kind -ne 'NotTracked' -and $kind -ne 'Unknown') {
        switch ($kind) {
            'Off' { $level = 'Look' }
            'DisabledByPolicy' { $level = 'Look' }
            'FatalConfig' { $level = 'Attention' }
            'TargetAccessDenied' { $level = 'Attention' }
            'TargetVolumeDirty' { $level = 'Attention' }
            'TargetFullRetentionMax' { $level = 'Attention' }
            'TargetFull' { $level = 'Attention' }
            'StagingFull' { $level = 'Look' }
            'TargetLowSpaceRetentionMax' { $level = 'Look' }
            'TargetLowSpace' { $level = 'Look' }
            'TargetAbsent' { $level = 'Attention' }
            'TooMuchBehind' { $level = 'Look' }
            'NoError' { $level = 'Good' }
        }
        if ($kind -eq 'Off' -and $StorageLevel -eq 'Attention') { $level = 'Attention' }
    }
    elseif ($backupKind -eq 'Disabled' -or $backupKind -eq 'DisabledByPolicy') {
        $level = 'Look'
        if ($backupKind -eq 'DisabledByPolicy') {
            $line = 'File History is turned off by a policy on this PC, so files are not being backed up that way.'
        } else {
            $line = 'File History is off. Windows is not keeping backup copies of your documents, pictures, and Desktop on an external drive or network folder.'
        }
        if ($StorageLevel -eq 'Attention') { $level = 'Attention' }
    }
    elseif ($backupKind -eq 'Enabled' -or $backupKind -eq 'Rehydrating') {
        # On, but protection status was not reported.
        $level = 'Look'
        $line = 'File History is on. Windows did not report a protection date, so that time is not read.'
        if ($backupKind -eq 'Rehydrating') { $line = 'File History is on and is catching up. Windows did not report a protection date, so that time is not read.' }
    }
    else {
        $line = 'File History status was not read.'
        $level = 'Unknown'
    }

    $share = $line
    $share = [regex]::Replace($share, [regex]::Escape([string]$Scan.TargetName), 'a backup drive') 
    if ($Scan.TargetName -and $share -eq $line) { }
    $shareLines = @($share)
    $lines = @($line, $odNote)
    return [pscustomobject]@{ Level = $level; Lines = $lines; ShareLines = $shareLines; Sub = $sub; Buttons = $btns; NeedsAdmin = $false }
}

function Get-FileHistoryCard($Scan, $OneDrive, $StorageLevel) {
    $v = Get-FileHistoryVerdict $Scan $OneDrive $StorageLevel
    return @{
        Title = 'Backup'
        Level = $v.Level
        Text = ($v.Lines -join ' ')
        ShareText = ($v.ShareLines -join ' ')
        Sub = $v.Sub
        Buttons = @($v.Buttons)
        NeedsAdmin = $false
    }
}

function Show-FileHistoryText {
    Write-Title 'Backup (File History, read-only)'
    $s = Get-FileHistoryScan
    $od = $null
    if (Get-Command Get-OneDriveScan -ErrorAction SilentlyContinue) {
        try { $od = Get-OneDriveScan -Lite } catch { }
    }
    $v = Get-FileHistoryVerdict $s $od $null
    foreach ($l in @($v.Lines)) { Write-Info $l }
    if ($v.Sub) { Write-Info $v.Sub }
    if (@($v.Buttons).Count -gt 0 -and (Test-Path -LiteralPath 'function:Read-YesNo') -and (Read-YesNo 'Open Backup settings?' $false)) {
        try { Start-Process $global:TK.BackupSettingsUri | Out-Null } catch { }
    }
}

function New-FileHistorySample([string]$Kind) {
    $base = [pscustomobject]@{
        Status = 'OK'; ApiAvailable = $true; Loaded = $true
        BackupStatus = 2; BackupKind = 'Enabled'
        ProtectionState = 0xFF; ProtectionKind = 'NoError'; ProtectionRunning = $false
        ProtectedUntil = '10/1/2026 4:00 PM'; ProtectedUntilReported = $true
        TargetAssigned = $true; TargetName = 'TEST-BACKUP'; TargetDriveType = 'removable'
        TakenAt = ''
    }
    switch ($Kind) {
        'off' {
            $base.BackupStatus = 0; $base.BackupKind = 'Disabled'
            $base.ProtectionState = 0x01; $base.ProtectionKind = 'Off'
            $base.ProtectedUntil = ''; $base.ProtectedUntilReported = $false
            $base.TargetAssigned = $false; $base.TargetName = ''; $base.TargetDriveType = ''
        }
        'policy' {
            $base.BackupStatus = 1; $base.BackupKind = 'DisabledByPolicy'
            $base.ProtectionState = 0x02; $base.ProtectionKind = 'DisabledByPolicy'
            $base.ProtectedUntil = ''; $base.ProtectedUntilReported = $false
        }
        'absent' {
            $base.ProtectionState = 0x15; $base.ProtectionKind = 'TargetAbsent'
            $base.ProtectedUntil = ''; $base.ProtectedUntilReported = $false
        }
        'full' { $base.ProtectionState = 0x11; $base.ProtectionKind = 'TargetFull'; $base.ProtectedUntil = ''; $base.ProtectedUntilReported = $false }
        'dirty' { $base.ProtectionState = 0x0F; $base.ProtectionKind = 'TargetVolumeDirty'; $base.ProtectedUntil = ''; $base.ProtectedUntilReported = $false }
        'denied' { $base.ProtectionState = 0x0E; $base.ProtectionKind = 'TargetAccessDenied'; $base.ProtectedUntil = ''; $base.ProtectedUntilReported = $false }
        'lowspace' { $base.ProtectionState = 0x14; $base.ProtectionKind = 'TargetLowSpace'; $base.ProtectedUntil = ''; $base.ProtectedUntilReported = $false }
        'fatal' { $base.ProtectionState = 0x03; $base.ProtectionKind = 'FatalConfig'; $base.ProtectedUntil = ''; $base.ProtectedUntilReported = $false }
        'notime' { $base.ProtectedUntil = ''; $base.ProtectedUntilReported = $false }
        'nottracked' {
            $base.BackupStatus = -1; $base.BackupKind = 'Unknown'
            $base.ProtectionState = 0; $base.ProtectionKind = 'NotTracked'
            $base.ProtectedUntil = ''; $base.ProtectedUntilReported = $false
            $base.TargetAssigned = $false; $base.TargetName = ''
        }
        'ononly' {
            $base.ProtectionState = $null; $base.ProtectionKind = 'Unknown'
            $base.ProtectedUntil = ''; $base.ProtectedUntilReported = $false
        }
        'notread' {
            return [pscustomobject]@{
                Status = 'NotRead'; ApiAvailable = $false; Loaded = $false
                BackupStatus = $null; BackupKind = 'Unknown'
                ProtectionState = $null; ProtectionKind = 'Unknown'; ProtectionRunning = $false
                ProtectedUntil = ''; ProtectedUntilReported = $false
                TargetAssigned = $false; TargetName = ''; TargetDriveType = ''
                TakenAt = ''
            }
        }
    }
    return $base
}


# ---------------------------------------------------------------------
#  Windows activation (status only; never keys or IDs)
# ---------------------------------------------------------------------
function Test-LooksLikeActivationSecret([string]$Text) {
    if (-not $Text) { return $false }
    if ($Text -match '(?i)\b[A-Z0-9]{5}(?:-[A-Z0-9]{5}){4}\b') { return $true }
    if ($Text -match '(?i)\b(partial product key|product key|installation id|confirmation id|partialproductkey|offlineinstallationid|productkeyid)\s*[:=]\s*\S+') { return $true }
    if ($Text -match '(?i)\bPartialProductKey\b') { return $true }
    if ($Text -match '(?i)\b(Installation ID|Confirmation ID)\b.{0,8}\d{5}') { return $true }
    return $false
}

function Protect-ActivationSecretText([string]$Text) {
    if (-not $Text) { return $Text }
    $t = [string]$Text
    $t = [regex]::Replace($t, '(?i)\b[A-Z0-9]{5}(?:-[A-Z0-9]{5}){4}\b', '[activation details hidden]')
    $t = [regex]::Replace($t, '(?i)\b(partial product key|product key|installation id|confirmation id|partialproductkey|offlineinstallationid|productkeyid)\s*[:=]\s*\S+', '[activation details hidden]')
    return $t
}

function Get-ActivationScan {
    $taken = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $r = [pscustomobject]@{
        Status = 'NotRead'
        LicenseStatus = $null
        GraceMinutes = $null
        TakenAt = $taken
    }
    try {
        # Request only non-secret properties. Never PartialProductKey,
        # ProductKeyID, OfflineInstallationId, or similar.
        $rows = @(Get-CimInstance -Namespace 'root/cimv2' -ClassName SoftwareLicensingProduct -Filter ("ApplicationID='" + $global:TK.WindowsLicenseAppId + "'") -Property LicenseStatus,GracePeriodRemaining -ErrorAction Stop)
        $picked = $null
        foreach ($row in $rows) {
            $ls = $null
            try { $ls = [int]$row.LicenseStatus } catch { continue }
            if ($ls -eq 1) { $picked = $row; break }
            if (-not $picked) { $picked = $row }
            elseif ([int]$picked.LicenseStatus -eq 0 -and $ls -ne 0) { $picked = $row }
        }
        if ($picked) {
            $r.LicenseStatus = [int]$picked.LicenseStatus
            try {
                if ($null -ne $picked.GracePeriodRemaining) { $r.GraceMinutes = [int]$picked.GracePeriodRemaining }
            } catch { }
            $r.Status = 'OK'
        }
    } catch { }
    return $r
}

function Get-ActivationGraceText($Minutes) {
    if ($null -eq $Minutes) { return '' }
    try { $m = [int]$Minutes } catch { return '' }
    if ($m -le 0) { return '' }
    $days = [int][math]::Floor($m / 1440)
    if ($days -ge 2) { return (' ' + $days + ' days remain in the grace period.') }
    if ($days -eq 1) { return ' 1 day remains in the grace period.' }
    $hours = [int][math]::Floor($m / 60)
    if ($hours -ge 2) { return (' ' + $hours + ' hours remain in the grace period.') }
    if ($hours -eq 1) { return ' 1 hour remains in the grace period.' }
    return (' ' + $m + ' minutes remain in the grace period.')
}

function Get-ActivationVerdict($Scan) {
    $sub = 'Shows whether Windows is activated on this PC, from Windows'' own license status. This toolkit never types, stores, or shows a product key, a partial product key, an Installation ID, or a Confirmation ID. It never runs slmgr and never activates Windows. Open Activation settings to activate or to enter a key there. This check stays offline.'
    $btns = @(
        @{ Text = 'Open Activation settings'; Action = ('open:' + $global:TK.ActivationUri); Kind = 'outline' },
        @{ Text = 'Activate Windows (Microsoft)'; Action = ('open:' + $global:TK.ActivationHelp); Kind = 'outline' }
    )
    if (-not $Scan -or $Scan.Status -eq 'NotRead' -or $null -eq $Scan.LicenseStatus) {
        return [pscustomobject]@{
            Level = 'Unknown'
            Lines = @('Activation status was not read.')
            ShareLines = @('Windows activation: not read.')
            Sub = $sub; Buttons = $btns; NeedsAdmin = $false
        }
    }
    $ls = [int]$Scan.LicenseStatus
    $grace = Get-ActivationGraceText $Scan.GraceMinutes
    $line = ''
    $level = 'Unknown'
    switch ($ls) {
        1 { $line = 'Windows is activated.'; $level = 'Good' }
        0 { $line = 'Windows is not activated. Some personalization and other features can be limited until it is activated.'; $level = 'Attention' }
        2 { $line = ('Windows is in a grace period and is not fully activated.' + $grace); $level = 'Attention' }
        3 { $line = ('Windows is in a grace period and is not fully activated.' + $grace); $level = 'Attention' }
        6 { $line = ('Windows is in a grace period and is not fully activated.' + $grace); $level = 'Attention' }
        4 { $line = 'Windows says this copy needs attention before it is fully activated.'; $level = 'Attention' }
        5 { $line = 'Windows says this copy needs attention before it is fully activated.'; $level = 'Attention' }
        default { $line = 'Activation status was not read.'; $level = 'Unknown' }
    }
    $line = Protect-ActivationSecretText $line
    return [pscustomobject]@{
        Level = $level
        Lines = @($line)
        ShareLines = @($line)
        Sub = $sub; Buttons = $btns; NeedsAdmin = $false
    }
}

function Get-ActivationCard($Scan) {
    $v = Get-ActivationVerdict $Scan
    $text = Protect-ActivationSecretText ($v.Lines -join ' ')
    $share = Protect-ActivationSecretText ($v.ShareLines -join ' ')
    $sub = Protect-ActivationSecretText $v.Sub
    return @{
        Title = 'Windows activation'
        Level = $v.Level
        Text = $text
        ShareText = $share
        Sub = $sub
        Buttons = @($v.Buttons)
        NeedsAdmin = $false
    }
}

function Get-ActivationRawText($Scan) {
    if (-not $Scan -or $Scan.Status -eq 'NotRead' -or $null -eq $Scan.LicenseStatus) { return 'status=not read.' }
    $t = 'licenseStatus=' + [int]$Scan.LicenseStatus
    if ($null -ne $Scan.GraceMinutes) { $t += ', graceMinutes=' + [int]$Scan.GraceMinutes }
    return (Protect-ActivationSecretText $t)
}

function Show-ActivationText {
    Write-Title 'Windows activation (read-only)'
    $s = Get-ActivationScan
    $v = Get-ActivationVerdict $s
    foreach ($l in @($v.Lines)) { Write-Info (Protect-ActivationSecretText $l) }
    if ($v.Sub) { Write-Info $v.Sub }
    if (@($v.Buttons).Count -gt 0 -and (Test-Path -LiteralPath 'function:Read-YesNo') -and (Read-YesNo 'Open Activation settings?' $false)) {
        try { Start-Process $global:TK.ActivationUri | Out-Null } catch { }
    }
}

function New-ActivationSample([string]$Kind) {
    switch ($Kind) {
        'notread' { return [pscustomobject]@{ Status = 'NotRead'; LicenseStatus = $null; GraceMinutes = $null; TakenAt = '' } }
        'unlicensed' { return [pscustomobject]@{ Status = 'OK'; LicenseStatus = 0; GraceMinutes = $null; TakenAt = '' } }
        'grace' { return [pscustomobject]@{ Status = 'OK'; LicenseStatus = 2; GraceMinutes = 14400; TakenAt = '' } }
        'oot' { return [pscustomobject]@{ Status = 'OK'; LicenseStatus = 3; GraceMinutes = 2880; TakenAt = '' } }
        'nongenuine' { return [pscustomobject]@{ Status = 'OK'; LicenseStatus = 4; GraceMinutes = $null; TakenAt = '' } }
        'notification' { return [pscustomobject]@{ Status = 'OK'; LicenseStatus = 5; GraceMinutes = $null; TakenAt = '' } }
        'extended' { return [pscustomobject]@{ Status = 'OK'; LicenseStatus = 6; GraceMinutes = 720; TakenAt = '' } }
        default { return [pscustomobject]@{ Status = 'OK'; LicenseStatus = 1; GraceMinutes = $null; TakenAt = '' } }
    }
}


# ---------------------------------------------------------------------
#  Sign-in and built-in remote access (registry / service reads only)
# ---------------------------------------------------------------------
function Test-IsWindowsHomeEdition([string]$EditionId, [string]$ProductName, [string]$Caption) {
    $ed = [string]$EditionId
    if ($ed -match '^(Core|CoreN|CoreSingleLanguage|CoreCountrySpecific)$') { return $true }
    $hay = (($ProductName + ' ' + $Caption))
    if ($hay -match '(?i)\bHome\b' -and $hay -notmatch '(?i)Home Server') { return $true }
    return $false
}

function Get-RegistryValuePresence([string]$Path, [string]$Name) {
    # Returns 'present', 'absent', or 'notread'. Never returns the value data.
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return 'absent' }
        $key = Get-Item -LiteralPath $Path -ErrorAction Stop
        try {
            $names = @($key.GetValueNames())
            if ($names -contains $Name) { return 'present' }
            return 'absent'
        } finally {
            try { $key.Close() } catch { }
            try { $key.Dispose() } catch { }
        }
    } catch {
        return 'notread'
    }
}

function Get-RegistryScalar([string]$Path, [string]$Name) {
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return $null }
        $p = Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop
        return $p.$Name
    } catch {
        return $null
    }
}

function Test-RegistryNameExists([string]$Path) {
    try { return [bool](Test-Path -LiteralPath $Path) } catch { return $false }
}

function Get-SignInAccessScan {
    $taken = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $r = [pscustomobject]@{
        Status = 'OK'
        AutoLogon = $null
        AutoLogonPasswordPresent = $null
        UacEnabled = $null
        RdpAccepts = $null
        RdpHomeEdition = $false
        RdpPolicyPresent = $false
        EditionId = ''
        ProductName = ''
        TakenAt = $taken
    }
    $winlogon = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    $uacPath = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
    $rdpPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
    $rdpPolicy = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
    $cv = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'

    try {
        $ed = Get-RegistryScalar $cv 'EditionID'
        $pn = Get-RegistryScalar $cv 'ProductName'
        if ($null -ne $ed) { $r.EditionId = [string]$ed }
        if ($null -ne $pn) { $r.ProductName = [string]$pn }
        $r.RdpHomeEdition = Test-IsWindowsHomeEdition $r.EditionId $r.ProductName ''
    } catch { }

    try {
        $al = Get-RegistryScalar $winlogon 'AutoAdminLogon'
        if ($null -eq $al) { $r.AutoLogon = $false }
        else { $r.AutoLogon = ([string]$al -eq '1') }
        $pwState = Get-RegistryValuePresence $winlogon 'DefaultPassword'
        if ($pwState -eq 'present') { $r.AutoLogonPasswordPresent = $true }
        elseif ($pwState -eq 'absent') { $r.AutoLogonPasswordPresent = $false }
        else { $r.AutoLogonPasswordPresent = $null }
    } catch {
        $r.AutoLogon = $null
    }

    try {
        if (Test-RegistryNameExists $uacPath) {
            $lua = Get-RegistryScalar $uacPath 'EnableLUA'
            if ($null -eq $lua) { $r.UacEnabled = $true }
            else { $r.UacEnabled = -not ([string]$lua -eq '0') }
        } else {
            $r.UacEnabled = $null
        }
    } catch {
        $r.UacEnabled = $null
    }

    # Registry only. Do not call firewall cmdlets, netsh, or open sockets.
    try {
        $policyVal = $null
        if (Test-RegistryNameExists $rdpPolicy) {
            $policyVal = Get-RegistryScalar $rdpPolicy 'fDenyTSConnections'
            if ($null -ne $policyVal) { $r.RdpPolicyPresent = $true }
        }
        $machineVal = Get-RegistryScalar $rdpPath 'fDenyTSConnections'
        $use = $null
        if ($null -ne $policyVal) { $use = $policyVal }
        elseif ($null -ne $machineVal) { $use = $machineVal }
        if ($null -eq $use) { $r.RdpAccepts = $null }
        else { $r.RdpAccepts = ([string]$use -eq '0') }
    } catch {
        $r.RdpAccepts = $null
    }

    if ($null -eq $r.AutoLogon -and $null -eq $r.UacEnabled -and $null -eq $r.RdpAccepts) { $r.Status = 'NotRead' }
    return $r
}

function Get-SignInAccessVerdict($Scan) {
    $sub = 'This card reports built-in Windows sign-in and Remote Desktop settings only. It never changes them. It never reads, shows, or stores the automatic-sign-in password. Open the official Windows pages to review or change a setting. Remote Desktop on Windows Home is not an error: that edition cannot accept Remote Desktop connections.'
    $btns = @(
        @{ Text = 'Open User Accounts'; Action = ('open:' + $global:TK.NetplwizApp); Kind = 'outline' },
        @{ Text = 'Open User Account Control settings'; Action = ('open:' + $global:TK.UacSettingsApp); Kind = 'outline' },
        @{ Text = 'Open Remote Desktop settings'; Action = ('open:' + $global:TK.RemoteDesktopUri); Kind = 'outline' }
    )
    if (-not $Scan -or $Scan.Status -eq 'NotRead') {
        return [pscustomobject]@{
            Level = 'Unknown'
            Lines = @('Sign-in and Remote Desktop settings were not read.')
            ShareLines = @('Sign-in and Remote Desktop: not read.')
            Sub = $sub; Buttons = $btns; NeedsAdmin = $false
        }
    }

    $rank = @{ Attention = 0; Look = 1; Unknown = 2; Info = 3; Good = 4 }
    $level = 'Good'
    $lines = @()
    $share = @()

    if ($null -eq $Scan.AutoLogon) {
        $lines += 'Whether Windows is set to sign in automatically was not read.'
        $share += 'Automatic sign-in: not read.'
        $level = 'Unknown'
    } elseif ($Scan.AutoLogon) {
        $lines += 'Windows is set to sign in automatically, so this PC does not ask for a password at the sign-in screen. Microsoft says the saved sign-in password may be stored in a form other accounts can read. This toolkit never reads or shows that password. Open User Accounts to require a password at sign-in.'
        $share += 'Windows is set to sign in automatically. This toolkit never reads or shows the saved password.'
        $level = 'Attention'
    } else {
        $lines += 'Automatic sign-in is off.'
        $share += 'Automatic sign-in is off.'
    }

    if ($null -eq $Scan.UacEnabled) {
        $lines += 'Whether User Account Control is on was not read.'
        $share += 'User Account Control: not read.'
        if ($rank[$level] -gt $rank['Unknown']) { $level = 'Unknown' }
    } elseif (-not $Scan.UacEnabled) {
        $lines += 'User Account Control is off, so Windows will not ask before apps make changes to this PC. Microsoft says this reduces the security of Windows. Open User Account Control settings to turn it back on.'
        $share += 'User Account Control is off.'
        $level = 'Attention'
    } else {
        $lines += 'User Account Control is on.'
        $share += 'User Account Control is on.'
    }

    if ($Scan.RdpHomeEdition) {
        $lines += 'This edition of Windows cannot accept Remote Desktop connections.'
        $share += 'This edition of Windows cannot accept Remote Desktop connections.'
        if ($level -eq 'Good') { $level = 'Info' }
    } elseif ($null -eq $Scan.RdpAccepts) {
        $lines += 'Whether Remote Desktop is accepting connections was not read.'
        $share += 'Remote Desktop: not read.'
        if ($rank[$level] -gt $rank['Unknown']) { $level = 'Unknown' }
    } elseif ($Scan.RdpAccepts) {
        $lines += 'Remote Desktop is on, so this PC can be controlled from another device on the network. Open Remote Desktop settings if you were not expecting that.'
        $share += 'Remote Desktop is on.'
        if ($rank[$level] -gt $rank['Look']) { $level = 'Look' }
    } else {
        $lines += 'Remote Desktop is not accepting connections.'
        $share += 'Remote Desktop is not accepting connections.'
    }

    # A missing part must not make the whole card look fine.
    if ($level -eq 'Good') {
        $okAuto = ($null -ne $Scan.AutoLogon -and -not $Scan.AutoLogon)
        $okUac = ($null -ne $Scan.UacEnabled -and $Scan.UacEnabled)
        $okRdp = ($Scan.RdpHomeEdition -or ($null -ne $Scan.RdpAccepts -and -not $Scan.RdpAccepts))
        if (-not ($okAuto -and $okUac -and $okRdp)) { $level = 'Unknown' }
    }
    if ($level -eq 'Good') {
        $lines = @('Automatic sign-in is off, User Account Control is on, and Remote Desktop is not accepting connections.')
        $share = @($lines[0])
    } elseif ($level -eq 'Info' -and $Scan.RdpHomeEdition -and ($null -ne $Scan.AutoLogon -and -not $Scan.AutoLogon) -and ($null -ne $Scan.UacEnabled -and $Scan.UacEnabled)) {
        $lines = @('Automatic sign-in is off and User Account Control is on. This edition of Windows cannot accept Remote Desktop connections.')
        $share = @($lines[0])
    }

    return [pscustomobject]@{ Level = $level; Lines = $lines; ShareLines = $share; Sub = $sub; Buttons = $btns; NeedsAdmin = $false }
}

function Get-SignInAccessCard($Scan) {
    $v = Get-SignInAccessVerdict $Scan
    return @{
        Title = 'Sign-in and Remote Desktop'
        Level = $v.Level
        Text = ($v.Lines -join ' ')
        ShareText = ($v.ShareLines -join ' ')
        Sub = $v.Sub
        Buttons = @($v.Buttons)
        NeedsAdmin = $false
    }
}

function Get-SignInAccessRawText($Scan) {
    if (-not $Scan -or $Scan.Status -eq 'NotRead') { return 'status=not read.' }
    $al = 'not read'; if ($null -ne $Scan.AutoLogon) { $al = $(if ($Scan.AutoLogon) { 'on' } else { 'off' }) }
    $uac = 'not read'; if ($null -ne $Scan.UacEnabled) { $uac = $(if ($Scan.UacEnabled) { 'on' } else { 'off' }) }
    $rdp = 'not read'
    if ($Scan.RdpHomeEdition) { $rdp = 'home edition (cannot host)' }
    elseif ($null -ne $Scan.RdpAccepts) { $rdp = $(if ($Scan.RdpAccepts) { 'accepting' } else { 'not accepting' }) }
    return ('autoSignIn=' + $al + ', uac=' + $uac + ', remoteDesktop=' + $rdp + '.')
}

function Show-SignInAccessText {
    Write-Title 'Sign-in and Remote Desktop (read-only)'
    $s = Get-SignInAccessScan
    $v = Get-SignInAccessVerdict $s
    foreach ($l in @($v.Lines)) { Write-Info $l }
    if ($v.Sub) { Write-Info $v.Sub }
}

function New-SignInAccessSample([string]$Kind) {
    $ok = [pscustomobject]@{
        Status = 'OK'; AutoLogon = $false; AutoLogonPasswordPresent = $false
        UacEnabled = $true; RdpAccepts = $false; RdpHomeEdition = $false
        RdpPolicyPresent = $false; EditionId = 'Professional'; ProductName = 'Windows 10 Pro'; TakenAt = ''
    }
    switch ($Kind) {
        'notread' { return [pscustomobject]@{ Status = 'NotRead'; AutoLogon = $null; AutoLogonPasswordPresent = $null; UacEnabled = $null; RdpAccepts = $null; RdpHomeEdition = $false; RdpPolicyPresent = $false; EditionId = ''; ProductName = ''; TakenAt = '' } }
        'autologon' { $ok.AutoLogon = $true; $ok.AutoLogonPasswordPresent = $true; return $ok }
        'uacoff' { $ok.UacEnabled = $false; return $ok }
        'rdpon' { $ok.RdpAccepts = $true; return $ok }
        'home' { $ok.RdpHomeEdition = $true; $ok.RdpAccepts = $null; $ok.EditionId = 'Core'; $ok.ProductName = 'Windows 10 Home'; return $ok }
        'rdpunknown' { $ok.RdpAccepts = $null; return $ok }
        'allbad' { $ok.AutoLogon = $true; $ok.AutoLogonPasswordPresent = $true; $ok.UacEnabled = $false; $ok.RdpAccepts = $true; return $ok }
        default { return $ok }
    }
}


# ---------------------------------------------------------------------
#  2.8 health cards
# ---------------------------------------------------------------------
function Get-V280StorageLevel($S) {
    if (-not $S) { return '' }
    if ($S.Health) {
        $row = @($S.Health | Where-Object { [string]$_.Area -eq 'Drive health' }) | Select-Object -First 1
        if ($row) { return [string]$row.Level }
    }
    return ''
}

function Get-V280RawText([string]$Kind, $Scan) {
    try {
        switch ($Kind) {
            'backup' {
                if (-not $Scan -or $Scan.Status -eq 'NotRead') { return 'status=not read.' }
                $t = 'backupKind=' + [string]$Scan.BackupKind + ', protectionKind=' + [string]$Scan.ProtectionKind
                if ($Scan.ProtectedUntilReported) { $t += ', protectedUntil=' + [string]$Scan.ProtectedUntil }
                else { $t += ', protectedUntil=not read' }
                if ($Scan.TargetDriveType) { $t += ', targetDriveType=' + [string]$Scan.TargetDriveType }
                # Never include the target name or a path in raw values (share-safe).
                return $t + '.'
            }
            'activation' { return (Get-ActivationRawText $Scan) }
            'signin' { return (Get-SignInAccessRawText $Scan) }
        }
    } catch { return 'not read' }
    return 'not read'
}

function Get-V280HealthCards($S, [bool]$Detailed = $false) {
    $cards = @()
    if (-not $S) { return $cards }
    $storage = Get-V280StorageLevel $S
    $pairs = @()
    if ($null -ne $S.PSObject.Properties['FileHistory'] -and (Get-Command Get-FileHistoryCard -ErrorAction SilentlyContinue)) {
        $od = $null
        if ($null -ne $S.PSObject.Properties['OneDrive']) { $od = $S.OneDrive }
        $pairs += ,@((Get-FileHistoryCard $S.FileHistory $od $storage), 'backup', $S.FileHistory)
    }
    if ($null -ne $S.PSObject.Properties['Activation'] -and (Get-Command Get-ActivationCard -ErrorAction SilentlyContinue)) {
        $pairs += ,@((Get-ActivationCard $S.Activation), 'activation', $S.Activation)
    }
    if ($null -ne $S.PSObject.Properties['SignInAccess'] -and (Get-Command Get-SignInAccessCard -ErrorAction SilentlyContinue)) {
        $pairs += ,@((Get-SignInAccessCard $S.SignInAccess), 'signin', $S.SignInAccess)
    }
    foreach ($p in $pairs) {
        $c = $p[0]; if (-not $c) { continue }
        if ($Detailed) {
            $raw = Get-V280RawText $p[1] $p[2]
            if ($p[1] -eq 'activation') { $raw = Protect-ActivationSecretText $raw }
            $c.Sub = (([string]$c.Sub).TrimEnd() + "`n" + 'Raw values: ' + $raw)
        }
        $cards += $c
    }
    return $cards
}


# =====================================================================
#  3.3.0: Temporary Windows profile (report-only)
#  Detect only. Never edit ProfileList, never rename or delete SID keys,
#  never disable Defender, never create or delete accounts.
# =====================================================================
$global:TK.TempProfileStatusTemporary = 1

function Get-TempProfileCurrentSid {
    try { return [string][System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value } catch { return '' }
}

function ConvertFrom-TempProfileEvent($LogEvent) {
    $msg = ''
    try { $msg = [string]$LogEvent.Message } catch { }
    if ($msg.Length -gt 240) { $msg = $msg.Substring(0, 240) }
    return [pscustomobject]@{ Id = [int]$LogEvent.Id; Time = $LogEvent.TimeCreated; Message = $msg.Trim() }
}

function Read-TempProfileEvents([int]$Days = 0) {
    if ($Days -lt 1) {
        try { $Days = [int]$global:TK.TempProfileEventDays } catch { $Days = 14 }
        if ($Days -lt 1) { $Days = 14 }
    }
    $ms = [int64]$Days * 86400000
    $xp = "*[System[Provider[@Name='Microsoft-Windows-User Profiles Service'] and (EventID=1511 or EventID=1515 or EventID=1500 or EventID=1502 or EventID=1508 or EventID=1509) and TimeCreated[timediff(@SystemTime) <= $ms]]]"
    try {
        $ev = @(Get-WinEvent -LogName Application -FilterXPath $xp -MaxEvents 80 -ErrorAction Stop)
        return [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @($ev | ForEach-Object { ConvertFrom-TempProfileEvent $_ }) }
    } catch {
        if (Get-Command Test-RelNoEvents -ErrorAction SilentlyContinue) {
            if (Test-RelNoEvents $_) { return [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @() } }
        }
        $m = ''
        try { if (Get-Command Get-SafeErrorLine -ErrorAction SilentlyContinue) { $m = Get-SafeErrorLine $_ } else { $m = [string]$_.Exception.Message } } catch { $m = 'not read' }
        $st = 'Error'
        try { if ((Get-Command Test-DeniedText -ErrorAction SilentlyContinue) -and (Test-DeniedText $m)) { $st = 'NeedsAdmin' } } catch { }
        return [pscustomobject]@{ Status = $st; Message = $m; Events = @() }
    }
}

function Get-TempProfileScan {
    $sid = Get-TempProfileCurrentSid
    $localPath = ''
    $loaded = $null
    $rawStatus = $null
    $currentTemp = $false
    $wmiStatus = 'NotRead'
    $wmiMessage = ''
    if ($sid) {
        try {
            $filter = "SID='$sid'"
            $prof = @(Get-CimInstance -ClassName Win32_UserProfile -Filter $filter -ErrorAction Stop | Select-Object -First 1)
            if ($prof) {
                $wmiStatus = 'OK'
                try { $localPath = [string]$prof.LocalPath } catch { }
                try { $loaded = [bool]$prof.Loaded } catch { }
                try { $rawStatus = [uint32]$prof.Status } catch { }
                if ($null -ne $rawStatus -and (($rawStatus -band $global:TK.TempProfileStatusTemporary) -eq $global:TK.TempProfileStatusTemporary)) {
                    $currentTemp = $true
                }
            } else {
                $wmiStatus = 'Missing'
                $wmiMessage = 'No Win32_UserProfile row was returned for this sign-in.'
            }
        } catch {
            $wmiMessage = ''
            try { if (Get-Command Get-SafeErrorLine -ErrorAction SilentlyContinue) { $wmiMessage = Get-SafeErrorLine $_ } else { $wmiMessage = [string]$_.Exception.Message } } catch { $wmiMessage = 'not read' }
        }
    } else {
        $wmiMessage = 'The current account SID was not read.'
    }
    if (-not $currentTemp -and ($localPath -like '*\Users\TEMP' -or $localPath -like '*\Users\TEMP\*' -or $localPath -like '*/Users/TEMP' -or $localPath -like '*/Users/TEMP/*')) { $currentTemp = $true }
    $ev = Read-TempProfileEvents
    return [pscustomobject]@{
        Status = $(if ($wmiStatus -eq 'OK' -or $currentTemp) { 'OK' } elseif ($wmiStatus -eq 'Missing' -and $ev.Status -eq 'OK') { 'OK' } elseif ($wmiStatus -eq 'NotRead' -and $ev.Status -eq 'OK' -and -not $sid) { 'NotRead' } elseif ($wmiStatus -ne 'OK' -and $ev.Status -ne 'OK') { 'NotRead' } else { 'OK' })
        CurrentTemporary = [bool]$currentTemp
        LocalPath = $localPath
        Loaded = $loaded
        ProfileStatus = $rawStatus
        WmiStatus = $wmiStatus
        WmiMessage = $wmiMessage
        Events = $ev
        TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    }
}

function Get-TempProfileVerdict($Scan) {
    $sub = 'Read from Win32_UserProfile and the Application log (User Profile Service). Report-only. This toolkit never edits the profile list, never changes accounts, and never disables antivirus. Microsoft''s first step is to save your work and restart.'
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Lines = @('The temporary profile check did not run.'); ShareLines = @('Temporary profile: not read.'); Sub = $sub; NeedsAdmin = $false; CurrentTemporary = $false } }
    $share = @()
    $lines = @()
    $level = 'Good'
    $recent = @()
    try {
        if ($Scan.Events -and $Scan.Events.Status -eq 'OK') {
            $recent = @($Scan.Events.Events | Where-Object { $_ -and (@(1511, 1515) -contains [int]$_.Id) })
        }
    } catch { }
    if ($Scan.CurrentTemporary) {
        $level = 'Attention'
        $lines += 'Windows signed you in with a temporary profile. Files and settings from this session can be lost when you sign out. Save your work to another drive, then restart and sign in again (you may need to restart more than once).'
        $share += 'Windows signed you in with a temporary profile. Files and settings from this session can be lost when you sign out. Save your work, then restart and sign in again.'
    } elseif ($Scan.Status -eq 'NotRead' -or ($Scan.WmiStatus -ne 'OK' -and $Scan.WmiStatus -ne 'Missing' -and -not $Scan.CurrentTemporary)) {
        $level = 'Unknown'
        $msg = [string]$Scan.WmiMessage
        if (-not $msg -and $Scan.Events) { $msg = [string]$Scan.Events.Message }
        if (-not $msg) { $msg = 'the profile status was not read' }
        $lines += ('Temporary profile status was not read (' + $msg + ').')
        $share += 'Temporary profile: not read.'
    } else {
        $lines += 'Windows signed you in with your usual profile, not a temporary one.'
        $share += 'Windows signed you in with your usual profile, not a temporary one.'
        if ($recent.Count -gt 0) {
            $level = 'Look'
            $last = @($recent | Sort-Object Time)[-1]
            $when = ''
            try { $when = ([datetime]$last.Time).ToString('MMM d', [Globalization.CultureInfo]::InvariantCulture) } catch { }
            $lines += ('Windows recorded a temporary-profile sign-in recently' + $(if ($when) { ' (last on ' + $when + ')' } else { '' }) + '. This session looks like your usual profile, but if files were missing after a recent sign-in, save your work and see Microsoft''s article.')
            $share += 'Windows recorded a temporary-profile sign-in recently. This session looks like your usual profile.'
        }
    }
    $lines += 'This toolkit never edits your user profile, never changes accounts, and never disables antivirus.'
    return [pscustomobject]@{ Level = $level; Lines = $lines; ShareLines = $share; Sub = $sub; NeedsAdmin = $false; CurrentTemporary = [bool]$Scan.CurrentTemporary }
}

function Get-TempProfileCard($Scan) {
    $v = Get-TempProfileVerdict $Scan
    $simple = [string](@($v.ShareLines)[0])
    $btns = @()
    if ($v.CurrentTemporary -or $v.Level -eq 'Look') {
        $btns += @{ Text = 'Restart now'; Action = 'confirm-restart'; Kind = 'red' }
    }
    $btns += @{ Text = 'Temporary profile (Microsoft)'; Action = ('open:' + $global:TK.TempProfileHelp); Kind = 'outline' }
    return @{
        Title = 'Temporary profile'
        Level = $v.Level
        Text = ($v.Lines -join ' ')
        SimpleText = $simple
        ShareText = ($v.ShareLines -join ' ')
        Sub = $v.Sub
        Buttons = $btns
        NeedsAdmin = $false
    }
}

function New-TempProfileSample([string]$Kind) {
    $evOk = [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @() }
    $evHit = [pscustomobject]@{ Status = 'OK'; Message = ''; Events = @([pscustomobject]@{ Id = 1511; Time = [datetime]'2026-11-20 09:00:00'; Message = 'Windows cannot find the local profile and is logging you on with a temporary profile.' }) }
    $evDenied = [pscustomobject]@{ Status = 'NeedsAdmin'; Message = 'access denied'; Events = @() }
    switch ($Kind) {
        'current' {
            return [pscustomobject]@{ Status = 'OK'; CurrentTemporary = $true; LocalPath = 'C:\Users\TEMP'; Loaded = $true; ProfileStatus = 1; WmiStatus = 'OK'; WmiMessage = ''; Events = $evOk; TakenAt = '2026-11-27 18:00:00' }
        }
        'recent' {
            return [pscustomobject]@{ Status = 'OK'; CurrentTemporary = $false; LocalPath = 'C:\Users\Sample'; Loaded = $true; ProfileStatus = 0; WmiStatus = 'OK'; WmiMessage = ''; Events = $evHit; TakenAt = '2026-11-27 18:00:00' }
        }
        'usual' {
            return [pscustomobject]@{ Status = 'OK'; CurrentTemporary = $false; LocalPath = 'C:\Users\Sample'; Loaded = $true; ProfileStatus = 0; WmiStatus = 'OK'; WmiMessage = ''; Events = $evOk; TakenAt = '2026-11-27 18:00:00' }
        }
        'notread' {
            return [pscustomobject]@{ Status = 'NotRead'; CurrentTemporary = $false; LocalPath = ''; Loaded = $null; ProfileStatus = $null; WmiStatus = 'Error'; WmiMessage = 'not read'; Events = $evDenied; TakenAt = '2026-11-27 18:00:00' }
        }
        default {
            return [pscustomobject]@{ Status = 'OK'; CurrentTemporary = $false; LocalPath = 'C:\Users\Sample'; Loaded = $true; ProfileStatus = 0; WmiStatus = 'OK'; WmiMessage = ''; Events = $evOk; TakenAt = '2026-11-27 18:00:00' }
        }
    }
}

function Get-V330HealthCards($S, [bool]$Detailed = $false) {
    $cards = @()
    if (-not $S) { return $cards }
    if ($null -ne $S.PSObject.Properties['TempProfile'] -and (Get-Command Get-TempProfileCard -ErrorAction SilentlyContinue)) {
        $c = Get-TempProfileCard $S.TempProfile
        if ($c) { $cards += $c }
    }
    return $cards
}


# ---------------------------------------------------------------------
#  3.4.0: unified "Are your files backed up?" (report-only)
#  Combines File History, OneDrive folder backup, and Windows Backup.
#  Existing File History and OneDrive cards are not merged or removed.
#  Windows Backup status is not read: Windows does not publish a
#  documented status API for Settings > Accounts > Windows backup.
#  Never starts a backup, never signs anyone in, never buys storage,
#  never enters a key, never edits ProfileList or accounts.
# ---------------------------------------------------------------------
function Get-FilesBackupScan($FileHistory, $OneDrive) {
    return [pscustomobject]@{
        FileHistory   = $FileHistory
        OneDrive      = $OneDrive
        WindowsBackup = [pscustomobject]@{
            Status = 'NotRead'
            Reason = 'Windows does not publish a documented status API for Windows Backup (Settings > Accounts > Windows backup), so this toolkit does not guess.'
        }
        TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    }
}

function Get-FilesBackupFlags($Scan) {
    $fh = $null; $od = $null
    if ($Scan) {
        if ($null -ne $Scan.PSObject.Properties['FileHistory']) { $fh = $Scan.FileHistory }
        if ($null -ne $Scan.PSObject.Properties['OneDrive']) { $od = $Scan.OneDrive }
    }
    $fhRead = $false; $fhOn = $false; $fhProblem = $false; $fhOff = $false
    if ($fh -and [string]$fh.Status -eq 'OK') {
        $fhRead = $true
        $kind = [string]$fh.ProtectionKind
        $bk = [string]$fh.BackupKind
        $problemKinds = @('TargetAccessDenied','TargetVolumeDirty','TargetFullRetentionMax','TargetFull','StagingFull','TargetLowSpaceRetentionMax','TargetLowSpace','TargetAbsent','TooMuchBehind','FatalConfig')
        $offKinds = @('Off','DisabledByPolicy')
        if ($offKinds -contains $kind -or $bk -eq 'Disabled' -or $bk -eq 'DisabledByPolicy') { $fhOff = $true }
        elseif ($problemKinds -contains $kind) { $fhOn = $true; $fhProblem = $true }
        elseif ($bk -eq 'Enabled' -or $bk -eq 'Rehydrating' -or $kind -eq 'NoError' -or $kind -eq 'NotTracked') { $fhOn = $true }
        elseif ($kind -and $kind -ne 'Unknown') { $fhOn = $true }
    }
    $odRead = $false; $odProtecting = $false; $odProblem = $false; $odNames = @()
    if ($od -and [string]$od.Status) {
        $odRead = $true
        $inOd = @(@($od.Folders) | Where-Object { $_ -and $_.InOneDrive })
        $odNames = @($inOd | ForEach-Object { [string]$_.Name })
        if ([string]$od.Status -eq 'SignedIn' -and $inOd.Count -gt 0) { $odProtecting = $true }
        elseif ([string]$od.Status -eq 'NotSignedIn' -and $inOd.Count -gt 0) { $odProblem = $true }
    }
    return [pscustomobject]@{
        FhRead = $fhRead; FhOn = $fhOn; FhProblem = $fhProblem; FhOff = $fhOff
        OdRead = $odRead; OdProtecting = $odProtecting; OdProblem = $odProblem; OdNames = @($odNames)
    }
}

function Get-FilesBackupVerdict($Scan) {
    $sub = 'This is a read-only summary of File History (versioned copies on a drive), OneDrive folder backup, and Windows Backup (Settings > Accounts > Windows backup). The existing File History and OneDrive cards have the full details. This toolkit never starts a backup, never signs you in, never buys storage, and never enters a key.'
    $btns = @(
        @{ Text = 'Open Backup settings'; Action = ('open:' + $global:TK.BackupSettingsUri); Kind = 'outline' },
        @{ Text = 'Open File History'; Action = ('open:' + $global:TK.FileHistoryApp); Kind = 'outline' },
        @{ Text = 'Windows Backup (Microsoft)'; Action = ('open:' + $global:TK.WindowsBackupHelp); Kind = 'outline' },
        @{ Text = 'File History (Microsoft)'; Action = ('open:' + $global:TK.FileHistoryHelp); Kind = 'outline' }
    )
    $wbLine = 'Windows Backup status was not read. Open Backup settings (Settings > Accounts > Windows backup) to check. This toolkit does not guess.'
    if (-not $Scan) {
        $simple = 'Backup status was not fully read. Open Backup settings or File History to check. This toolkit never starts a backup or signs you in.'
        return [pscustomobject]@{ Level = 'Unknown'; Lines = @($simple, $wbLine); SimpleText = $simple; ShareLines = @('File backup: not read.'); Sub = $sub; Buttons = $btns; NeedsAdmin = $false }
    }
    $f = Get-FilesBackupFlags $Scan
    $fhLine = 'File History status was not read.'
    if ($f.FhRead) {
        $pl = $null
        try { $pl = Get-FileHistoryProtectionLine $Scan.FileHistory } catch { $pl = $null }
        if ($pl) { $fhLine = $pl }
        elseif ($f.FhOff) { $fhLine = 'File History is off.' }
        elseif ($f.FhOn -and $f.FhProblem) { $fhLine = 'File History is on, but protection is limited.' }
        elseif ($f.FhOn) { $fhLine = 'File History is on.' }
    }
    $odLine = 'OneDrive folder backup was not read.'
    if ($f.OdRead) {
        $st = [string]$Scan.OneDrive.Status
        if ($f.OdProtecting) { $odLine = 'OneDrive is backing up ' + ($f.OdNames -join ', ') + '.' }
        elseif ($f.OdProblem) { $odLine = 'Desktop, Documents or Pictures still point into a OneDrive folder, but OneDrive is not signed in, so they are not being backed up that way right now.' }
        elseif ($st -eq 'NotInstalled') { $odLine = 'OneDrive is not installed, so nothing is synced to OneDrive.' }
        elseif ($st -eq 'NotSignedIn') { $odLine = 'OneDrive is not signed in, so nothing is syncing.' }
        elseif ($st -eq 'SignedIn') { $odLine = 'OneDrive is signed in, but Desktop, Documents and Pictures are not in OneDrive (they stay on this PC only).' }
        else { $odLine = 'OneDrive folder backup was not read.' }
    }
    $lines = @($fhLine, $odLine, $wbLine)
    $protecting = ($f.FhOn -and -not $f.FhProblem) -or $f.OdProtecting
    $level = 'Info'
    $simple = ''
    if (-not $f.FhRead -and -not $f.OdRead) {
        $level = 'Unknown'
        $simple = 'Backup status was not fully read. Open Backup settings or File History to check. This toolkit never starts a backup or signs you in.'
    } elseif ($protecting) {
        $level = $(if ($f.FhProblem -or $f.OdProblem) { 'Info' } else { 'Good' })
        $bits = @()
        if ($f.FhOn -and -not $f.FhProblem) { $bits += 'File History is on' }
        elseif ($f.FhOn -and $f.FhProblem) { $bits += 'File History is on, but protection is limited' }
        if ($f.OdProtecting) { $bits += ('OneDrive is backing up ' + ($f.OdNames -join ', ')) }
        $simple = 'Yes. ' + ($bits -join ', and ') + '. ' + 'Windows Backup status was not read; open Backup settings to check.'
    } else {
        $level = 'Look'
        $simple = 'Not clearly. ' + $fhLine + ' ' + $odLine + ' Windows Backup status was not read. Open Backup settings or File History to set one up. This toolkit never starts a backup or signs you in.'
    }
    $share = @()
    if ($f.FhRead) {
        if ($f.FhOff) { $share += 'File History: off.' }
        elseif ($f.FhOn -and $f.FhProblem) { $share += 'File History: on, protection limited.' }
        elseif ($f.FhOn) { $share += 'File History: on.' }
        else { $share += 'File History: read.' }
    } else { $share += 'File History: not read.' }
    if ($f.OdProtecting) { $share += ('OneDrive folder backup: ' + ($f.OdNames -join ', ') + '.') }
    elseif ($f.OdRead) { $share += 'OneDrive folder backup: not backing up Desktop, Documents and Pictures.' }
    else { $share += 'OneDrive folder backup: not read.' }
    $share += 'Windows Backup: not read.'
    return [pscustomobject]@{
        Level = $level; Lines = $lines; SimpleText = $simple; ShareLines = $share
        Sub = $sub; Buttons = $btns; NeedsAdmin = $false
    }
}

function Get-FilesBackupCard($FileHistory, $OneDrive) {
    $v = Get-FilesBackupVerdict (Get-FilesBackupScan $FileHistory $OneDrive)
    return @{
        Title = 'Are your files backed up?'
        Level = $v.Level
        Text = ($v.Lines -join ' ')
        SimpleText = $v.SimpleText
        ShareText = ($v.ShareLines -join ' ')
        Sub = $v.Sub
        Buttons = $v.Buttons
        NeedsAdmin = $false
    }
}

function Get-V340HealthCards($S, [bool]$Detailed = $false) {
    $cards = @()
    if (-not $S) { return $cards }
    $fh = $null; $od = $null
    if ($null -ne $S.PSObject.Properties['FileHistory']) { $fh = $S.FileHistory }
    if ($null -ne $S.PSObject.Properties['OneDrive']) { $od = $S.OneDrive }
    if ($null -ne $fh -or $null -ne $od) {
        $c = Get-FilesBackupCard $fh $od
        if ($c) { $cards += $c }
    }
    if (Get-Command Get-PersonalFolderCard -ErrorAction SilentlyContinue) {
        $space = $null
        if ($null -ne $S.PSObject.Properties['Space']) { $space = $S.Space }
        $c2 = Get-PersonalFolderCard $space
        if ($c2) { $cards += $c2 }
    }
    return $cards
}


# =====================================================================
#  3.8.0: Back up files first (copy-only robocopy to a USB drive).
#  Nothing is pre-ticked. Never /MIR, /PURGE, /MOVE or /MOV: files on this
#  PC are only read. Existing files on the stick are never overwritten
#  (/XC /XN /XO). A /L preview and a free-space check run first.
#  OneDrive cloud-only files are skipped (/XA:O) so nothing is downloaded.
# =====================================================================
$global:TK.BackupFirstFolderName = 'PC Backups'
$global:TK.BackupFirstMarginBytes = 512MB

function Get-BackupFirstFolders {
    $out = @()
    $od = ''
    foreach ($v in @($env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial)) { if ($v -and -not $od) { $od = ([string]$v).TrimEnd('\') } }
    foreach ($k in @(@{ Key = 'Desktop'; Name = 'Desktop' }, @{ Key = 'MyDocuments'; Name = 'Documents' }, @{ Key = 'MyPictures'; Name = 'Pictures' })) {
        $p = ''
        try { $p = [Environment]::GetFolderPath([string]$k.Key) } catch { $p = '' }
        $inOd = $false
        if ($p -and $od -and $p.StartsWith($od + '\', [StringComparison]::OrdinalIgnoreCase)) { $inOd = $true }
        $out += [pscustomobject]@{ Key = [string]$k.Name; Name = [string]$k.Name; Path = $p; Exists = [bool]($p -and (Test-Path -LiteralPath $p -PathType Container)); InOneDrive = $inOd; Ticked = $false }
    }
    return @($out)
}

function Get-BackupFirstTargets {
    $list = @()
    $drives = @()
    try { $drives = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=2' -ErrorAction Stop) } catch { $drives = @() }
    foreach ($d in $drives) {
        $root = [string]$d.DeviceID
        if (-not $root) { continue }
        if ($null -eq $d.Size -or [double]$d.Size -le 0) { continue }
        $list += [pscustomobject]@{ Root = ($root.TrimEnd('\') + '\'); Label = [string]$d.VolumeName; FileSystem = [string]$d.FileSystem; FreeBytes = [double]$d.FreeSpace; SizeBytes = [double]$d.Size }
    }
    return @($list)
}

function Get-BackupFirstDestination([string]$TargetRoot, [string]$Pc = '', [string]$Date = '') {
    if (-not $Pc) { $Pc = [string]$env:COMPUTERNAME }
    if (-not $Date) { $Date = (Get-Date -Format 'yyyy-MM-dd') }
    $safePc = ($Pc -replace '[\\/:*?"<>|]', '_')
    return (Join-Path (Join-Path (Join-Path $TargetRoot ([string]$global:TK.BackupFirstFolderName)) $safePc) $Date)
}

function Get-BackupFirstArgs([string]$Source, [string]$Dest, [switch]$List, [bool]$Fat32 = $false, [switch]$OnlyBig) {
    $a = @($Source, $Dest, '/E', '/XJ', '/XA:O', '/XC', '/XN', '/XO', '/COPY:DAT', '/R:1', '/W:1', '/NP', '/BYTES', '/NFL', '/NDL', '/NJH')
    if ($List) { $a += '/L' }
    if ($OnlyBig) { $a += '/MIN:4294967296' }
    elseif ($Fat32) { $a += '/MAX:4294967295' }
    return $a
}

# Last line of defence: refuses any argument that could delete or move files.
function Test-BackupFirstArgsSafe([string[]]$ArgList) {
    foreach ($x in @($ArgList)) {
        $t = ([string]$x).Trim().ToUpperInvariant()
        if ($t -in @('/MIR', '/PURGE', '/MOV', '/MOVE', '/CREATE')) { return $false }
        if ($t -like '/MOV*') { return $false }
    }
    return $true
}

function Invoke-BackupFirstRobocopy([string[]]$ArgList) {
    $rc = Get-RobocopyPath
    if (-not $rc) { return [pscustomobject]@{ ExitCode = 16; Lines = @('robocopy was not found on this PC.') } }
    if (-not (Test-BackupFirstArgsSafe $ArgList)) { return [pscustomobject]@{ ExitCode = 16; Lines = @('Refused: an unsafe robocopy option was requested.') } }
    $out = @(& $rc @ArgList 2>$null)
    $code = 16
    if (Test-Path variable:/LASTEXITCODE) { $code = [int]$LASTEXITCODE }
    return [pscustomobject]@{ ExitCode = $code; Lines = @($out) }
}

function Get-BackupFirstPreview([string[]]$Names, [string]$TargetRoot) {
    $r = [pscustomobject]@{ Ok = $false; Message = ''; Items = @(); TotalBytes = [double]0; TotalFiles = [double]0; FreeBytes = $null; Fat32 = $false; BigFiles = [double]0; Dest = ''; Warnings = @() }
    $names = @($Names | Where-Object { $_ })
    if ($names.Count -eq 0) { $r.Message = 'Nothing is ticked. Tick the folders to copy first.'; return $r }
    if (-not $TargetRoot) { $r.Message = 'Pick the USB drive to copy to first.'; return $r }
    if (-not (Get-RobocopyPath)) { $r.Message = 'robocopy was not found on this PC, so nothing can be copied.'; return $r }
    $tgt = @(Get-BackupFirstTargets | Where-Object { ([string]$_.Root).TrimEnd('\') -ieq $TargetRoot.TrimEnd('\') }) | Select-Object -First 1
    if (-not $tgt) { $r.Message = 'That drive is not a USB drive Windows can see right now.'; return $r }
    $r.FreeBytes = [double]$tgt.FreeBytes
    $r.Fat32 = ([string]$tgt.FileSystem -match '^FAT32$|^FAT$')
    $r.Dest = Get-BackupFirstDestination ([string]$tgt.Root)
    $warn = @()
    foreach ($f in @(Get-BackupFirstFolders)) {
        if ($names -notcontains [string]$f.Name) { continue }
        if (-not $f.Exists) { $warn += ($f.Name + ' was not found, so it is skipped.'); continue }
        $dst = Join-Path $r.Dest $f.Name
        $p = Invoke-BackupFirstRobocopy (Get-BackupFirstArgs $f.Path $dst -List -Fat32:$r.Fat32)
        $s = ConvertFrom-RobocopySummary $p.Lines
        if (-not $s -or $p.ExitCode -ge 8) { $warn += ($f.Name + ': the preview could not be read, so it is skipped.'); continue }
        $big = [double]0
        if ($r.Fat32) {
            $pb = Invoke-BackupFirstRobocopy (Get-BackupFirstArgs $f.Path $dst -List -OnlyBig)
            $sb = ConvertFrom-RobocopySummary $pb.Lines
            if ($sb) { $big = [double]$sb.Files }
        }
        $r.BigFiles += $big
        $r.TotalBytes += [double]$s.Bytes
        $r.TotalFiles += [double]$s.Files
        $r.Items += [pscustomobject]@{ Name = [string]$f.Name; Source = [string]$f.Path; Dest = $dst; Files = [double]$s.Files; Bytes = [double]$s.Bytes; InOneDrive = [bool]$f.InOneDrive }
        if ($f.InOneDrive) { $warn += ($f.Name + ' is kept in OneDrive. Files that are only in the cloud are skipped and not downloaded.') }
    }
    if ($r.Fat32) {
        $warn += 'This drive uses FAT32, which cannot hold files of 4 GB or more.'
        if ($r.BigFiles -gt 0) { $warn += ((Format-Count ([int]$r.BigFiles) 'file') + ' of 4 GB or more will be skipped.') }
    }
    $r.Warnings = @($warn)
    if (@($r.Items).Count -eq 0) { $r.Message = 'Nothing to copy from the ticked folders.'; return $r }
    if (($r.TotalBytes + [double]$global:TK.BackupFirstMarginBytes) -gt $r.FreeBytes) {
        $r.Message = ('Not enough free space: about ' + (Format-Bytes $r.TotalBytes) + ' to copy, ' + (Format-Bytes $r.FreeBytes) + ' free on ' + [string]$tgt.Root + '. Nothing was copied.')
        return $r
    }
    $r.Ok = $true
    $r.Message = ('About ' + (Format-Bytes $r.TotalBytes) + ' in ' + [string]$r.TotalFiles + ' files will be copied to ' + $r.Dest + '. ' + (Format-Bytes $r.FreeBytes) + ' is free. Files on this PC are only read; nothing is moved or deleted.')
    return $r
}

function Invoke-BackupFirst($Preview, [switch]$Confirmed) {
    $r = [pscustomobject]@{ Ok = $false; Message = ''; Results = @() }
    if (-not $Confirmed) { $r.Message = 'Files are only copied after you confirm.'; return $r }
    if (-not $Preview -or -not $Preview.Ok) { $r.Message = 'Run the preview first.'; return $r }
    $blocked = $false
    try { if (Get-Command Test-IsToolkitApplyBlocked -ErrorAction SilentlyContinue) { $blocked = [bool](Test-IsToolkitApplyBlocked) } } catch { $blocked = $false }
    if ($blocked) { $r.Message = 'Copying is turned off in this run (self-test or read-only mode). Nothing was copied.'; return $r }
    $res = @(); $bad = 0
    foreach ($it in @($Preview.Items)) {
        New-Item -ItemType Directory -Path $it.Dest -Force -ErrorAction SilentlyContinue | Out-Null
        $run = Invoke-BackupFirstRobocopy (Get-BackupFirstArgs $it.Source $it.Dest -Fat32:([bool]$Preview.Fat32))
        $ok = ($run.ExitCode -lt 8)
        if (-not $ok) { $bad++ }
        $res += [pscustomobject]@{ Name = $it.Name; Dest = $it.Dest; ExitCode = $run.ExitCode; Ok = $ok }
    }
    $r.Results = @($res)
    $r.Ok = ($bad -eq 0)
    $names = (@($res | ForEach-Object { $_.Name }) -join ', ')
    if ($r.Ok) { $r.Message = ('Copied ' + $names + ' to ' + [string]$Preview.Dest + '. Nothing on this PC was moved or deleted.') }
    else { $r.Message = ('Some files could not be copied (' + (Format-Count ([int]$bad) 'folder') + ' reported errors). What was copied is in ' + [string]$Preview.Dest + '. Nothing on this PC was moved or deleted.') }
    try { Add-Action 'Backup' ('Copied ' + $names + ' to ' + [string]$Preview.Dest) 'Nothing to undo on this PC: files were only copied to the USB drive.' } catch { }
    return $r
}

function Show-BackupFirstText {
    Write-Title 'Back up files first (copy to a USB drive)'
    Write-Info 'Copies Desktop, Documents and Pictures to a USB drive. Copy only: nothing on this PC is moved or deleted, and files already on the stick are not overwritten.'
    $targets = @(Get-BackupFirstTargets)
    if ($targets.Count -eq 0) { Write-Warn 'No USB drive was found. Plug one in and try again.'; return }
    $i = 0
    foreach ($t in $targets) { $i++; Write-Host ('  ' + $i + '. ' + $t.Root + ' ' + $t.Label + ' (' + $t.FileSystem + ', ' + (Format-Bytes $t.FreeBytes) + ' free)') }
    $pick = Read-Host 'Which drive number? (Enter to cancel)'
    if (-not $pick -or $pick -notmatch '^\d+$' -or [int]$pick -lt 1 -or [int]$pick -gt $targets.Count) { Write-Info 'Nothing copied.'; return }
    $root = [string]$targets[[int]$pick - 1].Root
    $names = @()
    foreach ($f in @(Get-BackupFirstFolders)) {
        if (-not $f.Exists) { continue }
        if (Read-YesNo ('Copy ' + $f.Name + ' (' + $f.Path + ')?') $false) { $names += $f.Name }
    }
    $pv = Get-BackupFirstPreview $names $root
    foreach ($w in @($pv.Warnings)) { Write-Warn $w }
    if (-not $pv.Ok) { Write-Info $pv.Message; return }
    foreach ($it in @($pv.Items)) { Write-Host ('  ' + $it.Name + ': ' + [string]$it.Files + ' files, ' + (Format-Bytes $it.Bytes)) }
    Write-Info $pv.Message
    if (-not (Read-YesNo 'Copy now?' $false)) { Write-Info 'Nothing copied.'; return }
    $r = Invoke-BackupFirst $pv -Confirmed
    if ($r.Ok) { Write-Good $r.Message } else { Write-Warn $r.Message }
}
