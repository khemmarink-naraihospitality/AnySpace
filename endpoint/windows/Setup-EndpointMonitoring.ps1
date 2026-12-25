#requires -Version 5.1
#requires -RunAsAdministrator
[CmdletBinding()]
param(
    [Parameter(Mandatory)][uri]$ApiBaseUri,
    [switch]$PreflightOnly
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
# A fixed status code is the only diagnostic emitted; do not print API responses, tokens,
# enrollment codes, local accounts or arbitrary exception messages.
$stage=21
trap {
    Write-Host ('AnySpace monitoring failed at stage ' + $stage)
    exit $stage
}
if (-not [Environment]::Is64BitProcess -or $env:OS -ne 'Windows_NT') { throw 'Use 64-bit Windows PowerShell.' }
$stage=22
if ($ApiBaseUri.Scheme -ne 'https' -or $ApiBaseUri.UserInfo -or $ApiBaseUri.Query -or $ApiBaseUri.Fragment) { throw 'Use the approved HTTPS AnySpace API base URL.' }
$base = $ApiBaseUri.AbsoluteUri.TrimEnd('/')
$root = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'AnySpaceEndpoint'
$taskName = 'AnySpace Endpoint Inventory'
$stage=23
# Enrollment is local, visible, and opt-in; no credentials stored in the repository.
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Security
$trusted=@('S-1-5-18','S-1-5-32-544')
$monitorFiles=@('Collect-EndpointInventory.ps1','Run-EndpointInventory.ps1','Uninstall-EndpointMonitoring.ps1')
function Assert-ProtectedDirectory {
    $dir=Get-Item -LiteralPath $root -Force
    if(($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'Unsafe monitoring directory.'}
    $acl=Get-Acl -LiteralPath $root
    if($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trusted -or -not $acl.AreAccessRulesProtected){throw 'Unsafe monitoring directory owner or ACL.'}
    foreach($access in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])){
        if($access.IdentityReference.Value -notin $trusted){throw 'Unexpected monitoring directory access.'}
    }
}
$stage=24
foreach($name in $monitorFiles){
    if(-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $name) -PathType Leaf)){throw 'Missing required monitoring file.'}
}
if($PreflightOnly){
    if(Test-Path -LiteralPath $root){Assert-ProtectedDirectory}
    Write-Host 'AnySpace monitoring preflight passed; no files changed, tasks run or network requests made.'
    exit 0
}
if (Test-Path -LiteralPath $root) {
    Assert-ProtectedDirectory
    $configPath=Join-Path $root 'config.json'
    foreach($name in @('config.json')+$monitorFiles){
        $item=Get-Item -LiteralPath (Join-Path $root $name) -Force
        if(($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'Unsafe installed file.'}
    }
    $cfg=Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
    if([string]$cfg.report_uri -ne "$base/report" -or -not $cfg.token_dpapi -or -not $cfg.device_id){throw 'Existing enrollment is invalid. Contact IT.'}
    $task=Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
    if(-not $task){throw 'Existing monitoring task is missing. Contact IT before upgrading.'}
    $stage=29
    $answer=[Windows.Forms.MessageBox]::Show("Keep the existing Property (" + [string]$cfg.property_name + ") and update monitoring files?",'AnySpace V.3','YesNo','Question')
    if($answer -ne [Windows.Forms.DialogResult]::Yes){exit 2}
    $backup=Join-Path $root ("backup-"+[guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($backup)
    foreach($name in $monitorFiles){
        Copy-Item -LiteralPath (Join-Path $root $name) -Destination (Join-Path $backup $name)
    }
    $wasRunning=$task.State -eq 'Running'
    if($wasRunning){Stop-ScheduledTask -TaskName $taskName}
    try{
        foreach($name in $monitorFiles){
            Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination (Join-Path $root $name) -Force
        }
        Start-ScheduledTask -TaskName $taskName
        [void][Windows.Forms.MessageBox]::Show('Monitoring files updated. Existing enrollment was preserved. Check the first report in the console.','AnySpace')
    }catch{
        foreach($name in $monitorFiles){
            Copy-Item -LiteralPath (Join-Path $backup $name) -Destination (Join-Path $root $name) -Force
        }
        if($wasRunning){Start-ScheduledTask -TaskName $taskName}
        throw
    }
    return
}
$stage=23
$form = New-Object Windows.Forms.Form
$form.Text = 'AnySpace V.3 - Endpoint monitoring'
$form.Size = New-Object Drawing.Size(540,300)
$form.StartPosition = 'CenterScreen'
$label = New-Object Windows.Forms.Label
$label.Text = 'Enter the one-time enrollment code issued by your IT administrator.'
$label.SetBounds(18,18,490,36)
$form.Controls.Add($label)
$code=New-Object Windows.Forms.TextBox
$code.UseSystemPasswordChar=$true; $code.SetBounds(18,60,370,28); $form.Controls.Add($code)
$load=New-Object Windows.Forms.Button
$load.Text='Load properties'; $load.SetBounds(395,58,112,30); $form.Controls.Add($load)
$drop=New-Object Windows.Forms.ComboBox
$drop.DropDownStyle='DropDownList'; $drop.SetBounds(18,105,489,28); $form.Controls.Add($drop)
$info=New-Object Windows.Forms.Label
$info.Text='The monitoring agent reports hardware, software, OS updates, security status, IP addresses and local account names. It does not execute remote commands.'
$info.SetBounds(18,144,490,48);$form.Controls.Add($info)
$install=New-Object Windows.Forms.Button
$install.Text='Enroll & install monitoring';$install.SetBounds(260,205,247,35);$install.Enabled=$false;$form.Controls.Add($install)
$cancel=New-Object Windows.Forms.Button
$cancel.Text='Cancel';$cancel.SetBounds(18,205,120,35);$cancel.DialogResult='Cancel';$form.Controls.Add($cancel)
$form.CancelButton=$cancel
$loadedCode=''
$code.Add_TextChanged({ $drop.Items.Clear();$install.Enabled=$false })
$load.Add_Click({
    try {
        $drop.Items.Clear(); $install.Enabled=$false
        $res=Invoke-RestMethod -Method Post -Uri "$base/enrollment-options" -Headers @{Authorization=('Bearer '+$code.Text.Trim())} -TimeoutSec 20 -MaximumRedirection 0
        foreach($p in $res.properties){ [void]$drop.Items.Add([string]$p) }
        if($drop.Items.Count -gt 0){$drop.SelectedIndex=0;$install.Enabled=$true}
    } catch { [void][Windows.Forms.MessageBox]::Show('Unable to verify enrollment code. Ask IT to issue a valid code.','AnySpace') }
})
$install.Add_Click({ if($drop.SelectedItem){$form.DialogResult='OK';$form.Close()} })
if($form.ShowDialog() -ne 'OK'){ $form.Dispose(); exit 2 }
$property=[string]$drop.SelectedItem
$enrollmentCode=$code.Text.Trim()
$form.Dispose()
$stage=24
# Create protected destination before copying anything; never write into a directory supplied by the user.
$sec=New-Object Security.AccessControl.DirectorySecurity
$sec.SetAccessRuleProtection($true,$false)
$sec.SetOwner([Security.Principal.SecurityIdentifier]'S-1-5-32-544')
foreach($sid in @('S-1-5-18','S-1-5-32-544')){
    $rule=New-Object Security.AccessControl.FileSystemAccessRule(
        ([Security.Principal.SecurityIdentifier]$sid),'FullControl','ContainerInherit,ObjectInherit','None','Allow')
    $sec.AddAccessRule($rule)
}
if(Test-Path -LiteralPath $root){throw 'Monitoring directory already exists.'}
[void][IO.Directory]::CreateDirectory($root,$sec)
Assert-ProtectedDirectory
try {
    $stage=25
    foreach($name in $monitorFiles){
        $source=Join-Path $PSScriptRoot $name
        if(-not (Test-Path -LiteralPath $source -PathType Leaf)){throw "Missing setup file: $name"}
        Copy-Item -LiteralPath $source -Destination (Join-Path $root $name) -ErrorAction Stop
    }
    $stage=26
    $reg=Invoke-RestMethod -Method Post -Uri "$base/enroll" -Headers @{Authorization=('Bearer '+$enrollmentCode)} -ContentType 'application/json' -Body (@{property_name=$property}|ConvertTo-Json -Compress) -TimeoutSec 30 -MaximumRedirection 0
    $enrollmentCode=''
    $stage=27
    $tokenBytes=[Text.Encoding]::UTF8.GetBytes([string]$reg.token)
    $entropy=[Text.Encoding]::UTF8.GetBytes('AnySpace Endpoint Token v1')
    try{
        $protected=[Security.Cryptography.ProtectedData]::Protect($tokenBytes,$entropy,[Security.Cryptography.DataProtectionScope]::LocalMachine)
        $cfg=@{device_id=([guid]$reg.device_id).ToString();property_name=[string]$reg.property_name;report_uri="$base/report";token_dpapi=[Convert]::ToBase64String($protected)}
        $cfg|ConvertTo-Json -Compress|Set-Content -LiteralPath (Join-Path $root 'config.json') -Encoding UTF8
    }finally{[Array]::Clear($tokenBytes,0,$tokenBytes.Length);$reg=$null}
    # Use existing Windows policy; do not bypass or alter execution policy or antivirus.
    $stage=28
    $ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $arg='-NoProfile -NonInteractive -File "'+(Join-Path $root 'Run-EndpointInventory.ps1')+'"'
    $action=New-ScheduledTaskAction -Execute $ps -Argument $arg
    $trigger=New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 15)
    $principal=New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings=New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 12) -StartWhenAvailable
    if(Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue){throw 'Monitoring scheduled task already exists.'}
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'AnySpace V.3 inventory and patch compliance reporting (read-only).' | Out-Null
    Start-ScheduledTask -TaskName $taskName
    [void][Windows.Forms.MessageBox]::Show('Monitoring setup is installed. Check the first successful report in the console before deploying another device.','AnySpace')
} catch {
    # Do not delete pre-existing files or tasks; the newly provisioned device can be revoked from the console.
    throw
}
