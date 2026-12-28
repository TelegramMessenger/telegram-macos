import Foundation
import TelegramRust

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
        let (input, bases, keys, screens) = scanSources([source], vocabulary: vocabulary)
        guard let screen = screens.first else { return [] }
        return screen.map { item in
            let key = keys[item.key]
            let line = String(decoding: input[bases[0] + item.start ..< bases[0] + item.end], as: UTF8.self)
            return Use(key: key, line: item.line, text: clip(line, around: needle(for: key)), count: item.count)
        }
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

    public static func build(target: String, screens: [(id: String, source: String)], vocabulary: LoomScreenExampleVocabulary, shown: Int = shownPerTarget) -> LoomScreenExampleFile {
        var file = LoomScreenExampleFile(target: target), lineIndex: [String: Int] = [:]
        let sorted = screens.sorted { $0.id < $1.id }
        let (input, bases, keys, found) = scanSources(sorted.map(\.source), vocabulary: vocabulary)
        var screenCounts = [Int](repeating: 0, count: keys.count)
        for uses in found { for item in uses { screenCounts[item.key] += 1 } }
        for (offset, screen) in sorted.enumerated() {
            file.screens.append(screen.id)
            for item in found[offset] {
                let key = keys[item.key]
                guard !key.hasPrefix("on ") || screenCounts[item.key] != 1 else { continue }
                if (file.uses[key]?.shown.count ?? 0) < shown {
                    let raw = String(decoding: input[bases[offset] + item.start ..< bases[offset] + item.end], as: UTF8.self)
                    let text = clip(raw, around: needle(for: key))
                    let index = lineIndex[text] ?? file.lines.count
                    if index == file.lines.count { lineIndex[text] = index; file.lines.append(text) }
                    file.uses[key, default: .init()].shown.append([offset, item.line, index, item.count])
                } else {
                    file.uses[key, default: .init()].more.append(offset)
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

    private struct RawUse { let key, line, start, end, count: Int }

    private static func scanSources(_ sources: [String], vocabulary: LoomScreenExampleVocabulary) -> ([UInt8], [Int], [String], [[RawUse]]) {
        var input: [UInt8] = [], bases: [Int] = []
        ScanWire.appendUInt32(UInt32(vocabulary.components.count), to: &input)
        for item in vocabulary.components { ScanWire.appendString(item, to: &input) }
        ScanWire.appendUInt32(UInt32(vocabulary.libraries.count), to: &input)
        for item in vocabulary.libraries { ScanWire.appendString(item, to: &input) }
        ScanWire.appendUInt32(UInt32(sources.count), to: &input)
        bases.reserveCapacity(sources.count)
        for source in sources {
            let utf8 = source.utf8
            ScanWire.appendUInt32(UInt32(utf8.count), to: &input)
            bases.append(input.count)
            input.append(contentsOf: utf8)
        }
        var cursor = 0
        guard let output = telegram_screen_examples_scan(0, input, input.count).bytes,
              let keyCount = ScanWire.readUInt32(output, &cursor) else {
            return (input, bases, [], Array(repeating: [], count: sources.count))
        }
        var keys: [String] = []
        keys.reserveCapacity(keyCount)
        for _ in 0 ..< keyCount {
            guard let key = ScanWire.readString(output, &cursor) else { break }
            keys.append(key)
        }
        guard let screenCount = ScanWire.readUInt32(output, &cursor) else {
            return (input, bases, keys, Array(repeating: [], count: sources.count))
        }
        var screens: [[RawUse]] = []
        screens.reserveCapacity(screenCount)
        for _ in 0 ..< screenCount {
            guard let useCount = ScanWire.readUInt32(output, &cursor) else { break }
            var uses: [RawUse] = []
            uses.reserveCapacity(useCount)
            for _ in 0 ..< useCount {
                guard let key = ScanWire.readUInt32(output, &cursor), let line = ScanWire.readUInt32(output, &cursor),
                      let start = ScanWire.readUInt32(output, &cursor), let end = ScanWire.readUInt32(output, &cursor),
                      let count = ScanWire.readUInt32(output, &cursor) else { break }
                uses.append(RawUse(key: key, line: line, start: start, end: end, count: count))
            }
            screens.append(uses)
        }
        return (input, bases, keys, screens)
    }
}

private enum ScanWire {
    static func appendUInt32(_ value: UInt32, to out: inout [UInt8]) {
        for shift in [0, 8, 16, 24] as [UInt32] { out.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }

    static func appendString(_ string: String, to out: inout [UInt8]) {
        appendUInt32(UInt32(string.utf8.count), to: &out)
        out.append(contentsOf: string.utf8)
    }

    static func readUInt32(_ bytes: [UInt8], _ cursor: inout Int) -> Int? {
        guard cursor + 4 <= bytes.count else { return nil }
        defer { cursor += 4 }
        return (0 ..< 4).reduce(0) { $0 | Int(bytes[cursor + $1]) << (8 * $1) }
    }

    static func readString(_ bytes: [UInt8], _ cursor: inout Int) -> String? {
        guard let length = readUInt32(bytes, &cursor), cursor + length <= bytes.count else { return nil }
        defer { cursor += length }
        return String(decoding: bytes[cursor ..< cursor + length], as: UTF8.self)
    }
}
