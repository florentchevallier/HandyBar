<p align="center"><img src="docs/images/icon.png" width="128" alt="HandyBar icon"></p>

# HandyBar

Turn the buttons of smart bike handlebar controllers into keyboard keys on macOS, to steer and shift in any indoor cycling app.

Many indoor cycling apps can be driven from the keyboard but do not read every handlebar controller. HandyBar connects to the controller over Bluetooth and types the keys for you.

> HandyBar is an independent project. It is not affiliated with, endorsed by or connected to Zwift, Inc. "Zwift", "Zwift Click" and "Zwift Ride" are trademarks of their owners and are used here only to say which devices HandyBar works with.

## What it looks like

HandyBar lives in the menu bar (a bicycle icon), with no Dock icon. The menu shows the connected controller and its battery, and turns the keyboard output on or off:

<p align="center"><img src="docs/images/menu.png" width="194" alt="HandyBar menu: controller connected, battery, Disconnect, Keyboard Output, Controllers, Controller Diagnostics, Check for Updates, Quit"></p>

**Controllers…** opens the settings: the controller to use, the live state of its buttons, and the key sent for each gesture (tap, hold, both buttons together):

<p align="center"><img src="docs/images/controllers-window.png" width="572" alt="HandyBar Controllers window with the connected Zwift Click, hold and dual click options, the shortcut grid and auto-disconnect"></p>

In this example, set up for Pedal Mania, holding "+" or "−" sends Left or Right (to choose a way at a junction), tapping both buttons sends U (turn around) and holding both sends P (pause).

## Status

Early macOS version. Requires macOS 11 Big Sur or later, on an Intel or Apple Silicon Mac. Open HandyBar.app and check the bicycle icon in the menu bar for the connected controller name and battery level.

| Controller | Status |
|---|---|
| Zwift Click (first version, hardware A.0) | Works: "+" defaults to Up, "−" defaults to Down |
| Zwift Ride (hardware B.0) | New, not yet tested with a Ride: D-pad defaults to the arrows, other controls start unassigned |
| Zwift Click V2 | Unknown, log needed |

Choose a Click and edit its keyboard shortcuts in **Controllers…** from the menu bar. The saved Click remains editable when it is offline. The build number appears at the bottom of the window.

## What it does now

- Choose **Disconnect** below the connection status in the menu or beside the active Click in **Controllers…**. This pauses automatic reconnect. Use **Connect** in either place to resume. The menu uses the saved Click or opens the picker if none is saved.

- After 20 minutes without a button change by default, HandyBar disconnects the Click and pauses automatic reconnect. In **Controllers…**, set **Disconnect after** to any whole number from 1 to 1,440 minutes and choose **Apply**. To resume, wake the Click, open **Controllers…**, and click **Connect**. HandyBar also disconnects the controller when the Mac goes to sleep, and does not reconnect by itself on wake: choose **Connect** when you need it.

- HandyBar keeps a battery history for the Click and the Ride in `~/Library/Application Support/HandyBar/battery-history.csv`: one line when the controller connects, when its level changes, and when it disconnects. Choose **Show Battery History** in the menu to open it. The file stays on your Mac. After changing the Click's battery, choose **New Battery…** in **Controllers…** and set the date. Levels are written as the controller sends them, and the Click's are not always right.

- Use **Keyboard Output: On/Off** in the menu bar to send shortcuts to the frontmost app or pause keyboard output. HandyBar remembers your choice and stays connected while output is off.
- In **Controllers…**, watch the two button states and the last recognized gesture and shortcut. The focused settings window previews gestures without injecting keys into its controls.
- Each Click has six shortcut slots: tap and hold for each button, plus tap and hold for both together. By default "+" tap sends Up and "−" tap sends Down (`--swap` reverses the defaults). Both-button gestures start unassigned.
- In **Controllers…**, toggle **Hold** and **Dual click (⊕ and ⊖)** above the shortcut grid for immediate effect. The Hold threshold defaults to 300 ms and accepts 50–5,000 ms. Click **Apply** to save the threshold. Inactive mappings are dimmed and remain editable.
- With long presses enabled, a tap fires on release and a hold fires at the saved threshold. If both-button gestures are enabled, a combined hold is timed from when both buttons are down.
- With long presses off, the optional two-button gesture uses a 50 ms window after the first press. Turn both options off for race mode: each button fires on press without a gesture timer.
- An unassigned single hold uses its tap shortcut and repeats it by default. An assigned hold sends its own shortcut once.
- A Zwift Ride appears once in **Controllers…**, whichever side is awake. HandyBar connects to its left side, which also passes on the right side's controls, and to the right side only when the left one is off. The window lays the controls out like the Ride: D-pad, Y/Z/A/B, the three side buttons, the Zwift button and both paddle directions on each side, each with a tap and a hold shortcut. A control lights up while it is pressed.
- On the Ride, a control without a hold shortcut fires on press; with one, the tap fires on release and the hold at the saved threshold. A paddle fires once it is pushed most of the way, so a light touch does nothing. The Zwift buttons have no hold: holding one turns that side off. There is no repeat and no two-control gesture.

## Build

Needs macOS 13 or later and the Command Line Tools (`xcode-select --install`). The built app runs on macOS 11 or later, so it can be built on a newer Mac and copied to an older one. No Xcode project, no dependency.

```
sh build.sh
```

This compiles `handybar`, runs its self-test, signs both outputs, and packages `HandyBar.app` in the repository folder. Both outputs are ignored by Git.

### Signing

macOS ties the Accessibility permission to the app's signature. With an ad-hoc signature, every new build looks like a new app, and macOS may ask for the permission again. To avoid that on your own Mac, create a self-signed certificate once:

1. Open **Keychain Access**, then **Keychain Access > Certificate Assistant > Create a Certificate…**
2. Name: `HandyBar Dev`. Identity Type: **Self-Signed Root**. Certificate Type: **Code Signing**. Create.
3. Run `sh build.sh`. It finds the certificate and signs with it. The first time, macOS asks whether `codesign` may use the key: choose **Always Allow**.

Grant Accessibility once to this signed build; later builds keep it. Without the certificate, `build.sh` falls back to an ad-hoc signature and says so. To sign with another identity (for example an Apple Developer ID), set `HANDYBAR_SIGN_IDENTITY`.

Releases must be signed with the same certificate every time: the built-in updater only installs an app signed like the installed copy, and macOS keeps the permissions of people who update. Export the certificate with its private key (Keychain Access > My Certificates > right-click > Export, a password-protected .p12 file) and keep it somewhere safe: if it is lost, every user will have to reinstall by hand once. Never share it.

A self-signed certificate does not remove the Gatekeeper warning on the first installation: other people must right-click HandyBar.app and choose Open once. Only an Apple Developer ID signature with notarization avoids that.

### Identifier change in build 17

Up to build 16 the app identifier was `local.handybar`; it is now `io.github.florentchevallier.HandyBar`. On first launch, HandyBar copies the old preferences (chosen Click, shortcuts, settings) to the new identifier. macOS sees a new app: grant Bluetooth and Accessibility again, and remove the old HandyBar entry from System Settings > Privacy & Security > Accessibility.

## Updates

HandyBar checks the latest release of this repository at launch and once a day; **Check for Updates…** in the menu checks now. When a newer build is published, the menu shows **Install Build N…**. HandyBar then downloads `HandyBar.zip`, compares it with the SHA-256 digest that GitHub publishes for the attachment, checks that the app inside is signed with the same certificate as the installed copy, replaces itself and restarts. Anything else is refused and the installed copy is left unchanged; the release page can still be opened.

The app must run from a folder it can write to (Applications is fine for an administrator account). A copy that macOS runs from a temporary location, or the Terminal executable, only offers the release page.

### Publishing a release

```
sh release.sh
```

This raises `CFBundleVersion` in `Sources/Info.plist`, builds a universal app (Intel and Apple Silicon) signed with the "HandyBar Dev" certificate, checks the signature and creates `HandyBar.zip` with `ditto` (ignored by Git). If anything fails, the build number is put back. It then shows the zip in Finder and opens the GitHub page for a new release, with the tag `build-N` filled in.

1. Commit and push the new build number, so the tag points to it.
2. On the GitHub page, attach `HandyBar.zip` (keep that exact name) and publish. Do not mark it as a pre-release: the updater reads the latest release only.

`sh release.sh --no-bump` packages the current build number again, for example after a failed upload.

## Use

1. Make sure no other app is connected to the controller: it accepts only one connection.
2. Open **HandyBar.app** in Finder. You can move it to **Applications** if you prefer. For Terminal logs, run `./handybar` instead. Quit the other instance before switching launch methods.
3. Press a button on the Click to wake it. Open **Controllers…**, select your Click and click **Connect**. If two appear under the same name, wake just the one you want first. The suffix distinguishes their Bluetooth identifiers. HandyBar remembers your selection and reconnects when it sees that Click again.
4. Click a shortcut value, then press a key or a combination with Shift, Control, Option or Command. Choose **Use ⌘Tab** or **Use Esc** to assign either shortcut directly. Delete restores the default for that gesture and Esc cancels recording. **Reset Shortcuts** restores all six defaults for the selected Click.
5. Bring the app you want to control to the front and turn keyboard output on.
6. Choose **Quit HandyBar** from the menu bar icon or press Ctrl-C in Terminal.

On first launch, grant the permissions macOS requests for HandyBar. If you run `./handybar` directly, grant them to the terminal app if prompted:
- **Bluetooth**, to read the controller;
- **Accessibility** (System Settings > Privacy & Security > Accessibility), to send keys to another app. Start HandyBar again once it is allowed.

All options: `./handybar --help`.

### If the keys do not reach the app

Check that keyboard output is on, the destination app is in front, and the launcher has Accessibility permission. Use the Controllers window to confirm which gesture and shortcut HandyBar recognized.

## Files

- `Sources/ClickProtocol.swift`: decoding of the controller messages (no Bluetooth).
- `Sources/ClickGestures.swift`: tap, hold and chord recognition from decoded button states.
- `Sources/SelfTest.swift`: checks of decoding, gesture timing, preferences and connection readiness (`./handybar --self-test`).
- `Sources/StatusMenu.swift`: connection status and menu commands.
- `Sources/ControllerWindow.swift`: native controller picker and shortcut recorder.
- `Sources/Shortcuts.swift`: keyboard shortcuts and per-controller preferences.
- `Sources/PreferencesMigration.swift`: one-time copy of the preferences saved under the old identifier.
- `Sources/Updater.swift`: update check and installation from the GitHub releases.
- `release.sh`: raises the build number, builds, signs and packages `HandyBar.zip` for a release.
- `Sources/main.swift`: Bluetooth (CoreBluetooth), keys (CGEvent), options.
- `Sources/Info.plist`: provides the bundle identity, build number, and Bluetooth usage text for both launch methods.
- `docs/protocol.md`: what is known about each controller.
- `docs/decisions.md`: decisions and history, one section per delivery.

## License

MIT, see `LICENSE`.

## Controller diagnostics

Quit Zwift and keep unrelated controllers asleep. Open **Controller Diagnostics…** from the HandyBar menu, choose the device model, and start a session. Follow the prompts, advancing after each test or skipping any step you cannot perform. Use **Copy Diagnostic Report** to share the result. The report includes macOS Bluetooth peripheral identifiers and a sample of the received packets. The keyboard bridge pauses during the session.

To build a diagnostic app for both Intel and Apple Silicon Macs running macOS 11 or later, use `HANDYBAR_UNIVERSAL=1 ./build.sh`. Quit any other running copy of HandyBar before opening the diagnostic build.
