import AppKit

final class ControllerWindow: NSWindow, NSWindowDelegate {
    private let devices = NSPopUpButton()
    private let connect = NSButton(title: "Connect", target: nil, action: nil)
    private let status = NSTextField(labelWithString: "")
    private let battery = NSTextField(labelWithString: "")
    private var shortcutButtons: [ClickGesture: NSButton] = [:]
    private let pressedPlus = NSTextField(labelWithString: "")
    private let pressedMinus = NSTextField(labelWithString: "")
    private let lastGesture = NSTextField(labelWithString: "No gesture yet")
    private let outputStatus = NSTextField(labelWithString: "")
    private var held: HeldButtons = .none
    private var latestGesture: String?
    private let idleMinutes = NSTextField(string: "")
    private let idleFeedback = NSTextField(labelWithString: "")
    private let reset = NSButton(title: "Reset Shortcuts", target: nil, action: nil)
    private let commandTab = NSButton(title: "Use ⌘Tab", target: nil, action: nil)
    private let escape = NSButton(title: "Use Esc", target: nil, action: nil)
    private let captureHint = NSTextField(labelWithString: "Click a shortcut, then press the new keys.")
    private var choices: [ControllerChoice] = []
    private var capturing: ClickGesture?
    private var monitor: Any?
    private var activeID: UUID?
    private var connection: ConnectionStatus = .starting
    private let preferences: ControllerPreferences
    private let swap: Bool

    var onDisconnect: (() -> Void)?
    var onConnect: ((UUID) -> Void)?
    var onClose: (() -> Void)?
    var onEdit: ((UUID) -> Void)?

    init(preferences: ControllerPreferences, swap: Bool) {
        self.preferences = preferences
        self.swap = swap
        super.init(contentRect: NSRect(x: 0, y: 0, width: 460, height: 445),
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
        escape.target = self
        escape.action = #selector(assignEscape)
        escape.isHidden = true
        reset.target = self
        reset.action = #selector(resetShortcuts)

        let idleLabel = NSTextField(labelWithString: "Disconnect after")
        idleMinutes.stringValue = String(preferences.idleMinutes)
        idleMinutes.alignment = .right
        idleMinutes.setAccessibilityLabel("Inactivity timeout in minutes")
        idleMinutes.target = self
        idleMinutes.action = #selector(applyIdleMinutes)
        let applyIdle = NSButton(title: "Apply", target: self, action: #selector(applyIdleMinutes))
        let idleSettings = NSStackView(views: [idleLabel, idleMinutes, NSTextField(labelWithString: "min"),
                                              applyIdle, idleFeedback])

        let picker = NSStackView(views: [devices, connect])
        let preview = NSStackView(views: [pressedPlus, pressedMinus])
        preview.spacing = 16
        func shortcutButton(_ gesture: ClickGesture) -> NSButton {
            let button = NSButton(title: "", target: self, action: #selector(recordShortcut(_:)))
            button.font = .systemFont(ofSize: 17)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 94),
                button.heightAnchor.constraint(equalToConstant: 30)
            ])
            button.setAccessibilityLabel(gesture.title)
            shortcutButtons[gesture] = button
            return button
        }

        func buttonLabel(_ title: String) -> NSTextField {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 20, weight: .medium)
            return label
        }

        let mappings = NSGridView(views: [
            [NSGridCell.emptyContentView, NSTextField(labelWithString: "Tap"), NSTextField(labelWithString: "Hold")],
            [buttonLabel("⊕"), shortcutButton(.plus), shortcutButton(.longPlus)],
            [buttonLabel("⊖"), shortcutButton(.minus), shortcutButton(.longMinus)],
            [buttonLabel("⊕ and ⊖"), shortcutButton(.both), shortcutButton(.longBoth)]
        ])
        mappings.columnSpacing = 14
        mappings.rowSpacing = 4
        for index in 0..<mappings.numberOfColumns {
            let column = mappings.column(at: index)
            column.width = 100
            column.xPlacement = .center
        }
        let captureControls = NSStackView(views: [captureHint, commandTab, escape])
        let content = NSStackView(views: [picker, status, battery, preview, lastGesture, outputStatus,
                                          mappings, captureControls, reset, idleSettings])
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
            devices.widthAnchor.constraint(equalToConstant: 300),
            idleMinutes.widthAnchor.constraint(equalToConstant: 52)
        ])
        updateConnection(.starting, controllerName: nil, batteryLevel: nil)
        updateOutput(preferences.outputEnabled)
        refreshPreview()
        center()
    }

    @objc private func applyIdleMinutes() {
        if preferences.setIdleMinutes(idleMinutes.stringValue) {
            let saved = preferences.idleMinutes
            idleMinutes.stringValue = String(saved)
            let unit = saved == 1 ? "minute" : "minutes"
            idleFeedback.stringValue = "Saved: \(saved) \(unit)"
            idleFeedback.textColor = .secondaryLabelColor
        } else {
            idleFeedback.stringValue = "Enter 1–1,440 min"
            idleFeedback.textColor = .systemRed
        }
    }

    private var selectedID: UUID? {
        let index = devices.indexOfSelectedItem
        return choices.indices.contains(index) ? choices[index].id : nil
    }

    func update(controllers: [ControllerChoice], active: UUID?) {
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
        refreshShortcuts()
        refreshPreview()
    }

    func updateConnection(_ connection: ConnectionStatus, controllerName: String?, batteryLevel: Int?) {
        self.connection = connection
        refreshConnectionButton()
        status.stringValue = connection.title(controllerName: controllerName)
        let title = connection.batteryTitle(level: batteryLevel)
        battery.stringValue = title ?? ""
        battery.isHidden = title == nil
    }

    @objc private func selectionChanged() {
        stopCapture()
        refreshShortcuts()
        refreshPreview()
    }

    @objc private func connectSelected() {
        guard let id = selectedID else { return }
        stopCapture()
        if connection == .connected, id == activeID {
            onDisconnect?()
        } else {
            onConnect?(id)
        }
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
        escape.isHidden = false
        captureHint.stringValue = "Press keys · ⌫ Reset · Esc Cancel"
        refreshShortcuts()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, event.window === self, let id = self.selectedID else { return event }
            let shortcut = Shortcut(event: event)
            let plainEscape = shortcut == .escape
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

    @objc private func assignCommandTab() { assignPreset(.commandTab) }
    @objc private func assignEscape() { assignPreset(.escape) }

    private func assignPreset(_ shortcut: Shortcut) {
        guard let gesture = capturing, let id = selectedID else { return }
        preferences.setShortcut(shortcut, for: gesture, controller: id)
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
        escape.isHidden = true
        captureHint.stringValue = "Click a shortcut, then press the new keys."
    }

    private func refreshConnectionButton() {
        let connectsToActive = selectedID != nil && selectedID == activeID
        connect.title = connectsToActive ? connection.connectionActionTitle : "Connect"
        connect.isEnabled = selectedID != nil && connection.allowsConnectionAction
    }

    private func refreshShortcuts() {
        let id = selectedID
        devices.isEnabled = !choices.isEmpty
        refreshConnectionButton()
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
        pressedPlus.stringValue = plusDown ? "⊕ Pressed" : "⊕ Released"
        pressedMinus.stringValue = minusDown ? "⊖ Pressed" : "⊖ Released"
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
