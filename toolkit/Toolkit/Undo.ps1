# Undo.ps1 - standalone undo, started by Undo.cmd (already elevated).
$ErrorActionPreference = 'Continue'
$lib = Join-Path $PSScriptRoot 'lib'
. (Join-Path $lib 'Common.ps1')
. (Join-Path $lib 'Health.ps1')
. (Join-Path $lib 'Browser.ps1')
. (Join-Path $lib 'Report.ps1')
. (Join-Path $lib 'Cleanup.ps1')   # Set-NicPowerSnapshot (network adapter undo)
. (Join-Path $lib 'Space.ps1')
. (Join-Path $lib 'Gaming.ps1')
. (Join-Path $lib 'GamingCheck.ps1')
. (Join-Path $lib 'SystemSafety.ps1')   # Fast Startup and restore point undo (2.0.0)
. (Join-Path $lib 'Upkeep.ps1')   # USB selective suspend undo (2.2.0)
. (Join-Path $lib 'Support.ps1')   # WinRE enable undo (2.3.0)
. (Join-Path $lib 'Maint.ps1')    # SMBv1 and Memory Diagnostic schedule undo (2.4.0)
. (Join-Path $lib 'UndoLib.ps1')
. (Join-Path $lib 'Visit.ps1')

if (-not (Test-IsAdmin)) { Write-Bad 'Not running as administrator. Please use Undo.cmd.'; Wait-Key; exit 1 }
Initialize-Toolkit $PSScriptRoot
Invoke-Undo
Wait-Key
