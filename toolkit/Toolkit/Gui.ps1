# =====================================================================
#  Gui.ps1 - PC Tune-up Toolkit window version (3.8.0). Started by
#  Start.cmd or the exe. A front end over the same lib\*.ps1 code the text
#  menu uses: the work runs in a background runspace (lib\GuiBridge.ps1
#  turns the console questions into dialogs) so the window never freezes.
#  Exit code 2 = the window could not start (Start.cmd then opens the
#  text menu instead).
#
#  Self-test (no admin, changes nothing, nothing is shown on screen):
#    powershell -STA -NoProfile -ExecutionPolicy Bypass -File Gui.ps1 -SelfTest -SelfTestOut C:\Temp\pctk-gui
#  Renders every screen to PNG files and writes gamingcheck.json there.
# =====================================================================
param(
    [switch]$SelfTest,
    [string]$SelfTestOut,
    [switch]$SkipHealth,
    [switch]$FallbackToText,
    [switch]$LiveUsbBannerTest
)
$ErrorActionPreference = 'Stop'
$script:ToolkitDir = $PSScriptRoot

$script:ConsoleApi = @'
using System;
using System.Runtime.InteropServices;
namespace NosTK {
    public static class ConsoleWin {
        [DllImport("kernel32.dll")] static extern IntPtr GetConsoleWindow();
        [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
        public static void Hide() { IntPtr h = GetConsoleWindow(); if (h != IntPtr.Zero) ShowWindow(h, 0); }
        public static void Show() { IntPtr h = GetConsoleWindow(); if (h != IntPtr.Zero) ShowWindow(h, 5); }
    }
    // Tell Windows this window draws itself at the real screen DPI, so Windows never stretches it as a blurry bitmap.
    public static class Dpi {
        [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr value);
        [DllImport("shcore.dll")] static extern int SetProcessDpiAwareness(int value);
        [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
        public static string Enable() {
            try { if (SetProcessDpiAwarenessContext(new IntPtr(-4))) return "per-monitor v2"; } catch { }
            try { if (SetProcessDpiAwareness(2) == 0) return "per-monitor"; } catch { }
            try { if (SetProcessDPIAware()) return "system"; } catch { }
            return "unchanged (already set)";
        }
    }
}
'@

function Stop-WithFatal([string]$Msg) {
    try { if (Get-Command Write-UnexpectedError -ErrorAction SilentlyContinue) { Write-UnexpectedError 'window' $Msg } } catch { }
    try { [NosTK.ConsoleWin]::Show() } catch { }
    Write-Host ''
    Write-Host ('  The window version could not start: ' + $Msg) -ForegroundColor Red
    Write-Host '  Opening the text version instead (same tools, numbered menu).' -ForegroundColor Yellow
    if ($FallbackToText) {
        # Started from the shortcut (no console to fall back to): open the text menu in its own window.
        try {
            $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            Start-Process -FilePath $psExe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + (Join-Path $PSScriptRoot 'Main.ps1') + '"')) | Out-Null
            exit 3
        } catch { }
    }
    exit 2
}

try {
    # DPI setup has to happen before WPF loads: let WPF follow per-monitor DPI, then mark the process DPI aware.
    if (-not ('NosTK.ConsoleWin' -as [type])) { Add-Type -TypeDefinition $script:ConsoleApi -Language CSharp }
    try { [System.AppContext]::SetSwitch('Switch.System.Windows.DoNotScaleForDpiChanges', $false) } catch { }
    $script:DpiMode = 'unknown'
    try { $script:DpiMode = [NosTK.Dpi]::Enable() } catch { }
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    $lib = Join-Path $PSScriptRoot 'lib'
    foreach ($f in @('Common', 'Health', 'Browser', 'Sketchy', 'Report', 'Cleanup', 'Space', 'Gaming', 'UndoLib', 'QuickJob', 'GamingCheck', 'Uninstall', 'Network', 'Repair', 'Crashes', 'SleepBoot', 'OneDrive', 'SystemSafety', 'Upkeep', 'Support', 'Maint', 'Devices', 'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit')) { . (Join-Path $lib ($f + '.ps1')) }
} catch { Stop-WithFatal $_.Exception.Message }

$script:IsAdmin = $false
try { $script:IsAdmin = Test-IsAdmin } catch { }
# 3.1.0: do not auto-elevate. If this sign-in is not admin, continue in
# limited mode and offer one Restart as admin button (official RunAs, no loop).
# Never call Start-Process -Verb RunAs at startup (including in automated tests).

Initialize-Toolkit $PSScriptRoot
$script:LiveReports = [string]$global:TK.Reports
if ($SelfTest -or $LiveUsbBannerTest) {
    if (-not $SelfTestOut) { $SelfTestOut = Join-Path $env:TEMP 'pctk-gui-selftest' }
    $prefDir = Join-Path $SelfTestOut 'reports-prefs'
    New-Item -ItemType Directory -Path $SelfTestOut, $prefDir -Force | Out-Null
    try { if (Get-Command Clear-StraySelfTestPrefs -ErrorAction SilentlyContinue) { [void](Clear-StraySelfTestPrefs $script:LiveReports) } } catch { }
    try {
        $livePrefs = ''
        if ($global:TK.Root) { $livePrefs = Join-Path $global:TK.Root 'Prefs' }
        if (Get-Command Clear-StraySelfTestUiPrefs -ErrorAction SilentlyContinue -and $livePrefs) { [void](Clear-StraySelfTestUiPrefs $livePrefs) }
    } catch { }

    $global:TK.PrefReports = $prefDir
}
$ErrorActionPreference = 'Continue'

# ---------------------------------------------------------------------
#  Shared state with the background worker
# ---------------------------------------------------------------------
$script:sync = [hashtable]::Synchronized(@{})
$sync.Log = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
$sync.Steps = [hashtable]::Synchronized(@{})
$script:Job = $null
$script:Mode = ''
$script:Asking = $false
$script:LogShown = 0
$script:StepRows = @()
$script:StepDefs = @()
$script:GamingData = $null
$script:SafeFixes = @()

# ---------------------------------------------------------------------
#  Look and feel (shared by the main window and dialogs)
# ---------------------------------------------------------------------
$script:StylesXaml = @'
<SolidColorBrush x:Key="Red" Color="#E0242F"/>
<SolidColorBrush x:Key="RedDark" Color="#C01B26"/>
<Style x:Key="Eyebrow" TargetType="TextBlock"><Setter Property="Foreground" Value="#E0242F"/><Setter Property="FontSize" Value="11"/><Setter Property="FontWeight" Value="Bold"/><Setter Property="Margin" Value="0,0,0,4"/></Style>
<Style x:Key="H1" TargetType="TextBlock"><Setter Property="Foreground" Value="#1B1F2A"/><Setter Property="FontSize" Value="24"/><Setter Property="FontWeight" Value="Bold"/><Setter Property="Margin" Value="0,0,0,6"/></Style>
<Style x:Key="Lead" TargetType="TextBlock"><Setter Property="Foreground" Value="#5B6170"/><Setter Property="FontSize" Value="13.5"/><Setter Property="TextWrapping" Value="Wrap"/><Setter Property="MaxWidth" Value="640"/><Setter Property="HorizontalAlignment" Value="Left"/></Style>
<Style x:Key="Chip" TargetType="Border"><Setter Property="Background" Value="White"/><Setter Property="BorderBrush" Value="#E3E6EC"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="12"/><Setter Property="Padding" Value="10,4"/><Setter Property="VerticalAlignment" Value="Top"/><Setter Property="HorizontalAlignment" Value="Right"/></Style>
<Style x:Key="RedBtn" TargetType="Button">
  <Setter Property="Foreground" Value="White"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="FontSize" Value="13"/><Setter Property="Padding" Value="16,8"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,0,8,0"/>
  <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
    <Border x:Name="b" CornerRadius="7" Background="#E0242F" Padding="{TemplateBinding Padding}">
      <Grid>
        <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
        <Border x:Name="focus" BorderBrush="#1B1F2A" BorderThickness="2" CornerRadius="6" Visibility="Collapsed" IsHitTestVisible="False"/>
      </Grid>
    </Border>
    <ControlTemplate.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#C01B26"/></Trigger>
      <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.45"/></Trigger>
      <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="focus" Property="Visibility" Value="Visible"/></Trigger>
    </ControlTemplate.Triggers>
  </ControlTemplate></Setter.Value></Setter>
</Style>
<Style x:Key="OutlineBtn" TargetType="Button">
  <Setter Property="Foreground" Value="#1B1F2A"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="FontSize" Value="13"/><Setter Property="Padding" Value="14,7"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,0,8,0"/>
  <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
    <Border x:Name="b" CornerRadius="7" Background="White" BorderBrush="#D3D7DF" BorderThickness="1" Padding="{TemplateBinding Padding}">
      <Grid>
        <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
        <Border x:Name="focus" BorderBrush="#1B1F2A" BorderThickness="2" CornerRadius="6" Visibility="Collapsed" IsHitTestVisible="False"/>
      </Grid>
    </Border>
    <ControlTemplate.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#E0242F"/></Trigger>
      <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.45"/></Trigger>
      <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="focus" Property="Visibility" Value="Visible"/></Trigger>
    </ControlTemplate.Triggers>
  </ControlTemplate></Setter.Value></Setter>
</Style>
<Style x:Key="LinkBtn" TargetType="Button">
  <Setter Property="Foreground" Value="#E0242F"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Cursor" Value="Hand"/><Setter Property="HorizontalAlignment" Value="Left"/><Setter Property="Margin" Value="0,0,0,8"/>
  <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
    <Border x:Name="b" Background="Transparent" Padding="0,2">
      <Grid>
        <ContentPresenter/>
        <Border x:Name="focus" BorderBrush="#1B1F2A" BorderThickness="2" CornerRadius="3" Visibility="Collapsed" IsHitTestVisible="False"/>
      </Grid>
    </Border>
    <ControlTemplate.Triggers>
      <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="focus" Property="Visibility" Value="Visible"/></Trigger>
    </ControlTemplate.Triggers>
  </ControlTemplate></Setter.Value></Setter>
</Style>
<Style x:Key="Tile" TargetType="Button">
  <Setter Property="Cursor" Value="Hand"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/>
  <Setter Property="Background" Value="White"/><Setter Property="BorderBrush" Value="#E3E6EC"/>
  <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
    <Border x:Name="b" CornerRadius="10" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" Padding="16,14">
      <Grid>
        <ContentPresenter VerticalAlignment="Top"/>
        <Border x:Name="focus" BorderBrush="#1B1F2A" BorderThickness="2" CornerRadius="9" Visibility="Collapsed" IsHitTestVisible="False"/>
      </Grid>
    </Border>
    <ControlTemplate.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#E0242F"/></Trigger>
      <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.5"/></Trigger>
      <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="focus" Property="Visibility" Value="Visible"/></Trigger>
    </ControlTemplate.Triggers>
  </ControlTemplate></Setter.Value></Setter>
</Style>
<Style x:Key="BigStart" TargetType="Button">
  <Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="White"/>
  <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
    <Grid x:Name="g">
      <!-- The glow sits on its own Border BEHIND the text. An Effect on a parent of the text turns the text into a blurry bitmap. -->
      <Border CornerRadius="12" Background="#C01B26">
        <Border.Effect><DropShadowEffect Color="#E0242F" BlurRadius="18" ShadowDepth="3" Opacity="0.30"/></Border.Effect>
      </Border>
      <Border CornerRadius="12">
        <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#F0343F" Offset="0"/><GradientStop Color="#C01B26" Offset="1"/></LinearGradientBrush></Border.Background>
      </Border>
      <Border x:Name="hover" CornerRadius="12" Background="#C01B26" Opacity="0"/>
      <ContentPresenter Margin="20,16" TextOptions.TextFormattingMode="Display" TextOptions.TextRenderingMode="ClearType" TextOptions.TextHintingMode="Fixed"/>
      <Border x:Name="focus" CornerRadius="12" BorderBrush="#1B1F2A" BorderThickness="3" Visibility="Collapsed" IsHitTestVisible="False"/>
    </Grid>
    <ControlTemplate.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="hover" Property="Opacity" Value="0.35"/></Trigger>
      <Trigger Property="IsEnabled" Value="False"><Setter TargetName="g" Property="Opacity" Value="0.5"/></Trigger>
      <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="focus" Property="Visibility" Value="Visible"/></Trigger>
    </ControlTemplate.Triggers>
  </ControlTemplate></Setter.Value></Setter>
</Style>
<Style TargetType="ProgressBar">
  <Setter Property="Height" Value="10"/>
  <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ProgressBar">
    <Grid><Border x:Name="PART_Track" CornerRadius="5" Background="#E6E8EE"/><Border x:Name="PART_Indicator" CornerRadius="5" HorizontalAlignment="Left">
      <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#F0343F" Offset="0"/><GradientStop Color="#C01B26" Offset="1"/></LinearGradientBrush></Border.Background></Border></Grid>
  </ControlTemplate></Setter.Value></Setter>
</Style>
<ControlTemplate x:Key="SlimThumb" TargetType="Thumb"><Border CornerRadius="3" Background="#C9CDD5" Margin="1"/></ControlTemplate>
<Style TargetType="ScrollBar">
  <Setter Property="Width" Value="8"/><Setter Property="MinWidth" Value="8"/><Setter Property="Background" Value="Transparent"/>
  <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
    <Border Background="Transparent"><Track x:Name="PART_Track" IsDirectionReversed="True"><Track.Thumb><Thumb Template="{StaticResource SlimThumb}"/></Track.Thumb></Track></Border>
  </ControlTemplate></Setter.Value></Setter>
  <Style.Triggers>
    <Trigger Property="Orientation" Value="Horizontal">
      <Setter Property="Width" Value="Auto"/><Setter Property="MinWidth" Value="0"/><Setter Property="Height" Value="8"/><Setter Property="MinHeight" Value="8"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
        <Border Background="Transparent"><Track x:Name="PART_Track" IsDirectionReversed="False"><Track.Thumb><Thumb Template="{StaticResource SlimThumb}"/></Track.Thumb></Track></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Trigger>
  </Style.Triggers>
</Style>
<Style TargetType="CheckBox">
  <Setter Property="Cursor" Value="Hand"/><Setter Property="VerticalContentAlignment" Value="Top"/>
  <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
    <Grid Background="Transparent">
      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <Grid Width="18" Height="18" VerticalAlignment="Top" Margin="0,1,0,0">
        <Border x:Name="box" CornerRadius="5" Background="White" BorderBrush="#B8BDC7" BorderThickness="1.5"/>
        <Path x:Name="mark" Data="M 4.6,9.3 L 7.8,12.4 L 13.4,6" Stroke="White" StrokeThickness="2.2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" Visibility="Collapsed"/>
      </Grid>
      <ContentPresenter Grid.Column="1" Margin="12,0,0,0" VerticalAlignment="Top"/>
    </Grid>
    <ControlTemplate.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="box" Property="BorderBrush" Value="#E0242F"/></Trigger>
      <Trigger Property="IsChecked" Value="True"><Setter TargetName="box" Property="Background" Value="#E0242F"/><Setter TargetName="box" Property="BorderBrush" Value="#E0242F"/><Setter TargetName="mark" Property="Visibility" Value="Visible"/></Trigger>
      <Trigger Property="IsEnabled" Value="False"><Setter TargetName="box" Property="Background" Value="#F1F2F5"/><Setter TargetName="box" Property="BorderBrush" Value="#D3D7DF"/></Trigger>
      <MultiTrigger><MultiTrigger.Conditions><Condition Property="IsChecked" Value="True"/><Condition Property="IsEnabled" Value="False"/></MultiTrigger.Conditions><Setter TargetName="box" Property="Background" Value="#D9666E"/><Setter TargetName="box" Property="BorderBrush" Value="#D9666E"/><Setter TargetName="mark" Property="Visibility" Value="Visible"/></MultiTrigger>
    </ControlTemplate.Triggers>
  </ControlTemplate></Setter.Value></Setter>
</Style>
'@

$script:WindowXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="PC Tune-up Toolkit" Width="1040" Height="740" MinWidth="880" MinHeight="620"
        WindowStartupLocation="CenterScreen" Background="#F4F5F8" FontFamily="Segoe UI" FontSize="13" Foreground="#1B1F2A" UseLayoutRounding="True" SnapsToDevicePixels="True" TextOptions.TextFormattingMode="Display" TextOptions.TextRenderingMode="ClearType">
  <Window.Resources>__STYLES__</Window.Resources>
  <Grid x:Name="Root" Background="#F4F5F8">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>

    <Border Grid.Row="0" Background="White" BorderBrush="#E6E8EE" BorderThickness="0,0,0,1" Padding="24,12">
      <DockPanel>
        <Border DockPanel.Dock="Left" Width="30" Height="30" CornerRadius="8" Background="#E0242F">
          <TextBlock Text="&#xE945;" FontFamily="Segoe MDL2 Assets" Foreground="White" FontSize="15" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <StackPanel DockPanel.Dock="Left" Orientation="Horizontal" VerticalAlignment="Center" Margin="10,0,0,0">
          <TextBlock Text="PC Tune-up Toolkit" FontWeight="Bold" FontSize="15"/>
          <TextBlock x:Name="VerText" Text="v3.9.1" Foreground="#8A8F9C" Margin="8,1,0,0" VerticalAlignment="Center"/>
          <TextBlock Text="by NosBuilds" Foreground="#8A8F9C" Margin="8,1,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <Border Style="{StaticResource Chip}" VerticalAlignment="Center">
          <StackPanel Orientation="Horizontal">
            <Ellipse x:Name="ChipDot" Width="8" Height="8" Fill="#22A447" VerticalAlignment="Center"/>
            <TextBlock x:Name="ChipText" Text="Ready" Margin="6,0,0,0" FontSize="12" Foreground="#5B6170"/>
          </StackPanel>
        </Border>
      </DockPanel>
    </Border>

    <Border x:Name="TabBar" Grid.Row="1" Background="White" BorderBrush="#E6E8EE" BorderThickness="0,0,0,1" Padding="24,0,24,0">
      <StackPanel Orientation="Horizontal">
        <StackPanel Margin="0,0,28,0">
          <Button x:Name="TabSimple" Style="{StaticResource LinkBtn}" Content="Simple" FontSize="15" Margin="0,8,0,0" Padding="0,2"/>
          <Border x:Name="TabSimpleBar" Height="3" Background="#E0242F" CornerRadius="1" Margin="0,4,0,0"/>
        </StackPanel>
        <StackPanel>
          <Button x:Name="TabAdvanced" Style="{StaticResource LinkBtn}" Content="Advanced" FontSize="15" Foreground="#5B6170" Margin="0,8,0,0" Padding="0,2"/>
          <Border x:Name="TabAdvancedBar" Height="3" Background="#E0242F" CornerRadius="1" Margin="0,4,0,0" Visibility="Collapsed"/>
        </StackPanel>
      </StackPanel>
    </Border>

    <Grid Grid.Row="2">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
      <Border x:Name="RepairDriveBanner" Grid.Row="0" Visibility="Collapsed" Background="#FFF8E6" BorderBrush="#F3DDA0" BorderThickness="0,0,0,1" Padding="24,10">
        <DockPanel>
          <Button x:Name="RepairDriveAllow" DockPanel.Dock="Right" Style="{StaticResource RedBtn}" Content="Allow changes on this PC" Margin="16,0,0,0" VerticalAlignment="Center"/>
          <TextBlock x:Name="RepairDriveBannerText" TextWrapping="Wrap" Foreground="#6B4700" VerticalAlignment="Center"/>
        </DockPanel>
      </Border>
      <Grid Grid.Row="1" Margin="32,20,32,10">

      <Grid x:Name="ViewSimple" Visibility="Collapsed">
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
        <StackPanel Grid.Row="0">
          <TextBlock x:Name="SimpleTitle" Style="{StaticResource H1}" Text="Check this PC"/>
          <TextBlock x:Name="SimpleChip" Foreground="#8A8F9C" FontSize="12" Margin="0,4,0,0" Visibility="Collapsed"/>
          <TextBlock x:Name="SimpleReassure" Style="{StaticResource Lead}" Text="Nothing is ticked, and nothing changes until you tick it and confirm." Margin="0,4,0,0"/>
          <TextBlock x:Name="SimpleLimitedNote" Style="{StaticResource Lead}" FontSize="12" Margin="0,10,0,0" Visibility="Collapsed" TextWrapping="Wrap"/>
          <Button x:Name="SimpleRestartAdmin" Style="{StaticResource OutlineBtn}" Content="Restart as admin" Margin="0,10,0,0" HorizontalAlignment="Left" Visibility="Collapsed" ToolTip="Asks Windows once for administrator rights. If you say No, this window stays open in limited mode."/>
        </StackPanel>
        <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,16,0,0">
          <StackPanel>
            <Button x:Name="SimpleCheckBtn" Style="{StaticResource BigStart}" Margin="0,8,0,8" HorizontalAlignment="Left" MinWidth="420">
              <StackPanel Orientation="Horizontal">
                <Border Width="44" Height="44" CornerRadius="10" Background="#33FFFFFF"><TextBlock Text="&#xE95E;" FontFamily="Segoe MDL2 Assets" FontSize="18" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
                <StackPanel Margin="14,0,8,0" VerticalAlignment="Center">
                  <TextBlock x:Name="SimpleCheckLabel" Text="Check my PC" FontSize="19" FontWeight="Bold" Foreground="White"/>
                  <TextBlock Text="Usually 30 seconds to a couple of minutes. Changes nothing." FontSize="12.5" Foreground="#F2FFFFFF"/>
                </StackPanel>
              </StackPanel>
            </Button>
            <StackPanel x:Name="SimplePreview" Margin="0,10,0,0" MaxWidth="640" HorizontalAlignment="Left">
              <TextBlock x:Name="SimplePreviewHead" FontWeight="Bold" FontSize="15" Margin="0,0,0,6"/>
              <StackPanel x:Name="SimplePreviewList"/>
              <TextBlock x:Name="SimplePreviewNote" Style="{StaticResource Lead}" FontSize="12.5" TextWrapping="Wrap" Margin="0,8,0,0"/>
            </StackPanel>
            <TextBlock x:Name="SimpleLoading" TextWrapping="Wrap" Margin="0,8,0,0" Visibility="Collapsed"/>
            <StackPanel x:Name="SimpleResults" Visibility="Collapsed">
              <TextBlock x:Name="SimpleNeedsHead" FontWeight="Bold" FontSize="16" Margin="0,4,0,10"/>
              <StackPanel x:Name="SimpleNeedsPanel"/>
              <TextBlock x:Name="SimpleLookHead" FontWeight="Bold" FontSize="16" Margin="0,16,0,10" Visibility="Collapsed"/>
              <Button x:Name="SimpleOtherToggle" Style="{StaticResource LinkBtn}" HorizontalAlignment="Left" Margin="0,10,0,0" Visibility="Collapsed"/>
              <StackPanel x:Name="SimpleOtherPanel" Visibility="Collapsed" Margin="0,6,0,0"/>
              <Button x:Name="SimpleFixAll" Style="{StaticResource RedBtn}" Content="Fix ticked items" HorizontalAlignment="Left" Margin="0,4,0,8" Visibility="Collapsed" ToolTip="Applies only the items you tick, after you confirm. Settings can be undone. Deletes and uninstalls cannot. Nothing is pre-ticked."/>
              <Button x:Name="SimpleGoodToggle" Style="{StaticResource LinkBtn}" HorizontalAlignment="Left" Margin="0,16,0,0" Visibility="Collapsed"/>
              <StackPanel x:Name="SimpleGoodPanel" Visibility="Collapsed" Margin="0,6,0,0"/>
              <TextBlock x:Name="SimpleFixLine" TextWrapping="Wrap" FontSize="13" Margin="0,14,0,0" Visibility="Collapsed"/>
              <Button x:Name="SimpleVisitReceipt" Style="{StaticResource LinkBtn}" Content="Visit report" HorizontalAlignment="Left" Margin="0,12,0,0" Visibility="Collapsed"/>
              <Button x:Name="SimpleCompareLast" Style="{StaticResource LinkBtn}" Content="Since last time" HorizontalAlignment="Left" Margin="0,8,0,0" Visibility="Collapsed"/>
              <Button x:Name="SimpleShare" Style="{StaticResource LinkBtn}" Content="Share summary" HorizontalAlignment="Left" Margin="0,18,0,0"/>
              <Button x:Name="SimpleCheckAgain" Style="{StaticResource OutlineBtn}" Content="Check again" HorizontalAlignment="Left" Margin="0,12,0,8" Visibility="Collapsed"/>
            </StackPanel>
          </StackPanel>
        </ScrollViewer>
      </Grid>

      <Grid x:Name="ViewFixResults" Visibility="Collapsed">
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
        <StackPanel Grid.Row="0">
          <TextBlock x:Name="FixResultsTitle" Style="{StaticResource H1}" Text="Results"/>
          <TextBlock x:Name="FixResultsBody" Style="{StaticResource Lead}" Margin="0,4,0,0" TextWrapping="Wrap"/>
          <TextBlock x:Name="FixResultsOneLine" TextWrapping="Wrap" FontSize="13" Margin="0,10,0,0" Visibility="Collapsed"/>
        </StackPanel>
        <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,16,0,0">
          <StackPanel x:Name="FixResultsList"/>
        </ScrollViewer>
        <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,10,0,0">
          <Button x:Name="FixResultsViewSheet" Style="{StaticResource OutlineBtn}" Content="View visit report" Visibility="Collapsed"/>
          <CheckBox x:Name="FixResultsCopyDesktop" VerticalAlignment="Center" Margin="0,0,14,0" Visibility="Collapsed">
            <TextBlock Text="Copy the visit report to the Desktop" TextWrapping="Wrap"/>
          </CheckBox>
          <Button x:Name="FixResultsLater" Style="{StaticResource OutlineBtn}" Content="Later"/>
          <Button x:Name="FixResultsRestart" Style="{StaticResource RedBtn}" Content="Restart now" Margin="0" Visibility="Collapsed"/>
        </StackPanel>
      </Grid>

      <Grid x:Name="ViewHome">
        <ScrollViewer x:Name="HomeScroll" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
        <StackPanel>
        <StackPanel>
          <TextBlock x:Name="HomeEyebrow" Text="THIS PC" Style="{StaticResource Eyebrow}"/>
          <TextBlock x:Name="HomeTitle" Text="Advanced tools" Style="{StaticResource H1}"/>
          <TextBlock Style="{StaticResource Lead}" TextWrapping="Wrap" Text="For most visits, the Simple tab is all you need. Use these tools when you want more control. Personal files, games and saved logins are never touched."/>
          <TextBlock x:Name="HomeAdminNote" Style="{StaticResource Lead}" FontSize="12" Margin="0,8,0,0" Visibility="Collapsed" TextWrapping="Wrap"/>
          <Button x:Name="HomeRestartAdmin" Style="{StaticResource OutlineBtn}" Content="Restart as admin" Margin="0,10,0,0" HorizontalAlignment="Left" Visibility="Collapsed" ToolTip="Asks Windows once for administrator rights. If you say No, this window stays open in limited mode."/>
          <TextBlock x:Name="HomeFirstRunNote" Style="{StaticResource Lead}" FontSize="12" Margin="0,8,0,0" Visibility="Collapsed" TextWrapping="Wrap"/>
        </StackPanel>
        <Button x:Name="BtnStart" Style="{StaticResource OutlineBtn}" HorizontalAlignment="Left" Margin="0,16,0,14" Padding="14,8">
          <StackPanel>
            <TextBlock Text="Run the full safe cleanup in one go" FontWeight="SemiBold"/>
            <TextBlock x:Name="StartSub" Text="Usually 5 to 10 minutes. Optional Windows Update leftovers can add 5 to 20 minutes. Keep this window open." FontSize="12.5" Foreground="#5B6170" TextWrapping="Wrap"/>
          </StackPanel>
        </Button>
        <StackPanel>
        <UniformGrid Columns="3" Rows="2" VerticalAlignment="Top" Margin="-7,0,-7,0">
          <Button x:Name="TileCheck" Style="{StaticResource Tile}" Margin="7" MinHeight="128">
            <StackPanel>
              <Border Width="30" Height="30" CornerRadius="7" Background="#FDECEC" HorizontalAlignment="Left"><TextBlock Text="&#xE95E;" FontFamily="Segoe MDL2 Assets" Foreground="#E0242F" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
              <TextBlock Text="Detailed check" FontWeight="Bold" FontSize="14.5" Margin="0,10,0,3"/>
              <TextBlock Text="Disk space, startup apps, drive health, security, crashes and a quick look for anything sketchy. Changes nothing." Foreground="#5B6170" TextWrapping="Wrap"/>
            </StackPanel>
          </Button>
          <Button x:Name="TileClean" Style="{StaticResource Tile}" Margin="7" MinHeight="128">
            <StackPanel>
              <Border Width="30" Height="30" CornerRadius="7" Background="#E7F6EC" HorizontalAlignment="Left"><TextBlock Text="&#xE74D;" FontFamily="Segoe MDL2 Assets" Foreground="#1A7F37" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
              <TextBlock Text="Clean &amp; speed up" FontWeight="Bold" FontSize="14.5" Margin="0,10,0,3"/>
              <TextBlock Text="Choose exactly what to clean: temporary files, Windows Update leftovers, startup apps and more." Foreground="#5B6170" TextWrapping="Wrap"/>
            </StackPanel>
          </Button>
          <Button x:Name="TileGaming" Style="{StaticResource Tile}" Margin="7" MinHeight="128" Background="#FFF3F3" BorderBrush="#F6C9CC">
            <StackPanel>
              <Border Width="30" Height="30" CornerRadius="7" Background="#FBDADC" HorizontalAlignment="Left"><TextBlock Text="&#xE7FC;" FontFamily="Segoe MDL2 Assets" Foreground="#C01B26" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
              <TextBlock Text="Gaming boost" FontWeight="Bold" FontSize="14.5" Margin="0,10,0,3"/>
              <TextBlock Text="Refresh rate, RAM speed, graphics driver, overlays and temperatures, with one-click safe fixes." Foreground="#5B6170" TextWrapping="Wrap"/>
            </StackPanel>
          </Button>
          <Button x:Name="TileUninstall" Style="{StaticResource Tile}" Margin="7" MinHeight="128">
            <StackPanel>
              <Border Width="30" Height="30" CornerRadius="7" Background="#FDECEC" HorizontalAlignment="Left"><TextBlock Text="&#xE74D;" FontFamily="Segoe MDL2 Assets" Foreground="#E0242F" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
              <TextBlock Text="Uninstall apps" FontWeight="Bold" FontSize="14.5" Margin="0,10,0,3"/>
              <TextBlock Text="See installed apps by size and remove the ones you don't use with their own uninstaller. Nothing is ticked for you." Foreground="#5B6170" TextWrapping="Wrap"/>
            </StackPanel>
          </Button>
          <Button x:Name="TileUndo" Style="{StaticResource Tile}" Margin="7" MinHeight="128">
            <StackPanel>
              <Border Width="30" Height="30" CornerRadius="7" Background="#EEF0F3" HorizontalAlignment="Left"><TextBlock Text="&#xE7A7;" FontFamily="Segoe MDL2 Assets" Foreground="#5B6170" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
              <TextBlock Text="Undo changes" FontWeight="Bold" FontSize="14.5" Margin="0,10,0,3"/>
              <TextBlock Text="Undo settings this toolkit changed, such as startup apps, Game Bar and refresh rate." Foreground="#5B6170" TextWrapping="Wrap"/>
            </StackPanel>
          </Button>
          <Button x:Name="TileBackup" Style="{StaticResource Tile}" Margin="7" MinHeight="128">
            <StackPanel>
              <Border Width="30" Height="30" CornerRadius="7" Background="#FDECEC" HorizontalAlignment="Left"><TextBlock Text="&#xE8C8;" FontFamily="Segoe MDL2 Assets" Foreground="#E0242F" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
              <TextBlock Text="Back up files first" FontWeight="Bold" FontSize="14.5" Margin="0,10,0,3"/>
              <TextBlock Text="Copy Desktop, Documents and Pictures to a USB drive before any work. Copy only; nothing is ticked for you." Foreground="#5B6170" TextWrapping="Wrap"/>
            </StackPanel>
          </Button>
        </UniformGrid>
          <Border Background="White" BorderBrush="#E3E6EC" BorderThickness="1" CornerRadius="10" Padding="18,14" Margin="0,14,0,8">
            <DockPanel>
              <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                <Button x:Name="HomeProtected" Style="{StaticResource OutlineBtn}" Content="Protected on this PC" ToolTip="What this toolkit will never touch on this PC."/>
                <Button x:Name="HomeTechTools" Style="{StaticResource OutlineBtn}" Content="Tech tools" Margin="0" ToolTip="Visit report, since last time, handoff page, never-touch list and backup."/>
              </StackPanel>
              <StackPanel VerticalAlignment="Center" Margin="0,0,16,0">
                <TextBlock Text="FOR THE TECHNICIAN" Style="{StaticResource Eyebrow}" Margin="0,0,0,4"/>
                <TextBlock Text="Visit report, handoff page, never-touch list and backup." Foreground="#5B6170" TextWrapping="Wrap"/>
              </StackPanel>
            </DockPanel>
          </Border>
        </StackPanel>
        </StackPanel>
        </ScrollViewer>
      </Grid>

      <Grid x:Name="ViewClean" Visibility="Collapsed">
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
        <StackPanel Grid.Row="0">
          <Button x:Name="CleanBack" Style="{StaticResource LinkBtn}"><StackPanel Orientation="Horizontal"><TextBlock Text="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="10" VerticalAlignment="Center"/><TextBlock Text="Back" Margin="6,0,0,0"/></StackPanel></Button>
          <TextBlock Text="CLEAN &amp; SPEED UP" Style="{StaticResource Eyebrow}"/>
          <TextBlock Text="Pick what to clean" Style="{StaticResource H1}"/>
          <TextBlock Style="{StaticResource Lead}" Text="A restore point is made before the first change. Personal files, Downloads, games, game worlds and browser logins are never touched."/>
        </StackPanel>
        <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,14,0,0">
          <StackPanel x:Name="CleanList"/>
        </ScrollViewer>
        <DockPanel Grid.Row="2" Margin="0,10,0,0">
          <Button x:Name="CleanGo" DockPanel.Dock="Right" Style="{StaticResource RedBtn}" Content="Start cleanup" Margin="0"/>
          <TextBlock Foreground="#8A8F9C" FontSize="12" TextWrapping="Wrap" VerticalAlignment="Center" Margin="0,0,16,0" Text="Nothing is ticked. Tick what you want, then start. A restore point is made before the first change. Windows Update leftovers can take 5 to 20 minutes. You can stop after the current step."/>
        </DockPanel>
      </Grid>

      <Grid x:Name="ViewHealth" Visibility="Collapsed">
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
        <Grid Grid.Row="0">
          <StackPanel>
            <Button x:Name="HealthBack" Style="{StaticResource LinkBtn}"><StackPanel Orientation="Horizontal"><TextBlock Text="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="10" VerticalAlignment="Center"/><TextBlock Text="Back" Margin="6,0,0,0"/></StackPanel></Button>
            <TextBlock Text="DETAILED CHECK" Style="{StaticResource Eyebrow}"/>
            <TextBlock x:Name="HealthTitle" Text="Checking this PC..." Style="{StaticResource H1}" Focusable="True" KeyboardNavigation.IsTabStop="True"/>
          </StackPanel>
          <Border Style="{StaticResource Chip}" Margin="0,26,0,0"><TextBlock x:Name="HealthChip" Text="Checking..." FontSize="12" Foreground="#5B6170"/></Border>
        </Grid>
        <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,14,0,0">
          <StackPanel>
            <Border x:Name="HealthLoading" Background="White" BorderBrush="#E3E6EC" BorderThickness="1" CornerRadius="10" Padding="18,16">
              <StackPanel>
                <TextBlock x:Name="HealthLoadingText" Text="Checking this PC. This usually takes 15 to 30 seconds. On a slower PC, some folder sizes may stop early and are marked as estimates." FontWeight="SemiBold"/>
                <TextBlock x:Name="HealthLoadingSub" Text="" Foreground="#8A8F9C" Margin="0,4,0,0"/>
              </StackPanel>
            </Border>
            <TextBlock x:Name="HealthGlance" TextWrapping="Wrap" FontSize="14" FontWeight="SemiBold" Foreground="#1B1F2A" Margin="0,0,0,6" Visibility="Collapsed"/>
            <TextBlock x:Name="HealthNext" TextWrapping="Wrap" FontSize="13" Foreground="#1B1F2A" Margin="0,0,0,10" Visibility="Collapsed"/>
            <TextBox x:Name="HealthFilterBox" Margin="0,0,0,10" MinHeight="30" Padding="8,5" VerticalContentAlignment="Center" BorderBrush="#D3D7DF" Visibility="Collapsed" ToolTip="Filter these cards by name or group (Speed, Storage, Security, Network, Other).">
              <TextBox.Style>
                <Style TargetType="TextBox">
                  <Style.Triggers>
                    <Trigger Property="Text" Value="">
                      <Setter Property="Background">
                        <Setter.Value>
                          <VisualBrush Stretch="None" AlignmentX="Left" AlignmentY="Center"><VisualBrush.Visual><TextBlock Text="  Filter cards, for example storage or network" Foreground="#8A8F9C" FontSize="13"/></VisualBrush.Visual></VisualBrush>
                        </Setter.Value>
                      </Setter>
                    </Trigger>
                  </Style.Triggers>
                </Style>
              </TextBox.Style>
            </TextBox>
            <Grid x:Name="HealthCards" Margin="-6,0,-6,0"/>
            <TextBlock x:Name="HealthNotes" Foreground="#8A8F9C" FontSize="12" TextWrapping="Wrap" Margin="0,6,0,0"/>
          </StackPanel>
        </ScrollViewer>
        <DockPanel Grid.Row="2" Margin="0,10,0,0">
          <Button x:Name="HealthStart" DockPanel.Dock="Right" Style="{StaticResource RedBtn}" Content="Run the full safe cleanup" Margin="0"/>
          <Button x:Name="HealthShare" DockPanel.Dock="Right" Style="{StaticResource OutlineBtn}" Content="Share summary" Margin="0,0,10,0" IsEnabled="False"/>
          <Button x:Name="HealthCompareLast" DockPanel.Dock="Right" Style="{StaticResource OutlineBtn}" Content="Since last time" Margin="0,0,10,0" IsEnabled="False"/>
          <Button x:Name="HealthCompare" DockPanel.Dock="Right" Style="{StaticResource OutlineBtn}" Content="Saved checks" Margin="0,0,10,0"/>
          <CheckBox x:Name="HealthDetailed" DockPanel.Dock="Left" VerticalAlignment="Center" Margin="0,0,18,0" IsChecked="False" ToolTip="Plain by default. Ticked: adds the raw readings under the newer cards. Nothing is changed or saved."><TextBlock Text="Show raw values" FontSize="12" Foreground="#5B6170"/></CheckBox>
          <TextBlock Foreground="#8A8F9C" FontSize="12" TextWrapping="Wrap" VerticalAlignment="Center" Margin="0,0,16,0" Text="This check changes nothing."/>
        </DockPanel>
      </Grid>

      <Grid x:Name="ViewProgress" Visibility="Collapsed">
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
        <Grid Grid.Row="0">
          <StackPanel>
            <TextBlock x:Name="ProgEyebrow" Text="SAFE CLEANUP" Style="{StaticResource Eyebrow}"/>
            <TextBlock Text="Working on this PC" Style="{StaticResource H1}"/>
            <TextBlock x:Name="ProgLead" Style="{StaticResource Lead}" Text="Keep this window open. You'll be asked before anything that can't easily be undone."/>
          </StackPanel>
          <Border Style="{StaticResource Chip}"><TextBlock x:Name="ProgChip" Text="Step 1 of 10" FontSize="12" Foreground="#5B6170"/></Border>
        </Grid>
        <StackPanel Grid.Row="1" Margin="0,16,0,0">
          <DockPanel><TextBlock x:Name="ProgStepOf" DockPanel.Dock="Right" Foreground="#5B6170" FontSize="12"/><TextBlock x:Name="ProgPct" Text="0% complete" Foreground="#5B6170" FontSize="12"/></DockPanel>
          <ProgressBar x:Name="ProgBar" Minimum="0" Maximum="100" Value="0" Margin="0,6,0,12"/>
          <DockPanel>
            <Button x:Name="ProgStop" DockPanel.Dock="Right" Style="{StaticResource OutlineBtn}" Content="Stop after this step" Margin="12,0,0,0" VerticalAlignment="Top"/>
            <Button x:Name="ProgSkip" DockPanel.Dock="Right" Style="{StaticResource OutlineBtn}" Content="Skip this app" Margin="12,0,0,0" VerticalAlignment="Top" Visibility="Collapsed"/>
            <Border Background="#FFF1F2" BorderBrush="#F8C9CD" BorderThickness="1" CornerRadius="8" Padding="14,10">
              <StackPanel>
                <TextBlock x:Name="ProgStatus" Text="Starting..." Foreground="#B3121D" FontWeight="SemiBold" TextWrapping="Wrap"/>
                <TextBlock x:Name="ProgSlow" Visibility="Collapsed" Foreground="#8A5A00" FontSize="12" Margin="0,3,0,0" TextWrapping="Wrap" Text="Windows is removing old update files. This can take 5 to 20 minutes, so please keep this window open."/>
              </StackPanel>
            </Border>
          </DockPanel>
        </StackPanel>
        <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto" Margin="0,10,0,0">
          <StackPanel>
            <StackPanel x:Name="StepsPanel"/>
            <Expander Header="Show details" Margin="0,8,0,0" Foreground="#5B6170">
              <TextBox x:Name="LogBox" IsReadOnly="True" FontFamily="Consolas" FontSize="11.5" Height="160" TextWrapping="NoWrap" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" Margin="0,6,0,0" BorderBrush="#E3E6EC"/>
            </Expander>
          </StackPanel>
        </ScrollViewer>
      </Grid>

      <Grid x:Name="ViewDone" Visibility="Collapsed">
        <StackPanel>
          <Border x:Name="DoneIconBg" Width="52" Height="52" CornerRadius="26" Background="#E7F6EC" HorizontalAlignment="Left"><TextBlock x:Name="DoneIcon" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="22" Foreground="#1A7F37" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
          <TextBlock x:Name="DoneEyebrow" Text="ALL DONE" Style="{StaticResource Eyebrow}" Margin="0,14,0,4"/>
          <TextBlock x:Name="DoneTitle" Text="Your PC is cleaned up" Style="{StaticResource H1}"/>
          <TextBlock x:Name="DoneLead" Style="{StaticResource Lead}" Text=""/>
          <UniformGrid x:Name="DoneStats" Columns="3" Margin="-6,18,-6,0"/>
          <Border x:Name="DoneGapBox" Visibility="Collapsed" Background="#FFF8E6" BorderBrush="#F3DDA0" BorderThickness="1" CornerRadius="8" Padding="14,10" Margin="0,14,0,0">
            <DockPanel>
              <TextBlock DockPanel.Dock="Left" Text="&#xE946;" FontFamily="Segoe MDL2 Assets" Foreground="#8A5A00" VerticalAlignment="Top" Margin="0,2,10,0"/>
              <TextBlock x:Name="DoneGap" Foreground="#6B4700" TextWrapping="Wrap"/>
            </DockPanel>
          </Border>
          <Border Background="#FFF8E6" BorderBrush="#F3DDA0" BorderThickness="1" CornerRadius="8" Padding="14,10" Margin="0,14,0,0">
            <DockPanel>
              <TextBlock DockPanel.Dock="Left" Text="&#xE777;" FontFamily="Segoe MDL2 Assets" Foreground="#8A5A00" VerticalAlignment="Top" Margin="0,2,10,0"/>
              <TextBlock x:Name="DoneRestart" Foreground="#6B4700" TextWrapping="Wrap" Text="Restart the PC to finish. Startup app changes and some Windows cleanup only take full effect after a restart."/>
            </DockPanel>
          </Border>
          <TextBlock x:Name="DoneFolder" Foreground="#8A8F9C" FontSize="12" Margin="0,10,0,0" TextWrapping="Wrap"/>
          <CheckBox x:Name="DoneCopyDesktop" Margin="0,14,0,0">
            <TextBlock Text="Copy the visit report to the Desktop (so you keep a copy if this ran from a USB stick)" TextWrapping="Wrap"/>
          </CheckBox>
          <TextBlock x:Name="DoneCopyResult" Foreground="#1A7F37" FontSize="12" Margin="0,6,0,0" TextWrapping="Wrap" Visibility="Collapsed"/>
          <StackPanel Orientation="Horizontal" Margin="0,16,0,0">
            <Button x:Name="DoneOpenPage" Style="{StaticResource RedBtn}" Content="View visit report"/>
            <Button x:Name="DoneRetry" Style="{StaticResource OutlineBtn}" Content="Retry the failed steps" Visibility="Collapsed"/>
            <Button x:Name="DoneOpenFolder" Style="{StaticResource OutlineBtn}" Content="Open report folder"/>
            <Button x:Name="DoneHome" Style="{StaticResource OutlineBtn}" Content="Done"/>
          </StackPanel>
        </StackPanel>
      </Grid>

      <Grid x:Name="ViewGaming" Visibility="Collapsed">
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
        <Grid Grid.Row="0">
          <StackPanel>
            <Button x:Name="GamingBack" Style="{StaticResource LinkBtn}"><StackPanel Orientation="Horizontal"><TextBlock Text="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="10" VerticalAlignment="Center"/><TextBlock Text="Back" Margin="6,0,0,0"/></StackPanel></Button>
            <TextBlock Text="GAMING BOOST" Style="{StaticResource Eyebrow}"/>
            <TextBlock Text="Gaming check" Style="{StaticResource H1}"/>
            <TextBlock Style="{StaticResource Lead}" Text="Settings that can hold back game performance on this PC. Safe fixes take one click and can be undone. BIOS changes and driver installs are always left to you."/>
          </StackPanel>
          <Border Style="{StaticResource Chip}" Margin="0,26,0,0">
            <StackPanel Orientation="Horizontal"><Ellipse x:Name="GamingChipDot" Width="8" Height="8" Fill="#F0A500" VerticalAlignment="Center"/><TextBlock x:Name="GamingChip" Text="Checking..." Margin="6,0,0,0" FontSize="12" Foreground="#5B6170"/></StackPanel>
          </Border>
        </Grid>
        <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,14,0,0">
          <StackPanel>
            <Border x:Name="GamingLoading" Background="White" BorderBrush="#E3E6EC" BorderThickness="1" CornerRadius="10" Padding="18,16">
              <TextBlock x:Name="GamingLoadingText" Text="Reading monitor, RAM, graphics driver, Game Bar and temperatures..." FontWeight="SemiBold" TextWrapping="Wrap"/>
            </Border>
            <Grid x:Name="GamingCards" Margin="-6,0,-6,0"/>
          </StackPanel>
        </ScrollViewer>
        <DockPanel Grid.Row="2" Margin="0,10,0,0">
          <Button x:Name="GamingApply" DockPanel.Dock="Right" Style="{StaticResource RedBtn}" Content="Apply safe fixes" Margin="0" IsEnabled="False"/>
          <TextBlock x:Name="GamingNote" Foreground="#8A8F9C" FontSize="12" TextWrapping="Wrap" VerticalAlignment="Center" Margin="0,0,16,0" Text=""/>
        </DockPanel>
      </Grid>

      <Grid x:Name="ViewUninstall" Visibility="Collapsed">
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
        <StackPanel Grid.Row="0">
          <Button x:Name="UninstallBack" Style="{StaticResource LinkBtn}"><StackPanel Orientation="Horizontal"><TextBlock Text="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="10" VerticalAlignment="Center"/><TextBlock Text="Back" Margin="6,0,0,0"/></StackPanel></Button>
          <TextBlock Text="UNINSTALL APPS" Style="{StaticResource Eyebrow}"/>
          <TextBlock Text="Uninstall apps" Style="{StaticResource H1}"/>
          <TextBlock Style="{StaticResource Lead}" Text="Biggest first. Tick the apps you don't use and each one's own uninstaller runs in turn. Nothing is ticked for you, and launchers, drivers and parts of Windows are protected. An uninstall can't be undone."/>
        </StackPanel>
        <Grid Grid.Row="1" Margin="0,14,0,0">
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
          <Grid>
            <TextBox x:Name="UninstallSearch" Padding="30,6,8,6" BorderBrush="#D3D7DF" VerticalContentAlignment="Center" FontSize="13"/>
            <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" Foreground="#8A8F9C" FontSize="12" VerticalAlignment="Center" Margin="10,0,0,0" IsHitTestVisible="False"/>
            <TextBlock x:Name="UninstallSearchHint" Text="Search by name or publisher" Foreground="#8A8F9C" VerticalAlignment="Center" Margin="31,0,0,0" IsHitTestVisible="False"/>
          </Grid>
          <ComboBox x:Name="UninstallFilter" Grid.Column="1" MinWidth="170" Margin="10,0,0,0" Padding="8,5" VerticalContentAlignment="Center">
            <ComboBoxItem Content="All apps" Tag="all" IsSelected="True"/>
            <ComboBoxItem Content="Desktop apps" Tag="desktop"/>
            <ComboBoxItem Content="Store apps" Tag="store"/>
            <ComboBoxItem Content="Hide protected" Tag="removable"/>
          </ComboBox>
          <Button x:Name="UninstallAppData" Grid.Column="2" Style="{StaticResource OutlineBtn}" Margin="10,0,0,0" Content="Old app data" ToolTip="Folders left behind by apps you removed (50 MB or more, unused for 90 days or more)"/>
        </Grid>
        <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto" Margin="0,10,0,0">
          <StackPanel>
            <TextBlock x:Name="UninstallSummary" Foreground="#5B6170" FontSize="12" Margin="2,0,0,8" TextWrapping="Wrap"/>
            <Border x:Name="UninstallLoading" Background="White" BorderBrush="#E3E6EC" BorderThickness="1" CornerRadius="10" Padding="18,16" Visibility="Collapsed">
              <TextBlock x:Name="UninstallLoadingText" Text="Reading installed apps and their sizes. This can take a minute..." FontWeight="SemiBold" TextWrapping="Wrap"/>
            </Border>
            <StackPanel x:Name="UninstallList"/>
          </StackPanel>
        </ScrollViewer>
        <DockPanel Grid.Row="3" Margin="0,10,0,0">
          <Button x:Name="UninstallGo" DockPanel.Dock="Right" Style="{StaticResource RedBtn}" Content="Uninstall selected" IsEnabled="False"/>
          <TextBlock x:Name="UninstallNote" Foreground="#8A8F9C" FontSize="12" TextWrapping="Wrap" VerticalAlignment="Center" Margin="0,0,16,0" Text="You confirm the list before anything runs. Some uninstallers open their own window. A list of removed apps with reinstall links is saved in the report folder."/>
        </DockPanel>
      </Grid>

      <Grid x:Name="ViewUndo" Visibility="Collapsed">
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
        <StackPanel Grid.Row="0">
          <Button x:Name="UndoBack" Style="{StaticResource LinkBtn}"><StackPanel Orientation="Horizontal"><TextBlock Text="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="10" VerticalAlignment="Center"/><TextBlock Text="Back" Margin="6,0,0,0"/></StackPanel></Button>
          <TextBlock Text="UNDO CHANGES" Style="{StaticResource Eyebrow}"/>
          <TextBlock Text="Undo changes" Style="{StaticResource H1}"/>
          <TextBlock Style="{StaticResource Lead}" Text="Puts back the exact old setting for each change this toolkit recorded, such as startup apps, power plan and refresh rate. Things that can't be undone are listed too, so nothing is hidden. For a full rollback, use System Restore."/>
          <TextBlock x:Name="UndoTotals" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="#5B6170" FontSize="12"/>
          <StackPanel x:Name="UndoJobRow" Orientation="Horizontal" Margin="0,14,0,0">
            <TextBlock Text="Job" VerticalAlignment="Center" Foreground="#5B6170" FontWeight="SemiBold" Margin="0,0,10,0"/>
            <ComboBox x:Name="UndoJobs" MinWidth="340" Padding="8,5"/>
          </StackPanel>
        </StackPanel>
        <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,12,0,0">
          <StackPanel>
            <StackPanel x:Name="UndoList"/>
            <TextBlock x:Name="UndoResult" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="#1A7F37" FontWeight="SemiBold"/>
          </StackPanel>
        </ScrollViewer>
        <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,10,0,0">
          <Button x:Name="UndoRestore" Style="{StaticResource OutlineBtn}" Content="Open System Restore"/>
          <Button x:Name="UndoGo" Style="{StaticResource RedBtn}" Content="Undo changes" Margin="0"/>
        </StackPanel>
      </Grid>
    </Grid>
    </Grid>

    <DockPanel Grid.Row="3" Margin="32,0,32,14">
      <TextBlock DockPanel.Dock="Right" Text="For Windows 10 and 11" Foreground="#8A8F9C" FontSize="12"/>
      <CheckBox x:Name="TextSizeBox" DockPanel.Dock="Left" VerticalAlignment="Center" Margin="0,0,18,0" ToolTip="Makes the text in this window larger. Saved in the Reports folder and used the next time you open the toolkit.">
        <TextBlock Text="Larger text" FontSize="12" Foreground="#5B6170"/>
      </CheckBox>
      <CheckBox x:Name="HealthShowFineBox" DockPanel.Dock="Left" VerticalAlignment="Center" Margin="0,0,18,0" ToolTip="When ticked, Check this PC keeps the cards that look fine open. Off by default. Saved in the Reports folder.">
        <TextBlock Text="Keep the cards that look fine open" FontSize="12" Foreground="#5B6170"/>
      </CheckBox>
      <CheckBox x:Name="DarkModeBox" DockPanel.Dock="Left" VerticalAlignment="Center" Margin="0,0,18,0" ToolTip="Uses a dark window and keeps the red accent. Saved in the Prefs folder next to this toolkit, not in Reports. When Windows High Contrast is on, those system colors are used instead.">
        <TextBlock Text="Dark mode" FontSize="12" Foreground="#5B6170"/>
      </CheckBox>
      <TextBlock Text="&#169; 2026 NosBuilds" Foreground="#8A8F9C" FontSize="12" VerticalAlignment="Center"/>
    </DockPanel>
  </Grid>
</Window>
'@

function New-Brush([string]$Hex) { return (New-Object System.Windows.Media.BrushConverter).ConvertFromString($Hex) }

function ConvertFrom-XamlText([string]$Xaml) {
    return [System.Windows.Markup.XamlReader]::Parse($Xaml.Replace('__STYLES__', $script:StylesXaml))
}

try {
    $script:win = ConvertFrom-XamlText $script:WindowXaml
} catch { Stop-WithFatal ('Window layout failed to load: ' + $_.Exception.Message) }

function N([string]$Name) { return $script:win.FindName($Name) }
$script:Views = @('ViewSimple', 'ViewFixResults', 'ViewHome', 'ViewClean', 'ViewHealth', 'ViewProgress', 'ViewDone', 'ViewGaming', 'ViewUninstall', 'ViewUndo')
function Show-View([string]$Name) {
    foreach ($v in $script:Views) { $el = N $v; if ($v -eq $Name) { $el.Visibility = 'Visible' } else { $el.Visibility = 'Collapsed' } }
    try {
        $box = N 'HealthShowFineBox'
        if ($box) {
            if ($Name -eq 'ViewSimple') { $box.Visibility = 'Collapsed' } else { $box.Visibility = 'Visible' }
        }
    } catch { }
}
function Update-UiTabBar {
    $simple = $true
    try { $simple = [bool](Test-IsUiTabSimple) } catch { }
    try {
        $ts = N 'TabSimple'; $ta = N 'TabAdvanced'
        $bs = N 'TabSimpleBar'; $ba = N 'TabAdvancedBar'
        if ($simple) {
            if ($ts) { $ts.Foreground = (New-Brush '#E0242F'); $ts.FontWeight = 'Bold' }
            if ($ta) { $ta.Foreground = (New-Brush '#5B6170'); $ta.FontWeight = 'SemiBold' }
            if ($bs) { $bs.Visibility = 'Visible' }
            if ($ba) { $ba.Visibility = 'Collapsed' }
        } else {
            if ($ta) { $ta.Foreground = (New-Brush '#E0242F'); $ta.FontWeight = 'Bold' }
            if ($ts) { $ts.Foreground = (New-Brush '#5B6170'); $ts.FontWeight = 'SemiBold' }
            if ($ba) { $ba.Visibility = 'Visible' }
            if ($bs) { $bs.Visibility = 'Collapsed' }
        }
    } catch { }
}
function Show-HomeOrLast {
    if (Test-IsUiTabSimple) { Show-View 'ViewSimple' } else { Show-View 'ViewHome' }
}
function Switch-UiTab([string]$Tab) {
    if (Test-Busy) { Show-Info 'Still working' 'Please wait for the current task to finish.'; return }
    if ($Tab -ne 'advanced') { $Tab = 'simple' }
    try { [void](Set-UiTab $Tab) } catch { }
    Update-UiTabBar
    if ($Tab -eq 'advanced') { Show-View 'ViewHome' } else { Show-View 'ViewSimple' }
    try { Show-SimpleLimitedNote } catch { }
}
function Show-LastUiTab {
    Update-UiTabBar
    Show-HomeOrLast
    try { Show-SimpleLimitedNote } catch { }
}
function Show-SimpleLimitedNote {
    $note = N 'SimpleLimitedNote'
    $btn = N 'SimpleRestartAdmin'
    if (-not $script:IsAdmin) {
        $lim = [string]$global:TK.SimpleLimitedModeLine
        if (-not $lim) { $lim = 'Restart as admin unlocks a few checks and optional fixes that Windows only allows for administrators, such as restore points. If you say No to the Windows prompt, every read-only check and every Settings button still works, and this window stays open in limited mode.' }
        if ($note) { $note.Text = $lim; $note.Visibility = 'Visible' }
        if ($btn) { $btn.Visibility = 'Visible'; try { Set-ControlAccessibleName $btn 'Restart as admin' } catch { } }
    } else {
        if ($note) { $note.Visibility = 'Collapsed' }
        if ($btn) { $btn.Visibility = 'Collapsed' }
    }
}
# 3.9.0-public: the list of what Check my PC looks at, shown before a check (a list only, nothing to tick).
function Set-SimplePreviewVisible([bool]$On) {
    try {
        $pv = N 'SimplePreview'
        if (-not $pv) { return }
        if ($On) {
            $head = N 'SimplePreviewHead'; if ($head) { $head.Text = [string]$global:TK.SimpleCheckPreviewHead }
            $note = N 'SimplePreviewNote'; if ($note) { $note.Text = [string]$global:TK.SimpleCheckPreviewNote }
            $list = N 'SimplePreviewList'
            if ($list) {
                $list.Children.Clear()
                # No colour is set here: the text uses the window's own colour, so light, dark and high contrast
                # themes all apply to it.
                foreach ($it in @(Get-SimpleCheckPreview)) {
                    $tb = New-Object System.Windows.Controls.TextBlock
                    $tb.Tag = 'preview'
                    $tb.Text = ([string][char]0x2022 + '  ' + [string]$it.Text)
                    $tb.TextWrapping = 'Wrap'
                    $tb.FontSize = 13
                    $tb.Margin = '0,1,0,1'
                    [void]$list.Children.Add($tb)
                }
            }
            $pv.Visibility = 'Visible'
        } else {
            $pv.Visibility = 'Collapsed'
        }
    } catch { }
}
function Show-SimpleIdle {
    Set-SimplePreviewVisible $true
    try {
        (N 'SimpleTitle').Text = 'Check this PC'
        $chip = N 'SimpleChip'
        if ($chip) { $chip.Visibility = 'Collapsed'; $chip.Text = '' }
        $re = N 'SimpleReassure'; if ($re) { $re.Visibility = 'Visible' }
        $ld = N 'SimpleLoading'; if ($ld) { $ld.Visibility = 'Collapsed' }
        $rs = N 'SimpleResults'; if ($rs) { $rs.Visibility = 'Collapsed' }
        $cb = N 'SimpleCheckBtn'; if ($cb) { $cb.Visibility = 'Visible' }
        $ag = N 'SimpleCheckAgain'; if ($ag) { $ag.Visibility = 'Collapsed' }
    } catch { }
}
function Show-SimpleLoadingState {
    Set-SimplePreviewVisible $false
    try {
        (N 'SimpleTitle').Text = 'Checking this PC...'
        $chip = N 'SimpleChip'
        if ($chip) { $chip.Text = 'Checking...'; $chip.Visibility = 'Visible' }
        $ld = N 'SimpleLoading'
        if ($ld) {
            $ld.Text = (Format-HealthScanProgress 1 12 'Checking system info')
            $ld.Visibility = 'Visible'
        }
        $rs = N 'SimpleResults'; if ($rs) { $rs.Visibility = 'Collapsed' }
        $cb = N 'SimpleCheckBtn'; if ($cb) { $cb.Visibility = 'Collapsed' }
        $ag = N 'SimpleCheckAgain'; if ($ag) { $ag.Visibility = 'Collapsed' }
    } catch { }
}
(N 'VerText').Text = 'v' + $global:TK.Version
$script:AppIcon = Join-Path $PSScriptRoot 'app.ico'
if (Test-Path -LiteralPath $script:AppIcon) { try { $script:win.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create((New-Object System.Uri $script:AppIcon)) } catch { } }

# The "(no exe)" shortcut has to hold full paths (Windows shortcuts can't be relative), so every
# start re-points it at wherever the toolkit is now (USB on another drive letter, Desktop, ...).
function Update-NoExeShortcut {
    $root = Split-Path -Parent $PSScriptRoot
    $lnkPath = Join-Path $root 'PC Tune-up Toolkit (no exe).lnk'
    if (-not (Test-Path -LiteralPath $lnkPath)) { return }
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $args2 = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + (Join-Path $PSScriptRoot 'Gui.ps1') + '" -FallbackToText'
    $ws = New-Object -ComObject WScript.Shell
    $l = $ws.CreateShortcut($lnkPath)
    if ($l.TargetPath -eq $ps -and $l.Arguments -eq $args2 -and $l.WorkingDirectory -eq $root -and $l.IconLocation -eq ($script:AppIcon + ',0')) { return }
    $l.TargetPath = $ps; $l.Arguments = $args2; $l.WorkingDirectory = $root
    $l.IconLocation = $script:AppIcon + ',0'; $l.WindowStyle = 7
    $l.Description = 'PC Tune-up Toolkit by NosBuilds (backup way to open it, no .exe)'
    $l.Save()
}
if (-not $SelfTest) { try { Update-NoExeShortcut } catch { } }

# ---------------------------------------------------------------------
#  Status colours: green = OK, amber = worth a look, orange = fix soon,
#  grey = not checked. Brand red is only used for buttons and accents.
# ---------------------------------------------------------------------
function Get-LevelLook([string]$Level) {
    switch ($Level) {
        'Good'      { return @{ Accent = '#22A447'; Bg = '#E7F6EC'; Fg = '#1A7F37'; Text = 'GOOD' } }
        'Look'      { return @{ Accent = '#F0A500'; Bg = '#FFF4DB'; Fg = '#8A5A00'; Text = 'WORTH A LOOK' } }
        'Attention' { return @{ Accent = '#EA6A0C'; Bg = '#FDEBDD'; Fg = '#9A3412'; Text = 'NEEDS ATTENTION' } }
        'Info'      { return @{ Accent = '#8A8F9C'; Bg = '#EEF0F3'; Fg = '#30353F'; Text = 'INFO' } }
        'Unknown'   { return @{ Accent = '#B8BDC7'; Bg = '#EEF0F3'; Fg = '#5B6170'; Text = 'NOT READ' } }
        default     { return @{ Accent = '#B8BDC7'; Bg = '#EEF0F3'; Fg = '#5B6170'; Text = 'NOT CHECKED' } }
    }
}

function New-TextBlock([string]$Text, [double]$Size = 13, [string]$Color = '#1B1F2A', [string]$Weight = 'Normal') {
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $Text; $t.FontSize = $Size; $t.FontWeight = $Weight; $t.TextWrapping = 'Wrap'
    $pal = $null
    try { if (Get-Command Get-HighContrastPalette -ErrorAction SilentlyContinue) { $pal = Get-HighContrastPalette } } catch { }
    if ($pal -and $pal.WindowTextBrush) {
        if ($Color -eq '#8A8F9C' -or $Color -eq '#5B6170') {
            $t.Foreground = $(if ($pal.GrayTextBrush) { $pal.GrayTextBrush } else { $pal.WindowTextBrush })
        } else { $t.Foreground = $pal.WindowTextBrush }
    } else { $t.Foreground = (New-Brush $Color) }
    return $t
}

function New-ActionButton([string]$Text, [string]$Action, [string]$Kind) {
    $b = New-Object System.Windows.Controls.Button
    $b.Content = $Text
    $b.Tag = $Action
    if ($Kind -eq 'red') { $b.Style = $script:win.FindResource('RedBtn') } else { $b.Style = $script:win.FindResource('OutlineBtn') }
    $b.Padding = '12,6'
    $b.FontSize = 12.5
    $b.Margin = '0,0,8,4'
    $b.Add_Click({ param($s, $e) Invoke-CardAction ([string]$s.Tag) })
    return $b
}

function New-Card([string]$Title, [string]$Level, [string]$Text, [string]$Sub, $Buttons, [bool]$NeedsAdmin = $false, [string]$BadgeText = '') {
    $lv = Get-LevelLook $Level
    # 1.10.0: e.g. "GOOD (BASIC CHECK)" for a drive checked without admin, so it isn't mistaken for a full test.
    if ($BadgeText) { $lv.Text = $BadgeText.ToUpper() }
    $pal = $null
    try { if (Get-Command Get-HighContrastPalette -ErrorAction SilentlyContinue) { $pal = Get-HighContrastPalette } } catch { }
    $outer = New-Object System.Windows.Controls.Border
    $outer.CornerRadius = '10'; $outer.BorderThickness = '1'; $outer.Margin = '6'
    if ($pal -and $pal.WindowBrush) {
        $outer.Background = $pal.WindowBrush
        $outer.BorderBrush = $(if ($pal.WindowTextBrush) { $pal.WindowTextBrush } else { $pal.ControlTextBrush })
    } else {
        $outer.Background = (New-Brush '#FFFFFF'); $outer.BorderBrush = (New-Brush '#E3E6EC')
    }
    $g = New-Object System.Windows.Controls.Grid
    $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = '4'
    $c1 = New-Object System.Windows.Controls.ColumnDefinition
    $g.ColumnDefinitions.Add($c0); $g.ColumnDefinitions.Add($c1)
    $acc = New-Object System.Windows.Controls.Border
    if ($pal -and $pal.HighlightBrush) { $acc.Background = $pal.HighlightBrush } else { $acc.Background = (New-Brush $lv.Accent) }
    $acc.CornerRadius = '10,0,0,10'
    [System.Windows.Controls.Grid]::SetColumn($acc, 0); [void]$g.Children.Add($acc)
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Margin = '14,12,14,14'
    [System.Windows.Controls.Grid]::SetColumn($sp, 1); [void]$g.Children.Add($sp)

    $top = New-Object System.Windows.Controls.DockPanel
    $badge = New-Object System.Windows.Controls.Border
    if ($pal -and $pal.HighlightBrush) { $badge.Background = $pal.HighlightBrush } else { $badge.Background = (New-Brush $lv.Bg) }
    $badge.CornerRadius = '9'; $badge.Padding = '8,2,9,2'; $badge.VerticalAlignment = 'Top'
    $bsp = New-Object System.Windows.Controls.StackPanel
    $bsp.Orientation = 'Horizontal'
    $dot = New-Object System.Windows.Shapes.Ellipse
    $dot.Width = 6; $dot.Height = 6
    if ($pal -and $pal.HighlightTextBrush) { $dot.Fill = $pal.HighlightTextBrush } else { $dot.Fill = (New-Brush $lv.Accent) }
    $dot.VerticalAlignment = 'Center'; $dot.Margin = '0,0,6,0'
    [void]$bsp.Children.Add($dot)
    $btx = New-TextBlock $lv.Text 10.5 $lv.Fg 'Bold'; $btx.TextWrapping = 'NoWrap'
    [void]$bsp.Children.Add($btx)
    $badge.Child = $bsp
    [System.Windows.Controls.DockPanel]::SetDock($badge, 'Right')
    [void]$top.Children.Add($badge)
    if ($NeedsAdmin) {
        # Same grey badge and wording as the uninstaller and old app data (Common.ps1).
        $na = New-Badge $global:TK.NeedsAdminBadge '#EEF0F3' '#D3D7DF' '#5B6170'
        $na.Margin = '0,0,6,0'; $na.VerticalAlignment = 'Top'
        [System.Windows.Controls.DockPanel]::SetDock($na, 'Right')
        [void]$top.Children.Add($na)
    }
    $tt = New-TextBlock $Title 14 '#1B1F2A' 'Bold'
    $tt.Margin = '0,0,8,0'
    [void]$top.Children.Add($tt)
    [void]$sp.Children.Add($top)

    $body = New-TextBlock $Text 13 '#30353F'
    $body.Margin = '0,6,0,0'
    [void]$sp.Children.Add($body)
    if ($Sub) { $s = New-TextBlock $Sub 11.5 '#8A8F9C'; $s.Margin = '0,4,0,0'; [void]$sp.Children.Add($s) }
    $btns = @($Buttons | Where-Object { $_ })
    if ($btns.Count -gt 0) {
        $bp = New-Object System.Windows.Controls.WrapPanel
        $bp.Margin = '0,10,0,0'
        foreach ($b in $btns) { [void]$bp.Children.Add((New-ActionButton $b.Text $b.Action $b.Kind)) }
        [void]$sp.Children.Add($bp)
    }
    $outer.Child = $g
    $outer.Tag = $Level
    try { $outer | Add-Member -NotePropertyName CardTitle -NotePropertyValue $Title -Force } catch { }
    return $outer
}

# Lays cards out two per row; each row is as tall as its tallest card.
function Set-CardGrid($Grid, $Cards) {
    $Grid.Children.Clear(); $Grid.RowDefinitions.Clear(); $Grid.ColumnDefinitions.Clear()
    [void]$Grid.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition))
    [void]$Grid.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition))
    $i = 0
    foreach ($c in @($Cards)) {
        if (($i % 2) -eq 0) { $rd = New-Object System.Windows.Controls.RowDefinition; $rd.Height = 'Auto'; [void]$Grid.RowDefinitions.Add($rd) }
        [System.Windows.Controls.Grid]::SetRow($c, [int][math]::Floor($i / 2))
        [System.Windows.Controls.Grid]::SetColumn($c, ($i % 2))
        [void]$Grid.Children.Add($c)
        $i++
    }
}


function New-HealthGroupHeading([string]$Text) {
    $h = New-TextBlock $Text 13 '#5B6170' 'SemiBold'
    $h.Margin = '6,14,6,2'
    try { [System.Windows.Automation.AutomationProperties]::SetHeadingLevel($h, [System.Windows.Automation.AutomationHeadingLevel]::Level2) } catch { }
    return $h
}

function Add-GroupedCardGrids($HostPanel, $Cards) {
    $list = @($Cards | Where-Object { $_ })
    if ($list.Count -eq 0) { return }
    $groups = @($list | Group-Object {
        $title = ''
        try { if ($_.PSObject.Properties['CardTitle']) { $title = [string]$_.CardTitle } } catch { }
        Get-HealthCardGroupName $title
    } | Sort-Object { Get-HealthGroupSortRank $_.Name })
    foreach ($g in $groups) {
        if ([string]$g.Name -eq 'Troubleshooters') { Add-TroubleshooterGroup $HostPanel @($g.Group); continue }
        [void]$HostPanel.Children.Add((New-HealthGroupHeading ([string]$g.Name)))
        $grid = New-Object System.Windows.Controls.Grid
        Set-CardGrid $grid @($g.Group)
        [void]$HostPanel.Children.Add($grid)
    }
}

# 3.8.0: Camera, Bluetooth, Audio, Printers and the other troubleshooters
# are one collapsed group. It opens by itself only if one needs attention.
function Get-TroubleshooterGroupLabel($Cards, [bool]$Open) {
    $list = @($Cards | Where-Object { $_ })
    $names = @($list | ForEach-Object { $t = ''; try { if ($_.PSObject.Properties['CardTitle']) { $t = [string]$_.CardTitle } } catch { }; $t } | Where-Object { $_ })
    $look = @($list | Where-Object { [string]$_.Tag -match '^(Look|Attention)' }).Count
    $lbl = $(if ($Open) { 'Hide troubleshooters' } else { 'Troubleshooters (' + $list.Count + ')' })
    if ($names.Count -gt 0 -and -not $Open) { $lbl = $lbl + ': ' + ($names -join ', ') }
    if ($look -gt 0) { $lbl = $lbl + ' - ' + $look + ' to look at' }
    return $lbl
}

function Add-TroubleshooterGroup($HostPanel, $Cards) {
    $list = @($Cards | Where-Object { $_ })
    if ($list.Count -eq 0) { return }
    $attn = @($list | Where-Object { [string]$_.Tag -match '^Attention' }).Count
    $open = ($attn -gt 0)
    $btn = New-Object System.Windows.Controls.Button
    $btn.Name = 'HealthTroubleshootersToggle'
    $btn.HorizontalAlignment = 'Left'
    $btn.Margin = '6,16,6,4'
    $btn.Padding = '12,6'
    try { $btn.Style = $script:win.FindResource('OutlineBtn') } catch { }
    $btn.Content = Get-TroubleshooterGroupLabel $list $open
    $grid = New-Object System.Windows.Controls.Grid
    $grid.Name = 'HealthTroubleshootersPanel'
    Set-CardGrid $grid $list
    $grid.Visibility = $(if ($open) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed })
    $btn.Tag = [pscustomobject]@{ Grid = $grid; Cards = $list }
    $btn.Add_Click({
        param($clicked, $e)
        $st = $clicked.Tag
        $nowOpen = ($st.Grid.Visibility -ne [System.Windows.Visibility]::Visible)
        $st.Grid.Visibility = $(if ($nowOpen) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed })
        $clicked.Content = Get-TroubleshooterGroupLabel $st.Cards $nowOpen
        try { Set-ControlAccessibleName $clicked ([string]$clicked.Content) } catch { }
    })
    try { Set-ControlAccessibleName $btn ([string]$btn.Content) } catch { }
    [void]$HostPanel.Children.Add($btn)
    [void]$HostPanel.Children.Add($grid)
}

function Set-QuietHealthCards($HostPanel, $OpenCards, $FineCards, [bool]$ShowFine) {
    $HostPanel.Children.Clear()
    if ($HostPanel -is [System.Windows.Controls.Grid]) {
        try { $HostPanel.RowDefinitions.Clear(); $HostPanel.ColumnDefinitions.Clear() } catch { }
        [void]$HostPanel.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition))
        $rd = New-Object System.Windows.Controls.RowDefinition; $rd.Height = 'Auto'
        [void]$HostPanel.RowDefinitions.Add($rd)
    }
    $stack = New-Object System.Windows.Controls.StackPanel
    $filter = ''
    try { $filter = [string]$script:HealthFilterText } catch { $filter = '' }
    try {
        $box = N 'HealthFilterBox'
        if ($box -and [string]$box.Text -and -not $filter) { $filter = [string]$box.Text }
    } catch { }
    $openShow = @($OpenCards)
    $fineShow = @($FineCards)
    try {
        if (Get-Command Select-HealthCardsByFilter -ErrorAction SilentlyContinue) {
            $openShow = @(Select-HealthCardsByFilter $OpenCards $filter)
            $fineShow = @(Select-HealthCardsByFilter $FineCards $filter)
        }
    } catch { }
    if ($filter -and @($openShow).Count -eq 0 -and ($(if ($ShowFine) { @($fineShow).Count } else { 0 })) -eq 0) {
        $empty = New-Object System.Windows.Controls.TextBlock
        $empty.Text = 'No cards match this search.'
        $empty.Margin = '6,8,6,8'
        $empty.TextWrapping = 'Wrap'
        $empty.Tag = 'nofilter'
        [void]$stack.Children.Add($empty)
    } else {
        Add-GroupedCardGrids $stack $openShow
    }
    $nFine = @($FineCards | Where-Object { $_ }).Count
    if ($nFine -gt 0) {
        $btn = New-Object System.Windows.Controls.Button
        $btn.Name = 'HealthFineToggle'
        $btn.HorizontalAlignment = 'Left'
        $btn.Margin = '6,16,6,8'
        $btn.Padding = '12,6'
        try { $btn.Style = $script:win.FindResource('OutlineBtn') } catch { }
        $word = $(if ($nFine -eq 1) { 'card' } else { 'cards' })
        $labelShow = 'Show the ' + $nFine + ' ' + $word + ' that look fine'
        $labelHide = 'Hide the cards that look fine'
        $btn.Content = $(if ($ShowFine) { $labelHide } else { $labelShow })
        try { Set-ControlAccessibleName $btn ([string]$btn.Content) } catch { }
        $finePanel = New-Object System.Windows.Controls.StackPanel
        $finePanel.Name = 'HealthFinePanel'
        $finePanel.Visibility = $(if ($ShowFine) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed })
        Add-GroupedCardGrids $finePanel $fineShow
        $script:HealthFineToggle = $btn
        $script:HealthFinePanel = $finePanel
        $btn.Add_Click({
            $script:HealthShowFine = -not [bool]$script:HealthShowFine
            try {
                $mode = $global:TK.ShowFineQuiet
                if ($script:HealthShowFine) { $mode = $global:TK.ShowFineOpen }
                [void](Set-ShowFineMode $mode)
            } catch { }
            try { $box = N 'HealthShowFineBox'; if ($box) { $box.IsChecked = [bool]$script:HealthShowFine } } catch { }
            if ($script:HealthSnap) { Show-HealthResult $script:HealthSnap }
        })
        [void]$stack.Children.Add($btn)
        [void]$stack.Children.Add($finePanel)
    } else {
        $script:HealthFineToggle = $null
        $script:HealthFinePanel = $null
    }
    if ($HostPanel -is [System.Windows.Controls.Grid]) {
        [System.Windows.Controls.Grid]::SetRow($stack, 0)
        [System.Windows.Controls.Grid]::SetColumn($stack, 0)
    }
    [void]$HostPanel.Children.Add($stack)
}

function Announce-FinishedCheck([string]$Name, [string]$Live = 'Polite') {
    $el = $null
    try { $el = N $Name } catch { }
    if (-not $el) { return }
    try { $el.Focusable = $true } catch { }
    try {
        $ls = [System.Windows.Automation.AutomationLiveSetting]::Polite
        if ($Live -eq 'Assertive') { $ls = [System.Windows.Automation.AutomationLiveSetting]::Assertive }
        [System.Windows.Automation.AutomationProperties]::SetLiveSetting($el, $ls)
        $peer = $null
        try { $peer = [System.Windows.Automation.Peers.FrameworkElementAutomationPeer]::FromElement($el) } catch { }
        if (-not $peer) { try { $peer = [System.Windows.Automation.Peers.FrameworkElementAutomationPeer]::CreatePeerForElement($el) } catch { } }
        if ($peer) { $peer.RaiseAutomationEvent([System.Windows.Automation.Peers.AutomationEvents]::LiveRegionChanged) }
    } catch { }
    try { [void]$el.Focus() } catch { }
}

function Apply-HighContrastTheme($Root = $null) {
    if (-not $Root) { $Root = $script:win }
    if (-not $Root) { return }
    $pal = $null
    try { $pal = Get-HighContrastPalette } catch { $pal = $null }
    if (-not $pal -or -not $pal.WindowBrush) {
        if ($script:ThemeDefaults) {
            try { $script:win.Background = $script:ThemeDefaults.WindowBg; $script:win.Foreground = $script:ThemeDefaults.WindowFg } catch { }
            try { (N 'Root').Background = $script:ThemeDefaults.RootBg } catch { }
        }
        return
    }
    if (-not $script:ThemeDefaults -and $script:win) {
        $script:ThemeDefaults = @{
            WindowBg = $script:win.Background
            WindowFg = $script:win.Foreground
            RootBg   = $null
        }
        try { $script:ThemeDefaults.RootBg = (N 'Root').Background } catch { }
    }
    try { $script:win.Background = $pal.WindowBrush; $script:win.Foreground = $pal.WindowTextBrush } catch { }
    try { (N 'Root').Background = $pal.WindowBrush } catch { }
    $seen = New-Object 'System.Collections.Generic.HashSet[object]'
    $walk = $null
    $walk = {
        param($o)
        if (-not $o) { return }
        try { if (-not $seen.Add($o)) { return } } catch { return }
        try {
            if ($o -is [System.Windows.Controls.TextBlock] -or $o -is [System.Windows.Controls.Label] -or $o -is [System.Windows.Controls.AccessText]) {
                $muted = $false
                try {
                    $fg = [string]$o.Foreground
                    if ($fg -match '8A8F9C|5B6170|30353F') { $muted = $true }
                } catch { }
                if ($muted -and $pal.GrayTextBrush) { $o.Foreground = $pal.GrayTextBrush }
                elseif ($pal.WindowTextBrush) { $o.Foreground = $pal.WindowTextBrush }
            } elseif ($o -is [System.Windows.Controls.TextBox] -or $o -is [System.Windows.Controls.PasswordBox]) {
                if ($pal.WindowBrush) { $o.Background = $pal.WindowBrush }
                if ($pal.WindowTextBrush) { $o.Foreground = $pal.WindowTextBrush }
            } elseif ($o -is [System.Windows.Controls.Button] -or $o -is [System.Windows.Controls.ComboBox] -or $o -is [System.Windows.Controls.ListBox]) {
                if ($pal.ControlBrush) { $o.Background = $pal.ControlBrush }
                if ($pal.ControlTextBrush) { $o.Foreground = $pal.ControlTextBrush }
            } elseif ($o -is [System.Windows.Controls.CheckBox] -or $o -is [System.Windows.Controls.RadioButton]) {
                if ($pal.WindowTextBrush) { $o.Foreground = $pal.WindowTextBrush }
            } elseif ($o -is [System.Windows.Controls.Border] -or $o -is [System.Windows.Controls.Grid] -or $o -is [System.Windows.Controls.StackPanel] -or $o -is [System.Windows.Controls.DockPanel] -or $o -is [System.Windows.Controls.ScrollViewer] -or $o -is [System.Windows.Controls.UniformGrid] -or $o -is [System.Windows.Controls.Panel] -or $o -is [System.Windows.Window]) {
                try {
                    if ($null -ne $o.Background -and $o.Background -ne [System.Windows.Media.Brushes]::Transparent) {
                        if ($pal.WindowBrush) { $o.Background = $pal.WindowBrush }
                    }
                } catch { }
                try {
                    if ($o -is [System.Windows.Controls.Border] -and $null -ne $o.BorderBrush -and $pal.WindowTextBrush) { $o.BorderBrush = $pal.WindowTextBrush }
                } catch { }
            }
        } catch { }
        try { foreach ($ch in [System.Windows.LogicalTreeHelper]::GetChildren($o)) { & $walk $ch } } catch { }
        try {
            if ($o -is [System.Windows.DependencyObject]) {
                $nch = [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($o)
                for ($i = 0; $i -lt $nch; $i++) { & $walk ([System.Windows.Media.VisualTreeHelper]::GetChild($o, $i)) }
            }
        } catch { }
    }
    & $walk $Root
}

# ---------------------------------------------------------------------
#  Dialogs (same styles, owned by the main window)
# ---------------------------------------------------------------------
$script:DialogXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="PC Tune-up Toolkit" Width="560" SizeToContent="Height" MaxHeight="760" ResizeMode="NoResize" WindowStartupLocation="CenterOwner"
        Background="White" FontFamily="Segoe UI" FontSize="13" Foreground="#1B1F2A" UseLayoutRounding="True" SnapsToDevicePixels="True" TextOptions.TextFormattingMode="Display" TextOptions.TextRenderingMode="ClearType" ShowInTaskbar="False">
  <Window.Resources>__STYLES__</Window.Resources>
  <Border x:Name="DlgRoot" Padding="24,20" Background="White">
    <StackPanel>
      <StackPanel Orientation="Horizontal">
        <Border Width="26" Height="26" CornerRadius="7" Background="#E0242F"><TextBlock Text="&#xE945;" FontFamily="Segoe MDL2 Assets" Foreground="White" FontSize="13" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <TextBlock x:Name="DlgTitle" FontSize="17" FontWeight="Bold" Margin="10,0,0,0" VerticalAlignment="Center" TextWrapping="Wrap" MaxWidth="480"/>
      </StackPanel>
      <TextBlock x:Name="DlgText" TextWrapping="Wrap" Foreground="#30353F" Margin="0,14,0,0" LineHeight="19"/>
      <ContentControl x:Name="DlgExtra" Margin="0,12,0,0"/>
      <StackPanel x:Name="DlgButtons" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0"/>
    </StackPanel>
  </Border>
</Window>
'@

# Buttons: list of @{ Text; Value; Kind }. Returns the clicked Value ($null if closed).
function Get-DarkModePalette {
    $conv = New-Object System.Windows.Media.BrushConverter
    $h = {
        param($hex)
        return $conv.ConvertFromString($hex)
    }
    return [pscustomobject]@{
        WindowBrush     = & $h '#12141A'
        SurfaceBrush    = & $h '#1B1F2A'
        CardBrush       = & $h '#232733'
        BorderBrush     = & $h '#3A3F4C'
        WindowTextBrush = & $h '#F2F4F8'
        GrayTextBrush   = & $h '#B0B6C3'
        AccentBrush     = & $h '#E0242F'
    }
}

# 3.8.0: Dark mode remembers each element's own (local) colour before it is
# changed, so turning Dark mode off puts every heading and label back.
$script:ThemeSaved = $null
function Save-ThemeLocalValue($O, [string]$Prop) {
    if (-not $O -or -not ($O -is [System.Windows.DependencyObject])) { return }
    try {
        if ($null -eq $script:ThemeSaved) { $script:ThemeSaved = New-Object 'System.Collections.Generic.Dictionary[object,object]' }
        $dpd = [System.ComponentModel.DependencyPropertyDescriptor]::FromName($Prop, $O.GetType(), $O.GetType())
        if (-not $dpd) { return }
        $dp = $dpd.DependencyProperty
        $rec = $null
        if (-not $script:ThemeSaved.TryGetValue($O, [ref]$rec)) { $rec = @{}; $script:ThemeSaved[$O] = $rec }
        if ($rec.ContainsKey($Prop)) { return }
        $rec[$Prop] = @{ Dp = $dp; Val = $O.ReadLocalValue($dp) }
    } catch { }
}

function Restore-ThemeLocalValues {
    if ($null -eq $script:ThemeSaved) { return 0 }
    $n = 0
    foreach ($kv in @($script:ThemeSaved.GetEnumerator())) {
        $o = $kv.Key
        foreach ($prop in @($kv.Value.Keys)) {
            $r = $kv.Value[$prop]
            try {
                if ($r.Val -eq [System.Windows.DependencyProperty]::UnsetValue) { $o.ClearValue($r.Dp) }
                else { $o.SetValue($r.Dp, $r.Val) }
                $n++
            } catch { }
        }
    }
    $script:ThemeSaved.Clear()
    return $n
}

function Restore-LightTheme {
    try { [void](Restore-ThemeLocalValues) } catch { }
    if (-not $script:ThemeDefaults -or -not $script:win) { return }
    try { $script:win.Background = $script:ThemeDefaults.WindowBg; $script:win.Foreground = $script:ThemeDefaults.WindowFg } catch { }
    try { (N 'Root').Background = $script:ThemeDefaults.RootBg } catch { }
}

function Apply-DarkModeTheme($Root = $null) {
    if (-not $Root) { $Root = $script:win }
    if (-not $Root) { return }
    $pal = Get-DarkModePalette
    if (-not $script:ThemeDefaults -and $script:win) {
        $script:ThemeDefaults = @{
            WindowBg = $script:win.Background
            WindowFg = $script:win.Foreground
            RootBg   = $null
        }
        try { $script:ThemeDefaults.RootBg = (N 'Root').Background } catch { }
    }
    try { $script:win.Background = $pal.WindowBrush; $script:win.Foreground = $pal.WindowTextBrush } catch { }
    try { (N 'Root').Background = $pal.WindowBrush } catch { }
    $seen = New-Object 'System.Collections.Generic.HashSet[object]'
    $walk = $null
    $walk = {
        param($o)
        if (-not $o) { return }
        try { if (-not $seen.Add($o)) { return } } catch { return }
        try {
            if ($o -is [System.Windows.Controls.TextBlock] -or $o -is [System.Windows.Controls.Label] -or $o -is [System.Windows.Controls.AccessText]) {
                $isAccent = $false
                try {
                    $fg = [string]$o.Foreground
                    if ($fg -match 'E0242F|C01B26') { $isAccent = $true }
                } catch { }
                if (-not $isAccent) {
                    $muted = $false
                    try {
                        $fg = [string]$o.Foreground
                        if ($fg -match '8A8F9C|5B6170|30353F|B0B6C3') { $muted = $true }
                    } catch { }
                    Save-ThemeLocalValue $o 'Foreground'
                    if ($muted) { $o.Foreground = $pal.GrayTextBrush }
                    else { $o.Foreground = $pal.WindowTextBrush }
                }
            } elseif ($o -is [System.Windows.Controls.TextBox] -or $o -is [System.Windows.Controls.PasswordBox]) {
                Save-ThemeLocalValue $o 'Background'; Save-ThemeLocalValue $o 'Foreground'
                $o.Background = $pal.CardBrush
                $o.Foreground = $pal.WindowTextBrush
            } elseif ($o -is [System.Windows.Controls.CheckBox] -or $o -is [System.Windows.Controls.RadioButton]) {
                Save-ThemeLocalValue $o 'Foreground'
                $o.Foreground = $pal.WindowTextBrush
            } elseif ($o -is [System.Windows.Controls.Border] -or $o -is [System.Windows.Controls.Grid] -or $o -is [System.Windows.Controls.StackPanel] -or $o -is [System.Windows.Controls.DockPanel] -or $o -is [System.Windows.Controls.ScrollViewer] -or $o -is [System.Windows.Controls.UniformGrid] -or $o -is [System.Windows.Controls.Panel] -or $o -is [System.Windows.Window]) {
                try {
                    if ($null -ne $o.Background -and $o.Background -ne [System.Windows.Media.Brushes]::Transparent) {
                        $bg = [string]$o.Background
                        if ($bg -match 'E0242F|C01B26') { }
                        else { Save-ThemeLocalValue $o 'Background'; $o.Background = $pal.WindowBrush }
                    }
                } catch { }
                try {
                    if ($o -is [System.Windows.Controls.Border] -and $null -ne $o.BorderBrush) {
                        $bb = [string]$o.BorderBrush
                        if ($bb -notmatch 'E0242F') { Save-ThemeLocalValue $o 'BorderBrush'; $o.BorderBrush = $pal.BorderBrush }
                    }
                } catch { }
            }
        } catch { }
        try {
            if ($o -is [System.Windows.FrameworkElement]) {
                $childCount = [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($o)
                for ($i = 0; $i -lt $childCount; $i++) { & $walk ([System.Windows.Media.VisualTreeHelper]::GetChild($o, $i)) }
            }
        } catch { }
        try {
            if ($o.PSObject.Properties['Children'] -and $o.Children) { foreach ($c in @($o.Children)) { & $walk $c } }
            if ($o.PSObject.Properties['Child'] -and $o.Child) { & $walk $o.Child }
            if ($o.PSObject.Properties['Content'] -and $o.Content -is [System.Windows.FrameworkElement]) { & $walk $o.Content }
        } catch { }
    }
    & $walk $Root
}

function Apply-UiTheme($Root = $null) {
    $theme = 'light'
    try { $theme = Get-EffectiveUiTheme } catch { }
    if ($theme -eq 'contrast') {
        try { Apply-HighContrastTheme $Root } catch { }
        return
    }
    if ($theme -eq 'dark') {
        try { Apply-DarkModeTheme $Root } catch { }
        return
    }
    if ($Root) { return }
    try { Restore-LightTheme } catch { }
}

function Show-ToolDialog([string]$Title, [string]$Text, $Buttons, $Extra = $null, [int]$Width = 560, [switch]$NoShow) {
    $d = ConvertFrom-XamlText $script:DialogXaml
    try { if (Get-Command Apply-UiTheme -ErrorAction SilentlyContinue) { Apply-UiTheme $d } } catch { }
    $scale = 1.0
    if (Get-Command Get-TextScale -ErrorAction SilentlyContinue) { try { $scale = [double](Get-TextScale) } catch { $scale = 1.0 } }
    if ($scale -le 0) { $scale = 1.0 }
    $d.Width = [math]::Ceiling($Width * $scale)
    $d.FontSize = 13 * $scale
    $d.FindName('DlgTitle').Text = $Title
    $d.FindName('DlgTitle').FontSize = 17 * $scale
    try { $d.FindName('DlgTitle').MaxWidth = [math]::Ceiling(480 * $scale) } catch { }
    $d.FindName('DlgText').Text = $Text
    try { $d.FindName('DlgText').LineHeight = 19 * $scale; $d.FindName('DlgText').FontSize = 13 * $scale } catch { }
    if ($null -ne $Extra) { $d.FindName('DlgExtra').Content = $Extra }
    $bp = $d.FindName('DlgButtons')
    $d.Tag = $null
    $sawDefault = $false
    $sawCancel = $false
    $made = @()
    foreach ($b in @($Buttons)) {
        $btn = New-Object System.Windows.Controls.Button
        $btn.Content = $b.Text
        $btn.Tag = $b.Value
        if ($b.Kind -eq 'red') { $btn.Style = $d.FindResource('RedBtn') } else { $btn.Style = $d.FindResource('OutlineBtn') }
        $btn.Margin = '8,0,0,0'
        $val = [string]$b.Value
        if (-not $sawCancel -and $val -match '^(?i)(no|cancel|close)$') { $btn.IsCancel = $true; $sawCancel = $true }
        if (-not $sawDefault -and ($b.Kind -eq 'red' -or $val -match '^(?i)(go|ok|yes)$')) { $btn.IsDefault = $true; $sawDefault = $true }
        try { [System.Windows.Automation.AutomationProperties]::SetName($btn, [string]$b.Text) } catch { }
        $btn.Add_Click({ param($s, $e) $w = [System.Windows.Window]::GetWindow($s); $w.Tag = $s.Tag; $w.Close() })
        [void]$bp.Children.Add($btn)
        $made += $btn
    }
    if (-not $sawDefault -and $made.Count -eq 1) { $made[0].IsDefault = $true }
    if ($NoShow) { return $d }
    try { if ($script:win.IsVisible) { $d.Owner = $script:win } } catch { }
    [void]$d.ShowDialog()
    return $d.Tag
}

# 2.1.0: first-run welcome. One screen; "Don't show again" starts unticked.
function Show-WelcomeDialog([switch]$NoShow) {
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Content = "Don't show again"
    $cb.IsChecked = $false
    $cb.Margin = '0,2,0,0'
    $d = Show-ToolDialog $global:TK.WelcomeTitle (Get-WelcomeText) @(@{ Text = 'Get started'; Value = 'ok'; Kind = 'red' }) $cb 560 -NoShow
    if ($NoShow) { return $d }
    try { if ($script:win.IsVisible) { $d.Owner = $script:win } } catch { }
    try { [void]$d.ShowDialog() } catch { }
    if ($cb.IsChecked) { [void](Set-WelcomeSeen) }
}

function Show-WhatsNewDialog([switch]$NoShow) {
    $d = Show-ToolDialog $global:TK.WhatsNewTitle (Get-WhatsNewText) @(@{ Text = "Don't show again"; Value = 'ok'; Kind = 'red' }) $null 560 -NoShow
    if ($NoShow) { return $d }
    try { if ($script:win.IsVisible) { $d.Owner = $script:win } } catch { }
    try { [void]$d.ShowDialog() } catch { }
    [void](Dismiss-WhatsNew)
}

function Invoke-RestartAsAdmin {
    # One official RunAs prompt per click. Never called automatically. Never in -SelfTest.
    if ($script:SelfTest) { return $null }
    $r = $null
    try { $r = Start-ToolkitElevated ([string]$global:TK.Root) } catch {
        Show-Info 'Restart as admin' 'Admin rights were not given. You can keep using the toolkit in limited mode.'
        return $null
    }
    if ($r -and $r.Started) {
        try { if ($script:win) { $script:win.Close() } } catch { }
        exit 0
    }
    if ($r) { Show-Info 'Restart as admin' ([string]$r.Message) }
    return $r
}

function Show-LimitedModeHome {
    $hn = N 'HomeAdminNote'
    $btn = N 'HomeRestartAdmin'
    $note = ''
    try { if (Get-Command Get-LimitedModeText -ErrorAction SilentlyContinue) { $note = Get-LimitedModeText ([bool]$script:IsAdmin) $script:HealthCardsForAdmin } } catch { }
    if (-not $note -and (Get-Command Get-StandardUserNote -ErrorAction SilentlyContinue)) { $note = Get-StandardUserNote ([bool]$script:IsAdmin) }
    if ($hn) {
        if ($note) { $hn.Text = $note; $hn.Visibility = 'Visible' } else { $hn.Visibility = 'Collapsed' }
    }
    if ($btn) {
        if (-not $script:IsAdmin) { $btn.Visibility = 'Visible' } else { $btn.Visibility = 'Collapsed' }
        try { Set-ControlAccessibleName $btn 'Restart as admin' } catch { }
    }
    try { Show-SimpleLimitedNote } catch { }
}

# 2.1.0: scrubbed shareable summary of the last quick check.
# Copying goes through this script block so the self-test can check the button without touching the clipboard.
$script:ShareClipboardSetter = { param([string]$T) [System.Windows.Clipboard]::SetText($T) }
$global:TK.ShareTimeLimitSec = 5   # Windows marks a window 'Not responding' after about 5 s without an answer
$global:TK.ShareCopiedText = 'Copied. Paste it wherever you want to share it.'
$global:TK.ShareCopyFailText = 'Could not copy. Select the text above and press Ctrl+C.'
# What "Copy text" does. The dialog stays open; the button and the label say what happened.
function Invoke-ShareCopy($Button, $Label, [string]$Text) {
    try {
        & $script:ShareClipboardSetter $Text
        $Button.Content = 'Copied'
        $Label.Text = $global:TK.ShareCopiedText
        return $true
    } catch {
        $Button.Content = 'Copy text'
        $Label.Text = $global:TK.ShareCopyFailText
        return $false
    }
}

# 2.1 b3: the card text comes from the last health check ($script:HealthSnap); nothing is checked again.
# The list of private values is read once per health check and kept for that check only
# (in memory, never saved). A new health check reads it again, so the list never gets shorter.
function Get-ShareSecretsFor($S) {
    if ($null -ne $script:ShareSecretsFor -and [object]::ReferenceEquals($script:ShareSecretsFor, $S) -and $null -ne $script:ShareSecretsList) { return @{ List = $script:ShareSecretsList; Cached = $true } }
    $l = @(Get-ShareSecrets)
    $script:ShareSecretsFor = $S; $script:ShareSecretsList = $l
    return @{ List = $l; Cached = $false }
}

function Show-ShareSummary([switch]$NoShow, $Secrets = $null) {
    $S = $script:HealthSnap
    if (-not $S) { if (-not $NoShow) { Show-Info 'Shareable summary' 'Run "Check this PC" first. The summary is made from that check.' }; return $null }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $cached = $false; $secSecs = 0.0
    try { [System.Windows.Input.Mouse]::OverrideCursor = [System.Windows.Input.Cursors]::Wait } catch { }
    try {
        if ($null -eq $Secrets) { $sr = Get-ShareSecretsFor $S; $Secrets = $sr.List; $cached = [bool]$sr.Cached }
        $secSecs = $sw.Elapsed.TotalSeconds
        $script:ShareShowFull = $false
        $t = Get-ShareSummaryText $S ([bool]$script:IsAdmin) $Secrets
    } finally { try { [System.Windows.Input.Mouse]::OverrideCursor = $null } catch { } }
    $script:LastShareTiming = [pscustomobject]@{ Total = $sw.Elapsed.TotalSeconds; Secrets = $secSecs; Cached = $cached; Count = @($Secrets).Count }
    $script:LastShareText = $t
    $p = ''; if (-not $NoShow) { $p = Save-ShareSummary $t }
    $msg = 'PC name, user names, serial numbers, MAC and IP addresses, network names, drive serials, email addresses, and printer, audio and Bluetooth device names are hidden. Read it before you share it. The short summary is shown first; use Show the full summary for the complete text of every card.'
    if ($p) { $msg += ' Saved as ' + (Split-Path -Leaf $p) + ' in the Reports folder.' } elseif (-not $NoShow) { $msg += ' It could not be saved here, so use Copy text.' }
    $panel = New-Object System.Windows.Controls.StackPanel
    $box = New-Object System.Windows.Controls.TextBox
    $box.IsReadOnly = $true; $box.TextWrapping = 'Wrap'; $box.VerticalScrollBarVisibility = 'Auto'; $box.Height = 380
    $box.FontFamily = 'Consolas'; $box.FontSize = 12; $box.Text = $t
    [void]$panel.Children.Add($box)
    $row = New-Object System.Windows.Controls.StackPanel
    $row.Orientation = 'Horizontal'; $row.Margin = '0,10,0,0'
    $copy = New-Object System.Windows.Controls.Button
    $copy.Content = 'Copy text'; $copy.Name = 'ShareCopy'
    $tog = New-Object System.Windows.Controls.Button
    $tog.Content = 'Show the full summary'; $tog.Name = 'ShareToggle'; $tog.Margin = '0,0,10,0'
    $lbl = New-Object System.Windows.Controls.TextBlock
    $lbl.Name = 'ShareCopyNote'; $lbl.Margin = '12,0,0,0'; $lbl.VerticalAlignment = 'Center'; $lbl.Foreground = (New-Brush '#5B6170'); $lbl.Text = ''
    [void]$row.Children.Add($tog); [void]$row.Children.Add($copy); [void]$row.Children.Add($lbl)
    [void]$panel.Children.Add($row)
    $copy.Tag = @{ Label = $lbl; Text = $t }
    $copy.Add_Click({ param($s, $e) [void](Invoke-ShareCopy $s $s.Tag.Label ([string]$script:LastShareText)) })
    $tog.Tag = @{ Box = $box; Copy = $copy; Label = $lbl; Snap = $S; Secrets = $Secrets }
    $tog.Add_Click({
        param($s, $e)
        $script:ShareShowFull = -not [bool]$script:ShareShowFull
        if ($script:ShareShowFull) {
            $nt = Get-ShareSummaryText $s.Tag.Snap ([bool]$script:IsAdmin) $s.Tag.Secrets -Full
            $s.Content = 'Show the short summary'
        } else {
            $nt = Get-ShareSummaryText $s.Tag.Snap ([bool]$script:IsAdmin) $s.Tag.Secrets
            $s.Content = 'Show the full summary'
        }
        $script:LastShareText = $nt
        $s.Tag.Box.Text = $nt
        $s.Tag.Copy.Tag = @{ Label = $s.Tag.Label; Text = $nt }
    })
    $d = Show-ToolDialog 'Shareable summary' $msg @(@{ Text = 'Close'; Value = 'ok'; Kind = 'red' }) $panel 700 -NoShow
    $copy.Style = $d.FindResource('OutlineBtn')
    try { $tog.Style = $d.FindResource('OutlineBtn') } catch { }
    $script:LastShareCopy = $copy; $script:LastShareCopyNote = $lbl; $script:LastShareToggle = $tog
    if ($NoShow) { return $d }
    try { if ($script:win.IsVisible) { $d.Owner = $script:win } } catch { }
    [void]$d.ShowDialog()
    return $null
}

function Show-Info([string]$Title, [string]$Text) { [void](Show-ToolDialog $Title $Text @(@{ Text = 'OK'; Value = 'ok'; Kind = 'red' })) }

function New-StartupChooser($Items) {
    $sv = New-Object System.Windows.Controls.ScrollViewer
    $sv.MaxHeight = 380; $sv.VerticalScrollBarVisibility = 'Auto'
    $sp = New-Object System.Windows.Controls.StackPanel
    $sv.Content = $sp
    $script:StartupBoxes = @()
    foreach ($it in @($Items)) {
        $row = New-Object System.Windows.Controls.Border
        $row.BorderBrush = (New-Brush '#EEF0F3'); $row.BorderThickness = '0,0,0,1'; $row.Padding = '2,7'
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Tag = $it.Number
        $inner = New-Object System.Windows.Controls.StackPanel
        [void]$inner.Children.Add((New-TextBlock ([string]$it.Name) 13 '#1B1F2A' 'SemiBold'))
        $color = '#8A8F9C'
        if ($it.Protected) {
            $why = Get-StartupProtectionLabel ([string]$it.Protected)
            $tag = 'Protected (' + $why + ')'; $cb.IsEnabled = $false
        }
        elseif ($it.State -ne 'Enabled') { $tag = 'Already off'; $cb.IsEnabled = $false }
        elseif ($it.Caution -and [string]$it.Ask -eq 'game') { $tag = 'Game launcher or chat app. Ask the owner first; it stays installed and Undo turns it back on.'; $color = '#8A5A00' }
        elseif ($it.Caution) { $tag = 'Driver or sync helper. Only turn off if you''re sure it isn''t needed.'; $color = '#8A5A00' }
        else {
            $sc = [string]$it.Scope; if ($sc) { $sc = $sc.ToLower() }
            if ([string]$it.Where -match 'Task Scheduler' -or $sc -match 'task scheduler') { $tag = 'Runs at logon or boot (Task Scheduler). Nothing is changed unless you tick it.' }
            else { $tag = 'Starts with Windows (' + $sc + ')' }
        }
        [void]$inner.Children.Add((New-TextBlock $tag 11.5 $color))
        $cb.Content = $inner
        $row.Child = $cb
        [void]$sp.Children.Add($row)
        $script:StartupBoxes += $cb
    }
    return $sv
}

$script:StartupDlgText = 'Select the apps (or logon/boot scheduled tasks) you don''t need starting with Windows. They stay installed, and Undo can turn them back on. Nothing is turned off unless you tick it. Security, anti-cheat, VPN, Windows tasks and anything on this PC''s never-touch list are protected. Game launchers and chat apps are marked: ask the owner first.'
$script:StartupDlgButtons = @(@{ Text = 'Skip'; Value = 'skip'; Kind = 'outline' }, @{ Text = 'Turn off selected'; Value = 'go'; Kind = 'red' })
$script:StartDlgButtons = @(@{ Text = 'Cancel'; Value = 'no'; Kind = 'outline' }, @{ Text = 'Start cleanup'; Value = 'go'; Kind = 'red' })
$script:BloatDlgText = 'Only apps from a short conservative list are offered. Microsoft Store, Xbox, Calculator, Photos, security software, game launchers and Edge are never listed. They can be reinstalled free from the Microsoft Store. Nothing is removed unless you tick it.'
$script:BloatDlgButtons = @(@{ Text = 'Skip'; Value = 'skip'; Kind = 'outline' }, @{ Text = 'Remove selected'; Value = 'go'; Kind = 'red' })

function New-BloatChooser($Items) {
    $sv = New-Object System.Windows.Controls.ScrollViewer
    $sv.MaxHeight = 380; $sv.VerticalScrollBarVisibility = 'Auto'
    $sp = New-Object System.Windows.Controls.StackPanel
    $sv.Content = $sp
    $script:BloatBoxes = @()
    foreach ($it in @($Items)) {
        $row = New-Object System.Windows.Controls.Border
        $row.BorderBrush = (New-Brush '#EEF0F3'); $row.BorderThickness = '0,0,0,1'; $row.Padding = '2,7'
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Tag = $it.Number
        $inner = New-Object System.Windows.Controls.StackPanel
        [void]$inner.Children.Add((New-TextBlock ([string]$it.Label) 13 '#1B1F2A' 'SemiBold'))
        $tag = 'Preinstalled extra app'
        $color = '#8A8F9C'
        if ($it.Ask) { $tag = 'The PC owner may use this. Only remove it if they agreed.'; $color = '#8A5A00' }
        [void]$inner.Children.Add((New-TextBlock $tag 11.5 $color))
        $cb.Content = $inner
        $row.Child = $cb
        [void]$sp.Children.Add($row)
        $script:BloatBoxes += $cb
    }
    return $sv
}

# A question from the worker. Returns the answer it waits for.
function Show-AskDialog($Q) {
    $d = $Q.Data
    switch ($Q.Kind) {
        'yesno' {
            $r = Show-ToolDialog $d.Title $d.Text @(@{ Text = $d.No; Value = 'no'; Kind = 'outline' }, @{ Text = $d.Yes; Value = 'yes'; Kind = 'red' })
            return ($r -eq 'yes')
        }
        'okskip' {
            $r = Show-ToolDialog $d.Title $d.Text @(@{ Text = $d.Skip; Value = 'skip'; Kind = 'outline' }, @{ Text = $d.Ok; Value = 'ok'; Kind = 'red' })
            if ($r -eq 'ok') { return 'ok' }
            return 'skip'
        }
        'startup' {
            $chooser = New-StartupChooser $d.Items
            $r = Show-ToolDialog 'Startup apps' $script:StartupDlgText $script:StartupDlgButtons $chooser 620
            if ($r -ne 'go') { return '' }
            return ((@($script:StartupBoxes | Where-Object { $_.IsChecked -and $_.IsEnabled } | ForEach-Object { [string]$_.Tag })) -join ',')
        }
        'leftovers' {
            $chooser = New-LeftoverChooser $d.Items
            $r = Show-ToolDialog (Select-Plural @($d.Items).Count 'Delete this leftover?' 'Delete leftovers?') (Get-LeftoverDlgText $d.Items) $script:LeftoverDlgButtons $chooser 680
            if ($r -ne 'go') { return '' }
            return ((@($script:LeftoverBoxes | Where-Object { $_.IsChecked -and $_.IsEnabled } | ForEach-Object { [string]$_.Tag })) -join ',')
        }
        'bloat' {
            $chooser = New-BloatChooser $d.Items
            $r = Show-ToolDialog 'Preinstalled extra apps' $script:BloatDlgText $script:BloatDlgButtons $chooser 620
            if ($r -ne 'go') { return '' }
            return ((@($script:BloatBoxes | Where-Object { $_.IsChecked -and $_.IsEnabled } | ForEach-Object { [string]$_.Tag })) -join ',')
        }
    }
    return $null
}

# "Keep this refresh rate?" with a 15 second countdown that switches back on its own.
function Show-KeepRefreshDialog([string]$What) {
    $d = Show-ToolDialog 'Keep this refresh rate?' ($What + [Environment]::NewLine + [Environment]::NewLine + 'If the screen looks wrong, click Go back or simply wait, and it will switch back on its own.') @(@{ Text = 'Go back'; Value = 'revert'; Kind = 'outline' }, @{ Text = 'Keep it'; Value = 'keep'; Kind = 'red' }) $null 520 -NoShow
    $script:KeepLeft = 15
    $lbl = New-TextBlock ('Switching back in ' + $script:KeepLeft + ' seconds...') 12 '#8A5A00' 'SemiBold'
    $d.FindName('DlgExtra').Content = $lbl
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromSeconds(1)
    $t.Tag = @{ Dialog = $d; Label = $lbl }
    $t.Add_Tick({ param($s, $e)
        $script:KeepLeft--
        $s.Tag.Label.Text = ('Switching back in ' + $script:KeepLeft + ' seconds...')
        if ($script:KeepLeft -le 0) { $s.Stop(); $s.Tag.Dialog.Tag = 'revert'; $s.Tag.Dialog.Close() }
    })
    $t.Start()
    try { $d.Owner = $script:win } catch { }
    [void]$d.ShowDialog()
    $t.Stop()
    return ($d.Tag -eq 'keep')
}

function Show-XmpGuide {
    $board = ''
    if ($script:GamingData -and $script:GamingData.Board) { $board = [string]$script:GamingData.Board }
    $nl = [Environment]::NewLine
    $key = 'Delete (or F2)'
    $where = 'Look for XMP (Intel), or EXPO or DOCP (AMD), on the first BIOS screen or under the overclocking or memory settings. Set it to Profile 1.'
    if ($board -match 'MSI|Micro-Star') { $key = 'Delete'; $where = 'MSI: on the first screen (EZ Mode) there is an "A-XMP" or "XMP" switch near the top left. Set it to Profile 1.' }
    elseif ($board -match 'ASUS') { $key = 'Delete or F2'; $where = 'ASUS: in EZ Mode set "D.O.C.P." / "XMP" / "EXPO" to Profile 1 (or Ai Tweaker > Ai Overclock Tuner in Advanced Mode, F7).' }
    elseif ($board -match 'Gigabyte') { $key = 'Delete'; $where = 'Gigabyte: in Tweaker (or Easy Mode) set "Extreme Memory Profile (X.M.P.)" / "EXPO" to Profile 1.' }
    elseif ($board -match 'ASRock') { $key = 'F2 or Delete'; $where = 'ASRock: OC Tweaker > DRAM Configuration > "Load XMP Setting" / "EXPO" > Profile 1.' }
    $text = 'XMP (EXPO on AMD) makes your RAM run at the speed on its box instead of the slower default. It is a BIOS setting, so this toolkit can''t change it for you. Here''s how:' + $nl + $nl +
        '1. Save your work and restart the PC.' + $nl +
        '2. As it starts, tap ' + $key + ' repeatedly until the BIOS opens.' + $nl +
        '3. ' + $where + $nl +
        '4. Press F10 (Save & Exit) and confirm. The PC restarts.' + $nl +
        '5. Run the Gaming check again. The RAM speed should now match.' + $nl + $nl +
        'If the PC won''t start afterwards, give it a minute: most boards return to safe settings on their own after a few tries. If not, the motherboard manual explains how to clear CMOS, which resets the BIOS.'
    if ($board) { $text = 'Your motherboard: ' + $board + $nl + $nl + $text }
    Show-Info 'Turn on XMP in the BIOS' $text
}

# ---------------------------------------------------------------------
#  Job folder (Reports\<PC>_<date>_<time>)
#  Reuses today's newest job if it has no AFTER report yet, else starts one.
# ---------------------------------------------------------------------
function Open-GuiSession([string]$ReuseDir = '') {
    if ($script:SelfTest) { return }
    if ($ReuseDir) {
        Set-Session $ReuseDir
        $sync.Session = $global:TK.Session
        return
    }
    # Always a new folder for a new check or a new cleanup. Never auto-resume.
    $dir = New-SessionFolderPath
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Set-Session $dir
    Write-JobLog ('Job started on ' + $env:COMPUTERNAME + ' by ' + $env:USERNAME + ' (toolkit ' + $global:TK.Version + ', window version)')
    $sync.Session = $global:TK.Session
}

# ---------------------------------------------------------------------
#  Background worker (one runspace per job; the window stays responsive)
# ---------------------------------------------------------------------
$script:WorkerScript = {
    param($ToolkitDir, $Task, $Arg)
    $ErrorActionPreference = 'Continue'
    try {
        $lib = Join-Path $ToolkitDir 'lib'
        foreach ($f in @('Common', 'Health', 'Browser', 'Sketchy', 'Report', 'Cleanup', 'Space', 'Gaming', 'UndoLib', 'QuickJob', 'GamingCheck', 'Uninstall', 'Network', 'Repair', 'Crashes', 'SleepBoot', 'OneDrive', 'SystemSafety', 'Upkeep', 'Support', 'Maint', 'Devices', 'Protect', 'JobState', 'BackupSignin', 'Workplace', 'Visit', 'GuiBridge')) { . (Join-Path $lib ($f + '.ps1')) }
        Initialize-Toolkit $ToolkitDir
        if ($sync.Session) { Set-Session $sync.Session }
        if ($sync.ReadOnly) { $global:TK.Log = $null; $global:TK.UndoFile = $null; $global:TK.ActionsFile = $null }
        $sync.Result = Invoke-GuiTask $Task $Arg
    } catch {
        try { Write-UnexpectedError 'window worker' $_ } catch { }
        $sync.Error = ([string]$_.Exception.Message + ' | ' + [string]$_.ScriptStackTrace)
    } finally {
        $sync.Done = $true
    }
}

function Test-Busy {
    if ($script:Job) { Show-Info 'Still working' 'Please wait for the current task to finish.'; return $true }
    return $false
}

function Start-Worker([string]$Task, $Arg, [string]$Mode) {
    $sync.Done = $false; $sync.Result = $null; $sync.Error = $null; $sync.Ask = $null; $sync.Answer = $null; $sync.AnswerId = $null
    $sync.Abort = $false; $sync.Slow = $false; $sync.Freed = [double]0; $sync.StepIndex = -1; $sync.ComparePage = $null; $sync.AutoYes = $false; $sync.JobState = $null; $sync.StepKeys = $null
    $sync.Steps.Clear()
    $script:Mode = $Mode
    $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    try { $iss.ExecutionPolicy = [Microsoft.PowerShell.ExecutionPolicy]::Bypass } catch { }
    $rs = [runspacefactory]::CreateRunspace($iss)
    $rs.ApartmentState = 'STA'
    $rs.ThreadOptions = 'ReuseThread'
    $rs.Open()
    $rs.SessionStateProxy.SetVariable('sync', $sync)
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript($script:WorkerScript.ToString()).AddArgument($script:ToolkitDir).AddArgument($Task).AddArgument($Arg)
    $script:Job = @{ PS = $ps; RS = $rs; Handle = $ps.BeginInvoke(); Task = $Task }
    (N 'ChipText').Text = 'Working...'
    (N 'ChipDot').Fill = (New-Brush '#F0A500')
}

function Complete-Worker {
    $j = $script:Job
    $script:Job = $null
    try { [void]$j.PS.EndInvoke($j.Handle) } catch { }
    try { $j.PS.Dispose(); $j.RS.Close(); $j.RS.Dispose() } catch { }
    (N 'ChipText').Text = $script:ChipIdle
    (N 'ChipDot').Fill = (New-Brush '#22A447')
    if ($sync.Error) {
        if ($script:SelfTest) { return }
        Show-Info 'Something went wrong' ('The toolkit ran into a problem and stopped this task. Nothing else was changed.' + [Environment]::NewLine + [Environment]::NewLine + ([string]$sync.Error -split ' \| ')[0] + [Environment]::NewLine + [Environment]::NewLine + 'If it keeps happening, use Start-TextMode.cmd.')
        if ($script:Mode -eq 'cleanup') { Show-Done $null }
        elseif ($script:Mode -eq 'uninstall' -or $script:Mode -eq 'applist') { try { (N 'ProgSkip').Visibility = 'Collapsed' } catch { }; $script:AppList = $null; Show-HomeOrLast }
        elseif ($script:Mode -eq 'appdatascan' -or $script:Mode -eq 'appdataremove') { Hide-AppDataLoading }
        elseif ($script:Mode -eq 'netcheck' -or $script:Mode -eq 'repaircheck') { Hide-HealthTaskLoading }
        elseif ($script:Mode -eq 'spacemeasure') { try { (N 'HealthLoading').Visibility = 'Collapsed' } catch { } }
        else { Show-HomeOrLast }
        return
    }
    switch ($script:Mode) {
        'cleanup'     { Update-ProgressView; Show-Done $sync.Result }
        'health'      { Show-HealthResult $sync.Result -Announce }
        'spacemeasure' { Finish-SpaceMeasure $sync.Result }
        'gamingcheck' { Show-GamingResult $sync.Result; try { Announce-FinishedCheck 'GamingChip' 'Polite' } catch { } }
        'gamingfix'   { Complete-GamingFix $sync.Result }
        'undoids'     { if ($sync.Result) { Show-Info 'Change undone' ('Undone: ' + ((@($sync.Result) -join ', ') -replace ' -> ', (' ' + [char]0x2192 + ' ')) + '.') }; Start-GamingCheck }
        'undoitem'    { Complete-Undo }
        'undosession' { Complete-SessionUndo }
        'undo'        { Complete-Undo }
        'updatecheck' { Complete-UpdateCheck $sync.Result }
        'copyreport'  { Complete-CopyReport $sync.Result }
        'applist'     { $script:AppList = @($sync.Result | Where-Object { $_ }); Update-UninstallList }
        'uninstall'   { Update-ProgressView; Complete-Uninstall $sync.Result }
        'gpuprefscan'  { Show-GpuPrefDialog @($sync.Result | Where-Object { $_ }) }
        'gpuprefapply' { Complete-GpuPref $sync.Result }
        'appdatascan'   { Show-AppDataDialog @($sync.Result | Where-Object { $_ }) }
        'appdataremove' { Complete-AppDataRemove $sync.Result }
        'netcheck'      { Hide-HealthTaskLoading; Show-ConnectionResult $sync.Result }
        'repaircheck'   { Hide-HealthTaskLoading; Show-RepairCheckResult $sync.Result }
        'analyzestore'  { Complete-AnalyzeStore $sync.Result }
        'winreenable'   { Complete-WinReEnable $sync.Result }
        'defenderscan'  { Complete-DefenderScan $sync.Result }
        'wifireport'    { Complete-WifiReport $sync.Result }
        'batteryreport' { Complete-BatteryReport $sync.Result }
        'printerspooler' { Complete-PrinterAction $sync.Result 'Print Spooler' }
        'printerqueue'   { Complete-PrinterAction $sync.Result 'Print queue' }
        'backuppreview'  { Complete-BackupPreview $sync.Result }
        'backupfirst'    { Complete-BackupFirst $sync.Result }
    }
}

function Update-FromWorker {
    if ($sync.Ask -and -not $script:Asking) {
        $script:Asking = $true
        $q = $sync.Ask
        $sync.Ask = $null
        $ans = $null
        try { $ans = Show-AskDialog $q } catch { $ans = $null }
        $sync.Answer = $ans
        $sync.AnswerId = $q.Id
        $script:Asking = $false
    }
    $box = N 'LogBox'
    $added = $false
    while ($script:LogShown -lt $sync.Log.Count) {
        $line = [string]$sync.Log[$script:LogShown]
        $script:LogShown++
        $box.AppendText($line + [Environment]::NewLine)
        $script:LastLog = $line.Trim()
        $added = $true
    }
    if ($added) { $box.ScrollToEnd() }
    if (($script:Mode -eq 'cleanup' -or $script:Mode -eq 'uninstall') -and $script:Job) { Update-ProgressView }
    if (($script:Mode -eq 'health' -or $script:Mode -eq 'spacemeasure' -or $script:Mode -eq 'netcheck' -or $script:Mode -eq 'repaircheck' -or $script:Mode -eq 'analyzestore' -or $script:Mode -eq 'winreenable' -or $script:Mode -eq 'defenderscan' -or $script:Mode -eq 'wifireport' -or $script:Mode -eq 'batteryreport' -or $script:Mode -eq 'printerspooler' -or $script:Mode -eq 'printerqueue' -or $script:Mode -eq 'backuppreview' -or $script:Mode -eq 'backupfirst') -and $script:Job -and $script:LastLog) {
        $rawLog = ($script:LastLog -replace '^\[(OK|!|X)\]\s*', '')
        try { (N 'HealthLoadingSub').Text = $rawLog } catch { }
        $prog = $null
        try { if ($script:Mode -eq 'health' -and (Get-Command Resolve-HealthScanProgress -ErrorAction SilentlyContinue)) { $prog = Resolve-HealthScanProgress $script:LastLog } } catch { }
        if ($prog) {
            $script:LastScanProgress = $prog
            try { (N 'HealthLoadingText').Text = $prog } catch { }
            try { $sl = N 'SimpleLoading'; if ($sl) { $sl.Text = $prog } } catch { }
            try { $chip = N 'SimpleChip'; if ($chip -and $chip.Visibility -eq 'Visible') { $chip.Text = $prog } } catch { }
        }
    }
    if ($script:Job -and $sync.Done -and -not $script:Asking) { Complete-Worker }
}

# ---------------------------------------------------------------------
#  Cleanup + progress
# ---------------------------------------------------------------------
function New-StepRow($Def) {
    $row = New-Object System.Windows.Controls.Grid
    $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = '34'
    $c1 = New-Object System.Windows.Controls.ColumnDefinition
    $row.ColumnDefinitions.Add($c0); $row.ColumnDefinitions.Add($c1)
    $ic = New-Object System.Windows.Controls.Border
    $ic.Width = 20; $ic.Height = 20; $ic.CornerRadius = '10'; $ic.VerticalAlignment = 'Top'; $ic.HorizontalAlignment = 'Left'; $ic.Margin = '0,10,0,0'
    $it = New-Object System.Windows.Controls.TextBlock
    $it.FontFamily = 'Segoe MDL2 Assets'; $it.FontSize = 10; $it.HorizontalAlignment = 'Center'; $it.VerticalAlignment = 'Center'
    $ic.Child = $it
    [System.Windows.Controls.Grid]::SetColumn($ic, 0); [void]$row.Children.Add($ic)
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Margin = '0,8,0,8'
    $tl = New-Object System.Windows.Controls.StackPanel
    $tl.Orientation = 'Horizontal'
    $title = New-TextBlock $Def.Title 13.5 '#1B1F2A' 'SemiBold'
    $title.TextWrapping = 'NoWrap'
    [void]$tl.Children.Add($title)
    $est = [string]$Def.Estimate
    if (-not $est -and $Def.Slow) { $est = '5 to 20 min' }
    if ($est) {
        $sb = New-Object System.Windows.Controls.Border
        if ($Def.Slow) {
            $sb.Background = (New-Brush '#FFF4DB'); $sb.BorderBrush = (New-Brush '#F3D58A'); $sb.Child = (New-TextBlock $est 11 '#8A5A00' 'SemiBold')
        } else {
            $sb.Background = (New-Brush '#EEF0F3'); $sb.BorderBrush = (New-Brush '#E3E6EC'); $sb.Child = (New-TextBlock $est 11 '#5B6170' 'SemiBold')
        }
        $sb.BorderThickness = '1'; $sb.CornerRadius = '9'; $sb.Padding = '7,1'; $sb.Margin = '10,0,0,0'
        [void]$tl.Children.Add($sb)
    }
    [void]$sp.Children.Add($tl)
    $sub = New-TextBlock $Def.Sub 12 '#8A8F9C'
    [void]$sp.Children.Add($sub)
    [System.Windows.Controls.Grid]::SetColumn($sp, 1); [void]$row.Children.Add($sp)
    $wrap = New-Object System.Windows.Controls.Border
    $wrap.BorderBrush = (New-Brush '#E9EBF0'); $wrap.BorderThickness = '0,0,0,1'
    $wrap.Child = $row
    return @{ Root = $wrap; Icon = $ic; Glyph = $it; Title = $title; Sub = $sub; Def = $Def }
}

function Set-StepRowState($R, [string]$State, [string]$Detail) {
    switch ($State) {
        'running' { $R.Icon.Background = (New-Brush '#FDE3E5'); $R.Glyph.Text = [string][char]0xE895; $R.Glyph.Foreground = (New-Brush '#E0242F'); $R.Title.Foreground = (New-Brush '#1B1F2A') }
        'done'    { $R.Icon.Background = (New-Brush '#E7F6EC'); $R.Glyph.Text = [string][char]0xE73E; $R.Glyph.Foreground = (New-Brush '#1A7F37'); $R.Title.Foreground = (New-Brush '#1B1F2A') }
        'failed'  { $R.Icon.Background = (New-Brush '#FFF4DB'); $R.Glyph.Text = [string][char]0xE7BA; $R.Glyph.Foreground = (New-Brush '#8A5A00'); $R.Title.Foreground = (New-Brush '#1B1F2A') }
        'skipped' { $R.Icon.Background = (New-Brush '#EEF0F3'); $R.Glyph.Text = [string][char]0xE738; $R.Glyph.Foreground = (New-Brush '#8A8F9C'); $R.Title.Foreground = (New-Brush '#8A8F9C') }
        default   { $R.Icon.Background = (New-Brush '#EEF0F3'); $R.Glyph.Text = ''; $R.Title.Foreground = (New-Brush '#7A7F8C') }
    }
    if ($Detail) { $R.Sub.Text = $Detail } else { $R.Sub.Text = $R.Def.Sub }
}

# Asked once before a cleanup that deletes things: plain tip so the numbers come out right.
function Confirm-CleanupStart([string]$Title = 'Run the full safe cleanup?', [string]$Extra = '') {
    $text = Get-SafeCleanupConfirmText
    if ($Extra) { $text = $text + [Environment]::NewLine + [Environment]::NewLine + $Extra }
    $v = Show-ToolDialog $Title $text $script:StartDlgButtons
    return ($v -eq 'go')
}

function Start-Cleanup($Keys, [string]$Eyebrow, [string]$ReuseDir = '', [switch]$Resume, [switch]$RetryFailed) {
    if (Test-Busy) { return }
    if ((Get-Command Confirm-ChangesAllowed -ErrorAction SilentlyContinue) -and -not (Confirm-ChangesAllowed 'clean up this PC')) { return }
    try { Capture-FixBeforeSnap } catch { }
    if ($ReuseDir) { Open-GuiSession $ReuseDir } else { Open-GuiSession }
    try {
        if (Get-Command Add-VisitLogChoices -ErrorAction SilentlyContinue) {
            $off = @($script:PendingVisitOffered)
            $tic = @($script:PendingVisitTicked)
            if ($tic.Count -eq 0) { $tic = @($Keys) }
            if ($off.Count -gt 0 -or $tic.Count -gt 0) { [void](Add-VisitLogChoices -Kind 'cleanup' -Offered $off -Ticked $tic) }
        }
    } catch { }
    $script:PendingVisitOffered = @(); $script:PendingVisitTicked = @()
    $script:StepDefs = @(Get-QuickJobStepDefs | Where-Object { @($Keys) -contains $_.Key })
    $script:ResumeJobDir = $(if ($Resume -or $RetryFailed) { $global:TK.Session } else { '' })
    $script:ResumeKeys = @($Keys)
    $panel = N 'StepsPanel'
    $panel.Children.Clear()
    $script:StepRows = @()
    foreach ($d in $script:StepDefs) { $r = New-StepRow $d; Set-StepRowState $r 'pending' ''; $script:StepRows += $r; [void]$panel.Children.Add($r.Root) }
    (N 'ProgEyebrow').Text = $Eyebrow
    (N 'LogBox').Clear()
    $script:LogShown = $sync.Log.Count
    (N 'ProgBar').Value = 0
    (N 'ProgStatus').Text = 'Starting...'
    Show-View 'ViewProgress'
    try { (N 'ProgStop').IsEnabled = $true; (N 'ProgStop').Visibility = 'Visible'; (N 'ProgStop').Content = 'Stop after this step'; (N 'ProgSkip').Visibility = 'Collapsed' } catch { }
    if ($script:ProgLeadDefault) { (N 'ProgLead').Text = $script:ProgLeadDefault }
    $arg = @($Keys)
    if ($Resume -or $RetryFailed) { $arg = @{ Keys = @($Keys); Resume = [bool]$Resume; RetryFailed = [bool]$RetryFailed } }
    Start-Worker 'cleanup' $arg 'cleanup'
    Update-ProgressView
}

function Update-ProgressView {
    $total = $script:StepRows.Count
    if ($total -eq 0) { return }
    $done = 0; $running = -1
    for ($i = 0; $i -lt $total; $i++) {
        $st = $sync.Steps[$i]
        if ($st) {
            Set-StepRowState $script:StepRows[$i] $st.State $st.Detail
            if ($st.State -eq 'running') { $running = $i } else { $done++ }
        } else { Set-StepRowState $script:StepRows[$i] 'pending' '' }
    }
    $part = 0; if ($running -ge 0) { $part = 0.4 }
    $pct = [int][math]::Floor((($done + $part) / $total) * 100)
    (N 'ProgBar').Value = $pct
    (N 'ProgPct').Text = ([string]$pct + '% complete')
    $cur = [math]::Min($done + 1, $total); if ($running -ge 0) { $cur = $running + 1 }
    (N 'ProgChip').Text = ('Step ' + $cur + ' of ' + $total)
    $freed = [double]$sync.Freed
    if ($freed -gt 0) { (N 'ProgStepOf').Text = ((Format-Bytes $freed) + ' freed so far') } else { (N 'ProgStepOf').Text = '' }
    if ($running -ge 0) { (N 'ProgStatus').Text = ($script:StepRows[$running].Def.Title + '...') }
    elseif ($done -ge $total) { (N 'ProgStatus').Text = 'Finished' }
    if ($running -ge 0 -and $script:StepRows[$running].Def.Slow -and $sync.Slow) { (N 'ProgSlow').Visibility = 'Visible' } else { (N 'ProgSlow').Visibility = 'Collapsed' }
}

function New-StatCard([string]$Label, [string]$Value, [string]$Sub, [double]$ValueSize = 22) {
    $b = New-Object System.Windows.Controls.Border
    $b.Background = (New-Brush '#FFFFFF'); $b.BorderBrush = (New-Brush '#E3E6EC'); $b.BorderThickness = '1'; $b.CornerRadius = '10'; $b.Padding = '16,12'; $b.Margin = '6'
    $sp = New-Object System.Windows.Controls.StackPanel
    [void]$sp.Children.Add((New-TextBlock $Label 12 '#5B6170' 'SemiBold'))
    $v = New-TextBlock $Value $ValueSize '#1B1F2A' 'Bold'; $v.Margin = '0,4,0,0'; $v.TextWrapping = 'Wrap'
    [void]$sp.Children.Add($v)
    if ($Sub) { [void]$sp.Children.Add((New-TextBlock $Sub 11.5 '#8A8F9C')) }
    $b.Child = $sp
    return $b
}

function Show-Done($R) {
    $stats = N 'DoneStats'
    $stats.Children.Clear()
    $script:DonePage = $null
    $script:DoneFolderPath = $global:TK.Session
    (N 'DoneOpenPage').Visibility = 'Collapsed'
    (N 'DoneGapBox').Visibility = 'Collapsed'
    (N 'DoneCopyDesktop').Visibility = 'Collapsed'
    (N 'DoneCopyResult').Visibility = 'Collapsed'
    (N 'DoneCopyResult').Text = ''
    try { (N 'DoneRetry').Visibility = 'Collapsed' } catch { }
    $script:RetryIsContinue = $false
    $script:RetryKeys = @()
    (N 'DoneIconBg').Background = (New-Brush '#FFF4DB'); (N 'DoneIcon').Foreground = (New-Brush '#8A5A00')
    if ($R -and [string]$R.Stopped -eq 'mismatch') {
        (N 'DoneEyebrow').Text = 'NEW JOB'
        (N 'DoneTitle').Text = 'This cleanup could not be continued'
        (N 'DoneLead').Text = $(if ($R.MismatchNote) { [string]$R.MismatchNote } else { Get-JobStateMismatchNote 'missing' })
        (N 'DoneIcon').Text = [string][char]0xE7BA
    } elseif ($null -eq $R) {
        (N 'DoneEyebrow').Text = 'STOPPED'
        (N 'DoneTitle').Text = 'The cleanup stopped early'
        (N 'DoneLead').Text = 'Something went wrong partway through. Completed steps are listed in the report folder, and every settings change can still be undone.'
        (N 'DoneIcon').Text = [string][char]0xE7BA
    } elseif ($R.Stopped -eq 'norestore') {
        (N 'DoneEyebrow').Text = 'STOPPED'
        (N 'DoneTitle').Text = 'Stopped before changing anything'
        (N 'DoneLead').Text = 'There was no restore point, so the cleanup stopped as you asked. Nothing on this PC was changed.'
        (N 'DoneIcon').Text = [string][char]0xE7BA
    } elseif ($R.Stopped -eq 'abort') {
        (N 'DoneEyebrow').Text = 'STOPPED'
        (N 'DoneTitle').Text = 'Stopped after the current step'
        (N 'DoneLead').Text = 'You stopped the cleanup. Steps that already finished are kept, and every settings change can still be undone. You can continue when you are ready; nothing starts until you click Continue the cleanup.'
        (N 'DoneIcon').Text = [string][char]0xE7BA
        $script:RetryIsContinue = $true
        try { (N 'DoneRetry').Content = 'Continue the cleanup'; (N 'DoneRetry').Visibility = 'Visible' } catch { }
    } else {
        (N 'DoneIcon').Text = [string][char]0xE73E
        (N 'DoneIconBg').Background = (New-Brush '#E7F6EC'); (N 'DoneIcon').Foreground = (New-Brush '#1A7F37')
        (N 'DoneEyebrow').Text = 'ALL DONE'
        (N 'DoneTitle').Text = 'Cleanup complete'
        $lead = 'Each step is listed in the report, along with how to undo it.'
        if ($R.Failed -eq 1) { $lead = '1 step ran into a problem and was skipped. Everything else finished. See the report for details.' }
        elseif ($R.Failed -gt 1) { $lead = ([string]$R.Failed + ' steps ran into a problem and were skipped. Everything else finished. See the report for details.') }
        (N 'DoneLead').Text = $lead
        if ([int]$R.Failed -gt 0 -and $sync.JobState) {
            $script:RetryKeys = @($sync.JobState.Steps | Where-Object { $_.State -eq 'failed' -or $_.State -eq 'incomplete' } | ForEach-Object { [string]$_.Key })
            if ($script:RetryKeys.Count -gt 0) { try { (N 'DoneRetry').Content = 'Retry the failed steps'; (N 'DoneRetry').Visibility = 'Visible' } catch { } }
        }
        [void]$stats.Children.Add((New-StatCard 'Deleted by the toolkit' (Format-Bytes ([double]$R.Freed)) 'Temporary files, caches and leftovers'))
        if ($null -ne $R.FreeBefore -and $null -ne $R.FreeAfter) {
            $when = 'From the start of the cleanup to the end'
            if ($R.FreeStartTime -and $R.FreeEndTime) { $when = 'Measured at ' + (Get-TimeOnly ([string]$R.FreeStartTime)) + ' and ' + (Get-TimeOnly ([string]$R.FreeEndTime)) }
            [void]$stats.Children.Add((New-StatCard ('Free space on ' + $env:SystemDrive) ((Format-Bytes ([double]$R.FreeBefore)) + ' ' + [char]0x2192 + ' ' + (Format-Bytes ([double]$R.FreeAfter))) $when 18))
        }
        if ($R.GapNote) { (N 'DoneGap').Text = [string]$R.GapNote; (N 'DoneGapBox').Visibility = 'Visible' }
        if ($null -ne $R.StartupBefore -and $null -ne $R.StartupAfter) {
            $sb4 = [int]$R.StartupBefore; $sa4 = [int]$R.StartupAfter
            $ssub = 'Same as before'; if ($sa4 -lt $sb4) { $ssub = 'Down from ' + $sb4 } elseif ($sa4 -gt $sb4) { $ssub = 'Up from ' + $sb4 }
            [void]$stats.Children.Add((New-StatCard 'Apps starting with Windows' ([string]$sa4) $ssub))
        }
        if ($R.Compare -and (Test-Path -LiteralPath ([string]$R.Compare))) {
            $script:DonePage = [string]$R.Compare
            try {
                $fix = Find-VisitReportPath (Split-Path -Parent ([string]$R.Compare))
                if ($fix -and (Test-Path -LiteralPath $fix)) { $script:DonePage = $fix }
            } catch { }
            try {
                $b = $null; $a = $null
                if ($null -ne $R.FreeBefore -or $null -ne $R.StartupBefore) {
                    $sys = $(if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' })
                    $b = [pscustomobject]@{ SystemDrive = $sys; Disks = @([pscustomobject]@{ Drive = $sys; FreeBytes = $R.FreeBefore }); StartupEnabledCount = $R.StartupBefore }
                    $a = [pscustomobject]@{ SystemDrive = $sys; Disks = @([pscustomobject]@{ Drive = $sys; FreeBytes = $R.FreeAfter }); StartupEnabledCount = $R.StartupAfter }
                    $script:LastFixOneLine = Get-FixItOneLine $b $a
                }
            } catch { }
            (N 'DoneOpenPage').Visibility = 'Visible'
            (N 'DoneCopyDesktop').Visibility = 'Visible'
            if ((N 'DoneCopyDesktop').IsChecked) { Start-CopyReportToDesktop $script:DonePage }
        }
        if ($R.Session) { $script:DoneFolderPath = [string]$R.Session }
    }
    (N 'DoneFolder').Text = ('Report saved to ' + $script:DoneFolderPath)
    Show-View 'ViewDone'
    try { Announce-FinishedCheck 'DoneTitle' $(if ($R -and [int]$R.Failed -gt 0) { 'Assertive' } else { 'Polite' }) } catch { }
}

# Picker sub-lines for the 1.4.1 optional items. Uses the last health check's
# numbers when there is one (no extra scan just to open the picker).
function Get-HibernatePickerSub {
    $t = 'Optional, off unless you tick it. Deletes hiberfil.sys with the built-in powercfg /h off. Also turns off Fast Startup and the Hibernate option. Skipped if hibernation is already off. Undo turns it back on.'
    $h = $null; if ($script:HealthSnap -and $null -ne $script:HealthSnap.PSObject.Properties['Hibernation']) { $h = $script:HealthSnap.Hibernation }
    if ($h) { if ($h.Enabled) { $t = 'hiberfil.sys is ' + (Format-Bytes $h.HiberfilBytes) + ' now. ' + $t } else { $t = 'Hibernation is already off on this PC, so this will do nothing. ' + $t } }
    return $t
}
function Get-TrimPickerSub {
    $t = 'Optional, off unless you tick it. Runs Windows'' own Optimize-Volume -ReTrim on SSDs only. Hard drives and drives of unknown type are skipped, and nothing is defragmented. Nothing to undo: TRIM only tells the SSD which space is already free.'
    $tr = $null; if ($script:HealthSnap -and $null -ne $script:HealthSnap.PSObject.Properties['Trim']) { $tr = $script:HealthSnap.Trim }
    if ($tr) { $ss = @($tr.Ssds | Where-Object { $_ }); if ($ss.Count -gt 0) { $t = $t + ' ' + (Format-DriveList 'SSD found' 'SSDs found' $ss) } else { $t = 'No SSDs were found on this PC, so this will do nothing. ' + $t } }
    return $t
}
# 2.0.0: Fast Startup and restore point options. Return @{ Sub; Done } - Done = nothing to do (shown locked).
function Get-FastStartupPickerInfo {
    $t = 'Optional, off unless you tick it. Sets HiberbootEnabled to 0, so Shut down is always a full shut down. Hibernation itself is not changed. Undo puts back the exact old value. "Turn off hibernation" also turns Fast Startup off, so only one of the two can be ticked.'
    $i = $null
    if ($script:HealthSnap -and $null -ne $script:HealthSnap.PSObject.Properties['FastStartupInfo']) { $i = $script:HealthSnap.FastStartupInfo }
    if (-not $i) { try { $i = Get-FastStartupInfo } catch { } }
    if ($i -and $i.State -eq 'OffNoHibernation') { return @{ Sub = 'Fast Startup is already off, because hibernation is off. Nothing to do.'; Done = $true } }
    if ($i -and $i.State -eq 'Off') { return @{ Sub = 'Fast Startup is already off. Nothing to do.'; Done = $true } }
    return @{ Sub = $t; Done = $false }
}
function Get-RestoreOnPickerInfo {
    $d = $(if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' })
    $t = ('Optional, off unless you tick it. Turns on System Protection for ' + $d + ' so Windows (and this toolkit) can make restore points, with about a ' + $global:TK.RestorePctCap + '% space limit. Runs before the restore point step. Undo turns it back off and puts back the old size.')
    $st = ''
    try { $st = Get-SystemProtectionState $d } catch { }
    if ($st -eq 'On') { return @{ Sub = ('Restore points are already on for ' + $d + '. Nothing to do.'); Done = $true } }
    if ($st -eq 'Policy') { return @{ Sub = 'Restore points are turned off by a policy on this PC, so the toolkit leaves them alone.'; Done = $true } }
    return @{ Sub = $t; Done = $false }
}
function Get-ChromeModelPickerSub {
    $t = 'Optional, off unless you tick it. Sets the official Chrome policy so the model is not downloaded again, then deletes the OptGuideOnDeviceModel folder. Chrome must be closed. Undo restores the policy; the deleted model can''t be put back, but Chrome downloads it again if the policy is removed.'
    $c = $null; if ($script:HealthSnap -and $null -ne $script:HealthSnap.PSObject.Properties['ChromeModel']) { $c = $script:HealthSnap.ChromeModel }
    if ($c) { if ($c.Present) { $t = 'The model uses ' + (Format-Bytes $c.Bytes) + ' now. ' + $t } else { $t = 'The model is not on this PC, so this will do nothing. ' + $t } }
    return $t
}

# Space report pop-up: LIST ONLY (no uninstall or delete buttons anywhere).
function New-SpaceList($Space) {
    $sv = New-Object System.Windows.Controls.ScrollViewer
    $sv.MaxHeight = 420; $sv.VerticalScrollBarVisibility = 'Auto'
    $sp = New-Object System.Windows.Controls.StackPanel
    $addHead = { param($t) $h = New-TextBlock $t 13 '#B3141E' 'Bold'; $h.Margin = '0,10,0,4'; [void]$sp.Children.Add($h) }
    $addRow = { param($size, $name, $sub, $prot)
        $g = New-Object System.Windows.Controls.DockPanel; $g.Margin = '0,2,0,2'
        $sz = New-TextBlock $size 12.5 '#1B1F2A' 'SemiBold'; $sz.Width = 86; $sz.TextWrapping = 'NoWrap'
        [System.Windows.Controls.DockPanel]::SetDock($sz, 'Left'); [void]$g.Children.Add($sz)
        if ($prot) {
            $pb = New-Object System.Windows.Controls.Border; $pb.Background = (New-Brush '#FFF0F0'); $pb.BorderBrush = (New-Brush '#F6C9CC'); $pb.BorderThickness = '1'; $pb.CornerRadius = '8'; $pb.Padding = '6,0'; $pb.Margin = '6,0,0,0'; $pb.VerticalAlignment = 'Top'
            $pt = New-TextBlock 'Protected' 10.5 '#B3141E' 'Bold'; $pt.TextWrapping = 'NoWrap'; $pt.ToolTip = $prot; $pb.Child = $pt
            [System.Windows.Controls.DockPanel]::SetDock($pb, 'Right'); [void]$g.Children.Add($pb)
        }
        $st = New-Object System.Windows.Controls.StackPanel
        [void]$st.Children.Add((New-TextBlock $name 12.5 '#30353F'))
        if ($sub) { [void]$st.Children.Add((New-TextBlock $sub 11 '#8A8F9C')) }
        [void]$g.Children.Add($st)
        [void]$sp.Children.Add($g)
    }
    & $addHead 'Main folders'
    foreach ($f in @($Space.Folders | Where-Object { $_ })) { & $addRow (Format-Bytes $f.Bytes) $f.Label $f.Path $f.Protected }
    $big = @($Space.Biggest | Where-Object { $_ })
    if ($big.Count -gt 0) {
        & $addHead 'Biggest folders inside them'
        foreach ($f in $big) { & $addRow (Format-Bytes $f.Bytes) (Split-Path -Leaf $f.Path) $f.Path $f.Protected }
    }
    $games = @($Space.Games | Where-Object { $_ })
    & $addHead ('Games installed (' + $games.Count + ', ' + (Format-Bytes $Space.GamesBytes) + ')')
    if ($games.Count -eq 0) { [void]$sp.Children.Add((New-TextBlock 'No game installs were found.' 12.5 '#8A8F9C')) }
    foreach ($g in $games) {
        $sub = $g.Launcher; if ($g.LastUsed) { $sub += ' ' + [char]0x00B7 + ' ' + $g.LastUsedKind + ' ' + $g.LastUsed }
        & $addRow (Format-Bytes $g.Bytes) $g.Name $sub 'game install'
    }
    $sv.Content = $sp
    return $sv
}

function Show-SpaceDialog {
    $S = $script:HealthSnap
    if (-not $S -or $null -eq $S.PSObject.Properties['Space'] -or -not $S.Space) { Show-Info 'Space report' 'Run Check this PC first.'; return }
    [void](Show-ToolDialog 'Where the space goes' ([string]$S.Space.Note) @(@{ Text = 'Close'; Value = 'ok'; Kind = 'red' }) (New-SpaceList $S.Space) 640)
}

# Extra health cards from the 1.4.1 space checks (information only).
function Get-SpaceCards($S) {
    $cards = @()
    if (-not $S) { return $cards }
    $sysDisk = @(@($S.Disks) | Where-Object { $_ -and $_.Drive -eq $env:SystemDrive }) | Select-Object -First 1
    $free = $null; $pct = $null; if ($sysDisk) { $free = $sysDisk.FreeBytes; $pct = $sysDisk.FreePct }
    if ($null -ne $S.PSObject.Properties['Space'] -and $S.Space) {
        $sp = $S.Space
        $top = @(@($sp.Biggest) + @($sp.Games | ForEach-Object { [pscustomobject]@{ Path = $_.Name; Bytes = $_.Bytes } }) | Where-Object { $_ } | Sort-Object { [double]$_.Bytes } -Descending | Select-Object -First 3)
        $names = @($top | ForEach-Object { (Split-Path -Leaf ([string]$_.Path)) + ' (' + (Format-Bytes $_.Bytes) + ')' })
        $t = ''
        if ($names.Count -gt 0) { $t = 'Biggest: ' + ($names -join ', ') + '.' }
        if (@($sp.Games).Count -gt 0) { $t += ' ' + (Format-Count @($sp.Games).Count 'game install') + ' ' + (Select-Plural @($sp.Games).Count 'uses' 'use') + ' ' + (Format-Bytes $sp.GamesBytes) + '.' }
        $est = ($sp.PSObject.Properties['Estimate'] -and [bool]$sp.Estimate)
        $lv = 'Good'
        if ($est) {
            $lv = 'Info'
            $lab = Get-FolderEstimateLabel $(if ($sp.PSObject.Properties['CapReason']) { [string]$sp.CapReason } else { '' })
            if ($t) { $t = $lab + ' ' + $t } else { $t = $lab }
        }
        if (-not $t) { $t = 'No folder sizes were listed.'; if ($est) { $lv = 'Unknown' } }
        $sbtns = @(@{ Text = 'Show the full list'; Action = 'space-list'; Kind = 'outline' }, @{ Text = 'Old app data'; Action = 'appdata'; Kind = 'outline' })
        if ($est) { $sbtns = @(@{ Text = 'Measure where space goes'; Action = 'space-measure'; Kind = 'outline' }) + $sbtns }
        $cards += @{ Title = 'Where the space goes'; Level = $lv; Text = $t; Sub = $(if ($est) { $lab + ' List only. Nothing here is ever deleted or uninstalled by the toolkit.' } else { 'List only. Nothing here is ever deleted or uninstalled by the toolkit. Old app data opens a separate list of folders left by removed apps.' }); Buttons = $sbtns }
    }
    if ($null -ne $S.PSObject.Properties['Hibernation'] -and $S.Hibernation) {
        $h = $S.Hibernation
        if ($h.Enabled -and [double]$h.HiberfilBytes -gt 0) {
            $cards += @{ Title = 'Hibernation file'; Level = (Get-OptionalSpaceLevel ([double]$h.HiberfilBytes) $free $pct); Text = ('hiberfil.sys uses ' + (Format-Bytes $h.HiberfilBytes) + '. Turning hibernation off frees it, but also turns off Fast Startup.'); Sub = 'Optional: "Turn off hibernation" in Clean & speed up (off unless you tick it). Can be undone.'; Buttons = @(@{ Text = 'Clean & speed up'; Action = 'go-clean'; Kind = 'outline' }) }
        } else {
            $cards += @{ Title = 'Hibernation file'; Level = 'Good'; Text = [string]$h.Note; Sub = ''; Buttons = @() }
        }
    }
    if ($null -ne $S.PSObject.Properties['ChromeModel'] -and $S.ChromeModel -and $S.ChromeModel.Present) {
        $c = $S.ChromeModel
        $cards += @{ Title = 'Chrome AI model'; Level = (Get-OptionalSpaceLevel ([double]$c.Bytes) $free $pct); Text = [string]$c.Note; Sub = 'Optional: "Remove Chrome''s on-device AI model" in Clean & speed up (off unless you tick it). The policy can be undone.'; Buttons = @(@{ Text = 'Clean & speed up'; Action = 'go-clean'; Kind = 'outline' }) }
    }
    if ($null -ne $S.PSObject.Properties['AdminNotes'] -and $S.AdminNotes) {
        $a = $S.AdminNotes
        if ($a.Skipped) { $cards += @{ Title = 'Admin-only space checks'; Level = 'Unknown'; Text = [string]$a.Message; Sub = ''; Buttons = @() } }
        elseif (@($a.Notes).Count -gt 0) { $cards += @{ Title = 'Admin-only space checks'; Level = 'Look'; Text = (@($a.Notes) -join ' '); Sub = 'Notes only. Nothing was deleted.'; Buttons = @() } }
        else { $cards += @{ Title = 'Admin-only space checks'; Level = 'Good'; Text = [string]$a.Message; Sub = ''; Buttons = @() } }
    }
    return $cards
}

# 2.2.0: picker text for "USB selective suspend" and "Sync the clock now", from the last health check.
function Get-V220PickerInfo {
    $S = $script:HealthSnap
    $u = $null; if ($S -and $null -ne $S.PSObject.Properties['UsbSuspend']) { $u = $S.UsbSuspend }
    $c = $null; if ($S -and $null -ne $S.PSObject.Properties['Clock']) { $c = $S.Clock }
    $r = [ordered]@{
        UsbSub = 'Optional, off unless you tick it. Turns off USB selective suspend for the active power plan while plugged in; on battery is left alone. Only worth it if a USB device (headset, mouse, audio interface) drops out or stutters after being idle. Can be undone.'
        UsbDone = $false
        TimeSub = 'Optional, off unless you tick it. Runs Windows'' own w32tm /resync so the clock matches the internet time server. Nothing to undo: it only sets the right time.'
        TimeDone = $false
        CompareSub = 'Optional, off unless you tick it. Asks time.windows.com for the time once with Windows'' own w32tm and says how far off the clock is. Read-only: nothing is changed, nothing to undo. Needs internet.'
    }
    if ($u -and $u.Status -eq 'OK' -and [int]$u.Ac -eq 0) { $r.UsbDone = $true; $r.UsbSub = 'Already off while plugged in for this power plan. Nothing to do.' }
    elseif ($u -and $u.Status -ne 'OK') { $r.UsbDone = $true; $r.UsbSub = 'Not available: ' + $u.Message + '.' }
    if ($c -and $c.Sync.State -eq 'Off') { $r.TimeDone = $true; $r.TimeSub = '"Set time automatically" is off, so there is nothing to sync with. Turn it on in Settings > Time & language > Date & time.' }
    elseif ($c -and $c.Sync.State -eq 'Domain') { $r.TimeDone = $true; $r.TimeSub = 'The time comes from your work or school network, so this is left alone.' }
    return [pscustomobject]$r
}

function Show-CleanPicker {
    $list = N 'CleanList'
    $list.Children.Clear()
    $script:CleanBoxes = @()
    $fsi = Get-FastStartupPickerInfo
    $rpi = Get-RestoreOnPickerInfo
    $v22 = Get-V220PickerInfo
    $wos = $null
    if ($script:HealthSnap -and $null -ne $script:HealthSnap.PSObject.Properties['WinSpace']) { $wos = $script:HealthSnap.WinSpace }
    $woDone = $false
    if ($wos) {
        if (-not $wos.WindowsOld -or -not $wos.WindowsOld.Present) { $woDone = $true }
        if ($wos.UpgradeInProgress) { $woDone = $true }
    }
    $opts = @(
        @{ Key = 'reports'; Title = 'Before/after report'; Sub = 'Measures the PC before and after (about 1 to 2 minutes each), and creates a page showing what changed.'; On = $false },
        @{ Key = 'temp'; Title = 'Temporary files'; Sub = 'Old throwaway files that Windows and apps leave behind (older than 24 hours). About 1 to 3 minutes.'; On = $false },
        @{ Key = 'browser'; Title = 'Browser cache'; Sub = 'Cache only. Logins, passwords, history, tabs and bookmarks are kept. Each browser must be closed first. About 1 to 2 minutes.'; On = $false },
        @{ Key = 'updates'; Title = 'Windows Update leftovers'; Sub = 'Download cache, Delivery Optimization and old replaced update files. Off unless you tick it, because it can take 5 to 20 minutes.'; On = $false },
        @{ Key = 'shaders'; Title = 'Graphics shader caches'; Sub = 'NVIDIA, AMD and DirectX caches. Only the files inside each cache folder are deleted. Games rebuild them, so the first launch may load a little slower. About 1 minute. AMD''s reset guide: https://www.amd.com/en/resources/support-articles/faqs/DH3-012.html'; On = $false },
        @{ Key = 'crash'; Title = 'Crash dumps, error reports and thumbnails'; Sub = 'Old diagnostic files and picture previews. About 1 minute.'; On = $false },
        @{ Key = 'recycle'; Title = 'Recycle Bin'; Sub = 'Shows the size and asks before emptying. This can''t be undone.'; On = $false },
        @{ Key = 'startup'; Title = 'Startup apps'; Sub = 'Choose which apps or logon/boot tasks stop starting with Windows. Protected items can''t be turned off.'; On = $false },
        @{ Key = 'bloat'; Title = 'Preinstalled extra apps'; Sub = 'Only a short conservative list is offered (for example Candy Crush). Nothing is removed unless you pick it.'; On = $false },
        @{ Key = 'browserbg'; Title = 'Stop Chrome and Edge starting in the background (optional)'; Sub = 'Optional tweak, off unless you tick it. Turns off background running and auto-start. The browsers stay installed, and Edge WebView2 is not touched. Can be undone.'; On = $false },
        @{ Key = 'nicpower'; Title = 'Keep network adapters from sleeping (optional)'; Sub = 'Optional tweak, off unless you tick it. Turns off power-saving on physical Ethernet and Wi-Fi adapters only. Can be undone.'; On = $false },
        @{ Key = 'usbsuspend'; Title = 'Turn off USB selective suspend while plugged in (optional)'; Sub = $v22.UsbSub; On = $false; Done = $v22.UsbDone },
        @{ Key = 'restoreon'; Title = 'Turn on restore points (optional)'; Sub = $rpi.Sub; On = $false; Admin = $true; Done = $rpi.Done },
        @{ Key = 'hibernate'; Title = 'Turn off hibernation (optional)'; Sub = (Get-HibernatePickerSub); On = $false },
        @{ Key = 'faststartup'; Title = 'Turn off Fast Startup (optional)'; Sub = $fsi.Sub; On = $false; Admin = $true; Done = $fsi.Done },
        @{ Key = 'chromeai'; Title = 'Remove Chrome''s on-device AI model (optional)'; Sub = (Get-ChromeModelPickerSub); On = $false },
        @{ Key = 'windowsold'; Title = 'Delete previous Windows installation (optional)'; Sub = $(if (Get-Command Get-WindowsOldPickerSub -ErrorAction SilentlyContinue) { Get-WindowsOldPickerSub $wos } else { 'Optional, off unless you tick it. Deletes the previous Windows installation (Windows.old) with Windows'' own Disk Cleanup. You will be asked twice, the exact size is shown first, and it cannot be undone.' }); On = $false; Admin = $true; Done = $woDone },
        @{ Key = 'timecompare'; Title = 'Compare clock with internet time (optional)'; Sub = $v22.CompareSub; On = $false },
        @{ Key = 'timesync'; Title = 'Sync the clock now (optional)'; Sub = $v22.TimeSub; On = $false; Admin = $true; Done = $v22.TimeDone },
        @{ Key = 'trim'; Title = 'Optimize SSDs now (TRIM) (optional)'; Sub = (Get-TrimPickerSub); On = $false },
        @{ Key = 'hddopt'; Title = 'Optimize hard drives now (optional)'; Sub = $(if (Get-Command Get-HddOptimizePickerSub -ErrorAction SilentlyContinue) { Get-HddOptimizePickerSub } else { 'Optional, off unless you tick it. Runs Windows'' own Optimize-Volume -Defrag on hard drives only (MediaType HDD, fixed drives). SSDs, unknown media types, and removable drives are skipped, and the reason is shown. This can take a long time. Needs admin. Nothing to undo.' }); On = $false; Admin = $true },
        @{ Key = 'memdiag'; Title = 'Schedule Windows Memory Diagnostic (optional)'; Sub = $(if (Get-Command Get-MemDiagPickerSub -ErrorAction SilentlyContinue) { Get-MemDiagPickerSub } else { 'Optional, off unless you tick it. Schedules Windows Memory Diagnostic for your next restart. Runs on your next restart. You restart yourself. This toolkit never restarts the PC. The test can take a while, and you cannot use the PC while it runs. Needs admin.' }); On = $false; Admin = $true },
        @{ Key = 'smb1'; Title = 'Turn off SMBv1 (optional)'; Sub = $(if (Get-Command Get-Smbv1PickerSub -ErrorAction SilentlyContinue) { Get-Smbv1PickerSub $(if ($script:HealthSnap) { $script:HealthSnap.Smbv1 } else { $null }) } else { 'Optional, off unless you tick it. Turns SMBv1 off with Microsoft''s documented commands, and does not change SMBv2, SMBv3, or SMB signing. A very old NAS, printer, or scanner that still needs SMBv1 may stop connecting. You will be asked twice. Can be undone. A restart may be needed; this toolkit will not restart the PC. Needs admin.' }); On = $false; Admin = $true },
        @{ Key = 'mouseaccel'; Title = 'Turn off mouse acceleration (optional)'; Sub = 'Optional, off unless you tick it. Turns off "Enhance pointer precision" so the same hand movement always moves the pointer the same distance. Per user, no admin needed. Can be undone.'; On = $false },
        @{ Key = 'volscan'; Title = 'Scan drives for file system errors (optional)'; Sub = 'Optional, off unless you tick it. Runs Windows'' own Repair-Volume -Scan on fixed NTFS drives. Scan only: nothing is fixed, nothing to undo, no restart. A few minutes per drive.'; On = $false; Admin = $true },
        @{ Key = 'repair'; Title = 'Repair Windows system files (optional)'; Sub = 'Optional, off unless you tick it. Runs Windows'' own DISM /RestoreHealth, then sfc /scannow. Takes 10 to 30 minutes or more and can''t be stopped part-way. The full output is saved in the Reports folder.'; On = $false; Admin = $true }
    )
    foreach ($o in $opts) {
        $b = New-Object System.Windows.Controls.Border
        $b.Background = (New-Brush '#FFFFFF'); $b.BorderBrush = (New-Brush '#E3E6EC'); $b.BorderThickness = '1'; $b.CornerRadius = '9'; $b.Padding = '14,10'; $b.Margin = '0,0,0,8'
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.IsChecked = $o.On
        $cb.Tag = $o.Key
        $sp = New-Object System.Windows.Controls.StackPanel
        $needsAdmin = ($o.Admin -and -not $script:IsAdmin)
        if ($o.Done) {
            # 2.0.0: nothing to do (already off / already on): shown, never ticked.
            $cb.IsChecked = $false; $cb.IsEnabled = $false
            [void]$sp.Children.Add((New-TextBlock $o.Title 13.5 '#8A8F9C' 'SemiBold'))
            $osub = New-TextBlock $o.Sub 12 '#8A8F9C'
        } elseif ($needsAdmin) {
            # Not elevated: no tick, same Needs admin badge and wording as the uninstaller.
            $cb.IsChecked = $false; $cb.IsEnabled = $false
            $hd = New-Object System.Windows.Controls.DockPanel
            $na = New-Badge $global:TK.NeedsAdminBadge '#EEF0F3' '#D3D7DF' '#5B6170'
            $na.Margin = '8,0,0,0'
            [System.Windows.Controls.DockPanel]::SetDock($na, 'Right')
            [void]$hd.Children.Add($na)
            [void]$hd.Children.Add((New-TextBlock $o.Title 13.5 '#1B1F2A' 'SemiBold'))
            [void]$sp.Children.Add($hd)
            $osub = New-TextBlock ($o.Sub + ' ' + $(if ($o.Key -eq 'repair') { Get-RepairNeedsAdminText } else { 'This needs administrator rights. ' + $global:TK.NeedsAdminHow })) 12 '#8A8F9C'
        } else {
            [void]$sp.Children.Add((New-TextBlock $o.Title 13.5 '#1B1F2A' 'SemiBold'))
            $osub = New-TextBlock $o.Sub 12 '#8A8F9C'
        }
        [void]$sp.Children.Add($osub)
        $cb.Content = $sp
        $b.Child = $cb
        [void]$list.Children.Add($b)
        $script:CleanBoxes += $cb
    }
    # 2.0.0: "Turn off hibernation" and "Turn off Fast Startup" never both ticked (they would fight).
    $hb = @($script:CleanBoxes | Where-Object { [string]$_.Tag -eq 'hibernate' })[0]
    $fb = @($script:CleanBoxes | Where-Object { [string]$_.Tag -eq 'faststartup' })[0]
    if ($hb -and $fb) {
        $script:FsPair = @{ H = $hb; F = $fb }
        $hb.Add_Checked({ $script:FsPair.F.IsChecked = $false })
        $fb.Add_Checked({ $script:FsPair.H.IsChecked = $false })
    }
    Show-View 'ViewClean'
}

# ---------------------------------------------------------------------
#  Uninstall apps (1.5.0)
# ---------------------------------------------------------------------
$script:AppList = $null
$script:UninstallPicked = @{}
$script:UninstallBoxes = @()
$script:LeftoverBoxes = @()
$script:LeftoverDlgButtons = @(@{ Text = 'Keep everything'; Value = 'skip'; Kind = 'outline' }, @{ Text = 'Delete selected'; Value = 'go'; Kind = 'red' })

function New-Badge([string]$Text, [string]$Bg, [string]$Border, [string]$Fg) {
    $b = New-Object System.Windows.Controls.Border
    $b.Background = (New-Brush $Bg); $b.BorderBrush = (New-Brush $Border); $b.BorderThickness = '1'; $b.CornerRadius = '8'; $b.Padding = '7,1'; $b.Margin = '0,4,0,0'; $b.HorizontalAlignment = 'Right'
    $t = New-TextBlock $Text 10.5 $Fg 'Bold'
    $t.TextWrapping = 'NoWrap'
    $b.Child = $t
    return $b
}

function Get-AppSubLine($A) {
    $parts = @()
    if ($A.Publisher) { $parts += [string]$A.Publisher }
    if ($A.Version) { $parts += ('version ' + $A.Version) }
    if ([string]$A.Source -eq 'Orphaned folder') { $parts += 'Orphaned folder (deleted directly)'; if ($A.LastChanged) { $parts += ('last changed ' + $A.LastChanged) } }
    elseif ([string]$A.Kind -like 'Store*') { $parts += 'Store app' } elseif ([string]$A.Source -eq 'Riot') { $parts += 'Riot game (removed through the Riot Client)' } else { $parts += 'Desktop app' }
    if ($A.Scope) { $parts += [string]$A.Scope }
    if ($A.Installed) { $parts += ('installed ' + $A.Installed) }
    return ($parts -join (' ' + [char]0x00B7 + ' '))
}

function New-AppRow($A, [bool]$IsAdmin) {
    $b = New-Object System.Windows.Controls.Border
    $b.Background = (New-Brush '#FFFFFF'); $b.BorderBrush = (New-Brush '#E3E6EC'); $b.BorderThickness = '1'; $b.CornerRadius = '9'; $b.Padding = '14,9'; $b.Margin = '0,0,0,6'
    $dp = New-Object System.Windows.Controls.DockPanel
    $right = New-Object System.Windows.Controls.StackPanel
    $right.MinWidth = 96; $right.Margin = '12,0,0,0'
    $sz = 'size unknown'
    if ([double]$A.Bytes -gt 0) { $sz = Format-Bytes $A.Bytes }
    $st = New-TextBlock $sz 13 '#1B1F2A' 'SemiBold'
    $st.TextAlignment = 'Right'; $st.TextWrapping = 'NoWrap'
    [void]$right.Children.Add($st)
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Tag = [string]$A.Id
    $cb.IsChecked = $false
    $cb.VerticalContentAlignment = 'Top'
    $inner = New-Object System.Windows.Controls.StackPanel
    [void]$inner.Children.Add((New-TextBlock ([string]$A.Name) 13.5 '#1B1F2A' 'SemiBold'))
    [void]$inner.Children.Add((New-TextBlock (Get-AppSubLine $A) 11.5 '#8A8F9C'))
    if ($A.Protected) {
        $cb.IsEnabled = $false
        [void]$right.Children.Add((New-Badge 'Protected' '#E0242F' '#C01B26' '#FFFFFF'))
        [void]$inner.Children.Add((New-TextBlock ('Protected: ' + [string]$A.ProtectedReason) 11.5 '#B3141E'))
    }
    elseif ($A.NeedsAdmin -and -not $IsAdmin) {
        $cb.IsEnabled = $false
        # The grey Needs admin badge (old app data uses the same one).
        [void]$right.Children.Add((New-Badge $global:TK.NeedsAdminBadge '#EEF0F3' '#D3D7DF' '#5B6170'))
        [void]$inner.Children.Add((New-TextBlock ('Installed for all users, so removing it needs administrator rights. ' + $global:TK.NeedsAdminHow) 11.5 '#8A5A00'))
    }
    if (-not $A.Protected -and $A.Caution) { [void]$inner.Children.Add((New-TextBlock ('Note: ' + [string]$A.Caution) 11.5 '#8A5A00')) }
    # Restore the tick on every redraw (search, filter). Kept separate from the note line so caution apps and orphaned folders keep their tick too.
    if (-not $A.Protected -and $script:UninstallPicked.ContainsKey([string]$A.Id)) { $cb.IsChecked = $true }
    $cb.Content = $inner
    $cb.Add_Checked({ $script:UninstallPicked[[string]$this.Tag] = $true; Update-UninstallSummary })
    $cb.Add_Unchecked({ [void]$script:UninstallPicked.Remove([string]$this.Tag); Update-UninstallSummary })
    [System.Windows.Controls.DockPanel]::SetDock($right, 'Right')
    [void]$dp.Children.Add($right)
    [void]$dp.Children.Add($cb)
    $b.Child = $dp
    $script:UninstallBoxes += $cb
    return $b
}

function Get-UninstallFilterKey {
    $f = 'all'
    try { $it = (N 'UninstallFilter').SelectedItem; if ($it -and $it.Tag) { $f = [string]$it.Tag } } catch { }
    return $f
}

# Ticked apps that are still allowed (never protected ones).
function Get-PickedApps {
    return @(@($script:AppList) | Where-Object { $_ -and $script:UninstallPicked.ContainsKey([string]$_.Id) -and -not $_.Protected })
}

function Update-UninstallSummary {
    $all = @($script:AppList | Where-Object { $_ })
    $picked = @(Get-PickedApps)
    $tot = [double](($all | Measure-Object -Property Bytes -Sum).Sum)
    $pb = [double](($picked | Measure-Object -Property Bytes -Sum).Sum)
    $prot = @($all | Where-Object { $_.Protected }).Count
    $dot = ' ' + [char]0x00B7 + ' '
    $t = (Format-Count $all.Count 'app') + ', ' + (Format-Bytes $tot) + ' in total' + $dot + $prot + ' protected' + $dot
    if ($picked.Count -eq 0) { $t += 'nothing ticked' } else { $t += ([string]$picked.Count + ' ticked (' + (Format-Bytes $pb) + ')') }
    (N 'UninstallSummary').Text = $t
    $go = N 'UninstallGo'
    $go.IsEnabled = ($picked.Count -gt 0)
    if ($picked.Count -gt 0) { $go.Content = ('Uninstall ' + $picked.Count + ' selected') } else { $go.Content = 'Uninstall selected' }
}

function Update-UninstallList {
    $list = N 'UninstallList'
    $list.Children.Clear()
    $script:UninstallBoxes = @()
    (N 'UninstallLoading').Visibility = 'Collapsed'
    $q = [string](N 'UninstallSearch').Text
    if ($q) { (N 'UninstallSearchHint').Visibility = 'Collapsed' } else { (N 'UninstallSearchHint').Visibility = 'Visible' }
    $shown = @(Select-AppList @($script:AppList) $q (Get-UninstallFilterKey))
    $admin = [bool]$script:IsAdmin
    foreach ($a in $shown) { [void]$list.Children.Add((New-AppRow $a $admin)) }
    if ($shown.Count -eq 0) { [void]$list.Children.Add((New-TextBlock 'No apps match.' 13 '#8A8F9C')) }
    Update-UninstallSummary
}

function Show-UninstallView {
    Show-View 'ViewUninstall'
    if ($null -eq $script:AppList) {
        if ($script:Job) { return }
        $script:UninstallPicked = @{}
        (N 'UninstallList').Children.Clear()
        (N 'UninstallLoading').Visibility = 'Visible'
        (N 'UninstallSummary').Text = ''
        (N 'UninstallGo').IsEnabled = $false
        Start-Worker 'applist' $null 'applist'
        return
    }
    Update-UninstallList
}

function New-UninstallConfirmList($Apps) {
    $sv = New-Object System.Windows.Controls.ScrollViewer
    $sv.MaxHeight = 220; $sv.VerticalScrollBarVisibility = 'Auto'
    $sp = New-Object System.Windows.Controls.StackPanel
    foreach ($a in @($Apps)) {
        $g = New-Object System.Windows.Controls.DockPanel
        $g.Margin = '0,3,0,3'
        $sz = ''
        if ([double]$a.Bytes -gt 0) { $sz = Format-Bytes $a.Bytes }
        $t = New-TextBlock $sz 12.5 '#1B1F2A' 'SemiBold'
        $t.TextWrapping = 'NoWrap'; $t.Margin = '12,0,0,0'
        [System.Windows.Controls.DockPanel]::SetDock($t, 'Right')
        [void]$g.Children.Add($t)
        $n = New-Object System.Windows.Controls.StackPanel
        [void]$n.Children.Add((New-TextBlock ([string]$a.Name) 12.5 '#30353F' 'SemiBold'))
        [void]$n.Children.Add((New-TextBlock (Get-AppSubLine $a) 11 '#8A8F9C'))
        if ($a.Caution) { [void]$n.Children.Add((New-TextBlock ('Note: ' + [string]$a.Caution) 11 '#8A5A00')) }
        [void]$g.Children.Add($n)
        [void]$sp.Children.Add($g)
    }
    $sv.Content = $sp
    $warn = New-Object System.Windows.Controls.Border
    $warn.Background = (New-Brush '#FFF1F2'); $warn.BorderBrush = (New-Brush '#F8C9CD'); $warn.BorderThickness = '1'; $warn.CornerRadius = '8'; $warn.Padding = '12,8'; $warn.Margin = '0,10,0,0'
    $warnText = Get-UninstallConfirmWarning @($Apps).Count (@($Apps | Where-Object { [string]$_.Source -eq 'Orphaned folder' }).Count)
    $warn.Child = (New-TextBlock $warnText 12.5 '#B3121D' 'SemiBold')
    $outer = New-Object System.Windows.Controls.StackPanel
    [void]$outer.Children.Add($sv)
    [void]$outer.Children.Add($warn)
    return $outer
}

function Show-UninstallConfirm($Apps, [switch]$NoShow) {
    $n = @($Apps).Count
    $o = @($Apps | Where-Object { [string]$_.Source -eq 'Orphaned folder' }).Count
    $btns = @(@{ Text = 'Cancel'; Value = 'no'; Kind = 'outline' }, @{ Text = (Get-UninstallButtonText $n $o); Value = 'go'; Kind = 'red' })
    return (Show-ToolDialog (Get-UninstallConfirmTitle $n $o) (Get-UninstallConfirmText $n $o ([bool]$script:IsAdmin)) $btns (New-UninstallConfirmList $Apps) 600 -NoShow:$NoShow)
}

# Leftover chooser: only strong matches start ticked.
function New-LeftoverChooser($Items) {
    $sv = New-Object System.Windows.Controls.ScrollViewer
    $sv.MaxHeight = 380; $sv.VerticalScrollBarVisibility = 'Auto'
    $sp = New-Object System.Windows.Controls.StackPanel
    $sv.Content = $sp
    $script:LeftoverBoxes = @()
    $dot = ' ' + [char]0x00B7 + ' '
    foreach ($it in @($Items)) {
        $row = New-Object System.Windows.Controls.Border
        $row.BorderBrush = (New-Brush '#EEF0F3'); $row.BorderThickness = '0,0,0,1'; $row.Padding = '2,7'
        $dp = New-Object System.Windows.Controls.DockPanel
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Tag = [string]$it.Number
        $cb.IsChecked = [bool]$it.Strong
        $sz = 'registry key'
        if ([string]$it.Kind -eq 'Folder') { $sz = Format-Bytes $it.Bytes }
        $st = New-TextBlock $sz 12.5 '#1B1F2A' 'SemiBold'
        $st.TextWrapping = 'NoWrap'; $st.Margin = '12,0,0,0'
        [System.Windows.Controls.DockPanel]::SetDock($st, 'Right')
        [void]$dp.Children.Add($st)
        $inner = New-Object System.Windows.Controls.StackPanel
        [void]$inner.Children.Add((New-TextBlock ([string]$it.Path) 12.5 '#1B1F2A' 'SemiBold'))
        $how = 'deleted for good'
        if ([string]$it.Kind -eq 'Registry') { $how = 'saved to a .reg file first' }
        $color = '#8A8F9C'; $why = [string]$it.Reason
        if (-not $it.Strong) { $color = '#8A5A00'; $why += ' - check it before ticking' }
        [void]$inner.Children.Add((New-TextBlock ([string]$it.AppName + $dot + $why + $dot + $how) 11.5 $color))
        $cb.Content = $inner
        [void]$dp.Children.Add($cb)
        $row.Child = $dp
        [void]$sp.Children.Add($row)
        $script:LeftoverBoxes += $cb
    }
    return $sv
}

function Start-Uninstall($Apps) {
    if (Test-Busy) { return }
    if ((Get-Command Confirm-ChangesAllowed -ErrorAction SilentlyContinue) -and -not (Confirm-ChangesAllowed 'uninstall apps')) { return }
    $Apps = @($Apps | Where-Object { $_ -and -not $_.Protected })
    if ($Apps.Count -eq 0) { return }
    try { Capture-FixBeforeSnap } catch { }
    Open-GuiSession
    $script:StepDefs = @()
    foreach ($a in $Apps) {
        $sub = [string]$a.Publisher
        if ([double]$a.Bytes -gt 0) { if ($sub) { $sub += ' ' + [char]0x00B7 + ' ' }; $sub += (Format-Bytes $a.Bytes) }
        $script:StepDefs += [pscustomobject]@{ Key = [string]$a.Id; Title = [string]$a.Name; Sub = $sub; Slow = $false; Estimate = '' }
    }
    $panel = N 'StepsPanel'
    $panel.Children.Clear()
    $script:StepRows = @()
    foreach ($d in $script:StepDefs) { $r = New-StepRow $d; Set-StepRowState $r 'pending' ''; $script:StepRows += $r; [void]$panel.Children.Add($r.Root) }
    (N 'ProgEyebrow').Text = 'UNINSTALL APPS'
    (N 'ProgLead').Text = 'Each app''s own uninstaller runs, one at a time. If an uninstaller opens a window, follow it. Use Skip this app if one gets stuck. Keep this window open.'
    (N 'LogBox').Clear()
    $script:LogShown = $sync.Log.Count
    (N 'ProgBar').Value = 0
    (N 'ProgStatus').Text = 'Starting...'
    Show-View 'ViewProgress'
    try { (N 'ProgStop').IsEnabled = $true; (N 'ProgStop').Visibility = 'Visible'; (N 'ProgStop').Content = 'Stop after this app'; (N 'ProgSkip').IsEnabled = $true; (N 'ProgSkip').Visibility = 'Visible' } catch { }
    $sync.SkipCurrent = $false
    Start-Worker 'uninstall' @($Apps | ForEach-Object { [string]$_.Id }) 'uninstall'
    Update-ProgressView
}


function Complete-Uninstall($R) {
    try { (N 'ProgSkip').Visibility = 'Collapsed' } catch { }
    $sheet = $null
    try {
        $acts = @()
        try {
            if ($R -and $R.Removed) {
                foreach ($n in @($R.Removed)) { $acts += [pscustomobject]@{ What = ('Uninstalled ' + [string]$n); HowToUndo = 'An uninstall cannot be undone. Reinstall the app to get it back.' } }
            }
        } catch { }
        $sheet = Save-CurrentFixItSheet 'uninstall' @('Apps you chose to uninstall') $acts
        $script:LastFixItPath = $sheet
    } catch { }
    $btns = @(@{ Text = 'OK'; Value = 'ok'; Kind = 'red' })
    if ($sheet -and (Test-Path -LiteralPath $sheet)) {
        $btns = @(@{ Text = 'View visit report'; Value = 'open'; Kind = 'outline' }, @{ Text = 'OK'; Value = 'ok'; Kind = 'red' })
    } elseif ($R -and $R.Report) {
        $btns = @(@{ Text = 'Open report'; Value = 'open'; Kind = 'outline' }, @{ Text = 'OK'; Value = 'ok'; Kind = 'red' })
    }
    $v = Show-ToolDialog 'Uninstall finished' (Get-UninstallDoneText $R) $btns $null 600
    if ($v -eq 'open') {
        $open = $sheet
        if (-not $open -and $R -and $R.Report) { $open = [string]$R.Report }
        if ($open) { try { Start-Process $open } catch { } }
    }
    $script:AppList = $null
    $script:UninstallPicked = @{}
    Show-UninstallView
}

# ---------------------------------------------------------------------
#  Health check
# ---------------------------------------------------------------------
function Start-HealthCheck {
    if (Test-Busy) { return }
    Open-GuiSession
    (N 'HealthCards').Children.Clear()
    (N 'HealthNotes').Text = ''
    try { $fb = N 'HealthFilterBox'; if ($fb) { $fb.Visibility = 'Collapsed'; $fb.Text = '' } } catch { }
    $script:HealthFilterText = ''
    (N 'HealthLoading').Visibility = 'Visible'
    (N 'HealthLoadingText').Text = (Format-HealthScanProgress 1 12 'Checking system info')
    (N 'HealthTitle').Text = 'Checking this PC...'
    (N 'HealthChip').Text = 'Checking...'
    (N 'HealthLoadingSub').Text = ''
    $script:LogShown = $sync.Log.Count
    if (Test-IsUiTabSimple) {
        Show-SimpleLoadingState
        Show-View 'ViewSimple'
    } else {
        Show-View 'ViewHealth'
    }
    Start-Worker 'health' $null 'health'
}

# 2.2.0 batch 2: plain (default) or detailed. Detailed only adds raw values; it is not saved and changes nothing.
$script:HealthDetailed = $false
function Set-HealthDetailed([bool]$On) {
    $script:HealthDetailed = $On
    try { if ([bool](N 'HealthDetailed').IsChecked -ne $On) { (N 'HealthDetailed').IsChecked = $On } } catch { }
    if ($script:HealthSnap) { Show-HealthResult $script:HealthSnap }
}

# All text shown inside an element (cards, panels). Used by the self-test.
function Get-UiTexts($El) {
    $out = @()
    if ($null -eq $El) { return $out }
    if ($El -is [System.Windows.Controls.TextBlock]) { $out += [string]$El.Text }
    foreach ($pn in 'Children', 'Child', 'Content') {
        $pr = $El.PSObject.Properties[$pn]; if (-not $pr) { continue }
        $v = $pr.Value
        if ($null -eq $v -or $v -is [string]) { continue }
        if ($pn -eq 'Children') { foreach ($c in @($v)) { $out += @(Get-UiTexts $c) } } else { $out += @(Get-UiTexts $v) }
    }
    return $out
}

function New-HealthCardModel([string]$Title, [string]$Level, [string]$Text, [string]$Sub, $Buttons, [bool]$NeedsAdmin = $false, [string]$BadgeText = '', [string]$SimpleText = '', [string]$ShareText = '') {
    return [pscustomobject]@{
        Title      = $Title
        Level      = $Level
        Text       = [string]$Text
        Sub        = [string]$Sub
        Buttons    = @($Buttons)
        NeedsAdmin = $NeedsAdmin
        BadgeText  = [string]$BadgeText
        SimpleText = [string]$SimpleText
        ShareText  = [string]$ShareText
    }
}

function Add-HealthCardModel($List, $Card) {
    if (-not $Card) { return }
    $title = ''; $level = ''; $text = ''; $sub = ''; $btns = @(); $need = $false; $badge = ''; $simple = ''; $share = ''
    if ($Card -is [hashtable]) {
        if ($Card.ContainsKey('Title')) { $title = [string]$Card.Title }
        if ($Card.ContainsKey('Level')) { $level = [string]$Card.Level }
        if ($Card.ContainsKey('Text')) { $text = [string]$Card.Text }
        if ($Card.ContainsKey('Sub')) { $sub = [string]$Card.Sub }
        if ($Card.ContainsKey('Buttons')) { $btns = @($Card.Buttons) }
        if ($Card.ContainsKey('NeedsAdmin')) { $need = [bool]$Card.NeedsAdmin }
        if ($Card.ContainsKey('BadgeText')) { $badge = [string]$Card.BadgeText }
        if ($Card.ContainsKey('SimpleText')) { $simple = [string]$Card.SimpleText }
        if ($Card.ContainsKey('ShareText')) { $share = [string]$Card.ShareText }
    } else {
        if ($Card.PSObject.Properties['Title']) { $title = [string]$Card.Title }
        if ($Card.PSObject.Properties['Level']) { $level = [string]$Card.Level }
        if ($Card.PSObject.Properties['Text']) { $text = [string]$Card.Text }
        if ($Card.PSObject.Properties['Sub']) { $sub = [string]$Card.Sub }
        if ($Card.PSObject.Properties['Buttons']) { $btns = @($Card.Buttons) }
        if ($Card.PSObject.Properties['NeedsAdmin']) { $need = [bool]$Card.NeedsAdmin }
        if ($Card.PSObject.Properties['BadgeText']) { $badge = [string]$Card.BadgeText }
        if ($Card.PSObject.Properties['SimpleText']) { $simple = [string]$Card.SimpleText }
        if ($Card.PSObject.Properties['ShareText']) { $share = [string]$Card.ShareText }
    }
    [void]$List.Add((New-HealthCardModel $title $level $text $sub $btns $need $badge $simple $share))
}

# One shared card list so Simple counts match the Advanced health check.
function Get-HealthCheckCards($S) {
    $cards = New-Object System.Collections.ArrayList
    $issues = 0
    if (-not $S) { return [pscustomobject]@{ Cards = @(); Issues = 0 } }
    foreach ($h in @($S.Health)) {
        if (-not $h -or $h.Level -eq 'NA') { continue }
        if ($h.Area -eq 'Recent crashes' -and $null -ne $S.PSObject.Properties['Crashes']) { continue }
        if ($h.Area -eq 'Drive health' -and $null -ne $S.PSObject.Properties['DriveHealth']) { continue }
        if ($h.Area -eq 'Virus protection' -and $null -ne $S.PSObject.Properties['Antivirus'] -and $S.Antivirus) { continue }
        $btns = @()
        $bad = ($h.Level -eq 'Look' -or $h.Level -eq 'Attention')
        if ($bad) { $issues++ }
        switch ($h.Area) {
            'Disk space'       { if ($bad) { $btns += @{ Text = 'Free up space'; Action = 'go-clean'; Kind = 'red' } } }
            'Startup load'     { if ($bad) { $btns += @{ Text = 'Review apps'; Action = 'review-startup'; Kind = 'red' } } }
            'Graphics driver'  {
                $g = @(@($S.Gpus) | Where-Object { $_ -and $_.Name -notmatch 'Remote|Virtual|Parsec|Mirror|Microsoft Basic' }) | Select-Object -First 1
                if ($g) {
                    $u = Get-GpuVendorUrl $g.Name
                    $k = 'outline'; if ($bad) { $k = 'red' }
                    $vn = ''; if ($g.Name -match 'NVIDIA|GeForce|Quadro|RTX|GTX') { $vn = 'NVIDIA ' } elseif ($g.Name -match 'AMD|Radeon') { $vn = 'AMD ' } elseif ($g.Name -match 'Intel') { $vn = 'Intel ' }
                    if ($u -match '^https://') { $btns += @{ Text = ('Open ' + $vn + 'download page'); Action = ('open:' + $u); Kind = $k } }
                }
            }
            'Virus protection'  { if ($bad) { $btns += @{ Text = 'Open Windows Security'; Action = 'open:windowsdefender:'; Kind = 'red' } } }
            'Recent crashes'    { if ($bad) { $btns += @{ Text = 'Open Event Viewer'; Action = 'open:eventvwr.msc'; Kind = 'outline' } } }
            'Devices'           { if ($bad) { $btns += @{ Text = 'Open Device Manager'; Action = 'open:devmgmt.msc'; Kind = 'outline' } } }
        }
        $title = $h.Area
        if ($title -eq 'Disk space') { $title = 'Storage' } elseif ($title -eq 'Startup load') { $title = 'Startup apps' }
        $badge = ''
        try { $badge = Get-RowLabel $h } catch { }
        [void]$cards.Add((New-HealthCardModel $title $h.Level ([string]$h.Detail) '' $btns $false $badge))
    }
    $pending = ($S.Updates -and $S.Updates.RestartPending)
    $hasRu = ($null -ne $S.PSObject.Properties['RestartUpdates'] -and $S.RestartUpdates)
    if ($hasRu) { $pending = $false }
    $ul = 'Good'; $ut = 'No restart is waiting to finish updates. Use the button below to ask Windows about pending updates (needs internet, up to 2 minutes). This toolkit never installs updates.'
    $updRan = $false
    if ($S.Updates -and [string]$S.Updates.Status -and [string]$S.Updates.Status -ne 'Not checked') { $updRan = $true }
    if ($updRan -and (Get-Command Get-UpdateCheckResultText -ErrorAction SilentlyContinue)) {
        $ru = $null
        if ($hasRu) { $ru = $S.RestartUpdates }
        $ur = Get-UpdateCheckResultText $S.Updates $ru
        $ut = [string]$ur.Text
        $ul = [string]$ur.Level
        if ($ul -eq 'Look' -or $ul -eq 'Attention') { $issues++ }
    } else {
        if ($S.Updates -and $S.Updates.Status -eq 'Checked' -and $null -ne $S.Updates.Count) {
            if ([int]$S.Updates.Count -gt 0) { $issues++; $ul = 'Look'; $ut = ((Format-Count ([int]$S.Updates.Count) 'pending Windows update') + ' ' + (Select-Plural ([int]$S.Updates.Count) 'was' 'were') + ' found. Open Windows Update to install them; this toolkit never installs updates.') }
            else { $ut = 'Windows Update reported no pending updates.' }
        }
        if ($pending) { $issues++; $ul = 'Look'; $ut = 'A restart is waiting to finish installing Windows updates.' }
        if ($hasRu -and $ul -eq 'Good' -and -not ($S.Updates -and $S.Updates.Status -eq 'Checked')) { $ut = 'Use the button below to ask Windows about pending updates (needs internet, up to 2 minutes). This toolkit never installs updates. Restarts and failed updates are in their own card.' }
    }
    $uBtns = @(@{ Text = 'Open Windows Update'; Action = 'open:ms-settings:windowsupdate'; Kind = 'outline' }, @{ Text = 'Check for pending updates'; Action = 'check-updates'; Kind = 'outline' })
    [void]$cards.Add((New-HealthCardModel 'Windows updates' $ul $ut '' $uBtns))
    foreach ($sc in @(Get-SpaceCards $S)) { Add-HealthCardModel $cards $sc }
    foreach ($sc in @(Get-V160HealthCards $S)) { if ($sc.Level -eq 'Look' -or $sc.Level -eq 'Attention') { $issues++ }; Add-HealthCardModel $cards $sc }
    foreach ($sc in @(Get-V1100HealthCards $S)) { if ($sc.Level -eq 'Look' -or $sc.Level -eq 'Attention') { $issues++ }; Add-HealthCardModel $cards $sc }
    foreach ($sc in @(Get-V220HealthCards $S ([bool]$script:HealthDetailed))) { if ($sc.Level -eq 'Look' -or $sc.Level -eq 'Attention') { $issues++ }; Add-HealthCardModel $cards $sc }
    if (Get-Command Get-V230HealthCards -ErrorAction SilentlyContinue) {
        foreach ($sc in @(Get-V230HealthCards $S ([bool]$script:HealthDetailed))) { if ($sc.Level -eq 'Look' -or $sc.Level -eq 'Attention') { $issues++ }; Add-HealthCardModel $cards $sc }
    }
    if (Get-Command Get-V240HealthCards -ErrorAction SilentlyContinue) {
        foreach ($sc in @(Get-V240HealthCards $S ([bool]$script:HealthDetailed))) { if ($sc.Level -eq 'Look' -or $sc.Level -eq 'Attention') { $issues++ }; Add-HealthCardModel $cards $sc }
    }
    if (Get-Command Get-V250HealthCards -ErrorAction SilentlyContinue) {
        foreach ($sc in @(Get-V250HealthCards $S ([bool]$script:HealthDetailed))) { if ($sc.Level -eq 'Look' -or $sc.Level -eq 'Attention') { $issues++ }; Add-HealthCardModel $cards $sc }
    }
    if (Get-Command Get-V260HealthCards -ErrorAction SilentlyContinue) {
        foreach ($sc in @(Get-V260HealthCards $S ([bool]$script:HealthDetailed))) { if ($sc.Level -eq 'Look' -or $sc.Level -eq 'Attention') { $issues++ }; Add-HealthCardModel $cards $sc }
    }
    if (Get-Command Get-V280HealthCards -ErrorAction SilentlyContinue) {
        foreach ($sc in @(Get-V280HealthCards $S ([bool]$script:HealthDetailed))) { if ($sc.Level -eq 'Look' -or $sc.Level -eq 'Attention') { $issues++ }; Add-HealthCardModel $cards $sc }
    }
    if (Get-Command Get-V290HealthCards -ErrorAction SilentlyContinue) {
        foreach ($sc in @(Get-V290HealthCards $S ([bool]$script:HealthDetailed))) { if ($sc.Level -eq 'Look' -or $sc.Level -eq 'Attention') { $issues++ }; Add-HealthCardModel $cards $sc }
    }
    foreach ($sc in @(Get-V200HealthCards $S)) { if ($sc.Level -eq 'Look' -or $sc.Level -eq 'Attention') { $issues++ }; Add-HealthCardModel $cards $sc }
    foreach ($sc in @(Get-V190HealthCards $S ([bool]$script:IsAdmin))) { if ($sc.Level -eq 'Look' -or $sc.Level -eq 'Attention') { $issues++ }; Add-HealthCardModel $cards $sc }
    foreach ($sc in @(Get-V180HealthCards $S ([bool]$script:IsAdmin))) { if ($sc.Level -eq 'Look' -or $sc.Level -eq 'Attention') { $issues++ }; Add-HealthCardModel $cards $sc }
    if (Get-Command Get-V330HealthCards -ErrorAction SilentlyContinue) {
        foreach ($sc in @(Get-V330HealthCards $S ([bool]$script:HealthDetailed))) { if ($sc.Level -eq 'Look' -or $sc.Level -eq 'Attention') { $issues++ }; Add-HealthCardModel $cards $sc }
    }
    if (Get-Command Get-V340HealthCards -ErrorAction SilentlyContinue) {
        foreach ($sc in @(Get-V340HealthCards $S ([bool]$script:HealthDetailed))) { if ($sc.Level -eq 'Look' -or $sc.Level -eq 'Attention') { $issues++ }; Add-HealthCardModel $cards $sc }
    }
    if (Get-Command Get-V380HealthCards -ErrorAction SilentlyContinue) {
        foreach ($sc in @(Get-V380HealthCards $S ([bool]$script:HealthDetailed))) { if ($sc.Level -eq 'Look' -or $sc.Level -eq 'Attention') { $issues++ }; Add-HealthCardModel $cards $sc }
    }
    return [pscustomobject]@{ Cards = @($cards); Issues = $issues }
}

function New-SimpleNeedRow($Card) {
    $spec = $null
    try { $spec = Get-SimpleActionSpec $Card } catch { $spec = $null }
    if ($spec -and (Get-Command Test-IsProtectedSuggestion -ErrorAction SilentlyContinue)) {
        try {
            if (Test-IsProtectedSuggestion ([string]$spec.Title) ([string]$spec.Action) ([string](Get-SimpleCardBodyText $Card))) {
                $spec.Action = ''
                $spec.Label = ''
            }
        } catch { }
    }
    $b = New-Object System.Windows.Controls.Border
    $b.Tag = 'need'
    $b.CornerRadius = '10'; $b.BorderThickness = '1'; $b.Margin = '0,0,0,8'; $b.Padding = '14,12'
    $pal = $null
    try { if (Get-Command Get-HighContrastPalette -ErrorAction SilentlyContinue) { $pal = Get-HighContrastPalette } } catch { }
    $theme = 'light'
    try { if (Get-Command Get-EffectiveUiTheme -ErrorAction SilentlyContinue) { $theme = Get-EffectiveUiTheme } } catch { }
    if ($pal -and $pal.WindowBrush -and $theme -eq 'contrast') {
        $b.Background = $pal.WindowBrush
        $b.BorderBrush = $(if ($pal.WindowTextBrush) { $pal.WindowTextBrush } else { $pal.ControlTextBrush })
    } elseif ($theme -eq 'dark') {
        $b.Background = (New-Brush '#232733'); $b.BorderBrush = (New-Brush '#3A3F4C')
    } else {
        $b.Background = (New-Brush '#FFFFFF'); $b.BorderBrush = (New-Brush '#E3E6EC')
    }
    $g = New-Object System.Windows.Controls.Grid
    $cTick = New-Object System.Windows.Controls.ColumnDefinition; $cTick.Width = 'Auto'
    $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = '*'
    $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = 'Auto'
    $g.ColumnDefinitions.Add($cTick); $g.ColumnDefinitions.Add($c0); $g.ColumnDefinitions.Add($c1)
    $box = $null
    $needsTick = $false
    try { if ($spec -and (Get-Command Test-SimpleNeedRequiresTick -ErrorAction SilentlyContinue)) { $needsTick = [bool](Test-SimpleNeedRequiresTick $spec) } } catch { }
    if ($spec -and $spec.Label -and $spec.Action) {
        $box = New-Object System.Windows.Controls.CheckBox
        $box.IsChecked = $false
        $box.Margin = '0,2,10,0'
        $box.VerticalAlignment = 'Top'
        $box.Tag = 'fixtick'
        try { Set-ControlAccessibleName $box ('Tick to apply ' + [string]$Card.Title) } catch { }
        [System.Windows.Controls.Grid]::SetColumn($box, 0)
        [void]$g.Children.Add($box)
        if (-not $script:SimpleFixTicks) { $script:SimpleFixTicks = New-Object System.Collections.ArrayList }
        [void]$script:SimpleFixTicks.Add([pscustomobject]@{ Box = $box; Card = $Card; Spec = $spec })
    }
    $sp = New-Object System.Windows.Controls.StackPanel
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = [string]$Card.Title; $t.FontWeight = 'SemiBold'; $t.FontSize = 14; $t.TextWrapping = 'Wrap'
    if ($pal -and $pal.WindowTextBrush -and $theme -eq 'contrast') { $t.Foreground = $pal.WindowTextBrush }
    elseif ($theme -eq 'dark') { $t.Foreground = (New-Brush '#F2F4F8') }
    $bodyText = ''
    try { if (Get-Command Get-SimpleCardBodyText -ErrorAction SilentlyContinue) { $bodyText = Get-SimpleCardBodyText $Card } else { $bodyText = [string]$Card.Text } } catch { $bodyText = [string]$Card.Text }
    $d = New-Object System.Windows.Controls.TextBlock
    $d.Text = $bodyText; $d.TextWrapping = 'Wrap'; $d.Margin = '0,4,12,0'
    if ($pal -and $pal.GrayTextBrush -and $theme -eq 'contrast') { $d.Foreground = $pal.GrayTextBrush }
    elseif ($theme -eq 'dark') { $d.Foreground = (New-Brush '#B0B6C3') }
    else { $d.Foreground = (New-Brush '#5B6170') }
    [void]$sp.Children.Add($t); if ($bodyText) { [void]$sp.Children.Add($d) }
    $lines = $null
    try { if ($spec -and (Get-Command Get-SimpleFixLines -ErrorAction SilentlyContinue)) { $lines = Get-SimpleFixLines $spec } } catch { }
    if ($lines -and $lines.Changes) {
        $w = New-Object System.Windows.Controls.TextBlock
        $w.Text = [string]$lines.Changes
        $w.TextWrapping = 'Wrap'
        $w.Margin = '0,6,12,0'
        $w.FontSize = 12
        $w.Tag = 'whathappens'
        if ($pal -and $pal.GrayTextBrush -and $theme -eq 'contrast') { $w.Foreground = $pal.GrayTextBrush }
        elseif ($theme -eq 'dark') { $w.Foreground = (New-Brush '#B0B6C3') }
        else { $w.Foreground = (New-Brush '#5B6170') }
        [void]$sp.Children.Add($w)
    } elseif ($spec -and $spec.WhatHappens) {
        $w = New-Object System.Windows.Controls.TextBlock
        $w.Text = [string]$spec.WhatHappens
        $w.TextWrapping = 'Wrap'
        $w.Margin = '0,6,12,0'
        $w.FontSize = 12
        $w.Tag = 'whathappens'
        if ($pal -and $pal.GrayTextBrush -and $theme -eq 'contrast') { $w.Foreground = $pal.GrayTextBrush }
        elseif ($theme -eq 'dark') { $w.Foreground = (New-Brush '#B0B6C3') }
        else { $w.Foreground = (New-Brush '#5B6170') }
        [void]$sp.Children.Add($w)
    }
    if ($lines -and $lines.Undo) {
        $u = New-Object System.Windows.Controls.TextBlock
        $u.Text = [string]$lines.Undo
        $u.TextWrapping = 'Wrap'
        $u.Margin = '0,2,12,0'
        $u.FontSize = 12
        $u.Tag = 'canbeundone'
        if ($pal -and $pal.GrayTextBrush -and $theme -eq 'contrast') { $u.Foreground = $pal.GrayTextBrush }
        elseif ($theme -eq 'dark') { $u.Foreground = (New-Brush '#B0B6C3') }
        else { $u.Foreground = (New-Brush '#5B6170') }
        [void]$sp.Children.Add($u)
    }
    $undoId = $null
    try { $undoId = Get-SessionFixUndoId ([string]$Card.Title) } catch { }
    if ($undoId) {
        $ub = New-Object System.Windows.Controls.Button
        $ub.Content = 'Undo'
        $ub.Tag = $undoId
        $ub.Margin = '0,8,0,0'
        $ub.HorizontalAlignment = 'Left'
        $ub.Padding = '0,0'
        try { $ub.Style = $script:win.FindResource('LinkBtn') } catch { }
        try { Set-ControlAccessibleName $ub ('Undo ' + [string]$Card.Title) } catch { }
        $ub.Add_Click({
            $id = [string]$this.Tag
            try { Start-SessionUndoOne $id } catch { }
        }.GetNewClosure())
        [void]$sp.Children.Add($ub)
    }
    [System.Windows.Controls.Grid]::SetColumn($sp, 1)
    [void]$g.Children.Add($sp)
    if ($spec -and $spec.Label -and $spec.Action) {
        $btn = New-Object System.Windows.Controls.Button
        $btn.Content = [string]$spec.Label
        $btn.Tag = [pscustomobject]@{ Spec = $spec; Box = $box }
        $btn.Margin = '8,0,0,0'
        $btn.Padding = '16,8'
        $btn.VerticalAlignment = 'Center'
        $styleName = 'RedBtn'
        if ($spec.Kind -eq 'outline') { $styleName = 'OutlineBtn' }
        elseif ($spec.Kind -eq 'link') { $styleName = 'LinkBtn' }
        try { $btn.Style = $script:win.FindResource($styleName) } catch { }
        try { Set-ControlAccessibleName $btn ([string]$spec.Label) } catch { }
        $btn.Add_Click({
            $pack = $this.Tag
            $s = $null; $bx = $null
            try { $s = $pack.Spec; $bx = $pack.Box } catch { $s = $pack }
            # Never fall back to Invoke-CardAction here: that would skip the tick and consent gates.
            try { Invoke-SimpleNeedAction $s $bx } catch { }
        }.GetNewClosure())
        [System.Windows.Controls.Grid]::SetColumn($btn, 2)
        [void]$g.Children.Add($btn)
    }
    $b.Child = $g
    return $b
}

function Add-SimpleTitleRow($Panel, [string]$Title, [string]$Text) {
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Margin = '12,2,0,6'
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $Title; $t.FontWeight = 'SemiBold'
    [void]$sp.Children.Add($t)
    if ($Text) {
        $d = New-Object System.Windows.Controls.TextBlock
        $d.Text = $Text; $d.TextWrapping = 'Wrap'; $d.Margin = '0,2,0,0'; $d.Foreground = (New-Brush '#5B6170'); $d.FontSize = 12
        [void]$sp.Children.Add($d)
    }
    [void]$Panel.Children.Add($sp)
}

function Toggle-SimpleGroup([string]$Kind) {
    if ($Kind -eq 'other') {
        $script:SimpleOtherExpanded = -not [bool]$script:SimpleOtherExpanded
        $p = N 'SimpleOtherPanel'
        if ($p) { $p.Visibility = $(if ($script:SimpleOtherExpanded) { 'Visible' } else { 'Collapsed' }) }
    } else {
        $script:SimpleGoodExpanded = -not [bool]$script:SimpleGoodExpanded
        $p = N 'SimpleGoodPanel'
        if ($p) { $p.Visibility = $(if ($script:SimpleGoodExpanded) { 'Visible' } else { 'Collapsed' }) }
    }
}

function Show-SimpleResult($Models) {
    $checkBtn = N 'SimpleCheckBtn'
    $load = N 'SimpleLoading'
    $results = N 'SimpleResults'
    $needsP = N 'SimpleNeedsPanel'
    $goodP = N 'SimpleGoodPanel'
    $otherP = N 'SimpleOtherPanel'
    $needsH = N 'SimpleNeedsHead'
    $goodT = N 'SimpleGoodToggle'
    $otherT = N 'SimpleOtherToggle'
    $share = N 'SimpleShare'
    $again = N 'SimpleCheckAgain'
    $title = N 'SimpleTitle'
    $chip = N 'SimpleChip'
    if ($load) { $load.Visibility = 'Collapsed' }
    Set-SimplePreviewVisible ($null -eq $Models)
    if ($null -eq $Models) {
        if ($title) { $title.Text = 'Could not check this PC' }
        if ($results) { $results.Visibility = 'Collapsed' }
        if ($checkBtn) { $checkBtn.Visibility = 'Visible' }
        if ($again) { $again.Visibility = 'Collapsed' }
        return
    }
    $script:SimpleFixTicks = New-Object System.Collections.ArrayList
    $split = $null
    try { if (Get-Command Get-SimpleCheckupSplit -ErrorAction SilentlyContinue) { $split = Get-SimpleCheckupSplit $Models } } catch { $split = $null }
    if (-not $split) { $split = Split-SimpleHealthCards $Models }
    $needs = @(); $looks = @(); $good = @(); $other = @()
    try { $needs = @($split.Fix) } catch { }
    try { $looks = @($split.Look) } catch { }
    try { $good = @($split.Fine) } catch { }
    if ($needs.Count -eq 0 -and $good.Count -eq 0 -and (Get-Member -InputObject $split -Name Needs -ErrorAction SilentlyContinue)) {
        $legacy = Split-SimpleHealthCards $Models
        $needs = @($legacy.Needs); $good = @($legacy.Good); $other = @($legacy.Other)
    }
    $script:SimpleGoodExpanded = $false
    $script:SimpleOtherExpanded = $true
    if ($needsP) { $needsP.Children.Clear() }
    if ($goodP) { $goodP.Children.Clear(); $goodP.Visibility = 'Collapsed' }
    if ($otherP) { $otherP.Children.Clear(); $otherP.Visibility = 'Collapsed' }
    $nN = @($needs).Count; $nL = @($looks).Count; $nG = @($good).Count; $nO = @($other).Count
    if ($needsH) {
        if ($nN -gt 0) { $needsH.Text = 'Needs fixing'; $needsH.Visibility = 'Visible' }
        else { $needsH.Text = 'Needs fixing'; $needsH.Visibility = 'Collapsed' }
    }
    $lookH = $null
    try { $lookH = N 'SimpleLookHead' } catch { }
    if ($lookH) {
        if ($nL -gt 0) { $lookH.Text = 'Worth a look'; $lookH.Visibility = 'Visible' }
        else { $lookH.Text = 'Worth a look'; $lookH.Visibility = 'Collapsed' }
    }
    if ($title) {
        $verdict = ''
        try { $verdict = [string]$split.Verdict } catch { }
        if (-not $verdict -and (Get-Command Get-SimpleVerdictText -ErrorAction SilentlyContinue)) {
            try { $verdict = Get-SimpleVerdictText $nN $nL } catch { }
        }
        if (-not $verdict) {
            if ($nN -eq 0 -and $nL -eq 0) { $verdict = 'Your PC looks healthy' }
            elseif ($nN -eq 1) { $verdict = '1 thing worth fixing' }
            elseif ($nN -gt 1) { $verdict = ([string]$nN + ' things worth fixing') }
            elseif ($nL -eq 1) { $verdict = '1 thing worth a look' }
            else { $verdict = ([string]$nL + ' things worth a look') }
        }
        $title.Text = $verdict
    }
    if ($needsP) {
        $off = New-Object System.Windows.Controls.TextBlock
        $off.Tag = 'offlineupdate'
        $off.Text = [string]$global:TK.SimpleOfflineUpdatesLine
        if (-not $off.Text) { $off.Text = 'This check did not look online for new updates. Use Check for pending updates if you want to.' }
        try {
            $snapU = $null
            try { $snapU = $script:HealthSnap } catch { }
            if ($snapU -and $snapU.Updates -and (Get-Command Get-UpdateCheckResultText -ErrorAction SilentlyContinue)) {
                $ur = Get-UpdateCheckResultText $snapU.Updates $(if ($snapU.PSObject.Properties['RestartUpdates']) { $snapU.RestartUpdates } else { $null })
                if ($ur -and $ur.Ran) {
                    $off.Tag = 'updatecheckresult'
                    $off.Text = [string]$ur.Text
                }
            }
        } catch { }
        $off.TextWrapping = 'Wrap'
        $off.Margin = '0,0,0,10'
        $off.FontSize = 12
        $themeS = 'light'
        try { if (Get-Command Get-EffectiveUiTheme -ErrorAction SilentlyContinue) { $themeS = Get-EffectiveUiTheme } } catch { }
        $palS = $null
        try { if (Get-Command Get-HighContrastPalette -ErrorAction SilentlyContinue) { $palS = Get-HighContrastPalette } } catch { }
        if ($palS -and $palS.GrayTextBrush -and $themeS -eq 'contrast') { $off.Foreground = $palS.GrayTextBrush }
        elseif ($themeS -eq 'dark') { $off.Foreground = (New-Brush '#B0B6C3') }
        else { $off.Foreground = (New-Brush '#5B6170') }
        [void]$needsP.Children.Add($off)
        try {
            if (Get-Command Get-WhatToDoNext -ErrorAction SilentlyContinue) {
                $nxt = Get-WhatToDoNext $Models 3
                $nx = New-Object System.Windows.Controls.TextBlock
                $nx.Tag = 'whattodonext'
                $nx.Text = [string]$nxt.Text
                $nx.TextWrapping = 'Wrap'
                $nx.Margin = '0,0,0,12'
                $nx.FontWeight = 'SemiBold'
                if ($palS -and $palS.WindowTextBrush -and $themeS -eq 'contrast') { $nx.Foreground = $palS.WindowTextBrush }
                elseif ($themeS -eq 'dark') { $nx.Foreground = (New-Brush '#F2F4F8') }
                [void]$needsP.Children.Add($nx)
            }
        } catch { }
        if ($nN -gt 0) {
            foreach ($c in $needs) { [void]$needsP.Children.Add((New-SimpleNeedRow $c)) }
        }
    }
    try {
        $fix = N 'SimpleFixAll'
        if ($fix) {
            $isAdmin = $false
            try { $isAdmin = [bool]$script:IsAdmin } catch { try { $isAdmin = [bool](Test-IsAdmin) } catch { } }
            $safe = @()
            try { $safe = @(Get-SimpleSafeBatchItems (@($needs) + @($looks)) $isAdmin) } catch { $safe = @() }
            $script:SimpleSafeBatch = $safe
            if ($safe.Count -gt 0) {
                $fix.Content = (Format-SimpleFixAllLabel $safe.Count)
                $fix.Visibility = 'Visible'
                try { Set-ControlAccessibleName $fix 'Apply ticked fixes' } catch { }
            } else {
                $fix.Visibility = 'Collapsed'
                $script:SimpleSafeBatch = @()
$script:SimpleFixTicks = New-Object System.Collections.ArrayList
$script:LastCheckupPath = ''
            }
        }
    } catch { }
    if ($goodT) {
        $unit = 'items)'
        if ($nG -eq 1) { $unit = 'item)' }
        $goodT.Content = ('Fine (' + $nG + ' ' + $unit)
        $goodT.Visibility = $(if ($nG -gt 0) { 'Visible' } else { 'Collapsed' })
    }
    if ($goodP) {
        foreach ($c in $good) { Add-SimpleTitleRow $goodP ([string]$c.Title) '' }
    }
    if ($otherT) { $otherT.Visibility = 'Collapsed' }
    if ($otherP) {
        if ($nL -gt 0) {
            $otherP.Visibility = 'Visible'
            foreach ($c in $looks) { [void]$otherP.Children.Add((New-SimpleNeedRow $c)) }
        } else {
            $otherP.Visibility = 'Collapsed'
        }
    }
    if ($chip) { $chip.Text = ('Checked at ' + (Get-Date -Format 'h:mm tt')); $chip.Visibility = 'Visible' }
    if ($results) { $results.Visibility = 'Visible' }
    if ($share) { $share.Visibility = 'Visible'; $share.IsEnabled = $true }
    if ($again) { $again.Visibility = 'Visible' }
    if ($checkBtn) { $checkBtn.Visibility = 'Collapsed' }
    try { Show-SimpleAfterScanExtras } catch { }
}

function Show-HealthResult { param($S, [switch]$Announce)
    $cards = New-Object System.Collections.ArrayList
    $nextCards = New-Object System.Collections.ArrayList
    (N 'HealthCards').Children.Clear()
    (N 'HealthLoading').Visibility = 'Collapsed'
    if (-not $S) {
        (N 'HealthTitle').Text = 'Could not check this PC'
        try { Show-SimpleResult $null } catch { }
        return
    }
    $built = Get-HealthCheckCards $S
    $issues = [int]$built.Issues
    $models = @($built.Cards)
    $script:HealthSnap = $S
    $script:HealthCardModels = $models
    try { (N 'HealthShare').IsEnabled = $true } catch { }
    foreach ($m in $models) {
        [void]$nextCards.Add([pscustomobject]@{ Title = $m.Title; Level = $m.Level; Buttons = $m.Buttons })
        $need = $false; $badge = ''
        if ($m.PSObject.Properties['NeedsAdmin']) { $need = [bool]$m.NeedsAdmin }
        if ($m.PSObject.Properties['BadgeText']) { $badge = [string]$m.BadgeText }
        [void]$cards.Add((New-Card $m.Title $m.Level ([string]$m.Text) ([string]$m.Sub) $m.Buttons $need $badge))
    }
    $glanceKinds = @($cards | ForEach-Object { [string]$_.Tag })
    $gl = $null
    if (Get-Command Get-GlanceSummary -ErrorAction SilentlyContinue) { $gl = Get-GlanceSummary $glanceKinds }
    try {
        $hg = N 'HealthGlance'
        if ($gl) { $hg.Text = (Get-GlanceText $gl); $hg.Visibility = 'Visible' } else { $hg.Visibility = 'Collapsed' }
        $hn = N 'HealthNext'
        if (Get-Command Get-WhatToDoNext -ErrorAction SilentlyContinue) {
            $nxt = Get-WhatToDoNext $nextCards 3
            $hn.Text = [string]$nxt.Text
            $hn.Visibility = 'Visible'
        } else { $hn.Visibility = 'Collapsed' }
    } catch { }
    try { (N 'HealthCompareLast').IsEnabled = $true } catch { }
    if (Get-Command Get-GlanceSortRank -ErrorAction SilentlyContinue) {
        $cards = [System.Collections.ArrayList]@($cards | Sort-Object { Get-GlanceSortRank ([string]$_.Tag) })
    }
    $split = @{ Open = @($cards); Fine = @() }
    if (Get-Command Split-HealthCardsByFine -ErrorAction SilentlyContinue) { $split = Split-HealthCardsByFine $cards }
    if ($null -eq $script:HealthShowFine) {
        $script:HealthShowFine = $false
        try { if ((Get-ShowFineMode) -eq $global:TK.ShowFineOpen) { $script:HealthShowFine = $true } } catch { }
    }
    try {
        $fb = N 'HealthFilterBox'
        if ($fb) { $fb.Visibility = 'Visible' }
    } catch { }
    Set-QuietHealthCards (N 'HealthCards') $split.Open $split.Fine ([bool]$script:HealthShowFine)
    if ($issues -eq 0 -and $gl -and [int]$gl.NotRead -gt 0) { (N 'HealthTitle').Text = 'Checked this PC' }
    elseif ($issues -eq 0) { (N 'HealthTitle').Text = 'This PC looks healthy' } elseif ($issues -eq 1) { (N 'HealthTitle').Text = 'One thing to look at' } else { (N 'HealthTitle').Text = 'A few things to look at' }
    (N 'HealthChip').Text = ('Checked at ' + (Get-Date -Format 'h:mm tt'))
    $notes = @(@($S.Notes) | Where-Object { $_ })
    if ($notes.Count -gt 0) { (N 'HealthNotes').Text = ('Note: ' + ($notes -join ' ')) }
    try { Show-SimpleResult $models } catch { }
    if ($Announce) {
        $live = 'Polite'
        try { if ($sync.Error) { $live = 'Assertive' } } catch { }
        if (Test-IsUiTabSimple) {
            Show-View 'ViewSimple'
            Announce-FinishedCheck 'SimpleTitle' $live
        } else {
            Show-View 'ViewHealth'
            Announce-FinishedCheck 'HealthTitle' $live
        }
    }
}

function Start-GamingCheck {
    if (Test-Busy) { return }
    (N 'GamingCards').Children.Clear()
    (N 'GamingLoading').Visibility = 'Visible'
    (N 'GamingLoadingText').Text = 'Reading monitor, RAM, graphics driver, Game Bar and temperatures...'
    (N 'GamingChip').Text = 'Checking...'
    (N 'GamingApply').IsEnabled = $false
    Show-View 'ViewGaming'
    Start-Worker 'gamingcheck' $null 'gamingcheck'
}

function Show-GamingResult($C) {
    try { if (Get-Command Show-View -ErrorAction SilentlyContinue) { Show-View 'ViewGaming' } } catch { }
    $script:GamingData = $C
    $panel = N 'GamingCards'
    $panel.Children.Clear()
    (N 'GamingLoading').Visibility = 'Collapsed'
    if (-not $C) { (N 'GamingChip').Text = 'Could not check'; return }
    $cards = @(Get-GamingCards $C)
    $look = 0
    $els = @()
    foreach ($c in $cards) {
        if ($c.Level -eq 'Look' -or $c.Level -eq 'Attention') { $look++ }
        $els += (New-Card $c.Title $c.Level $c.Text $c.Sub $c.Buttons)
    }
    Set-CardGrid $panel $els
    if ($look -eq 0) { (N 'GamingChip').Text = 'All good'; (N 'GamingChipDot').Fill = (New-Brush '#22A447') }
    else {
        $w = ' things'; if ($look -eq 1) { $w = ' thing' }
        (N 'GamingChip').Text = ([string]$look + $w + ' to look at'); (N 'GamingChipDot').Fill = (New-Brush '#F0A500')
    }
    $script:SafeFixes = @($cards | Where-Object { $_.Fix } | ForEach-Object { $_.Fix })
    $parts = @()
    foreach ($c in $cards) {
        if ($c.Fix -eq 'refresh') { $hz = (@(@($C.Displays) | Where-Object { $_.MaxHz -gt $_.CurrentHz }) | ForEach-Object { [string]$_.MaxHz + ' Hz' }) -join ' / '; $parts += ('switch the monitor to ' + $hz) }
        if ($c.Fix -eq 'gamebar') { $parts += 'turn off Xbox Game Bar captures' }
        if ($c.Fix -eq 'hags') { $parts += 'turn on hardware-accelerated GPU scheduling (needs a restart)' }
    }
    if ($parts.Count -gt 0) {
        (N 'GamingNote').Text = ('Apply safe fixes will ' + ($parts -join ' and ') + '. A restore point is made first, and you can undo this at any time.')
        (N 'GamingApply').IsEnabled = $true
    } else {
        (N 'GamingNote').Text = 'No safe fixes are needed right now.'
        (N 'GamingApply').IsEnabled = $false
    }
}

function Start-GamingFix($Ids) {
    if (Test-Busy) { return }
    if ((Get-Command Confirm-ChangesAllowed -ErrorAction SilentlyContinue) -and -not (Confirm-ChangesAllowed 'apply gaming fixes')) { return }
    $ids = @($Ids | Where-Object { $_ })
    if ($ids.Count -eq 0) { return }
    try { Capture-FixBeforeSnap } catch { }
    Open-GuiSession
    (N 'GamingLoading').Visibility = 'Visible'
    $rp = Read-Json (Join-Path $global:TK.Session 'restorepoint.json')
    if ($rp -and ($rp.Created -or $rp.UserAcceptedRisk -or ($rp.PSObject.Properties['Reused'] -and $rp.Reused))) { (N 'GamingLoadingText').Text = 'Applying...' }
    else { (N 'GamingLoadingText').Text = 'Creating a restore point first (about a minute), then applying...' }
    (N 'GamingApply').IsEnabled = $false
    Start-Worker 'gamingfix' $ids 'gamingfix'
}

function Complete-GamingFix($R) {
    if (-not $R) { Start-GamingCheck; return }
    $revert = @()
    foreach ($u in @($R.RefreshUndo)) {
        if (-not $u) { continue }
        $keep = Show-KeepRefreshDialog ($u.Label + ' is now at ' + $u.Hz + ' Hz (was ' + $u.OldHz + ' Hz).')
        if (-not $keep) { $revert += $u.Id }
    }
    if ($revert.Count -gt 0) { Start-Worker 'undoids' @($revert) 'undoids'; return }
    $msg = ''
    if (@($R.Applied).Count -gt 0) { $msg += ('Applied: ' + ((@($R.Applied) -join '; ') -replace ' -> ', (' ' + [char]0x2192 + ' ')) + '.') }
    if (@($R.Failed).Count -gt 0) { if ($msg) { $msg += ([Environment]::NewLine + [Environment]::NewLine) }; $msg += ('Not applied: ' + (@($R.Failed) -join ' ')) }
    if ($msg) { Show-Info 'Gaming fixes' ($msg + [Environment]::NewLine + [Environment]::NewLine + 'You can undo any of these from Undo on the Home screen.') }
    try {
        $acts = @()
        foreach ($a in @($R.Applied)) { $acts += [pscustomobject]@{ What = [string]$a; HowToUndo = 'Use Undo on the Home screen.' } }
        $sheet = Save-CurrentFixItSheet 'gaming' @('Gaming boost settings that you confirmed') $acts
        $script:LastFixItPath = $sheet
        if ($sheet -and -not $script:SelfTest) {
            $btns = @(@{ Text = 'View visit report'; Value = 'open'; Kind = 'outline' }, @{ Text = 'OK'; Value = 'ok'; Kind = 'red' })
            $v = Show-ToolDialog 'Visit report' 'A printable visit report was saved. It lists what was wrong, what changed, how to undo it, and what was not touched.' $btns
            if ($v -eq 'open') { try { Start-Process $sheet } catch { } }
        }
    } catch { }
    Show-GamingResult $R.Check
}

# ---------------------------------------------------------------------
#  Strong GPU for games (1.6.0 batch 2). Every row starts unticked; rows
#  without a confident program, or set by the user, can't be ticked.
# ---------------------------------------------------------------------
$script:GpuBoxes = @()
function Start-GpuPrefScan {
    if (Test-Busy) { return }
    (N 'GamingLoading').Visibility = 'Visible'
    (N 'GamingLoadingText').Text = 'Finding games and their main programs...'
    Start-Worker 'gpuprefscan' $null 'gpuprefscan'
}

function New-GpuPrefChooser($Rows) {
    $sv = New-Object System.Windows.Controls.ScrollViewer
    $sv.MaxHeight = 400; $sv.VerticalScrollBarVisibility = 'Auto'
    $sp = New-Object System.Windows.Controls.StackPanel
    $sv.Content = $sp
    $script:GpuBoxes = @()
    $i = 0
    foreach ($r in @($Rows)) {
        $row = New-Object System.Windows.Controls.Border
        $row.BorderBrush = (New-Brush '#EEF0F3'); $row.BorderThickness = '0,0,0,1'; $row.Padding = '2,7'
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Tag = [string]$i
        $cb.IsChecked = $false
        $cb.IsEnabled = [bool]$r.Tickable
        $inner = New-Object System.Windows.Controls.StackPanel
        [void]$inner.Children.Add((New-TextBlock ([string]$r.Name + '  ' + [char]0x00B7 + '  ' + [string]$r.Launcher) 12.5 '#1B1F2A' 'SemiBold'))
        $color = '#8A8F9C'; if (-not $r.Tickable) { $color = '#8A5A00' }
        [void]$inner.Children.Add((New-TextBlock ([string]$r.Status) 11.5 $color))
        $cb.Content = $inner
        $row.Child = $cb
        [void]$sp.Children.Add($row)
        $script:GpuBoxes += $cb
        $i++
    }
    return $sv
}

function Show-GpuPrefDialog($Rows, [switch]$NoShow) {
    (N 'GamingLoading').Visibility = 'Collapsed'
    $Rows = @($Rows)
    if ($Rows.Count -eq 0) { if (-not $NoShow) { Show-Info 'Strong GPU for games' 'No games were found on this PC.' }; return $null }
    $n = @($Rows | Where-Object { $_.Tickable }).Count
    $text = 'Tick the games that should always use the strong graphics chip. Nothing is ticked for you. ' + (Format-Count $Rows.Count 'game') + ' found, ' + [string]$n + ' can be changed.' + [Environment]::NewLine + [Environment]::NewLine + $global:TK.GpuPrefHelp
    $btns = @(@{ Text = 'Cancel'; Value = 'skip'; Kind = 'outline' }, @{ Text = 'Use the strong GPU'; Value = 'go'; Kind = 'red' })
    $d = Show-ToolDialog 'Strong GPU for games' $text $btns (New-GpuPrefChooser $Rows) 700 -NoShow
    if ($NoShow) { return $d }
    try { if ($script:win.IsVisible) { $d.Owner = $script:win } } catch { }
    [void]$d.ShowDialog()
    if ($d.Tag -ne 'go') { return $null }
    $picked = @()
    foreach ($cb in $script:GpuBoxes) { if ($cb.IsChecked -and $cb.IsEnabled) { $r = $Rows[[int]$cb.Tag]; if ($r.Tickable) { $picked += $r } } }
    if ($picked.Count -eq 0) { Show-Info 'Nothing selected' 'No games were ticked, so nothing changed.'; return $null }
    if ((Get-Command Confirm-ChangesAllowed -ErrorAction SilentlyContinue) -and -not (Confirm-ChangesAllowed 'set the strong GPU for games')) { return $null }
    Open-GuiSession
    (N 'GamingLoading').Visibility = 'Visible'
    (N 'GamingLoadingText').Text = 'Saving the graphics setting...'
    Start-Worker 'gpuprefapply' $picked 'gpuprefapply'
    return $null
}

function Complete-GpuPref($R) {
    if (-not $R) { Start-GamingCheck; return }
    $msg = ''
    if (@($R.Applied).Count -gt 0) { $msg += ((Format-Count @($R.Applied).Count 'game') + ' will use the strong GPU next time ' + (Select-Plural @($R.Applied).Count 'it starts' 'they start') + ': ' + (Complete-Sentence (@($R.Applied) -join ', '))) }
    if (@($R.Skipped).Count -gt 0) { if ($msg) { $msg += ([Environment]::NewLine + [Environment]::NewLine) }; $msg += ('Left alone: ' + (Complete-Sentence (@($R.Skipped) -join ', '))) }
    Show-Info 'Strong GPU for games' ($msg + [Environment]::NewLine + [Environment]::NewLine + 'You can undo this from Undo on the Home screen.')
    Show-GamingResult $R.Check
}

# ---------------------------------------------------------------------
#  Old app data (1.7.0). Nothing is ticked for you; Program Files rows have
#  no tick box (list only). Ticked folders go to the Recycle Bin only.
# ---------------------------------------------------------------------
$script:AppDataBoxes = @()
$script:AppDataLoadingOld = ''
function Show-AppDataLoading([string]$Text) {
    try {
        if ($script:AppDataLoadingOld -eq '') { $script:AppDataLoadingOld = [string](N 'UninstallLoadingText').Text }
        (N 'UninstallLoadingText').Text = $Text
        (N 'UninstallLoading').Visibility = 'Visible'
    } catch { }
}
function Hide-AppDataLoading {
    try {
        (N 'UninstallLoading').Visibility = 'Collapsed'
        if ($script:AppDataLoadingOld) { (N 'UninstallLoadingText').Text = $script:AppDataLoadingOld; $script:AppDataLoadingOld = '' }
    } catch { }
}

function Start-AppDataScan {
    if (Test-Busy) { return }
    Show-AppDataLoading 'Looking for old app data in AppData, ProgramData and Program Files. This can take a few minutes...'
    Start-Worker 'appdatascan' $null 'appdatascan'
}

function New-AppDataChooser($Rows) {
    $sv = New-Object System.Windows.Controls.ScrollViewer
    $sv.MaxHeight = 420; $sv.VerticalScrollBarVisibility = 'Auto'
    $sp = New-Object System.Windows.Controls.StackPanel
    $sv.Content = $sp
    $script:AppDataBoxes = @()
    $dot = '  ' + [char]0x00B7 + '  '
    $i = 0
    foreach ($r in @($Rows)) {
        $row = New-Object System.Windows.Controls.Border
        $row.BorderBrush = (New-Brush '#EEF0F3'); $row.BorderThickness = '0,0,0,1'; $row.Padding = '2,7'
        $inner = New-Object System.Windows.Controls.StackPanel
        $head = [string]$r.Name + $dot + (Format-Bytes $r.Bytes)
        [void]$inner.Children.Add((New-TextBlock $head 12.5 '#1B1F2A' 'SemiBold'))
        [void]$inner.Children.Add((New-TextBlock ([string]$r.Path) 11.5 '#5B6170'))
        $tag = [string]$r.Confidence
        if ($r.ListOnly) { $tag += ' (list only)' }
        $needsAdmin = ((-not $r.ListOnly) -and (-not $r.Tickable) -and $r.PSObject.Properties['NeedsAdmin'] -and $r.NeedsAdmin)
        [void]$inner.Children.Add((New-TextBlock ($tag + $dot + 'Last used ' + [string]$r.LastUsed + $dot + [string]$r.Location) 11.5 $(if ($r.Confidence -eq 'Not sure' -or $r.ListOnly) { '#8A5A00' } else { '#8A8F9C' })))
        if ($r.PSObject.Properties['Note'] -and $r.Note) { $nt = New-TextBlock ([string]$r.Note) 11.5 '#5B6170'; $nt.TextWrapping = 'Wrap'; [void]$inner.Children.Add($nt) }
        $why = New-TextBlock ([string]$r.Why) 11.5 '#8A8F9C'
        $why.TextWrapping = 'Wrap'
        [void]$inner.Children.Add($why)
        if ($needsAdmin) {
            $na = New-TextBlock (Get-AppDataNeedsAdminText) 11.5 '#8A5A00'; $na.TextWrapping = 'Wrap'
            [void]$inner.Children.Add($na)
        }
        if ($r.Tickable) {
            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.Tag = [string]$i
            $cb.IsChecked = $false
            $cb.Content = $inner
            $row.Child = $cb
            $script:AppDataBoxes += $cb
        } else {
            # List only or Needs admin: no tick box at all.
            $inner.Margin = '31,0,0,0'
            if ($needsAdmin) {
                $dp = New-Object System.Windows.Controls.DockPanel
                # Same grey Needs admin badge as the uninstaller's rows.
                $right = New-Object System.Windows.Controls.StackPanel
                $right.Margin = '12,0,0,0'
                [void]$right.Children.Add((New-Badge $global:TK.NeedsAdminBadge '#EEF0F3' '#D3D7DF' '#5B6170'))
                [System.Windows.Controls.DockPanel]::SetDock($right, 'Right')
                [void]$dp.Children.Add($right)
                [void]$dp.Children.Add($inner)
                $row.Child = $dp
            } else { $row.Child = $inner }
        }
        [void]$sp.Children.Add($row)
        $i++
    }
    return $sv
}

function Show-AppDataDialog($Rows, [switch]$NoShow) {
    Hide-AppDataLoading
    $Rows = @($Rows | Where-Object { $_ })
    $help = Get-AppDataHelpText
    if ($Rows.Count -eq 0) { if (-not $NoShow) { Show-Info 'Old app data' ((Get-AppDataSummaryText $Rows) + [Environment]::NewLine + [Environment]::NewLine + $help) }; return $null }
    $text = (Get-AppDataSummaryText $Rows) + ' Nothing is ticked for you.' + [Environment]::NewLine + [Environment]::NewLine + $help
    $btns = @(@{ Text = 'Cancel'; Value = 'skip'; Kind = 'outline' })
    if (@($Rows | Where-Object { $_.Tickable }).Count -gt 0) { $btns += @{ Text = 'Move to Recycle Bin'; Value = 'go'; Kind = 'red' } }
    $d = Show-ToolDialog 'Old app data' $text $btns (New-AppDataChooser $Rows) 720 -NoShow
    if ($NoShow) { return $d }
    try { if ($script:win.IsVisible) { $d.Owner = $script:win } } catch { }
    [void]$d.ShowDialog()
    if ($d.Tag -ne 'go') { return $null }
    $picked = @()
    foreach ($cb in $script:AppDataBoxes) { $r = $Rows[[int]$cb.Tag]; if ($cb.IsChecked -and $r.Tickable -and -not $r.ListOnly) { $picked += $r } }
    if ($picked.Count -eq 0) { Show-Info 'Nothing selected' 'No folders were ticked, so nothing was moved.'; return $null }
    $ok = Show-ToolDialog 'Move to the Recycle Bin?' (Get-AppDataConfirmText $picked) @(@{ Text = 'Cancel'; Value = 'skip'; Kind = 'outline' }, @{ Text = 'Move to Recycle Bin'; Value = 'go'; Kind = 'red' })
    if ($ok -ne 'go') { return $null }
    if ((Get-Command Confirm-ChangesAllowed -ErrorAction SilentlyContinue) -and -not (Confirm-ChangesAllowed 'move leftover app folders to the Recycle Bin')) { return $null }
    Open-GuiSession
    Show-AppDataLoading 'Checking each folder again and moving it to the Recycle Bin...'
    Start-Worker 'appdataremove' @($picked | ForEach-Object { [string]$_.Path }) 'appdataremove'
    return $null
}

function Complete-AppDataRemove($R) {
    Hide-AppDataLoading
    if (-not $R) { return }
    Show-Info 'Old app data' (Get-AppDataResultText $R)
}

function Get-AppDataSampleRows {
    $old = (Get-Date).AddDays(-240).ToString('yyyy-MM-dd')
    return @(
        [pscustomobject]@{ Name = 'Sample Photo Tool'; Path = 'C:\Users\Example\AppData\Roaming\Sample Photo Tool'; Bytes = [double]812MB; LastUsed = $old; Location = 'AppData (Roaming)'; ListOnly = $false; Tickable = $true; Confidence = 'Likely leftover'; Why = 'No installed app, service, scheduled task, startup item or running program uses it, and nothing in it has changed for 240 days.' },
        [pscustomobject]@{ Name = 'OldSync'; Path = 'C:\ProgramData\OldSync'; Bytes = [double]164MB; LastUsed = $old; Location = 'ProgramData'; ListOnly = $false; Tickable = $true; Confidence = 'Likely leftover'; Note = 'Sample note: what this folder is used for.'; Why = 'No installed app, service, scheduled task, startup item or running program uses it, and nothing in it has changed for 240 days.' },
        [pscustomobject]@{ Name = 'Sample Vendor Service'; Path = 'C:\ProgramData\Sample Vendor Service'; Bytes = [double]120MB; LastUsed = $old; Location = 'ProgramData'; ListOnly = $false; Tickable = $false; NeedsAdmin = $true; Confidence = 'Likely leftover'; Why = 'No installed app, service, scheduled task, startup item or running program uses it, and nothing in it has changed for 240 days.' },
        [pscustomobject]@{ Name = 'Sample Burner'; Path = 'C:\Program Files (x86)\Sample Burner'; Bytes = [double]96MB; LastUsed = $old; Location = 'Program Files (x86)'; ListOnly = $true; Tickable = $false; Confidence = 'Likely leftover'; Why = 'No installed app, service, scheduled task, startup item or running program uses it, and nothing in it has changed for 240 days. List only: Program Files folders are never removed by the toolkit in this version.' },
        [pscustomobject]@{ Name = 'ZetaCache'; Path = 'C:\Users\Example\AppData\Local\ZetaCache'; Bytes = [double]71MB; LastUsed = $old; Location = 'AppData (Local)'; ListOnly = $false; Tickable = $true; Confidence = 'Not sure'; Why = 'Nothing uses it, but its name looks a bit like Zeta Studio, which is installed. Check before removing it.' }
    )
}

# ---------------------------------------------------------------------
#  Undo
# ---------------------------------------------------------------------
# "DESKTOP-ABCD_2026-11-11_0046" -> "Nov 11, 2026 12:46 AM" (falls back to the folder name).
# 1.8.0 self-test samples (render only - nothing is pinged, read or changed).
function Get-ConnectionSample {
    $r = @(); foreach ($x in @(2, 3, 2, 41, 3, 2, 2, 38, 3, 2, 2, 3, 45, 2, 3, 2, $null, 3, 2, 2)) { $r += $x }
    $p1 = @(); foreach ($x in @(58, 61, 97, 59, 102, 60, 58, 99, 61, 60, 59, 95, 58, 60, 61, 59, 104, 60, 58, 59)) { $p1 += $x }
    $p2 = @(); foreach ($x in @(63, 64, 101, 62, 105, 64, 63, 98, 62, 63, 64, 99, 63, 62, 64, 63, 107, 62, 63, 64)) { $p2 += $x }
    $c = [pscustomobject]@{
        TakenAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        Route = [pscustomobject]@{ Gateway = '192.168.1.1'; InterfaceIndex = 12; InterfaceAlias = 'Wi-Fi' }
        Link = [pscustomobject]@{ Kind = 'Wi-Fi'; Name = 'Wi-Fi'; Description = 'Sample Wi-Fi 6 adapter'; LinkSpeed = '866.7 Mbps' }
        WifiSignal = 42
        Router = [pscustomobject]@{ Label = 'Your router'; Host = '192.168.1.1'; Stats = (Measure-PingStats $r); Error = '' }
        Public = @([pscustomobject]@{ Label = 'Cloudflare (1.1.1.1)'; Host = '1.1.1.1'; Stats = (Measure-PingStats $p1); Error = '' }, [pscustomobject]@{ Label = 'Google (8.8.8.8)'; Host = '8.8.8.8'; Stats = (Measure-PingStats $p2); Error = '' })
        Dns = (ConvertTo-DnsTiming ([pscustomobject]@{ Name = 'www.microsoft.com'; Ok = $true; Ms = 96; Address = '23.0.0.1'; Error = '' }) ([pscustomobject]@{ Name = 'www.microsoft.com'; Ok = $true; Ms = 34; Address = '23.0.0.1'; Error = '' }))
        Site = $null
        Verdict = $null
    }
    $c.Verdict = Get-ConnectionVerdict $c
    return $c
}

function Get-PageFileSamples {
    $gb = [double]1GB
    return @(
        [pscustomobject]@{ Automatic = $true; RamBytes = 16 * $gb; Files = @([pscustomobject]@{ Path = 'C:\pagefile.sys'; Drive = 'C:'; InUse = $true; AllocatedMB = 2432; CurrentMB = 310; PeakMB = 900; InitialMB = $null; MaximumMB = $null; SystemManaged = $true; DriveFreeBytes = 120 * $gb; DriveSizeBytes = 476 * $gb }) },
        [pscustomobject]@{ Automatic = $false; RamBytes = 8 * $gb; Files = @([pscustomobject]@{ Path = 'C:\pagefile.sys'; Drive = 'C:'; InUse = $true; AllocatedMB = 1024; CurrentMB = 700; PeakMB = 1000; InitialMB = 1024; MaximumMB = 1024; SystemManaged = $false; DriveFreeBytes = 2 * $gb; DriveSizeBytes = 237 * $gb }) },
        [pscustomobject]@{ Automatic = $false; RamBytes = 16 * $gb; Files = @() }
    )
}

function Format-JobName([string]$Name) {
    if ($Name -match '_(\d{4}-\d{2}-\d{2})_(\d{4})(?:-\d+)?$') {
        try { return ([datetime]::ParseExact(($matches[1] + ' ' + $matches[2]), 'yyyy-MM-dd HHmm', $null)).ToString('MMM d, yyyy h:mm tt', [Globalization.CultureInfo]::InvariantCulture) } catch { }
    }
    return $Name
}
function Format-NiceTime([string]$Stamp) {
    try { return ([datetime]::ParseExact($Stamp, 'yyyy-MM-dd HH:mm:ss', $null)).ToString('MMM d, h:mm tt', [Globalization.CultureInfo]::InvariantCulture) } catch { return $Stamp }
}

function Show-UndoView {
    $combo = N 'UndoJobs'
    $script:UndoFilling = $true
    $combo.Items.Clear()
    (N 'UndoResult').Text = ''
    # 2.2.0: jobs with an undo record or a list of actions, so "can't be undone" items show too.
    $script:UndoDirs = @(Get-SessionDirs | Where-Object { (Test-Path -LiteralPath (Join-Path $_.FullName 'undo.json')) -or (Test-Path -LiteralPath (Join-Path $_.FullName 'actions.json')) })
    $jobs = @()
    foreach ($d in $script:UndoDirs) {
        $ents = @(@(Read-Json (Join-Path $d.FullName 'undo.json')) | Where-Object { $_ })
        $jobs += [pscustomobject]@{ Entries = $ents }
        $pending = @($ents | Where-Object { -not $_.Reverted }).Count
        $cw = ' changes to undo'; if ($pending -eq 1) { $cw = ' change to undo' }; if ($pending -eq 0) { $cw = 'Nothing left to undo'; $pending = '' }
        [void]$combo.Items.Add(((Format-JobName $d.Name) + '   ' + [char]0x00B7 + '   ' + [string]$pending + $cw))
    }
    $tot = Get-UndoCentreTotals $jobs ([bool]$script:IsAdmin) @(Get-OtherPcUndoJobs)
    (N 'UndoTotals').Text = $tot.Text
    if ($script:UndoDirs.Count -gt 0) { $combo.SelectedIndex = 0; $combo.IsEnabled = $true } else { $combo.IsEnabled = $false }
    if ($script:UndoDirs.Count -gt 0) { (N 'UndoJobRow').Visibility = 'Visible' } else { (N 'UndoJobRow').Visibility = 'Collapsed' }
    $script:UndoFilling = $false
    Update-UndoList
    Show-View 'ViewUndo'
}

function Update-UndoList {
    if ($script:UndoFilling) { return }
    $list = N 'UndoList'
    $list.Children.Clear()
    $i = (N 'UndoJobs').SelectedIndex
    $script:UndoPending = 0
    if ($script:UndoDirs.Count -eq 0 -or $i -lt 0) {
        $eb = New-Object System.Windows.Controls.Border
        $eb.Background = (New-Brush '#FFFFFF'); $eb.BorderBrush = (New-Brush '#E3E6EC'); $eb.BorderThickness = '1'; $eb.CornerRadius = '10'; $eb.Padding = '18,16'
        $esp = New-Object System.Windows.Controls.StackPanel
        [void]$esp.Children.Add((New-TextBlock 'Nothing to undo' 14 '#1B1F2A' 'Bold'))
        $et = New-TextBlock 'This toolkit hasn''t changed any settings on this PC yet.' 13 '#5B6170'; $et.Margin = '0,4,0,0'
        [void]$esp.Children.Add($et)
        $eb.Child = $esp
        [void]$list.Children.Add($eb)
        (N 'UndoGo').IsEnabled = $false
        return
    }
    $dir = $script:UndoDirs[$i].FullName
    $entries = @(@(Read-Json (Join-Path $dir 'undo.json')) | Where-Object { $_ })
    $actions = @(@(Read-Json (Join-Path $dir 'actions.json')) | Where-Object { $_ })
    $script:UndoPending = Add-UndoListContent $list $entries $actions ([bool]$script:IsAdmin)
    (N 'UndoGo').IsEnabled = ($script:UndoPending -gt 0)
}

# Fills the undo list. Returns how many changes can be undone right now (not blocked by admin).
# Pure UI: the self-test feeds it sample records; nothing is read or changed here.
function Add-UndoListContent($List, $Entries, $Actions, [bool]$IsAdmin) {
    $can = 0
    $Entries = @(@($Entries) | Where-Object { $_ })
    if ($Entries.Count -eq 0) {
        $nt = New-TextBlock 'No settings were changed in this job, so there is nothing to put back.' 13 '#5B6170'; $nt.Margin = '2,0,0,8'
        [void]$List.Children.Add($nt)
    }
    foreach ($e in $Entries) {
        $info = Get-UndoEntryInfo $e $IsAdmin
        $b = New-Object System.Windows.Controls.Border
        $b.Background = (New-Brush '#FFFFFF'); $b.BorderBrush = (New-Brush '#E3E6EC'); $b.BorderThickness = '1'; $b.CornerRadius = '8'; $b.Padding = '14,9'; $b.Margin = '0,0,0,6'
        $dp = New-Object System.Windows.Controls.DockPanel
        if ($e.Reverted) { $stt = New-TextBlock 'Undone' 11.5 '#8A8F9C' 'SemiBold'; $lc = '#8A8F9C' }
        elseif ($info.Blocked) {
            $stt = New-Object System.Windows.Controls.Border
            $stt.Background = (New-Brush '#FFF4E5'); $stt.CornerRadius = '9'; $stt.Padding = '8,2'
            $stt.Child = (New-TextBlock $global:TK.NeedsAdminBadge 11.5 '#9A6700' 'SemiBold')
            $stt.ToolTip = $global:TK.NeedsAdminHow
            $lc = '#1B1F2A'
        }
        elseif ($info.Separate) {
            # 2.2.0: startup items are never one click. Tick first, then a warning dialog, never in "Undo changes".
            $stt = New-TextBlock 'Tick to undo' 11.5 '#9A6700' 'SemiBold'; $lc = '#1B1F2A'
            $ub = New-Object System.Windows.Controls.Button
            $ub.Content = 'Undo this'; $ub.Tag = [string]$e.Id; $ub.Margin = '12,0,0,0'; $ub.Padding = '10,3'; $ub.Cursor = 'Hand'; $ub.IsEnabled = $false; $ub.VerticalAlignment = 'Center'
            $ub.Background = (New-Brush '#FFFFFF'); $ub.BorderBrush = (New-Brush '#D3D7DF'); $ub.Foreground = (New-Brush '#E0242F'); $ub.FontWeight = 'SemiBold'
            $ub.Add_Click({ Start-UndoOne ([string]$this.Tag) })
            [System.Windows.Controls.DockPanel]::SetDock($ub, 'Right')
            [void]$dp.Children.Add($ub)
        }
        else {
            $stt = New-TextBlock 'Can be undone' 11.5 '#1A7F37' 'SemiBold'; $lc = '#1B1F2A'; $can++
            $ub = New-Object System.Windows.Controls.Button
            $ub.Content = 'Undo this'; $ub.Tag = [string]$e.Id; $ub.Margin = '12,0,0,0'; $ub.Padding = '10,3'; $ub.Cursor = 'Hand'
            $ub.Background = (New-Brush '#FFFFFF'); $ub.BorderBrush = (New-Brush '#D3D7DF'); $ub.Foreground = (New-Brush '#E0242F'); $ub.FontWeight = 'SemiBold'
            $ub.Add_Click({ Start-UndoOne ([string]$this.Tag) })
            [System.Windows.Controls.DockPanel]::SetDock($ub, 'Right')
            [void]$dp.Children.Add($ub)
        }
        $stt.VerticalAlignment = 'Center'; $stt.Margin = '12,0,0,0'
        [System.Windows.Controls.DockPanel]::SetDock($stt, 'Right')
        [void]$dp.Children.Add($stt)
        $etm = New-TextBlock (Format-NiceTime ([string]$e.Time)) 12 '#8A8F9C'; $etm.VerticalAlignment = 'Center'; $etm.Margin = '12,0,0,0'
        [System.Windows.Controls.DockPanel]::SetDock($etm, 'Right')
        [void]$dp.Children.Add($etm)
        $lsp = New-Object System.Windows.Controls.StackPanel
        [void]$lsp.Children.Add((New-TextBlock (([string]$e.Label) -replace ' -> ', (' ' + [char]0x2192 + ' ')) 13 $lc))
        if (-not $e.Reverted) {
            $sub = $info.What; if ($info.Note) { $sub += ' ' + $info.Note }
            $st = New-TextBlock $sub 11.5 '#5B6170'; $st.Margin = '0,2,0,0'
            [void]$lsp.Children.Add($st)
            if ($info.Separate) {
                $wt = New-TextBlock ($info.StartupWarning + ' Not part of "Undo changes".') 11.5 '#9A6700' 'SemiBold'; $wt.Margin = '0,3,0,0'
                [void]$lsp.Children.Add($wt)
                if (-not $info.Blocked) {
                    $scb = New-Object System.Windows.Controls.CheckBox
                    $scb.Content = (New-TextBlock ('Yes, turn ' + (Get-StartupUndoName $e) + ' back on at startup') 12 '#1B1F2A')
                    $scb.IsChecked = $false; $scb.Margin = '0,5,0,0'; $scb.Tag = $ub
                    $scb.Add_Click({ $this.Tag.IsEnabled = [bool]$this.IsChecked })
                    [void]$lsp.Children.Add($scb)
                }
            }
        }
        [void]$dp.Children.Add($lsp)
        $b.Child = $dp
        [void]$List.Children.Add($b)
    }
    $nu = @(Get-NotUndoableActions $Actions)
    if ($nu.Count -gt 0) {
        $h = New-TextBlock 'Done in this job, not undoable here' 13 '#1B1F2A' 'Bold'; $h.Margin = '2,12,0,2'
        [void]$List.Children.Add($h)
        $hs = New-TextBlock 'Listed so nothing is hidden. "Nothing to undo" means it only cleared caches or read things.' 11.5 '#5B6170'; $hs.Margin = '2,0,0,6'
        [void]$List.Children.Add($hs)
        foreach ($a in $nu) {
            $b = New-Object System.Windows.Controls.Border
            $b.Background = (New-Brush '#FAFBFC'); $b.BorderBrush = (New-Brush '#E3E6EC'); $b.BorderThickness = '1'; $b.CornerRadius = '8'; $b.Padding = '14,7'; $b.Margin = '0,0,0,5'
            $dp = New-Object System.Windows.Controls.DockPanel
            $kc = '#5B6170'; if ($a.Kind -eq 'never') { $kc = '#B42318' } elseif ($a.Kind -eq 'manual') { $kc = '#9A6700' }
            $kt = New-TextBlock (Get-NotUndoableKindText $a.Kind) 11.5 $kc 'SemiBold'; $kt.VerticalAlignment = 'Center'; $kt.Margin = '12,0,0,0'
            [System.Windows.Controls.DockPanel]::SetDock($kt, 'Right')
            [void]$dp.Children.Add($kt)
            $lsp = New-Object System.Windows.Controls.StackPanel
            [void]$lsp.Children.Add((New-TextBlock ([string]$a.What) 12.5 '#1B1F2A'))
            if ($a.Kind -ne 'nothing' -and $a.How) { $ht = New-TextBlock ([string]$a.How) 11.5 '#5B6170'; $ht.Margin = '0,2,0,0'; [void]$lsp.Children.Add($ht) }
            [void]$dp.Children.Add($lsp)
            $b.Child = $dp
            [void]$List.Children.Add($b)
        }
    }
    return $can
}

function Start-UndoOne([string]$Id) {
    if (Test-Busy -or -not $Id) { return }
    if ((Get-Command Confirm-ChangesAllowed -ErrorAction SilentlyContinue) -and -not (Confirm-ChangesAllowed 'undo a change')) { return }
    $i = (N 'UndoJobs').SelectedIndex
    if ($i -lt 0) { return }
    $entries = @(@(Read-Json (Join-Path $script:UndoDirs[$i].FullName 'undo.json')) | Where-Object { $_ })
    $hit = @($entries | Where-Object { $_.Id -eq $Id -and -not $_.Reverted }) | Select-Object -First 1
    if (-not $hit) { return }
    if ((Get-UndoEntryInfo $hit ([bool]$script:IsAdmin)).Blocked) { (N 'UndoResult').Text = ($global:TK.NeedsAdminBadge + ': ' + $global:TK.NeedsAdminHow); return }
    $sendId = $Id
    if (Test-StartupUndo $hit) {
        $r = Show-ToolDialog 'Turn this back on at startup?' ((Get-StartupUndoWarning $hit) + [Environment]::NewLine + [Environment]::NewLine + 'It will start with Windows again from the next sign-in, which can slow startup. To stop it again later, use Startup apps in Clean & speed up.') @(@{ Text = 'Cancel'; Value = 'no'; Kind = 'outline' }, @{ Text = 'Turn it back on'; Value = 'yes'; Kind = 'red' })
        if ($r -ne 'yes') { return }
        $sendId = $global:TK.StartupConfirmPrefix + $Id
    } else {
        $r = Show-ToolDialog 'Undo this change?' (('This reverses: ' + (([string]$hit.Label) -replace ' -> ', (' ' + [char]0x2192 + ' '))) + [Environment]::NewLine + [Environment]::NewLine + 'Restart the PC afterwards so startup and graphics settings fully revert.') @(@{ Text = 'Cancel'; Value = 'no'; Kind = 'outline' }, @{ Text = 'Undo this'; Value = 'yes'; Kind = 'red' })
        if ($r -ne 'yes') { return }
    }
    $script:UndoSessionBefore = $sync.Session
    $sync.Session = $script:UndoDirs[$i].FullName
    $script:UndoLogStart = $sync.Log.Count
    (N 'UndoResult').Text = 'Working...'
    Start-Worker 'undoids' @($sendId) 'undoitem'
}

function Start-Undo {
    if (Test-Busy) { return }
    if ((Get-Command Confirm-ChangesAllowed -ErrorAction SilentlyContinue) -and -not (Confirm-ChangesAllowed 'undo changes')) { return }
    $i = (N 'UndoJobs').SelectedIndex
    if ($i -lt 0 -or $script:UndoPending -eq 0) { return }
    $cw = ' changes'; if ($script:UndoPending -eq 1) { $cw = ' change' }
    $r = Show-ToolDialog 'Undo these changes?' ('This reverses ' + $script:UndoPending + $cw + ' from the job on ' + (Format-JobName $script:UndoDirs[$i].Name) + '. Startup items are not included; tick each one on its own. Restart the PC afterwards so graphics settings fully revert.') @(@{ Text = 'Cancel'; Value = 'no'; Kind = 'outline' }, @{ Text = 'Undo changes'; Value = 'yes'; Kind = 'red' })
    if ($r -ne 'yes') { return }
    $script:UndoSessionBefore = $sync.Session
    $sync.Session = $script:UndoDirs[$i].FullName
    $script:UndoLogStart = $sync.Log.Count
    (N 'UndoResult').Text = 'Working...'
    Start-Worker 'undo' $null 'undo'
}

function Complete-Undo {
    $lines = @()
    for ($k = $script:UndoLogStart; $k -lt $sync.Log.Count; $k++) { $l = [string]$sync.Log[$k]; if ($l -match 'Undone:|Could not undo|Not undone \(needs admin\)') { $lines += ($l.Trim() -replace '^\[(OK|!|X)\]\s*', '') } }
    $i = (N 'UndoJobs').SelectedIndex
    $sync.Session = $script:UndoSessionBefore
    Show-UndoView
    if ($i -ge 0 -and $i -lt (N 'UndoJobs').Items.Count) { (N 'UndoJobs').SelectedIndex = $i }
    $txt = 'Done.'; if ($lines.Count -gt 0) { $txt = (@($lines | Select-Object -Last 20)) -join [Environment]::NewLine }
    (N 'UndoResult').Text = (($txt -replace ' -> ', (' ' + [char]0x2192 + ' ')) + [Environment]::NewLine + 'Restart the PC to finish undoing these changes.')
}

function Start-UpdateCheck {
    if (Test-Busy) { return }
    (N 'HealthChip').Text = 'Checking updates...'
    Start-Worker 'updatecheck' $null 'updatecheck'
}

function Complete-UpdateCheck($U) {
    if (-not $script:HealthSnap) { Show-Info 'Windows Update' 'The health check result is no longer on screen.'; return }
    if (-not $U) { Show-Info 'Windows Update' 'The check did not return a result (offline or timed out).'; return }
    $script:HealthSnap.Updates = $U
    Show-HealthResult $script:HealthSnap
}

function Start-CopyReportToDesktop([string]$HtmlPath) {
    if ($script:SelfTest -or $script:Job -or -not $HtmlPath) { return }
    (N 'DoneCopyResult').Visibility = 'Visible'
    (N 'DoneCopyResult').Foreground = (New-Brush '#5B6170')
    (N 'DoneCopyResult').Text = 'Copying to the Desktop...'
    Start-Worker 'copyreport' $HtmlPath 'copyreport'
}

function Complete-CopyReport($Dest) {
    (N 'DoneCopyResult').Visibility = 'Visible'
    if ($sync.Error -or -not $Dest) {
        (N 'DoneCopyResult').Foreground = (New-Brush '#B42318')
        $msg = 'Could not copy the report to the Desktop.'
        if ($sync.Error) { $msg += ' ' + (([string]$sync.Error -split ' \| ')[0]) }
        (N 'DoneCopyResult').Text = $msg
        return
    }
    (N 'DoneCopyResult').Foreground = (New-Brush '#1A7F37')
    (N 'DoneCopyResult').Text = 'Copied to ' + [string]$Dest
}

# ---------------------------------------------------------------------
#  Card buttons
# ---------------------------------------------------------------------
# ---------------------------------------------------------------------
#  1.8.0: connection check and the quick Windows file check (both read-only)
#  Run in the background; the Check this PC loading box shows progress.
# ---------------------------------------------------------------------
function Show-HealthTaskLoading([string]$Text) {
    Show-View 'ViewHealth'
    (N 'HealthLoadingText').Text = $Text
    (N 'HealthLoadingSub').Text = ''
    (N 'HealthLoading').Visibility = 'Visible'
    $script:LogShown = $sync.Log.Count
}

function Hide-HealthTaskLoading {
    (N 'HealthLoading').Visibility = 'Collapsed'
    (N 'HealthLoadingText').Text = (Format-HealthScanProgress 1 12 'Checking system info')
}

function Start-NetCheck {
    if (Test-Busy) { return }
    Show-HealthTaskLoading 'Checking the connection: 20 pings each to your router and the internet. About a minute.'
    Start-Worker 'netcheck' $null 'netcheck'
}

function Start-RepairCheck {
    if (Test-Busy) { return }
    if (-not $script:IsAdmin) { Show-Info 'Windows system files' (Get-RepairNeedsAdminText); return }
    Open-GuiSession   # the log goes in this job's Reports folder
    Show-HealthTaskLoading 'Quick read-only check of Windows system files (DISM /CheckHealth). About a minute.'
    Start-Worker 'repaircheck' $null 'repaircheck'
}

function Start-AnalyzeStore {
    if (Test-Busy) { return }
    if (-not $script:IsAdmin) { Show-Info 'Reclaimable Windows files' ('Checking reclaimable Windows files needs administrator rights. ' + $global:TK.NeedsAdminHow); return }
    Show-HealthTaskLoading 'Checking reclaimable Windows files (DISM /AnalyzeComponentStore). Read-only, a few minutes.'
    Start-Worker 'analyzestore' $null 'analyzestore'
}

function Complete-AnalyzeStore($Result) {
    Hide-HealthTaskLoading
    if ($script:HealthSnap) {
        if ($null -eq $script:HealthSnap.PSObject.Properties['WinSpace'] -or -not $script:HealthSnap.WinSpace) {
            $script:HealthSnap | Add-Member -NotePropertyName WinSpace -NotePropertyValue ([pscustomobject]@{ ComponentStore = $Result; WindowsOld = $null; WindowsBt = $null; WindowsWs = $null; Reserved = $null; UpgradeInProgress = $false }) -Force
        } else {
            $script:HealthSnap.WinSpace.ComponentStore = $Result
        }
        Show-HealthResult $script:HealthSnap
    }
}

function Start-WinReEnable {
    if (Test-Busy) { return }
    if ((Get-Command Confirm-ChangesAllowed -ErrorAction SilentlyContinue) -and -not (Confirm-ChangesAllowed 'turn on Windows Recovery')) { return }
    if (-not $script:IsAdmin) { Show-Info 'Windows Recovery Environment' ('Turning Recovery on needs administrator rights. ' + $global:TK.NeedsAdminHow); return }
    Show-HealthTaskLoading 'Windows Recovery Environment (optional reagentc /enable). This toolkit never resizes disks.'
    Start-Worker 'winreenable' $null 'winreenable'
}

function Complete-WinReEnable($Result) {
    Hide-HealthTaskLoading
    $scan = $null
    if ($Result -and $null -ne $Result.PSObject.Properties['Scan']) { $scan = $Result.Scan }
    if ($script:HealthSnap -and $scan) {
        $script:HealthSnap | Add-Member -NotePropertyName WinRe -NotePropertyValue $scan -Force
        Show-HealthResult $script:HealthSnap
    }
}

function Start-DefenderScan {
    if (Test-Busy) { return }
    Show-HealthTaskLoading 'Microsoft Defender quick scan. This toolkit does not quarantine or remove anything itself.'
    Start-Worker 'defenderscan' $null 'defenderscan'
}

function Complete-DefenderScan($Result) {
    Hide-HealthTaskLoading
    if ($script:HealthSnap) {
        $av = $script:HealthSnap.Antivirus
        if ($av) { $av | Add-Member -NotePropertyName QuickScan -NotePropertyValue $Result -Force }
        else { $script:HealthSnap | Add-Member -NotePropertyName Antivirus -NotePropertyValue ([pscustomobject]@{ QuickScan = $Result }) -Force }
        Show-HealthResult $script:HealthSnap
    }
}

function Start-WifiReport {
    if (Test-Busy) { return }
    if (-not $script:IsAdmin) { Show-Info 'Wireless network report' ('Making the wireless network report needs administrator rights. ' + $global:TK.NeedsAdminHow); return }
    Show-HealthTaskLoading 'Making Windows'' wireless network report (netsh wlan show wlanreport). This does not reset the network.'
    Start-Worker 'wifireport' $null 'wifireport'
}

function Complete-WifiReport($Result) {
    Hide-HealthTaskLoading
    if ($script:HealthSnap -and $Result) {
        $script:HealthSnap | Add-Member -NotePropertyName WifiReport -NotePropertyValue $Result -Force
        Show-HealthResult $script:HealthSnap
    }
}

function Start-BatteryReport {
    if (Test-Busy) { return }
    if ($script:SelfTest) { return }
    if (-not $global:TK.Reports) { Show-Info 'Battery report' 'The Reports folder was not available, so the battery report was not made.'; return }
    Show-HealthTaskLoading 'Making Windows'' official battery report (powercfg /batteryreport). It is saved in the Reports folder only and is not opened or uploaded.'
    Start-Worker 'batteryreport' $null 'batteryreport'
}

function Complete-BatteryReport($Result) {
    Hide-HealthTaskLoading
    $msg = 'The battery report was not made.'
    if ($Result -and $Result.Message) { $msg = [string]$Result.Message }
    # Never open or upload the file.
    Show-Info 'Battery report' $msg
}

function Start-PrinterSpooler {
    if (Test-Busy) { return }
    if ($script:SelfTest) { return }
    if ((Get-Command Confirm-ChangesAllowed -ErrorAction SilentlyContinue) -and -not (Confirm-ChangesAllowed 'restart the Print Spooler')) { return }
    if (-not $script:IsAdmin) { Show-Info 'Print Spooler' ('Restarting the Print Spooler needs administrator rights. ' + $global:TK.NeedsAdminHow); return }
    $r = Show-ToolDialog 'Restart Print Spooler?' (Get-SpoolerRestartConfirmQuestion) @(@{ Text = 'Cancel'; Value = 'no'; Kind = 'outline' }, @{ Text = 'Restart spooler'; Value = 'yes'; Kind = 'red' })
    if ($r -ne 'yes') { return }
    Show-HealthTaskLoading 'Restarting the Print Spooler. This does not remove any printer.'
    Start-Worker 'printerspooler' $null 'printerspooler'
}

function Start-PrinterQueueClear {
    if (Test-Busy) { return }
    if ($script:SelfTest) { return }
    if ((Get-Command Confirm-ChangesAllowed -ErrorAction SilentlyContinue) -and -not (Confirm-ChangesAllowed 'clear the print queue')) { return }
    if (-not $script:IsAdmin) { Show-Info 'Print queue' ('Clearing the print queue needs administrator rights. ' + $global:TK.NeedsAdminHow); return }
    $qs = @(Get-PrintQueueClearConfirmQuestions)
    $r1 = Show-ToolDialog 'Clear the print queue?' $qs[0] @(@{ Text = 'Cancel'; Value = 'no'; Kind = 'outline' }, @{ Text = 'Continue'; Value = 'yes'; Kind = 'red' })
    if ($r1 -ne 'yes') { return }
    $r2 = Show-ToolDialog 'Clear the print queue?' $qs[1] @(@{ Text = 'Cancel'; Value = 'no'; Kind = 'outline' }, @{ Text = 'Clear the queue'; Value = 'yes'; Kind = 'red' })
    if ($r2 -ne 'yes') { return }
    Show-HealthTaskLoading 'Clearing the print queue. Waiting jobs will be cancelled and cannot be brought back. This does not remove any printer.'
    Start-Worker 'printerqueue' $null 'printerqueue'
}

function Complete-PrinterAction($Result, [string]$Title) {
    Hide-HealthTaskLoading
    $msg = 'The printer action did not return a result.'
    if ($Result -and $Result.Message) { $msg = [string]$Result.Message }
    Show-Info $Title $msg
    if ($script:HealthSnap -and (Get-Command Get-PrinterScan -ErrorAction SilentlyContinue)) {
        try {
            $scan = Get-PrinterScan
            $script:HealthSnap | Add-Member -NotePropertyName Printer -NotePropertyValue $scan -Force
            Show-HealthResult $script:HealthSnap
        } catch { }
    }
}

# Builds the result dialog (also used by the self-test with sample data).
function Show-ConnectionResult($C, [switch]$NoShow) {
    if (-not $C) { if (-not $NoShow) { Show-Info 'Connection check' 'The connection check did not return a result.' }; return }
    $v = $C.Verdict
    $sp = New-Object System.Windows.Controls.StackPanel
    $lv = Get-LevelLook $v.Level
    $chip = New-Object System.Windows.Controls.Border
    $chip.Background = (New-Brush $lv.Bg); $chip.CornerRadius = '9'; $chip.Padding = '8,2,9,2'; $chip.HorizontalAlignment = 'Left'; $chip.Margin = '0,0,0,8'
    $chip.Child = (New-TextBlock $lv.Text 10.5 $lv.Fg 'Bold')
    [void]$sp.Children.Add($chip)
    foreach ($l in @(Get-ConnectionLines $C)) {
        $t = New-TextBlock $l 12.5 '#30353F'; $t.Margin = '0,0,0,4'
        [void]$sp.Children.Add($t)
    }
    $note = New-TextBlock 'Read-only: nothing was changed. One check is a snapshot; if games lag only at certain times, run it again then.' 11.5 '#8A8F9C'
    $note.Margin = '0,6,0,0'
    [void]$sp.Children.Add($note)
    $text = $v.Headline
    if (@($v.Lines).Count -gt 0) { $text += ([Environment]::NewLine + [Environment]::NewLine + (@($v.Lines) -join ' ')) }
    $btns = @(
        @{ Text = 'Open Network troubleshooter settings'; Value = 'open:ms-settings:troubleshoot'; Kind = 'outline' },
        @{ Text = 'Open Get Help'; Value = 'open:ms-contact-support:'; Kind = 'outline' },
        @{ Text = 'Close'; Value = 'ok'; Kind = 'red' }
    )
    if ($NoShow) { return (Show-ToolDialog 'Connection check' $text $btns $sp 620 -NoShow) }
    $r = Show-ToolDialog 'Connection check' $text $btns $sp 620
    if ([string]$r -like 'open:*') { Invoke-CardAction ([string]$r) }
}

# 1.9.0: full grouped crash list (read-only).
function Show-CrashDetails($Scan, [switch]$NoShow) {
    $v = Get-CrashVerdict $Scan
    $sv = New-Object System.Windows.Controls.ScrollViewer
    $sv.MaxHeight = 420; $sv.VerticalScrollBarVisibility = 'Auto'
    $sp = New-Object System.Windows.Controls.StackPanel
    $sv.Content = $sp
    $lv = Get-LevelLook $v.Level
    $chip = New-Object System.Windows.Controls.Border
    $chip.Background = (New-Brush $lv.Bg); $chip.CornerRadius = '9'; $chip.Padding = '8,2,9,2'; $chip.HorizontalAlignment = 'Left'; $chip.Margin = '0,0,0,8'
    $chip.Child = (New-TextBlock $lv.Text 10.5 $lv.Fg 'Bold')
    [void]$sp.Children.Add($chip)
    $apps = @(); if ($v.Groups) { $apps = @($v.Groups.Apps) }
    foreach ($l in @($v.Lines | Where-Object { $_ -notmatch '^Crashes and freezes by app: ' })) { $t = New-TextBlock $l 12.5 '#30353F'; $t.Margin = '0,0,0,6'; [void]$sp.Children.Add($t) }
    if ($apps.Count -gt 0) {
        $h = New-TextBlock 'By app (grouped by app and the file it failed in)' 12.5 '#1B1F2A' 'Bold'; $h.Margin = '0,4,0,4'; [void]$sp.Children.Add($h)
        foreach ($a in $apps) { $t = New-TextBlock (Get-AppCrashLine $a) 12 '#30353F'; $t.Margin = '0,0,0,3'; [void]$sp.Children.Add($t) }
    }
    $note = New-TextBlock $v.Sub 11.5 '#8A8F9C'; $note.Margin = '0,6,0,0'; [void]$sp.Children.Add($note)
    $btns = @(@{ Text = 'Close'; Value = 'ok'; Kind = 'red' })
    if ($NoShow) { return (Show-ToolDialog 'Crashes and freezes' '' $btns $sv 660 -NoShow) }
    [void](Show-ToolDialog 'Crashes and freezes' '' $btns $sv 660)
}

function Show-RepairCheckResult($R) {
    if (-not $R) { Show-Info 'Windows system files' 'The check did not return a result.'; return }
    if ($R.Status -eq 'needs-admin') { Show-Info 'Windows system files' (Get-RepairNeedsAdminText); return }
    $t = ([string]$R.Summary.Headline + ' ' + [string]$R.Summary.Text).Trim()
    if ($R.LogFile) { $t += ([Environment]::NewLine + [Environment]::NewLine + 'Full output: ' + $R.LogFile) }
    Show-Info 'Windows system files' $t
}

function Invoke-CardAction([string]$Action) {
    try {
        if ($Action -eq 'restart-admin') { Invoke-RestartAsAdmin; return }
        if ($Action -eq 'go-clean') { if (-not (Test-Busy)) { Show-CleanPicker }; return }
        if ($Action -match '^apply:(restore-on|usb-suspend-off|mouse-accel-off|fast-startup-off)$') {
            $spec = [pscustomobject]@{ Title = ''; Label = ''; Action = $Action; Kind = 'red'; WhatHappens = ''; SafeBatch = $true; Irreversible = $false; NeedsRestart = $false; NeedsAdmin = $false }
            $row = Invoke-SimpleSafeApply $spec
            if ($row) { try { Add-SessionFix $row } catch { } }
            return
        }

        if ($Action -eq 'confirm-restart') { [void](Confirm-AndRestartComputer); return }
        if ($Action -eq 'check-updates') { Start-UpdateCheck; return }
        if ($Action -eq 'space-list') { Show-SpaceDialog; return }
        if ($Action -eq 'space-measure') { Start-SpaceMeasure; return }
        if ($Action -eq 'review-startup') { Start-Cleanup @('startup') 'STARTUP APPS'; return }
        if ($Action -eq 'xmp') { Show-XmpGuide; return }
        if ($Action -eq 'gpupref') { Start-GpuPrefScan; return }
        if ($Action -eq 'appdata') { Start-AppDataScan; return }
        if ($Action -eq 'netcheck') { Start-NetCheck; return }
        if ($Action -eq 'repaircheck') { Start-RepairCheck; return }
        if ($Action -eq 'analyze-store') { Start-AnalyzeStore; return }
        if ($Action -eq 'winre-enable') { Start-WinReEnable; return }
        if ($Action -eq 'defender-scan') { Start-DefenderScan; return }
        if ($Action -eq 'wifi-report') { Start-WifiReport; return }
        if ($Action -eq 'battery-report') { Start-BatteryReport; return }
        if ($Action -eq 'printer-spooler') { Start-PrinterSpooler; return }
        if ($Action -eq 'printer-queue') { Start-PrinterQueueClear; return }
        if ($Action -eq 'crash-details') { Show-CrashDetails $script:HealthSnap.Crashes; return }
        if ($Action -eq 'onedrive-folder') { try { Open-OneDriveFolder } catch { Show-Info 'Could not open it' ([string]$_.Exception.Message) }; return }
        if ($Action -eq 'reliability') { try { Start-Process -FilePath 'perfmon.exe' -ArgumentList '/rel' } catch { Show-Info 'Could not open it' 'Windows could not open Reliability Monitor.' }; return }
        if ($Action -like 'fix:*') { Start-GamingFix @($Action.Substring(4)); return }
        if ($Action -like 'open:*') {
            $target = $Action.Substring(5)
            try { Start-Process $target } catch { Show-Info 'Could not open it' ('Windows could not open: ' + $target) }
            return
        }
    } catch { Show-Info 'Something went wrong' ([string]$_.Exception.Message) }
}

# ---------------------------------------------------------------------
#  2.7.0: resume prompt (never automatic) and compare two saved checks
# ---------------------------------------------------------------------
function Start-CleanupFromHome($Keys, [string]$Eyebrow, [string]$Extra = '') {
    if (Test-Busy) { return }
    $cand = $null
    try { $cand = Find-UnfinishedJob $global:TK.Reports $env:COMPUTERNAME $global:TK.Version } catch { }
    if ($cand -and $cand.Kind -eq 'match') {
        $v = Show-ToolDialog 'A cleanup did not finish' ((Get-ResumePromptText $cand) + [Environment]::NewLine + [Environment]::NewLine + 'Or start a new job, which leaves the unfinished folder alone.') @(
            @{ Text = 'Start a new job'; Value = 'new'; Kind = 'outline' },
            @{ Text = 'Continue the cleanup'; Value = 'go'; Kind = 'red' }
        )
        if ($v -eq 'go') {
            $ck = @($cand.State.Keys)
            if ($ck.Count -eq 0) { $ck = @($Keys) }
            Start-Cleanup $ck 'SAFE CLEANUP (CONTINUE)' $cand.Dir -Resume
            return
        }
        if ($v -ne 'new') { return }
    } elseif ($cand -and $cand.Kind -ne 'match') {
        Show-Info 'New job' $cand.Note
    }
    if (Confirm-CleanupStart $(if ($Eyebrow -match 'SPEED') { 'Start the cleanup?' } else { 'Run the full safe cleanup?' }) $Extra) {
        Start-Cleanup $Keys $Eyebrow
    }
}

function Offer-UnfinishedCleanup {
    if ($script:SelfTest) { return }
    $cand = $null
    try { $cand = Find-UnfinishedJob $global:TK.Reports $env:COMPUTERNAME $global:TK.Version } catch { }
    if (-not $cand) { return }
    if ($cand.Kind -ne 'match') {
        Show-Info 'New job' $cand.Note
        return
    }
    $v = Show-ToolDialog 'A cleanup did not finish' (Get-ResumePromptText $cand) @(
        @{ Text = 'Not now'; Value = 'later'; Kind = 'outline' },
        @{ Text = 'Continue the cleanup'; Value = 'go'; Kind = 'red' }
    )
    if ($v -eq 'go') {
        $ck = @($cand.State.Keys)
        if ($ck.Count -eq 0) { $ck = @($script:QuickKeys) }
        Start-Cleanup $ck 'SAFE CLEANUP (CONTINUE)' $cand.Dir -Resume
    }
}

function Start-SpaceMeasure {
    if (Test-Busy) { return }
    if (-not $script:HealthSnap) { Show-Info 'Space report' 'Run Check this PC first.'; return }
    if (-not $global:TK.Session) { Open-GuiSession }
    (N 'HealthLoading').Visibility = 'Visible'
    (N 'HealthLoadingText').Text = 'Measuring where the space goes. This may take a minute on a PC with lots of files. Counts that stop early are marked as estimates.'
    (N 'HealthLoadingSub').Text = ''
    Start-Worker 'spacemeasure' $null 'spacemeasure'
}

function Finish-SpaceMeasure($Space) {
    (N 'HealthLoading').Visibility = 'Collapsed'
    if (-not $script:HealthSnap) { return }
    $script:HealthSnap.Space = $Space
    Show-HealthResult $script:HealthSnap
}

function Show-CompareChecks([switch]$NoShow) {
    $items = @()
    try { $items = @(Get-SavedCheckItems $global:TK.Reports $env:COMPUTERNAME) } catch { }
    if ($items.Count -lt 2 -and -not $NoShow) {
        Show-Info 'Compare saved checks' 'You need two saved checks to compare. Run Check this PC, then run it again later. Reports stay in the Reports folder, and you can delete a Check this PC report from this window.'
        if ($items.Count -eq 1) { }
        return $null
    }
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Margin = '0,4,0,0'
    $lead = New-TextBlock 'Pick two saved checks from this PC. The page uses the same hiding rules as the shareable summary. It does not invent a score, and items skipped on the quick check are not treated as measured. Only Check this PC reports can be deleted here (cleanup before/after stays with the job so Undo still works).' 13 '#5B6170'
    $lead.TextWrapping = 'Wrap'
    $lead.Margin = '0,0,0,10'
    [void]$sp.Children.Add($lead)
    $boxes = New-Object System.Collections.ArrayList
    foreach ($it in $items) {
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Content = [string]$it.Label
        $cb.Tag = $it
        $cb.Margin = '0,3,0,3'
        $cb.FontSize = 13
        [void]$boxes.Add($cb)
        [void]$sp.Children.Add($cb)
    }
    if ($items.Count -eq 0) {
        [void]$sp.Children.Add((New-TextBlock 'No saved checks were found in the Reports folder.' 13 '#5B6170'))
    }
    $btns = @(
        @{ Text = 'Close'; Value = 'close'; Kind = 'outline' },
        @{ Text = 'Delete selected Check this PC report'; Value = 'delete'; Kind = 'outline' },
        @{ Text = 'Compare the two ticked checks'; Value = 'compare'; Kind = 'red' }
    )
    $sv = New-Object System.Windows.Controls.ScrollViewer
    $sv.MaxHeight = 360; $sv.VerticalScrollBarVisibility = 'Auto'
    $sv.Content = $sp
    $v = Show-ToolDialog 'Compare saved checks' '' $btns $sv 640 -NoShow:$NoShow
    if ($NoShow) { return @{ Root = $sv; Boxes = $boxes; Result = $v; Items = $items } }
    if ($v -eq 'delete') {
        $picked = @($boxes | Where-Object { $_.IsChecked } | ForEach-Object { $_.Tag })
        if ($picked.Count -ne 1) { Show-Info 'Delete a saved check' 'Tick one Check this PC report to delete.'; return }
        $one = $picked[0]
        if (-not $one.CanDelete) { Show-Info 'Cannot delete this one' 'Only a Check this PC report can be deleted here. Cleanup reports stay with the job folder so Undo still works.'; return }
        $ok = Show-ToolDialog 'Delete this saved check?' ('This removes the Check this PC report saved as: ' + $one.Label + '. Cleanup job files are not deleted.') @(
            @{ Text = 'Cancel'; Value = 'no'; Kind = 'outline' },
            @{ Text = 'Delete it'; Value = 'go'; Kind = 'red' }
        )
        if ($ok -eq 'go') {
            $r = Remove-SavedCheckItem $one
            Show-Info $(if ($r.Ok) { 'Deleted' } else { 'Not deleted' }) $r.Message
        }
        return
    }
    if ($v -ne 'compare') { return }
    $picked = @($boxes | Where-Object { $_.IsChecked } | ForEach-Object { $_.Tag })
    if ($picked.Count -ne 2) { Show-Info 'Pick two checks' 'Tick exactly two saved checks to compare.'; return }
    try {
        $outDir = $global:TK.Session
        if (-not $outDir) { $outDir = $global:TK.Reports }
        $html = New-TwoCheckComparison $picked[0].Snapshot $picked[1].Snapshot $outDir
        if ($html -and (Test-Path -LiteralPath $html)) { Start-Process $html }
    } catch { Show-Info 'Could not compare' (([string]$_.Exception.Message) -split "`r?`n")[0] }
}

function Start-RetryOrContinue {
    if (Test-Busy) { return }
    $dir = $script:ResumeJobDir
    if (-not $dir) { $dir = $global:TK.Session }
    if ($script:RetryIsContinue) {
        $keys = $script:ResumeKeys
        if (-not $keys -or $keys.Count -eq 0) { $keys = $script:QuickKeys }
        Start-Cleanup $keys 'SAFE CLEANUP (CONTINUE)' $dir -Resume
        return
    }
    $keys = @($script:RetryKeys)
    if ($keys.Count -eq 0) { Show-Info 'Nothing to retry' 'There are no failed steps to retry.'; return }
    # Keep after-report if it was in the original job, so the before/after page can be rebuilt.
    if ($script:ResumeKeys -and ($script:ResumeKeys -contains 'after') -and ($keys -notcontains 'after')) { $keys += 'after' }
    Start-Cleanup $keys 'RETRY FAILED STEPS' $dir -Resume -RetryFailed
}

# ---------------------------------------------------------------------
#  Wire up
# ---------------------------------------------------------------------
$script:QuickKeys = @('before', 'restore', 'temp', 'browser', 'shaders', 'crash', 'recycle', 'startup', 'after')
(N 'BtnStart').Add_Click({ Start-CleanupFromHome $script:QuickKeys 'SAFE CLEANUP' })
(N 'HealthShare').Add_Click({ if (-not (Test-Busy)) { [void](Show-ShareSummary) } })
(N 'HealthCompare').Add_Click({ if (-not (Test-Busy)) { Show-CompareChecks } })
(N 'HealthCompareLast').Add_Click({ if (-not (Test-Busy)) { Show-CompareWithLastCheck } })
(N 'HealthDetailed').Add_Click({ Set-HealthDetailed ([bool](N 'HealthDetailed').IsChecked) })
(N 'HealthStart').Add_Click({ Start-CleanupFromHome $script:QuickKeys 'SAFE CLEANUP' })
(N 'TileCheck').Add_Click({ Start-HealthCheck })
$script:SessionFixes = New-Object System.Collections.ArrayList
$script:SimpleSafeBatch = @()
$script:HealthFilterText = ''

function Add-SessionFix($Row) {
    if ($null -eq $script:SessionFixes) { $script:SessionFixes = New-Object System.Collections.ArrayList }
    if ($Row) { [void]$script:SessionFixes.Add($Row) }
}

function Get-SessionFixUndoId([string]$Title) {
    try {
        $hit = @($script:SessionFixes | Where-Object { $_ -and [string]$_.Title -eq $Title -and $_.UndoId -and (@('done', 'mocked', 'already') -contains [string]$_.Status) -and -not $_.Undone }) | Select-Object -Last 1
        if ($hit) { return [string]$hit.UndoId }
    } catch { }
    return $null
}

function Mark-SessionFixUndone([string]$Id) {
    foreach ($r in @($script:SessionFixes)) {
        if ($r -and [string]$r.UndoId -eq $Id) {
            try { $r | Add-Member -NotePropertyName Undone -NotePropertyValue $true -Force } catch { }
        }
    }
}

function Invoke-SimpleSafeApply($Spec) {
    if (-not $Spec) { return $null }
    $title = [string]$Spec.Title
    if ((Get-Command Test-IsNeverTouchChangeBlocked -ErrorAction SilentlyContinue) -and (Test-IsNeverTouchChangeBlocked 'apply') -and -not $script:SelfTest) {
        return [pscustomobject]@{ Title = $title; Status = 'blocked'; UndoId = ''; NeedsRestart = $false; Action = [string]$Spec.Action; Undone = $false }
    }
    if (Test-IsToolkitApplyBlocked) {
        return [pscustomobject]@{ Title = $title; Status = 'mocked'; UndoId = 'selftest'; NeedsRestart = [bool]$Spec.NeedsRestart; Action = [string]$Spec.Action; Undone = $false }
    }
    $status = 'failed'
    try {
        switch ([string]$Spec.Action) {
            'apply:restore-on' { $status = [string](Enable-RestoreProtection -SkipPrompt) }
            'apply:usb-suspend-off' { $status = [string](Set-UsbSuspendOff -SkipPrompt) }
            'apply:fast-startup-off' { $status = [string](Set-FastStartupOff -SkipPrompt) }
            'apply:mouse-accel-off' {
                $e = Set-MouseAccelOff
                if ($e) { $status = 'done' } else { $status = 'already' }
            }
            default { $status = 'failed' }
        }
    } catch { $status = 'failed' }
    if ($status -eq 'done') { }
    elseif ($status -eq 'already') { }
    elseif ($status -eq 'needs-admin') { }
    else { }
    $undo = $null
    if ($status -eq 'done') {
        try { $ent = Get-LatestUndoEntry; if ($ent -and $ent.Id) { $undo = [string]$ent.Id } } catch { }
    }
    return [pscustomobject]@{ Title = $title; Status = $status; UndoId = $undo; NeedsRestart = [bool]$Spec.NeedsRestart; Action = [string]$Spec.Action; Undone = $false }
}

function Invoke-SimpleNeedAction($Spec, $Box = $null) {
    if (-not $Spec -or -not $Spec.Action) { return }
    $ticked = $false
    try { if ($Box -and $Box.PSObject.Properties['IsChecked']) { $ticked = [bool]$Box.IsChecked } } catch { }
    try {
        if ((Get-Command Test-SimpleCanApply -ErrorAction SilentlyContinue) -and -not (Test-SimpleCanApply $Spec $ticked)) {
            [void](Show-ToolDialog 'Tick this first' 'Tick this item if you want to apply it. Nothing is pre-ticked, and nothing runs until it is ticked and you confirm.' @(@{ Text = 'OK'; Value = 'ok'; Kind = 'red' }))
            return
        }
    } catch { }
    $title = [string]$Spec.Label
    if (-not $title) { $title = 'Do this?' }
    if ($Spec.Title) { $title = ($title + ' - ' + $Spec.Title) }
    $body = [string]$Spec.WhatHappens
    if (-not $body) { $body = 'You will be asked to confirm before anything is changed.' }
    $r = Show-ToolDialog $title $body @(@{ Text = 'Cancel'; Value = 'no'; Kind = 'outline' }, @{ Text = [string]$Spec.Label; Value = 'yes'; Kind = 'red' })
    if ($r -ne 'yes') { return }
    if ((Get-Command Confirm-ChangesAllowed -ErrorAction SilentlyContinue) -and -not (Confirm-ChangesAllowed ([string]$Spec.Label))) { return }
    if ($Spec.Irreversible) {
        $r2 = Show-ToolDialog 'This cannot be undone' ($body + ' This cannot be undone. Continue?') @(@{ Text = 'Go back'; Value = 'no'; Kind = 'outline' }, @{ Text = 'Continue'; Value = 'yes'; Kind = 'red' })
        if ($r2 -ne 'yes') { return }
    }
    if ([string]$Spec.Action -match '^apply:') {
        $row = Invoke-SimpleSafeApply $Spec
        if ($row) {
            Add-SessionFix $row
            if ($script:HealthSnap) {
                try { Show-HealthResult $script:HealthSnap } catch { }
                try { Show-View 'ViewSimple' } catch { }
            }
        }
        return
    }
    Invoke-CardAction ([string]$Spec.Action)
}

function Get-SimpleTickedFixItems {
    $out = New-Object System.Collections.ArrayList
    foreach ($it in @($script:SimpleFixTicks)) {
        if (-not $it) { continue }
        $on = $false
        try { if ($it.Box -and [bool]$it.Box.IsChecked) { $on = $true } } catch { }
        if ($on) { [void]$out.Add($it) }
    }
    return @($out)
}

function Start-SimpleFixAll {
    if (Test-Busy) { return }
    $ticked = @()
    try { $ticked = @(Get-SimpleTickedFixItems) } catch { $ticked = @() }
    if ($ticked.Count -lt 1) {
        [void](Show-ToolDialog 'Tick the items you want' 'Nothing is pre-ticked. Tick the items you want to apply, then try again. Settings can be undone; deletions and uninstalls cannot.' @(@{ Text = 'OK'; Value = 'ok'; Kind = 'red' }))
        return
    }
    $items = @($ticked | Where-Object { $_.Spec -and $_.Spec.SafeBatch -and -not $_.Spec.Irreversible })
    if ($items.Count -lt 1) {
        [void](Show-ToolDialog 'Apply these one at a time' 'The ticked items need their own confirm step. Use the button on each row after you tick it.' @(@{ Text = 'OK'; Value = 'ok'; Kind = 'red' }))
        return
    }
    if ((Get-Command Confirm-ChangesAllowed -ErrorAction SilentlyContinue) -and -not (Confirm-ChangesAllowed 'apply Simple fixes')) { return }
    try { Capture-FixBeforeSnap } catch { }
    $names = @($items | ForEach-Object { [string]$_.Spec.Title })
    $body = 'This will apply these ticked, low-risk, undoable settings: ' + ($names -join ', ') + '. Deletes and other risky steps are not included. Continue?'
    $r = Show-ToolDialog 'Apply ticked fixes?' $body @(@{ Text = 'Cancel'; Value = 'no'; Kind = 'outline' }, @{ Text = 'Apply ticked fixes'; Value = 'yes'; Kind = 'red' })
    if ($r -ne 'yes') { return }
    try {
        if (Get-Command Add-VisitLogChoices -ErrorAction SilentlyContinue) {
            $off = @($script:SimpleFixTicks | ForEach-Object { [string]$_.Spec.Title } | Where-Object { $_ })
            $tic = @($items | ForEach-Object { [string]$_.Spec.Title } | Where-Object { $_ })
            [void](Add-VisitLogChoices -Kind 'simple' -Offered $off -Ticked $tic)
        }
    } catch { }
    $results = New-Object System.Collections.ArrayList
    foreach ($it in $items) {
        $row = Invoke-SimpleSafeApply $it.Spec
        if ($row) { [void]$results.Add($row); Add-SessionFix $row }
    }
    Show-SimpleFixResults $results
}

function Show-SimpleFixResults($Results) {
    $title = Format-SimpleFixResultsText $Results
    try { (N 'FixResultsTitle').Text = $title } catch { }
    try { (N 'FixResultsBody').Text = 'Items fixed in this session can be undone with the Undo link. Restart only happens if you choose Restart now and confirm.' } catch { }
    $list = $null
    try { $list = N 'FixResultsList' } catch { }
    if ($list) {
        $list.Children.Clear()
        foreach ($row in @($Results)) {
            $sp = New-Object System.Windows.Controls.StackPanel
            $sp.Orientation = 'Horizontal'
            $sp.Margin = '0,0,0,8'
            $tb = New-Object System.Windows.Controls.TextBlock
            $st = [string]$row.Status
            $tb.Text = ([string]$row.Title + ' - ' + $st)
            $tb.VerticalAlignment = 'Center'
            $tb.Margin = '0,0,12,0'
            [void]$sp.Children.Add($tb)
            if ($row.UndoId -and $st -match 'done|mocked|already' -and -not $row.Undone) {
                $ub = New-Object System.Windows.Controls.Button
                $ub.Content = 'Undo'
                $ub.Tag = [string]$row.UndoId
                $ub.Padding = '0,0'
                try { $ub.Style = $script:win.FindResource('LinkBtn') } catch { }
                try { Set-ControlAccessibleName $ub ('Undo ' + [string]$row.Title) } catch { }
                $ub.Add_Click({ try { Start-SessionUndoOne ([string]$this.Tag) } catch { } }.GetNewClosure())
                [void]$sp.Children.Add($ub)
            }
            [void]$list.Children.Add($sp)
        }
    }
    $needR = @($Results | Where-Object { $_ -and $_.NeedsRestart -and (@('done', 'mocked', 'already') -contains [string]$_.Status) }).Count
    try {
        $rb = N 'FixResultsRestart'
        if ($rb) { $rb.Visibility = $(if ($needR -gt 0) { 'Visible' } else { 'Collapsed' }) }
    } catch { }
    try {
        $acts = @()
        foreach ($row in @($Results)) {
            if (-not $row) { continue }
            $acts += [pscustomobject]@{
                What = [string]$row.Title
                HowToUndo = $(if ($row.UndoId) { 'Use Undo on this results screen, or Undo on the Home screen.' } else { 'This item may already have been set, or could not be changed.' })
            }
        }
        $wrong = @()
        foreach ($row in @($Results)) { if ($row -and $row.Title) { $wrong += ('Needed a fix: ' + [string]$row.Title) } }
        $sheet = Save-CurrentFixItSheet 'simple' $wrong $acts
        $ol = N 'FixResultsOneLine'
        $txt = ''
        try { $txt = [string]$script:LastFixOneLine } catch { }
        if ($ol) {
            if ($txt) { $ol.Text = $txt; $ol.Visibility = 'Visible' } else { $ol.Visibility = 'Collapsed' }
        }
        Show-FixItSheetButtons $sheet
    } catch { }
    Show-View 'ViewFixResults'
}

function Start-SessionUndoOne([string]$Id) {
    if (-not $Id) { return }
    if (Test-Busy) { return }
    if ((Get-Command Confirm-ChangesAllowed -ErrorAction SilentlyContinue) -and -not (Confirm-ChangesAllowed 'undo a change')) { return }
    if (Test-IsToolkitApplyBlocked) {
        Mark-SessionFixUndone $Id
        if ($script:HealthSnap) {
            try { Show-HealthResult $script:HealthSnap } catch { }
            try { Show-View 'ViewSimple' } catch { }
        }
        return
    }
    $hit = $null
    try {
        if ($global:TK.UndoFile) {
            $hit = @(@(Read-Json $global:TK.UndoFile) | Where-Object { $_ -and $_.Id -eq $Id -and -not $_.Reverted }) | Select-Object -First 1
        }
    } catch { }
    $label = $Id
    if ($hit -and $hit.Label) { $label = [string]$hit.Label }
    $r = Show-ToolDialog 'Undo this change?' ('This reverses: ' + $label + '. Restart the PC afterwards so some settings fully revert.') @(@{ Text = 'Cancel'; Value = 'no'; Kind = 'outline' }, @{ Text = 'Undo this'; Value = 'yes'; Kind = 'red' })
    if ($r -ne 'yes') { return }
    $script:UndoSessionBefore = $sync.Session
    $script:UndoLogStart = $sync.Log.Count
    Start-Worker 'undoids' @($Id) 'undosession'
}

function Complete-SessionUndo {
    try { if ($null -ne $script:UndoSessionBefore) { $sync.Session = $script:UndoSessionBefore } } catch { }
    try { $ids = @($sync.Result) } catch { $ids = @() }
    foreach ($id in @($ids)) { Mark-SessionFixUndone ([string]$id) }
    try {
        if ($script:HealthSnap) { Show-HealthResult $script:HealthSnap }
        if (Test-IsUiTabSimple) { Show-View 'ViewSimple' }
    } catch { }
    $msg = 'Change undone.'
    try {
        if ($sync.Result) { $msg = ('Undone: ' + ((@($sync.Result) -join ', ') -replace ' -> ', (' ' + [char]0x2192 + ' ')) + '.') }
    } catch { }
    try { Show-Info 'Change undone' $msg } catch { }
}


# ---------------------------------------------------------------------
#  3.5.0: Simple surfaces, fix-it sheet buttons, USB repair-drive banner
# ---------------------------------------------------------------------
function Show-RepairDriveBanner {
    $st = $null
    try { $st = Get-RepairDriveStatus } catch { $st = $null }
    $banner = $null; $text = $null; $btn = $null
    try { $banner = N 'RepairDriveBanner' } catch { }
    try { $text = N 'RepairDriveBannerText' } catch { }
    try { $btn = N 'RepairDriveAllow' } catch { }
    # 3.8.0: never-touch problem or Smart App Control first; both show even when not on USB.
    $extra = @()
    try { $ntp = Get-NeverTouchBlockedText; if ($ntp) { $extra += $ntp } } catch { }
    try { $sac = Get-SmartAppControlMessage; if ($sac) { $extra += $sac } } catch { }
    $script:BannerExtraText = ($extra -join '  ')
    if (-not $st -or -not $st.FromRemovable) {
        if ($extra.Count -gt 0) {
            if ($text) { $text.Text = ($extra -join [Environment]::NewLine) }
            if ($banner) { $banner.Visibility = 'Visible' }
            if ($btn) { $btn.Visibility = 'Collapsed'; $btn.IsEnabled = $false }
        } elseif ($banner) { $banner.Visibility = 'Collapsed' }
        return $st
    }
    if ($text) { $text.Text = ((@($extra) + @([string]$st.Banner)) -join [Environment]::NewLine) }
    if ($banner) { $banner.Visibility = 'Visible' }
    if ($btn) {
        $btn.Content = $(if ($st.AllowLabel) { [string]$st.AllowLabel } else { 'Allow changes on this PC' })
        $btn.Visibility = $(if ($st.ReadOnly) { 'Visible' } else { 'Collapsed' })
        $btn.IsEnabled = [bool]$st.ReadOnly
    }
    try {
        $letter = ''
        try { if ($global:TK.Root -and $global:TK.Root.Length -ge 2) { $letter = $global:TK.Root.Substring(0, 2) } } catch { }
        $mode = $(if ($st.ReadOnly) { 'Read-only' } else { 'Changes allowed' })
        $script:ChipIdle = (('Running from USB ' + $letter).Trim() + ' ' + [char]0x00B7 + ' ' + $mode)
        if (N 'ChipText') { (N 'ChipText').Text = $script:ChipIdle }
    } catch { }
    return $st
}

function Confirm-ChangesAllowed([string]$What = '') {
    # 3.8.0: an unreadable never-touch file blocks every change except Undo and restart.
    if ((Get-Command Test-IsNeverTouchChangeBlocked -ErrorAction SilentlyContinue) -and (Test-IsNeverTouchChangeBlocked $What)) {
        try { if ($script:SelfTest) { return $false } } catch { }
        Show-Info 'Changes are blocked' (Get-NeverTouchBlockedText)
        return $false
    }
    if (-not (Get-Command Test-IsRepairDriveReadOnly -ErrorAction SilentlyContinue)) { return $true }
    if (-not (Test-IsRepairDriveReadOnly)) { return $true }
    try { if ($script:SelfTest) { return $false } } catch { }
    $body = ''
    try { $st = Get-RepairDriveStatus; $body = [string]$st.Banner } catch { }
    if (-not $body) { $body = [string]$global:TK.RepairDriveBannerText }
    if ($What) { $body = $body + [Environment]::NewLine + [Environment]::NewLine + 'You asked to: ' + $What + '.' }
    $label = 'Allow changes on this PC'
    try { if ($global:TK.RepairDriveAllowLabel) { $label = [string]$global:TK.RepairDriveAllowLabel } } catch { }
    $r = Show-ToolDialog $label $body @(@{ Text = 'Keep read-only'; Value = 'no'; Kind = 'outline' }, @{ Text = $label; Value = 'yes'; Kind = 'red' })
    if ($r -eq 'yes') {
        Set-RepairDriveAllowChanges $true
        try { [void](Show-RepairDriveBanner) } catch { }
        return $true
    }
    return $false
}

function Save-CurrentFixItSheet([string]$Kind, $Wrong = @(), $Actions = $null) {
    $before = $null; $after = $null
    try { $before = $script:FixBeforeSnap } catch { }
    try { $after = $script:HealthSnap } catch { }
    if (-not $after) { $after = $before }
    if (-not $global:TK.Session) {
        try { Open-GuiSession } catch { }
    }
    $path = $null
    try { $path = New-FixItSheet -Kind $Kind -Before $before -After $after -Actions $Actions -Wrong $Wrong } catch { $path = $null }
    $script:LastFixItPath = $path
    try {
        if (Get-Command Get-FixItOneLine -ErrorAction SilentlyContinue) {
            $script:LastFixOneLine = Get-FixItOneLine $before $after
        }
    } catch { }
    return $path
}

function Show-FixItSheetButtons([string]$Path) {
    $view = $null; $copy = $null
    try { $view = N 'FixResultsViewSheet' } catch { }
    try { $copy = N 'FixResultsCopyDesktop' } catch { }
    $ok = ($Path -and (Test-Path -LiteralPath $Path))
    if ($view) { $view.Visibility = $(if ($ok) { 'Visible' } else { 'Collapsed' }) }
    if ($copy) { $copy.Visibility = $(if ($ok) { 'Visible' } else { 'Collapsed' }) }
    if ($ok -and $copy -and $copy.IsChecked -and -not $script:SelfTest) {
        try { [void](Copy-FixItSheetToDesktop $Path) } catch { }
    }
}

function Show-SimpleAfterScanExtras {
    $cmp = $null; $line = $null; $rc = $null
    try { $cmp = N 'SimpleCompareLast' } catch { }
    try { $line = N 'SimpleFixLine' } catch { }
    try { $rc = N 'SimpleVisitReceipt' } catch { }
    # 3.8.0: "Since last time" shows when there is any earlier saved check.
    $hasPrev = $false
    try {
        if ($script:HealthSnap -and (Get-Command Get-CompareWithLastResult -ErrorAction SilentlyContinue)) {
            $ex = ''
            try { if ($global:TK.Session) { $ex = [string]$global:TK.Session } } catch { }
            $cn = ''
            try { $cn = [string]$script:HealthSnap.ComputerName } catch { }
            if (-not $cn) { $cn = [string]$env:COMPUTERNAME }
            $rep = ''
            try { $rep = [string]$global:TK.Reports } catch { }
            $r = Get-CompareWithLastResult $script:HealthSnap $rep $cn $ex
            $hasPrev = [bool]$r.Ok
        }
    } catch { $hasPrev = $false }
    if ($cmp) { $cmp.Visibility = $(if ($hasPrev) { 'Visible' } else { 'Collapsed' }) }
    $txt = ''
    try { $txt = [string]$script:LastFixOneLine } catch { }
    if ($line) {
        if ($txt) { $line.Text = $txt; $line.Visibility = 'Visible'; $line.Tag = 'fixitline' }
        else { $line.Visibility = 'Collapsed' }
    }
    # The visit report is always available after a check: it is built on demand.
    if ($rc) { $rc.Visibility = $(if ($script:HealthSnap -or $script:LastFixItPath) { 'Visible' } else { 'Collapsed' }) }
}

function Capture-FixBeforeSnap {
    try { $script:FixBeforeSnap = $script:HealthSnap } catch { $script:FixBeforeSnap = $null }
}

function Confirm-AndRestartComputer {
    if ((Get-Command Confirm-ChangesAllowed -ErrorAction SilentlyContinue) -and -not (Confirm-ChangesAllowed 'restart this PC')) { return 'blocked' }
    if (Test-IsToolkitApplyBlocked) { return 'mocked' }
    $r = Show-ToolDialog 'Restart this PC?' 'Windows will restart now. Save your work first. This toolkit will not restart unless you choose Restart now.' @(@{ Text = 'Cancel'; Value = 'no'; Kind = 'outline' }, @{ Text = 'Restart now'; Value = 'yes'; Kind = 'red' })
    if ($r -ne 'yes') { return 'later' }
    $exe = Join-Path $env:SystemRoot 'System32\shutdown.exe'
    Start-Process -FilePath $exe -ArgumentList @('/r', '/t', '0')
    return 'restarted'
}

(N 'SimpleCheckBtn').Add_Click({ Start-HealthCheck })
(N 'SimpleCheckAgain').Add_Click({ Start-HealthCheck })
(N 'SimpleShare').Add_Click({ if (-not (Test-Busy)) { [void](Show-ShareSummary) } })
try { (N 'SimpleCompareLast').Add_Click({ if (-not (Test-Busy)) { Show-SinceLastTimeUi } }) } catch { }
try { (N 'SimpleVisitReceipt').Add_Click({ Show-VisitReceiptUi }) } catch { }
try { (N 'HomeTechTools').Add_Click({ Show-TechToolsUi }) } catch { }
try { (N 'HomeProtected').Add_Click({ Show-ProtectedOnThisPcUi }) } catch { }
try { (N 'TileBackup').Add_Click({ Show-BackupFirstUi }) } catch { }
try { (N 'FixResultsViewSheet').Add_Click({ if ($script:LastFixItPath) { try { Start-Process $script:LastFixItPath } catch { } } }) } catch { }
try { (N 'FixResultsCopyDesktop').Add_Checked({ if ($script:LastFixItPath -and -not $script:SelfTest) { try { [void](Copy-FixItSheetToDesktop $script:LastFixItPath) } catch { } } }) } catch { }
try { (N 'RepairDriveAllow').Add_Click({
    if (Confirm-ChangesAllowed 'allow changes on this PC') { try { [void](Show-RepairDriveBanner) } catch { } }
}) } catch { }
(N 'SimpleGoodToggle').Add_Click({ Toggle-SimpleGroup 'good' })
(N 'SimpleOtherToggle').Add_Click({ Toggle-SimpleGroup 'other' })
(N 'TabSimple').Add_Click({ Switch-UiTab 'simple' })
(N 'TabAdvanced').Add_Click({ Switch-UiTab 'advanced' })
(N 'SimpleRestartAdmin').Add_Click({ Invoke-RestartAsAdmin })
try { (N 'SimpleFixAll').Add_Click({ Start-SimpleFixAll }) } catch { }
try { (N 'FixResultsLater').Add_Click({ if ($script:HealthSnap) { try { Show-HealthResult $script:HealthSnap } catch { } }; Show-View 'ViewSimple' }) } catch { }
try { (N 'FixResultsRestart').Add_Click({ [void](Confirm-AndRestartComputer) }) } catch { }
try {
    $fb = N 'HealthFilterBox'
    if ($fb) {
        Set-ControlAccessibleName $fb 'Filter cards'
        $fb.Add_TextChanged({
            try { $script:HealthFilterText = [string](N 'HealthFilterBox').Text } catch { }
            if ($script:HealthSnap) { try { Show-HealthResult $script:HealthSnap } catch { } }
        })
    }
} catch { }


function Show-VisitReceiptUi {
    if (Test-Busy) { return }
    # 3.8.0: one visit report. Rebuilt each time so it includes the latest check and changes.
    $p = $null
    try { $p = New-FixItSheet -Kind 'visit' -After $script:HealthSnap } catch { $p = $null }
    if (-not $p -or -not (Test-Path -LiteralPath $p)) { try { $p = Find-VisitReportPath } catch { $p = $null } }
    if ($p -and (Test-Path -LiteralPath $p)) {
        $script:LastFixItPath = $p
        if ($script:SelfTest) { return }
        try { Start-Process $p } catch { Show-Info 'Visit report' 'The visit report was saved, but it could not be opened.' }
    } else { Show-Info 'Visit report' 'No visit report is available yet. Run Check my PC first.' }
}

function Show-SinceLastTimeUi {
    if (Test-Busy) { return }
    $p = $null
    try { $p = Save-SinceLastTimeReport '' $script:HealthSnap } catch { $p = $null }
    if (-not $p -or -not (Test-Path -LiteralPath $p)) { Show-Info 'Since last time' 'No saved checks were found on this PC.'; return }
    $script:LastTrendPath = $p
    if ($script:SelfTest) { return }
    try { Start-Process $p } catch { Show-Info 'Since last time' 'The page was saved, but it could not be opened.' }
}
function Show-HealthTrendUi { Show-SinceLastTimeUi }
function Show-CompareWithLastCheck { Show-SinceLastTimeUi }

function Show-TechHandoffUi {
    if (Test-Busy) { return }
    if (-not $global:TK.Session) { try { Open-GuiSession } catch { } }
    $p = $null
    try { $p = Save-TechHandoff $script:HealthSnap } catch { $p = $null }
    if (-not $p -or -not (Test-Path -LiteralPath $p)) { Show-Info 'Tech handoff' 'The tech handoff page could not be written.'; return }
    $script:LastHandoffPath = $p
    if ($script:SelfTest) { return }
    try { Start-Process $p } catch { Show-Info 'Tech handoff' ('Saved: ' + $p) }
}

function Show-ProtectedOnThisPcUi {
    if (Test-Busy) { return }
    $lines = @()
    try { $lines = @(Get-ProtectedOnThisPcLines) } catch { $lines = @('The protected list could not be read.') }
    $text = ($lines -join [Environment]::NewLine)
    $script:LastProtectedText = $text
    if ($script:SelfTest) { return }
    Show-Info 'Protected on this PC' $text
}

function Get-TechToolsChoices {
    return @(
        @{ Text = 'Visit report'; Value = 'visit'; Sub = 'One page: what was checked, changed, skipped and undone.' },
        @{ Text = 'Since last time'; Value = 'since'; Sub = 'What changed since the last saved check, plus the saved-check list.' },
        @{ Text = 'Tech handoff page'; Value = 'handoff'; Sub = 'This PC in short, what needs attention, what to tell the customer.' },
        @{ Text = 'Back up files first'; Value = 'backup'; Sub = 'Copy Desktop, Documents and Pictures to a USB drive. Copy only.' },
        @{ Text = 'Protected on this PC'; Value = 'protected'; Sub = 'Built-in protections, the current wallpaper and never-touch.txt.' },
        @{ Text = 'Copy never-touch from a USB stick'; Value = 'nevertouch'; Sub = 'Shows the new lines first. Existing lines are kept.' }
    )
}

function Show-TechToolsUi {
    if (Test-Busy) { return }
    $panel = New-Object System.Windows.Controls.StackPanel
    $d = $null
    $d = Show-ToolDialog 'Tech tools' 'For the technician. Pick one.' @(@{ Text = 'Close'; Value = 'close'; Kind = 'outline' }) $panel 560 -NoShow
    foreach ($c in @(Get-TechToolsChoices)) {
        $b = New-Object System.Windows.Controls.Button
        try { $b.Style = $d.FindResource('LinkBtn') } catch { }
        $b.HorizontalAlignment = 'Left'
        $b.Margin = '0,6,0,0'
        $b.Content = [string]$c.Text
        $b.Tag = [string]$c.Value
        $b.ToolTip = [string]$c.Sub
        try { [System.Windows.Automation.AutomationProperties]::SetName($b, [string]$c.Text) } catch { }
        $b.Add_Click({ param($s, $e) $w = [System.Windows.Window]::GetWindow($s); $w.Tag = $s.Tag; $w.Close() })
        [void]$panel.Children.Add($b)
        $t = New-Object System.Windows.Controls.TextBlock
        $t.Text = [string]$c.Sub; $t.TextWrapping = 'Wrap'; $t.FontSize = 12; $t.Margin = '0,0,0,2'
        try { $t.Foreground = (New-Brush '#5B6170') } catch { }
        [void]$panel.Children.Add($t)
    }
    if ($script:SelfTest) { $script:TechToolsDialog = $d; return }
    try { if ($script:win.IsVisible) { $d.Owner = $script:win } } catch { }
    [void]$d.ShowDialog()
    switch ([string]$d.Tag) {
        'visit'      { Show-VisitReceiptUi }
        'since'      { Show-SinceLastTimeUi }
        'handoff'    { Show-TechHandoffUi }
        'backup'     { Show-BackupFirstUi }
        'protected'  { Show-ProtectedOnThisPcUi }
        'nevertouch' { Show-NeverTouchPackUi }
    }
}

function Show-NeverTouchPackUi {
    if (Test-Busy) { return }
    $sources = @()
    try { $sources = @(Get-NeverTouchPackSources) } catch { $sources = @() }
    if ($sources.Count -lt 1) { Show-Info 'Never-touch pack' 'No never-touch.txt was found on a USB stick or another local drive. Plug in a USB stick that has one, then try again.'; return }
    $src = [string]$sources[0].Path
    $dest = ''
    try { if (Get-Command Get-NeverTouchFilePath -ErrorAction SilentlyContinue) { $dest = Get-NeverTouchFilePath } } catch { }
    if (-not $dest -or $dest -notmatch '(?i)\.txt$') { $dest = Join-Path ([string]$global:TK.Root) 'never-touch.txt' }
    $pv = Get-NeverTouchMergePreview $src $dest
    if (-not $pv.Ok) { Show-Info 'Never-touch pack' ([string]$pv.Message); return }
    if (@($pv.Lines).Count -eq 0) { Show-Info 'Never-touch pack' ([string]$pv.Message); return }
    $nl = [Environment]::NewLine
    $shown = @($pv.Lines | Select-Object -First 20)
    $more = @($pv.Lines).Count - $shown.Count
    $body = 'From: ' + $src + $(if ($sources[0].Removable) { ' (USB stick)' } else { ' (local drive)' }) + $nl + 'Into: ' + $dest + $nl + $nl + 'These lines would be added:' + $nl + (($shown | ForEach-Object { '    ' + [string]$_ }) -join $nl) + $(if ($more -gt 0) { $nl + '    ...and ' + $more + ' more' } else { '' }) + $nl + $nl + 'Existing lines are kept. Nothing is removed.'
    $script:LastNeverTouchPreview = $body
    if ($script:SelfTest) { return }
    $v = Show-ToolDialog 'Add these never-touch lines?' $body @(@{ Text = 'Cancel'; Value = 'no'; Kind = 'outline' }, @{ Text = 'Add these lines'; Value = 'yes'; Kind = 'red' })
    if ($v -ne 'yes') { return }
    $r = Copy-NeverTouchFromUsb $src $dest -Confirmed
    Show-Info 'Never-touch pack' $(if ($r) { [string]$r.Message } else { 'The never-touch file was not changed.' })
    try { [void](Show-RepairDriveBanner) } catch { }
}

# 3.8.0: Back up files first. Nothing is pre-ticked. Preview (robocopy /L)
# and the copy both run in the background worker so the window stays usable.
function New-BackupFirstPicker {
    $panel = New-Object System.Windows.Controls.StackPanel
    $targets = @(Get-BackupFirstTargets)
    $combo = New-Object System.Windows.Controls.ComboBox
    $combo.Margin = '0,0,0,10'
    foreach ($t in $targets) {
        $it = New-Object System.Windows.Controls.ComboBoxItem
        $it.Content = ([string]$t.Root + ' ' + [string]$t.Label + ' (' + [string]$t.FileSystem + ', ' + (Format-Bytes ([double]$t.FreeBytes)) + ' free)').Trim()
        $it.Tag = [string]$t.Root
        [void]$combo.Items.Add($it)
    }
    try { [System.Windows.Automation.AutomationProperties]::SetName($combo, 'USB drive to copy to') } catch { }
    [void]$panel.Children.Add($combo)
    $boxes = @()
    foreach ($f in @(Get-BackupFirstFolders)) {
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.IsChecked = $false
        $cb.Margin = '0,4,0,0'
        $cb.Tag = [string]$f.Name
        $cb.IsEnabled = [bool]$f.Exists
        $cb.Content = ([string]$f.Name + ': ' + [string]$f.Path + $(if ($f.InOneDrive) { ' (OneDrive: cloud-only files are skipped)' } else { '' }) + $(if (-not $f.Exists) { ' (not found)' } else { '' }))
        [void]$panel.Children.Add($cb)
        $boxes += $cb
    }
    return [pscustomobject]@{ Panel = $panel; Combo = $combo; Boxes = $boxes; Targets = $targets }
}

function Show-BackupFirstUi {
    if (Test-Busy) { return }
    $pk = New-BackupFirstPicker
    $script:BackupFirstPicker = $pk
    if (@($pk.Targets).Count -eq 0) {
        if ($script:SelfTest) { return }
        Show-Info 'Back up files first' 'No USB drive was found. Plug one in and try again.'
        return
    }
    if ($script:SelfTest) { return }
    $body = 'Copies the folders you tick to a USB drive, into "' + [string]$global:TK.BackupFirstFolderName + '\' + [string]$env:COMPUTERNAME + '\<date>". Copy only: nothing on this PC is moved or deleted, and files already on the stick are not overwritten. A preview and a free-space check run first.'
    $v = Show-ToolDialog 'Back up files first' $body @(@{ Text = 'Cancel'; Value = 'no'; Kind = 'outline' }, @{ Text = 'Preview'; Value = 'yes'; Kind = 'red' }) $pk.Panel 600
    if ($v -ne 'yes') { return }
    $root = ''
    try { if ($pk.Combo.SelectedItem) { $root = [string]$pk.Combo.SelectedItem.Tag } } catch { }
    $names = @($pk.Boxes | Where-Object { $_.IsChecked } | ForEach-Object { [string]$_.Tag })
    if (-not $root) { Show-Info 'Back up files first' 'Pick the USB drive to copy to first.'; return }
    if ($names.Count -eq 0) { Show-Info 'Back up files first' 'Nothing is ticked. Tick the folders to copy first.'; return }
    Show-HealthTaskLoading 'Working out what would be copied (robocopy preview, nothing is copied yet)...'
    Start-Worker 'backuppreview' @{ Names = $names; Root = $root } 'backuppreview'
}

function Complete-BackupPreview($Pv) {
    Hide-HealthTaskLoading
    if (-not $Pv) { Show-Info 'Back up files first' 'The preview did not return a result. Nothing was copied.'; return }
    $nl = [Environment]::NewLine
    $lines = @()
    foreach ($it in @($Pv.Items)) { $lines += ('    ' + [string]$it.Name + ': ' + [string]$it.Files + ' files, ' + (Format-Bytes ([double]$it.Bytes))) }
    $body = ([string]$Pv.Message)
    if ($lines.Count -gt 0) { $body = $body + $nl + $nl + ($lines -join $nl) }
    if (@($Pv.Warnings).Count -gt 0) { $body = $body + $nl + $nl + ((@($Pv.Warnings) | ForEach-Object { '- ' + [string]$_ }) -join $nl) }
    if (-not $Pv.Ok) { Show-Info 'Back up files first' $body; return }
    $v = Show-ToolDialog 'Copy these files now?' $body @(@{ Text = 'Cancel'; Value = 'no'; Kind = 'outline' }, @{ Text = 'Copy now'; Value = 'yes'; Kind = 'red' }) $null 600
    if ($v -ne 'yes') { return }
    Show-HealthTaskLoading 'Copying files to the USB drive. Keep it plugged in. Nothing on this PC is moved or deleted.'
    Start-Worker 'backupfirst' $Pv 'backupfirst'
}

function Complete-BackupFirst($R) {
    Hide-HealthTaskLoading
    $msg = 'The copy did not return a result.'
    if ($R -and $R.Message) { $msg = [string]$R.Message }
    Show-Info 'Back up files first' $msg
}

(N 'TileClean').Add_Click({ if (-not (Test-Busy)) { Show-CleanPicker } })
(N 'TileGaming').Add_Click({ Start-GamingCheck })
(N 'TileUndo').Add_Click({ if (-not (Test-Busy)) { Show-UndoView } })
(N 'TileUninstall').Add_Click({ if (-not (Test-Busy)) { Show-UninstallView } })
(N 'UninstallAppData').Add_Click({ Start-AppDataScan })
(N 'UninstallSearch').Add_TextChanged({ if ($null -ne $script:AppList) { Update-UninstallList } })
(N 'UninstallFilter').Add_SelectionChanged({ if ($null -ne $script:AppList) { Update-UninstallList } })
(N 'UninstallGo').Add_Click({
    $picked = @(Get-PickedApps)
    if ($picked.Count -eq 0) { Show-Info 'Nothing selected' 'Tick at least one app to uninstall.'; return }
    if (-not (Test-Busy) -and (Show-UninstallConfirm $picked) -eq 'go') { Start-Uninstall $picked }
})
(N 'ProgSkip').Add_Click({
    if (-not $script:Job -or $script:Mode -ne 'uninstall') { return }
    $sync.SkipCurrent = $true
    (N 'ProgStatus').Text = 'Skipping this app. Its window may stay open; you can close it yourself.'
})
foreach ($b in @('CleanBack', 'HealthBack', 'GamingBack', 'UninstallBack', 'UndoBack', 'DoneHome')) { (N $b).Add_Click({ if (-not $script:Job) { Show-HomeOrLast } else { Show-Info 'Still working' 'Please wait for the current task to finish.' } }) }
(N 'CleanGo').Add_Click({
    $script:PendingVisitOffered = @($script:CleanBoxes | ForEach-Object { [string]$_.Tag })
    $picked = @($script:CleanBoxes | Where-Object { $_.IsChecked } | ForEach-Object { [string]$_.Tag })
    $script:PendingVisitTicked = @($picked)
    $work = @($picked | Where-Object { $_ -ne 'reports' })
    if ($work.Count -eq 0) { Show-Info 'Nothing selected' 'Select at least one item to clean.'; return }
    $keys = @('restore') + $work
    if ($picked -contains 'reports') { $keys += @('before', 'after') }
    $ordered = @(Get-QuickJobStepDefs | ForEach-Object { $_.Key } | Where-Object { $keys -contains $_ })
    $extra = ''
    if ($ordered -contains 'updates') { $extra = 'You ticked Windows Update leftovers. That step can take 5 to 20 minutes. You will get one more confirm before the slow DISM part. You can stop after the current step.' }
    if ($ordered -contains 'repair') { $extra = (($extra + ' ') + 'You ticked Repair Windows system files. It takes 10 to 30 minutes or more (DISM, then System File Checker) and can''t be stopped part-way; Stop waits until it finishes. Keep the PC on and plugged in.').Trim() }
    if (-not (Test-Busy)) { Start-CleanupFromHome $ordered 'CLEAN & SPEED UP' $extra }
})
(N 'GamingApply').Add_Click({ Start-GamingFix $script:SafeFixes })
(N 'UndoJobs').Add_SelectionChanged({ Update-UndoList })
(N 'UndoGo').Add_Click({ Start-Undo })
(N 'UndoRestore').Add_Click({ try { Start-Process (Join-Path $env:SystemRoot 'System32\rstrui.exe') } catch { Show-Info 'Could not open it' 'System Restore did not open on this PC.' } })
(N 'ProgStop').Add_Click({
    if (-not $script:Job) { return }
    $sync.Abort = $true
    (N 'ProgStop').IsEnabled = $false
    if ($script:Mode -eq 'uninstall') { (N 'ProgStatus').Text = 'Stopping after this app...' } else { (N 'ProgStatus').Text = 'Stopping after this step...' }
})
(N 'DoneCopyDesktop').Add_Checked({ if ($script:DonePage) { Start-CopyReportToDesktop $script:DonePage } })
(N 'DoneOpenPage').Add_Click({ if ($script:DonePage) { try { Start-Process $script:DonePage } catch { } } })
(N 'DoneRetry').Add_Click({ Start-RetryOrContinue })
(N 'DoneOpenFolder').Add_Click({ if ($script:DoneFolderPath) { try { Start-Process explorer.exe -ArgumentList ('"' + $script:DoneFolderPath + '"') } catch { } } })
#  Text size and accessible names (must be defined before first use).
function Apply-UiTextScale {
    if (-not $script:win) { return }
    if (-not $script:FontBase) { $script:FontBase = @{} }
    if (-not $script:MinBase) { $script:MinBase = @{} }
    $scale = 1.0
    if (Get-Command Get-TextScale -ErrorAction SilentlyContinue) { try { $scale = [double](Get-TextScale) } catch { $scale = 1.0 } }
    if ($scale -le 0) { $scale = 1.0 }
    $script:TextScale = $scale
    $plan = Get-UiLayoutPlan 1.0 $scale
    try { $script:win.FontSize = $plan.FontSize } catch { }
    try { $script:win.MinWidth = $plan.MinWidth; $script:win.MinHeight = $plan.MinHeight } catch { }
    try {
        if ($script:win.Width -lt $plan.MinWidth) { $script:win.Width = $plan.MinWidth }
        if ($script:win.Height -lt $plan.MinHeight) { $script:win.Height = $plan.MinHeight }
    } catch { }
    try { $script:win.UpdateLayout() } catch { }
    $setOne = {
        param($o)
        if (-not $o) { return }
        try {
            $fp = $null
            if ($o -is [System.Windows.Controls.TextBlock]) { $fp = [System.Windows.Controls.TextBlock]::FontSizeProperty }
            elseif ($o -is [System.Windows.Controls.Control]) { $fp = [System.Windows.Controls.Control]::FontSizeProperty }
            elseif ($o -is [System.Windows.Controls.TextBox]) { $fp = [System.Windows.Controls.TextBox]::FontSizeProperty }
            elseif ($o -is [System.Windows.Controls.AccessText]) { $fp = [System.Windows.Controls.AccessText]::FontSizeProperty }
            elseif ($o -is [System.Windows.Documents.TextElement]) { $fp = [System.Windows.Documents.TextElement]::FontSizeProperty }
            else { return }
            # Only scale a local FontSize. Inherited text follows the parent/window size,
            # so capturing a computed inherited value would multiply the scale twice.
            if ($o.ReadLocalValue($fp) -eq [System.Windows.DependencyProperty]::UnsetValue) { return }
            $fs = [double]$o.FontSize
            if ($fs -le 0 -or $fs -ne $fs) { return }
            if (-not $script:FontBase.ContainsKey($o)) { $script:FontBase[$o] = $fs }
            $o.FontSize = [double]$script:FontBase[$o] * $scale
        } catch { }
        try {
            if ($o -is [System.Windows.FrameworkElement]) {
                if (-not $script:MinBase.ContainsKey($o)) { $script:MinBase[$o] = @{} }
                $mins = $script:MinBase[$o]
                foreach ($item in @(@([System.Windows.FrameworkElement]::MinHeightProperty, 'MinHeight'), @([System.Windows.FrameworkElement]::MinWidthProperty, 'MinWidth'))) {
                    $dp = $item[0]; $name = [string]$item[1]
                    if ($o.ReadLocalValue($dp) -eq [System.Windows.DependencyProperty]::UnsetValue) { continue }
                    $cur = [double]$o.GetValue($dp)
                    if ($cur -le 0 -or $cur -ne $cur) { continue }
                    if (-not $mins.ContainsKey($name)) { $mins[$name] = $cur }
                    $o.SetValue($dp, [double]($mins[$name] * $scale))
                }
            }
        } catch { }
    }
    $seen = New-Object 'System.Collections.Generic.HashSet[object]'
    $walk = $null
    $walk = {
        param($o)
        if (-not $o) { return }
        try { if (-not $seen.Add($o)) { return } } catch { return }
        & $setOne $o
        try {
            foreach ($ch in [System.Windows.LogicalTreeHelper]::GetChildren($o)) { & $walk $ch }
        } catch { }
        try {
            if ($o -is [System.Windows.DependencyObject]) {
                $n = [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($o)
                for ($i = 0; $i -lt $n; $i++) { & $walk ([System.Windows.Media.VisualTreeHelper]::GetChild($o, $i)) }
            }
        } catch { }
    }
    & $walk $script:win
}

function Set-ControlAccessibleName($El, [string]$Name) {
    if (-not $El -or -not $Name) { return }
    try { [System.Windows.Automation.AutomationProperties]::SetName($El, $Name) } catch { }
}

foreach ($bn in @('CleanBack', 'HealthBack', 'GamingBack', 'UninstallBack', 'UndoBack', 'DoneHome')) {
    Set-ControlAccessibleName (N $bn) $(if ($bn -eq 'DoneHome') { 'Done' } else { 'Back' })
}
Set-ControlAccessibleName (N 'TextSizeBox') 'Larger text'
Set-ControlAccessibleName (N 'BtnStart') 'Run the full safe cleanup in one go'
Set-ControlAccessibleName (N 'TileCheck') 'Detailed check'
try { Set-ControlAccessibleName (N 'SimpleCheckBtn') 'Check my PC' } catch { }
try { Set-ControlAccessibleName (N 'SimpleShare') 'Share summary' } catch { }
try { Set-ControlAccessibleName (N 'TabSimple') 'Simple' } catch { }
try { Set-ControlAccessibleName (N 'TabAdvanced') 'Advanced' } catch { }
Set-ControlAccessibleName (N 'TileClean') 'Clean and speed up'
Set-ControlAccessibleName (N 'TileGaming') 'Gaming boost'
Set-ControlAccessibleName (N 'TileUninstall') 'Uninstall apps'
Set-ControlAccessibleName (N 'TileUndo') 'Undo changes'
try { (N 'TextSizeBox').IsChecked = ((Get-TextSizeMode) -eq $global:TK.TextSizeLarger) } catch { }
try { Show-LimitedModeHome } catch { }
try {
    $rab = N 'HomeRestartAdmin'
    if ($rab) {
        $rab.Add_Click({ [void](Invoke-RestartAsAdmin) })
    }
} catch { }
function Show-FirstRunNotes {
    $st = $null
    try { $st = Get-FirstRunStatus } catch { return }
    $script:FirstRun = $st
    try {
        $el = N 'HomeFirstRunNote'
        if ($el) {
            $txt = ''
            if (Get-Command Get-FirstRunStatusText -ErrorAction SilentlyContinue) { $txt = Get-FirstRunStatusText $st }
            if ($txt) { $el.Text = $txt; $el.Visibility = 'Visible' } else { $el.Visibility = 'Collapsed' }
        }
    } catch { }
    if ($st -and $st.FromZip -and -not $script:SelfTest -and -not $script:FirstRunZipShown) {
        $script:FirstRunZipShown = $true
        $msg = @($st.Messages)[0]
        if (-not $msg) { $msg = 'Extract the whole toolkit folder first, then run Start.cmd or the app from the extracted folder. Nothing was changed.' }
        Show-Info 'Extract the toolkit first' $msg
    }
}
try { Show-FirstRunNotes } catch { }
try { [void](Show-RepairDriveBanner) } catch { }
try { Set-SimplePreviewVisible $true } catch { }
try { Show-LastUiTab } catch { Show-View 'ViewSimple' }
try {
    (N 'TextSizeBox').Add_Click({
        $mode = $global:TK.TextSizeDefault
        if ((N 'TextSizeBox').IsChecked) { $mode = $global:TK.TextSizeLarger }
        [void](Set-TextSizeMode $mode)
        Apply-UiTextScale
    })
} catch { }
try {
    $sf = $false
    try { if ((Get-ShowFineMode) -eq $global:TK.ShowFineOpen) { $sf = $true } } catch { }
    $script:HealthShowFine = $sf
    $box = N 'HealthShowFineBox'
    if ($box) {
        $box.IsChecked = $sf
        Set-ControlAccessibleName $box 'Keep the cards that look fine open'
        $box.Add_Click({
            $script:HealthShowFine = [bool](N 'HealthShowFineBox').IsChecked
            $mode = $global:TK.ShowFineQuiet
            if ($script:HealthShowFine) { $mode = $global:TK.ShowFineOpen }
            try { [void](Set-ShowFineMode $mode) } catch { }
            if ($script:HealthSnap) { try { Show-HealthResult $script:HealthSnap } catch { } }
        })
    }
} catch { }
try {
    $dm = N 'DarkModeBox'
    if ($dm) {
        $on = $false
        try { $on = [bool](Test-IsDarkModePreferred) } catch { }
        $dm.IsChecked = $on
        try { Set-ControlAccessibleName $dm 'Dark mode' } catch { }
        $dm.Add_Click({
            $want = $global:TK.DarkModeOff
            try { if ((N 'DarkModeBox').IsChecked) { $want = $global:TK.DarkModeOn } } catch { }
            try { [void](Set-DarkModePref $want) } catch { }
            try { Apply-UiTheme } catch { }
            try { Update-UiTabBar } catch { }
            if ($script:HealthSnap) {
                try { Show-HealthResult $script:HealthSnap } catch { }
                try { if (Test-IsUiTabSimple) { Show-View 'ViewSimple' } } catch { }
            }
        })
    }
} catch { }
try { Apply-UiTextScale } catch { }
try { Apply-UiTheme } catch { }
try {
    $hcHandler = [System.ComponentModel.PropertyChangedEventHandler]{
        param($changedBy, $e)
        if ($e.PropertyName -eq 'HighContrast') { try { Apply-UiTheme } catch { } }
    }
    [System.Windows.SystemParameters]::add_StaticPropertyChanged($hcHandler)
} catch { }


# Status chip: where it's running from
$script:ChipIdle = ('Ready ' + [char]0x00B7 + ' Works offline')
try {
    $di = New-Object System.IO.DriveInfo ($global:TK.Root.Substring(0, 1))
    if ($di.DriveType -eq 'Removable') {
        $script:ChipIdle = 'Running from USB ' + $global:TK.Root.Substring(0, 2) + ' ' + [char]0x00B7 + ' Works offline'
        (N 'StartSub').Text = 'Usually 5 to 10 minutes. Optional Windows Update leftovers can add 5 to 20 minutes. Keep the USB plugged in.'
        (N 'ProgLead').Text = 'Keep the USB plugged in and this window open. You''ll be asked before anything that can''t easily be undone.'
    } else {
        $script:ChipIdle = ('Running from this PC ' + [char]0x00B7 + ' Works offline')
        (N 'StartSub').Text = 'Usually 5 to 10 minutes. Optional Windows Update leftovers can add 5 to 20 minutes. Keep this window open.'
        (N 'ProgLead').Text = 'Keep this window open. You''ll be asked before anything that can''t easily be undone.'
    }
} catch { }
$script:ProgLeadDefault = (N 'ProgLead').Text
if ($env:COMPUTERNAME) { (N 'HomeEyebrow').Text = $env:COMPUTERNAME.ToUpper() }
try { [void](Show-RepairDriveBanner) } catch { }
(N 'ChipText').Text = $script:ChipIdle

$script:win.Add_Closing({ param($s, $e)
    if ($script:Job) {
        $r = Show-ToolDialog 'A task is still running' 'If you close now, the current step won''t finish. Nothing will break, but the task will be left incomplete. Close anyway?' @(@{ Text = 'Close anyway'; Value = 'yes'; Kind = 'outline' }, @{ Text = 'Keep working'; Value = 'no'; Kind = 'red' })
        if ($r -ne 'yes') { $e.Cancel = $true } else { $sync.Abort = $true }
    }
})

$script:Timer = New-Object System.Windows.Threading.DispatcherTimer
$script:Timer.Interval = [TimeSpan]::FromMilliseconds(250)
$script:Timer.Add_Tick({ try { Update-FromWorker } catch { } })

# ---------------------------------------------------------------------
#  Self-test: renders every screen to PNG, never shows a window, changes nothing.
# ---------------------------------------------------------------------
function Save-Render($Element, [string]$Path, [int]$W = 1040, [int]$H = 700) {
    try { Apply-UiTextScale } catch { }
    if ($W -eq 1040 -and $H -eq 700 -and $script:TextScale -and [double]$script:TextScale -gt 1.0 -and (Get-Command Get-UiLayoutPlan -ErrorAction SilentlyContinue)) {
        try {
            $plan = Get-UiLayoutPlan 1.0 ([double]$script:TextScale)
            $W = [int]$plan.WindowWidth
            $H = [int]$plan.WindowHeight
        } catch { }
    }
    $Element.Measure((New-Object System.Windows.Size $W, $H))
    $Element.Arrange((New-Object System.Windows.Rect 0, 0, $W, $H))
    $Element.UpdateLayout()
    $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap $W, $H, 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($Element)
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [System.IO.File]::Create($Path)
    try { $enc.Save($fs) } finally { $fs.Close() }
}

function Wait-WorkerSync([int]$Seconds) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while (-not $sync.Done -and $sw.Elapsed.TotalSeconds -lt $Seconds) { Start-Sleep -Milliseconds 200 }
    return [bool]$sync.Done
}

# Self-test bookkeeping: every check prints its own OK or SKIP line (or the run stops at a FAIL), and the
# end compares the expected list with what was printed, so a check can never go missing silently.
$script:StIds = @('window', 'icon', 'shortcut', 'sharp', 'gaming', 'health', 'detailview', 'quiet300', 'share', 'sharecopy', 'sharetime', 'share300', 'space', 'progress', 'done', 'gapmaths', 'gapnote', 'startpop', 'picker', 'undo', 'startup', 'realapps', 'uninstall', 'realviews', 'redraw', 'confirm', 'orphan', 'leftovers', 'v160', 'gpu', 'appdata', 'v180', 'storage', 'v190', 'v1100', 'v200', 'welcome', 'crashdlg', 'connection', 'picker200', 'pickermouse', 'pickertrim', 'hometiles', 'v220', 'undocentre', 'picker220', 'laptop220', 'v230', 'picker230', 'winre230', 'v240', 'picker240', 'smb240', 'v250', 'devices250', 'windowed250', 'v260', 'camera260', 'protect260', 'usability260', 'resume270', 'healthcap270', 'compare270', 'backup280', 'activation280', 'signin280', 'preview290', 'comparelast290', 'battery290', 'workplace290', 'contrast300', 'firstrun300', 'prefs310', 'report310', 'whatsnew310', 'admin310', 'simple311', 'labels320', 'fixall320', 'results320', 'progress320', 'undo320', 'dark320', 'advanced320', 'labels330', 'wording330', 'needs330', 'tempprofile330', 'backup340', 'folders340', 'updates340', 'limited340', 'simple350', 'gaming350', 'fixit350', 'usb350', 'checkup360', 'cleanup361', 'visit380', 'since380', 'handoff380', 'neverpack380', 'backup380', 'protected380', 'cards380', 'darkoff380', 'neverfail380')
$script:StSeen = [ordered]@{}
function Add-StResult([string]$Id, [string]$Kind, [string]$Msg) {
    if ($script:StIds -notcontains $Id) { throw ('Self-test check id not in the expected list: ' + $Id) }
    if ($script:StSeen.Contains($Id)) { throw ('Self-test check reported twice: ' + $Id) }
    $script:StSeen[$Id] = $Kind
    Write-Host ($(if ($Kind -eq 'OK') { 'OK   ' } else { 'SKIP ' }) + $Msg)
}
function St-Ok([string]$Id, [string]$Msg) { Add-StResult $Id 'OK' $Msg }
function St-Skip([string]$Id, [string]$Msg) { Add-StResult $Id 'SKIP' $Msg }
# Prints MISSING lines and the final count. Returns $true only when every expected check printed OK or SKIP.
function Write-StTotals([bool]$Failed) {
    $ok = @($script:StSeen.Values | Where-Object { $_ -eq 'OK' }).Count
    $sk = @($script:StSeen.Values | Where-Object { $_ -eq 'SKIP' }).Count
    $missing = @($script:StIds | Where-Object { -not $script:StSeen.Contains($_) })
    foreach ($m in $missing) { Write-Host ('MISSING ' + $m + $(if ($Failed) { ' (not reached: the self-test stopped at the FAIL above)' } else { ' (no OK or SKIP line was printed)' })) }
    Write-Host ('TOTAL expected ' + $script:StIds.Count + ' checks: OK ' + $ok + ', SKIP ' + $sk + ', FAIL ' + $(if ($Failed) { 1 } else { 0 }) + ', missing ' + $missing.Count)
    return ((-not $Failed) -and $missing.Count -eq 0 -and ($ok + $sk) -eq $script:StIds.Count)
}

$script:SelfTest = [bool]$SelfTest
if ($SelfTest) {
    $code = 0
    try {
        if (-not $SelfTestOut) { $SelfTestOut = Join-Path $env:TEMP 'pctk-gui-selftest' }
        New-Item -ItemType Directory -Path $SelfTestOut -Force | Out-Null
        $root = N 'Root'
        $sync.ReadOnly = $true
        $sync.Session = $SelfTestOut
        # 3.9.0 (self-test only): when the self-test runs in place from a USB repair drive,
        # relax the read-only repair-drive gate in memory for this run. Nothing is applied in
        # self-test ($sync.ReadOnly and Test-IsToolkitApplyBlocked mock every change); never saved.
        try { if (Test-IsRemovableToolkitRoot) { Set-RepairDriveAllowChanges $true; Write-Host 'NOTE self-test runs in place from a USB drive: read-only repair-drive mode is relaxed in memory for this self-test only.' } } catch { }
        Save-Render $root (Join-Path $SelfTestOut '01-home.png')
        St-Ok 'window' 'window + home screen'
        # Sharp-text check: no text may sit inside an element that has an Effect (that turns text into a blurry bitmap).
        $blurry = New-Object System.Collections.ArrayList
        $stack = New-Object System.Collections.Stack; $stack.Push($root)
        while ($stack.Count) {
            $el = $stack.Pop()
            if ($el -is [System.Windows.Controls.TextBlock] -and $el.Text) {
                $p = [System.Windows.Media.VisualTreeHelper]::GetParent($el)
                while ($p) { if ($p -is [System.Windows.UIElement] -and $p.Effect) { [void]$blurry.Add($el.Text); break }; $p = [System.Windows.Media.VisualTreeHelper]::GetParent($p) }
            }
            for ($i = 0; $i -lt [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($el); $i++) { $stack.Push([System.Windows.Media.VisualTreeHelper]::GetChild($el, $i)) }
        }
        if ($blurry.Count) { throw ('Text under an Effect (would be blurry): ' + ($blurry -join ' | ')) }
        if (-not $script:win.Icon) { throw 'Window icon (app.ico) did not load' }
        St-Ok 'icon' 'window icon (app.ico)'
        $lnkTest = Join-Path (Split-Path -Parent $PSScriptRoot) 'PC Tune-up Toolkit (no exe).lnk'
        if (Test-Path -LiteralPath $lnkTest) {
            Update-NoExeShortcut
            $chk = (New-Object -ComObject WScript.Shell).CreateShortcut($lnkTest)
            if ($chk.Arguments -notlike ('*"' + (Join-Path $PSScriptRoot 'Gui.ps1') + '"*') -or $chk.WorkingDirectory -ne (Split-Path -Parent $PSScriptRoot)) { throw ('No-exe shortcut not re-pointed: ' + $chk.Arguments) }
            St-Ok 'shortcut' ('no-exe shortcut re-pointed to: ' + $chk.WorkingDirectory + ' (icon ' + $chk.IconLocation + ')')
        } else { St-Skip 'shortcut' 'no-exe shortcut check: this copy has no "PC Tune-up Toolkit (no exe).lnk" (only the live Desktop and USB copies have one)' }
        St-Ok 'sharp' ('sharp text: no text under an Effect; DPI mode: ' + $script:DpiMode + '; text mode: ' + [System.Windows.Media.TextOptions]::GetTextFormattingMode($root))

        Show-View 'ViewGaming'
        Start-Worker 'gamingcheck' $null 'gamingcheck'
        if (-not (Wait-WorkerSync 90)) { throw 'Gaming check timed out' }
        if ($sync.Error) { throw ('Gaming check worker error: ' + $sync.Error) }
        $gc = $sync.Result
        Complete-Worker
        Show-GamingResult $gc
        Save-Json $gc (Join-Path $SelfTestOut 'gamingcheck.json')
        Save-Json @(Get-GamingCards $gc) (Join-Path $SelfTestOut 'gamingcards.json')
        Save-Render $root (Join-Path $SelfTestOut '04-gaming-check.png') 1040 900
        St-Ok 'gaming' 'gaming check (background worker)'

        if (-not $SkipHealth) {
            Show-View 'ViewHealth'
            (N 'HealthLoading').Visibility = 'Visible'
            Start-Worker 'health' $null 'health'
            if (-not (Wait-WorkerSync 300)) { throw 'Health check timed out' }
            if ($sync.Error) { throw ('Health worker error: ' + $sync.Error) }
            $hs = $sync.Result
            Complete-Worker
            Show-HealthResult $hs
            Save-Json @($hs.Health) (Join-Path $SelfTestOut 'health-rows.json')
            Save-Render $root (Join-Path $SelfTestOut '02-health-check.png') 1040 1200
            St-Ok 'health' 'health check (background worker)'
            # 2.2.0 batch 2: plain by default; "Show raw values" re-renders with raw values; unticking goes back to plain.
            $script:HealthSnap = $hs
            if ([bool](N 'HealthDetailed').IsChecked -or $script:HealthDetailed) { throw 'Show raw values must start unticked' }
            $dvWant = (@(Get-V220HealthCards $hs).Count + $(if (Get-Command Get-V230HealthCards -ErrorAction SilentlyContinue) { @(Get-V230HealthCards $hs).Count } else { 0 }) + $(if (Get-Command Get-V240HealthCards -ErrorAction SilentlyContinue) { @(Get-V240HealthCards $hs).Count } else { 0 }) + $(if (Get-Command Get-V250HealthCards -ErrorAction SilentlyContinue) { @(Get-V250HealthCards $hs).Count } else { 0 }) + $(if (Get-Command Get-V260HealthCards -ErrorAction SilentlyContinue) { @(Get-V260HealthCards $hs).Count } else { 0 }) + $(if (Get-Command Get-V280HealthCards -ErrorAction SilentlyContinue) { @(Get-V280HealthCards $hs).Count } else { 0 }) + $(if (Get-Command Get-V290HealthCards -ErrorAction SilentlyContinue) { @(Get-V290HealthCards $hs).Count } else { 0 }))
            $dvPlain = @(Get-UiTexts (N 'HealthCards') | Where-Object { $_ -match '^Raw values: |\nRaw values: ' }).Count
            Set-HealthDetailed $true
            $dvDet = @(Get-UiTexts (N 'HealthCards') | Where-Object { $_ -match '(^|\n)Raw values: ' }).Count
            if ($dvPlain -ne 0 -or $dvDet -ne $dvWant -or $dvWant -lt 1) { throw ('Detailed view: plain ' + $dvPlain + ', detailed ' + $dvDet + ', expected ' + $dvWant) }
            Save-Render $root (Join-Path $SelfTestOut '43-health-detailed.png') 1040 1200
            Set-HealthDetailed $false
            $dvBack = @(Get-UiTexts (N 'HealthCards') | Where-Object { $_ -match '(^|\n)Raw values: ' }).Count
            if ($dvBack -ne 0) { throw 'Detailed view did not go back to plain' }
            St-Ok 'detailview' ('plain by default; "Show raw values" adds raw values to ' + $dvWant + ' cards and goes back to plain when unticked (nothing saved)')
            # 3.0.0 quiet health view: Good cards stay behind the toggle; Unknown / not read / Info never fold in.
            $plantSplit = @(
                @{ Title = 'Unknown card'; Level = 'Unknown'; Text = 'not read on purpose' },
                @{ Title = 'Not read card'; Level = 'not read'; Text = 'still unknown' },
                @{ Title = 'Not checked card'; Level = 'Not checked'; Text = 'not checked' },
                @{ Title = 'Info card'; Level = 'Info'; Text = 'information only' },
                @{ Title = 'Look card'; Level = 'Look'; Text = 'worth a look' },
                @{ Title = 'Attention card'; Level = 'Attention'; Text = 'needs attention' },
                @{ Title = 'Good card'; Level = 'Good'; Text = 'this looks fine' },
                @{ Title = 'OK card'; Level = 'OK'; Text = 'also fine' }
            )
            $ps = Split-HealthCardsByFine $plantSplit
            $openTitles = @($ps.Open | ForEach-Object { [string]$_.Title })
            $fineTitles = @($ps.Fine | ForEach-Object { [string]$_.Title })
            foreach ($mustOpen in @('Unknown card', 'Not read card', 'Not checked card', 'Info card', 'Look card', 'Attention card')) {
                if ($openTitles -notcontains $mustOpen) { throw ('Quiet view folded "' + $mustOpen + '" into the looks-fine group') }
            }
            if ($fineTitles -contains 'Unknown card' -or $fineTitles -contains 'Not read card' -or $fineTitles -contains 'Not checked card' -or $fineTitles -contains 'Info card') {
                throw 'Unknown, not read or Info was placed in the looks-fine group'
            }
            if ($fineTitles -notcontains 'Good card' -or $openTitles -contains 'Good card') { throw 'Good cards must be the only ones in the looks-fine group' }
            $script:HealthShowFine = $false
            Show-HealthResult $hs
            $fp = $script:HealthFinePanel
            $tog = $script:HealthFineToggle
            if ($fp -and [string]$fp.Visibility -ne 'Collapsed') { throw 'Cards that look fine must be hidden by default' }
            if ($tog -and [string]$tog.Content -notmatch '^Show the \d+ cards? that look fine$') { throw ('Fine-cards toggle label is wrong: ' + $tog.Content) }
            $badFine = New-Object System.Collections.ArrayList
            $walkFine = $null
            $walkFine = {
                param($o)
                if (-not $o) { return }
                try {
                    if ($o.PSObject.Properties['CardTitle'] -and $o.Tag) {
                        if ((Get-GlanceKind ([string]$o.Tag)) -ne 'Good') { [void]$badFine.Add(([string]$o.CardTitle) + ' [' + [string]$o.Tag + ']') }
                    }
                } catch { }
                try { if ($o.PSObject.Properties['Children']) { foreach ($ch in @($o.Children)) { & $walkFine $ch } } } catch { }
                try { if ($o.PSObject.Properties['Child'] -and $o.Child) { & $walkFine $o.Child } } catch { }
                try { if ($o.PSObject.Properties['Content'] -and $o.Content -and $o.Content -isnot [string]) { & $walkFine $o.Content } } catch { }
            }
            if ($fp) { & $walkFine $fp }
            if ($badFine.Count -gt 0) { throw ('Looks-fine panel contained a problem or not-read card: ' + ($badFine -join ', ')) }
            if ($tog) {
                $script:HealthShowFine = $true
                Show-HealthResult $hs
                if ($script:HealthFinePanel -and [string]$script:HealthFinePanel.Visibility -eq 'Collapsed') { throw 'Show the cards that look fine did not open the panel' }
                Save-Render $root (Join-Path $SelfTestOut '56-health-fine.png') 1040 1200
                $script:HealthShowFine = $false
                Show-HealthResult $hs
            }
            St-Ok 'quiet300' 'quiet health view: Unknown, not read and Info stay open; Good cards stay behind "Show the N cards that look fine"'

            # 3.1.1 Simple view: default tab, counts match the health check, one row
            # per needs-attention item, collapsed passing group, share link.
            if ((Get-UiTab) -ne 'simple') { throw 'Simple must be the default tab when no ui-tab pref is saved' }
            if (-not (N 'TabSimple') -or -not (N 'TabAdvanced') -or -not (N 'ViewSimple') -or -not (N 'SimpleCheckBtn') -or -not (N 'SimpleReassure') -or -not (N 'SimpleShare') -or -not (N 'SimpleNeedsPanel') -or -not (N 'SimpleGoodToggle')) { throw 'Simple view controls are missing' }
            $simpleLabels = @(Get-UiTexts (N 'ViewSimple'))
            if (@($simpleLabels | Where-Object { $_ -eq 'Check my PC' }).Count -lt 1) { throw 'Check my PC button label is missing' }
            if ([string](N 'SimpleReassure').Text -notmatch 'tick') { throw 'Reassurance line is wrong' }
            Show-SimpleIdle
            Show-View 'ViewSimple'
            if ([string](N 'ViewSimple').Visibility -ne 'Visible') { throw 'Simple view did not become visible' }
            if ([string](N 'SimpleCheckBtn').Visibility -ne 'Visible') { throw 'Check my PC should be visible before a scan' }
            if ([string](N 'SimpleResults').Visibility -eq 'Visible') { throw 'Simple results should be hidden before a scan' }
            # 3.9.0-public: the preview of what Check my PC looks at (a list only, nothing to tick).
            if ([string](N 'SimplePreview').Visibility -ne 'Visible') { throw 'The Check my PC preview list should be visible before a scan' }
            $pvRows = @((N 'SimplePreviewList').Children | Where-Object { [string]$_.Tag -eq 'preview' })
            if ($pvRows.Count -ne @(Get-SimpleCheckPreview).Count -or $pvRows.Count -lt 1) { throw ('Preview list has ' + $pvRows.Count + ' rows, expected ' + @(Get-SimpleCheckPreview).Count) }
            if ([string](N 'SimplePreviewHead').Text -ne [string]$global:TK.SimpleCheckPreviewHead) { throw 'Preview heading is missing' }
            $pvKids = @((N 'SimplePreview').Children) + @((N 'SimplePreviewList').Children)
            if (@($pvKids | Where-Object { -not ($_ -is [System.Windows.Controls.TextBlock] -or $_ -is [System.Windows.Controls.StackPanel]) }).Count -ne 0) { throw 'The preview list must hold text only (no tick boxes or buttons)' }
            Save-Render $root (Join-Path $SelfTestOut '60-simple-before.png') 1040 900
            Show-SimpleLoadingState
            if ([string](N 'SimplePreview').Visibility -ne 'Collapsed') { throw 'The preview list should hide while the check runs' }
            $built = Get-HealthCheckCards $hs
            $sp = Split-SimpleHealthCards $built.Cards
            $ck = Get-SimpleCheckupSplit $built.Cards
            if ((@($built.Cards).Count) -ne ((@($sp.Needs).Count) + (@($sp.Good).Count) + (@($sp.Other).Count))) { throw 'Simple groups do not add up to the health-check card count' }
            if ((@($built.Cards).Count) -ne ((@($ck.Fix).Count) + (@($ck.Look).Count) + (@($ck.Fine).Count))) { throw 'Checkup groups do not add up to the health-check card count' }
            Show-HealthResult $hs
            Show-View 'ViewSimple'
            $needRows = @((N 'SimpleNeedsPanel').Children | Where-Object { [string]$_.Tag -eq 'need' }).Count
            if ($needRows -ne @($ck.Fix).Count) { throw ('Simple needs-fixing rows ' + $needRows + ' do not match checkup Fix count ' + @($ck.Fix).Count) }
            $needsHead = [string](N 'SimpleNeedsHead').Text
            if (@($ck.Fix).Count -gt 0) {
                if ($needsHead -ne 'Needs fixing') { throw ('Needs fixing heading is wrong: ' + $needsHead) }
            }
            $titleTxt = [string](N 'SimpleTitle').Text
            if ($titleTxt -ne [string]$ck.Verdict) { throw ('Simple verdict title is wrong: ' + $titleTxt) }
            if ($titleTxt -match '(?i)needs attention \(') { throw 'Scary issue count still shown as the title' }
            if (@($ck.Fine).Count -gt 0) {
                $wantGood = ('Fine (' + @($ck.Fine).Count + ' ' + $(if (@($ck.Fine).Count -eq 1) { 'item)' } else { 'items)' }))
                if ([string](N 'SimpleGoodToggle').Content -ne $wantGood) { throw ('Fine group label is wrong: ' + (N 'SimpleGoodToggle').Content) }
                if ([string](N 'SimpleGoodToggle').Visibility -ne 'Visible') { throw 'Fine group toggle should be visible' }
                if ([string](N 'SimpleGoodPanel').Visibility -ne 'Collapsed') { throw 'Fine group must start collapsed' }
            } else {
                if ([string](N 'SimpleGoodToggle').Visibility -eq 'Visible') { throw 'Fine group toggle should be hidden when there are no Fine checks' }
            }
            if ([string](N 'SimpleShare').Content -ne 'Share summary') { throw 'Share summary link is missing' }
            if ([string](N 'SimpleShare').Visibility -ne 'Visible') { throw 'Share summary should be visible after a scan' }
            if ([string](N 'SimpleCheckBtn').Visibility -eq 'Visible') { throw 'The big Check my PC button should hide after a scan' }
            if ([string](N 'SimplePreview').Visibility -ne 'Collapsed') { throw 'The preview list should hide once the grouped results show' }
            Save-Render $root (Join-Path $SelfTestOut '61-simple-after.png') 1040 1400
            if (@($sp.Good).Count -gt 0) {
                Toggle-SimpleGroup 'good'
                if ([string](N 'SimpleGoodPanel').Visibility -ne 'Visible') { throw 'Passing group did not expand' }
                Save-Render $root (Join-Path $SelfTestOut '62-simple-expanded.png') 1040 1400
                Toggle-SimpleGroup 'good'
            }
            [void](Set-UiTab 'advanced')
            if ((Get-UiTab) -ne 'advanced') { throw 'ui-tab pref was not saved as advanced' }
            [void](Set-UiTab 'simple')
            if ((Get-UiTab) -ne 'simple') { throw 'ui-tab pref was not saved as simple' }
            St-Ok 'simple311' ('Simple is the default tab; checkup Fix ' + @($ck.Fix).Count + ', Look ' + @($ck.Look).Count + ', Fine ' + @($ck.Fine).Count + ' match the health check; one row per Needs fixing item; Fine starts collapsed; Share summary is present')

            # 3.2.0: action-specific labels, Fix all, results, progress, inline Undo, Dark mode, Advanced groups + filter.
            $needBtns = @((N 'SimpleNeedsPanel').Children | Where-Object { [string]$_.Tag -eq 'need' })
            $generic = 0
            $whatCount = 0
            foreach ($row in $needBtns) {
                $texts = @()
                try { $texts = @(Get-UiTexts $row) } catch { }
                if ($texts -contains 'Clean & speed up') { $generic++ }
                if (@($texts | Where-Object { $_ -match 'You can undo this from this window|Opens Clean & speed up|Opens this Windows page|Opens the startup-app list|Asks Windows once' }).Count -gt 0) { $whatCount++ }
            }
            if ($needBtns.Count -gt 0 -and $whatCount -lt 1) { throw 'Needs attention rows did not show a what-happens line' }
            $sampleClean = Get-SimpleActionSpec ([pscustomobject]@{ Title = 'Disk space'; Level = 'Attention'; Text = '2.1 GB can be cleaned'; Buttons = @(@{ Text = 'Free up space'; Action = 'go-clean'; Kind = 'red' }) })
            if ($sampleClean.Label -ne 'Clean up 2.1 GB' -or $sampleClean.SafeBatch) { throw 'Clean up label or safety flag is wrong' }
            $sampleOff = Get-SimpleActionSpec ([pscustomobject]@{ Title = 'USB power saving'; Level = 'Look'; Text = 'on'; Buttons = @(@{ Text = 'Clean & speed up'; Action = 'go-clean' }) })
            if ($sampleOff.Label -ne 'Turn off' -or $sampleOff.Action -ne 'apply:usb-suspend-off') { throw 'Turn off label is wrong' }
            St-Ok 'labels320' 'Simple Needs attention rows use a specific action label and a one-line what-happens note'

            $safeAll = @(Get-SimpleSafeBatchItems $sp.Needs $true)
            $safeNone = @(Get-SimpleSafeBatchItems $sp.Needs $false)
            $blockedDeletes = @($safeAll | Where-Object { Test-IsSimpleProtectedOrDeleteAction $_.Spec.Action $_.Spec.Title })
            if ($blockedDeletes.Count -ne 0) { throw 'Fix all safe ones included a protected or delete action' }
            $fixBtn = N 'SimpleFixAll'
            if ($safeNone.Count -eq 0 -and $fixBtn -and [string]$fixBtn.Visibility -eq 'Visible' -and -not $script:IsAdmin) { throw 'Fix all should hide when no safe items apply in limited mode' }
            $diskOnly = @(Get-SimpleSafeBatchItems @([pscustomobject]@{ Title = 'Disk space'; Level = 'Attention'; Text = '2.1 GB can be cleaned'; Buttons = @(@{ Text = 'Free up space'; Action = 'go-clean'; Kind = 'red' }) }) $true)
            if ($diskOnly.Count -ne 0) { throw 'Fix all safe ones must not include Clean up / go-clean' }
            $restoreSafe = @(Get-SimpleSafeBatchItems @([pscustomobject]@{ Title = 'Restore points'; Level = 'Look'; Text = 'off'; Buttons = @(@{ Text = 'Clean & speed up'; Action = 'go-clean' }); NeedsAdmin = $true }) $true)
            if ($restoreSafe.Count -ne 1 -or $restoreSafe[0].Spec.Action -ne 'apply:restore-on') { throw 'Restore points should be in Fix all when admin' }
            $restoreLtd = @(Get-SimpleSafeBatchItems @([pscustomobject]@{ Title = 'Restore points'; Level = 'Look'; Text = 'off'; Buttons = @(@{ Text = 'Clean & speed up'; Action = 'go-clean' }); NeedsAdmin = $true }) $false)
            if ($restoreLtd.Count -ne 0) { throw 'Restore points must be excluded from Fix all when not admin' }
            St-Ok 'fixall320' 'Fix all safe ones includes only low-risk undoable items and never deletes or protected paths'

            $fakeResults = @([pscustomobject]@{ Title = 'USB power saving'; Status = 'mocked'; UndoId = 'selftest'; NeedsRestart = $false; Undone = $false }, [pscustomobject]@{ Title = 'Fast Startup'; Status = 'mocked'; UndoId = 'selftest2'; NeedsRestart = $true; Undone = $false }, [pscustomobject]@{ Title = 'Restore points'; Status = 'mocked'; UndoId = 'selftest3'; NeedsRestart = $false; Undone = $false })
            $txtR = Format-SimpleFixResultsText $fakeResults
            if ($txtR -ne 'Fixed 3, 1 needs a restart') { throw ('Results text was ' + $txtR) }
            Show-SimpleFixResults $fakeResults
            if ([string](N 'ViewFixResults').Visibility -ne 'Visible') { throw 'Results view did not open' }
            if ([string](N 'FixResultsTitle').Text -ne 'Fixed 3, 1 needs a restart') { throw 'Results title is wrong' }
            if ([string](N 'FixResultsRestart').Visibility -ne 'Visible') { throw 'Restart now should show when a restart is needed' }
            if ([string](N 'FixResultsLater').Visibility -ne 'Visible') { throw 'Later should be visible' }
            # 3.9.0 (self-test only): when the self-test runs in place from a USB repair
            # drive, the read-only repair-drive mode would answer 'blocked' first.
            # Allow changes for this one mocked restart, then put the setting back.
            $oldAllow390 = $false
            try { $oldAllow390 = [bool]$global:TK.RepairDriveAllowChanges } catch { }
            Set-RepairDriveAllowChanges $true
            try { $rr = Confirm-AndRestartComputer } finally { Set-RepairDriveAllowChanges $oldAllow390 }
            if ($rr -ne 'mocked') { throw 'Restart must be mocked in self-test and must not call shutdown' }
            Show-View 'ViewSimple'
            St-Ok 'results320' 'Results screen says Fixed 3, 1 needs a restart, offers Restart now and Later, and restart is mocked'

            $prog = Format-HealthScanProgress 4 12 'Checking drives'
            if ($prog -ne 'Checking drives... (4 of 12)') { throw ('Progress text was ' + $prog) }
            $resolved = Resolve-HealthScanProgress 'Reading drives and drive health...'
            if ($resolved -notmatch 'Checking drives\.\.\. \(\d+ of 12\)') { throw ('Resolved progress was ' + $resolved) }
            Show-SimpleLoadingState
            $lt = [string](N 'SimpleLoading').Text
            if ($lt -notmatch '\(\d+ of 12\)') { throw ('Simple loading text has no step count: ' + $lt) }
            St-Ok 'progress320' 'Scan progress is a readable step label with a count, not a bare spinner'

            Add-SessionFix ([pscustomobject]@{ Title = 'USB power saving'; Status = 'mocked'; UndoId = 'selftest-undo'; NeedsRestart = $false; Undone = $false; Action = 'apply:usb-suspend-off' })
            if ((Get-SessionFixUndoId 'USB power saving') -ne 'selftest-undo') { throw 'Session undo id was not stored' }
            $usbCard = [pscustomobject]@{ Title = 'USB power saving'; Level = 'Look'; Text = 'on'; Buttons = @(@{ Text = 'Turn off'; Action = 'apply:usb-suspend-off' }) }
            $undoRow = New-SimpleNeedRow $usbCard
            $hasUndo = $false
            $seenBtns = New-Object 'System.Collections.Generic.HashSet[object]'
            $findUndo = $null
            $findUndo = {
                param($o)
                if (-not $o) { return }
                try { if (-not $seenBtns.Add($o)) { return } } catch { return }
                try {
                    if ($o -is [System.Windows.Controls.Button] -and [string]$o.Content -eq 'Undo') { $script:__HasUndo = $true }
                } catch { }
                try { if ($o.PSObject.Properties['Children'] -and $o.Children) { foreach ($c in @($o.Children)) { & $findUndo $c } } } catch { }
                try { if ($o.PSObject.Properties['Child'] -and $o.Child) { & $findUndo $o.Child } } catch { }
                try { if ($o.PSObject.Properties['Content'] -and $o.Content -is [System.Windows.FrameworkElement]) { & $findUndo $o.Content } } catch { }
            }
            $script:__HasUndo = $false
            & $findUndo $undoRow
            if (-not $script:__HasUndo) { throw 'Inline Undo link missing on a session-fixed row' }
            Start-SessionUndoOne 'selftest-undo'
            if ((Get-SessionFixUndoId 'USB power saving')) { throw 'Inline Undo did not mark the session record as undone' }
            St-Ok 'undo320' 'Inline Undo uses this session''s undo record and is mocked in self-test'

            $prefPath = Get-DarkModeFlagPath
            if (-not $prefPath) { throw 'Dark mode pref path was empty' }
            if ($prefPath -match '[\/]Reports[\/]') { throw 'Dark mode pref must not live under Reports' }
            if ($global:TK.PrefReports -and $prefPath -notmatch 'reports-prefs') { throw 'Self-test dark mode pref was not isolated under PrefReports' }
            $before = Get-DarkModePref
            $fgVer0 = ''; $fgHome0 = ''
            try { $fgVer0 = [string](N 'VerText').Foreground; $fgHome0 = [string](N 'HomeTitle').Foreground } catch { }
            if (-not (Set-DarkModePref $global:TK.DarkModeOn)) { throw 'Could not save the Dark mode pref' }
            if ((Get-DarkModePref) -ne $global:TK.DarkModeOn) { throw 'Dark mode pref did not read back' }
            if ((Get-EffectiveUiTheme) -eq 'contrast') { }
            elseif ((Get-EffectiveUiTheme) -ne 'dark') { throw 'Effective theme should be dark when the pref is on and High Contrast is off' }
            try { (N 'DarkModeBox').IsChecked = $true } catch { }
            Apply-UiTheme
            Update-UiTabBar
            Show-View 'ViewSimple'
            if ($script:HealthSnap) { Show-HealthResult $script:HealthSnap; Show-View 'ViewSimple' }
            Save-Render $root (Join-Path $SelfTestOut '64-dark-mode.png') 1040 1400
            [void](Set-DarkModePref $global:TK.DarkModeOff)
            try { (N 'DarkModeBox').IsChecked = $false } catch { }
            Apply-UiTheme
            if (Test-IsHighContrast) { if ((Get-EffectiveUiTheme) -ne 'contrast') { throw 'High Contrast must win over Dark mode' } }
            elseif ($fgVer0) {
                if ([string](N 'VerText').Foreground -ne $fgVer0 -or [string](N 'HomeTitle').Foreground -ne $fgHome0) { throw ('Dark mode off did not restore text colours: ' + [string](N 'VerText').Foreground + ' vs ' + $fgVer0) }
            }
            St-Ok 'darkoff380' $(if (Test-IsHighContrast) { 'Dark mode off restore not compared (High Contrast is on)' } else { 'Turning Dark mode off puts every label back to its own light colour' })
            St-Ok 'dark320' 'Dark mode toggle keeps the red accent, stores the choice in Prefs (not Reports), and High Contrast wins'

            if ((Get-HealthCardGroupName 'Startup apps') -ne 'Speed') { throw 'Startup apps should be in Speed' }
            if ((Get-HealthCardGroupName 'Disk space') -ne 'Storage') { throw 'Disk space should be in Storage' }
            if ((Get-HealthCardGroupName 'Virus protection') -ne 'Security') { throw 'Virus protection should be in Security' }
            if ((Get-HealthCardGroupName 'Connection') -ne 'Network') { throw 'Connection should be in Network' }
            if ((Get-HealthCardGroupName 'Windows updates') -ne 'Other') { throw 'Windows updates should be in Other' }
            Show-HealthResult $hs
            Show-View 'ViewHealth'
            $heads = @()
            try { $heads = @(Get-UiTexts (N 'HealthCards') | Where-Object { @('Speed','Storage','Security','Network','Other') -contains $_ }) } catch { }
            if ($heads.Count -lt 1) { throw 'Advanced grouped headings were not shown' }
            $fbx = N 'HealthFilterBox'
            if (-not $fbx) { throw 'Advanced search box is missing' }
            $script:HealthFilterText = 'zzzz-no-match'
            $fbx.Text = 'zzzz-no-match'
            Show-HealthResult $hs
            $empty = @(Get-UiTexts (N 'HealthCards') | Where-Object { $_ -eq 'No cards match this search.' })
            if ($empty.Count -lt 1) { throw 'Filter did not show the empty state' }
            $script:HealthFilterText = ''
            $fbx.Text = ''
            Show-HealthResult $hs
            Show-View 'ViewHealth'
            Save-Render $root (Join-Path $SelfTestOut '65-advanced-grouped.png') 1040 1400
            # 3.9.0 (self-test render only): the Advanced tools page in normal colours.
            try {
                Show-View 'ViewHome'
                Save-Render $root (Join-Path $SelfTestOut '66-advanced-home.png') 1040 1100
            } catch { }
            Show-View 'ViewSimple'
            if ($script:HealthSnap) { Show-HealthResult $script:HealthSnap; Show-View 'ViewSimple' }
            Save-Render $root (Join-Path $SelfTestOut '63-simple-after.png') 1040 1400
            St-Ok 'advanced320' 'Advanced cards are grouped into Speed, Storage, Security, Network and Other, with a search box; cards still work the same way'

            # 3.3.0: honest labels, short Simple wording, real next steps, temp profile
            $freeOnly330 = Get-SimpleActionSpec ([pscustomobject]@{ Title = 'Storage'; Level = 'Attention'; Text = 'C: 120.82 GB free (13%). Windows slows down and updates can fail when a drive is nearly full.'; Buttons = @(@{ Text = 'Free up space'; Action = 'go-clean'; Kind = 'red' }) })
            if ($freeOnly330.Label -match '120\.82' -or $freeOnly330.Label -eq 'Clean up 120.82 GB') { throw 'Clean up label must not use free space' }
            if ($freeOnly330.Label -ne 'Free up space') { throw ('Free-space disk card should stay Free up space, got: ' + $freeOnly330.Label) }
            $mixed330 = Get-SimpleActionSpec ([pscustomobject]@{ Title = 'Storage'; Level = 'Attention'; Text = 'C: 120.82 GB free (13%). About 2.1 GB can be cleaned.'; Buttons = @(@{ Text = 'Free up space'; Action = 'go-clean'; Kind = 'red' }) })
            if ($mixed330.Label -ne 'Clean up 2.1 GB') { throw ('Reclaimable estimate should be used when labeled, got: ' + $mixed330.Label) }
            $stillClean = Get-SimpleActionSpec ([pscustomobject]@{ Title = 'Disk space'; Level = 'Attention'; Text = '2.1 GB can be cleaned'; Buttons = @(@{ Text = 'Free up space'; Action = 'go-clean'; Kind = 'red' }) })
            if ($stillClean.Label -ne 'Clean up 2.1 GB') { throw 'Labeled reclaimable size must still become Clean up 2.1 GB' }
            St-Ok 'labels330' 'Clean up labels use a reclaimable estimate only, never free space'

            $aud330 = Get-AudioCard (New-AudioSample 'problem')
            if ([string]$aud330.SimpleText -match "Sam's Wireless Headset") { throw 'Simple audio text leaked a device name' }
            if ([string]$aud330.SimpleText -notmatch '(?i)one audio device has a problem') { throw 'Simple audio wording is wrong' }
            $asOf330 = Get-Date '2026-11-27'
            $sup330 = Get-WinSupportCard (New-WinSupportSample 'out' $asOf330) $asOf330
            if ([string]$sup330.SimpleText -match 'Secure Boot' -or [string]$sup330.SimpleText -match 'TPM 2') { throw 'Simple Windows support text still has the hardware checklist' }
            if ([string]$sup330.SimpleText -notmatch '(?i)regular security updates' -and [string]$sup330.SimpleText -notmatch '(?i)ended') { throw 'Simple Windows support wording is wrong' }
            Show-SimpleResult @($aud330, $sup330)
            $needFlat330 = @()
            foreach ($ch in @((N 'SimpleNeedsPanel').Children)) {
                try { $needFlat330 += @(Get-UiTexts $ch) } catch { }
                try { if ($ch.Text) { $needFlat330 += [string]$ch.Text } } catch { }
            }
            $flat330 = ($needFlat330 -join ' ')
            if ($flat330 -match "Sam's Wireless Headset") { throw 'Simple needs row showed an audio device name' }
            St-Ok 'wording330' 'Simple wording for Audio and Windows support is short and does not dump inventories'

            $snapU330 = [pscustomobject]@{ UptimeHours = 360; LastBoot = '2026-11-12'; Updates = $null; RestartUpdates = $null; Disks = @(); SystemDrive = 'C:'; ToolkitDrive = 'D:'; StartupEnabledCount = 0 }
            $rowsU330 = @(Get-HealthSummary $snapU330)
            $up330 = @($rowsU330 | Where-Object { $_.Area -eq 'Time since restart' }) | Select-Object -First 1
            if (-not $up330) { throw 'Time since restart row missing' }
            if ($up330.Level -eq 'Attention' -or $up330.Level -eq 'Look') { throw 'Long uptime alone must not be Needs attention' }
            if ($up330.Level -ne 'Info') { throw ('Time since restart should be Info, got: ' + $up330.Level) }
            $storageNeed = [pscustomobject]@{ Title = 'Storage'; Level = 'Attention'; Text = 'C: 2 GB free (5%).'; Buttons = @(@{ Text = 'Free up space'; Action = 'go-clean'; Kind = 'red' }) }
            $uptimeInfo = [pscustomobject]@{ Title = 'Time since restart'; Level = 'Info'; Text = 'Last restarted 15 days ago.' }
            Show-SimpleResult @($storageNeed, $uptimeInfo)
            $ui330 = @()
            try { $ui330 += @(Get-UiTexts (N 'SimpleResults')) } catch { }
            try { $ui330 += @(Get-UiTexts (N 'SimpleNeedsPanel')) } catch { }
            $uiJoin = ($ui330 -join ' | ')
            if ($uiJoin -notmatch 'did not look online for new updates') { throw 'Simple results missing the offline updates line' }
            if ($uiJoin -notmatch 'What to do next') { throw 'Simple results missing What to do next' }
            $needTitles330 = @()
            foreach ($row in @((N 'SimpleNeedsPanel').Children | Where-Object { [string]$_.Tag -eq 'need' })) {
                try { $needTitles330 += @(Get-UiTexts $row) } catch { }
            }
            if (($needTitles330 -join ' ') -match 'Time since restart') { throw 'uptime-only row appeared in Needs attention' }
            St-Ok 'needs330' 'Needs attention is for a real next step; Simple shows What to do next and the offline updates line'

            $tpAtt = Get-TempProfileCard (New-TempProfileSample 'current')
            if ($tpAtt.Level -ne 'Attention') { throw 'Current temporary profile must be Attention' }
            $tpLeak = [string]$tpAtt.SimpleText + ' ' + [string]$tpAtt.ShareText + ' ' + [string]$tpAtt.Text
            if ($tpLeak -match 'S-1-5-') { throw 'Temp profile share/simple text leaked a SID' }
            if ($tpLeak.Contains('Users\TEMP') -or $tpLeak.Contains('Users\\TEMP')) { throw 'Temp profile share/simple text leaked a path' }
            if ([string]$tpAtt.SimpleText -notmatch '(?i)temporary profile') { throw 'Temp profile Simple text is wrong' }
            $tpActs = @($tpAtt.Buttons | ForEach-Object { if ($_ -is [hashtable]) { [string]$_.Action } else { [string]$_.Action } })
            if ($tpActs -notcontains 'confirm-restart') { throw 'Temp profile card must offer Restart after confirm' }
            if (($tpActs -join ' ') -notmatch 'support\.microsoft\.com') { throw 'Temp profile card must offer the official Microsoft article' }
            foreach ($badCmd in @('Set-ProfileList', 'Repair-TempProfile', 'Remove-UserProfile', 'Edit-ProfileList')) {
                if (Get-Command $badCmd -ErrorAction SilentlyContinue) { throw ('Toolkit must not include ' + $badCmd) }
            }
            $tpSpec = Get-SimpleActionSpec $tpAtt
            if ($tpSpec.Action -ne 'confirm-restart' -or $tpSpec.SafeBatch) { throw 'Temp profile Restart must not be in Fix all safe ones' }
            $tpUsual = Get-TempProfileCard (New-TempProfileSample 'usual')
            if ($tpUsual.Level -ne 'Good') { throw 'Usual profile should be Good' }
            $tpNr = Get-TempProfileCard (New-TempProfileSample 'notread')
            if ($tpNr.Level -eq 'Good') { throw 'Unread temp profile status must not look good' }
            Show-SimpleResult @($tpAtt)
            $rr330 = Confirm-AndRestartComputer
            if ($rr330 -ne 'mocked') { throw 'Temp profile restart must be mocked in self-test' }
            St-Ok 'tempprofile330' 'Temporary profile is report-only, links Microsoft, and Restarts only after confirm (mocked here)'

            # 3.4.0: unified backup, personal folders, update-check results, limited-mode wording
            $fhOn = New-FileHistorySample 'ok'
            $odOn = New-OneDriveSample 'partial'
            $bkYes = Get-FilesBackupCard $fhOn $odOn
            if ([string]$bkYes.Title -ne 'Are your files backed up?') { throw 'Backup summary title is wrong' }
            if ([string]$bkYes.SimpleText -notmatch '(?i)^Yes') { throw 'Backup summary should say Yes when File History or OneDrive is protecting files' }
            $bkActs = @($bkYes.Buttons | ForEach-Object { [string]$_.Action })
            if ($bkActs -notcontains ('open:' + $global:TK.BackupSettingsUri)) { throw 'Backup summary must offer Backup settings' }
            if (($bkActs -join ' ') -notmatch 'support\.microsoft\.com') { throw 'Backup summary must offer official Microsoft pages' }
            if (($bkActs -join ' ') -match 'OneDrive\.exe' -or ($bkActs -join ' ') -match 'wbadmin' -or ($bkActs -join ' ') -match 'sdclt') { throw 'Backup summary must not start a backup or sign-in tool' }
            $bkShare = [string]$bkYes.ShareText + ' ' + [string]$bkYes.SimpleText
            if ($bkShare -match '(?i)tenant|onmicrosoft|@') { throw 'Backup summary leaked a work or school or email value' }
            $bkOff = Get-FilesBackupCard (New-FileHistorySample 'off') (New-OneDriveSample 'none')
            if ([string]$bkOff.Level -ne 'Look') { throw 'Backup summary should be Worth a look when nothing is clearly backing up files' }
            if ([string]$bkOff.Text -notmatch '(?i)not read') { throw 'Windows Backup status must be not read' }
            foreach ($badCmd in @('Start-FileHistory', 'Start-WindowsBackup', 'Enable-WindowsBackup', 'Repair-TempProfile')) {
                if (Get-Command $badCmd -ErrorAction SilentlyContinue) { throw ('Toolkit must not include ' + $badCmd) }
            }
            St-Ok 'backup340' 'Are your files backed up is report-only, covers File History, OneDrive and Windows Backup, and never starts a backup or signs anyone in'

            $pf = Get-PersonalFolderCard (New-PersonalFolderSample 'large')
            if ([string]$pf.Title -ne 'Downloads and personal folders') { throw 'Personal folders title is wrong' }
            if ([string]$pf.SimpleText -notmatch '(?i)Downloads is' -or [string]$pf.SimpleText -notmatch 'GB') { throw 'Personal folders must show a Downloads size' }
            if ([string]$pf.Level -eq 'Attention') { throw 'Personal folder sizes must not be flagged as Needs attention' }
            $pfActs = @($pf.Buttons | ForEach-Object { [string]$_.Action })
            if ($pfActs.Count -lt 1) { throw 'Personal folders must offer an Open folder button' }
            foreach ($a in $pfActs) {
                if ($a -notlike 'open:*') { throw ('Personal folders action must be Open folder only, got: ' + $a) }
                if ($a -match '(?i)delete|remove|clean|uninstall|recycle') { throw 'Personal folders must not offer a delete action' }
            }
            if ([string]$pf.Text -notmatch '(?i)never deletes') { throw 'Personal folders text must say nothing is deleted' }
            St-Ok 'folders340' 'Downloads and personal folders show sizes with only an Open folder button, and nothing is deleted'

            $ucNone = Get-UpdateCheckResultText ([pscustomobject]@{ Status = 'Checked'; Count = 0; RestartPending = $false }) $null
            if (-not $ucNone.Ran -or [string]$ucNone.Kind -ne 'none' -or [string]$ucNone.Text -notmatch '(?i)no pending updates') { throw 'Update check result for none found is wrong' }
            $ucWait = Get-UpdateCheckResultText ([pscustomobject]@{ Status = 'Checked'; Count = 3; RestartPending = $false }) $null
            if ([string]$ucWait.Kind -ne 'pending' -or [string]$ucWait.Text -notmatch '(?i)waiting' -or [string]$ucWait.Text -notmatch '(?i)never installs') { throw 'Update check result for waiting updates is wrong' }
            $ucRestart = Get-UpdateCheckResultText ([pscustomobject]@{ Status = 'Checked'; Count = 0; RestartPending = $true }) $null
            if ([string]$ucRestart.Text -notmatch '(?i)restart') { throw 'Update check result must mention a needed restart' }
            $ucFail = Get-UpdateCheckResultText ([pscustomobject]@{ Status = 'Windows Update check failed (offline?)'; Count = $null; RestartPending = $false }) $null
            if ([string]$ucFail.Kind -ne 'could-not-run' -or [string]$ucFail.Text -notmatch '(?i)could not run') { throw 'Update check result for a failed check is wrong' }
            $ucOff = Get-UpdateCheckResultText ([pscustomobject]@{ Status = 'Not checked'; Count = $null; RestartPending = $false }) $null
            if ($ucOff.Ran -or [string]$ucOff.Text -notmatch '(?i)did not look online') { throw 'Default offline scan must not be treated as an online update check' }
            $script:HealthSnap = [pscustomobject]@{ Updates = [pscustomobject]@{ Status = 'Checked'; Count = 2; RestartPending = $false }; RestartUpdates = $null }
            Show-SimpleResult @($storageNeed)
            $ui340 = @()
            try { $ui340 += @(Get-UiTexts (N 'SimpleNeedsPanel')) } catch { }
            foreach ($ch in @((N 'SimpleNeedsPanel').Children)) { try { if ($ch.Text) { $ui340 += [string]$ch.Text } } catch { } }
            $join340 = ($ui340 -join ' | ')
            if ($join340 -notmatch '(?i)waiting') { throw 'Simple results missing the clearer pending-update result after an opt-in check' }
            $script:HealthSnap = $hs
            St-Ok 'updates340' 'After Check for pending updates, results say waiting, restart, failed, none, or could not run; the default scan stays offline'

            if (-not $script:IsAdmin) {
                Show-SimpleLimitedNote
                $limNote = N 'SimpleLimitedNote'
                $limTxt = ''
                if ($limNote) { $limTxt = [string]$limNote.Text }
                if ($limTxt -notmatch '(?i)restore points') { throw 'Limited-mode Simple wording should say what Restart as admin unlocks, such as restore points' }
                if ($limTxt -notmatch '(?i)say No' -and $limTxt -notmatch '(?i)declin') { throw 'Limited-mode wording must mention saying No to the Windows prompt' }
                if ($limTxt -notmatch '(?i)read-only' -or $limTxt -notmatch '(?i)Settings button') { throw 'Limited-mode wording must say read-only checks and Settings buttons still work' }
                if ($limTxt -match '(?i)password') { throw 'Limited-mode wording must not ask for a password' }
                $limBtn = N 'SimpleRestartAdmin'
                if ($limBtn -and [string]$limBtn.Visibility -ne 'Visible') { throw 'Restart as admin should stay visible in limited mode' }
            }
            St-Ok 'limited340' 'Limited mode on Simple explains what Restart as admin unlocks, and declining UAC still leaves read-only checks and Settings working'

            # 3.5.0: Simple surfaces, gaming extras, fix-it sheet, USB repair-drive
            $script:LastFixOneLine = ''
            $tmpPrev = Join-Path $SelfTestOut 'st350-prev'
            New-Item -ItemType Directory -Path $tmpPrev -Force | Out-Null
            $sys350 = $(if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' })
            $cn350 = $(if ($hs -and $hs.ComputerName) { [string]$hs.ComputerName } else { [string]$env:COMPUTERNAME })
            $sOld350 = [pscustomobject]@{ Stage='check'; TakenAt='2026-11-01 10:00:00'; ToolkitVersion='3.4.0'; ComputerName=$cn350; Lite=$false; SystemDrive=$sys350; Health=@([pscustomobject]@{Area='Disk space'; Level='Look'; Detail='sample'}); Disks=@([pscustomobject]@{Drive=$sys350; FreeBytes=10GB}); StartupEnabledCount=12 }
            $dOld350 = Join-Path $tmpPrev ($cn350 + '_2026-11-01_1000')
            New-Item -ItemType Directory -Path $dOld350 -Force | Out-Null
            [void](Save-CheckReport $sOld350 $dOld350)
            $oldRep350 = $global:TK.Reports
            $oldSess350 = $global:TK.Session
            $global:TK.Reports = $tmpPrev
            $sNew350 = [pscustomobject]@{ Stage='check'; TakenAt='2026-11-29 11:00:00'; ToolkitVersion='3.5.0'; ComputerName=$cn350; Lite=$false; SystemDrive=$sys350; Health=@([pscustomobject]@{Area='Disk space'; Level='Good'; Detail='sample'}); Disks=@([pscustomobject]@{Drive=$sys350; FreeBytes=20GB}); StartupEnabledCount=5 }
            $script:HealthSnap = $sNew350
            $script:LastFixOneLine = Get-FixItOneLine $sOld350 $sNew350
            Show-SimpleResult @($storageNeed)
            $cmpBtn = N 'SimpleCompareLast'
            $fixLine = N 'SimpleFixLine'
            if (-not $cmpBtn -or [string]$cmpBtn.Visibility -ne 'Visible' -or [string]$cmpBtn.Content -notmatch 'Since last time') { throw 'Simple must show Since last time when a previous check exists' }
            if ($null -ne (N 'SimpleGameLink')) { throw 'Simple must not carry a Gaming link in 3.8 (Gaming is under Advanced)' }
            if (-not $fixLine -or [string]$fixLine.Visibility -ne 'Visible' -or [string]$fixLine.Text -notmatch '(?i)free space' -or [string]$fixLine.Text -notmatch '(?i)starting with Windows') { throw 'Simple must show a one-line before/after for free space and startup apps after a fix' }
            try { Save-Render (N 'ViewSimple') (Join-Path $SelfTestOut '35-simple-compare.png') } catch { }
            $script:LastFixOneLine = ''
            $global:TK.Reports = $oldRep350
            $global:TK.Session = $oldSess350
            Remove-Item -LiteralPath $tmpPrev -Recurse -Force -ErrorAction SilentlyContinue
            St-Ok 'simple350' 'Simple shows Since last time when a previous check exists and a one-line before/after after a fix; Gaming stays under Advanced'

            $bg350 = New-BackgroundUserSample 'mixed'
            $bgCard = Get-BackgroundUserCard $bg350
            if ([string]$bgCard.Title -notmatch 'Background apps') { throw 'Background apps card title is wrong' }
            if ([string]$bgCard.Text -notmatch '(?i)steam' -or [string]$bgCard.Text -notmatch '(?i)steam [^,]+ \(protected, listed only\)') { throw 'Background apps must list Steam as protected, listed only' }
            if ([string]$bgCard.Text -notmatch '(?i)python') { throw 'Background apps must still list python' }
            # 3.9.0 (self-test only): a PC's own never-touch.txt may protect python on purpose
            # (for example the live tech stick). Then this built-in check is skipped here; it
            # still runs on every generic copy.
            $userPy390 = $false
            try { $userPy390 = (@(Get-NeverTouchUserItems | Where-Object { [string]$_.Pattern -match '(?i)python|py\.exe' }).Count -gt 0) } catch { }
            if ($userPy390) { Write-Host 'NOTE this copy''s never-touch.txt protects python, so the built-in python check is skipped here.' }
            if ((-not $userPy390) -and [string]$bgCard.Text -match '(?i)python [^,]+ \(protected, listed only\)') { throw 'python must not be built-in protected; it belongs on the user never-touch list' }
            if ([string]$bgCard.Text -notmatch '(?i)nothing is closed automatically') { throw 'Background apps must say nothing is closed automatically' }
            $bgActs = @($bgCard.Buttons | ForEach-Object { [string]$_.Action + ' ' + [string]$_.Text })
            if (($bgActs -join ' ') -match '(?i)kill|end task|stop-process|taskkill|close') { throw 'Background apps must not offer a kill or close action' }
            $oldNt360 = $null
            try { $oldNt360 = $global:TK.NeverTouchPath } catch { $oldNt360 = $null }
            $ntFile360 = Join-Path $SelfTestOut 'never-touch-python-sample.txt'
            [IO.File]::WriteAllText($ntFile360, "python`r`n")
            $global:TK.NeverTouchPath = $ntFile360
            [void](Initialize-NeverTouchLists)
            $bgPy = New-BackgroundUserSample 'mixed'
            $bgPyCard = Get-BackgroundUserCard $bgPy
            if ([string]$bgPyCard.Text -notmatch '(?i)python [^,]+ \(protected, listed only\)') { throw 'python on the user never-touch list must be marked protected, listed only' }
            $global:TK.NeverTouchPath = $oldNt360
            [void](Initialize-NeverTouchLists)
            $ru350 = New-RestartUpdateSample 'failed'
            $ruCard = Get-GamingRestartCard $ru350
            if ([string]$ruCard.Id -ne 'wurestart') { throw 'Gaming restart card id is wrong' }
            $ruActs = @($ruCard.Buttons | ForEach-Object { [string]$_.Action })
            if ($ruActs -notcontains 'confirm-restart') { throw 'Gaming restart card must reuse the existing Restart now confirm' }
            $gC350 = [pscustomobject]@{ Displays=@([pscustomobject]@{ Label='Display 1'; CurrentHz=60; MaxHz=60; Width=1920; Height=1080 }); DisplayError=''; Ram=$null; Gpus=@(); GameBar=$null; Temps=$null; Power=$null; Vbs=$null; DualGpu=$null; Mouse=$null; BackgroundUsers=$bg350; RestartUpdates=$ru350 }
            $gCards350 = @(Get-GamingCards $gC350)
            if (@($gCards350 | Where-Object { $_.Id -eq 'background' }).Count -lt 1) { throw 'Gaming boost must include the background apps card' }
            if (@($gCards350 | Where-Object { $_.Id -eq 'wurestart' }).Count -lt 1) { throw 'Gaming boost must include the pending restart card' }
            if ((Get-Command Get-BackgroundUserCard).ScriptBlock.ToString() -match '(?i)Stop-Process|taskkill|\.Kill\(') { throw 'Background user helpers must not kill processes' }
            Show-View 'ViewGaming'
            Show-GamingResult $gC350
            try { $script:win.UpdateLayout() } catch { }
            try { Save-Render (N 'ViewGaming') (Join-Path $SelfTestOut '35-gaming-extras.png') } catch { }
            try { Save-Render (N 'ViewGaming') (Join-Path $SelfTestOut '36-gaming-extras.png') } catch { }
            St-Ok 'gaming350' 'Gaming boost lists top background CPU/RAM users report-only (Steam protected by default, python when on the never-touch list, never killed) and reuses the pending update restart card'

            $sheetDir = Join-Path $SelfTestOut 'st350-fixit'
            New-Item -ItemType Directory -Path $sheetDir -Force | Out-Null
            $oldSessF = $global:TK.Session
            $global:TK.Session = $sheetDir
            $acts350 = @([pscustomobject]@{ What = 'Turned off USB power saving'; HowToUndo = 'Use Undo in the toolkit.' })
            $sheet = New-FixItSheet -Kind 'simple' -Before $sOld350 -After $sNew350 -Actions $acts350 -Wrong @('USB power saving was on') -OutDir $sheetDir
            if (-not $sheet -or -not (Test-Path -LiteralPath $sheet)) { throw 'Fix-it sheet was not written' }
            $html350 = [IO.File]::ReadAllText($sheet)
            foreach ($need in @('What was wrong', 'What was changed', 'How it can be undone', 'What was not touched')) {
                if ($html350 -notmatch [regex]::Escape($need)) { throw ('Fix-it sheet missing section: ' + $need) }
            }
            $bakLeft = @(Get-ChildItem -LiteralPath $sheetDir -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*.bak' -or $_.Name -like '*.tmp' })
            if ($bakLeft.Count -gt 0) { throw 'Fix-it sheet left backup-file clutter' }
            $script:LastFixItPath = $sheet
            $script:LastFixOneLine = Get-FixItOneLine $sOld350 $sNew350
            Show-SimpleFixResults @([pscustomobject]@{ Title = 'USB power saving'; Status = 'mocked'; UndoId = 'selftest-undo'; NeedsRestart = $false; Undone = $false; Action = 'apply:usb-suspend-off' })
            $viewBtn = N 'FixResultsViewSheet'
            if (-not $viewBtn -or [string]$viewBtn.Visibility -ne 'Visible' -or [string]$viewBtn.Content -notmatch 'View visit report') { throw 'Results must offer View fix-it sheet' }
            $copyBtn = N 'FixResultsCopyDesktop'
            if (-not $copyBtn -or [string]$copyBtn.Visibility -ne 'Visible') { throw 'Results must offer an optional Desktop copy of the fix-it sheet' }
            try { Save-Render (N 'ViewFixResults') (Join-Path $SelfTestOut '35-fixit-results.png') } catch { }
            $global:TK.Session = $oldSessF
            St-Ok 'fixit350' 'Fix-it sheet covers Simple fixes with the same sections as cleanup, a View button, optional Desktop copy, and no leftover backup files'

            $oldForce = $false
            try { $oldForce = [bool]$global:TK.ForceRepairDrive } catch { }
            $oldAllow = $false
            try { $oldAllow = [bool]$global:TK.RepairDriveAllowChanges } catch { }
            $global:TK.ForceRepairDrive = $true
            Set-RepairDriveAllowChanges $false
            $stUsb = Get-RepairDriveStatus
            if (-not $stUsb.FromRemovable -or -not $stUsb.ReadOnly) { throw 'USB repair-drive mode should start read-only' }
            if ([string]$stUsb.Banner -notmatch 'Allow changes on this PC') { throw 'USB banner must mention Allow changes on this PC' }
            if (-not (Test-IsRepairDriveReadOnly)) { throw 'Test-IsRepairDriveReadOnly should be true before the opt-in' }
            if (-not (Test-IsToolkitApplyBlocked)) { throw 'Changes must stay blocked until Allow changes on this PC' }
            if ((Confirm-ChangesAllowed 'clean up this PC') -ne $false) { throw 'Self-test must not opt in to USB changes' }
            [void](Show-RepairDriveBanner)
            $ban = N 'RepairDriveBanner'
            $banBtn = N 'RepairDriveAllow'
            if (-not $ban -or [string]$ban.Visibility -ne 'Visible') { throw 'USB read-only banner was not shown' }
            if (-not $banBtn -or [string]$banBtn.Visibility -ne 'Visible' -or [string]$banBtn.Content -notmatch 'Allow changes on this PC') { throw 'USB banner is missing the Allow changes on this PC button' }
            try { Save-Render (N 'Root') (Join-Path $SelfTestOut '35-usb-banner.png') } catch { }
            Set-RepairDriveAllowChanges $true
            $stUsb2 = Get-RepairDriveStatus
            if ($stUsb2.ReadOnly) { throw 'Allow changes on this PC should lift repair-drive read-only for this session' }
            # Self-test must still block real changes even after the USB opt-in
            if (-not (Test-IsToolkitApplyBlocked)) { throw 'Self-test must still block real changes after the USB opt-in' }
            $global:TK.ForceRepairDrive = $oldForce
            Set-RepairDriveAllowChanges $oldAllow
            try { [void](Show-RepairDriveBanner) } catch { }
            St-Ok 'usb350' 'USB repair-drive mode starts read-only with a banner and a one-time Allow changes opt-in; self-test still does not apply changes'

            # 3.6.0: honest checkup groups, ticks, checkup report, never-touch file
            $harmlessTemp = [pscustomobject]@{ Title = 'Temporary files'; Level = 'Attention'; Text = '2.1 GB can be cleaned'; Buttons = @(@{ Text = 'Free up space'; Action = 'go-clean'; Kind = 'red' }) }
            $harmlessPad = [pscustomobject]@{ Title = 'Devices'; Level = 'Look'; Text = 'No real problem devices. Known harmless: Synthetic Gamepad (error 28). It is a known Windows bug and safe to ignore; see the report for details.' }
            $harmlessInv = [pscustomobject]@{ Title = 'Where the space goes'; Level = 'Info'; Text = 'Biggest: Documents (12 GB).' }
            $realDisk = [pscustomobject]@{ Title = 'Storage'; Level = 'Attention'; Text = 'C: 2 GB free (5%). Windows slows down and updates can fail when a drive is nearly full.'; Buttons = @(@{ Text = 'Free up space'; Action = 'go-clean'; Kind = 'red' }) }
            $lookUsb = [pscustomobject]@{ Title = 'USB power saving'; Level = 'Look'; Text = 'on'; Buttons = @(@{ Text = 'Turn off'; Action = 'apply:usb-suspend-off' }) }
            $ck360 = Get-SimpleCheckupSplit @($harmlessTemp, $harmlessPad, $harmlessInv, $realDisk, $lookUsb)
            if (@($ck360.Fix).Count -ne 1 -or [string](Get-SimpleCardTitle $ck360.Fix[0]) -ne 'Storage') { throw 'Low disk must be Needs fixing, and only that' }
            if (@($ck360.Look).Count -ne 1 -or [string](Get-SimpleCardTitle $ck360.Look[0]) -ne 'USB power saving') { throw 'USB power saving should be Worth a look' }
            $fineTitles = @($ck360.Fine | ForEach-Object { Get-SimpleCardTitle $_ })
            foreach ($mustFine in @('Temporary files', 'Devices', 'Where the space goes')) {
                if ($fineTitles -notcontains $mustFine) { throw ($mustFine + ' must be Fine, not a problem') }
            }
            if ([string]$ck360.Verdict -ne '1 thing worth fixing') { throw ('Verdict was ' + $ck360.Verdict) }
            if (Test-IsHarmlessSimpleCard $realDisk) { throw 'A nearly full drive must not be treated as harmless' }
            Show-SimpleResult @($harmlessTemp, $harmlessPad, $harmlessInv, $realDisk, $lookUsb)
            Show-View 'ViewSimple'
            $needTitles360 = @()
            foreach ($row in @((N 'SimpleNeedsPanel').Children | Where-Object { [string]$_.Tag -eq 'need' })) {
                try { $needTitles360 += @(Get-UiTexts $row) } catch { }
            }
            $needJoin = ($needTitles360 -join ' ')
            if ($needJoin -match '(?i)temporary files|synthetic gamepad|where the space goes') { throw 'A harmless item appeared under Needs fixing' }
            if ($needJoin -notmatch 'Storage') { throw 'Storage did not appear under Needs fixing' }
            $title360 = [string](N 'SimpleTitle').Text
            if ($title360 -ne '1 thing worth fixing') { throw ('Title was ' + $title360) }
            if ([string](N 'SimpleNeedsHead').Text -ne 'Needs fixing') { throw 'Needs fixing heading missing' }
            if ([string](N 'SimpleLookHead').Text -ne 'Worth a look' -or [string](N 'SimpleLookHead').Visibility -ne 'Visible') { throw 'Worth a look heading missing' }
            $tickBoxes = @()
            foreach ($row in @((N 'SimpleNeedsPanel').Children + (N 'SimpleOtherPanel').Children | Where-Object { [string]$_.Tag -eq 'need' })) {
                $texts = @(); try { $texts = @(Get-UiTexts $row) } catch { }
                if (($texts -join ' ') -notmatch 'What this changes:' -and ($texts -join ' ') -match 'Turn off|Clean up|Free up space') { throw 'Fix row missing What this changes line' }
                if (($texts -join ' ') -notmatch 'Can be undone:') { throw 'Fix row missing Can be undone line' }
                $cb = $null
                try {
                    $walk = New-Object System.Collections.Stack
                    $walk.Push($row)
                    while ($walk.Count -gt 0) {
                        $n = $walk.Pop()
                        if ($n -is [System.Windows.Controls.CheckBox] -and [string]$n.Tag -eq 'fixtick') { $cb = $n; break }
                        if ($n.PSObject.Properties['Children']) { foreach ($ch in @($n.Children)) { $walk.Push($ch) } }
                        if ($n.PSObject.Properties['Child'] -and $n.Child) { $walk.Push($n.Child) }
                    }
                } catch { }
                if ($cb) { $tickBoxes += $cb }
            }
            if ($tickBoxes.Count -lt 1) { throw 'Fix rows did not include a tick box' }
            if (@($tickBoxes | Where-Object { [bool]$_.IsChecked }).Count -ne 0) { throw 'A fix row was pre-ticked' }
            $usbSpec = Get-SimpleActionSpec $lookUsb
            if (Test-SimpleCanApply $usbSpec $false) { throw 'A settings change must not apply without a tick' }
            if (-not (Test-SimpleCanApply $usbSpec $true)) { throw 'A ticked settings change should be allowed to go to confirm' }
            $delSpec = Get-SimpleActionSpec $harmlessTemp
            $delLines = Get-SimpleFixLines $delSpec
            if ([string]$delLines.Undo -notmatch '(?i)Can be undone: No') { throw 'Cleanup must say it cannot be undone' }
            $setLines = Get-SimpleFixLines $usbSpec
            if ([string]$setLines.Undo -notmatch '(?i)Can be undone: Yes') { throw 'A setting change must say it can be undone' }

            $protNames = @('League of Legends', 'TFT', 'Riot Client', 'Escape from Tarkov', 'BsgLauncher', 'Steam', '.minecraft', 'Edge WebView2', 'wallpaper.jpg')
            foreach ($pn in $protNames) {
                $pspec = Get-SimpleActionSpec ([pscustomobject]@{ Title = $pn; Level = 'Attention'; Text = ('Remove ' + $pn); Buttons = @(@{ Text = 'Uninstall'; Action = 'uninstall' }) })
                if ($pspec.Action) { throw ($pn + ' was offered as a removal action') }
            }

            $dir360 = Join-Path $SelfTestOut 'st360-checkup'
            New-Item -ItemType Directory -Path $dir360 -Force | Out-Null
            $oldRepC = $global:TK.Reports; $oldSessC = $global:TK.Session
            $global:TK.Session = $dir360
            $snap360 = [pscustomobject]@{ Stage='check'; TakenAt='2026-12-01 08:10:00'; ToolkitVersion='3.8.0'; ComputerName='SAMPLE-PC'; Lite=$false; SystemDrive='C:'; Health=@([pscustomobject]@{Area='Disk space'; Level='Attention'; Detail='C: 2 GB free (5%). Windows slows down and updates can fail when a drive is nearly full.'}, [pscustomobject]@{Area='Devices'; Level='Good'; Detail='No real problem devices. Known harmless: Synthetic Gamepad (error 28).'}, [pscustomobject]@{Area='Temporary files'; Level='Look'; Detail='1.2 GB can be cleaned'}); Disks=@([pscustomobject]@{Drive='C:'; FreeBytes=2GB; SizeBytes=40GB; FreePct=5}); StartupEnabledCount=3 }
            $rep360 = Save-CheckupReport $snap360 $dir360 @($realDisk, $harmlessPad, $harmlessTemp)
            if (-not $rep360 -or -not (Test-Path -LiteralPath $rep360)) { throw 'Checkup report was not written' }
            $html360 = [IO.File]::ReadAllText($rep360)
            foreach ($need in @('Checkup report', 'Needs fixing', 'Worth a look', 'Fine', '1 thing worth fixing', '#e0242f')) {
                if ($html360 -notmatch [regex]::Escape($need) -and $html360 -notmatch $need) { throw ('Checkup report missing: ' + $need) }
            }
            if ($html360 -match '(?i)[0-9]+ issues? found') { throw 'Checkup report used a scary issue count' }
            $script:LastCheckupPath = $rep360
            Show-SimpleResult @($realDisk, $harmlessPad, $harmlessTemp)
            Show-View 'ViewSimple'
            Show-SimpleAfterScanExtras
            $rcLink = N 'SimpleVisitReceipt'
            if (-not $rcLink -or [string]$rcLink.Content -ne 'Visit report') { throw 'Visit report link missing' }
            foreach ($gone in @('SimpleCheckupLink', 'SimpleHealthTrend', 'SimplePlaybook', 'SimpleGameLink', 'HomeCheckupReminder', 'HomeVisitReceipt', 'HomeHealthTrend', 'HomeUsbWrapup', 'HomeNeverTouchPack')) {
                if ($script:win.FindName($gone)) { throw ('3.8 removed this, but it is still in the window: ' + $gone) }
            }
            try { Save-Render (N 'ViewSimple') (Join-Path $SelfTestOut '36-simple-checkup.png') 1040 1600 } catch { }
            try {
                $rowShot = @((N 'SimpleNeedsPanel').Children | Where-Object { [string]$_.Tag -eq 'need' }) | Select-Object -First 1
                if ($rowShot) { Save-Render $rowShot (Join-Path $SelfTestOut '36-fix-row.png') 900 280 }
            } catch { }
            try { Copy-Item -LiteralPath $rep360 -Destination (Join-Path $SelfTestOut '36-checkup.html') -Force } catch { }
            try {
                $htmlWin = New-Object System.Windows.Window
                $htmlWin.Title = 'Checkup report'
                $htmlWin.Width = 820; $htmlWin.Height = 900
                $htmlWin.WindowStartupLocation = 'CenterScreen'
                $wb = New-Object System.Windows.Controls.WebBrowser
                $htmlWin.Content = $wb
                $htmlWin.Show()
                $wb.Navigate((Join-Path $dir360 'checkup.html'))
                Start-Sleep -Milliseconds 600
                try { $htmlWin.UpdateLayout() } catch { }
                Save-Render $htmlWin (Join-Path $SelfTestOut '36-checkup-report.png') 820 900
                $htmlWin.Close()
            } catch { }
            $global:TK.Reports = $oldRepC
            $global:TK.Session = $oldSessC
            St-Ok 'checkup360' 'Honest checkup groups harmless items as Fine, uses a one-line verdict and requires a tick before changes (3.8: shown inside the one visit report)'

            Show-CleanPicker
            $preClean = @($script:CleanBoxes | Where-Object { [bool]$_.IsChecked })
            if ($preClean.Count -ne 0) { throw ('Clean & speed up item was pre-ticked: ' + ((@($preClean | ForEach-Object { [string]$_.Tag })) -join ', ')) }
            if (@($script:CleanBoxes).Count -lt 1) { throw 'Clean & speed up picker has no items to check' }
            St-Ok 'cleanup361' 'Clean & speed up starts with nothing ticked (Simple fix rows already checked earlier in this self-test)'

            # 3.8.0: one visit report, since last time, tech handoff, never-touch preview/.txt only
            $vdir = Join-Path $SelfTestOut 'visit-38'
            New-Item -ItemType Directory -Path $vdir -Force | Out-Null
            $oldSess = $global:TK.Session
            $global:TK.Session = $vdir
            [void](Add-VisitLogChoices -Kind 'simple' -Offered @('Free up space', 'Turn off USB power saving', 'Sync the clock') -Ticked @('Turn off USB power saving'))
            [void](Add-VisitLogUndone 'Game Mode')
            $acts38 = @([pscustomobject]@{ What = 'Turned off USB power saving'; HowToUndo = 'Undo in the toolkit.' })
            $rec38 = Save-VisitReceipt -Dir $vdir -Kind 'simple' -Actions $acts38 -Wrong @('USB power saving was on') -After $snap360
            $rhtml = ''
            if ($rec38 -and (Test-Path -LiteralPath $rec38)) { $rhtml = [IO.File]::ReadAllText($rec38) }
            if ((Split-Path -Leaf $rec38) -ne 'visit-report.html') { throw 'Visit report must be the one visit-report.html' }
            if (Test-Path -LiteralPath (Join-Path $vdir 'fix-it.html')) { throw 'A second fix-it.html copy was written' }
            if ($rhtml -notmatch 'Visit report' -or $rhtml -notmatch 'What was checked' -or $rhtml -notmatch 'What was skipped' -or $rhtml -notmatch 'Free up space' -or $rhtml -notmatch 'Game Mode' -or $rhtml -notmatch 'refuses to change' -or $rhtml -notmatch 'USB power saving') { throw 'Visit report is missing session facts' }
            if ($rhtml -match '(?i)I also|everything is fine|all problems|did not change protected items|Report folder:') { throw 'Visit report made a claim beyond the log' }
            St-Ok 'visit380' 'One visit report (visit-report.html): what was checked, applied, skipped and undone; honest protection wording'

            $rep38 = Join-Path $SelfTestOut 'reports-38'
            New-Item -ItemType Directory -Path (Join-Path $rep38 'PC_2026-01-01') -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $rep38 'PC_2026-02-01') -Force | Out-Null
            $sys38 = 'C:'
            $s1 = [pscustomobject]@{ TakenAt='2026-01-01 10:00:00'; ComputerName='SELFTESTPC'; SystemDrive=$sys38; Disks=@([pscustomobject]@{ Drive=$sys38; FreeBytes=30GB; FreePct=20; SizeBytes=150GB }); Battery=([pscustomobject]@{ Present=$true; Batteries=@([pscustomobject]@{ HealthPct=85; FullChargemWh=40000; DesignmWh=47000 }) }) }
            $s2 = [pscustomobject]@{ TakenAt='2026-02-01 10:00:00'; ComputerName='SELFTESTPC'; SystemDrive=$sys38; Disks=@([pscustomobject]@{ Drive=$sys38; FreeBytes=40GB; FreePct=26; SizeBytes=150GB }); Battery=([pscustomobject]@{ Present=$true; Batteries=@([pscustomobject]@{ HealthPct=82; FullChargemWh=38500; DesignmWh=47000 }) }) }
            Save-Json $s1 (Join-Path $rep38 'PC_2026-01-01\check.json')
            Save-Json $s2 (Join-Path $rep38 'PC_2026-02-01\check.json')
            $oldRep = $global:TK.Reports
            $global:TK.Reports = $rep38
            $tr = Get-HealthTrendFromReports $rep38 'SELFTESTPC'
            if (@($tr.Points).Count -lt 2) { throw 'Since last time did not read saved reports' }
            $thtml = ConvertTo-SinceLastTimeHtml $tr $s1 $s2
            if ($thtml -notmatch 'Since last time' -or $thtml -notmatch '82%' -or $thtml -match '(?i)boot time') { throw 'Since last time page is wrong (or still has a boot column)' }
            $global:TK.Reports = $oldRep
            St-Ok 'since380' 'Since last time = compare with the last check + saved-check list (free space, battery; no boot column)'

            $hp = Save-TechHandoff $snap360 $vdir
            $hh = ''
            if ($hp -and (Test-Path -LiteralPath $hp)) { $hh = [IO.File]::ReadAllText($hp) }
            if ($hh -notmatch 'Tech handoff' -or $hh -notmatch 'Changed on this visit' -or $hh -notmatch 'Needs attention') { throw 'Tech handoff page is incomplete' }
            Show-TechToolsUi
            if (-not $script:TechToolsDialog) { throw 'Tech tools dialog was not built' }
            St-Ok 'handoff380' 'Tech handoff page replaces the playbook; Tech tools holds the technician links off the customer screen'

            $ntDir = Join-Path $SelfTestOut 'nt-38'
            New-Item -ItemType Directory -Path $ntDir -Force | Out-Null
            $srcNt = Join-Path $ntDir 'usb-never-touch.txt'
            $dstNt = Join-Path $ntDir 'never-touch.txt'
            $dstJs = Join-Path $ntDir 'never-touch.json'
            Set-Content -LiteralPath $dstNt -Value "# dest`r`nstartup: keep-me`r`nC:\Tools\Old`r`n" -Encoding ASCII
            Set-Content -LiteralPath $srcNt -Value "# usb`r`nstartup: keep-me`r`nstartup: extra`r`nC:\Tools\New`r`n" -Encoding ASCII
            Set-Content -LiteralPath $dstJs -Value '{"items":[]}' -Encoding ASCII
            $pv38 = Get-NeverTouchMergePreview $srcNt $dstNt
            if (-not $pv38.Ok -or @($pv38.Lines).Count -ne 2) { throw 'Never-touch preview did not list the two new lines' }
            $mj = Merge-NeverTouchFile $srcNt $dstJs
            if ($mj.Ok -or [IO.File]::ReadAllText($dstJs) -notmatch '^\{') { throw 'Never-touch merge wrote into a .json file' }
            $mg = Merge-NeverTouchFile $srcNt $dstNt
            $got = [IO.File]::ReadAllText($dstNt)
            if ($mg.Added -ne 2 -or $got -notmatch 'keep-me' -or $got -notmatch 'startup: extra' -or $got -notmatch 'C:\\Tools\\Old' -or $got -notmatch 'C:\\Tools\\New' -or @([regex]::Matches($got, '(?i)keep-me')).Count -ne 1) { throw 'Never-touch merge removed or duplicated lines' }
            if (@(Get-ChildItem -LiteralPath $ntDir -Filter '*.tmp').Count -gt 0 -or @(Get-ChildItem -LiteralPath $ntDir -Filter '*.bak').Count -gt 0) { throw 'Never-touch merge left clutter' }
            St-Ok 'neverpack380' 'Never-touch pack previews the new lines, merges into .txt only, never removes lines, leaves no clutter'

            $pk = $null
            try { $pk = New-BackupFirstPicker } catch { $pk = $null }
            if (-not $pk) { throw 'Back up files first picker was not built' }
            if (@($pk.Boxes | Where-Object { $_.IsChecked }).Count -ne 0) { throw 'Back up files first pre-ticked a folder' }
            $ba = @(Get-BackupFirstArgs 'C:\a' 'E:\b' -List -Fat32 $true)
            if (-not (Test-BackupFirstArgsSafe $ba) -or ($ba -join ' ') -notmatch '/L' -or ($ba -join ' ') -notmatch '/XA:O' -or ($ba -join ' ') -match '(?i)/MIR|/PURGE|/MOV') { throw 'Backup robocopy options are unsafe' }
            if (Test-BackupFirstArgsSafe @('a', 'b', '/MIR')) { throw 'Backup guard let /MIR through' }
            St-Ok 'backup380' 'Back up files first: nothing pre-ticked, /L preview, copy only (never /MIR, /PURGE or /MOVE), cloud-only skipped'

            $badNt = Join-Path $ntDir 'broken-never-touch.json'
            Set-Content -LiteralPath $badNt -Value '{ this is not json' -Encoding ASCII
            $oldNtPath = $global:TK.NeverTouchPath
            $global:TK.NeverTouchPath = $badNt
            [void](Initialize-NeverTouchLists)
            $ntProb = Get-NeverTouchProblem
            $ntBlockClean = Test-IsNeverTouchChangeBlocked 'clean up this PC'
            $ntBlockUndo = Test-IsNeverTouchChangeBlocked 'undo a change'
            $ntAllowed = Confirm-ChangesAllowed 'clean up this PC'
            [void](Show-RepairDriveBanner)
            $ntBanner = [string](N 'RepairDriveBannerText').Text
            $ntVis = [string](N 'RepairDriveBanner').Visibility
            try { Save-Render $root (Join-Path $SelfTestOut '38-never-touch-blocked.png') 1040 700 } catch { }
            $global:TK.NeverTouchPath = $oldNtPath
            [void](Initialize-NeverTouchLists)
            [void](Show-RepairDriveBanner)
            if (-not $ntProb -or -not $ntBlockClean -or $ntBlockUndo -or $ntAllowed) { throw 'An unreadable never-touch file must block changes (but not Undo)' }
            if ($ntVis -ne 'Visible' -or $ntBanner -notmatch 'will not change anything') { throw 'Never-touch problem banner was not shown' }
            if (Get-NeverTouchProblem) { throw 'Never-touch problem did not clear after the file was fixed' }
            St-Ok 'neverfail380' 'Unreadable never-touch file fails closed with a visible banner; Undo still works'

            $prot = @(Get-ProtectedOnThisPcLines)
            if ($prot.Count -lt 3 -or ($prot -join ' ') -notmatch '(?i)never-touch') { throw 'Protected on this PC list is empty' }
            Show-ProtectedOnThisPcUi
            if (-not $script:LastProtectedText) { throw 'Protected on this PC UI did not build its text' }
            St-Ok 'protected380' 'Protected on this PC lists built-in protections, the live wallpaper and never-touch lines'

            $dv = Get-DiskErrorVerdict ([pscustomobject]@{ Status = 'OK'; Days = 30; Events = @([pscustomobject]@{ Id = 153; Provider = 'disk'; Time = '2026-11-20 10:00' }) })
            if ($dv.Level -ne 'Look' -or $dv.Text -notmatch 'retried') { throw 'Disk error card is wrong' }
            $uv = Get-UpgradeVerdict ([pscustomobject]@{ SlotsTotal = 4; SlotsUsed = 2; MaxGB = 128; InstalledGB = 32; Board = 'Board X'; Bios = '1.0'; BiosDate = '2021-01-01'; IsLaptop = $true })
            if ($uv.Text -notmatch '2 free' -or $uv.Text -notmatch '(?i)laptop') { throw 'Upgrade card is wrong' }
            St-Ok 'cards380' 'Disk errors (storage drivers only, 30 days) and Upgrade options (slots, max, BIOS, laptop caveat) cards'

            $global:TK.Session = $oldSess



            # 2.1.0 shareable summary of this check (render only; not saved, not copied)
            $script:HealthSnap = $hs
            $script:ShareSecretsFor = $null; $script:ShareSecretsList = $null
            $shd = Show-ShareSummary -NoShow
            $stTime1 = $script:LastShareTiming
            $stx = [string]$script:LastShareText
            if (-not $stx.StartsWith('Made by PC Tune-up Toolkit v' + $global:TK.Version + ', nothing was changed to make this.')) { throw 'Shareable summary header is wrong' }
            $leak = @(@($env:COMPUTERNAME, $env:USERNAME) | Where-Object { $_ -and $_.Length -ge 3 -and $_ -notmatch $global:TK.ShareSecretIgnore -and $stx -match ('(?i)(?<![A-Za-z0-9])' + [regex]::Escape($_) + '(?![A-Za-z0-9])') })
            if ($leak.Count -gt 0) { throw 'Shareable summary still shows the PC name or user name' }
            Save-Render $shd.FindName('DlgRoot') (Join-Path $SelfTestOut '37-share-summary.png') 700 620
            $shd.Close()
            St-Ok 'share' 'shareable summary (header exact, PC name and user name hidden, not saved)'
            # Copy text: the dialog stays open and says "Copied". A stand-in replaces the clipboard, so nothing is copied.
            $shd2 = Show-ShareSummary -NoShow
            $realSetter = $script:ShareClipboardSetter
            $script:StCopied = $null
            $script:ShareClipboardSetter = { param([string]$T) $script:StCopied = $T }
            try { $script:LastShareCopy.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent))) } finally { $script:ShareClipboardSetter = $realSetter }
            if ($script:StCopied -ne $script:LastShareText) { throw 'Copy text did not hand the summary to the clipboard' }
            if ([string]$script:LastShareCopy.Content -ne 'Copied' -or [string]$script:LastShareCopyNote.Text -ne $global:TK.ShareCopiedText) { throw 'Copy text did not say Copied' }
            if ($null -ne $shd2.Tag) { throw 'Copy text closed the summary dialog' }
            Save-Render $shd2.FindName('DlgRoot') (Join-Path $SelfTestOut '38-share-copied.png') 700 620
            $shd2.Close()
            St-Ok 'sharecopy' 'shareable summary: Copy text says "Copied" and the dialog stays open (clipboard stand-in, nothing copied)'
            # 2.1 b3 timing: the first build reads the private-value list; the second (Copy text check) reuses it.
            $stTime2 = $script:LastShareTiming
            $ic = [Globalization.CultureInfo]::InvariantCulture
            $stLine = ('summary built in ' + $stTime1.Total.ToString('0.0', $ic) + ' s (private-value list ' + $stTime1.Secrets.ToString('0.0', $ic) + ' s, ' + $stTime1.Count + ' values); again from the kept list ' + $stTime2.Total.ToString('0.00', $ic) + ' s; limit ' + $global:TK.ShareTimeLimitSec + ' s')
            if ($stTime1.Cached -or -not $stTime2.Cached -or $stTime2.Count -ne $stTime1.Count) { throw ('Shareable summary: private-value list not kept correctly (' + $stLine + ')') }
            if ($stTime1.Total -gt $global:TK.ShareTimeLimitSec -or $stTime2.Total -gt $global:TK.ShareTimeLimitSec) { throw ('Shareable summary too slow: ' + $stLine) }
            St-Ok 'sharetime' $stLine
            # 3.0.0 short share by default; full text one click away; same redaction on both.
            $shd3 = Show-ShareSummary -NoShow
            $short3 = [string]$script:LastShareText
            if (-not $short3.StartsWith('Made by PC Tune-up Toolkit v' + $global:TK.Version + ', nothing was changed to make this.')) { throw 'Short shareable summary header is wrong' }
            if ($short3 -match '(?i)Work or school') { throw 'Short shareable summary includes Work or school' }
            $leakS = @(@($env:COMPUTERNAME, $env:USERNAME) | Where-Object { $_ -and $_.Length -ge 3 -and $_ -notmatch $global:TK.ShareSecretIgnore -and $short3 -match ('(?i)(?<![A-Za-z0-9])' + [regex]::Escape($_) + '(?![A-Za-z0-9])') })
            if ($leakS.Count -gt 0) { throw 'Short shareable summary still shows the PC name or user name' }
            if ($short3 -match '(?m)^Results:') { throw 'Short shareable summary should not use the full Results list' }
            if (-not $script:LastShareToggle -or [string]$script:LastShareToggle.Content -ne 'Show the full summary') { throw 'Show the full summary button is missing' }
            $script:LastShareToggle.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent)))
            $full3 = [string]$script:LastShareText
            if (-not $full3.StartsWith('Made by PC Tune-up Toolkit v' + $global:TK.Version + ', nothing was changed to make this.')) { throw 'Full shareable summary header is wrong' }
            if ($full3 -notmatch '(?m)^Results:') { throw 'Full shareable summary is missing the Results list' }
            if ($full3 -match '(?i)Work or school') { throw 'Full shareable summary includes Work or school' }
            $leakF = @(@($env:COMPUTERNAME, $env:USERNAME) | Where-Object { $_ -and $_.Length -ge 3 -and $_ -notmatch $global:TK.ShareSecretIgnore -and $full3 -match ('(?i)(?<![A-Za-z0-9])' + [regex]::Escape($_) + '(?![A-Za-z0-9])') })
            if ($leakF.Count -gt 0) { throw 'Full shareable summary still shows the PC name or user name' }
            Save-Render $shd3.FindName('DlgRoot') (Join-Path $SelfTestOut '55-share-full.png') 700 620
            $shd3.Close()
            St-Ok 'share300' 'short shareable summary by default; full summary one click away; both hide PC name, user name and Work or school'
            if ($hs.Space) {

                $spd = Show-ToolDialog 'Where the space goes' ([string]$hs.Space.Note) @(@{ Text = 'Close'; Value = 'ok'; Kind = 'red' }) (New-SpaceList $hs.Space) 640 -NoShow
                Save-Render $spd.FindName('DlgRoot') (Join-Path $SelfTestOut '10-space-list.png') 640 640
                $spd.Close()
                St-Ok 'space' ('space list (' + @($hs.Space.Games).Count + ' ' + (Select-Plural @($hs.Space.Games).Count 'game install' 'game installs') + ', list only)')
            } else { St-Skip 'space' 'space list: the health check returned no space data' }
        } else { foreach ($sk in @('health', 'detailview', 'quiet300', 'share', 'sharecopy', 'sharetime', 'share300', 'space')) { St-Skip $sk ($sk + ': skipped because -SkipHealth was given') } }

        # Progress screen with sample states (render only - nothing runs)
        $script:StepDefs = @(Get-QuickJobStepDefs)
        $panel = N 'StepsPanel'; $panel.Children.Clear(); $script:StepRows = @()
        foreach ($d in $script:StepDefs) { $r = New-StepRow $d; $script:StepRows += $r; [void]$panel.Children.Add($r.Root) }
        $sync.Steps.Clear()
        $sync.Steps[0] = @{ State = 'done'; Detail = 'Saved in the Reports folder.' }
        $sync.Steps[1] = @{ State = 'done'; Detail = 'Created: PC Tune-up Toolkit before changes (sample)' }
        $sync.Steps[2] = @{ State = 'done'; Detail = 'Freed 2.40 GB. (sample)' }
        $sync.Steps[3] = @{ State = 'done'; Detail = 'Freed 310.0 MB. (sample)' }
        $sync.Steps[4] = @{ State = 'running'; Detail = '' }
        $sync.Freed = [double]2.7GB; $sync.Slow = $true
        Show-View 'ViewProgress'
        Update-ProgressView
        Save-Render $root (Join-Path $SelfTestOut '03-progress-sample.png') 1040 900
        St-Ok 'progress' 'progress screen (sample data)'

        Show-Done ([pscustomobject]@{ Stopped = ''; Freed = [double]2.9GB; Session = $SelfTestOut; Compare = $null; FreeBefore = [double]180GB; FreeAfter = [double]182.9GB; FreeStartTime = '2026-11-11 00:46:40'; FreeEndTime = '2026-11-11 00:48:09'; GapNote = ''; StartupBefore = 12; StartupAfter = 9; Failed = 0 })
        if ((N 'DoneGapBox').Visibility -ne 'Collapsed') { throw 'Gap note shown when there was no gap' }
        Save-Render $root (Join-Path $SelfTestOut '05-done-sample.png')
        St-Ok 'done' 'done screen (sample data, no gap note)'

        # Gap note maths, using the real 2026-11-11 00:23 run (Steam installed a 4.15 GB game mid-job).
        $n1 = Get-FreeSpaceGapNote 203566354432 204075347968 4883195365
        if ($n1 -ne 'Other programs used about 4.1 GB while the toolkit ran (for example, a download or update), so free space went up by less than the amount deleted.') { throw ('Gap note wrong: ' + $n1) }
        if (Get-FreeSpaceGapNote 100GB (100GB + 4.4GB) 4.6GB) { throw 'Gap note shown for a 0.2 GB gap (limit is 500 MB)' }
        if (-not (Get-FreeSpaceGapNote 100GB (100GB + 4.0GB) 4.6GB)) { throw 'Gap note missing for a 0.6 GB gap' }
        if (Get-FreeSpaceGapNote 100GB (100GB + 5GB) 4.6GB) { throw 'Gap note shown when free space went up MORE than deleted' }
        St-Ok 'gapmaths' ('gap note maths: "' + $n1 + '"')
        Show-Done ([pscustomobject]@{ Stopped = ''; Freed = [double]4883195365; Session = $SelfTestOut; Compare = $null; FreeBefore = [double]203566354432; FreeAfter = [double]204075347968; FreeStartTime = '2026-11-11 00:46:40'; FreeEndTime = '2026-11-11 00:48:09'; GapNote = $n1; StartupBefore = 13; StartupAfter = 13; Failed = 0 })
        if ((N 'DoneGapBox').Visibility -ne 'Visible' -or (N 'DoneGap').Text -ne $n1) { throw 'Gap note not shown on the Done screen' }
        Save-Render $root (Join-Path $SelfTestOut '05b-done-gap.png')
        St-Ok 'gapnote' 'done screen shows the gap note (real 00:23 run numbers)'

        $sd = Show-ToolDialog 'Run the full safe cleanup?' (Get-SafeCleanupConfirmText) $script:StartDlgButtons $null 560 -NoShow
        Save-Render $sd.FindName('DlgRoot') (Join-Path $SelfTestOut '09-start-dialog.png') 560 520
        $sd.Close()
        St-Ok 'startpop' 'start pop-up with the download tip'

        Show-CleanPicker
        Save-Render $root (Join-Path $SelfTestOut '06-clean-picker.png') 1040 820
        St-Ok 'picker' 'clean picker'

        Show-UndoView
        Save-Render $root (Join-Path $SelfTestOut '07-undo.png')
        St-Ok 'undo' ('undo screen (' + @($script:UndoDirs).Count + ' ' + (Select-Plural @($script:UndoDirs).Count 'job' 'jobs') + ' with undo records)')

        $items = @()
        $si = @(Get-StartupItems)
        for ($i = 0; $i -lt $si.Count; $i++) { $items += @{ Number = ($i + 1); Name = (Get-FriendlyStartupName $si[$i]); Scope = [string]$si[$i].Scope; State = [string]$si[$i].State; Protected = [string](Get-StartupProtection $si[$i]); Caution = [bool](Get-StartupAskKind $si[$i]); Ask = [string](Get-StartupAskKind $si[$i]); Command = '' } }
        $dlg = Show-ToolDialog 'Startup apps' $script:StartupDlgText $script:StartupDlgButtons (New-StartupChooser $items) 620 -NoShow
        Save-Render $dlg.FindName('DlgRoot') (Join-Path $SelfTestOut '08-startup-dialog.png') 620 640
        St-Ok 'startup' ('startup dialog (' + $items.Count + ' entries)')
        $dlg.Close()

        # Uninstall apps: sample data only. Nothing is ever uninstalled in the self-test
        # (no worker is started, and the sample rows have no uninstall command).
        # PCTK_SELFTEST_REALAPPS=1 shows this PC's real list (read-only listing; nothing is uninstalled).
        if ($env:PCTK_SELFTEST_REALAPPS -eq '1') {
            $swList = [Diagnostics.Stopwatch]::StartNew()
            $script:AppList = @(Get-InstalledApps)
            St-Ok 'realapps' ('real app list read in ' + [math]::Round($swList.Elapsed.TotalSeconds, 1) + ' s (' + $script:AppList.Count + ' apps, ' + @($script:AppList | Where-Object { $_.Protected }).Count + ' protected)')
        } else { $script:AppList = @(Get-UninstallSampleApps); St-Skip 'realapps' 'real app list: PCTK_SELFTEST_REALAPPS is not 1, so the sample app list is used (nothing is read)' }
        $script:UninstallPicked = @{}
        Show-View 'ViewUninstall'
        Update-UninstallList
        if (@($script:UninstallBoxes | Where-Object { $_.IsChecked }).Count -ne 0) { throw 'An app was ticked by default' }
        $protIds = @($script:AppList | Where-Object { $_.Protected } | ForEach-Object { [string]$_.Id })
        if (@($script:UninstallBoxes | Where-Object { $_.IsEnabled -and ($protIds -contains [string]$_.Tag) }).Count -ne 0) { throw 'A protected app could be ticked' }
        if ((N 'UninstallGo').IsEnabled) { throw 'Uninstall button enabled with nothing ticked' }
        Save-Render $root (Join-Path $SelfTestOut '11-uninstall-list.png') 1040 820
        St-Ok 'uninstall' ('uninstall list (' + $script:AppList.Count + ' apps, ' + $protIds.Count + ' protected, nothing ticked)')
        if ($env:PCTK_SELFTEST_REALAPPS -eq '1') {
            (N 'UninstallFilter').SelectedIndex = 3
            Update-UninstallList
            Save-Render $root (Join-Path $SelfTestOut '15-uninstall-list-unprotected.png') 1040 820
            (N 'UninstallFilter').SelectedIndex = 0
            $script:AppList = @($script:AppList | Sort-Object { -not $_.Protected }, { -[double]$_.Bytes })
            Update-UninstallList
            Save-Render $root (Join-Path $SelfTestOut '16-uninstall-list-protected-first.png') 1040 820
            St-Ok 'realviews' 'real list views (unprotected only; protected first)'
        } else { St-Skip 'realviews' 'real list views: PCTK_SELFTEST_REALAPPS is not 1' }
        # Redraw check: tick a caution app and an orphaned folder, redraw (as a search or filter change does), and the ticks must still show.
        $redrawPick = @($script:AppList | Where-Object { -not $_.Protected -and $_.Caution -and -not ($_.NeedsAdmin -and -not $script:IsAdmin) } | Select-Object -First 2)
        if ($redrawPick.Count -gt 0) {
            $script:UninstallPicked = @{}
            foreach ($rp in $redrawPick) { $script:UninstallPicked[[string]$rp.Id] = $true }
            Update-UninstallList
            $shownTicked = @($script:UninstallBoxes | Where-Object { $_.IsChecked })
            if ($shownTicked.Count -ne @(Get-PickedApps).Count -or $shownTicked.Count -ne $redrawPick.Count) { throw ('Ticks lost on redraw: ' + $shownTicked.Count + ' shown, ' + @(Get-PickedApps).Count + ' picked') }
            if (-not (N 'UninstallGo').IsEnabled -or [string](N 'UninstallGo').Content -ne ('Uninstall ' + $redrawPick.Count + ' selected')) { throw 'Uninstall button does not match the ticks after a redraw' }
            St-Ok 'redraw' ('ticks kept on redraw (' + (($redrawPick | ForEach-Object { $_.Name }) -join ', ') + ')')
            $script:UninstallPicked = @{}
            Update-UninstallList
        } else { St-Skip 'redraw' 'ticks kept on redraw: the app list has no caution app to tick' }
        $samplePick = @($script:AppList | Where-Object { -not $_.Protected } | Select-Object -First 2)
        $cautionPick = @($script:AppList | Where-Object { -not $_.Protected -and $_.Caution } | Select-Object -First 1)
        if ($cautionPick.Count -gt 0 -and $samplePick -notcontains $cautionPick[0]) { $samplePick += $cautionPick[0] }
        $ud = Show-UninstallConfirm $samplePick -NoShow
        Save-Render $ud.FindName('DlgRoot') (Join-Path $SelfTestOut '12-uninstall-confirm.png') 600 560
        $ud.Close()
        St-Ok 'confirm' 'uninstall confirm dialog (says it can''t be undone)'
        $orphanPick = @($script:AppList | Where-Object { [string]$_.Source -eq 'Orphaned folder' -and -not $_.Protected } | Select-Object -First 1)
        if ($orphanPick.Count -gt 0) {
            $od = Show-UninstallConfirm $orphanPick -NoShow
            Save-Render $od.FindName('DlgRoot') (Join-Path $SelfTestOut '19-orphan-confirm.png') 600 560
            $od.Close()
            St-Ok 'orphan' ('orphaned folder confirm (' + $orphanPick[0].Name + ', deletes files directly)')
        } else { St-Skip 'orphan' 'orphaned folder confirm: the app list has no orphaned folder' }
        $sampleLeft = @(
            @{ Number = 1; AppName = 'Sample Video Editor'; Kind = 'Folder'; Path = 'C:\Program Files\Sample Video Editor'; Bytes = [double]418MB; Strong = $true; Reason = 'Its install folder' },
            @{ Number = 2; AppName = 'Sample Video Editor'; Kind = 'Folder'; Path = 'C:\Users\Example\AppData\Roaming\Sample Video Editor'; Bytes = [double]96MB; Strong = $true; Reason = 'Folder named after the app' },
            @{ Number = 3; AppName = 'Sample Video Editor'; Kind = 'Folder'; Path = 'C:\ProgramData\Example Software'; Bytes = [double]12MB; Strong = $false; Reason = 'Publisher folder (no other installed app is from this publisher)' },
            @{ Number = 4; AppName = 'Sample Video Editor'; Kind = 'Registry'; Path = 'HKCU:\Software\Example Software\Sample Video Editor'; Bytes = [double]0; Strong = $true; Reason = 'Settings key under the publisher' }
        )
        $ld = Show-ToolDialog 'Delete leftovers?' (Get-LeftoverDlgText $sampleLeft) $script:LeftoverDlgButtons (New-LeftoverChooser $sampleLeft) 680 -NoShow
        if (@($script:LeftoverBoxes | Where-Object { $_.IsChecked }).Count -ne 3) { throw 'Leftovers: only the strong matches should be ticked' }
        Save-Render $ld.FindName('DlgRoot') (Join-Path $SelfTestOut '13-uninstall-leftovers.png') 680 560
        $ld.Close()
        St-Ok 'leftovers' 'leftovers dialog (strong matches ticked, publisher folder not)'
        # 1.6.0 cards with sample data (render only - nothing is read or changed)
        $v16 = New-Object System.Windows.Controls.StackPanel
        $v16.Background = (New-Brush '#F6F7F9')
        $sampleBoot = [pscustomobject]@{ Status = 'OK'; Message = ''; Days = 30; Boots = @([pscustomobject]@{ When = (Get-Date).AddHours(-3); Seconds = 48 }, [pscustomobject]@{ When = (Get-Date).AddDays(-1); Seconds = 41 }); Flagged = @([pscustomobject]@{ Kind = 'app'; Name = 'Sample Updater'; Times = 2; LastSeen = (Get-Date) }, [pscustomobject]@{ Kind = 'service'; Name = 'Sample Sync Service'; Times = 1; LastSeen = (Get-Date) }) }
        $sampleTrim = [pscustomobject]@{ Ntfs = 'On'; Refs = $null; Source = 'fsutil'; TaskState = 'Ready'; Volumes = @(); VolumeError = ''; Ssds = @('C:'); Hdds = @('D:') }
        $sampleSnap = [pscustomobject]@{ BootPerf = $sampleBoot; Trim = $sampleTrim }
        foreach ($sc in @(Get-V160HealthCards $sampleSnap)) { [void]$v16.Children.Add((New-Card $sc.Title $sc.Level ([string]$sc.Text) ([string]$sc.Sub) $sc.Buttons)) }
        $nb = [pscustomobject]@{ Status = 'NeedsAdmin'; Message = 'Windows only lets administrators read its startup log, so this could not be checked. Choose Restart as admin and say Yes to the Windows prompt to see it.'; Boots = @(); Flagged = @(); Days = 30 }
        foreach ($sc in @(Get-V160HealthCards ([pscustomobject]@{ BootPerf = $nb }))) { [void]$v16.Children.Add((New-Card $sc.Title $sc.Level ([string]$sc.Text) ([string]$sc.Sub) $sc.Buttons)) }
        $vc = Get-VbsCard ([pscustomobject]@{ MemoryIntegrity = 'On'; VmPlatform = 'Off' })
        [void]$v16.Children.Add((New-Card $vc.Title $vc.Level $vc.Text $vc.Sub $vc.Buttons))
        Save-Render $v16 (Join-Path $SelfTestOut '22-v160-cards.png') 640 900
        St-Ok 'v160' '1.6.0 cards (slow startup, SSD TRIM, Memory Integrity) with sample data'
        $dgc = Get-DualGpuCard ([pscustomobject]@{ Show = $true; Integrated = @('Intel(R) UHD Graphics'); Discrete = @('NVIDIA GeForce RTX 4060 Laptop GPU'); Gpus = @() })
        $dgp = New-Object System.Windows.Controls.StackPanel; $dgp.Background = (New-Brush '#F6F7F9')
        [void]$dgp.Children.Add((New-Card $dgc.Title $dgc.Level $dgc.Text $dgc.Sub $dgc.Buttons))
        Save-Render $dgp (Join-Path $SelfTestOut '24-dualgpu-card.png') 640 320
        $sampleRows = @(
            [pscustomobject]@{ Name = 'Sample Shooter'; Launcher = 'Steam'; Exe = 'C:\Games\Sample Shooter\Shooter.exe'; Tickable = $true; Status = 'Would write: C:\Games\Sample Shooter\Shooter.exe' },
            [pscustomobject]@{ Name = 'Sample Racer'; Launcher = 'Epic Games'; Exe = 'C:\Games\Sample Racer\Racer.exe'; Tickable = $false; Status = 'C:\Games\Sample Racer\Racer.exe already set by you (power saving), left alone.' },
            [pscustomobject]@{ Name = 'Sample Puzzle'; Launcher = 'GOG'; Exe = ''; Tickable = $false; Status = 'Main program not found for sure, so this game can''t be ticked.' }
        )
        $gpd = Show-GpuPrefDialog $sampleRows -NoShow
        if (@($script:GpuBoxes | Where-Object { $_.IsChecked }).Count -ne 0) { throw 'Strong GPU list must start with nothing ticked' }
        if (@($script:GpuBoxes | Where-Object { $_.IsEnabled }).Count -ne 1) { throw 'Only rows with a confident program may be tickable' }
        Save-Render $gpd.FindName('DlgRoot') (Join-Path $SelfTestOut '25-dualgpu-list.png') 700 620
        $gpd.Close()
        St-Ok 'gpu' 'strong GPU card and list (nothing ticked, unsure rows locked)'
        # 1.7.0 old app data: sample rows only, nothing is scanned or moved.
        $adRows = @(Get-AppDataSampleRows)
        $add = Show-AppDataDialog $adRows -NoShow
        if (@($script:AppDataBoxes | Where-Object { $_.IsChecked }).Count -ne 0) { throw 'Old app data must start with nothing ticked' }
        if (@($script:AppDataBoxes).Count -ne @($adRows | Where-Object { $_.Tickable }).Count) { throw 'Program Files rows must have no tick box' }
        if ([string]$add.FindName('DlgText').Text -notmatch '50 MB' -or [string]$add.FindName('DlgText').Text -notmatch '90 days' -or [string]$add.FindName('DlgText').Text -notmatch 'Program Files folders are list only') { throw 'Old app data help text is missing a threshold' }
        if ([string]$add.FindName('DlgText').Text -notmatch '^5 folders \(') { throw 'Old app data summary wording' }
        Save-Render $add.FindName('DlgRoot') (Join-Path $SelfTestOut '26-appdata-list.png') 720 760
        $add.Close()
        $spc = @(Get-SpaceCards ([pscustomobject]@{ Disks = @(); Space = [pscustomobject]@{ Biggest = @(); Games = @(); GamesBytes = 0; Note = '' } }))
        if (@($spc | Where-Object { $_.Title -eq 'Where the space goes' -and @($_.Buttons | Where-Object { $_.Action -eq 'appdata' }).Count -eq 1 }).Count -ne 1) { throw 'Space card has no Old app data button' }
        St-Ok 'appdata' 'old app data list (nothing ticked, Program Files rows list only, thresholds in the help)'
        # 1.8.0 cards with sample data (render only - nothing is pinged, read or changed)
        $v18 = New-Object System.Windows.Controls.StackPanel
        $v18.Background = (New-Brush '#F6F7F9')
        $pfLevels = @()
        foreach ($pf in @(Get-PageFileSamples)) { $pc = Get-PageFileCard $pf; $pfLevels += $pc.Level; [void]$v18.Children.Add((New-Card $pc.Title $pc.Level ([string]$pc.Text) ([string]$pc.Sub) $pc.Buttons)) }
        if (($pfLevels -join ',') -ne 'Good,Attention,Attention') { throw ('Page file sample levels: ' + ($pfLevels -join ',')) }
        $v18cards = @(Get-V180HealthCards ([pscustomobject]@{ Dummy = 1 }) $false)
        foreach ($sc in $v18cards) { [void]$v18.Children.Add((New-Card $sc.Title $sc.Level ([string]$sc.Text) ([string]$sc.Sub) $sc.Buttons ([bool]$sc.NeedsAdmin))) }
        $rc = @($v18cards | Where-Object { $_.Title -eq 'Windows system files' })
        if ($rc.Count -ne 1 -or -not $rc[0].NeedsAdmin -or @($rc[0].Buttons).Count -ne 0 -or [string]$rc[0].Sub -notmatch [regex]::Escape($global:TK.NeedsAdminHow)) { throw 'Windows system files card must show Needs admin (and no buttons) when not elevated' }
        $mOn = Get-MouseAccelCard (ConvertTo-MouseAccelInfo '1' '6' '10' $null)
        $mOff = Get-MouseAccelCard (ConvertTo-MouseAccelInfo '0' '0' '0' $null)
        if ($mOn.Fix -or @($mOn.Buttons | Where-Object { $_.Action -eq 'fix:mouseaccel' }).Count -ne 1 -or @($mOff.Buttons).Count -ne 0) { throw 'Mouse acceleration card buttons' }
        foreach ($mc in @($mOn, $mOff)) { [void]$v18.Children.Add((New-Card $mc.Title $mc.Level $mc.Text $mc.Sub $mc.Buttons)) }
        Save-Render $v18 (Join-Path $SelfTestOut '27-v180-cards.png') 640 1700
        St-Ok 'v180' '1.8.0 cards (page file x3, connection, Windows files with Needs admin, mouse acceleration on/off) with sample data'
        # 1.9.0 cards with sample data (render only - no log or drive is read)
        $v19 = New-Object System.Windows.Controls.StackPanel
        $v19.Background = (New-Brush '#F6F7F9')
        $crLevels = @()
        foreach ($cx in @(Get-CrashSamples)) { $cc = Get-CrashCard $cx; $crLevels += $cc.Level; [void]$v19.Children.Add((New-Card $cc.Title $cc.Level ([string]$cc.Text) ([string]$cc.Sub) $cc.Buttons)) }
        if (($crLevels -join ',') -ne 'Good,Attention,Unknown,Good') { throw ('Crash sample levels: ' + ($crLevels -join ',')) }
        $stLevels = @(); $stAdmin = @(); $stBadge = @()
        foreach ($sx in @(Get-StorageSamples)) {
            $scd = Get-StorageCard ([pscustomobject]@{ DriveHealth = $sx.Drives; RanAsAdmin = [bool]$sx.Admin; Disks = @(); SystemDrive = 'C:' }) ([bool]$sx.Admin)
            $stLevels += $scd.Level; $stAdmin += [bool]$scd.NeedsAdmin
            [void]$v19.Children.Add((New-Card $scd.Title $scd.Level ([string]$scd.Text) ([string]$scd.Sub) $scd.Buttons ([bool]$scd.NeedsAdmin) ([string]$scd.BadgeText)))
            $stBadge += [string]$scd.BadgeText
        }
        if ($stBadge[1] -ne 'Good (basic check)' -or @($stBadge | Where-Object { $_ }).Count -ne 1) { throw ('Storage badge labels: ' + ($stBadge -join '|')) }
        # The basic-check storage card on its own, so its badge can be seen up close.
        $sx1 = @(Get-StorageSamples)[1]
        $scb = Get-StorageCard ([pscustomobject]@{ DriveHealth = $sx1.Drives; RanAsAdmin = $false; Disks = @(); SystemDrive = 'C:' }) $false
        $bcard = New-Card $scb.Title $scb.Level ([string]$scb.Text) ([string]$scb.Sub) $scb.Buttons ([bool]$scb.NeedsAdmin) ([string]$scb.BadgeText)
        $bwrap = New-Object System.Windows.Controls.StackPanel; $bwrap.Background = (New-Brush '#F6F7F9'); [void]$bwrap.Children.Add($bcard)
        Save-Render $bwrap (Join-Path $SelfTestOut '33-storage-basic-card.png') 640 360
        St-Ok 'storage' 'storage card without admin: badge reads GOOD (BASIC CHECK) next to Needs admin'
        if (($stLevels -join ',') -ne 'Good,Good,Look,Attention,Unknown') { throw ('Storage sample levels: ' + ($stLevels -join ',')) }
        if (-not $stAdmin[1] -or $stAdmin[0] -or $stAdmin[4]) { throw 'Storage card must show Needs admin only when counters need admin' }
        Save-Render $v19 (Join-Path $SelfTestOut '30-v190-cards.png') 640 2400
        St-Ok 'v190' '1.9.0/1.10.0 cards (crashes: quiet, mixed, no Reliability data = Not checked, freezes + lone driver note; storage: healthy, basic check + Needs admin, borderline, failing, no counters = Not checked) with sample data'
        # 1.10.0 cards with sample data (render only - powercfg and the startup log are not read)
        $v110 = New-Object System.Windows.Controls.StackPanel
        $v110.Background = (New-Brush '#F6F7F9')
        $spLevels = @(); $spAdmin = @()
        foreach ($kx in @('desktop', 'laptop')) {
            $spc = Get-SleepPowerCard (New-SleepPowerSample $kx); $spLevels += $spc.Level; $spAdmin += [bool]$spc.NeedsAdmin
            [void]$v110.Children.Add((New-Card $spc.Title $spc.Level ([string]$spc.Text) ([string]$spc.Sub) $spc.Buttons ([bool]$spc.NeedsAdmin)))
        }
        if (($spLevels -join ',') -ne 'Info,Look' -or -not $spAdmin[0] -or $spAdmin[1]) { throw ('Sleep sample levels: ' + ($spLevels -join ',') + ' admin ' + ($spAdmin -join ',')) }
        $btLevels = @(); $btAdmin = @()
        foreach ($kx in @('steady', 'slower', 'admin', 'empty')) {
            $btc = Get-BootTrendCard (New-BootTrendSample $kx); $btLevels += $btc.Level; $btAdmin += [bool]$btc.NeedsAdmin
            [void]$v110.Children.Add((New-Card $btc.Title $btc.Level ([string]$btc.Text) ([string]$btc.Sub) $btc.Buttons ([bool]$btc.NeedsAdmin)))
        }
        if (($btLevels -join ',') -ne 'Good,Look,Unknown,Unknown' -or -not $btAdmin[2] -or $btAdmin[3]) { throw ('Boot trend sample levels: ' + ($btLevels -join ',')) }
        Save-Render $v110 (Join-Path $SelfTestOut '32-v1100-cards.png') 640 2200
        St-Ok 'v1100' '1.10.0 cards (sleep and battery: desktop with Needs admin, worn laptop battery; boot time: steady, slower, Needs admin = Not checked, empty = Not checked) with sample data'
        # 2.0.0 cards with sample data (render only - nothing is read, listed or changed)
        $v200 = New-Object System.Windows.Controls.StackPanel
        $v200.Background = (New-Brush '#F6F7F9')
        $chk200 = @()
        $add200 = {
            param($c)
            [void]$v200.Children.Add((New-Card $c.Title $c.Level ([string]$c.Text) ([string]$c.Sub) $c.Buttons ([bool]$c.NeedsAdmin) ([string]$c.BadgeText)))
            return ($c.Level + $(if ($c.BadgeText) { '(' + $c.BadgeText + ')' } else { '' }) + $(if ($c.NeedsAdmin) { '+admin' } else { '' }))
        }
        foreach ($kx in @('signedin', 'capped', 'signedout', 'none')) { $chk200 += (& $add200 (Get-OneDriveCard (New-OneDriveSample $kx))) }
        foreach ($kx in @('off', 'user', 'admin')) { $chk200 += (& $add200 (Get-RestorePointCard (New-RestorePointSample $kx))) }
        foreach ($kx in @('basic', 'admin-clean', 'events', 'dirty')) { $chk200 += (& $add200 (Get-DirtyVolumeCard (New-DirtyVolumeSample $kx))) }
        foreach ($kx in @('on', 'off', 'nohib')) { $chk200 += (& $add200 (Get-FastStartupCard (New-FastStartupSample $kx))) }
        foreach ($kx in @('blocks', 'quiet', 'off')) { $chk200 += (& $add200 (Get-CfaCard (New-CfaSample $kx))) }
        $chk200 += (& $add200 (Get-BootTrendCard (New-BootTrendSample 'badfields')))
        $want200 = 'Good,Good,Look,Info,Look,Good(Good (basic check))+admin,Good,Good(Good (basic check))+admin,Good,Look+admin,Attention,Info,Info,Info,Look,Good,Info,Unknown'
        if (($chk200 -join ',') -ne $want200) { throw ('2.0.0 sample levels: ' + ($chk200 -join ',')) }
        Save-Render $v200 (Join-Path $SelfTestOut '34-v200-cards.png') 640 4200
        St-Ok 'v200' '2.0.0 cards (OneDrive: signed in, estimate, signed out, not installed = Info; restore points: off, basic check + Needs admin, admin; disk check: basic check, clean, NTFS events, dirty; Fast Startup: on, off, off because hibernation is off; Controlled Folder Access: blocks, quiet, off = one info line; boot fail-safe = Not checked) with sample data'
        # 2.2.0 cards with sample data (render only - nothing is read or changed)
        $v220 = New-Object System.Windows.Controls.StackPanel
        $v220.Background = (New-Brush '#F6F7F9')
        $chk220 = @()
        $add220 = {
            param($c)
            [void]$v220.Children.Add((New-Card $c.Title $c.Level ([string]$c.Text) ([string]$c.Sub) $c.Buttons ([bool]$c.NeedsAdmin)))
            return ($c.Level + $(if ($c.NeedsAdmin) { '+admin' } else { '' }))
        }
        foreach ($kx in @('default', 'two', 'rtoff', 'third')) { $chk220 += (& $add220 (Get-AvCard (New-AvSample $kx))) }
        foreach ($kx in @('default', 'off', 'stale', 'nolog')) { $chk220 += (& $add220 (Get-TimeCard (New-TimeSample $kx))) }
        foreach ($kx in @('default', 'failed', 'files', 'store')) { $chk220 += (& $add220 (Get-RestartUpdateCard (New-RestartUpdateSample $kx))) }
        foreach ($kx in @('default', 'downloads', 'policy', 'onsafe')) { $chk220 += (& $add220 (Get-StorageSenseCard (New-StorageSenseSample $kx))) }
        foreach ($kx in @('default', 'off', 'na')) { $chk220 += (& $add220 (Get-UsbSuspendCard (New-UsbSuspendSample $kx) $false)) }
        $chk220 += (& $add220 (Get-UsbSuspendCard (New-UsbSuspendSample 'default') $true))
        $want220 = 'Good,Look,Attention,Good,Good,Look,Look,Info,Good,Look,Good,Info,Good,Look,Look,Good,Info,Info,Info,Info'
        if (($chk220 -join ',') -ne $want220) { throw ('2.2.0 sample levels: ' + ($chk220 -join ',')) }
        Save-Render $v220 (Join-Path $SelfTestOut '39-v220-cards.png') 640 4600
        St-Ok 'v220' '2.2.0 cards (antivirus: Defender, two antivirus apps, real-time off, third-party; clock (offline): synced today, sync off, last sync 40 days ago, no sync in the log; restart and failed updates: none, failed Windows update, file renames only = Good, Store app updates only = Info; Storage Sense: off, deletes Downloads, policy, on but safe; USB power saving: on, off, not read, laptop) with sample data'
        # Undo centre with sample records (render only - no undo.json or actions.json is read or written)
        $ucList = New-Object System.Windows.Controls.StackPanel
        $ucList.Background = (New-Brush '#F6F7F9')
        $ucE = @(
            [pscustomobject]@{ Id = 's1'; Type = 'RegistryDword'; Key = 'HKCU:\Software\Microsoft\GameBar'; Label = 'Game Bar: on -> off'; Time = '2026-11-18 20:01:00'; Reverted = $false },
            [pscustomobject]@{ Id = 's2'; Type = 'FastStartup'; Label = 'Fast Startup: on -> off'; Time = '2026-11-18 20:02:00'; Reverted = $false },
            [pscustomobject]@{ Id = 's3'; Type = 'PowerPlan'; Label = 'Power plan: Balanced -> High performance'; Time = '2026-11-18 20:03:00'; Reverted = $true },
            [pscustomobject]@{ Id = 's4'; Type = 'UsbSelectiveSuspend'; Label = 'USB selective suspend (plugged in, Balanced): on -> off'; Time = '2026-11-18 20:04:00'; Reverted = $false },
            [pscustomobject]@{ Id = 's5'; Type = 'StartupApproved'; Key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; ValueName = 'Sample App'; Label = 'Startup: Sample App'; Time = '2026-11-18 20:09:00'; Reverted = $false }
        )
        $ucA = @(
            [pscustomobject]@{ Time = '2026-11-18 20:00:00'; Category = 'Temp files'; What = 'Cleaned temp files (1.2 GB)'; HowToUndo = 'Not needed: temp files are throwaway; apps recreate what they need.' },
            [pscustomobject]@{ Time = '2026-11-18 20:05:00'; Category = 'Uninstall'; What = 'Uninstalled Sample App'; HowToUndo = 'Cannot be undone. Reinstall it from the maker''s website.' },
            [pscustomobject]@{ Time = '2026-11-18 20:06:00'; Category = 'Old app data'; What = 'Moved an old app folder to the Recycle Bin'; HowToUndo = 'Open the Recycle Bin, right-click the folder and choose Restore.' },
            [pscustomobject]@{ Time = '2026-11-18 20:07:00'; Category = 'Optional tweak'; What = 'Turned off Game Bar'; HowToUndo = 'Undo option in this toolkit, or Settings > Gaming' },
            [pscustomobject]@{ Time = '2026-11-18 20:08:00'; Category = 'Undo'; What = 'Undid: Power plan'; HowToUndo = '-' }
        )
        $ucCan = Add-UndoListContent $ucList $ucE $ucA $false
        $ucBadges = @($ucList.Children | Where-Object { $_ -is [System.Windows.Controls.Border] -and $_.Child -is [System.Windows.Controls.DockPanel] } | ForEach-Object { @($_.Child.Children | Where-Object { $_ -is [System.Windows.Controls.Border] }) } | ForEach-Object { [string]$_.Child.Text })
        $ucButtons = @($ucList.Children | Where-Object { $_ -is [System.Windows.Controls.Border] -and $_.Child -is [System.Windows.Controls.DockPanel] } | ForEach-Object { @($_.Child.Children | Where-Object { $_ -is [System.Windows.Controls.Button] }) })
        $ucNu = @(Get-NotUndoableActions $ucA)
        $ucTot = Get-UndoCentreTotals @([pscustomobject]@{ Entries = $ucE }) $false
        if ($ucCan -ne 2 -or $ucButtons.Count -ne 3 -or ($ucBadges -join ',') -ne $global:TK.NeedsAdminBadge) { throw ('Undo centre sample: can ' + $ucCan + ', buttons ' + $ucButtons.Count + ', badges ' + ($ucBadges -join ',')) }
        # Startup item: its own Undo button starts disabled, an unticked box enables it, and the warning is shown.
        $ucSb = @($ucButtons | Where-Object { [string]$_.Tag -eq 's5' })
        if ($ucSb.Count -ne 1 -or $ucSb[0].IsEnabled) { throw 'Undo centre: the startup item must not be a one-click undo (its button must start disabled)' }
        $ucRow = @($ucList.Children | Where-Object { $_ -is [System.Windows.Controls.Border] -and $_.Child -is [System.Windows.Controls.DockPanel] -and @($_.Child.Children | Where-Object { $_ -is [System.Windows.Controls.Button] -and [string]$_.Tag -eq 's5' }).Count -eq 1 })[0]
        $ucStack = @($ucRow.Child.Children | Where-Object { $_ -is [System.Windows.Controls.StackPanel] })[0]
        $ucCb = @($ucStack.Children | Where-Object { $_ -is [System.Windows.Controls.CheckBox] })
        $ucWarn = @($ucStack.Children | Where-Object { $_ -is [System.Windows.Controls.TextBlock] -and [string]$_.Text -match '^This turns Sample App back on at Windows startup\. Not part of "Undo changes"\.$' })
        if ($ucCb.Count -ne 1 -or [bool]$ucCb[0].IsChecked -or $ucWarn.Count -ne 1) { throw 'Undo centre: startup item needs the warning and its own unticked box' }
        if ($ucCb[0].GetType().GetMethod('RaiseEvent')) {
            $ucCb[0].IsChecked = $true; $ucCb[0].RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
            if (-not $ucSb[0].IsEnabled) { throw 'Undo centre: ticking the startup box must enable its Undo button' }
            $ucCb[0].IsChecked = $false; $ucCb[0].RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
            if ($ucSb[0].IsEnabled) { throw 'Undo centre: unticking the startup box must disable its Undo button again' }
        }
        if ((@($ucNu | ForEach-Object { $_.Kind }) -join ',') -ne 'nothing,never,manual') { throw ('Undo centre not-undoable kinds: ' + (@($ucNu | ForEach-Object { $_.Kind }) -join ',')) }
        if ($ucTot.Pending -ne 4 -or $ucTot.Blocked -ne 1 -or $ucTot.Separate -ne 1) { throw ('Undo centre totals: ' + $ucTot.Text) }
        Save-Render $ucList (Join-Path $SelfTestOut '40-undo-centre.png') 760 1000
        St-Ok 'undocentre' ('undo centre with sample records (2 can be undone, 1 locked with Needs admin, 1 already undone, 1 startup item with its own box + warning, button off until ticked; not undoable here: nothing to undo, can''t be undone, undo by hand): ' + $ucTot.Text)
        # 2.2.0 batch 2: laptop power cards with sample data (render only - nothing is read or changed)
        if ($null -ne (Get-LaptopPowerCard (New-LaptopPowerSample 'default') $false)) { throw 'Laptop power card must not show on a desktop' }
        $dskS = [pscustomobject]@{ IsLaptop = $false; LaptopPower = (New-LaptopPowerSample 'default') }
        if (@(Get-V220HealthCards $dskS).Count -ne 0 -or @(Get-V220Verdicts $dskS).Count -ne 0) { throw 'Laptop power must not show on a desktop (health cards / report)' }
        $lp = New-Object System.Windows.Controls.StackPanel
        $lp.Background = (New-Brush '#F6F7F9')
        $chkLp = @()
        foreach ($kx in @('default', 'drain', 'slowac', 'notread', 'hpplan')) {
            $c = Get-LaptopPowerCard (New-LaptopPowerSample $kx) $true
            if ([string]$c.Text -notmatch 'Not measured, advice only') { throw ('Laptop power ' + $kx + ': vent/dust advice must say not measured') }
            [void]$lp.Children.Add((New-Card $c.Title $c.Level ([string]$c.Text) ([string]$c.Sub) $c.Buttons $false))
            $chkLp += $c.Level
        }
        if (($chkLp -join ',') -ne 'Good,Look,Info,Info,Good') { throw ('Laptop power sample levels: ' + ($chkLp -join ',')) }
        if ([string](Get-LaptopPowerCard (New-LaptopPowerSample 'notread') $true).Text -match '\d W') { throw 'Laptop power: watts shown although Windows did not report them' }
        $lpD = @(Get-V220HealthCards ([pscustomobject]@{ IsLaptop = $true; LaptopPower = (New-LaptopPowerSample 'drain') }) $true)
        if ($lpD.Count -ne 1 -or [string]$lpD[0].Sub -notmatch 'Raw values: .*DischargeRate=18400 mW') { throw 'Laptop power detailed raw values missing' }
        [void]$lp.Children.Add((New-Card $lpD[0].Title $lpD[0].Level ([string]$lpD[0].Text) ([string]$lpD[0].Sub) $lpD[0].Buttons $false))
        Save-Render $lp (Join-Path $SelfTestOut '42-laptop-power.png') 640 2000
        St-Ok 'laptop220' 'laptop power cards (plugged in and charging = Good, draining while plugged in = Look, Best power efficiency plugged in = Info, not read = Info, High performance plan = Good; no card on a desktop; vent/dust advice says not measured; detailed view adds raw values) with sample data'
        Show-CleanPicker
        foreach ($k2 in @('usbsuspend', 'timecompare', 'timesync')) {
            $b2 = @($script:CleanBoxes | Where-Object { [string]$_.Tag -eq $k2 })
            if ($b2.Count -ne 1) { throw ('Clean picker is missing ' + $k2) }
            if ($b2[0].IsChecked) { throw ($k2 + ' must start unticked') }
        }
        $tsb = @($script:CleanBoxes | Where-Object { [string]$_.Tag -eq 'timesync' })[0]
        if ((-not $script:IsAdmin) -and $tsb.IsEnabled) { throw 'Sync the clock now must be locked with Needs admin when not elevated' }
        if (-not @($script:CleanBoxes | Where-Object { [string]$_.Tag -eq 'timecompare' })[0].IsEnabled) { throw 'Compare clock with internet time must not need admin' }
        Save-Render $root (Join-Path $SelfTestOut '41-clean-picker-v220.png') 1040 1100
        St-Ok 'picker220' ('clean picker 2.2.0: USB selective suspend, Compare clock with internet time and Sync the clock now unticked' + $(if (-not $script:IsAdmin) { ', clock sync locked (Needs admin)' } else { '' }))
        # 2.3.0 cards with sample data (render only - nothing is read or changed)
        $asOf230 = [datetime]'2026-11-26'
        $want230 = 'Good,Attention,Look,Attention,Unknown,Good,Look,Look,Good,Good,Look,Look,Unknown,Attention'
        $got230 = @()
        foreach ($kx in @('default', 'out', 'enrolled', 'ended', 'unknown')) { $got230 += (Get-WinSupportCard (New-WinSupportSample $kx $asOf230) $asOf230).Level }
        foreach ($kx in @('default', 'old', 'analyze', 'needsadmin')) { $got230 += (Get-WinSpaceCard (New-WinSpaceSample $kx)).Level }
        foreach ($kx in @('default', 'off-image', 'off-noimage', 'needsadmin', 'failed')) { $got230 += (Get-WinReCard (New-WinReSample $kx)).Level }
        if (($got230 -join ',') -ne $want230) { throw ('2.3.0 sample levels: ' + ($got230 -join ',')) }
        $s230 = [pscustomobject]@{ WinSupport = (New-WinSupportSample 'out' $asOf230); WinSpace = (New-WinSpaceSample 'old'); WinRe = (New-WinReSample 'off-image') }
        Show-HealthResult $s230
        Save-Render $root (Join-Path $SelfTestOut '44-v230-cards.png') 1040 1400
        $reOff = Get-WinReCard (New-WinReSample 'off-image')
        $reOn = Get-WinReCard (New-WinReSample 'default')
        $reNo = Get-WinReCard (New-WinReSample 'off-noimage')
        if (@($reOff.Buttons | ForEach-Object { $_.Action }) -notcontains 'winre-enable') { throw 'WinRE off with an image must offer Turn on' }
        if (@($reOn.Buttons).Count -ne 0) { throw 'WinRE already on must not offer Turn on' }
        if (@($reNo.Buttons | ForEach-Object { $_.Action }) -contains 'winre-enable') { throw 'WinRE off with no image must not offer Turn on' }
        $spBtn = Get-WinSpaceCard (New-WinSpaceSample 'default')
        if (@($spBtn.Buttons | ForEach-Object { $_.Action }) -notcontains 'analyze-store') { throw 'Leftover space card must offer the read-only analyze button' }
        St-Ok 'v230' '2.3.0 cards (Windows support: 25H2 in support, Win10 22H2 not enrolled, enrolled, 24H2 ended, unknown version; leftover space: none, Windows.old present, analyze recommended, reserved needs admin; WinRE: on, off with image, off with no image, needs admin, enable failed) with sample data'
        $qs = Get-WindowsOldConfirmQuestions 12GB $true
        if ($qs.Count -ne 2 -or $qs[0] -notmatch 'cannot be undone' -or $qs[1] -notmatch 'Last chance' -or $qs[0] -notmatch '12' -or $qs[1] -notmatch 'Go back') { throw 'Windows.old must ask twice, show the size, and say it cannot be undone' }
        Show-CleanPicker
        $wob = @($script:CleanBoxes | Where-Object { [string]$_.Tag -eq 'windowsold' })
        if ($wob.Count -ne 1) { throw 'Clean picker is missing Delete previous Windows installation' }
        if ($wob[0].IsChecked) { throw 'Windows.old must start unticked' }
        if ((-not $script:IsAdmin) -and $wob[0].IsEnabled) { throw 'Windows.old must be locked with Needs admin when not elevated' }
        Save-Render $root (Join-Path $SelfTestOut '45-clean-picker-v230.png') 1040 2000
        St-Ok 'picker230' ('clean picker 2.3.0: Delete previous Windows installation unticked' + $(if (-not $script:IsAdmin) { ', locked (Needs admin)' } else { '' }))
        $ui230 = Get-UndoEntryInfo ([pscustomobject]@{ Type = 'WinReEnable'; Label = 'Windows Recovery Environment (turned on)' }) $true
        if ($ui230.What -notmatch 'reagentc /disable' -or -not $ui230.NeedsAdmin) { throw 'WinRE undo info is wrong' }
        St-Ok 'winre230' 'WinRE enable is offered only when Recovery is off and a recovery image is present; undo runs reagentc /disable and needs admin'
        # 2.4.0 cards with sample data (render only - nothing is read or changed)
        $want240 = 'Good,Attention,Unknown,Good,Look,Unknown,Good,Look,Good,Unknown,Info'
        $got240 = @()
        foreach ($kx in @('default', 'errors', 'noresult')) { $got240 += (Get-MemDiagCard (New-MemDiagSample $kx)).Level }
        foreach ($kx in @('default', 'on', 'needsadmin')) { $got240 += (Get-Smbv1Card (New-Smbv1Sample $kx)).Level }
        foreach ($kx in @('default', 'drops', 'none', 'needsadmin', 'idle')) { $got240 += (Get-WifiReportCard (New-WifiReportSample $kx)).Level }
        if (($got240 -join ',') -ne $want240) { throw ('2.4.0 sample levels: ' + ($got240 -join ',')) }
        $s240 = [pscustomobject]@{ MemDiag = (New-MemDiagSample 'errors'); Smbv1 = (New-Smbv1Sample 'on'); WifiReport = (New-WifiReportSample 'drops') }
        Show-HealthResult $s240
        Save-Render $root (Join-Path $SelfTestOut '46-v240-cards.png') 1040 1400
        $avDef = Get-AvCard (New-AvSample 'default')
        $avThird = Get-AvCard (New-AvSample 'third')
        $avTwo = Get-AvCard (New-AvSample 'two')
        if (@($avDef.Buttons | ForEach-Object { $_.Action }) -notcontains 'defender-scan') { throw 'Defender quick scan must show when Defender is the active antivirus' }
        if (@($avThird.Buttons | ForEach-Object { $_.Action }) -contains 'defender-scan') { throw 'Defender quick scan must stay hidden when another antivirus is in charge' }
        if (@($avTwo.Buttons | ForEach-Object { $_.Action }) -contains 'defender-scan') { throw 'Defender quick scan must stay hidden when another antivirus is in charge' }
        $noneWifi = Get-WifiReportCard (New-WifiReportSample 'none')
        if ([string]$noneWifi.Text -notmatch 'no Wi-Fi adapter') { throw 'No Wi-Fi adapter must say "no Wi-Fi adapter"' }
        if ($noneWifi.Level -eq 'Attention') { throw 'No Wi-Fi adapter must not be an error' }
        $noRes = Get-MemDiagVerdict (New-MemDiagSample 'noresult')
        if (($noRes.Lines -join ' ') -notmatch 'does not mean the memory is fine') { throw 'No Memory Diagnostic result must not be reported as fine' }
        if ($noRes.Level -eq 'Good') { throw 'No Memory Diagnostic result must not be Good' }
        St-Ok 'v240' '2.4.0 cards (Memory Diagnostic: clean, errors, no result; SMBv1: off, on, needs admin; Wi-Fi: report ok, drops, no adapter, needs admin, idle) with sample data'
        $qsSmb = Get-Smbv1DisableConfirmQuestions
        if ($qsSmb.Count -ne 2 -or $qsSmb[0] -notmatch 'NAS, printer, or scanner' -or $qsSmb[1] -notmatch 'Last chance' -or ($qsSmb -join ' ') -notmatch 'SMBv2, SMBv3, or SMB signing') { throw 'SMBv1 must show the NAS/printer warning before a second confirm, and never mention changing SMBv2/v3 or signing as an action' }
        Show-CleanPicker
        foreach ($k24 in @('memdiag', 'smb1', 'hddopt')) {
            $b24 = @($script:CleanBoxes | Where-Object { [string]$_.Tag -eq $k24 })
            if ($b24.Count -ne 1) { throw ('Clean picker is missing the 2.4.0 option ' + $k24) }
            if ($b24[0].IsChecked) { throw ($k24 + ' must start unticked') }
            if ((-not $script:IsAdmin) -and $b24[0].IsEnabled) { throw ($k24 + ' must be locked with Needs admin when not elevated') }
        }
        $mdSub = [string](@($script:CleanBoxes | Where-Object { [string]$_.Tag -eq 'memdiag' })[0].ToolTip)
        if ($mdSub -notmatch 'Runs on your next restart. You restart yourself' -and (Get-MemDiagPickerSub) -notmatch 'Runs on your next restart. You restart yourself') { throw 'Memory Diagnostic option must say you restart yourself' }
        Save-Render $root (Join-Path $SelfTestOut '47-clean-picker-v240.png') 1040 2200
        St-Ok 'picker240' ('clean picker 2.4.0: Memory Diagnostic, SMBv1 and HDD optimize unticked' + $(if (-not $script:IsAdmin) { ', locked (Needs admin)' } else { '' }))
        $uiSmb = Get-UndoEntryInfo ([pscustomobject]@{ Type = 'Smbv1Disable'; Label = 'SMBv1 (turned off)'; ChangedFeatures = @('SMB1Protocol'); ChangedServer = $true; ServerEnabled = $true }) $true
        $uiMem = Get-UndoEntryInfo ([pscustomobject]@{ Type = 'MemDiagSchedule'; Label = 'Windows Memory Diagnostic (scheduled for next restart)' }) $true
        if ($uiSmb.What -notmatch 'SMBv1' -or -not $uiSmb.NeedsAdmin) { throw 'SMBv1 undo info is wrong' }
        if ($uiMem.What -notmatch 'Memory Diagnostic' -or -not $uiMem.NeedsAdmin) { throw 'Memory Diagnostic undo info is wrong' }
        St-Ok 'smb240' 'SMBv1 disable asks twice with the NAS/printer warning and has undo; Memory Diagnostic schedule can be cancelled before the next restart'
        # 2.5.0 cards with sample data (render only - no spooler restart, queue clear, or troubleshooter launch)
        $want250 = 'Good,Attention,Attention,Unknown,Good,Good,Look,Unknown,Look,Good,Look,Unknown,Good'
        $got250 = @()
        foreach ($kx in @('default', 'jobs', 'stopped', 'notread', 'none')) { $got250 += (Get-PrinterCard (New-PrinterSample $kx)).Level }
        foreach ($kx in @('default', 'problem', 'notread', 'none')) { $got250 += (Get-AudioCard (New-AudioSample $kx)).Level }
        foreach ($kx in @('default', 'problem', 'notread', 'none')) { $got250 += (Get-BluetoothCard (New-BluetoothSample $kx)).Level }
        if (($got250 -join ',') -ne $want250) { throw ('2.5.0 sample levels: ' + ($got250 -join ',')) }
        $noneBt = Get-BluetoothCard (New-BluetoothSample 'none')
        if ([string]$noneBt.Text -notmatch 'no Bluetooth adapter') { throw 'No Bluetooth adapter must say "no Bluetooth adapter"' }
        if ($noneBt.Level -eq 'Attention') { throw 'No Bluetooth adapter must not be an error' }
        $qsQ = Get-PrintQueueClearConfirmQuestions
        if ($qsQ.Count -ne 2 -or $qsQ[0] -notmatch 'cannot be undone' -or $qsQ[1] -notmatch 'Last chance') { throw 'Print queue clear must ask twice and warn it cannot be undone' }
        $s250 = [pscustomobject]@{ Printer = (New-PrinterSample 'jobs'); Audio = (New-AudioSample 'problem'); Bluetooth = (New-BluetoothSample 'problem') }
        Show-HealthResult $s250
        Save-Render $root (Join-Path $SelfTestOut '48-v250-cards.png') 1040 1400
        St-Ok 'v250' '2.5.0 cards (Printers: fine, jobs/offline, spooler stopped, not read, none; Audio: fine, problem, not read, none; Bluetooth: fine, problem, not read, no adapter) with sample data'
        $pc = Get-PrinterCard (New-PrinterSample 'jobs')
        $ac = Get-AudioCard (New-AudioSample 'problem')
        $bc = Get-BluetoothCard (New-BluetoothSample 'problem')
        $acts = @($pc.Buttons + $ac.Buttons + $bc.Buttons | ForEach-Object { [string]$_.Action })
        if ($acts -notcontains ('open:' + $global:TK.OfficialTroubleshootSettingsUri) -or $acts -notcontains ('open:' + $global:TK.OfficialGetHelpUri)) { throw '2.5 cards must offer official Settings and Get Help troubleshooters' }
        if ($acts -match 'msdt') { throw '2.5 cards must not launch MSDT' }
        if (($pc.ShareText -match 'Office Printer|Hallway Printer') -or ($ac.ShareText -match "Sam's Wireless Headset") -or ($bc.ShareText -match 'My BB:CC:DD:EE:FF:00 Mouse')) { throw 'Share text must not include device names' }
        if ($pc.Text -notmatch 'Hallway Printer') { throw 'On-screen printer card should still name the printer' }
        St-Ok 'devices250' 'printer queue asks twice and cannot be undone; official Get Help/Settings troubleshooters only; share text hides device names; no Bluetooth adapter is not an error'
        $wg11 = Get-WindowedGamesCard (New-WindowedGamesSample 'win11')
        $wg10 = Get-WindowedGamesCard (New-WindowedGamesSample 'win10')
        $wgNr = Get-WindowedGamesCard (New-WindowedGamesSample 'notread')
        if ($wg11.Level -ne 'Info' -or ($wg11.Text -notmatch 'Auto HDR') -or @($wg11.Buttons).Count -eq 0) { throw 'Windows 11 windowed-games card must be report-only with a Graphics settings button and the Auto HDR note' }
        if (@($wg11.Buttons | ForEach-Object { $_.Action }) -notcontains ('open:' + $global:TK.GraphicsSettingsUri)) { throw 'Windows 11 windowed-games card must open official Graphics settings' }
        if ($wg10.Level -ne 'Info' -or $wg10.Text -notmatch 'Windows 11 only' -or @($wg10.Buttons).Count -ne 0) { throw 'Windows 10 windowed-games card must say Windows 11 only and offer no action' }
        if ($wgNr.Level -ne 'Unknown') { throw 'Windowed-games not-read must not be guessed' }
        $s250w = [pscustomobject]@{ Printer = (New-PrinterSample 'jobs'); Audio = (New-AudioSample 'problem'); Bluetooth = (New-BluetoothSample 'problem'); WindowedGames = (New-WindowedGamesSample 'win11') }
        Show-HealthResult $s250w
        Save-Render $root (Join-Path $SelfTestOut '49-v250-windowed.png') 1040 1400
        St-Ok 'windowed250' 'windowed-games card: Windows 11 report-only + Graphics settings; Windows 10 says Windows 11 only and offers no action; Auto HDR note; on/off not claimed'
        # 2.6.0 cards with sample data (render only - no encryption change, no troubleshooter launch, no Settings open)
        $want260 = 'Info,Unknown,Good,Look,Info,Unknown,Good,Look,Good,Unknown'
        $got260 = @()
        foreach ($kx in @('default', 'notread')) { $got260 += (Get-RestartableAppsCard (New-RestartableAppsSample $kx)).Level }
        foreach ($kx in @('default', 'off', 'none', 'notread')) { $got260 += (Get-DeviceEncryptionCard (New-DeviceEncryptionSample $kx)).Level }
        foreach ($kx in @('default', 'problem', 'none', 'notread')) { $got260 += (Get-CameraCard (New-CameraSample $kx)).Level }
        if (($got260 -join ',') -ne $want260) { throw ('2.6.0 sample levels: ' + ($got260 -join ',')) }
        $s260 = [pscustomobject]@{ RestartableApps = (New-RestartableAppsSample 'default'); DeviceEncryption = (New-DeviceEncryptionSample 'off'); Camera = (New-CameraSample 'problem') }
        Show-HealthResult $s260
        $hg = [string](N 'HealthGlance').Text
        if ($hg -notmatch '^At a glance:') { throw 'Health view must show an At a glance line' }
        if ($hg -match 'look fine' -and (Get-GlanceKind 'Unknown') -eq 'Good') { throw 'Not read must never be classified as Good' }
        $encOff = Get-DeviceEncryptionCard (New-DeviceEncryptionSample 'off')
        $encNr = Get-DeviceEncryptionCard (New-DeviceEncryptionSample 'notread')
        if ($encOff.Level -ne 'Look') { throw 'Encryption off must be Look, not Good' }
        if ($encNr.Level -ne 'Unknown' -or $encNr.Level -eq 'Good') { throw 'Encryption not-read must not be Good' }
        Save-Render $root (Join-Path $SelfTestOut '50-v260-cards.png') 1040 1600
        St-Ok 'v260' '2.6.0 cards (Restartable apps: info, not read; Device encryption: on, off, not available, not read; Camera: fine, problem, none, not read) with sample data'
        $cam = Get-CameraCard (New-CameraSample 'problem')
        $camActs = @($cam.Buttons | ForEach-Object { [string]$_.Action })
        if ($camActs -notcontains ('open:' + $global:TK.CameraSettingsUri) -or $camActs -notcontains ('open:' + $global:TK.CameraPrivacyUri)) { throw 'Camera card must offer Camera settings and camera privacy Settings' }
        if ($camActs -notcontains ('open:' + $global:TK.OfficialTroubleshootSettingsUri) -or $camActs -notcontains ('open:' + $global:TK.OfficialGetHelpUri)) { throw 'Camera card must offer official troubleshooters' }
        if ($cam.ShareText -match "Sam's USB Camera" -or $cam.ShareText -match 'AA:BB:CC:00:11:22') { throw 'Camera share text must hide device names' }
        if ($cam.Level -ne 'Look') { throw 'Camera problem sample should be Look' }
        $noneCam = Get-CameraCard (New-CameraSample 'none')
        if ($noneCam.Level -ne 'Good' -or $noneCam.Text -notmatch 'No camera') { throw 'No camera must not be an error' }
        $camNr = Get-CameraCard (New-CameraSample 'notread')
        if ($camNr.Level -ne 'Unknown' -or $camNr.Level -eq 'Good') { throw 'Camera not-read must not be Good' }
        St-Ok 'camera260' 'camera card is report-only with official troubleshooter and Settings; no camera is not an error; share text hides names; never disables or flips privacy'
        $ra = Get-RestartableAppsCard (New-RestartableAppsSample 'default')
        if ($ra.Level -ne 'Info' -or @($ra.Buttons | ForEach-Object { $_.Action }) -notcontains ('open:' + $global:TK.SignInOptionsUri)) { throw 'Restartable apps must be report-only with a Sign-in options button' }
        if ($ra.Text -notmatch 'not confirmed') { throw 'Restartable apps must not claim an on/off state' }
        $secretCard = Get-DeviceEncryptionCard (New-DeviceEncryptionSample 'default')
        $secretRaw = Get-DeviceEncryptionRawText (New-DeviceEncryptionSample 'default')
        $secretAll = ([string]$secretCard.Text + ' ' + [string]$secretCard.ShareText + ' ' + [string]$secretCard.Sub + ' ' + [string]$secretRaw)
        if (Test-LooksLikeBitLockerSecret $secretAll) { throw 'Encryption card, share text or raw values leaked recovery details' }
        if ($secretAll -match '(?i)KeyProtector|GetKeyProtector|Numerical Password\s*:') { throw 'Encryption output mentioned protector or numerical-password details' }
        $scrub = Protect-BitLockerSecretText 'Key 123456-123456-123456-123456-123456-123456-123456-123456 and ID {AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE}'
        if ($scrub -match '123456' -or $scrub -match 'AAAAAAAA' -or (Test-LooksLikeBitLockerSecret $scrub)) { throw 'Recovery-key scrubber failed' }
        $glBad = Get-GlanceSummary @([pscustomobject]@{ Level = 'Unknown' }, [pscustomobject]@{ Level = 'Good' }, [pscustomobject]@{ Level = 'Not checked' })
        if ($glBad.Good -ne 1 -or $glBad.NotRead -ne 2) { throw 'At a glance counted not-read as OK' }
        $glTxt = Get-GlanceText $glBad
        if ($glTxt -notmatch 'not read' -or $glTxt -notmatch 'looks fine') { throw ('At a glance wording: ' + $glTxt) }
        St-Ok 'protect260' 'restartable apps is report-only with Sign-in options; encryption is status only and never shows a key, key ID or recovery details; not read is not OK'
        $wt = Get-WelcomeText
        if ($wt -notmatch 'Run the full safe cleanup' -or $wt -notmatch 'Check my PC' -or $wt -notmatch 'Fix ticked items' -or $wt -notmatch 'Clean & speed up') { throw 'Welcome text must name the three home buttons' }
        $ct = Get-SafeCleanupConfirmText
        if ($ct -notmatch 'Run the full safe cleanup' -or $ct -notmatch 'restore point' -or $ct -notmatch 'Recycle Bin' -or $ct -notmatch 'startup apps') { throw 'Safe cleanup confirm must list what the recommended job does' }
        $sdKeys = @($script:StartDlgButtons | ForEach-Object { $_.Value })
        if ($sdKeys -notcontains 'go' -or $sdKeys -notcontains 'no') { throw 'Safe cleanup confirm must still have Start and Cancel' }
        foreach ($dpi in @(1.0, 1.25, 1.5)) {
            foreach ($ts in @(1.0, 1.25)) {
                $plan = Get-UiLayoutPlan $dpi $ts
                if (-not (Test-UiLayoutPlanOk $plan)) { throw ('Layout plan failed at DPI ' + $dpi + ' text ' + $ts) }
                if (-not $plan.TextWrap -or $plan.ClipToBounds) { throw 'Layout must wrap and not clip at this scale' }
            }
        }
        $dlgKbd = Show-ToolDialog 'Run the full safe cleanup?' (Get-SafeCleanupConfirmText) $script:StartDlgButtons $null 560 -NoShow
        $kbBtns = @($dlgKbd.FindName('DlgButtons').Children)
        $defB = @($kbBtns | Where-Object { $_.IsDefault })
        $escB = @($kbBtns | Where-Object { $_.IsCancel })
        if ($defB.Count -ne 1 -or [string]$defB[0].Tag -ne 'go') { throw 'Start cleanup must be the default (Enter) button' }
        if ($escB.Count -ne 1 -or [string]$escB[0].Tag -ne 'no') { throw 'Cancel must be the Esc button' }
        $dlgKbd.Close()
        $oldReports = $global:TK.Reports
        $tmpRep = Join-Path $SelfTestOut 'reports-textsize'
        New-Item -ItemType Directory -Path $tmpRep -Force | Out-Null
        $global:TK.Reports = $tmpRep
        if ((Get-TextSizeMode) -ne 'default') { throw 'Missing text-size file must be default' }
        if (-not (Set-TextSizeMode 'larger')) { throw 'Could not save larger text next to the welcome flag' }
        if ((Get-TextSizeMode) -ne 'larger' -or (Get-TextScale) -ne 1.25) { throw 'Larger text did not persist in the Reports folder' }
        Apply-UiTextScale
        $ss = N 'StartSub'
        if ([math]::Abs(([double]$ss.FontSize) - (12.5 * 1.25)) -gt 0.25) { throw ('Larger text did not scale the home window (StartSub FontSize=' + $ss.FontSize + ')') }
        if (-not (Set-TextSizeMode 'default')) { throw 'Could not save default text size' }
        if ((Get-TextSizeMode) -ne 'default') { throw 'Default text size did not persist' }
        Apply-UiTextScale
        if ([math]::Abs(([double]$ss.FontSize) - 12.5) -gt 0.25) { throw ('Default text size did not restore the home window (StartSub FontSize=' + $ss.FontSize + ')') }
        $global:TK.Reports = $oldReports
        St-Ok 'usability260' 'welcome names the home buttons; safe cleanup confirm lists the recommended path; at a glance never treats not-read as OK; layout plans pass at 125% and 150% DPI with larger text; dialogs have Enter and Esc; larger text persists next to the welcome flag and actually scales the home window'
        # 2.7.0: crash-safe resume, health-check caps, compare two saved checks (sample data / temp folder only)
        $runKey = '123456-123456-123456-123456-123456-123456-123456-123456'
        if ((Protect-LogText ('failed: recovery password = ' + $runKey)) -match '\d{6}-\d{6}') { throw 'Job log scrub left a recovery key' }
        $stRun = New-JobState @('before', 'restore', 'temp', 'recycle', 'after') 'SELFTESTPC' $global:TK.Version
        $stRun = Set-JobStepRecord $stRun 'before' 'done' 'Saved.' 'Measure the PC (before)'
        $stRun = Set-JobStepRecord $stRun 'temp' 'running' '' 'Temporary files'
        $stRun = Convert-InterruptedJobSteps $stRun
        $tmpStep = Get-JobStep $stRun 'temp'
        if ([string]$tmpStep.State -ne 'incomplete') { throw 'A crash partway through a step must be incomplete, not done' }
        if ((Test-JobStateIdentity $stRun 'OTHERPC' $global:TK.Version) -ne 'mismatch-pc') { throw 'Job state must reject a different PC' }
        if ((Test-JobStateIdentity $stRun 'SELFTESTPC' '0.0.0') -ne 'mismatch-version') { throw 'Job state must reject a different toolkit version' }
        if ((Test-JobStateIdentity $stRun 'SELFTESTPC' $global:TK.Version) -ne 'match') { throw 'Matching PC and version was not accepted' }
        $notePc = Get-JobStateMismatchNote 'mismatch-pc'
        $noteVer = Get-JobStateMismatchNote 'mismatch-version'
        if ($notePc -notmatch 'different PC' -or $noteVer -notmatch 'different toolkit version') { throw 'Mismatch notes must be plain English' }
        $rpDir = Join-Path $env:TEMP ('pctk-st-rp-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $rpDir -Force | Out-Null
        Save-Json ([pscustomobject]@{ Created = $true; Description = 'sample'; Time = '2026-11-01 10:00:00' }) (Join-Path $rpDir 'restorepoint.json')
        if (-not (Test-RestorePointAlreadyMade $rpDir)) { throw 'Existing restore point was not detected' }
        $plan = @(Get-JobResumePlan $stRun @('before', 'restore', 'temp', 'recycle', 'after') $rpDir)
        $by = @{}; foreach ($r in $plan) { $by[$r.Key] = $r }
        if ($by['before'].Action -ne 'skip-done') { throw 'Done steps must be skipped on resume' }
        if ($by['restore'].Action -ne 'skip-restore') { throw 'A restore point already made for this job must not be remade' }
        if ($by['temp'].Action -ne 'reask') { throw 'Temp cleanup must be asked again on resume' }
        if ($by['recycle'].Action -ne 'retry' -and $by['recycle'].Action -ne 'run') { throw 'Recycle Bin must run (and will ask again) on resume' }
        $prompt = Get-ResumePromptText ([pscustomobject]@{ State = $stRun; Kind = 'match' })
        if ($prompt -notmatch 'Nothing starts until you choose Continue the cleanup') { throw 'Resume prompt must say nothing starts until Continue is chosen' }
        $rdlg = Show-ToolDialog 'A cleanup did not finish' $prompt @(@{ Text = 'Not now'; Value = 'later'; Kind = 'outline' }, @{ Text = 'Continue the cleanup'; Value = 'go'; Kind = 'red' }) $null 560 -NoShow
        Save-Render $rdlg.FindName('DlgRoot') (Join-Path $SelfTestOut '40-resume.png') 560 520
        $rdlg.Close()
        $sync.JobState = [pscustomobject]@{ Steps = @([pscustomobject]@{ Key = 'temp'; State = 'failed'; Detail = 'sample' }) }
        Show-Done ([pscustomobject]@{ Stopped = ''; Failed = 1; Freed = 0; Compare = $null; Session = $null; FreeBefore = $null; FreeAfter = $null; GapNote = ''; StartupBefore = $null; StartupAfter = $null })
        if ((N 'DoneRetry').Visibility.ToString() -ne 'Visible' -or [string](N 'DoneRetry').Content -notmatch 'Retry the failed steps') { throw 'Done page must offer Retry the failed steps when a step failed' }
        Show-View 'ViewHome'
        try { Remove-Item -LiteralPath $rpDir -Recurse -Force -ErrorAction SilentlyContinue } catch { }
        St-Ok 'resume270' 'crash mid-step is incomplete; resume checks PC and toolkit version; mismatch starts fresh with a plain-English note; restore point is not remade; irreversible steps are asked again; nothing auto-resumes; Retry is offered after a failed step; log text hides recovery keys'
        if ((Format-MeasuredBytes 1048576 $true) -notmatch '\(estimate\)') { throw 'Estimates must be labeled as estimates' }
        if ((Get-FolderEstimateLabel 'time') -notmatch 'estimate') { throw 'The cap label must say estimate' }
        $capDir = Join-Path $env:TEMP ('pctk-st-cap-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $capDir -Force | Out-Null
        1..5 | ForEach-Object { [IO.File]::WriteAllText((Join-Path $capDir ('f' + $_ + '.txt')), 'xxxx') }
        $cap = Measure-FilesBytesCapped $capDir '*' $true 2 30
        if (-not $cap.Capped -or $cap.CapReason -ne 'files' -or $cap.Files -lt 2) { throw 'File cap did not stop the folder walk' }
        try { Remove-Item -LiteralPath $capDir -Recurse -Force -ErrorAction SilentlyContinue } catch { }
        $loadTxt = [string](N 'HealthLoadingText').Text
        if ($loadTxt -notmatch '15 to 30 seconds' -or $loadTxt -notmatch 'estimates') { throw 'Health loading text must mention estimates on slower PCs' }
        $spEst = [pscustomobject]@{ Biggest = @([pscustomobject]@{ Path = 'C:\Windows'; Bytes = 1GB }); Games = @(); GamesBytes = 0; Estimate = $true; CapReason = 'time'; Note = (Get-FolderEstimateLabel 'time') }
        $sc = @(Get-SpaceCards ([pscustomobject]@{ Disks = @(); Space = $spEst }))
        $spaceCard = @($sc | Where-Object { $_.Title -eq 'Where the space goes' }) | Select-Object -First 1
        if (-not $spaceCard) { throw 'The space card must stay when the count is an estimate' }
        if ([string]$spaceCard.Text -notmatch 'estimate' -or [string]$spaceCard.Level -eq 'Good') { throw 'An estimated space count must be labeled and must not be shown as Good' }
        if (@($spaceCard.Buttons | ForEach-Object { $_.Text }) -notcontains 'Measure where space goes') { throw 'Estimated space card must offer Measure where space goes' }
        St-Ok 'healthcap270' 'folder walks stop at a file cap; estimates are always labeled; the space card stays; Measure where space goes is offered; loading text mentions estimates on slower PCs'
        $hA = @([pscustomobject]@{ Area = 'Disk space'; Level = 'Look'; Detail = 'Low' }, [pscustomobject]@{ Area = 'Startup load'; Level = 'Attention'; Detail = 'Many' }, [pscustomobject]@{ Area = 'Virus protection'; Level = 'Good'; Detail = 'On' })
        $hB = @([pscustomobject]@{ Area = 'Disk space'; Level = 'Good'; Detail = 'OK' }, [pscustomobject]@{ Area = 'Startup load'; Level = 'Attention'; Detail = 'Many' }, [pscustomobject]@{ Area = 'Virus protection'; Level = 'Look'; Detail = 'Off' })
        $sys = $(if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' })
        $chkA = [pscustomobject]@{ TakenAt = '2026-11-01 10:00:00'; Lite = $true; LiteSkipped = @($global:TK.LiteSkippedLabels); Health = $hA; Disks = @([pscustomobject]@{ Drive = $sys; FreeBytes = 10GB }); StartupEnabledCount = 8; ComputerName = 'SAMPLEPC'; SystemDrive = $sys; Bench = $null }
        $chkB = [pscustomobject]@{ TakenAt = '2026-11-08 10:00:00'; Lite = $true; LiteSkipped = @($global:TK.LiteSkippedLabels); Health = $hB; Disks = @([pscustomobject]@{ Drive = $sys; FreeBytes = 20GB }); StartupEnabledCount = 5; ComputerName = 'SAMPLEPC'; SystemDrive = $sys; Bench = $null }
        $plain = Get-TwoCheckPlain $chkA $chkB
        if (@($plain.Better) -join ' ' -notmatch 'Disk space') { throw 'Compare missed a card that got better' }
        if (@($plain.Worse) -join ' ' -notmatch 'Virus protection') { throw 'Compare missed a card that got worse' }
        if (@($plain.Same) -join ' ' -notmatch 'Startup load') { throw 'Compare missed a card that stayed the same' }
        if ($plain.Note -notmatch 'Not measured on the quick check' -or $plain.Note -notmatch 'rough speed benchmark') { throw 'Lite-skipped items must not be treated as measured' }
        if (((Get-TwoCheckShareText $plain $null) + (ConvertTo-TwoCheckHtml $plain @())) -match '(?i)score|health rating|/100') { throw 'Compare must not invent a score' }
        $sec = @([pscustomobject]@{ Kind = 'computer name'; Value = 'SAMPLEPC' })
        $hidden = Protect-ShareSafe ('Check from SAMPLEPC') $sec
        if ($hidden -match 'SAMPLEPC') { throw 'Compare share text must use the same redaction rules as share' }
        $cmpDir = Join-Path $env:TEMP ('pctk-st-cmp-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $cmpDir -Force | Out-Null
        $oldRep2 = $global:TK.Reports
        $global:TK.Reports = $cmpDir
        $c1 = Join-Path $cmpDir 'SAMPLEPC_2026-11-01_1000'
        New-Item -ItemType Directory -Path $c1 -Force | Out-Null
        Save-Json $chkA (Join-Path $c1 'check.json')
        $listed = @(Get-SavedCheckItems $cmpDir 'SAMPLEPC')
        if ($listed.Count -ne 1 -or -not $listed[0].CanDelete) { throw 'Saved Check this PC reports were not listed' }
        $del = Remove-SavedCheckItem $listed[0]
        if (-not $del.Ok) { throw ('Delete saved check failed: ' + $del.Message) }
        if ((Get-SavedCheckItems $cmpDir 'SAMPLEPC').Count -ne 0) { throw 'Deleted check was still listed' }
        $global:TK.Reports = $oldRep2
        try { Remove-Item -LiteralPath $cmpDir -Recurse -Force -ErrorAction SilentlyContinue } catch { }
        $cmpUi = Show-CompareChecks -NoShow
        try { if ($cmpUi -and $cmpUi.Root) { Save-Render $cmpUi.Root (Join-Path $SelfTestOut '41-compare.png') 640 400 } } catch { }
        if (-not (N 'HealthCompare')) { throw 'Compare saved checks button is missing' }
        St-Ok 'compare270' 'two saved checks compare what got better, worse, or stayed the same; no invented score; Lite-skipped items are not treated as measured; same share redaction; Check this PC reports can be deleted; cleanup reports are left alone'
        $fhOff = Get-FileHistoryCard (New-FileHistorySample 'off') $null $null
        $fhOn = Get-FileHistoryCard (New-FileHistorySample 'default') $null $null
        $fhNr = Get-FileHistoryCard (New-FileHistorySample 'notread') $null $null
        $fhNt = Get-FileHistoryCard (New-FileHistorySample 'nottracked') $null $null
        $fhNoTime = Get-FileHistoryCard (New-FileHistorySample 'notime') $null $null
        $fhAbs = Get-FileHistoryCard (New-FileHistorySample 'absent') $null $null
        if ($fhOff.Level -ne 'Look' -or [string]$fhOff.Text -notmatch 'File History is off') { throw 'File History off should be Look with a plain off explanation' }
        $fhOffAtt = Get-FileHistoryCard (New-FileHistorySample 'off') $null 'Attention'
        if ($fhOffAtt.Level -ne 'Attention') { throw 'File History off should be Attention when drive health needs attention' }
        if ($fhOn.Level -ne 'Good' -or [string]$fhOn.Text -notmatch 'protected through') { throw 'File History on should report the official protection time' }
        if ($fhNr.Level -ne 'Unknown' -or [string]$fhNr.Text -notmatch 'not read') { throw 'File History API failure must be not read, not off' }
        if ($fhNt.Level -ne 'Unknown' -or [string]$fhNt.Text -notmatch 'not read') { throw 'File History must say not read when Windows does not report protection status' }
        if ($fhNoTime.Level -ne 'Good' -or [string]$fhNoTime.Text -notmatch 'not read') { throw 'File History on without a protection date must say that time is not read' }
        if ($fhAbs.Level -ne 'Attention' -or [string]$fhAbs.Text -notmatch 'missing') { throw 'A missing File History drive should be Attention' }
        if ([string]$fhOn.ShareText -match 'TEST-BACKUP' -or [string]$fhOn.Text -match 'TEST-BACKUP') { throw 'Backup share or card text leaked a backup target name' }
        $odSigned = $null
        if (Get-Command New-OneDriveSample -ErrorAction SilentlyContinue) { $odSigned = New-OneDriveSample 'default' }
        $fhOd = Get-FileHistoryCard (New-FileHistorySample 'off') $odSigned $null
        if ([string]$fhOd.Text -notmatch 'not the same as File History') { throw 'Backup card must distinguish OneDrive folder backup from File History' }
        $fhActs = @($fhOff.Buttons | ForEach-Object { $_.Action })
        if ($fhActs -notcontains ('open:' + $global:TK.BackupSettingsUri) -or $fhActs -notcontains ('open:' + $global:TK.FileHistoryApp) -or $fhActs -notcontains ('open:' + $global:TK.FileHistoryHelp)) { throw 'Backup card must offer Backup settings, File History, and the official article' }
        $srcFh = [IO.File]::ReadAllText((Join-Path $lib 'BackupSignin.ps1'))
        if ($srcFh -match '(?m)^\s*(mgr\.)?SetBackupStatus\(' -or $srcFh -match '(?m)^\s*(mgr\.)?SaveConfiguration\(' -or $srcFh -match '(?m)^\s*(mgr\.)?CreateDefaultConfiguration\(' -or $srcFh -match '(?m)^\s*(mgr\.)?ProvisionAndSetNewTarget\(' -or $srcFh -match 'FhServiceStartBackup') { throw 'Backup scan must not call File History write or start-backup APIs' }
        St-Ok 'backup280' 'File History status is report-only; not read when Windows does not report protection status; estimates are not invented; OneDrive is distinguished; no backup is started; target names stay out of the share text'
        $actOn = Get-ActivationCard (New-ActivationSample 'default')
        $actOff = Get-ActivationCard (New-ActivationSample 'unlicensed')
        $actGrace = Get-ActivationCard (New-ActivationSample 'grace')
        $actNr = Get-ActivationCard (New-ActivationSample 'notread')
        $actNeed = Get-ActivationCard (New-ActivationSample 'nongenuine')
        if ($actOn.Level -ne 'Good' -or [string]$actOn.Text -notmatch 'Windows is activated') { throw 'Licensed Windows should be Good' }
        if ($actOff.Level -ne 'Attention' -or [string]$actOff.Text -notmatch 'not activated') { throw 'Unlicensed Windows should be Attention' }
        if ($actGrace.Level -ne 'Attention' -or [string]$actGrace.Text -notmatch 'grace period' -or [string]$actGrace.Text -match '(?i)OOBGrace') { throw 'Grace period must be plain English, not OOBGrace' }
        if ($actNeed.Level -ne 'Attention' -or [string]$actNeed.Text -match '(?i)non-genuine|pirat|illegal') { throw 'Notification/non-genuine states must stay plain and not scary' }
        if ($actNr.Level -ne 'Unknown' -or [string]$actNr.Text -notmatch 'not read') { throw 'Activation not-read must not be treated as OK' }
        $leaky = New-ActivationSample 'default'
        $leaky | Add-Member -NotePropertyName PartialProductKey -NotePropertyValue 'XXXXX-XXXXX-XXXXX-XXXXX-ABCDE' -Force
        $leaky | Add-Member -NotePropertyName OfflineInstallationId -NotePropertyValue '123456-123456-123456-123456-123456-123456-123456-123456-123456' -Force
        $actLeak = Get-ActivationCard $leaky
        $actRaw = Get-ActivationRawText $leaky
        $actAll = ([string]$actLeak.Text + ' ' + [string]$actLeak.ShareText + ' ' + [string]$actLeak.Sub + ' ' + [string]$actRaw + ' ' + (Get-ActivationVerdict $leaky | ForEach-Object { $_.Lines -join ' ' }))
        if (Test-LooksLikeActivationSecret $actAll -or $actAll -match 'ABCDE' -or $actAll -match 'XXXXX' -or $actAll -match '123456' -or $actAll -match '(?i)PartialProductKey|OfflineInstallationId') { throw 'Activation card, raw values or share text leaked a key or ID' }
        if ((Protect-ActivationSecretText 'Key XXXXX-XXXXX-XXXXX-XXXXX-ABCDE and PartialProductKey: ABCDE') -match 'ABCDE' -or (Test-LooksLikeActivationSecret (Protect-ActivationSecretText 'Key XXXXX-XXXXX-XXXXX-XXXXX-ABCDE'))) { throw 'Activation secret scrubber failed' }
        if ($srcFh -match '(?i)(cscript|wscript|Start-Process|cmd\.exe|Invoke-Expression|&)\s+[^\r\n]*slmgr' -or $srcFh -match '(?i)\bslmgr(\.vbs|\.exe)?\s+-' -or $srcFh -match 'InstallProductKey' -or $srcFh -match 'UninstallProductKey' -or $srcFh -match 'ReArmWindows' -or $srcFh -match 'RefreshLicenseStatus' -or $srcFh -match '\.Activate\(') { throw 'Activation source must not run slmgr or change a license' }
        if ($srcFh -match "-Property[^\r\n]*(PartialProductKey|ProductKeyID|OfflineInstallationId)") { throw 'Activation scan must not request key or ID properties' }
        $actActs = @($actOn.Buttons | ForEach-Object { $_.Action })
        if ($actActs -notcontains ('open:' + $global:TK.ActivationUri) -or $actActs -notcontains ('open:' + $global:TK.ActivationHelp)) { throw 'Activation card must offer Activation settings and the official article' }
        St-Ok 'activation280' 'Windows activation is report-only and offline; no slmgr; no product key, partial key, or Installation ID in the card, share text or raw values; not-read is not OK'
        $siOk = Get-SignInAccessCard (New-SignInAccessSample 'default')
        $siAl = Get-SignInAccessCard (New-SignInAccessSample 'autologon')
        $siUac = Get-SignInAccessCard (New-SignInAccessSample 'uacoff')
        $siRdp = Get-SignInAccessCard (New-SignInAccessSample 'rdpon')
        $siHome = Get-SignInAccessCard (New-SignInAccessSample 'home')
        $siNr = Get-SignInAccessCard (New-SignInAccessSample 'notread')
        if ($siOk.Level -ne 'Good' -or [string]$siOk.Text -notmatch 'Automatic sign-in is off') { throw 'A clear sign-in card should be Good' }
        if ($siAl.Level -ne 'Attention' -or [string]$siAl.Text -notmatch 'sign in automatically' -or [string]$siAl.Text -match '(?i)anyone who can sit down at this PC can gain access to all') { throw 'Automatic sign-in should be Attention with plain wording' }
        if ($siUac.Level -ne 'Attention' -or [string]$siUac.Text -notmatch 'User Account Control is off') { throw 'UAC off should be Attention' }
        if ($siRdp.Level -ne 'Look' -or [string]$siRdp.Text -notmatch 'Remote Desktop is on') { throw 'Remote Desktop on should be Look' }
        if ($siHome.Level -eq 'Look' -or $siHome.Level -eq 'Attention' -or [string]$siHome.Text -notmatch 'cannot accept Remote Desktop') { throw 'Windows Home Remote Desktop must be Info, not an error' }
        if ($siHome.Level -ne 'Info') { throw 'Windows Home-only Remote Desktop line should be Info when the other settings are fine' }
        if ($siNr.Level -ne 'Unknown') { throw 'Sign-in not-read must not be treated as OK' }
        $siRaw = Get-SignInAccessRawText (New-SignInAccessSample 'autologon')
        if (($siAl.Text + ' ' + $siAl.ShareText + ' ' + $siAl.Sub + ' ' + $siRaw) -match '(?i)DefaultPassword\s*[:=]') { throw 'Sign-in card must not show a password value name with data' }
        $secretSample = New-SignInAccessSample 'autologon'
        $secretSample | Add-Member -NotePropertyName DefaultPassword -NotePropertyValue 'SuperSecret-Passw0rd!' -Force
        $siSec = Get-SignInAccessCard $secretSample
        if (([string]$siSec.Text + ' ' + [string]$siSec.ShareText + ' ' + [string]$siSec.Sub + ' ' + (Get-SignInAccessRawText $secretSample)) -match 'SuperSecret-Passw0rd') { throw 'Sign-in output leaked an automatic-sign-in password' }
        if ($srcFh -match 'Get-NetFirewall' -or $srcFh -match 'Enable-NetFirewall' -or $srcFh -match 'Set-NetFirewall' -or $srcFh -match 'advfirewall' -or $srcFh -match 'Test-NetConnection' -or $srcFh -match 'System\.Net\.Sockets' -or $srcFh -match 'TcpListener' -or $srcFh -match 'fDenyTSConnections[^\r\n]*Set-ItemProperty' -or $srcFh -match 'GetValue\(\s*[''\"]DefaultPassword') { throw 'Sign-in/RDP scan must stay registry-only and must not read DefaultPassword data or touch the firewall' }
        $siActs = @($siOk.Buttons | ForEach-Object { $_.Action })
        if ($siActs -notcontains ('open:' + $global:TK.NetplwizApp) -or $siActs -notcontains ('open:' + $global:TK.UacSettingsApp) -or $siActs -notcontains ('open:' + $global:TK.RemoteDesktopUri)) { throw 'Sign-in card must offer User Accounts, UAC settings and Remote Desktop settings' }
        St-Ok 'signin280' 'Automatic sign-in and UAC off are Attention; Remote Desktop on is Look; Home cannot host Remote Desktop is Info; no password is read or shown; no firewall prompt path'
        $pvOk = Get-SafeCleanupConfirmText (New-SafeCleanupPreviewSample 'default')
        $pvNr = Get-SafeCleanupConfirmText (New-SafeCleanupPreviewSample 'notread')
        if ($pvOk -notmatch 'Run the full safe cleanup' -or $pvOk -notmatch 'Recycle Bin: 6 items' -or $pvOk -notmatch '\(estimate\)' -or $pvOk -notmatch 'Games, saves, and wallpaper') { throw 'Safe-cleanup confirm must include a Recycle Bin count, an estimate, and the games/saves/wallpaper line' }
        if ($pvNr -notmatch 'Recycle Bin count: not read' -or $pvNr -notmatch 'Temporary files this job may clean: not read') { throw 'Safe-cleanup confirm must say not read when the preview was not read' }
        $nxtA = Get-WhatToDoNext @(@{ Title='Storage'; Level='Attention'; Buttons=@(@{ Text='Free up space'; Action='go-clean' }) }, @{ Title='Clock'; Level='Look'; Buttons=@(@{ Text='Open Date & time'; Action='open:ms-settings:dateandtime' }) }, @{ Title='Backup'; Level='Look'; Buttons=@(@{ Text='Open Backup settings'; Action='open:ms-settings:backup' }) }, @{ Title='Printer'; Level='Look'; Buttons=@(@{ Text='Open Printers'; Action='open:ms-settings:printers' }) }) 3
        if ($nxtA.Items.Count -ne 3 -or $nxtA.Text -notmatch 'What to do next:' -or $nxtA.Text -match 'Printer') { throw 'What to do next must list at most three already-flagged official buttons' }
        $nxtG = Get-WhatToDoNext @(@{ Title='Clock'; Level='Good'; Buttons=@(@{ Text='Open Date & time'; Action='open:ms-settings:dateandtime' }) }) 3
        if ($nxtG.Text -notmatch 'nothing needs fixing') { throw 'What to do next must not treat Good cards as things to fix' }
        if (-not (N 'HealthCompareLast') -or -not (N 'HealthNext') -or -not (N 'HomeAdminNote') -or -not (N 'HomeFirstRunNote') -or -not (N 'HealthShowFineBox') -or -not (N 'HomeRestartAdmin') -or -not (N 'ViewSimple') -or -not (N 'TabSimple') -or -not (N 'SimpleCheckBtn') -or -not (N 'SimpleShare') -or -not (N 'SimpleReassure') -or -not (N 'DarkModeBox') -or -not (N 'HealthFilterBox') -or -not (N 'SimpleFixAll') -or -not (N 'ViewFixResults') -or -not (N 'FixResultsRestart') -or -not (N 'FixResultsLater')) { throw '2.9/3.0/3.1/3.1.1/3.2 first-run controls are missing' }
        St-Ok 'preview290' 'Safe-cleanup confirm shows a Recycle Bin count and labeled estimates or not read; What to do next lists at most three already-flagged official buttons; games, saves and wallpaper stay named as not touched'
        $tmpCmp = Join-Path $env:TEMP ('pctk-st290-cmp-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpCmp -Force | Out-Null
        $none = Get-CompareWithLastResult $null $tmpCmp 'SAMPLEPC' ''
        if ($none.Ok -or $none.Message -notmatch 'no earlier Check this PC report') { throw 'Compare with the last check must use a plain message when there is no earlier check' }
        $sys = $(if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' })
        $sOld = [pscustomobject]@{ Stage='check'; TakenAt='2026-01-02 10:00:00'; ToolkitVersion='2.8.0'; ComputerName='SAMPLEPC'; Lite=$true; LiteSkipped=@(); SystemDrive=$sys; Health=@([pscustomobject]@{Area='Disk space'; Level='Look'; Detail='sample'}); Disks=@([pscustomobject]@{Drive=$sys; FreeBytes=10GB}); StartupEnabledCount=7 }
        $sNew = [pscustomobject]@{ Stage='check'; TakenAt='2026-01-03 10:00:00'; ToolkitVersion='2.9.0'; ComputerName='SAMPLEPC'; Lite=$true; LiteSkipped=@(); SystemDrive=$sys; Health=@([pscustomobject]@{Area='Disk space'; Level='Good'; Detail='sample'}); Disks=@([pscustomobject]@{Drive=$sys; FreeBytes=20GB}); StartupEnabledCount=4 }
        $dOld = Join-Path $tmpCmp 'SAMPLEPC_2026-01-02_1000'
        New-Item -ItemType Directory -Path $dOld -Force | Out-Null
        [void](Save-CheckReport $sOld $dOld)
        $hit = Get-CompareWithLastResult $sNew $tmpCmp 'SAMPLEPC' ''
        if (-not $hit.Ok -or -not $hit.Previous -or ((Get-TwoCheckPlain $hit.Previous.Snapshot $sNew).FreeText -notmatch '->')) { throw 'Compare with the last check must reuse the 2.7 compare for the earlier report on this PC' }
        $plain290 = Get-TwoCheckPlain $hit.Previous.Snapshot $sNew
        if (((Get-TwoCheckShareText $plain290 $null) + (ConvertTo-TwoCheckHtml $plain290 @())) -match '(?i)score|health rating|/100') { throw 'Compare with the last check must not invent a score' }
        Remove-Item -LiteralPath $tmpCmp -Recurse -Force -ErrorAction SilentlyContinue
        St-Ok 'comparelast290' 'Compare with the last check uses a plain message when there is no earlier check, and otherwise reuses the 2.7 compare for the same PC with no score'
        $lpDesk = Get-LaptopPowerCard (New-LaptopPowerSample 'default') $false
        if ($null -ne $lpDesk) { throw 'Laptop power card, including battery health, must stay hidden on a desktop' }
        $lpOk = Get-LaptopPowerCard (New-LaptopPowerSample 'default') $true
        if ([string]$lpOk.Text -notmatch 'about 90%' -or [string]$lpOk.Text -notmatch 'estimate') { throw 'Battery health must show an official capacity estimate' }
        $lpMiss = Get-LaptopPowerCard (New-LaptopPowerSample 'healthmissing') $true
        if ([string]$lpMiss.Text -notmatch 'not read' -or $lpMiss.Level -eq 'Good') { throw 'Battery health not-read must say not read and must not be treated as OK' }
        $lpOver = Get-LaptopPowerCard (New-LaptopPowerSample 'healthover') $true
        if ([string]$lpOver.Text -notmatch 'does not treat it as better than new' -or [string]$lpOver.Text -match 'is better than new' -or [string]$lpOver.Text -notmatch 'estimate') { throw 'Battery health must not say better than new when full charge exceeds design' }
        $lpLeak = Get-LaptopPowerCard (New-LaptopPowerSample 'healthleaky') $true
        $lpRaw = Get-V220RawText 'laptop' (New-LaptopPowerSample 'healthleaky')
        if (([string]$lpLeak.Text + ' ' + [string]$lpLeak.ShareText + ' ' + $lpRaw) -match 'BAT-SERIAL-XYZ-999' -or (Test-LooksLikeBatterySecret ([string]$lpLeak.Text + ' ' + $lpRaw))) { throw 'Battery health must hide serials and IDs in the card, share text and raw values' }
        $upSrc = [IO.File]::ReadAllText((Join-Path $lib 'Upkeep.ps1'))
        if ($upSrc -match 'powercfg[^\r\n]*/energy') { throw 'Battery report must not run /energy, change a power plan, or auto-open the file' }
        $ibrSrc = $upSrc.Substring($upSrc.IndexOf('function Invoke-BatteryReport'), 1800)
        if ($ibrSrc -match 'Start-Process' -or $ibrSrc -match 'Invoke-Item' -or $ibrSrc -match 'setactive') { throw 'Battery report must not run /energy, change a power plan, or auto-open the file' }
        $brActs = @($lpOk.Buttons | ForEach-Object { $_.Action })
        if ($brActs -notcontains 'open:ms-settings:powersleep' -or $brActs -notcontains 'battery-report') { throw 'Laptop power must offer Power & battery settings and Make a battery report' }
        St-Ok 'battery290' 'Battery health is an estimate or not read, hidden on desktops, with no replacement cutoff; the report button is present; serials stay out of card, share and raw text'
        $wsNone = Get-WorkSchoolCard (New-WorkSchoolSample 'default')
        $wsDom = Get-WorkSchoolCard (New-WorkSchoolSample 'domain')
        $wsEnt = Get-WorkSchoolCard (New-WorkSchoolSample 'entra')
        $wsHyb = Get-WorkSchoolCard (New-WorkSchoolSample 'hybrid')
        $wsWp = Get-WorkSchoolCard (New-WorkSchoolSample 'workplace')
        $wsNr = Get-WorkSchoolCard (New-WorkSchoolSample 'notread')
        $wsLeak = Get-WorkSchoolCard (New-WorkSchoolSample 'leaky')
        if ($wsNone.Level -ne 'Info' -or $wsDom.Level -ne 'Info' -or $wsEnt.Level -ne 'Info' -or $wsHyb.Level -ne 'Info' -or $wsWp.Level -ne 'Info') { throw 'Work or school must be Info only when the join state was read' }
        if ($wsNr.Level -ne 'Unknown') { throw 'Work or school not-read must not be treated as OK' }
        $leakAll = ([string]$wsLeak.Text + ' ' + [string]$wsLeak.ShareText + ' ' + [string]$wsLeak.Sub + ' ' + (Get-WorkSchoolRawText (New-WorkSchoolSample 'leaky')))
        if ($leakAll -match 'CONTOSO' -or $leakAll -match 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee' -or $leakAll -match 'ffffffff-1111-2222-3333-444444444444' -or $leakAll -match 'enrollment.manage.microsoft.com') { throw 'Work or school must never show tenant, device or domain names' }
        $shareWs = Get-ShareSummaryText ([pscustomobject]@{ Health=@(); WorkSchool=(New-WorkSchoolSample 'leaky'); ComputerName='SAMPLEPC'; ToolkitVersion='2.9.0'; Notes=@() }) $false
        if ($shareWs -match 'Work or school' -or $shareWs -match 'CONTOSO' -or $shareWs -match 'Entra') { throw 'Work or school must never appear in the shareable summary' }
        $wpSrc = [IO.File]::ReadAllText((Join-Path $lib 'Workplace.ps1'))
        if ($wpSrc -match 'dsregcmd[^\r\n]*(/leave|/join|/debug|/forcerecovery)' -or $wpSrc -match 'Start-Process[^\r\n]*dsregcmd') { throw 'Work or school must never join, leave or unenroll' }
        $wsActs = @($wsNone.Buttons | ForEach-Object { $_.Action })
        if ($wsActs -notcontains ('open:' + $global:TK.WorkplaceSettingsUri)) { throw 'Work or school must offer Access work or school settings only' }
        St-Ok 'workplace290' 'Work or school is Info only, never shows tenant, device or domain names, is omitted from the shareable summary, and never joins, leaves or unenrolls'

        # 3.0.0 High Contrast stand-in at 100%, 125% and 150%, with larger text where practical.
        $oldHc = $script:ForceHighContrast
        $oldScaleMode = 'default'
        try { $oldScaleMode = Get-TextSizeMode } catch { }
        try {
            $script:ForceHighContrast = $true
            Show-View 'ViewHealth'
            if ($script:HealthSnap) { Show-HealthResult $script:HealthSnap }
            Apply-HighContrastTheme
            Apply-UiTextScale
            $pal = Get-HighContrastPalette
            if (-not $pal -or ($pal.Source -ne 'SystemColors' -and $pal.Source -ne 'StandIn')) { throw 'High Contrast palette was not applied' }
            if ((Get-Command Test-UiLayoutPlanOk -ErrorAction SilentlyContinue)) {
                if (-not (Test-UiLayoutPlanOk (Get-UiLayoutPlan 1.25 1.0))) { throw 'Layout plan at 125% scaling failed' }
                if (-not (Test-UiLayoutPlanOk (Get-UiLayoutPlan 1.50 1.0))) { throw 'Layout plan at 150% scaling failed' }
                if (-not (Test-UiLayoutPlanOk (Get-UiLayoutPlan 1.25 1.25))) { throw 'Layout plan at 125% scaling with larger text failed' }
                if (-not (Test-UiLayoutPlanOk (Get-UiLayoutPlan 1.50 1.25))) { throw 'Layout plan at 150% scaling with larger text failed' }
            }
            Save-Render $root (Join-Path $SelfTestOut '50-contrast-100.png') 1040 1200
            Save-Render $root (Join-Path $SelfTestOut '51-contrast-125.png') 1300 1500
            try { [void](Set-TextSizeMode $global:TK.TextSizeLarger) } catch { }
            Apply-UiTextScale
            if ($script:HealthSnap) { Show-HealthResult $script:HealthSnap }
            Apply-HighContrastTheme
            Save-Render $root (Join-Path $SelfTestOut '52-contrast-125-larger.png') 1300 1500
            Save-Render $root (Join-Path $SelfTestOut '53-contrast-150.png') 1560 1800
            Save-Render $root (Join-Path $SelfTestOut '54-contrast-150-larger.png') 1560 1800
            St-Ok 'contrast300' 'High Contrast theme (SystemColors when on, stand-in for tests) at 100%, 125% and 150% scaling, including larger text'
        } finally {
            $script:ForceHighContrast = $oldHc
            try { [void](Set-TextSizeMode $oldScaleMode) } catch { }
            try { if (N 'TextSizeBox') { (N 'TextSizeBox').IsChecked = ($oldScaleMode -eq $global:TK.TextSizeLarger) } } catch { }
            try { Apply-UiTextScale } catch { }
            try { Apply-HighContrastTheme } catch { }
            try { if ($script:HealthSnap) { Show-HealthResult $script:HealthSnap } } catch { }
        }

        # 3.0.0 first-run detect only (never unblocks a file, never strips the zone, never changes Windows security settings).
        if (-not (N 'HomeFirstRunNote')) { throw 'First-run note on the home screen is missing' }
        $zipRoot = 'C:\Users\Public\AppData\Local\Temp\Temp1_toolkit.zip\pc-toolkit'
        $zipSt = Get-FirstRunStatus -Root $zipRoot -Reports ($zipRoot + '\Reports')
        if (-not $zipSt.FromZip) { throw 'Running from inside a zip was not detected' }
        if (([string](@($zipSt.Messages) -join ' ')) -notmatch 'Extract the whole toolkit folder first') { throw 'Zip first-run message is not plain English' }
        $tmpBase = $env:TEMP
        if (-not $tmpBase) { $tmpBase = $env:TMP; if (-not $tmpBase) { $tmpBase = [IO.Path]::GetTempPath() } }
        $tmpRepOk = Join-Path $tmpBase ('pctk-frw-' + [guid]::NewGuid().ToString('N'))
        $tmpRepBad = Join-Path $tmpRepOk 'not-a-dir.txt'
        try {
            New-Item -ItemType Directory -Path $tmpRepOk -Force | Out-Null
            if (-not (Test-ReportsWritable $tmpRepOk)) { throw 'A writable Reports folder was reported as not writable' }
            [IO.File]::WriteAllText($tmpRepBad, 'x')
            if (Test-ReportsWritable $tmpRepBad) { throw 'A file path was reported as a writable Reports folder' }
        } finally {
            try { Remove-Item -LiteralPath $tmpRepOk -Recurse -Force -ErrorAction SilentlyContinue } catch { }
        }
        $zoneFlag = Test-HasZoneIdentifier (Join-Path $PSScriptRoot 'Gui.ps1')
        if ($zoneFlag -notin @($true, $false)) { throw 'Zone.Identifier detect did not return a boolean' }
        $frText = ([string](Get-FirstRunStatusText $zipSt))
        if ($frText -match '(?i)HostUrl|ReferrerUrl' -or $frText -match ('(?i)' + 'Unblock' + '-File') -or $frText -match ('(?i)Smart' + 'Screen')) { throw 'First-run text mentioned a private URL or a forbidden fix' }
        St-Ok 'firstrun300' 'first-run detect only: zip temp, unwritable Reports, and Zone.Identifier are explained in plain English; nothing is unblocked or stripped'

        # 3.1.0: self-test prefs stay under SelfTestOut; stray test prefs in live Reports are cleaned.
        if (-not $global:TK.PrefReports -or [string]$global:TK.PrefReports -notlike ($SelfTestOut + '*')) { throw 'Self-test preference folder was not redirected under SelfTestOut' }
        [void](Set-TextSizeMode $global:TK.TextSizeDefault)
        $tsp = Get-TextSizeFlagPath
        if (-not $tsp -or $tsp.IndexOf([string]$SelfTestOut) -lt 0) { throw 'text-size flag was not written under SelfTestOut' }
        $tspTxt = [IO.File]::ReadAllText($tsp)
        if ($tspTxt -notmatch 'pctk-selftest-pref') { throw 'self-test text-size file is missing the self-test marker' }
        if ($script:LiveReports) {
            $liveTsPath = Join-Path $script:LiveReports 'text-size.txt'
            if (Test-Path -LiteralPath $liveTsPath) {
                $liveTs = [IO.File]::ReadAllText($liveTsPath)
                if (Test-IsSelfTestPrefContent 'text-size.txt' $liveTs) { throw 'live Reports still has a stray self-test text-size.txt' }
            }
        }
        $dirt = Join-Path $SelfTestOut 'cleanup-probe'
        New-Item -ItemType Directory -Path $dirt -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $dirt 'text-size.txt'), "default`r`n")
        [IO.File]::WriteAllText((Join-Path $dirt 'welcome-seen.txt'), "The PC Tune-up Toolkit welcome screen was hidden on 2026-01-01.`r`n")
        $cleaned = @(Clear-StraySelfTestPrefs $dirt)
        if ($cleaned -notcontains 'text-size.txt') { throw 'Clear-StraySelfTestPrefs did not remove a default text-size leftover' }
        if ($cleaned -contains 'welcome-seen.txt') { throw 'Clear-StraySelfTestPrefs removed a real welcome-seen file' }
        if (-not (Test-Path -LiteralPath (Join-Path $dirt 'welcome-seen.txt'))) { throw 'real welcome-seen file was deleted' }
        St-Ok 'prefs310' 'self-test preference files stay under SelfTestOut; only stray self-test pref files are cleaned; user welcome-seen is kept'

        # 3.1.0 quiet saved reports and compare pages.
        $repS = [pscustomobject]@{
            Stage='check'; TakenAt='2026-11-26 14:00:00'; ToolkitVersion=$global:TK.Version; ComputerName='SECRETPC'
            Health=@([pscustomobject]@{Area='Disk space'; Level='Look'; Detail='C: is getting full.'}, [pscustomobject]@{Area='Startup load'; Level='Good'; Detail='4 apps start with Windows.'}, [pscustomobject]@{Area='Clock'; Level='Unknown'; Detail='not read'})
            Notes=@(); Lite=$true; LiteSkipped=@(); RanAsAdmin=$false
            Os=[pscustomobject]@{Name='Windows'; Version='11'; Build='1'; Architecture='64-bit'}
            Cpu=[pscustomobject]@{Name='CPU'; Cores=4; Threads=8}; Ram=[pscustomobject]@{TotalGB=16; InUseGB=4; InUsePct=25}
            Gpus=@(); Disks=@(); UptimeHours=1; LastBoot='2026-11-26'; Model='PC'; PowerPlan=[pscustomobject]@{Name='Balanced'}
            Updates=[pscustomobject]@{Status='OK'; Count=$null; RestartPending=$false}
            Security=[pscustomobject]@{DefenderAntivirus='On'; RealTimeProtection='On'; SignaturesUpdated=''; DefenderMode=''; AntivirusProducts=@(); Firewall='On (all profiles)'}
            Startup=@(); StartupEnabledCount=4; TopRam=@(); TopCpu=@()
            Gaming=[pscustomobject]@{GameMode='On'; HardwareGpuScheduling='On'; GameBarCaptures='Off'; BackgroundRecording='Off'}
            Bloat=@(); Browsers=@(); Temp=[pscustomobject]@{UserTempBytes=1; WindowsTempBytes=1; RecycleBinBytes=1; BrowserCacheBytes=1; Estimate=$true}
            Benchmark=[pscustomobject]@{CpuMBps=$null; DiskWriteMBps=$null; SmallFilesPerSec=$null; Note=''}
        }
        $htmlQ = ConvertTo-SnapshotHtml $repS @([pscustomobject]@{Kind='PC name'; Value='SECRETPC'})
        $htmlShare = ConvertTo-SnapshotHtml $repS @([pscustomobject]@{Kind='PC name'; Value='SECRETPC'}) -Share
        if ($htmlQ -notmatch 'Needs a look' -or $htmlQ -notmatch 'These look fine' -or $htmlQ -notmatch 'Full details') { throw 'Saved HTML is missing the quiet layout or Full details' }
        if ($htmlQ -match '(?i)health rating|/100') { throw 'Saved HTML mentions a score' }
        $fineAt = $htmlQ.IndexOf('These look fine')
        $lookAt = $htmlQ.IndexOf('Needs a look')
        if ($lookAt -lt 0 -or $fineAt -lt 0) { throw 'Quiet HTML headings are missing' }
        $clockLook = $htmlQ.Substring($lookAt, [Math]::Max(0, $fineAt - $lookAt))
        if ($clockLook -notmatch 'Clock' -or $clockLook -notmatch 'not read') { throw 'Unknown/not read clock was not kept out of the fine group' }
        if ($htmlShare -match 'SECRETPC') { throw 'Shareable HTML leaked the PC name' }
        $repS2 = [pscustomobject]@{ TakenAt='2026-11-26 15:00:00'; Lite=$true; LiteSkipped=@(); Health=@([pscustomobject]@{Area='Disk space'; Level='Good'; Detail='fine now'}, [pscustomobject]@{Area='Startup load'; Level='Good'; Detail='4 apps'}, [pscustomobject]@{Area='Clock'; Level='Unknown'; Detail='not read'}); Disks=@(); StartupEnabledCount=4 }
        $plainCmp = Get-TwoCheckPlain $repS $repS2
        $cmpHtml = ConvertTo-TwoCheckHtml $plainCmp $null
        if ($cmpHtml -notmatch 'What got better' -or $cmpHtml -notmatch 'Full details' -or $cmpHtml -match '(?i)health rating|/100') { throw 'Compare HTML is missing the quiet layout or mentions a score' }
        if ($cmpHtml -notmatch 'looked fine both times') { throw 'Compare HTML does not title-only the fine/same cards' }
        [IO.File]::WriteAllText((Join-Path $SelfTestOut '57-report-quiet.html'), $htmlQ)
        [IO.File]::WriteAllText((Join-Path $SelfTestOut '57b-compare-quiet.html'), $cmpHtml)
        St-Ok 'report310' 'saved HTML and compare pages use the quiet/short layout; Unknown stays out of the fine group; no score; shareable HTML is redacted'

        # 3.1.0 What's new once per version, never on first run.
        $oldPref = $global:TK.PrefReports
        $wnDir = Join-Path $SelfTestOut 'whatsnew-probe'
        New-Item -ItemType Directory -Path $wnDir -Force | Out-Null
        $global:TK.PrefReports = $wnDir
        if (Test-ShouldShowWhatsNew) { throw "What's new must not show on first run (welcome not seen)" }
        [void](Set-WelcomeSeen)
        $ls = Get-LastSeenVersionFlagPath
        if ($ls -and (Test-Path -LiteralPath $ls)) { Remove-Item -LiteralPath $ls -Force }
        if (-not (Test-ShouldShowWhatsNew)) { throw "What's new should show after welcome was seen and the last-seen version is missing (upgrade)" }
        [void](Dismiss-WhatsNew)
        if (Test-ShouldShowWhatsNew) { throw "What's new still shows after it was dismissed" }
        $wnd = Show-WhatsNewDialog -NoShow
        if ([string]$wnd.FindName('DlgTitle').Text -notmatch 'new') { throw "What's new dialog title is wrong" }
        Save-Render $wnd.FindName('DlgRoot') (Join-Path $SelfTestOut '58-whats-new.png') 560 720
        $wnd.Close()
        $global:TK.PrefReports = $oldPref
        St-Ok 'whatsnew310' "What's new shows once per version after an upgrade, can be dismissed, and never shows on first run"

        # 3.1.0 limited mode UI. Do not call Start-ToolkitElevated here (that would show a real UAC prompt).
        if (-not (N 'HomeRestartAdmin')) { throw 'Restart as admin button is missing' }
        Show-LimitedModeHome
        $lim = Get-LimitedModeText $false
        if ($lim -notmatch 'Restart as admin' -or $lim -notmatch 'Needs admin' -or $lim -notmatch 'Windows system files') { throw 'Limited-mode text does not list Restart as admin or the cards that need admin' }
        $btnVis = [string](N 'HomeRestartAdmin').Visibility
        if ($script:IsAdmin -and $btnVis -eq 'Visible') { throw 'Restart as admin should be hidden when already admin' }
        if (-not $script:IsAdmin -and $btnVis -ne 'Visible') { throw 'Restart as admin should be visible in limited mode' }
        if ((N 'HomeRestartAdmin').Content -ne 'Restart as admin') { throw 'Restart as admin button label is wrong' }
        Save-Render (N 'Root') (Join-Path $SelfTestOut '59-limited-home.png') 1040 900
        St-Ok 'admin310' 'limited mode lists checks that need admin and shows one Restart as admin button; startup does not auto-prompt'

        $wd = Show-WelcomeDialog -NoShow
        $wcb = $wd.FindName('DlgExtra').Content
        if ($wd.FindName('DlgTitle').Text -ne 'Welcome to PC Tune-up Toolkit' -or [string]$wcb.Content -ne "Don't show again" -or $wcb.IsChecked) { throw 'Welcome screen is wrong' }
        Save-Render $wd.FindName('DlgRoot') (Join-Path $SelfTestOut '36-welcome.png') 560 720
        $wd.Close()
        St-Ok 'welcome' 'welcome screen ("Don''t show again" unticked; nothing saved in the self-test)'
        $cdd = Show-CrashDetails (@(Get-CrashSamples)[1]) -NoShow
        Save-Render $cdd.FindName('DlgRoot') (Join-Path $SelfTestOut '31-crash-details.png') 660 720
        $cdd.Close()
        St-Ok 'crashdlg' 'crash details dialog (grouped by app and module, sample data)'
        $cs = Get-ConnectionSample
        if ($cs.Verdict.Level -ne 'Look' -or $cs.Verdict.Headline -notmatch 'between this PC and your router') { throw ('Connection sample verdict: ' + $cs.Verdict.Headline) }
        $cdl = Show-ConnectionResult $cs -NoShow
        if ([string]$cdl.FindName('DlgText').Text -notmatch 'Wi-Fi signal is 42%') { throw 'Connection dialog misses the Wi-Fi tip' }
        $connBtns = @($cdl.FindName('DlgButtons').Children | ForEach-Object { [string]$_.Content })
        if ($connBtns -notcontains 'Open Network troubleshooter settings' -or $connBtns -notcontains 'Open Get Help') { throw 'Connection dialog must offer the official Network troubleshooter' }
        if (($connBtns -join ' ') -match '(?i)network reset') { throw 'Connection dialog must not offer a network reset' }
        Save-Render $cdl.FindName('DlgRoot') (Join-Path $SelfTestOut '28-connection-check.png') 620 640
        $cdl.Close()
        St-Ok 'connection' ('connection check result (sample): ' + $cs.Verdict.Headline)
        Show-CleanPicker
        if (@($script:CleanBoxes | Where-Object { [string]$_.Tag -eq 'trim' -and $_.IsChecked }).Count -ne 0) { throw 'Optimize SSDs must start unticked' }
        if (@($script:CleanBoxes | Where-Object { @('mouseaccel', 'repair') -contains [string]$_.Tag -and $_.IsChecked }).Count -ne 0) { throw 'Mouse acceleration and Windows file repair must start unticked' }
        if (@($script:CleanBoxes | Where-Object { @('mouseaccel', 'repair') -contains [string]$_.Tag }).Count -ne 2) { throw 'Clean picker is missing the 1.8.0 options' }
        $rbox = @($script:CleanBoxes | Where-Object { [string]$_.Tag -eq 'repair' })[0]
        if ((-not $script:IsAdmin) -and $rbox.IsEnabled) { throw 'Windows file repair must be locked with Needs admin when not elevated' }
        foreach ($k2 in @('restoreon', 'faststartup', 'volscan')) {
            $b2 = @($script:CleanBoxes | Where-Object { [string]$_.Tag -eq $k2 })
            if ($b2.Count -ne 1) { throw ('Clean picker is missing the 2.0.0 option ' + $k2) }
            if ($b2[0].IsChecked) { throw ($k2 + ' must start unticked') }
            if ((-not $script:IsAdmin) -and $b2[0].IsEnabled) { throw ($k2 + ' must be locked with Needs admin when not elevated') }
        }
        $hb2 = @($script:CleanBoxes | Where-Object { [string]$_.Tag -eq 'hibernate' })[0]; $fb2 = @($script:CleanBoxes | Where-Object { [string]$_.Tag -eq 'faststartup' })[0]
        $fbWas = $fb2.IsEnabled; $fb2.IsEnabled = $true
        $hb2.IsChecked = $true; $fb2.IsChecked = $true
        if ($hb2.IsChecked) { throw 'Ticking Fast Startup must untick hibernation' }
        $hb2.IsChecked = $true
        if ($fb2.IsChecked) { throw 'Ticking hibernation must untick Fast Startup' }
        $hb2.IsChecked = $false; $fb2.IsEnabled = $fbWas
        Save-Render $root (Join-Path $SelfTestOut '35-clean-picker-v200.png') 1040 2000
        St-Ok 'picker200' ('clean picker 2.0.0: restore points on, Fast Startup off and drive scan unticked' + $(if (-not $script:IsAdmin) { ', locked (Needs admin)' } else { '' }) + '; hibernation and Fast Startup never both ticked')
        Save-Render $root (Join-Path $SelfTestOut '29-clean-picker-v180.png') 1040 1500
        St-Ok 'pickermouse' ('clean picker: mouse acceleration and Windows file repair unticked' + $(if (-not $script:IsAdmin) { ', repair locked (Needs admin)' } else { '' }))
        Save-Render $root (Join-Path $SelfTestOut '23-clean-picker-v160.png') 1040 1300
        St-Ok 'pickertrim' 'clean picker with the unticked TRIM option'
        $script:AppList = $null
        try { [void](Set-UiTab 'advanced') } catch { }
        try { Update-UiTabBar } catch { }
        Show-View 'ViewHome'
        Save-Render $root (Join-Path $SelfTestOut '14-home-tiles.png')
        St-Ok 'hometiles' 'Advanced home: tiles incl. Back up files first, one Tech tools link, scrollable'
    } catch {
        Write-Host ('FAIL ' + $_.Exception.Message) -ForegroundColor Red
        Write-Host ([string]$_.ScriptStackTrace)
        $code = 1
    }
    if (-not (Write-StTotals ($code -ne 0))) { $code = 1 }
    exit $code
}

#  Live USB banner test (real removable drive only). Never sets
#  ForceRepairDrive. Never applies changes. Prefs stay under SelfTestOut.
# ---------------------------------------------------------------------
if ($LiveUsbBannerTest) {
    $ErrorActionPreference = 'Stop'
    if (-not $SelfTestOut) { throw 'LiveUsbBannerTest needs -SelfTestOut' }
    New-Item -ItemType Directory -Path $SelfTestOut -Force | Out-Null
    if ([bool]$global:TK.ForceRepairDrive) { throw 'ForceRepairDrive must stay off for the live USB banner test' }
    $root = [string]$global:TK.Root
    Write-Host ('LIVE USB ROOT=' + $root)
    if (-not (Test-IsRemovableToolkitRoot $root)) { throw ('Toolkit root is not on a removable drive: ' + $root) }
    $st = Get-RepairDriveStatus
    Write-Host ('LIVE USB FromRemovable=' + $st.FromRemovable + ' ReadOnly=' + $st.ReadOnly + ' AllowChanges=' + $st.AllowChanges)
    if (-not $st.FromRemovable -or -not $st.ReadOnly) { throw 'Live USB test must detect a read-only repair drive from the real path' }
    if ([string]$st.Banner -notmatch 'Allow changes on this PC') { throw 'Live USB banner text is missing Allow changes on this PC' }
    if (-not (Test-IsRepairDriveReadOnly)) { throw 'Test-IsRepairDriveReadOnly should be true' }
    [void](Show-RepairDriveBanner)
    $ban = N 'RepairDriveBanner'
    $banBtn = N 'RepairDriveAllow'
    if (-not $ban -or [string]$ban.Visibility -ne 'Visible') { throw 'Live USB read-only banner was not shown' }
    if (-not $banBtn -or [string]$banBtn.Visibility -ne 'Visible' -or [string]$banBtn.Content -notmatch 'Allow changes on this PC') { throw 'Live USB banner is missing the Allow changes button' }
    try { Show-View 'ViewSimple' } catch { }
    try { $script:win.UpdateLayout() } catch { }
    $shot = Join-Path $SelfTestOut '36-usb-banner-live.png'
    Save-Render (N 'Root') $shot 1040 740
    if (-not (Test-Path -LiteralPath $shot) -or (Get-Item -LiteralPath $shot).Length -lt 1000) { throw 'Live USB banner screenshot was not written' }
    $statusPath = Join-Path $SelfTestOut '36-usb-banner-live.txt'
    $lines = @(
        ('Root=' + $root),
        ('ForceRepairDrive=' + [bool]$global:TK.ForceRepairDrive),
        ('FromRemovable=' + $st.FromRemovable),
        ('ReadOnly=' + $st.ReadOnly),
        ('AllowChanges=' + $st.AllowChanges),
        ('Banner=' + $st.Banner)
    )
    [IO.File]::WriteAllText($statusPath, (($lines -join "`r`n") + "`r`n"))
    Write-Host ('LIVE USB BANNER TEST OK shot=' + $shot + ' size=' + (Get-Item -LiteralPath $shot).Length)
    exit 0
}

# ---------------------------------------------------------------------
#  Run
# ---------------------------------------------------------------------
try { [NosTK.ConsoleWin]::Hide() } catch { }
$script:Timer.Start()
$script:WelcomeDone = $false
$script:win.Add_ContentRendered({
    if ($script:WelcomeDone) { return }
    $script:WelcomeDone = $true
    try { Apply-UiTextScale } catch { }
    try { if (-not (Test-WelcomeSeen)) { Show-WelcomeDialog } } catch { }
    try { if (Get-Command Test-ShouldShowWhatsNew -ErrorAction SilentlyContinue) { if (Test-ShouldShowWhatsNew) { Show-WhatsNewDialog } } } catch { }
    try { Offer-UnfinishedCleanup } catch { }
})
try {
    $app = New-Object System.Windows.Application
    $app.ShutdownMode = 'OnMainWindowClose'
    [void]$app.Run($script:win)
} catch {
    Stop-WithFatal ('Window crashed: ' + $_.Exception.Message)
}
$sync.Abort = $true
exit 0
