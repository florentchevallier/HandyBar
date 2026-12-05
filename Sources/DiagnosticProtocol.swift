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

struct RideDiagnosticFrame: Equatable {
    let pressed: UInt32
    let slots: [Int: Int]

    var side: String {
        switch slots.count {
        case 4: return "left candidate"
        case 2: return "right candidate"
        default: return "side unknown"
        }
    }

    init?(_ bytes: [UInt8]) {
        guard bytes.first == 0x23 else { return nil }
        var index = 1
        func readVarint() -> UInt32? {
            var value: UInt32 = 0
            for shift in stride(from: 0, through: 28, by: 7) {
                guard index < bytes.count else { return nil }
                let byte = bytes[index]
                index += 1
                if shift == 28 && byte > 15 { return nil }
                value |= UInt32(byte & 0x7f) << shift
                if byte < 128 { return value }
            }
            return nil
        }

        guard readVarint() == 0x08, let mask = readVarint() else { return nil }
        var slots: [Int: Int] = [:]
        while index < bytes.count {
            guard readVarint() == 0x1a, let size = readVarint(), size <= bytes.count - index else { return nil }
            let end = index + Int(size)
            guard readVarint() == 0x08, let slot = readVarint(),
                  readVarint() == 0x10, let value = readVarint(), index == end,
                  slots[Int(slot)] == nil else { return nil }
            slots[Int(slot)] = Int(value >> 1) ^ -Int(value & 1)
        }
        self.pressed = ~mask
        self.slots = slots
    }
}
