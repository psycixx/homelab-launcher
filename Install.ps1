param([string]$Source = (Join-Path $PSScriptRoot 'HomelabLauncher.exe'))
$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath $Source -PathType Leaf)) { throw "EXE not found: $Source" }
$installDir = Join-Path $env:LOCALAPPDATA 'Programs\Homelab Launcher'
$target = Join-Path $installDir 'HomelabLauncher.exe'
$programs = [Environment]::GetFolderPath('Programs')
$shortcutPath = Join-Path $programs 'Homelab Launcher.lnk'
New-Item -ItemType Directory -Force -Path $installDir | Out-Null
if ([IO.Path]::GetFullPath($Source) -ne [IO.Path]::GetFullPath($target)) {
    Copy-Item -LiteralPath $Source -Destination $target -Force
}
$shell = New-Object -ComObject WScript.Shell
$shortcut = $shell.CreateShortcut($shortcutPath)
$shortcut.TargetPath = $target
$shortcut.WorkingDirectory = $installDir
$shortcut.IconLocation = "$target,0"
$shortcut.Description = 'Homelab Launcher'
$shortcut.Save()
Write-Host "Installed to $target"
Write-Host "Start menu shortcut: $shortcutPath"
