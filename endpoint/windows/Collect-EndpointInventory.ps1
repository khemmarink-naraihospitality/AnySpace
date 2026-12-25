#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F-]{36}$')][string]$DeviceId,
    [string]$OutputPath,
    [uri]$ReportUri
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Windows only.' }
$DeviceId = ([guid]$DeviceId).ToString()
$errors = [Collections.Generic.List[string]]::new()
function Read-Section([string]$Name,[scriptblock]$Read) {
    try { & $Read } catch { $errors.Add($Name); return $null }
}
$os = Read-Section 'os' { Get-CimInstance Win32_OperatingSystem | Select-Object -First 1 Caption,Version,BuildNumber,OSArchitecture }
$computer = Read-Section 'hardware' { Get-CimInstance Win32_ComputerSystem | Select-Object -First 1 Manufacturer,Model,TotalPhysicalMemory,NumberOfLogicalProcessors }
$disk = Read-Section 'disks' {
    @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | ForEach-Object {
        [ordered]@{drive=[string]$_.DeviceID; size_bytes=[long]$_.Size; free_bytes=[long]$_.FreeSpace}
    })
}
$software = Read-Section 'software' {
    $paths = @('HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')
    $apps = foreach ($path in $paths) {
        Get-ItemProperty -Path $path -ErrorAction SilentlyContinue | Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName } | ForEach-Object {
            $v = $_.PSObject.Properties['DisplayVersion']; $pub = $_.PSObject.Properties['Publisher']
            [ordered]@{name=[string]$_.DisplayName; version=if($v){[string]$v.Value}else{''}; publisher=if($pub){[string]$pub.Value}else{''}}
        }
    }
    @($apps | Sort-Object { $_.name },{ $_.version } -Unique | Select-Object -First 1500)
}
$defender = Read-Section 'defender' {
    $d=Get-MpComputerStatus
    [ordered]@{enabled=[bool]$d.AntivirusEnabled; realtime=[bool]$d.RealTimeProtectionEnabled; signature_age_days=[int]$d.AntivirusSignatureAge}
}
$firewall = Read-Section 'firewall' {
    @(Get-NetFirewallProfile | ForEach-Object { [ordered]@{name=[string]$_.Name; enabled=[string]$_.Enabled} })
}
$addresses = Read-Section 'network' {
    @(Get-NetIPAddress -AddressFamily IPv4 | Where-Object {
        $_.IPAddress -ne '127.0.0.1' -and $_.IPAddress -notlike '169.254.*' -and $_.AddressState -eq 'Preferred'
    } | Sort-Object InterfaceIndex, IPAddress | ForEach-Object { [string]$_.IPAddress } | Select-Object -Unique -First 32)
}
$av = Read-Section 'antivirus' {
    @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct | ForEach-Object { [string]$_.displayName })
}
$localUsers = Read-Section 'local_users' {
    $adminSids = @(Get-LocalGroupMember -SID ([Security.Principal.SecurityIdentifier]'S-1-5-32-544') | ForEach-Object { [string]$_.SID })
    @(Get-LocalUser | ForEach-Object {
        [ordered]@{name=[string]$_.Name; enabled=[bool]$_.Enabled; administrator=($adminSids -contains [string]$_.SID)}
    } | Select-Object -First 500)
}
$updates = Read-Section 'patches' {
    $session = New-Object -ComObject Microsoft.Update.Session
    $searcher = $session.CreateUpdateSearcher()
    $result = $searcher.Search("IsInstalled=0 and IsHidden=0 and Type='Software'")
    if ($result.ResultCode -ne 2) { throw 'Update scan did not succeed.' }
    $entries = for ($i = 0; $i -lt [Math]::Min(500,$result.Updates.Count); $i++) {
        $u=$result.Updates.Item($i)
        [ordered]@{title=[string]$u.Title; kb=@($u.KBArticleIDs | ForEach-Object { [string]$_ }); severity=[string]$u.MsrcSeverity}
    }
    [ordered]@{missing_count=[int]$result.Updates.Count; missing=@($entries)}
}
$report = [ordered]@{
    schema_version=1; device_id=$DeviceId; collected_at=[DateTime]::UtcNow.ToString('o')
    hostname=[Environment]::MachineName; ip_addresses=if($null -eq $addresses){$null}else{@($addresses)}
    os=$os; hardware=$computer; disks=if($null -eq $disk){$null}else{@($disk)}
    software=if($null -eq $software){$null}else{@($software)}
    defender=$defender; firewall=if($null -eq $firewall){$null}else{@($firewall)}
    antivirus=if($null -eq $av){$null}else{@($av)}; local_users=if($null -eq $localUsers){$null}else{@($localUsers)}
    patches=$updates; errors=@($errors)
}
$json=$report | ConvertTo-Json -Depth 8 -Compress
if ($OutputPath) { Set-Content -LiteralPath $OutputPath -Value $json -Encoding UTF8 }
if ($ReportUri) {
    if ($ReportUri.Scheme -ne 'https' -or $ReportUri.UserInfo -or $ReportUri.Query -or $ReportUri.Fragment) { throw 'Use an explicit HTTPS report URL with no credentials, query or fragment.' }
    if (-not $env:ANYSPACE_DEVICE_TOKEN) { throw 'Set the per-device token using a protected process environment.' }
    Invoke-RestMethod -Uri $ReportUri -Method Post -ContentType 'application/json' -Headers @{ Authorization = ('Bearer '+$env:ANYSPACE_DEVICE_TOKEN) } -Body ([Text.Encoding]::UTF8.GetBytes($json)) -TimeoutSec 30 -MaximumRedirection 0 | Out-Null
}
if (-not $ReportUri -and -not $OutputPath) { $json }
