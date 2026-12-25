import Foundation

public struct LoomScreenExampleFile: Codable, Equatable {
    public struct Uses: Codable, Equatable {
        public var shown: [[Int]]
        private var others: [Int]?
        public var more: [Int] {
            get { others ?? [] }
            set { others = newValue.isEmpty ? nil : newValue }
        }
        private enum CodingKeys: String, CodingKey { case shown = "s", others = "m" }

        public init(shown: [[Int]] = [], more: [Int] = []) {
            self.shown = shown
            self.more = more
        }
    }

    public static let fileName = "screen-examples.json"
    public static let currentVersion = 2

    public var version = currentVersion
    public var target: String
    public var screens: [String] = []
    public var lines: [String] = []
    public var uses: [String: Uses] = [:]
}

public struct LoomScreenExampleVocabulary {
    public var components: Set<String>
    var libraries: Set<String>

    public init(components: Set<String>, libraries: Set<String>) {
        self.components = components
        self.libraries = libraries
    }

    public static func preludeComponents(_ prelude: String) -> Set<String> {
        let declarations = try! NSRegularExpression(pattern: #"(?m)^[ \t]*component ([A-Z][a-zA-Z0-9_]*)"#)
        let text = prelude as NSString
        return Set(declarations.matches(in: prelude, range: NSRange(location: 0, length: text.length)).map { text.substring(with: $0.range(at: 1)) })
    }
}

public enum LoomScreenExamples {
    public static let literalKeys: Set<String> = [".transition", ".contentTransition", ".animation", ".mask", ".backdrop", ".glass"]
    public static let shownPerTarget = 1
    public static let lineWidth = 110

    public struct Use: Equatable {
        public var key: String
        public var line: Int
        public var text: String
        public var count: Int
    }

    public static func isScreenSource(_ name: String) -> Bool {
        name.hasSuffix(".loom") && !name.hasSuffix(".test.loom") && !name.hasSuffix(".mock.loom")
    }

    public static func uses(in source: String, vocabulary: LoomScreenExampleVocabulary) -> [Use] {
        var found: [String: Use] = [:]
        var order: [String] = []
        for (offset, line) in source.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("//") else { continue }
            for key in keys(in: trimmed, vocabulary: vocabulary) {
                if found[key] == nil { order.append(key) }
                found[key, default: Use(key: key, line: offset + 1, text: clip(trimmed, around: needle(for: key)), count: 0)].count += 1
            }
        }
        return order.compactMap { found[$0] }
    }

    static func clip(_ text: String, around needle: String) -> String {
        let characters = Array(text)
        guard characters.count > lineWidth else { return text }
        let start = text.range(of: needle).map { text.distance(from: text.startIndex, to: $0.lowerBound) } ?? 0
        guard start + needle.count > lineWidth - 1 else { return String(characters.prefix(lineWidth - 1)) + "…" }
        let width = lineWidth - 2
        let from = max(0, min(start - 24, characters.count - width))
        let to = min(characters.count, from + width)
        return (from > 0 ? "…" : "") + String(characters[from..<to]) + (to < characters.count ? "…" : "")
    }

    static func needle(for key: String) -> String {
        if key.hasPrefix("."), let colon = key.firstIndex(of: ":") { return String(key[key.index(after: colon)...]) }
        return key.hasPrefix(".") ? key + "(" : key
    }

    private static let calls: NSRegularExpression = {
        let word = #"[A-Za-z_][A-Za-z_0-9]*"#
        let boundary = #"(?<![A-Za-z_0-9.])"#
        let string = #""(?:[^"\\]|\\.)*(?:"|$)"#
        let handler = #"^on "# + word
        let modifier = #"(?<![A-Za-z_0-9])\.[a-z][A-Za-z_0-9]*(?= *\( *(?:"([^"\\]{1,48})")?)"#
        let component = boundary + #"(?<!component )[A-Z][A-Za-z_0-9]*(?= *[({])"#
        let path = boundary + word + #"(?:\."# + word + ")+"
        return try! NSRegularExpression(pattern: [string, handler, modifier, component, "(?<=from )" + path, path + #"(?= *\()"#].joined(separator: "|"))
    }()

    private static func keys(in line: String, vocabulary: LoomScreenExampleVocabulary) -> [String] {
        let text = line as NSString
        var keys: [String] = []
        for match in calls.matches(in: line, range: NSRange(location: 0, length: text.length)) {
            let key = text.substring(with: match.range)
            if key.hasPrefix("\"") { continue }
            if key.hasPrefix(".") {
                keys.append(key)
                let range = match.range(at: 1)
                if literalKeys.contains(key), range.location != NSNotFound {
                    let literal = text.substring(with: range)
                    if literal.utf8.count <= 48 { keys.append(key + ":" + literal) }
                }
            } else if key.hasPrefix("on ") || vocabulary.components.contains(key) {
                keys.append(key)
            } else if let dot = key.firstIndex(of: "."), vocabulary.libraries.contains(String(key[..<dot])) {
                keys.append(key)
            }
        }
        var seen = Set<String>()
        return keys.filter { seen.insert($0).inserted }
    }

    public static func build(target: String, screens: [(id: String, source: String)], vocabulary: LoomScreenExampleVocabulary, shown: Int = shownPerTarget) -> LoomScreenExampleFile {
        var file = LoomScreenExampleFile(target: target)
        var lineIndex: [String: Int] = [:]
        let found = screens.sorted { $0.id < $1.id }.map { (id: $0.id, uses: uses(in: $0.source, vocabulary: vocabulary)) }
        let screenCounts = found.flatMap(\.uses).reduce(into: [:]) { $0[$1.key, default: 0] += 1 }
        for (offset, screen) in found.enumerated() {
            file.screens.append(screen.id)
            for use in screen.uses where !use.key.hasPrefix("on ") || screenCounts[use.key] != 1 {
                if (file.uses[use.key]?.shown.count ?? 0) < shown {
                    let index = lineIndex[use.text] ?? file.lines.count
                    if index == file.lines.count {
                        lineIndex[use.text] = index
                        file.lines.append(use.text)
                    }
                    file.uses[use.key, default: .init()].shown.append([offset, use.line, index, use.count])
                } else {
                    file.uses[use.key, default: .init()].more.append(offset)
                }
            }
        }
        return file
    }

    public static func build(folder: URL, target: String, vocabulary: LoomScreenExampleVocabulary) throws -> LoomScreenExampleFile {
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix(".") && isScreenSource($0) }
        let screens = try names.map { name -> (id: String, source: String) in
            (String(name.dropLast(".loom".count)), LoomTelegramResources.normalized(try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)))
        }
        return build(target: target, screens: screens, vocabulary: vocabulary)
    }

    public static func encode(_ file: LoomScreenExampleFile) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(file)
    }

    public static func decode(_ data: Data) -> LoomScreenExampleFile? {
        guard let file = try? JSONDecoder().decode(LoomScreenExampleFile.self, from: data), file.version == LoomScreenExampleFile.currentVersion else { return nil }
        for entry in file.uses.values {
            guard entry.more.allSatisfy(file.screens.indices.contains),
                  entry.shown.allSatisfy({ $0.count == 4 && file.screens.indices.contains($0[0]) && file.lines.indices.contains($0[2]) }) else { return nil }
        }
        return file
    }

    public static func bundledFiles(in root: URL? = Bundle.main.resourceURL) -> [LoomScreenExampleFile] {
        guard let root, let bundles = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        var out: [LoomScreenExampleFile] = []
        for bundle in bundles.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where bundle.pathExtension == "bundle" {
            let url = bundle.appendingPathComponent("Contents/Resources/Loom/" + LoomScreenExampleFile.fileName)
            guard let data = try? Data(contentsOf: url), data.count <= 4 << 20, let file = decode(data) else { continue }
            out.append(file)
        }
        return out
    }
}
