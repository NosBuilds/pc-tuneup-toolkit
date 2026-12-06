@echo off
setlocal
title PC Tune-up Toolkit - Undo
rem ================================================================
rem  PC Tune-up Toolkit UNDO. Double-click to revert recorded changes.
rem  1) Re-launches itself as administrator (Windows will ask - click Yes)
rem  2) Runs Toolkit\Undo.ps1 with "-ExecutionPolicy Bypass" for THIS
rem     PowerShell process only. The PC's own policy is never changed.
rem ================================================================

rem fltmc only works as admin, so it is a quick "am I admin?" test
fltmc >nul 2>&1
if errorlevel 1 (
    echo Asking Windows for administrator rights... click Yes.
    set "PCTK_UNDO_SELF=%~f0"
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "try { Start-Process -FilePath $env:PCTK_UNDO_SELF -Verb RunAs -ErrorAction Stop } catch { Write-Host 'Admin rights were not given. Nothing was changed.'; Start-Sleep -Seconds 6 }"
    exit /b
)

cd /d "%~dp0"
rem Always use 64-bit Windows PowerShell 5.1 on 64-bit Windows
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"

"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Toolkit\Undo.ps1"
echo.
pause
