import Foundation

public struct TestFont {
    let family: String
    var style = "Regular"
    let postScript: String
    let advance: Int
    var format = 12
    public var isExtended = false
    private var glyphs: [Unicode.Scalar: Int] = [:]
    private var ligatures: [(parts: [Int], glyph: Int)] = []
    private var joined: [String: Int] = [:]
    private var count = 1

    public init(family: String, style: String = "Regular", postScript: String, advance: Int, format: Int = 12) {
        (self.family, self.style, self.postScript, self.advance, self.format) = (family, style, postScript, advance, format)
    }

    public mutating func add(_ scalar: Unicode.Scalar, as other: String? = nil) {
        glyphs[scalar] = other.flatMap { joined[$0] } ?? count
        if other == nil { count += 1 }
    }

    public mutating func join(_ sequence: String, as other: String? = nil) {
        let glyph = other.flatMap { joined[$0] } ?? count
        ligatures.append((sequence.unicodeScalars.map { glyphs[$0] ?? 0 }, glyph))
        joined[sequence] = glyph
        if other == nil { count += 1 }
    }

    private static func coverage(_ glyphs: [Int]) -> [Int] { [1, glyphs.count] + glyphs }

    private static func layout(_ feature: String, _ used: [Int], _ lookups: [[Int]]) -> [UInt8] {
        var offsets: [Int] = [], body: [Int] = []
        for lookup in lookups {
            offsets.append(2 + lookups.count * 2 + body.count * 2)
            body += lookup
        }
        return words([1, 0, 0, 10, 22 + used.count * 2, 1]) + Array(feature.utf8) + words([8, 0, used.count] + used + [lookups.count] + offsets + body)
    }

    public static func number(_ value: Int, _ size: Int) -> [UInt8] { (0..<size).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
    public static func words(_ values: [Int]) -> [UInt8] { values.flatMap { number($0, 2) } }
    public static func longs(_ values: [Int]) -> [UInt8] { values.flatMap { number($0, 4) } }

    public static func sfnt(_ tables: [(String, [UInt8])]) -> [UInt8] {
        var header = number(0x10000, 4) + words([tables.count, 0, 0, 0]), body: [UInt8] = []
        for (tag, table) in tables {
            header += Array(tag.utf8) + longs([0, 12 + tables.count * 16 + body.count, table.count])
            body += table
        }
        return header + body
    }

    public static func collectionHeader(count: Int, size: Int) -> [UInt8] {
        Array("ttcf".utf8) + number(0x10000, 4) + number(count, 4) + (0..<count).flatMap { number(20 + $0 * size, 4) }
    }

    public static func moved(_ font: [UInt8], by distance: Int) -> [UInt8] {
        (0..<Int(font[5])).reduce(into: font) { font, record in
            let at = 12 + record * 16 + 8
            font.replaceSubrange(at..<at + 4, with: number(font[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } + distance, 4))
        }
    }

    public func bytes() -> [UInt8] {
        let tables: [(String, [UInt8])] = [
            ("GPOS", Self.layout("dist", [], [])),
            ("GSUB", Self.layout("ccmp", [0], [isExtended ? [7, 0, 1, 8, 1, 4, 0, 8] + Self.ligatures(ligatures, isRanged: true) : [4, 0, 1, 8] + Self.ligatures(ligatures)])),
            ("cmap", characterMap()), ("head", [UInt8](repeating: 0, count: 18) + Self.number(1000, 2) + [UInt8](repeating: 0, count: 34)),
            ("hhea", [UInt8](repeating: 0, count: 34) + Self.number(1, 2)), ("hmtx", Self.words([advance] + [Int](repeating: 0, count: count))),
            ("maxp", Self.number(0x5000, 4) + Self.number(count, 2)), ("name", nameTable()),
        ]
        return Self.sfnt(tables)
    }

    private func nameTable() -> [UInt8] {
        let texts = [(1, family), (2, style), (4, family + " " + style), (6, postScript)].map { ($0.0, Self.words($0.1.utf16.map(Int.init))) }
        var records: [UInt8] = [], storage: [UInt8] = []
        for (id, text) in texts {
            records += Self.words([3, 1, 0x409, id, text.count, storage.count])
            storage += text
        }
        return Self.words([0, texts.count, 6 + records.count]) + records + storage
    }

    private func characterMap() -> [UInt8] {
        let sorted = glyphs.map { (Int($0.key.value), $0.value) }.sorted { $0.0 < $1.0 }
        guard format == 4 else {
            let groups = sorted.flatMap { Self.number($0.0, 4) + Self.number($0.0, 4) + Self.number($0.1, 4) }
            return Self.words([0, 1, 3, 10]) + Self.number(12, 4) + Self.words([12, 0]) + Self.number(16 + groups.count, 4) + Self.number(0, 4) + Self.number(sorted.count, 4) + groups
        }
        let segments = sorted + [(0xFFFF, 0)], half = segments.count / 2
        let table = segments.map(\.0) + [0] + segments.map(\.0) + segments.enumerated().map { $0.offset < half ? 0 : ($0.element.1 - $0.element.0) & 0xFFFF }
            + segments.indices.map { $0 < half ? segments.count * 2 : 0 } + segments.map(\.1)
        return Self.words([0, 1, 3, 1]) + Self.number(12, 4) + Self.words([4, 14 + table.count * 2, 0, segments.count * 2, 0, 0, 0] + table)
    }

    private static func ligatures(_ ligatures: [(parts: [Int], glyph: Int)], isRanged: Bool = false) -> [Int] {
        let sets = Dictionary(grouping: ligatures) { $0.parts[0] }.sorted { $0.key < $1.key }
        var offsets: [Int] = [], records: [Int] = []
        for (_, ligatures) in sets {
            offsets.append(6 + sets.count * 2 + records.count * 2)
            var starts: [Int] = [], bodies: [Int] = []
            for ligature in ligatures {
                starts.append(2 + ligatures.count * 2 + bodies.count * 2)
                bodies += [ligature.glyph, ligature.parts.count] + ligature.parts.dropFirst()
            }
            records += [ligatures.count] + starts + bodies
        }
        return [1, 6 + sets.count * 2 + records.count * 2, sets.count] + offsets + records
            + (isRanged ? [2, sets.count] + sets.enumerated().flatMap { [$0.element.key, $0.element.key, $0.offset] } : coverage(sets.map(\.key)))
    }
}
