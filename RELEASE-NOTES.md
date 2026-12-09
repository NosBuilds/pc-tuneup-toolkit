# PC Tune-up Toolkit 3.9.1

This is the first public release of a tool whose internal history goes back to 2.1. Download this one.
The earlier tag `v3.9.0` (2026-12-06) has a bug in the browser homepage checks (below) and is left as it was; the full
list of changes is in [CHANGELOG.md](https://github.com/NosBuilds/pc-tuneup-toolkit/blob/main/CHANGELOG.md) under 3.9.1.

## Download

`PC-Tune-up-Toolkit-3.9.1-public.zip` (601,369 bytes)

SHA-256: `b0e87ab321c2ca78aead29fe486d7d2d380ccbb65de610e103d525fb72efe777`

Check it in PowerShell: `Get-FileHash .\PC-Tune-up-Toolkit-3.9.1-public.zip -Algorithm SHA256`

Inside: `PC Tune-up Toolkit.exe` (the launcher, 43,520 bytes, SHA-256 `5516339492021507054d9bbeb37cd58a43cfcd7db3f9e6abd52bab668474c2a0`), `START-HERE.txt`,
`Start.cmd`, `Start-TextMode.cmd`, `Undo.cmd`, `README.txt`, `never-touch.txt`, `LICENSE.txt` and the
`Toolkit` folder. Unblock the zip (right-click > Properties > Unblock), extract it all, then double-click
`PC Tune-up Toolkit.exe`. The .exe is **not code-signed**, so Windows SmartScreen may warn; see
[the SmartScreen answers](https://github.com/NosBuilds/pc-tuneup-toolkit/blob/main/LANDING.md#windows-protected-your-pc-smartscreen-questions-and-answers).
`Start.cmd` does the same job without the .exe.

The launcher was compiled from `src/launcher/Launcher.cs` with `tools/make-release.sh` (Roslyn from the .NET SDK
8.0.428 and Microsoft's .NET Framework 4.8 reference assemblies). The script packs only files git would commit, and
the build is reproducible: two builds gave the same SHA-256.

## What is new since 3.9.0

- Fixed: the browser homepage, startup page and search checks in "Anything sketchy?" never ran in 3.9.0, because they
  assigned to PowerShell's read-only `$HOME`. A hijacked homepage was reported as "Good".
- Fixed: a web address was counted as safe if it only contained `newtab`, `new-tab-page` or `ntp.msn.com` somewhere.
  Now only the site itself, or a browser's own new-tab page, counts. `www.dofo.com` is no longer treated as known-good,
  and Firefox's search engine (a name, not an address) is checked against a list of engine names.
- A part that cannot run or be read is shown as "could not be checked" (an Unknown row, and its own heading in the
  HTML report), never as a clean result: an unreadable Firefox `prefs.js`, a malformed Chromium `Preferences`,
  a failed running-app or startup list, or the whole check failing.
- Touch-ups after re-audit: the Done page's "Copy the visit report to the Desktop" box starts unticked, and the text
  menu's desktop-copy question defaults to No. Chromium search templates (`{google:baseURL}...`, `{bing:baseURL}...`)
  count as known-good, but not a random `{evil:...}` template or one followed by another host. An address with no
  readable host (`//evil.example/`, `http://:80/`) is no longer treated as known-good, while an empty or blank
  homepage value (unset) is not reported as a hijack.
- Simple tab: a short list of what Check my PC looks at, shown before it runs (a list only, nothing to tick).
- The ready-to-run release zip with the compiled launcher, plus CI (test suite and PSScriptAnalyzer on every push and
  pull request).
- Docs: "nothing is pre-ticked" now names its one exception (the leftovers list after an uninstall ticks clear matches),
  the connection check lists exactly what it pings, and a known gap in the share summary (common one-word names and
  1-2 character names are not hidden) is written down. A mistaken README claim about PSScriptAnalyzer and `$home`
  is corrected in the changelog.

Tests: 2676 passed, 0 failed (PowerShell 7.7 on Linux); 2677 against the extracted zip. The window was opened three times on a real
Windows 10 PC (Windows PowerShell 5.1) and worked. The test suite has run to the end there twice (the third run: 2668 passed,
4 failed, 1 skipped; all four were problems in the tests, none an app bug). The fourth Windows run (Windows PowerShell 5.1), with the test fixes made after that run, passed: 2673 passed,
0 failed, 1 skipped (by design). See the [README](https://github.com/NosBuilds/pc-tuneup-toolkit/blob/main/README.md#tests) and
the [CHANGELOG](https://github.com/NosBuilds/pc-tuneup-toolkit/blob/main/CHANGELOG.md).
