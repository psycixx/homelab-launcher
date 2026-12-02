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
$script:DarkBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#0B1220')
$script:PanelBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#172437')
$script:TextBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#F9FAFB')
$script:MutedBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#9CA3AF')

function Get-LauncherConfig {
    if (-not (Test-Path -LiteralPath $script:ConfigPath -PathType Leaf)) {
        throw "Configuration file not found: $script:ConfigPath"
    }

    $config = Get-Content -LiteralPath $script:ConfigPath -Raw | ConvertFrom-Json
    if (-not $config.devices -or @($config.devices).Count -eq 0) {
        throw 'devices.json must define at least one device.'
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
        if ($device.alias -notmatch '^[a-zA-Z0-9._-]+$') {
            throw "Invalid SSH alias in devices.json: $($device.alias)"
        }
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
    $button.Padding = '12,7,12,7'
    $button.Foreground = $script:TextBrush
    $button.Background = [Windows.Media.BrushConverter]::new().ConvertFromString($AccentColor)
    $button.BorderThickness = '0'
    $button.Cursor = [Windows.Input.Cursors]::Hand
    $button.FontSize = 13
    $button.FontWeight = 'SemiBold'
    $button.Template = [Windows.Markup.XamlReader]::Parse(@'
<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="Button">
  <Border x:Name="Surface" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
    <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
  </Border>
  <ControlTemplate.Triggers>
    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Surface" Property="Opacity" Value="0.8"/></Trigger>
    <Trigger Property="IsPressed" Value="True"><Setter TargetName="Surface" Property="Opacity" Value="0.65"/></Trigger>
  </ControlTemplate.Triggers>
</ControlTemplate>
'@)
    $button.Add_Click($Action)
    return $button
}

try {
    $config = Get-LauncherConfig
} catch {
    [Windows.MessageBox]::Show($_.Exception.Message, 'Homelab Launcher', 'OK', 'Error') | Out-Null
    exit 1
}

$window = [Windows.Window]::new()
$window.Title = $config.title
$window.Width = 1020
$window.Height = 780
$window.MinWidth = 720
$window.MinHeight = 500
$window.WindowStartupLocation = 'CenterScreen'
$window.Background = $script:DarkBrush
$window.Foreground = $script:TextBrush

$root = [Windows.Controls.DockPanel]::new()
$root.LastChildFill = $true
$window.Content = $root

$header = [Windows.Controls.StackPanel]::new()
$header.Margin = '32,28,32,14'
[Windows.Controls.DockPanel]::SetDock($header, 'Top')
[void]$root.Children.Add($header)
$title = [Windows.Controls.TextBlock]::new()
$title.Text = $config.title
$title.FontSize = 28
$title.FontWeight = 'SemiBold'
[void]$header.Children.Add($title)
$subtitle = [Windows.Controls.TextBlock]::new()
$subtitle.Text = 'Deine Systeme. Ein direkter Zugang.'
$subtitle.Margin = '0,4,0,0'
$subtitle.Foreground = $script:MutedBrush
[void]$header.Children.Add($subtitle)

$allApt = @($config.devices | Where-Object { $_.apt })
if ($allApt.Count -gt 0) {
    $bulkPanel = [Windows.Controls.StackPanel]::new()
    $bulkPanel.Orientation = 'Horizontal'
    $bulkPanel.Margin = '32,6,32,14'
    [Windows.Controls.DockPanel]::SetDock($bulkPanel, 'Top')
    [void]$root.Children.Add($bulkPanel)
    $bulkButton = New-ActionButton -Caption "APT auf allen ($($allApt.Count))" -AccentColor '#2563EB' -Action {
        foreach ($device in $allApt) {
            Start-TerminalTab -Device $device -RemoteCommand 'sudo apt update && apt list --upgradable'
        }
    }
    [void]$bulkPanel.Children.Add($bulkButton)
    $bulkHint = [Windows.Controls.TextBlock]::new()
    $bulkHint.Text = 'Paketlisten parallel aktualisieren und Updates anzeigen'
    $bulkHint.VerticalAlignment = 'Center'
    $bulkHint.Foreground = $script:MutedBrush
    [void]$bulkPanel.Children.Add($bulkHint)
}

$scroll = [Windows.Controls.ScrollViewer]::new()
$scroll.VerticalScrollBarVisibility = 'Auto'
$scroll.Margin = '26,0,26,20'
[void]$root.Children.Add($scroll)
$devicesPanel = [Windows.Controls.Primitives.UniformGrid]::new()
$devicesPanel.Columns = 2
$scroll.Content = $devicesPanel

foreach ($device in $config.devices) {
    $card = [Windows.Controls.Border]::new()
    $card.Background = $script:PanelBrush
    $card.CornerRadius = '10'
    $card.Padding = '20,16,20,12'
    $card.Margin = '6'
    $card.BorderBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#293A52')
    $card.BorderThickness = '1'
    [void]$devicesPanel.Children.Add($card)
    $cardContent = [Windows.Controls.StackPanel]::new()
    $card.Child = $cardContent

    $stripe = [Windows.Controls.Border]::new()
    $stripe.Background = [Windows.Media.BrushConverter]::new().ConvertFromString($device.color)
    $stripe.Height = 3
    $stripe.Width = 35
    $stripe.HorizontalAlignment = 'Left'
    $stripe.CornerRadius = '2'
    $stripe.Margin = '0,0,0,10'
    [void]$cardContent.Children.Add($stripe)

    $deviceName = [Windows.Controls.TextBlock]::new()
    $deviceName.Text = $device.name
    $deviceName.FontSize = 18
    $deviceName.FontWeight = 'SemiBold'
    [void]$cardContent.Children.Add($deviceName)
    $aliasText = [Windows.Controls.TextBlock]::new()
    $aliasText.Text = "ssh  /  $($device.alias)"
    $aliasText.Foreground = $script:MutedBrush
    $aliasText.Margin = '0,2,0,10'
    [void]$cardContent.Children.Add($aliasText)

    $actions = [Windows.Controls.WrapPanel]::new()
    [void]$cardContent.Children.Add($actions)
    $currentDevice = $device
    $sshAction = { Start-TerminalTab -Device $currentDevice }.GetNewClosure()
    [void]$actions.Children.Add((New-ActionButton -Caption 'SSH' -AccentColor $currentDevice.color -Action $sshAction))
    if ($currentDevice.apt) {
        $aptAction = { Start-TerminalTab -Device $currentDevice -RemoteCommand 'sudo apt update && apt list --upgradable' }.GetNewClosure()
        [void]$actions.Children.Add((New-ActionButton -Caption 'APT update' -AccentColor '#374151' -Action $aptAction))
    }
    foreach ($customAction in @($currentDevice.actions)) {
        $actionCopy = $customAction
        $remoteAction = { Start-TerminalTab -Device $currentDevice -RemoteCommand $actionCopy.command }.GetNewClosure()
        [void]$actions.Children.Add((New-ActionButton -Caption $actionCopy.label -AccentColor '#374151' -Action $remoteAction))
    }
}

[void]$window.ShowDialog()
