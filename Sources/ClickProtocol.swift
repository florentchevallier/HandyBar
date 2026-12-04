// Zwift Click protocol: decoding of the notifications and tracking of the two buttons.
// Pure logic, no Bluetooth: compiled into handybar and checked by `handybar --self-test`.
// From the 2026-10-26 test on a Click
// (hardware A.0, firmware 1.1.0):
// - after "RideOn" is written to characteristic 00000003, characteristic 00000002 sends
//   about 9 messages per second "37 08 a 10 b": a = button "+", b = button "−",
//   1 at rest and 0 while pressed;
// - "19 10 xx": battery level in %.
// The format comes from unofficial projects and from that test, not from Zwift documentation.

import Foundation

let clickService = "00000001-19CA-4651-86E5-FA29DCDD09D1"
let clickNotify = "00000002-19CA-4651-86E5-FA29DCDD09D1"
let clickWrite = "00000003-19CA-4651-86E5-FA29DCDD09D1"
let rideOn: [UInt8] = [0x52, 0x69, 0x64, 0x65, 0x4f, 0x6e]   // "RideOn" in ASCII

enum ClickButton: String {
    case plus = "+"
    case minus = "−"
}

enum ClickMessage: Equatable {
    case buttons(plus: Bool, minus: Bool)   // true = pressed
    case battery(Int)
    case other
}

enum ButtonEvent: Equatable {
    case pressed(ClickButton)
    case released(ClickButton)
}

/// Fields of a Click message: one type byte, then "field number + integer" pairs
/// (protobuf encoding with simple integers). Returns nil for anything else.
func clickFields(_ o: [UInt8]) -> [Int: Int]? {
    var result: [Int: Int] = [:]
    var i = 1
    while i < o.count {
        let key = Int(o[i]); i += 1
        if key & 7 != 0 { return nil }          // only simple integers (wire type 0) are read
        var value = 0
        var shift = 0
        while true {
            if i >= o.count || shift > 56 { return nil }
            let b = Int(o[i]); i += 1
            value |= (b & 0x7f) << shift
            shift += 7
            if b & 0x80 == 0 { break }
        }
        result[key >> 3] = value
    }
    return result
}

func parseClick(_ o: [UInt8]) -> ClickMessage {
    guard o.count > 1, let f = clickFields(o) else { return .other }
    if o[0] == 0x37, let a = f[1], let b = f[2] { return .buttons(plus: a == 0, minus: b == 0) }
    if o[0] == 0x19, let level = f[2] { return .battery(level) }
    return .other
}

/// Turns the repeated button states into press / release events.
/// The first state after a (re)connection only sets the reference.
struct ButtonTracker {
    private var previous: (plus: Bool, minus: Bool)? = nil

    var anyPressed: Bool { previous.map { $0.plus || $0.minus } ?? false }

    mutating func reset() { previous = nil }

    mutating func update(plus: Bool, minus: Bool) -> [ButtonEvent] {
        defer { previous = (plus: plus, minus: minus) }
        guard let p = previous else { return [] }
        var events: [ButtonEvent] = []
        if plus && !p.plus { events.append(.pressed(.plus)) }
        if !plus && p.plus { events.append(.released(.plus)) }
        if minus && !p.minus { events.append(.pressed(.minus)) }
        if !minus && p.minus { events.append(.released(.minus)) }
        return events
    }
}
