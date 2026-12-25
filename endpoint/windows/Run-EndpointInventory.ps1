#requires -Version 5.1
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'AnySpaceEndpoint'
$config = Get-Content -LiteralPath (Join-Path $root 'config.json') -Raw | ConvertFrom-Json
Add-Type -AssemblyName System.Security
$secret = [Convert]::FromBase64String([string]$config.token_dpapi)
$entropy = [Text.Encoding]::UTF8.GetBytes('AnySpace Endpoint Token v1')
$raw = [Security.Cryptography.ProtectedData]::Unprotect($secret,$entropy,[Security.Cryptography.DataProtectionScope]::LocalMachine)
try {
    $env:ANYSPACE_DEVICE_TOKEN = [Text.Encoding]::UTF8.GetString($raw)
    & (Join-Path $root 'Collect-EndpointInventory.ps1') -DeviceId ([string]$config.device_id) -ReportUri ([uri]$config.report_uri)
} finally {
    Remove-Item Env:ANYSPACE_DEVICE_TOKEN -ErrorAction SilentlyContinue
    [Array]::Clear($raw,0,$raw.Length)
}
