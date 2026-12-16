# Regression tests for independent window preferences and responsive tile sizing.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$tokens = $null; $errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\Launcher.ps1'), [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw $errors[0] }
foreach ($name in @('Test-WindowDimension','Get-LauncherWindowSize','Save-LauncherWindowSize','Save-MainWindowSize','Get-DeviceTileWidth')) {
    $def = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)[0]
    . ([scriptblock]::Create($def.Extent.Text))
}

$dir = Join-Path ([IO.Path]::GetTempPath()) ('HomelabLauncherWindowTest-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
$path = Join-Path $dir 'devices.window-state.json'
$configPath = Join-Path $dir 'devices.json'
[IO.File]::WriteAllText($configPath, '{"title":"Test","devices":[]}')
try {
    function Assert-Size([double]$Width, [double]$Height, [double]$WorkWidth = 1920, [double]$WorkHeight = 1080) {
        $size = Get-LauncherWindowSize -Path $path -WorkAreaWidth $WorkWidth -WorkAreaHeight $WorkHeight
        if ($size.Width -ne $Width -or $size.Height -ne $Height) { throw "Expected ${Width}x${Height}; got $($size.Width)x$($size.Height)." }
        if ($size.Width -lt $size.MinWidth -or $size.Height -lt $size.MinHeight) { throw 'Invalid minimum window size.' }
    }
    Assert-Size 820 620
    Save-LauncherWindowSize -Path $path -Width 930 -Height 710
    Assert-Size 930 710
    Save-LauncherWindowSize -Path $path -Width 615.5 -Height 420.25
    Assert-Size 615.5 420.25

    # Closing normally stores live dimensions; minimizing cannot overwrite them.
    Save-MainWindowSize -Path $path -Window ([pscustomobject]@{ WindowState = 'Normal'; ActualWidth = 750; ActualHeight = 490 })
    Assert-Size 750 490
    foreach ($state in @('Minimized','Maximized')) {
        Save-MainWindowSize -Path $path -Window ([pscustomobject]@{ WindowState = $state; ActualWidth = 1; ActualHeight = 1; RestoreBounds = [pscustomobject]@{ Width = 830; Height = 510 } })
        Assert-Size 830 510
    }
    Save-LauncherWindowSize -Path $path -Width 2000 -Height 1200
    Assert-Size 1280 720 1280 720
    Save-LauncherWindowSize -Path $path -Width 100 -Height 100
    Assert-Size 540 360
    Assert-Size 320 240 320 240

    foreach ($invalid in @('{','null','[]','{}','{"width":600}','{"width":"600","height":500}','{"width":true,"height":500}','{"width":-1,"height":500}','{"width":800,"height":0}')) {
        [IO.File]::WriteAllText($path, $invalid)
        Assert-Size 820 620
    }
    Save-LauncherWindowSize -Path $path -Width 640 -Height 480
    Save-LauncherWindowSize -Path $path -Width ([double]::NaN) -Height 1
    Assert-Size 640 480
    Save-LauncherWindowSize -Path (Join-Path $dir 'not-created\window.json') -Width 800 -Height 600
    if ([IO.File]::ReadAllText($configPath) -cne '{"title":"Test","devices":[]}') { throw 'Preferences changed device configuration.' }

    foreach ($case in @(@(500,1), @(750,2), @(950,3), @(1300,4))) {
        $viewport = $case[0]
        $tile = Get-DeviceTileWidth $viewport
        if ([Math]::Floor($viewport / $tile) -ne $case[1] -or $tile -lt 290) {
            throw "Unexpected number of tiles at viewport width $viewport."
        }
    }
    if (Get-ChildItem -LiteralPath $dir -Filter '*.tmp') { throw 'Temporary preference files were not cleaned up.' }
} finally {
    # These are the only files created by the test.
    Get-ChildItem -LiteralPath $dir -File | Remove-Item -Force
    Remove-Item -LiteralPath $dir
}
Write-Output 'Window size persistence, display clamping and responsive tile sizing verified.'
