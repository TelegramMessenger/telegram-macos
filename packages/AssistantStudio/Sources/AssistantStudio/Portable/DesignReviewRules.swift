import Foundation
import TelegramRust

public struct LoomDesignFinding: Equatable {
    public enum Severity: String {
        case error, warning, info
    }

    public var rule: String
    public var severity: Severity
    public var line: Int
    public var code: String
    public var problem: String
    public var fix: String
    public var guide: String

    public var json: [String: Any] {
        ["rule": rule, "severity": severity.rawValue, "line": line, "code": code, "problem": problem, "fix": fix, "guide": guide]
    }
}

public enum LoomDesignReview {
    public static let rules: [(id: String, checks: String)] = [
        ("row-animation", "`.animation` on a view inside a list loop (rows lag behind the list)"),
        ("stretched-mask", "a masked icon whose box is stretched by `fillWidth`, `fillHeight` or a frame on the masked view"),
        ("ad-hoc-color", "hex or RGB colours instead of theme tokens"),
        ("missing-states", "a list fed by a source with no empty or loading state"),
        ("bounce", "scale keyframes that bump a number or badge instead of `.counter()`"),
        ("untokenized-spacing", "literal 20/14/34/40 where pageInset, rowInset, headerInset, sectionGap, listRowHeight or cardCornerRadius fits"),
        ("off-scale-spacing", "stack spacing outside 4 · 6 · 8 · 10 · 12 · 14 · 16 · 20 · 30"),
        ("nested-card", "a Card inside a Card"),
        ("slow-motion", "animation durations over 0.35 s for UI feedback"),
        ("literal-text", "user-visible text that is not l10n")
    ]

    public static func findings(_ source: String, limit: Int = 60) -> [LoomDesignFinding] {
        guard limit > 0 else { return [] }
        let utf8 = Array(source.utf8)
        guard let output = telegram_design_review(UInt64(limit), utf8, utf8.count).bytes, !output.isEmpty else {
            return []
        }
        var cursor = 0
        guard let count = readUInt32(output, &cursor) else { return [] }
        var out: [LoomDesignFinding] = []
        out.reserveCapacity(count)
        for _ in 0 ..< count {
            guard cursor < output.count else { break }
            let severityByte = output[cursor]
            cursor += 1
            let severity: LoomDesignFinding.Severity = severityByte == 0 ? .error : severityByte == 1 ? .warning : .info
            guard let line = readUInt32(output, &cursor),
                  let rule = readString(output, &cursor),
                  let code = readString(output, &cursor),
                  let problem = readString(output, &cursor),
                  let fix = readString(output, &cursor),
                  let guide = readString(output, &cursor) else { break }
            out.append(LoomDesignFinding(rule: rule, severity: severity, line: line, code: code, problem: problem, fix: fix, guide: guide))
        }
        return out
    }

    private static func readUInt32(_ bytes: [UInt8], _ cursor: inout Int) -> Int? {
        guard cursor + 4 <= bytes.count else { return nil }
        let value = UInt32(bytes[cursor]) | (UInt32(bytes[cursor + 1]) << 8) | (UInt32(bytes[cursor + 2]) << 16) | (UInt32(bytes[cursor + 3]) << 24)
        cursor += 4
        return Int(value)
    }

    private static func readString(_ bytes: [UInt8], _ cursor: inout Int) -> String? {
        guard let length = readUInt32(bytes, &cursor), cursor + length <= bytes.count else { return nil }
        let value = String(decoding: bytes[cursor ..< cursor + length], as: UTF8.self)
        cursor += length
        return value
    }
}
