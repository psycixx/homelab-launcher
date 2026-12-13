# Tests exercise the actual launcher/updater functions without starting WPF or contacting GitHub.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
function Import-TestFunction([string]$File, [string[]]$Names) {
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot ('..\' + $File)), [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw $errors[0] }
    foreach ($name in $Names) {
        $definition = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $true)[0]
        if (-not $definition) { throw "Missing function: $name" }
        $definition.Extent.Text
    }
}
foreach ($definition in @(Import-TestFunction 'Launcher.ps1' @('Get-LauncherConfig')) + @(Import-TestFunction 'Updater.ps1' @('ConvertFrom-ReleaseTag','Confirm-ReleaseArchive','Get-NativeErrorCode','Start-UpdatedLauncher'))) {
    . ([scriptblock]::Create($definition))
}

$empty = Get-LauncherConfig -Json '{"title":"Test","devices":[]}'
if ($empty.devices.Count -ne 0) { throw 'Empty defaults rejected.' }
$one = Get-LauncherConfig -Json '{"title":"Test","devices":[{"name":"Example","alias":"example"}]}'
if ($one.devices[0].apt -or $one.devices[0].color -ne '#65A8FF' -or $one.devices[0].actions.Count -ne 0) { throw 'Optional defaults incorrect.' }
foreach ($invalid in @('{"title":"Test","devices":{}}', '{"title":"Test","devices":[{"name":"Example","alias":"-option"}]}', '{"title":"Test","devices":[{"name":"Example","alias":"example","color":"invalid"}]}')) {
    $rejected = $false
    try { [void](Get-LauncherConfig -Json $invalid) } catch { $rejected = $true }
    if (-not $rejected) { throw 'Invalid configuration accepted.' }
}
if ((ConvertFrom-ReleaseTag 'v0.2.0') -ne [version]'0.2.0.0' -or (ConvertFrom-ReleaseTag 'v0.1') -ne [version]'0.1.0.0') { throw 'Release version normalization failed.' }
foreach ($invalid in @('v0.2.0-rc.1', 'v0.2.0.1', 'v0.2/invalid')) {
    $rejected = $false
    try { [void](ConvertFrom-ReleaseTag $invalid) } catch { $rejected = $true }
    if (-not $rejected) { throw 'Invalid version accepted.' }
}
$temp = [IO.Path]::GetTempFileName()
try {
    [IO.File]::WriteAllText($temp, 'test archive')
    $length = (Get-Item -LiteralPath $temp).Length
    $digest = 'sha256:' + (Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash
    Confirm-ReleaseArchive -Archive $temp -Digest $digest -Size $length
    foreach ($bad in @(('sha256:' + ('0' * 64)), 'missing')) {
        $rejected = $false
        try { Confirm-ReleaseArchive -Archive $temp -Digest $bad -Size $length } catch { $rejected = $true }
        if (-not $rejected) { throw 'Invalid archive digest accepted.' }
    }
    $rejected = $false
    try { Confirm-ReleaseArchive -Archive $temp -Digest $digest -Size ($length + 1) } catch { $rejected = $true }
    if (-not $rejected) { throw 'Invalid archive length accepted.' }
} finally { Remove-Item -LiteralPath $temp -Force }
Write-Output 'Configuration validation, release versions and archive integrity verified.'

# Test bounded retries without launching a real process or waiting.
$script:attempts = 0
$script:waits = 0
$script:failCount = 2
$script:nativeCode = 5
function Invoke-LauncherRestart {
    param([string]$Target)
    $script:attempts++
    if ($script:attempts -le $script:failCount) {
        throw ([ComponentModel.Win32Exception]::new($script:nativeCode))
    }
}
function Start-Sleep {
    param([int]$Milliseconds)
    $script:waits++
}
Start-UpdatedLauncher -Target 'example.exe'
if ($script:attempts -ne 3 -or $script:waits -ne 2) { throw 'Transient restart retry failed.' }

$script:attempts = 0
$script:waits = 0
$script:failCount = 100
$rejected = $false
try { Start-UpdatedLauncher -Target 'example.exe' } catch {
    $rejected = (Get-NativeErrorCode -Exception $_.Exception) -eq 5
}
if (-not $rejected -or $script:attempts -ne 5 -or $script:waits -ne 4) {
    throw 'Persistent access denial must stop after bounded retries.'
}

$script:attempts = 0
$script:waits = 0
$script:nativeCode = 1260
$rejected = $false
try { Start-UpdatedLauncher -Target 'example.exe' } catch {
    $rejected = (Get-NativeErrorCode -Exception $_.Exception) -eq 1260
}
if (-not $rejected -or $script:attempts -ne 1 -or $script:waits -ne 0) {
    throw 'Policy errors must fail immediately.'
}
$wrapped = [Exception]::new('wrapper', [ComponentModel.Win32Exception]::new(32))
if ((Get-NativeErrorCode -Exception $wrapped) -ne 32) { throw 'Nested Win32 code was lost.' }
Write-Output 'Bounded restart retries and native Windows error reporting verified.'
