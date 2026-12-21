import Foundation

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

    static let scale: Set<Int> = [0, 4, 6, 8, 10, 12, 14, 16, 20, 30]

    struct Line {
        let number: Int
        let text: String
        let loopDepth: Int
        let cardDepth: Int
    }

    public static func findings(_ source: String, limit: Int = 60) -> [LoomDesignFinding] {
        let lines = annotate(source)
        var out: [LoomDesignFinding] = []
        func add(_ rule: String, _ severity: LoomDesignFinding.Severity, _ line: Line, _ problem: String, _ fix: String, _ guide: String) {
            guard !out.contains(where: { $0.rule == rule && $0.line == line.number }) else { return }
            let code = line.text.count > 140 ? String(line.text.prefix(139)) + "…" : line.text
            out.append(LoomDesignFinding(rule: rule, severity: severity, line: line.number, code: code, problem: problem, fix: fix, guide: guide))
        }
        for line in lines {
            let text = line.text
            if line.loopDepth > 0, text.contains(".animation(") {
                add("row-animation", .error, line,
                    "`.animation` on a view inside a list loop animates every frame change the list makes to the row, so it lags behind its neighbours while scrolling.",
                    "Delete it. Let the host's structural animation move rows; give inserted and removed rows a `.transition(\"|fade/0.1/easeOut\")` and change data inside `withAnimation(0.25) { … }`.",
                    "design/3.4-lists-structural-animation-never-per-row")
            }
            if text.contains("mask(image:"), text.contains("fillWidth()") || text.contains("fillHeight()") || maskThenFrame(text) {
                add("stretched-mask", .error, line,
                    "The masked box is sized by fill or a frame, so the icon stretches to the button size.",
                    "Let an invisible `Image(name).opacity(0)` size the box, mask that box, and frame a wrapper: `ZStack { Image(n).opacity(0) }.background(.text).mask(image: n)` inside the framed button.",
                    "design/5.4-a-tinted-icon-is-stretched-or-huge")
            }
            if let color = adHocColor(text) {
                add("ad-hoc-color", .warning, line,
                    "\(color) is a fixed colour: it won't follow the day and night themes or the accent.",
                    "Use a theme token (`.text`, `.secondary`, `.accent`, `.card`, `.listGray`, …) or a tint such as `color(.accent, 0.12)`.",
                    "design/2.9-avoid")
            }
            if bounces(text) {
                add("bounce", .error, line,
                    "A scale bump on a changing value reads as a bounce; the owner removed it explicitly.",
                    "Remove the keyframes and roll the digits: `Text(\"\\(count)\").counter()`.",
                    "design/5.5-a-number-bounces-when-it-changes")
            }
            for (literal, token, role) in tokenHits(text) {
                add("untokenized-spacing", .info, line,
                    "\(literal) plays the role of `\(token)` (\(role)).",
                    "Use `\(token)` so a change to the shared constant restyles this screen too.",
                    "design/2.1-tokens")
            }
            if let value = offScaleSpacing(text) {
                add("off-scale-spacing", .info, line,
                    "spacing \(value) is off the spacing scale.",
                    "Use one of 4, 6, 8, 10, 12, 14, 16, 20 or 30 between blocks; small values belong inside a component.",
                    "design/2.2-spacing-scale")
            }
            if line.cardDepth > 1, text.contains("Card {") || text.contains("Card(") {
                add("nested-card", .warning, line,
                    "A card inside a card.",
                    "Keep one card level; separate rows with `RowSeparator` instead.",
                    "design/2.3-cards-and-lists")
            }
            if let duration = slowDuration(text) {
                add("slow-motion", .warning, line,
                    "A \(duration) s animation is slow for UI feedback.",
                    "Use 0.2–0.35 s with easeOut for responses.",
                    "design/3.1-durations")
            }
            if let literal = literalText(text) {
                add("literal-text", .info, line,
                    "\"\(literal)\" is shown as typed, in every language.",
                    "Add a key to Localizable.strings and use `l10n(\"Key\")`.",
                    "design/7-self-review-checklist")
            }
        }
        if let missing = missingStates(lines) { out.append(missing) }
        out.sort { lhs, rhs in
            let order: [LoomDesignFinding.Severity: Int] = [.error: 0, .warning: 1, .info: 2]
            return order[lhs.severity] == order[rhs.severity] ? lhs.line < rhs.line : order[lhs.severity]! < order[rhs.severity]!
        }
        return Array(out.prefix(limit))
    }

    static func annotate(_ source: String) -> [Line] {
        var out: [Line] = []
        var depth = 0
        var loops: [Int] = []
        var cards: [Int] = []
        var number = 0
        for raw in source.split(separator: "\n", omittingEmptySubsequences: false) {
            number += 1
            let text = raw.trimmingCharacters(in: .whitespaces)
            let opensLoop = text.hasPrefix("for ") || text.contains(" for ") && text.contains(" in ")
            let opensCard = text.hasPrefix("Card {") || text.hasPrefix("Card(") || text.contains(" Card {")
            var lineLoops = loops.count
            var lineCards = cards.count
            if opensLoop { lineLoops += 1 }
            if opensCard { lineCards += 1 }
            out.append(Line(number: number, text: text, loopDepth: lineLoops, cardDepth: lineCards))
            var inString = false
            var previous: Character = " "
            for character in text {
                if character == "\"" && previous != "\\" { inString.toggle() }
                previous = character
                guard !inString else { continue }
                if character == "{" {
                    depth += 1
                    if opensLoop && loops.count < lineLoops { loops.append(depth) }
                    if opensCard && cards.count < lineCards { cards.append(depth) }
                } else if character == "}" {
                    if loops.last == depth { loops.removeLast() }
                    if cards.last == depth { cards.removeLast() }
                    depth = max(0, depth - 1)
                }
            }
        }
        return out
    }

    static func maskThenFrame(_ text: String) -> Bool {
        guard let mask = text.range(of: ".mask(image:") else { return false }
        return text[mask.upperBound...].contains(".frame(")
    }

    static func adHocColor(_ text: String) -> String? {
        var index = text.startIndex
        while let hash = text[index...].range(of: "\"#") {
            let digits = text[hash.upperBound...].prefix { $0.isHexDigit }
            let after = text.index(hash.upperBound, offsetBy: digits.count)
            if [3, 4, 6, 8].contains(digits.count), after < text.endIndex, text[after] == "\"" { return "#" + digits }
            index = hash.upperBound
        }
        for function in ["rgb(", "rgba(", "hex(", "Color(red:"] where text.contains(function) {
            return function.replacingOccurrences(of: "(", with: "") + "(…)"
        }
        return nil
    }

    static func bounces(_ text: String) -> Bool {
        guard let keyframes = text.range(of: "keyframes(scale:") else { return false }
        let rest = text[keyframes.upperBound...]
        guard let open = rest.firstIndex(of: "["), let close = rest[open...].firstIndex(of: "]") else { return false }
        let values = rest[rest.index(after: open)..<close].split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard values.count >= 3, let first = values.first, let last = values.last else { return false }
        return first == 1 && last == 1 && values.contains { $0 > 1 }
    }

    static func tokenHits(_ text: String) -> [(String, String, String)] {
        var out: [(String, String, String)] = []
        if text.contains("padding(h: 20") || text.contains("margin(h: 20") { out.append(("h: 20", "pageInset", "the page and card side inset")) }
        if text.contains("padding(h: 14") { out.append(("h: 14", "rowInset", "padding inside a row")) }
        if text.contains("leading: 34") { out.append(("leading: 34", "headerInset", "where header and footer text starts")) }
        if text.contains("Spacer().frame(height: 20)") { out.append(("Spacer().frame(height: 20)", "SectionGap()", "the gap between sections")) }
        if text.contains(".background(.card)"), text.contains("cornerRadius(20)") { out.append(("cornerRadius(20)", "cardCornerRadius", "the corner radius of a card")) }
        if text.contains("padding(h: rowInset)"), text.contains("frame(height: 40)") { out.append(("height: 40", "listRowHeight", "the height of a standard row")) }
        return out
    }

    static func offScaleSpacing(_ text: String) -> Int? {
        var index = text.startIndex
        while let range = text[index...].range(of: "spacing: ") {
            let digits = text[range.upperBound...].prefix { $0.isNumber }
            let after = text.index(range.upperBound, offsetBy: digits.count)
            let isWhole = after == text.endIndex || text[after] == "," || text[after] == ")"
            if isWhole, let value = Int(digits), value > 5, !scale.contains(value) { return value }
            index = range.upperBound
        }
        return nil
    }

    static func slowDuration(_ text: String) -> String? {
        for marker in ["animation(duration: ", "withAnimation(", "animation("] {
            guard let range = text.range(of: marker) else { continue }
            let number = text[range.upperBound...].prefix { $0.isNumber || $0 == "." }
            if let value = Double(number), value > 0.35, value < 10 { return String(number) }
        }
        return nil
    }

    static func literalText(_ text: String) -> String? {
        guard let range = text.range(of: "Text(\"") else { return nil }
        let body = text[range.upperBound...].prefix { $0 != "\"" }
        guard body.count >= 4, !body.contains("\\("), body.contains(" "), body.contains(where: { $0.isLetter }) else { return nil }
        return String(body)
    }

    static func missingStates(_ lines: [Line]) -> LoomDesignFinding? {
        let fed = lines.contains { $0.text.hasPrefix("state ") && $0.text.contains(" from ") }
        guard fed, let loop = lines.first(where: { $0.text.hasPrefix("for ") }) else { return nil }
        let handled = ["EmptyState", "LoadingState", "Spinner(", "LoadingRow", "RowLoading", "Skeleton", "isEmpty", ") == 0", "loading"]
        guard !lines.contains(where: { line in handled.contains { line.text.contains($0) } }) else { return nil }
        return LoomDesignFinding(rule: "missing-states", severity: .warning, line: loop.number, code: loop.text,
                                 problem: "The list is fed by a source but the screen has no loading or empty state.",
                                 fix: "Show `LoadingState()` until the data is ready and `EmptyState(…)` only when it is ready and empty, in the same box so nothing jumps.",
                                 guide: "design/2.7-empty-loading-and-error-states")
    }

    public struct Render {
        public var theme: String
        public var width, height: Int
        public var png: Data
        public var layout: [[String: Any]] = []
    }

    public static let renderWidths = [380, 720]
    public static let renderThemes = ["Day", "Night"]

    public static func report(id: String, source: String, renders: [Render], renderErrors: [String] = [], mockData: Bool = false) -> [String: Any] {
        let found = findings(source)
        var counts: [String: Int] = [:]
        for finding in found { counts[finding.severity.rawValue, default: 0] += 1 }
        var out: [String: Any] = [
            "id": id,
            "findings": found.map(\.json),
            "counts": counts,
            "rendered": renders.map { ["theme": $0.theme, "width": $0.width, "height": $0.height, "bytes": $0.png.count, "layout": $0.layout] as [String: Any] },
            "checked": rules.map { "\($0.id): \($0.checks)" },
            "notChecked": "Look at the pictures for what rules can't see: optical centring, one radius family, at most one accent-filled element, chrome in the text colour, glass only on floating things, and motion.",
            "data": mockData ? "The screen's own mock scenario (\(id).mock.json or .mock.loom): synthetic data, no account data." : "No account data and no mock scenario, so sources stay at their initial values and lists show their loading or empty state."
        ]
        if !renderErrors.isEmpty { out["renderErrors"] = renderErrors }
        let blank = renders.filter { isBlank($0.png) }.map { "\($0.theme) \($0.width)" }
        if !blank.isEmpty {
            out["blankRenders"] = blank
            out["blankNote"] = mockData
                ? "These renders are one flat colour although a mock scenario was applied: check that its library values match the screen's sources."
                : "These renders are one flat colour: the screen draws nothing until its data loads. Add \(id).mock.json beside the screen with the source values (loom_docs \"testing/mock-files-and-scenarios\") so reviews show real content, and judge the empty and loading states here."
        }
        return out
    }
}
