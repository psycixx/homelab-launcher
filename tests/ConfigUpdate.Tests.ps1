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
foreach ($definition in @(Import-TestFunction 'Launcher.ps1' @('Get-LauncherConfig')) + @(Import-TestFunction 'Updater.ps1' @('ConvertFrom-ReleaseTag','Confirm-ReleaseArchive'))) {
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
