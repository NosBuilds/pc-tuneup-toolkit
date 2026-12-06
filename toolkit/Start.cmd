@echo off
setlocal
title PC Tune-up Toolkit
rem ================================================================
rem  PC Tune-up Toolkit launcher. Double-click this file.
rem  1) Opens the window version (Toolkit\Gui.ps1) with
rem     "-ExecutionPolicy Bypass" for THIS PowerShell process only.
rem     The PC's own policy is never changed.
rem  2) Starts as a standard user. In the window, Restart as admin
rem     asks Windows once (official Run as administrator). If you
rem     say No, the toolkit stays open in limited mode.
rem  3) If the window version can't start, the text menu opens instead.
rem     (Start-TextMode.cmd always opens the text menu.)
rem ================================================================

cd /d "%~dp0"
rem Always use 64-bit Windows PowerShell 5.1 on 64-bit Windows
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"

echo Opening the PC Tune-up Toolkit window...
"%PS%" -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0Toolkit\Gui.ps1"
if errorlevel 2 (
    echo.
    echo The window version could not start, so here is the text version.
    echo.
    "%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Toolkit\Main.ps1"
    echo.
    pause
)
exit /b
