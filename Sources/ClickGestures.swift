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
        case .plus: return "+ Tap"
        case .minus: return "− Tap"
        case .longPlus: return "+ Hold"
        case .longMinus: return "− Hold"
        case .both: return "+ and − Tap"
        case .longBoth: return "+ and − Hold"
        }
    }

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
    static let holdDuration = 0.3

    private enum Phase {
        case idle
        case pending(HeldButtons, TimeInterval)
        case consumed
    }

    // A held button on the first packet may be the press that woke the Click.
    private var phase: Phase = .consumed

    var deadline: TimeInterval? {
        guard case let .pending(_, start) = phase else { return nil }
        return start + Self.holdDuration
    }

    mutating func reset(waitForRelease: Bool = true) {
        phase = waitForRelease ? .consumed : .idle
    }

    mutating func advance(to now: TimeInterval) -> ClickGesture? {
        guard case let .pending(buttons, start) = phase,
              now >= start + Self.holdDuration else { return nil }
        phase = .consumed
        return ClickGesture(buttons: buttons, long: true)
    }

    mutating func update(_ buttons: HeldButtons, at now: TimeInterval) -> ClickGesture? {
        let hold = advance(to: now)
        switch phase {
        case .consumed:
            if buttons == .none { phase = .idle }
        case .idle:
            if buttons != .none { phase = .pending(buttons, now) }
        case let .pending(current, _):
            if buttons == current { break }
            if current != .both, buttons == .both {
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
