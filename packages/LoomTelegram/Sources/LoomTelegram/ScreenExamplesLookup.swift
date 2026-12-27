import Foundation
import TelegramRust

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

    private let handle: UInt64?
    private let files: [LoomScreenExampleFile]
    public let screenCount: Int
    public let isEmpty: Bool

    public init(_ files: [LoomScreenExampleFile]) {
        self.files = files
        screenCount = files.reduce(0) { $0 + $1.screens.count }
        var hasAny = false
        var input: [UInt8] = []
        ScreenExamplesWire.put(files.count, &input)
        for file in files {
            ScreenExamplesWire.put(file.screens.count, &input)
            for screen in file.screens { ScreenExamplesWire.put(screen, &input) }
            ScreenExamplesWire.put(file.lines.count, &input)
            for line in file.lines { ScreenExamplesWire.put(line.count, &input) }
            ScreenExamplesWire.put(file.uses.count, &input)
            for (key, uses) in file.uses {
                ScreenExamplesWire.put(key, &input)
                let shown = uses.shown.filter { $0.count == 4 }
                ScreenExamplesWire.put(shown.count, &input)
                for item in shown {
                    if file.screens.indices.contains(item[0]) && file.lines.indices.contains(item[2]) { hasAny = true }
                    for value in item { ScreenExamplesWire.put(value, &input) }
                }
                ScreenExamplesWire.put(uses.more.count, &input)
                for index in uses.more {
                    if file.screens.indices.contains(index) { hasAny = true }
                    ScreenExamplesWire.put(index, &input)
                }
            }
        }
        isEmpty = !hasAny
        handle = telegram_screen_examples_index_new(0, input, input.count).object
    }

    deinit { if let handle { _ = loom_bridge_free(handle) } }

    public static let bundled = LoomScreenExampleIndex(LoomScreenExamples.bundledFiles())

    public func screens(using key: String) -> [String] {
        guard let handle, !key.isEmpty else { return [] }
        let input = Array(key.utf8)
        guard let raw = telegram_screen_examples_index_screens(handle, input, input.count).bytes else { return [] }
        var reader = ScreenExamplesWire.Reader(bytes: raw)
        return reader.strings() ?? []
    }

    public func keys(for query: String) -> (keys: [String], suggestions: [String]) {
        guard let handle, !query.isEmpty else { return ([], []) }
        let input = Array(query.utf8)
        guard let raw = telegram_screen_examples_index_keys(handle, input, input.count).bytes else { return ([], []) }
        var reader = ScreenExamplesWire.Reader(bytes: raw)
        return (reader.strings() ?? [], reader.strings() ?? [])
    }

    public func search(_ query: String, limit: Int = 12, others: Int = 40) -> Result {
        guard let handle else { return Result(query: query, keys: [], examples: [], otherScreens: [], screenCount: 0, suggestions: []) }
        var input: [UInt8] = []
        ScreenExamplesWire.put(max(0, limit), &input)
        ScreenExamplesWire.put(max(0, others), &input)
        input += query.utf8
        guard let raw = telegram_screen_examples_index_search(handle, input, input.count).bytes else {
            return Result(query: query, keys: [], examples: [], otherScreens: [], screenCount: 0, suggestions: [])
        }
        var reader = ScreenExamplesWire.Reader(bytes: raw)
        guard let keys = reader.strings(), let exampleCount = reader.i32() else {
            return Result(query: query, keys: [], examples: [], otherScreens: [], screenCount: 0, suggestions: [])
        }
        let examples: [Example] = (0 ..< exampleCount).compactMap { _ in
            guard let screen = reader.string(), let file = reader.i32(), let lineIndex = reader.i32(),
                  let line = reader.i32(), let uses = reader.i32(), let key = reader.string(),
                  files.indices.contains(file), files[file].lines.indices.contains(lineIndex) else { return nil }
            return Example(screen: screen, target: files[file].target, line: line, text: files[file].lines[lineIndex], uses: uses, key: key)
        }
        return Result(query: query, keys: keys, examples: examples, otherScreens: reader.strings() ?? [], screenCount: reader.i32() ?? 0, suggestions: reader.strings() ?? [])
    }
}
