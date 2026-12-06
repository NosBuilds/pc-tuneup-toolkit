# Changelog

Newest first. This is a short summary; the detailed per-version notes back to 2.1 are in
[`toolkit/Toolkit/CHANGELOG.txt`](toolkit/Toolkit/CHANGELOG.txt) and the current guide is
[`toolkit/README.txt`](toolkit/README.txt). Dates are the build dates of each release.

## 3.9.0-public - 2026-12-06

- The USB stick check added in 3.8 (Tech tools in the window; text menu item 72) is not in this
  public copy. It compared a USB copy of the toolkit with official sidecar checksum files that
  sit next to the release zip, and those files are not published. Everything else is 3.9.0.
- One test that only covered that check was dropped, so the suite is 2557 passed, not 2558.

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
