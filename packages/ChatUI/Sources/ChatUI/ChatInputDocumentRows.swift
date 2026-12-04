import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import InputTextView
import LoomCore
import LoomUI

enum ChatInputDocumentRows {
    static func seed(_ row: Value, at start: NSRect, clipFrom current: Value? = nil) -> Value? {
        guard case let .record(record) = row else { return nil }
        var fields: [String: Value] = [:]
        for key in record.keys {
            fields[key] = record[key] ?? .null
        }
        if case let .record(previous)? = current, previous["cl"] == .bool(true), record["cl"] == .bool(true) {
            for key in ["cx", "cy", "cw", "ch", "cr"] {
                fields[key] = previous[key] ?? fields[key]
            }
        }
        fields["x"] = .double(Double(start.minX))
        fields["y"] = .double(Double(start.minY))
        fields["w"] = .double(Double(start.width))
        fields["h"] = .double(Double(start.height))
        fields["d"] = .double(0)
        fields["o0"] = nil
        return .record(LoomRecord(fields))
    }

    static func settled(_ row: Value) -> Value {
        guard case let .record(record) = row, record["o0"] != nil else { return row }
        var fields: [String: Value] = [:]
        for key in record.keys where key != "o0" {
            fields[key] = record[key] ?? .null
        }
        return .record(LoomRecord(fields))
    }

    static func appearing(_ row: Value) -> Value? {
        guard case let .record(record) = row, let start = record["o0"] else { return nil }
        var fields: [String: Value] = [:]
        for key in record.keys where key != "o0" {
            fields[key] = record[key] ?? .null
        }
        fields["o"] = start
        fields["od"] = .double(0)
        return .record(LoomRecord(fields))
    }

    static func updates(_ keys: [String], next: [String: Value], current: inout [String: Value]) -> [LoomListOp] {
        var ops: [LoomListOp] = []
        for key in keys {
            let row = settled(next[key] ?? .null)
            guard current[key] != row else { continue }
            current[key] = row
            ops.append(.update(key: .string(key), record: row))
        }
        return ops
    }

    static func ordered(roles placementOrder: [String], parts registered: [ChatInputDocumentPart]) -> [ChatInputDocumentPart] {
        placementOrder.flatMap { role in
            registered.filter { $0.attached && $0.role == role && $0.kind != "glass" }
        }
    }

    struct Composed {
        var order: [String] = []
        var rows: [String: Value] = [:]
        var seeds: [String: Value] = [:]
        var entering: [String: Value] = [:]
        var changed: Set<String> = []
    }

    static func compose(parts: [ChatInputDocumentPart], current: [String: Value], placements: [String: ChatInputDocumentPlacement], overhang: CGFloat, enteringRoles: Set<String>, animated: Bool, row: (ChatInputDocumentPart) -> (value: Value, changed: Bool)?) -> Composed {
        var result = Composed()
        func add(_ key: String, _ value: Value) {
            guard result.rows[key] == nil else { return }
            result.order.append(key)
            result.rows[key] = value
        }
        parts.forEach { part in
            guard result.rows[part.key] == nil, let row = row(part) else { return }
            add(part.key, row.value)
            if row.changed { result.changed.insert(part.key) }
            guard let role = part.role, role != "send", let start = placements[role]?.start,
                  let seed = seed(row.value, at: start.offsetBy(dx: 0, dy: overhang), clipFrom: current[part.key]) else { return }
            if current[part.key] != nil {
                result.seeds[part.key] = seed
            } else if animated, enteringRoles.contains(role) {
                result.entering[part.key] = seed
            }
        }
        return result
    }
}
