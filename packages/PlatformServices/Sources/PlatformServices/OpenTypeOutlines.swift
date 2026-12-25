import Foundation

public struct OpenTypeOutlines {
    private static let mostParts = 1 << 14, depth = 6
    public private(set) var ascent: Float = 0, descent: Float = 0, xHeight: Float = 0
    private let face: OpenTypeFace
    private let unitsPerEm: Float
    private let glyphs: Int, metrics: Int
    private let advances: FontBytes, characters: FontBytes, kerning: FontBytes?, locations: FontBytes
    private let map: (start: Int, isLong: Bool)
    private let hasLongLocations: Bool

    public init?(_ face: OpenTypeFace) {
        guard let head = face.table("head"), let units = head.uint(18, 2), units > 0, let format = head.uint(50, 2), let glyphs = face.table("maxp")?.uint(4, 2), glyphs > 0,
              let line = face.table("hhea"), let ascent = line.uint(4, 2), let descent = line.uint(6, 2), let metrics = line.uint(34, 2), metrics > 0,
              let advances = face.table("hmtx"), let characters = face.table("cmap"), let map = Self.map(characters), let locations = face.table("loca") else { return nil }
        (self.face, self.glyphs, self.metrics, self.advances, self.characters, self.map, self.locations) = (face, glyphs, metrics, advances, characters, map, locations)
        (unitsPerEm, hasLongLocations, kerning) = (Float(units), format != 0, face.table("kern"))
        (self.ascent, self.descent) = (Self.signed(ascent) / unitsPerEm, -Self.signed(descent) / unitsPerEm)
        let traits = face.table("OS/2"), height = traits?.uint(0, 2).flatMap { $0 > 1 ? traits?.uint(86, 2) : nil } ?? 0
        xHeight = height > 0 ? Self.signed(height) / unitsPerEm : glyph(for: "x").map { outline(of: $0).joined().reduce(0) { max($0, $1.y) } } ?? 0
    }

    private static func signed(_ value: Int) -> Float { Float(Int16(truncatingIfNeeded: value)) }

    private static func map(_ file: FontBytes) -> (start: Int, isLong: Bool)? {
        let starts = (0 ..< (file.uint(2, 2) ?? 0)).compactMap { index -> Int? in
            let kind = file.uint(4 + index * 8, 4) ?? 0x1_0000
            return kind < 0x1_0000 || kind == 0x3_0001 || kind == 0x3_000A ? file.uint(8 + index * 8, 4) : nil
        }
        for (format, isLong) in [(12, true), (4, false)] {
            if let start = starts.first(where: { file.uint($0, 2) == format }) { return (start, isLong) }
        }
        return nil
    }

    private static func first(_ count: Int, where isAfter: (Int) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if isAfter(middle) { high = middle } else { low = middle + 1 }
        }
        return low
    }

    public func glyph(for scalar: Unicode.Scalar) -> Int? {
        let code = Int(scalar.value), file = characters, start = map.start
        var glyph = 0
        if map.isLong {
            let count = file.uint(start + 12, 4) ?? 0, group = start + 16 + Self.first(count) { (file.uint(start + 20 + $0 * 12, 4) ?? .max) >= code } * 12
            guard let first = file.uint(group, 4), first <= code, let last = file.uint(group + 4, 4), last >= code, let base = file.uint(group + 8, 4) else { return nil }
            glyph = base + code - first
        } else {
            guard code < 0xFFFF, let size = file.uint(start + 6, 2) else { return nil }
            let end = start + 14 + Self.first(size / 2) { (file.uint(start + 14 + $0 * 2, 2) ?? .max) >= code } * 2, slot = end + 2 + size * 3
            guard let first = file.uint(end + 2 + size, 2), first <= code, let delta = file.uint(end + 2 + size * 2, 2), let offset = file.uint(slot, 2) else { return nil }
            let index = offset == 0 ? code : file.uint(slot + offset + (code - first) * 2, 2) ?? 0
            glyph = index == 0 ? 0 : (index + delta) & 0xFFFF
        }
        return glyph > 0 && glyph < glyphs ? glyph : nil
    }

    public func advance(of glyph: Int) -> Float { Float(advances.uint(min(glyph, metrics - 1) * 4, 2) ?? 0) / unitsPerEm }

    public func kerning(_ first: Int, _ second: Int) -> Float {
        guard let file = kerning, file.uint(0, 2) == 0, let count = file.uint(2, 2) else { return 0 }
        let pair = first << 16 | second
        var start = 4
        for _ in 0 ..< min(count, 8) {
            guard let size = file.uint(start + 2, 2), let kind = file.uint(start + 4, 2), let pairs = file.uint(start + 6, 2) else { break }
            if kind == 1 {
                let at = start + 14 + Self.first(pairs) { (file.uint(start + 14 + $0 * 6, 4) ?? .max) >= pair } * 6
                if file.uint(at, 4) == pair, let value = file.uint(at + 4, 2) { return Self.signed(value) / unitsPerEm }
            }
            start += max(size, 6)
        }
        return 0
    }

    public func outline(of glyph: Int) -> [[SIMD2<Float>]] {
        var room = Self.mostParts, contours: [[SIMD2<Float>]] = []
        guard draw(glyph, depth: 0, &room, into: &contours) else { return [] }
        return contours.map { $0.map { $0 / unitsPerEm } }
    }

    private func draw(_ glyph: Int, depth: Int, _ room: inout Int, into contours: inout [[SIMD2<Float>]]) -> Bool {
        func location(_ index: Int) -> Int? { hasLongLocations ? locations.uint(index * 4, 4) : locations.uint(index * 2, 2).map { $0 * 2 } }
        room -= 1
        guard depth < Self.depth, room > 0, glyph < glyphs, let start = location(glyph), let end = location(glyph + 1) else { return false }
        guard end > start else { return true }
        guard let file = face.part("glyf", at: start, count: end - start), let count = file.uint(0, 2) else { return false }
        return count < 0x8000 ? simple(file, count, &room, into: &contours) : composite(file, depth: depth, &room, into: &contours)
    }

    private func composite(_ file: FontBytes, depth: Int, _ room: inout Int, into contours: inout [[SIMD2<Float>]]) -> Bool {
        var at = 10, flags = 0x20
        while flags & 0x20 != 0 {
            guard let mark = file.uint(at, 2), let part = file.uint(at + 2, 2) else { return false }
            flags = mark
            at += 4
            let isWide = flags & 1 != 0, size = isWide ? 2 : 1
            guard let first = file.uint(at, size), let second = file.uint(at + size, size) else { return false }
            at += size * 2
            func distance(_ value: Int) -> Float { flags & 2 == 0 ? 0 : isWide ? Self.signed(value) : Float(Int8(truncatingIfNeeded: value)) }
            var across = SIMD2<Float>(1, 0), up = SIMD2<Float>(0, 1), factors: [Float] = []
            for _ in 0 ..< (flags & 8 != 0 ? 1 : flags & 0x40 != 0 ? 2 : flags & 0x80 != 0 ? 4 : 0) {
                guard let value = file.uint(at, 2) else { return false }
                factors.append(Self.signed(value) / 16384)
                at += 2
            }
            if factors.count == 4 { (across, up) = (SIMD2(factors[0], factors[1]), SIMD2(factors[2], factors[3])) } else if let last = factors.last { (across, up) = (SIMD2(factors[0], 0), SIMD2(0, last)) }
            let offset = SIMD2(distance(first), distance(second)), known = contours.count
            guard draw(part, depth: depth + 1, &room, into: &contours) else { return false }
            for index in known ..< contours.count { contours[index] = contours[index].map { across * $0.x + up * $0.y + offset } }
        }
        return true
    }

    private func simple(_ file: FontBytes, _ count: Int, _ room: inout Int, into contours: inout [[SIMD2<Float>]]) -> Bool {
        let ends = (0 ..< count).compactMap { file.uint(10 + $0 * 2, 2) }
        guard ends.count == count, let last = ends.last, last < room, zip(ends, ends.dropFirst()).allSatisfy({ $0 < $1 }), let hints = file.uint(10 + count * 2, 2) else { return count == 0 }
        var at = 12 + count * 2 + hints, flags: [Int] = [], points = [SIMD2<Float>](repeating: .zero, count: last + 1)
        room -= last + 1
        while flags.count <= last {
            guard let flag = file.uint(at, 1), let times = flag & 8 == 0 ? 0 : file.uint(at + 1, 1) else { return false }
            flags += [Int](repeating: flag, count: min(times + 1, last + 1 - flags.count))
            at += flag & 8 == 0 ? 1 : 2
        }
        for axis in 0 ... 1 {
            var value: Float = 0
            for (index, flag) in flags.enumerated() {
                let isShort = flag & (2 << axis) != 0, isSame = flag & (16 << axis) != 0
                if isShort || !isSame {
                    guard let step = file.uint(at, isShort ? 1 : 2) else { return false }
                    value += isShort ? Float(isSame ? step : -step) : Self.signed(step)
                    at += isShort ? 1 : 2
                }
                points[index][axis] = value
            }
        }
        var first = 0
        for end in ends {
            if end > first { contours.append(Self.curves(points[first ... end], flags[first ... end].map { $0 & 1 != 0 })) }
            first = end + 1
        }
        return true
    }

    private static func curves(_ points: ArraySlice<SIMD2<Float>>, _ isOnCurve: [Bool]) -> [SIMD2<Float>] {
        let points = Array(points), count = points.count, first = isOnCurve.firstIndex(of: true)
        let start = first.map { points[$0] } ?? (points[0] + points[count - 1]) / 2
        var curves = [start], bend: SIMD2<Float>?
        func add(_ end: SIMD2<Float>) {
            let from = curves[curves.count - 1]
            curves.append(bend.map { (from + $0 * 2) / 3 } ?? (from * 2 + end) / 3)
            curves.append(bend.map { (end + $0 * 2) / 3 } ?? (from + end * 2) / 3)
            curves.append(end)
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
        return curves
    }
}
