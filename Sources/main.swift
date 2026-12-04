// HandyBar (handybar): turns the two Zwift Click buttons into keyboard shortcuts.
// The default assignments are "+" for Up and "−" for Down. A held button repeats the shortcut.
// Build and use: see README.md at the root of the repository.

import Foundation
import CoreBluetooth
import CoreGraphics
import AppKit
import ApplicationServices

// MARK: - Options

struct Options {
    var app: String? = "Pedal Mania"   // nil = the frontmost app
    var repeatOn = true
    var repeatDelay = 0.4               // seconds before the first repeat
    var repeatEvery = 0.3               // seconds between repeats
    var swap = false
}

let usage = """
Usage: handybar [options]
  --app NAME          send the keys to this app (default: "Pedal Mania")
  --frontmost         send the keys to whatever app is in front instead
  --repeat-delay MS   wait before repeating a held button (default 400)
  --repeat-every MS   time between repeats (default 300)
  --no-repeat         one key per press, even when held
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
        case "--app":
            i += 1
            guard i < args.count else { print("--app needs a name.\n\n\(usage)"); exit(2) }
            o.app = args[i]
        case "--frontmost": o.app = nil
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
    let app: String?
    private var warnedMissing = false

    init(app: String?) { self.app = app }

    private func targetPid() -> pid_t? {
        guard let app = app else { return nil }
        return NSWorkspace.shared.runningApplications
            .first { $0.localizedName?.caseInsensitiveCompare(app) == .orderedSame }?
            .processIdentifier
    }

    func tap(_ shortcut: Shortcut) {
        if app == nil, NSApp.keyWindow is ControllerWindow { return }
        var pid: pid_t? = nil
        if app != nil {
            pid = targetPid()
            if pid == nil {
                if !warnedMissing { say("\(app!) is not running: key not sent."); warnedMissing = true }
                return
            }
            warnedMissing = false
        }
        let target = pid
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: shortcut.code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: shortcut.code, keyDown: false) else { return }
        if shortcut.modifiers != 0 {
            let flags = CGEventFlags(rawValue: shortcut.modifiers)
            down.flags = flags
            up.flags = flags
        }
        func post(_ e: CGEvent) { if let target = target { e.postToPid(target) } else { e.post(tap: .cghidEventTap) } }
        post(down)
        DispatchQueue.main.asyncAfter(deadline: .now() + keyHold) { post(up) }
    }
}

// MARK: - Bluetooth

final class Bridge: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    let options: Options
    let keys: KeySender
    private var central: CBCentralManager!
    private var click: CBPeripheral?
    private var discovered: [UUID: (peripheral: CBPeripheral, choice: ControllerChoice)] = [:]
    private var queuedSelection: UUID?
    private var pickerOpen = false
    private var switching = false
    private let preferences: ControllerPreferences
    private let onControllersChange: ([ControllerChoice], UUID?, ConnectionStatus) -> Void
    private var tracker = ButtonTracker()
    private var repeats: [ClickButton: Timer] = [:]
    private var lastPacket = Date()
    private var watchdog: Timer?
    private var connectTimeout: Timer?
    private var battery: Int?
    private var stopping = false
    private var status: ConnectionStatus = .starting {
        didSet {
            if status != oldValue {
                onStatusChange(status)
                publishControllers()
            }
        }
    }
    private let onStatusChange: (ConnectionStatus) -> Void

    private let serviceID = CBUUID(string: clickService)
    private let notifyID = CBUUID(string: clickNotify)
    private let writeID = CBUUID(string: clickWrite)

    init(options: Options, preferences: ControllerPreferences,
         onStatusChange: @escaping (ConnectionStatus) -> Void,
         onControllersChange: @escaping ([ControllerChoice], UUID?, ConnectionStatus) -> Void) {
        self.options = options
        self.preferences = preferences
        self.onControllersChange = onControllersChange
        self.onStatusChange = onStatusChange
        self.keys = KeySender(app: options.app)
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
        // A held button must not repeat forever if the Click goes silent.
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self, !self.repeats.isEmpty, Date().timeIntervalSince(self.lastPacket) > 1 else { return }
            say("Click silent: repeat stopped.")
            self.stopRepeats(); self.tracker.reset()
        }
    }

    // Keys
    private func pressed(_ button: ClickButton) {
        guard let id = click?.identifier else { return }
        let shortcut = preferences.shortcut(for: button, controller: id, swap: options.swap)
        keys.tap(shortcut)
        guard options.repeatOn else { return }
        repeats[button]?.invalidate()
        repeats[button] = Timer.scheduledTimer(withTimeInterval: options.repeatDelay, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.keys.tap(shortcut)
            self.repeats[button] = Timer.scheduledTimer(withTimeInterval: self.options.repeatEvery, repeats: true) { [weak self] _ in
                self?.keys.tap(shortcut)
            }
        }
    }

    func shortcutsDidChange(for controller: UUID) {
        if click?.identifier == controller { stopRepeats() }
    }

    private func released(_ button: ClickButton) {
        repeats[button]?.invalidate()
        repeats[button] = nil
    }

    private func stopRepeats() {
        repeats.values.forEach { $0.invalidate() }
        repeats.removeAll()
    }

    // Scan / connect
    func setPickerOpen(_ open: Bool) {
        pickerOpen = open
        if open {
            publishControllers()
            scan()
        } else if click != nil, central.state == .poweredOn {
            central.stopScan()
            discovered = discovered.filter { $0.key == click?.identifier || $0.key == queuedSelection }
        }
    }

    private func publishControllers() {
        guard pickerOpen else { return }
        let choices = discovered.values.map(\.choice).sorted { $0.title < $1.title }
        onControllersChange(choices, queuedSelection ?? click?.identifier, status)
    }

    private func scan() {
        guard !stopping, central.state == .poweredOn else { return }
        if click == nil {
            status = preferences.preferred == nil && !discovered.isEmpty ? .choose : .scanning
        }
        if (click == nil || pickerOpen), !central.isScanning {
            central.scanForPeripherals(withServices: nil, options: nil)
        }
    }

    func selectController(_ id: UUID) {
        guard !stopping, central.state == .poweredOn,
              discovered[id] != nil, id != click?.identifier else { return }
        preferences.preferred = id
        if let current = click {
            queuedSelection = id
            stopRepeats()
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

    func stop() {
        guard !stopping else { return }
        stopping = true
        stopRepeats()
        connectTimeout?.invalidate()
        watchdog?.invalidate()
        if central.state == .poweredOn {
            central.stopScan()
            if let click = click { central.cancelPeripheralConnection(click) }
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard !stopping else { return }
        if central.state == .poweredOn {
            scan()
            return
        }

        queuedSelection = nil
        discovered.removeAll()
        resetController()
        switch central.state {
        case .poweredOff:
            status = .bluetoothOff
            say("Bluetooth is off.")
        case .unauthorized:
            status = .unauthorized
            say("Bluetooth not allowed: System Settings > Privacy & Security > Bluetooth, allow Terminal (or the app running handybar).")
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
        // "Zwift Click" only: the Zwift Hub exposes the same service, and connecting to it
        // would take the control away from the trainer app.
        guard !stopping, central.state == .poweredOn, name.hasPrefix("Zwift Click") else { return }
        let id = peripheral.identifier
        if discovered[id] == nil {
            discovered[id] = (peripheral, ControllerChoice(id: id, name: name))
            publishControllers()
        }
        guard click == nil else { return }
        if preferences.preferred == id {
            connectController(id)
        } else if preferences.preferred == nil {
            status = .choose
        }
    }

    private func connectController(_ id: UUID) {
        guard let device = discovered[id] else { return }
        let peripheral = device.peripheral
        if !pickerOpen { central.stopScan() }
        click = peripheral
        status = .connecting
        peripheral.delegate = self
        say("Connecting to \(device.choice.title)…")
        central.connect(peripheral, options: nil)
        connectTimeout?.invalidate()
        connectTimeout = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            guard let self = self, let c = self.click, self.status == .connecting else { return }
            say("The Click did not become ready in time.")
            self.central.cancelPeripheralConnection(c)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard !stopping, !switching, peripheral === click else { return }
        peripheral.discoverServices([serviceID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard !stopping, peripheral === click else { return }
        say("Connection failed: \(error?.localizedDescription ?? "unknown error").")
        lost()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard !stopping, peripheral === click else { return }
        say("Click disconnected.")
        lost()
    }

    private func lost() {
        let next = queuedSelection
        queuedSelection = nil
        if let id = click?.identifier { discovered[id] = nil }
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
        connectTimeout?.invalidate()
        stopRepeats()
        tracker.reset()
        click = nil
        battery = nil
        switching = false
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard !stopping, !switching, peripheral === click else { return }
        guard let service = peripheral.services?.first(where: { $0.uuid == serviceID }) else {
            say("This device has no Click service.")
            central.cancelPeripheralConnection(peripheral); return
        }
        peripheral.discoverCharacteristics([notifyID, writeID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard !stopping, !switching, peripheral === click else { return }
        guard let notify = service.characteristics?.first(where: { $0.uuid == notifyID }) else {
            say("Click characteristic 00000002 missing.")
            central.cancelPeripheralConnection(peripheral); return
        }
        peripheral.setNotifyValue(true, for: notify)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard !stopping, !switching, peripheral === click else { return }
        if let error = error {
            say("Could not listen to the Click: \(error.localizedDescription)")
            central.cancelPeripheralConnection(peripheral); return
        }
        guard characteristic.isNotifying,
              let write = characteristic.service?.characteristics?.first(where: { $0.uuid == writeID }) else {
            say("Click characteristic 00000003 missing.")
            central.cancelPeripheralConnection(peripheral); return
        }
        // The Click stays silent until it has received "RideOn".
        let type: CBCharacteristicWriteType =
            (write.properties.contains(.writeWithoutResponse) && !write.properties.contains(.write)) ? .withoutResponse : .withResponse
        peripheral.writeValue(Data(rideOn), for: write, type: type)
        lastPacket = Date()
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
        guard error == nil, characteristic.uuid == notifyID, let data = characteristic.value else { return }
        lastPacket = Date()
        let message = parseClick([UInt8](data))
        if status.confirmsConnection(with: message) {
            connectTimeout?.invalidate()
            status = .connected
            let plus = preferences.shortcut(for: .plus, controller: peripheral.identifier, swap: options.swap)
            let minus = preferences.shortcut(for: .minus, controller: peripheral.identifier, swap: options.swap)
            say("Click connected. + → \(plus.title), − → \(minus.title), to \(options.app ?? "the frontmost app").")
        }
        switch message {
        case let .buttons(plus, minus):
            for event in tracker.update(plus: plus, minus: minus) {
                switch event {
                case .pressed(let b): pressed(b)
                case .released(let b): released(b)
                }
            }
        case .battery(let level):
            if level != battery { battery = level; say("Click battery: \(level) %") }
        case .other:
            break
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
    say("Accessibility not allowed yet: System Settings > Privacy & Security > Accessibility, allow Terminal (or the app running handybar), then start handybar again.")
}

let application = NSApplication.shared
application.setActivationPolicy(.accessory)
say("Use Controllers… in the HandyBar menu to choose a Click and edit shortcuts.")
let statusMenu = StatusMenu(onQuit: requestQuit)
let preferences = ControllerPreferences()
let controllerWindow = ControllerWindow(preferences: preferences, swap: options.swap)
let bridge = Bridge(options: options, preferences: preferences, onStatusChange: statusMenu.update,
                    onControllersChange: controllerWindow.update)
controllerWindow.onConnect = bridge.selectController
controllerWindow.onEdit = bridge.shortcutsDidChange
controllerWindow.onClose = { bridge.setPickerOpen(false) }
statusMenu.onControllers = {
    bridge.setPickerOpen(true)
    application.activate(ignoringOtherApps: true)
    controllerWindow.makeKeyAndOrderFront(nil)
}

var quitRequested = false
func requestQuit() {
    guard !quitRequested else { return }
    quitRequested = true
    say("Stopping.")
    bridge.stop()
    // Give queued key-up events and the Bluetooth cancellation time to run.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { exit(0) }
}

signal(SIGINT, SIG_IGN)
let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
interrupt.setEventHandler(handler: requestQuit)
interrupt.resume()

application.run()
