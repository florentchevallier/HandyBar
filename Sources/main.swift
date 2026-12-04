// HandyBar (handybar): turns the two Zwift Click buttons into Up / Down arrow keys,
// for apps that shift virtual gears from the keyboard (Pedal Mania: Up = harder, Down = easier).
// "+" sends Up, "−" sends Down; a held button repeats the key.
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
  --swap              "+" sends Down and "−" sends Up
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

let keyUp: CGKeyCode = 126
let keyDown: CGKeyCode = 125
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

    func tap(_ code: CGKeyCode) {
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
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { return }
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
    private var tracker = ButtonTracker()
    private var repeats: [ClickButton: Timer] = [:]
    private var lastPacket = Date()
    private var watchdog: Timer?
    private var connectTimeout: Timer?
    private var battery: Int?
    private var stopping = false
    private var status: ConnectionStatus = .starting {
        didSet {
            if status != oldValue { onStatusChange(status) }
        }
    }
    private let onStatusChange: (ConnectionStatus) -> Void

    private let serviceID = CBUUID(string: clickService)
    private let notifyID = CBUUID(string: clickNotify)
    private let writeID = CBUUID(string: clickWrite)

    init(options: Options, onStatusChange: @escaping (ConnectionStatus) -> Void) {
        self.options = options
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
    private func key(for button: ClickButton) -> CGKeyCode {
        let up = (button == .plus) != options.swap
        return up ? keyUp : keyDown
    }

    private func pressed(_ button: ClickButton) {
        keys.tap(key(for: button))
        guard options.repeatOn else { return }
        repeats[button]?.invalidate()
        repeats[button] = Timer.scheduledTimer(withTimeInterval: options.repeatDelay, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.keys.tap(self.key(for: button))
            self.repeats[button] = Timer.scheduledTimer(withTimeInterval: self.options.repeatEvery, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                self.keys.tap(self.key(for: button))
            }
        }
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
    private func scan() {
        guard !stopping, central.state == .poweredOn else { return }
        status = .scanning
        say("Looking for the Zwift Click (press one of its buttons to wake it)…")
        central.scanForPeripherals(withServices: nil, options: nil)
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
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        // "Zwift Click" only: the Zwift Hub exposes the same service, and connecting to it
        // would take the control away from the trainer app.
        guard !stopping, click == nil, name.hasPrefix("Zwift Click") else { return }
        central.stopScan()
        click = peripheral
        status = .connecting
        peripheral.delegate = self
        say("Found \(name), connecting…")
        central.connect(peripheral, options: nil)
        connectTimeout?.invalidate()
        connectTimeout = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            guard let self = self, let c = self.click, self.status == .connecting else { return }
            say("The Click did not become ready in time.")
            self.central.cancelPeripheralConnection(c)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard !stopping, peripheral === click else { return }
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
        resetController()
        scan()   // the Click falls asleep easily: pressing a button wakes it and it is found again
    }

    private func resetController() {
        connectTimeout?.invalidate()
        stopRepeats()
        tracker.reset()
        click = nil
        battery = nil
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard !stopping, peripheral === click else { return }
        guard let service = peripheral.services?.first(where: { $0.uuid == serviceID }) else {
            say("This device has no Click service.")
            central.cancelPeripheralConnection(peripheral); return
        }
        peripheral.discoverCharacteristics([notifyID, writeID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard !stopping, peripheral === click else { return }
        guard let notify = service.characteristics?.first(where: { $0.uuid == notifyID }) else {
            say("Click characteristic 00000002 missing.")
            central.cancelPeripheralConnection(peripheral); return
        }
        peripheral.setNotifyValue(true, for: notify)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard !stopping, peripheral === click else { return }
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
        guard !stopping, peripheral === click else { return }
        if let error = error {
            say("\"RideOn\" refused: \(error.localizedDescription)")
            central.cancelPeripheralConnection(peripheral)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard !stopping, peripheral === click else { return }
        guard error == nil, characteristic.uuid == notifyID, let data = characteristic.value else { return }
        lastPacket = Date()
        let message = parseClick([UInt8](data))
        if status.confirmsConnection(with: message) {
            connectTimeout?.invalidate()
            status = .connected
            say("Click connected. \"+\" sends \(options.swap ? "Down" : "Up"), \"−\" sends \(options.swap ? "Up" : "Down"), to \(options.app ?? "the frontmost app").")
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
let statusMenu = StatusMenu(onQuit: requestQuit)
let bridge = Bridge(options: options, onStatusChange: statusMenu.update)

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
