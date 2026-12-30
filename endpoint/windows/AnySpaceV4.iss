; AnySpace V.3.1 for Windows: the verified V3 remote desktop client plus the monitoring program that
; also takes the four commands of NHG OneSpace > AnySpace > Actions. A computer that has both only gets the new monitoring program.
#ifndef Pack
  #define Pack "lzma2"
#endif
[Setup]
AppName=AnySpace V.3.1
AppVersion=3.1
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
OutputBaseFilename={#Name}
Compression={#Pack}
SolidCompression=yes
WizardStyle=modern

[Files]
Source: "AnySpace_V.3-native-install.exe"; DestDir: "{app}"; Flags: deleteafterinstall
Source: "{#Monitor}"; DestName: "AnySpaceEndpoint.exe"; DestDir: "{app}"; Flags: deleteafterinstall

[Code]
function MonitoringError(Code: Integer): String;
begin
  case Code of
    2: Result := 'Enrollment was cancelled. No new monitoring enrollment was completed.';
    21: Result := 'Monitoring requires elevated 64-bit Windows.';
    22: Result := 'The configured enrollment API URL is invalid.';
    23: Result := 'The monitoring enrollment window could not be initialized.';
    24: Result := 'Monitoring directory, file prerequisites or existing enrollment failed security checks.';
    25: Result := 'Monitoring files could not be copied into the protected directory.';
    26: Result := 'The enrollment service rejected the request or could not be reached.';
    27: Result := 'The device enrollment configuration could not be protected or saved.';
    28: Result := 'The monitoring scheduled task could not be registered or started.';
    29: Result := 'Updating the existing monitoring enrollment failed. Contact IT.';
    40: Result := 'Windows Task Scheduler service connection failed. Ask IT to review Task Scheduler service and access.';
    41: Result := 'Unable to determine whether the AnySpace monitoring task exists. Ask IT to review Task Scheduler access.';
    42: Result := 'Monitoring directory is inaccessible, not a directory, or is a reparse point. No changes made.';
    43: Result := 'Monitoring directory ownership or protected permissions are not approved. No changes made.';
    44: Result := 'AnySpace is carrying out an order from IT on this computer, such as a Windows update. Try again when it has finished. No changes made.';
    45: Result := 'Existing enrollment configuration is invalid or inaccessible. No changes made.';
    46: Result := 'Existing device credential could not be validated. No changes made.';
    47: Result := 'Existing monitoring task does not match the approved enrollment task. No changes made.';
    48: Result := 'A monitoring task exists but its enrollment configuration is missing. Ask IT to review. No changes made.';
    49: Result := 'Incomplete monitoring artifacts cannot be safely moved aside. Ask IT to review. No changes made.';
    50: Result := 'Monitoring preflight returned an unexpected error. Ask IT to review.';
  else
    Result := 'Native monitoring could not complete. Review Windows application-control policy and Windows event logs with IT.';
  end;
  Result := Result + ' (Status ' + IntToStr(Code) + ')';
end;

procedure CheckExit(Code: Integer);
begin
  if Code <> 0 then
    RaiseException(MonitoringError(Code));
end;

function HasMonitoring(): Boolean;
begin
  Result := FileExists(ExpandConstant('{commonappdata}\AnySpaceEndpoint\config.json'));
end;

function HasRemoteDesktop(): Boolean;
begin
  Result := RegKeyExists(HKLM64, 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\AnySpace') or
    RegKeyExists(HKLM32, 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\AnySpace');
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  RemoteSetup, MonitorSetup: String;
  ResultCode: Integer;
  WithRemote: Boolean;
begin
  if CurStep <> ssPostInstall then Exit;
  RemoteSetup := ExpandConstant('{app}\AnySpace_V.3-native-install.exe');
  if CompareText(GetSHA256OfFile(RemoteSetup), '69027bc12ff8ef0897abe94408226e6c27af3844e4c51404f47052a0c26a674d') <> 0 then
    RaiseException('Remote desktop setup failed integrity check.');

  MonitorSetup := ExpandConstant('{app}\AnySpaceEndpoint.exe');
  if CompareText(GetSHA256OfFile(MonitorSetup), '{#MonitorSha}') <> 0 then
    RaiseException('Native monitoring setup failed integrity check.');
  { A compiled Windows application respects the machine's app-control policy. No scripts are executed. }
  if not Exec(MonitorSetup, '--preflight', '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
    RaiseException('Unable to start the compiled monitoring application. Review Windows application-control policy with IT.');
  CheckExit(ResultCode);

  { A computer that is monitored already is only being updated: leave its remote desktop alone, and
    where it has none ask before installing it. }
  WithRemote := True;
  if HasMonitoring() then
    WithRemote := (not HasRemoteDesktop()) and
      (MsgBox('The AnySpace remote desktop program is not installed on this computer. Install it as well?', mbConfirmation, MB_YESNO) = IDYES);
  if WithRemote then
  begin
    if not ExecAsOriginalUser(RemoteSetup, '', '', SW_SHOWNORMAL, ewWaitUntilTerminated, ResultCode) then
      RaiseException('Unable to open the verified AnySpace V3 native installer.');
    if ResultCode <> 0 then
      RaiseException('The AnySpace V3 native installer returned an error (Status ' + IntToStr(ResultCode) + ').');
    if MsgBox('Confirm that the AnySpace V3 remote desktop installation completed. Continue to enroll this endpoint for monitoring?', mbConfirmation, MB_YESNO) <> IDYES then
      RaiseException('Endpoint monitoring setup was cancelled.');
  end;
  if not Exec(MonitorSetup, '--setup', '', SW_SHOWNORMAL, ewWaitUntilTerminated, ResultCode) then
    RaiseException('Unable to start endpoint enrollment.');
  CheckExit(ResultCode);
end;
