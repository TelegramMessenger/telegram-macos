import Foundation

public struct OpenTypeFace {
    public typealias Reader = (_ offset: Int, _ count: Int) -> [UInt8]?

    private static let maximumTableBytes = 1 << 22, maximumFaces = 64
    private let read: Reader
    private let tables: [String: (offset: Int, count: Int)]

    public static func faces(_ read: @escaping Reader) -> [OpenTypeFace] {
        guard let start = read(0, 12).map(FontBytes.init) else { return [] }
        guard start.text(0..<4) == "ttcf" else { return [OpenTypeFace(read, at: 0)].compactMap { $0 } }
        guard let count = start.uint(8, 4), count <= maximumFaces, let offsets = read(12, count * 4).map(FontBytes.init) else { return [] }
        return (0..<count).compactMap { offsets.uint($0 * 4, 4).flatMap { OpenTypeFace(read, at: $0) } }
    }

    private init?(_ read: @escaping Reader, at start: Int) {
        guard let count = read(start, 12).flatMap({ FontBytes(bytes: $0).uint(4, 2) }), let records = read(start + 12, count * 16).map(FontBytes.init) else { return nil }
        var tables: [String: (offset: Int, count: Int)] = [:]
        for at in stride(from: 0, to: count * 16, by: 16) {
            guard let offset = records.uint(at + 8, 4), let count = records.uint(at + 12, 4) else { return nil }
            tables[records.text(at..<at + 4)] = (offset, count)
        }
        (self.read, self.tables) = (read, tables)
    }

    func has(_ tag: String) -> Bool { tables[tag] != nil }

    func bytes(of tag: String, at start: Int, count: Int) -> [UInt8]? {
        guard let (offset, length) = tables[tag], start >= 0, count > 0, start <= length - count else { return nil }
        return read(offset + start, count)
    }

    func table(_ tag: String) -> FontBytes? {
        guard let (offset, count) = tables[tag], (1...Self.maximumTableBytes).contains(count) else { return nil }
        return read(offset, count).map(FontBytes.init)
    }

    public var names: (family: [String], style: [String], postScript: [String]) {
        guard let file = table("name"), let count = file.uint(2, 2), let storage = file.uint(4, 2) else { return ([], [], []) }
        let names = (0..<count).compactMap { record -> (id: Int, text: String)? in
            let at = 6 + record * 12
            guard let platform = file.uint(at, 2), let id = file.uint(at + 6, 2), [1, 2, 6].contains(id), let size = file.uint(at + 8, 2),
                  let offset = file.uint(at + 10, 2), storage + offset + size <= file.bytes.count else { return nil }
            let text = storage + offset..<storage + offset + size
            return (id, platform == 1 ? file.text(text) : String(decoding: stride(from: text.lowerBound, to: text.upperBound - 1, by: 2).map { UInt16(file.bytes[$0]) << 8 | UInt16(file.bytes[$0 + 1]) }, as: UTF16.self))
        }
        func texts(_ id: Int) -> [String] { names.filter { $0.id == id }.map(\.text) }
        return (texts(1), texts(2), texts(6))
    }
}

public struct OpenTypeFont {
    private static let attachments = Set("↔↕☠♀♂⚧❄⬛🌈🌫💥💨💫🔥🗨🟩🟫🦺🩹".unicodeScalars.map(\.value))
    public let glyphNames: [String]
    private let unitsPerEm: Int
    private let metrics: Int
    private let advances: FontBytes
    private let characters: [UInt32: UInt16]
    private let ligatures: [[UInt16: [Ligature]]]

    public init?(_ face: OpenTypeFace) {
        guard let units = face.table("head")?.uint(18, 2), units > 0, let count = face.table("maxp")?.uint(4, 2), count > 0,
              let metrics = face.table("hhea")?.uint(34, 2), metrics > 0, let advances = face.table("hmtx"), let cmap = face.table("cmap"),
              let characters = OpenTypeFormulaFont.characters(cmap, at: 0, glyphs: count) ?? Self.characters(cmap, glyphs: count) else { return nil }
        (unitsPerEm, self.metrics, self.advances, self.characters) = (units, metrics, advances, characters)
        ligatures = face.table("GSUB").map(LigatureTables.read) ?? []
        glyphNames = Self.names(characters, ligatures, glyphs: count)
    }

    private static func characters(_ file: FontBytes, glyphs: Int) -> [UInt32: UInt16]? {
        guard let tables = file.uint(2, 2),
              let table = (0..<tables).lazy.filter({ file.uint(4 + $0 * 8, 4) != 0x3_0000 }).compactMap({ file.uint(8 + $0 * 8, 4) }).first(where: { file.uint($0, 2) == 4 }),
              let size = file.uint(table + 6, 2) else { return nil }
        var characters: [UInt32: UInt16] = [:], next = 0
        for at in stride(from: table + 14, to: table + 14 + size, by: 2) {
            let slot = at + 2 + size * 3
            guard let last = file.uint(at, 2), let first = file.uint(at + 2 + size, 2), let delta = file.uint(at + 2 + size * 2, 2), let offset = file.uint(slot, 2),
                  next <= first, first <= last else { return nil }
            for character in first...last {
                let index = offset == 0 ? character : file.uint(slot + offset + (character - first) * 2, 2) ?? 0
                let glyph = (index + delta) & 0xFFFF
                if index > 0, glyph > 0, glyph < glyphs { characters[UInt32(character)] = UInt16(glyph) }
            }
            next = last + 1
        }
        return characters
    }

    private static func names(_ characters: [UInt32: UInt16], _ ligatures: [[UInt16: [Ligature]]], glyphs: Int) -> [String] {
        var names = [String](repeating: "", count: glyphs), more: [String] = [], known = Set<String>(), sequences: [UInt16: [UInt32]] = [:]
        func add(_ sequence: [UInt32], _ glyph: UInt16) {
            sequences[glyph] = sequences[glyph] ?? sequence
            guard Int(glyph) < glyphs, let name = name(sequence), known.insert(name).inserted else { return }
            if names[Int(glyph)].isEmpty { names[Int(glyph)] = name } else { more.append(name) }
        }
        for (character, glyph) in characters.sorted(by: { $0.key < $1.key }) { add([character], glyph) }
        for lookup in ligatures {
            for (first, candidates) in lookup.sorted(by: { $0.key < $1.key }) {
                for ligature in candidates {
                    let parts = ([first] + ligature.rest).compactMap { sequences[$0] }
                    if parts.count == ligature.rest.count + 1, parts.reduce(0, { $0 + $1.count }) <= 32 { add(Array(parts.joined()), ligature.glyph) }
                }
            }
        }
        return Array((names + more).prefix(Int(UInt16.max) + 1))
    }

    private static func name(_ sequence: [UInt32]) -> String? {
        var parts: [(scalar: UInt32, tone: UInt32)] = []
        for scalar in sequence where scalar != 0x200D && scalar != 0xFE0F {
            if !parts.isEmpty, (0x1F3FB...0x1F3FF).contains(scalar) { parts[parts.count - 1].tone = scalar - 0x1F3FA } else { parts.append((scalar, 0)) }
        }
        guard let first = parts.first, let last = parts.last, let category = Unicode.Scalar(first.scalar)?.properties.generalCategory,
              ![.privateUse, .format, .control, .spaceSeparator].contains(category), parts.dropFirst().dropLast().allSatisfy({ $0.tone == 0 }) else { return nil }
        if parts.count > 1 {
            func isPerson(_ scalar: UInt32) -> Bool { Unicode.Scalar(scalar)?.properties.isEmojiModifierBase == true }
            let isJoined = sequence.contains(0x200D), isReversed = isPerson(last.scalar) || !isPerson(first.scalar) && !attachments.contains(parts[1].scalar)
            guard !(isJoined && isReversed), parts.count > 2 || last.scalar != 0xE007F else { return nil }
        }
        let names = parts.map { part -> String in
            let digits = String(part.scalar, radix: 16, uppercase: true)
            return "u" + String(repeating: "0", count: max(4 - digits.count, 0)) + digits
        }
        return names.joined(separator: "_") + (parts.count > 1 && last.tone > 0 ? ".\(first.tone)\(last.tone)" : first.tone > 0 ? ".\(first.tone)" : "")
    }

    func glyph(of scalar: Unicode.Scalar) -> UInt16? { characters[scalar.value] }

    static func coverage(of face: OpenTypeFace) -> [UInt32: UInt16] {
        guard let count = face.table("maxp")?.uint(4, 2), count > 0, let cmap = face.table("cmap") else { return [:] }
        return OpenTypeFormulaFont.characters(cmap, at: 0, glyphs: count) ?? characters(cmap, glyphs: count) ?? [:]
    }

    public func advance(of glyph: UInt16) -> CGFloat { CGFloat(advances.uint(min(Int(glyph), metrics - 1) * 4, 2) ?? 0) / CGFloat(unitsPerEm) }

    public func glyphs(in character: Character) -> [UInt16] {
        var glyphs = character.unicodeScalars.map { (glyph: characters[$0.value] ?? 0, isHidden: $0.properties.isDefaultIgnorableCodePoint) }
        for lookup in ligatures {
            var at = 0
            while at < glyphs.count {
                for ligature in lookup[glyphs[at].glyph] ?? [] {
                    var end = at + 1
                    let isComplete = ligature.rest.allSatisfy { part in
                        while end < glyphs.count, glyphs[end].glyph != part, glyphs[end].isHidden { end += 1 }
                        guard end < glyphs.count, glyphs[end].glyph == part else { return false }
                        end += 1
                        return true
                    }
                    guard isComplete else { continue }
                    glyphs.replaceSubrange(at..<end, with: [(ligature.glyph, false)])
                    break
                }
                at += 1
            }
        }
        return glyphs.filter { !$0.isHidden }.map(\.glyph)
    }
}

private struct Ligature {
    let rest: [UInt16]
    let glyph: UInt16
}

private struct LigatureTables {
    private let file: FontBytes
    private var budget = 1 << 18

    static func read(_ file: FontBytes) -> [[UInt16: [Ligature]]] {
        guard let features = file.uint(6, 2), let start = file.uint(8, 2) else { return [] }
        var tables = LigatureTables(file: file), used = Set<Int>()
        for at in stride(from: features + 2, to: features + 2 + (file.uint(features, 2) ?? 0) * 6, by: 6) {
            guard let offset = file.uint(at + 4, 2), ["ccmp", "clig", "liga", "rlig"].contains(file.text(at..<at + 4)) else { continue }
            used.formUnion(tables.list(at: features + offset + 2))
        }
        let lookups = tables.list(at: start)
        return used.sorted().filter(lookups.indices.contains).map { tables.ligatures(at: start + lookups[$0]) }
    }

    private init(file: FontBytes) { self.file = file }

    private mutating func words(at start: Int, count: Int) -> [Int] {
        guard count >= 0, count < budget else { return [] }
        budget -= count + 1
        return (0..<count).compactMap { file.uint(start + $0 * 2, 2) }
    }

    private mutating func list(at start: Int) -> [Int] { words(at: start + 2, count: file.uint(start, 2) ?? 0) }

    private mutating func ligatures(at lookup: Int) -> [UInt16: [Ligature]] {
        var ligatures: [UInt16: [Ligature]] = [:]
        for offset in list(at: lookup + 4) {
            var table = lookup + offset, type = file.uint(lookup, 2)
            if type == 7, let extended = file.uint(table + 4, 4) { (type, table) = (file.uint(table + 2, 2), table + extended) }
            guard type == 4, file.uint(table, 2) == 1, let coverage = file.uint(table + 2, 2) else { continue }
            for (first, set) in zip(covered(at: table + coverage), list(at: table + 4)) {
                for ligature in list(at: table + set) {
                    let at = table + set + ligature
                    guard let glyph = file.uint(at, 2), let count = file.uint(at + 2, 2) else { continue }
                    let rest = words(at: at + 4, count: count - 1)
                    if rest.count == count - 1 { ligatures[UInt16(first), default: []].append(Ligature(rest: rest.map(UInt16.init), glyph: UInt16(glyph))) }
                }
            }
        }
        return ligatures
    }

    private mutating func covered(at start: Int) -> [Int] {
        guard file.uint(start, 2) == 2 else { return list(at: start + 2) }
        let ranges = words(at: start + 4, count: (file.uint(start + 2, 2) ?? 0) * 3)
        var glyphs: [Int] = []
        for at in stride(from: 0, to: ranges.count - 2, by: 3) where ranges[at] <= ranges[at + 1] && budget > 0 {
            glyphs += ranges[at]...ranges[at + 1]
            budget -= ranges[at + 1] - ranges[at] + 1
        }
        return glyphs
    }
}
