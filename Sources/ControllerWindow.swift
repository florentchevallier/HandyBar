import AppKit

final class ControllerWindow: NSWindow, NSWindowDelegate {
    private let devices = NSPopUpButton()
    private let connect = NSButton(title: "Connect", target: nil, action: nil)
    private let status = NSTextField(labelWithString: "")
    private var shortcutButtons: [ClickGesture: NSButton] = [:]
    private let pressedPlus = NSTextField(labelWithString: "")
    private let pressedMinus = NSTextField(labelWithString: "")
    private let lastGesture = NSTextField(labelWithString: "No gesture yet")
    private let outputStatus = NSTextField(labelWithString: "")
    private var held: HeldButtons = .none
    private var latestGesture: String?
    private let reset = NSButton(title: "Reset Shortcuts", target: nil, action: nil)
    private let commandTab = NSButton(title: "Use ⌘Tab", target: nil, action: nil)
    private let captureHint = NSTextField(labelWithString: "Click a shortcut, then press the new keys.")
    private var choices: [ControllerChoice] = []
    private var capturing: ClickGesture?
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
        super.init(contentRect: NSRect(x: 0, y: 0, width: 460, height: 378),
                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "HandyBar Controllers"
        isReleasedWhenClosed = false
        delegate = self

        devices.target = self
        devices.action = #selector(selectionChanged)
        connect.target = self
        connect.action = #selector(connectSelected)
        commandTab.target = self
        commandTab.action = #selector(assignCommandTab)
        commandTab.isHidden = true
        reset.target = self
        reset.action = #selector(resetShortcuts)

        let picker = NSStackView(views: [devices, connect])
        let preview = NSStackView(views: [pressedPlus, pressedMinus])
        preview.spacing = 16
        let rows: [[NSView]] = ClickGesture.allCases.map { gesture in
            let button = NSButton(title: "", target: self, action: #selector(recordShortcut(_:)))
            shortcutButtons[gesture] = button
            return [NSTextField(labelWithString: gesture.title), button]
        }
        let mappings = NSGridView(views: rows)
        mappings.columnSpacing = 18
        mappings.rowSpacing = 4
        mappings.column(at: 1).xPlacement = .leading
        let captureControls = NSStackView(views: [captureHint, commandTab])
        let content = NSStackView(views: [picker, status, preview, lastGesture, outputStatus,
                                          mappings, captureControls, reset])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 8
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
        updateOutput(preferences.outputEnabled)
        refreshPreview()
        center()
    }

    private var selectedID: UUID? {
        let index = devices.indexOfSelectedItem
        return choices.indices.contains(index) ? choices[index].id : nil
    }

    func update(controllers: [ControllerChoice], active: UUID?, state: ConnectionStatus) {
        let previous = selectedID
        let oldIDs = choices.map(\.id)
        if activeID != active { latestGesture = nil }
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
        refreshPreview()
    }

    @objc private func selectionChanged() {
        stopCapture()
        refreshShortcuts()
        refreshPreview()
    }

    @objc private func connectSelected() {
        guard let id = selectedID else { return }
        stopCapture()
        onConnect?(id)
    }

    @objc private func recordShortcut(_ sender: NSButton) {
        guard let gesture = shortcutButtons.first(where: { $0.value === sender })?.key else { return }
        record(gesture)
    }

    private func record(_ button: ClickGesture) {
        guard selectedID != nil else { return }
        stopCapture()
        capturing = button
        commandTab.isHidden = false
        captureHint.stringValue = "Press keys, Delete to reset, or Esc to cancel."
        refreshShortcuts()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, event.window === self, let id = self.selectedID else { return event }
            let shortcut = Shortcut(event: event)
            let plainEscape = shortcut.code == 53 && shortcut.modifiers == 0
            let plainDelete = shortcut.code == 51 && shortcut.modifiers == 0
            if !event.isARepeat, !plainEscape {
                self.preferences.setShortcut(plainDelete ? nil : shortcut, for: button, controller: id)
                self.onEdit?(id)
            }
            if !event.isARepeat {
                self.stopCapture()
                self.refreshShortcuts()
            }
            return nil
        }
    }

    @objc private func assignCommandTab() {
        guard let gesture = capturing, let id = selectedID else { return }
        preferences.setShortcut(.commandTab, for: gesture, controller: id)
        onEdit?(id)
        stopCapture()
        refreshShortcuts()
    }

    @objc private func resetShortcuts() {
        guard let id = selectedID else { return }
        stopCapture()
        for gesture in ClickGesture.allCases {
            preferences.setShortcut(nil, for: gesture, controller: id)
        }
        onEdit?(id)
        refreshShortcuts()
    }

    private func stopCapture() {
        if let monitor = monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        capturing = nil
        commandTab.isHidden = true
        captureHint.stringValue = "Click a shortcut, then press the new keys."
    }

    private func refreshShortcuts() {
        let id = selectedID
        devices.isEnabled = !choices.isEmpty
        connect.isEnabled = id != nil && id != activeID
        reset.isEnabled = id != nil
        for (gesture, button) in shortcutButtons {
            button.isEnabled = id != nil
            button.title = shortcutTitle(gesture, id: id)
        }
    }

    private func shortcutTitle(_ button: ClickGesture, id: UUID?) -> String {
        guard let id = id else { return "—" }
        if capturing == button { return "Recording…" }
        let fallback = button.singleTapFallback == nil ? "Unassigned" : "Use Tap"
        return preferences.shortcut(for: button, controller: id, swap: swap)?.title ?? fallback
    }

    func updateOutput(_ enabled: Bool) {
        outputStatus.stringValue = enabled
            ? "Output On · Preview while this window is focused"
            : "Output Off · Preview only"
    }

    func updatePreview(_ held: HeldButtons, _ gesture: String?) {
        self.held = held
        if let gesture = gesture { latestGesture = gesture }
        refreshPreview()
    }

    private func refreshPreview() {
        let showingActive = selectedID != nil && selectedID == activeID
        let plusDown = showingActive && held.hasPlus
        let minusDown = showingActive && held.hasMinus
        pressedPlus.stringValue = plusDown ? "+ Pressed" : "+ Released"
        pressedMinus.stringValue = minusDown ? "− Pressed" : "− Released"
        pressedPlus.textColor = plusDown ? .controlAccentColor : .secondaryLabelColor
        pressedMinus.textColor = minusDown ? .controlAccentColor : .secondaryLabelColor
        lastGesture.stringValue = showingActive ? latestGesture ?? "No gesture yet" : "Connect this controller to preview"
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
