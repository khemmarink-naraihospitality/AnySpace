#requires -Version 5.1
#requires -RunAsAdministrator
[CmdletBinding()]
param(
    [Parameter(Mandatory)][uri]$ApiBaseUri
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if (-not [Environment]::Is64BitProcess -or $env:OS -ne 'Windows_NT') { throw 'Use 64-bit Windows PowerShell.' }
if ($ApiBaseUri.Scheme -ne 'https' -or $ApiBaseUri.UserInfo -or $ApiBaseUri.Query -or $ApiBaseUri.Fragment) { throw 'Use the approved HTTPS AnySpace API base URL.' }
$base = $ApiBaseUri.AbsoluteUri.TrimEnd('/')
$root = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'AnySpaceEndpoint'
$taskName = 'AnySpace Endpoint Inventory'
# Enrollment is local, visible, and opt-in; no credentials stored in the repository.
if (Test-Path -LiteralPath $root) { throw 'Endpoint monitoring is already installed or the directory exists. Ask IT to check the existing installation.' }
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Security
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
$dir=Get-Item -LiteralPath $root -Force
if(($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'Unsafe monitoring directory.'}
$acl=Get-Acl -LiteralPath $root
$trusted=@('S-1-5-18','S-1-5-32-544')
if($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trusted -or -not $acl.AreAccessRulesProtected){throw 'Unsafe monitoring directory owner or ACL.'}
foreach($access in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])){
    if($access.IdentityReference.Value -notin $trusted){throw 'Unexpected monitoring directory access.'}
}
try {
    foreach($name in @('Collect-EndpointInventory.ps1','Run-EndpointInventory.ps1','Uninstall-EndpointMonitoring.ps1')){
        $source=Join-Path $PSScriptRoot $name
        if(-not (Test-Path -LiteralPath $source -PathType Leaf)){throw "Missing setup file: $name"}
        Copy-Item -LiteralPath $source -Destination (Join-Path $root $name) -ErrorAction Stop
    }
    $reg=Invoke-RestMethod -Method Post -Uri "$base/enroll" -Headers @{Authorization=('Bearer '+$enrollmentCode)} -ContentType 'application/json' -Body (@{property_name=$property}|ConvertTo-Json -Compress) -TimeoutSec 30 -MaximumRedirection 0
    $enrollmentCode=''
    $tokenBytes=[Text.Encoding]::UTF8.GetBytes([string]$reg.token)
    $entropy=[Text.Encoding]::UTF8.GetBytes('AnySpace Endpoint Token v1')
    try{
        $protected=[Security.Cryptography.ProtectedData]::Protect($tokenBytes,$entropy,[Security.Cryptography.DataProtectionScope]::LocalMachine)
        $cfg=@{device_id=([guid]$reg.device_id).ToString();property_name=[string]$reg.property_name;report_uri="$base/report";token_dpapi=[Convert]::ToBase64String($protected)}
        $cfg|ConvertTo-Json -Compress|Set-Content -LiteralPath (Join-Path $root 'config.json') -Encoding UTF8
    }finally{[Array]::Clear($tokenBytes,0,$tokenBytes.Length);$reg=$null}
    # Use existing Windows policy; do not bypass or alter execution policy or antivirus.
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
    [void][Windows.Forms.MessageBox]::Show('Monitoring setup did not complete. Do not deploy it further. Ask IT to review the local installation and enrollment.','AnySpace')
    throw
}
