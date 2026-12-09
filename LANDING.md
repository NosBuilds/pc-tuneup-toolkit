# PC Tune-up Toolkit: a PC cleaner that asks first

**Free, open source (MIT), for Windows 10 and 11.** This is the first public release of a tool whose internal
history goes back to version 2.1.

If you have ever run a "PC cleaner" that found a scary pile of "problems", turned the screen red and then asked for
your card number, this is the opposite. It shows what it found in plain words, starts with nothing ticked (one exception: the leftovers
list after an uninstall ticks only clear matches), and changes nothing until you tick it and confirm.

[Download the release zip](https://github.com/NosBuilds/pc-tuneup-toolkit/releases) ·
[Source code and full README](README.md) · [Report a problem](https://github.com/NosBuilds/pc-tuneup-toolkit/issues/new/choose)

## The promise

- **Nothing is pre-ticked.** Check my PC only reads. You pick what to fix, then confirm. (One exception: after you
  uninstall an app, the "Delete leftovers?" window pre-ticks only items that clearly belong to that app, and
  nothing is deleted until you click.)
- **No fake score.** There is no "PC health 37%" and no scary counter. Results are grouped as *Needs fixing*,
  *Worth a look* and *Fine*, using fixed, documented thresholds
  ([the thresholds](toolkit/README.txt) are in the guide's "HEALTH THRESHOLDS" section).
- **A restore point first.** Before the first change it makes a Windows restore point (or uses one from the last
  24 hours). If it cannot, it says so and stops unless you type `CONTINUE`.
- **Undo.** Settings changes are recorded and can be put back (*Undo changes*, or `Undo.cmd`). Each fix says
  whether it can be undone. Deleted files and uninstalled apps cannot be brought back, and the app says so before
  you confirm.
- **Hands off your stuff.** Personal files, games and game saves, wallpaper, browser logins, and security and
  anti-cheat software are never touched. You can add your own never-touch list.
- **No upsell.** There is nothing to buy inside the app, no account and no nag screen.

## Nothing uploads, nothing downloads

The toolkit uses only what Windows already has (PowerShell and Windows' own tools). It does not download anything
and does not upload anything from your PC. Only a few optional checks use the network, and only when you choose them:

- the connection check (20 pings each to your router, `1.1.1.1`, `8.8.8.8` and `www.microsoft.com`, plus two DNS
  lookups of `www.microsoft.com`);
- comparing or syncing the clock with Windows' time server (`w32tm`);
- checking Windows Update for pending updates;
- *Repair Windows system files* (`DISM` may fetch clean Windows files from Windows Update);
- a Microsoft Defender quick scan (the toolkit only starts it; Defender's own cloud protection may contact
  Microsoft, as it can at any time).

Help links to Microsoft or graphics-driver pages open in your browser only if you click them.

## "Windows protected your PC" (SmartScreen): questions and answers

**Why does Windows warn me?** The launcher `PC Tune-up Toolkit.exe` is **not code-signed**. Signing certificates
cost money every year, and this is a free hobby project. SmartScreen warns about unsigned apps that few people
have run yet. The warning does not mean Windows found anything bad in it.

**How do I run it anyway?** Click *More info*, then *Run anyway*. Or double-click `Start.cmd` in the same folder,
which opens the same window without the .exe.

**How do I know the download is the real one?** The release notes in [CHANGELOG.md](CHANGELOG.md) list the zip's
SHA-256. In PowerShell: `Get-FileHash .\PC-Tune-up-Toolkit-3.9.1-public.zip -Algorithm SHA256`, then compare. The
.exe only starts the PowerShell scripts in the `Toolkit` folder. Its source is
[`src/launcher/Launcher.cs`](src/launcher/Launcher.cs) (under 100 lines), and every script is plain text you can read.

**Smart App Control or my antivirus blocks it.** Try `Start.cmd`. If that is blocked too, do not turn your
protection off for this app; it is not worth it. Use the PC's own Windows tools instead.

**Will it ask for admin?** It starts as a normal user. Checks and fixes that need admin are marked and stay locked
until you click *Restart as admin*, which shows the normal Windows prompt. If you say No, the read-only checks
still work.

## For solo repair techs

- **Runs from a USB stick.** Copy the extracted folder to a stick. Started from a USB repair drive, it begins
  read-only. Changes need a one-time "Allow changes on this PC" click on each PC.
- **Visit reports.** One HTML page per visit: what was checked, what was changed, what was skipped and what was
  undone. It prints cleanly, and *Since last time* compares with the previous check on that PC. Reports stay in a
  `Reports` folder next to the app. They can include the PC name and user name, so treat them as the customer's.
- **Shareable summary.** A text summary that hides the PC name, user names, serial numbers, MAC and IP addresses,
  network names and email addresses. Use it to ask for a second opinion, and read it before you send it. One gap: a
  PC or user name that is one or two characters, or exactly a common word such as `User` or `Admin`, is not hidden
  (the full list is in the [README](README.md#beta-testers-wanted)).
- **Customer-safe defaults.** Game launchers and chat apps at startup are only offered, with an "ask the owner
  first" note. *Back up files first* copies Desktop, Documents and Pictures to a USB drive (copy only).
- **Text mode** (`Start-TextMode.cmd`) for PCs where the window will not open.

## Beta testers wanted

Home users and solo techs: please try **Simple tab > Check my PC**, **one fix** and **one undo**, then tell us how
it went in a [beta feedback issue](https://github.com/NosBuilds/pc-tuneup-toolkit/issues/new?template=beta-feedback.yml).
Please attach the **shareable summary** (*Share summary* after the check), not a visit report, and read it before
you post it.

## A tech edition later (not available yet)

A paid edition for repair techs is being considered: branded visit reports with your shop name, and batch or USB
tooling for many PCs. It does not exist yet, there is nothing to buy, and nothing in the free toolkit will be locked
or removed for it. If you would use it, say what you need in a
[tech edition interest issue](https://github.com/NosBuilds/pc-tuneup-toolkit/issues/new?template=tech-edition-interest.yml).

## Honest limits

It is not code-signed, it has not been tested on every Windows setup, and it is not a virus remover or a driver
updater. See [Limitations](README.md#limitations) in the README. No warranty: see the [MIT License](LICENSE).
