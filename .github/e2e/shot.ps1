param([string]$Path)
. "$PSScriptRoot\ui.ps1"
CloseRunnerPopups | Out-Null
Shot $Path
