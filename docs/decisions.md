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
