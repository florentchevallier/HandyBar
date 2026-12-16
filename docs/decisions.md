# HandyBar — decisions

One section per delivery, newest last. Sections h1 to h9 come before the numbered builds; from build 10 on, each section is named after the build number shown in the app (`CFBundleVersion`) and in the git tag `build-N`.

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

## h6 — Escape assignment and controller battery (2026-12-05)
- Offer Use Esc in the shortcut recorder. Pressing Escape still cancels recording, and choosing the preset saves a plain Escape key.
- Show the connected controller's advertised name and its reported battery percentage in both the menu and Controllers window. Show a dash until the first battery report and hide the battery row while disconnected.

## h7 — Disconnect an inactive Click (2026-12-05)
- Disconnect after five minutes without a button state change. Start measuring at connection and ignore battery reports and duplicate button states for inactivity.
- Pause automatic reconnect after an idle disconnect so the Click can sleep. Keep the controller available in Controllers for manual reconnect. Scan only while the picker is open during this pause.
- Treat this as a power-saving change. The cause of the reported rapid battery drop and Mac wakes has yet to be verified.

## h8 — Configurable inactivity timeout (2026-12-05)
- Default to 20 minutes. Let users enter any whole number from 1 to 1,440 minutes in Controllers and save it globally.
- Apply changes to the current connection using the time of its last button activity. Invalid values leave the saved timeout intact.
- Confirm the saved timeout by displaying its value next to Apply.

## h9 — Connect and disconnect controls (2026-12-05)
- Offer Connect and Disconnect in both the menu and Controllers. The menu targets the preferred Click and opens the picker when none is saved. The picker targets its selected device.
- Pause automatic reconnect after a manual or idle disconnect until the user chooses Connect. Disable connection actions while a Bluetooth connection or disconnection is in progress.
- Place Connect and Disconnect below the menu battery row. Group shortcut assignments by button with separate Tap and Hold columns. Use ⊕ and ⊖ for button labels in the window.
- Use compact, centered columns with larger shortcut controls and button symbols.

## Build 10 — Configurable gestures and race mode (2026-12-05)
- Save separate toggles for long presses and both-button gestures. Keep both enabled and the 300 ms hold threshold by default, with a configurable range of 50–5,000 ms.
- With only both-button gestures enabled, allow a 50 ms window to catch the second press. With both options off, dispatch each button on its press with no recognition timer.
- Put Hold and Dual click (⊕ and ⊖) above the mapping grid and apply toggles immediately. Save the Hold threshold separately with Apply and show the saved value. Dim inactive mappings while allowing edits.
- Keep the preferred Click and its shortcuts available offline. Show the numbered build, author credit, and repository link in the window footer. Store the build number in the embedded Info.plist and increment it for each validated version.
- Organize Controllers into Device configuration, Commands, and Auto-disconnect. Explain focused-window preview in a tooltip and show a status line only when keyboard output is off.

## Build 11 — Finder-launchable macOS app (2026-12-05)
- Package the tested executable as HandyBar.app and retain the Terminal executable for logs and self-tests. Use a single Info.plist and keep the existing local.handybar identifier for preferences.
- Keep the app in the menu bar and document the first-launch permissions. Update checking is scheduled for a later build with downloadable releases.

## Build 12 — Opt-in Sparkle updates (2026-12-05)
- Keep the ordinary build and Terminal executable independent of Sparkle. An explicitly configured Finder build embeds the framework, an HTTPS appcast URL and a public EdDSA key.
- Use Sparkle's standard update dialog, a daily discovery interval, verification before extraction, and user-confirmed installation. Keep the signing key outside the repository.

## Build 13 — Sparkle test build
- Tag `build-13` points to the Build 12 commit: no separate change is recorded in the repository for this build number.

## Build 14 — Guided controller diagnostics (2026-12-05)
- Keep diagnostics in a separate window in HandyBar. Discovery starts only when a session begins and stops at completion, when the window closes, or after ten minutes.
- Pause the regular Click bridge during a session so the diagnostic connection has exclusive use of the target and cannot generate keyboard events. Resume the regular bridge afterward.
- Use one guided sequence per model. The Ride uses two concurrent connections and tests each side's power cycle while the other side is still usable. The Click V2 sequence tests both physical modules over the one connection reported by Zwift Insider.
- Export a local text report with prompts, skips, sampled packets, GATT characteristics, and macOS peripheral IDs. Treat slot-count-based side detection as a candidate until it has been confirmed on hardware.
- Offer an opt-in universal macOS 13+ build for sharing the diagnostic app across Intel and Apple Silicon Macs. Sparkle remains optional.

## Build 15 — App icon (2026-12-05)
- Add `Resources/HandyBar.icns` and package it in HandyBar.app (`CFBundleIconFile`). Version raised to build 15.
- Summarised afterwards from the commits "Add HandyBar app icon" and "Bump HandyBar to build 15".

## Build 16 — Accessibility setup and key previews (2026-12-06)
- Clarify in the README and the app how to grant Accessibility, to HandyBar.app or to the Terminal app that launches `./handybar`, and how the Controllers window previews keys without sending them.
- Summarised afterwards from the commit "Clarify Accessibility setup and key previews in Build 16".

## Build 17 — Stable signing, public identifier, review fixes (2026-12-07)
- Sign the executable and the app with a stable identity: a self-signed "HandyBar Dev" certificate by default (`HANDYBAR_SIGN_IDENTITY` to change it), ad-hoc only when it is missing. With an ad-hoc or missing signature, macOS ties the Accessibility permission to one particular build and may ask again after every rebuild. Builds for other people will need an Apple Developer ID and notarization; a self-signed certificate only helps on the Mac that holds it.
- The non-universal build was not signed before (on Intel the linker adds no signature); every build is now signed and checked with `codesign --verify --strict`. With Sparkle, the framework keeps its own signature and the bundle is signed last.
- Identifier `io.github.florentchevallier.HandyBar` instead of `local.handybar`, before the app is shared: preferences, permissions and Sparkle depend on it, and changing it later would cost users their settings. On first launch, the old preferences domain is copied once into the new one if the new one is still empty; the old domain is kept so an older build still works. Bluetooth and Accessibility must be granted again once.
- `Info.plist`: add `CFBundleShortVersionString` 0.1 (shown by Finder and Sparkle) and `LSMinimumSystemVersion` 13.0 (matches the universal build target).
- Every timer of the bridge (watchdog, repeat, connection timeout, gestures) runs in the common run loop modes, so a held button keeps repeating while the status menu is open.
- Label "Dual clic" corrected to "Dual click".
- `docs/protocol.md`: remove the browser identifiers of the tested Ride controllers (useless in a public repository) and rewrite the Click V2 section around the built-in diagnostics.
- Not changed: shortcuts with modifiers still put the modifiers on the key event only, without separate modifier key presses. Most apps accept it; if a game ignores a combination, look here first.
- Tests: self-test extended with the public identifier and the preferences copy (copied once, never overwrites, nothing to copy, same identifier). Written in Claude's environment, which has no Swift compiler: not compiled or run there. To check on the Mac: build with and without the certificate, self-test, preferences found after the identifier change, Accessibility kept after a second build, repeat while the menu is open.

## Build 18 — Updates from GitHub releases, Sparkle removed (2026-12-07)
- Replace Sparkle with a built-in updater. Sparkle needs an appcast (an XML feed to generate, sign and host for every version) and an EdDSA key; for a small project without an Apple Developer ID, a release on GitHub is enough. Sparkle had never been distributed, so nobody loses automatic updates. The Sparkle build option, code and README section are removed: no external dependency remains.
- Check: `GET /repos/florentchevallier/HandyBar/releases/latest` at launch, then once a day, and on demand from the menu. A release is a new version when its tag is `build-N` with N above the running `CFBundleVersion`. The menu item reads **Check for Updates…**, or **Install Build N…** when a newer build is known. No answer, a 404 (no release yet) or another tag: nothing happens unless the user asked.
- Install, after confirmation: download the `HandyBar.zip` attachment; compare it with the SHA-256 digest GitHub publishes for it (`assets[].digest`); unzip with `ditto` next to the app (same volume); require the same bundle identifier, a higher build number and a valid signature that satisfies the designated requirement of the running copy (same certificate, same identifier); swap the app with `FileManager.replaceItemAt`; reopen it one second after this copy has quit, so the two never connect to the Click together. Any failure leaves the installed copy unchanged and offers the release page.
- The digest protects against a damaged or altered download; the signature check protects against a release that was not built by the holder of the certificate (for example after a GitHub account takeover). An ad-hoc signed copy can never accept an update (its requirement is its own hash): it falls back to the release page.
- Only the release page is offered when the app runs from Terminal, from a translocated location (opened from Downloads before being moved), from a folder it cannot write to, or when the release has no `HandyBar.zip` with a digest.
- `release.sh`: checks that HandyBar.app is signed with the stable identity, then creates `HandyBar.zip` with `ditto` (a Finder zip may damage the signature) and recalls the tag to use.
- Correction to build 17: the self-signed certificate also helps other people, as long as every release is signed with it. macOS keeps their permissions across updates, and the updater accepts the next release. It does not remove the Gatekeeper warning on the first installation. The certificate must be exported (.p12) and kept safe.
- Downloaded files are not marked as quarantined (URLSession), so the updated app opens without a new Gatekeeper prompt; the signature check above is what replaces that protection.
- Tests: self-test extended with the tag parsing, the SHA-256 digest, the reading of a release (attachment chosen by name, digest in lowercase, release without attachment, other tag, invalid answer). Not compiled in Claude's environment. Verified on the Mac: self-test, `release.sh`, and a real update from an installed build 18 to a published build 19 (download, checks, replacement, restart). `release.sh` first read the signature with `codesign -dv`, which does not print the `Authority` lines: fixed to `-dvv`.

## Build 19 — Update test release (2026-12-07)
- Same code as build 18 with the build number raised, published as release `build-19` to test the updater end to end.

## Release in one command (after build 19)
- `sh release.sh` now raises `CFBundleVersion`, builds, signs, checks the signature and the build number of the app, and creates `HandyBar.zip`; it then shows the zip in Finder and opens the GitHub "new release" page with the tag `build-N` and a title filled in. Publishing stays a manual step on GitHub.
- It stops before changing anything if the "HandyBar Dev" identity is missing, and puts the old build number back if a later step fails. `--no-bump` packages the current build again.
- Releases are universal (Intel and Apple Silicon, macOS 13 or later): the development Mac is an Intel iMac, and a build for its architecture only would need Rosetta on Apple Silicon.
- The new build number still has to be committed and pushed before publishing, so the tag created by GitHub points to it.
- Not run in Claude's environment (macOS tools).

## Click V2 protocol notes (documentation only, after build 19)
- Read five unofficial projects that drive the Click V2 (Swift Click, BikeControl, clickbridge, zwift-click-keyboard-mapper, openbridge-zwift-v2) and gathered their protocol facts in `docs/protocol.md`, with their source and their disagreements. Only facts are reused: their licences (GPL-3.0, non-commercial, none) are not compatible with copying code into an MIT project.
- Next step for Click V2 support: identify the model and the side from the manufacturer data byte instead of the name, decode the `0x23` mask (shared with the Ride), and handle the right side first.
- The left side may be locked by Zwift. HandyBar will detect and report a locked side, and will not unlock it through Zwift's servers (private endpoints, against Zwift's terms of use) or through the firmware update service.
- Not decided yet: the extended handshake (`RideOn 02 03`), the keepalive, and the `0x18` restart before sleep. All three wait for a capture from a real Click V2.
- No code changed, no self-test change.

## Minimum macOS version stated (after build 19)
- HandyBar stays on macOS 13 or later. Tried on a Mac running macOS 10.14.6: the release app refuses to open (`LSMinimumSystemVersion` 13.0) and `build.sh` stopped on `no such module 'CryptoKit'` (CryptoKit needs macOS 10.15; that Mac's Command Line Tools only have Swift 5.0.1).
- Supporting 10.14 was set aside: it would mean a lower build target, an updater without CryptoKit, an audit of every newer API and a second configuration that is rarely tested, for a Mac with no real need for HandyBar.
- `build.sh` now reads the minimum from `Sources/Info.plist` and stops at once with a clear message on an older macOS, instead of a compiler error. The README states the requirement under "Status".
- No Swift code changed, no self-test change. Not run in Claude's environment (no macOS tools): to check, `sh build.sh` on the iMac (builds as before) and on the 10.14 Mac (clear message, nothing built).

## Standalone Ride diagnostic (after build 19)
- A Ride owner's Mac runs macOS 11.7, which cannot open HandyBar (macOS 13 or later). Patching the build 19 binary to a macOS 11 minimum does not work: dyld stops on `Symbol not found: _$s10Foundation10URLRequestV19_bridgeToObjectiveC…`, because a binary built for macOS 13 expects the Swift Foundation overlay inside `Foundation.framework`. Lowering HandyBar's own target stays possible later, from a Mac with a recent compiler.
- Added `tools/ride-diagnostic.swift`: one Terminal script, Foundation and CoreBluetooth only, written in Swift 5.1 syntax so that it runs with the Command Line Tools found on that Mac (Swift 5.1.3). It is not part of the app build.
- It follows the app's Ride sequence and its handshake (`RideOn` only), and adds: the side, direction (inward or outward) and number of times (once for buttons, three times for paddles) in every prompt; a per-step summary of the presses and paddle movements seen; a warning when a step that needs input received nothing; the advertised manufacturer data; a text report saved on the Desktop.
- The frame decoder repeats `RideDiagnosticFrame` instead of sharing it, so the script stays a single file. Any change to the Ride decoding must be made in both places.
- No app code changed, no self-test change (the self-test does not cover the script). Not compiled in Claude's environment (no Swift there); first run with a Ride on 2026-12-11, see the next section.

## First Ride capture with the script (after build 19)
- Ran `tools/ride-diagnostic.swift` on macOS 11.7 with a Ride (hardware B.0, firmware 1.2.0): all 23 steps passed. `swift ride-diagnostic.swift` hung; `swiftc` then running the binary works, so the script header and `docs/protocol.md` now give that command.
- Rewrote the Ride section of `docs/protocol.md` with the results: manufacturer byte `0x08` left / `0x07` right, the left side relays all right-side inputs, every mask bit confirmed, paddle slots and signs (positive = toward the rider's right), no frame at rest, `0x2a` status messages, power-off and reconnection timing.
- Consequence for future Ride support, not decided yet: one connection to the left side could be enough, with the right side as a fallback; inputs seen on both connections would need to be counted once; paddles need a threshold.
- Script version 2: macOS 11 reported each connection twice, which ran the service discovery twice; the script now handles a connection once. Not compiled in Claude's environment.
- No app code changed, no self-test change.

## macOS 11 minimum (after build 19)
- The only Zwift Ride available for testing is on a Mac with macOS 11.7, so HandyBar now runs on macOS 11 or later (`LSMinimumSystemVersion` 11.0). Ride support will be tested there with the same build.
- The sources use no API newer than macOS 11 (no async/await, SwiftUI, `SMAppService` or `MenuBarExtra`); the compiler checks this at each build. CryptoKit needs macOS 10.15. 10.14 stays set aside.
- `build.sh` now passes `-target <arch>-apple-macosx<minimum>` to every slice, read from `Info.plist`. Before, the single-architecture build had no target and followed the macOS version of the Mac that built it.
- Building and running now have separate minimums: building still needs macOS 13 (the sources need a recent Swift compiler; macOS 11.7 there had Swift 5.1.3), and `build.sh` says to build on a newer Mac and copy the app. The README states both.
- No Swift code changed, no self-test change. Not compiled in Claude's environment. To check on the iMac: `sh build.sh`, then `otool -l handybar | grep -A4 LC_BUILD_VERSION` shows `minos 11.0`, and the Click works as before. Not run on macOS 11 or 12 yet.

## Zwift Ride support (after build 19)
- The Ride is one controller in **Controllers…**, stored under a fixed identifier (`rideControllerID`), because its two sides have different Bluetooth identifiers and a shortcut must work whichever side is connected. Ride shortcuts are stored per model (`shortcut.ride.<control>`). With two Rides in range, the first one seen is used.
- HandyBar connects to the left side (manufacturer byte `0x08`), which relays the right side's controls. If only the right side is seen, it connects to it after 3 s. While on the right side it keeps scanning, and moves to the left side as soon as it appears: the right side alone does not pass on the left side's controls. This replaces the first plan of staying on the right side.
- Handshake as in the diagnostics: listen to `00000002` and `00000004`, then write `RideOn` once. The connection is confirmed by the `RideOn` reply, a battery message or an input frame.
- Controls: D-pad, Y/Z/A/B, three side buttons and the Zwift button on each side, and two directions per paddle: 20 controls, each with a tap and a hold shortcut. The Zwift buttons (mask bits 11 and 15) were first meant to be excluded as power buttons; they are kept, tap only, because holding one turns its side off. By default the D-pad sends the arrows and everything else is unassigned.
- One shortcut per press, no repeat (the Ride sends frames only on change), no two-control gestures. Without a hold shortcut, a control fires on press; with one, the tap fires on release before the threshold and the hold at the threshold. The threshold and the Hold switch are shared with the Click.
- Paddles: a direction starts at 60 and ends below 20 (values -100 to +100), against bounces and light touches; the paddles are very sensitive.
- Settings window: the Ride's controls are laid out like the controller (a cross for the D-pad and for Y/Z/A/B, then side buttons, Zwift button and paddle), each box showing its tap and hold shortcuts and lighting up while pressed. The window widens to 520 points and grows for the Ride; the Click layout is unchanged.
- The Ride frame decoder moved to `Sources/RideProtocol.swift` and is shared with the diagnostics (`RideDiagnosticFrame` is now an alias). Clicks still look only for their own service, so a Click V2 that also exposes `FC82` behaves as before.
- Self-test: frames rebuilt from the capture (left Up, Y relayed by the left side, Zwift buttons, paddle thresholds and bounce, paddle signs), side from the manufacturer data, tap and hold timing, Ride preferences. Also fixed the warning on an empty array in the update test.
- Not compiled in Claude's environment. To check: `sh build.sh` on the iMac (self-test included), the Click as before, then a test build on the macOS 11.7 Mac with the Ride.

## Ride settings fixes (after build 20)
- Build 20 showed the Ride's grid with its column titles but no boxes: an `NSBox` takes no size from its content, so the grid gave each box a zero size and the window did not grow. Each box now has a fixed size (72 × 62 points) with its content pinned inside.
- An offline Ride was listed under the last saved controller name ("Zwift Click · Offline") when it became the preferred controller without being in range. It is now always listed as "Zwift Ride". The self-test covers this case.
- Seen on the iMac with the Ride set as preferred controller by hand (`defaults write … preferredController`), before any test with a Ride. Not compiled in Claude's environment.

## Disconnect before the Mac sleeps (after build 20)
- HandyBar disconnects the controller, or stops looking for it, when macOS announces sleep (`NSWorkspace.willSleepNotification`). Turning only the display off changes nothing. The menu then shows "Disconnected · Mac sleep".
- Reason: the inactivity timeout uses `systemUptime`, which stops while the Mac sleeps. A Mac put to sleep before the timeout could leave the controller connected, and awake, until the next wake.
- No automatic reconnect on wake. A Mac is rarely woken to use the controller at once, and reconnecting a controller that is still awake would drain its battery for nothing. As after an inactivity disconnect, the user chooses Connect.
- A manual or inactivity pause keeps its own label through sleep. Without a saved controller nothing is paused, since HandyBar never connects by itself then. The diagnostics window manages its own connection and is not covered.
- macOS waits for the notification handler, which gives the disconnection up to one second to go out.
- This is a precaution, not the fix for a rapid battery drop: the drop that started this work (12 % on 2026-12-15) was a wrong reading, since the same Click reported 93 % the next day without a battery change. HandyBar shows the level as the Click sends it.
- Self-test: the new status, and the choice of the pause reason. The sleep notification and the Bluetooth disconnection are not covered.
- Checked on the iMac with a Click (2026-12-16): build and self-test (144 checks) pass, the log shows the disconnection within the second the Mac announces sleep, and the Click is asleep when the Mac wakes. Not tested with a Ride.

## Battery history (after build 20)
- The Click's reported level is not reliable (12 %, then 93 % the next day), so HandyBar now records it to compare it with the real battery life over weeks. The displayed level is unchanged.
- One CSV file, `~/Library/Application Support/HandyBar/battery-history.csv`, with the columns `date,controller,id,side,event,level`. CSV rather than JSON: a new event only adds a line, and the file opens in a spreadsheet and can be corrected by hand. It is local to the Mac, and so are the Bluetooth identifiers in it.
- Events: `connected` (first level received after a connection), `level` (the level changed), `disconnected` (last known level) and `battery_changed` (recorded by the user, no level). The disconnection is recorded to count hours of use, not only days. It is written when the Mac announces sleep, since Bluetooth may only report it on wake. A crash leaves a connection without its `disconnected` line.
- The Ride is recorded too. `side` tells which side is connected, and the level is assumed to be that side's: with the usual connection to the left side, the right side's battery is not known.
- **New Battery…**, on the battery line of the Controllers window, records a battery change with a date that can be in the past. It is offered for a Click, connected or not, and hidden for the Ride, which is rechargeable. The line is added at the end of the file, so sort by date before plotting. There is no undo: delete the line in the file.
- The battery line now stays visible for an offline Click ("Battery: —"), and shows a dash when the selected Click is not the connected one. The window is 10 points taller.
- Controller buttons send no keys while the sheet of the Controllers window is open; otherwise the default arrows would change the date.
- **Show Battery History** in the menu opens the file with the default application for CSV files.
- Self-test: event choice, line format, file creation and extension, hand-edited file. The window, the menu entry and the recording during a real connection are not covered.
- Checked on the iMac with a Click (2026-12-16): connections, disconnections and a past battery change are recorded. First result: 93 %, then 25 % two minutes later (see `docs/protocol.md`). Not tested with a Ride.
