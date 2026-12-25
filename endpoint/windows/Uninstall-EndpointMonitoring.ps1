#requires -Version 5.1
#requires -RunAsAdministrator
[CmdletBinding(SupportsShouldProcess,ConfirmImpact='High')]
param()
$ErrorActionPreference='Stop'
$taskName='AnySpace Endpoint Inventory'
if($PSCmdlet.ShouldProcess($taskName,'Stop and remove monitoring scheduled task')){
    $task=Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
    if($task){Stop-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue;Unregister-ScheduledTask -TaskName $taskName -Confirm:$false}
}
Write-Output 'Monitoring task removed. The AnySpace remote desktop installation is unchanged. Ask IT to revoke this device in the console and remove the protected monitoring configuration after review.'
