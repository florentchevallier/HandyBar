import AppKit
import CoreGraphics

struct Shortcut: Codable, Equatable {
    let code: CGKeyCode
    let modifiers: UInt64
    let label: String

    static let escape = Shortcut(code: 53, modifiers: 0, label: "Esc")
    static let commandTab = Shortcut(code: 48, modifiers: CGEventFlags.maskCommand.rawValue, label: "Tab")

    var switchesApplications: Bool {
        code == Self.commandTab.code && modifiers == Self.commandTab.modifiers
    }

    static func arrow(up: Bool) -> Shortcut {
        Shortcut(code: up ? 126 : 125, modifiers: 0, label: up ? "↑" : "↓")
    }

    static func arrow(right: Bool) -> Shortcut {
        Shortcut(code: right ? 124 : 123, modifiers: 0, label: right ? "→" : "←")
    }

    var title: String {
        let flags = CGEventFlags(rawValue: modifiers)
        return [
            flags.contains(.maskControl) ? "⌃" : "",
            flags.contains(.maskAlternate) ? "⌥" : "",
            flags.contains(.maskShift) ? "⇧" : "",
            flags.contains(.maskCommand) ? "⌘" : "",
            label
        ].joined()
    }

    init(code: CGKeyCode, modifiers: UInt64, label: String) {
        self.code = code
        self.modifiers = modifiers
        self.label = label
    }

    init(event: NSEvent) {
        var flags: CGEventFlags = []
        if event.modifierFlags.contains(.control) { flags.insert(.maskControl) }
        if event.modifierFlags.contains(.option) { flags.insert(.maskAlternate) }
        if event.modifierFlags.contains(.shift) { flags.insert(.maskShift) }
        if event.modifierFlags.contains(.command) { flags.insert(.maskCommand) }

        let special: [UInt16: String] = [
            36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 53: "Esc",
            117: "Forward Delete", 123: "←", 124: "→", 125: "↓", 126: "↑"
        ]
        let characters = event.charactersIgnoringModifiers ?? ""
        let printable = characters.unicodeScalars.allSatisfy {
            !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .privateUse
        }
        let label = special[event.keyCode] ??
            (characters.isEmpty || !printable ? "Key \(event.keyCode)" : characters.uppercased())
        self.init(code: event.keyCode, modifiers: flags.rawValue, label: label)
    }
}

final class ControllerPreferences {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static let defaultIdleMinutes = 20
    static let idleMinuteRange = 1...1440

    var idleMinutes: Int {
        let saved = defaults.integer(forKey: "idleMinutes")
        return Self.idleMinuteRange.contains(saved) ? saved : Self.defaultIdleMinutes
    }

    @discardableResult
    func setIdleMinutes(_ text: String) -> Bool {
        guard let minutes = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              Self.idleMinuteRange.contains(minutes) else { return false }
        defaults.set(minutes, forKey: "idleMinutes")
        return true
    }

    var holdsEnabled: Bool {
        get { defaults.object(forKey: "holdsEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "holdsEnabled") }
    }

    var chordsEnabled: Bool {
        get { defaults.object(forKey: "chordsEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "chordsEnabled") }
    }

    var holdMilliseconds: Int {
        let saved = defaults.integer(forKey: "holdMilliseconds")
        return (50...5000).contains(saved) ? saved : 300
    }

    var holdDuration: TimeInterval? {
        holdsEnabled ? TimeInterval(holdMilliseconds) / 1000 : nil
    }

    func setHoldMilliseconds(_ input: String) -> Bool {
        guard let value = Int(input.trimmingCharacters(in: .whitespacesAndNewlines)),
              (50...5000).contains(value) else { return false }
        defaults.set(value, forKey: "holdMilliseconds")
        return true
    }

    var outputEnabled: Bool {
        get { defaults.object(forKey: "outputEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "outputEnabled") }
    }

    var preferred: UUID? {
        get { defaults.string(forKey: "preferredController").flatMap(UUID.init(uuidString:)) }
        set { defaults.set(newValue?.uuidString, forKey: "preferredController") }
    }

    var preferredControllerName: String? {
        get { defaults.string(forKey: "preferredControllerName") }
        set { defaults.set(newValue, forKey: "preferredControllerName") }
    }

    func controllerChoices(includingOffline controllers: [ControllerChoice]) -> [ControllerChoice] {
        guard let id = preferred, !controllers.contains(where: { $0.id == id }) else { return controllers }
        // The saved name may be another controller's when the Ride was chosen without being in range.
        let name = id == rideControllerID ? rideName : preferredControllerName ?? "Zwift Click"
        let offline = ControllerChoice(id: id, name: name, isOffline: true)
        return [offline] + controllers
    }

    func shortcut(for button: ClickGesture, controller: UUID, swap: Bool) -> Shortcut? {
        let key = storageKey(button, controller)
        if let data = defaults.data(forKey: key),
           let shortcut = try? JSONDecoder().decode(Shortcut.self, from: data) {
            return shortcut
        }
        guard button == .plus || button == .minus else { return nil }
        return .arrow(up: (button == .plus) != swap)
    }

    func setShortcut(_ shortcut: Shortcut?, for button: ClickGesture, controller: UUID) {
        let key = storageKey(button, controller)
        if let shortcut = shortcut, let data = try? JSONEncoder().encode(shortcut) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    private func storageKey(_ button: ClickGesture, _ controller: UUID) -> String {
        "shortcut.\(controller.uuidString).\(button.rawValue)"
    }

    // Ride shortcuts are stored per model, not per device: its two sides have different identifiers.
    func rideShortcut(for input: RideInput, hold: Bool) -> Shortcut? {
        if let data = defaults.data(forKey: rideStorageKey(input, hold)),
           let shortcut = try? JSONDecoder().decode(Shortcut.self, from: data) {
            return shortcut
        }
        guard !hold else { return nil }
        switch input {
        case .up: return .arrow(up: true)
        case .down: return .arrow(up: false)
        case .left: return .arrow(right: false)
        case .right: return .arrow(right: true)
        default: return nil
        }
    }

    func setRideShortcut(_ shortcut: Shortcut?, for input: RideInput, hold: Bool) {
        let key = rideStorageKey(input, hold)
        if let shortcut = shortcut, let data = try? JSONEncoder().encode(shortcut) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    func resetRideShortcuts() {
        for input in RideInput.allCases {
            setRideShortcut(nil, for: input, hold: false)
            setRideShortcut(nil, for: input, hold: true)
        }
    }

    private func rideStorageKey(_ input: RideInput, _ hold: Bool) -> String {
        "shortcut.ride.\(input.rawValue)\(hold ? ".hold" : "")"
    }
}

struct ControllerChoice: Equatable {
    let id: UUID
    let name: String

    var isOffline = false

    var isRide: Bool { id == rideControllerID }

    var title: String {
        if isOffline { return "\(name) · Offline" }
        // The Ride's identifier is shared by its two sides, so its suffix tells nothing.
        return isRide ? name : "\(name) · \(id.uuidString.suffix(8))"
    }
}
