// Standalone guided diagnostic for the Zwift Ride, for Macs that cannot run HandyBar
// (HandyBar needs macOS 13). Only Foundation and CoreBluetooth, Swift 5.1 syntax.
//
// Compile and run it in Terminal, from the folder that holds this file:
//     swiftc ride-diagnostic.swift -o ride-diagnostic && ./ride-diagnostic
// (`swift ride-diagnostic.swift` hung on macOS 11.7 with Swift 5.1.3.)
//
// It connects to both sides, sends only the "RideOn" handshake, guides each test,
// logs the frames and saves a text report on the Desktop. Nothing is sent as keyboard input.
// The frame decoder repeats RideDiagnosticFrame in Sources/DiagnosticProtocol.swift on purpose,
// so this file runs on its own. Protocol notes: docs/protocol.md.

import Foundation
import CoreBluetooth

let scriptVersion = "2"
let rideOn: [UInt8] = [0x52, 0x69, 0x64, 0x65, 0x4f, 0x6e]   // "RideOn" in ASCII
let zwiftServices = [CBUUID(string: "FC82"), CBUUID(string: "00000001-19CA-4651-86E5-FA29DCDD09D1")]
let notifyID = CBUUID(string: "00000002-19CA-4651-86E5-FA29DCDD09D1")
let writeID = CBUUID(string: "00000003-19CA-4651-86E5-FA29DCDD09D1")
let replyID = CBUUID(string: "00000004-19CA-4651-86E5-FA29DCDD09D1")
let standardIDs = ["2A19", "2A26", "2A27", "2A29"]

// Bit names from docs/protocol.md (active-low mask of message 0x23).
let bitNames: [Int: String] = [
    0: "Left", 1: "Up", 2: "Right", 3: "Down",
    4: "A", 5: "B", 6: "Y", 7: "Z",
    8: "left side top", 9: "left side middle", 10: "left side bottom", 11: "left power",
    12: "right side top", 13: "right side middle", 14: "right side bottom", 15: "right power"
]

// MARK: - Frame decoding

struct RideFrame {
    let pressed: UInt32
    let slots: [Int: Int]

    var side: String {
        switch slots.count {
        case 4: return "left candidate"
        case 2: return "right candidate"
        default: return "side unknown"
        }
    }

    init?(_ bytes: [UInt8]) {
        guard bytes.first == 0x23 else { return nil }
        var index = 1
        func readVarint() -> UInt32? {
            var value: UInt32 = 0
            for shift in stride(from: 0, through: 28, by: 7) {
                guard index < bytes.count else { return nil }
                let byte = bytes[index]
                index += 1
                if shift == 28 && byte > 15 { return nil }
                value |= UInt32(byte & 0x7f) << UInt32(shift)
                if byte < 128 { return value }
            }
            return nil
        }

        guard readVarint() == 0x08, let mask = readVarint() else { return nil }
        var slots: [Int: Int] = [:]
        while index < bytes.count {
            guard readVarint() == 0x1a, let size = readVarint(), Int(size) <= bytes.count - index else { return nil }
            let end = index + Int(size)
            guard readVarint() == 0x08, let slot = readVarint(),
                  readVarint() == 0x10, let value = readVarint(), index == end,
                  slots[Int(slot)] == nil else { return nil }
            slots[Int(slot)] = Int(value >> 1) ^ -Int(value & 1)
        }
        pressed = ~mask
        self.slots = slots
    }
}

func bitList(_ mask: UInt32) -> [Int] {
    return (0..<32).filter { mask & (UInt32(1) << UInt32($0)) != 0 }
}

func describe(_ bits: [Int]) -> String {
    return bits.map { bitNames[$0] ?? "bit \($0)" }.joined(separator: ", ")
}

// MARK: - Steps

struct Step {
    let text: String
    let expectsInput: Bool
}

func buildSteps() -> [Step] {
    var steps: [Step] = []
    steps.append(Step(text: "Wake both sides (press any button on each). Wait until the script says both are connected, then leave all controls untouched for five seconds.", expectsInput: false))
    let buttons: [(String, [String])] = [
        ("LEFT", ["Up", "Right", "Down", "Left", "lower side button", "middle side button", "upper side button"]),
        ("RIGHT", ["Y", "A", "B", "Z", "lower side button", "middle side button", "upper side button"])
    ]
    for (hand, names) in buttons {
        for name in names {
            steps.append(Step(text: "\(hand) side · press and release \(name), ONCE.", expectsInput: true))
        }
    }
    for hand in ["LEFT", "RIGHT"] {
        steps.append(Step(text: "\(hand) paddle · push it INWARD (toward the centre of the bike) as far as it goes, then let it go. Do this 3 TIMES, one second apart.", expectsInput: true))
        steps.append(Step(text: "\(hand) paddle · push it OUTWARD (away from the bike) as far as it goes, then let it go. Do this 3 TIMES, one second apart. If it does not move that way, type s and press Enter.", expectsInput: true))
    }
    steps.append(Step(text: "Turn OFF the RIGHT side. With it off, press and release Up on the LEFT, ONCE.", expectsInput: true))
    steps.append(Step(text: "Wake the RIGHT side, wait until the script says it is connected again, then press and release Y, ONCE.", expectsInput: true))
    steps.append(Step(text: "Turn OFF the LEFT side. With it off, press and release Y on the RIGHT, ONCE.", expectsInput: true))
    steps.append(Step(text: "Wake the LEFT side, wait until the script says it is connected again, then press and release Up, ONCE.", expectsInput: true))
    return steps
}

// MARK: - Session

final class Device {
    let peripheral: CBPeripheral
    let label: String
    var sentHandshake = Set<String>()
    var connected = false
    var firstRideFrame = true
    var lastValues: [String: Data] = [:]
    var serviceOf: [ObjectIdentifier: CBUUID] = [:]
    var lastPressed: UInt32 = 0
    var lastSlots: [Int: Int] = [:]

    init(_ peripheral: CBPeripheral, label: String) {
        self.peripheral = peripheral
        self.label = label
    }
}

final class Session: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private var central: CBCentralManager!
    private var devices: [UUID: Device] = [:]
    private var labels: [UUID: String] = [:]
    private let steps = buildSteps()
    private var step = 0
    private var stepFrames = 0
    private var stepSamples = 0
    private var stepPresses: [String: Int] = [:]          // "Device 1 · Up" -> presses
    private var stepMoves: [String: Int] = [:]            // "Device 1 · slot 0" -> movements from 0
    private var stepRange: [String: (Int, Int)] = [:]     // "Device 1 · slot 0" -> (min, max)
    private var report: [String] = []
    private let started = ProcessInfo.processInfo.systemUptime
    private var finished = false

    func start() {
        print("")
        print("HandyBar · Zwift Ride diagnostic")
        print("Close Zwift and any other app that uses the Ride. Keep other controllers asleep.")
        print("Keys: Enter = step done · s + Enter = skip step · q + Enter = stop and save.")
        print("")
        record("Ride diagnostic script \(scriptVersion) · \(ProcessInfo.processInfo.operatingSystemVersionString)")
        central = CBCentralManager(delegate: self, queue: nil)
        beginStep()
        DispatchQueue.main.asyncAfter(deadline: .now() + 900) { [weak self] in
            guard let self = self, !self.finished else { return }
            self.record("Session timed out after 15 minutes.")
            self.finish()
        }
    }

    // MARK: Report

    private func record(_ line: String) {
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        let entry = String(format: "[%7.2fs] ", elapsed) + line
        report.append(entry)
        print(entry)
    }

    private func prompt() {
        guard steps.indices.contains(step) else { return }
        print("")
        print(">>> Step \(step + 1)/\(steps.count): \(steps[step].text)")
        print(">>> \(connectedCount()) of 2 connected. Press Enter when done.")
    }

    private func connectedCount() -> Int {
        return devices.values.filter { $0.peripheral.state == .connected }.count
    }

    func finish() {
        guard !finished else { return }
        finished = true
        if steps.indices.contains(step) { record("Step \(step + 1) interrupted (\(stepFrames) input frames).") }
        if let central = central {
            central.stopScan()
            for device in devices.values {
                device.peripheral.delegate = nil
                central.cancelPeripheralConnection(device.peripheral)
            }
        }
        record("Session ended.")
        save()
        exit(0)
    }

    private func save() {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = "HandyBar-Ride-diagnostic-\(formatter.string(from: Date())).txt"
        let home = FileManager.default.homeDirectoryForCurrentUser
        var folder = home.appendingPathComponent("Desktop")
        if !FileManager.default.fileExists(atPath: folder.path) { folder = home }
        let url = folder.appendingPathComponent(name)
        do {
            try (report.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
            print("")
            print("Report saved: \(url.path)")
            print("Send this file to Florent.")
        } catch {
            print("Could not save the report (\(error.localizedDescription)). Copy the lines above instead.")
        }
    }

    // MARK: Steps

    private func beginStep() {
        stepFrames = 0
        stepSamples = 0
        stepPresses.removeAll()
        stepMoves.removeAll()
        stepRange.removeAll()
        for device in devices.values { device.lastValues.removeAll() }
        record("Step \(step + 1): \(steps[step].text)")
        prompt()
    }

    private func stepSummary() -> String {
        var parts: [String] = []
        for key in stepPresses.keys.sorted() {
            let count = stepPresses[key]!
            parts.append("\(key) ×\(count)")
        }
        for key in stepRange.keys.sorted() {
            let range = stepRange[key]!
            let moves = stepMoves[key] ?? 0
            parts.append("\(key) moved ×\(moves), min \(range.0), max \(range.1)")
        }
        return parts.isEmpty ? "nothing pressed or moved" : parts.joined(separator: "; ")
    }

    func handle(_ input: String) {
        guard !finished else { return }
        let command = input.trimmingCharacters(in: .whitespaces).lowercased()
        if command == "q" { finish(); return }
        guard steps.indices.contains(step) else { return }
        if command == "s" {
            record("Skipped.")
        } else {
            let summary = stepSummary()
            if steps[step].expectsInput && stepPresses.isEmpty && stepRange.isEmpty {
                print(">>> Nothing was received for this step. Try again and press Enter, or type s and press Enter to skip.")
                record("Enter pressed, nothing received yet.")
                return
            }
            record("Completed · \(stepFrames) input frames · seen: \(summary)")
        }
        step += 1
        if steps.indices.contains(step) { beginStep() } else { finish() }
    }

    // MARK: Central

    private func scan() {
        guard central.state == .poweredOn, !central.isScanning, devices.count < 2 else { return }
        central.scanForPeripherals(withServices: nil, options: nil)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            scan()
        case .unauthorized:
            record("Bluetooth not allowed for Terminal. Allow it in System Preferences › Security & Privacy › Privacy › Bluetooth, then run the script again.")
            finish()
        case .poweredOff:
            record("Bluetooth is off. Turn it on, then run the script again.")
            finish()
        case .unsupported:
            record("Bluetooth Low Energy is not supported on this Mac.")
            finish()
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        let id = peripheral.identifier
        guard name.lowercased() == "zwift ride", devices[id] == nil, devices.count < 2 else { return }
        let label = labels[id] ?? "Device \(labels.count + 1)"
        labels[id] = label
        devices[id] = Device(peripheral, label: label)
        var detail = ""
        if let maker = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data {
            detail = " · manufacturer data " + maker.map { String(format: "%02x", $0) }.joined(separator: " ")
        }
        record("\(label) · \(name) · macOS ID \(id) · RSSI \(RSSI)\(detail) · connecting")
        peripheral.delegate = self
        central.connect(peripheral, options: nil)
        if devices.count == 2 { central.stopScan() }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        // macOS 11 can report the same connection twice: discover the services only once.
        guard let device = devices[peripheral.identifier], !device.connected else { return }
        device.connected = true
        record("\(device.label) connected (\(connectedCount()) of 2).")
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        disconnected(peripheral, reason: error?.localizedDescription ?? "Connection failed")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        disconnected(peripheral, reason: error?.localizedDescription ?? "Disconnected")
    }

    private func disconnected(_ peripheral: CBPeripheral, reason: String) {
        guard !finished, let device = devices.removeValue(forKey: peripheral.identifier) else { return }
        record("\(device.label) · \(reason) (\(connectedCount()) of 2 connected).")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self = self, !self.finished else { return }
            self.scan()
        }
    }

    // MARK: Peripheral

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let device = devices[peripheral.identifier] else { return }
        if let error = error { record("\(device.label) · \(error.localizedDescription)") }
        for service in peripheral.services ?? [] {
            record("\(device.label) service \(service.uuid)")
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let device = devices[peripheral.identifier] else { return }
        if let error = error { record("\(device.label) · \(error.localizedDescription)") }
        for c in service.characteristics ?? [] {
            device.serviceOf[ObjectIdentifier(c)] = service.uuid
            record("\(device.label) \(service.uuid)/\(c.uuid) properties 0x\(String(c.properties.rawValue, radix: 16))")
            if c.properties.contains(.read), standardIDs.contains(c.uuid.uuidString) {
                peripheral.readValue(for: c)
            }
            if !c.properties.intersection([.notify, .indicate]).isEmpty {
                peripheral.setNotifyValue(true, for: c)
            }
        }
        sendHandshakeIfReady(device, service: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard let device = devices[peripheral.identifier] else { return }
        if let error = error { record("\(device.label) subscription \(characteristic.uuid) · \(error.localizedDescription)") }
        guard let serviceID = device.serviceOf[ObjectIdentifier(characteristic)],
              let service = (peripheral.services ?? []).first(where: { $0.uuid == serviceID }) else { return }
        sendHandshakeIfReady(device, service: service)
    }

    // Send "RideOn" once the button and reply characteristics of a Zwift service are subscribed.
    private func sendHandshakeIfReady(_ device: Device, service: CBService) {
        let key = service.uuid.uuidString
        guard zwiftServices.contains(service.uuid), !device.sentHandshake.contains(key),
              let chars = service.characteristics,
              chars.contains(where: { $0.uuid == notifyID && $0.isNotifying }),
              !chars.contains(where: {
                  $0.uuid == replyID && !$0.properties.intersection([.notify, .indicate]).isEmpty && !$0.isNotifying
              }),
              let write = chars.first(where: { $0.uuid == writeID }) else { return }
        let type: CBCharacteristicWriteType
        if write.properties.contains(.writeWithoutResponse) { type = .withoutResponse }
        else if write.properties.contains(.write) { type = .withResponse }
        else { return }
        device.sentHandshake.insert(key)
        device.peripheral.writeValue(Data(rideOn), for: write, type: type)
        record("\(device.label) sent RideOn to \(write.uuid).")
        if steps.indices.contains(step) && step == 0 && connectedCount() == 2 {
            print(">>> Both sides connected. Leave the controls untouched for five seconds, then press Enter.")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let device = devices[peripheral.identifier], let error = error {
            record("\(device.label) write \(characteristic.uuid) · \(error.localizedDescription)")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let device = devices[peripheral.identifier] else { return }
        if let error = error { record("\(device.label) read \(characteristic.uuid) · \(error.localizedDescription)") }
        guard let data = characteristic.value, !data.isEmpty, data != Data([0x15]) else { return }
        let uuid = characteristic.uuid.uuidString
        let key = "\(device.serviceOf[ObjectIdentifier(characteristic)]?.uuidString ?? "?")/\(uuid)"
        let standard = standardIDs.contains(uuid)
        let handshake = data == Data(rideOn)
        let input = !standard && !handshake && ![0x19, 0x2a].contains(data.first!)
        guard data != device.lastValues.updateValue(data, forKey: key) else { return }
        if input { stepFrames += 1 }
        let ride = RideFrame(Array(data))
        let first = device.firstRideFrame && ride != nil
        if first { device.firstRideFrame = false }
        if let frame = ride { track(frame, device: device, first: first) }
        if !input || first || stepSamples < 40 {
            if input { stepSamples += 1 }
            let hex = data.map { String(format: "%02x", $0) }.joined(separator: " ")
            var detail = ""
            if let frame = ride {
                let bits = bitList(frame.pressed)
                let slots = frame.slots.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
                detail = " · \(frame.side) · bits \(bits)"
                if !bits.isEmpty { detail += " (\(describe(bits)))" }
                detail += " · slots [\(slots)]"
                if first { detail += " · first 0x23 since connection" }
            } else if standard && uuid != "2A19", let value = String(data: data, encoding: .utf8) {
                detail = " · \(value)"
            }
            record("\(device.label) \(key) ← \(hex)\(detail)")
        } else if stepSamples == 40 {
            stepSamples += 1
            record("More input frames omitted for this step.")
        }
    }

    // Count button presses (released → pressed) and paddle movements (0 → non-zero) in the current step.
    private func track(_ frame: RideFrame, device: Device, first: Bool) {
        let previous = first ? 0 : device.lastPressed
        for bit in bitList(frame.pressed & ~previous) {
            let key = "\(device.label) · \(bitNames[bit] ?? "bit \(bit)")"
            stepPresses[key, default: 0] += 1
        }
        device.lastPressed = frame.pressed
        for (slot, value) in frame.slots {
            let before = first ? 0 : (device.lastSlots[slot] ?? 0)
            device.lastSlots[slot] = value
            guard value != 0 || before != 0 else { continue }
            let key = "\(device.label) · slot \(slot)"
            let range = stepRange[key] ?? (value, value)
            stepRange[key] = (min(range.0, value), max(range.1, value))
            if before == 0 && value != 0 { stepMoves[key, default: 0] += 1 }
        }
    }
}

// MARK: - Main

setvbuf(stdout, nil, _IOLBF, 0)
let session = Session()
signal(SIGINT, SIG_IGN)
let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
interrupt.setEventHandler { session.finish() }
interrupt.resume()
session.start()
DispatchQueue.global().async {
    while let line = readLine() {
        DispatchQueue.main.async { session.handle(line) }
    }
    DispatchQueue.main.async { session.finish() }
}
dispatchMain()
