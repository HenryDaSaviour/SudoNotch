# SudoNotch

A notch for your Mac. It works on MacBooks with or without a real notch (macOS 14 or newer).
Hover the top of the screen to open it.

- **Music**: now playing and controls for Music and Spotify
- **Clipboard**: the last 30 things you copied
- **Shelf and AirDrop**: drop files on the notch, send them with AirDrop
- **Tools**:
  - Keyboard lock for cleaning your keyboard
  - Awake with the lid closed, with a timer (15 min to 12 hours, or until a clock time)
  - Caffeinate without opening Terminal
- Battery, Bluetooth, volume and brightness popups in the notch
- Rounded screen corners on Macs without a notch, with the cursor slipping under them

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

Version numbers are **1.U.F**: **U** is the update number (a new batch of features), **F** is the number of fixes since that update (0 until one is needed). The update number keeps counting past 9 (1.9.0, then 1.10.0, 1.11.0, …).

- **v1.5.0** (update 5): removed the hot-corner animations. The rounded screen corners now hide the cursor underneath them like a real rounded display (Settings → Screen Corners → Cursor), except the top-right menu corner when the notch is off.
- **v1.4.0** (update 4): with the notch off, the corner menu warps out of the corner like the macOS minimise (genie) animation, or slides in from the side (Settings → General → Corner menu). The app restarts itself if it freezes and saves a hang report. Optional Dock icon so it shows in Force Quit (Settings → General → Dock).
- **v1.3.0** (update 3): with the notch off, the menu grows out of the top-right screen corner itself (square against the corner, rounded on the inside) instead of appearing as a notch.
- **v1.2.0** (update 2): with the notch switched off, hover the top-right screen corner to open the notch menu (and Settings).
- **v1.1.0** (update 1): Liquid Glass buttons and menus on macOS 26+, a smooth tuck-away when a full-screen app is in use, and Settings toggles to show or hide the notch and the rounded corners (never both off).
- **v1.0.0**: SudoNotch, notarized, Spotlight-style controls, lid-closed timer, Caffeinate, smoother open and close animation.
- **v0.1.0-pseudonotch**: the first build, when the app was still called PseudoNotch. Ad-hoc signed, so it needs "Open Anyway". Kept for history.

(Earlier GitHub tags v1.1.1, v1.1.2 and v1.1.4 are the same builds as v1.2.0, v1.3.0 and v1.4.0.)
