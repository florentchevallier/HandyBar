// Checks of the pure logic (ClickProtocol.swift), run with `handybar --self-test`.
// No Bluetooth and no keyboard involved.

import Foundation

func runSelfTest() -> Int32 {
    var failures = 0
    var count = 0
    func check(_ ok: Bool, _ label: String) {
        count += 1
        if ok { print("ok    \(label)") } else { failures += 1; print("FAIL  \(label)") }
    }

    // Field decoding
    check(clickFields([0x37, 0x08, 0x01, 0x10, 0x01]) == [1: 1, 2: 1], "fields of a rest message")
    check(clickFields([0x19, 0x10, 0xac, 0x02]) == [2: 300], "multi-byte integer (300)")
    check(clickFields([0x37, 0x0a, 0x01]) == nil, "non-integer field refused")
    check(clickFields([0x37, 0x08]) == nil, "missing value refused")
    check(clickFields([0x37, 0x08, 0x81]) == nil, "cut integer refused")
    check(clickFields([0x37]) == [:], "type byte alone: no fields")

    // Messages
    check(parseClick([0x37, 0x08, 0x01, 0x10, 0x01]) == .buttons(plus: false, minus: false), "both buttons at rest")
    check(parseClick([0x37, 0x08, 0x00, 0x10, 0x01]) == .buttons(plus: true, minus: false), "+ pressed")
    check(parseClick([0x37, 0x08, 0x01, 0x10, 0x00]) == .buttons(plus: false, minus: true), "− pressed")
    check(parseClick([0x37, 0x08, 0x00, 0x10, 0x00]) == .buttons(plus: true, minus: true), "both pressed")
    check(parseClick([0x19, 0x10, 0x5a]) == .battery(90), "battery 90 %")
    check(parseClick([0x37, 0x08, 0x01]) == .other, "button message without field 2 ignored")
    check(parseClick([0x37]) == .other, "single byte ignored")
    check(parseClick([]) == .other, "empty message ignored")
    check(parseClick([0x42, 0x08, 0x01]) == .other, "unknown type ignored")

    // Press / release tracking
    var t = ButtonTracker()
    check(t.update(plus: true, minus: false) == [], "first state sets the reference only")
    check(t.update(plus: true, minus: false) == [], "held: no new event")
    check(t.update(plus: false, minus: false) == [.released(.plus)], "+ released")
    check(t.update(plus: true, minus: false) == [.pressed(.plus)], "+ pressed")
    check(t.anyPressed, "a button is down")
    check(t.update(plus: false, minus: true) == [.released(.plus), .pressed(.minus)], "+ released and − pressed together")
    check(t.update(plus: true, minus: true) == [.pressed(.plus)], "+ pressed while − held")
    t.reset()
    check(!t.anyPressed, "reset: nothing pressed")
    check(t.update(plus: false, minus: false) == [], "after reset: reference only")
    check(t.update(plus: false, minus: true) == [.pressed(.minus)], "after reset: − pressed")

    print(failures == 0 ? "All \(count) checks passed." : "\(failures) of \(count) checks FAILED.")
    return failures == 0 ? 0 : 1
}
