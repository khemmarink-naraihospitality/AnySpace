; Combined candidate: verified branded V3 Health client plus monitoring enrollment.
; Native installer retains the established installation path and service flow.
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
Source: "AnySpace_V.3-native-install.exe"; DestDir: "{app}"; Flags: deleteafterinstall
Source: "Collect-EndpointInventory.ps1"; DestDir: "{app}"; Flags: deleteafterinstall
Source: "Run-EndpointInventory.ps1"; DestDir: "{app}"; Flags: deleteafterinstall
Source: "Setup-EndpointMonitoring.ps1"; DestDir: "{app}"; Flags: deleteafterinstall
Source: "Uninstall-EndpointMonitoring.ps1"; DestDir: "{app}"; Flags: deleteafterinstall

[Code]
function MonitoringError(Code: Integer): String;
begin
  case Code of
    2: Result := 'Enrollment was cancelled. No new monitoring enrollment was completed.';
    10: Result := 'Windows PowerShell is not running in 64-bit mode.';
    11: Result := 'Effective Windows PowerShell execution policy is Restricted. Ask IT to review; setup does not change policy.';
    12: Result := 'Effective Windows PowerShell execution policy is AllSigned. These scripts require approved signing before installation.';
    21: Result := 'Monitoring requires elevated 64-bit Windows PowerShell 5.1.';
    22: Result := 'The configured enrollment API URL is invalid.';
    23: Result := 'The monitoring enrollment window could not be initialized.';
    24: Result := 'Monitoring directory, file prerequisites or existing enrollment failed security checks.';
    25: Result := 'Monitoring files could not be copied into the protected directory.';
    26: Result := 'The enrollment service rejected the request or could not be reached.';
    27: Result := 'The device enrollment configuration could not be protected or saved.';
    28: Result := 'The monitoring scheduled task could not be registered or started.';
    29: Result := 'Updating the existing monitoring enrollment failed. Contact IT.';
  else
    Result := 'PowerShell could not complete monitoring. Review execution policy, application control and Windows event logs with IT.';
  end;
  Result := Result + ' (Status ' + IntToStr(Code) + ')';
end;

procedure CheckExit(Code: Integer);
begin
  if Code <> 0 then
    RaiseException(MonitoringError(Code));
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  RemoteSetup, MonitorSetup, Params, PowerShell: String;
  ResultCode: Integer;
begin
  if CurStep <> ssPostInstall then Exit;
  RemoteSetup := ExpandConstant('{app}\AnySpace_V.3-native-install.exe');
  if CompareText(GetSHA256OfFile(RemoteSetup), '69027bc12ff8ef0897abe94408226e6c27af3844e4c51404f47052a0c26a674d') <> 0 then
    RaiseException('Remote desktop setup failed integrity check.');

  PowerShell := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe');
  if not FileExists(PowerShell) then
    RaiseException('64-bit Windows PowerShell was not found.');
  { Read-only policy inspection. Never set or bypass effective execution policy. }
  Params := '-NoLogo -NoProfile -NonInteractive -Command "if (-not [Environment]::Is64BitProcess) { exit 10 }; $p=Get-ExecutionPolicy; if ($p -eq ''Restricted'') { exit 11 }; if ($p -eq ''AllSigned'') { exit 12 }; exit 0"';
  if not Exec(PowerShell, Params, '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
    RaiseException('Unable to inspect Windows PowerShell execution policy.');
  CheckExit(ResultCode);

  MonitorSetup := ExpandConstant('{app}\Setup-EndpointMonitoring.ps1');
  Params := '-NoLogo -NoProfile -STA -File "' + MonitorSetup + '" -ApiBaseUri "https://one.nhgspace.com/api/anyspace"';
  { Verify Windows can actually load the monitoring script under its existing policy before installing the native client. }
  if not Exec(PowerShell, Params + ' -PreflightOnly', '', SW_SHOWMINNOACTIVE, ewWaitUntilTerminated, ResultCode) then
    RaiseException('Unable to start monitoring preflight.');
  CheckExit(ResultCode);

  if not ExecAsOriginalUser(RemoteSetup, '', '', SW_SHOWNORMAL, ewWaitUntilTerminated, ResultCode) then
    RaiseException('Unable to open the verified AnySpace V3 native installer.');
  if ResultCode <> 0 then
    RaiseException('The AnySpace V3 native installer returned an error (Status ' + IntToStr(ResultCode) + ').');
  if MsgBox('Confirm that the AnySpace V3 remote desktop installation completed. Continue to enroll this endpoint for monitoring?', mbConfirmation, MB_YESNO) <> IDYES then
    RaiseException('Endpoint monitoring setup was cancelled.');
  if not Exec(PowerShell, Params, '', SW_SHOWNORMAL, ewWaitUntilTerminated, ResultCode) then
    RaiseException('Unable to start endpoint enrollment.');
  CheckExit(ResultCode);
end;
