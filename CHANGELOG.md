# Changelog

Two changelogs, two jobs:

- **This file** (`CHANGELOG.md`) is the repository changelog: everything since the public 3.9.0 release in detail,
  with a short summary of each older version. Release notes and the release zip's SHA-256 are here.
- [`toolkit/Toolkit/CHANGELOG.txt`](toolkit/Toolkit/CHANGELOG.txt) ships inside the app and keeps the full
  per-version notes for 2.1 to 3.8, in the plain-text style of the app's own guide. It is not updated for new
  versions; the current version is described in [`toolkit/README.txt`](toolkit/README.txt) ("WHAT'S NEW").

Newest first. Dates are the build dates of each release.

## 3.9.1 - 2026-12-08

This is the first public release of a tool whose internal history goes back to 2.1.
`v3.9.0` (2026-12-06) is an earlier tag of this repository that has the homepage-check bug described below. It is
left as it was; 3.9.1 is the version to download.

### Fixed

- The browser homepage checks in "Anything sketchy?" never ran in 3.9.0. They assigned to `$home`,
  which is PowerShell's read-only `$HOME` variable, so the Windows-policy, Chrome/Edge/Brave/Opera
  and Firefox checks stopped with an error that was silently swallowed. A hijacked homepage,
  startup page or search engine was not reported and the row said "Good". The variable is renamed.
- A page is no longer called safe because its address contains `newtab`, `new-tab-page` or `ntp.msn.com`
  anywhere. The check now looks at the parsed web host (after any `user@`, before the port) or at the exact
  browser pages (`chrome://newtab`, `about:newtab`, `edge://newtab`, `https://ntp.msn.com`).
  `https://evil.example/newtab`, `http://evil.example/?q=new-tab-page` and `http://evil.example/ntp.msn.com` are
  now reported, and look-alikes such as `bing.com.evil.example` or `evil.example\@bing.com` are too.
- `www.dofo.com` is no longer on the known-good list, so a homepage or search address that points there is reported.
- Firefox's `browser.search.defaultenginename` is an engine name, not an address. It is now compared with a
  separate list of known engine names (Google, Bing, DuckDuckGo, Yahoo, Ecosia, Startpage, Brave, Qwant and a few
  more) and a made-up name is reported. A Chromium search address is judged by its host, not its name.
- "Could not be checked" is no longer shown as a clean result. These now say so, and the row is "Unknown":
  an unreadable Firefox `prefs.js`, a malformed or empty Chromium `Preferences` file, `Get-Process` failing,
  `Get-StartupItems` failing, and the whole "Anything sketchy?" check throwing. (A missing browser or profile is
  still just skipped, because there is nothing to check.)
- HTML report: parts that could not be checked are listed under their own "Could not be checked" heading with the
  sentence "This is not a clean result", not under "Why it is worth a look". The "nothing worth a look" sentence
  only appears when every part ran.

### Touch-ups after the 3.9.1 re-audit

- Done page: "Copy the visit report to the Desktop" starts unticked (it was ticked). Ticking it still copies the
  report, and the Done page copies only when the box is ticked. The text menu's "Copy the before/after report to
  the Desktop?" now defaults to No (it defaulted to Yes). The guide says a copy on the Desktop is not scrubbed and
  its file name starts with "PC Tune-up" and the PC name.
- Chromium search templates: `{google:baseURL}search?q={searchTerms}` and `{bing:baseURL}...` are known-good. Before,
  the host was read as `{google` and a normal Google or Bing search setting was flagged. Only these two template
  names count: a random `{evil:...}` template, or a known template followed by another host (`//evil.example/`,
  `@evil.example`, a leading `.` or `:`, or a dotted name such as `evil.example/`), is reported.
- No readable host is no longer treated as known-good. `//evil.example/` and `http://:80/` used to pass; they are now
  reported. An empty or blank homepage, startup page or search value means the setting is not set, so the callers
  skip it and it is not reported as a hijack.
- Tests: the old "good empty" test now expects an empty host to be not known-good; new tests cover the templates,
  the no-host URLs, and the unset values at the caller. A new test uses a Get-Process mock that reports a
  non-terminating error, so it fails if the call is changed to `-ErrorAction SilentlyContinue` (checked by making
  that change, seeing the failure, and undoing it).
- Docs: LANDING.md no longer says "ticks nothing for you" as a blanket claim; it names the leftovers-list exception
  like the other docs. The guide's introduction now lists the clock comparison and sync and the Defender quick
  scan among the optional online steps and points to the full list under REQUIREMENTS. The guide's share-summary
  list now includes camera device names, as the summary itself does. The README's first-person sentence about not running on Windows is
  now neutral ("This exact copy has not been run...").

### Changed

- Simple tab: before Check my PC runs, the tab lists the 11 areas it looks at, with a note that it only reads,
  uploads nothing and does not go online for updates. It is a list only (no tick boxes or buttons). It hides
  while the check runs and once the grouped results (Needs fixing / Worth a look / Fine, unchanged since 3.8)
  appear. The list follows the scan steps of the quick check, and the tests keep the two in step. Device
  encryption is now listed with printers, audio and Bluetooth under "Checking crashes and devices", where the scan
  reads it. The window self-test checks the list before, during and after a check, but that self-test needs
  Windows and was not run for this change.
- Version 3.9.1 in the window header, the .exe's file and assembly version (3.9.1.0), the manifest, the guide and
  the share-summary header.
- Lists that are sorted by a count now use the name as a second sort key, so equal counts are listed in name order the same way
  on Windows PowerShell 5.1 and 7 (`Sort-Object` is not documented to keep the input order for ties). It affects the wake-device summary ("a mix: 1 game
  controller, 1 mouse, 1 network adapter"), the top-memory and top-CPU lists, the slow-startup offenders, the
  Controlled folder access blocks, the app-crash, blue-screen and GPU-reset lists, and the disk-error event list. Which
  items are listed is not always the same: the top-memory, top-CPU, app-crash and Controlled folder access lists keep the
  first 8 and the slow-startup offenders keep the first 5, and when a tie falls exactly at such a cutoff, a different
  item can now be the one that is listed. The top-memory list is sorted by memory in MB, the top-CPU list by CPU share and
  the slow-startup offenders by delay, not by a count; the name key only orders items that are equal on those values. Every
  number shown is unchanged.
- Renamed parameters and locals that shadowed PowerShell's automatic variables (`$Event`, `$sender`, `$args`,
  `$pwd`), so PSScriptAnalyzer's "assignment to automatic variable" rule has no findings. No behaviour change; all
  callers pass them by position.

### Release and build

- Release zip: `PC-Tune-up-Toolkit-3.9.1-public.zip` (601,369 bytes) is the ready-to-run download. It holds the
  compiled launcher `PC Tune-up Toolkit.exe` (built from `src/launcher/Launcher.cs`, version 3.9.1.0, not
  code-signed), `START-HERE.txt` and `Start.cmd` at the top level, the `Toolkit` folder and `LICENSE.txt`.
  It is built by `tools/make-release.sh` (see `src/launcher/BUILD.md`) and is reproducible: two builds give the
  same file. SHA-256: `b0e87ab321c2ca78aead29fe486d7d2d380ccbb65de610e103d525fb72efe777`
- `tools/make-release.sh` copies only the files git would commit (tracked files plus new files that `.gitignore`
  does not ignore) into a scratch folder and builds and zips from that copy. Local Reports, Prefs, logs, a local
  `never-touch.json`, editor leftovers or an old .exe/.zip in the working tree cannot get into the zip, and the script
  stops if a listed file matches an ignore rule. It does not touch the repository's history, index or tags.
- CI: `.github/workflows/tests.yml` runs the test suite (pwsh, Ubuntu) and PSScriptAnalyzer on every push and pull
  request, with a status badge in the README. The analyzer fails only on Error-severity findings (0 today) and runs
  unfiltered. A Windows job (PowerShell 7 and 5.1) runs as experimental and cannot fail the workflow.

### Docs

- Corrected an earlier claim in this changelog and the README: PSScriptAnalyzer 1.25.0 **does** flag the `$home`
  bug. Run unfiltered on the 3.9.0 `Sketchy.ps1` it reports 5 Error findings (`PSAvoidAssignmentToAutomaticVariable`);
  a run filtered with `-Severity Error` shows none, which is how it was missed. CI is unfiltered and would have failed.
  The suite keeps its own guard against assigning to read-only automatic variables.
- "Nothing is pre-ticked" now says where it applies (Check my PC, the Simple tab and Clean & speed up) and names the
  one exception: after an uninstall, the leftovers list ticks only the clear matches, and nothing is removed until
  you confirm. (README, LANDING.md, START-HERE.txt and the guide.)
- The connection check is described exactly: 20 pings each to your router (the default gateway), 1.1.1.1, 8.8.8.8
  and www.microsoft.com (the last only if the lookup works), plus two DNS lookups of www.microsoft.com.
- A known gap in the shareable summary is documented: a PC name, user name or serial that is one or two characters,
  or exactly a common word (`user`, `admin`, `guest`, `windows`, `workgroup`, `none`, ...), is not hidden.
- Issue template: the version is shown in the window's header, not at the bottom.
- `RELEASE-NOTES.md` uses full links, so it reads correctly where it is pasted (for example a GitHub release).
- `LANDING.md` (for home users and solo repair techs: the consent promise, nothing uploads, an honest SmartScreen
  FAQ), "Beta testers wanted" and "Support and a future tech edition" sections in the README, and issue templates
  (bug report, beta feedback, tech edition interest). No paid edition exists, and nothing is locked or for sale.
- The list of optional checks that use the network includes the clock comparison (`w32tm /stripchart`) and the
  Microsoft Defender quick scan (Defender's own cloud protection), and says that help links open only when clicked.
- START-HERE.txt and README.txt say the .exe is in the release zip and that a copy of the source code uses
  Start.cmd instead.
- Tidy: one icon file (`toolkit/Toolkit/app.ico`); the hidden text-menu choice 70 (a second, unlisted way to open
  *Since last time*, which is item 68) is removed; `tests/share-secrets-b2.ps1` is now
  `tests/share-secrets-reference-2.1.ps1`; the README links straight to the HEALTH THRESHOLDS section; the two
  changelogs say what each one is for.

### Tests

- The suite is 2676 passed, 0 failed (it was 2557 at the 3.9.0-public tag), PowerShell 7.7 on Linux; 2677 against the
  extracted release zip (the .exe version check also runs). It includes
  look-alike address tests, the engine-name list, every could-not-be-checked case, the HTML report headings, the
  connection-check targets in the docs, the share-summary gap, the preview order, and a release-build test that
  plants ignored files in a copy of the repo in its temp folder (never in the repo itself) and checks that they stay out
  of a reproducible zip.
- First run on real Windows (Windows 10, Windows PowerShell 5.1, not as administrator): the window opened normally; the
  suite stopped at 1335 passes and 9 failures. Every one was a problem in the tests, not in the app, and none changed the
  release zip (same SHA-256 as before):
  - It stopped at the nested window-pieces test, which started `pwsh` from `$PSHOME`; 5.1 has no `pwsh` there. Now it
    starts the current PowerShell (`(Get-Process -Id $PID).Path`).
  - "All .ps1 files parse" and "scripts and README are ASCII only" read every file in the app folder, including
    LICENSE.txt, CHANGELOG.txt and the .exe, because 5.1 ignores `-Include` when `-LiteralPath` is used. They now filter
    by file extension. (Checked by hand on the PC: every .ps1 parses with no errors and every .ps1/.txt/.cmd is ASCII.)
  - "Measure-FolderFast fallback size" expected the no-robocopy fallback, but a Windows PC has robocopy. The test now says
    robocopy is missing; a Windows-only test checks the real robocopy path gives the same size.
  - "apps: desktop + store together" and "filter: desktop" counted extra desktop rows. The log does not name them; the
    likely cause is the Riot and orphaned-game folders the app looks for on the real PC, which the test did not set to
    none. It is now set to none for that test, and a failure prints the row names.
  - "orphan: Epic game with manifest not orphaned": the test wrote the install path into the manifest JSON with four
    backslashes per separator instead of two. Linux paths have no backslashes, so it never showed there. (The same slip in
    the Steam library test is fixed.)
  - The old-app-data tests made symbolic links, which a normal Windows user may not do. They now fall back to a junction
    and print SKIP if neither can be made. (Without links one more folder is listed, so the expected row count follows.)
  - "appdata: nothing changed by the scan" failed in that run; the cause was not found in the code or the log (no code
    in that scan writes anything). The check now prints the first differing entries when it fails.
  - A guard that used `$IsWindows` (which 5.1 does not have) now uses the suite's own flag; a "read-only folder" test that
    needs `chmod` is skipped on Windows; the suite's source is ASCII only (non-ASCII test text is built from char codes).
  - A failing check prints a `reason:` line, SKIPs are counted, and an unexpected error is counted as a FAIL and the run
    continues instead of stopping. Six new checks guard these patterns.
  - CI: the experimental Windows job keeps its logs, lists FAIL/SKIP/reason lines in the job summary, and `.gitattributes`
    checks out `.ps1`, `.txt`, `.md`, `.yml`, `.sh` and `.cs` files with LF on Windows too.
  - Not yet verified at that point: the changed tests had not been re-run on Windows.
- Second run on the same Windows PC (the suite now continues past errors, so it ran to the end): 2572 passed, 7 failed,
  1 skipped. The app and the window behaved the same; no failure was shown to be an app bug. What each one looked like,
  and what 3.9.1 now does about it:
  - "appdata: nothing changed by the scan": the entry count was the same before and after (183/183) and no Reports folder was made; the
    differences shown were entries of folders (their own modified times), not files.
    The scan only reads (`GetFileSystemInfos`), and NTFS refreshes a folder's modified time lazily, so this is probably
    the test comparing folder times. The snapshot now compares file sizes and times plus the list of entries, not folder
    times, and a failure prints every difference. (Probable, not proven; the next Windows run will show it.)
  - An error from a test that made a symbolic link directly (not allowed for a normal user) stopped the checks after it
    in that block (81 checks). Links are now only made through the helper that falls back to a junction and prints SKIP,
    and each big `try/finally` block in the suite has its own trap, so one error is one FAIL and the run goes on.
  - Three more failures: two wake-summary checks, which listed one device per kind in an order that depends on the
    PowerShell version (equal counts), and "window undo all", which matches captured `Out-String` text that 5.1 can wrap
    at the console width (probable cause). Equal counts are now listed in name order (see Changed), captured text uses
    `-Width 4096`, and these checks print what they got and what they expected on failure.
  - "unreadable Firefox prefs.js" and "the whole sketchy check throwing": cause found in the third Windows run (below).
    The stand-ins now declare their parameters (Windows PowerShell 5.1 refuses a named parameter that a plain function
    does not declare), three tests run the real code with a prefs.js that really cannot be read (locked, and a folder) and
    with every part of the check failing, and a failure prints what was returned.
  - The suite now keeps everything it makes in the temp folder in one private folder and deletes it at the end, also when
    checks fail. The first two Windows runs left four `pctk-*` folders behind in the temp folder.
  - Not yet verified at that point: these test changes had not been run on Windows.
- Third run on the same Windows PC (the build with the changes above): 2668 passed, 4 failed, 1 skipped (the skip is the
  `chmod` read-only-folder test, which cannot run on Windows). The earlier failures "appdata: nothing changed by the scan",
  both wake-summary checks and "window undo all" passed. Of the four failures, none was an app bug:
  - "unreadable Firefox prefs.js" and "the whole sketchy check throwing": the app returned exactly the right single
    could-not-be-checked entry (the printed `got` line showed it), but the test read `.Count` of one object that came out
    of a script block, and in Windows PowerShell 5.1 a single custom object has no `.Count` (pwsh 7 returns 1). The check was
    false although the result was correct. The app always wraps these results in `@()`. The captures in the suite are now
    wrapped in `@()`, and a new test fails if a captured block whose result is counted or indexed is not wrapped.
  - Two "suite error" lines: `Remove-Item -Force` on a junction (made by the new fallback when a symbolic link is not
    allowed) threw "Object reference not set to an instance of an object" in 5.1, in the orphan-folder and the
    exe-search tests; the suite carried on at the next statement as designed. Links are now removed by a helper that uses
    the .NET call, which deletes only the link, and a test keeps direct `Remove-Item` on links out.
  - The suite's own temp folder was deleted at the end on the PC, and no `pctk-*` folder was left.
  - Not yet verified at that point: the fixes for these four had not been run on Windows.
- Fourth run on the same Windows PC (Windows PowerShell 5.1, the build with the fixes for the four failures above): 2673 passed,
  0 failed, 1 skipped. The skip is by design: the read-only-folder test needs `chmod`, which is not available on Windows.

## 3.9.0-public - 2026-12-06

Git tag `v3.9.0`.

- The USB stick check added in 3.8 (Tech tools in the window; text menu item 72) is not in this
  public copy. It compared a USB copy of the toolkit with official sidecar checksum files that
  sit next to the release zip, and those files are not published. Everything else is 3.9.0.
- One test that only covered that check was dropped, so the suite is 2557 passed, not 2558.
- Known problem, fixed in 3.9.1: the browser homepage checks in "Anything sketchy?" never ran (see above).

## 3.9.0 - 2026-12-02 (first public source copy)

- A tidy-up release: no new features and no change to what any fix or cleanup does.
- Clearer screens: one button style, red accent used the same way everywhere, shorter text, tidier technician panel.
- Same name for the same thing: Detailed check, Undo changes, Share summary; back links say Back.
- The visit report starts with a summary (checks run, changes made, skipped, undone) and prints cleanly.
- The text menu has group headers and numbers in order within each group (the numbers did not change).
- The guide (`toolkit/README.txt`) is split into four parts with a contents list.

Repository notes for this first public copy (not part of the 3.9.0 release itself):

- Machine-specific names, paths and fixtures from the author's own test PC were replaced with neutral ones.
- Internal design notes, release-packaging scripts and the compiled launcher `.exe` are not included.
  The launcher source and a build note are in `src/launcher/`.
- The built-in "never touch" defaults no longer name one specific tunnelling tool; add anything you want
  protected to `toolkit/never-touch.txt`.
- The test suite finds the app relative to its own location and no longer needs the author's folder layout.
  About 20 checks that only looked at the author's release zips, internal notes or the compiled `.exe`
  were dropped, so the count is 2558 instead of 2578.

## 3.8.0 - 2026-12-01

- One main flow: Simple > Check my PC > Fix ticked items. Clean, Gaming and Uninstall are under Advanced.
- One visit report (replaces the visit receipt, fix-it sheet and checkup report) and one "Since last time" page.
- New: Back up files first, Disk errors card, Upgrade options card, Defender's last full scan, Protected on this PC,
  live wallpaper protection, Smart App Control notice.
- Startup: security, anti-cheat and VPN stay protected; game launchers and chat apps are offered with an
  "ask the owner first" note.
- A broken never-touch file now blocks changes with a visible banner.
- Removed: the checkup reminder, the playbook, copying reports to the stick.

## 3.7.0 - 2026-12-01

- Customer-facing visit receipt after a job; read-only health trend table; a short "what actually helps" list for
  low-RAM / nearly-full small drives; optional checkup reminder (removed again in 3.8); copy never-touch lines from a
  USB stick.

## 3.6.1 and 3.6.0 - 2026-12-01

- Clean & speed up starts with nothing pre-ticked (3.6.1).
- Simple results split into Needs fixing / Worth a look / Fine; every fix row says what it changes and whether it can
  be undone; one-page checkup report; user-editable never-touch list (3.6.0).

## 3.5.0 - 2026-11-29

- Compare with the last check; report-only list of the top background CPU/RAM users in Gaming boost; fix-it sheets for
  gaming fixes, uninstalls and Simple fixes; read-only start when run from a USB drive.

## 3.4.0 - 2026-11-27

- One "Are your files backed up?" answer (File History, OneDrive folder backup, Windows Backup status), report only.
- Personal folders show a size and an Open folder button only; plain-English Windows Update status after opt-in.

## Older

3.3 and earlier: see [`toolkit/Toolkit/CHANGELOG.txt`](toolkit/Toolkit/CHANGELOG.txt).
