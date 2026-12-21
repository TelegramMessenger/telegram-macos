import Foundation

public final class LoomScreenExampleIndex {
    public struct Example: Equatable {
        public var screen: String
        public var target: String
        public var line: Int
        public var text: String
        public var uses: Int
        public var key: String
    }

    public struct Result {
        public var query: String
        public var keys: [String]
        public var examples: [Example]
        public var otherScreens: [String]
        public var screenCount: Int
        public var suggestions: [String]

        public var json: [String: Any] {
            var out: [String: Any] = [
                "query": query,
                "matched": keys,
                "screens": screenCount,
                "examples": examples.map { ["screen": $0.screen, "package": $0.target, "line": $0.line, "code": $0.text, "uses": $0.uses, "symbol": $0.key] as [String: Any] }
            ]
            if !otherScreens.isEmpty { out["alsoUsedIn"] = otherScreens }
            if !suggestions.isEmpty { out["didYouMean"] = suggestions }
            if examples.isEmpty {
                out["note"] = "No bundled screen uses \(query). Pass a component (EmptyState), a modifier (.counter()), a library function (navigate.chat), a handler (on loadMore) or a modifier with its first string argument (transition(\"softGrow\"))."
            } else {
                out["note"] = "Read a whole screen with loom_read_screen(id)."
            }
            return out
        }
    }

    private var examples: [String: [Example]] = [:]
    private var others: [String: [String]] = [:]
    private let lowered: [(lowered: String, key: String)]
    public let screenCount: Int

    public init(_ files: [LoomScreenExampleFile]) {
        screenCount = files.reduce(0) { $0 + $1.screens.count }
        for file in files {
            for (key, uses) in file.uses {
                for item in uses.shown where item.count == 4 && file.screens.indices.contains(item[0]) && file.lines.indices.contains(item[2]) {
                    examples[key, default: []].append(Example(screen: file.screens[item[0]], target: file.target, line: item[1],
                                                             text: file.lines[item[2]], uses: item[3], key: key))
                }
                for index in uses.more where file.screens.indices.contains(index) {
                    others[key, default: []].append(file.screens[index])
                }
            }
        }
        lowered = Set(examples.keys).union(others.keys).sorted().map { ($0.lowercased(), $0) }
    }

    public var isEmpty: Bool { lowered.isEmpty }
    public var keyCount: Int { lowered.count }
    public static let bundled = LoomScreenExampleIndex(LoomScreenExamples.bundledFiles())

    public func screens(using key: String) -> [String] {
        (examples[key] ?? []).map(\.screen) + (others[key] ?? [])
    }

    private func count(_ key: String) -> Int {
        (examples[key]?.count ?? 0) + (others[key]?.count ?? 0)
    }

    public func keys(for query: String) -> (keys: [String], suggestions: [String]) {
        let (symbol, literal) = Self.parse(query)
        guard !symbol.isEmpty else { return ([], []) }
        var keys = [symbol]
        if !symbol.hasPrefix("."), !symbol.hasPrefix("on ") {
            if symbol.contains(".") {
                if count(symbol) == 0 { keys = lowered.filter { $0.key.hasPrefix(symbol + ".") }.map(\.key) }
            } else if symbol.first?.isUppercase != true {
                keys = ["." + symbol, symbol.prefix(1).uppercased() + symbol.dropFirst(), "on " + symbol]
            }
        }
        keys = keys.filter { count($0) > 0 }
        if let needle = literal?.lowercased() {
            keys = keys.flatMap { key -> [String] in
                let prefix = key.lowercased() + ":"
                return lowered.filter { $0.lowered.hasPrefix(prefix) && $0.lowered.dropFirst(prefix.count).contains(needle) }.map(\.key)
            }
        }
        return (keys, keys.isEmpty ? suggestions(for: symbol) : [])
    }

    private func suggestions(for symbol: String) -> [String] {
        let bare = symbol.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        guard bare.count >= 3 else { return [] }
        let words = Self.words(symbol).filter { $0.count >= 3 }
        let shape = Self.shape(symbol)
        var scored: [(key: String, score: Int)] = []
        for (lower, key) in lowered where !key.contains(":") {
            var score = 0
            if lower.contains(bare) { score += 4 }
            for word in words where lower.contains(word) { score += 1 }
            guard score > 0 else { continue }
            if Self.shape(key) == shape { score += 1 }
            scored.append((key, score * 1000 + min(999, count(key))))
        }
        return scored.sorted { $0.score == $1.score ? $0.key < $1.key : $0.score > $1.score }.prefix(8).map(\.key)
    }

    public func search(_ query: String, limit: Int = 12, others: Int = 40) -> Result {
        let found = keys(for: query)
        var seen = Set<String>()
        let unique = found.keys.flatMap { examples[$0] ?? [] }.filter { seen.insert($0.screen).inserted }
        let shown = Array(unique.sorted {
            $0.text.count == $1.text.count ? $0.screen < $1.screen : $0.text.count < $1.text.count
        }.prefix(max(0, limit)))
        let shownScreens = Set(shown.map(\.screen))
        var matched = Set<String>()
        let additional = found.keys.flatMap(screens).filter { matched.insert($0).inserted && !shownScreens.contains($0) }
        return Result(query: query, keys: found.keys, examples: shown, otherScreens: Array(additional.prefix(max(0, others))),
                      screenCount: matched.count, suggestions: found.suggestions)
    }

    static func words(_ symbol: String) -> [String] {
        symbol.replacingOccurrences(of: #"(?<=[^\p{Lu}])(?=\p{Lu})"#, with: " ", options: .regularExpression)
            .split { " ._".contains($0) }.map { $0.lowercased() }
    }

    static func shape(_ key: String) -> Int {
        if key.hasPrefix(".") { return 0 }
        if key.hasPrefix("on ") { return 1 }
        return key.first?.isUppercase == true ? 2 : 3
    }

    static func parse(_ raw: String) -> (symbol: String, literal: String?) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
        var literal: String?
        if let open = text.firstIndex(of: "(") {
            let rest = text[text.index(after: open)...].trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix("\"") {
                let body = rest.dropFirst().prefix { $0 != "\"" }
                if !body.isEmpty { literal = String(body) }
            }
            text = String(text[..<open])
        }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " {}()"))
        if text.hasPrefix("on ") {
            return ("on " + text.dropFirst(3).trimmingCharacters(in: .whitespaces), literal)
        }
        if literal != nil, !text.hasPrefix("."), !text.contains("."), let first = text.first, first.isLowercase {
            text = "." + text
        }
        return (text, literal)
    }
}
