# PC Tune-up Toolkit

## ⬇ [Download for Windows (free)](https://github.com/NosBuilds/pc-tuneup-toolkit/releases/latest)

On the release page, under **Assets**, download **`PC-Tune-up-Toolkit-3.9.1-public.zip`**. Don't use the green
**Code** button, that's the source code (it has no app to double-click).

It finds what's slowing down a Windows 10 or 11 PC and helps you fix it. It changes nothing unless you tick it and confirm.

## Quick start

1. Download `PC-Tune-up-Toolkit-3.9.1-public.zip` from the link above.
2. Right-click the zip and choose **Extract All**. Don't run anything from inside the zip.
3. Open the extracted folder and double-click **PC Tune-up Toolkit** (red lightning icon).
4. If Windows says "Windows protected your PC", click **More info**, then **Run anyway**. This happens because this free
   open-source app isn't code-signed.
5. On the **Simple** tab, click **Check my PC**. It only looks, and changes nothing. Then tick what you want fixed and
   click **Fix ticked items**.

## Words you might see

- **Startup apps**: programs that open by themselves when Windows starts. Too many of them can make the PC slow to start.
- **Restore point**: a saved snapshot of Windows settings that Windows can roll back to if a change causes trouble. The
  app makes one before its first change.
- **Browser hijack**: a browser's homepage or search engine was changed to a site you didn't pick, often by unwanted software.
- **Admin (administrator)**: a Windows account allowed to change system settings. A few checks and fixes need it, and
  **Restart as admin** asks Windows for it once. Saying No is fine; every read-only check still works.
- **Fast Startup**: a Windows setting that helps the PC start faster after a shutdown.
- **File History**: Windows' built-in backup of your personal files. The app only checks it and never starts a backup.
- **Device encryption**: Windows locking the drive so other people can't read it. The app only checks whether it is on,
  and never shows the key.

[![tests](https://github.com/NosBuilds/pc-tuneup-toolkit/actions/workflows/tests.yml/badge.svg)](https://github.com/NosBuilds/pc-tuneup-toolkit/actions/workflows/tests.yml)

A consent-first tune-up and health-check app for Windows 10 and 11, written in PowerShell with a WPF window.
It checks how a PC is doing, explains the results in plain English, and only changes something when you tick it
and confirm. Most changes can be undone; the ones that cannot are labelled as such.

Version **3.9.1** · [MIT License](LICENSE) · by NosBuilds ([github.com/NosBuilds](https://github.com/NosBuilds))

This is the first public release of a tool whose internal history goes back to version 2.1. New here after being burned
by a scammy "PC cleaner"? Start with [LANDING.md](LANDING.md).

## Screenshots

These are the real app window and the real HTML report. None of them shows data from a real PC; see
[How the screenshots were made](#how-the-screenshots-were-made). The window screenshots are from 3.9.0 (they show v3.9.0 in the header), so they
do not show the short "What Check my PC looks at" list that 3.9.1 and later show under the button.

| Simple tab, before a check | Clean & speed up: nothing is pre-ticked |
| --- | --- |
| ![Simple tab before a check](docs/screenshots/wpf-simple-home.png) | ![Clean and speed up picker, nothing ticked](docs/screenshots/wpf-clean-picker.png) |

| First-run welcome | Sample HTML check report (made-up PC "TEST-PC") |
| --- | --- |
| ![Welcome dialog](docs/screenshots/wpf-welcome.png) | ![Sample report](docs/screenshots/sample-check-report.png) |

## What it does

- **Check my PC** (Simple tab): a read-only health check. Before it runs, the tab lists what it looks at. Results are grouped as *Needs fixing*, *Worth a look* and
  *Fine*, with fixed, [documented thresholds](toolkit/README.txt#L739) (the "HEALTH THRESHOLDS" section of the guide)
  and no overall score.
- **Fix ticked items**: applies only what you ticked, after you confirm. Each row says what it changes and whether it
  can be undone.
- **Advanced tab**: detailed read-only checks (drives, startup, security, crashes, network, backup status and more),
  *Clean & speed up*, *Gaming boost*, *Uninstall apps*, *Undo changes*, *Back up files first* and technician tools.
- **Reports**: HTML visit reports (what was checked, changed, skipped, undone) and a "since last time" comparison,
  saved in a `Reports` folder next to the app.
- **Text menu**: the same tools as a numbered menu (`Start-TextMode.cmd`) for PCs where the window will not open.

The full user guide is [`toolkit/README.txt`](toolkit/README.txt); a one-page version is
[`toolkit/START-HERE.txt`](toolkit/START-HERE.txt).

## Consent-first

- Nothing is pre-ticked in Simple or in *Clean & speed up* (the test suite checks the pickers start unticked), and
  nothing runs until you confirm. One exception: after you uninstall an app, the "Delete leftovers?" window pre-ticks
  only the items that clearly belong to the app you just removed (strong matches); the rest start unticked, and nothing
  is deleted until you click the button. Deleted folders cannot be restored; registry keys are saved to a `.reg` file
  first so Undo can put them back.
- A restore point is made before the first change (`Checkpoint-Computer`; this needs admin). If you already have one
  from the last 24 hours, the app uses that instead. If System Protection is off, or a restore point cannot be made,
  the app says so and you have to type `CONTINUE` to carry on without one; otherwise it stops and changes nothing.
- Settings changes are recorded in an undo file in the job's report folder and can be put back from
  *Undo changes* or `Undo.cmd`.
- A never-touch list protects things you name (see below). If that file is broken, the app changes nothing until it is
  fixed.
- Started from a USB drive, it begins in read-only mode; changes need a one-time "Allow changes on this PC" choice
  (3.5.0 changelog).
- The app never asks for a password and does not elevate silently. *Restart as admin* is a button that shows the normal
  Windows prompt; if you say No, every read-only check still works. (`Undo.cmd` asks Windows for admin the same way.)

## No extra downloads, built-in Windows tools only

The code uses PowerShell, WMI/CIM, the registry and Windows' own tools (for example `powercfg`, `DISM`, `sfc`,
`vssadmin`, `fsutil`, `w32tm`, `netsh`, `reagentc`, `cleanmgr`, `robocopy`, Task Scheduler, `Optimize-Volume`,
`Repair-Volume`). There are no `Invoke-WebRequest`, `WebClient`, BITS or package-manager calls in the app. It downloads
nothing and uploads nothing from the PC.

Only the optional checks below use the network, and each runs only when you choose it:

- the *Connection check*: 20 pings each to your router (the default gateway), `1.1.1.1`, `8.8.8.8` and
  `www.microsoft.com` (that last one only if the lookup works), plus two DNS lookups of `www.microsoft.com`;
- the clock comparison (`w32tm /stripchart` asks `time.windows.com` once) and *Sync the clock* (`w32tm /resync`);
- "check for pending updates" (the Windows Update COM API asks Microsoft's update service);
- *Repair Windows system files* (`DISM /RestoreHealth` may fetch clean files from Windows Update);
- the Microsoft Defender quick scan: the toolkit only starts it (`Start-MpScan`), but Defender's own cloud
  protection may contact Microsoft during it, as it can at any time.

Some cards have links to Microsoft or graphics-driver pages; they open in your browser only if you click them. The
wireless network report (`netsh wlan show wlanreport`) reads Windows' own logs and does not use the network.

## Requirements

- Windows 10 or 11 and the Windows PowerShell 5.1 that ships with it (`powershell.exe`). No PowerShell 7, no .NET SDK,
  nothing to install.
- Some checks and fixes need an administrator account; they are marked **Needs admin** and stay locked until you use
  *Restart as admin*. You can open and use the app without admin.
- To run the test suite you need PowerShell 7 (`pwsh`) on any OS (see [Tests](#tests)).

## How to run it

**Easiest: the release zip.**

1. Download `PC-Tune-up-Toolkit-3.9.1-public.zip` from this repository's
   [Releases page](https://github.com/NosBuilds/pc-tuneup-toolkit/releases).
2. Extract the whole zip (right-click > *Extract All*); do not run it from inside the zip.
   Optional: right-click the zip > *Properties* > tick *Unblock* > *OK* before extracting.
   Optional: check the download. Its SHA-256 is in [`RELEASE-NOTES.md`](RELEASE-NOTES.md) and
   [`CHANGELOG.md`](CHANGELOG.md); in PowerShell, `Get-FileHash .\PC-Tune-up-Toolkit-3.9.1-public.zip -Algorithm SHA256`.
3. Double-click **`PC Tune-up Toolkit.exe`** (red lightning icon). It only starts the same PowerShell scripts as
   `Start.cmd`, which is next to it if the .exe is blocked.
4. Windows may say "Windows protected your PC" because the app is not code-signed. That is expected; use *More info*,
   then *Run anyway*. On Windows 11 with Smart App Control on, Windows may block it outright; the app then cannot
   run, and you should not turn Smart App Control off just for it.
5. Simple tab > **Check my PC** > tick what you want > **Fix ticked items**.

**From a clone (or the "Download ZIP" button on the code page).** The source has no .exe: open the `toolkit` folder
and double-click **`Start.cmd`** (same window). You can build the .exe yourself from
[`src/launcher`](src/launcher/BUILD.md), with the `csc.exe` built into Windows or as described there for Linux.

Keep `Start.cmd`, `Undo.cmd`, the .exe (if you have it) and the `Toolkit` folder together. Reports are written to a
`Reports` folder next to them, and they can include the PC name, user name and installed app names, so treat them as
private. `Undo.cmd` asks for admin and re-opens itself; `Start-TextMode.cmd` opens the text menu.

## What it only reads, and what it can change

Taken from the app's own text menu (`toolkit/Toolkit/Main.ps1`) and undo code (`toolkit/Toolkit/lib/UndoLib.ps1`).

**Read-only checks (nothing is changed):** health check; slow-startup report; connection check; Windows file quick
check (`DISM /CheckHealth`); page file; crash finder (app crashes, blue screens, power cuts); storage health; sleep and
battery; boot-time trend; OneDrive folders; Controlled Folder Access blocks; disk check (dirty flag and NTFS errors);
antivirus status; clock check (offline); restart and failed updates; Storage Sense / Downloads warning; Windows support
dates; leftover Windows space; device encryption status (never shows a recovery key); File History status (never starts
a backup); Windows activation status (never shows a key); sign-in and Remote Desktop settings; work/school join status;
disk errors and upgrade options; gaming check; space report; compare two saved checks; the shareable summary (hides PC
name, serials, addresses and network names). The wireless network report only writes a report file.

**Changes, only when you tick or choose them:**

| Area | What can change | Undo |
| --- | --- | --- |
| Restore point | Creates one; optionally turns System Protection on with about a 5% space cap | Yes (turning it off can remove restore points) |
| Clean-up | Temp files, browser caches (cache only), Windows Update leftovers, graphics shader caches, crash dumps / error reports / thumbnails, old app data (to the Recycle Bin only), Recycle Bin (asks first), Windows Disk Cleanup / component cleanup | No (deleted files); a restore point is made first |
| Startup | Turns off startup entries and scheduled logon/boot tasks you choose | Yes |
| Apps | Removes preinstalled extra apps you pick; runs each chosen app's own uninstaller | No |
| Previous Windows | Optionally deletes `Windows.old` (two confirmations, admin) | No |
| Gaming | Power plan, Game Mode, hardware GPU scheduling, monitor refresh rate, per-game graphics preference (two-GPU PCs only) | Yes |
| Optional tweaks (all off unless ticked) | Stop Chrome/Edge background start (official policies); network-adapter power saving off; hibernation off; Chrome's on-device AI model policy and folder; Fast Startup off; mouse acceleration off; USB selective suspend off; Windows Recovery Environment on; SMBv1 off; schedule Windows Memory Diagnostic | Yes, except the deleted Chrome model folder (Chrome re-downloads it) |
| Scans and disk tools | SSD TRIM; optimize hard drives (HDDs only); drive scan (scan only, no repair); start a Microsoft Defender quick scan (only offered when Defender is the active antivirus) | Nothing to undo |
| Windows repair | `DISM /RestoreHealth` then `sfc /scannow` (10-30+ minutes, admin) | Nothing to undo |
| Clock | Sync the clock (`w32tm /resync`) | Nothing to undo |
| Printers | Restart the print spooler; clear the print queue (second confirmation) | No |
| Backup | *Back up files first* copies Desktop, Documents and Pictures to a USB drive (copy only) | Nothing on the PC is moved or deleted |

The toolkit also reads the files in `toolkit/` (never-touch list) and writes its own reports and small preference files
(for example dark mode) under `toolkit/Reports` and `toolkit/Prefs`.

### Never-touch list

Built-in protections apply on any PC: common game launchers and saves (Steam, Epic, Riot, Battle.net, EA, Ubisoft, GOG,
Xbox, Rockstar, `.minecraft`), wallpaper files and the wallpaper in use, Edge WebView2, drivers and runtimes, security
and anti-cheat software, and VPN / remote-access software at startup. Python is never offered for uninstall. Add your own names or paths to [`toolkit/never-touch.txt`](toolkit/never-touch.txt) (one per
line; `startup: <name>` also keeps it on at startup). The shipped file is only comments and neutral examples.
*Advanced > Protected on this PC* shows what is protected.

## Beta testers wanted

Home users and solo repair techs: please try the main flow and tell us how it went.

1. **Simple tab > Check my PC** (it only reads).
2. Tick **one** fix > **Fix ticked items**.
3. **Undo it** (*Advanced > Undo changes*, or `Undo.cmd`).

Then open a [beta feedback issue](https://github.com/NosBuilds/pc-tuneup-toolkit/issues/new?template=beta-feedback.yml)
and attach the **shareable summary** (*Share summary* after the check). The summary hides the PC name, user names, serial
numbers (BIOS, board, drives, volumes and the Windows product ID), MAC and IP addresses, network names and email
addresses; the test suite plants each of these and checks that none survive. Read it before you post it anyway: names
you typed into apps or file names can still show. Known gap: a PC name, user name or serial is **not** hidden when the
whole value is one or two characters, or is exactly one of these common words (any capitals): `user`, `users`, `admin`,
`administrator`, `guest`, `public`, `default`, `system`, `windows`, `microsoft`, `network`, `ethernet`, `wifi` / `wi-fi`,
`workgroup`, `none`, `n/a`, all zeros, `1234567890`, or factory filler such as "To be filled by O.E.M." (the app does
this so ordinary words in the report are not blanked out). A PC called `Admin` or a user called `User` therefore shows;
`Admin-PC` does not. Bugs go in a
[bug report](https://github.com/NosBuilds/pc-tuneup-toolkit/issues/new?template=bug-report.yml).

## Support and a future tech edition

Support is through [GitHub Issues](https://github.com/NosBuilds/pc-tuneup-toolkit/issues) on this repository. A paid
edition for repair techs is being considered: branded visit reports and batch or USB tooling for many PCs. It does not
exist yet. There is nothing to buy, no licence key, and nothing in this free toolkit will be locked or removed for it.
To join the waitlist or say what you would need, open a
[tech edition interest issue](https://github.com/NosBuilds/pc-tuneup-toolkit/issues/new?template=tech-edition-interest.yml).

## Not included

The author's USB-stick tooling used some third-party repair tools. They are **not** in this repository and not part of
this project (they are not ours to relicense): CrystalDiskInfo, AdwCleaner, TestDisk, 7-Zip, BCUninstaller and Rufus.
The toolkit itself does not need any of them.

## Tests

`tests/test-suite.ps1` is an offline suite: every Windows call is mocked. It writes only in its own private temp folder, which
it deletes when it finishes, and it only reads the files of the repository.

```sh
# PowerShell 7 on Linux, macOS or Windows
pwsh -NoProfile -File tests/test-suite.ps1
# or: sh tests/run-tests.sh
```

Last run on this copy: **2676 passed, 0 failed** (PowerShell 7.7 on Linux). Run against the extracted release zip
(`PCTK_ROOT=<extracted folder>`), it is 2677 passed, 0 failed, because the .exe version check also runs.

Windows: the first run on a real Windows 10 PC (Windows PowerShell 5.1, not as administrator) opened the window fine,
but the suite stopped after 1335 passes and 9 failures. All of them were problems in the tests, not in the app: the
suite assumed pwsh 7 in places (it started `pwsh` next to `$PSHOME`, used `-Include` with `-LiteralPath`, which 5.1
ignores, and expected a symbolic link to be creatable), and a few tests read the real PC (installed Riot or Epic games,
a real `robocopy`). They were fixed, and a failing check now prints a `reason:` line and an unexpected
error counts as a FAIL and the run goes on, so one run shows everything. The third Windows run went through the whole
suite: 2668 passed, 4 failed, 1 skipped, and none of the 4 was an app bug (see the CHANGELOG). **The fourth Windows run (Windows PowerShell 5.1), with the
test fixes made after the third run, passed: 2673 passed, 0 failed, 1 skipped (the skip is by design: a read-only-folder
test that needs `chmod`).** The suite does
not open the WPF window; the window's own self-test (`Gui.ps1 -SelfTest`) needs Windows.

GitHub Actions ([`.github/workflows/tests.yml`](.github/workflows/tests.yml)) runs the suite with `pwsh` on Ubuntu on
every push and pull request, plus PSScriptAnalyzer 1.25.0 over `toolkit/` and `tests/`. The analyzer job fails only on
Error-severity findings; there are none today. Warnings are listed in the job log but do not fail it. On this copy
there are 3517 warnings and 805 information notes (PSScriptAnalyzer 1.25.0, run locally, unfiltered), mostly style rules the code breaks on purpose (global
variables for the shared app state, empty `catch { }` blocks around optional Windows reads, `Write-Host` in the
text menu). The analyzer's "assignment to automatic variable" rule (`$sender`, `$Event`, `$args`, `$pwd`) now has no
findings: 3.9.1 renamed those parameters and locals.

A correction about the `$home` bug that 3.9.1 fixes: an earlier version of this README said PSScriptAnalyzer does not
flag it. That was wrong. Run on the 3.9.0 `Sketchy.ps1`, PSScriptAnalyzer 1.25.0 reports 5 findings of that kind
(`PSAvoidAssignmentToAutomaticVariable`, severity Error), so the CI analyzer job would have failed on it. What hid it
was a local run filtered with `-Severity Error`, which shows 0 findings for that file. The CI job runs the analyzer
unfiltered (the workflow has a comment saying not to add `-Severity`, and the suite checks that), and the suite keeps
its own guard against assigning to read-only variables as a second line of defence. A Windows job (PowerShell
7 and Windows PowerShell 5.1) also runs. It is marked experimental and cannot fail the workflow, although the fourth Windows run on a real Windows 10 PC
passed (2673 passed, 0 failed, 1 skipped by design); it lists its FAIL and SKIP lines in the job summary and keeps the full logs.

`tests/render-sample-report.ps1` renders the HTML report from a made-up PC for documentation.

## No warranty

> **No warranty.** This is hobby software for tidying PCs. It comes "as is" (see [LICENSE](LICENSE)). It changes
> Windows settings and can delete files and uninstall apps when you tell it to. Back up what matters and read the
> confirmation prompts. It is not code-signed and has not been tested on every Windows setup.

## Limitations

- Not code-signed: SmartScreen and Smart App Control may complain or block it.
- Where Windows only answers in words (`powercfg`, `vssadmin`, `DISM`, `sfc`, `fsutil`) the app reads the English
  wording only; other languages show "not read" rather than a guess.
- Some checks (for example drive wear and error counters, boot log details) need admin and say so.
- It does not remove viruses, update drivers, change BIOS settings or touch personal files, photos, browser logins or
  game saves by design; it is a tune-up helper, not a repair or security suite.
- Tested mainly by the offline mocked suite, the app's own window self-test and use on the author's PCs; other
  hardware and Windows builds may behave differently.

## Repository layout

```
toolkit/            the app: Start.cmd, Start-TextMode.cmd, Undo.cmd, never-touch.txt, guides, Toolkit/ (Gui.ps1, Main.ps1, lib/)
src/launcher/       C# source for the .exe launcher, its manifest and BUILD.md (icon: toolkit/Toolkit/app.ico)
tools/              make-release.sh: builds the release zip (launcher .exe + toolkit/)
tests/              offline test suite and a sample-report renderer
docs/screenshots/   images used in this README
```

## How the screenshots were made

- `sample-check-report.png`: `tests/render-sample-report.ps1` builds the app's own HTML report from a made-up snapshot
  (PC name `TEST-PC`, placeholder hardware); it was rendered with headless Chromium. Several sections are empty, so
  the report shows some "not read" rows; that is how the app reports missing data.
- `wpf-simple-home.png`, `wpf-clean-picker.png`, `wpf-welcome.png`: real renders of the WPF window produced by the
  app's built-in self-test on Windows during 3.9.0 verification (they show only fixed app text and sample content).
  They were not recaptured for this repository, because rendering the WPF window needs Windows. Other self-test
  renders that showed real data from the test PC were deliberately left out.

## License

[MIT](LICENSE) © 2026 NosBuilds. Contributions are welcome through pull requests; please run the test suite first.
