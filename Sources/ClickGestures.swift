import Foundation

enum HeldButtons: Equatable {
    case none, plus, minus, both

    init(plus: Bool, minus: Bool) {
        switch (plus, minus) {
        case (false, false): self = .none
        case (true, false): self = .plus
        case (false, true): self = .minus
        case (true, true): self = .both
        }
    }

    var hasPlus: Bool { self == .plus || self == .both }
    var hasMinus: Bool { self == .minus || self == .both }
}

enum ClickGesture: String, CaseIterable {
    // Keep the original preference keys for single-button taps.
    case plus = "+"
    case minus = "−"
    case longPlus = "longPlus"
    case longMinus = "longMinus"
    case both = "both"
    case longBoth = "longBoth"

    var title: String {
        switch self {
        case .plus: return "⊕ Tap"
        case .minus: return "⊖ Tap"
        case .longPlus: return "⊕ Hold"
        case .longMinus: return "⊖ Hold"
        case .both: return "⊕ and ⊖ Tap"
        case .longBoth: return "⊕ and ⊖ Hold"
        }
    }

    var isChord: Bool { self == .both || self == .longBoth }

    var isHold: Bool { self == .longPlus || self == .longMinus || self == .longBoth }

    var singleTapFallback: ClickGesture? {
        switch self {
        case .longPlus: return .plus
        case .longMinus: return .minus
        default: return nil
        }
    }

    init(buttons: HeldButtons, long: Bool) {
        switch buttons {
        case .plus: self = long ? .longPlus : .plus
        case .minus: self = long ? .longMinus : .minus
        case .both: self = long ? .longBoth : .both
        case .none: preconditionFailure("A gesture requires a pressed button")
        }
    }
}

struct ClickGestureTracker {
    static let fastChordWindow: TimeInterval = 0.05
    var holdDuration: TimeInterval? = 0.3
    private let chordWindow: TimeInterval

    init(chordWindow: TimeInterval = ClickGestureTracker.fastChordWindow) {
        self.chordWindow = chordWindow
    }

    private var recognitionDelay: TimeInterval { holdDuration ?? chordWindow }

    private enum Phase {
        case idle
        case pending(HeldButtons, TimeInterval)
        case consumed
    }

    // A held button on the first packet may be the press that woke the Click.
    private var phase: Phase = .consumed
    private var fastTapButtons: HeldButtons?

    var deadline: TimeInterval? {
        guard case let .pending(_, start) = phase else { return nil }
        return start + recognitionDelay
    }

    mutating func reset(waitForRelease: Bool = true) {
        phase = waitForRelease ? .consumed : .idle
        fastTapButtons = nil
    }

    mutating func advance(to now: TimeInterval) -> ClickGesture? {
        guard case let .pending(buttons, start) = phase,
              now >= start + recognitionDelay else { return nil }
        phase = .consumed
        if holdDuration == nil, buttons != .both { fastTapButtons = buttons }
        return ClickGesture(buttons: buttons, long: holdDuration != nil)
    }

    mutating func update(_ buttons: HeldButtons, at now: TimeInterval) -> ClickGesture? {
        let hold = advance(to: now)
        switch phase {
        case .consumed:
            if buttons == .none {
                phase = .idle
                fastTapButtons = nil
            } else if let previous = fastTapButtons, buttons != previous {
                fastTapButtons = nil
                if buttons != .both { phase = .pending(buttons, now) }
            }
        case .idle:
            if holdDuration == nil, buttons == .both {
                phase = .consumed
                return .both
            }
            if buttons != .none {
                phase = .pending(buttons, now)
                return advance(to: now)
            }
        case let .pending(current, _):
            if buttons == current { break }
            if current != .both, buttons == .both {
                if holdDuration == nil {
                    phase = .consumed
                    return .both
                }
                // A chord begins once both buttons are down.
                phase = .pending(.both, now)
            } else {
                if buttons == .none {
                    phase = .idle
                } else if current == .both {
                    // Ignore the remaining button after either side of a chord is released.
                    phase = .consumed
                } else {
                    phase = .pending(buttons, now)
                }
                return ClickGesture(buttons: current, long: false)
            }
        }
        return hold
    }
}

/// Route snapshots through the chord recognizer or through two independent buttons.
struct ClickGestureRouter {
    private var combined = ClickGestureTracker()
    private var plus = ClickGestureTracker(chordWindow: 0)
    private var minus = ClickGestureTracker(chordWindow: 0)
    private var chordsEnabled = true

    var holdDuration: TimeInterval? { combined.holdDuration }

    var deadline: TimeInterval? {
        chordsEnabled ? combined.deadline : [plus.deadline, minus.deadline].compactMap { $0 }.min()
    }

    mutating func configure(holdDuration: TimeInterval?, chordsEnabled: Bool) {
        self.chordsEnabled = chordsEnabled
        combined.holdDuration = holdDuration
        plus.holdDuration = holdDuration
        minus.holdDuration = holdDuration
    }

    mutating func reset(waitForRelease: Bool = true) {
        combined.reset(waitForRelease: waitForRelease)
        plus.reset(waitForRelease: waitForRelease)
        minus.reset(waitForRelease: waitForRelease)
    }

    mutating func advance(to now: TimeInterval) -> [ClickGesture] {
        if chordsEnabled { return [combined.advance(to: now)].compactMap { $0 } }
        return [plus.advance(to: now), minus.advance(to: now)].compactMap { $0 }
    }

    mutating func update(_ buttons: HeldButtons, at now: TimeInterval) -> [ClickGesture] {
        if chordsEnabled { return [combined.update(buttons, at: now)].compactMap { $0 } }
        return [
            plus.update(buttons.hasPlus ? .plus : .none, at: now),
            minus.update(buttons.hasMinus ? .minus : .none, at: now)
        ].compactMap { $0 }
    }
}
