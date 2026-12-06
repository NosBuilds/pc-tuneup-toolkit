# Building the launcher (`PC Tune-up Toolkit.exe`)

The launcher is a small C# program (`Launcher.cs`). It starts `Toolkit\Gui.ps1` with the Windows PowerShell
that is already on the PC (`powershell.exe`, no console window). If the window version cannot start, it opens the
text menu (`Toolkit\Main.ps1`) in a normal console instead. It runs as the current user (`asInvoker`); it never
asks for admin by itself. All paths are relative to the .exe, so it works from any folder or drive.

## Compile

You do not need to download anything. Windows ships the C# compiler (`csc.exe`) with .NET Framework 4.x.
From a Command Prompt, in this folder (`src\launcher`):

```bat
C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /target:winexe /platform:anycpu /optimize+ /debug- ^
  /win32icon:app.ico /win32manifest:app.manifest /reference:System.Windows.Forms.dll ^
  /out:"..\..\toolkit\PC Tune-up Toolkit.exe" Launcher.cs
```

That puts the .exe next to `Start.cmd` and the `Toolkit` folder, which is where it has to be.
(On a 32-bit Windows, use `C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe`.)

## Notes

- Files: `Launcher.cs` (source), `app.manifest` (asInvoker, version 3.9.0.0), `app.ico` (the red lightning icon).
- The .exe is not committed. It is not code-signed, so Windows SmartScreen may say "Windows protected your PC"
  the first time (More info, then Run anyway). `Start.cmd` does the same job without the .exe.
- The version in `Launcher.cs` and `app.manifest` is checked by the test suite (`tests/test-suite.ps1`).
- This build command was not run when this repository copy was prepared (the preparation machine is not Windows).
  It is the command used for the 3.9.0 release build.
