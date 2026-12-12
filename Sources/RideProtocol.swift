// Zwift Ride protocol: frame decoding, side identification, paddle thresholds and tap/hold gestures.
// Pure logic, no Bluetooth: compiled into handybar and checked by `handybar --self-test`.
// From the 2026-12-11 capture (hardware B.0, firmware 1.2.0), see docs/protocol.md:
// - two devices named "Zwift Ride"; manufacturer data 4a 09 08 = left side, 4a 09 07 = right side;
// - the left side relays every input of the right side, so one connection to it is enough;
// - message 0x23: field 1 = 32-bit mask, a bit at 0 = button pressed; then one block per paddle slot,
//   value from -100 to +100 in zigzag encoding (slot 0 = left paddle, slot 1 = right paddle,
//   positive = toward the rider's right).

import Foundation

/// The Ride appears as one controller, whichever side is connected: its shortcuts are stored under this identifier.
let rideControllerID = UUID(uuidString: "00000000-0000-0000-0000-000000052DE0")!
let rideName = "Zwift Ride"
let rideServiceID = "FC82"
let rideReply = "00000004-19CA-4651-86E5-FA29DCDD09D1"

enum RideSide: Equatable {
    case left, right

    /// Company identifier 0x094A (little endian), then the model byte.
    init?(manufacturerData data: Data?) {
        guard let bytes = data.map({ [UInt8]($0) }), bytes.count >= 3, bytes[0] == 0x4a, bytes[1] == 0x09 else { return nil }
        switch bytes[2] {
        case 0x08: self = .left
        case 0x07: self = .right
        default: return nil
        }
    }
}

struct RideFrame: Equatable {
    let pressed: UInt32
    let slots: [Int: Int]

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

enum RideInput: String, CaseIterable {
    case up, left, right, down
    case leftTop, leftMiddle, leftBottom, leftZwift
    case y, z, a, b
    case rightTop, rightMiddle, rightBottom, rightZwift
    case leftPaddleIn, leftPaddleOut, rightPaddleIn, rightPaddleOut

    /// Mask bit of a button (docs/protocol.md); nil for a paddle direction.
    var bit: Int? {
        switch self {
        case .left: return 0
        case .up: return 1
        case .right: return 2
        case .down: return 3
        case .a: return 4
        case .b: return 5
        case .y: return 6
        case .z: return 7
        case .leftTop: return 8
        case .leftMiddle: return 9
        case .leftBottom: return 10
        case .leftZwift: return 11
        case .rightTop: return 12
        case .rightMiddle: return 13
        case .rightBottom: return 14
        case .rightZwift: return 15
        default: return nil
        }
    }

    /// Short name shown in its box of the settings window.
    var name: String {
        switch self {
        case .up: return "Up"
        case .left: return "Left"
        case .right: return "Right"
        case .down: return "Down"
        case .y: return "Y"
        case .z: return "Z"
        case .a: return "A"
        case .b: return "B"
        case .leftTop, .rightTop: return "Top"
        case .leftMiddle, .rightMiddle: return "Middle"
        case .leftBottom, .rightBottom: return "Bottom"
        case .leftZwift, .rightZwift: return "Zwift"
        case .leftPaddleIn, .rightPaddleIn: return "Paddle in"
        case .leftPaddleOut, .rightPaddleOut: return "Paddle out"
        }
    }

    var isLeft: Bool {
        switch self {
        case .up, .left, .right, .down, .leftTop, .leftMiddle, .leftBottom, .leftZwift, .leftPaddleIn, .leftPaddleOut:
            return true
        default:
            return false
        }
    }

    /// Full name for previews and accessibility.
    var title: String {
        switch self {
        case .up, .left, .right, .down: return "D-pad \(name.lowercased())"
        case .y, .z, .a, .b: return name
        default: return "\(isLeft ? "Left" : "Right") \(name.lowercased())"
        }
    }

    /// Holding the Zwift button turns its side off, so it only offers a tap.
    var allowsHold: Bool { self != .leftZwift && self != .rightZwift }
}

struct RideGesture: Equatable {
    let input: RideInput
    let hold: Bool

    var title: String { "\(input.title) \(hold ? "hold" : "tap")" }
}

/// Turns frames into the set of pressed inputs. A paddle direction starts at `pressThreshold`
/// and ends only below `releaseThreshold`, so bounces and a light touch do not fire it.
struct RideInputState {
    static let pressThreshold = 60
    static let releaseThreshold = 20
    private var paddles: Set<RideInput> = []

    mutating func update(with frame: RideFrame) -> Set<RideInput> {
        var pressed = Set(RideInput.allCases.filter { input in
            input.bit.map { frame.pressed & (UInt32(1) << UInt32($0)) != 0 } ?? false
        })
        // Positive = toward the rider's right: inward on the left paddle, outward on the right one.
        let directions: [(RideInput, Int, Int)] = [
            (.leftPaddleIn, 0, 1), (.leftPaddleOut, 0, -1), (.rightPaddleIn, 1, -1), (.rightPaddleOut, 1, 1)
        ]
        for (input, slot, sign) in directions {
            let value = (frame.slots[slot] ?? 0) * sign
            if value >= Self.pressThreshold {
                paddles.insert(input)
            } else if value < Self.releaseThreshold {
                paddles.remove(input)
            }
        }
        pressed.formUnion(paddles)
        return pressed
    }

    mutating func reset() {
        paddles.removeAll()
    }
}

/// One shortcut per press. Without a hold assigned, the tap fires on press; with one, the tap fires
/// on a release before the threshold and the hold fires at the threshold.
struct RideGestureTracker {
    private(set) var held: Set<RideInput> = []
    private var pending: [RideInput: TimeInterval] = [:]
    private(set) var holdDuration: TimeInterval?

    mutating func configure(holdDuration: TimeInterval?) {
        self.holdDuration = holdDuration
        pending.removeAll()
    }

    var deadline: TimeInterval? {
        guard let duration = holdDuration, let start = pending.values.min() else { return nil }
        return start + duration
    }

    mutating func update(_ pressed: Set<RideInput>, at now: TimeInterval,
                         hasHold: (RideInput) -> Bool) -> [RideGesture] {
        var gestures = advance(to: now)
        for input in RideInput.allCases where held.contains(input) && !pressed.contains(input) {
            if pending.removeValue(forKey: input) != nil {
                gestures.append(RideGesture(input: input, hold: false))
            }
        }
        for input in RideInput.allCases where pressed.contains(input) && !held.contains(input) {
            if holdDuration != nil, input.allowsHold, hasHold(input) {
                pending[input] = now
            } else {
                gestures.append(RideGesture(input: input, hold: false))
            }
        }
        held = pressed
        return gestures
    }

    mutating func advance(to now: TimeInterval) -> [RideGesture] {
        guard let duration = holdDuration else { return [] }
        var gestures: [RideGesture] = []
        for input in RideInput.allCases {
            if let start = pending[input], now - start >= duration {
                pending[input] = nil
                gestures.append(RideGesture(input: input, hold: true))
            }
        }
        return gestures
    }

    /// Drops the presses waiting for a hold; held inputs fire nothing more until pressed again.
    mutating func cancelPending() {
        pending.removeAll()
    }

    mutating func reset() {
        pending.removeAll()
        held.removeAll()
    }
}
