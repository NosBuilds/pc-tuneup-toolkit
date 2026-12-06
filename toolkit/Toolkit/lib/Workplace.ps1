# =====================================================================
#  Workplace.ps1 - 2.9.0 work or school join, report-only.
#  Reads documented dsregcmd /status YES/NO flags and Win32_ComputerSystem
#  PartOfDomain. Never joins, leaves, or unenrolls. Never stores or shows
#  tenant, device, or domain names. The card is Info only (or Unknown
#  when not read). It is never included in the shareable summary.
# =====================================================================

$global:TK.WorkplaceSettingsUri = 'ms-settings:workplace'
$global:TK.WorkplaceHelp = 'https://learn.microsoft.com/en-us/intune/user-help/troubleshooting/troubleshoot-device-access-windows'

function Get-DsregFlagValue([string]$Text, [string]$Name) {
    if (-not $Text) { return $null }
    $m = [regex]::Match($Text, ('(?im)^\s*' + [regex]::Escape($Name) + '\s*:\s*(YES|NO)\s*$'))
    if (-not $m.Success) { return $null }
    return ($m.Groups[1].Value -eq 'YES')
}

function Get-DsregStatusText {
    $exe = $null
    try {
        if (Get-Command Get-System32Exe -ErrorAction SilentlyContinue) { $exe = Get-System32Exe 'dsregcmd.exe' }
    } catch { }
    if (-not $exe) {
        $p = Join-Path $env:SystemRoot 'System32\dsregcmd.exe'
        if (Test-Path -LiteralPath $p) { $exe = $p }
    }
    if (-not $exe) { return $null }
    try {
        if (Get-Command Invoke-NativeTimed -ErrorAction SilentlyContinue) {
            $r = Invoke-NativeTimed $exe @('/status') 20
            if ($r -and $r.Status -eq 'OK') { return ((@($r.Lines) | ForEach-Object { [string]$_ }) -join [Environment]::NewLine) }
        }
        $out = & $exe /status 2>$null | Out-String
        return [string]$out
    } catch { return $null }
}

# Parse only documented YES/NO flags. Ignore every other field (TenantId,
# DeviceId, DomainName, MDM URLs, keys, and similar).
function ConvertFrom-DsregStatus([string]$Text) {
    return [pscustomobject]@{
        AzureAdJoined   = (Get-DsregFlagValue $Text 'AzureAdJoined')
        DomainJoined    = (Get-DsregFlagValue $Text 'DomainJoined')
        EnterpriseJoined = (Get-DsregFlagValue $Text 'EnterpriseJoined')
        WorkplaceJoined = (Get-DsregFlagValue $Text 'WorkplaceJoined')
        Status          = $(if ($Text) { 'OK' } else { 'NotRead' })
    }
}

function Get-PartOfDomainFlag {
    try {
        $cs = Get-CimInstance -ClassName Win32_ComputerSystem -OperationTimeoutSec 10 -ErrorAction Stop
        if ($null -eq $cs) { return $null }
        if ($null -eq $cs.PartOfDomain) { return $null }
        return [bool]$cs.PartOfDomain
    } catch { return $null }
}

function Get-WorkSchoolScan {
    $taken = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $r = [pscustomobject]@{
        Status = 'NotRead'
        AzureAdJoined = $null
        DomainJoined = $null
        EnterpriseJoined = $null
        WorkplaceJoined = $null
        PartOfDomain = $null
        TakenAt = $taken
    }
    $part = Get-PartOfDomainFlag
    $r.PartOfDomain = $part
    $text = $null
    try { $text = Get-DsregStatusText } catch { $text = $null }
    $flags = ConvertFrom-DsregStatus $text
    if ($flags.Status -eq 'OK') {
        $r.AzureAdJoined = $flags.AzureAdJoined
        $r.DomainJoined = $flags.DomainJoined
        $r.EnterpriseJoined = $flags.EnterpriseJoined
        $r.WorkplaceJoined = $flags.WorkplaceJoined
    }
    $anyFlag = $false
    foreach ($n in @('AzureAdJoined', 'DomainJoined', 'EnterpriseJoined', 'WorkplaceJoined', 'PartOfDomain')) {
        if ($null -ne $r.$n) { $anyFlag = $true; break }
    }
    if ($anyFlag) { $r.Status = 'OK' } else { $r.Status = 'NotRead' }
    return $r
}

function Test-WorkSchoolDomainJoined($Scan) {
    if (-not $Scan) { return $false }
    if ($Scan.DomainJoined -eq $true) { return $true }
    if ($Scan.EnterpriseJoined -eq $true) { return $true }
    if ($Scan.PartOfDomain -eq $true) { return $true }
    return $false
}

function Get-WorkSchoolVerdict($Scan) {
    $sub = 'This card reports whether this PC is joined to a work or school organization, from Windows'' own join flags. It never connects, disconnects, or changes those settings. Open Access work or school in Settings to review them. This toolkit does not include this card in the shareable summary.'
    $btns = @(
        @{ Text = 'Open Access work or school'; Action = ('open:' + $global:TK.WorkplaceSettingsUri); Kind = 'outline' }
    )
    if (-not $Scan -or $Scan.Status -eq 'NotRead') {
        return [pscustomobject]@{
            Level = 'Unknown'
            Lines = @('Work or school status was not read.')
            ShareLines = @()
            Sub = $sub; Buttons = $btns; NeedsAdmin = $false
            IncludeInShare = $false
        }
    }
    $domain = Test-WorkSchoolDomainJoined $Scan
    $entra = ($Scan.AzureAdJoined -eq $true)
    $work = ($Scan.WorkplaceJoined -eq $true)
    $lines = @()
    if (-not $domain -and -not $entra -and -not $work) {
        $lines += 'This PC is not connected to a work or school account, and it is not joined to a work domain.'
    } elseif ($domain -and $entra) {
        $lines += 'This PC is joined both to a work domain and to a work or school organization.'
    } elseif ($entra) {
        $lines += 'This PC is joined to a work or school organization (Microsoft Entra ID).'
    } elseif ($domain) {
        $lines += 'This PC is joined to a work or school domain.'
    }
    if ($work -and -not $entra) {
        $lines += 'A work or school account is added on this sign-in. That is not the same as this PC being fully joined to the organization.'
    } elseif ($work -and $entra) {
        $lines += 'A work or school account is also added on this sign-in.'
    }
    if ($domain -or $entra -or $work) {
        $lines += 'Some settings may be managed by that organization. This toolkit leaves workplace policy alone (for example it will not fight a policy that turns restore points off, and it will not change domain time).'
    }
    return [pscustomobject]@{
        Level = 'Info'
        Lines = $lines
        ShareLines = @()
        Sub = $sub; Buttons = $btns; NeedsAdmin = $false
        IncludeInShare = $false
    }
}

function Get-WorkSchoolCard($Scan) {
    $v = Get-WorkSchoolVerdict $Scan
    return @{
        Title = 'Work or school'
        Level = $v.Level
        Text = ($v.Lines -join ' ')
        ShareText = ''
        Sub = $v.Sub
        Buttons = @($v.Buttons)
        NeedsAdmin = $false
        IncludeInShare = $false
    }
}

function Get-WorkSchoolRawText($Scan) {
    if (-not $Scan -or $Scan.Status -eq 'NotRead') { return 'status=not read.' }
    $parts = @(
        'azureAdJoined=' + $(if ($null -eq $Scan.AzureAdJoined) { 'not read' } elseif ($Scan.AzureAdJoined) { 'yes' } else { 'no' })
        'domainJoined=' + $(if ($null -eq $Scan.DomainJoined) { 'not read' } elseif ($Scan.DomainJoined) { 'yes' } else { 'no' })
        'enterpriseJoined=' + $(if ($null -eq $Scan.EnterpriseJoined) { 'not read' } elseif ($Scan.EnterpriseJoined) { 'yes' } else { 'no' })
        'workplaceJoined=' + $(if ($null -eq $Scan.WorkplaceJoined) { 'not read' } elseif ($Scan.WorkplaceJoined) { 'yes' } else { 'no' })
        'partOfDomain=' + $(if ($null -eq $Scan.PartOfDomain) { 'not read' } elseif ($Scan.PartOfDomain) { 'yes' } else { 'no' })
    )
    return ($parts -join ', ') + '.'
}

function New-WorkSchoolSample([string]$Kind) {
    $base = [pscustomobject]@{
        Status = 'OK'
        AzureAdJoined = $false
        DomainJoined = $false
        EnterpriseJoined = $false
        WorkplaceJoined = $false
        PartOfDomain = $false
        TakenAt = '2026-11-26 12:00:00'
    }
    switch ($Kind) {
        'domain' {
            $base.DomainJoined = $true; $base.PartOfDomain = $true
        }
        'entra' {
            $base.AzureAdJoined = $true
        }
        'hybrid' {
            $base.AzureAdJoined = $true; $base.DomainJoined = $true; $base.PartOfDomain = $true
        }
        'workplace' {
            $base.WorkplaceJoined = $true
        }
        'notread' {
            $base.Status = 'NotRead'
            $base.AzureAdJoined = $null; $base.DomainJoined = $null
            $base.EnterpriseJoined = $null; $base.WorkplaceJoined = $null
            $base.PartOfDomain = $null
        }
        'leaky' {
            $base.AzureAdJoined = $true
            $base | Add-Member -NotePropertyName DomainName -NotePropertyValue 'CONTOSO.example' -Force
            $base | Add-Member -NotePropertyName TenantId -NotePropertyValue 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee' -Force
            $base | Add-Member -NotePropertyName DeviceId -NotePropertyValue 'ffffffff-1111-2222-3333-444444444444' -Force
            $base | Add-Member -NotePropertyName MdmUrl -NotePropertyValue 'https://enrollment.manage.microsoft.com' -Force
        }
        default { }
    }
    return $base
}

function Get-V290HealthCards($S, [bool]$Detailed = $false) {
    $cards = @()
    if (-not $S) { return $cards }
    if ($null -ne $S.PSObject.Properties['WorkSchool'] -and $S.WorkSchool) {
        $c = Get-WorkSchoolCard $S.WorkSchool
        if ($Detailed) { $c.Sub = (([string]$c.Sub).TrimEnd() + "`n" + 'Raw values: ' + (Get-WorkSchoolRawText $S.WorkSchool)) }
        $cards += $c
    }
    return $cards
}

function Show-WorkSchoolText {
    Write-Title 'Work or school'
    $v = Get-WorkSchoolVerdict (Get-WorkSchoolScan)
    Write-Info ('Result: ' + $(if ($v.Level) { $v.Level } else { 'not read' }))
    foreach ($l in @($v.Lines)) { Write-Info $l }
    Write-Info $v.Sub
    Write-Info 'This card is not included in the shareable summary.'
}
