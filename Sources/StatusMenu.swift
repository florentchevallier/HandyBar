import AppKit

enum ConnectionStatus: String {
    case starting = "Starting Bluetooth…"
    case scanning = "Looking for controller…"
    case choose = "Choose a controller in Controllers…"
    case connecting = "Connecting…"
    case connected = "Controller connected"
    case bluetoothOff = "Bluetooth is off"
    case unauthorized = "Bluetooth access denied"
    case unsupported = "Bluetooth LE unavailable"
    case unavailable = "Bluetooth unavailable"

    func confirmsConnection(with message: ClickMessage) -> Bool {
        self == .connecting && message != .other
    }
}

final class StatusMenu: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let status = NSMenuItem(title: ConnectionStatus.starting.rawValue, action: nil, keyEquivalent: "")
    var onControllers: (() -> Void)?
    private let onQuit: () -> Void

    init(onQuit: @escaping () -> Void) {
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
        menu.addItem(.separator())
        let controllers = NSMenuItem(title: "Controllers…", action: #selector(openControllers), keyEquivalent: "")
        controllers.target = self
        menu.addItem(controllers)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit HandyBar", action: #selector(quitHandyBar), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
        item.menu = menu
        update(.starting)
    }

    func update(_ connection: ConnectionStatus) {
        status.title = connection.rawValue
        item.button?.toolTip = "HandyBar — \(connection.rawValue)"
    }

    @objc private func openControllers() {
        onControllers?()
    }

    @objc private func quitHandyBar() {
        onQuit()
    }
}
