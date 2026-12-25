; Candidate Windows setup. It intentionally delegates remote desktop installation to the verified V2 installer,
; leaving its existing installation path and service flow intact.
[Setup]
AppName=AnySpace V.3
AppVersion=3.0
AppPublisher=AnySpace
DefaultDirName={autopf}\AnySpace V3 Setup
DisableDirPage=yes
DisableProgramGroupPage=yes
UsePreviousAppDir=no
CreateUninstallRegKey=no
Uninstallable=no
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=output
OutputBaseFilename=AnySpace_V.3-install
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Files]
Source: "AnySpace_V2-install.exe"; DestDir: "{app}"; Flags: deleteafterinstall
Source: "Collect-EndpointInventory.ps1"; DestDir: "{app}"; Flags: deleteafterinstall
Source: "Run-EndpointInventory.ps1"; DestDir: "{app}"; Flags: deleteafterinstall
Source: "Setup-EndpointMonitoring.ps1"; DestDir: "{app}"; Flags: deleteafterinstall
Source: "Uninstall-EndpointMonitoring.ps1"; DestDir: "{app}"; Flags: deleteafterinstall

[Code]
procedure CurStepChanged(CurStep: TSetupStep);
var
  RemoteSetup, MonitorSetup, Params: String;
  ResultCode: Integer;
begin
  if CurStep <> ssPostInstall then Exit;
  RemoteSetup := ExpandConstant('{app}\AnySpace_V2-install.exe');
  if CompareText(GetSHA256OfFile(RemoteSetup), '7231aa7fbd50eedd6792382d807c8d13c08f026c86ca09382cb10d410804e0f7') <> 0 then
    RaiseException('Remote desktop setup failed integrity check.');
  if not ExecAsOriginalUser(RemoteSetup, '', '', SW_SHOWNORMAL, ewWaitUntilTerminated, ResultCode) then
    RaiseException('Unable to open the existing AnySpace installer.');
  if ResultCode <> 0 then
    RaiseException('The existing AnySpace installer returned an error.');
  if MsgBox('Confirm that the original AnySpace remote desktop installation completed. Continue to enroll this endpoint for monitoring?', mbConfirmation, MB_YESNO) <> IDYES then
    RaiseException('Endpoint monitoring setup was cancelled.');
  MonitorSetup := ExpandConstant('{app}\Setup-EndpointMonitoring.ps1');
  Params := '-NoProfile -File "' + MonitorSetup + '" -ApiBaseUri "https://one.nhgspace.com/api/anyspace"';
  if not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'), Params, '', SW_SHOWNORMAL, ewWaitUntilTerminated, ResultCode) then
    RaiseException('Unable to start endpoint enrollment.');
  if ResultCode <> 0 then
    RaiseException('Monitoring setup did not complete. Check the Windows execution policy and enrollment with your IT administrator.');
end;
