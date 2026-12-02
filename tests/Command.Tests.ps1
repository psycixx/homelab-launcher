$ErrorActionPreference = 'Stop'
$source = Get-Content (Join-Path $PSScriptRoot '..\Launcher.ps1') -Raw
$tokens = $null; $errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw $errors[0] }
foreach ($name in 'Quote-Argument', 'Start-TerminalTab') {
    $definition = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $true)[0]
    . ([scriptblock]::Create($definition.Extent.Text))
}
function Get-Command { [pscustomobject]@{ Source = 'mock-wt.exe' } }
function Start-Process { param($FilePath, $ArgumentList) $script:captured = $ArgumentList }
$device = [pscustomobject]@{ alias = 'debian'; name = 'Debian VM'; color = '#22C55E' }
$aptCommand = 'sudo apt update && apt list --upgradable; exec "${SHELL:-/bin/sh}" -i'
Start-TerminalTab -Device $device -RemoteCommand $aptCommand
if ($script:captured -notmatch '-EncodedCommand ([A-Za-z0-9+/=]+)') { throw 'Encoded command missing.' }
$command = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($Matches[1]))
function ssh { $script:sshArgs = @($args) }
& ([scriptblock]::Create($command))
if ($script:sshArgs.Count -ne 3 -or $script:sshArgs[0] -ne '-t' -or $script:sshArgs[1] -ne 'debian' -or $script:sshArgs[2] -ne $aptCommand) { throw "Unexpected SSH arguments: $($script:sshArgs -join '|')" }
Write-Output 'APT command reaches SSH as a single remote argument.'
