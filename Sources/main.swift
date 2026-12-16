// HandyBar (handybar): turns the buttons of a Zwift Click or Zwift Ride into keyboard shortcuts.
// The default tap assignments are "+" for Up and "−" for Down on the Click, the arrows on the Ride's D-pad.
// Build and use: see README.md at the root of the repository.

import Foundation
import CoreBluetooth
import CoreGraphics
import AppKit
import ApplicationServices

// MARK: - Options

struct Options {
    var repeatOn = true
    var repeatDelay = 0.4               // seconds before the first repeat
    var repeatEvery = 0.3               // seconds between repeats
    var swap = false
}

let usage = """
Usage: handybar [options]
  --frontmost         send keys to the frontmost app (the default)
  --repeat-delay MS   wait before repeating an unmapped single hold (default 400)
  --repeat-every MS   time between repeats (default 300)
  --no-repeat         disable repeat for unmapped single holds
  --swap              reverse the default arrows for unassigned buttons
  --self-test         run the self-test and exit
  --help              show this help
"""

func parseOptions(_ args: [String]) -> Options {
    var o = Options()
    var i = 0
    func number(_ name: String) -> Double {
        i += 1
        guard i < args.count, let v = Double(args[i]), v >= 50, v <= 5000 else {
            print("\(name) needs a number of milliseconds between 50 and 5000.\n\n\(usage)"); exit(2)
        }
        return v / 1000
    }
    while i < args.count {
        switch args[i] {
        case "--frontmost": break
        case "--repeat-delay": o.repeatDelay = number("--repeat-delay")
        case "--repeat-every": o.repeatEvery = number("--repeat-every")
        case "--no-repeat": o.repeatOn = false
        case "--swap": o.swap = true
        case "--help", "-h": print(usage); exit(0)
        default: print("Unknown option: \(args[i])\n\n\(usage)"); exit(2)
        }
        i += 1
    }
    return o
}

func say(_ text: String) {
    let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
    print("\(f.string(from: Date()))  \(text)")
}

// MARK: - Keys

let keyHold = 0.04   // seconds between key down and key up, so a game reading the keys once per frame sees it

final class KeySender {
    private var switchingApplications = false

    func tap(_ shortcut: Shortcut) {
        // Keep generated keys out of the shortcut recorder and settings controls.
        if NSApp.isActive, NSApp.keyWindow is ControllerWindow || NSApp.keyWindow?.sheetParent is ControllerWindow { return }
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: shortcut.code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: shortcut.code, keyDown: false) else { return }
        if shortcut.modifiers != 0 {
            let flags = CGEventFlags(rawValue: shortcut.modifiers)
            down.flags = flags
            up.flags = flags
        }
        // The system switcher opens on Tab and commits when Command is released.
        let synthesizeCommand = shortcut.switchesApplications &&
            !CGEventSource.flagsState(.hidSystemState).contains(.maskCommand)
        if switchingApplications { return }
        if synthesizeCommand {
            let commandCode: CGKeyCode = 55
            guard let commandDown = CGEvent(keyboardEventSource: source, virtualKey: commandCode, keyDown: true),
                  let commandUp = CGEvent(keyboardEventSource: source, virtualKey: commandCode, keyDown: false) else { return }
            switchingApplications = true
            commandDown.type = .flagsChanged
            commandDown.flags = .maskCommand
            commandUp.type = .flagsChanged
            commandUp.flags = []
            commandDown.post(tap: .cghidEventTap)
            down.post(tap: .cghidEventTap)
            DispatchQueue.main.asyncAfter(deadline: .now() + keyHold) { [weak self] in
                up.post(tap: .cghidEventTap)
                commandUp.post(tap: .cghidEventTap)
                self?.switchingApplications = false
            }
        } else {
            down.post(tap: .cghidEventTap)
            DispatchQueue.main.asyncAfter(deadline: .now() + keyHold) { up.post(tap: .cghidEventTap) }
        }
    }
}

// MARK: - Timers

/// Timers run in the common modes so they keep firing while a menu or a window is being tracked
/// (a held button must keep repeating while the status menu is open).
@discardableResult
func commonTimer(after interval: TimeInterval, repeats: Bool, _ block: @escaping (Timer) -> Void) -> Timer {
    let timer = Timer(timeInterval: interval, repeats: repeats, block: block)
    RunLoop.main.add(timer, forMode: .common)
    return timer
}

// MARK: - Bluetooth

struct ControllerIdleTimeout {
    private var lastActivity: TimeInterval?

    mutating func recordActivity(at now: TimeInterval) {
        lastActivity = now
    }

    mutating func reset() {
        lastActivity = nil
    }

    func hasExpired(at now: TimeInterval, afterMinutes minutes: Int) -> Bool {
        guard let lastActivity = lastActivity else { return false }
        return now - lastActivity >= TimeInterval(minutes) * 60
    }
}

final class Bridge: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    let options: Options
    let keys: KeySender
    private var central: CBCentralManager!
    private var click: CBPeripheral?          // the connected device (a Click, or one side of a Ride)
    private var activeID: UUID?                // its controller identifier (rideControllerID for a Ride)
    private var discovered: [UUID: (peripheral: CBPeripheral, choice: ControllerChoice)] = [:]
    private var queuedSelection: UUID?
    private var pickerOpen = false
    private var switching = false
    private var idleTimeout = ControllerIdleTimeout()
    private var pauseReason: ConnectionStatus?
    private let preferences: ControllerPreferences
    private let onControllersChange: ([ControllerChoice], UUID?) -> Void
    private var tracker = ClickGestureRouter()
    private var held: HeldButtons = .none
    private var lastReportedButtons: HeldButtons = .none
    private var gestureTimer: Timer?
    private var repeatTimer: Timer?
    private var lastButtonPacket: TimeInterval = 0
    var onPreview: ((HeldButtons, String?) -> Void)?
    // Ride: both sides seen, the side connected, and its inputs (RideProtocol.swift).
    private var rideSides: [RideSide: CBPeripheral] = [:]
    private var rideConnectedSide: RideSide?
    private var rideFallback: Timer?
    private var rideState = RideInputState()
    private var rideTracker = RideGestureTracker()
    private var rideTimer: Timer?
    private var handshakeSent = false
    var onRidePreview: ((Set<RideInput>, String?) -> Void)?
    private var watchdog: Timer?
    private var connectTimeout: Timer?
    private var battery: Int?
    private var batteryRecord: BatteryRecord?   // last battery event of the current connection
    var onBatteryRecord: ((BatteryRecord) -> Void)?
    private var stopping = false
    private var diagnosticsRunning = false
    private var status: ConnectionStatus = .starting {
        didSet {
            if status != oldValue {
                publishConnection()
                publishControllers()
            }
        }
    }
    private let onStatusChange: (ConnectionStatus, String?, Int?) -> Void

    private let serviceIDs = [CBUUID(string: clickService), CBUUID(string: rideServiceID)]
    private let notifyID = CBUUID(string: clickNotify)
    private let writeID = CBUUID(string: clickWrite)
    private let replyID = CBUUID(string: rideReply)

    private var rideActive: Bool { activeID == rideControllerID }

    /// Connected to the right side of a Ride: keep looking for the left side, which relays both sides.
    private var rideWaitsForLeft: Bool { rideActive && click != nil && rideConnectedSide != .left }

    init(options: Options, preferences: ControllerPreferences,
         onStatusChange: @escaping (ConnectionStatus, String?, Int?) -> Void,
         onControllersChange: @escaping ([ControllerChoice], UUID?) -> Void) {
        self.options = options
        self.preferences = preferences
        self.onControllersChange = onControllersChange
        self.onStatusChange = onStatusChange
        self.keys = KeySender()
        super.init()
        tracker.configure(holdDuration: preferences.holdDuration, chordsEnabled: preferences.chordsEnabled)
        rideTracker.configure(holdDuration: preferences.holdDuration)
        central = CBCentralManager(delegate: self, queue: nil)
        // A silent controller must not leave the preview or repeats stuck.
        watchdog = commonTimer(after: 0.5, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if self.held != .none, now - self.lastButtonPacket > 1 {
                self.resetInput()
            }
            if self.idleTimeout.hasExpired(at: now, afterMinutes: self.preferences.idleMinutes) {
                self.pauseConnection(reason: .idle)
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(macWillSleep), name: NSWorkspace.willSleepNotification, object: nil)
    }

    private func receiveButtons(_ buttons: HeldButtons) {
        let now = ProcessInfo.processInfo.systemUptime
        let changed = buttons != held
        lastButtonPacket = now
        if buttons != lastReportedButtons {
            idleTimeout.recordActivity(at: now)
            lastReportedButtons = buttons
        }
        if changed {
            repeatTimer?.invalidate()
            held = buttons
            onPreview?(held, nil)
        }
        let gestures = tracker.update(buttons, at: now)
        for gesture in gestures { perform(gesture) }
        if changed || !gestures.isEmpty { scheduleHold() }
    }

    private func scheduleHold() {
        gestureTimer?.invalidate()
        guard let deadline = tracker.deadline else { return }
        let delay = max(0.001, deadline - ProcessInfo.processInfo.systemUptime)
        gestureTimer = commonTimer(after: delay, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - self.lastButtonPacket <= 1 else {
                self.resetInput()
                return
            }
            for gesture in self.tracker.advance(to: now) { self.perform(gesture) }
            self.scheduleHold()
        }
    }

    private func perform(_ gesture: ClickGesture) {
        guard let id = activeID else { return }
        let shortcut = preferences.shortcut(for: gesture, controller: id, swap: options.swap)
        let fallback = gesture.singleTapFallback
        let action = shortcut ?? fallback.flatMap {
            preferences.shortcut(for: $0, controller: id, swap: options.swap)
        }
        let keyPreview = action.map { "Assigned key: \($0.title)" } ?? "No key assigned"
        onPreview?(held, "\(gesture.title) · \(keyPreview)")
        guard preferences.outputEnabled, let action = action else { return }
        keys.tap(action)

        // Preserve repeating for a single hold without a custom hold action.
        guard shortcut == nil, let tap = fallback, options.repeatOn,
              held == (tap == .plus ? .plus : .minus) else { return }
        let delay = max(0.05, options.repeatDelay - (tracker.holdDuration ?? 0))
        repeatTimer = commonTimer(after: delay, repeats: false) { [weak self] _ in
            guard let self = self, self.repeatIsCurrent else { return }
            self.keys.tap(action)
            self.repeatTimer = commonTimer(after: self.options.repeatEvery, repeats: true) { [weak self] timer in
                guard let self = self, self.repeatIsCurrent else {
                    timer.invalidate()
                    return
                }
                self.keys.tap(action)
            }
        }
    }

    // Ride: one shortcut per press, a tap or a hold (no repeat, no chords).
    private func receiveRide(_ frame: RideFrame) {
        let now = ProcessInfo.processInfo.systemUptime
        let pressed = rideState.update(with: frame)
        if pressed != rideTracker.held {
            idleTimeout.recordActivity(at: now)
            onRidePreview?(pressed, nil)
        }
        let gestures = rideTracker.update(pressed, at: now) { input in
            self.preferences.rideShortcut(for: input, hold: true) != nil
        }
        for gesture in gestures { performRide(gesture) }
        scheduleRideHold()
    }

    private func scheduleRideHold() {
        rideTimer?.invalidate()
        guard let deadline = rideTracker.deadline else { return }
        let delay = max(0.001, deadline - ProcessInfo.processInfo.systemUptime)
        rideTimer = commonTimer(after: delay, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            for gesture in self.rideTracker.advance(to: ProcessInfo.processInfo.systemUptime) { self.performRide(gesture) }
            self.scheduleRideHold()
        }
    }

    private func performRide(_ gesture: RideGesture) {
        let action = preferences.rideShortcut(for: gesture.input, hold: gesture.hold)
        let keyPreview = action.map { "Assigned key: \($0.title)" } ?? "No key assigned"
        onRidePreview?(rideTracker.held, "\(gesture.title) · \(keyPreview)")
        guard preferences.outputEnabled, let action = action else { return }
        keys.tap(action)
    }

    private var repeatIsCurrent: Bool {
        preferences.outputEnabled && ProcessInfo.processInfo.systemUptime - lastButtonPacket <= 1
    }

    func shortcutsDidChange(for controller: UUID) {
        if activeID == controller { cancelGesture() }
    }

    func holdSettingsDidChange() {
        tracker.configure(holdDuration: preferences.holdDuration, chordsEnabled: preferences.chordsEnabled)
        rideTracker.configure(holdDuration: preferences.holdDuration)
        cancelGesture()
    }

    func setOutputEnabled(_ enabled: Bool) {
        preferences.outputEnabled = enabled
        cancelGesture()
    }

    private func cancelGesture() {
        repeatTimer?.invalidate()
        gestureTimer?.invalidate()
        tracker.reset(waitForRelease: held != .none)
        rideTimer?.invalidate()
        rideTracker.cancelPending()
    }

    private func resetInput() {
        cancelGesture()
        tracker.reset()
        held = .none
        onPreview?(held, nil)
        rideTracker.reset()
        rideState.reset()
        onRidePreview?([], nil)
    }

    // Scan / connect
    func setPickerOpen(_ open: Bool) {
        pickerOpen = open
        if open {
            publishControllers()
            scan()
        } else if (click != nil || pauseReason != nil), central.state == .poweredOn {
            if central.isScanning && !rideWaitsForLeft { central.stopScan() }
            discovered = discovered.filter {
                $0.key == activeID || $0.key == queuedSelection ||
                    (pauseReason != nil && $0.key == preferences.preferred)
            }
        }
    }

    private func publishConnection() {
        let name = activeID.flatMap { discovered[$0]?.choice.name }
        onStatusChange(status, name, battery)
    }

    private func publishControllers() {
        guard pickerOpen else { return }
        let choices = discovered.values.map(\.choice).sorted { $0.title < $1.title }
        onControllersChange(choices, queuedSelection ?? activeID)
    }

    func setDiagnosticsRunning(_ running: Bool) {
        diagnosticsRunning = running
        if running {
            queuedSelection = nil
            central.stopScan()
            if let click = click { central.cancelPeripheralConnection(click) }
            resetController()
            status = .diagnostics
            publishControllers()
        } else {
            centralManagerDidUpdateState(central)
        }
    }

    private func scan() {
        guard !stopping, !diagnosticsRunning, central.state == .poweredOn else { return }
        if click == nil {
            if let pauseReason = pauseReason {
                status = pauseReason
            } else {
                status = preferences.preferred == nil && !discovered.isEmpty ? .choose : .scanning
            }
        }
        if (pickerOpen || (click == nil && pauseReason == nil) || rideWaitsForLeft), !central.isScanning {
            central.scanForPeripherals(withServices: nil, options: nil)
        }
    }

    func selectController(_ id: UUID) {
        guard !stopping, !diagnosticsRunning, central.state == .poweredOn,
              discovered[id] != nil, id != activeID else { return }
        pauseReason = nil
        preferences.preferred = id
        preferences.preferredControllerName = discovered[id]?.choice.name
        if let current = click {
            queuedSelection = id
            resetInput()
            connectTimeout?.invalidate()
            status = .connecting
            publishControllers()
            if !switching {
                switching = true
                central.cancelPeripheralConnection(current)
            }
        } else {
            connectController(id)
        }
    }

    func togglePreferredConnection() -> Bool {
        guard status.allowsConnectionAction else { return true }
        if status == .connected {
            disconnectManually()
            return true
        }
        guard let id = preferences.preferred else { return false }
        if discovered[id] != nil {
            selectController(id)
        } else {
            pauseReason = nil
            scan()
        }
        return true
    }

    func disconnectManually() {
        pauseConnection(reason: .manual)
    }

    private func pauseConnection(reason: ConnectionStatus) {
        guard !stopping, !switching, status == .connected, let current = click else { return }
        pauseReason = reason
        switching = true
        idleTimeout.reset()
        resetInput()
        status = .disconnecting
        if reason == .idle {
            say("Disconnecting the controller after \(preferences.idleMinutes) min without button activity.")
        } else {
            say("Disconnecting the controller manually.")
        }
        central.cancelPeripheralConnection(current)
    }

    /// Let the controller sleep along with the Mac. Nothing reconnects on wake: the user chooses Connect.
    @objc private func macWillSleep(_ notification: Notification) {
        guard !stopping, !diagnosticsRunning else { return }
        let reason = ConnectionStatus.pauseReasonForSleep(current: pauseReason,
                                                          hasSavedController: preferences.preferred != nil)
        guard reason != pauseReason else { return }
        pauseReason = reason
        queuedSelection = nil
        rideFallback?.invalidate()
        rideFallback = nil
        connectTimeout?.invalidate()
        idleTimeout.reset()
        resetInput()
        closeBatteryRecord()    // now: the disconnection itself may only be reported on wake
        if central.state == .poweredOn, central.isScanning { central.stopScan() }
        guard let current = click else {
            say("The Mac is going to sleep: automatic connection paused.")
            scan()      // shows the pause; only an open picker keeps looking for controllers
            return
        }
        say("The Mac is going to sleep: disconnecting the controller.")
        status = .disconnecting
        if !switching {
            switching = true
            central.cancelPeripheralConnection(current)
        }
        // macOS waits for this method before sleeping: leave the disconnection up to one second to go out.
        let deadline = Date(timeIntervalSinceNow: 1)
        while click != nil, Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        }
    }

    func stop() {
        guard !stopping else { return }
        stopping = true
        closeBatteryRecord()
        resetInput()
        connectTimeout?.invalidate()
        watchdog?.invalidate()
        if central.state == .poweredOn {
            central.stopScan()
            if let click = click { central.cancelPeripheralConnection(click) }
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard !stopping, !diagnosticsRunning else { return }
        if central.state == .poweredOn {
            scan()
            return
        }

        queuedSelection = nil
        discovered.removeAll()
        rideSides.removeAll()
        rideFallback?.invalidate()
        resetController()
        switch central.state {
        case .poweredOff:
            status = .bluetoothOff
            say("Bluetooth is off.")
        case .unauthorized:
            status = .unauthorized
            say("Bluetooth not allowed: System Settings > Privacy & Security > Bluetooth, allow HandyBar or the Terminal app used to launch it.")
        case .unsupported:
            status = .unsupported
            say("This Mac has no usable Bluetooth LE.")
        case .unknown, .resetting: status = .starting
        default: status = .unavailable
        }
        publishControllers()
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        // "Zwift Click" and "Zwift Ride" only: the Zwift Hub exposes the same service, and connecting to it
        // would take the control away from the trainer app.
        guard !stopping, !diagnosticsRunning, central.state == .poweredOn else { return }
        if name == rideName {
            discoverRide(peripheral, advertisementData: advertisementData)
            return
        }
        guard name.hasPrefix("Zwift Click") else { return }
        let id = peripheral.identifier
        if discovered[id] == nil {
            discovered[id] = (peripheral, ControllerChoice(id: id, name: name))
            publishControllers()
        }
        guard click == nil, pauseReason == nil else { return }
        if preferences.preferred == id {
            preferences.preferredControllerName = name
            connectController(id)
        } else if preferences.preferred == nil {
            status = .choose
        }
    }

    /// The Ride is one controller with two devices. Its left side relays the right side's inputs,
    /// so HandyBar connects to the left side, and to the right side only when the left one stays silent.
    private func discoverRide(_ peripheral: CBPeripheral, advertisementData: [String: Any]) {
        let id = rideControllerID
        let side = RideSide(manufacturerData: advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data) ?? .right
        rideSides[side] = peripheral
        let choice = ControllerChoice(id: id, name: rideName)

        if rideActive, let current = click, current !== peripheral {
            // Connected to the right side and the left one is back: move to the left side.
            guard side == .left, rideConnectedSide != .left, !switching, pauseReason == nil, status == .connected else { return }
            discovered[id] = (peripheral, choice)
            say("Moving to the left side of the Ride, which relays both sides.")
            queuedSelection = id
            resetInput()
            connectTimeout?.invalidate()
            status = .connecting
            switching = true
            central.cancelPeripheralConnection(current)
            return
        }
        if click == nil || !rideActive {
            discovered[id] = (rideSides[.left] ?? peripheral, choice)
            publishControllers()
        }
        guard click == nil, pauseReason == nil else { return }
        if preferences.preferred == id {
            preferences.preferredControllerName = rideName
            if rideSides[.left] != nil {
                connectController(id)
            } else if rideFallback == nil {
                rideFallback = commonTimer(after: 3, repeats: false) { [weak self] _ in
                    guard let self = self else { return }
                    self.rideFallback = nil
                    guard self.click == nil, self.pauseReason == nil, self.preferences.preferred == id,
                          self.discovered[id] != nil else { return }
                    say("Left side of the Ride not found: connecting to the right side.")
                    self.connectController(id)
                }
            }
        } else if preferences.preferred == nil {
            status = .choose
        }
    }

    private func connectController(_ id: UUID) {
        guard let device = discovered[id] else { return }
        let peripheral = device.peripheral
        rideFallback?.invalidate()
        rideFallback = nil
        click = peripheral
        activeID = id
        rideConnectedSide = id == rideControllerID ? rideSides.first(where: { $0.value === peripheral })?.key : nil
        if !pickerOpen && !rideWaitsForLeft { central.stopScan() }
        status = .connecting
        peripheral.delegate = self
        say("Connecting to \(device.choice.title)…")
        central.connect(peripheral, options: nil)
        connectTimeout?.invalidate()
        connectTimeout = commonTimer(after: 15, repeats: false) { [weak self] _ in
            guard let self = self, let c = self.click, self.status == .connecting else { return }
            say("The controller did not become ready in time.")
            self.central.cancelPeripheralConnection(c)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard !stopping, !switching, peripheral === click else { return }
        // A Click V2 may also expose FC82: Clicks keep looking for their own service only.
        peripheral.discoverServices(rideActive ? [CBUUID(string: rideServiceID)] : [CBUUID(string: clickService)])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard !stopping, peripheral === click else { return }
        say("Connection failed: \(error?.localizedDescription ?? "unknown error").")
        lost()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard !stopping, peripheral === click else { return }
        say("Controller disconnected.")
        lost()
    }

    private func lost() {
        let next = queuedSelection
        queuedSelection = nil
        if let id = activeID, id == rideControllerID, let gone = click {
            // Forget the side that left; the other side may still be there.
            for (side, peripheral) in rideSides where peripheral === gone { rideSides[side] = nil }
            if pauseReason == nil {
                if let other = rideSides[.left] ?? rideSides[.right] {
                    discovered[id] = (other, ControllerChoice(id: id, name: rideName))
                } else if next != id {
                    discovered[id] = nil
                }
            }
        } else if pauseReason == nil, let id = activeID {
            discovered[id] = nil
        }
        resetController()
        if let next = next, discovered[next] != nil, central.state == .poweredOn {
            connectController(next)
        } else {
            // Restart discovery so a previously seen controller can be reported again.
            if central.state == .poweredOn, central.isScanning { central.stopScan() }
            scan()
        }
        publishControllers()
    }

    private func resetController() {
        closeBatteryRecord()
        idleTimeout.reset()
        lastReportedButtons = .none
        connectTimeout?.invalidate()
        resetInput()
        click = nil
        activeID = nil
        rideConnectedSide = nil
        handshakeSent = false
        battery = nil
        switching = false
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard !stopping, !switching, peripheral === click else { return }
        guard let service = peripheral.services?.first(where: { serviceIDs.contains($0.uuid) }) else {
            say("This device has no controller service.")
            central.cancelPeripheralConnection(peripheral); return
        }
        // The Ride also answers the handshake on 00000004: listen to it too, as the diagnostics did.
        peripheral.discoverCharacteristics(rideActive ? [notifyID, writeID, replyID] : [notifyID, writeID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard !stopping, !switching, peripheral === click else { return }
        guard let notify = service.characteristics?.first(where: { $0.uuid == notifyID }) else {
            say("Controller characteristic 00000002 missing.")
            central.cancelPeripheralConnection(peripheral); return
        }
        peripheral.setNotifyValue(true, for: notify)
        if rideActive, let reply = service.characteristics?.first(where: { $0.uuid == replyID }),
           !reply.properties.intersection([.notify, .indicate]).isEmpty {
            peripheral.setNotifyValue(true, for: reply)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard !stopping, !switching, peripheral === click else { return }
        if let error = error {
            say("Could not listen to the controller: \(error.localizedDescription)")
            central.cancelPeripheralConnection(peripheral); return
        }
        let characteristics = characteristic.service?.characteristics ?? []
        if rideActive {
            // Send the handshake once both 00000002 and 00000004 are listened to.
            let listening = characteristics.contains { $0.uuid == notifyID && $0.isNotifying }
            let replyReady = characteristics.first(where: { $0.uuid == replyID }).map {
                $0.isNotifying || $0.properties.intersection([.notify, .indicate]).isEmpty
            } ?? true
            guard listening, replyReady else { return }
        }
        guard !handshakeSent else { return }
        guard characteristic.isNotifying,
              let write = characteristics.first(where: { $0.uuid == writeID }) else {
            say("Controller characteristic 00000003 missing.")
            central.cancelPeripheralConnection(peripheral); return
        }
        handshakeSent = true
        // The controller stays silent until it has received "RideOn".
        let type: CBCharacteristicWriteType =
            (write.properties.contains(.writeWithoutResponse) && !write.properties.contains(.write)) ? .withoutResponse : .withResponse
        peripheral.writeValue(Data(rideOn), for: write, type: type)
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard !stopping, !switching, peripheral === click else { return }
        if let error = error {
            say("\"RideOn\" refused: \(error.localizedDescription)")
            central.cancelPeripheralConnection(peripheral)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard !stopping, !switching, peripheral === click else { return }
        guard error == nil, let data = characteristic.value else { return }
        let bytes = [UInt8](data)
        if rideActive {
            receiveRideValue(bytes, from: characteristic)
            return
        }
        guard characteristic.uuid == notifyID else { return }
        let message = parseClick(bytes)
        if status.confirmsConnection(with: message) {
            confirmConnection()
        }
        switch message {
        case let .buttons(plus, minus):
            receiveButtons(HeldButtons(plus: plus, minus: minus))
        case .battery(let level):
            updateBattery(level)
        case .other:
            break
        }
    }

    private func confirmConnection() {
        connectTimeout?.invalidate()
        idleTimeout.recordActivity(at: ProcessInfo.processInfo.systemUptime)
        status = .connected
        let name = activeID.flatMap { discovered[$0]?.choice.name } ?? "Controller"
        let side = rideConnectedSide.map { $0 == .left ? " (left side)" : " (right side)" } ?? ""
        say("\(name) connected\(side).")
    }

    private func updateBattery(_ level: Int) {
        guard level != battery else { return }
        let event = BatteryEvent.reading(after: battery)
        battery = level
        publishConnection()
        say("Controller battery: \(level) %")
        guard let id = activeID else { return }
        let record = BatteryRecord(date: Date(), controller: discovered[id]?.choice.name ?? "Controller", id: id,
                                   side: rideConnectedSide.map { $0 == .left ? "left" : "right" },
                                   event: event, level: level)
        batteryRecord = record
        onBatteryRecord?(record)
    }

    /// Adds the end of the connection to the battery history, once, if a level was received.
    private func closeBatteryRecord() {
        guard var record = batteryRecord else { return }
        batteryRecord = nil
        record.date = Date()
        record.event = .disconnected
        onBatteryRecord?(record)
    }

    /// Ride: the "RideOn" reply on 00000004, then input frames and battery levels on 00000002.
    private func receiveRideValue(_ bytes: [UInt8], from characteristic: CBCharacteristic) {
        if characteristic.uuid == replyID {
            if bytes == rideOn, status == .connecting { confirmConnection() }
            return
        }
        guard characteristic.uuid == notifyID else { return }
        if let frame = RideFrame(bytes) {
            if status == .connecting { confirmConnection() }
            receiveRide(frame)
        } else if case let .battery(level) = parseClick(bytes) {
            if status == .connecting { confirmConnection() }
            updateBattery(level)
        }
    }
}

// MARK: - Start

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.contains("--self-test") { exit(runSelfTest()) }
let options = parseOptions(arguments)

// Sending keys to another app needs the Accessibility permission (macOS asks once).
let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
if !AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary) {
    say("Accessibility not allowed yet: System Settings > Privacy & Security > Accessibility, allow HandyBar or the Terminal app used to launch it, then start handybar again.")
}

// Preferences were stored under "local.handybar" up to build 16: copy them once.
if let identifier = Bundle.main.bundleIdentifier,
   migratePreferences(from: legacyPreferencesDomain, to: identifier) {
    say("Preferences copied from the previous identifier (\(legacyPreferencesDomain)).")
}

let application = NSApplication.shared
application.setActivationPolicy(.accessory)
say("Use Controllers… in the HandyBar menu to choose a controller and edit shortcuts.")
let preferences = ControllerPreferences()
let statusMenu = StatusMenu(outputEnabled: preferences.outputEnabled, onQuit: requestQuit)
let controllerWindow = ControllerWindow(preferences: preferences, swap: options.swap)
let bridge = Bridge(options: options, preferences: preferences, onStatusChange: { state, name, battery in
    statusMenu.update(state, controllerName: name, batteryLevel: battery)
    controllerWindow.updateConnection(state, controllerName: name, batteryLevel: battery)
}, onControllersChange: controllerWindow.update)
bridge.onPreview = controllerWindow.updatePreview
bridge.onRidePreview = controllerWindow.updateRidePreview
statusMenu.onOutput = { enabled in
    bridge.setOutputEnabled(enabled)
    controllerWindow.updateOutput(enabled)
}

// Battery history (see BatteryLog.swift).
let batteryLog = BatteryLog.standard
@discardableResult
func saveBattery(_ record: BatteryRecord) -> Bool {
    do {
        try batteryLog.append(record)
        return true
    } catch {
        say("Could not write the battery history: \(error.localizedDescription)")
        return false
    }
}
bridge.onBatteryRecord = { record in saveBattery(record) }
controllerWindow.onBatteryChange = { controller, date in
    saveBattery(BatteryRecord(date: date, controller: controller.name, id: controller.id, side: nil,
                              event: .batteryChanged, level: nil))
}
statusMenu.onBatteryHistory = {
    try? batteryLog.createIfNeeded()
    if !NSWorkspace.shared.open(batteryLog.file) {
        NSWorkspace.shared.activateFileViewerSelecting([batteryLog.file])
    }
}

controllerWindow.onDisconnect = bridge.disconnectManually
controllerWindow.onConnect = bridge.selectController
controllerWindow.onEdit = bridge.shortcutsDidChange
controllerWindow.onHoldSettingsChange = bridge.holdSettingsDidChange
controllerWindow.onClose = { bridge.setPickerOpen(false) }
func openControllers() {
    bridge.setPickerOpen(true)
    application.activate(ignoringOtherApps: true)
    controllerWindow.makeKeyAndOrderFront(nil)
}

let diagnostics = ControllerDiagnostics()
diagnostics.onSessionChange = bridge.setDiagnosticsRunning
statusMenu.onDiagnostics = {
    application.activate(ignoringOtherApps: true)
    diagnostics.showWindow(nil)
}

statusMenu.onControllers = openControllers

// Updates from the GitHub releases (see Updater.swift).
let updater = Updater()
updater.onAvailable = { release in statusMenu.setAvailableUpdate(build: release?.build) }
updater.onBusy = { busy in
    statusMenu.setUpdateBusy(busy)
    if !busy { statusMenu.setAvailableUpdate(build: updater.available?.build) }
}
updater.onRestart = requestQuit
statusMenu.onUpdates = updater.menuAction
DispatchQueue.main.async { updater.start() }
statusMenu.onConnectionAction = {
    if !bridge.togglePreferredConnection() { openControllers() }
}

var quitRequested = false
func requestQuit() {
    guard !quitRequested else { return }
    quitRequested = true
    say("Stopping.")
    bridge.stop()
    diagnostics.stopSession()
    // Give queued key-up events and the Bluetooth cancellation time to run.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { exit(0) }
}

signal(SIGINT, SIG_IGN)
let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
interrupt.setEventHandler(handler: requestQuit)
interrupt.resume()

application.run()
