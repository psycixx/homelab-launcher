param([string]$Version = '0.0.0.0')
$ErrorActionPreference = 'Stop'
if ($Version -notmatch '^\d+\.\d+(?:\.\d+){0,2}
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $compiler)) { throw 'The .NET Framework C# compiler was not found.' }
$output = Join-Path $PSScriptRoot 'dist'
New-Item -ItemType Directory -Force -Path $output | Out-Null
$versionFile = Join-Path $output 'AssemblyVersion.cs'
Set-Content -LiteralPath $versionFile -Encoding ASCII -Value ('[assembly: System.Reflection.AssemblyVersion("' + $Version + '")]' + [Environment]::NewLine + '[assembly: System.Reflection.AssemblyFileVersion("' + $Version + '")]')
$automation = [System.Management.Automation.PSObject].Assembly.Location
& $compiler /nologo /target:winexe /platform:anycpu /reference:System.Windows.Forms.dll "/reference:$automation" "/win32icon:$PSScriptRoot\assets\launcher.ico" "/resource:$PSScriptRoot\Launcher.ps1,Launcher.ps1" "/resource:$PSScriptRoot\devices.json,devices.json" "/resource:$PSScriptRoot\Updater.ps1,Updater.ps1" "/out:$output\HomelabLauncher.exe" "$PSScriptRoot\Standalone.cs" "$versionFile"
if ($LASTEXITCODE -ne 0) { throw 'EXE build failed.' }
Write-Host "Built $output\HomelabLauncher.exe"
) { throw 'Invalid build version.' }
$v = [version]$Version
$Version = '{0}.{1}.{2}.{3}' -f $v.Major, $v.Minor, [Math]::Max(0, $v.Build), [Math]::Max(0, $v.Revision)
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $compiler)) { throw 'The .NET Framework C# compiler was not found.' }
$output = Join-Path $PSScriptRoot 'dist'
New-Item -ItemType Directory -Force -Path $output | Out-Null
$automation = [System.Management.Automation.PSObject].Assembly.Location
& $compiler /nologo /target:winexe /platform:anycpu /reference:System.Windows.Forms.dll "/reference:$automation" "/win32icon:$PSScriptRoot\assets\launcher.ico" "/resource:$PSScriptRoot\Launcher.ps1,Launcher.ps1" "/resource:$PSScriptRoot\devices.json,devices.json" "/out:$output\HomelabLauncher.exe" "$PSScriptRoot\Standalone.cs"
if ($LASTEXITCODE -ne 0) { throw 'EXE build failed.' }
Write-Host "Built $output\HomelabLauncher.exe"
