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
    private let chordsEnabled = NSButton(checkboxWithTitle: "Dual click (⊕ and ⊖)", target: nil, action: nil)
    private let holdEnabled = NSButton(checkboxWithTitle: "Hold", target: nil, action: nil)
    private let holdMilliseconds = NSTextField(string: "")
    private let applyHold = NSButton(title: "Apply", target: nil, action: nil)
    private let holdHeading = NSTextField(labelWithString: "Hold")
    private let dualMappingLabel = NSTextField(labelWithString: "⊕ and ⊖")
    private let holdFeedback = NSTextField(labelWithString: "")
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

    var onHoldSettingsChange: (() -> Void)?
    var onDisconnect: (() -> Void)?
    var onConnect: ((UUID) -> Void)?
    var onClose: (() -> Void)?
    var onEdit: ((UUID) -> Void)?

    init(preferences: ControllerPreferences, swap: Bool) {
        self.preferences = preferences
        self.swap = swap
        super.init(contentRect: NSRect(x: 0, y: 0, width: 460, height: 601),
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

        holdEnabled.state = preferences.holdsEnabled ? .on : .off
        holdEnabled.target = self
        holdEnabled.action = #selector(toggleHolds)
        holdMilliseconds.stringValue = String(preferences.holdMilliseconds)
        holdMilliseconds.alignment = .right
        holdMilliseconds.setAccessibilityLabel("Hold threshold in milliseconds")
        holdMilliseconds.target = self
        holdMilliseconds.action = #selector(applyHoldDelay)
        applyHold.target = self
        applyHold.action = #selector(applyHoldDelay)
        chordsEnabled.state = preferences.chordsEnabled ? .on : .off
        chordsEnabled.target = self
        chordsEnabled.action = #selector(toggleChords)
        let holdSettings = NSStackView(views: [
            holdEnabled, holdMilliseconds, NSTextField(labelWithString: "ms"), applyHold, holdFeedback
        ])

        let picker = NSStackView(views: [devices, connect])
        let preview = NSStackView(views: [pressedPlus, pressedMinus])
        preview.spacing = 16
        let previewHint = "When this window is focused, HandyBar previews commands here without sending keystrokes."
        for view in [pressedPlus, pressedMinus, lastGesture] { view.toolTip = previewHint }
        outputStatus.textColor = .secondaryLabelColor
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

        dualMappingLabel.font = .systemFont(ofSize: 20, weight: .medium)
        let mappings = NSGridView(views: [
            [NSGridCell.emptyContentView, NSTextField(labelWithString: "Tap"), holdHeading],
            [buttonLabel("⊕"), shortcutButton(.plus), shortcutButton(.longPlus)],
            [buttonLabel("⊖"), shortcutButton(.minus), shortcutButton(.longMinus)],
            [dualMappingLabel, shortcutButton(.both), shortcutButton(.longBoth)]
        ])
        mappings.columnSpacing = 14
        mappings.rowSpacing = 4
        for index in 0..<mappings.numberOfColumns {
            let column = mappings.column(at: index)
            column.width = 100
            column.xPlacement = .center
        }
        let captureControls = NSStackView(views: [captureHint, commandTab, escape])
        func sectionHeading(_ title: String) -> NSTextField {
            let heading = NSTextField(labelWithString: title)
            heading.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
            return heading
        }

        let commandSeparator = NSBox()
        commandSeparator.boxType = .separator
        let disconnectSeparator = NSBox()
        disconnectSeparator.boxType = .separator
        let content = NSStackView(views: [
            sectionHeading("Device configuration"), picker, status, battery, preview, lastGesture, outputStatus,
            commandSeparator, sectionHeading("Commands"), holdSettings, chordsEnabled,
            mappings, captureControls, reset,
            disconnectSeparator, sectionHeading("Auto-disconnect"), idleSettings
        ])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 8
        content.translatesAutoresizingMaskIntoConstraints = false
        content.setCustomSpacing(12, after: reset)
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        let buildLabel = NSTextField(labelWithString: "HandyBar · Build \(build)")
        buildLabel.textColor = .secondaryLabelColor
        let authorLabel = NSTextField(labelWithString: "Developed by Florent Chevallier ·")
        authorLabel.textColor = .secondaryLabelColor
        let github = NSButton(title: "View on GitHub ↗", target: self, action: #selector(openGitHub))
        github.isBordered = false
        github.contentTintColor = .linkColor
        let credits = NSStackView(views: [authorLabel, github])
        credits.spacing = 4
        let accessibilityHint = NSTextField(wrappingLabelWithString:
            "Keys stopped working after an update or move? In System Settings, select Privacy & Security in the sidebar, then Accessibility in the right pane. Remove and re-add HandyBar there.")
        accessibilityHint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        accessibilityHint.textColor = .secondaryLabelColor
        let footer = NSStackView(views: [buildLabel, credits, accessibilityHint])
        footer.orientation = .vertical
        footer.alignment = .leading
        footer.spacing = 2
        footer.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(content)
        container.addSubview(footer)
        contentView = container
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18),
            content.topAnchor.constraint(equalTo: container.topAnchor, constant: 18),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
            commandSeparator.widthAnchor.constraint(equalTo: content.widthAnchor),
            disconnectSeparator.widthAnchor.constraint(equalTo: content.widthAnchor),
            content.bottomAnchor.constraint(lessThanOrEqualTo: footer.topAnchor, constant: -12),
            footer.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            accessibilityHint.widthAnchor.constraint(equalTo: footer.widthAnchor),
            footer.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
            devices.widthAnchor.constraint(equalToConstant: 300),
            idleMinutes.widthAnchor.constraint(equalToConstant: 52),
            holdMilliseconds.widthAnchor.constraint(equalToConstant: 54)
        ])
        updateConnection(.starting, controllerName: nil, batteryLevel: nil)
        updateOutput(preferences.outputEnabled)
        update(controllers: [], active: nil)
        center()
    }

    @objc private func toggleHolds() {
        preferences.holdsEnabled = holdEnabled.state == .on
        holdFeedback.stringValue = ""
        gestureSettingsDidChange()
    }

    @objc private func toggleChords() {
        preferences.chordsEnabled = chordsEnabled.state == .on
        gestureSettingsDidChange()
    }

    @objc private func applyHoldDelay() {
        guard preferences.holdsEnabled else { return }
        guard preferences.setHoldMilliseconds(holdMilliseconds.stringValue) else {
            holdFeedback.stringValue = "Enter 50–5,000 ms"
            holdFeedback.textColor = .systemRed
            return
        }
        let saved = preferences.holdMilliseconds
        holdMilliseconds.stringValue = String(saved)
        holdFeedback.stringValue = "Saved: \(saved) ms"
        holdFeedback.textColor = .secondaryLabelColor
        gestureSettingsDidChange()
    }

    private func gestureSettingsDidChange() {
        stopCapture()
        onHoldSettingsChange?()
        refreshShortcuts()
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

    @objc private func openGitHub() {
        if let url = URL(string: "https://github.com/florentchevallier/HandyBar") {
            NSWorkspace.shared.open(url)
        }
    }

    private var selectedController: ControllerChoice? {
        let index = devices.indexOfSelectedItem
        return choices.indices.contains(index) ? choices[index] : nil
    }

    private var selectedID: UUID? { selectedController?.id }

    func update(controllers: [ControllerChoice], active: UUID?) {
        let previous = selectedID
        let updatedChoices = preferences.controllerChoices(includingOffline: controllers)
        if activeID != active { latestGesture = nil }
        activeID = active
        if choices != updatedChoices || devices.numberOfItems == 0 {
            choices = updatedChoices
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
        guard let selected = selectedController, !selected.isOffline else { return }
        let id = selected.id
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
        connect.isEnabled = selectedController?.isOffline == false && connection.allowsConnectionAction
    }

    private func refreshShortcuts() {
        let id = selectedID
        devices.isEnabled = !choices.isEmpty
        refreshConnectionButton()
        reset.isEnabled = id != nil
        let holdsOn = preferences.holdsEnabled
        let chordsOn = preferences.chordsEnabled
        holdMilliseconds.isEnabled = holdsOn
        applyHold.isEnabled = holdsOn
        holdHeading.alphaValue = holdsOn ? 1 : 0.55
        dualMappingLabel.alphaValue = chordsOn ? 1 : 0.55
        for (gesture, button) in shortcutButtons {
            let isActive = (holdsOn || !gesture.isHold) && (chordsOn || !gesture.isChord)
            button.isEnabled = id != nil
            button.alphaValue = isActive ? 1 : 0.55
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
        outputStatus.stringValue = "Keyboard output off"
        outputStatus.isHidden = enabled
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
        if selectedController?.isOffline == true {
            lastGesture.stringValue = "Wake this controller to connect"
        } else {
            lastGesture.stringValue = showingActive ? latestGesture ?? "No gesture yet" : "Connect this controller to preview"
        }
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
