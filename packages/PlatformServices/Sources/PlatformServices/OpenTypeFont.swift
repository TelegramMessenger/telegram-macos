import Foundation
import PathRaster

public struct OpenTypeFace {
    public typealias Reader = (_ offset: Int, _ count: Int) -> [UInt8]?

    private static let maximumTableBytes = 1 << 22, maximumFaces = 64, maximumTables = 256, maximumNameBytes = 1 << 14, maximumReadBytes = 1 << 24
    private let read: Reader
    private let tables: [String: (offset: Int, count: Int)]

    public static func faces(_ read: @escaping Reader) -> [OpenTypeFace] {
        guard let start = read(0, 12).map(FontBytes.init) else { return [] }
        guard start.uint(0, 4) == 0x7474_6366 else { return [OpenTypeFace(read, at: 0)].compactMap { $0 } }
        guard let count = start.uint(8, 4), count <= maximumFaces, let offsets = read(12, count * 4).map(FontBytes.init) else { return [] }
        return (0..<count).compactMap { offsets.uint($0 * 4, 4).flatMap { OpenTypeFace(read, at: $0) } }
    }

    private init?(_ read: @escaping Reader, at start: Int) {
        guard let count = read(start, 12).flatMap({ FontBytes($0).uint(4, 2) }), count <= Self.maximumTables, let records = read(start + 12, count * 16).map(FontBytes.init) else { return nil }
        var tables: [String: (offset: Int, count: Int)] = [:]
        for at in stride(from: 0, to: count * 16, by: 16) {
            guard let offset = records.uint(at + 8, 4), let count = records.uint(at + 12, 4) else { return nil }
            tables[records.text(at..<at + 4)] = (offset, count)
        }
        (self.read, self.tables) = (read, tables)
    }

    func has(_ tag: String) -> Bool { tables[tag] != nil }

    func bytes(of tag: String, at start: Int, count: Int) -> [UInt8]? {
        guard let (offset, length) = tables[tag], start >= 0, count > 0, count <= Self.maximumReadBytes, start <= length - count else { return nil }
        return read(offset + start, count)
    }

    func table(_ tag: String) -> FontBytes? {
        guard let (offset, count) = tables[tag], (1...Self.maximumTableBytes).contains(count) else { return nil }
        return read(offset, count).map(FontBytes.init)
    }

    func part(_ tag: String, at start: Int, count: Int) -> FontBytes? {
        guard let table = tables[tag], start >= 0, count > 0, start <= table.count - count else { return nil }
        return read(table.offset + start, count).map(FontBytes.init)
    }

    public var names: (family: [String], style: [String], postScript: [String]) {
        guard let file = table("name"), let count = file.uint(2, 2), let storage = file.uint(4, 2) else { return ([], [], []) }
        var budget = Self.maximumNameBytes
        let names = (0..<count).compactMap { record -> (id: Int, text: String)? in
            let at = 6 + record * 12
            guard let encoding = file.uint(at, 4), encoding < 0x1_0000 || [0x1_0000, 0x3_0000, 0x3_0001, 0x3_000A].contains(encoding),
                  let id = file.uint(at + 6, 2), [1, 2, 6].contains(id), let size = file.uint(at + 8, 2), size <= budget,
                  let offset = file.uint(at + 10, 2), storage + offset + size <= file.bytes.count else { return nil }
            budget -= size
            let text = storage + offset..<storage + offset + size
            return (id, encoding == 0x1_0000 ? file.text(text) : String(decoding: stride(from: text.lowerBound, to: text.upperBound - 1, by: 2).map { UInt16(file.bytes[$0]) << 8 | UInt16(file.bytes[$0 + 1]) }, as: UTF16.self))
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
    private let lookups: [GlyphLookup]

    public init?(_ face: OpenTypeFace) {
        guard let units = face.table("head")?.uint(18, 2), units > 0, let count = face.table("maxp")?.uint(4, 2), count > 0,
              let metrics = face.table("hhea")?.uint(34, 2), metrics > 0, let advances = face.table("hmtx"), let cmap = face.table("cmap"),
              let characters = OpenTypeFormulaFont.characters(cmap, at: 0, glyphs: count) ?? Self.characters(cmap, glyphs: count) else { return nil }
        (unitsPerEm, self.metrics, self.advances, self.characters) = (units, metrics, advances, characters)
        let substitutions = face.table("GSUB").map { GlyphLookupTables.read($0, .substitution) } ?? []
        lookups = substitutions + (face.table("GPOS").map { GlyphLookupTables.read($0, .adjustment) } ?? [])
        glyphNames = Self.names(characters, substitutions, glyphs: count)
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

    private static func names(_ characters: [UInt32: UInt16], _ substitutions: [GlyphLookup], glyphs: Int) -> [String] {
        var names = [String](repeating: "", count: glyphs), more: [String] = [], known = Set<String>(), sequences: [UInt16: [UInt32]] = [:]
        func add(_ sequence: [UInt32], _ glyph: UInt16) {
            sequences[glyph] = sequences[glyph] ?? sequence
            guard glyph > 0, glyph < glyphs, let name = name(sequence), known.insert(name).inserted else { return }
            if names[Int(glyph)].isEmpty { names[Int(glyph)] = name } else { more.append(name) }
        }
        for (character, glyph) in characters.sorted(by: { $0.key < $1.key }) { add([character], glyph) }
        for substitution in substitutions {
            for (first, candidates) in substitution.ligatures.sorted(by: { $0.key < $1.key }) {
                for ligature in candidates {
                    let parts = ([first] + ligature.rest).compactMap { sequences[$0] }
                    if parts.count == ligature.rest.count + 1, parts.reduce(0, { $0 + $1.count }) <= 32 { add(Array(parts.joined()), ligature.glyph) }
                }
            }
        }
        for change in substitutions.flatMap(\.contexts).flatMap(\.changes) {
            for (parts, glyph) in change.lookup.results where glyph > 0 && glyph < glyphs && names[Int(glyph)].isEmpty && parts.contains(where: { $0 < glyphs && !names[Int($0)].isEmpty }) {
                names[Int(glyph)] = "silhouette.\(glyph)"
            }
        }
        return Array((names + more).prefix(Int(UInt16.max) + 1))
    }

    private static func name(_ sequence: [UInt32]) -> String? {
        var parts: [(scalar: UInt32, tone: UInt32)] = []
        for scalar in sequence where scalar != 0x200D && scalar != 0xFE0F {
            if !parts.isEmpty, (0x1F3FB...0x1F3FF).contains(scalar) { parts[parts.count - 1].tone = scalar - 0x1F3FA } else { parts.append((scalar, 0)) }
        }
        guard let first = parts.first, let last = parts.last, let properties = Unicode.Scalar(first.scalar)?.properties,
              properties.isEmoji || properties.generalCategory == .unassigned, parts.dropFirst().dropLast().allSatisfy({ $0.tone == 0 }) else { return nil }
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

    func advance(of glyph: UInt16) -> CGFloat { CGFloat(advances.uint(min(Int(glyph), metrics - 1) * 4, 2) ?? 0) / CGFloat(unitsPerEm) }

    public func shape(_ character: Character) -> (glyphs: [UInt16], width: CGFloat)? {
        var glyphs = character.unicodeScalars.map { ShapedGlyph(glyph: characters[$0.value] ?? 0, isHidden: $0.properties.isDefaultIgnorableCodePoint) }
        guard glyphs.allSatisfy({ $0.isHidden || $0.glyph > 0 }) else { return nil }
        for lookup in lookups {
            var at = 0
            while at < glyphs.count { at = lookup.apply(to: &glyphs, at: at) ?? at + 1 }
        }
        glyphs.removeAll(where: \.isHidden)
        guard glyphs.allSatisfy({ $0.glyph > 0 }) else { return nil }
        let units = glyphs.reduce(0) { $0 + (advances.uint(min(Int($1.glyph), metrics - 1) * 4, 2) ?? 0) + $1.adjustment }
        return (glyphs.map(\.glyph), CGFloat(max(units, 0)) / CGFloat(unitsPerEm))
    }
}

private struct ShapedGlyph {
    var glyph: UInt16
    var isHidden = false
    var adjustment = 0
}

private struct GlyphLookup {
    var singles: [UInt16: UInt16] = [:]
    var ligatures: [UInt16: [Ligature]] = [:]
    var adjustments: [UInt16: Int] = [:]
    var contexts: [GlyphContext] = []

    var results: [(parts: [UInt16], glyph: UInt16)] { singles.map { ([$0.key], $0.value) } + ligatures.flatMap { first, all in all.map { ([first] + $0.rest, $0.glyph) } } }
    var size: Int { singles.count + adjustments.count + ligatures.values.reduce(0) { $0 + $1.count } }

    func apply(to glyphs: inout [ShapedGlyph], at start: Int) -> Int? {
        let first = glyphs[start].glyph
        if let glyph = singles[first] {
            glyphs[start] = ShapedGlyph(glyph: glyph)
            return start + 1
        }
        if let adjustment = adjustments[first] {
            glyphs[start].adjustment += adjustment
            return start + 1
        }
        for ligature in ligatures[first] ?? [] {
            guard let places = Self.places(in: glyphs, from: start + 1, count: ligature.rest.count, where: { ligature.rest[$0] == $1 }) else { continue }
            glyphs.replaceSubrange(start...(places.last ?? start), with: [ShapedGlyph(glyph: ligature.glyph)])
            return start + 1
        }
        for context in contexts {
            if let end = context.apply(to: &glyphs, at: start) { return end }
        }
        return nil
    }

    static func places(in glyphs: [ShapedGlyph], from start: Int, by step: Int = 1, count: Int, where fits: (Int, UInt16) -> Bool) -> [Int]? {
        var places: [Int] = [], at = start
        for part in 0..<count {
            while glyphs.indices.contains(at), glyphs[at].isHidden, !fits(part, glyphs[at].glyph) { at += step }
            guard glyphs.indices.contains(at), fits(part, glyphs[at].glyph) else { return nil }
            places.append(at)
            at += step
        }
        return places
    }
}

private struct Ligature {
    let rest: [UInt16]
    let glyph: UInt16
}

private struct GlyphContext {
    let before: [Set<UInt16>]
    let matched: [Set<UInt16>]
    let after: [Set<UInt16>]
    let changes: [(part: Int, lookup: GlyphLookup)]

    func apply(to glyphs: inout [ShapedGlyph], at start: Int) -> Int? {
        guard matched.first?.contains(glyphs[start].glyph) == true,
              var places = GlyphLookup.places(in: glyphs, from: start, count: matched.count, where: { matched[$0].contains($1) }), let last = places.last,
              GlyphLookup.places(in: glyphs, from: last + 1, count: after.count, where: { after[$0].contains($1) }) != nil,
              GlyphLookup.places(in: glyphs, from: start - 1, by: -1, count: before.count, where: { before[$0].contains($1) }) != nil else { return nil }
        for change in changes where places.indices.contains(change.part) {
            let place = places[change.part], count = glyphs.count
            guard change.lookup.apply(to: &glyphs, at: place) != nil else { continue }
            let joined = count - glyphs.count
            places = places.filter { !(place + 1..<place + 1 + joined).contains($0) }.map { $0 > place ? $0 - joined : $0 }
        }
        return (places.last ?? start) + 1
    }
}

private struct GlyphLookupTables {
    enum Kind { case substitution, adjustment }

    private let file: FontBytes
    private let kind: Kind
    private let lookups: [Int]
    private var budget = 1 << 18
    private var parts: [Int: GlyphLookup] = [:]

    static func read(_ file: FontBytes, _ kind: Kind) -> [GlyphLookup] {
        guard let features = file.uint(6, 2), let start = file.uint(8, 2) else { return [] }
        var tables = GlyphLookupTables(file: file, kind: kind, start: start), used = Set<Int>()
        for at in stride(from: features + 2, to: features + 2 + (file.uint(features, 2) ?? 0) * 6, by: 6) {
            guard let offset = file.uint(at + 4, 2), (kind == .substitution ? ["ccmp", "clig", "liga", "rlig"] : ["dist"]).contains(file.text(at..<at + 4)) else { continue }
            used.formUnion(tables.list(at: features + offset + 2))
        }
        return used.sorted().map { tables.lookup($0) }
    }

    private init(file: FontBytes, kind: Kind, start: Int) {
        (self.file, self.kind) = (file, kind)
        lookups = (0..<(file.uint(start, 2) ?? 0)).compactMap { file.uint(start + 2 + $0 * 2, 2) }.map { start + $0 }
    }

    private mutating func words(at start: Int, count: Int) -> [Int] {
        guard count >= 0, count < budget else { return [] }
        budget -= count + 1
        return (0..<count).compactMap { file.uint(start + $0 * 2, 2) }
    }

    private mutating func list(at start: Int) -> [Int] { words(at: start + 2, count: file.uint(start, 2) ?? 0) }

    private mutating func lookup(_ index: Int, isPart: Bool = false) -> GlyphLookup {
        if isPart, let known = parts[index] {
            budget -= known.size + 1
            return budget > 0 ? known : GlyphLookup()
        }
        var lookup = GlyphLookup()
        guard lookups.indices.contains(index) else { return lookup }
        for offset in list(at: lookups[index] + 4) {
            var table = lookups[index] + offset, type = file.uint(lookups[index], 2)
            if type == (kind == .substitution ? 7 : 9), let extended = file.uint(table + 4, 4) { (type, table) = (file.uint(table + 2, 2), table + extended) }
            switch (kind, type, file.uint(table, 2)) {
            case (.substitution, 1, let format?) where (1...2).contains(format): addSingles(at: table, format: format, to: &lookup)
            case (.substitution, 4, 1): addLigatures(at: table, to: &lookup)
            case (.adjustment, 1, let format?) where (1...2).contains(format): addAdjustments(at: table, format: format, to: &lookup)
            case (.substitution, 6, 3) where !isPart, (.adjustment, 8, 3) where !isPart: context(at: table).map { lookup.contexts.append($0) }
            default: continue
            }
        }
        if isPart { parts[index] = lookup }
        return lookup
    }

    private mutating func addSingles(at table: Int, format: Int, to lookup: inout GlyphLookup) {
        guard let coverage = file.uint(table + 2, 2), let delta = file.uint(table + 4, 2) else { return }
        let covered = covered(at: table + coverage), glyphs = format == 1 ? covered.map { ($0 + delta) & 0xFFFF } : list(at: table + 4)
        for (from, to) in zip(covered, glyphs) where lookup.singles[UInt16(from)] == nil { lookup.singles[UInt16(from)] = UInt16(to) }
    }

    private mutating func addAdjustments(at table: Int, format: Int, to lookup: inout GlyphLookup) {
        guard let coverage = file.uint(table + 2, 2), let fields = file.uint(table + 4, 2), fields <= 0xFF else { return }
        let start = table + (format == 1 ? 6 : 8) + (fields & 3).nonzeroBitCount * 2, size = format == 1 ? 0 : fields.nonzeroBitCount * 2
        let covered = covered(at: table + coverage), count = format == 1 ? covered.count : file.uint(table + 6, 2) ?? 0
        for (index, glyph) in covered.prefix(count).enumerated() where lookup.adjustments[UInt16(glyph)] == nil {
            lookup.adjustments[UInt16(glyph)] = fields & 4 == 0 ? 0 : file.uint(start + index * size, 2).map { Int(Int16(truncatingIfNeeded: $0)) }
        }
    }

    private mutating func addLigatures(at table: Int, to lookup: inout GlyphLookup) {
        guard let coverage = file.uint(table + 2, 2) else { return }
        for (first, set) in zip(covered(at: table + coverage), list(at: table + 4)) {
            for ligature in list(at: table + set) {
                let at = table + set + ligature
                guard let glyph = file.uint(at, 2), let count = file.uint(at + 2, 2) else { continue }
                let rest = words(at: at + 4, count: count - 1)
                if rest.count == count - 1 { lookup.ligatures[UInt16(first), default: []].append(Ligature(rest: rest.map(UInt16.init), glyph: UInt16(glyph))) }
            }
        }
    }

    private mutating func context(at table: Int) -> GlyphContext? {
        var at = table + 2, parts: [[Set<UInt16>]] = []
        for _ in 0..<3 {
            guard let count = file.uint(at, 2) else { return nil }
            let offsets = words(at: at + 2, count: count)
            guard offsets.count == count else { return nil }
            parts.append(offsets.map { offset in Set(covered(at: table + offset).map(UInt16.init)) })
            at += 2 + count * 2
        }
        let count = (file.uint(at, 2) ?? 0) * 2, changes = words(at: at + 2, count: count)
        guard changes.count == count else { return nil }
        return GlyphContext(before: parts[0], matched: parts[1], after: parts[2],
                            changes: stride(from: 0, to: count, by: 2).map { (changes[$0], lookup(changes[$0 + 1], isPart: true)) })
    }

    private mutating func covered(at start: Int) -> [Int] {
        let format = file.uint(start, 2)
        guard format == 2 else { return format == 1 ? list(at: start + 2) : [] }
        let ranges = words(at: start + 4, count: (file.uint(start + 2, 2) ?? 0) * 3)
        var glyphs: [Int] = []
        for at in stride(from: 0, to: ranges.count - 2, by: 3) where ranges[at] <= ranges[at + 1] && budget > 0 {
            glyphs += ranges[at]...ranges[at + 1]
            budget -= ranges[at + 1] - ranges[at] + 1
        }
        return glyphs
    }
}
