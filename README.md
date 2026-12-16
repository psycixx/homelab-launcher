# Homelab Launcher

Homelab Launcher displays SSH hosts as tiles and opens connections in Windows Terminal. Discover existing SSH aliases or manage additional connections directly in the launcher.

## Quick start (Windows)

**[Download the Windows installer](https://github.com/psycixx/homelab-launcher/releases/latest/download/HomelabLauncher-Setup.exe)**

1. Download and run **HomelabLauncher-Setup.exe** from the official GitHub release.
2. Follow the setup wizard (English or German). No administrator privileges are required for the launcher itself.
3. Launch Homelab Launcher from the Start menu or the optional desktop shortcut.
4. Existing SSH aliases appear automatically. To add your first system, open **Systeme verwalten → + System**, enter an alias, hostname or IP address, SSH username and port, then save and reload. Select **SSH verbinden** to connect.

**Deutsch:** Setup herunterladen, ausführen, Launcher starten. Unter **Systeme verwalten → + System** deine Verbindung anlegen und speichern. Vorhandene SSH-Aliase werden automatisch übernommen. Die Anwendungsoberfläche ist derzeit deutsch.

The installer and application are **not Authenticode-signed**. Windows may show an unknown-publisher or SmartScreen warning. Only download releases from this repository, and do not disable Windows security protections or bypass organization policies. Release assets include SHA-256 digests and a SHA256SUMS.txt file for checking download integrity; these hashes are not a publisher signature.

New releases must pass an automated Microsoft Defender Antivirus scan of the launcher EXE, installer and ZIP before publication. The build, scan results, signature database version and SHA-256 hashes are visible in [GitHub Actions](../../actions). A clean scan is not a guarantee of safety and does not establish SmartScreen reputation. If Defender identifies a file as malicious or potentially unwanted, do not run it; report the exact detection and affected release as described in [SECURITY.md](SECURITY.md).

## Requirements

- Windows 11 or a compatible Windows 10 installation with Windows Terminal.
- Windows PowerShell 5.1 and .NET Framework (normally provided with Windows).
- Windows Terminal ([Microsoft installation guide](https://learn.microsoft.com/windows/terminal/install)).
- OpenSSH **Client**, not Server ([Microsoft instructions](https://learn.microsoft.com/windows-server/administration/openssh/openssh_install_firstuse)).
- Working SSH access to the remote systems.

If OpenSSH Client is missing, search for **Optional features** in Windows Settings and install it. Installing this Windows component may require administrator privileges. If Windows Terminal is missing, install it from the Microsoft Store. The launcher reports missing components when you try to connect. The setup does not install additional services, change security settings or automatically install dependencies.

The launcher does not store passwords or private keys.

## Installation and updates

The recommended setup installs for the current Windows user into `%LOCALAPPDATA%\Programs\Homelab Launcher`, using the same location as previous versions. The existing settings in `%LOCALAPPDATA%\HomelabLauncher\devices.json` are retained.

**Portable alternative:** download the versioned HomelabLauncher-vX.Y.Z.zip from [Releases](../../releases), extract it to a writable folder and run HomelabLauncher.exe. The portable executable still uses the same local configuration directory; it does not put personal settings next to the executable.

To manually update an installation, close the launcher and run the latest Setup.exe. The installer will update the existing application; there is no need to uninstall or recreate your devices first.

For releases with built-in updates, use **Auf Updates prüfen**. The launcher checks the public GitHub release API directly over HTTPS. No GitHub account, CLI or token is required. The updater checks stable releases, asks before installing, validates the GitHub SHA-256 digest and executable version, replaces only the executable, and restarts the launcher. The previous executable is retained beside the current one as a `.bak` file; to roll back, close the launcher and copy that backup over the executable. Settings and open SSH sessions are not modified. The first upgrade from a release without this feature still requires manual installation. If Windows briefly denies restarting the updated executable, the updater retries for a limited time. If restarting fails, it attempts to restore the previous executable and reports the failed phase and native Windows error code. Do not disable Windows security protections to force an update.

## Uninstall

Open Windows **Settings → Apps → Installed apps**, find **Homelab Launcher**, and choose **Uninstall**. This removes the installed application, its shortcuts and updater-created executable backups. Personal settings and SSH files are deliberately preserved. For portable use, close the launcher and delete its extracted application folder.

If you also want to remove the launcher configuration, back up and delete `%LOCALAPPDATA%\HomelabLauncher` yourself. Do not delete your SSH directory; other SSH tools may rely on it.

## SSH configuration

The SSH configuration file is named `config`, without a file extension, and is located at `%USERPROFILE%\.ssh\config`. If it already exists, keep it and add your hosts. Otherwise, run:

```powershell
New-Item -ItemType Directory -Force "$env:USERPROFILE\.ssh"
notepad "$env:USERPROFILE\.ssh\config"
```

Confirm file creation if prompted. Example:

```sshconfig
Host my-server
    HostName 192.0.2.10
    User my-user
    # Port 22
    # IdentityFile ~/.ssh/id_ed25519
```

Replace the address and username with your actual connection details. The name following `Host` is the alias displayed in the launcher. Uncomment and configure the port or key file only if required. Save the file and test the connection with `ssh my-server`.

The launcher reads the configuration on every startup: added aliases appear and removed aliases disappear. It supports multiple names on a single `Host` line and included configuration files. Patterns such as `Host *` and exclusions such as `!server` do not create tiles. Conditional includes inside `Host` or `Match` blocks may produce a displayed list that differs from the effective SSH rules; SSH itself determines the connection behavior. The launcher does not modify existing SSH configuration. The SSH configuration shortcut can create an empty file on request if none exists. Launcher-managed connections are separate and do not require a matching SSH configuration entry.

## Customize hosts and actions

On first launch, `%LOCALAPPDATA%\HomelabLauncher\devices.json` is created with empty generic defaults. Your settings stay on your Windows computer.

The main window uses a compact, responsive tile layout. Resize it using the window edges or corners; it remembers the last normal window size when you close, reload or update the launcher. The preference is stored independently in `%LOCALAPPDATA%\HomelabLauncher\devices.window-state.json` (next to `devices.json`). Close the launcher and delete only that file to reset the window size. Device and SSH settings are unaffected.

Use **Systeme verwalten** to open the graphical configuration manager:

- Change the launcher title and subtitle.
- Add a new system with an alias, hostname or IP address, optional SSH username, port (default 22), and optional path to an SSH key file.
- Edit display names, tab colors, APT buttons, visibility, and individual remote actions using the device editor.
- Remove launcher-managed systems, or hide and restore aliases discovered in your existing SSH configuration. Existing SSH files are never deleted or rewritten.
- Save and reload. The previous configuration is backed up as `devices.json.bak`; unsaved changes can be cancelled.

New launcher-managed systems are stored in the local JSON, not in OpenSSH's config. The launcher passes explicit connection options to OpenSSH while retaining its normal host-key verification. The alias is not automatically usable by typing `ssh alias` outside the launcher. Use **SSH-Konfiguration** if you want to maintain global SSH aliases separately. Use **JSON bearbeiten** for advanced raw JSON editing.

Example with two hosts:

```json
{
  "title": "Homelab Launcher",
  "subtitle": "SSH sessions",
  "devices": [
    {
      "name": "My Server",
      "alias": "my-server",
      "color": "#3B82F6",
      "apt": true,
      "actions": [
        { "label": "System status", "command": "uptime" }
      ]
    },
    {
      "name": "My Router",
      "alias": "my-router",
      "color": "#22C55E",
      "apt": false,
      "actions": []
    }
  ]
}
```

- `name` is the display name; `alias` must match the SSH `Host` name.
- `color` sets the Windows Terminal tab color in `#RRGGBB` format.
- `apt: true` displays the **APT update** button. If false or omitted, the button is hidden. Enable it only on suitable Debian or Ubuntu systems.
- `actions` defines additional buttons. `label` is the button caption and `command` is the command executed on the remote host. An empty or omitted list adds no buttons.

- `hidden: true` hides a system from the main window without removing its settings.
- Optional `connection` makes the system launcher-managed; provide `host`, optional `user`, `port` (default 22), and optional `identityFile` path. Never put passwords or key contents into JSON.

Save valid JSON and restart the launcher. New SSH aliases without a JSON entry initially display only the SSH button. Add an entry to customize their names, colors, or options. Removing a JSON customization for an existing SSH alias restores the default tile. Hide the alias in the manager to remove it from the dashboard without modifying SSH. Removing a launcher-managed entry deletes that local connection.

New installations ship with an empty list of device customizations. Existing concrete SSH aliases appear automatically. Enable APT and configure additional actions locally as needed.

**APT update** runs `sudo apt update && apt list --upgradable` and then opens an interactive shell on the remote host. The terminal prompts for the sudo password if required. Other actions display their output in the terminal and leave the local terminal tab open afterward. Only configure commands whose effects you understand, and never include passwords or private keys in actions.

## Troubleshooting

- **No tiles:** Check that `%USERPROFILE%\.ssh\config` contains concrete `Host` entries, then restart the launcher.
- **Connection fails:** Test `ssh my-server` directly in the terminal. Check networking, address, username, port, and key as applicable.
- **APT button missing:** Check the alias and `"apt": true` in `devices.json`, then restart. Not every system uses APT.
- **JSON error on startup:** Check commas, quotation marks, and brackets. Back up the file before editing it.

## Build from source

Run `Build.ps1` with Windows PowerShell 5.1. The executable is written to `dist\HomelabLauncher.exe`. To build the optional installer, install Inno Setup 6 and run `Build-Setup.ps1` after building the launcher. GitHub Actions builds and tests both the portable application and the installer before publishing releases. End users do not need Inno Setup.

## Privacy and license

Device customizations, launcher-managed connection details and SSH configuration are local to the current Windows user. The launcher does not send them to GitHub. Checking for updates makes an anonymous HTTPS request to GitHub, which receives normal connection metadata (such as your IP address). Never commit local settings or SSH files. Distributable builds embed only the empty, generic device defaults.

Released under the [MIT License](LICENSE).
