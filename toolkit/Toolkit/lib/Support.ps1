# =====================================================================
#  Support.ps1 - 2.3.0 batch 1. Built-in Windows tools only.
#  1) Windows support status + Windows 11 readiness (report only, offline).
#  2) Leftover Windows space: AnalyzeComponentStore preview (admin button,
#     not in the default health check), Windows.old optional cleanup,
#     reserved storage explained only.
#  3) Windows Recovery Environment (WinRE): status, optional reagentc
#     /enable, before and after /info. Never resizes disks.
#  Memory Diagnostic is not in this version (held for 2.4).
#  This file never goes online.
# =====================================================================

# Dates were checked on 26 Nov 2026, Pacific Time, against the Microsoft
# URLs stored on each row. When two official pages disagree by a day, both
# dates are kept and the card says so. A version not in the table is
# "check Microsoft", never a guessed end date.
$global:TK.WinSupportCheckedOn = '2026-11-26'
$global:TK.WinSupportLifecycleUrl = 'https://learn.microsoft.com/en-us/windows/release-health/supported-versions-windows-client'
$global:TK.Win10EosUrl            = 'https://support.microsoft.com/en-us/windows/deployment/updates-lifecycle/windows-10-support-has-ended-on-october-14-2025'
$global:TK.Win10ConsumerEsuUrl    = 'https://www.microsoft.com/en-us/windows/extended-security-updates'
$global:TK.Win10CommercialEsuUrl  = 'https://learn.microsoft.com/en-us/lifecycle/faq/extended-security-updates'
$global:TK.Win11RequirementsUrl   = 'https://learn.microsoft.com/en-us/windows/whats-new/windows-11-requirements'
$global:TK.Win11HomeProLifeUrl    = 'https://learn.microsoft.com/en-us/lifecycle/products/windows-11-home-and-pro'
$global:TK.WinReLearnUrl          = 'https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/reagentc-command-line-options?view=windows-11'
$global:TK.WinOldSupportUrl       = 'https://support.microsoft.com/en-us/windows/deployment/install-upgrade/delete-your-previous-version-of-windows'
$global:TK.AnalyzeStoreLearnUrl   = 'https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/determine-the-actual-size-of-the-winsxs-folder?view=windows-11'
$global:TK.ReservedStorageUrl     = 'https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/dism-storage-reserve?view=windows-11'
$global:TK.PreviousInstallKey     = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches\Previous Installations'
$global:TK.WinOldSageFlag         = 'StateFlags0778'
$global:TK.ReAgentXmlPath         = $(if ($env:SystemRoot) { Join-Path $env:SystemRoot 'System32\Recovery\ReAgent.xml' } else { '' })

# ---------------------------------------------------------------------
#  Date table (pure)
# ---------------------------------------------------------------------
# Group: Consumer (Home / Pro / Pro Education / Pro for Workstations / SE)
#        Enterprise (Enterprise / Education / IoT Enterprise / multi-session)
#        Ltsc2019, Ltsc2021, Ltsc2021IoT, Ltsb2016, Ltsb2016IoT
function New-WinSupportRow([string]$Family, [string]$Version, [string]$Group, $EndEarly, $EndLate, [string]$EndText, [string]$Url, [string]$Url2 = '') {
    $e = $null; $l = $null
    if ($EndEarly) { $e = [datetime]$EndEarly }
    if ($EndLate) { $l = [datetime]$EndLate } else { $l = $e }
    return [pscustomobject]@{
        Family = $Family; Version = $Version; Group = $Group
        EndEarliest = $e; EndLatest = $l; EndText = $EndText
        Url = $Url; Url2 = $Url2; Confirmed = [bool]$e
    }
}

function Get-WinSupportDateTable {
    $sv  = $global:TK.WinSupportLifecycleUrl
    $hp  = $global:TK.Win11HomeProLifeUrl
    $eos = $global:TK.Win10EosUrl
    $cEsu = $global:TK.Win10ConsumerEsuUrl
    $mEsu = $global:TK.Win10CommercialEsuUrl
    $ltsc21 = 'https://learn.microsoft.com/en-us/lifecycle/products/windows-10-enterprise-ltsc-2021'
    $ltsc19 = 'https://learn.microsoft.com/en-us/lifecycle/products/windows-10-enterprise-ltsc-2019'
    # Windows 11 Home/Pro: supported-versions and the lifecycle product page
    # differ by about one day (end-of-day vs next morning PT). Both URLs are kept.
    $rows = @(
        (New-WinSupportRow 'Windows10' '22H2' 'Consumer'   '2025-10-14' '2025-10-14' '14 October 2025' $eos $sv),
        (New-WinSupportRow 'Windows10' '22H2' 'Enterprise' '2025-10-14' '2025-10-14' '14 October 2025' $sv $eos),
        (New-WinSupportRow 'Windows10' '21H2' 'Ltsc2021'    '2027-01-12' '2027-01-13T06:59:59' '12 January 2027 (supported-versions) or 13 January 2027, 6:59 AM PT (lifecycle)' $sv $ltsc21),
        (New-WinSupportRow 'Windows10' '21H2' 'Ltsc2021IoT' '2032-01-13' '2032-01-13' '13 January 2032' $sv ''),
        (New-WinSupportRow 'Windows10' '1809' 'Ltsc2019'    '2029-01-09' '2029-01-09' '9 January 2029 (extended support)' $sv $ltsc19),
        (New-WinSupportRow 'Windows10' '1607' 'Ltsb2016'    '2026-10-13' '2026-10-13' '13 October 2026' $sv $mEsu),
        (New-WinSupportRow 'Windows10' '1607' 'Ltsb2016IoT' '2026-10-13' '2026-10-13' '13 October 2026' $sv $mEsu),
        (New-WinSupportRow 'Windows11' '26H2' 'Consumer'    '2028-10-10' '2028-10-10T06:59:59' '10 October 2028' $sv $hp),
        (New-WinSupportRow 'Windows11' '26H2' 'Enterprise'  '2029-10-09' '2029-10-09' '9 October 2029' $sv ''),
        (New-WinSupportRow 'Windows11' '26H1' 'Consumer'    '2028-03-14' '2028-03-15T06:59:59' '14 March 2028 (supported-versions) or 15 March 2028, 6:59 AM PT (lifecycle)' $sv $hp),
        (New-WinSupportRow 'Windows11' '26H1' 'Enterprise'  '2029-03-13' '2029-03-13' '13 March 2029' $sv ''),
        (New-WinSupportRow 'Windows11' '25H2' 'Consumer'    '2027-10-12' '2027-10-13T06:59:59' '12 October 2027 (supported-versions) or 13 October 2027, 6:59 AM PT (lifecycle)' $sv $hp),
        (New-WinSupportRow 'Windows11' '25H2' 'Enterprise'  '2028-10-10' '2028-10-10' '10 October 2028' $sv ''),
        (New-WinSupportRow 'Windows11' '24H2' 'Consumer'    '2026-10-13' '2026-10-14T06:59:59' '13 October 2026 (supported-versions) or 14 October 2026, 6:59 AM PT (lifecycle)' $sv $hp),
        (New-WinSupportRow 'Windows11' '24H2' 'Enterprise'  '2027-10-12' '2027-10-12' '12 October 2027' $sv ''),
        (New-WinSupportRow 'Windows11' '24H2' 'Ltsc2024'    '2029-10-09' '2029-10-10T06:59:59' '9 October 2029 (supported-versions) or 10 October 2029, 6:59 AM PT (lifecycle)' $sv 'https://learn.microsoft.com/en-us/lifecycle/products/windows-11-enterprise-ltsc-2024'),
        (New-WinSupportRow 'Windows11' '24H2' 'Ltsc2024IoT' '2034-10-10' '2034-10-11T06:59:59' '10 October 2034 (release information) or 11 October 2034, 6:59 AM PT (lifecycle)' $sv 'https://learn.microsoft.com/en-us/lifecycle/products/windows-11-iot-enterprise-ltsc-2024'),
        (New-WinSupportRow 'Windows11' '23H2' 'Consumer'    '2025-11-11' '2025-11-12T06:59:59' 'ended (lifecycle: 12 November 2025, 6:59 AM PT; supported-versions lists end of updates)' $hp $sv),
        (New-WinSupportRow 'Windows11' '23H2' 'Enterprise'  '2026-11-10' '2026-11-10' '10 November 2026' $sv ''),
        (New-WinSupportRow 'Windows11' '22H2' 'Consumer'    '2024-10-09' '2024-10-09T06:59:59' '9 October 2024' $hp $sv),
        (New-WinSupportRow 'Windows11' '21H2' 'Consumer'    '2023-10-11' '2023-10-11T06:59:59' '11 October 2023' $hp $sv)
    )
    return $rows
}

function Get-WinSupportRowFor([string]$Family, [string]$Version, [string]$Group) {
    foreach ($r in @(Get-WinSupportDateTable)) {
        if ($r.Family -eq $Family -and $r.Version -eq $Version -and $r.Group -eq $Group) { return $r }
    }
    return $null
}

# In / Out / CheckMicrosoft / Unknown  (pure; tests pass -AsOf)
function Get-WinSupportDateStatus($Row, [datetime]$AsOf) {
    if (-not $Row -or -not $Row.Confirmed -or -not $Row.EndEarliest) { return 'Unknown' }
    if ($AsOf -gt $Row.EndLatest) { return 'Out' }
    if ($AsOf -lt $Row.EndEarliest) { return 'In' }
    return 'CheckMicrosoft'
}


# ---------------------------------------------------------------------
#  Identity (language-neutral: registry + CIM, no text parsing)
# ---------------------------------------------------------------------
function Get-WinBuildMap {
    return @{
        '26300' = @{ Family = 'Windows11'; Version = '26H2' }
        '28000' = @{ Family = 'Windows11'; Version = '26H1' }
        '26200' = @{ Family = 'Windows11'; Version = '25H2' }
        '26100' = @{ Family = 'Windows11'; Version = '24H2' }
        '22631' = @{ Family = 'Windows11'; Version = '23H2' }
        '22621' = @{ Family = 'Windows11'; Version = '22H2' }
        '22000' = @{ Family = 'Windows11'; Version = '21H2' }
        '19045' = @{ Family = 'Windows10'; Version = '22H2' }
        '19044' = @{ Family = 'Windows10'; Version = '21H2' }
        '17763' = @{ Family = 'Windows10'; Version = '1809' }
        '14393' = @{ Family = 'Windows10'; Version = '1607' }
    }
}

function Get-WinEditionGroup([string]$EditionId, [string]$ProductName, [string]$InstallationType) {
    $hay = (($EditionId + ' ' + $ProductName + ' ' + $InstallationType)).ToLower()
    if ($hay -match 'iot' -and $hay -match 'ltsc|ltsb' -and $hay -match '2021|21h2') { return 'Ltsc2021IoT' }
    if ($hay -match 'iot' -and $hay -match 'ltsb|1607') { return 'Ltsb2016IoT' }
    if ($hay -match 'ltsc 2019|ltsc 1809') { return 'Ltsc2019' }
    if ($hay -match 'ltsb 2016|enterprise ltsb' -or ($hay -match 'ltsb' -and $hay -notmatch 'ltsc')) { return 'Ltsb2016' }
    if ($hay -match 'ltsc 2021') { return 'Ltsc2021' }
    if ($hay -match 'ltsc' -and $hay -match 'iot') { return 'Ltsc2021IoT' }
    if ($EditionId -match '^(EnterpriseS|EnterpriseSN|IoTEnterpriseS)$' -or $hay -match 'ltsc') {
        if ($hay -match '2019|1809') { return 'Ltsc2019' }
        if ($hay -match '2016|1607|ltsb') { return 'Ltsb2016' }
        if ($hay -match '2024|24h2') {
            if ($hay -match 'iot' -or $EditionId -match 'IoT') { return 'Ltsc2024IoT' }
            return 'Ltsc2024'
        }
        if ($hay -match '2021|21h2') { return 'Ltsc2021' }
        return ''
    }
    if ($EditionId -match '^(Enterprise|EnterpriseN|Education|EducationN|ServerRdsh|IoTEnterprise)$') { return 'Enterprise' }
    if ($EditionId -match '^(Core|CoreN|CoreSingleLanguage|CoreCountrySpecific|Professional|ProfessionalN|ProfessionalWorkstation|ProfessionalWorkstationN|ProfessionalEducation|ProfessionalEducationN|CloudEdition)$') { return 'Consumer' }
    if ($hay -match 'enterprise|education|iot enterprise|multi-session') { return 'Enterprise' }
    if ($hay -match 'home|\bpro\b|workstation') { return 'Consumer' }
    return ''
}

function Get-WinIdentityFromValues([string]$ProductName, [string]$EditionId, [string]$DisplayVersion, [string]$ReleaseId, [string]$Build, [string]$Ubr, [string]$Architecture, [string]$InstallationType, [string]$Caption) {
    $family = ''
    $version = ''
    $buildNum = 0
    [void][int]::TryParse(([string]$Build), [ref]$buildNum)
    if ($buildNum -ge 22000) { $family = 'Windows11' }
    elseif ($buildNum -gt 0) { $family = 'Windows10' }
    $map = Get-WinBuildMap
    if ($map.ContainsKey([string]$buildNum)) { $family = $map[[string]$buildNum].Family; $version = $map[[string]$buildNum].Version }
    $disp = [string]$DisplayVersion
    if (-not $disp) { $disp = [string]$ReleaseId }
    if ($disp -match '^(21H2|22H2|23H2|24H2|25H2|26H1|26H2|1809|1607)$') { $version = $disp }
    if (-not $family) {
        $nm = ($ProductName + ' ' + $Caption)
        if ($nm -match 'Windows 11') { $family = 'Windows11' }
        elseif ($nm -match 'Windows 10') { $family = 'Windows10' }
    }
    if ($buildNum -ge 22000) { $family = 'Windows11' }
    $group = Get-WinEditionGroup $EditionId $ProductName $InstallationType
    if ($group -eq 'Ltsc2021' -and $version -eq '1809') { $group = 'Ltsc2019' }
    if ($group -eq 'Ltsc2019' -and $version -eq '21H2') { $group = 'Ltsc2021' }
    if ($group -eq 'Ltsc2021' -and $version -eq '1607') { $group = 'Ltsb2016' }
    if ($family -eq 'Windows11' -and $version -eq '24H2' -and $group -match '^Ltsc') {
        if ($group -match 'IoT' -or ($EditionId + $ProductName + $Caption) -match 'IoT') { $group = 'Ltsc2024IoT' }
        elseif ($group -ne '') { $group = 'Ltsc2024' }
    }
    if ($family -eq 'Windows10' -and $group -eq 'Enterprise' -and $version -eq '21H2' -and (($ProductName + $Caption) -match 'LTSC|LTSB')) {
        if (($ProductName + $Caption) -match 'IoT') { $group = 'Ltsc2021IoT' } else { $group = 'Ltsc2021' }
    }
    $name = [string]$ProductName
    if (-not $name) { $name = [string]$Caption }
    if ($buildNum -ge 22000 -and $name -match 'Windows 10') { $name = $name -replace 'Windows 10', 'Windows 11' }
    return [pscustomobject]@{
        Family = $family; Version = $version; Group = $group
        ProductName = $name; EditionId = [string]$EditionId
        DisplayVersion = $disp; Build = [string]$Build; Ubr = [string]$Ubr
        Architecture = [string]$Architecture; InstallationType = [string]$InstallationType
        Caption = [string]$Caption
        Label = ($(if ($name) { $name } else { $family }) + $(if ($version) { ' ' + $version } else { '' }) + $(if ($Build) { ' (build ' + $Build + $(if ($Ubr) { '.' + $Ubr } else { '' }) + ')' } else { '' })).Trim()
    }
}

function Get-WinIdentity {
    $cv = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $product = [string](Get-RegValue $cv 'ProductName')
    $edition = [string](Get-RegValue $cv 'EditionID')
    $display = [string](Get-RegValue $cv 'DisplayVersion')
    $release = [string](Get-RegValue $cv 'ReleaseId')
    $build   = [string](Get-RegValue $cv 'CurrentBuildNumber')
    if (-not $build) { $build = [string](Get-RegValue $cv 'CurrentBuild') }
    $ubr = Get-RegValue $cv 'UBR'
    $installType = [string](Get-RegValue $cv 'InstallationType')
    $caption = ''; $arch = ''
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $caption = [string]$os.Caption
        $arch = [string]$os.OSArchitecture
    } catch { }
    return (Get-WinIdentityFromValues $product $edition $display $release $build ([string]$ubr) $arch $installType $caption)
}

# Consumer ESU (HKCU). Missing key = not confirmed, never "not enrolled".
# Values cited from Microsoft Q&A, not a Learn article.
function ConvertFrom-ConsumerEsuValues($Eligibility, $Result) {
    $state = 'NotConfirmed'
    $label = 'Consumer ESU enrollment was not confirmed on this PC.'
    $elig = $null; $res = $null
    if ($null -ne $Eligibility -and $Eligibility -ne '') { try { $elig = [int]$Eligibility } catch { } }
    if ($null -ne $Result -and $Result -ne '') { try { $res = [int]$Result } catch { } }
    if ($elig -eq 3 -and $res -eq 1) { $state = 'Enrolled'; $label = 'Consumer ESU looks enrolled (device).' }
    elseif ($elig -eq 5 -and $res -eq 1) { $state = 'Enrolled'; $label = 'Consumer ESU looks enrolled (Microsoft account).' }
    elseif ($null -eq $elig) { $state = 'NotConfirmed'; $label = 'Consumer ESU enrollment was not confirmed (the usual setting was not present). Check Settings > Windows Update.' }
    else { $state = 'NotConfirmed'; $label = 'Consumer ESU enrollment was not confirmed from the setting this toolkit reads. Check Settings > Windows Update.' }
    return [pscustomobject]@{ State = $state; Label = $label; Eligibility = $elig; Result = $res }
}

function Get-ConsumerEsuScan {
    $key = 'HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Windows\ConsumerESU'
    $elig = $null; $res = $null; $present = $false
    try {
        if (Test-Path -LiteralPath $key) {
            $present = $true
            $elig = Get-RegValue $key 'ESUEligibility'
            $res  = Get-RegValue $key 'ESUEligibilityResult'
        }
    } catch { }
    $c = ConvertFrom-ConsumerEsuValues $elig $res
    $c | Add-Member -NotePropertyName KeyPresent -NotePropertyValue $present -Force
    return $c
}

function Get-CommercialEsuYears {
    return [pscustomobject]@{
        Year1End = [datetime]'2026-10-13'
        Year2End = [datetime]'2027-10-12'
        Year3End = [datetime]'2028-10-10'
        Text = 'Commercial ESU Year 1 ended 13 October 2026, Year 2 ends 12 October 2027, Year 3 ends 10 October 2028.'
        Url = $global:TK.Win10CommercialEsuUrl
    }
}

function Get-ConsumerEsuEnd {
    return [pscustomobject]@{
        End = [datetime]'2027-10-12'
        Text = 'The consumer ESU program ends on 12 October 2027.'
        Url = $global:TK.Win10ConsumerEsuUrl
    }
}


# ---------------------------------------------------------------------
#  Windows 11 readiness (published minimums only; no CPU allow-list)
# ---------------------------------------------------------------------
function New-ReadyCheck([string]$Name, [string]$State, [string]$Text) {
    return [pscustomobject]@{ Name = $Name; State = $State; Text = $Text }
}

function Get-Win11ReadyFromValues($Cores, $AddressWidth, $RamBytes, $DiskBytes, [string]$Firmware, $SecureBoot, $TpmPresent, [string]$TpmSpec) {
    $checks = @()
    if ($null -eq $Cores) { $checks += New-ReadyCheck 'CPU cores' 'NotRead' 'CPU cores: not read.' }
    elseif ([int]$Cores -ge 2) { $checks += New-ReadyCheck 'CPU cores' 'OK' ('CPU: ' + [int]$Cores + ' cores (2 or more needed).') }
    else { $checks += New-ReadyCheck 'CPU cores' 'Fail' ('CPU: ' + [int]$Cores + $(if ([int]$Cores -eq 1) { ' core' } else { ' cores' }) + '. Windows 11 needs 2 or more.') }
    if ($null -eq $AddressWidth -or [string]$AddressWidth -eq '') { $checks += New-ReadyCheck '64-bit CPU' 'NotRead' '64-bit CPU: not read.' }
    elseif ([int]$AddressWidth -ge 64) { $checks += New-ReadyCheck '64-bit CPU' 'OK' 'CPU: 64-bit.' }
    else { $checks += New-ReadyCheck '64-bit CPU' 'Fail' 'CPU: not 64-bit. Windows 11 needs a 64-bit processor.' }
    if ($null -eq $RamBytes) { $checks += New-ReadyCheck 'RAM' 'NotRead' 'RAM: not read.' }
    elseif ([double]$RamBytes -ge (3.5GB)) { $checks += New-ReadyCheck 'RAM' 'OK' ('RAM: ' + (Format-Bytes ([double]$RamBytes)) + ' (4 GB or more needed).') }
    else { $checks += New-ReadyCheck 'RAM' 'Fail' ('RAM: ' + (Format-Bytes ([double]$RamBytes)) + '. Windows 11 needs 4 GB or more.') }
    if ($null -eq $DiskBytes) { $checks += New-ReadyCheck 'Storage' 'NotRead' 'Storage size: not read.' }
    elseif ([double]$DiskBytes -ge (60GB)) { $checks += New-ReadyCheck 'Storage' 'OK' ('Storage: ' + (Format-Bytes ([double]$DiskBytes)) + ' (64 GB or larger needed).') }
    else { $checks += New-ReadyCheck 'Storage' 'Fail' ('Storage: ' + (Format-Bytes ([double]$DiskBytes)) + '. Windows 11 needs a 64 GB or larger drive.') }
    $fw = [string]$Firmware
    if (-not $fw -or $fw -eq 'Unknown') { $checks += New-ReadyCheck 'Firmware' 'NotRead' 'Firmware (UEFI or BIOS): not read.' }
    elseif ($fw -match '^(UEFI|Uefi)$') { $checks += New-ReadyCheck 'Firmware' 'OK' 'Firmware: UEFI.' }
    else { $checks += New-ReadyCheck 'Firmware' 'Fail' 'Firmware: not UEFI. Windows 11 needs UEFI and Secure Boot capability.' }
    if ($null -eq $SecureBoot) { $checks += New-ReadyCheck 'Secure Boot' 'NotRead' 'Secure Boot: not read.' }
    elseif ([string]$SecureBoot -eq 'NeedsAdmin') { $checks += New-ReadyCheck 'Secure Boot' 'NotRead' 'Secure Boot: not read (needs admin).' }
    elseif ([string]$SecureBoot -eq 'On') { $checks += New-ReadyCheck 'Secure Boot' 'OK' 'Secure Boot: on.' }
    elseif ([string]$SecureBoot -eq 'Off') { $checks += New-ReadyCheck 'Secure Boot' 'Fail' 'Secure Boot: off. It can often be turned on in the firmware settings.' }
    elseif ([string]$SecureBoot -eq 'NotSupported') { $checks += New-ReadyCheck 'Secure Boot' 'Fail' 'Secure Boot: not available on this firmware.' }
    else { $checks += New-ReadyCheck 'Secure Boot' 'NotRead' 'Secure Boot: not read.' }
    if ($null -eq $TpmPresent) { $checks += New-ReadyCheck 'TPM' 'NotRead' 'TPM: not read.' }
    elseif ([string]$TpmPresent -eq 'NeedsAdmin') { $checks += New-ReadyCheck 'TPM' 'NotRead' 'TPM: not read (needs admin).' }
    elseif ([bool]$TpmPresent -eq $false) { $checks += New-ReadyCheck 'TPM' 'Fail' 'TPM: not present. Windows 11 needs TPM 2.0.' }
    else {
        $spec = [string]$TpmSpec
        if (-not $spec) { $checks += New-ReadyCheck 'TPM' 'NotRead' 'TPM is present; the version was not read.' }
        elseif ($spec -match '2\.') { $checks += New-ReadyCheck 'TPM' 'OK' ('TPM: version ' + $spec + '.') }
        else { $checks += New-ReadyCheck 'TPM' 'Fail' ('TPM: version ' + $spec + '. Windows 11 needs TPM 2.0.') }
    }
    $fail = @($checks | Where-Object { $_.State -eq 'Fail' }).Count
    $nr = @($checks | Where-Object { $_.State -eq 'NotRead' }).Count
    $summary = 'Looks like it meets the published Windows 11 minimums this toolkit checks.'
    if ($fail -gt 0) { $summary = 'This PC does not meet one or more of the published Windows 11 minimums this toolkit checks.' }
    elseif ($nr -gt 0) { $summary = 'Some Windows 11 requirement checks were not read, so this is not a complete answer.' }
    return [pscustomobject]@{ Checks = $checks; FailCount = $fail; NotReadCount = $nr; Summary = $summary }
}

function Get-Win11ReadyScan {
    $cores = $null; $width = $null; $ram = $null; $disk = $null
    $fw = 'Unknown'; $sb = $null; $tpmPresent = $null; $tpmSpec = ''
    try {
        $n = 0
        foreach ($p in @(Get-CimInstance Win32_Processor -ErrorAction Stop)) {
            try { $n += [int]$p.NumberOfCores } catch { }
            if ($null -eq $width) { try { $width = [int]$p.AddressWidth } catch { } }
        }
        if ($n -gt 0) { $cores = $n }
    } catch { }
    try { $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop; $ram = [double]$cs.TotalPhysicalMemory } catch { }
    try {
        $sys = [string]$env:SystemDrive
        $d = Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='" + $sys + "'") -ErrorAction Stop
        if ($d) { $disk = [double]$d.Size }
    } catch { }
    try {
        $t = [string]$env:firmware_type
        if ($t) { $fw = $t }
    } catch { }
    try {
        if (Get-Command Confirm-SecureBootUEFI -ErrorAction SilentlyContinue) {
            $v = Confirm-SecureBootUEFI -ErrorAction Stop
            if ([bool]$v) { $sb = 'On' } else { $sb = 'Off' }
        } else { $sb = 'NotSupported' }
    } catch {
        $m = [string]$_.Exception.Message
        if (Test-DeniedText $m) { $sb = 'NeedsAdmin' }
        elseif ($m -match 'not supported|Cmdlet not supported|platform') { $sb = 'NotSupported' }
        else { $sb = $null }
    }
    try {
        if (Get-Command Get-Tpm -ErrorAction SilentlyContinue) {
            $t = Get-Tpm -ErrorAction Stop
            $tpmPresent = [bool]$t.TpmPresent
        }
    } catch {
        if (Test-DeniedText ([string]$_.Exception.Message)) { $tpmPresent = 'NeedsAdmin' }
    }
    try {
        $w = Get-CimInstance -Namespace 'root\CIMV2\Security\MicrosoftTpm' -ClassName Win32_Tpm -ErrorAction Stop
        if ($w) {
            if ($null -eq $tpmPresent -or $tpmPresent -eq 'NeedsAdmin') {
                try { $tpmPresent = [bool]$w.IsActivated_InitialValue -or [bool]$w.IsEnabled_InitialValue } catch { if ($null -eq $tpmPresent) { $tpmPresent = $true } }
            }
            $tpmSpec = [string]$w.SpecVersion
        }
    } catch {
        if ($null -eq $tpmPresent -and (Test-DeniedText ([string]$_.Exception.Message))) { $tpmPresent = 'NeedsAdmin' }
    }
    $r = Get-Win11ReadyFromValues $cores $width $ram $disk $fw $sb $tpmPresent $tpmSpec
    $r | Add-Member -NotePropertyName TakenAt -NotePropertyValue (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') -Force
    return $r
}

function Get-WinSupportScan([switch]$SkipReady) {
    $id = $null
    try { $id = Get-WinIdentity } catch { $id = $null }
    $esu = $null
    try { $esu = Get-ConsumerEsuScan } catch { $esu = [pscustomobject]@{ State = 'NotConfirmed'; Label = 'Consumer ESU enrollment was not confirmed.'; Eligibility = $null; Result = $null; KeyPresent = $false } }
    $ready = $null
    if (-not $SkipReady) {
        try { $ready = Get-Win11ReadyScan } catch { $ready = $null }
    }
    return [pscustomobject]@{
        Status = $(if ($id) { 'OK' } else { 'Error' })
        Identity = $id
        ConsumerEsu = $esu
        Ready = $ready
        TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        AsOf = $null
    }
}

function Get-TpmFirmwareNote {
    return 'Most PCs from about 2016 on have a firmware TPM (AMD fTPM or Intel PTT) that is just turned off in the BIOS/UEFI settings, not missing hardware. Check your PC or motherboard maker''s guide.'
}

function Get-WinSupportVerdict($Scan, [datetime]$AsOf = [datetime]::MinValue) {
    $sub = 'This check never goes online and never starts an upgrade. Windows Update is the place that will offer an upgrade if this PC is eligible. This toolkit checks the published minimums, not Microsoft''s official CPU list.'
    if (-not $Scan -or $Scan.Status -ne 'OK' -or -not $Scan.Identity) {
        return [pscustomobject]@{ Level = 'Unknown'; Lines = @('The Windows support check did not run.'); Sub = $sub; NeedsAdmin = $false; ShowReady = $false; DateStatus = 'Unknown' }
    }
    if ($AsOf -eq [datetime]::MinValue) {
        if ($Scan.AsOf) { $AsOf = [datetime]$Scan.AsOf } else { $AsOf = Get-Date }
    }
    $id = $Scan.Identity
    $lines = @()
    if ($id.Label) { $lines += ('This PC is running ' + $id.Label + '.') }
    $group = [string]$id.Group
    $family = [string]$id.Family
    $ver = [string]$id.Version
    if (-not $family -or -not $ver -or -not $group) {
        $lines += 'This Windows edition or version is not in this toolkit''s date table, so the support end date is not guessed. Check Microsoft:'
        $lines += $global:TK.WinSupportLifecycleUrl
        return [pscustomobject]@{ Level = 'Unknown'; Lines = $lines; Sub = $sub; NeedsAdmin = $false; ShowReady = ($family -eq 'Windows10'); DateStatus = 'Unknown' }
    }
    $row = Get-WinSupportRowFor $family $ver $group
    if (-not $row) {
        $lines += ('There is no confirmed end-of-updates date in this toolkit for ' + $family + ' ' + $ver + ' (' + $group + '). Check Microsoft, never assumed:')
        $lines += $global:TK.WinSupportLifecycleUrl
        return [pscustomobject]@{ Level = 'Unknown'; Lines = $lines; Sub = $sub; NeedsAdmin = $false; ShowReady = ($family -eq 'Windows10' -or $family -eq 'Windows11'); DateStatus = 'Unknown' }
    }
    $st = Get-WinSupportDateStatus $row $AsOf
    $dateLine = ('End of updates: ' + $row.EndText + '.')
    if ($st -eq 'In') { $lines += ('Microsoft is still supporting this version. ' + $dateLine) }
    elseif ($st -eq 'Out') { $lines += ('Microsoft has ended regular security updates for this version. ' + $dateLine) }
    elseif ($st -eq 'CheckMicrosoft') { $lines += ('Microsoft''s pages do not agree on a single end date for this version, and today falls in that gap, so this toolkit does not guess. ' + $dateLine) }
    else { $lines += ('End of updates: check Microsoft. ' + $dateLine) }
    $lines += ('Source: ' + $row.Url)
    if ($row.Url2) { $lines += ('Also: ' + $row.Url2) }

    $consumerEnd = Get-ConsumerEsuEnd
    $comm = Get-CommercialEsuYears
    if ($family -eq 'Windows10' -and $group -eq 'Consumer' -and $st -eq 'Out') {
        if ($AsOf -le $consumerEnd.End) {
            $esu = $Scan.ConsumerEsu
            if ($esu -and $esu.State -eq 'Enrolled') {
                $lines += ($esu.Label + ' ' + $consumerEnd.Text + ' Source: ' + $consumerEnd.Url)
            } else {
                $lines += ($(if ($esu) { $esu.Label } else { 'Consumer ESU enrollment was not confirmed.' }) + ' Eligible Home and Pro PCs can use the consumer ESU program until 12 October 2027. Pro used as a work PC may need commercial ESU instead. ' + $comm.Text + ' This toolkit never enrolls the PC. Source: ' + $consumerEnd.Url)
            }
        } else {
            $lines += ($consumerEnd.Text + ' If that date has passed, consumer ESU no longer applies. Source: ' + $consumerEnd.Url)
        }
    } elseif ($family -eq 'Windows10' -and $group -eq 'Enterprise' -and $st -eq 'Out') {
        $lines += ($comm.Text + ' This toolkit does not confirm commercial ESU enrollment automatically. Source: ' + $comm.Url)
    } elseif ($family -eq 'Windows10' -and $group -match '^Ltsb2016' -and $st -eq 'Out') {
        $lines += ('After 13 October 2026, this LTSC/LTSB release has its own commercial ESU years (see Microsoft). Enrollment is not checked here. Source: ' + $comm.Url)
    }

    $level = 'Good'
    if ($st -eq 'Unknown') { $level = 'Unknown' }
    elseif ($st -eq 'CheckMicrosoft') { $level = 'Look' }
    elseif ($st -eq 'Out') {
        $esuOk = ($family -eq 'Windows10' -and $group -eq 'Consumer' -and $Scan.ConsumerEsu -and $Scan.ConsumerEsu.State -eq 'Enrolled' -and $AsOf -le $consumerEnd.End)
        if ($esuOk) { $level = 'Look' } else { $level = 'Attention' }
    }

    $showReady = ($family -eq 'Windows10' -or ($family -eq 'Windows11' -and $st -eq 'Out'))
    if ($showReady -and $Scan.Ready) {
        $lines += $Scan.Ready.Summary
        foreach ($c in @($Scan.Ready.Checks)) {
            $lines += $c.Text
            if ($c.Name -eq 'TPM' -and $c.State -eq 'Fail') { $lines += (Get-TpmFirmwareNote) }
        }
        $lines += ('Windows 11 requirements: ' + $global:TK.Win11RequirementsUrl)
    } elseif ($showReady -and -not $Scan.Ready) {
        $lines += 'Windows 11 readiness was not checked.'
    }
    $lines += ('Dates in this toolkit were checked on ' + $global:TK.WinSupportCheckedOn + ' PT.')
    $na = $false
    if ($Scan.Ready) { $na = (@($Scan.Ready.Checks | Where-Object { $_.Text -match 'needs admin' }).Count -gt 0) }
    return [pscustomobject]@{ Level = $level; Lines = $lines; Sub = $sub; NeedsAdmin = $na; ShowReady = $showReady; DateStatus = $st }
}

function Get-WinSupportSimpleText($Scan, $Verdict, [datetime]$AsOf = [datetime]::MinValue) {
    if (-not $Verdict) { return 'The Windows support check did not run.' }
    $st = [string]$Verdict.DateStatus
    $family = ''
    $endText = ''
    try {
        if ($Scan -and $Scan.Identity) { $family = [string]$Scan.Identity.Family }
        if ($Scan -and $Scan.Identity -and $Scan.Identity.Family -and $Scan.Identity.Version -and $Scan.Identity.Group) {
            $row = Get-WinSupportRowFor ([string]$Scan.Identity.Family) ([string]$Scan.Identity.Version) ([string]$Scan.Identity.Group)
            if ($row) { $endText = [string]$row.EndText }
        }
    } catch { }
    if ($Verdict.Level -eq 'Unknown') {
        if ($st -eq 'Unknown' -or -not $Scan -or -not $Scan.Identity) { return 'The Windows support end date was not read. Check Microsoft or open Windows Update.' }
        return 'This toolkit does not guess the support end date for this version. Check Microsoft or open Windows Update.'
    }
    if ($st -eq 'Out') {
        $when = $endText
        if (-not $when) { $when = 'the published end date' }
        if ($family -eq 'Windows10') {
            return ('Regular security updates for this Windows 10 version ended on ' + $when + '. This PC still works, but it is at greater risk without those updates. The Advanced tab has the dates and Windows 11 readiness details.')
        }
        return ('Regular security updates for this Windows version ended on ' + $when + '. This PC still works, but it is at greater risk without those updates. The Advanced tab has the dates.')
    }
    if ($st -eq 'In') {
        if ($endText) { return ('Microsoft is still supporting this version. End of updates: ' + $endText + '.') }
        return 'Microsoft is still supporting this version.'
    }
    if ($st -eq 'CheckMicrosoft') { return 'Microsoft''s pages do not agree on a single end date for this version, so this toolkit does not guess. Check Microsoft or open Windows Update.' }
    return (($Verdict.Lines | Select-Object -First 1) -join '')
}

function Get-WinSupportCard($Scan, [datetime]$AsOf = [datetime]::MinValue) {
    $v = Get-WinSupportVerdict $Scan $AsOf
    $btns = @(@{ Text = 'Open Windows Update'; Action = 'open:ms-settings:windowsupdate'; Kind = $(if ($v.Level -eq 'Look' -or $v.Level -eq 'Attention') { 'red' } else { 'outline' }) })
    $simple = Get-WinSupportSimpleText $Scan $v $AsOf
    return @{ Title = 'Windows support'; Level = $v.Level; Text = ($v.Lines -join ' '); SimpleText = $simple; ShareText = $simple; Sub = $v.Sub; Buttons = $btns; NeedsAdmin = [bool]$v.NeedsAdmin }
}

function Show-WinSupportText {
    Write-Title 'Windows support (read-only)'
    Write-Info 'This check never goes online and never starts an upgrade.'
    $v = Get-WinSupportVerdict (Get-WinSupportScan)
    foreach ($l in @($v.Lines)) { if ($v.Level -eq 'Attention') { Write-Warn $l } elseif ($v.Level -eq 'Good') { Write-Good $l } else { Write-Info $l } }
    if ($v.Sub) { Write-Info $v.Sub }
}


# ---------------------------------------------------------------------
#  Component store preview (DISM /AnalyzeComponentStore). English wording only.
# ---------------------------------------------------------------------
function ConvertFrom-AnalyzeComponentStore([string[]]$Lines) {
    $t = (@($Lines) -join "`n")
    $ok = $t -match 'Component Store' -and $t -match 'Cleanup Recommended'
    if (-not $ok) {
        return [pscustomobject]@{ Status = 'NotRead'; Message = $global:TK.NotReadLanguage; Recommended = $null; ReclaimablePackages = $null; ActualBytes = $null; ExplorerBytes = $null; BackupsBytes = $null; CacheBytes = $null; LastCleanup = ''; Raw = @($Lines) }
    }
    $num = { param($label)
        $rx = [regex]::Escape($label) + '\s*:\s*(.+)$'
        $m = [regex]::Match($t, $rx, 'IgnoreCase, Multiline')
        if ($m.Success) { return (ConvertFrom-SizeText $m.Groups[1].Value) }
        return $null
    }
    $rec = $null
    if ($t -match 'Number of Reclaimable Packages\s*:\s*(\d+)') { $rec = [int]$matches[1] }
    $recYes = $null
    if ($t -match 'Component Store Cleanup Recommended\s*:\s*Yes\b') { $recYes = $true }
    elseif ($t -match 'Component Store Cleanup Recommended\s*:\s*No\b') { $recYes = $false }
    $last = ''
    if ($t -match 'Date of Last Cleanup\s*:\s*(.+)$') { $last = $matches[1].Trim() }
    return [pscustomobject]@{
        Status = 'OK'; Message = ''
        Recommended = $recYes
        ReclaimablePackages = $rec
        ActualBytes = (& $num 'Actual Size of Component Store')
        ExplorerBytes = (& $num 'Windows Explorer Reported Size of Component Store')
        BackupsBytes = (& $num 'Backups and Disabled Features')
        CacheBytes = (& $num 'Cache and Temporary Data')
        LastCleanup = $last
        Raw = @($Lines)
    }
}

function Invoke-AnalyzeComponentStore {
    if (-not (Test-IsAdmin)) {
        return [pscustomobject]@{ Status = 'NeedsAdmin'; Message = ('Checking reclaimable Windows files needs administrator rights. ' + $global:TK.NeedsAdminHow); Recommended = $null; ReclaimablePackages = $null; ActualBytes = $null; ExplorerBytes = $null; BackupsBytes = $null; CacheBytes = $null; LastCleanup = ''; Raw = @() }
    }
    $dism = Join-Path $env:SystemRoot 'System32\dism.exe'
    if (-not (Test-Path -LiteralPath $dism)) {
        return [pscustomobject]@{ Status = 'Error'; Message = 'DISM was not found on this PC.'; Recommended = $null; ReclaimablePackages = $null; ActualBytes = $null; ExplorerBytes = $null; BackupsBytes = $null; CacheBytes = $null; LastCleanup = ''; Raw = @() }
    }
    Write-Info 'Running DISM /AnalyzeComponentStore (read-only, can take a few minutes). Nothing is deleted.'
    $run = $null
    if (Get-Command Invoke-NativeTimed -ErrorAction SilentlyContinue) {
        $run = Invoke-NativeTimed $dism @('/Online', '/Cleanup-Image', '/AnalyzeComponentStore') 600
    } else {
        try {
            $tmp = [IO.Path]::GetTempFileName()
            $p = Start-Process -FilePath $dism -ArgumentList '/Online','/Cleanup-Image','/AnalyzeComponentStore' -Wait -NoNewWindow -PassThru -RedirectStandardOutput $tmp -ErrorAction Stop
            $run = [pscustomobject]@{ Status = 'OK'; ExitCode = $p.ExitCode; Lines = @(Get-Content -LiteralPath $tmp -ErrorAction SilentlyContinue) }
            try { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } catch { }
        } catch { $run = [pscustomobject]@{ Status = 'Error'; ExitCode = $null; Lines = @([string]$_.Exception.Message) } }
    }
    if ($run.Status -eq 'TimedOut') {
        return [pscustomobject]@{ Status = 'TimedOut'; Message = 'The component store analysis timed out after 10 minutes, so nothing is guessed.'; Recommended = $null; ReclaimablePackages = $null; ActualBytes = $null; ExplorerBytes = $null; BackupsBytes = $null; CacheBytes = $null; LastCleanup = ''; Raw = @($run.Lines) }
    }
    return (ConvertFrom-AnalyzeComponentStore @($run.Lines))
}

function ConvertFrom-ReservedStorageStateText([string[]]$Lines) {
    $t = (@($Lines) -join "`n")
    if ($t -match 'Reserved Storage is Enabled|Reserved Storage State : Enabled') { return [pscustomobject]@{ Status = 'OK'; Enabled = $true } }
    if ($t -match 'Reserved Storage is Disabled|Reserved Storage State : Disabled') { return [pscustomobject]@{ Status = 'OK'; Enabled = $false } }
    return [pscustomobject]@{ Status = 'NotRead'; Enabled = $null }
}

function ConvertFrom-StoragereserveQuery([string[]]$Lines) {
    $t = (@($Lines) -join "`n")
    if ($t -notmatch 'Space Guarantee') { return [pscustomobject]@{ Status = 'NotRead'; Bytes = $null } }
    $sum = [double]0; $n = 0
    foreach ($l in @($Lines)) {
        if ([string]$l -match 'Space Guarantee\s*:\s*(.+)$') {
            $b = ConvertFrom-SizeText $matches[1]
            if ($null -ne $b) { $sum += [double]$b; $n++ }
        }
    }
    if ($n -eq 0) { return [pscustomobject]@{ Status = 'NotRead'; Bytes = $null } }
    return [pscustomobject]@{ Status = 'OK'; Bytes = $sum }
}

function Get-ReservedStorageScan {
    $admin = $false
    try { $admin = Test-IsAdmin } catch { }
    if (-not $admin) {
        return [pscustomobject]@{ Status = 'NeedsAdmin'; Enabled = $null; Bytes = $null; Message = ('Reserved storage size is only shown to administrators. ' + $global:TK.NeedsAdminHow) }
    }
    $enabled = $null
    if (Get-Command Get-WindowsReservedStorageState -ErrorAction SilentlyContinue) {
        try {
            $s = Get-WindowsReservedStorageState -Online -ErrorAction Stop
            $st = [string]$s.ReservedStorageState
            if ($st -match 'Enabled') { $enabled = $true }
            elseif ($st -match 'Disabled') { $enabled = $false }
        } catch { }
    }
    if ($null -eq $enabled) {
        $dism = Join-Path $env:SystemRoot 'System32\dism.exe'
        if (Test-Path -LiteralPath $dism) {
            $run = $null
            if (Get-Command Invoke-NativeTimed -ErrorAction SilentlyContinue) { $run = Invoke-NativeTimed $dism @('/Online', '/Get-ReservedStorageState') 30 }
            if ($run -and $run.Status -ne 'TimedOut') {
                $p = ConvertFrom-ReservedStorageStateText @($run.Lines)
                if ($p.Status -eq 'OK') { $enabled = $p.Enabled }
                elseif ($p.Status -eq 'NotRead') {
                    return [pscustomobject]@{ Status = 'NotRead'; Enabled = $null; Bytes = $null; Message = $global:TK.NotReadLanguage }
                }
            }
        }
    }
    $bytes = $null
    $fsutil = Join-Path $env:SystemRoot 'System32\fsutil.exe'
    $drive = [string]$env:SystemDrive
    if ($drive -and (Test-Path -LiteralPath $fsutil)) {
        $q = $null
        if (Get-Command Invoke-NativeTimed -ErrorAction SilentlyContinue) { $q = Invoke-NativeTimed $fsutil @('storagereserve', 'query', $drive) 20 }
        if ($q -and $q.Status -ne 'TimedOut') {
            $sz = ConvertFrom-StoragereserveQuery @($q.Lines)
            if ($sz.Status -eq 'OK') { $bytes = $sz.Bytes }
        }
    }
    $stt = 'OK'
    if ($null -eq $enabled -and $null -eq $bytes) { $stt = 'NotRead' }
    $msg = ''
    if ($stt -eq 'NotRead') { $msg = $global:TK.NotReadLanguage }
    return [pscustomobject]@{ Status = $stt; Enabled = $enabled; Bytes = $bytes; Message = $msg }
}

function Get-WindowsOldPath { if ($env:SystemDrive) { return (Join-Path $env:SystemDrive 'Windows.old') }; return '' }
function Get-WindowsBtPath  { if ($env:SystemDrive) { return (Join-Path $env:SystemDrive '$Windows.~BT') }; return '' }
function Get-WindowsWsPath  { if ($env:SystemDrive) { return (Join-Path $env:SystemDrive '$Windows.~WS') }; return '' }

function Test-WindowsUpgradeInProgress {
    $names = @('SetupHost', 'setupprep', 'Windows10UpgraderApp')
    try {
        foreach ($n in $names) {
            $p = @(Get-Process -Name $n -ErrorAction SilentlyContinue)
            if ($p.Count -gt 0) { return $true }
        }
    } catch { }
    return $false
}

function Get-LeftoverFolderInfo([string]$Path) {
    $r = [pscustomobject]@{ Path = $Path; Present = $false; Bytes = $null; Status = 'Missing'; Message = '' }
    if (-not $Path) { return $r }
    if (-not (Test-Path -LiteralPath $Path)) { return $r }
    $r.Present = $true
    try {
        if (Get-Command Measure-FolderFast -ErrorAction SilentlyContinue) {
            $m = Measure-FolderFast $Path
            if ($m.Ok) { $r.Bytes = [double]$m.Bytes; $r.Status = 'OK'; return $r }
        }
        $r.Bytes = [double](Get-FolderBytes $Path)
        $r.Status = 'OK'
    } catch {
        $r.Status = $(if (Test-DeniedText ([string]$_.Exception.Message)) { 'NeedsAdmin' } else { 'Error' })
        $r.Message = $(if ($r.Status -eq 'NeedsAdmin') { 'Size not read (needs admin).' } else { 'Size not read.' })
    }
    return $r
}

# Default leftover scan: never runs AnalyzeComponentStore (that is the admin button).
function Get-WinSpaceScan([switch]$IncludeAnalyze, $Hiber = $null, $Junk = $null) {
    $old = Get-LeftoverFolderInfo (Get-WindowsOldPath)
    $bt  = Get-LeftoverFolderInfo (Get-WindowsBtPath)
    $ws  = Get-LeftoverFolderInfo (Get-WindowsWsPath)
    $reserved = $null
    try { $reserved = Get-ReservedStorageScan } catch { $reserved = [pscustomobject]@{ Status = 'Error'; Enabled = $null; Bytes = $null; Message = 'Reserved storage was not read.' } }
    $analyze = $null
    if ($IncludeAnalyze) { $analyze = Invoke-AnalyzeComponentStore }
    $hiberBytes = $null; $hiberOn = $null; $dumpBytes = $null
    if ($Hiber -and $null -ne $Hiber.PSObject.Properties['HiberfilBytes']) { $hiberBytes = [double]$Hiber.HiberfilBytes; $hiberOn = [bool]$Hiber.Enabled }
    if ($Junk -and $null -ne $Junk.PSObject.Properties['CrashDumpBytes']) { $dumpBytes = [double]$Junk.CrashDumpBytes }
    return [pscustomobject]@{
        WindowsOld = $old; WindowsBt = $bt; WindowsWs = $ws
        Reserved = $reserved; ComponentStore = $analyze
        HiberBytes = $hiberBytes; HiberOn = $hiberOn; DumpBytes = $dumpBytes
        UpgradeInProgress = (Test-WindowsUpgradeInProgress)
        TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    }
}


function Get-WinSpaceVerdict($Scan) {
    $lines = @(); $level = 'Good'; $na = $false
    $sub = 'Reserved storage is explained only: this toolkit never turns it off. The component store preview is read-only. Deleting a previous Windows installation is optional, off unless you tick it, and cannot be undone.'
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Lines = @('The leftover Windows space check did not run.'); Sub = $sub; NeedsAdmin = $false } }
    $old = $Scan.WindowsOld
    if ($old -and $old.Present) {
        $sz = $(if ($old.Status -eq 'OK' -and $null -ne $old.Bytes) { Format-Bytes ([double]$old.Bytes) } else { 'present, size not read' })
        $lines += ('A previous Windows installation (Windows.old) is on this PC (' + $sz + '). Deleting it frees that space, but you will not be able to go back to the previous Windows, and it cannot be undone.')
        if ($Scan.UpgradeInProgress) { $lines += 'A Windows upgrade appears to be in progress, so this toolkit will not offer to delete it.' }
        elseif ($old.Status -eq 'OK' -and $null -ne $old.Bytes -and [double]$old.Bytes -ge 1GB) { if ($level -eq 'Good') { $level = 'Look' } }
        if ($old.Status -eq 'NeedsAdmin') { $na = $true }
    } else { $lines += 'No previous Windows installation (Windows.old) was found.' }
    foreach ($pair in @(@($Scan.WindowsBt, 'Temporary Windows setup files ($Windows.~BT)'), @($Scan.WindowsWs, 'Temporary Windows setup files ($Windows.~WS)'))) {
        $f = $pair[0]
        if ($f -and $f.Present -and $f.Status -eq 'OK' -and $null -ne $f.Bytes -and [double]$f.Bytes -ge 500MB) {
            $lines += ($pair[1] + ' use ' + (Format-Bytes ([double]$f.Bytes)) + '. The usual Disk Cleanup "Temporary Setup Files" option can clear these after an upgrade has finished.')
        }
    }
    $rs = $Scan.Reserved
    if (-not $rs -or $rs.Status -eq 'NeedsAdmin') {
        $lines += $(if ($rs -and $rs.Message) { $rs.Message } else { 'Reserved storage: not read (needs admin).' })
        $na = $true
    } elseif ($rs.Status -eq 'NotRead') {
        $lines += ('Reserved storage: not read (' + $(if ($rs.Message) { $rs.Message } else { $global:TK.NotReadLanguage }) + ').')
    } elseif ($rs.Enabled -eq $true) {
        $sz = $(if ($null -ne $rs.Bytes) { Format-Bytes ([double]$rs.Bytes) } else { 'size not read' })
        $lines += ('Windows reserved storage is on (' + $sz + '). That space is held so updates can install when the disk is tight. This toolkit never turns it off.')
    } elseif ($rs.Enabled -eq $false) {
        $lines += 'Windows reserved storage is off. This toolkit never changes that setting.'
    } else {
        $lines += 'Reserved storage: not read.'
    }
    $cs = $Scan.ComponentStore
    if (-not $cs) {
        $lines += 'Reclaimable Windows component-store files have not been measured. That check is read-only, needs admin, and can take a few minutes: use "Check reclaimable Windows files".'
        $na = $true
    } elseif ($cs.Status -eq 'NeedsAdmin') {
        $lines += $cs.Message
        $na = $true
    } elseif ($cs.Status -eq 'NotRead' -or $cs.Status -eq 'TimedOut' -or $cs.Status -eq 'Error') {
        $lines += $(if ($cs.Message) { $cs.Message } else { 'The component store analysis was not read.' })
    } elseif ($cs.Status -eq 'OK') {
        $bits = @()
        if ($null -ne $cs.ActualBytes) { $bits += ('actual size ' + (Format-Bytes ([double]$cs.ActualBytes))) }
        if ($null -ne $cs.BackupsBytes) { $bits += ('backups and disabled features ' + (Format-Bytes ([double]$cs.BackupsBytes))) }
        if ($null -ne $cs.ReclaimablePackages) { $bits += ([string]$cs.ReclaimablePackages + ' reclaimable packages') }
        $head = 'Component store'
        if ($bits.Count -gt 0) { $head += ' (' + ($bits -join ', ') + ')' }
        if ($cs.Recommended -eq $true) {
            $head += '. Microsoft recommends cleanup. The existing optional "Windows Update leftovers" step can run DISM /StartComponentCleanup (never /ResetBase).'
            if ($level -eq 'Good') { $level = 'Look' }
        } elseif ($cs.Recommended -eq $false) { $head += '. Microsoft does not recommend component-store cleanup right now.' }
        else { $head += '.' }
        $lines += $head
    }
    if ($null -ne $Scan.HiberOn -and $Scan.HiberOn -and $null -ne $Scan.HiberBytes -and [double]$Scan.HiberBytes -gt 0) {
        $lines += ('The hibernation file is ' + (Format-Bytes ([double]$Scan.HiberBytes)) + '. Optional "Turn off hibernation" can free that (and turns off Fast Startup); it can be undone.')
    }
    if ($null -ne $Scan.DumpBytes -and [double]$Scan.DumpBytes -ge 200MB) {
        $lines += ('Crash dumps are using ' + (Format-Bytes ([double]$Scan.DumpBytes)) + '. The usual cleanup step can remove them (cannot be undone).')
    }
    return [pscustomobject]@{ Level = $level; Lines = $lines; Sub = $sub; NeedsAdmin = $na }
}

function Get-WinSpaceCard($Scan) {
    $v = Get-WinSpaceVerdict $Scan
    $btns = @()
    $btns += @{ Text = 'Check reclaimable Windows files'; Action = 'analyze-store'; Kind = 'outline' }
    if ($Scan -and $Scan.WindowsOld -and $Scan.WindowsOld.Present -and -not $Scan.UpgradeInProgress) {
        $btns += @{ Text = 'Clean & speed up'; Action = 'go-clean'; Kind = 'outline' }
    }
    return @{ Title = 'Leftover Windows space'; Level = $v.Level; Text = ($v.Lines -join ' '); Sub = $v.Sub; Buttons = $btns; NeedsAdmin = [bool]$v.NeedsAdmin }
}

function Get-WindowsOldPickerSub($Scan) {
    $base = 'Optional, off unless you tick it. Deletes the previous Windows installation (Windows.old) with Windows'' own Disk Cleanup, so you cannot go back to the previous Windows. This cannot be undone. You will be asked twice, and the exact size is shown first.'
    if (-not $Scan) { return ('If a previous Windows installation (Windows.old) is present, the exact size is shown after a health check. ' + $base) }
    if (-not $Scan.WindowsOld -or -not $Scan.WindowsOld.Present) { return ('No Windows.old folder was found, so this will do nothing. ' + $base) }
    if ($Scan.UpgradeInProgress) { return ('A Windows upgrade appears to be in progress, so this will be skipped. ' + $base) }
    $old = $Scan.WindowsOld
    if ($old.Status -eq 'OK' -and $null -ne $old.Bytes) { return ('This will free ' + (Format-Bytes ([double]$old.Bytes)) + '. ' + $base) }
    return ('Windows.old is present (size not read). ' + $base)
}

function Get-WindowsOldConfirmQuestions([double]$Bytes, [bool]$SizeKnown) {
    $sz = $(if ($SizeKnown) { Format-Bytes $Bytes } else { 'the remaining files' })
    $q1 = 'The previous Windows installation is ' + $sz + '. Deleting it frees that space. You will not be able to go back to the previous Windows, and this cannot be undone. Continue?'
    $q2 = 'Last chance: delete the previous Windows installation (' + $sz + ') now? Go back will be lost, and this cannot be undone.'
    return @($q1, $q2)
}

function Invoke-WindowsOldCleanup([switch]$SkipPrompt) {
    Write-Title 'Delete previous Windows installation (optional)'
    Write-Warn 'This cannot be undone. You will not be able to go back to the previous Windows.'
    if (Test-WindowsUpgradeInProgress) { Write-Warn 'A Windows upgrade appears to be in progress, so this was skipped.'; return 'in-progress' }
    $info = Get-LeftoverFolderInfo (Get-WindowsOldPath)
    if (-not $info.Present) { Write-Good 'No previous Windows installation (Windows.old) was found.'; return 'missing' }
    if (-not (Test-IsAdmin)) { Write-Warn ('Deleting it needs administrator rights, so it was skipped. ' + $global:TK.NeedsAdminHow); return 'needs-admin' }
    $known = ($info.Status -eq 'OK' -and $null -ne $info.Bytes)
    $bytes = $(if ($known) { [double]$info.Bytes } else { [double]0 })
    if ($known) { Write-Info ('Windows.old is ' + (Format-Bytes $bytes) + '.') } else { Write-Info 'Windows.old is present, but its size could not be read.' }
    if (-not $SkipPrompt) {
        $qs = Get-WindowsOldConfirmQuestions $bytes $known
        if (-not (Read-YesNo $qs[0] $false)) { Write-Info 'Left alone.'; return 'declined' }
        if (-not (Read-YesNo $qs[1] $false)) { Write-Info 'Left alone.'; return 'declined' }
    }
    if (-not (Assert-SafetyNet)) { return 'nosafe' }
    $key = $global:TK.PreviousInstallKey
    if (-not (Test-Path -LiteralPath $key)) {
        Write-Bad 'Windows Disk Cleanup does not list "Previous Installations" on this PC, so nothing was deleted.'
        return 'no-category'
    }
    $flag = $global:TK.WinOldSageFlag
    $cleanmgr = Join-Path $env:SystemRoot 'System32\cleanmgr.exe'
    if (-not (Test-Path -LiteralPath $cleanmgr)) { Write-Bad 'cleanmgr.exe was not found on this PC.'; return 'failed' }
    $sys = [string]$env:SystemDrive
    $freeBefore = $null
    try { $freeBefore = [double](Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='" + $sys + "'")).FreeSpace } catch { }
    try { Set-RegValue $key $flag 2 'DWord' } catch { Write-Bad ('Could not set the Disk Cleanup flag: ' + $_.Exception.Message); return 'failed' }
    Write-Info 'Running Disk Cleanup for Previous Windows installation only (a small window may appear)...'
    try { Start-Process -FilePath $cleanmgr -ArgumentList '/sagerun:778' -Wait -ErrorAction Stop } catch { Write-Bad ('Disk Cleanup failed: ' + $_.Exception.Message) }
    try { Remove-RegValue $key $flag } catch { }
    $after = Get-LeftoverFolderInfo (Get-WindowsOldPath)
    $freed = 0.0
    if ($known -and (-not $after.Present)) { $freed = $bytes }
    elseif ($known -and $after.Status -eq 'OK' -and $null -ne $after.Bytes -and [double]$after.Bytes -lt $bytes) { $freed = $bytes - [double]$after.Bytes }
    elseif ($null -ne $freeBefore) {
        try { $freeAfter = [double](Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='" + $sys + "'")).FreeSpace; if ($freeAfter -gt $freeBefore) { $freed = $freeAfter - $freeBefore } } catch { }
    }
    if (-not $after.Present -or $freed -gt 0) {
        if ($freed -gt 0) { Add-FreedBytes 'Previous Windows installation' $freed }
        $msg = 'Deleted the previous Windows installation (Windows.old' + $(if ($freed -gt 0) { ', ' + (Format-Bytes $freed) } else { '' }) + '). Go back to the previous Windows is no longer available.'
        Write-Good $msg
        Add-Action 'Cleanup' $msg 'Cannot be undone: the previous Windows installation was removed, so you cannot go back.'
        return 'ok'
    }
    Write-Warn 'Windows.old is still present. Disk Cleanup may have been skipped or could not remove it.'
    return 'failed'
}

function Show-WinSpaceText {
    Write-Title 'Leftover Windows space'
    Write-Info 'The default check does not run the slow component-store analysis.'
    $s = Get-WinSpaceScan
    $v = Get-WinSpaceVerdict $s
    foreach ($l in @($v.Lines)) { Write-Info $l }
    if ($v.Sub) { Write-Info $v.Sub }
    if ((Test-IsAdmin) -and (Read-YesNo 'Run the read-only component store analysis now? (needs admin, a few minutes)' $false)) {
        $s.ComponentStore = Invoke-AnalyzeComponentStore
        $v = Get-WinSpaceVerdict $s
        foreach ($l in @($v.Lines)) { Write-Info $l }
    }
    if ($s.WindowsOld -and $s.WindowsOld.Present -and -not $s.UpgradeInProgress) {
        if (Read-YesNo 'Optional: delete the previous Windows installation? Off unless you say yes. You will be asked again.' $false) {
            [void](Invoke-WindowsOldCleanup)
        }
    }
}


# ---------------------------------------------------------------------
#  WinRE (reagentc /info, optional /enable). Never resizes disks.
# ---------------------------------------------------------------------
function ConvertFrom-ReAgentXml([string]$XmlText) {
    if (-not $XmlText) { return [pscustomobject]@{ Status = 'NotRead'; Enabled = $null; HasImage = $null; Message = 'The recovery settings file was empty.' } }
    try {
        $x = [xml]$XmlText
        $n = $x.WindowsRE
        if (-not $n) { return [pscustomobject]@{ Status = 'NotRead'; Enabled = $null; HasImage = $null; Message = 'The recovery settings file was not in the expected shape.' } }
        $st = $null
        try {
            $is = $n.InstallState
            $raw = $null
            if ($is -is [System.Xml.XmlElement]) {
                if ($is.HasAttribute('state')) { $raw = $is.GetAttribute('state') }
                elseif ([string]$is.InnerText) { $raw = ([string]$is.InnerText).Trim() }
            } elseif ($null -ne $is) { $raw = [string]$is }
            if ($raw -and $raw -ne 'System.Xml.XmlElement') { $st = [int]$raw }
        } catch { }
        $enabled = $null
        if ($st -eq 1) { $enabled = $true }
        elseif ($st -eq 0) { $enabled = $false }
        else { return [pscustomobject]@{ Status = 'Unknown'; Enabled = $null; HasImage = $null; InstallState = $st; Message = 'The recovery setting was a value this toolkit does not treat as on or off, so nothing is guessed.' } }
        $path = ''
        try {
            $loc = $n.WinreLocation
            if ($loc -is [System.Xml.XmlElement] -and $loc.HasAttribute('path')) { $path = [string]$loc.GetAttribute('path') }
            elseif ($loc -and $null -ne $loc.PSObject.Properties['path']) { $path = [string]$loc.path }
        } catch { }
        $has = ([string]$path).Trim().Length -gt 0
        return [pscustomobject]@{ Status = 'OK'; Enabled = $enabled; HasImage = $has; InstallState = $st; Location = $path; Message = '' }
    } catch {
        return [pscustomobject]@{ Status = 'NotRead'; Enabled = $null; HasImage = $null; Message = 'The recovery settings file could not be read.' }
    }
}

function ConvertFrom-ReagentcInfo([string[]]$Lines) {
    $t = (@($Lines) -join "`n")
    $st = $null
    if ($t -match 'Windows RE status:\s*Enabled') { $st = $true }
    elseif ($t -match 'Windows RE status:\s*Disabled') { $st = $false }
    if ($null -eq $st) {
        return [pscustomobject]@{ Status = 'NotRead'; Enabled = $null; Location = ''; Message = $global:TK.NotReadLanguage; Raw = @($Lines) }
    }
    $loc = ''
    if ($t -match 'Windows RE location:\s*(.+)$') { $loc = $matches[1].Trim() }
    return [pscustomobject]@{ Status = 'OK'; Enabled = $st; Location = $loc; Message = ''; Raw = @($Lines) }
}

function Get-ReagentcInfoText($Parsed) {
    if (-not $Parsed) { return 'reagentc /info: not run.' }
    if ($Parsed.Raw -and @($Parsed.Raw).Count -gt 0) { return ((@($Parsed.Raw) | ForEach-Object { [string]$_ }) -join "`n") }
    if ($Parsed.Status -eq 'NeedsAdmin') { return $Parsed.Message }
    if ($Parsed.Status -eq 'OK') {
        return ('Windows RE status: ' + $(if ($Parsed.Enabled) { 'Enabled' } else { 'Disabled' }) + $(if ($Parsed.Location) { "`nWindows RE location: " + $Parsed.Location } else { '' }))
    }
    return $(if ($Parsed.Message) { $Parsed.Message } else { 'reagentc /info: not read.' })
}

function Invoke-Reagentc([string[]]$Arguments, [int]$TimeoutSec = 30) {
    $exe = Join-Path $env:SystemRoot 'System32\reagentc.exe'
    if (-not (Test-Path -LiteralPath $exe)) { return [pscustomobject]@{ Status = 'Error'; ExitCode = $null; Lines = @('reagentc.exe was not found on this PC.') } }
    if (Get-Command Invoke-NativeTimed -ErrorAction SilentlyContinue) { return (Invoke-NativeTimed $exe $Arguments $TimeoutSec) }
    try {
        $p = Start-Process -FilePath $exe -ArgumentList $Arguments -Wait -NoNewWindow -PassThru
        return [pscustomobject]@{ Status = 'OK'; ExitCode = $p.ExitCode; Lines = @() }
    } catch { return [pscustomobject]@{ Status = 'Error'; ExitCode = $null; Lines = @([string]$_.Exception.Message) } }
}

function Get-WinReScan {
    $admin = $false
    try { $admin = Test-IsAdmin } catch { }
    $xml = $null
    $xp = $global:TK.ReAgentXmlPath
    if ($xp -and (Test-Path -LiteralPath $xp)) {
        try { $xml = ConvertFrom-ReAgentXml ([IO.File]::ReadAllText($xp)) } catch { $xml = [pscustomobject]@{ Status = 'NotRead'; Enabled = $null; HasImage = $null; Message = 'The recovery settings file could not be read.' } }
    }
    $info = $null
    if (-not $admin) {
        $info = [pscustomobject]@{ Status = 'NeedsAdmin'; Enabled = $null; Location = ''; Message = ('reagentc /info needs administrator rights. ' + $global:TK.NeedsAdminHow); Raw = @() }
    } else {
        $run = Invoke-Reagentc @('/info') 30
        if ($run.Status -eq 'TimedOut') { $info = [pscustomobject]@{ Status = 'NotRead'; Enabled = $null; Location = ''; Message = 'reagentc /info timed out, so nothing is guessed.'; Raw = @() } }
        else { $info = ConvertFrom-ReagentcInfo @($run.Lines); if ($null -ne $run.ExitCode) { $info | Add-Member -NotePropertyName ExitCode -NotePropertyValue $run.ExitCode -Force } }
    }
    $enabled = $null; $has = $null; $src = ''
    if ($info -and $info.Status -eq 'OK') { $enabled = $info.Enabled; $has = ([string]$info.Location).Length -gt 0; $src = 'reagentc' }
    elseif ($xml -and $xml.Status -eq 'OK') { $enabled = $xml.Enabled; $has = $xml.HasImage; $src = 'xml' }
    $st = 'OK'
    if ($null -eq $enabled) {
        if ($info -and $info.Status -eq 'NeedsAdmin' -and (-not $xml -or $xml.Status -ne 'OK')) { $st = 'NeedsAdmin' }
        else { $st = 'NotRead' }
    }
    $msg = ''
    if ($st -eq 'NeedsAdmin') { $msg = $info.Message }
    elseif ($st -eq 'NotRead') { $msg = $(if ($info -and $info.Message) { $info.Message } elseif ($xml -and $xml.Message) { $xml.Message } else { $global:TK.NotReadLanguage }) }
    return [pscustomobject]@{
        Status = $st; Enabled = $enabled; HasImage = $has; Source = $src; Message = $msg
        BeforeInfo = $info; AfterInfo = $null; EnableAttempted = $false; EnableResult = ''
        Xml = $xml; TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    }
}

function Get-WinReVerdict($Scan) {
    $sub = 'Reset this PC and Advanced startup need the Windows Recovery Environment. This toolkit never resizes disks. Turning Recovery on is optional and off unless you choose it.'
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Lines = @('The recovery environment check did not run.'); Sub = $sub; NeedsAdmin = $false; CanEnable = $false } }
    $lines = @(); $level = 'Good'; $na = $false; $can = $false
    if ($Scan.Status -eq 'NeedsAdmin') {
        $lines += $(if ($Scan.Message) { $Scan.Message } else { 'Windows Recovery Environment: not read (needs admin).' })
        return [pscustomobject]@{ Level = 'Unknown'; Lines = $lines; Sub = $sub; NeedsAdmin = $true; CanEnable = $false }
    }
    if ($Scan.Status -ne 'OK' -or $null -eq $Scan.Enabled) {
        $lines += $(if ($Scan.Message) { $Scan.Message } else { 'Windows Recovery Environment: not read.' })
        return [pscustomobject]@{ Level = 'Unknown'; Lines = $lines; Sub = $sub; NeedsAdmin = $false; CanEnable = $false }
    }
    if ($Scan.Enabled) { $lines += 'Windows Recovery Environment is on. Reset this PC and Advanced startup should be available.' }
    else {
        $lines += 'Windows Recovery Environment is off. Reset this PC and Advanced startup may not work until it is turned on.'
        $level = 'Look'
        if ($Scan.HasImage -eq $true) { $can = $true; $lines += 'A recovery image is present. You can optionally turn Recovery on (reagentc /enable). This toolkit will not resize disks if that fails.' }
        elseif ($Scan.HasImage -eq $false) { $lines += 'No recovery image location was found. This toolkit will not try to create or resize a recovery partition.' }
        else { $lines += 'Whether a recovery image is present was not read, so this toolkit will not try to turn Recovery on.' }
    }
    $before = Get-ReagentcInfoText $Scan.BeforeInfo
    if ($before) { $lines += ('Before (reagentc /info): ' + (($before -replace '\s+', ' ').Trim())) }
    if ($Scan.EnableAttempted) {
        $after = Get-ReagentcInfoText $Scan.AfterInfo
        if ($after) { $lines += ('After (reagentc /info): ' + (($after -replace '\s+', ' ').Trim())) }
        if ($Scan.EnableResult -eq 'ok') { $lines += 'Recovery was turned on.' }
        elseif ($Scan.EnableResult -eq 'failed') {
            $lines += 'Windows could not turn Recovery on. The recovery partition may be missing or too small. This toolkit never resizes disks, so nothing else was tried.'
            $level = 'Attention'
        }
    }
    return [pscustomobject]@{ Level = $level; Lines = $lines; Sub = $sub; NeedsAdmin = $na; CanEnable = $can }
}

function Get-WinReCard($Scan) {
    $v = Get-WinReVerdict $Scan
    $btns = @()
    if ($v.CanEnable) { $btns += @{ Text = 'Turn on Windows Recovery'; Action = 'winre-enable'; Kind = 'outline' } }
    return @{ Title = 'Windows Recovery Environment'; Level = $v.Level; Text = ($v.Lines -join ' '); Sub = $v.Sub; Buttons = $btns; NeedsAdmin = [bool]$v.NeedsAdmin }
}

function Invoke-WinReEnable([switch]$SkipPrompt) {
    Write-Title 'Turn on Windows Recovery Environment (optional)'
    Write-Info 'Runs the built-in "reagentc /enable". This toolkit never resizes disks.'
    if (-not (Test-IsAdmin)) { Write-Warn ('This needs administrator rights, so it was skipped. ' + $global:TK.NeedsAdminHow); return [pscustomobject]@{ Result = 'needs-admin'; Scan = (Get-WinReScan) } }
    $beforeScan = Get-WinReScan
    if ($beforeScan.Enabled -eq $true) { Write-Good 'Windows Recovery Environment is already on.'; return [pscustomobject]@{ Result = 'already'; Scan = $beforeScan } }
    if ($beforeScan.HasImage -eq $false) {
        Write-Warn 'No recovery image location was found. This toolkit will not create or resize a recovery partition.'
        return [pscustomobject]@{ Result = 'no-image'; Scan = $beforeScan }
    }
    if ($beforeScan.Status -ne 'OK') {
        Write-Warn $(if ($beforeScan.Message) { $beforeScan.Message } else { 'Recovery status was not read, so nothing was changed.' })
        return [pscustomobject]@{ Result = 'not-read'; Scan = $beforeScan }
    }
    if (-not $SkipPrompt) {
        if (-not (Read-YesNo 'Turn on the Windows Recovery Environment now? This is optional.' $false)) { Write-Info 'Left alone.'; return [pscustomobject]@{ Result = 'declined'; Scan = $beforeScan } }
    }
    if (-not (Assert-SafetyNet)) { return [pscustomobject]@{ Result = 'nosafe'; Scan = $beforeScan } }
    $beforeText = Get-ReagentcInfoText $beforeScan.BeforeInfo
    $entry = [pscustomobject]@{ Type = 'WinReEnable'; Label = 'Windows Recovery Environment (turned on)'; BeforeInfo = $beforeText }
    try { Add-UndoEntry $entry } catch { Write-Bad ('Could not save the undo record, so Recovery was left as it was. ' + $_.Exception.Message); return [pscustomobject]@{ Result = 'noundo'; Scan = $beforeScan } }
    Write-Info 'Running reagentc /enable...'
    $run = Invoke-Reagentc @('/enable') 60
    $afterRun = Invoke-Reagentc @('/info') 30
    $afterInfo = $null
    if ($afterRun.Status -eq 'OK' -or $afterRun.Status -eq 'TimedOut') { $afterInfo = ConvertFrom-ReagentcInfo @($afterRun.Lines) }
    $afterScan = Get-WinReScan
    $afterScan.BeforeInfo = $beforeScan.BeforeInfo
    $afterScan.AfterInfo = $(if ($afterInfo) { $afterInfo } else { $afterScan.BeforeInfo })
    $afterScan.EnableAttempted = $true
    $ok = ($afterScan.Enabled -eq $true)
    if ($ok) {
        $afterScan.EnableResult = 'ok'
        Add-Action 'Recovery' 'Turned on the Windows Recovery Environment (reagentc /enable).' 'Undo option in this toolkit (runs reagentc /disable), or run "reagentc /disable" as administrator'
        Write-Good 'Windows Recovery Environment is on.'
        Write-Info 'Before (reagentc /info):'
        foreach ($l in @($beforeText -split "`n")) { if ($l) { Write-Info $l } }
        Write-Info 'After (reagentc /info):'
        foreach ($l in @((Get-ReagentcInfoText $afterScan.AfterInfo) -split "`n")) { if ($l) { Write-Info $l } }
        return [pscustomobject]@{ Result = 'ok'; Scan = $afterScan }
    }
    $afterScan.EnableResult = 'failed'
    try { Remove-UndoEntryById $entry.Id } catch { }
    $err = ''
    if ($run.Lines) { $err = ((@($run.Lines) | ForEach-Object { [string]$_ }) -join ' ') }
    Write-Bad 'Windows could not turn Recovery on. The recovery partition may be missing or too small. This toolkit never resizes disks, so nothing else was tried.'
    if ($err) { Write-Info $err }
    Write-Info 'Before (reagentc /info):'
    foreach ($l in @($beforeText -split "`n")) { if ($l) { Write-Info $l } }
    Write-Info 'After (reagentc /info):'
    foreach ($l in @((Get-ReagentcInfoText $afterScan.AfterInfo) -split "`n")) { if ($l) { Write-Info $l } }
    Add-Action 'Recovery' 'Tried to turn on Windows Recovery Environment (reagentc /enable) but Windows did not turn it on. Nothing was changed.' 'Nothing to undo: Recovery was not turned on.'
    return [pscustomobject]@{ Result = 'failed'; Scan = $afterScan }
}

function Restore-WinReEnable($E) {
    Write-Title 'Undo: turn Windows Recovery back off'
    Write-Warn 'Turning Recovery off means Reset this PC and Advanced startup may not work until it is turned on again.'
    $run = Invoke-Reagentc @('/disable') 60
    $ok = $false
    $after = Invoke-Reagentc @('/info') 30
    $info = ConvertFrom-ReagentcInfo @($after.Lines)
    if ($info.Status -eq 'OK' -and $info.Enabled -eq $false) { $ok = $true }
    elseif ($run.ExitCode -eq 0 -and $info.Status -ne 'OK') { $ok = $true }
    if ($ok) { Write-Good 'Windows Recovery Environment was turned back off.'; Add-Action 'Undo' 'Turned the Windows Recovery Environment back off (reagentc /disable).' 'Turn it on again with reagentc /enable, or use this toolkit.'; return $true }
    Write-Bad 'Windows did not turn Recovery back off.'
    return $false
}

function Show-WinReText {
    Write-Title 'Windows Recovery Environment'
    $s = Get-WinReScan
    $v = Get-WinReVerdict $s
    foreach ($l in @($v.Lines)) { Write-Info $l }
    if ($v.Sub) { Write-Info $v.Sub }
    if ($v.CanEnable) {
        $r = Invoke-WinReEnable
        if ($r.Scan) {
            $v2 = Get-WinReVerdict $r.Scan
            foreach ($l in @($v2.Lines)) { Write-Info $l }
        }
    }
}


# ---------------------------------------------------------------------
#  2.3.0 health cards, raw values, and samples
# ---------------------------------------------------------------------
function Get-V230RawText([string]$Kind, $Scan) {
    if (-not $Scan) { return 'not read' }
    try {
        switch ($Kind) {
            'support' {
                $id = $Scan.Identity
                $esu = $Scan.ConsumerEsu
                $idTxt = 'not read'
                if ($id) { $idTxt = ('family=' + (Format-RawVal $id.Family) + ', version=' + (Format-RawVal $id.Version) + ', group=' + (Format-RawVal $id.Group) + ', edition=' + (Format-RawVal $id.EditionId) + ', build=' + (Format-RawVal $id.Build) + $(if ($id.Ubr) { '.' + $id.Ubr } else { '' })) }
                $esuTxt = 'not read'
                if ($esu) { $esuTxt = ('state=' + (Format-RawVal $esu.State) + ', eligibility=' + (Format-RawVal $esu.Eligibility) + ', result=' + (Format-RawVal $esu.Result) + ', key present=' + (Format-RawVal $esu.KeyPresent)) }
                return ('Identity: ' + $idTxt + '. Consumer ESU: ' + $esuTxt + '.')
            }
            'space' {
                $old = $Scan.WindowsOld
                $rs = $Scan.Reserved
                $cs = $Scan.ComponentStore
                $oldTxt = 'not present'
                if ($old -and $old.Present) { $oldTxt = ('present, status=' + (Format-RawVal $old.Status) + ', bytes=' + (Format-RawVal $old.Bytes)) }
                $rsTxt = 'not read'
                if ($rs) { $rsTxt = ('status=' + (Format-RawVal $rs.Status) + ', enabled=' + (Format-RawVal $rs.Enabled) + ', bytes=' + (Format-RawVal $rs.Bytes)) }
                $csTxt = 'not run'
                if ($cs) { $csTxt = ('status=' + (Format-RawVal $cs.Status) + ', recommended=' + (Format-RawVal $cs.Recommended) + ', reclaimable packages=' + (Format-RawVal $cs.ReclaimablePackages) + ', actual bytes=' + (Format-RawVal $cs.ActualBytes)) }
                return ('Windows.old: ' + $oldTxt + '; reserved storage: ' + $rsTxt + '; component store: ' + $csTxt + '; upgrade in progress=' + (Format-RawVal $Scan.UpgradeInProgress) + '.')
            }
            'winre' {
                return ('status=' + (Format-RawVal $Scan.Status) + ', enabled=' + (Format-RawVal $Scan.Enabled) + ', has image=' + (Format-RawVal $Scan.HasImage) + ', source=' + (Format-RawVal $Scan.Source) + ', enable attempted=' + (Format-RawVal $Scan.EnableAttempted) + ', enable result=' + (Format-RawVal $Scan.EnableResult) + '.')
            }
        }
    } catch { return 'not read' }
    return 'not read'
}

function Get-V230HealthCards($S, [bool]$Detailed = $false) {
    $cards = @()
    if (-not $S) { return $cards }
    $pairs = @()
    if ($null -ne $S.PSObject.Properties['WinSupport']) { $pairs += ,@((Get-WinSupportCard $S.WinSupport), 'support', $S.WinSupport) }
    if ($null -ne $S.PSObject.Properties['WinSpace']) { $pairs += ,@((Get-WinSpaceCard $S.WinSpace), 'space', $S.WinSpace) }
    if ($null -ne $S.PSObject.Properties['WinRe']) { $pairs += ,@((Get-WinReCard $S.WinRe), 'winre', $S.WinRe) }
    foreach ($p in $pairs) {
        $c = $p[0]; if (-not $c) { continue }
        if ($Detailed) { $c.Sub = (([string]$c.Sub).TrimEnd() + "`n" + 'Raw values: ' + (Get-V230RawText $p[1] $p[2])) }
        $cards += $c
    }
    return $cards
}

function Get-V230Verdicts($S) {
    $v = @()
    if (-not $S) { return $v }
    if ($null -ne $S.PSObject.Properties['WinSupport']) { $v += ,@('Windows support', (Get-WinSupportVerdict $S.WinSupport)) }
    if ($null -ne $S.PSObject.Properties['WinSpace']) { $v += ,@('Leftover Windows space', (Get-WinSpaceVerdict $S.WinSpace)) }
    if ($null -ne $S.PSObject.Properties['WinRe']) { $v += ,@('Windows Recovery Environment', (Get-WinReVerdict $S.WinRe)) }
    return $v
}

function New-WinSupportSample([string]$Kind, [datetime]$AsOf = [datetime]::MinValue) {
    if ($AsOf -eq [datetime]::MinValue) { $AsOf = [datetime]'2026-11-26' }
    $readyOk = [pscustomobject]@{
        Checks = @(
            (New-ReadyCheck 'CPU cores' 'OK' 'CPU: 8 cores (2 or more needed).'),
            (New-ReadyCheck '64-bit CPU' 'OK' 'CPU: 64-bit.'),
            (New-ReadyCheck 'RAM' 'OK' 'RAM: 16 GB (4 GB or more needed).'),
            (New-ReadyCheck 'Storage' 'OK' 'Storage: 512 GB (64 GB or larger needed).'),
            (New-ReadyCheck 'Firmware' 'OK' 'Firmware: UEFI.'),
            (New-ReadyCheck 'Secure Boot' 'OK' 'Secure Boot: on.'),
            (New-ReadyCheck 'TPM' 'OK' 'TPM: version 2.0.')
        )
        FailCount = 0; NotReadCount = 0
        Summary = 'Looks like it meets the published Windows 11 minimums this toolkit checks.'
    }
    $esuNone = [pscustomobject]@{ State = 'NotConfirmed'; Label = 'Consumer ESU enrollment was not confirmed (the usual setting was not present). Check Settings > Windows Update.'; Eligibility = $null; Result = $null; KeyPresent = $false }
    $esuOn = [pscustomobject]@{ State = 'Enrolled'; Label = 'Consumer ESU looks enrolled (Microsoft account).'; Eligibility = 5; Result = 1; KeyPresent = $true }
    $id25 = [pscustomobject]@{ Family = 'Windows11'; Version = '25H2'; Group = 'Consumer'; ProductName = 'Windows 11 Home'; EditionId = 'Core'; DisplayVersion = '25H2'; Build = '26200'; Ubr = '1'; Architecture = '64-bit'; InstallationType = 'Client'; Caption = 'Windows 11 Home'; Label = 'Windows 11 Home 25H2 (build 26200.1)' }
    $id10 = [pscustomobject]@{ Family = 'Windows10'; Version = '22H2'; Group = 'Consumer'; ProductName = 'Windows 10 Home'; EditionId = 'Core'; DisplayVersion = '22H2'; Build = '19045'; Ubr = '6466'; Architecture = '64-bit'; InstallationType = 'Client'; Caption = 'Windows 10 Home'; Label = 'Windows 10 Home 22H2 (build 19045.6466)' }
    $id24 = [pscustomobject]@{ Family = 'Windows11'; Version = '24H2'; Group = 'Consumer'; ProductName = 'Windows 11 Pro'; EditionId = 'Professional'; DisplayVersion = '24H2'; Build = '26100'; Ubr = '1'; Architecture = '64-bit'; InstallationType = 'Client'; Caption = 'Windows 11 Pro'; Label = 'Windows 11 Pro 24H2 (build 26100.1)' }
    $idUnk = [pscustomobject]@{ Family = 'Windows11'; Version = '99H1'; Group = 'Consumer'; ProductName = 'Windows 11 Home'; EditionId = 'Core'; DisplayVersion = '99H1'; Build = '99999'; Ubr = '1'; Architecture = '64-bit'; InstallationType = 'Client'; Caption = 'Windows 11 Home'; Label = 'Windows 11 Home 99H1 (build 99999.1)' }
    switch ($Kind) {
        'out' { return [pscustomobject]@{ Status = 'OK'; Identity = $id10; ConsumerEsu = $esuNone; Ready = $readyOk; TakenAt = ''; AsOf = $AsOf } }
        'enrolled' { return [pscustomobject]@{ Status = 'OK'; Identity = $id10; ConsumerEsu = $esuOn; Ready = $readyOk; TakenAt = ''; AsOf = $AsOf } }
        'ended' { return [pscustomobject]@{ Status = 'OK'; Identity = $id24; ConsumerEsu = $esuNone; Ready = $null; TakenAt = ''; AsOf = $AsOf } }
        'unknown' { return [pscustomobject]@{ Status = 'OK'; Identity = $idUnk; ConsumerEsu = $esuNone; Ready = $null; TakenAt = ''; AsOf = $AsOf } }
        default { return [pscustomobject]@{ Status = 'OK'; Identity = $id25; ConsumerEsu = $esuNone; Ready = $null; TakenAt = ''; AsOf = $AsOf } }
    }
}

function New-WinSpaceSample([string]$Kind) {
    $none = [pscustomobject]@{ Present = $false; Status = 'OK'; Bytes = $null; Path = ''; Message = '' }
    $oldOk = [pscustomobject]@{ Present = $true; Status = 'OK'; Bytes = 12GB; Path = 'C:\Windows.old'; Message = '' }
    $rsOn = [pscustomobject]@{ Status = 'OK'; Enabled = $true; Bytes = 7GB; Message = '' }
    $rsNa = [pscustomobject]@{ Status = 'NeedsAdmin'; Enabled = $null; Bytes = $null; Message = 'Reserved storage size is only shown to administrators. Choose Restart as admin and say Yes to the Windows prompt.' }
    $csRec = [pscustomobject]@{ Status = 'OK'; Message = ''; Recommended = $true; ReclaimablePackages = 14; ActualBytes = 8GB; ExplorerBytes = 12GB; BackupsBytes = 3GB; CacheBytes = 1GB; LastCleanup = ''; Raw = @() }
    $base = @{ WindowsBt = $none; WindowsWs = $none; HiberBytes = $null; HiberOn = $null; DumpBytes = $null; UpgradeInProgress = $false; TakenAt = '' }
    switch ($Kind) {
        'old' { return [pscustomobject]($base + @{ WindowsOld = $oldOk; Reserved = $rsOn; ComponentStore = $null }) }
        'analyze' { return [pscustomobject]($base + @{ WindowsOld = $none; Reserved = $rsOn; ComponentStore = $csRec }) }
        'needsadmin' { return [pscustomobject]($base + @{ WindowsOld = $none; Reserved = $rsNa; ComponentStore = $null }) }
        default { return [pscustomobject]($base + @{ WindowsOld = $none; Reserved = $rsOn; ComponentStore = $null }) }
    }
}

function New-WinReSample([string]$Kind) {
    $onInfo = [pscustomobject]@{ Status = 'OK'; Enabled = $true; Location = '\\?\GLOBALROOT\device\harddisk0\partition4\Recovery\WindowsRE'; Message = ''; Raw = @('Windows RE status: Enabled', 'Windows RE location: \\?\GLOBALROOT\device\harddisk0\partition4\Recovery\WindowsRE') }
    $offInfo = [pscustomobject]@{ Status = 'OK'; Enabled = $false; Location = '\\?\GLOBALROOT\device\harddisk0\partition4\Recovery\WindowsRE'; Message = ''; Raw = @('Windows RE status: Disabled', 'Windows RE location: \\?\GLOBALROOT\device\harddisk0\partition4\Recovery\WindowsRE') }
    $noLoc = [pscustomobject]@{ Status = 'OK'; Enabled = $false; Location = ''; Message = ''; Raw = @('Windows RE status: Disabled') }
    $na = [pscustomobject]@{ Status = 'NeedsAdmin'; Enabled = $null; Location = ''; Message = 'reagentc /info needs administrator rights.'; Raw = @() }
    switch ($Kind) {
        'off-image' { return [pscustomobject]@{ Status = 'OK'; Enabled = $false; HasImage = $true; Source = 'reagentc'; Message = ''; BeforeInfo = $offInfo; AfterInfo = $null; EnableAttempted = $false; EnableResult = ''; Xml = $null; TakenAt = '' } }
        'off-noimage' { return [pscustomobject]@{ Status = 'OK'; Enabled = $false; HasImage = $false; Source = 'reagentc'; Message = ''; BeforeInfo = $noLoc; AfterInfo = $null; EnableAttempted = $false; EnableResult = ''; Xml = $null; TakenAt = '' } }
        'needsadmin' { return [pscustomobject]@{ Status = 'NeedsAdmin'; Enabled = $null; HasImage = $null; Source = ''; Message = $na.Message; BeforeInfo = $na; AfterInfo = $null; EnableAttempted = $false; EnableResult = ''; Xml = $null; TakenAt = '' } }
        'failed' { return [pscustomobject]@{ Status = 'OK'; Enabled = $false; HasImage = $true; Source = 'reagentc'; Message = ''; BeforeInfo = $offInfo; AfterInfo = $offInfo; EnableAttempted = $true; EnableResult = 'failed'; Xml = $null; TakenAt = '' } }
        default { return [pscustomobject]@{ Status = 'OK'; Enabled = $true; HasImage = $true; Source = 'reagentc'; Message = ''; BeforeInfo = $onInfo; AfterInfo = $null; EnableAttempted = $false; EnableResult = ''; Xml = $null; TakenAt = '' } }
    }
}

# =====================================================================
#  3.8.0: disk-error events, upgrade card, Smart App Control notice.
#  All read-only. Built-in Windows tools only (Get-WinEvent, CIM, registry).
# =====================================================================
$global:TK.DiskErrorDays = 30
# System-log IDs from storage drivers only. The same numbers are used by
# unrelated providers (Kernel-General 7/15/153, for example), so the
# provider is part of the filter.
$global:TK.DiskErrorIds = @(7, 11, 15, 51, 129, 153)
$global:TK.DiskErrorProviders = @('disk', 'storahci', 'stornvme', 'iaStorA', 'iaStorAC', 'iaStorAVC', 'iaStorV', 'nvme', 'amdsata', 'amd_sata', 'storport', 'atapi', 'Ntfs', 'Microsoft-Windows-Ntfs')

function Get-DiskErrorEventMeaning([int]$Id) {
    switch ($Id) {
        7   { return 'bad block on a drive' }
        11  { return 'drive controller error' }
        15  { return 'drive was not ready' }
        51  { return 'error while writing memory to the drive (paging)' }
        129 { return 'drive stopped responding and was reset' }
        153 { return 'drive read or write had to be retried' }
        default { return 'drive error' }
    }
}

function Get-DiskErrorScan([int]$Days = $global:TK.DiskErrorDays) {
    $ms = [int64]$Days * 86400000
    $ids = (@($global:TK.DiskErrorIds) | ForEach-Object { 'EventID=' + [int]$_ }) -join ' or '
    $prov = (@($global:TK.DiskErrorProviders) | ForEach-Object { "@Name='" + [string]$_ + "'" }) -join ' or '
    $xp = '*[System[Provider[' + $prov + '] and (' + $ids + ') and TimeCreated[timediff(@SystemTime) <= ' + $ms + ']]]'
    $r = [pscustomobject]@{ Status = 'OK'; Message = ''; Days = $Days; Events = @(); TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') }
    try {
        $ev = @(Get-WinEvent -LogName 'System' -FilterXPath $xp -MaxEvents 500 -ErrorAction Stop)
        $r.Events = @($ev | ForEach-Object { [pscustomobject]@{ Id = [int]$_.Id; Provider = [string]$_.ProviderName; Time = $(try { ([datetime]$_.TimeCreated).ToString('yyyy-MM-dd HH:mm') } catch { '' }) } })
    } catch {
        $m = [string]$_.Exception.Message
        if ($m -match 'No events were found' -or [string]$_.FullyQualifiedErrorId -match 'NoMatchingEventsFound') { return $r }
        if (($_.Exception -is [System.UnauthorizedAccessException]) -or (Test-DeniedText $m)) { $r.Status = 'NeedsAdmin'; $r.Message = (($m -split "`r?`n")[0]); return $r }
        $r.Status = 'Error'; $r.Message = (($m -split "`r?`n")[0])
    }
    return $r
}

function Get-DiskErrorVerdict($Scan) {
    $sub = 'From the Windows System log: storage driver events 7, 11, 15, 51, 129 and 153 in the last ' + [string]$global:TK.DiskErrorDays + ' days. Read-only, nothing was changed.'
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Text = 'The disk error check did not run.'; Sub = $sub } }
    if ($Scan.Status -ne 'OK') { return [pscustomobject]@{ Level = 'Unknown'; Text = ('Not checked: Windows did not let this account read the System log (' + [string]$Scan.Message + ').'); Sub = $sub } }
    $ev = @($Scan.Events)
    if ($ev.Count -eq 0) { return [pscustomobject]@{ Level = 'Good'; Text = ('No drive errors in the Windows System log in the last ' + [string]$Scan.Days + ' days.'); Sub = $sub } }
    $parts = @()
    foreach ($g in @($ev | Group-Object Id | Sort-Object @{ Expression = { $_.Count }; Descending = $true }, @{ Expression = { [int]$_.Name }; Descending = $false })) { $parts += ([string]$g.Count + ' x ' + (Get-DiskErrorEventMeaning ([int]$g.Name)) + ' (event ' + [string]$g.Name + ')') }
    $last = [string](@($ev | Sort-Object Time -Descending)[0].Time)
    $serious = @($ev | Where-Object { $_.Id -in @(7, 11, 51) }).Count
    $level = 'Look'
    if ($serious -gt 0 -or $ev.Count -ge 10) { $level = 'Attention' }
    $t = 'Windows logged ' + (Format-Count ([int]$ev.Count) 'drive error') + ' in the last ' + [string]$Scan.Days + ' days: ' + ($parts -join '; ') + '. Latest: ' + $last + '. Back up the files that matter first, then check the drive and its cable.'
    if ($level -eq 'Look') { $t = $t + ' A few retries can come from a loose cable or a USB drive being unplugged.' }
    return [pscustomobject]@{ Level = $level; Text = $t; Sub = $sub }
}

# Memory slots, max memory, board and BIOS. Reuses Get-RamSpeedInfo for the sticks.
function Get-UpgradeScan {
    $r = [ordered]@{ SlotsTotal = $null; SlotsUsed = $null; MaxGB = $null; InstalledGB = $null; Board = ''; Bios = ''; BiosDate = ''; IsLaptop = $false; Error = '' }
    try {
        $arr = @(Get-CimInstance Win32_PhysicalMemoryArray -ErrorAction Stop | Where-Object { $null -eq $_.Use -or [int]$_.Use -eq 3 })
        if ($arr.Count -gt 0) {
            $slots = 0; $maxKb = [double]0
            foreach ($a in $arr) {
                if ($a.MemoryDevices) { $slots += [int]$a.MemoryDevices }
                $k = [double]0
                try { if ($a.MaxCapacityEx) { $k = [double]$a.MaxCapacityEx } } catch { }
                if ($k -le 0) { try { if ($a.MaxCapacity) { $k = [double]$a.MaxCapacity } } catch { } }
                $maxKb += $k
            }
            if ($slots -gt 0) { $r.SlotsTotal = $slots }
            if ($maxKb -gt 0) { $r.MaxGB = [math]::Round($maxKb / 1MB, 0) }
        }
    } catch { $r.Error = (([string]$_.Exception.Message) -split "`r?`n")[0] }
    try {
        $ram = Get-RamSpeedInfo
        if ($ram) { $r.SlotsUsed = @($ram.Sticks).Count; $r.InstalledGB = $ram.TotalGB }
    } catch { }
    try { $b = Get-CimInstance Win32_BaseBoard -ErrorAction Stop | Select-Object -First 1; $r.Board = ((([string]$b.Manufacturer) + ' ' + ([string]$b.Product)).Trim()) } catch { }
    try {
        $bi = Get-CimInstance Win32_BIOS -ErrorAction Stop | Select-Object -First 1
        $r.Bios = ([string]$bi.SMBIOSBIOSVersion).Trim()
        try { if ($bi.ReleaseDate) { $r.BiosDate = ([datetime]$bi.ReleaseDate).ToString('yyyy-MM-dd') } } catch { }
    } catch { }
    try {
        $enc = Get-CimInstance Win32_SystemEnclosure -ErrorAction Stop | Select-Object -First 1
        foreach ($t in @($enc.ChassisTypes)) { if ([int]$t -in @(8, 9, 10, 11, 12, 14, 30, 31, 32)) { $r.IsLaptop = $true } }
    } catch { }
    return [pscustomobject]$r
}

function Get-UpgradeVerdict($Scan, $Snap = $null) {
    $sub = 'From Windows'' hardware tables (CIM). Read-only. The maximum is what the board reports; check the maker''s manual before buying.'
    if (-not $Scan) { return [pscustomobject]@{ Level = 'Unknown'; Text = 'The upgrade check did not run.'; Sub = $sub } }
    $lines = @()
    $level = 'Good'
    if ($null -ne $Scan.SlotsTotal -and $null -ne $Scan.SlotsUsed) {
        $free = [int]$Scan.SlotsTotal - [int]$Scan.SlotsUsed
        if ($free -lt 0) { $free = 0 }
        $lines += ('Memory: ' + [string]$Scan.InstalledGB + ' GB in ' + [string]$Scan.SlotsUsed + ' of ' + [string]$Scan.SlotsTotal + ' slots (' + [string]$free + ' free)' + $(if ($Scan.MaxGB) { '; the board reports up to ' + [string]$Scan.MaxGB + ' GB' } else { '' }) + '.')
    } elseif ($null -ne $Scan.InstalledGB) { $lines += ('Memory: ' + [string]$Scan.InstalledGB + ' GB installed. Windows did not report the number of slots.') }
    else { $lines += 'Windows did not report the memory slots.' }
    try {
        if ($null -ne $Scan.InstalledGB -and [double]$Scan.InstalledGB -le [double]$global:TK.LowRamMaxGB) {
            $level = 'Look'
            $lines += 'With ' + [string]$Scan.InstalledGB + ' GB, more memory is the upgrade most likely to help.'
        }
    } catch { }
    try {
        if ($Snap -and $Snap.PSObject.Properties['Trim'] -and $Snap.Trim) {
            $sysd = ([string]$Snap.SystemDrive).TrimEnd('\').ToUpperInvariant()
            if (-not $sysd) { $sysd = 'C:' }
            $hdd = @(@($Snap.Trim.Hdds) | Where-Object { ([string]$_).TrimEnd('\').ToUpperInvariant() -eq $sysd })
            if ($hdd.Count -gt 0) { $level = 'Look'; $lines += 'Windows is on a hard disk (HDD). Moving to an SSD is the biggest speed upgrade for this PC.' }
        }
    } catch { }
    if ($Scan.Board) { $lines += ('Board: ' + [string]$Scan.Board + '.') }
    if ($Scan.Bios) { $lines += ('BIOS: ' + [string]$Scan.Bios + $(if ($Scan.BiosDate) { ' (' + [string]$Scan.BiosDate + ')' } else { '' }) + '. Update the BIOS only from the board or PC maker''s page, and only if they recommend it.') }
    if ($Scan.IsLaptop) { $lines += 'This is a laptop: memory is often soldered and slot counts can be wrong. Check the maker''s manual before buying parts.' }
    $lines += 'Free M.2 or SATA bays cannot be read from Windows; check the manual or open the case.'
    return [pscustomobject]@{ Level = $level; Text = ($lines -join ' '); Sub = $sub }
}

function Get-V380HealthCards($S, [bool]$Detailed = $false) {
    $cards = @()
    if (-not $S) { return $cards }
    if ($null -ne $S.PSObject.Properties['DiskErrors'] -and $S.DiskErrors) {
        $v = Get-DiskErrorVerdict $S.DiskErrors
        $btn = @()
        if ($v.Level -eq 'Attention' -or $v.Level -eq 'Look') { $btn = @(@{ Text = 'Open Event Viewer'; Action = 'open:eventvwr.msc' }) }
        $cards += @{ Title = 'Disk errors'; Level = $v.Level; Text = $v.Text; Sub = $v.Sub; Buttons = $btn; NeedsAdmin = $false }
    }
    if ($null -ne $S.PSObject.Properties['Upgrade'] -and $S.Upgrade) {
        $v = Get-UpgradeVerdict $S.Upgrade $S
        $cards += @{ Title = 'Upgrade options'; Level = $v.Level; Text = $v.Text; Sub = $v.Sub; Buttons = @(); NeedsAdmin = $false }
    }
    return $cards
}

# Smart App Control (Windows 11). 0 = off, 1 = on, 2 = evaluation.
# On Windows 10 the value does not exist. Read-only.
function Get-SmartAppControlState {
    $v = $null
    try {
        $p = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' -Name 'VerifiedAndReputablePolicyState' -ErrorAction Stop
        $v = [int]$p.VerifiedAndReputablePolicyState
    } catch { $v = $null }
    switch ($v) {
        1 { return 'On' }
        2 { return 'Evaluation' }
        0 { return 'Off' }
        default { return 'NotPresent' }
    }
}

function Get-SmartAppControlMessage([string]$State = '') {
    if (-not $State) { $State = Get-SmartAppControlState }
    if ($State -eq 'On') { return 'Smart App Control is on for this PC. It blocks apps it cannot vouch for, including this unsigned toolkit, and has no per-app exception. If the toolkit is blocked here, do not turn Smart App Control off just for it: use another way to help this PC.' }
    if ($State -eq 'Evaluation') { return 'Smart App Control is in evaluation mode on this PC. Windows may turn it on later; then this unsigned toolkit can be blocked here.' }
    return ''
}

function Show-DiskAndUpgradeText {
    Write-Title 'Disk errors and upgrade options'
    $d = Get-DiskErrorVerdict (Get-DiskErrorScan)
    Write-Info ('Disk errors [' + $d.Level + ']: ' + $d.Text)
    $u = Get-UpgradeVerdict (Get-UpgradeScan)
    Write-Info ('Upgrade options: ' + $u.Text)
    Write-Info 'Read-only. Nothing was changed.'
}
