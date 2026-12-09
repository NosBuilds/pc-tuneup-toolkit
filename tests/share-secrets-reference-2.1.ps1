# Reference copy of Get-ShareSecrets as it was in 2.1 (batch 2). The test suite loads it and checks that the
# current version (one CIM session and time limits) still collects exactly the same list of private values.
function Get-ShareSecrets {
    $list = New-Object System.Collections.ArrayList
    $add = { param($Kind, $Value) $v = ([string]$Value).Trim(); if ($v) { [void]$list.Add([pscustomobject]@{ Kind = $Kind; Value = $v }) } }
    & $add 'PC name' $env:COMPUTERNAME
    try { & $add 'PC name' ([Net.Dns]::GetHostName()) } catch { }
    & $add 'user' $env:USERNAME
    & $add 'user' $env:USERDOMAIN
    if ($env:USERPROFILE) { & $add 'user' (Split-Path -Leaf $env:USERPROFILE) }
    try { foreach ($p in @(Get-CimInstance Win32_UserProfile -ErrorAction Stop)) { if ($p.LocalPath -match '\\Users\\') { & $add 'user' (Split-Path -Leaf ([string]$p.LocalPath)) } } } catch { }
    try { foreach ($u in @(Get-CimInstance Win32_UserAccount -Filter 'LocalAccount=True' -ErrorAction Stop)) { & $add 'user' $u.Name; & $add 'user' $u.FullName } } catch { }
    try { $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop; & $add 'PC name' $cs.Name; & $add 'user' $cs.PrimaryOwnerName; & $add 'user' $cs.Domain; if ($cs.UserName) { & $add 'user' (([string]$cs.UserName) -split '\\')[-1] } } catch { }
    try { foreach ($b in @(Get-CimInstance Win32_BIOS -ErrorAction Stop)) { & $add 'serial' $b.SerialNumber } } catch { }
    try { foreach ($b in @(Get-CimInstance Win32_BaseBoard -ErrorAction Stop)) { & $add 'serial' $b.SerialNumber } } catch { }
    try { foreach ($b in @(Get-CimInstance Win32_ComputerSystemProduct -ErrorAction Stop)) { & $add 'serial' $b.IdentifyingNumber; & $add 'serial' $b.UUID } } catch { }
    try { foreach ($b in @(Get-CimInstance Win32_SystemEnclosure -ErrorAction Stop)) { & $add 'serial' $b.SerialNumber } } catch { }
    try { foreach ($d in @(Get-CimInstance Win32_DiskDrive -ErrorAction Stop)) { & $add 'drive serial' $d.SerialNumber } } catch { }
    try { foreach ($d in @(Get-CimInstance Win32_PhysicalMedia -ErrorAction Stop)) { & $add 'drive serial' $d.SerialNumber } } catch { }
    try { foreach ($d in @(Get-PhysicalDisk -ErrorAction Stop)) { & $add 'drive serial' $d.SerialNumber; & $add 'drive serial' $d.UniqueId } } catch { }
    try {
        foreach ($v in @(Get-CimInstance Win32_LogicalDisk -ErrorAction Stop)) {
            $s = [string]$v.VolumeSerialNumber
            if ($s -match '^[0-9A-Fa-f]{8}$') { & $add 'drive serial' $s; & $add 'drive serial' ($s.Substring(0, 4) + '-' + $s.Substring(4)) }
        }
    } catch { }
    try { foreach ($v in @(Get-CimInstance Win32_Volume -ErrorAction Stop)) { if ($v.DeviceID) { & $add 'drive serial' (([string]$v.DeviceID) -replace '^\\\\\?\\Volume\{([^}]+)\}\\$', '$1') } } } catch { }
    try { foreach ($n in @(Get-CimInstance Win32_NetworkAdapter -ErrorAction Stop)) { & $add 'MAC' $n.MACAddress } } catch { }
    try { foreach ($n in @(Get-NetConnectionProfile -ErrorAction Stop)) { & $add 'network name' $n.Name } } catch { }
    try {
        foreach ($k in @(Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\NetworkList\Profiles' -ErrorAction Stop)) {
            try { & $add 'network name' (Get-ItemProperty -LiteralPath $k.PSPath -Name ProfileName -ErrorAction Stop).ProfileName } catch { }
        }
    } catch { }
    try { & $add 'serial' (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name ProductId -ErrorAction Stop).ProductId } catch { }
    try { & $add 'user' (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name RegisteredOwner -ErrorAction Stop).RegisteredOwner } catch { }
    return @($list)
}
