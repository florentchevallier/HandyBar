import AppKit

/// One Ride control in the settings window: its name, then its tap and hold shortcuts.
/// It lights up while the control is pressed on the connected Ride.
final class RideCell: NSBox {
    let input: RideInput
    let tapButton = NSButton(title: "", target: nil, action: nil)
    let holdButton = NSButton(title: "", target: nil, action: nil)

    init(_ input: RideInput, target: AnyObject, action: Selector) {
        self.input = input
        super.init(frame: .zero)
        boxType = .custom
        titlePosition = .noTitle
        cornerRadius = 6
        borderWidth = 1
        contentViewMargins = NSSize(width: 3, height: 3)
        let name = NSTextField(labelWithString: input.name)
        name.font = .systemFont(ofSize: 11, weight: .semibold)
        func row(_ title: String, _ button: NSButton, hold: Bool) -> NSStackView {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 10)
            label.textColor = .secondaryLabelColor
            button.bezelStyle = .recessed
            button.controlSize = .small
            button.font = .systemFont(ofSize: 11)
            button.target = target
            button.action = action
            button.setAccessibilityLabel("\(input.title) \(hold ? "hold" : "tap")")
            button.widthAnchor.constraint(equalToConstant: 40).isActive = true
            let stack = NSStackView(views: [label, button])
            stack.spacing = 2
            label.widthAnchor.constraint(equalToConstant: 22).isActive = true
            return stack
        }
        let stack = NSStackView(views: [name, row("Tap", tapButton, hold: false), row("Hold", holdButton, hold: true)])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        // An NSBox takes no size from its content: give the cell a fixed size and pin the stack inside it.
        let content = NSView()
        content.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView = content
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            widthAnchor.constraint(equalToConstant: 72),
            heightAnchor.constraint(equalToConstant: 62)
        ])
        applyHighlight()
    }

    required init?(coder: NSCoder) { nil }

    var highlighted = false {
        didSet { applyHighlight() }
    }

    private func applyHighlight() {
        fillColor = highlighted ? NSColor.controlAccentColor.withAlphaComponent(0.18) : .clear
        borderColor = highlighted ? .controlAccentColor : .separatorColor
    }
}

final class ControllerWindow: NSWindow, NSWindowDelegate {
    private enum CaptureTarget: Equatable {
        case click(ClickGesture)
        case ride(RideInput, hold: Bool)
    }

    private let devices = NSPopUpButton()
    private let connect = NSButton(title: "Connect", target: nil, action: nil)
    private let status = NSTextField(labelWithString: "")
    private let battery = NSTextField(labelWithString: "")
    private let newBattery = NSButton(title: "New Battery…", target: nil, action: nil)
    private let batteryRow = NSStackView()
    private var batteryLevel: Int?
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
    private var capturing: CaptureTarget?
    private var rideCells: [RideInput: RideCell] = [:]
    private var rideHeld: Set<RideInput> = []
    private let rideGrid = NSStackView()
    private let clickPreview = NSStackView()
    private let mappings = NSGridView()
    private var showingRide: Bool?
    private var monitor: Any?
    private var activeID: UUID?
    private var connection: ConnectionStatus = .starting
    private let preferences: ControllerPreferences
    private let swap: Bool
    private static let clickHeight: CGFloat = 611

    var onHoldSettingsChange: (() -> Void)?
    var onDisconnect: (() -> Void)?
    var onConnect: ((UUID) -> Void)?
    var onClose: (() -> Void)?
    var onEdit: ((UUID) -> Void)?
    /// Records a battery change; returns false when it could not be saved.
    var onBatteryChange: ((ControllerChoice, Date) -> Bool)?

    init(preferences: ControllerPreferences, swap: Bool) {
        self.preferences = preferences
        self.swap = swap
        super.init(contentRect: NSRect(x: 0, y: 0, width: 460, height: ControllerWindow.clickHeight),
                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "HandyBar Controllers"
        isReleasedWhenClosed = false
        delegate = self

        devices.target = self
        devices.action = #selector(selectionChanged)
        connect.target = self
        connect.action = #selector(connectSelected)
        newBattery.target = self
        newBattery.action = #selector(recordNewBattery)
        newBattery.toolTip = "Record a battery change in the battery history."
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
        batteryRow.setViews([battery, newBattery], in: .leading)
        let preview = clickPreview
        preview.setViews([pressedPlus, pressedMinus], in: .leading)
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
        for row in [
            [NSGridCell.emptyContentView, NSTextField(labelWithString: "Tap"), holdHeading],
            [buttonLabel("⊕"), shortcutButton(.plus), shortcutButton(.longPlus)],
            [buttonLabel("⊖"), shortcutButton(.minus), shortcutButton(.longMinus)],
            [dualMappingLabel, shortcutButton(.both), shortcutButton(.longBoth)]
        ] { mappings.addRow(with: row) }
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
            sectionHeading("Device configuration"), picker, status, batteryRow, preview, lastGesture, outputStatus,
            commandSeparator, sectionHeading("Commands"), holdSettings, chordsEnabled,
            mappings, rideGrid, captureControls, reset,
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
            battery.widthAnchor.constraint(equalToConstant: 300),    // as devices: New Battery… lines up with Connect
            idleMinutes.widthAnchor.constraint(equalToConstant: 52),
            holdMilliseconds.widthAnchor.constraint(equalToConstant: 54)
        ])
        buildRideGrid()
        updateConnection(.starting, controllerName: nil, batteryLevel: nil)
        updateOutput(preferences.outputEnabled)
        update(controllers: [], active: nil)
        center()
    }

    /// The Ride's controls, laid out like the controller: D-pad or Y/Z/A/B in a cross, then the side buttons,
    /// then the Zwift button and the paddle.
    private func buildRideGrid() {
        func cell(_ input: RideInput) -> RideCell {
            let cell = RideCell(input, target: self, action: #selector(recordRideShortcut(_:)))
            rideCells[input] = cell
            return cell
        }
        func column(_ title: String, _ cross: [RideInput], _ rest: [RideInput]) -> NSStackView {
            let empty = NSGridCell.emptyContentView
            let grid = NSGridView(views: [
                [empty, cell(cross[0]), empty],
                [cell(cross[1]), empty, cell(cross[2])],
                [empty, cell(cross[3]), empty],
                [cell(rest[0]), cell(rest[1]), cell(rest[2])],
                [cell(rest[3]), cell(rest[4]), cell(rest[5])]
            ])
            grid.rowSpacing = 5
            grid.columnSpacing = 5
            for index in 0..<grid.numberOfColumns { grid.column(at: index).width = 72 }
            let heading = NSTextField(labelWithString: title)
            heading.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
            let stack = NSStackView(views: [heading, grid])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 4
            return stack
        }
        let left = column("Left", [.up, .left, .right, .down],
                          [.leftTop, .leftMiddle, .leftBottom, .leftZwift, .leftPaddleIn, .leftPaddleOut])
        let right = column("Right", [.y, .z, .a, .b],
                           [.rightTop, .rightMiddle, .rightBottom, .rightZwift, .rightPaddleIn, .rightPaddleOut])
        let columns = NSStackView(views: [left, right])
        columns.alignment = .top
        columns.spacing = 16
        let hint = NSTextField(labelWithString: "Press a control on the Ride to find it. Holding Zwift turns that side off.")
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .secondaryLabelColor
        rideGrid.setViews([columns, hint], in: .leading)
        rideGrid.orientation = .vertical
        rideGrid.alignment = .leading
        rideGrid.spacing = 6
    }

    private var selectedIsRide: Bool { selectedController?.isRide == true }

    /// The Ride's grid is wider and taller than the Click's: resize the window, keeping its top edge.
    private func fitToController() {
        let ride = selectedIsRide
        guard ride != showingRide, let view = contentView else { return }
        showingRide = ride
        let top = frame.maxY
        let width: CGFloat = ride ? 520 : 460
        setContentSize(NSSize(width: width, height: contentRect(forFrameRect: frame).height))
        view.layoutSubtreeIfNeeded()
        let height = ride ? max(Self.clickHeight, view.fittingSize.height) : Self.clickHeight
        setContentSize(NSSize(width: width, height: height))
        var moved = frame
        moved.origin.y = top - moved.height
        setFrame(moved, display: true)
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
            if choices.isEmpty { devices.addItem(withTitle: "Wake a controller to find it") }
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
        self.batteryLevel = batteryLevel
        refreshBattery()
    }

    /// The row stays visible for a Click, even offline, so that a battery change can be recorded.
    /// The Ride is rechargeable: no button, and a row only while a controller is connected.
    private func refreshBattery() {
        let title = connection.batteryTitle(level: batteryLevel)
        let clickSelected = selectedController != nil && !selectedIsRide
        if clickSelected {
            battery.stringValue = (selectedID == activeID ? title : nil) ?? "Battery: —"
        } else {
            battery.stringValue = title ?? ""
        }
        newBattery.isHidden = !clickSelected
        batteryRow.isHidden = !clickSelected && title == nil
    }

    @objc private func recordNewBattery() {
        guard let controller = selectedController, !controller.isRide else { return }
        stopCapture()
        refreshShortcuts()
        let now = Date()
        let picker = NSDatePicker()
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = [.yearMonthDay, .hourMinute]
        picker.presentsCalendarOverlay = true
        picker.dateValue = now
        picker.maxDate = now
        picker.setAccessibilityLabel("Date of the battery change")
        picker.sizeToFit()
        let alert = NSAlert()
        alert.messageText = "Record a battery change for \(controller.name)?"
        alert.informativeText = "Set when you changed the battery. The date is added to the battery history."
        alert.accessoryView = picker
        alert.addButton(withTitle: "Record")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: self) { [weak self] response in
            guard let self = self, response == .alertFirstButtonReturn else { return }
            guard self.onBatteryChange?(controller, min(picker.dateValue, now)) != true else { return }
            // Let the first sheet close before showing the error.
            DispatchQueue.main.async {
                let failure = NSAlert()
                failure.alertStyle = .warning
                failure.messageText = "The battery change could not be saved."
                failure.informativeText = "HandyBar could not write to the battery history file."
                failure.beginSheetModal(for: self)
            }
        }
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
        record(.click(gesture))
    }

    @objc private func recordRideShortcut(_ sender: NSButton) {
        guard let cell = rideCells.values.first(where: { $0.tapButton === sender || $0.holdButton === sender }) else { return }
        let hold = cell.holdButton === sender
        guard !hold || cell.input.allowsHold else { return }
        record(.ride(cell.input, hold: hold))
    }

    private func store(_ shortcut: Shortcut?, for target: CaptureTarget, controller id: UUID) {
        switch target {
        case let .click(gesture):
            preferences.setShortcut(shortcut, for: gesture, controller: id)
        case let .ride(input, hold):
            preferences.setRideShortcut(shortcut, for: input, hold: hold)
        }
    }

    private func record(_ button: CaptureTarget) {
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
                self.store(plainDelete ? nil : shortcut, for: button, controller: id)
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
        guard let target = capturing, let id = selectedID else { return }
        store(shortcut, for: target, controller: id)
        onEdit?(id)
        stopCapture()
        refreshShortcuts()
    }

    @objc private func resetShortcuts() {
        guard let id = selectedID else { return }
        stopCapture()
        if selectedIsRide {
            preferences.resetRideShortcuts()
        } else {
            for gesture in ClickGesture.allCases {
                preferences.setShortcut(nil, for: gesture, controller: id)
            }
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
        refreshBattery()
        reset.isEnabled = id != nil
        let holdsOn = preferences.holdsEnabled
        let chordsOn = preferences.chordsEnabled
        holdMilliseconds.isEnabled = holdsOn
        applyHold.isEnabled = holdsOn
        holdHeading.alphaValue = holdsOn ? 1 : 0.55
        dualMappingLabel.alphaValue = chordsOn ? 1 : 0.55
        let ride = selectedIsRide
        mappings.isHidden = ride
        chordsEnabled.isHidden = ride
        clickPreview.isHidden = ride
        rideGrid.isHidden = !ride
        for (gesture, button) in shortcutButtons {
            let isActive = (holdsOn || !gesture.isHold) && (chordsOn || !gesture.isChord)
            button.isEnabled = id != nil
            button.alphaValue = isActive ? 1 : 0.55
            button.title = shortcutTitle(gesture, id: id)
        }
        for (input, cell) in rideCells {
            cell.tapButton.title = rideTitle(input, hold: false)
            cell.holdButton.title = input.allowsHold ? rideTitle(input, hold: true) : "Off"
            cell.holdButton.isEnabled = input.allowsHold
            cell.holdButton.alphaValue = input.allowsHold && holdsOn ? 1 : 0.55
            cell.holdButton.toolTip = input.allowsHold ? nil : "Holding the Zwift button turns this side off."
        }
        fitToController()
    }

    private func rideTitle(_ input: RideInput, hold: Bool) -> String {
        if capturing == .ride(input, hold: hold) { return "…" }
        return preferences.rideShortcut(for: input, hold: hold)?.title ?? "—"
    }

    private func shortcutTitle(_ button: ClickGesture, id: UUID?) -> String {
        guard let id = id else { return "—" }
        if capturing == .click(button) { return "Recording…" }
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

    func updateRidePreview(_ held: Set<RideInput>, _ gesture: String?) {
        rideHeld = held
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
        for (input, cell) in rideCells {
            cell.highlighted = showingActive && rideHeld.contains(input)
        }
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
