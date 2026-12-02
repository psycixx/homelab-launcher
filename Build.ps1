$ErrorActionPreference = 'Stop'
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $compiler)) { throw 'The .NET Framework C# compiler was not found.' }
$output = Join-Path $PSScriptRoot 'dist'
New-Item -ItemType Directory -Force -Path $output | Out-Null
& $compiler /nologo /target:winexe /platform:anycpu /reference:System.Windows.Forms.dll "/win32icon:$PSScriptRoot\assets\launcher.ico" "/resource:$PSScriptRoot\assets\launcher.ico,launcher.ico" "/resource:$PSScriptRoot\Launcher.ps1,Launcher.ps1" "/resource:$PSScriptRoot\devices.json,devices.json" "/out:$output\HomelabLauncher.exe" "$PSScriptRoot\Standalone.cs"
if ($LASTEXITCODE -ne 0) { throw 'EXE build failed.' }
Write-Host "Built $output\HomelabLauncher.exe"
