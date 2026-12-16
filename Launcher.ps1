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

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Data

$script:ConfigPath = if ($env:HOMELAB_LAUNCHER_CONFIG) {
    $env:HOMELAB_LAUNCHER_CONFIG
} else {
    $dataDir = if ($env:HOMELAB_LAUNCHER_DATA_DIR) { $env:HOMELAB_LAUNCHER_DATA_DIR } else { Join-Path $env:LOCALAPPDATA 'HomelabLauncher' }
    [void][IO.Directory]::CreateDirectory($dataDir)
    $localConfig = Join-Path $dataDir 'devices.json'
    if (-not (Test-Path -LiteralPath $localConfig -PathType Leaf)) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'devices.json') -Destination $localConfig
    }
    $localConfig
}
# Keep UI preferences separate from the editable device configuration.
$script:WindowStatePath = [IO.Path]::ChangeExtension([IO.Path]::GetFullPath($script:ConfigPath), '.window-state.json')
$script:DarkBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#101214')
$script:PanelBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#1C2229')
$script:TextBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#EDF1F4')
$script:MutedBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#9BA6AF')

function Test-WindowDimension {
    param($Value)
    if ($Value -isnot [int] -and $Value -isnot [long] -and
        $Value -isnot [double] -and $Value -isnot [decimal]) { return $false }
    return ($Value -gt 0 -and -not [double]::IsInfinity($Value) -and -not [double]::IsNaN($Value))
}

function Get-LauncherWindowSize {
    param([string]$Path, [double]$WorkAreaWidth, [double]$WorkAreaHeight)
    $width = 820
    $height = 620
    try {
        if (Test-Path -LiteralPath $Path -PathType Leaf) {
            $state = ConvertFrom-Json -InputObject (Get-Content -LiteralPath $Path -Raw -Encoding UTF8)
            if ($null -ne $state -and $state.PSObject.Properties['width'] -and $state.PSObject.Properties['height'] -and
                (Test-WindowDimension $state.width) -and (Test-WindowDimension $state.height)) {
                $width = $state.width
                $height = $state.height
            }
        }
    } catch { Write-Verbose "Could not read window size: $($_.Exception.Message)" }
    $minWidth = [Math]::Min(540.0, $WorkAreaWidth)
    $minHeight = [Math]::Min(360.0, $WorkAreaHeight)
    return [pscustomobject]@{
        Width = [Math]::Max($minWidth, [Math]::Min([double]$width, $WorkAreaWidth))
        Height = [Math]::Max($minHeight, [Math]::Min([double]$height, $WorkAreaHeight))
        MinWidth = $minWidth
        MinHeight = $minHeight
    }
}

function Save-LauncherWindowSize {
    param([string]$Path, [double]$Width, [double]$Height)
    if (-not (Test-WindowDimension $Width) -or -not (Test-WindowDimension $Height)) { return }
    $temp = $null
    try {
        $temp = $Path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
        $json = ConvertTo-Json -InputObject @{ width = $Width; height = $Height } -Compress
        [IO.File]::WriteAllText($temp, $json, [Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($Path)) {
            [IO.File]::Replace($temp, $Path, [NullString]::Value)
        } else {
            [IO.File]::Move($temp, $Path)
        }
    } catch {
        # A read-only or inaccessible preference file must not block closing.
        Write-Verbose "Could not save window size: $($_.Exception.Message)"
    } finally {
        if ($temp -and [IO.File]::Exists($temp)) {
            Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
        }
    }
}

function Save-MainWindowSize {
    param($Window, [string]$Path)
    if ($Window.WindowState -eq 'Normal') {
        Save-LauncherWindowSize -Path $Path -Width $Window.ActualWidth -Height $Window.ActualHeight
    } else {
        # Do not persist the minimized or maximized dimensions.
        Save-LauncherWindowSize -Path $Path -Width $Window.RestoreBounds.Width -Height $Window.RestoreBounds.Height
    }
}

function Get-DeviceTileWidth {
    param([double]$ViewportWidth)
    if ($ViewportWidth -le 1 -or [double]::IsInfinity($ViewportWidth) -or [double]::IsNaN($ViewportWidth)) { return 300 }
    $columns = [Math]::Max(1, [Math]::Min(4, [Math]::Floor($ViewportWidth / 300)))
    # Leave a DIP for rounding and scrollbar layout changes.
    return [Math]::Floor(($ViewportWidth - 1) / $columns)
}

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

    $seen = @{}
    foreach ($device in $config.devices) {
        # Optional JSON fields must exist before access under StrictMode.
        if (-not $device.PSObject.Properties['actions']) {
            $device | Add-Member -NotePropertyName actions -NotePropertyValue @()
        }
        if (-not $device.PSObject.Properties['apt']) {
            $device | Add-Member -NotePropertyName apt -NotePropertyValue $false
        }
        if (-not $device.PSObject.Properties['hidden']) {
            $device | Add-Member -NotePropertyName hidden -NotePropertyValue $false
        }
        if ($null -eq $device.actions) { $device.actions = @() }
        if ($device.actions -isnot [array] -or $device.apt -isnot [bool] -or $device.hidden -isnot [bool]) {
            throw 'Actions must be an array; apt and hidden must be boolean.'
        }
        if (-not $device.PSObject.Properties['name'] -or -not $device.PSObject.Properties['alias'] -or
            $device.name -isnot [string] -or $device.alias -isnot [string] -or
            [string]::IsNullOrWhiteSpace($device.name) -or [string]::IsNullOrWhiteSpace($device.alias)) {
            throw 'Each device needs a name and SSH alias.'
        }
        if ($device.alias -notmatch '^[a-zA-Z0-9._-]+$' -or $device.alias.StartsWith('-')) {
            throw "Invalid SSH alias in devices.json: $($device.alias)"
        }
        if ($seen.ContainsKey($device.alias)) { throw "Duplicate SSH alias: $($device.alias)" }
        $seen[$device.alias] = $true
        if ($device.PSObject.Properties['connection'] -and $null -ne $device.connection) {
            $connection = $device.connection
            if (-not $connection.PSObject.Properties['host'] -or $connection.host -isnot [string] -or
                $connection.host -notmatch '^[A-Za-z0-9._:%-]+$' -or $connection.host.StartsWith('-')) {
                throw 'Enter a valid hostname or IP address without whitespace.'
            }
            if (-not $connection.PSObject.Properties['user']) { $connection | Add-Member -NotePropertyName user -NotePropertyValue '' }
            if (-not $connection.PSObject.Properties['port']) { $connection | Add-Member -NotePropertyName port -NotePropertyValue 22 }
            if (-not $connection.PSObject.Properties['identityFile']) { $connection | Add-Member -NotePropertyName identityFile -NotePropertyValue '' }
            if ($connection.user -isnot [string] -or ($connection.user -and
                ($connection.user -notmatch '^[A-Za-z0-9_.@\\-]+$' -or $connection.user.StartsWith('-')))) {
                throw 'Invalid SSH username.'
            }
            $port = 0
            if (-not [int]::TryParse([string]$connection.port, [ref]$port) -or $port -lt 1 -or $port -gt 65535) {
                throw 'SSH port must be between 1 and 65535.'
            }
            $connection.port = $port
            if ($connection.identityFile -isnot [string] -or $connection.identityFile -match '[\x00-\x1f"]') {
                throw 'Invalid identity file path.'
            }
            if ($connection.identityFile.StartsWith('-')) { throw 'Identity file path must not begin with a dash.' }
        }
        if (-not $device.PSObject.Properties['color']) { $device | Add-Member -NotePropertyName color -NotePropertyValue '#65A8FF' }
        if (-not $device.color) { $device.color = '#65A8FF' }
        if ($device.color -and $device.color -notmatch '^#[0-9a-fA-F]{6}$') {
            throw "Invalid tab color for $($device.name). Use #RRGGBB."
        }
        foreach ($action in @($device.actions)) {
            if ($null -eq $action -or -not $action.PSObject.Properties['label'] -or -not $action.PSObject.Properties['command'] -or
                $action.label -isnot [string] -or $action.command -isnot [string] -or
                [string]::IsNullOrWhiteSpace($action.label) -or [string]::IsNullOrWhiteSpace($action.command)) {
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
    param([Parameter(Mandatory)]$Config, [AllowEmptyCollection()][string[]]$Aliases,
          [switch]$IncludeHidden, [switch]$IncludeDormant)
    $configured = @{}
    foreach ($device in $Config.devices) { $configured[$device.alias] = $device }
    foreach ($alias in $Aliases) {
        if ($configured.ContainsKey($alias)) {
            $device = $configured[$alias]
            if ($IncludeHidden -or -not $device.PSObject.Properties['hidden'] -or -not $device.hidden) { $device }
            $configured.Remove($alias)
        } else {
            [pscustomobject]@{ name = $alias; alias = $alias; color = '#65A8FF'; apt = $false; hidden = $false; actions = @() }
        }
    }
    # Keep local, launcher-managed hosts visible even without a matching SSH config alias.
    foreach ($device in $Config.devices) {
        if (-not $configured.ContainsKey($device.alias)) { continue }
        if (-not $IncludeDormant -and (-not $device.PSObject.Properties['connection'] -or $null -eq $device.connection)) { continue }
        if ($IncludeHidden -or -not $device.PSObject.Properties['hidden'] -or -not $device.hidden) { $device }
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
        [Windows.MessageBox]::Show('Windows Terminal (wt.exe) was not found. Install Windows Terminal from the Microsoft Store and restart the launcher.', 'Homelab Launcher', 'OK', 'Error') | Out-Null
        return
    }

    if (-not (Get-Command ssh.exe -CommandType Application -ErrorAction SilentlyContinue)) {
        [void][Windows.MessageBox]::Show('OpenSSH Client (ssh.exe) was not found. Open Windows Settings > Optional features and install OpenSSH Client (not Server). Then restart the launcher.', 'Homelab Launcher', 'OK', 'Error')
        return
    }

    # Explicit connection options apply only to launcher-managed hosts.
    # Encode a PowerShell command built from individually quoted literal arguments.
    $sshArguments = @()
    if (-not [string]::IsNullOrWhiteSpace($RemoteCommand)) { $sshArguments += '-t' }
    if ($Device.PSObject.Properties['connection'] -and $null -ne $Device.connection) {
        $connection = $Device.connection
        $sshArguments += @('-o', ('HostName=' + $connection.host), '-p', [string]$connection.port)
        if ($connection.user) { $sshArguments += @('-l', $connection.user) }
        if ($connection.identityFile) { $sshArguments += @('-i', $connection.identityFile) }
    }
    $sshArguments += $Device.alias
    if (-not [string]::IsNullOrWhiteSpace($RemoteCommand)) { $sshArguments += $RemoteCommand }
    # Quote all arguments as literal PowerShell strings.
    $sshCommand = 'ssh ' + (($sshArguments | ForEach-Object {
        "'" + ([string]$_).Replace("'", "''") + "'"
    }) -join ' ')
    # Encode the PowerShell command so Windows Terminal and Windows PowerShell
    # do not reinterpret shell operators or quotes in the remote command.
    $encodedCommand = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($sshCommand))
    $arguments = @(
        '-w', '0', 'new-tab',
        '--title', (Quote-Argument ($Device.name -replace '[\x00-\x1f";\\]', '_')),
        '--tabColor', (Quote-Argument $Device.color),
        'powershell.exe', '-NoExit', '-NoLogo', '-EncodedCommand', $encodedCommand
    ) -join ' '

    Start-Process -FilePath $wt.Source -ArgumentList $arguments | Out-Null
}

function New-ActionButton {
    param([string]$Caption, [scriptblock]$Action, [string]$AccentColor)
    $button = [Windows.Controls.Button]::new()
    $button.Content = $Caption
    $button.Margin = '0,0,5,5'
    $button.Padding = '9,4,9,4'
    $button.Foreground = $script:TextBrush
    $button.Background = [Windows.Media.BrushConverter]::new().ConvertFromString($AccentColor)
    $button.BorderThickness = '0'
    $button.Cursor = [Windows.Input.Cursors]::Hand
    $button.FontSize = 12
    $button.FontWeight = 'SemiBold'
    $button.MinHeight = 26
    $button.MaxWidth = 240
    $button.ContentTemplate = [Windows.Markup.XamlReader]::Parse(@'
<DataTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation">
  <TextBlock Text="{Binding}" TextAlignment="Center" TextWrapping="Wrap"/>
</DataTemplate>
'@)
    $button.Template = [Windows.Markup.XamlReader]::Parse(@'
<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="Button">
  <Border x:Name="Surface" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Background="{TemplateBinding Background}" BorderBrush="#405363" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}">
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
    # The next instance may read its preferences before this window has closed.
    Save-MainWindowSize -Window $window -Path $script:WindowStatePath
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


function Save-ManagerConfig {
    param([string]$Path, [string]$Original, $Config)
    $json = ConvertTo-Json -InputObject $Config -Depth 30
    [void](Get-LauncherConfig -Json $json)
    if ((Get-Content -LiteralPath $Path -Raw -Encoding UTF8) -cne $Original) {
        throw 'Configuration changed outside the editor. Reopen it before saving.'
    }
    $temp = $Path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [IO.File]::WriteAllText($temp, $json + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
        [IO.File]::Replace($temp, $Path, ($Path + '.bak'))
    } finally {
        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }
    }
}

function Show-DeviceEditor {
    param($Owner, $Device, [string[]]$ReservedAliases)
    $isNew = $null -eq $Device
    $draft = if ($isNew) {
        [pscustomobject]@{ name = ''; alias = ''; color = '#65A8FF'; apt = $false; hidden = $false; actions = @();
            connection = [pscustomobject]@{ host = ''; user = ''; port = 22; identityFile = '' } }
    } else {
        ConvertFrom-Json -InputObject (ConvertTo-Json -InputObject $Device -Depth 30)
    }
    $managed = $draft.PSObject.Properties['connection'] -and $null -ne $draft.connection
    $dialog = [Windows.Markup.XamlReader]::Parse(@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="System bearbeiten" Width="760" Height="720" MinWidth="580" MinHeight="460"
        WindowStartupLocation="CenterOwner" ShowInTaskbar="False" FontFamily="Segoe UI" FontSize="13">
  <DockPanel Margin="18">
    <StackPanel DockPanel.Dock="Bottom" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,14,0,0">
      <Button x:Name="save" Content="&#220;bernehmen" Width="126" Padding="8,6" Margin="0,0,8,0" IsDefault="True"/>
      <Button Content="Abbrechen" Width="110" Padding="8,6" IsCancel="True"/>
    </StackPanel>
    <ScrollViewer VerticalScrollBarVisibility="Auto">
      <StackPanel>
        <TextBlock Text="System und Darstellung" FontSize="19" FontWeight="SemiBold" Margin="0,0,0,12"/>
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition Width="145"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <Label Content="SSH-Alias" Target="{Binding ElementName=alias}" VerticalAlignment="Center"/>
          <TextBox x:Name="alias" Grid.Column="1" Margin="0,3" Padding="6"/>
          <Label Grid.Row="1" Content="Anzeigename" Target="{Binding ElementName=deviceName}" VerticalAlignment="Center"/>
          <TextBox x:Name="deviceName" Grid.Row="1" Grid.Column="1" Margin="0,3" Padding="6"/>
          <Label Grid.Row="2" Content="Tab-Farbe" Target="{Binding ElementName=color}" VerticalAlignment="Center"/>
          <DockPanel Grid.Row="2" Grid.Column="1" Margin="0,3">
            <Button x:Name="chooseColor" DockPanel.Dock="Right" Content="Farbe w&#228;hlen..." Margin="8,0,0,0" Padding="8,4"/>
            <TextBox x:Name="color" Padding="6"/>
          </DockPanel>
          <WrapPanel Grid.Row="3" Grid.Column="1" Margin="0,8,0,4">
            <CheckBox x:Name="apt" Content="APT-Update anzeigen" Margin="0,0,20,0"/>
            <CheckBox x:Name="visible" Content="Im Launcher anzeigen"/>
          </WrapPanel>
        </Grid>
        <GroupBox Header="SSH-Verbindung" Margin="0,16,0,0" Padding="8">
          <StackPanel>
            <TextBlock x:Name="connectionNote" TextWrapping="Wrap" Foreground="#475569" Margin="0,0,0,8"/>
            <Grid x:Name="connectionFields">
              <Grid.ColumnDefinitions><ColumnDefinition Width="132"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
              <Label Content="Host / IP-Adresse" Target="{Binding ElementName=hostName}" VerticalAlignment="Center"/>
              <TextBox x:Name="hostName" Grid.Column="1" Margin="0,3" Padding="6"/>
              <Label Grid.Row="1" Content="Benutzer (optional)" Target="{Binding ElementName=userName}" VerticalAlignment="Center"/>
              <TextBox x:Name="userName" Grid.Row="1" Grid.Column="1" Margin="0,3" Padding="6"/>
              <Label Grid.Row="2" Content="Port" Target="{Binding ElementName=port}" VerticalAlignment="Center"/>
              <TextBox x:Name="port" Grid.Row="2" Grid.Column="1" Width="110" HorizontalAlignment="Left" Margin="0,3" Padding="6"/>
              <Label Grid.Row="3" Content="Schl&#252;sseldatei (opt.)" Target="{Binding ElementName=identityFile}" VerticalAlignment="Center"/>
              <DockPanel Grid.Row="3" Grid.Column="1" Margin="0,3">
                <Button x:Name="browseKey" DockPanel.Dock="Right" Content="Ausw&#228;hlen..." Padding="8,4" Margin="8,0,0,0"/>
                <TextBox x:Name="identityFile" Padding="6"/>
              </DockPanel>
            </Grid>
          </StackPanel>
        </GroupBox>
        <TextBlock Text="Eigene Aktionen" FontSize="16" FontWeight="SemiBold" Margin="0,18,0,5"/>
        <TextBlock Text="Beschriftung und SSH-Befehl direkt in der Tabelle bearbeiten." TextWrapping="Wrap" Foreground="#475569" Margin="0,0,0,8"/>
        <DataGrid x:Name="actions" Height="145" AutoGenerateColumns="False" CanUserAddRows="False" CanUserDeleteRows="False" CanUserSortColumns="False" SelectionMode="Single" SelectionUnit="FullRow" HeadersVisibility="Column">
          <DataGrid.Columns>
            <DataGridTextColumn Header="Beschriftung" Binding="{Binding label, UpdateSourceTrigger=PropertyChanged}" Width="2*"/>
            <DataGridTextColumn Header="Remote-Befehl" Binding="{Binding command, UpdateSourceTrigger=PropertyChanged}" Width="3*"/>
          </DataGrid.Columns>
        </DataGrid>
        <WrapPanel Margin="0,8,0,4">
          <Button x:Name="addAction" Content="+ Aktion" Padding="10,5" Margin="0,0,8,0"/>
          <Button x:Name="removeAction" Content="Aktion entfernen" Padding="10,5"/>
        </WrapPanel>
      </StackPanel>
    </ScrollViewer>
  </DockPanel>
</Window>
'@)
    $dialog.Owner = $Owner
    $dialog.MaxHeight = [Windows.SystemParameters]::WorkArea.Height - 30
    $ui = @{}
    foreach ($id in @('alias','deviceName','color','chooseColor','apt','visible','connectionNote','connectionFields',
                      'hostName','userName','port','identityFile','browseKey','actions','addAction','removeAction','save')) {
        $ui[$id] = $dialog.FindName($id)
    }
    if ($isNew) { $dialog.Title = 'System hinzuf' + [char]0x00FC + 'gen' }
    $ui.alias.Text = $draft.alias
    $ui.alias.IsReadOnly = -not $isNew
    $ui.deviceName.Text = $draft.name
    $ui.color.Text = $draft.color
    $ui.apt.IsChecked = [bool]$draft.apt
    $ui.visible.IsChecked = -not ($draft.PSObject.Properties['hidden'] -and $draft.hidden)
    if ($managed) {
        $ui.connectionNote.Text = 'Diese Verbindung wird nur im Launcher gespeichert. Keine Passwoerter oder privaten Schluessel eingeben; optional nur den Dateipfad.'
        $ui.hostName.Text = $draft.connection.host
        $ui.userName.Text = $draft.connection.user
        $ui.port.Text = [string]$draft.connection.port
        $ui.identityFile.Text = $draft.connection.identityFile
    } else {
        $ui.connectionNote.Text = 'Dieser Alias wird aus deiner bestehenden SSH-Konfiguration gelesen. Verbindungsdaten bleiben dort unveraendert.'
        $ui.connectionFields.Visibility = 'Collapsed'
    }
    # DataTable gives WPF real, writable property descriptors for the grid columns.
    $rows = [Data.DataTable]::new()
    [void]$rows.Columns.Add('label', [string])
    [void]$rows.Columns.Add('command', [string])
    [void]$rows.Columns.Add('original', [int])
    for ($i = 0; $i -lt $draft.actions.Count; $i++) {
        $action = $draft.actions[$i]
        [void]$rows.Rows.Add(@([string]$action.label, [string]$action.command, $i))
    }
    $ui.actions.ItemsSource = $rows.DefaultView
    $ui.addAction.Add_Click({
        [void]$ui.actions.CommitEdit()
        [void]$rows.Rows.Add(@('', '', -1))
        $item = $rows.DefaultView[$rows.DefaultView.Count - 1]
        $ui.actions.SelectedItem = $item
        $ui.actions.ScrollIntoView($item)
    }.GetNewClosure())
    $ui.removeAction.Add_Click({
        [void]$ui.actions.CancelEdit()
        if ($null -ne $ui.actions.SelectedItem) { $rows.Rows.Remove($ui.actions.SelectedItem.Row) }
    }.GetNewClosure())
    $ui.browseKey.Add_Click({
        $picker = [Microsoft.Win32.OpenFileDialog]::new()
        $picker.Title = 'SSH-Schluesseldatei auswaehlen'
        $picker.CheckFileExists = $true
        if ($picker.ShowDialog($dialog)) { $ui.identityFile.Text = $picker.FileName }
    }.GetNewClosure())
    $ui.chooseColor.Add_Click({
        try {
            Add-Type -AssemblyName System.Windows.Forms, System.Drawing
            $picker = [Windows.Forms.ColorDialog]::new()
            try {
                $picker.FullOpen = $true
                if ($ui.color.Text -match '^#[a-fA-F0-9]{6}$') {
                    $picker.Color = [Drawing.ColorTranslator]::FromHtml($ui.color.Text)
                }
                if ($picker.ShowDialog() -eq 'OK') {
                    $ui.color.Text = '#{0:X2}{1:X2}{2:X2}' -f $picker.Color.R, $picker.Color.G, $picker.Color.B
                }
            } finally { $picker.Dispose() }
        } catch { [void][Windows.MessageBox]::Show($dialog, $_.Exception.Message, 'Farbe', 'OK', 'Error') }
    }.GetNewClosure())
    $validate = ${function:Get-LauncherConfig}
    $result = @{ value = $null }
    $ui.save.Add_Click({
        try {
            if (-not $ui.actions.CommitEdit([Windows.Controls.DataGridEditingUnit]::Cell, $true) -or
                -not $ui.actions.CommitEdit([Windows.Controls.DataGridEditingUnit]::Row, $true)) {
                throw 'Please finish editing the action.'
            }
            $draft.alias = $ui.alias.Text.Trim()
            if ($isNew -and $ReservedAliases -contains $draft.alias) { throw 'Dieser Alias ist bereits vorhanden.' }
            $draft.name = $ui.deviceName.Text.Trim()
            if (-not $draft.name) { $draft.name = $draft.alias }
            $draft.color = $ui.color.Text.Trim()
            $draft.apt = [bool]$ui.apt.IsChecked
            $draft | Add-Member -NotePropertyName hidden -NotePropertyValue (-not [bool]$ui.visible.IsChecked) -Force
            $draft.actions = @(
                foreach ($row in $rows.Rows) {
                    $action = if ([int]$row['original'] -lt 0) { [pscustomobject]@{ label = ''; command = '' } } else { $draft.actions[[int]$row['original']] }
                    $action.label = [string]$row['label']
                    $action.command = [string]$row['command']
                    $action
                }
            )
            if ($managed) {
                $draft.connection.host = $ui.hostName.Text.Trim()
                $draft.connection.user = $ui.userName.Text.Trim()
                $draft.connection.port = $ui.port.Text.Trim()
                $draft.connection.identityFile = $ui.identityFile.Text.Trim()
            }
            $test = [pscustomobject]@{ title = 'Validation'; devices = @($draft) }
            $validated = & $validate -Json (ConvertTo-Json -InputObject $test -Depth 30)
            $result.value = $validated.devices[0]
            $dialog.DialogResult = $true
        } catch { [void][Windows.MessageBox]::Show($dialog, $_.Exception.Message, 'System', 'OK', 'Error') }
    }.GetNewClosure())
    if ($dialog.ShowDialog() -eq $true) { return $result.value }
}

function Show-SystemManager {
    $original = Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding UTF8
    $config = Get-LauncherConfig -Json $original
    $sshAliases = @(Get-SshAliases -ConfigFile $sshConfig)
    $entries = [Collections.ObjectModel.ObservableCollection[object]]::new()
    foreach ($device in @(Get-VisibleDevices -Config $config -Aliases $sshAliases -IncludeHidden -IncludeDormant)) { $entries.Add($device) }
    $dialog = [Windows.Markup.XamlReader]::Parse(@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Homelab Launcher - Systeme verwalten" Width="800" Height="620" MinWidth="590" MinHeight="440"
        WindowStartupLocation="CenterOwner" ShowInTaskbar="False" FontFamily="Segoe UI" FontSize="13">
  <DockPanel Margin="18">
    <StackPanel DockPanel.Dock="Top">
      <TextBlock Text="Launcher-Konfiguration" FontSize="22" FontWeight="SemiBold" Margin="0,0,0,12"/>
      <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition Width="110"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
        <Label Content="Titel" Target="{Binding ElementName=appTitle}" VerticalAlignment="Center"/>
        <TextBox x:Name="appTitle" Grid.Column="1" Padding="6" Margin="0,3"/>
        <Label Grid.Row="1" Content="Untertitel" Target="{Binding ElementName=appSubtitle}" VerticalAlignment="Center"/>
        <TextBox x:Name="appSubtitle" Grid.Row="1" Grid.Column="1" Padding="6" Margin="0,3"/>
      </Grid>
      <TextBlock Text="Systeme" FontSize="17" FontWeight="SemiBold" Margin="0,14,0,6"/>
      <TextBlock Text="Eigene Systeme werden lokal gespeichert. Bestehende SSH-Aliase k&#246;nnen ausgeblendet werden, ohne die SSH-Datei zu ver&#228;ndern." TextWrapping="Wrap" Foreground="#475569" Margin="0,0,0,8"/>
    </StackPanel>
    <StackPanel DockPanel.Dock="Bottom">
      <WrapPanel Margin="0,10,0,8">
        <Button x:Name="add" Content="+ System" Padding="12,6" Margin="0,0,8,5"/>
        <Button x:Name="edit" Content="Bearbeiten" Padding="12,6" Margin="0,0,8,5"/>
        <Button x:Name="remove" Content="Entfernen / ausblenden" Padding="12,6" Margin="0,0,8,5"/>
        <Button x:Name="restore" Content="Einblenden" Padding="12,6" Margin="0,0,8,5"/>
      </WrapPanel>
      <Separator Margin="0,4,0,12"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
        <Button x:Name="save" Content="Speichern und neu laden" Padding="16,7" Margin="0,0,8,0" IsDefault="True"/>
        <Button Content="Abbrechen" Padding="16,7" IsCancel="True"/>
      </StackPanel>
    </StackPanel>
    <DataGrid x:Name="systems" AutoGenerateColumns="False" IsReadOnly="True" CanUserAddRows="False" CanUserSortColumns="False" SelectionMode="Single" SelectionUnit="FullRow" HeadersVisibility="Column">
      <DataGrid.Columns>
        <DataGridTextColumn Header="Name" Binding="{Binding name}" Width="2*"/>
        <DataGridTextColumn Header="SSH-Alias" Binding="{Binding alias}" Width="*"/>
        <DataGridTextColumn Header="Quelle" Binding="{Binding source}" Width="*"/>
        <DataGridTextColumn Header="Status" Binding="{Binding status}" Width="*"/>
        <DataGridCheckBoxColumn Header="APT" Binding="{Binding apt}" Width="55"/>
      </DataGrid.Columns>
    </DataGrid>
  </DockPanel>
</Window>
'@)
    $dialog.Owner = $window
    $dialog.MaxHeight = [Windows.SystemParameters]::WorkArea.Height - 30
    $ui = @{}
    foreach ($id in @('appTitle','appSubtitle','systems','add','edit','remove','restore','save')) { $ui[$id] = $dialog.FindName($id) }
    $ui.appTitle.Text = $config.title
    if ($config.PSObject.Properties['subtitle']) { $ui.appSubtitle.Text = [string]$config.subtitle }
    $view = [Data.DataTable]::new()
    foreach ($column in @('name','alias','source','status')) { [void]$view.Columns.Add($column, [string]) }
    [void]$view.Columns.Add('apt', [bool])
    $ui.systems.ItemsSource = $view.DefaultView
    $refresh = {
        param([string]$SelectAlias)
        $view.Rows.Clear()
        foreach ($device in $entries) {
            $managed = $device.PSObject.Properties['connection'] -and $null -ne $device.connection
            $exists = $managed -or ($sshAliases -contains $device.alias)
            $hidden = $device.PSObject.Properties['hidden'] -and $device.hidden
            $source = if ($managed) { 'Launcher' } else { 'SSH-Datei' }
            $status = if ($hidden) { 'Ausgeblendet' } elseif (-not $exists) { 'Alias fehlt' } else { 'Sichtbar' }
            [void]$view.Rows.Add(@([string]$device.name, [string]$device.alias, $source, $status, [bool]$device.apt))
            if ($device.alias -ieq $SelectAlias) { $ui.systems.SelectedIndex = $view.DefaultView.Count - 1 }
        }
        if ($view.DefaultView.Count -gt 0 -and $null -eq $ui.systems.SelectedItem) { $ui.systems.SelectedIndex = 0 }
    }.GetNewClosure()
    & $refresh ''
    $findEntryIndex = {
        param([string]$Alias)
        for ($i = 0; $i -lt $entries.Count; $i++) {
            if ($entries[$i].alias -ieq $Alias) { return $i }
        }
        return -1
    }.GetNewClosure()
    $editDevice = ${function:Show-DeviceEditor}
    $ui.add.Add_Click({
        try {
            $reserved = @($entries | ForEach-Object { $_.alias })
            $newDevice = & $editDevice -Owner $dialog -Device $null -ReservedAliases $reserved
            if ($null -ne $newDevice) {
                $entries.Add($newDevice)
                & $refresh $newDevice.alias
            }
        } catch { [void][Windows.MessageBox]::Show($dialog, $_.Exception.Message, 'Systeme', 'OK', 'Error') }
    }.GetNewClosure())
    $editSelected = {
        try {
            $selected = $ui.systems.SelectedItem
            if ($null -eq $selected) { return }
            $index = & $findEntryIndex ([string]$selected.Row['alias'])
            if ($index -lt 0) { return }
            $device = & $editDevice -Owner $dialog -Device $entries[$index] -ReservedAliases @()
            if ($null -ne $device) {
                $entries[$index] = $device
                & $refresh $device.alias
            }
        } catch { [void][Windows.MessageBox]::Show($dialog, $_.Exception.Message, 'Systeme', 'OK', 'Error') }
    }.GetNewClosure()
    $ui.edit.Add_Click($editSelected)
    $ui.systems.Add_MouseDoubleClick($editSelected)
    $ui.remove.Add_Click({
        $selected = $ui.systems.SelectedItem
        if ($null -eq $selected) { return }
        $index = & $findEntryIndex ([string]$selected.Row['alias'])
        if ($index -lt 0) { return }
        $device = $entries[$index]
        if ($sshAliases -notcontains $device.alias) {
            if ([Windows.MessageBox]::Show($dialog, 'Dieses lokale System mit seinen Aktionen entfernen?', 'System entfernen', 'YesNo', 'Question') -eq 'Yes') {
                $entries.RemoveAt($index)
            }
        } else {
            $device | Add-Member -NotePropertyName hidden -NotePropertyValue $true -Force
        }
        & $refresh $device.alias
    }.GetNewClosure())
    $ui.restore.Add_Click({
        $selected = $ui.systems.SelectedItem
        if ($null -eq $selected) { return }
        $alias = [string]$selected.Row['alias']
        $index = & $findEntryIndex $alias
        if ($index -lt 0) { return }
        $entries[$index] | Add-Member -NotePropertyName hidden -NotePropertyValue $false -Force
        & $refresh $alias
    }.GetNewClosure())
    $saveConfig = ${function:Save-ManagerConfig}
    $path = $script:ConfigPath
    $ui.save.Add_Click({
        try {
            $config.title = $ui.appTitle.Text.Trim()
            $config | Add-Member -NotePropertyName subtitle -NotePropertyValue $ui.appSubtitle.Text -Force
            $config.devices = @($entries | ForEach-Object { $_ })
            & $saveConfig -Path $path -Original $original -Config $config
            $dialog.DialogResult = $true
        } catch { [void][Windows.MessageBox]::Show($dialog, $_.Exception.Message, 'Konfiguration', 'OK', 'Error') }
    }.GetNewClosure())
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
$workArea = [Windows.SystemParameters]::WorkArea
$windowSize = Get-LauncherWindowSize -Path $script:WindowStatePath -WorkAreaWidth $workArea.Width -WorkAreaHeight $workArea.Height
$window.MinWidth = $windowSize.MinWidth
$window.MinHeight = $windowSize.MinHeight
$window.Width = $windowSize.Width
$window.Height = $windowSize.Height
$window.Add_Closing({ Save-MainWindowSize -Window $this -Path $script:WindowStatePath })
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
$headerBorder.Margin = '12,10,12,8'
$headerBorder.Padding = '12,8,12,8'
$headerBorder.CornerRadius = '10'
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
$windowButtons.VerticalAlignment = 'Center'
[Windows.Controls.DockPanel]::SetDock($windowButtons, 'Right')
[void]$headerLayout.Children.Add($windowButtons)
$minimizeButton = New-ActionButton -Caption ([string][char]0x2212) -AccentColor '#202A33' -Action { $window.WindowState = 'Minimized' }
$minimizeButton.Width = 32
$minimizeButton.Height = 28
$minimizeButton.Margin = '0,0,5,0'
$minimizeButton.Padding = '0'
$minimizeButton.ToolTip = 'Minimieren'
[Windows.Automation.AutomationProperties]::SetName($minimizeButton, 'Minimieren')
[void]$windowButtons.Children.Add($minimizeButton)
$closeButton = New-ActionButton -Caption ([string][char]0x00D7) -AccentColor '#202A33' -Action { $window.Close() }
$closeButton.Width = 32
$closeButton.Height = 28
$closeButton.Padding = '0'
$closeButton.Margin = '0'
$closeButton.ToolTip = 'Beenden'
[Windows.Automation.AutomationProperties]::SetName($closeButton, 'Beenden')
[void]$windowButtons.Children.Add($closeButton)
$header = [Windows.Controls.StackPanel]::new()
$header.Margin = '0,0,12,0'
[void]$headerLayout.Children.Add($header)
$title = [Windows.Controls.TextBlock]::new()
$title.Text = $config.title
$title.FontSize = 20
$title.FontWeight = 'SemiBold'
$title.TextTrimming = 'CharacterEllipsis'
$title.ToolTip = $title.Text
[void]$header.Children.Add($title)
$subtitle = [Windows.Controls.TextBlock]::new()
$subtitle.Text = if ($config.PSObject.Properties['subtitle'] -and $config.subtitle) { [string]$config.subtitle } else { 'SSH-Zugriff und Wartung für deine Systeme' }
$subtitle.Margin = '0,1,0,0'
$subtitle.FontSize = 12
$subtitle.TextTrimming = 'CharacterEllipsis'
$subtitle.ToolTip = $subtitle.Text
$subtitle.Foreground = $script:MutedBrush
[void]$header.Children.Add($subtitle)


$toolbar = [Windows.Controls.WrapPanel]::new()
$toolbar.Margin = '16,0,12,5'
[Windows.Controls.DockPanel]::SetDock($toolbar, 'Top')
[void]$root.Children.Add($toolbar)
[void]$toolbar.Children.Add((New-ActionButton -Caption 'Systeme verwalten' -AccentColor '#243A50' -Action { Show-SystemManager }))
[void]$toolbar.Children.Add((New-ActionButton -Caption 'JSON bearbeiten' -AccentColor '#202A33' -Action { Edit-LauncherConfig }))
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
    $versionText.Margin = '4,5,0,0'
    [void]$toolbar.Children.Add($versionText)
}

$scroll = [Windows.Controls.ScrollViewer]::new()
$scroll.VerticalScrollBarVisibility = 'Auto'
$scroll.HorizontalScrollBarVisibility = 'Disabled'
$scroll.Margin = '12,0,12,10'
[void]$root.Children.Add($scroll)
$devicesPanel = [Windows.Controls.WrapPanel]::new()
$devicesPanel.ItemWidth = Get-DeviceTileWidth -ViewportWidth ([Math]::Max(1, $window.Width - 24))
$scroll.Content = $devicesPanel
$scroll.Add_ScrollChanged({
    param($sender, $eventArgs)
    if ($eventArgs.ViewportWidth -gt 1) {
        $tileWidth = Get-DeviceTileWidth -ViewportWidth $eventArgs.ViewportWidth
        if ($devicesPanel.ItemWidth -ne $tileWidth) { $devicesPanel.ItemWidth = $tileWidth }
    }
})

if ($visibleDevices.Count -eq 0) {
    $emptyMessage = [Windows.Controls.TextBlock]::new()
    $emptyMessage.Text = 'Keine sichtbaren Systeme. Oeffne die Systemverwaltung, um Systeme hinzuzufuegen oder einzublenden.'
    $emptyMessage.Foreground = $script:MutedBrush
    $emptyMessage.Margin = '6,12,6,12'
    $emptyMessage.TextWrapping = 'Wrap'
    $scroll.Content = $emptyMessage
}
foreach ($device in $visibleDevices) {
    $card = [Windows.Controls.Border]::new()
    $card.Background = $script:PanelBrush
    $card.CornerRadius = '9'
    $card.Padding = '10,8,10,4'
    $card.Margin = '4'
    $card.VerticalAlignment = 'Top'
    $card.BorderBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#303941')
    $card.BorderThickness = '1'
    [void]$devicesPanel.Children.Add($card)
    $cardContent = [Windows.Controls.StackPanel]::new()
    $card.Child = $cardContent

    $identity = [Windows.Controls.DockPanel]::new()
    $identity.Margin = '0,0,0,5'
    [void]$cardContent.Children.Add($identity)
    $icon = [Windows.Controls.Border]::new()
    $icon.Width = 30
    $icon.Height = 30
    $icon.CornerRadius = '7'
    $icon.Background = [Windows.Media.BrushConverter]::new().ConvertFromString('#1D3348')
    $icon.BorderBrush = [Windows.Media.BrushConverter]::new().ConvertFromString('#304B66')
    $icon.BorderThickness = '1'
    $icon.Margin = '0,0,8,0'
    [Windows.Controls.DockPanel]::SetDock($icon, 'Left')
    [void]$identity.Children.Add($icon)
    $glyph = [Windows.Controls.TextBlock]::new()
    $glyph.Text = [char]0xE7F8
    $glyph.FontFamily = 'Segoe MDL2 Assets'
    $glyph.FontSize = 15
    $glyph.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#95C8FF')
    $glyph.HorizontalAlignment = 'Center'
    $glyph.VerticalAlignment = 'Center'
    $icon.Child = $glyph
    $identityText = [Windows.Controls.StackPanel]::new()
    $identityText.VerticalAlignment = 'Center'
    [void]$identity.Children.Add($identityText)

    $deviceName = [Windows.Controls.TextBlock]::new()
    $deviceName.Text = $device.name
    $deviceName.FontSize = 14
    $deviceName.FontWeight = 'SemiBold'
    $deviceName.TextTrimming = 'CharacterEllipsis'
    $deviceName.ToolTip = $deviceName.Text
    [void]$identityText.Children.Add($deviceName)
    $aliasText = [Windows.Controls.TextBlock]::new()
    $aliasText.Text = "ssh  /  $($device.alias)"
    $aliasText.Foreground = $script:MutedBrush
    $aliasText.FontSize = 11
    $aliasText.Margin = '0,1,0,0'
    $aliasText.TextTrimming = 'CharacterEllipsis'
    $aliasText.ToolTip = $aliasText.Text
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
