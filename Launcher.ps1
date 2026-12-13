#requires -Version 5.1
<#
.SYNOPSIS
    Starts a compact WPF launcher for SSH aliases in the local SSH config.
.DESCRIPTION
    No host connection is made until a button is clicked. Connections are opened in
    Windows Terminal and use only aliases from %USERPROFILE%\.ssh\config.
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$script:ConfigPath = if ($env:HOMELAB_LAUNCHER_CONFIG) { $env:HOMELAB_LAUNCHER_CONFIG } else { Join-Path $PSScriptRoot 'devices.json' }
$script:DarkBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#101214')
$script:PanelBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#1C2229')
$script:TextBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#EDF1F4')
$script:MutedBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#9BA6AF')

function Get-LauncherConfig {
    param([string]$Json)
    if (-not $PSBoundParameters.ContainsKey('Json')) {
    if (-not (Test-Path -LiteralPath $script:ConfigPath -PathType Leaf)) {
        throw "Configuration file not found: $script:ConfigPath"
    }

    $Json = Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding UTF8
    }
    $config = ConvertFrom-Json -InputObject $Json
    if (-not $config.PSObject.Properties['title'] -or [string]::IsNullOrWhiteSpace($config.title)) { throw 'A title is required.' }
    if (-not $config.PSObject.Properties['devices'] -or $config.devices -isnot [array]) {
        throw 'devices.json must contain a devices array.'
    }

    foreach ($device in $config.devices) {
        # Optional JSON fields must exist before access under StrictMode.
        if (-not $device.PSObject.Properties['actions']) {
            $device | Add-Member -NotePropertyName actions -NotePropertyValue @()
        }
        if (-not $device.PSObject.Properties['apt']) {
            $device | Add-Member -NotePropertyName apt -NotePropertyValue $false
        }
        if ([string]::IsNullOrWhiteSpace($device.name) -or [string]::IsNullOrWhiteSpace($device.alias)) {
            throw 'Each device needs a name and SSH alias.'
        }
        if ($device.alias -notmatch '^[a-zA-Z0-9._-]+ {
            throw "Invalid SSH alias in devices.json: $($device.alias)"
        }
        if (-not $device.PSObject.Properties['color']) { $device | Add-Member -NotePropertyName color -NotePropertyValue '#65A8FF' }
        if (-not $device.color) { $device.color = '#65A8FF' }
        if ($device.color -and $device.color -notmatch '^#[0-9a-fA-F]{6}$') {
            throw "Invalid tab color for $($device.name). Use #RRGGBB."
        }
        foreach ($action in @($device.actions)) {
            if ([string]::IsNullOrWhiteSpace($action.label) -or [string]::IsNullOrWhiteSpace($action.command)) {
                throw "Every custom action for $($device.name) needs label and command."
            }
        }
    }
    return $config
}

function Get-SshAliases {
    param([Parameter(Mandatory)][string]$ConfigFile)
    if (-not (Test-Path -LiteralPath $ConfigFile -PathType Leaf)) {
        return @()
    }
    $sshDir = Split-Path -Parent $ConfigFile
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $active = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $aliases = [Collections.Generic.List[string]]::new()
    function Read-SshFile([string]$Path, [int]$Depth) {
        if ($Depth -gt 16) { throw 'SSH Include nesting exceeds 16 levels.' }
        $fullPath = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).ProviderPath
        if (-not $active.Add($fullPath)) { throw "SSH Include cycle: $fullPath" }
        try {
            foreach ($line in [IO.File]::ReadLines($fullPath)) {
                $clean = $line.Trim()
                if (-not $clean -or $clean.StartsWith('#')) { continue }
                if ($clean -notmatch '^(?i)(Host|Include)\s*(?:=\s*|\s+)(.+)$') { continue }
                $kind = $Matches[1]
                $tokens = [regex]::Matches($Matches[2], '"[^"]*"|[^\s#]+|#.*$')
                foreach ($token in $tokens) {
                    $value = $token.Value
                    if ($value.StartsWith('#')) { break }
                    if ($value.StartsWith('"') -and $value.EndsWith('"')) { $value = $value.Substring(1, $value.Length - 2) }
                    if ($kind -ieq 'Host') {
                        if ($value -match '^[A-Za-z0-9._-]+$' -and -not $value.StartsWith('-') -and $seen.Add($value)) { $aliases.Add($value) }
                    } else {
                        if ($value.StartsWith('~/') -or $value.StartsWith('~\')) { $value = Join-Path $env:USERPROFILE $value.Substring(2) }
                        elseif (-not [IO.Path]::IsPathRooted($value)) { $value = Join-Path $sshDir $value }
                        try { $files = @(Get-ChildItem -Path $value -File -ErrorAction Stop | Sort-Object FullName) }
                        catch [System.Management.Automation.ItemNotFoundException] { $files = @() }
                        foreach ($file in $files) {
                            Read-SshFile $file.FullName ($Depth + 1)
                        }
                    }
                }
            }
        } finally { [void]$active.Remove($fullPath) }
    }
    Read-SshFile $ConfigFile 0
    return $aliases.ToArray()
}

function Get-VisibleDevices {
    param([Parameter(Mandatory)]$Config, [AllowEmptyCollection()][string[]]$Aliases)
    $configured = @{}
    foreach ($device in $Config.devices) { $configured[$device.alias] = $device }
    foreach ($alias in $Aliases) {
        if ($configured.ContainsKey($alias)) { $configured[$alias] }
        else { [pscustomobject]@{ name = $alias; alias = $alias; color = '#65A8FF'; apt = $false; actions = @() } }
    }
}

function Quote-Argument([string]$Value) {
    '"' + $Value.Replace('"', '\"') + '"'
}

function Start-TerminalTab {
    param(
        [Parameter(Mandatory)]$Device,
        [string]$RemoteCommand
    )

    $wt = Get-Command wt.exe -ErrorAction SilentlyContinue
    if (-not $wt) {
        [Windows.MessageBox]::Show('Windows Terminal (wt.exe) was not found. Install it and try again.', 'Homelab Launcher', 'OK', 'Error') | Out-Null
        return
    }

    # -t allocates a terminal for sudo prompts. -NoExit intentionally keeps the tab open.
    $sshCommand = if ([string]::IsNullOrWhiteSpace($RemoteCommand)) {
        "ssh '$($Device.alias)'"
    } else {
        $escapedCommand = $RemoteCommand.Replace("'", "''")
        "ssh -t '$($Device.alias)' '$escapedCommand'"
    }
    # Encode the PowerShell command so Windows Terminal and Windows PowerShell
    # do not reinterpret shell operators or quotes in the remote command.
    $encodedCommand = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($sshCommand))
    $arguments = @(
        '-w', '0', 'new-tab',
        '--title', (Quote-Argument $Device.name),
        '--tabColor', (Quote-Argument $Device.color),
        'powershell.exe', '-NoExit', '-NoLogo', '-EncodedCommand', $encodedCommand
    ) -join ' '

    Start-Process -FilePath $wt.Source -ArgumentList $arguments | Out-Null
}

function New-ActionButton {
    param([string]$Caption, [scriptblock]$Action, [string]$AccentColor)
    $button = [Windows.Controls.Button]::new()
    $button.Content = $Caption
    $button.Margin = '0,0,8,8'
    $button.Padding = '14,6,14,6'
    $button.Foreground = $script:TextBrush
    $button.Background = [Windows.Media.BrushConverter]::new().ConvertFromString($AccentColor)
    $button.BorderThickness = '0'
    $button.Cursor = [Windows.Input.Cursors]::Hand
    $button.FontSize = 13
    $button.FontWeight = 'SemiBold'
    $button.Template = [Windows.Markup.XamlReader]::Parse(@'
<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="Button">
  <Border x:Name="Surface" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Background="{TemplateBinding Background}" BorderBrush="#405363" BorderThickness="1" CornerRadius="8" Padding="{TemplateBinding Padding}">
    <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
  </Border>
  <ControlTemplate.Triggers>
    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Surface" Property="BorderBrush" Value="#65A8FF"/><Setter TargetName="Surface" Property="Background" Value="#293746"/></Trigger>
    <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Surface" Property="BorderBrush" Value="#65A8FF"/></Trigger>
    <Trigger Property="IsPressed" Value="True"><Setter TargetName="Surface" Property="Opacity" Value="0.65"/></Trigger>
  </ControlTemplate.Triggers>
</ControlTemplate>
'@)
    $button.Add_Click($Action)
    return $button
}


function Restart-Launcher {
    if ($env:HOMELAB_LAUNCHER_EXE) {
        Start-Process -FilePath $env:HOMELAB_LAUNCHER_EXE
    } else {
        Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList ('-NoProfile -File "' + $PSCommandPath + '"')
    }
    $window.Close()
}

function Edit-LauncherConfig {
    $dialog = [Windows.Window]::new()
    $dialog.Title = 'Launcher-Konfiguration'
    $dialog.Width = 800
    $dialog.Height = 650
    $dialog.Owner = $window
    $dialog.WindowStartupLocation = 'CenterOwner'
    $dialog.Background = $script:DarkBrush
    $dialog.Foreground = $script:TextBrush
    $panel = [Windows.Controls.DockPanel]::new()
    $panel.Margin = '16'
    $dialog.Content = $panel
    $buttons = [Windows.Controls.WrapPanel]::new()
    [Windows.Controls.DockPanel]::SetDock($buttons, 'Bottom')
    [void]$panel.Children.Add($buttons)
    $editor = [Windows.Controls.TextBox]::new()
    $editor.AcceptsReturn = $true
    $editor.AcceptsTab = $true
    $editor.FontFamily = 'Consolas'
    $editor.FontSize = 14
    $editor.Background = $script:PanelBrush
    $editor.Foreground = $script:TextBrush
    $editor.VerticalScrollBarVisibility = 'Auto'
    $editor.HorizontalScrollBarVisibility = 'Auto'
    $editor.Text = Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding UTF8
    $original = $editor.Text
    $configPath = $script:ConfigPath
    [void]$panel.Children.Add($editor)
    $save = {
        $temp = $null
        try {
            [void](Get-LauncherConfig -Json $editor.Text)
            if ((Get-Content -LiteralPath $configPath -Raw -Encoding UTF8) -cne $original) {
                throw 'Configuration changed outside the editor. Reopen it before saving.'
            }
            $temp = $configPath + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
            [IO.File]::WriteAllText($temp, $editor.Text, [Text.UTF8Encoding]::new($false))
            [IO.File]::Replace($temp, $configPath, ($configPath + '.bak'))
            $dialog.DialogResult = $true
        } catch {
            [void][Windows.MessageBox]::Show($dialog, $_.Exception.Message, 'Configuration', 'OK', 'Error')
        } finally {
            if ($temp -and (Test-Path -LiteralPath $temp)) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }
        }
    }.GetNewClosure()
    [void]$buttons.Children.Add((New-ActionButton -Caption 'Speichern & neu laden' -AccentColor '#243A50' -Action $save))
    [void]$buttons.Children.Add((New-ActionButton -Caption 'Abbrechen' -AccentColor '#202A33' -Action ({ $dialog.Close() }.GetNewClosure())))
    if ($dialog.ShowDialog() -eq $true) { Restart-Launcher }
}

function Start-LauncherUpdate {
    if (-not $env:HOMELAB_LAUNCHER_EXE) {
        [void][Windows.MessageBox]::Show('Updates require the built executable.', 'Homelab Launcher')
        return
    }
    $stage = $null
    try {
        $target = [IO.Path]::GetFullPath($env:HOMELAB_LAUNCHER_EXE)
        $stage = Join-Path ([IO.Path]::GetDirectoryName($target)) ('.update-' + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($stage)
        $resource = [Reflection.Assembly]::GetEntryAssembly().GetManifestResourceStream('Updater.ps1')
        if (-not $resource) { throw 'Updater resource not found.' }
        $reader = [IO.StreamReader]::new($resource)
        try { $source = $reader.ReadToEnd() } finally { $reader.Dispose() }
        $info = [Diagnostics.ProcessStartInfo]::new()
        $info.FileName = Join-Path $PSHOME 'powershell.exe'
        $info.Arguments = '-NoProfile -NonInteractive -STA -EncodedCommand ' + [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($source))
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.EnvironmentVariables['HOMELAB_UPDATE_TARGET'] = $target
        $info.EnvironmentVariables['HOMELAB_UPDATE_STAGE'] = $stage
        $info.EnvironmentVariables['HOMELAB_UPDATE_PID'] = [string]$PID
        $info.EnvironmentVariables['HOMELAB_UPDATE_START'] = [string]([Diagnostics.Process]::GetCurrentProcess().StartTime.ToUniversalTime().Ticks)
        $process = [Diagnostics.Process]::Start($info)
        $updateButton = $script:updateButton
        $window = $script:window
        $updateButton.IsEnabled = $false
        $timer = [Windows.Threading.DispatcherTimer]::new()
        $timer.Interval = [TimeSpan]::FromMilliseconds(300)
        $timer.Add_Tick({
            if (Test-Path -LiteralPath (Join-Path $stage 'ready')) {
                $timer.Stop()
                $process.Dispose()
                $window.Close()
            } elseif ($process.HasExited) {
                $timer.Stop()
                $process.Dispose()
                $updateButton.IsEnabled = $true
            }
        }.GetNewClosure())
        $timer.Start()
    } catch {
        if ($stage -and (Test-Path -LiteralPath $stage)) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
        [void][Windows.MessageBox]::Show($_.Exception.Message, 'Homelab Launcher', 'OK', 'Error')
    }
}

try {
    $config = Get-LauncherConfig
    $sshConfig = Join-Path $env:USERPROFILE '.ssh\config'
    $visibleDevices = @(Get-VisibleDevices -Config $config -Aliases @(Get-SshAliases -ConfigFile $sshConfig))
} catch {
    [Windows.MessageBox]::Show($_.Exception.Message, 'Homelab Launcher', 'OK', 'Error') | Out-Null
    exit 1
}

$window = [Windows.Window]::new()
if ($env:HOMELAB_LAUNCHER_EXE) {
    Add-Type -AssemblyName System.Drawing
    $appIcon = [Drawing.Icon]::ExtractAssociatedIcon($env:HOMELAB_LAUNCHER_EXE)
    $window.Icon = [Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($appIcon.Handle, [Windows.Int32Rect]::Empty, [Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
    $appIcon.Dispose()
}
$window.Title = $config.title
$window.Width = 940
$window.Height = [Math]::Min(820, [Windows.SystemParameters]::WorkArea.Height)
$window.MinWidth = 680
$window.MinHeight = 500
$window.WindowStartupLocation = 'CenterScreen'
$window.WindowStyle = 'None'
$window.ResizeMode = 'CanResize'
$chrome = [Windows.Shell.WindowChrome]::new()
$chrome.CaptionHeight = 0
$chrome.ResizeBorderThickness = '6'
$chrome.CornerRadius = '0'
$chrome.GlassFrameThickness = '0'
[Windows.Shell.WindowChrome]::SetWindowChrome($window, $chrome)
$window.Background = $script:DarkBrush
$window.Foreground = $script:TextBrush

$root = [Windows.Controls.DockPanel]::new()
$root.LastChildFill = $true
$window.Content = $root

$headerBorder = [Windows.Controls.Border]::new()
$headerBorder.Margin = '24,20,24,14'
$headerBorder.Padding = '24,16,24,16'
$headerBorder.CornerRadius = '18'
$headerBorder.BorderThickness = '1'
$headerBorder.BorderBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#34506A')
$headerBorder.Background = [Windows.Media.LinearGradientBrush]::new([Windows.Media.ColorConverter]::ConvertFromString('#1A2734'), [Windows.Media.ColorConverter]::ConvertFromString('#171D27'), 125)
[Windows.Controls.DockPanel]::SetDock($headerBorder, 'Top')
[void]$root.Children.Add($headerBorder)
$headerBorder.Add_MouseLeftButtonDown({ if ($_.LeftButton -eq 'Pressed') { $window.DragMove() } })
$headerLayout = [Windows.Controls.DockPanel]::new()
$headerBorder.Child = $headerLayout
$windowButtons = [Windows.Controls.StackPanel]::new()
$windowButtons.Orientation = 'Horizontal'
$windowButtons.VerticalAlignment = 'Top'
[Windows.Controls.DockPanel]::SetDock($windowButtons, 'Right')
[void]$headerLayout.Children.Add($windowButtons)
$minimizeButton = New-ActionButton -Caption ([string][char]0x2212) -AccentColor '#202A33' -Action { $window.WindowState = 'Minimized' }
$minimizeButton.Width = 36
$minimizeButton.Height = 32
$minimizeButton.Padding = '0'
$minimizeButton.ToolTip = 'Minimieren'
[Windows.Automation.AutomationProperties]::SetName($minimizeButton, 'Minimieren')
[void]$windowButtons.Children.Add($minimizeButton)
$closeButton = New-ActionButton -Caption ([string][char]0x00D7) -AccentColor '#202A33' -Action { $window.Close() }
$closeButton.Width = 36
$closeButton.Height = 32
$closeButton.Padding = '0'
$closeButton.Margin = '0,0,0,8'
$closeButton.ToolTip = 'Beenden'
[Windows.Automation.AutomationProperties]::SetName($closeButton, 'Beenden')
[void]$windowButtons.Children.Add($closeButton)
$header = [Windows.Controls.StackPanel]::new()
[void]$headerLayout.Children.Add($header)
$kicker = [Windows.Controls.TextBlock]::new()
$kicker.Text = 'HOMELAB  /  SERVICEPORTAL'
$kicker.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#95C8FF')
$kicker.FontSize = 12
$kicker.FontWeight = 'Bold'
$kicker.Margin = '0,0,0,6'
[void]$header.Children.Add($kicker)
$title = [Windows.Controls.TextBlock]::new()
$title.Text = $config.title
$title.FontSize = 26
$title.FontWeight = 'SemiBold'
[void]$header.Children.Add($title)
$subtitle = [Windows.Controls.TextBlock]::new()
$subtitle.Text = 'SSH-Zugriff und Wartung für deine Systeme'
$subtitle.Margin = '0,4,0,0'
$subtitle.Foreground = $script:MutedBrush
[void]$header.Children.Add($subtitle)


$toolbar = [Windows.Controls.WrapPanel]::new()
$toolbar.Margin = '30,0,24,8'
[Windows.Controls.DockPanel]::SetDock($toolbar, 'Top')
[void]$root.Children.Add($toolbar)
[void]$toolbar.Children.Add((New-ActionButton -Caption 'Konfiguration' -AccentColor '#202A33' -Action { Edit-LauncherConfig }))
[void]$toolbar.Children.Add((New-ActionButton -Caption 'SSH-Konfiguration' -AccentColor '#202A33' -Action {
    try {
        if (-not (Test-Path -LiteralPath $sshConfig -PathType Leaf)) {
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent $sshConfig))
            # Create an empty file without overwriting an existing configuration.
            $stream = [IO.File]::Open($sshConfig, [IO.FileMode]::OpenOrCreate)
            $stream.Dispose()
        }
        Start-Process -FilePath notepad.exe -ArgumentList (Quote-Argument $sshConfig)
    } catch {
        [void][Windows.MessageBox]::Show($_.Exception.Message, 'Homelab Launcher', 'OK', 'Error')
    }
}))
[void]$toolbar.Children.Add((New-ActionButton -Caption 'Neu laden' -AccentColor '#202A33' -Action { Restart-Launcher }))
$updateButton = New-ActionButton -Caption ('Auf Updates pr' + [char]0x00FC + 'fen') -AccentColor '#243A50' -Action { Start-LauncherUpdate }
[void]$toolbar.Children.Add($updateButton)
if ($env:HOMELAB_LAUNCHER_EXE) {
    $versionText = [Windows.Controls.TextBlock]::new()
    $versionText.Text = 'v' + [Reflection.AssemblyName]::GetAssemblyName($env:HOMELAB_LAUNCHER_EXE).Version.ToString(3)
    $versionText.Foreground = $script:MutedBrush
    $versionText.Margin = '8,8,0,0'
    [void]$toolbar.Children.Add($versionText)
}

$sectionHeading = [Windows.Controls.TextBlock]::new()
$sectionHeading.Text = 'SYSTEME & ZUGRIFFE'
$sectionHeading.Margin = '30,0,30,8'
$sectionHeading.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#AFBDC9')
$sectionHeading.FontWeight = 'Bold'
$sectionHeading.FontSize = 12
[Windows.Controls.DockPanel]::SetDock($sectionHeading, 'Top')
[void]$root.Children.Add($sectionHeading)

$scroll = [Windows.Controls.ScrollViewer]::new()
$scroll.VerticalScrollBarVisibility = 'Auto'
$scroll.Margin = '24,0,24,20'
[void]$root.Children.Add($scroll)
$devicesPanel = [Windows.Controls.Primitives.UniformGrid]::new()
$devicesPanel.Columns = 2
$scroll.Content = $devicesPanel

if ($visibleDevices.Count -eq 0) {
    $emptyMessage = [Windows.Controls.TextBlock]::new()
    $emptyMessage.Text = 'Keine SSH-Aliase gefunden. Oeffne die SSH-Konfiguration, ergaenze deine Hosts und lade den Launcher neu.'
    $emptyMessage.Foreground = $script:MutedBrush
    $emptyMessage.Margin = '6,12,6,12'
    $emptyMessage.TextWrapping = 'Wrap'
    [void]$devicesPanel.Children.Add($emptyMessage)
}
foreach ($device in $visibleDevices) {
    $card = [Windows.Controls.Border]::new()
    $card.Background = $script:PanelBrush
    $card.CornerRadius = '15'
    $card.Padding = '18,12,18,8'
    $card.Margin = '6'
    $card.BorderBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#303941')
    $card.BorderThickness = '1'
    [void]$devicesPanel.Children.Add($card)
    $cardContent = [Windows.Controls.StackPanel]::new()
    $card.Child = $cardContent

    $identity = [Windows.Controls.DockPanel]::new()
    $identity.Margin = '0,0,0,9'
    [void]$cardContent.Children.Add($identity)
    $icon = [Windows.Controls.Border]::new()
    $icon.Width = 40
    $icon.Height = 40
    $icon.CornerRadius = '11'
    $icon.Background = [Windows.Media.BrushConverter]::new().ConvertFromString('#1D3348')
    $icon.BorderBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#304B66')
    $icon.BorderThickness = '1'
    $icon.Margin = '0,0,13,0'
    [Windows.Controls.DockPanel]::SetDock($icon, 'Left')
    [void]$identity.Children.Add($icon)
    $glyph = [Windows.Controls.TextBlock]::new()
    $glyph.Text = [char]0xE7F8
    $glyph.FontFamily = 'Segoe MDL2 Assets'
    $glyph.FontSize = 19
    $glyph.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#95C8FF')
    $glyph.HorizontalAlignment = 'Center'
    $glyph.VerticalAlignment = 'Center'
    $icon.Child = $glyph
    $identityText = [Windows.Controls.StackPanel]::new()
    $identityText.VerticalAlignment = 'Center'
    [void]$identity.Children.Add($identityText)

    $deviceName = [Windows.Controls.TextBlock]::new()
    $deviceName.Text = $device.name
    $deviceName.FontSize = 15
    $deviceName.FontWeight = 'SemiBold'
    [void]$identityText.Children.Add($deviceName)
    $aliasText = [Windows.Controls.TextBlock]::new()
    $aliasText.Text = "ssh  /  $($device.alias)"
    $aliasText.Foreground = $script:MutedBrush
    $aliasText.FontSize = 12
    $aliasText.Margin = '0,3,0,0'
    [void]$identityText.Children.Add($aliasText)

    $actions = [Windows.Controls.WrapPanel]::new()
    [void]$cardContent.Children.Add($actions)
    $currentDevice = $device
    $sshAction = { Start-TerminalTab -Device $currentDevice }.GetNewClosure()
    [void]$actions.Children.Add((New-ActionButton -Caption 'SSH verbinden' -AccentColor '#243A50' -Action $sshAction))
    if ($currentDevice.apt) {
        $aptAction = { Start-TerminalTab -Device $currentDevice -RemoteCommand 'sudo apt update && apt list --upgradable; exec "${SHELL:-/bin/sh}" -i' }.GetNewClosure()
        [void]$actions.Children.Add((New-ActionButton -Caption 'APT update' -AccentColor '#202A33' -Action $aptAction))
    }
    foreach ($customAction in @($currentDevice.actions)) {
        $actionCopy = $customAction
        $remoteAction = { Start-TerminalTab -Device $currentDevice -RemoteCommand $actionCopy.command }.GetNewClosure()
        [void]$actions.Children.Add((New-ActionButton -Caption $actionCopy.label -AccentColor '#202A33' -Action $remoteAction))
    }
}

[void]$window.ShowDialog()
 -or $device.alias.StartsWith('-')) {
            throw "Invalid SSH alias in devices.json: $($device.alias)"
        }
        if (-not $device.PSObject.Properties['color']) { $device | Add-Member -NotePropertyName color -NotePropertyValue '#65A8FF' }
        if (-not $device.color) { $device.color = '#65A8FF' }
        if ($device.color -and $device.color -notmatch '^#[0-9a-fA-F]{6}$') {
            throw "Invalid tab color for $($device.name). Use #RRGGBB."
        }
        foreach ($action in @($device.actions)) {
            if ([string]::IsNullOrWhiteSpace($action.label) -or [string]::IsNullOrWhiteSpace($action.command)) {
                throw "Every custom action for $($device.name) needs label and command."
            }
        }
    }
    return $config
}

function Get-SshAliases {
    param([Parameter(Mandatory)][string]$ConfigFile)
    if (-not (Test-Path -LiteralPath $ConfigFile -PathType Leaf)) {
        throw "SSH configuration not found: $ConfigFile"
    }
    $sshDir = Split-Path -Parent $ConfigFile
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $active = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $aliases = [Collections.Generic.List[string]]::new()
    function Read-SshFile([string]$Path, [int]$Depth) {
        if ($Depth -gt 16) { throw 'SSH Include nesting exceeds 16 levels.' }
        $fullPath = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).ProviderPath
        if (-not $active.Add($fullPath)) { throw "SSH Include cycle: $fullPath" }
        try {
            foreach ($line in [IO.File]::ReadLines($fullPath)) {
                $clean = $line.Trim()
                if (-not $clean -or $clean.StartsWith('#')) { continue }
                if ($clean -notmatch '^(?i)(Host|Include)\s*(?:=\s*|\s+)(.+)$') { continue }
                $kind = $Matches[1]
                $tokens = [regex]::Matches($Matches[2], '"[^"]*"|[^\s#]+|#.*$')
                foreach ($token in $tokens) {
                    $value = $token.Value
                    if ($value.StartsWith('#')) { break }
                    if ($value.StartsWith('"') -and $value.EndsWith('"')) { $value = $value.Substring(1, $value.Length - 2) }
                    if ($kind -ieq 'Host') {
                        if ($value -match '^[A-Za-z0-9._-]+$' -and -not $value.StartsWith('-') -and $seen.Add($value)) { $aliases.Add($value) }
                    } else {
                        if ($value.StartsWith('~/') -or $value.StartsWith('~\')) { $value = Join-Path $env:USERPROFILE $value.Substring(2) }
                        elseif (-not [IO.Path]::IsPathRooted($value)) { $value = Join-Path $sshDir $value }
                        try { $files = @(Get-ChildItem -Path $value -File -ErrorAction Stop | Sort-Object FullName) }
                        catch [System.Management.Automation.ItemNotFoundException] { $files = @() }
                        foreach ($file in $files) {
                            Read-SshFile $file.FullName ($Depth + 1)
                        }
                    }
                }
            }
        } finally { [void]$active.Remove($fullPath) }
    }
    Read-SshFile $ConfigFile 0
    return $aliases.ToArray()
}

function Get-VisibleDevices {
    param([Parameter(Mandatory)]$Config, [AllowEmptyCollection()][string[]]$Aliases)
    $configured = @{}
    foreach ($device in $Config.devices) { $configured[$device.alias] = $device }
    foreach ($alias in $Aliases) {
        if ($configured.ContainsKey($alias)) { $configured[$alias] }
        else { [pscustomobject]@{ name = $alias; alias = $alias; color = '#65A8FF'; apt = $false; actions = @() } }
    }
}

function Quote-Argument([string]$Value) {
    '"' + $Value.Replace('"', '\"') + '"'
}

function Start-TerminalTab {
    param(
        [Parameter(Mandatory)]$Device,
        [string]$RemoteCommand
    )

    $wt = Get-Command wt.exe -ErrorAction SilentlyContinue
    if (-not $wt) {
        [Windows.MessageBox]::Show('Windows Terminal (wt.exe) was not found. Install it and try again.', 'Homelab Launcher', 'OK', 'Error') | Out-Null
        return
    }

    # -t allocates a terminal for sudo prompts. -NoExit intentionally keeps the tab open.
    $sshCommand = if ([string]::IsNullOrWhiteSpace($RemoteCommand)) {
        "ssh '$($Device.alias)'"
    } else {
        $escapedCommand = $RemoteCommand.Replace("'", "''")
        "ssh -t '$($Device.alias)' '$escapedCommand'"
    }
    # Encode the PowerShell command so Windows Terminal and Windows PowerShell
    # do not reinterpret shell operators or quotes in the remote command.
    $encodedCommand = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($sshCommand))
    $arguments = @(
        '-w', '0', 'new-tab',
        '--title', (Quote-Argument $Device.name),
        '--tabColor', (Quote-Argument $Device.color),
        'powershell.exe', '-NoExit', '-NoLogo', '-EncodedCommand', $encodedCommand
    ) -join ' '

    Start-Process -FilePath $wt.Source -ArgumentList $arguments | Out-Null
}

function New-ActionButton {
    param([string]$Caption, [scriptblock]$Action, [string]$AccentColor)
    $button = [Windows.Controls.Button]::new()
    $button.Content = $Caption
    $button.Margin = '0,0,8,8'
    $button.Padding = '14,6,14,6'
    $button.Foreground = $script:TextBrush
    $button.Background = [Windows.Media.BrushConverter]::new().ConvertFromString($AccentColor)
    $button.BorderThickness = '0'
    $button.Cursor = [Windows.Input.Cursors]::Hand
    $button.FontSize = 13
    $button.FontWeight = 'SemiBold'
    $button.Template = [Windows.Markup.XamlReader]::Parse(@'
<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="Button">
  <Border x:Name="Surface" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Background="{TemplateBinding Background}" BorderBrush="#405363" BorderThickness="1" CornerRadius="8" Padding="{TemplateBinding Padding}">
    <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
  </Border>
  <ControlTemplate.Triggers>
    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Surface" Property="BorderBrush" Value="#65A8FF"/><Setter TargetName="Surface" Property="Background" Value="#293746"/></Trigger>
    <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Surface" Property="BorderBrush" Value="#65A8FF"/></Trigger>
    <Trigger Property="IsPressed" Value="True"><Setter TargetName="Surface" Property="Opacity" Value="0.65"/></Trigger>
  </ControlTemplate.Triggers>
</ControlTemplate>
'@)
    $button.Add_Click($Action)
    return $button
}


function Restart-Launcher {
    if ($env:HOMELAB_LAUNCHER_EXE) {
        Start-Process -FilePath $env:HOMELAB_LAUNCHER_EXE
    } else {
        Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList ('-NoProfile -File "' + $PSCommandPath + '"')
    }
    $window.Close()
}

function Edit-LauncherConfig {
    $dialog = [Windows.Window]::new()
    $dialog.Title = 'Launcher-Konfiguration'
    $dialog.Width = 800
    $dialog.Height = 650
    $dialog.Owner = $window
    $dialog.WindowStartupLocation = 'CenterOwner'
    $dialog.Background = $script:DarkBrush
    $dialog.Foreground = $script:TextBrush
    $panel = [Windows.Controls.DockPanel]::new()
    $panel.Margin = '16'
    $dialog.Content = $panel
    $buttons = [Windows.Controls.WrapPanel]::new()
    [Windows.Controls.DockPanel]::SetDock($buttons, 'Bottom')
    [void]$panel.Children.Add($buttons)
    $editor = [Windows.Controls.TextBox]::new()
    $editor.AcceptsReturn = $true
    $editor.AcceptsTab = $true
    $editor.FontFamily = 'Consolas'
    $editor.FontSize = 14
    $editor.Background = $script:PanelBrush
    $editor.Foreground = $script:TextBrush
    $editor.VerticalScrollBarVisibility = 'Auto'
    $editor.HorizontalScrollBarVisibility = 'Auto'
    $editor.Text = Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding UTF8
    $original = $editor.Text
    $configPath = $script:ConfigPath
    [void]$panel.Children.Add($editor)
    $save = {
        $temp = $null
        try {
            [void](Get-LauncherConfig -Json $editor.Text)
            if ((Get-Content -LiteralPath $configPath -Raw -Encoding UTF8) -cne $original) {
                throw 'Configuration changed outside the editor. Reopen it before saving.'
            }
            $temp = $configPath + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
            [IO.File]::WriteAllText($temp, $editor.Text, [Text.UTF8Encoding]::new($false))
            [IO.File]::Replace($temp, $configPath, ($configPath + '.bak'))
            $dialog.DialogResult = $true
        } catch {
            [void][Windows.MessageBox]::Show($dialog, $_.Exception.Message, 'Configuration', 'OK', 'Error')
        } finally {
            if ($temp -and (Test-Path -LiteralPath $temp)) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }
        }
    }.GetNewClosure()
    [void]$buttons.Children.Add((New-ActionButton -Caption 'Speichern & neu laden' -AccentColor '#243A50' -Action $save))
    [void]$buttons.Children.Add((New-ActionButton -Caption 'Abbrechen' -AccentColor '#202A33' -Action ({ $dialog.Close() }.GetNewClosure())))
    if ($dialog.ShowDialog() -eq $true) { Restart-Launcher }
}

function Start-LauncherUpdate {
    if (-not $env:HOMELAB_LAUNCHER_EXE) {
        [void][Windows.MessageBox]::Show('Updates require the built executable.', 'Homelab Launcher')
        return
    }
    $stage = $null
    try {
        $target = [IO.Path]::GetFullPath($env:HOMELAB_LAUNCHER_EXE)
        $stage = Join-Path ([IO.Path]::GetDirectoryName($target)) ('.update-' + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($stage)
        $resource = [Reflection.Assembly]::GetEntryAssembly().GetManifestResourceStream('Updater.ps1')
        if (-not $resource) { throw 'Updater resource not found.' }
        $reader = [IO.StreamReader]::new($resource)
        try { $source = $reader.ReadToEnd() } finally { $reader.Dispose() }
        $info = [Diagnostics.ProcessStartInfo]::new()
        $info.FileName = Join-Path $PSHOME 'powershell.exe'
        $info.Arguments = '-NoProfile -NonInteractive -STA -EncodedCommand ' + [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($source))
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.EnvironmentVariables['HOMELAB_UPDATE_TARGET'] = $target
        $info.EnvironmentVariables['HOMELAB_UPDATE_STAGE'] = $stage
        $info.EnvironmentVariables['HOMELAB_UPDATE_PID'] = [string]$PID
        $info.EnvironmentVariables['HOMELAB_UPDATE_START'] = [string]([Diagnostics.Process]::GetCurrentProcess().StartTime.ToUniversalTime().Ticks)
        $process = [Diagnostics.Process]::Start($info)
        $updateButton = $script:updateButton
        $window = $script:window
        $updateButton.IsEnabled = $false
        $timer = [Windows.Threading.DispatcherTimer]::new()
        $timer.Interval = [TimeSpan]::FromMilliseconds(300)
        $timer.Add_Tick({
            if (Test-Path -LiteralPath (Join-Path $stage 'ready')) {
                $timer.Stop()
                $process.Dispose()
                $window.Close()
            } elseif ($process.HasExited) {
                $timer.Stop()
                $process.Dispose()
                $updateButton.IsEnabled = $true
            }
        }.GetNewClosure())
        $timer.Start()
    } catch {
        if ($stage -and (Test-Path -LiteralPath $stage)) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
        [void][Windows.MessageBox]::Show($_.Exception.Message, 'Homelab Launcher', 'OK', 'Error')
    }
}

try {
    $config = Get-LauncherConfig
    $sshConfig = Join-Path $env:USERPROFILE '.ssh\config'
    $visibleDevices = @(Get-VisibleDevices -Config $config -Aliases @(Get-SshAliases -ConfigFile $sshConfig))
} catch {
    [Windows.MessageBox]::Show($_.Exception.Message, 'Homelab Launcher', 'OK', 'Error') | Out-Null
    exit 1
}

$window = [Windows.Window]::new()
if ($env:HOMELAB_LAUNCHER_EXE) {
    Add-Type -AssemblyName System.Drawing
    $appIcon = [Drawing.Icon]::ExtractAssociatedIcon($env:HOMELAB_LAUNCHER_EXE)
    $window.Icon = [Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($appIcon.Handle, [Windows.Int32Rect]::Empty, [Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
    $appIcon.Dispose()
}
$window.Title = $config.title
$window.Width = 940
$window.Height = [Math]::Min(820, [Windows.SystemParameters]::WorkArea.Height)
$window.MinWidth = 680
$window.MinHeight = 500
$window.WindowStartupLocation = 'CenterScreen'
$window.WindowStyle = 'None'
$window.ResizeMode = 'CanResize'
$chrome = [Windows.Shell.WindowChrome]::new()
$chrome.CaptionHeight = 0
$chrome.ResizeBorderThickness = '6'
$chrome.CornerRadius = '0'
$chrome.GlassFrameThickness = '0'
[Windows.Shell.WindowChrome]::SetWindowChrome($window, $chrome)
$window.Background = $script:DarkBrush
$window.Foreground = $script:TextBrush

$root = [Windows.Controls.DockPanel]::new()
$root.LastChildFill = $true
$window.Content = $root

$headerBorder = [Windows.Controls.Border]::new()
$headerBorder.Margin = '24,20,24,14'
$headerBorder.Padding = '24,16,24,16'
$headerBorder.CornerRadius = '18'
$headerBorder.BorderThickness = '1'
$headerBorder.BorderBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#34506A')
$headerBorder.Background = [Windows.Media.LinearGradientBrush]::new([Windows.Media.ColorConverter]::ConvertFromString('#1A2734'), [Windows.Media.ColorConverter]::ConvertFromString('#171D27'), 125)
[Windows.Controls.DockPanel]::SetDock($headerBorder, 'Top')
[void]$root.Children.Add($headerBorder)
$headerBorder.Add_MouseLeftButtonDown({ if ($_.LeftButton -eq 'Pressed') { $window.DragMove() } })
$headerLayout = [Windows.Controls.DockPanel]::new()
$headerBorder.Child = $headerLayout
$windowButtons = [Windows.Controls.StackPanel]::new()
$windowButtons.Orientation = 'Horizontal'
$windowButtons.VerticalAlignment = 'Top'
[Windows.Controls.DockPanel]::SetDock($windowButtons, 'Right')
[void]$headerLayout.Children.Add($windowButtons)
$minimizeButton = New-ActionButton -Caption ([string][char]0x2212) -AccentColor '#202A33' -Action { $window.WindowState = 'Minimized' }
$minimizeButton.Width = 36
$minimizeButton.Height = 32
$minimizeButton.Padding = '0'
$minimizeButton.ToolTip = 'Minimieren'
[Windows.Automation.AutomationProperties]::SetName($minimizeButton, 'Minimieren')
[void]$windowButtons.Children.Add($minimizeButton)
$closeButton = New-ActionButton -Caption ([string][char]0x00D7) -AccentColor '#202A33' -Action { $window.Close() }
$closeButton.Width = 36
$closeButton.Height = 32
$closeButton.Padding = '0'
$closeButton.Margin = '0,0,0,8'
$closeButton.ToolTip = 'Beenden'
[Windows.Automation.AutomationProperties]::SetName($closeButton, 'Beenden')
[void]$windowButtons.Children.Add($closeButton)
$header = [Windows.Controls.StackPanel]::new()
[void]$headerLayout.Children.Add($header)
$kicker = [Windows.Controls.TextBlock]::new()
$kicker.Text = 'HOMELAB  /  SERVICEPORTAL'
$kicker.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#95C8FF')
$kicker.FontSize = 12
$kicker.FontWeight = 'Bold'
$kicker.Margin = '0,0,0,6'
[void]$header.Children.Add($kicker)
$title = [Windows.Controls.TextBlock]::new()
$title.Text = $config.title
$title.FontSize = 26
$title.FontWeight = 'SemiBold'
[void]$header.Children.Add($title)
$subtitle = [Windows.Controls.TextBlock]::new()
$subtitle.Text = 'SSH-Zugriff und Wartung für deine Systeme'
$subtitle.Margin = '0,4,0,0'
$subtitle.Foreground = $script:MutedBrush
[void]$header.Children.Add($subtitle)


$toolbar = [Windows.Controls.WrapPanel]::new()
$toolbar.Margin = '30,0,24,8'
[Windows.Controls.DockPanel]::SetDock($toolbar, 'Top')
[void]$root.Children.Add($toolbar)
[void]$toolbar.Children.Add((New-ActionButton -Caption 'Konfiguration' -AccentColor '#202A33' -Action { Edit-LauncherConfig }))
[void]$toolbar.Children.Add((New-ActionButton -Caption 'SSH-Konfiguration' -AccentColor '#202A33' -Action {
    Start-Process -FilePath notepad.exe -ArgumentList (Quote-Argument $sshConfig)
}))
[void]$toolbar.Children.Add((New-ActionButton -Caption 'Neu laden' -AccentColor '#202A33' -Action { Restart-Launcher }))
$updateButton = New-ActionButton -Caption 'Auf Updates pruefen' -AccentColor '#243A50' -Action { Start-LauncherUpdate }
[void]$toolbar.Children.Add($updateButton)
if ($env:HOMELAB_LAUNCHER_EXE) {
    $versionText = [Windows.Controls.TextBlock]::new()
    $versionText.Text = 'v' + [Reflection.AssemblyName]::GetAssemblyName($env:HOMELAB_LAUNCHER_EXE).Version.ToString(3)
    $versionText.Foreground = $script:MutedBrush
    $versionText.Margin = '8,8,0,0'
    [void]$toolbar.Children.Add($versionText)
}

$sectionHeading = [Windows.Controls.TextBlock]::new()
$sectionHeading.Text = 'SYSTEME & ZUGRIFFE'
$sectionHeading.Margin = '30,0,30,8'
$sectionHeading.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#AFBDC9')
$sectionHeading.FontWeight = 'Bold'
$sectionHeading.FontSize = 12
[Windows.Controls.DockPanel]::SetDock($sectionHeading, 'Top')
[void]$root.Children.Add($sectionHeading)

$scroll = [Windows.Controls.ScrollViewer]::new()
$scroll.VerticalScrollBarVisibility = 'Auto'
$scroll.Margin = '24,0,24,20'
[void]$root.Children.Add($scroll)
$devicesPanel = [Windows.Controls.Primitives.UniformGrid]::new()
$devicesPanel.Columns = 2
$scroll.Content = $devicesPanel

if ($visibleDevices.Count -eq 0) {
    $emptyMessage = [Windows.Controls.TextBlock]::new()
    $emptyMessage.Text = 'Keine konkreten SSH-Aliase in der Konfiguration gefunden.'
    $emptyMessage.Foreground = $script:MutedBrush
    $emptyMessage.Margin = '6,12,6,12'
    $emptyMessage.TextWrapping = 'Wrap'
    [void]$devicesPanel.Children.Add($emptyMessage)
}
foreach ($device in $visibleDevices) {
    $card = [Windows.Controls.Border]::new()
    $card.Background = $script:PanelBrush
    $card.CornerRadius = '15'
    $card.Padding = '18,12,18,8'
    $card.Margin = '6'
    $card.BorderBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#303941')
    $card.BorderThickness = '1'
    [void]$devicesPanel.Children.Add($card)
    $cardContent = [Windows.Controls.StackPanel]::new()
    $card.Child = $cardContent

    $identity = [Windows.Controls.DockPanel]::new()
    $identity.Margin = '0,0,0,9'
    [void]$cardContent.Children.Add($identity)
    $icon = [Windows.Controls.Border]::new()
    $icon.Width = 40
    $icon.Height = 40
    $icon.CornerRadius = '11'
    $icon.Background = [Windows.Media.BrushConverter]::new().ConvertFromString('#1D3348')
    $icon.BorderBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#304B66')
    $icon.BorderThickness = '1'
    $icon.Margin = '0,0,13,0'
    [Windows.Controls.DockPanel]::SetDock($icon, 'Left')
    [void]$identity.Children.Add($icon)
    $glyph = [Windows.Controls.TextBlock]::new()
    $glyph.Text = [char]0xE7F8
    $glyph.FontFamily = 'Segoe MDL2 Assets'
    $glyph.FontSize = 19
    $glyph.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#95C8FF')
    $glyph.HorizontalAlignment = 'Center'
    $glyph.VerticalAlignment = 'Center'
    $icon.Child = $glyph
    $identityText = [Windows.Controls.StackPanel]::new()
    $identityText.VerticalAlignment = 'Center'
    [void]$identity.Children.Add($identityText)

    $deviceName = [Windows.Controls.TextBlock]::new()
    $deviceName.Text = $device.name
    $deviceName.FontSize = 15
    $deviceName.FontWeight = 'SemiBold'
    [void]$identityText.Children.Add($deviceName)
    $aliasText = [Windows.Controls.TextBlock]::new()
    $aliasText.Text = "ssh  /  $($device.alias)"
    $aliasText.Foreground = $script:MutedBrush
    $aliasText.FontSize = 12
    $aliasText.Margin = '0,3,0,0'
    [void]$identityText.Children.Add($aliasText)

    $actions = [Windows.Controls.WrapPanel]::new()
    [void]$cardContent.Children.Add($actions)
    $currentDevice = $device
    $sshAction = { Start-TerminalTab -Device $currentDevice }.GetNewClosure()
    [void]$actions.Children.Add((New-ActionButton -Caption 'SSH verbinden' -AccentColor '#243A50' -Action $sshAction))
    if ($currentDevice.apt) {
        $aptAction = { Start-TerminalTab -Device $currentDevice -RemoteCommand 'sudo apt update && apt list --upgradable; exec "${SHELL:-/bin/sh}" -i' }.GetNewClosure()
        [void]$actions.Children.Add((New-ActionButton -Caption 'APT update' -AccentColor '#202A33' -Action $aptAction))
    }
    foreach ($customAction in @($currentDevice.actions)) {
        $actionCopy = $customAction
        $remoteAction = { Start-TerminalTab -Device $currentDevice -RemoteCommand $actionCopy.command }.GetNewClosure()
        [void]$actions.Children.Add((New-ActionButton -Caption $actionCopy.label -AccentColor '#202A33' -Action $remoteAction))
    }
}

[void]$window.ShowDialog()
