# Dante Meter Bridge: Progress

Session log for this fork. Upstream's release notes are in `CHANGELOG.md`.

## 2026-12-17: Fork set up and Mac app added

### Fork
- Forked from `mbsound/Dante-Meter-Bridge` at v2.5.0. `origin` is the fork and `upstream` is the original.
- The bridge is plain Node.js with no build step. It starts, serves its page and shuts down cleanly.

### Mac app
- Added `mac/`, which builds **Dante Meter Bridge.app** and installs it in `/Applications` (`mac/build.sh`). The app shows the meters in its own window, so no Terminal or browser is needed.
- The app has its own copy of the bridge and Node.js, so it doesn't depend on the project folder. The bridge code itself is unchanged, which keeps upstream updates easy to merge.
- Quitting the app or closing its window stops the bridge. If the app crashes, the bridge notices and stops too (`mac/parent-watch.js`, with a test).
- If a bridge is already running on the port, the app shows that one and leaves it running on quit.
- Layouts, preferences and logs are kept in `~/Library/Application Support/Dante Meter Bridge`, so they survive rebuilds.
- Checked on the installed app: opening, quitting, a forced crash, and a bridge already running.

### Next steps / where we left off
- Not yet seen with live meters: no Dante devices were found during testing. Try it on a Dante network, and allow local network and incoming connections if macOS asks.
- Not yet tried in the app: layout export and import, event CSV export, the pop-up dialogs, full screen and the error messages.
- The network chosen in the app isn't remembered between launches. For now, set `nic` in `dante-meter.config.json` in the data folder.
- After merging upstream updates, quit the app and run `mac/build.sh` again.
