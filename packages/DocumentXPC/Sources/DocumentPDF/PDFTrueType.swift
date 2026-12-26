struct PDFBytes {
    let bytes: ArraySlice<UInt8>
    var count: Int { bytes.count }

    init(_ bytes: ArraySlice<UInt8>) { self.bytes = bytes }

    func uint(_ at: Int, _ size: Int) -> Int? {
        guard at >= 0, at <= count - size else { return nil }
        var value = 0
        for index in bytes.startIndex + at ..< bytes.startIndex + at + size { value = value << 8 | Int(bytes[index]) }
        return value
    }

    func short(_ at: Int) -> Double? { uint(at, 2).map { Double(Int16(truncatingIfNeeded: $0)) } }

    func part(_ at: Int, _ size: Int) -> PDFBytes? {
        guard at >= 0, size >= 0, at <= count else { return nil }
        return PDFBytes(bytes[bytes.startIndex + at ..< bytes.startIndex + min(count, at + size)])
    }
}

final class PDFTrueType {
    private static let mostSteps = 1 << 16

    private let tables: [String: PDFBytes]
    private let unitsPerEm: Double, glyphs: Int, metrics: Int, hasLongLocations: Bool
    private var maps: [(platform: Int, encoding: Int, map: PDFBytes)] = []
    private let budget: PDFBudget
    private lazy var names = readNames()
    private var hold: PDFHold?
    var compact: PDFBytes? { tables["CFF "] }

    init?(_ data: [UInt8], _ budget: PDFBudget) {
        let file = PDFBytes(data[...])
        var start = 0
        if file.uint(0, 4) == 0x7474_6366 { start = file.uint(12, 4) ?? 0 }
        guard let count = file.uint(start + 4, 2), count > 0, count < 256 else { return nil }
        var tables: [String: PDFBytes] = [:]
        for index in 0 ..< count {
            let entry = start + 12 + index * 16
            guard let offset = file.uint(entry + 8, 4), let size = file.uint(entry + 12, 4), let name = file.part(entry, 4), let table = file.part(offset, size) else { continue }
            tables[String(decoding: name.bytes, as: UTF8.self)] = table
        }
        (self.tables, self.budget) = (tables, budget)
        unitsPerEm = Double(max(16, tables["head"]?.uint(18, 2) ?? 1000))
        hasLongLocations = tables["head"]?.uint(50, 2) == 1
        glyphs = tables["maxp"]?.uint(4, 2) ?? (tables["loca"]?.count ?? 0) / (hasLongLocations ? 4 : 2)
        metrics = tables["hhea"]?.uint(34, 2) ?? 0
        guard tables["glyf"] != nil && tables["loca"] != nil || tables["CFF "] != nil else { return nil }
        if let map = tables["cmap"], let count = map.uint(2, 2) {
            for index in 0 ..< min(count, 64) {
                if let platform = map.uint(4 + index * 8, 2), let encoding = map.uint(6 + index * 8, 2), let offset = map.uint(8 + index * 8, 4), let part = map.part(offset, map.count) { maps.append((platform, encoding, part)) }
            }
        }
    }

    func map(_ platform: Int, _ encoding: Int) -> PDFBytes? { maps.first { $0.platform == platform && $0.encoding == encoding }?.map }
    var unicode: PDFBytes? { map(3, 10) ?? map(3, 1) ?? maps.first { $0.platform == 0 }?.map }
    var hasSymbols: Bool { map(3, 0) != nil }
    var anyMap: PDFBytes? { maps.first?.map }

    func glyph(_ code: Int, _ map: PDFBytes?) -> Int? {
        guard code >= 0, let map, let format = map.uint(0, 2) else { return nil }
        var glyph = 0
        switch format {
        case 0: glyph = code < 256 ? map.uint(6 + code, 1) ?? 0 : 0
        case 4:
            guard code < 0x10000, let size = map.uint(6, 2), budget.spend(size, 2) else { return nil }
            for index in stride(from: 0, to: size, by: 2) {
                guard let end = map.uint(14 + index, 2) else { return nil }
                guard code <= end else { continue }
                guard let first = map.uint(16 + size + index, 2), code >= first, let delta = map.uint(16 + size * 2 + index, 2), let offset = map.uint(16 + size * 3 + index, 2) else { return nil }
                glyph = offset == 0 || offset == 0xFFFF ? code + delta : (map.uint(16 + size * 3 + index + offset + (code - first) * 2, 2) ?? 0)
                if offset != 0, offset != 0xFFFF, glyph != 0 { glyph += delta }
                glyph &= 0xFFFF
                break
            }
        case 6:
            guard let first = map.uint(6, 2), let count = map.uint(8, 2), code >= first, code < first + count else { return nil }
            glyph = map.uint(10 + (code - first) * 2, 2) ?? 0
        case 12:
            guard let count = map.uint(12, 4) else { return nil }
            var low = 0, high = min(count, map.count / 12)
            while low < high {
                let middle = (low + high) / 2, entry = 16 + middle * 12
                guard let first = map.uint(entry, 4), let last = map.uint(entry + 4, 4), let start = map.uint(entry + 8, 4) else { return nil }
                if code < first { high = middle } else if code > last { low = middle + 1 } else {
                    glyph = start + code - first
                    break
                }
            }
        default: return nil
        }
        return glyph > 0 ? glyph : nil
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
        var contours: [PDFContour] = [], room = Self.mostSteps
        guard !budget.isSpent else { return [] }
        _ = draw(glyph, 0, &room, &contours)
        budget.spend(Self.mostSteps - room, 32)
        return contours.map { PDFContour(points: $0.points.map { $0 / unitsPerEm }, isClosed: true) }
    }

    private func draw(_ glyph: Int, _ depth: Int, _ room: inout Int, _ contours: inout [PDFContour]) -> Bool {
        guard depth < 8, glyph >= 0, glyph < glyphs, let places = tables["loca"], let file = tables["glyf"] else { return false }
        let size = hasLongLocations ? 4 : 2, scale = hasLongLocations ? 1 : 2
        guard let start = places.uint(glyph * size, size).map({ $0 * scale }) else { return false }
        let end = places.uint((glyph + 1) * size, size).map { $0 * scale } ?? file.count
        guard end > start, let part = file.part(start, end - start), let count = part.uint(0, 2) else { return true }
        return count < 0x8000 ? simple(part, count, &room, &contours) : composite(part, depth, &room, &contours)
    }

    private func composite(_ file: PDFBytes, _ depth: Int, _ room: inout Int, _ contours: inout [PDFContour]) -> Bool {
        var at = 10, flags = 0x20
        while flags & 0x20 != 0 {
            room -= 16
            guard room > 0, let mark = file.uint(at, 2), let part = file.uint(at + 2, 2) else { return false }
            flags = mark
            at += 4
            let isWide = flags & 1 != 0, size = isWide ? 2 : 1
            guard let first = file.uint(at, size), let second = file.uint(at + size, size) else { return false }
            at += size * 2
            func distance(_ value: Int) -> Double { flags & 2 == 0 ? 0 : isWide ? Double(Int16(truncatingIfNeeded: value)) : Double(Int8(truncatingIfNeeded: value)) }
            var factors: [Double] = []
            for _ in 0 ..< (flags & 8 != 0 ? 1 : flags & 0x40 != 0 ? 2 : flags & 0x80 != 0 ? 4 : 0) {
                guard let value = file.short(at) else { return false }
                factors.append(value / 16384)
                at += 2
            }
            var matrix = PDFMatrix(1, 0, 0, 1, distance(first), distance(second))
            if factors.count == 4 { (matrix.a, matrix.b, matrix.c, matrix.d) = (factors[0], factors[1], factors[2], factors[3]) } else if let last = factors.last { (matrix.a, matrix.d) = (factors[0], last) }
            let known = contours.count
            _ = draw(part, depth + 1, &room, &contours)
            for index in known ..< contours.count { contours[index].points = contours[index].points.map { matrix($0) } }
        }
        return true
    }

    private func simple(_ file: PDFBytes, _ count: Int, _ room: inout Int, _ contours: inout [PDFContour]) -> Bool {
        room -= count
        guard room > 0 else { return false }
        let ends = (0 ..< count).compactMap { file.uint(10 + $0 * 2, 2) }
        guard ends.count == count, let last = ends.last, last < room, zip(ends, ends.dropFirst()).allSatisfy({ $0 < $1 }), let hints = file.uint(10 + count * 2, 2) else { return count == 0 }
        var at = 12 + count * 2 + hints, flags: [Int] = [], points = [PDFPoint](repeating: PDFPoint(), count: last + 1)
        room -= last + 1
        while flags.count <= last {
            guard let flag = file.uint(at, 1), let times = flag & 8 == 0 ? 0 : file.uint(at + 1, 1) else { return false }
            flags += repeatElement(flag, count: min(times + 1, last + 1 - flags.count))
            at += flag & 8 == 0 ? 1 : 2
        }
        for axis in 0 ... 1 {
            var value = 0.0
            for (index, flag) in flags.enumerated() {
                let isShort = flag & (2 << axis) != 0, isSame = flag & (16 << axis) != 0
                if isShort {
                    guard let step = file.uint(at, 1) else { return false }
                    value += Double(isSame ? step : -step)
                    at += 1
                } else if !isSame {
                    guard let step = file.short(at) else { return false }
                    value += step
                    at += 2
                }
                points[index][axis] = value
            }
        }
        var first = 0
        for end in ends {
            if end > first { contours.append(Self.contour(Array(points[first ... end]), flags[first ... end].map { $0 & 1 != 0 })) }
            first = end + 1
        }
        return true
    }

    private static func contour(_ points: [PDFPoint], _ isOnCurve: [Bool]) -> PDFContour {
        let count = points.count, first = isOnCurve.firstIndex(of: true)
        let start = first.map { points[$0] } ?? (points[0] + points[count - 1]) / 2
        var contour = PDFContour(start), bend: PDFPoint?
        contour.isClosed = true
        func add(_ end: PDFPoint) {
            let from = contour.points[contour.points.count - 1]
            guard let bend else { return contour.line(to: end) }
            let middle: PDFPoint = bend * 2
            contour.points.append((from + middle) / 3)
            contour.points.append((end + middle) / 3)
            contour.points.append(end)
        }
        for step in 1 ... count {
            let index = ((first ?? -1) + step) % count
            if isOnCurve[index] {
                add(points[index])
                bend = nil
            } else {
                if let bend { add((bend + points[index]) / 2) }
                bend = points[index]
            }
        }
        if bend != nil { add(start) }
        return contour
    }
}
