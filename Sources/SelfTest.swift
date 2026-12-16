// Checks of protocol and connection logic, run with `handybar --self-test`.
// No Bluetooth, AppKit session or keyboard involved.

import Foundation

func runSelfTest() -> Int32 {
    var failures = 0
    var count = 0
    func check(_ ok: Bool, _ label: String) {
        count += 1
        if ok { print("ok    \(label)") } else { failures += 1; print("FAIL  \(label)") }
    }

    check(Bundle.main.bundleIdentifier == "io.github.florentchevallier.HandyBar", "launcher uses the public identifier")

    // Preferences migration from the old identifier (temporary domains, removed afterwards)
    let oldDomain = "HandyBar.SelfTest.old.\(UUID().uuidString)"
    let newDomain = "HandyBar.SelfTest.new.\(UUID().uuidString)"
    let store = UserDefaults.standard
    store.setPersistentDomain(["idleMinutes": 7], forName: oldDomain)
    check(migratePreferences(from: oldDomain, to: newDomain), "old preferences are copied")
    check(store.persistentDomain(forName: newDomain)?["idleMinutes"] as? Int == 7, "copied value is kept")
    store.setPersistentDomain(["idleMinutes": 9], forName: oldDomain)
    check(!migratePreferences(from: oldDomain, to: newDomain), "existing preferences are never overwritten")
    check(store.persistentDomain(forName: newDomain)?["idleMinutes"] as? Int == 7, "current value left unchanged")
    check(!migratePreferences(from: "HandyBar.SelfTest.missing.\(UUID().uuidString)", to: newDomain), "nothing to copy without old preferences")
    check(!migratePreferences(from: newDomain, to: newDomain), "same identifier: nothing to do")
    store.removePersistentDomain(forName: oldDomain)
    store.removePersistentDomain(forName: newDomain)
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    check((build.flatMap(Int.init) ?? 0) > 0, "launcher exposes a numeric build number")

    // Updates from GitHub releases
    check(buildNumber(fromTag: "build-18") == 18, "release tag gives its build number")
    check(buildNumber(fromTag: "v1.0") == nil && buildNumber(fromTag: "build-") == nil && buildNumber(fromTag: "build-0") == nil,
          "other tags are not builds")
    check(sha256Hex(of: Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "SHA-256 digest")
    let releaseJSON: [String: Any] = [
        "tag_name": "build-18",
        "html_url": "https://github.com/florentchevallier/HandyBar/releases/tag/build-18",
        "assets": [
            ["name": "notes.txt", "browser_download_url": "https://example.com/notes.txt"],
            ["name": "HandyBar.zip", "browser_download_url": "https://example.com/HandyBar.zip",
             "digest": "sha256:ABCDEF0123"]
        ]
    ]
    let release = (try? JSONSerialization.data(withJSONObject: releaseJSON)).flatMap(parseLatestRelease)
    check(release?.build == 18, "latest release is read")
    check(release?.assetURL?.lastPathComponent == "HandyBar.zip", "the HandyBar.zip attachment is chosen")
    check(release?.assetDigest == "abcdef0123", "attachment digest is read in lowercase")
    check(release?.installable == true, "release with zip and digest can be installed")
    let bare: [String: Any] = ["tag_name": "build-19", "html_url": "https://github.com/x/y/releases/tag/build-19", "assets": [] as [Any]]
    let bareRelease = (try? JSONSerialization.data(withJSONObject: bare)).flatMap(parseLatestRelease)
    check(bareRelease?.build == 19 && bareRelease?.installable == false, "release without zip only offers its page")
    let other: [String: Any] = ["tag_name": "v2", "html_url": "https://github.com/x/y/releases/tag/v2"]
    check((try? JSONSerialization.data(withJSONObject: other)).flatMap(parseLatestRelease) == nil, "release with another tag is ignored")
    check(parseLatestRelease(Data("not json".utf8)) == nil, "invalid answer is ignored")

    // Field decoding
    check(clickFields([0x37, 0x08, 0x01, 0x10, 0x01]) == [1: 1, 2: 1], "fields of a rest message")
    check(clickFields([0x19, 0x10, 0xac, 0x02]) == [2: 300], "multi-byte integer (300)")
    check(clickFields([0x37, 0x0a, 0x01]) == nil, "non-integer field refused")
    check(clickFields([0x37, 0x08]) == nil, "missing value refused")
    check(clickFields([0x37, 0x08, 0x81]) == nil, "cut integer refused")
    check(clickFields([0x37]) == [:], "type byte alone: no fields")

    // Messages
    check(parseClick([0x37, 0x08, 0x01, 0x10, 0x01]) == .buttons(plus: false, minus: false), "both buttons at rest")
    check(parseClick([0x37, 0x08, 0x00, 0x10, 0x01]) == .buttons(plus: true, minus: false), "+ pressed")
    check(parseClick([0x37, 0x08, 0x01, 0x10, 0x00]) == .buttons(plus: false, minus: true), "− pressed")
    check(parseClick([0x37, 0x08, 0x00, 0x10, 0x00]) == .buttons(plus: true, minus: true), "both pressed")
    check(parseClick([0x19, 0x10, 0x5a]) == .battery(90), "battery 90 %")
    check(parseClick([0x37, 0x08, 0x01]) == .other, "button message without field 2 ignored")
    check(parseClick([0x37]) == .other, "single byte ignored")
    check(parseClick([]) == .other, "empty message ignored")
    check(parseClick([0x42, 0x08, 0x01]) == .other, "unknown type ignored")

    let rightFrame: [UInt8] = [0x23, 0x08, 0xbf, 0xff, 0xff, 0xff, 0x0f,
                               0x1a, 4, 8, 0, 16, 0, 0x1a, 5, 8, 1, 16, 0xc7, 1]
    let right = RideDiagnosticFrame(rightFrame)
    check(right?.side == "right candidate" && right?.pressed == 1 << 6
          && right?.slots[1] == -100, "Ride diagnostic shows Y and decodes the signed right paddle")
    let leftFrame: [UInt8] = [0x23, 0x08, 0xff, 0xff, 0xff, 0xff, 0x0f,
                              0x1a, 4, 8, 0, 16, 0, 0x1a, 4, 8, 1, 16, 0,
                              0x1a, 4, 8, 2, 16, 0, 0x1a, 4, 8, 3, 16, 0]
    let left = RideDiagnosticFrame(leftFrame)
    check(left?.side == "left candidate" && left?.pressed == 0, "Ride diagnostic identifies a left candidate at rest")
    check(RideDiagnosticFrame(Array(rightFrame.dropLast())) == nil, "Ride diagnostic rejects a truncated paddle")
    check(DiagnosticModel.ride.accepts("Zwift Ride") && !DiagnosticModel.ride.accepts("Zwift Hub"),
          "Ride diagnostics exclude other peripherals")
    check(DiagnosticModel.clickV2.steps.count == 11 && DiagnosticModel.clickV2.peripheralCount == 1,
          "Click V2 guides ten button tests on one connection")

    // Zwift Ride, with frames from the 2026-12-11 capture (docs/protocol.md)
    func rideBytes(_ mask: [UInt8], _ values: [Int]) -> [UInt8] {
        var bytes: [UInt8] = [0x23, 0x08] + mask
        for (slot, value) in values.enumerated() {
            var zigzag = UInt32(value >= 0 ? value * 2 : -value * 2 - 1)
            var varint: [UInt8] = []
            repeat {
                var byte = UInt8(zigzag & 0x7f)
                zigzag >>= 7
                if zigzag != 0 { byte |= 0x80 }
                varint.append(byte)
            } while zigzag != 0
            let block: [UInt8] = [0x08, UInt8(slot), 0x10] + varint
            bytes += [0x1a, UInt8(block.count)] + block
        }
        return bytes
    }
    let rest: [UInt8] = [0xff, 0xff, 0xff, 0xff, 0x0f]
    check(rideBytes(rest, [0, 0, 0, 0]) == leftFrame && rideBytes([0xbf, 0xff, 0xff, 0xff, 0x0f], [0, -100]) == rightFrame,
          "Ride test frames match the capture")
    check(RideSide(manufacturerData: Data([0x4a, 0x09, 0x08, 0xc4, 0x0e])) == .left
          && RideSide(manufacturerData: Data([0x4a, 0x09, 0x07, 0x87, 0xe2])) == .right,
          "Ride side read from the manufacturer data")
    check(RideSide(manufacturerData: Data([0x4a, 0x09, 0x09])) == nil && RideSide(manufacturerData: nil) == nil,
          "other manufacturer data names no Ride side")
    func rideInputs(_ frames: [[UInt8]]) -> [Set<RideInput>] {
        var state = RideInputState()
        return frames.compactMap(RideFrame.init).map { state.update(with: $0) }
    }
    check(rideInputs([rideBytes([0xfd, 0xff, 0xff, 0xff, 0x0f], [0, 0, 0, 0])]) == [[.up]], "Ride left Up")
    check(rideInputs([rideBytes([0xbf, 0xff, 0xff, 0xff, 0x0f], [0, 0, 0, 0])]) == [[.y]],
          "Ride Y relayed by the left side")
    check(rideInputs([rideBytes([0xff, 0xff, 0xfd, 0xff, 0x0f], [0, 0]), rideBytes([0xff, 0xef, 0xff, 0xff, 0x0f], [0, 0, 0, 0])])
          == [[.rightZwift], [.leftZwift]], "Ride Zwift buttons use bits 15 and 11")
    let inward = rideInputs([1, 10, 32, 100, 21, 0].map { rideBytes(rest, [$0, 0, 0, 0]) })
    check(inward.map { $0.contains(.leftPaddleIn) } == [false, false, false, true, true, false],
          "Ride paddle fires at 60 and releases below 20")
    let bounce = rideInputs([2, 54, 100, 5, 0, 1, 2, 1, 0].map { rideBytes(rest, [0, $0]) })
    let rises = zip([Set<RideInput>()] + bounce, bounce).filter { !$0.0.contains(.rightPaddleOut) && $0.1.contains(.rightPaddleOut) }
    check(rises.count == 1 && bounce.allSatisfy { !$0.contains(.rightPaddleIn) }, "Ride paddle bounce gives one push")
    check(rideInputs([rideBytes(rest, [-100, 0, 0, 0]), rideBytes(rest, [0, -100, 0, 0])]) == [[.leftPaddleOut], [.rightPaddleIn]],
          "Ride paddle signs follow the rider's right")

    var rideTracker = RideGestureTracker()
    rideTracker.configure(holdDuration: 0.3)
    let noHold: (RideInput) -> Bool = { _ in false }
    let withHold: (RideInput) -> Bool = { _ in true }
    check(rideTracker.update([.a], at: 0, hasHold: noHold) == [RideGesture(input: .a, hold: false)]
          && rideTracker.update([], at: 0.1, hasHold: noHold).isEmpty, "Ride tap fires on press without a hold")
    check(rideTracker.update([.b], at: 1, hasHold: withHold).isEmpty && abs((rideTracker.deadline ?? 0) - 1.3) < 1e-9
          && rideTracker.update([], at: 1.2, hasHold: withHold) == [RideGesture(input: .b, hold: false)],
          "Ride tap waits for release when a hold is assigned")
    check(rideTracker.update([.b], at: 2, hasHold: withHold).isEmpty
          && rideTracker.advance(to: 2.25).isEmpty
          && rideTracker.advance(to: 2.4) == [RideGesture(input: .b, hold: true)]
          && rideTracker.update([], at: 2.5, hasHold: withHold).isEmpty, "Ride hold fires once at the threshold")
    check(rideTracker.update([.rightZwift], at: 3, hasHold: withHold) == [RideGesture(input: .rightZwift, hold: false)],
          "Ride Zwift button offers no hold")
    rideTracker.configure(holdDuration: nil)
    check(rideTracker.update([.rightZwift, .z], at: 4, hasHold: withHold) == [RideGesture(input: .z, hold: false)],
          "with holds off a Ride tap fires on press")

    // Connection readiness
    let buttons = parseClick([0x37, 0x08, 0x01, 0x10, 0x01])
    let battery = parseClick([0x19, 0x10, 0x5a])
    check(ConnectionStatus.connecting.confirmsConnection(with: buttons), "first button state confirms connection")
    check(ConnectionStatus.connecting.confirmsConnection(with: battery), "first battery message confirms connection")
    check(!ConnectionStatus.connecting.confirmsConnection(with: .other), "unknown message does not confirm connection")
    check(!ConnectionStatus.scanning.confirmsConnection(with: buttons), "scanning cannot confirm a connection")
    check(!ConnectionStatus.connected.confirmsConnection(with: battery), "connection is confirmed only once")

    check(ConnectionStatus.connected.title(controllerName: "Zwift Click") == "Zwift Click connected", "connected status uses the advertised name")
    check(ConnectionStatus.connected.batteryTitle(level: 0) == "Battery: 0%", "zero battery is displayed")
    check(ConnectionStatus.connected.batteryTitle(level: nil) == "Battery: —", "unknown battery is displayed while connected")
    check(ConnectionStatus.scanning.batteryTitle(level: 90) == nil, "battery row is hidden while disconnected")

    check(ConnectionStatus.connected.connectionActionTitle == "Disconnect", "connected controller offers Disconnect")
    check(ConnectionStatus.manual.connectionActionTitle == "Connect" && ConnectionStatus.manual.allowsConnectionAction, "manual disconnect offers Connect")
    check(ConnectionStatus.idle.allowsConnectionAction, "inactivity disconnect offers Connect")
    check(ConnectionStatus.sleep.connectionActionTitle == "Connect" && ConnectionStatus.sleep.allowsConnectionAction, "sleep disconnect offers Connect")
    check(ConnectionStatus.sleep.batteryTitle(level: 90) == nil, "battery row is hidden after a sleep disconnect")
    check(ConnectionStatus.pauseReasonForSleep(current: nil, hasSavedController: true) == .sleep, "Mac sleep pauses the connection")
    check(ConnectionStatus.pauseReasonForSleep(current: .manual, hasSavedController: true) == .manual &&
          ConnectionStatus.pauseReasonForSleep(current: .idle, hasSavedController: true) == .idle, "Mac sleep keeps an earlier pause reason")
    check(ConnectionStatus.pauseReasonForSleep(current: nil, hasSavedController: false) == nil, "Mac sleep pauses nothing without a saved controller")
    check(!ConnectionStatus.connecting.allowsConnectionAction && !ConnectionStatus.disconnecting.allowsConnectionAction, "connection actions wait for a Bluetooth transition")

    var idle = ControllerIdleTimeout()
    check(!idle.hasExpired(at: 2000, afterMinutes: 20), "idle timeout starts disarmed")
    idle.recordActivity(at: 10)
    check(!idle.hasExpired(at: 1209.9, afterMinutes: 20), "still connected before twenty idle minutes")
    check(idle.hasExpired(at: 1210, afterMinutes: 20), "default timeout expires at twenty idle minutes")
    check(idle.hasExpired(at: 310, afterMinutes: 5), "custom timeout uses the configured minutes")
    idle.recordActivity(at: 1200)
    check(!idle.hasExpired(at: 1210, afterMinutes: 20), "button activity moves the timeout")
    idle.reset()
    check(!idle.hasExpired(at: 2000, afterMinutes: 20), "disconnect disarms the timeout")

    // Battery history (a temporary file, removed afterwards)
    check(BatteryEvent.reading(after: nil) == .connected && BatteryEvent.reading(after: 93) == .level,
          "first battery level marks the connection, the next ones a change")
    let batteryID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    let berlinWinter = TimeZone(secondsFromGMT: 3600)!
    let reading = BatteryRecord(date: Date(timeIntervalSince1970: 1_797_418_289), controller: "Zwift Click", id: batteryID,
                                side: nil, event: .connected, level: 93)
    check(reading.csvLine(timeZone: berlinWinter) == "2026-12-16T11:51:29+01:00,Zwift Click,\(batteryID.uuidString),,connected,93",
          "battery history line of a Click")
    let change = BatteryRecord(date: reading.date, controller: "Click, \"spare\"", id: batteryID, side: "left",
                               event: .batteryChanged, level: nil)
    check(change.csvLine(timeZone: berlinWinter) ==
          "2026-12-16T11:51:29+01:00,\"Click, \"\"spare\"\"\",\(batteryID.uuidString),left,battery_changed,",
          "battery history escapes names and leaves a missing level empty")
    let historyFolder = FileManager.default.temporaryDirectory.appendingPathComponent("HandyBar.SelfTest.\(UUID().uuidString)")
    let history = BatteryLog(file: historyFolder.appendingPathComponent("battery-history.csv"))
    let historyLines = { (try? String(contentsOf: history.file, encoding: .utf8))?.components(separatedBy: "\n") ?? [] }
    try? history.append(reading)
    try? history.append(change)
    check(historyLines() == [BatteryRecord.header, reading.csvLine(), change.csvLine(), ""],
          "battery history is created with one header, then extended")
    try? Data("edited by hand".utf8).write(to: history.file)
    try? history.append(reading)
    check(historyLines() == ["edited by hand", reading.csvLine(), ""], "battery history keeps a hand-edited last line apart")
    try? FileManager.default.removeItem(at: historyFolder)

    // Timed gestures and exclusivity
    var t = ClickGestureTracker()
    check(t.update(.plus, at: 0) == nil && t.advance(to: 1) == nil, "wake-up press is ignored")
    check(t.update(.none, at: 1) == nil, "wake-up release arms the tracker")
    check(t.update(.plus, at: 2) == nil, "tap waits for release")
    check(t.update(.none, at: 2.2) == .plus, "quick plus tap")
    check(t.update(.minus, at: 3) == nil, "minus begins without output")
    check(t.advance(to: 3.299) == nil, "299 ms is too early")
    check(t.advance(to: 3.3) == .longMinus, "minus fires at 300 ms")
    check(t.update(.none, at: 3.5) == nil, "long release does not also tap")
    check(t.update(.plus, at: 4) == nil && t.update(.none, at: 4.31) == .longPlus, "late timer still classifies long plus on release")
    check(t.update(.minus, at: 5) == nil && t.update(.none, at: 5.1) == .minus, "quick minus tap")
    check(t.update(.plus, at: 6) == nil && t.update(.both, at: 6.1) == nil, "second button upgrades a pending tap to chord")
    check(t.update(.plus, at: 6.2) == .both, "short chord fires on first release")
    check(t.update(.none, at: 6.4) == nil, "remaining button does not fire separately")
    check(t.update(.minus, at: 7) == nil && t.update(.both, at: 7.2) == nil, "chord starts when both are held")
    check(t.advance(to: 7.4) == nil && t.advance(to: 7.51) == .longBoth, "long chord measures 300 ms from the overlap")
    check(t.update(.minus, at: 7.6) == nil && t.update(.none, at: 7.7) == nil, "long chord emits only once")
    check(t.update(.both, at: 8) == nil && t.update(.none, at: 8.1) == .both, "one packet may report both buttons")
    check(t.update(.plus, at: 9) == nil && t.advance(to: 9.31) == .longPlus, "single hold fires once")
    check(t.update(.both, at: 9.4) == nil && t.update(.none, at: 9.5) == nil, "late second button cannot turn an emitted hold into a chord")
    check(t.update(.plus, at: 10) == nil && t.update(.minus, at: 10.1) == .plus, "non-overlapping presses remain separate")
    check(t.update(.none, at: 10.2) == .minus, "second non-overlapping tap fires")
    check(t.update(.plus, at: 11) == nil, "pending press before output toggle")
    t.reset()
    check(t.advance(to: 12) == nil && t.update(.none, at: 12) == nil, "reset cancels the pending gesture")
    check(t.update(.plus, at: 13) == nil && t.update(.none, at: 13.1) == .plus, "next press works after reset")

    var router = ClickGestureRouter()
    router.configure(holdDuration: 0.6, chordsEnabled: true)
    router.reset(waitForRelease: false)
    check(router.update(.plus, at: 1).isEmpty && router.advance(to: 1.59).isEmpty &&
          router.advance(to: 1.6) == [.longPlus], "custom hold threshold controls recognition")
    router.configure(holdDuration: nil, chordsEnabled: true)
    router.reset(waitForRelease: false)
    check(router.update(.plus, at: 2).isEmpty && router.update(.both, at: 2.03) == [.both],
          "fast single press still allows a chord inside the window")
    check(router.update(.none, at: 2.20).isEmpty, "fast chord does not repeat on release")
    check(router.update(.minus, at: 3).isEmpty && router.advance(to: 3.051) == [.minus],
          "with holds off and chords on a tap fires after the short chord window")
    router.configure(holdDuration: nil, chordsEnabled: false)
    router.reset(waitForRelease: false)
    check(router.update(.plus, at: 4) == [.plus] && router.deadline == nil, "race mode fires on press with no timer")
    check(router.update(.both, at: 4.01) == [.minus], "race mode handles the second press independently")
    check(router.update(.both, at: 5).isEmpty && router.update(.none, at: 5.1).isEmpty,
          "race mode emits no repeats or release action")
    check(router.update(.both, at: 6) == [.plus, .minus], "race mode handles both presses in one report")
    router.configure(holdDuration: 0.3, chordsEnabled: false)
    router.reset(waitForRelease: false)
    check(router.update(.both, at: 7).isEmpty && router.advance(to: 7.31) == [.longPlus, .longMinus],
          "with chords off, overlapping holds act independently")

    check(Shortcut.escape == Shortcut(code: 53, modifiers: 0, label: "Esc"), "Escape preset sends plain Escape")
    check(!Shortcut.escape.switchesApplications, "Escape uses regular keyboard output")
    check(Shortcut.commandTab.title == "⌘Tab", "Command-Tab preset label")
    check(Shortcut.commandTab.switchesApplications, "Command-Tab uses the system switcher sequence")
    check(!Shortcut(code: 48, modifiers: 0, label: "Tab").switchesApplications, "plain Tab uses regular output")

    // Controller selection and shortcuts
    let suite = "HandyBar.SelfTest.\(UUID().uuidString)"
    if let defaults = UserDefaults(suiteName: suite) {
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = ControllerPreferences(defaults: defaults)
        let first = UUID()
        let second = UUID()
        check(preferences.preferred == nil, "first launch has no preferred controller")
        preferences.preferred = first
        check(ControllerPreferences(defaults: defaults).preferred == first, "chosen controller can be reloaded")
        let offline = preferences.controllerChoices(includingOffline: [])
        check(offline.first?.id == first && offline.first?.title == "Zwift Click · Offline",
              "previously saved controllers remain editable without a discovery report")
        preferences.preferredControllerName = "Zwift Click Test"
        check(preferences.controllerChoices(includingOffline: []).first?.title == "Zwift Click Test · Offline",
              "offline row uses the saved advertised name")
        let detected = ControllerChoice(id: first, name: "Zwift Click Test")
        check(preferences.controllerChoices(includingOffline: [detected]) == [detected],
              "discovery replaces the offline row without duplicating its identifier")
        check(preferences.shortcut(for: .plus, controller: first, swap: false) == .arrow(up: true), "plus defaults to Up")
        check(preferences.shortcut(for: .minus, controller: first, swap: true) == .arrow(up: true), "swap reverses default arrows")
        let shortcut = Shortcut(code: 40, modifiers: 0x120000, label: "K")
        check(shortcut.title == "⇧⌘K", "shortcut label includes its modifiers")
        preferences.setShortcut(shortcut, for: .plus, controller: first)
        let reloaded = ControllerPreferences(defaults: defaults)
        check(reloaded.shortcut(for: .plus, controller: first, swap: true) == shortcut, "custom shortcut overrides swap and can be reloaded")
        check(reloaded.shortcut(for: .minus, controller: first, swap: false) == .arrow(up: false), "other button keeps its default")
        check(reloaded.shortcut(for: .plus, controller: second, swap: false) == .arrow(up: true), "other controller keeps its default")
        preferences.setShortcut(nil, for: .plus, controller: first)
        check(reloaded.shortcut(for: .plus, controller: first, swap: false) == .arrow(up: true), "reset restores default")
        check(preferences.idleMinutes == 20, "idle timeout defaults to twenty minutes")
        check(preferences.setIdleMinutes(" 90 ") && reloaded.idleMinutes == 90, "custom timeout is saved")
        check(!preferences.setIdleMinutes("0") && !preferences.setIdleMinutes("1441") &&
              !preferences.setIdleMinutes("2.5") && reloaded.idleMinutes == 90, "invalid input preserves the saved timeout")
        check(preferences.setIdleMinutes("1440") && reloaded.idleMinutes == 1440, "twenty-four hours is supported")
        check(preferences.holdsEnabled && preferences.chordsEnabled && preferences.holdMilliseconds == 300,
              "existing preferences default to holds and chords at 300 ms")
        check(preferences.setHoldMilliseconds("650") && reloaded.holdDuration == 0.65,
              "custom hold threshold is saved")
        check(!preferences.setHoldMilliseconds("49") && reloaded.holdMilliseconds == 650,
              "invalid hold threshold leaves saved value intact")
        preferences.holdsEnabled = false
        preferences.chordsEnabled = false
        check(reloaded.holdDuration == nil && !reloaded.chordsEnabled, "gesture toggles persist independently")

        check(preferences.outputEnabled, "keyboard output defaults to on")
        preferences.outputEnabled = false
        check(!reloaded.outputEnabled, "output off is remembered")
        check(preferences.shortcut(for: .longBoth, controller: first, swap: false) == nil, "chord hold starts unassigned")
        preferences.setShortcut(shortcut, for: .longPlus, controller: first)
        check(reloaded.shortcut(for: .longPlus, controller: first, swap: false) == shortcut, "hold mapping can be reloaded")
        check(reloaded.shortcut(for: .plus, controller: first, swap: false) == .arrow(up: true), "hold mapping leaves tap unchanged")

        check(preferences.rideShortcut(for: .up, hold: false) == .arrow(up: true)
              && preferences.rideShortcut(for: .left, hold: false) == .arrow(right: false)
              && preferences.rideShortcut(for: .y, hold: false) == nil
              && preferences.rideShortcut(for: .up, hold: true) == nil, "Ride D-pad defaults to the arrows, the rest unassigned")
        preferences.setRideShortcut(shortcut, for: .leftPaddleIn, hold: true)
        check(reloaded.rideShortcut(for: .leftPaddleIn, hold: true) == shortcut
              && reloaded.rideShortcut(for: .leftPaddleIn, hold: false) == nil, "Ride hold mapping can be reloaded")
        preferences.resetRideShortcuts()
        check(reloaded.rideShortcut(for: .leftPaddleIn, hold: true) == nil, "Ride shortcuts can be reset")
        check(ControllerChoice(id: rideControllerID, name: rideName).title == "Zwift Ride", "Ride is listed once, without a device suffix")
        preferences.preferred = rideControllerID
        preferences.preferredControllerName = "Zwift Click"
        check(reloaded.controllerChoices(includingOffline: []).first?.title == "Zwift Ride · Offline",
              "offline Ride keeps its name even after a Click")
    } else {
        check(false, "temporary preferences domain available")
    }

    print(failures == 0 ? "All \(count) checks passed." : "\(failures) of \(count) checks FAILED.")
    return failures == 0 ? 0 : 1
}
