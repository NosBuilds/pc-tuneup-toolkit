# PC Tune-up Toolkit

A consent-first tune-up and health-check app for Windows 10 and 11, written in PowerShell with a WPF window.
It checks how a PC is doing, explains the results in plain English, and only changes something when you tick it
and confirm. Most changes can be undone; the ones that cannot are labelled as such.

Version **3.9.0** · [MIT License](LICENSE) · by NosBuilds ([github.com/NosBuilds](https://github.com/NosBuilds))

> **No warranty.** This is hobby software for tidying PCs. It comes "as is" (see [LICENSE](LICENSE)). It changes
> Windows settings and can delete files and uninstall apps when you tell it to. Back up what matters and read the
> confirmation prompts. It is not code-signed and has not been tested on every Windows setup.

## Screenshots

These are the real app window and the real HTML report. None of them shows data from a real PC; see
[How the screenshots were made](#how-the-screenshots-were-made).

| Simple tab, before a check | Clean & speed up: nothing is pre-ticked |
| --- | --- |
| ![Simple tab before a check](docs/screenshots/wpf-simple-home.png) | ![Clean and speed up picker, nothing ticked](docs/screenshots/wpf-clean-picker.png) |

| First-run welcome | Sample HTML check report (made-up PC "TEST-PC") |
| --- | --- |
| ![Welcome dialog](docs/screenshots/wpf-welcome.png) | ![Sample report](docs/screenshots/sample-check-report.png) |

## What it does

- **Check my PC** (Simple tab): a read-only health check. Results are grouped as *Needs fixing*, *Worth a look* and
  *Fine*, with fixed, documented thresholds and no overall score.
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
  nothing runs until you confirm.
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
`Repair-Volume`). There are no `Invoke-WebRequest`, `WebClient`, BITS or package-manager calls in the app. It does not
upload anything from the PC.

The only network activity is optional or Windows' own:

- the *Connection check* (about 20 pings to your router and the internet, plus two DNS lookups);
- the optional clock comparison / sync (`w32tm`);
- the optional "check for pending updates" (the Windows Update COM API);
- *Repair Windows system files* (`DISM /RestoreHealth` may fetch clean files from Windows Update).

## Requirements

- Windows 10 or 11 and the Windows PowerShell 5.1 that ships with it (`powershell.exe`). No PowerShell 7, no .NET SDK,
  nothing to install.
- Some checks and fixes need an administrator account; they are marked **Needs admin** and stay locked until you use
  *Restart as admin*. You can open and use the app without admin.
- To run the test suite you need PowerShell 7 (`pwsh`) on any OS (see [Tests](#tests)).

## How to run it

1. Download or clone this repository and, if it came as a zip, right-click the zip > Properties > tick *Unblock*
   before extracting.
2. Open the `toolkit` folder and double-click **`Start.cmd`**. (The compiled `PC Tune-up Toolkit.exe` launcher is not
   in this repository; to get it, build it from [`src/launcher`](src/launcher/BUILD.md) with the `csc.exe` that is
   built into Windows. It only starts the same scripts.)
3. Windows may say "Windows protected your PC" because the app is not code-signed. That is expected; use *More info*,
   then *Run anyway*. On Windows 11 with Smart App Control on, Windows may block it outright; the app then cannot
   run, and you should not turn Smart App Control off just for it.
4. Simple tab > **Check my PC** > tick what you want > **Fix ticked items**.

Keep `Start.cmd`, `Undo.cmd` and the `Toolkit` folder together. Reports are written to `toolkit\Reports`, and they can
include the PC name, user name and installed app names, so treat them as private. `Undo.cmd` asks for admin and
re-opens itself; `Start-TextMode.cmd` opens the text menu.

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

## Not included

The author's USB-stick tooling used some third-party repair tools. They are **not** in this repository and not part of
this project (they are not ours to relicense): CrystalDiskInfo, AdwCleaner, TestDisk, 7-Zip, BCUninstaller and Rufus.
The toolkit itself does not need any of them.

## Tests

`tests/test-suite.ps1` is an offline suite: every Windows call is mocked and it only touches its own temp folder.

```sh
# PowerShell 7 on Linux, macOS or Windows
pwsh -NoProfile -File tests/test-suite.ps1
# or: sh tests/run-tests.sh
```

Last run on this copy: **2557 passed, 0 failed** (PowerShell 7.7 on Linux). I did not run this exact copy under Windows
PowerShell 5.1 or on a real Windows PC when preparing it, and the suite does not open the WPF window; the window's own
self-test (`Gui.ps1 -SelfTest`) needs Windows.

`tests/render-sample-report.ps1` renders the HTML report from a made-up PC for documentation.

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
src/launcher/       C# source for the optional .exe launcher, manifest, icon and BUILD.md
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
