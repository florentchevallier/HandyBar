// Battery history: one CSV line per battery event, to follow the real battery life over weeks.
// The levels are written as the controller sends them, wrong readings included (see docs/protocol.md).
// Checked by `handybar --self-test`.

import Foundation

enum BatteryEvent: String {
    case connected                              // first level after a connection
    case level                                  // the level changed
    case disconnected                           // last known level
    case batteryChanged = "battery_changed"     // recorded by the user, no level

    /// Event for a level just received, from the previous level of the same connection.
    static func reading(after previous: Int?) -> BatteryEvent {
        previous == nil ? .connected : .level
    }
}

struct BatteryRecord {
    var date: Date
    let controller: String
    let id: UUID
    var side: String?       // Ride only: the connected side, whose level it is
    var event: BatteryEvent
    var level: Int?

    static let header = "date,controller,id,side,event,level"

    /// Local time with its UTC offset, for example 2026-12-16T11:51:29+01:00.
    func csvLine(timeZone: TimeZone = .current) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        let fields = [formatter.string(from: date), controller, id.uuidString, side ?? "",
                      event.rawValue, level.map { String($0) } ?? ""]
        return fields.map(Self.escaped).joined(separator: ",")
    }

    private static func escaped(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

struct BatteryLog {
    let file: URL

    static var standard: BatteryLog {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return BatteryLog(file: support.appendingPathComponent("HandyBar/battery-history.csv"))
    }

    /// Creates the file with its header line when there is none yet.
    func createIfNeeded() throws {
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((BatteryRecord.header + "\n").utf8).write(to: file)
    }

    func append(_ record: BatteryRecord) throws {
        try createIfNeeded()
        let handle = try FileHandle(forUpdating: file)
        defer { try? handle.close() }
        var text = record.csvLine() + "\n"
        let end = try handle.seekToEnd()
        if end == 0 {
            text = BatteryRecord.header + "\n" + text
        } else {
            // A file edited by hand may have lost its last line break.
            try handle.seek(toOffset: end - 1)
            let last = try handle.read(upToCount: 1)
            if last != Data([0x0A]) { text = "\n" + text }
        }
        try handle.write(contentsOf: Data(text.utf8))
    }
}
