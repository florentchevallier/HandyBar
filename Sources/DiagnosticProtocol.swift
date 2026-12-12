import Foundation

enum DiagnosticModel: String, CaseIterable {
    case ride = "Zwift Ride"
    case clickV2 = "Zwift Click V2"

    var peripheralCount: Int { self == .ride ? 2 : 1 }

    func accepts(_ name: String) -> Bool {
        let name = name.lowercased()
        return self == .ride ? name == "zwift ride" : name.hasPrefix("zwift click")
    }

    var steps: [String] {
        let left = ["Up", "Right", "Down", "Left"]
        let right = ["Y", "A", "B", "Z"]
        let side = ["Lower side button", "Middle side button", "Upper side button"]
        func presses(_ hand: String, _ buttons: [String]) -> [String] {
            buttons.map { "\(hand) · Press and release \($0)" }
        }
        let start = ["Wake both modules, then leave all controls untouched for five seconds."]
        if self == .clickV2 {
            return start + presses("Left", left + ["−"]) + presses("Right", right + ["+"])
        }
        let paddles = ["Left", "Right"].flatMap { hand in
            ["\(hand) · Move the paddle toward the handlebar and release.",
             "\(hand) · Move the paddle away from the handlebar and release, if it moves that way."]
        }
        return start + presses("Left", left + side) + presses("Right", right + side) + paddles + [
            "Turn off the right module. With it off, press and release Up on the left.",
            "Wake the right module, wait for it to reconnect, then press and release Y.",
            "Turn off the left module. With it off, press and release Y on the right.",
            "Wake the left module, wait for it to reconnect, then press and release Up."
        ]
    }
}

/// The diagnostics decode Ride frames with the app's decoder (RideProtocol.swift).
typealias RideDiagnosticFrame = RideFrame

extension RideFrame {
    /// The left side sends 4 paddle slots, the right side 2. A frame relayed by the left side
    /// for a right-side input still has 4 slots: this names the connection, not the button.
    var side: String {
        switch slots.count {
        case 4: return "left candidate"
        case 2: return "right candidate"
        default: return "side unknown"
        }
    }
}
