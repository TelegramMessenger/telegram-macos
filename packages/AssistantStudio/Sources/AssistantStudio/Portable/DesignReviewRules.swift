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
        guard limit > 0, !source.isEmpty else { return [] }
        let input = Array(source.utf8)
        guard let bytes = telegram_design_review(UInt64(limit), input, input.count).bytes else { return [] }
        var offset = 0
        func readU32() -> Int? {
            guard offset + 4 <= bytes.count else { return nil }
            let value = UInt32(bytes[offset])
                | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16)
                | (UInt32(bytes[offset + 3]) << 24)
            offset += 4
            return Int(value)
        }
        func readString() -> String? {
            guard let count = readU32(), count >= 0, offset + count <= bytes.count else { return nil }
            let slice = bytes[offset ..< offset + count]
            offset += count
            return String(decoding: slice, as: UTF8.self)
        }
        guard let count = readU32() else { return [] }
        var out: [LoomDesignFinding] = []
        out.reserveCapacity(count)
        for _ in 0 ..< count {
            guard offset < bytes.count else { return out }
            let rawSeverity = bytes[offset]
            offset += 1
            let severity: LoomDesignFinding.Severity = rawSeverity == 0 ? .error : (rawSeverity == 1 ? .warning : .info)
            guard let line = readU32(),
                  let rule = readString(),
                  let code = readString(),
                  let problem = readString(),
                  let fix = readString(),
                  let guide = readString() else { return out }
            out.append(LoomDesignFinding(rule: rule, severity: severity, line: line, code: code, problem: problem, fix: fix, guide: guide))
        }
        return out
    }
}
