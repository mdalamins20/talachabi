; Talachabi Windows Native Installer (Inno Setup 6)
; Provides a classic Next -> Next -> Install wizard with Desktop shortcut,
; Windows Auto-Run (startup) toggle, Add/Remove Programs integration, and
; seamless in-app upgrade support (/CLOSEAPPLICATIONS /RESTARTAPPLICATIONS).

#ifndef MyAppVersion
  #define MyAppVersion "2026.12.10"
#endif
#ifndef MyBuildNumber
  #define MyBuildNumber "14"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\..\..\out_windows"
#endif
#ifndef OutputBase
  #define OutputBase "Talachabi-windows-x64-setup"
#endif

[Setup]
AppId={{7B6E8E4A-2D4D-4F36-9B93-3B19D49A6E21}
AppName=Talachabi
AppVersion={#MyAppVersion} (Build {#MyBuildNumber})
AppVerName=Talachabi v{#MyAppVersion}
AppPublisher=Muhammad Al-amin
AppPublisherURL=https://talachabi-vault-2026.web.app
AppSupportURL=https://github.com/mdalamins20/talachabi/issues
AppUpdatesURL=https://github.com/mdalamins20/talachabi/releases
DefaultDirName={autopf}\Talachabi
DefaultGroupName=Talachabi
DisableProgramGroupPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBase}
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\talachabi.exe
UninstallDisplayName=Talachabi
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=yes
LicenseFile=..\..\..\..\LICENSE

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
Name: "autostart"; Description: "Launch Talachabi automatically when Windows starts"; GroupDescription: "Startup options:"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Talachabi"; Filename: "{app}\talachabi.exe"
Name: "{autodesktop}\Talachabi"; Filename: "{app}\talachabi.exe"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "Talachabi"; ValueData: """{app}\talachabi.exe"""; Flags: uninsdeletevalue; Tasks: autostart

[Run]
Filename: "{app}\talachabi.exe"; Description: "{cm:LaunchProgram,Talachabi}"; Flags: nowait postinstall skipifsilent
