$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$source = Get-Content (Join-Path $PSScriptRoot '..\Launcher.ps1') -Raw
$tokens = $null; $errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw $errors[0] }
foreach ($name in 'Get-SshAliases', 'Get-VisibleDevices') {
    $definition = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $true)[0]
    . ([scriptblock]::Create($definition.Extent.Text))
}
$aliases = @(Get-SshAliases -ConfigFile (Join-Path $PSScriptRoot 'fixtures\ssh\config'))
if (($aliases -join ',') -ne 'vps,debian,newbox,another,duplicate') { throw "Unexpected aliases: $($aliases -join ',')" }
$config = [pscustomobject]@{ devices = @([pscustomobject]@{ alias='vps'; name='VPS'; apt=$true; color='#0000FF'; actions=@() }, [pscustomobject]@{ alias='removed'; name='Removed'; apt=$true; color='#0000FF'; actions=@() }) }
$devices = @(Get-VisibleDevices -Config $config -Aliases $aliases)
if ($devices.Count -ne 5 -or $devices[0].name -ne 'VPS' -or -not $devices[0].apt -or $devices[2].name -ne 'newbox' -or $devices[2].apt -or @($devices | Where-Object alias -eq 'removed').Count -ne 0) { throw 'Device mapping failed.' }
if (@(Get-VisibleDevices -Config $config -Aliases @()).Count -ne 0) { throw 'Empty aliases must produce no devices.' }
Write-Output 'SSH aliases, includes, patterns, duplicates and device mapping verified.'
