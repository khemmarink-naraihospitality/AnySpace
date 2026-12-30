# Tries the monitoring program on a throwaway Windows machine, by its own windows and the real Task
# Scheduler, against stand_in.py. Uses the TESTAPI build only. Part: fresh, new, upgrade, chrome or windows.
param([string]$Part,[string]$New,[string]$Old,[string]$Installer,[string]$Out)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,System.Windows.Forms,System.Drawing
Add-Type -Namespace Win -Name Api -MemberDefinition '[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h,uint m,IntPtr w,IntPtr l); [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr h,uint m,IntPtr w,string l);'
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$heard=Join-Path $Out 'heard.jsonl'; $orderFile=Join-Path $Out 'order.json'
$root=Join-Path $env:ProgramData 'AnySpaceEndpoint'; $exe=Join-Path $root 'AnySpaceEndpoint.exe'
$inventory='AnySpace Endpoint Inventory'; $commands='AnySpace Endpoint Commands'
$script:bad=0
function Check([string]$what,$true_,[string]$more='') { if($true_){Write-Host "ok   $what $more"}else{$script:bad++;Write-Host "BAD  $what $more"} }
function Picture([string]$name) {
  $b=[Windows.Forms.SystemInformation]::VirtualScreen; $i=New-Object Drawing.Bitmap $b.Width,$b.Height
  $g=[Drawing.Graphics]::FromImage($i); $g.CopyFromScreen($b.Location,[Drawing.Point]::Empty,$b.Size); $i.Save((Join-Path $Out "$name.png")); $g.Dispose(); $i.Dispose()
}
$auto=[Windows.Automation.AutomationElement]; $down=[Windows.Automation.TreeScope]::Descendants
function Is($property,$value) { New-Object Windows.Automation.PropertyCondition($property,$value) }
function Window([string]$title,[int]$seconds=90) {
  for($i=0;$i -lt $seconds*2;$i++) {
    $w=$auto::RootElement.FindFirst([Windows.Automation.TreeScope]::Children,(Is $auto::NameProperty $title))
    # A question that belongs to another window hangs under that one.
    if(-not $w) { $w=$auto::RootElement.FindAll([Windows.Automation.TreeScope]::Children,[Windows.Automation.Condition]::TrueCondition) | ForEach-Object { $_.FindFirst([Windows.Automation.TreeScope]::Children,(New-Object Windows.Automation.AndCondition((Is $auto::NameProperty $title),(Is $auto::ClassNameProperty '#32770')))) } | Where-Object { $_ } | Select-Object -First 1 }
    if($w){return $w}; Start-Sleep -Milliseconds 500
  }
  Picture 'no-window'; throw "No window called '$title'"
}
function Press($window,[string]$button) {
  for($i=0;$i -lt 60;$i++) {
    # The buttons of Windows' own message boxes come as plain windows of class Button, with no way to invoke them: those are clicked.
    $b=$window.FindAll($down,[Windows.Automation.Condition]::TrueCondition) | Where-Object { $_.Current.Name -like $button -and ($_.Current.ClassName -eq 'Button' -or $_.Current.ControlType -eq [Windows.Automation.ControlType]::Button) } | Select-Object -First 1
    if($b -and $b.Current.IsEnabled) {
      $way=$null
      if($b.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$way)) { $way.Invoke() } else { [Win.Api]::PostMessage([IntPtr]$b.Current.NativeWindowHandle,0xF5,[IntPtr]::Zero,[IntPtr]::Zero) | Out-Null }
      return
    }
    Start-Sleep -Milliseconds 500
  }
  Picture 'no-button'; Write-Host "       in it: $(($window.FindAll($down,[Windows.Automation.Condition]::TrueCondition) | ForEach-Object { $_.Current.ClassName+'='+$_.Current.Name }) -join '; ')"; throw "No button '$button' to press"
}
function Words($window) { ($window.FindAll($down,[Windows.Automation.Condition]::TrueCondition) | ForEach-Object { $_.Current.Name }) -join ' ' }
function Heard([string]$path) { if(Test-Path $heard){ Get-Content $heard | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { $_.path -eq $path } } }
function Enroll([string]$program,[string]$name,[string]$title='AnySpace V.4 - Endpoint monitoring',$started=$null) {
  $p=$started; if(-not $p) { $p=Start-Process $program '--setup' -PassThru; $null=$p.Handle }
  $w=Window $title
  $edit=$w.FindFirst($down,(Is $auto::ControlTypeProperty ([Windows.Automation.ControlType]::Edit))); 
  # Not by keyboard: a test machine may show Windows' own first-run screens over everything.
  [Win.Api]::SendMessage([IntPtr]$edit.Current.NativeWindowHandle,0xC,[IntPtr]::Zero,'C'*43) | Out-Null; Press $w 'Load properties'; Start-Sleep 2; Picture "$name-form"
  $said=Words $w; Press $w 'Enroll*install monitoring'
  $m=Window 'AnySpace'; Picture "$name-done"; Press $m '*OK'; $p.WaitForExit(30000) | Out-Null
  Check "$name`: enrolled through its own window" ($p.ExitCode -eq 0) "exit $($p.ExitCode)"
  return $said
}
function Installed([string]$name) {
  foreach($t in @(@($inventory,'--report','PT15M'),@($commands,'--commands','PT5M'))) {
    $k=Get-ScheduledTask -TaskName $t[0] -ErrorAction SilentlyContinue
    Check "$name`: task '$($t[0])'" ($k -and $k.Actions.Count -eq 1 -and $k.Actions[0].Execute -eq $exe -and $k.Actions[0].Arguments -eq $t[1] -and $k.Principal.UserId -eq 'SYSTEM' -and $k.Triggers[0].Repetition.Interval -eq $t[2]) "$($k.Actions[0].Arguments) $($k.Triggers[0].Repetition.Interval) $($k.Principal.UserId)"
  }
  $who=(Get-Acl $root).Access.IdentityReference.Value | Sort-Object -Unique
  Check "$name`: only administrators and Windows itself may touch its folder" (($who -join ',') -eq 'BUILTIN\Administrators,NT AUTHORITY\SYSTEM') ($who -join ',')
}
# Gives an order, lets the scheduler run the task, and waits for how it ended.
function Order([string]$action,$minutes,[int]$seconds=60) {
  $id=[guid]::NewGuid().ToString(); [IO.File]::WriteAllText($orderFile,(@{id=$id;action=$action;warn_minutes=$minutes}|ConvertTo-Json -Compress))
  $began=Get-Date; Start-ScheduledTask -TaskName $commands
  while(((Get-Date)-$began).TotalSeconds -lt $seconds) {
    $all=@(Heard '/agent/progress' | Where-Object { $_.body.id -eq $id }); $end=$all | Where-Object { $_.body.status -ne 'running' } | Select-Object -Last 1
    if($end) { $all | ForEach-Object { Write-Host "       $($_.body.status): $($_.body.message)" }; for($i=0;$i -lt 60 -and (Get-ScheduledTask $commands).State -eq 'Running';$i++){Start-Sleep 1}; return $end.body }
    Start-Sleep 1
  }
  Heard '/agent/progress' | Where-Object { $_.body.id -eq $id } | ForEach-Object { Write-Host "       $($_.body.status): $($_.body.message)" }
  Write-Host "       no end within $seconds s; task: $((Get-ScheduledTask $commands).State), last result $((Get-ScheduledTaskInfo $commands).LastTaskResult)"; return $null
}
# Calls off a restart or shutdown that is under way. 0 when there was one.
function CallOff() { cmd /c "shutdown /a >nul 2>nul"; return $LASTEXITCODE }
function Idle() { for($i=0;$i -lt 90 -and (Get-ScheduledTask $commands).State -eq 'Running';$i++){Start-Sleep 1} }

$server=Start-Process python -ArgumentList "`"$(Join-Path $PSScriptRoot 'stand_in.py')`" `"$Out`"" -PassThru -WindowStyle Hidden; Start-Sleep 2
try {
  if($Part -eq 'upgrade') {
    # A computer with both parts already, the remote desktop one from our download page.
    $folder="$env:ProgramFiles\AnySpace"; $code="$folder\data\app.so"; $older=Join-Path $env:TEMP 'AnySpace_V.2.exe'
    Invoke-WebRequest -UseBasicParsing https://nhgspace.com/download/AnySpace_V.2.exe -OutFile $older; Start-Process $older --silent-install
    for($i=0;$i -lt 120 -and -not ((Test-Path $code) -and (Get-Service AnySpace -ErrorAction SilentlyContinue).Status -eq 'Running');$i++){Start-Sleep 1}
    function RemoteId() { Start-Process "$folder\AnySpace.exe" '--get-id' -RedirectStandardOutput "$Out\id.txt" -Wait -WindowStyle Hidden; ([IO.File]::ReadAllText("$Out\id.txt") -replace '\D') }
    Start-Sleep 15; $id=RemoteId; $codeBefore=(Get-FileHash $code).Hash; Check 'an older remote desktop is there' ($id.Length -ge 6) "after $i s, an id of $($id.Length) digits"
    Enroll $Old '3.0' 'AnySpace V.3 - Endpoint monitoring' | Out-Null
    Check '3.0 has no commands task' (-not (Get-ScheduledTask $commands -ErrorAction SilentlyContinue))
    $before=[IO.File]::ReadAllText((Join-Path $root 'config.json'))
    $p=Start-Process $Installer '/SILENT' -PassThru; $null=$p.Handle
    $q=Window 'AnySpace V.4'; Picture 'upgrade-question'; $said=Words $q; Press $q '*Yes'
    $m=Window 'AnySpace'; Press $m '*OK'; $q=Window 'Setup'; Picture 'upgrade-remote'; $asked=Words $q; Press $q '*Yes'; $t=Measure-Command { $p.WaitForExit(240000) | Out-Null }
    Check 'upgrade: the installer ends well' ($p.ExitCode -eq 0) "exit $($p.ExitCode)"
    Check 'upgrade: it asks before it touches the remote desktop' ($asked -match 'cut off') $asked
    for($i=0;$i -lt 60 -and (Get-Service AnySpace -ErrorAction SilentlyContinue).Status -ne 'Running';$i++){Start-Sleep 1}
    Check 'upgrade: a newer remote desktop, running' ((Get-FileHash $code).Hash -ne $codeBefore -and (Get-Service AnySpace).Status -eq 'Running') ("{0:n0} s, and {1} s more until its service ran" -f $t.TotalSeconds,$i)
    Start-Sleep 10; Check 'upgrade: and still the same id' ((RemoteId) -eq $id)
    Check 'upgrade: it says what IT will be able to do' ($said -match 'restart or shut down this computer') $said
    Check 'upgrade: same hotel, same computer, same key' ([IO.File]::ReadAllText((Join-Path $root 'config.json')) -eq $before)
    Installed 'upgrade'; Idle
    $r=Order 'nonsense' $null; Check 'upgrade: takes orders' ($r.status -eq 'failed' -and $r.message -match 'does not know') $r.message
    # Once more over itself, as the next version will be.
    $p=Start-Process $New '--setup' -PassThru; $null=$p.Handle; Press (Window 'AnySpace V.4') '*Yes'; Press (Window 'AnySpace') '*OK'; $p.WaitForExit(30000)|Out-Null; Check 'again over itself' ($p.ExitCode -eq 0) "exit $($p.ExitCode)"; Installed 'again'
    $p=Start-Process $Installer '/SILENT' -PassThru; $null=$p.Handle; Press (Window 'AnySpace V.4') '*Yes'; Press (Window 'AnySpace') '*OK'; $p.WaitForExit(30000)|Out-Null; Check 'the installer once more: nothing more to ask' ($p.ExitCode -eq 0) "exit $($p.ExitCode)"
  } elseif($Part -eq 'new') {
    # A computer with neither: the installer opens the remote desktop's own window first. That one is only closed here.
    $p=Start-Process $Installer '/SILENT' -PassThru; $null=$p.Handle; $w=$null
    for($i=0;$i -lt 240 -and -not $w;$i++) { Start-Sleep -Milliseconds 500; $w=$auto::RootElement.FindAll([Windows.Automation.TreeScope]::Children,[Windows.Automation.Condition]::TrueCondition) | Where-Object { $_.Current.Name -like 'AnySpace*' -and $_.Current.ProcessId -ne $p.Id -and (Get-Process -Id $_.Current.ProcessId).ProcessName -notlike '*.tmp' } | Select-Object -First 1 }
    Start-Sleep 5; Picture 'new-remote'; Check 'a new computer gets the remote desktop program first' ([bool]$w) "$($w.Current.Name) [$((Get-Process -Id $w.Current.ProcessId).ProcessName)]"
    [Win.Api]::PostMessage([IntPtr]$w.Current.NativeWindowHandle,0x10,[IntPtr]::Zero,[IntPtr]::Zero) | Out-Null
    Press (Window 'Setup') '*Yes'; Enroll $null 'new' -started $p | Out-Null; Installed 'new'
  } else {
    $said=Enroll $New 'fresh'
    Check 'the window says what IT can do from outside' ($said -match 'restart or shut down this computer' -and $said -notmatch 'Does not execute')
    Installed 'fresh'; Idle
  }
  if($Part -eq 'fresh') {
    for($i=0;$i -lt 300 -and -not (Heard '/report');$i++){Start-Sleep 1}
    $r=(Heard '/report' | Select-Object -Last 1).body; Check 'its report has the two new facts' ($r.last_boot_at -and $null -ne $r.restart_needed) "$($r.last_boot_at) $($r.restart_needed) errors: $($r.errors -join ',')"
    Check 'it says which version it is' ((Heard '/agent/next' | Select-Object -Last 1).body.agent_version -eq '4.0.0')
    $t=Measure-Command { $p=Start-Process $exe '--commands' -PassThru -Wait }; Check 'asking when there is nothing: quick' ($p.ExitCode -eq 0 -and $t.TotalSeconds -lt 15) ("{0:n1} s, {1:n1} s of processor" -f $t.TotalSeconds,$p.TotalProcessorTime.TotalSeconds)
    $r=Order 'run_script' $null; Check 'an unknown order is refused' ($r.status -eq 'failed' -and $r.message -match 'does not know') $r.message
    foreach($a in @(@('restart',10,'/r','restarts'),@('shutdown',5,'/s','shuts down'))) {
      $r=Order $a[0] $a[1]; Check "$($a[0]): Windows accepted" ($r.status -eq 'done' -and $r.message -match "$($a[3]) in $($a[1]) minutes") $r.message
      Start-Sleep 4; Picture $a[0]; $again=Order 'restart' 1; Check '... and a second one is refused meanwhile' ($again.status -eq 'failed' -and $again.message -match 'already under way') $again.message
      Check "$($a[0]): it was really under way (stopped here)" ((CallOff) -eq 0)
      $e=Get-WinEvent -FilterHashtable @{LogName='System';Id=1074} -MaxEvents 1 -ErrorAction SilentlyContinue; Check '... with the notice to whoever is using it' ($e.Message -match 'NHG IT: this computer will') (($e.Message -split "`n" | Where-Object {$_ -match 'Comment'}) -join '').Trim()
    }
    # An answer that makes no sense does nothing.
    [IO.File]::WriteAllText($orderFile,'{"id":"not-an-id","action":"restart","warn_minutes":1}'); $p=Start-Process $exe '--commands' -PassThru -Wait; Check 'a senseless answer: nothing done' ($p.ExitCode -eq 30 -and (CallOff) -ne 0) "exit $($p.ExitCode)"
    Stop-Process $server -Force; $p=Start-Process $exe '--commands' -PassThru -Wait; Check 'no server: nothing done' ($p.ExitCode -eq 30) "exit $($p.ExitCode)"
  }
  if($Part -eq 'chrome') {
    $key='HKLM:\SOFTWARE\WOW6432Node\Google\Update\Clients\{8A69D345-D564-463C-AFF1-A69D9E530F96}'; $now=(Get-ItemProperty $key).pv; Write-Host "Chrome here: $now"
    $r=Order 'update_chrome' $null 300; Check 'with updates switched off by a policy it says it failed' ($r.status -eq 'failed') $r.message
    # GitHub's machines keep Chrome from updating; an ordinary computer does not.
    Remove-Item 'HKLM:\SOFTWARE\Policies\Google\Update' -Recurse -Force -ErrorAction SilentlyContinue; Get-NetFirewallRule -DisplayName '*GoogleUpdate*' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    Get-Service | Where-Object { $_.Name -match '^(gupdate|gupdatem|GoogleUpdater)' } | ForEach-Object { Write-Host "service $($_.Name) $($_.StartType)"; Set-Service $_.Name -StartupType Manual }
    $r=Order 'update_chrome' $null 900; Check 'an ordinary computer' ($r.status -eq 'done') $r.message
    foreach($i in 1..4) { # more than once: how the updater answers at the end varies
      Set-ItemProperty $key pv '120.0.6099.71'; $r=Order 'update_chrome' $null 900; $after=(Get-ItemProperty $key).pv
      Check "an old Chrome is brought up to date ($i)" ($r.status -eq 'done' -and [version]$after -ge [version]$now -and $r.message -match 'installed, it was 120') "$($r.message) registry: $after file: $((Get-Item "$env:ProgramFiles\Google\Chrome\Application\chrome.exe").VersionInfo.ProductVersion)"
    }
    $r=Order 'update_chrome' $null 300; Check 'and then it is the newest' ($r.status -eq 'done' -and $r.message -match 'is the newest version') $r.message
  }
  if($Part -eq 'windows') {
    foreach($s in 'wuauserv','UsoSvc','bits','cryptsvc') { Set-Service $s -StartupType Manual -ErrorAction SilentlyContinue }; Start-Service wuauserv
    $r=Order 'update_windows' $null 2700; Check 'Windows update to the end' ($r.status -eq 'done' -and ($r.message -match '^Installed 1 update' -or $r.message -match '^Nothing to install')) "$($r.message) restart needed: $($r.restart_needed)"
    if($r.message -match '^Installed') { $h=(New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher().QueryHistory(0,20); $ours=0..($h.Count-1) | ForEach-Object { $h.Item($_) } | Where-Object { $_.ClientApplicationID -eq 'AnySpace Endpoint' } | Select-Object -First 1; Check "Windows' own history has it" ($ours -and $ours.ResultCode -in 2,3) "$($ours.Title) result $($ours.ResultCode)"; Check 'a new report followed' ([bool](Heard '/report' | Where-Object { $_.at -gt (Heard '/agent/progress' | Select-Object -First 1).at })) }
  }
} catch { $script:bad++; Write-Host "BAD  $($_.Exception.Message) at line $($_.InvocationInfo.ScriptLineNumber)"; Picture 'stopped' }
finally { Stop-Process $server -Force -ErrorAction SilentlyContinue; CallOff | Out-Null }
Write-Host "BAD: $script:bad"; exit [int]($script:bad -gt 0)
