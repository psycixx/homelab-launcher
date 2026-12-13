#requires -Version 5.1
# Separate process: never execute scripts from the downloaded archive.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms

function Show-UpdateMessage([string]$Text, [string]$Icon = 'Information') {
    [void][Windows.Forms.MessageBox]::Show($Text, 'Homelab Launcher - Update', 'OK', $Icon)
}

function ConvertFrom-ReleaseTag([string]$Tag) {
    if ($Tag -notmatch '^v(\d+)\.(\d+)(?:\.(\d+))?$') {
        throw 'Only stable numeric release tags (vX.Y or vX.Y.Z) are supported.'
    }
    $patch = if ($Matches.ContainsKey(3)) { [int]$Matches[3] } else { 0 }
    return [version]::new([int]$Matches[1], [int]$Matches[2], $patch, 0)
}

function Confirm-ReleaseArchive([string]$Archive, [string]$Digest, [long]$Size) {
    if ($Digest -notmatch '^sha256:([a-fA-F0-9]{64})$') {
        throw 'GitHub did not provide a valid SHA-256 digest; update refused.'
    }
    $expectedHash = $Matches[1]
    if ((Get-Item -LiteralPath $Archive).Length -ne $Size -or
        (Get-FileHash -LiteralPath $Archive -Algorithm SHA256).Hash -ine $expectedHash) {
        throw 'Release archive integrity check failed; update refused.'
    }
}

$target = $env:HOMELAB_UPDATE_TARGET
$stage = $env:HOMELAB_UPDATE_STAGE
$parent = $null
$mutex = $null
$locked = $false
$replaced = $false
$backup = $null
try {
    $parent = [Diagnostics.Process]::GetProcessById([int]$env:HOMELAB_UPDATE_PID)
    [void]$parent.Handle
    if ($parent.StartTime.ToUniversalTime().Ticks -ne [long]$env:HOMELAB_UPDATE_START) {
        throw 'Launcher process changed; update cancelled.'
    }

    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $key = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($target.ToUpperInvariant()))).Replace('-', '')
    } finally { $sha.Dispose() }
    $mutex = [Threading.Mutex]::new($false, ('Local\HomelabLauncherUpdate-' + $key))
    try { $locked = $mutex.WaitOne(0) }
    catch [Threading.AbandonedMutexException] { $locked = $true }
    if (-not $locked) { throw 'Another update is already running.' }

    # Public repository: no account, token or GitHub CLI required.
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $headers = @{ Accept = 'application/vnd.github+json'; 'X-GitHub-Api-Version' = '2022-11-28' }
    $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/psycixx/homelab-launcher/releases/latest' -Headers $headers -UserAgent 'HomelabLauncher' -TimeoutSec 30
    if ($release.draft -or $release.prerelease) { throw 'Not a stable published release.' }
    $latest = ConvertFrom-ReleaseTag $release.tag_name
    $installed = [Reflection.AssemblyName]::GetAssemblyName($target).Version
    if ($latest -le $installed) {
        Show-UpdateMessage "You are up to date (v$($installed.ToString(3)))."
        return
    }

    $assetName = "HomelabLauncher-$($release.tag_name).zip"
    $assets = @($release.assets | Where-Object { $_.name -ceq $assetName -and $_.state -eq 'uploaded' })
    if ($assets.Count -ne 1) { throw 'Expected release ZIP not found.' }
    $asset = $assets[0]
    if (-not $asset.PSObject.Properties['digest'] -or $asset.digest -notmatch '^sha256:[a-fA-F0-9]{64}$') {
        throw 'No SHA-256 digest published by GitHub; update refused.'
    }
    if ([long]$asset.size -le 0 -or [long]$asset.size -gt 100MB) { throw 'Unexpected release size.' }

    if ($parent.HasExited) { return }
    $answer = [Windows.Forms.MessageBox]::Show(
        ("Installed: v$($installed.ToString(3)); available: $($release.tag_name)." + [Environment]::NewLine + [Environment]::NewLine + 'Download and install? The launcher will close and restart automatically. Open SSH sessions and settings are unaffected.'),
        'Homelab Launcher - Update', 'YesNo', 'Question', 'Button2')
    if ($answer -ne 'Yes' -or $parent.HasExited) { return }

    $archive = Join-Path $stage $assetName
    $downloadUrl = "https://github.com/psycixx/homelab-launcher/releases/download/$($release.tag_name)/$assetName"
    if ($asset.browser_download_url -cne $downloadUrl) { throw 'Unexpected release download URL.' }
    Invoke-WebRequest -UseBasicParsing -Uri $downloadUrl -UserAgent 'HomelabLauncher' -OutFile $archive -TimeoutSec 180 -MaximumRedirection 5
    Confirm-ReleaseArchive -Archive $archive -Digest $asset.digest -Size $asset.size

    # Extract only the expected root EXE, not arbitrary archive paths or scripts.
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $candidate = Join-Path $stage 'HomelabLauncher.exe'
    $zip = [IO.Compression.ZipFile]::OpenRead($archive)
    try {
        $entries = @($zip.Entries | Where-Object { $_.FullName -ceq 'HomelabLauncher.exe' })
        if ($entries.Count -ne 1 -or $entries[0].Length -le 0 -or $entries[0].Length -gt 100MB) {
            throw 'Unexpected executable in release archive.'
        }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entries[0], $candidate, $false)
    } finally { $zip.Dispose() }
    if ([Reflection.AssemblyName]::GetAssemblyName($candidate).Version -ne $latest) {
        throw 'The downloaded executable version does not match the release tag.'
    }
    if ($parent.HasExited) { return }

    # The launcher polls this marker and closes only after verification.
    [IO.File]::WriteAllText((Join-Path $stage 'ready'), 'ready')
    if (-not $parent.WaitForExit(30000)) { throw 'Launcher did not close; no update installed.' }
    if ([Reflection.AssemblyName]::GetAssemblyName($target).Version -ne $installed) {
        throw 'Launcher changed during the update; please try again.'
    }

    # Stage and target are on the same volume; preserve the old binary.
    $backup = $target + '.previous-' + [guid]::NewGuid().ToString('N') + '.bak'
    [IO.File]::Replace($candidate, $target, $backup)
    $replaced = $true
    try {
        $start = [Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $target
        $start.WorkingDirectory = [IO.Path]::GetDirectoryName($target)
        $start.UseShellExecute = $false
        foreach ($name in @('HOMELAB_UPDATE_TARGET', 'HOMELAB_UPDATE_STAGE', 'HOMELAB_UPDATE_PID', 'HOMELAB_UPDATE_START')) {
            $start.EnvironmentVariables.Remove($name)
        }
        $newProcess = [Diagnostics.Process]::Start($start)
        $newProcess.Dispose()
    } catch {
        # Restore the previous binary if Windows could not start the replacement.
        [IO.File]::Replace($backup, $target, (Join-Path $stage 'failed.exe'))
        $replaced = $false
        throw
    }
    Show-UpdateMessage ("Updated to $($release.tag_name). Previous executable saved as:" + [Environment]::NewLine + $backup)
} catch {
    $message = $_.Exception.Message
    if ($backup -and (Test-Path -LiteralPath $backup)) { $message += [Environment]::NewLine + "Previous executable: $backup" }
    Show-UpdateMessage $message 'Error'
} finally {
    if ($locked) { $mutex.ReleaseMutex() }
    if ($mutex) { $mutex.Dispose() }
    if ($parent) { $parent.Dispose() }
    if ($stage -and (Test-Path -LiteralPath $stage -PathType Container)) {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
}
