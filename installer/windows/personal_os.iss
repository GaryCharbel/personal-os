; Inno Setup script for the Windows installer. Built by scripts/package.sh:
;   ISCC /DAppVersion=0.1.0 /DSourceDir=<Release folder> /DOutputDir=<dist>
;        /DOutputName=PersonalOS-0.1.0-windows-x64-setup installer\windows\personal_os.iss
;
; Installs per user (no administrator prompt) into %LOCALAPPDATA%\Programs.
; Uninstalling removes the program and its sign-in entry but never the user's
; data in %APPDATA%\com.garycharbel\personal_os.

#ifndef AppVersion
  #error AppVersion is required (/DAppVersion=x.y.z)
#endif
#ifndef SourceDir
  #error SourceDir is required (the flutter build windows Release folder)
#endif
#ifndef OutputDir
  #define OutputDir "dist"
#endif
#ifndef OutputName
  #define OutputName "PersonalOS-" + AppVersion + "-windows-x64-setup"
#endif

[Setup]
; Never change AppId: it identifies this app for upgrades and uninstall.
AppId={{42128C68-1A4F-4083-A748-1CA1C4A73A5A}
AppName=Personal OS
AppVersion={#AppVersion}
AppVerName=Personal OS {#AppVersion}
AppPublisher=GaryCharbel
AppCopyright=Copyright (C) 2026 GaryCharbel
DefaultDirName={autopf}\Personal OS
DefaultGroupName=Personal OS
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
OutputBaseFilename={#OutputName}
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\personal_os.exe
UninstallDisplayName=Personal OS
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; The licence as information: nothing to accept (LicenseFile would ask), and
; silent installs skip the page.
InfoBeforeFile=..\..\LICENSE
; Close a running copy (it may be in the tray) before replacing its files.
CloseApplications=force
RestartApplications=no

[Messages]
; The page with InfoBeforeFile. Above the text Inno adds its own "When you are
; ready to continue with Setup, click Next." (InfoBeforeClickLabel).
WizardInfoBefore=Licence
InfoBeforeLabel=Personal OS is free under the MIT License. There is nothing to accept.

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Personal OS"; Filename: "{app}\personal_os.exe"
Name: "{autodesktop}\Personal OS"; Filename: "{app}\personal_os.exe"; Tasks: desktopicon

[Registry]
; "Launch at sign-in" (Settings → System) writes this value. Remove it on
; uninstall so Windows doesn't try to start a program that's gone. ValueType
; none means the installer itself never creates it.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueName: "PersonalOS"; ValueType: none; Flags: uninsdeletevalue

[Run]
Filename: "{app}\personal_os.exe"; Description: "{cm:LaunchProgram,Personal OS}"; Flags: nowait postinstall skipifsilent
