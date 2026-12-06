@echo off
setlocal
title PC Tune-up Toolkit (text mode)
rem ================================================================
rem  PC Tune-up Toolkit - TEXT MODE (numbered menu). Use this if the
rem  window version (Start.cmd) doesn't open on a PC.
rem  1) Runs Toolkit\Main.ps1 with "-ExecutionPolicy Bypass" for THIS
rem     PowerShell process only. The PC's own policy is never changed.
rem  2) Starts as a standard user. Type A at the menu to Restart as admin
rem     (Windows will ask once). If you say No, the menu stays open in
rem     limited mode.
rem ================================================================

cd /d "%~dp0"
rem Always use 64-bit Windows PowerShell 5.1 on 64-bit Windows
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"

"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Toolkit\Main.ps1"
echo.
pause
