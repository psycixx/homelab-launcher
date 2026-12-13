# Homelab Launcher

Homelab Launcher displays SSH hosts as tiles and opens connections in Windows Terminal. Discover existing SSH aliases or manage additional connections directly in the launcher.

## Requirements

- Windows Terminal
- Windows PowerShell 5.1
- Windows OpenSSH client (check with `ssh -V`)
- Working SSH access to each host

The launcher does not store passwords or private keys.

## Installation and updates

Download the latest setup ZIP from the [Releases](../../releases), extract all files, and run `Install.cmd`. The launcher will appear in the Windows Start menu and can be pinned to the taskbar.

Alternatively, run `HomelabLauncher.exe` directly without installing it.

To update an installation, close the launcher, extract the new ZIP, and run `Install.cmd` again. The application is installed in `%LOCALAPPDATA%\Programs\Homelab Launcher`. Your settings are preserved.

For releases with built-in updates, use **Auf Updates prüfen**. The launcher checks the public GitHub release API directly over HTTPS. No GitHub account, CLI or token is required. The updater checks stable releases, asks before installing, validates the GitHub SHA-256 digest and executable version, replaces only the executable, and restarts the launcher. The previous executable is retained beside the current one as a `.bak` file; to roll back, close the launcher and copy that backup over the executable. Settings and open SSH sessions are not modified. The first upgrade from a release without this feature still requires manual installation. If Windows briefly denies restarting the updated executable, the updater retries for a limited time. If restarting fails, it attempts to restore the previous executable and reports the failed phase and native Windows error code. Do not disable Windows security protections to force an update.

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

Run `Build.ps1` with Windows PowerShell 5.1. The resulting executable is located at `dist\HomelabLauncher.exe` and contains the launcher and initial device settings.

## Privacy and license

Device customizations, launcher-managed connection details and SSH configuration are local to the current Windows user. The launcher does not send them to GitHub. Checking for updates makes an anonymous HTTPS request to GitHub, which receives normal connection metadata (such as your IP address). Never commit local settings or SSH files. Distributable builds embed only the empty, generic device defaults.

Released under the [MIT License](LICENSE).
