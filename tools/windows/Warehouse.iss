; Inno Setup 6.3+. Keep the AppId stable across all Warehouse updates.
[Setup]
AppId=Oyudent.Warehouse
AppName=Oyudent Warehouse
AppVersion={#WarehouseVersion}
AppPublisher=Oyudent
VersionInfoVersion={#WarehouseFileVersion}
VersionInfoCompany=Oyudent
VersionInfoDescription=Oyudent Warehouse Setup
OutputBaseFilename=Oyudent-Warehouse-{#WarehouseVersion}-Setup-x64
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
DefaultDirName={localappdata}\Programs\Oyudent Warehouse
DisableDirPage=yes
DisableProgramGroupPage=yes
UninstallDisplayName=Oyudent Warehouse
UninstallDisplayIcon={app}\OyudentWarehouse.exe
WizardStyle=modern
Compression=lzma2/normal
SolidCompression=yes
CloseApplications=no
RestartApplications=no
SetupMutex=Local\OyudentWarehouseSetup

; Only install files from the same clean staging tree as the portable build.
; Saved accounts, drafts, preferences and AI models live outside {app}.
[Files]
Source: "{#WarehouseSource}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{userprograms}\Oyudent Warehouse"; Filename: "{app}\OyudentWarehouse.exe"; WorkingDir: "{app}"
Name: "{userdesktop}\Oyudent Warehouse"; Filename: "{app}\OyudentWarehouse.exe"; WorkingDir: "{app}"

[Run]
Filename: "{app}\OyudentWarehouse.exe"; WorkingDir: "{app}"; Description: "{cm:LaunchProgram,Oyudent Warehouse}"; Flags: nowait postinstall skipifsilent
Filename: "{app}\OyudentWarehouse.exe"; WorkingDir: "{app}"; Flags: nowait; Check: RelaunchAfterUpdate

[Code]
function OpenForWait(Access: Cardinal; InheritHandle: Boolean; ProcessId: Cardinal): THandle;
  external 'OpenProcess@kernel32.dll stdcall';
function WaitForExit(Handle: THandle; Milliseconds: Cardinal): Cardinal;
  external 'WaitForSingleObject@kernel32.dll stdcall';
function ReleaseHandle(Handle: THandle): Boolean;
  external 'CloseHandle@kernel32.dll stdcall';

function RelaunchAfterUpdate: Boolean;
begin
  Result := WizardSilent and (ExpandConstant('{param:RELAUNCH|0}') = '1');
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Installed, Incoming: Int64;
  PreviousPid: Integer;
  Handle: THandle;
begin
  Result := '';
  if GetPackedVersion(ExpandConstant('{app}\OyudentWarehouse.exe'), Installed) and
      StrToVersion('{#WarehouseFileVersion}', Incoming) and
      (ComparePackedVersion(Installed, Incoming) > 0) then
  begin
    Result := 'A newer version of Oyudent Warehouse is already installed.';
    Exit;
  end;

  { An in-app update first gives Warehouse time to save and exit naturally.
    Request SYNCHRONIZE only. The process may have already exited. }
  PreviousPid := StrToIntDef(ExpandConstant('{param:WAITPID|0}'), 0);
  if PreviousPid <= 0 then Exit;
  Handle := OpenForWait($00100000, False, PreviousPid);
  if Handle = 0 then Exit;
  try
    if WaitForExit(Handle, 60000) <> 0 then
      Result := 'Close Oyudent Warehouse, then try the update again.';
  finally
    ReleaseHandle(Handle);
  end;
end;
