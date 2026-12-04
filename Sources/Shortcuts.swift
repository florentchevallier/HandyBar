import AppKit
import CoreGraphics

struct Shortcut: Codable, Equatable {
    let code: CGKeyCode
    let modifiers: UInt64
    let label: String

    static let commandTab = Shortcut(code: 48, modifiers: CGEventFlags.maskCommand.rawValue, label: "Tab")

    var switchesApplications: Bool {
        code == Self.commandTab.code && modifiers == Self.commandTab.modifiers
    }

    static func arrow(up: Bool) -> Shortcut {
        Shortcut(code: up ? 126 : 125, modifiers: 0, label: up ? "↑" : "↓")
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

    var outputEnabled: Bool {
        get { defaults.object(forKey: "outputEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "outputEnabled") }
    }

    var preferred: UUID? {
        get { defaults.string(forKey: "preferredController").flatMap(UUID.init(uuidString:)) }
        set { defaults.set(newValue?.uuidString, forKey: "preferredController") }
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
}

struct ControllerChoice {
    let id: UUID
    let name: String

    var title: String { "\(name) · \(id.uuidString.suffix(8))" }
}
