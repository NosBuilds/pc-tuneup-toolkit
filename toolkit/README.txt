PC TUNE-UP TOOLKIT  v3.9.1
=========================================================================

NOTE: the release zip includes the compiled "PC Tune-up Toolkit.exe". A copy
of the source code does not; there, start the app with Start.cmd, or build
the .exe from src\launcher (see BUILD.md there). Wherever this guide says the
.exe, Start.cmd does the same.

CONTENTS
  Part 1 - Getting started
    WHAT IT IS
    BEFORE YOU START
    HOW TO START
    THE MAIN BUTTONS
    WHAT IT NEVER TOUCHES
    NEVER-TOUCH LIST
    UNDO AND REPORTS
    IF WINDOWS BLOCKS THE APP
    REQUIREMENTS
    NON-ENGLISH WINDOWS
  Part 2 - Cleaning, apps and backup
    OPTIONAL TWEAKS (OFF UNLESS YOU TICK THEM)
    GRAPHICS SHADER CACHES
    SPACE REPORT (LIST ONLY)
    UNINSTALL APPS
    OLD APP DATA (LEFTOVERS OF APPS REMOVED IN THE PAST)
    STRONG GPU FOR GAMES (OPTIONAL, ONLY ON PCS WITH TWO GRAPHICS CHIPS)
    BACK UP FILES FIRST
  Part 3 - Checks (read-only)
    CONNECTION CHECK (READ-ONLY)
    PAGE FILE CHECK (READ-ONLY, ADVICE ONLY)
    CRASH FINDER (READ-ONLY)
    STORAGE HEALTH (READ-ONLY)
    SLEEP AND BATTERY (READ-ONLY)
    BOOT TIME TREND (READ-ONLY)
    ONEDRIVE REPORT (READ-ONLY)
    SSD TRIM CHECK (READ-ONLY)
    DISK ERRORS AND UPGRADE OPTIONS (READ-ONLY)
    HEALTH THRESHOLDS
  Part 4 - Sharing and the welcome screen
    SHAREABLE SUMMARY (READ-ONLY)
    WELCOME SCREEN
  What's new in 3.9.1 and 3.9


=========================================================================
PART 1 - GETTING STARTED
=========================================================================


WHAT IT IS
A software-only tune-up app for Windows 10 and 11. It can run from a
folder or a USB stick. It uses PowerShell already built into Windows.
It does not upload anything from the PC, and it does not download or
install other programs. The only online steps are optional: a Windows
Update check, the connection check (20 pings each to your router, 1.1.1.1, 8.8.8.8
and www.microsoft.com, plus two name lookups of www.microsoft.com), the
clock comparison and clock sync (they ask a time server), the Defender
quick scan (Defender's own cloud protection may contact Microsoft), and
Windows' own file repair (DISM may fetch clean Windows files from
Windows Update). You can skip all of them. The health check never
goes online by itself. The full list is under REQUIREMENTS below.


BEFORE YOU START
If this came as a zip, right-click the zip > Properties > tick Unblock
> OK, then extract it. Do this before you open anything. It cuts down
on Windows warnings.


HOW TO START
1. Open the folder and double-click "PC Tune-up Toolkit" (the red
   lightning icon).
2. Windows may say "Windows protected your PC" because this app is
   home-made and is not digitally signed. That is expected. Click
   More info, then Run anyway.
3. The app opens in Simple mode (one Check my PC button). Switch to
   Advanced for the full set of cards and tools. The app opens even
   if you are not an administrator. Some checks and cleanup steps
   need admin rights; those say Needs admin. Click Restart as admin
   if you can.
   Windows will ask once "Do you want to allow this app to make
   changes?" Click Yes. If this Windows account is not an
   administrator, an admin password is required. If you are helping
   someone else, let them type it. Never write a password down. If
   you click No, the toolkit stays open in limited mode and does
   not keep asking.
4. On the Simple tab click "Check my PC". Tick what you want fixed,
   then click "Fix ticked items". Nothing is pre-ticked (one exception:
   after you uninstall an app, the leftovers list ticks only items that
   clearly belong to it, and nothing is deleted until you click). A restore
   point is made before the first change (if System Protection is
   off, the toolkit says so and asks before carrying on without one).


THE MAIN BUTTONS
Simple tab (the usual flow):
Check my PC             Read-only health check. Changes nothing. Usually
                        30 seconds to a couple of minutes. Results are
                        grouped as Needs fixing, Worth a look and Fine.
Fix ticked items        Applies only the items you ticked, after you
                        confirm. Settings can be undone.
Visit report            One page for the visit: what was checked, what
                        changed, what was skipped or undone.
Since last time         What changed since the previous saved check on
                        this PC, plus the list of saved checks (free
                        space and, on laptops, battery). No score.

Advanced tab:
Detailed check          Every health card, with buttons for the
                        connection check, Windows file check, Defender
                        quick scan and the wireless report. Device and
                        app troubleshooters (Camera, Bluetooth, Audio,
                        Printers and similar) sit in one collapsed
                        Troubleshooters group.
Clean & speed up        Tick exactly which cleanups to run. Nothing is
                        pre-ticked, including temporary files. Optional
                        tweaks stay off until you tick them; see
                        OPTIONAL TWEAKS below.
Gaming boost            Gaming check and one-click safe fixes. Memory
                        Integrity and Virtual Machine Platform are
                        report only: the toolkit never changes them.
Uninstall apps          Runs each app's own uninstaller for the ones you
                        tick. Can't be undone. See UNINSTALL APPS below.
Undo changes            Undo this toolkit's settings changes.
Back up files first     Copies Desktop, Documents and Pictures to a USB
                        drive. See BACK UP FILES FIRST below.
Run the full safe cleanup in one go  Everything in one go: report,
                        restore point, junk cleanup, Recycle Bin (asks
                        first), startup apps (you choose), after report.
Tech tools              For the technician: Visit report, Since last
                        time, Tech handoff page, Back up files first,
                        Protected on this PC, Copy never-touch from a
                        USB stick.


WHAT IT NEVER TOUCHES
Your personal files, photos, documents, Downloads, and games. Browser
passwords, cookies, history, bookmarks, and saved logins. It never
closes or kills a browser, and it never removes extensions. It never
turns off Defender, the firewall, Windows Update, UAC, or services.
It never changes BIOS settings or installs drivers. Security software
and game launchers cannot be turned off or uninstalled. The Recycle
Bin is emptied only if you say yes. Edge WebView2 is never removed.


NEVER-TOUCH LIST
The toolkit ships with built-in protections that apply on any Windows
10 or 11 PC: common game launchers (Steam, Epic, Riot, Battle.net, EA,
Ubisoft, GOG, Xbox, BsgLauncher), game saves and worlds (including
.minecraft), wallpaper files (and this PC's current wallpaper, read
when the app starts), Edge WebView2, drivers and runtimes. Security,
anti-cheat and VPN/remote-access software is never turned off at
startup. Game launchers and chat apps (Steam, Discord and similar) CAN
be offered at startup on a customer PC, never ticked, with an "ask the
owner first" note; add "startup only: <name>" to never-touch.txt to
keep one on.
See exactly what is protected with Advanced > Protected on this PC.

To protect extra programs or folders on this PC, edit never-touch.txt
in the same folder as Start.cmd (or add never-touch.json).
One name or path fragment per line. Lines that start with # are ignored.
Put "startup:" in front of an item that must also never be turned off
at startup. Put "startup only:" in front of an app that should only be
kept on at startup (a short name like Steam then cannot protect other
apps by accident). Paths with spaces and non-English characters are
fine. Examples:

  C:\Tools\My Bot
  startup: MyWatchdog
  startup only: Steam

The built-in list is always applied. Your file only adds to it. The
toolkit never uses a hard-coded path or user name for a specific PC.
If never-touch.txt or never-touch.json exists but cannot be read (or
the .json is broken), the toolkit shows a banner and changes NOTHING
until the file is fixed or removed. Checks, reports and Undo still work.


UNDO AND REPORTS
Settings this toolkit changes (startup apps, scheduled logon/boot
tasks you chose to disable, optional Chrome/Edge background and
network adapter power-saving tweaks, power plan, Game Mode, Game Bar
captures, GPU scheduling, monitor refresh rate, mouse acceleration,
Fast Startup, restore points turned on, and similar) can be
put back from the Undo button, or by double-clicking Undo.cmd. Deleted temporary
files cannot be undeleted; a restore point is made first, and you can
also use System Restore.

Reports are saved in a Reports folder next to the app (or on the USB
stick), in a folder named after the PC and the date. Each visit has one
visit report (visit-report.html); you can copy it to the Desktop so the
customer keeps a copy when the USB stick is removed. The Done page has
a "Copy the visit report to the Desktop" box; it starts unticked, and
the copy is made only when you tick it. The text menu asks "Copy the
before/after report to the Desktop?" with No as the default. A copy on
the Desktop is not scrubbed: the file name starts with "PC Tune-up" and
the PC name, and the report itself can include the PC name. Reports can
include the PC name, user name, and installed app names, so treat them
as private.


IF WINDOWS BLOCKS THE APP
Use Start.cmd if Windows or antivirus blocks the .exe. Start-TextMode.cmd
opens a numbered text menu instead of the window. Undo.cmd opens Undo
on its own.

Smart App Control (Windows 11): when it is on, Windows blocks apps it
cannot vouch for, and this toolkit is not code-signed. There is no
per-app exception, and Start.cmd may be blocked too. The app shows a
plain message when it detects Smart App Control. Do not turn Smart App
Control off just to run this toolkit (it cannot be turned back on
without resetting Windows); help that PC another way.


REQUIREMENTS
Windows 10 or 11. An administrator account (or an admin password) is needed for cleanup and for checks that say Needs admin; you can still open the toolkit without it.
No extra software. Nothing is downloaded or uploaded. Only these
optional checks use the network, when you choose them: the connection
check, the clock comparison and clock sync (w32tm), the Windows Update
check, the Windows file repair (DISM may fetch files from Windows
Update), and the Defender quick scan (Defender's own cloud protection
may contact Microsoft). Links open in your browser only if you click.

To run it from a USB stick, copy the whole folder to the stick and
keep Start.cmd and "PC Tune-up Toolkit.exe" (if you have it) next to
the Toolkit folder.


NON-ENGLISH WINDOWS
Where Windows only answers in words (powercfg, vssadmin, DISM, SFC,
fsutil), the toolkit reads the English wording only. Any other wording
shows "not read", never a guessed answer. Numbers, error codes, event
IDs and registry values are read the same in every language.


=========================================================================
PART 2 - CLEANING, APPS AND BACKUP
=========================================================================


OPTIONAL TWEAKS (OFF UNLESS YOU TICK THEM)
In Clean & speed up, every box starts unticked, including the usual
cleanups. These extra tweaks were already off by default:

Stop Chrome and Edge starting in the background  Uses official
    Chrome and Edge policies so those browsers do not keep running
    after you close them, and turns off their auto-start entries.
    Chrome and Edge stay installed. Edge WebView2 is never touched.

Keep network adapters from sleeping  Turns off power-saving on
    physical Ethernet and Wi-Fi adapters only, so Windows is less
    likely to drop the connection. Virtual adapters are not changed.

Turn off hibernation  Runs the built-in "powercfg /h off", which
    deletes hiberfil.sys (often several GB). This also turns off Fast
    Startup and the Hibernate option. Needs admin. Skipped when
    hibernation is already off. Undo runs "powercfg /h on".

Remove Chrome's on-device AI model  Sets the official Chrome policy
    GenAILocalFoundationalModelSettings = 1 (do not download the model)
    for all users, then deletes the OptGuideOnDeviceModel folder in
    the Chrome profile. Needs admin, and Chrome must be closed (it is
    skipped if Chrome is open; the toolkit never closes it). Undo puts
    the policy back as it was. The deleted model folder itself cannot
    be restored, but Chrome downloads it again once the policy no
    longer blocks it.

Turn on restore points  Turns on System Protection for the system
    drive (Enable-ComputerRestore) and limits its space to about 5% of
    the drive (vssadmin resize shadowstorage /MaxSize=5%). It runs
    before the restore point step, so the job's own restore point can
    then be made. Needs admin; locked and marked "Needs admin"
    otherwise. Shown as "already on" (and not tickable) when it is on,
    and left alone when a policy turns it off. Undo puts back the old
    space limit and turns protection back off; Windows can delete the
    restore points on that drive when it is turned off.

Turn off Fast Startup  Sets
    HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Power
    HiberbootEnabled to 0, so Shut down is always a full shut down.
    Hibernation itself is not changed. Needs admin. Shown as "already
    off" (and not tickable) when Fast Startup or hibernation is
    already off. "Turn off hibernation" also turns Fast Startup off,
    so ticking one of the two unticks the other, and if both run the
    second finds nothing to do. The old value is saved first; Undo
    puts back the exact old value, or removes it if it was not there.

Optimize SSDs now (TRIM)  Runs Windows' own "Optimize-Volume -ReTrim"
    on SSDs only. Hard drives and drives of unknown type are skipped,
    and nothing is ever defragmented. Needs admin. There is nothing to
    undo: TRIM only tells the SSD which space is already free.

Turn off mouse acceleration  Turns off "Enhance pointer precision"
    for the current user: HKCU\Control Panel\Mouse MouseSpeed,
    MouseThreshold1 and MouseThreshold2 are set to 0 (the Windows
    defaults are 1, 6 and 10) and applied straight away, so no sign-out
    is needed. No admin needed. The old values are saved in the job's
    undo record (Reports folder) first, and Undo puts them back exactly.
    Gaming boost also shows a read-only "Mouse acceleration" card with
    its own button; it is never part of "Apply safe fixes", because
    acceleration on or off is a personal preference.

Repair Windows system files  Runs Windows' own
    "DISM /Online /Cleanup-Image /RestoreHealth", then "sfc /scannow".
    Needs admin; without admin rights the box is locked and marked
    "Needs admin". Takes 10 to 30 minutes or more, and it is never
    stopped part-way (Stop waits until it finishes). DISM may download
    clean Windows files from Windows Update. The full output is saved in
    the job's Reports folder (windows-file-repair_<date>.log) and the
    result is summed up in plain words. There is nothing to undo: it
    only puts back damaged Windows files from Microsoft's own copies.
    The quick read-only check (DISM /CheckHealth, about a minute) is on
    the "Windows system files" card in Check this PC and in text menu
    item 29.

Scan drives for file system errors  Runs Windows' own "Repair-Volume
    -Scan" on fixed NTFS drives. Scan only: it never uses -SpotFix or
    -OfflineScanAndFix and never runs chkdsk, so nothing is fixed,
    nothing needs a restart, and there is nothing to undo. Needs
    admin. A few minutes per drive.

Hibernation, Fast Startup, restore points, the Chrome/Edge background
tweak, network adapter power-saving, the Chrome policy and mouse
acceleration can be undone
(except the deleted Chrome model folder, as above). None of these are
part of "Run the full safe cleanup in one go".


GRAPHICS SHADER CACHES
The shader-cache step clears NVIDIA, AMD and DirectX shader caches.
For AMD it only touches these exact folders when they exist:
DxCache, DxcCache, Dx9Cache, VkCache, GLCache and OglpCache under
%LOCALAPPDATA%\AMD and %USERPROFILE%\AppData\LocalLow\AMD. Only the
files inside are deleted; the folders stay. Files in use are skipped.
Games rebuild these caches, so the first launch can be a little
slower. AMD's own reset guide:
https://www.amd.com/en/resources/support-articles/faqs/DH3-012.html


SPACE REPORT (LIST ONLY)
Check this PC and the before/after report show where the disk space
goes: your user folder, Desktop, Documents, Downloads, Pictures,
Videos, Music, app data, Program Files, ProgramData, and the biggest
folders inside them. They also list installed games found from Steam
(all library folders), Epic, Riot, Battle.net (including games with
no uninstall entry, such as Overwatch), Escape from Tarkov, EA/Origin, GOG,
Ubisoft, Rockstar and Xbox (XboxGames on every drive), with sizes and
the last-played or last-changed date when available. Sizes are
measured with Windows' own robocopy in list mode (nothing is copied),
without following folder links.
This is a list only: there are no uninstall or delete buttons here.
To remove an app, use Uninstall apps (see below).
Personal folders, games, game worlds and saves (for example
Minecraft), game launchers and wallpapers are marked Protected and are
never cleaned. To get space back from a game, uninstall it from its
own launcher.

The report also shows the hibernation file size, the Chrome on-device
AI model size, and, when the toolkit runs as administrator, notes
about restore-point (shadow copy) storage and NVIDIA/AMD driver
installer leftovers when they use 2 GB or more. Those are notes only;
nothing is deleted. Without admin rights that check is skipped and the
report says so.


UNINSTALL APPS
Uninstall apps (in the window) or menu item 23 (in Start-TextMode.cmd)
lists the apps installed on this PC, biggest first:
- Desktop apps from the Windows uninstall list (all users and this
  user). Hidden system parts, sub-components and updates are left out.
- Store apps for this user, and Store apps set up for all new users
  when the toolkit runs as administrator.
- Riot games that the Riot Client installed without a Windows
  uninstall entry (read from ProgramData\Riot Games\Metadata). They
  are removed with Riot's own command (RiotClientServices.exe
  --uninstall-product=<game> --uninstall-patchline=<patchline>).
Each row shows the name, publisher, version, size (as the app reports
it, or measured from its install folder) and the install date. Search
by name or publisher, and filter by All apps, Desktop apps, Store apps
or Hide protected.

How it works:
1. Nothing is ticked for you. Tick the apps you want gone and click
   "Uninstall selected".
2. A confirm box lists exactly what will be removed. An uninstall
   can't be undone: to get an app back you have to reinstall it.
3. Each app's own uninstaller runs, one at a time (the quiet uninstall
   command when the app has one). Store apps are removed the Windows
   way. Some uninstallers open their own window: follow its steps.
   If one gets stuck, click "Skip this app"; after 10 minutes the
   toolkit moves on by itself. It never force-closes an uninstaller.
   "Stop after this app" ends the run early.
4. Apps installed for all users need administrator rights. Without
   them they are marked "Needs admin" and skipped, and nothing else
   changes. Choose Restart as admin and say Yes to fix that.
5. When an app is really gone, the toolkit looks for leftovers: its
   install folder, folders named after it in Program Files,
   ProgramData and AppData, and its registry keys. Only items that
   clearly belong to that app are ticked; folders shared by a
   publisher with other installed apps are never offered. Deleted
   folders can't be restored. Registry keys are saved to a .reg file
   in the report folder first, so Undo can put them back.

Protected apps can't be ticked. They have a red Protected badge with
the reason:
- League of Legends and Teamfight Tactics (they share files; remove
  them from the Riot Client), and any Riot game in League's folder
- Game launchers: Steam, Epic Games, Riot Client and Vanguard,
  Battle.net, EA app and Origin, Ubisoft Connect, GOG Galaxy,
  Rockstar Games Launcher, Xbox app and Gaming Services
- Anti-cheat software (Easy Anti-Cheat, BattlEye and similar)
- Microsoft Edge and Edge WebView2
- Drivers and hardware software from NVIDIA, AMD, Intel and Realtek
  (graphics, chipset, audio), and device drivers (controller, mouse,
  headset and similar)
- Visual C++, .NET and Java runtimes, DirectX and XNA
- Windows components and the Microsoft Store
- Minecraft and anything from Mojang (launcher, Java and Bedrock
  editions), so worlds are never lost
- Python (other programs, such as scripts and bots, depend on it)
- This toolkit, and anything named on this PC's never-touch list
Other apps, such as Discord, Tailscale or EA SPORTS games, can be
uninstalled. Apps that control a mouse, keyboard or headset (Corsair
iCUE, Logitech G HUB, Razer Synapse, SteelSeries GG and similar) can be
uninstalled too, but show a note: their lighting and macros may reset.
The device drivers themselves stay protected. Game saves and worlds (.minecraft, Saved Games,
Documents\My Games, Minecraft server folders) and wallpapers are
never offered as leftovers.

Orphaned game folders: game folders that their launcher no longer
tracks (no launcher record and no Windows uninstall entry, but the files
are still there) are listed too, labelled "Orphaned folder", with the
size, the last-changed date and the reason (for example "Riot Client no
longer tracks this game"). Found for Riot games (Riot install folders
checked against ProgramData\Riot Games\Metadata; the game's Metadata
folder is removed with it) and Epic games (Epic install folders checked
against the Epic launcher's manifests). Other launchers are not checked.
Only folders that look like a game install and are at least 200 MB are
shown, never ticked. Choosing one DELETES THE FOLDER DIRECTLY (no
uninstaller runs). That can't be undone; reinstall the game from its
launcher if you want it back. Never offered, and refused again right
before deleting: saves, worlds and wallpaper; launcher folders (Riot
Client, Steam and its libraries, Epic launcher, Battle.net, EA app,
Ubisoft Connect, GOG Galaxy, Rockstar, BsgLauncher, XboxGames,
WindowsApps); League of Legends and TFT; drive roots, C:\Riot Games,
ProgramData\Riot Games, Program Files and user profile folders; and any
folder with a link (junction) inside it.

The job's report folder gets removed-apps.html and removed-apps.json:
each removed app with its version, publisher, time and where to
reinstall it. The before/after report has a "Removed apps" section
with the space freed.


OLD APP DATA (LEFTOVERS OF APPS REMOVED IN THE PAST)
"Old app data" (in Uninstall apps, and on the "Where the space goes"
card) or menu item 27 (in Start-TextMode.cmd) lists folders that apps
you removed long ago left behind. Only the top-level folders of
AppData\Roaming, AppData\Local, AppData\Local\Programs, ProgramData,
Program Files and Program Files (x86) are looked at.

A folder is shown only when ALL of these are true:
- No installed app (Windows uninstall list or Store) has its name or
  publisher, and no installed app, service, scheduled task, startup
  item or running program has its files inside it.
- Nothing inside it, at any depth, has changed for 90 days or more.
- It is 50 MB or more.
- Its app is not still on the PC: no folder with the same (or a known
  related) name and a program (.exe) in it in AppData\Local\Programs,
  AppData\Local or Program Files. Some caches are matched to their app
  directly (citizenfx to FiveM; AcTools Content Manager and ac-cef-layer
  to Assetto Corsa, found through Steam).
  A folder that is itself shown as left over doesn't count as that
  program.
- No file in it is in use, and it holds no link (junction).
Smaller folders free little space, and newer ones may still be in use,
so they are not shown. Folders owned by Windows itself, folders with game saves or profiles (Saved,
SaveGames, Saves, profiles, *.sav), wallpaper, a name like an installed
game, and folders of Microsoft, Windows, NVIDIA, AMD, Intel, Realtek,
browsers, Python, Minecraft, Discord, anything on the never-touch list
and every game launcher
(Riot, Epic, Steam, Battle.net, EA, Ubisoft, GOG, Battlestate) are never
shown.

Some rows carry a short note saying what the folder is used for.
"Likely leftover" means nothing on the PC matches it. "Not sure" means
its name looks a bit like an installed app; check before removing it.
Nothing is ticked for you. Ticked folders go to the RECYCLE BIN ONLY, so
you can restore them. Every check runs again right before a folder is
moved. If Windows can't put a folder in the Recycle Bin (the drive
has none, the bin is turned off, or the folder is too big for it), it
is left and marked "Remove manually". Program Files folders are LIST
ONLY in this version: they have no tick box and the toolkit never
removes them. A list of every folder moved to the Recycle Bin is saved
as Reports\old-app-data-recycled.csv.

Some folders (often in ProgramData) can only be deleted by an
administrator. When the toolkit isn't running as administrator, those
rows get the same "Needs admin" badge as in Uninstall apps and have no
tick box (text menu: tagged [needs admin] and refused). To include
them, choose Restart as admin and say Yes to the Windows prompt;
they then go to the Recycle Bin like the others. This check
only reads the folder's permissions; nothing is written to test them.
If the permissions can't be read, the row counts as "Needs admin".


STRONG GPU FOR GAMES (OPTIONAL, ONLY ON PCS WITH TWO GRAPHICS CHIPS)
On laptops and PCs with both a built-in graphics chip and a separate
one, Gaming boost shows a "Graphics chip for games" card. On a PC
with just one graphics card it does not appear. "Choose games" lists
the installed games with the exact program each one would set.
Nothing is ticked for you. Games whose main program can't be found
for sure can't be ticked, and a game you already set to power saving
yourself is left alone. It writes the same per-user setting as
Windows Settings > System > Display > Graphics (no admin needed), and
any other flags already stored there are kept. A game's own
graphics-card setting, a laptop's MUX switch or "discrete GPU only"
mode, or the NVIDIA or AMD app can override it. Microsoft does not
document this setting's format; it is described by third parties.
Undo puts each game back exactly as it was, or removes the setting if
there was none.


BACK UP FILES FIRST
Copies the folders you tick (Desktop, Documents, Pictures; nothing is
ticked for you) to a USB drive, into "PC Backups\<PC name>\<date>".
It uses robocopy, built into Windows, in copy-only mode: never /MIR,
/PURGE or /MOVE, and files already on the stick are never overwritten.
A preview (robocopy /L) and a free-space check run first. OneDrive
files that are only in the cloud are skipped, so nothing is
downloaded. On a FAT32 stick, files of 4 GB or more are skipped and
the preview says how many.


=========================================================================
PART 3 - CHECKS (READ-ONLY)
=========================================================================


CONNECTION CHECK (READ-ONLY)
On the "Connection" card in Check this PC (and text menu item 28).
Pings your router (the default gateway), 1.1.1.1, 8.8.8.8 and
www.microsoft.com 20 times each with Windows' own ping, and times a
name lookup (DNS) twice: a first lookup and a repeat. Shows the average and highest delay, jitter (how
much the delay jumps between pings), lost pings, the lookup time, and
whether the PC is on Wi-Fi (with the signal) or a network cable. Then
it says in plain words where the trouble starts, for example "your
router is fine, the delay starts past it". Thresholds: the router
part is flagged at 3% lost pings, an average over 5 ms on a cable or
20 ms on Wi-Fi, or jitter over 5 ms on a cable or 15 ms on Wi-Fi. The
internet part is flagged at 2% lost, an average over 80 ms or jitter
over 20 ms. Lookups are judged on the repeat: over 150 ms is called
slow (the first lookup can include start-up time, so it is shown but
not judged). Wi-Fi under 50% signal
is called weak. Many routers and some networks block pings; the check
says so instead of guessing. About a minute. Nothing is changed.


PAGE FILE CHECK (READ-ONLY, ADVICE ONLY)
The "Page file" card in Check this PC (and text menu item 31) reads
Windows' page file settings and use. It flags: no page file at all;
a fixed size under 4 GB (or smaller than the RAM on PCs with 8 GB or
less); a page file that was 90% or more full since the last restart;
and a page file on a drive with under 3 GB or under 5% free. It only
gives advice ("Automatically manage paging file size for all drives"
is the safe choice) and can open Windows' Performance Options; it
never changes the page file.


CRASH FINDER (READ-ONLY)
The "Crashes and freezes" card in Check this PC (and text menu item
32) reads the last 14 days of Windows' own logs: app crashes and
freezes (Application Error 1000, Application Hang 1002), blue screens
(Windows Error Reporting 1001 and Kernel-Power 41 with a stop code),
sudden power cuts (Kernel-Power 41 with no stop code, EventLog 6008),
GPU driver resets (Display 4101 and the NVIDIA, AMD and Intel display
drivers' own errors) and hardware errors (WHEA-Logger), plus
Reliability Monitor when Windows collects it. Repeats are grouped by
app and the file it failed in, by stop code, or by graphics driver,
with a count and the last date. Apps in game folders are marked
"(game)"; store apps such as the EA, Steam or Riot clients are marked
"(game launcher)". Kernel-Power 41 with stop code 0 means
the PC lost power, was hard reset, or the power button was held down;
the logs can't show which, so the toolkit never names a cause such as
the power supply for certain. A GPU driver reset means Windows
restarted the graphics driver after it stopped responding; likely
causes are the driver, overheating, an unstable overclock, or a bug in
the game. If a log or the Reliability Monitor data can't be read, the
card says "Not checked", never Good. "Show all" lists every group, and
"Open Reliability Monitor" opens Windows' own view. Nothing is changed.
Thresholds: needs attention for any blue screen, 3 or more power cuts
or GPU driver resets, or 3 or more hardware errors; worth a look for 1
or 2 power cuts, GPU driver resets or hardware errors, one app crashing
or freezing 3 or more times, or 8 or more app crashes and freezes in
total.


STORAGE HEALTH (READ-ONLY)
The "Storage health" card in Check this PC (and text menu item 33)
shows each drive's status from Windows (Get-PhysicalDisk: health,
operational status, SSD or HDD, NVMe/SATA/USB) and its reliability
counters (Get-StorageReliabilityCounter: wear, temperature and
uncorrected read/write errors). Windows only shows the counters to
administrators, and USB drives and drives behind a RAID controller
don't report them. Without admin rights, Windows' own drive status
(Healthy / OK, readable by anyone) is used as a basic check: a Healthy
drive's card, text result and report badge read "Good (basic check)",
not just "Good", with a line saying the wear and
error counters were not read and the usual "Needs admin" badge. When
running as administrator and the counters are still missing (RAID, or
a drive that doesn't report them), the drive is "Not checked" with the
reason, never Good. USB drives keep their own note. It only says a
drive may be failing when Windows itself reports it as not Healthy,
wear is 90% or more of its rated life, or there are 50 or more
uncorrected errors. Borderline numbers (wear 70% or more, 1 to 49
uncorrected errors, 70 C or hotter) are "Worth a look" with advice to
back up your files. USB drives are listed but do not count. Nothing is
changed.


SLEEP AND BATTERY (READ-ONLY)
The "Sleep and battery" card in Check this PC (and text menu item 34)
shows what woke the PC last (powercfg /lastwake), any wake timers
(powercfg /waketimers), and the devices allowed to wake it (powercfg
/devicequery wake_armed), with plain advice such as "your mouse can
wake the PC". What keeps the PC awake right now (powercfg /requests)
needs administrator rights, so without them it shows the "Needs
admin" badge. On laptops, Windows' battery report (powercfg
/batteryreport /xml) is written to a temporary file, read (capacity
when new vs now = wear, plus charge cycles when reported) and then
deleted; nothing goes in Reports. Desktops just get "No battery".
Buttons open Device Manager or Windows' power settings. Nothing is
changed. Battery: worth a look over 20% wear, needs attention over 40%
(the same as the Battery row).


BOOT TIME TREND (READ-ONLY)
The "Boot time trend" card in Check this PC (and text menu item 35)
reads Windows' own startup log (Diagnostics-Performance) for the last
30 days: event 100 gives each startup time (latest, median and trend:
newer half vs older half), and events 101 to 110 name the apps,
drivers, services and other steps that slowed startup, with the delay
Windows measured. Windows only lets administrators read that log, so
without admin rights the card says "Not checked" with the "Needs
admin" badge; an empty log is also "Not checked", never Good. Fast
Startup (a shut down then power on) is partly a resume, so those
starts are quicker and may not be logged like restarts; the card notes
this. Worth a look if the typical startup is 90 s or more, or recent
startups are at least 25% and 10 s slower than older ones. It replaces
the old "Slow-startup report" card (text menu item 24 still shows the
old list).


ONEDRIVE REPORT (READ-ONLY)
The "OneDrive" card in Check this PC (and text menu item 36) shows
whether Desktop, Documents and Pictures are redirected into OneDrive
(read from HKCU User Shell Folders), and how much of OneDrive is
online-only versus kept on this PC. It uses only the folder listing
(each file's attributes and size, as File Explorer shows them): files
are never opened, read or hashed, because opening an online-only file
makes OneDrive download it. Folders that are themselves online-only
are counted, not listed. The count stops after 200,000 files or 20
seconds (8 in the quick check) and then says "estimate". If OneDrive
is not installed or not signed in, the card is Info only, never Good;
if a folder still points into OneDrive while it is signed out, it is
Worth a look. It explains that a "missing" file may be online-only or
in the OneDrive recycle bin. Buttons: "Open OneDrive folder" opens
your OneDrive folder in File Explorer, and "About online-only files"
opens Microsoft's Files On-Demand help page. The toolkit never starts
OneDrive itself, and nothing is ever signed out, unlinked, moved,
pinned or freed up.

FAST STARTUP (READ-ONLY CARD, OPTIONAL TURN-OFF)
The "Fast Startup" card (text menu item 37) shows the HiberbootEnabled
setting for everyone: on, off, not set, or already off because
hibernation is off. Turning it off is the optional "Turn off Fast
Startup" box above.

CONTROLLED FOLDER ACCESS BLOCKS (READ-ONLY)
Only when Controlled Folder Access (ransomware protection) is on, or
Microsoft Defender logged a block (event 1123) in the last 30 days,
the card (text menu item 38) lists the apps that were blocked and the
folders they tried to change, with a button that opens Windows
Security > Ransomware protection. Otherwise it is one Info line. The
toolkit never changes Controlled Folder Access or its allowed apps.

DISK CHECK: DIRTY FLAG (READ-ONLY, OPTIONAL SCAN)
The "Disk check (dirty flag)" card (text menu item 39) reads each
fixed drive's dirty flag from Windows' own volume data (Win32_Volume,
the same in every Windows language). Windows only gives that to
administrators for the system drive; then "fsutil dirty query" is the
fallback, and only its exact English answer is used - any other
wording shows "not read", never an error. So without admin rights the
card shows the "Needs admin" badge (and "Good (basic check)" when
nothing else was found). Anyone can read the rest: Windows' own volume
health (Healthy or not) and NTFS problems in the System log for the
last 30 days: event 55 (file system structure is corrupt) and event 98
at warning or error level (the volume needs a repair). Event 98 as
plain information ("volume is healthy") is logged at every start and
is not counted. A dirty drive needs attention; NTFS errors or a volume
that is not Healthy are worth a look (3 or more errors, or a repair
warning, need attention). The optional scan is "Scan drives for file
system errors" above.

RESTORE POINTS (READ-ONLY CARD, OPTIONAL TURN-ON)
The "Restore points" card (text menu item 40) shows whether System
Protection is on for the system drive, the latest restore point (Get-
ComputerRestorePoint) and the space it uses (shadow storage). The last
two need admin, so without admin rights a drive with protection on is
"Good (basic check)" with the "Needs admin" badge. Off is worth a
look, with the optional "Turn on restore points" box above. A button
opens Windows' System Protection settings.

The job's own restore point: Windows only makes one restore point per
24 hours, so if one was made in the last 24 hours (by Windows Update
or anything else) the toolkit uses it as the job's safety net and says
so, instead of lifting that limit. If System Protection is off, it
never turns it on by itself any more: it warns clearly and asks before
carrying on without a restore point.


SSD TRIM CHECK (READ-ONLY)
The SSD TRIM card shows whether TRIM is on (fsutil behavior query
DisableDeleteNotify) and whether Windows' scheduled drive optimization
task is on. It changes nothing; the optional "Optimize SSDs now" box
above is the only action.


DISK ERRORS AND UPGRADE OPTIONS (READ-ONLY)
Disk errors: storage-driver events 7, 11, 15, 51, 129 and 153 in the
Windows System log from the last 30 days (readable without admin).
Upgrade options: memory slots used and free, the maximum memory the
board reports, board and BIOS version. Laptops: memory is often
soldered, so check the maker's manual. Free M.2/SATA bays can't be read
from Windows.


HEALTH THRESHOLDS
Check this PC uses simple fixed thresholds. There is no overall score.

Disk space (system drive, and other fixed drives except the toolkit's
own USB stick): Needs attention if free space is under 10% or under
10 GB. Worth a look if under 20% or under 25 GB.

Startup load (Run keys, Startup folders, and non-Microsoft logon/boot
scheduled tasks): Worth a look if more than 8 are enabled. Needs
attention if more than 15 are enabled.

Memory (RAM): Worth a look if 75% or more is in use, or if the PC has
under 8 GB. Needs attention if 90% or more is in use.

Drive health: see STORAGE HEALTH above. Needs attention if Windows
reports the drive as not Healthy, wear is 90% or more used, or there
are 50 or more uncorrected errors. Worth a look if wear is 70% or
more, there are 1 to 49 uncorrected read/write errors, or the drive is
70 C or hotter. Without admin rights a Healthy drive is Good as a
basic check (counters marked Needs admin); as administrator, Not
checked (never Good) when the counters can't be read. Windows on a spinning HDD is "worth a look" (an SSD is the biggest speed upgrade).

Battery (laptops): Worth a look if it holds under 80% of its original
charge. Needs attention if under 60%. The battery report is read from
a temporary file that is deleted straight away.

Virus protection: Needs attention if real-time protection is off and
no other antivirus is registered, or the firewall is off. Worth a look
if Defender virus definitions are more than 7 days old.

Graphics driver: Worth a look if the driver is more than about 6 months
old (180 days). Needs attention if more than about 12 months old
(365 days), or only the Microsoft Basic Display Adapter is installed.

Time since restart: Worth a look if more than 72 hours, or a restart is
waiting to finish updates. Needs attention if more than 14 days
(336 hours). Fast Startup means Shut down may not reset this; Restart
does.

Anything sketchy?: Report only. Unexpected remote-access apps (for
example AnyDesk or TeamViewer), unusual browser homepage/search/policy
settings, and extensions not from an official store are marked "worth
a look". Nothing is removed automatically.

Recent crashes: see CRASH FINDER above (the "Crashes and freezes"
card). Not checked (never Good) when a log or the Reliability Monitor
data can't be read.

Devices: Worth a look if Device Manager reports a problem (disabled
devices are not listed). Known harmless entries are explained in plain
English and do not count as a problem. The first one is the Synthetic
Gamepad (error code 28) added by the Xbox app / Gaming Services: a
known Microsoft bug that is safe to ignore or disable in Device
Manager.


=========================================================================
PART 4 - SHARING AND THE WELCOME SCREEN
=========================================================================


SHAREABLE SUMMARY (READ-ONLY)
After "Check this PC", the "Share summary" button (text
menu item 41) makes a short plain-text summary to paste in a chat or
forum: at a glance, what to do next, Windows version, processor,
memory, graphics, drive space, the full text of cards that need a
look, and titles only for cards that look fine. The full summary
(every card's full text) is one click away (or one extra yes in the
text menu; no is the default). It starts with "Made by PC Tune-up
Toolkit v3.9.1, nothing was changed to make this." Work or school is
never included. Before it is shown or saved, it
hides the PC name, user names, serial numbers (PC, board, drives),
drive volume serials, MAC addresses, IPv4 and IPv6 addresses, Wi-Fi
and network names, email addresses, and printer, audio, Bluetooth
and camera device names. Something that only looks like
an address (for example a version number like 10.0.0.1) is hidden too.
Not hidden: a PC name, user name or serial that is only one or two
characters, or that is exactly a common word (user, users, admin,
administrator, guest, public, default, system, windows, microsoft,
network, ethernet, wifi, workgroup, none, n/a, all zeros) or factory
filler such as "To be filled by O.E.M.", so ordinary words are not
blanked out. A user called User shows; Admin-PC does not.
Checks that only run when you ask (the connection check, the
Windows system file check, and the wireless network report) are listed
on one "Not run:" line, and the
"start as admin" hint is said once at the end ("Some checks need
admin: ..."). Devices that can wake the PC are a count plus their
kind, for example "8 devices can wake the PC (mostly mice and
keyboards)", or it says the kind is not clear from the names.
"Copy text" copies and says "Copied" without closing the window.
It is saved as a .txt in the Reports folder and can be copied. Read it
before you share it: names you typed into apps can still show.


WELCOME SCREEN
The first time the window opens it shows one welcome screen with a
"Don't show again" box (unticked). Ticking it saves one small file,
welcome-seen.txt, in the Reports folder; delete that file to see the
screen again. If the Reports folder cannot be written (a read-only
stick, or the app opened straight from inside the zip) nothing is
saved and the screen simply shows again next time. Nothing is ever
written into the app or zip files. The text menu shows the same text.


=========================================================================
WHAT'S NEW IN 3.9.1
First public release of a tool whose internal history goes back to 2.1.
- Anything sketchy?: the browser homepage, startup page and search
  checks work again. In 3.9.0 they never ran (a coding error), so a
  changed homepage was reported as fine.
- Anything sketchy? no longer calls a check clean when part of it could
  not run (an unreadable browser settings file, the running-app or
  startup list, or the whole check). It says "could not be checked",
  and the report lists those parts under their own heading.
- Fixed: a web address was counted as safe if it only contained the
  words newtab or ntp.msn.com somewhere. Only the site itself (or a
  browser's own new-tab page) counts now. A bad search engine cannot
  pass by calling itself Google, and Firefox engine names such as
  DuckDuckGo are no longer reported as hijacks. www.dofo.com is no
  longer on the known-good list.
- Anything sketchy?: Chromium's own search templates such as
  {google:baseURL}search?q={searchTerms} are no longer flagged, but an
  unknown template, or one followed by another site, is. An address with
  no readable site name (//evil.example/) is flagged too.
- The Done page's "Copy the visit report to the Desktop" box starts
  unticked, and the text menu's desktop-copy question defaults to No.
- Simple tab: before Check my PC runs, a short list shows what it
  looks at. It is a list only; there is nothing to tick.

=========================================================================
WHAT'S NEW IN 3.9
A tidy-up release: no new features and no changes to what any fix or
cleanup does.
- Clearer screens: one style for every button, the red accent used the
  same way everywhere, shorter text, and a tidier technician panel.
- The same name for the same thing: Detailed check, Undo changes,
  Share summary. Back links say Back.
- The visit report starts with a summary (checks run, changes made,
  skipped, undone) and prints cleanly on paper.
- The text menu has clear group headers and numbers in order within
  each group. The numbers themselves did not change.
- This README is split into four parts with a contents list.

Older versions: see Toolkit\CHANGELOG.txt.
