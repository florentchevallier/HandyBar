# HandyBar — decisions

One section per delivery, newest last.

## h1 — First version, from the Zwift Click bridge (2026-12-04)
- Origin: a small macOS command-line tool written to shift virtual gears in Pedal Mania with a Zwift Click. Pedal Mania shifts with the Up / Down arrows but does not read the Click, and the existing bridge app limits its free version to 40 button presses a day. The tool worked on the first real test (connection, gears, held button repeat) and becomes its own project.
- Name: HandyBar ("handlebar" + "handy"). No manufacturer name in the project name, for legal reasons and because the goal is any handlebar controller, not one brand. The README says it is not affiliated with Zwift and names devices only to say which ones work.
- License: MIT. The code is easy to reproduce; other apps are welcome to reuse it.
- Swift, built with the Command Line Tools (`sh build.sh`), CoreBluetooth and CGEvent only: no external dependency, no Xcode project for now.
- Behaviour (unchanged from the first tool): "+" sends Up, "−" sends Down; a held button repeats the key (400 ms, then every 300 ms), `--no-repeat` to disable. Key down and key up are 40 ms apart so a game reading the keys once per frame does not miss them. Keys go to the app named "Pedal Mania" by default (`--app`), even when it is not in front; `--frontmost` sends them to the app in front. If the target app is not running, nothing is sent.
- Only devices named "Zwift Click…" are picked (the Zwift Hub trainer exposes the same service). After a disconnection the tool scans again; a held button stops repeating if the controller is silent for 1 s.
- `docs/protocol.md` gathers what is known: Click (supported), Ride (decoded from one log, not supported yet), Click V2 (unknown).
- Next steps, in this order: menu bar app with a settings window to choose the action of each button and gesture (short press, long press, both buttons); Ride support (two connections); Click V2 once a log is available.
- Tests: `handybar --self-test` (25 checks of the message decoding and of the press / release tracking), run by `build.sh`. Verified on the Mac with a real Click (hardware A.0): build, self-test, connection, Up / Down received by Pedal Mania, repeat of a held button.

## h2 — Menu bar connection status (2026-12-04)
- Use a native AppKit status item with a bicycle symbol, a connection status and a Quit HandyBar command. Use accessory activation to keep HandyBar in the menu bar without a Dock icon, while retaining the Terminal launch and existing CLI options.
- The Bluetooth bridge publishes status changes to the menu. Report the controller as connected on the first recognized button or battery message after setup. Cancel and rescan after a failed handshake or if setup has not completed within 15 seconds of starting the connection.
- Use the same shutdown path for the menu command and Ctrl-C. Stop scanning and repeat timers, cancel the controller connection, and let queued key-up events finish before exiting.
- Next settings step: show the detected controller's buttons and their current assignments, then let users capture a key or key combination for each button. Gesture assignments remain planned.
- Extend `handybar --self-test` to cover connection readiness without starting AppKit or Bluetooth.

## h3 — Controller selection and keyboard shortcuts (2026-12-04)
- On first use, select a detected Click in the Controllers window. Save its CoreBluetooth identifier and reconnect to it automatically when it advertises. The Connect button switches to a different Click only after the previous connection has ended.
- Keep one active connection. Discover while disconnected or while the Controllers window is open. Show a short identifier suffix to distinguish devices with the same advertised name.
- Use an AppKit window to show the two Click buttons and capture shortcuts from the local keyboard. Store key codes and modifier flags per controller in UserDefaults, retain the default arrows (including the CLI swap option), and stop a held repeat when its controller's assignments are edited.
- Extend `handybar --self-test` to cover preference round trips, controller isolation, modifier labels, and default restoration.
- Record the Ride diagnostic findings in `docs/protocol.md`. A Ride pair will require two Bluetooth connections and verification of its GATT characteristics. The observed analog values do not yet establish physical direction.

## h4 — Keyboard output, live preview and Click gestures (2026-12-04)
- Send generated shortcuts to the frontmost app without looking up an app by name. Remove the named-app option and retain `--frontmost` for existing launch commands. App-specific presets are deferred.
- Add a persistent keyboard output toggle in the menu bar, enabled by default. Turning output off leaves Bluetooth and the preview active, cancels pending gestures and repeats, and does not replay inputs on re-enable.
- Show live button states, the last recognized gesture and its resolved shortcut in Controllers. While that window has focus, recognize gestures for the preview without injecting keys into the settings controls.
- Recognize taps on release and holds after 300 ms. Button overlap before a single hold fires promotes the pending press to a two-button gesture. Time a chord hold from the start of overlap and suppress individual actions until both buttons have been released.
- Save all six assignments per Click, preserving existing tap preferences. Custom holds and chords fire once. With no custom single hold, use its tap assignment and retain repeat support. Both chord slots start unassigned.
- Extend the self-test with gesture timing, chord exclusivity, reset behavior, and output and shortcut persistence.

## h5 — Command-Tab assignment (2026-12-04)
- Offer Use ⌘Tab while recording a gesture because macOS handles the physical shortcut before the window can capture it.
- Send explicit Command press and release transitions around Tab when Command is not already held, so the system app switcher can complete the selection on release.
