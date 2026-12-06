# =====================================================================
#  Network.ps1 - connection / ping check (1.8.0; 1.9.0 adds a warm repeat DNS lookup). Read-only.
#  Pings the router (default gateway), 1.1.1.1, 8.8.8.8 and
#  www.microsoft.com about 20 times each with .NET's built-in Ping, times
#  a DNS name lookup (first and repeat), and turns the numbers into plain words.
#  Nothing is changed and nothing is sent except the pings and the lookup.
# =====================================================================
$global:TK.NetPingCount   = 20
$global:TK.NetPingTimeout = 1000     # ms per ping
$global:TK.NetPingGap     = 100      # ms between pings
$global:TK.NetDnsName     = 'www.microsoft.com'
$global:TK.NetPublic      = @(@{ Label = 'Cloudflare (1.1.1.1)'; Host = '1.1.1.1' }, @{ Label = 'Google (8.8.8.8)'; Host = '8.8.8.8' })
# Thresholds (plain verdicts). Router = this PC to the router; Internet = the best public target.
$global:TK.NetRouterAvgMs    = @{ 'Ethernet' = 5; 'Wi-Fi' = 20; 'Other' = 20 }
$global:TK.NetRouterJitterMs = @{ 'Ethernet' = 5; 'Wi-Fi' = 15; 'Other' = 15 }
$global:TK.NetRouterLossPct  = 3
$global:TK.NetNetAvgMs       = 80
$global:TK.NetNetJitterMs    = 20
$global:TK.NetNetLossPct     = 2
$global:TK.NetDnsSlowMs      = 150   # judged on the warm (repeat) lookup; the first one can include start-up time
$global:TK.NetWifiWeakPct    = 50

# ---------------------------------------------------------------------
#  Readers (each one small, so tests can stand in for them)
# ---------------------------------------------------------------------
# Default route: Gateway (IPv4), InterfaceIndex, InterfaceAlias. $null if there is none.
function Get-NetDefaultRoute {
    if (Get-Command -Name Get-NetRoute -ErrorAction SilentlyContinue) {
        try {
            $routes = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop | Where-Object { $_.NextHop -and $_.NextHop -ne '0.0.0.0' })
            $best = $routes | Sort-Object { [int]$_.RouteMetric + [int]$_.InterfaceMetric } | Select-Object -First 1
            if ($best) { return [pscustomobject]@{ Gateway = [string]$best.NextHop; InterfaceIndex = [int]$best.ifIndex; InterfaceAlias = [string]$best.InterfaceAlias } }
        } catch { }
    }
    try {
        foreach ($a in @(Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled = TRUE' -ErrorAction Stop)) {
            $gw = @($a.DefaultIPGateway | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' -and $_ -ne '0.0.0.0' }) | Select-Object -First 1
            if ($gw) { return [pscustomobject]@{ Gateway = [string]$gw; InterfaceIndex = [int]$a.InterfaceIndex; InterfaceAlias = [string]$a.Description } }
        }
    } catch { }
    return $null
}

# Kind: 'Wi-Fi', 'Ethernet' or 'Other', from the adapter that carries the default route.
function Get-NetLinkInfo($Route) {
    $o = [pscustomobject]@{ Kind = 'Other'; Name = ''; Description = ''; LinkSpeed = '' }
    if (-not $Route) { return $o }
    $a = $null
    if (Get-Command -Name Get-NetAdapter -ErrorAction SilentlyContinue) {
        try { $a = Get-NetAdapter -InterfaceIndex ([int]$Route.InterfaceIndex) -ErrorAction Stop } catch { }
    }
    if ($a) {
        $o.Name = [string]$a.Name; $o.Description = [string]$a.InterfaceDescription; $o.LinkSpeed = [string]$a.LinkSpeed
        $o.Kind = Get-NetLinkKind ([string]$a.PhysicalMediaType) ([string]$a.NdisPhysicalMedium) ([string]$a.MediaType) ($o.Name + ' ' + $o.Description)
    } else {
        $o.Description = [string]$Route.InterfaceAlias
        $o.Kind = Get-NetLinkKind '' '' '' ([string]$Route.InterfaceAlias)
    }
    return $o
}

# Pure: decides Wi-Fi / Ethernet / Other from the adapter fields.
function Get-NetLinkKind([string]$PhysicalMediaType, [string]$NdisPhysicalMedium, [string]$MediaType, [string]$Names) {
    if ($PhysicalMediaType -match '802\.11|Wireless LAN|Native 802' -or $NdisPhysicalMedium -eq '9' -or $NdisPhysicalMedium -match 'Native802_11') { return 'Wi-Fi' }
    if ($Names -match 'Wi-?Fi|Wireless|WLAN|802\.11') { return 'Wi-Fi' }
    if ($Names -match 'VPN|TAP-|WireGuard|Tailscale|ZeroTier|Hyper-V|vEthernet|Virtual|Bluetooth|Cellular|Mobile Broadband') { return 'Other' }
    if ($PhysicalMediaType -match '802\.3' -or $NdisPhysicalMedium -eq '14' -or $Names -match 'Ethernet|GbE|Gigabit|Realtek PCIe|Intel\(R\) Ethernet|Killer E') { return 'Ethernet' }
    if ($MediaType -match '802\.3') { return 'Ethernet' }
    return 'Other'
}

# Wi-Fi signal in percent from "netsh wlan show interfaces" (read-only). $null if unknown.
function Get-WifiSignal {
    try {
        $out = @(& netsh wlan show interfaces 2>$null | ForEach-Object { [string]$_ })
        return (ConvertFrom-WifiSignalText ($out -join "`n"))
    } catch { return $null }
}

function ConvertFrom-WifiSignalText([string]$Text) {
    $m = [regex]::Match($Text, '(?im)^\s*Signal\s*:\s*(\d{1,3})\s*%')
    if ($m.Success) { return [int]$m.Groups[1].Value }
    return $null
}

# One series of pings. Returns a list of round-trip times in ms, $null for a lost ping.
# Also returns Error when the target could not be pinged at all (e.g. no route).
function Invoke-PingSeries([string]$Target, [int]$Count = $global:TK.NetPingCount, [int]$TimeoutMs = $global:TK.NetPingTimeout, [int]$GapMs = $global:TK.NetPingGap) {
    $rtts = @(); $err = ''
    $p = New-Object System.Net.NetworkInformation.Ping
    try {
        for ($i = 0; $i -lt $Count; $i++) {
            try {
                $r = $p.Send($Target, $TimeoutMs)
                if ($r.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) { $rtts += [int]$r.RoundtripTime } else { $rtts += $null; if (-not $err) { $err = [string]$r.Status } }
            } catch {
                $rtts += $null
                if (-not $err) { $m = $_.Exception; while ($m.InnerException) { $m = $m.InnerException }; $err = (([string]$m.Message) -split "`r?`n")[0] }
            }
            if ($GapMs -gt 0 -and $i -lt $Count - 1) { Start-Sleep -Milliseconds $GapMs }
        }
    } finally { try { $p.Dispose() } catch { } }
    return [pscustomobject]@{ Target = $Target; Rtts = $rtts; Error = $err }
}

# Pure: average, min, max, jitter (average change between back-to-back replies) and loss.
function Measure-PingStats($Rtts) {
    $all = @($Rtts)
    $sent = $all.Count
    $ok = @($all | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ })
    $o = [pscustomobject]@{ Sent = $sent; Received = $ok.Count; LossPct = 0.0; AvgMs = $null; MinMs = $null; MaxMs = $null; JitterMs = $null }
    if ($sent -gt 0) { $o.LossPct = [math]::Round(100.0 * ($sent - $ok.Count) / $sent, 1) }
    if ($ok.Count -gt 0) {
        $o.AvgMs = [math]::Round((($ok | Measure-Object -Average).Average), 1)
        $o.MinMs = [double](($ok | Measure-Object -Minimum).Minimum)
        $o.MaxMs = [double](($ok | Measure-Object -Maximum).Maximum)
        if ($ok.Count -gt 1) {
            $sum = 0.0
            for ($i = 1; $i -lt $ok.Count; $i++) { $sum += [math]::Abs($ok[$i] - $ok[$i - 1]) }
            $o.JitterMs = [math]::Round($sum / ($ok.Count - 1), 1)
        } else { $o.JitterMs = 0.0 }
    }
    return $o
}

# Times one DNS lookup (not from the local cache when Resolve-DnsName is there).
function Measure-DnsLookup([string]$Name = $global:TK.NetDnsName) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $addr = ''; $err = ''
    try {
        if (Get-Command -Name Resolve-DnsName -ErrorAction SilentlyContinue) {
            $r = @(Resolve-DnsName -Name $Name -Type A -DnsOnly -NoHostsFile -ErrorAction Stop | Where-Object { $_.IPAddress })
            if ($r.Count -gt 0) { $addr = [string]$r[0].IPAddress }
        } else {
            $r = @([System.Net.Dns]::GetHostAddresses($Name) | Where-Object { $_.AddressFamily -eq 'InterNetwork' })
            if ($r.Count -gt 0) { $addr = $r[0].ToString() }
        }
        if (-not $addr) { $err = 'No address came back.' }
    } catch { $err = (([string]$_.Exception.Message) -split "`r?`n")[0] }
    $sw.Stop()
    return [pscustomobject]@{ Name = $Name; Ok = [bool]$addr; Ms = [int]$sw.ElapsedMilliseconds; Address = $addr; Error = $err }
}

# 1.9.0: a cold lookup then a warm repeat. The cold one can include the
# lookup tool starting up and the router's own cache filling, so the
# verdict is judged on the warm one. Pure, so tests can feed it samples.
function ConvertTo-DnsTiming($Cold, $Warm) {
    $ok = (($Cold -and $Cold.Ok) -or ($Warm -and $Warm.Ok))
    $name = $(if ($Cold) { [string]$Cold.Name } elseif ($Warm) { [string]$Warm.Name } else { '' })
    $ms = $null
    if ($Warm -and $Warm.Ok) { $ms = [int]$Warm.Ms } elseif ($Cold -and $Cold.Ok) { $ms = [int]$Cold.Ms }
    $addr = $(if ($Warm -and $Warm.Address) { [string]$Warm.Address } elseif ($Cold) { [string]$Cold.Address } else { '' })
    $err = ''
    if (-not $ok) { $err = $(if ($Warm -and $Warm.Error) { [string]$Warm.Error } elseif ($Cold) { [string]$Cold.Error } else { '' }) }
    return [pscustomobject]@{
        Name = $name; Ok = [bool]$ok; Ms = $ms; Address = $addr; Error = $err
        ColdOk = [bool]($Cold -and $Cold.Ok); ColdMs = $(if ($Cold) { [int]$Cold.Ms } else { $null })
        WarmOk = [bool]($Warm -and $Warm.Ok); WarmMs = $(if ($Warm) { [int]$Warm.Ms } else { $null })
        Warm = [bool]$Warm
    }
}

function Get-DnsTimingText($D) {
    if (-not $D) { return '' }
    if ($null -eq $D.PSObject.Properties['Warm'] -or -not $D.Warm) { if ($D.Ok) { return (Format-Ms $D.Ms) }; return 'failed' }
    $first = $(if ($D.ColdOk) { Format-Ms $D.ColdMs } else { 'failed' })
    $again = $(if ($D.WarmOk) { Format-Ms $D.WarmMs } else { 'failed' })
    return ('first ' + $first + ', repeat ' + $again)
}

# ---------------------------------------------------------------------
#  The whole check
# ---------------------------------------------------------------------
function Get-ConnectionCheck {
    $c = [ordered]@{ TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); Route = $null; Link = $null; WifiSignal = $null; Router = $null; Public = @(); Dns = $null; Site = $null; Verdict = $null }
    Write-Info 'Finding your router (default gateway)...'
    $c.Route = Get-NetDefaultRoute
    $c.Link = Get-NetLinkInfo $c.Route
    if ($c.Link.Kind -eq 'Wi-Fi') { $c.WifiSignal = Get-WifiSignal }
    $n = $global:TK.NetPingCount
    if ($c.Route) {
        Write-Info ('Pinging your router (' + $c.Route.Gateway + ') ' + (Format-Count $n 'time') + '...')
        $s = Invoke-PingSeries $c.Route.Gateway
        $c.Router = [pscustomobject]@{ Label = 'Your router'; Host = $c.Route.Gateway; Stats = (Measure-PingStats $s.Rtts); Error = $s.Error }
    }
    foreach ($t in $global:TK.NetPublic) {
        Write-Info ('Pinging ' + $t.Label + ' ' + (Format-Count $n 'time') + '...')
        $s = Invoke-PingSeries $t.Host
        $c.Public += [pscustomobject]@{ Label = $t.Label; Host = $t.Host; Stats = (Measure-PingStats $s.Rtts); Error = $s.Error }
    }
    Write-Info ('Timing a name lookup (' + $global:TK.NetDnsName + ')...')
    $cold = Measure-DnsLookup $global:TK.NetDnsName
    $warm = Measure-DnsLookup $global:TK.NetDnsName
    $c.Dns = ConvertTo-DnsTiming $cold $warm
    if ($c.Dns.Ok) {
        Write-Info ('Pinging ' + $global:TK.NetDnsName + ' ' + (Format-Count $n 'time') + '...')
        $s = Invoke-PingSeries $global:TK.NetDnsName
        $c.Site = [pscustomobject]@{ Label = $global:TK.NetDnsName; Host = $global:TK.NetDnsName; Stats = (Measure-PingStats $s.Rtts); Error = $s.Error }
    }
    $o = [pscustomobject]$c
    $o.Verdict = Get-ConnectionVerdict $o
    return $o
}

# Under 1 ms reads as 'under 1 ms' (Windows reports whole milliseconds, so a LAN router often shows 0).
function Format-Ms($Ms) { if ($null -eq $Ms) { return '-' }; $v = [double]$Ms; if ($v -lt 1) { return 'under 1 ms' }; if ($v -eq [math]::Floor($v)) { return ([string][int]$v + ' ms') }; return (('{0:N1}' -f $v) + ' ms') }
function Format-Pct([double]$P) { if ($P -eq [math]::Floor($P)) { return ([string][int]$P + '%') }; return (('{0:N1}' -f $P) + '%') }

# Pure: is a ping series fine, slow, unsteady or losing packets?
function Test-PingProblem($Stats, [double]$AvgMs, [double]$JitterMs, [double]$LossPct) {
    $why = @()
    if (-not $Stats -or $Stats.Received -eq 0) { return @('no replies') }
    if ($Stats.LossPct -ge $LossPct) { $why += ((Format-Pct $Stats.LossPct) + ' of pings lost') }
    if ($Stats.AvgMs -gt $AvgMs) { $why += ('slow (' + (Format-Ms $Stats.AvgMs) + ' on average)') }
    if ($Stats.JitterMs -gt $JitterMs) { $why += ('unsteady (jitter ' + (Format-Ms $Stats.JitterMs) + ')') }
    return $why
}

# Pure: the plain-words verdict. Level Good / Look / Attention, a Headline and Lines.
function Get-ConnectionVerdict($C) {
    $lines = @()
    $kind = 'Other'; if ($C.Link -and $C.Link.Kind) { $kind = [string]$C.Link.Kind }
    $how = $(switch ($kind) { 'Wi-Fi' { 'on Wi-Fi' } 'Ethernet' { 'on a network cable (Ethernet)' } default { 'on a network connection that is not plain Wi-Fi or Ethernet (for example a VPN or phone hotspot)' } })
    $wifiTip = ''
    if ($kind -eq 'Wi-Fi') {
        if ($null -ne $C.WifiSignal) {
            $wifiTip = ('Wi-Fi signal is ' + $C.WifiSignal + '%.')
            if ([int]$C.WifiSignal -lt $global:TK.NetWifiWeakPct) { $wifiTip += ' That is weak: moving closer to the router, or using a network cable, usually fixes this.' }
            else { $wifiTip += ' Wi-Fi itself can still drop or delay pings when it is busy; a network cable is the steadiest for games.' }
        } else { $wifiTip = 'A network cable is the steadiest for games; Wi-Fi can drop or delay pings when the signal is weak or busy.' }
    }
    $pub = @($C.Public | Where-Object { $_ -and $_.Stats })
    $pubOk = @($pub | Where-Object { $_.Stats.Received -gt 0 })
    $best = $pubOk | Sort-Object { [double]$_.Stats.LossPct }, { [double]$_.Stats.AvgMs } | Select-Object -First 1
    $dnsOk = ($C.Dns -and $C.Dns.Ok)

    if (-not $C.Route) {
        if ($pubOk.Count -gt 0) {
            $lines += 'No router (default gateway) was found to test on its own, but the internet answers, so only the internet part was measured.'
        } else {
            return [pscustomobject]@{ Level = 'Attention'; Headline = 'This PC does not seem to be connected to a network right now.'; Lines = @('No router (default gateway) was found and nothing on the internet answered. Check the network cable or Wi-Fi connection, then run the check again.'); Kind = $kind }
        }
    }

    $routerBad = @(); $routerSilent = $false
    if ($C.Router) {
        if ($C.Router.Stats.Received -eq 0) { $routerSilent = $true }
        else { $routerBad = @(Test-PingProblem $C.Router.Stats $global:TK.NetRouterAvgMs[$kind] $global:TK.NetRouterJitterMs[$kind] $global:TK.NetRouterLossPct) }
    }

    if ($pubOk.Count -eq 0) {
        if ($routerSilent -or -not $C.Router) {
            if ($dnsOk) { return [pscustomobject]@{ Level = 'Look'; Headline = 'Pings are blocked on this network, so the delay can''t be measured.'; Lines = @('Neither the router nor the internet answered pings, but name lookups work, so a firewall or the network is probably blocking pings. Websites and games may still work fine.'); Kind = $kind } }
            return [pscustomobject]@{ Level = 'Attention'; Headline = 'Nothing answered: not the router and not the internet.'; Lines = @('The connection may be down, or something on this PC or network blocks it. Restart the router and this PC, then run the check again.'); Kind = $kind }
        }
        if ($dnsOk) { return [pscustomobject]@{ Level = 'Look'; Headline = 'Your router answers, but the internet does not answer pings.'; Lines = @('Name lookups work, so the internet is probably up and pings are blocked past your router (some networks do this). If websites do not load, restart the router.'); Kind = $kind } }
        return [pscustomobject]@{ Level = 'Attention'; Headline = 'Your router answers, but the internet does not.'; Lines = @('The problem is past your router: the modem or your internet provider. Restart the modem/router; if it stays down, contact your internet provider.'); Kind = $kind }
    }

    $netBad = @(Test-PingProblem $best.Stats $global:TK.NetNetAvgMs $global:TK.NetNetJitterMs $global:TK.NetNetLossPct)
    $level = 'Good'; $head = ''
    if ($routerBad.Count -gt 0) {
        $level = 'Look'; if ($C.Router.Stats.LossPct -ge 10) { $level = 'Attention' }
        $head = ('The delay starts between this PC and your router (' + ($routerBad -join ', ') + ').')
        if ($kind -eq 'Wi-Fi') { $lines += $wifiTip } else { $lines += 'Check the network cable and try another port on the router, or restart the router.' }
    } elseif ($netBad.Count -gt 0) {
        $level = 'Look'; if ($best.Stats.LossPct -ge 10) { $level = 'Attention' }
        if ($C.Router -and -not $routerSilent) { $head = ('Your router is fine (' + (Format-Ms $C.Router.Stats.AvgMs) + '); the delay starts past it, with the modem or your internet provider (' + ($netBad -join ', ') + ').') }
        else { $head = ('The internet is ' + ($netBad -join ', ') + '.') }
        $lines += 'Restarting the modem/router can help. If it keeps happening, contact your internet provider and mention the lost pings or delay.'
    } else {
        $head = ('Your connection looks fine: internet ' + (Format-Ms $best.Stats.AvgMs) + ' on average')
        if ($C.Router -and -not $routerSilent) { $head = ('Your connection looks fine: router ' + (Format-Ms $C.Router.Stats.AvgMs) + ', internet ' + (Format-Ms $best.Stats.AvgMs) + ' on average') }
        if ($best.Stats.LossPct -eq 0 -and (-not $C.Router -or $routerSilent -or $C.Router.Stats.LossPct -eq 0)) { $head += ', no lost pings.' } else { $head += '.' }
        if ($kind -eq 'Wi-Fi' -and $null -ne $C.WifiSignal -and [int]$C.WifiSignal -lt $global:TK.NetWifiWeakPct) { $lines += $wifiTip }
    }
    if ($routerSilent) { $lines += 'Your router did not answer pings (many routers block them), so it could not be measured on its own.' }
    if ($C.Dns) {
        if (-not $C.Dns.Ok) {
            if ($level -eq 'Good') { $level = 'Look' }
            $lines += ('Name lookups (DNS) failed for ' + $C.Dns.Name + ', so websites may not open by name even though the connection works. Restarting the router usually fixes this.')
        } elseif ($C.Dns.Ms -gt $global:TK.NetDnsSlowMs) {
            if ($level -eq 'Good') { $level = 'Look' }
            $isWarm = ($null -ne $C.Dns.PSObject.Properties['Warm'] -and $C.Dns.Warm -and $C.Dns.WarmOk)
            if ($isWarm) { $lines += ('Name lookups (DNS) are slow (' + (Format-Ms $C.Dns.WarmMs) + ' even on a repeat lookup), so websites can take a moment to start loading. Restarting the router can help.') }
            else { $lines += ('Name lookups (DNS) are slow (' + (Format-Ms $C.Dns.Ms) + '), so websites can take a moment to start loading. Restarting the router can help.') }
        }
        if ($null -ne $C.Dns.PSObject.Properties['Warm'] -and $C.Dns.Warm -and $C.Dns.Ok -and -not ($C.Dns.ColdOk -and $C.Dns.WarmOk)) {
            $lines += 'One of the two name lookups failed and the other worked, so lookups may fail now and then. If websites sometimes don''t open, restart the router.'
        }
    }
    return [pscustomobject]@{ Level = $level; Headline = $head; Lines = @($lines); Kind = $kind }
}

# Plain table lines for the dialog and the text menu.
function Get-ConnectionLines($C) {
    $out = @()
    $kind = 'Other'; if ($C.Link -and $C.Link.Kind) { $kind = [string]$C.Link.Kind }
    $l = ('Connected ' + $(switch ($kind) { 'Wi-Fi' { 'by Wi-Fi' } 'Ethernet' { 'by network cable (Ethernet)' } default { 'by another kind of connection' } }))
    if ($C.Link -and $C.Link.Description) { $l += (' - ' + $C.Link.Description) }
    if ($C.Link -and $C.Link.LinkSpeed) { $l += (', ' + $C.Link.LinkSpeed) }
    if ($kind -eq 'Wi-Fi' -and $null -ne $C.WifiSignal) { $l += (', signal ' + $C.WifiSignal + '%') }
    elseif ($kind -eq 'Wi-Fi') { $l += ', signal not read' }
    $out += $l
    $rows = @()
    if ($C.Router) { $rows += $C.Router } elseif (-not $C.Route) { $out += 'Router: none found (no default gateway).' }
    $rows += @($C.Public | Where-Object { $_ })
    if ($C.Site) { $rows += $C.Site }
    foreach ($r in $rows) {
        $s = $r.Stats
        $name = $r.Label; if ($r.Label -eq 'Your router') { $name = ('Your router (' + $r.Host + ')') }
        if ($s.Received -eq 0) { $out += ($name + ': no replies' + $(if ($r.Error) { ' (' + $r.Error + ')' } else { '' })) ; continue }
        $out += ($name + ': average ' + (Format-Ms $s.AvgMs) + ', max ' + (Format-Ms $s.MaxMs) + ', jitter ' + (Format-Ms $s.JitterMs) + ', ' + (Format-Pct $s.LossPct) + ' lost (' + $s.Received + ' of ' + (Format-Count $s.Sent 'ping') + ' answered)')
    }
    if ($C.Dns) {
        if ($C.Dns.Ok) { $out += ('Name lookup (' + $C.Dns.Name + '): ' + (Get-DnsTimingText $C.Dns)) }
        else { $out += ('Name lookup (' + $C.Dns.Name + '): failed' + $(if ($C.Dns.Error) { ' (' + $C.Dns.Error + ')' } else { '' })) }
    }
    return $out
}

function Get-ConnectionReportText($C) {
    $v = $C.Verdict
    $nl = [Environment]::NewLine
    $t = $v.Headline
    if (@($v.Lines).Count -gt 0) { $t += ($nl + $nl + (@($v.Lines) -join ' ')) }
    $t += ($nl + $nl + ((Get-ConnectionLines $C) -join $nl))
    $t += ($nl + $nl + 'Read-only: nothing was changed. One check is a snapshot; if games lag only at certain times, run it again then.')
    return $t
}

function Show-ConnectionCheckText {
    Write-Title 'Connection check (read-only)'
    Write-Info 'Takes about a minute. Nothing is changed.'
    $c = Get-ConnectionCheck
    Write-Host ''
    $color = 'Gray'
    if ($c.Verdict.Level -eq 'Good') { $color = 'Green' } elseif ($c.Verdict.Level -eq 'Look') { $color = 'Yellow' } elseif ($c.Verdict.Level -eq 'Attention') { $color = 'Red' }
    Write-Host ('  ' + $c.Verdict.Headline) -ForegroundColor $color
    foreach ($l in @($c.Verdict.Lines)) { Write-Info $l }
    Write-Host ''
    foreach ($l in @(Get-ConnectionLines $c)) { Write-Info ('  ' + $l) }
    if ((Test-Path -LiteralPath 'function:Open-OfficialTroubleshooter') -and (Read-YesNo 'Open official Network and Internet troubleshooter settings? This does not reset the network and does not use MSDT.' $false)) {
        [void](Open-OfficialTroubleshooter 'settings')
    }
    if ((Test-Path -LiteralPath 'function:Open-OfficialTroubleshooter') -and (Read-YesNo 'Open Get Help (search for "Network and Internet troubleshooter")?' $false)) {
        [void](Open-OfficialTroubleshooter 'help')
    }
}
