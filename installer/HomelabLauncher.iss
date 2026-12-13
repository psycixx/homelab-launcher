#ifndef AppVersion
  #error AppVersion must be supplied by Build-Setup.ps1
#endif

[Setup]
AppId=HomelabLauncher.psycixx
AppName=Homelab Launcher
AppVersion={#AppVersion}
AppPublisher=psycixx
AppPublisherURL=https://github.com/psycixx/homelab-launcher
AppSupportURL=https://github.com/psycixx/homelab-launcher/issues
AppUpdatesURL=https://github.com/psycixx/homelab-launcher/releases/latest
DefaultDirName={localappdata}\Programs\Homelab Launcher
DefaultGroupName=Homelab Launcher
DisableDirPage=yes
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
MinVersion=10.0.17763
CloseApplications=yes
RestartApplications=no
SetupIconFile=..\assets\launcher.ico
UninstallDisplayIcon={app}\HomelabLauncher.exe
OutputDir=..\dist
OutputBaseFilename=HomelabLauncher-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
VersionInfoCompany=psycixx
VersionInfoDescription=Homelab Launcher Setup
VersionInfoProductName=Homelab Launcher
VersionInfoVersion={#AppVersion}

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "german"; MessagesFile: "compiler:Languages\German.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "..\dist\HomelabLauncher.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\README.md"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{userprograms}\Homelab Launcher"; Filename: "{app}\HomelabLauncher.exe"; WorkingDir: "{app}"
Name: "{userdesktop}\Homelab Launcher"; Filename: "{app}\HomelabLauncher.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\HomelabLauncher.exe"; Description: "{cm:LaunchProgram,Homelab Launcher}"; Flags: nowait postinstall skipifsilent

; Remove only updater-created executable backups. Never touch devices.json,
; the user's .ssh directory, or any other user configuration.
[UninstallDelete]
Type: files; Name: "{app}\HomelabLauncher.exe.previous-*.bak"
