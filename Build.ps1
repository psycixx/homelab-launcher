param([string]$Version = '0.0.0.0')
$ErrorActionPreference = 'Stop'
if ($Version -notmatch '^\d+\.\d+(?:\.\d+){0,2}$') { throw 'Invalid build version.' }
$v = [version]$Version
$Version = '{0}.{1}.{2}.{3}' -f $v.Major, $v.Minor, [Math]::Max(0, $v.Build), [Math]::Max(0, $v.Revision)
# Only generic defaults may be embedded in a distributable executable.
$defaults = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'devices.json') -Raw -Encoding UTF8 | ConvertFrom-Json
if ($defaults.title -cne 'Homelab Launcher' -or
    $defaults.subtitle -cne 'SSH sessions and safe maintenance actions' -or
    $defaults.devices -isnot [array] -or $defaults.devices.Count -ne 0 -or
    @($defaults.PSObject.Properties.Name | Where-Object { $_ -notin @('title','subtitle','devices') }).Count -ne 0) {
    throw 'Build refused: devices.json must contain only the generic empty defaults.'
}
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $compiler)) { throw 'The .NET Framework C# compiler was not found.' }
$output = Join-Path $PSScriptRoot 'dist'
New-Item -ItemType Directory -Force -Path $output | Out-Null
$versionFile = Join-Path $output 'AssemblyVersion.cs'
Set-Content -LiteralPath $versionFile -Encoding ASCII -Value ('[assembly: System.Reflection.AssemblyVersion("' + $Version + '")]' + [Environment]::NewLine + '[assembly: System.Reflection.AssemblyFileVersion("' + $Version + '")]')
Add-Content -LiteralPath $versionFile -Encoding ASCII -Value @(
    '[assembly: System.Reflection.AssemblyTitle("Homelab Launcher")]',
    '[assembly: System.Reflection.AssemblyProduct("Homelab Launcher")]',
    '[assembly: System.Reflection.AssemblyCompany("psycixx")]',
    '[assembly: System.Reflection.AssemblyDescription("Local SSH system and maintenance dashboard")]'
)
$automation = [System.Management.Automation.PSObject].Assembly.Location
& $compiler /nologo /target:winexe /platform:anycpu /reference:System.Windows.Forms.dll "/reference:$automation" "/win32icon:$PSScriptRoot\assets\launcher.ico" "/resource:$PSScriptRoot\Launcher.ps1,Launcher.ps1" "/resource:$PSScriptRoot\devices.json,devices.json" "/resource:$PSScriptRoot\Updater.ps1,Updater.ps1" "/out:$output\HomelabLauncher.exe" "$PSScriptRoot\Standalone.cs" "$versionFile"
if ($LASTEXITCODE -ne 0) { throw 'EXE build failed.' }
Write-Host "Built $output\HomelabLauncher.exe"
