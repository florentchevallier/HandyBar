import AppKit

final class ControllerWindow: NSWindow, NSWindowDelegate {
    private let devices = NSPopUpButton()
    private let connect = NSButton(title: "Connect", target: nil, action: nil)
    private let status = NSTextField(labelWithString: "")
    private let plus = NSButton(title: "", target: nil, action: nil)
    private let minus = NSButton(title: "", target: nil, action: nil)
    private let reset = NSButton(title: "Reset Shortcuts", target: nil, action: nil)
    private let captureHint = NSTextField(labelWithString: "Click a shortcut, then press the new keys.")
    private var choices: [ControllerChoice] = []
    private var capturing: ClickButton?
    private var monitor: Any?
    private var activeID: UUID?
    private let preferences: ControllerPreferences
    private let swap: Bool

    var onConnect: ((UUID) -> Void)?
    var onClose: (() -> Void)?
    var onEdit: ((UUID) -> Void)?

    init(preferences: ControllerPreferences, swap: Bool) {
        self.preferences = preferences
        self.swap = swap
        super.init(contentRect: NSRect(x: 0, y: 0, width: 430, height: 245),
                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "HandyBar Controllers"
        isReleasedWhenClosed = false
        delegate = self

        devices.target = self
        devices.action = #selector(selectionChanged)
        connect.target = self
        connect.action = #selector(connectSelected)
        plus.target = self
        plus.action = #selector(recordPlus)
        minus.target = self
        minus.action = #selector(recordMinus)
        reset.target = self
        reset.action = #selector(resetShortcuts)

        let picker = NSStackView(views: [devices, connect])
        let plusRow = NSStackView(views: [NSTextField(labelWithString: "+ Button"), plus])
        let minusRow = NSStackView(views: [NSTextField(labelWithString: "− Button"), minus])
        let content = NSStackView(views: [picker, status, plusRow, minusRow, captureHint, reset])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 12
        content.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(content)
        contentView = container
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18),
            content.topAnchor.constraint(equalTo: container.topAnchor, constant: 18),
            content.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -18),
            devices.widthAnchor.constraint(equalToConstant: 300)
        ])
        center()
    }

    private var selectedID: UUID? {
        let index = devices.indexOfSelectedItem
        return choices.indices.contains(index) ? choices[index].id : nil
    }

    func update(controllers: [ControllerChoice], active: UUID?, state: ConnectionStatus) {
        let previous = selectedID
        let oldIDs = choices.map(\.id)
        activeID = active
        choices = controllers
        if oldIDs != controllers.map(\.id) || devices.numberOfItems == 0 {
            devices.removeAllItems()
            if choices.isEmpty { devices.addItem(withTitle: "Wake a Click to find it") }
            for choice in choices { devices.addItem(withTitle: choice.title) }
            if let index = choices.firstIndex(where: { $0.id == previous ?? active ?? preferences.preferred }) {
                devices.selectItem(at: index)
            }
        }
        if previous != selectedID { stopCapture() }
        status.stringValue = state.rawValue
        refreshShortcuts()
    }

    @objc private func selectionChanged() {
        stopCapture()
        refreshShortcuts()
    }

    @objc private func connectSelected() {
        guard let id = selectedID else { return }
        stopCapture()
        onConnect?(id)
    }

    @objc private func recordPlus() { record(.plus) }
    @objc private func recordMinus() { record(.minus) }

    private func record(_ button: ClickButton) {
        guard selectedID != nil else { return }
        stopCapture()
        capturing = button
        captureHint.stringValue = "Press a key combination, or Esc to cancel."
        refreshShortcuts()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, event.window === self, let id = self.selectedID else { return event }
            if !event.isARepeat, event.keyCode != 53 {
                self.preferences.setShortcut(Shortcut(event: event), for: button, controller: id)
                self.onEdit?(id)
            }
            if !event.isARepeat {
                self.stopCapture()
                self.refreshShortcuts()
            }
            return nil
        }
    }

    @objc private func resetShortcuts() {
        guard let id = selectedID else { return }
        stopCapture()
        preferences.setShortcut(nil, for: .plus, controller: id)
        preferences.setShortcut(nil, for: .minus, controller: id)
        onEdit?(id)
        refreshShortcuts()
    }

    private func stopCapture() {
        if let monitor = monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        capturing = nil
        captureHint.stringValue = "Click a shortcut, then press the new keys."
    }

    private func refreshShortcuts() {
        let id = selectedID
        devices.isEnabled = !choices.isEmpty
        connect.isEnabled = id != nil && id != activeID
        plus.isEnabled = id != nil
        minus.isEnabled = id != nil
        reset.isEnabled = id != nil
        plus.title = shortcutTitle(.plus, id: id)
        minus.title = shortcutTitle(.minus, id: id)
    }

    private func shortcutTitle(_ button: ClickButton, id: UUID?) -> String {
        guard let id = id else { return "—" }
        if capturing == button { return "Recording…" }
        return preferences.shortcut(for: button, controller: id, swap: swap).title
    }

    func windowWillClose(_ notification: Notification) {
        stopCapture()
        onClose?()
    }

    func windowDidResignKey(_ notification: Notification) {
        stopCapture()
        refreshShortcuts()
    }
}
