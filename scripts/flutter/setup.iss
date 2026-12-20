; Build using windows.ps1. StageDir contains only this build's runtime.
#ifndef StageDir
  #error StageDir must be supplied by windows.ps1
#endif
#ifndef ProductVersion
  #error ProductVersion must be supplied by windows.ps1
#endif

[Setup]
AppId=app.messagebridge.desktop
AppName=消息桥
AppVersion={#ProductVersion}
AppPublisher=MessageBridge
VersionInfoVersion={#ProductVersion}.0
AppMutex=app.messagebridge.desktop.running
DefaultDirName={localappdata}\Programs\MessageBridge
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible and not arm64
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
DisableProgramGroupPage=yes
DisableDirPage=auto
UsePreviousAppDir=yes
UninstallDisplayIcon={app}\message_bridge.exe
CloseApplications=yes
RestartApplications=no
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"; GroupDescription: "其他选项"

[InstallDelete]
; A credential-free update must not keep a previous trial's application key.
Type: files; Name: "{app}\MessageBridge\Application.json"

[Files]
Source: "{#StageDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\消息桥"; Filename: "{app}\message_bridge.exe"; WorkingDir: "{app}"; AppUserModelID: "消息桥"
Name: "{autodesktop}\消息桥"; Filename: "{app}\message_bridge.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\message_bridge.exe"; Description: "启动消息桥"; Flags: nowait postinstall skipifsilent

[Code]
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usPostUninstall then
  begin
    RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', 'app.messagebridge.desktop');
    RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run', 'app.messagebridge.desktop');
  end;
end;
