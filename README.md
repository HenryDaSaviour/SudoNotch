# SudoNotch

A notch for your Mac. It works on MacBooks with or without a real notch (macOS 14 or newer).
Hover the top of the screen to open it.

- **Music**: now playing and controls for Music and Spotify
- **Clipboard**: the last 30 things you copied
- **Shelf**: drop files on the notch to park them; once you drag one out to another window, it leaves the shelf
- **Automatic updates**: installs new releases from GitHub in the background, after checking they are signed and notarized (can be turned off)
- **Tools**:
  - Keyboard lock for cleaning your keyboard
  - Awake with the lid closed, with a timer (15 min to 12 hours, or until a clock time)
  - Caffeinate without opening Terminal
- Battery, Bluetooth, volume and brightness popups in the notch
- Rounded screen corners, with the cursor slipping under them (on notched MacBooks, the bottom two)

## Install

Download `SudoNotch.dmg` from [Releases](../../releases/latest), open it, and drag SudoNotch to Applications.
The latest release is signed and notarized by Apple.

The first time you turn on "Awake with lid closed", macOS asks for your password once. SudoNotch then installs a narrow
rule (`/etc/sudoers.d/sudonotch`) that allows only `pmset -a disablesleep 0|1` without a password. You can remove it in
Settings. Don't put a Mac in a bag while that mode is on.

## Build

```bash
./scripts/build.sh --install     # build and install to /Applications
./scripts/build.sh --dmg         # universal build, writes dist/SudoNotch.dmg
SIGN_ID="Developer ID Application: ..." ./scripts/notarize.sh <keychain-profile>   # sign + notarize (needs your own Apple developer account)
```

Without `SIGN_ID` the app is ad-hoc signed, and macOS will ask you to use "Open Anyway" the first time.

## Releases

Version numbers are **1.U.F**: **U** is the update number (a batch of new features, so after 1.3.0 comes 1.4.0, and so on past 1.9.0 to 1.10.0), and **F** counts fixes and tweaks since that update. The major number stays 1.

- **v1.4.1**: SudoNotch now updates itself in the background. Files leave the shelf once you drag them out to another window. Corner mode can be used on Macs with a real notch (not recommended). Fixed the menu closing while you pick from a drop-down list, and fixed the app restarting itself after the Mac woke from sleep because it wrongly thought it had frozen.
- **v1.3.0**: added an update check (Settings → General → Updates) that tells you when a newer release is out. Removed the AirDrop tab, because macOS only lets Apple's own apps list nearby devices.
- **v1.2.0**: rounded corners now work on MacBooks with a real notch (the bottom two corners). Fixed drag and drop: files dropped on the notch fell through to whatever was behind it, and now park in the shelf. You can let go anywhere on the open notch.
- **v1.1.5**: removed the hot-corner animations. The rounded screen corners now hide the cursor underneath them like a real rounded display (Settings → Screen Corners → Cursor), except the top-right menu corner when the notch is off.
- **v1.1.4**: with the notch off, the corner menu warps out of the corner like the macOS minimise (genie) animation, or slides in from the side (Settings → General → Corner menu). The app restarts itself if it freezes and saves a hang report. Optional Dock icon so it shows in Force Quit (Settings → General → Dock; it was briefly v1.1.3, which was never published).
- **v1.1.2**: with the notch off, the menu grows out of the top-right screen corner itself (square against the corner, rounded on the inside) instead of appearing as a notch.
- **v1.1.1**: with the notch switched off, hover the top-right screen corner to open the notch menu (and Settings).
- **v1.1.0**: Liquid Glass buttons and menus on macOS 26+, a smooth tuck-away when a full-screen app is in use, and Settings toggles to show or hide the notch and the rounded corners (never both off).
- **v1.0.0**: SudoNotch, notarized, Spotlight-style controls, lid-closed timer, Caffeinate, smoother open and close animation.
- **v0.1.0-pseudonotch**: the first build, when the app was still called PseudoNotch. Ad-hoc signed, so it needs "Open Anyway". Kept for history.
