import AppKit
import CoreBluetooth

final class ControllerDiagnostics: NSWindowController, NSWindowDelegate, CBCentralManagerDelegate, CBPeripheralDelegate {
    private static let services = [CBUUID(string: "FC82"), CBUUID(string: clickService)]
    private static let notifyID = CBUUID(string: clickNotify)
    private static let writeID = CBUUID(string: clickWrite)
    private static let replyID = CBUUID(string: "00000004-19CA-4651-86E5-FA29DCDD09D1")

    private final class Device {
        let peripheral: CBPeripheral
        let label: String
        var sentHandshake = Set<CBUUID>()
        var firstRideFrame = true
        var lastValues: [String: Data] = [:]

        init(_ peripheral: CBPeripheral, label: String) {
            self.peripheral = peripheral
            self.label = label
        }
    }

    var onSessionChange: ((Bool) -> Void)?
    private var central: CBCentralManager?
    private var devices: [UUID: Device] = [:]
    private var labels: [UUID: String] = [:]
    private var model: DiagnosticModel = .ride
    private var steps: [String] = []
    private var step = 0
    private var stepFrames = 0
    private var stepSamples = 0
    private var report: [String] = []
    private var started = ProcessInfo.processInfo.systemUptime
    private var timeout: Timer?

    private let picker = NSPopUpButton()
    private let instruction = NSTextField(wrappingLabelWithString: "")
    private let state = NSTextField(labelWithString: "")
    private let log = NSTextView()
    private lazy var startButton = NSButton(title: "Start Session", target: self, action: #selector(startSession))
    private lazy var stopButton = NSButton(title: "Stop Session", target: self, action: #selector(stopSession))
    private lazy var nextButton = NSButton(title: "Next Step", target: self, action: #selector(nextStep))
    private lazy var skipButton = NSButton(title: "Skip Step", target: self, action: #selector(skipStep))
    private lazy var copyButton = NSButton(title: "Copy Diagnostic Report", target: self, action: #selector(copyReport))

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 440),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Controller Diagnostics"
        window.minSize = NSSize(width: 615, height: 370)
        window.delegate = self
        window.center()

        picker.addItems(withTitles: DiagnosticModel.allCases.map(\.rawValue))
        instruction.maximumNumberOfLines = 3
        log.isEditable = false
        log.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        let scroll = NSScrollView()
        scroll.documentView = log
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let toolbar = NSStackView(views: [picker, startButton, stopButton])
        let controls = NSStackView(views: [nextButton, skipButton, copyButton])
        let stack = NSStackView(views: [toolbar, instruction, state, scroll, controls])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = window.contentView!
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            instruction.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 140)
        ])
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) { stopSession() }

    @objc private func startSession() {
        guard central == nil else { return }
        model = DiagnosticModel.allCases[picker.indexOfSelectedItem]
        steps = model.steps
        step = 0
        labels.removeAll()
        report.removeAll()
        log.string = ""
        started = ProcessInfo.processInfo.systemUptime
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        record("HandyBar Build \(build) · \(model.rawValue) · \(ProcessInfo.processInfo.operatingSystemVersionString)")
        onSessionChange?(true)
        central = CBCentralManager(delegate: self, queue: nil)
        beginStep()
        timeout = Timer.scheduledTimer(withTimeInterval: 600, repeats: false) { [weak self] _ in
            self?.record("Session timed out.")
            self?.stopSession()
        }
    }

    @objc func stopSession() {
        guard let central = central else { return }
        timeout?.invalidate()
        timeout = nil
        if steps.indices.contains(step) { record("Step \(step + 1) interrupted (\(stepFrames) input frames).") }
        central.stopScan()
        for device in devices.values {
            device.peripheral.delegate = nil
            central.cancelPeripheralConnection(device.peripheral)
        }
        devices.removeAll()
        central.delegate = nil
        self.central = nil
        record("Session ended.")
        onSessionChange?(false)
        refresh()
    }

    private func refresh() {
        let active = central != nil
        picker.isEnabled = !active
        startButton.isEnabled = !active
        stopButton.isEnabled = active
        nextButton.isEnabled = active && steps.indices.contains(step)
        skipButton.isEnabled = nextButton.isEnabled
        copyButton.isEnabled = !report.isEmpty
        if active && steps.indices.contains(step) {
            instruction.stringValue = "\(step + 1)/\(steps.count) · \(steps[step])"
            state.stringValue = "\(devices.values.filter { $0.peripheral.state == .connected }.count) connected · \(stepFrames) input frames this step"
        } else {
            instruction.stringValue = report.isEmpty
                ? "Choose a model. Close Zwift and keep other controllers asleep during the test."
                : "Copy the report to share the results or start a new session."
            state.stringValue = report.isEmpty ? "" : "Session finished"
        }
    }

    private func record(_ line: String) {
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        let entry = String(format: "[%7.2fs] ", elapsed) + line
        report.append(entry)
        log.textStorage?.append(NSAttributedString(string: entry + "\n"))
        log.scrollRangeToVisible(NSRange(location: log.string.utf16.count, length: 0))
    }

    private func beginStep() {
        stepFrames = 0
        stepSamples = 0
        for device in devices.values { device.lastValues.removeAll() }
        record("Step \(step + 1): \(steps[step])")
        refresh()
    }

    private func advance(skipped: Bool) {
        guard central != nil, steps.indices.contains(step) else { return }
        record(skipped ? "Skipped." : "Completed · \(stepFrames) input frames (duplicates omitted).")
        step += 1
        if steps.indices.contains(step) { beginStep() } else { stopSession() }
    }

    @objc private func nextStep() { advance(skipped: false) }
    @objc private func skipStep() { advance(skipped: true) }

    @objc private func copyReport() {
        let clipboard = NSPasteboard.general
        clipboard.clearContents()
        clipboard.setString(report.joined(separator: "\n") + "\n", forType: .string)
        state.stringValue = "Report copied"
    }

    private func scan(_ central: CBCentralManager) {
        guard central.state == .poweredOn, !central.isScanning, devices.count < model.peripheralCount else { return }
        central.scanForPeripherals(withServices: nil, options: nil)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central else { return }
        if central.state == .poweredOn {
            scan(central)
        } else if central.state != .unknown && central.state != .resetting {
            record("Bluetooth unavailable (state \(central.state.rawValue)).")
            stopSession()
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        let id = peripheral.identifier
        guard central === self.central, model.accepts(name), devices[id] == nil,
              devices.count < model.peripheralCount else { return }
        let label = labels[id] ?? "Device \(labels.count + 1)"
        labels[id] = label
        devices[id] = Device(peripheral, label: label)
        record("\(label) · \(name) · macOS ID \(id) · connecting")
        peripheral.delegate = self
        central.connect(peripheral, options: nil)
        if devices.count == model.peripheralCount { central.stopScan() }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === self.central, let device = devices[peripheral.identifier] else { return }
        record("\(device.label) connected.")
        peripheral.discoverServices(nil)
        refresh()
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        disconnected(central, peripheral, reason: error?.localizedDescription ?? "Connection failed")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        disconnected(central, peripheral, reason: error?.localizedDescription ?? "Disconnected")
    }

    private func disconnected(_ central: CBCentralManager, _ peripheral: CBPeripheral, reason: String) {
        guard central === self.central, let device = devices.removeValue(forKey: peripheral.identifier) else { return }
        record("\(device.label) · \(reason)")
        refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self, weak central] in
            guard let self = self, let central = central, central === self.central else { return }
            self.scan(central)
        }
    }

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
            record("\(device.label) \(service.uuid)/\(c.uuid) properties 0x\(String(c.properties.rawValue, radix: 16))")
            if c.properties.contains(.read), ["2A19", "2A26", "2A27", "2A29"].contains(c.uuid.uuidString) {
                peripheral.readValue(for: c)
            }
            if !c.properties.intersection([.notify, .indicate]).isEmpty {
                peripheral.setNotifyValue(true, for: c)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard let device = devices[peripheral.identifier], let service = characteristic.service else { return }
        if let error = error { record("\(device.label) subscription \(characteristic.uuid) · \(error.localizedDescription)") }
        guard Self.services.contains(service.uuid), !device.sentHandshake.contains(service.uuid),
              let chars = service.characteristics,
              chars.contains(where: { $0.uuid == Self.notifyID && $0.isNotifying }),
              !chars.contains(where: {
                  $0.uuid == Self.replyID && !$0.properties.intersection([.notify, .indicate]).isEmpty && !$0.isNotifying
              }),
              let write = chars.first(where: { $0.uuid == Self.writeID }) else { return }
        let type: CBCharacteristicWriteType
        if write.properties.contains(.writeWithoutResponse) { type = .withoutResponse }
        else if write.properties.contains(.write) { type = .withResponse }
        else { return }
        device.sentHandshake.insert(service.uuid)
        peripheral.writeValue(Data(rideOn), for: write, type: type)
        record("\(device.label) sent RideOn to \(write.uuid).")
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
        let key = "\(characteristic.service?.uuid.uuidString ?? "?")/\(uuid)"
        let standard = ["2A19", "2A26", "2A27", "2A29"].contains(uuid)
        let handshake = data == Data(rideOn)
        let input = !standard && !handshake && ![0x19, 0x2a].contains(data.first!)
        guard data != device.lastValues.updateValue(data, forKey: key) else { return }
        if input { stepFrames += 1 }
        let ride = model == .ride ? RideDiagnosticFrame(Array(data)) : nil
        let first = device.firstRideFrame && ride != nil
        if first { device.firstRideFrame = false }
        if !input || first || stepSamples < 40 {
            if input { stepSamples += 1 }
            let hex = data.map { String(format: "%02x", $0) }.joined(separator: " ")
            var detail = ""
            if let frame = ride {
                let active = (0..<32).filter { frame.pressed & (UInt32(1) << $0) != 0 }
                let slots = frame.slots.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
                detail = " · \(frame.side) · bits \(active) · slots [\(slots)]"
                if first { detail += " · first 0x23 since connection" }
            } else if let value = standard && uuid != "2A19" ? String(data: data, encoding: .utf8) : nil {
                detail = " · \(value)"
            }
            record("\(device.label) \(key) ← \(hex)\(detail)")
        } else if stepSamples == 40 {
            stepSamples += 1
            record("More input frames omitted for this step.")
        }
        if input { refresh() }
    }
}
