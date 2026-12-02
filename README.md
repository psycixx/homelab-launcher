# Homelab Launcher

A small native Windows PowerShell/WPF launcher for the SSH aliases in your local OpenSSH configuration. It opens named, color-coded Windows Terminal tabs and deliberately contains no host addresses, usernames, keys, or passwords.

## Requirements

- Windows PowerShell 5.1 or later
- [Windows Terminal](https://aka.ms/terminal)
- OpenSSH Client and an SSH configuration at `%USERPROFILE%\\.ssh\\config`

The following aliases must be present: `vps`, `debian`, `pizero2`, `truenas`, `ha`, `orangepi`, and `openwrt`.

## Start

Run the launcher from PowerShell:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\\Launcher.ps1
```

No connection is made while the window loads. A tab is opened only after you select an action.

## Actions

- **SSH** opens an interactive SSH session.
- **APT update** runs `sudo apt update && apt list --upgradable` on VPS, Debian-VM, Pizero2, or OrangePi. The terminal allocates a TTY, so sudo can prompt normally.
- **APT all** opens four terminal tabs immediately; their package checks run in parallel.
- Pizero2 exposes its Pi-hole version; Home Assistant exposes core logs; OpenWRT exposes system logs.

Tabs remain open after a command finishes so that output, errors, and a shell session stay visible.

## Configuration

Edit `devices.json` to add or change a device. Each device requires a display `name`, an SSH `alias`, and a six-digit `color`. Set `apt` to `true` only for hosts where the APT command is appropriate. Optional `actions` are executed on the remote host after SSH connects.

Treat `devices.json` as executable configuration: use only commands you trust. Keep credentials and key files in your local SSH configuration; `.gitignore` excludes common local secret files.

## Safety notes

This project intentionally does not store secrets and does not automate password entry. Test changes with a non-production alias first, and review custom remote commands before saving them.
