# Renders the toolkit's HTML check report from a made-up PC (TEST-PC) so the output can be used for documentation
# screenshots. Nothing is read from the machine it runs on. Usage: pwsh -NoProfile -File render-sample-report.ps1 <out.html>
param([string]$Out = (Join-Path ([IO.Path]::GetTempPath()) 'sample-check-report.html'))
$ErrorActionPreference = 'Stop'
$root = Join-Path (Split-Path -Parent $PSScriptRoot) 'toolkit'
$lib = Join-Path (Join-Path $root 'Toolkit') 'lib'
foreach ($f in @('Common','Health','Browser','Sketchy','Report','Cleanup','Space','Gaming','QuickJob','UndoLib','Uninstall','Network','Repair','Crashes','Devices','Protect','JobState','BackupSignin','Workplace','Visit')) { . (Join-Path $lib ($f + '.ps1')) }
$global:TK.Root = $root
function Row($area, $level, $detail) { [pscustomobject]@{ Area = $area; Level = $level; Detail = $detail } }
$snap = [pscustomobject]@{
    Stage = 'check'; TakenAt = '2026-01-15 10:30:00'; ToolkitVersion = $global:TK.Version; ComputerName = 'TEST-PC'
    RanAsAdmin = $false; Lite = $false; LiteSkipped = @(); Notes = @()
    Model = 'Example Board Co. EX-0000'
    Os = [pscustomobject]@{ Name = 'Microsoft Windows 11 Pro'; Version = '24H2'; Build = '26100'; Architecture = '64-bit' }
    Cpu = [pscustomobject]@{ Name = 'Example CPU 8-Core Processor'; Cores = 8; Threads = 16 }
    Gpus = @([pscustomobject]@{ Name = 'Example Graphics Card'; DriverVersion = '1.2.3.4'; DriverDate = '2025-11-01'; DriverAgeDays = 60 })
    Ram = [pscustomobject]@{ TotalGB = 16; InUseGB = 7.2; InUsePct = 45 }
    UptimeHours = 52; LastBoot = '2026-01-13 06:10'
    PowerPlan = [pscustomobject]@{ Name = 'Balanced' }
    Disks = @([pscustomobject]@{ Drive = 'C:'; Label = ''; SizeBytes = 500GB; FreeBytes = 300GB; FreePct = 60; MediaType = 'SSD' })
    DriveHealth = @()
    Battery = [pscustomobject]@{ Present = $false; Batteries = @(); Note = '' }
    Temp = [pscustomobject]@{ UserTempBytes = 1.2GB; WindowsTempBytes = 300MB; RecycleBinBytes = 0; BrowserCacheBytes = 800MB; Estimate = $false }
    Updates = [pscustomobject]@{ Status = 'OK'; Count = $null; RestartPending = $false }
    Security = [pscustomobject]@{ DefenderAntivirus = 'On'; RealTimeProtection = 'On'; SignaturesUpdated = '2026-01-15'; AntivirusProducts = @('Windows Defender'); Firewall = 'On (all profiles)' }
    StartupEnabledCount = 3
    Startup = @(
        [pscustomobject]@{ Name = 'Sample Chat App'; State = 'Enabled'; Scope = 'This user'; Where = 'Startup folder' },
        [pscustomobject]@{ Name = 'Sample Updater'; State = 'Enabled'; Scope = 'All users'; Where = 'Registry' },
        [pscustomobject]@{ Name = 'Sample Cloud Sync'; State = 'Enabled'; Scope = 'This user'; Where = 'Registry' })
    TopRam = @([pscustomobject]@{ Name = 'Sample Browser'; Count = 14; MB = 1800 }, [pscustomobject]@{ Name = 'Sample Editor'; Count = 3; MB = 650 })
    TopCpu = @([pscustomobject]@{ Name = 'Sample Browser'; Pct = 6 })
    Gaming = [pscustomobject]@{ GameMode = 'On'; HardwareGpuScheduling = 'Off'; GameBarCaptures = 'Off'; BackgroundRecording = 'Off' }
    Bloat = @([pscustomobject]@{ Label = 'Sample Solitaire Collection'; Name = 'Sample.Solitaire' })
    Browsers = @(); Sketchy = @()
}
$snap | Add-Member -NotePropertyName Health -NotePropertyValue @(
    (Row 'Disk space' 'Good' 'C: has 300 GB free (60%).'),
    (Row 'Startup load' 'Look' '3 apps start with Windows. You choose which, if any, to turn off.'),
    (Row 'Memory (RAM)' 'Good' '45% of 16 GB in use when checked.'),
    (Row 'Security' 'Good' 'Windows Defender is on and up to date; the firewall is on.'),
    (Row 'Time since restart' 'Look' 'Last restarted 52 hours ago.')) -Force
$html = ConvertTo-SnapshotHtml $snap
[IO.File]::WriteAllText($Out, $html, (New-Object Text.UTF8Encoding($false)))
Write-Host ('Wrote ' + $Out)
