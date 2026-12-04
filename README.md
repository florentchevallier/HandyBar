# HandyBar

Turn the buttons of smart bike handlebar controllers into keyboard keys on macOS, to steer and shift in any indoor cycling app.

Many indoor cycling apps can be driven from the keyboard but do not read every handlebar controller. HandyBar connects to the controller over Bluetooth and types the keys for you.

> HandyBar is an independent project. It is not affiliated with, endorsed by or connected to Zwift, Inc. "Zwift", "Zwift Click" and "Zwift Ride" are trademarks of their owners and are used here only to say which devices HandyBar works with.

## Status

Early command-line version.

| Controller | Status |
|---|---|
| Zwift Click (first version, hardware A.0) | Works: "+" sends Up, "−" sends Down |
| Zwift Ride | Protocol decoded (see `docs/protocol.md`), not supported yet |
| Zwift Click V2 | Unknown, log needed |

Planned: a menu bar app to choose what each button and gesture does.

## What it does now

- "+" sends the Up arrow, "−" sends the Down arrow (`--swap` inverts them).
- A held button repeats the key: first repeat after 400 ms, then every 300 ms.
- By default the keys go to the app named "Pedal Mania", even when its window is not in front. `--app "Name"` picks another app, `--frontmost` sends them to whatever app is in front.

## Build

Needs macOS and the Command Line Tools (`xcode-select --install`). No Xcode project, no dependency.

```
sh build.sh
```

This compiles `handybar` at the root of the repository (ignored by git) and runs its self-test.

## Use

1. Make sure no other app is connected to the controller: it accepts only one connection.
2. Start your cycling app, then in Terminal: `./handybar`
3. Press a button on the controller to wake it. HandyBar logs "Click connected".
4. Stop with Ctrl-C.

The first time, macOS asks for two permissions, given to Terminal (the app that runs HandyBar):
- **Bluetooth**, to read the controller;
- **Accessibility** (System Settings > Privacy & Security > Accessibility), to send keys to another app. Start HandyBar again once it is allowed.

All options: `./handybar --help`.

### If the keys do not reach the app

Some apps ignore keys sent to them while not in front. Try `./handybar --frontmost` with the app in front. If the app has another name in the Dock, give it with `--app "Name"`.

## Files

- `Sources/ClickProtocol.swift`: decoding of the controller messages and press / release tracking (no Bluetooth).
- `Sources/SelfTest.swift`: checks of that logic (`./handybar --self-test`).
- `Sources/main.swift`: Bluetooth (CoreBluetooth), keys (CGEvent), options.
- `Sources/Info.plist`: embedded in the binary, gives the Bluetooth usage text.
- `docs/protocol.md`: what is known about each controller.
- `docs/decisions.md`: decisions and history, one section per delivery.

## License

MIT, see `LICENSE`.
