import AppKit

enum ConnectionStatus: String {
    case starting = "Starting Bluetooth…"
    case scanning = "Looking for controller…"
    case choose = "Choose a controller in Controllers…"
    case idle = "Disconnected · Inactivity"
    case manual = "Disconnected · Manually"
    case sleep = "Disconnected · Mac sleep"
    case disconnecting = "Disconnecting…"
    case diagnostics = "Controller diagnostics running"
    case connecting = "Connecting…"
    case connected = "Controller connected"
    case bluetoothOff = "Bluetooth is off"
    case unauthorized = "Bluetooth access denied"
    case unsupported = "Bluetooth LE unavailable"
    case unavailable = "Bluetooth unavailable"

    var allowsConnectionAction: Bool {
        switch self {
        case .scanning, .choose, .idle, .manual, .sleep, .connected: return true
        default: return false
        }
    }

    /// Pause reason once the Mac goes to sleep: an existing pause keeps its reason, and without a saved
    /// controller there is nothing to pause (HandyBar never connects by itself in that case).
    static func pauseReasonForSleep(current: ConnectionStatus?, hasSavedController: Bool) -> ConnectionStatus? {
        current ?? (hasSavedController ? .sleep : nil)
    }

    var connectionActionTitle: String {
        self == .connected ? "Disconnect" : "Connect"
    }

    func title(controllerName: String?) -> String {
        guard self == .connected, let name = controllerName else { return rawValue }
        return "\(name) connected"
    }

    func batteryTitle(level: Int?) -> String? {
        guard self == .connected else { return nil }
        return level.map { "Battery: \($0)%" } ?? "Battery: —"
    }

    func confirmsConnection(with message: ClickMessage) -> Bool {
        self == .connecting && message != .other
    }
}

final class StatusMenu: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let status = NSMenuItem(title: ConnectionStatus.starting.rawValue, action: nil, keyEquivalent: "")
    private let battery = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let connectionAction = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let outputToggle = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let updates = NSMenuItem(title: "Check for Updates…", action: nil, keyEquivalent: "")
    private var outputEnabled: Bool
    var onOutput: ((Bool) -> Void)?
    var onConnectionAction: (() -> Void)?
    var onDiagnostics: (() -> Void)?
    var onControllers: (() -> Void)?
    var onBatteryHistory: (() -> Void)?
    var onUpdates: (() -> Void)?
    private let onQuit: () -> Void

    init(outputEnabled: Bool, onQuit: @escaping () -> Void) {
        self.outputEnabled = outputEnabled
        self.onQuit = onQuit
        super.init()

        if let button = item.button {
            button.setAccessibilityLabel("HandyBar")
            if #available(macOS 11.0, *) {
                button.image = NSImage(systemSymbolName: "bicycle", accessibilityDescription: nil)
            }
            button.image?.isTemplate = true
            if button.image == nil { button.title = "HB" }
        }

        let menu = NSMenu()
        status.isEnabled = false
        menu.addItem(status)
        connectionAction.target = self
        connectionAction.action = #selector(toggleConnection)
        battery.isEnabled = false
        menu.addItem(battery)
        menu.addItem(connectionAction)
        outputToggle.target = self
        outputToggle.action = #selector(toggleOutput)
        menu.addItem(outputToggle)
        menu.addItem(.separator())
        let controllers = NSMenuItem(title: "Controllers…", action: #selector(openControllers), keyEquivalent: "")
        controllers.target = self
        menu.addItem(controllers)
        let history = NSMenuItem(title: "Show Battery History", action: #selector(showBatteryHistory), keyEquivalent: "")
        history.target = self
        menu.addItem(history)
        let diagnostics = NSMenuItem(title: "Controller Diagnostics…", action: #selector(openDiagnostics), keyEquivalent: "")
        diagnostics.target = self
        menu.addItem(diagnostics)
        updates.target = self
        updates.action = #selector(checkUpdates)
        menu.addItem(updates)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit HandyBar", action: #selector(quitHandyBar), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
        item.menu = menu
        update(.starting, controllerName: nil, batteryLevel: nil)
    }

    /// Shows "Install Build N…" while a newer release is known.
    func setAvailableUpdate(build: Int?) {
        updates.title = build.map { "Install Build \($0)…" } ?? "Check for Updates…"
    }

    func setUpdateBusy(_ busy: Bool) {
        updates.isEnabled = !busy
        if busy { updates.title = "Downloading Update…" }
    }

    func update(_ connection: ConnectionStatus, controllerName: String?, batteryLevel: Int?) {
        status.title = connection.title(controllerName: controllerName)
        connectionAction.title = connection.connectionActionTitle
        connectionAction.isHidden = !connection.allowsConnectionAction
        let batteryTitle = connection.batteryTitle(level: batteryLevel)
        battery.title = batteryTitle ?? ""
        battery.isHidden = batteryTitle == nil
        updateOutput()
    }

    private func updateOutput() {
        let state = outputEnabled ? "On" : "Off"
        outputToggle.title = "Keyboard Output: \(state)"
        outputToggle.state = outputEnabled ? .on : .off
        item.button?.alphaValue = outputEnabled ? 1 : 0.55
        item.button?.toolTip = "HandyBar — \(status.title) · Output \(state)"
    }

    @objc private func toggleOutput() {
        outputEnabled.toggle()
        updateOutput()
        onOutput?(outputEnabled)
    }

    @objc private func toggleConnection() {
        onConnectionAction?()
    }

    @objc private func openControllers() {
        onControllers?()
    }

    @objc private func showBatteryHistory() {
        onBatteryHistory?()
    }

    @objc private func openDiagnostics() {
        onDiagnostics?()
    }

    @objc private func checkUpdates() {
        onUpdates?()
    }

    @objc private func quitHandyBar() {
        onQuit()
    }
}
