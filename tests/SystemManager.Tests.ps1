# Windows PowerShell 5.1 regression tests, no network or user SSH data.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Data
$source = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\Launcher.ps1') -Raw
$tokens = $null; $errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw $errors[0] }
foreach ($name in @('Get-LauncherConfig','Get-VisibleDevices','Quote-Argument','Start-TerminalTab','Save-ManagerConfig')) {
    $def = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)[0]
    . ([scriptblock]::Create($def.Extent.Text))
}
$json = @'
{"title":"Test","subtitle":"Example","custom":"keep","devices":[
  {"name":"External","alias":"external","hidden":true,"actions":[]},
  {"name":"Local","alias":"local","apt":true,"connection":{"host":"192.0.2.10","user":"example","port":2222,"identityFile":"C:/Example Files/key"},"actions":[{"label":"Status","command":"uptime","custom":"keep"}]},
  {"name":"Dormant","alias":"dormant","actions":[]}
]}
'@
$config = Get-LauncherConfig -Json $json
$aliases = @('external','automatic')
$visible = @(Get-VisibleDevices -Config $config -Aliases $aliases)
if (($visible.alias -join ',') -ne 'automatic,local') { throw 'Managed or hidden host selection failed.' }
$all = @(Get-VisibleDevices -Config $config -Aliases $aliases -IncludeHidden -IncludeDormant)
if (($all.alias -join ',') -ne 'external,automatic,local,dormant') { throw 'Manager must list hidden and dormant aliases.' }
$config.devices[0].hidden = $false
if (@(Get-VisibleDevices -Config $config -Aliases $aliases).Count -ne 3) { throw 'Restoring a hidden host failed.' }
foreach ($bad in @(
    '{"title":"T","devices":[{"name":"A","alias":"a","connection":{"host":"x y"}}]}',
    '{"title":"T","devices":[{"name":"A","alias":"a","connection":{"host":"-bad"}}]}',
    '{"title":"T","devices":[{"name":"A","alias":"a","connection":{"host":"example","port":0}}]}',
    '{"title":"T","devices":[{"name":"A","alias":"a","connection":{"host":"example","port":65536}}]}',
    '{"title":"T","devices":[{"name":"A","alias":"a","connection":{"host":"example","user":"-bad"}}]}',
    '{"title":"T","devices":[{"name":"A","alias":"a","hidden":"true"}]}',
    '{"title":"T","devices":[{"name":"A","alias":"a"},{"name":"B","alias":"A"}]}'
)) {
    $rejected = $false
    try { [void](Get-LauncherConfig -Json $bad) } catch { $rejected = $true }
    if (-not $rejected) { throw 'Invalid configuration accepted.' }
}
# Capture terminal invocation and execute only a mocked ssh function.
function Get-Command { [pscustomobject]@{ Source = 'mock-wt.exe' } }
function Start-Process { param($FilePath, $ArgumentList) $script:captured = $ArgumentList }
function ssh { $script:sshArgs = @($args) }
Start-TerminalTab -Device $config.devices[1] -RemoteCommand "printf '%s' test"
if ($script:captured -notmatch '-EncodedCommand ([A-Za-z0-9+/=]+)') { throw 'Encoded command missing.' }
$command = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($Matches[1]))
& ([scriptblock]::Create($command))
$expected = @('-t','-o','HostName=192.0.2.10','-p','2222','-l','example','-i','C:/Example Files/key','local',"printf '%s' test")
if (($script:sshArgs -join '|') -cne ($expected -join '|')) { throw 'Managed SSH command arguments were changed.' }
$temp = Join-Path ([IO.Path]::GetTempPath()) ('launcher-test-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temp)
try {
    $path = Join-Path $temp 'devices.json'
    [IO.File]::WriteAllText($path,$json,[Text.UTF8Encoding]::new($false))
    Save-ManagerConfig -Path $path -Original $json -Config $config
    if ([IO.File]::ReadAllText($path + '.bak') -cne $json) { throw 'Configuration backup incorrect.' }
    $saved = Get-LauncherConfig -Json ([IO.File]::ReadAllText($path))
    if ($saved.custom -ne 'keep' -or $saved.devices[1].actions[0].custom -ne 'keep' -or $saved.devices[0].hidden) { throw 'Settings were not preserved.' }
    $rejected = $false
    try { Save-ManagerConfig -Path $path -Original $json -Config $config } catch { $rejected = $true }
    if (-not $rejected) { throw 'Stale configuration save was not rejected.' }
} finally { Remove-Item -LiteralPath $temp -Recurse -Force }

# Parse the actual WPF windows and verify named controls exist.
foreach ($spec in @(
    @{ name='Show-DeviceEditor'; controls=@('alias','deviceName','color','chooseColor','apt','visible','connectionNote','connectionFields','hostName','userName','port','identityFile','browseKey','actions','addAction','removeAction','save') },
    @{ name='Show-SystemManager'; controls=@('appTitle','appSubtitle','systems','add','edit','remove','restore','save') }
)) {
    $fn = $ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $spec.name},$true)[0]
    $xaml = $fn.FindAll({param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $n.Value.TrimStart().StartsWith('<Window ')},$true)[0].Value
    $dialog = [Windows.Markup.XamlReader]::Parse($xaml)
    foreach ($id in $spec.controls) {
        if ($null -eq $dialog.FindName($id)) { throw "Missing control: $id" }
    }
    $dialog.Close()
}
# Verify WPF's editable DataView binding with the same typed columns.
$table = [Data.DataTable]::new()
[void]$table.Columns.Add('label',[string])
[void]$table.Columns.Add('command',[string])
[void]$table.Rows.Add(@('Initial','uptime'))
$box = [Windows.Controls.TextBox]::new()
$box.DataContext = $table.DefaultView[0]
$binding = [Windows.Data.Binding]::new('label')
$binding.Mode = [Windows.Data.BindingMode]::TwoWay
[void]$box.SetBinding([Windows.Controls.TextBox]::TextProperty,$binding)
$box.Text = 'Edited'
$box.GetBindingExpression([Windows.Controls.TextBox]::TextProperty).UpdateSource()
if ($table.Rows[0]['label'] -ne 'Edited') { throw 'WPF action field is not writable.' }
Write-Output 'Managed hosts, SSH arguments, config backup, WPF XAML and action bindings verified.'
