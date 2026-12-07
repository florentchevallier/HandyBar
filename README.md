# HandyBar

Turn the buttons of smart bike handlebar controllers into keyboard keys on macOS, to steer and shift in any indoor cycling app.

Many indoor cycling apps can be driven from the keyboard but do not read every handlebar controller. HandyBar connects to the controller over Bluetooth and types the keys for you.

> HandyBar is an independent project. It is not affiliated with, endorsed by or connected to Zwift, Inc. "Zwift", "Zwift Click" and "Zwift Ride" are trademarks of their owners and are used here only to say which devices HandyBar works with.

## Status

Early macOS version. Open HandyBar.app and check the bicycle icon in the menu bar for the connected controller name and battery level.

| Controller | Status |
|---|---|
| Zwift Click (first version, hardware A.0) | Works: "+" defaults to Up, "−" defaults to Down |
| Zwift Ride | Protocol decoded (see `docs/protocol.md`), not supported yet |
| Zwift Click V2 | Unknown, log needed |

Choose a Click and edit its keyboard shortcuts in **Controllers…** from the menu bar. The saved Click remains editable when it is offline. The build number appears at the bottom of the window.

## What it does now

- Choose **Disconnect** below the connection status in the menu or beside the active Click in **Controllers…**. This pauses automatic reconnect. Use **Connect** in either place to resume. The menu uses the saved Click or opens the picker if none is saved.

- After 20 minutes without a button change by default, HandyBar disconnects the Click and pauses automatic reconnect. In **Controllers…**, set **Disconnect after** to any whole number from 1 to 1,440 minutes and choose **Apply**. To resume, wake the Click, open **Controllers…**, and click **Connect**.

- Use **Keyboard Output: On/Off** in the menu bar to send shortcuts to the frontmost app or pause keyboard output. HandyBar remembers your choice and stays connected while output is off.
- In **Controllers…**, watch the two button states and the last recognized gesture and shortcut. The focused settings window previews gestures without injecting keys into its controls.
- Each Click has six shortcut slots: tap and hold for each button, plus tap and hold for both together. By default "+" tap sends Up and "−" tap sends Down (`--swap` reverses the defaults). Both-button gestures start unassigned.
- In **Controllers…**, toggle **Hold** and **Dual click (⊕ and ⊖)** above the shortcut grid for immediate effect. The Hold threshold defaults to 300 ms and accepts 50–5,000 ms. Click **Apply** to save the threshold. Inactive mappings are dimmed and remain editable.
- With long presses enabled, a tap fires on release and a hold fires at the saved threshold. If both-button gestures are enabled, a combined hold is timed from when both buttons are down.
- With long presses off, the optional two-button gesture uses a 50 ms window after the first press. Turn both options off for race mode: each button fires on press without a gesture timer.
- An unassigned single hold uses its tap shortcut and repeats it by default. An assigned hold sends its own shortcut once.

## Build

Needs macOS 13 or later and the Command Line Tools (`xcode-select --install`). No Xcode project, no dependency (Sparkle updates are optional, see below).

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

A self-signed certificate only helps on the Mac that holds it. Builds shared with other people need an Apple Developer ID signature and notarization to open without warnings and to keep their permissions across updates.

### Identifier change in build 17

Up to build 16 the app identifier was `local.handybar`; it is now `io.github.florentchevallier.HandyBar`. On first launch, HandyBar copies the old preferences (chosen Click, shortcuts, settings) to the new identifier. macOS sees a new app: grant Bluetooth and Accessibility again, and remove the old HandyBar entry from System Settings > Privacy & Security > Accessibility.

### Optional Sparkle updates

The standard build requires no Sparkle files. For an update-enabled app, download and extract Sparkle 2.9.0 from [its releases](https://github.com/sparkle-project/Sparkle/releases/tag/2.9.0), then run its `bin/generate_keys` tool. Keep the private key in your Keychain. Pass only the public key to the build.

```sh
SPARKLE_DIR=/path/to/extracted/Sparkle \
HANDYBAR_APPCAST_URL=https://example.com/appcast.xml \
HANDYBAR_SPARKLE_PUBLIC_KEY=base64_public_key \
sh build.sh
```

Replace the example URL with your published HTTPS appcast. This enables **Check for Updates…** in the Finder app and schedules a daily check. Sparkle verifies the downloaded archive before extraction. It only installs updates after user confirmation. The Terminal executable remains available without Sparkle.

To publish a test update, increase `CFBundleVersion`, rebuild with the same feed and public key, and archive the complete app with `ditto -c -k --keepParent HandyBar.app HandyBar.zip`. Use Sparkle's `bin/sign_update HandyBar.zip` and use the emitted signature and length in the appcast enclosure. Use the higher build number as `sparkle:version`. Host the ZIP and appcast over HTTPS, then check for updates from an older update-enabled build. For a first installation from GitHub, macOS may still warn about a build without Apple Developer ID signing and notarization.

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
- `Sources/main.swift`: Bluetooth (CoreBluetooth), keys (CGEvent), options.
- `Sources/Info.plist`: provides the bundle identity, build number, and Bluetooth usage text for both launch methods.
- `docs/protocol.md`: what is known about each controller.
- `docs/decisions.md`: decisions and history, one section per delivery.

## License

MIT, see `LICENSE`.

## Controller diagnostics

Quit Zwift and keep unrelated controllers asleep. Open **Controller Diagnostics…** from the HandyBar menu, choose the device model, and start a session. Follow the prompts, advancing after each test or skipping any step you cannot perform. Use **Copy Diagnostic Report** to share the result. The report includes macOS Bluetooth peripheral identifiers and a sample of the received packets. The keyboard bridge pauses during the session.

To build a diagnostic app for both Intel and Apple Silicon Macs running macOS 13 or later, use `HANDYBAR_UNIVERSAL=1 ./build.sh`. Quit any other running copy of HandyBar before opening the diagnostic build.
