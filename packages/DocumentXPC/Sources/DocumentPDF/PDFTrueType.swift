import PathRaster

final class PDFTrueType {
    private let tables: [String: FontBytes]
    private let unitsPerEm: Double, metrics: Int, outlines: TrueTypeOutlines?
    private var maps: [(platform: Int, encoding: Int, map: CharacterMap)] = []
    private let budget: PDFBudget
    private lazy var names = readNames()
    private var hold: PDFHold?
    var compact: FontBytes? { tables["CFF "] }

    init?(_ data: [UInt8], _ budget: PDFBudget) {
        let file = FontBytes(data[...])
        var start = 0
        if file.uint(0, 4) == 0x7474_6366 { start = file.uint(12, 4) ?? 0 }
        guard let count = file.uint(start + 4, 2), count > 0, count < 256 else { return nil }
        var tables: [String: FontBytes] = [:]
        for index in 0 ..< count {
            let entry = start + 12 + index * 16
            guard let offset = file.uint(entry + 8, 4), let size = file.uint(entry + 12, 4), let name = file.part(entry, 4), let table = file.part(offset, size) else { continue }
            tables[String(decoding: name.bytes, as: UTF8.self)] = table
        }
        (self.tables, self.budget) = (tables, budget)
        unitsPerEm = Double(max(16, tables["head"]?.uint(18, 2) ?? 1000))
        metrics = tables["hhea"]?.uint(34, 2) ?? 0
        let hasLongLocations = tables["head"]?.uint(50, 2) == 1
        if let locations = tables["loca"], let file = tables["glyf"] {
            let glyphs = tables["maxp"]?.uint(4, 2) ?? locations.count / (hasLongLocations ? 4 : 2)
            outlines = TrueTypeOutlines(locations: locations, hasLongLocations: hasLongLocations, glyphs: glyphs, unitsPerEm: unitsPerEm, size: file.count, read: file.part)
        } else { outlines = nil }
        guard outlines != nil || tables["CFF "] != nil else { return nil }
        if let map = tables["cmap"], let count = map.uint(2, 2) {
            for index in 0 ..< min(count, 64) {
                if let platform = map.uint(4 + index * 8, 2), let encoding = map.uint(6 + index * 8, 2), let offset = map.uint(8 + index * 8, 4), let part = map.part(offset, map.count) {
                    maps.append((platform, encoding, CharacterMap(part)))
                    budget.spend(maps[maps.count - 1].map.segments, 4)
                }
            }
        }
    }

    func map(_ platform: Int, _ encoding: Int) -> CharacterMap? { maps.first { $0.platform == platform && $0.encoding == encoding }?.map }
    var unicode: CharacterMap? { map(3, 10) ?? map(3, 1) ?? maps.first { $0.platform == 0 }?.map }
    var hasSymbols: Bool { map(3, 0) != nil }
    var anyMap: CharacterMap? { maps.first?.map }

    func glyph(_ code: Int, _ map: CharacterMap?) -> Int? {
        guard let map, code > 0xFFFF || map.segments == 0 || budget.spend(map.segments, 4) else { return nil }
        return map.glyph(code)
    }

    func glyph(named name: String) -> Int? { names[name] }

    private func readNames() -> [String: Int] {
        guard let post = tables["post"], post.uint(0, 4) == 0x20000, let count = post.uint(32, 2), budget.spend(count + 1, 256), let hold = budget.hold(count * 96) else { return [:] }
        self.hold = hold
        var words: [String] = [], at = 34 + count * 2, names: [String: Int] = [:]
        while words.count < 1 << 16, let size = post.uint(at, 1), let word = post.part(at + 1, size) {
            words.append(String(decoding: word.bytes, as: UTF8.self))
            at += size + 1
        }
        for glyph in 0 ..< count {
            guard let index = post.uint(34 + glyph * 2, 2) else { break }
            let name = index < 258 ? (index < PDFNames.macOrder.count ? PDFNames.macOrder[index] : "") : index - 258 < words.count ? words[index - 258] : ""
            if names[name] == nil { names[name] = glyph }
        }
        return names
    }

    func advance(_ glyph: Int) -> Double? {
        guard metrics > 0 else { return nil }
        return tables["hmtx"]?.uint(min(glyph, metrics - 1) * 4, 2).map { Double($0) / unitsPerEm }
    }

    func outline(_ glyph: Int) -> [PDFContour] {
        guard let outlines, !budget.isSpent else { return [] }
        var room = TrueTypeOutlines.mostSteps
        let contours = outlines.outline(glyph, &room).contours
        budget.spend(TrueTypeOutlines.mostSteps - room, 32)
        return contours.map { PDFContour(points: $0, isClosed: true) }
    }
}
