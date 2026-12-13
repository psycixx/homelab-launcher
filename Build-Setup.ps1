#requires -Version 5.1
param()
$ErrorActionPreference = 'Stop'
$exe = Join-Path $PSScriptRoot 'dist\HomelabLauncher.exe'
if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw 'Build the launcher first with Build.ps1.' }
$version = [Reflection.AssemblyName]::GetAssemblyName($exe).Version.ToString(3)
$command = Get-Command ISCC.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
$iscc = if ($command) { $command.Source } else { Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe' }
if (-not (Test-Path -LiteralPath $iscc -PathType Leaf)) { throw 'Inno Setup 6 compiler (ISCC.exe) not found.' }
$setup = Join-Path $PSScriptRoot 'dist\HomelabLauncher-Setup.exe'
if (Test-Path -LiteralPath $setup) { Remove-Item -LiteralPath $setup -Force }
& $iscc "/DAppVersion=$version" (Join-Path $PSScriptRoot 'installer\HomelabLauncher.iss')
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $setup -PathType Leaf)) { throw 'Installer build failed.' }
Write-Host "Built $setup"
