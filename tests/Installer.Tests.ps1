# Test the real installer in the disposable GitHub Windows runner only.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'Run this integration test only on a disposable GitHub Actions runner.' }
$root = Split-Path -Parent $PSScriptRoot
$setup = Join-Path $root 'dist\HomelabLauncher-Setup.exe'
$built = Join-Path $root 'dist\HomelabLauncher.exe'
$dir = Join-Path $env:LOCALAPPDATA 'Programs\Homelab Launcher'
$target = Join-Path $dir 'HomelabLauncher.exe'
$data = Join-Path $env:LOCALAPPDATA 'HomelabLauncher'
$config = Join-Path $data 'devices.json'
$link = Join-Path ([Environment]::GetFolderPath('Programs')) 'Homelab Launcher.lnk'
$reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\HomelabLauncher.psycixx_is1'
foreach ($path in @($dir,$data,$link,$reg)) {
    if (Test-Path -LiteralPath $path) { throw 'Installer test requires a clean runner.' }
}
$sentinel = '{"title":"Example","devices":[]}'
[void][IO.Directory]::CreateDirectory($data)
[IO.File]::WriteAllText($config,$sentinel)
# Simulate a previous script-based installation in the existing default directory.
[void][IO.Directory]::CreateDirectory($dir)
[IO.File]::WriteAllText($target,'old executable placeholder')
try {
    for ($i=0; $i -lt 2; $i++) {
        $p = Start-Process -FilePath $setup -ArgumentList '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /NOCLOSEAPPLICATIONS' -Wait -PassThru
        if ($p.ExitCode -ne 0) { throw "Installer exit code: $($p.ExitCode)" }
        if ((Get-FileHash -LiteralPath $target).Hash -ne (Get-FileHash -LiteralPath $built).Hash) { throw 'Installed binary is incorrect.' }
        if ([IO.File]::ReadAllText($config) -cne $sentinel) { throw 'Existing settings changed.' }
        if (-not (Test-Path -LiteralPath $link -PathType Leaf)) { throw 'Start menu shortcut missing.' }
        $shell = New-Object -ComObject WScript.Shell
        if ($shell.CreateShortcut($link).TargetPath -ine $target) { throw 'Start menu shortcut points to the wrong EXE.' }
        $entry = Get-ItemProperty -LiteralPath $reg
        if ($entry.DisplayName -notlike 'Homelab Launcher*' -or -not $entry.UninstallString) { throw 'Windows uninstall entry missing.' }
    }
    $uninstaller = Join-Path $dir 'unins000.exe'
    $p = Start-Process -FilePath $uninstaller -ArgumentList '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw "Uninstaller exit code: $($p.ExitCode)" }
    foreach ($path in @($target,$link,$reg)) {
        if (Test-Path -LiteralPath $path) { throw "Uninstall did not remove an installed item: $path" }
    }
    if ([IO.File]::ReadAllText($config) -cne $sentinel) { throw 'Uninstall changed personal settings.' }
    Write-Output 'Installer, legacy upgrade, repeated installation, shortcut, uninstall registration and settings preservation verified.'
} finally {
    # Only the test-specific settings created above, on an isolated runner.
    Remove-Item -LiteralPath $config -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $data -ErrorAction SilentlyContinue
}
