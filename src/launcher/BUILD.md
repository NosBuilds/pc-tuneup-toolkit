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
  /win32icon:..\..\toolkit\Toolkit\app.ico /win32manifest:app.manifest /reference:System.Windows.Forms.dll ^
  /out:"..\..\toolkit\PC Tune-up Toolkit.exe" Launcher.cs
```

That puts the .exe next to `Start.cmd` and the `Toolkit` folder, which is where it has to be.
(On a 32-bit Windows, use `C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe`.)

## Notes

- Files: `Launcher.cs` (source) and `app.manifest` (asInvoker, version 3.9.1.0). The red lightning icon is the app's own
  `toolkit/Toolkit/app.ico` (the window uses the same file), so there is only one copy of it.
- The .exe is not committed. It is not code-signed, so Windows SmartScreen may say "Windows protected your PC"
  the first time (More info, then Run anyway). `Start.cmd` does the same job without the .exe.
- The version in `Launcher.cs` and `app.manifest` is checked by the test suite (`tests/test-suite.ps1`).
- The Windows command above is the one used for the original 3.9.0 build. It was not run for the 3.9.1
  release zip, which was built on Linux as below.

## Building the release zip (Linux, as used for 3.9.1)

`tools/make-release.sh` compiles the same `Launcher.cs` with the same switches (plus `/deterministic`) and zips it
with the contents of `toolkit/` and `LICENSE.txt`; `START-HERE.txt` is at the top level of the zip. Entries are sorted
and have a fixed timestamp, and `.cmd` files get Windows (CRLF) line endings, so the same inputs give the same
SHA-256. The script first copies only the files git would commit (tracked files plus new files that `.gitignore`
does not ignore) into a scratch folder and builds and zips from that copy, so Reports, Prefs, logs, a local
`never-touch.json` or an old .exe or .zip in your working tree cannot get into the release. It stops if a listed file
matches an ignore rule, and it does not touch the repository's history, index or tags. These build tools are downloaded once for the build; the app never downloads anything.

- The .NET SDK (8.0.428 was used), for its C# compiler `Roslyn/bincore/csc.dll`.
- Microsoft's .NET Framework 4.8 reference assemblies: the NuGet package
  `Microsoft.NETFramework.ReferenceAssemblies.net48` 1.0.3; use its `build/.NETFramework/v4.8` folder.

```sh
DOTNET=~/dotnet/dotnet CSC_DLL=~/dotnet/sdk/8.0.428/Roslyn/bincore/csc.dll \
NETFX_REFS=/path/to/refpack/build/.NETFramework/v4.8 \
tools/make-release.sh /path/to/output-folder
```

The script stops if the .exe does not carry the app's version (3.9.1.0). The zip and the .exe are kept out of git by
`.gitignore`. To check a build, extract the zip and run the suite against it:
`PCTK_ROOT=/path/to/extracted pwsh -NoProfile -File tests/test-suite.ps1` (with the .exe present, it also checks the
.exe's version resource).

