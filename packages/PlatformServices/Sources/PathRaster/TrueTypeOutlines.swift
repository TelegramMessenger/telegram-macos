@frozen
public struct FontBytes {
    public let bytes: ArraySlice<UInt8>
    @inlinable public var count: Int { bytes.count }

    @inlinable public init(_ bytes: ArraySlice<UInt8>) { self.bytes = bytes }
    @inlinable public init(_ bytes: [UInt8]) { self.bytes = bytes[...] }

    @inlinable
    public func uint(_ at: Int, _ size: Int) -> Int? {
        guard at >= 0, at <= count - size else { return nil }
        var value = 0
        for index in bytes.startIndex + at ..< bytes.startIndex + at + size { value = value << 8 | Int(bytes[index]) }
        return value
    }

    @inlinable public func short(_ at: Int) -> Double? { uint(at, 2).map { Double(Int16(truncatingIfNeeded: $0)) } }

    public func part(_ at: Int, _ size: Int) -> FontBytes? {
        guard at >= 0, size >= 0, at <= count else { return nil }
        return FontBytes(bytes[bytes.startIndex + at ..< bytes.startIndex + min(count, at + size)])
    }

    @inlinable
    public static func first(_ count: Int, where isAfter: (Int) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if isAfter(middle) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}

public struct CharacterMap {
    public let file: FontBytes, segments: Int
    private let isSorted: Bool

    public init(_ file: FontBytes) {
        segments = file.uint(0, 2) == 4 ? ((file.uint(6, 2) ?? 0) + 1) / 2 : 0
        isSorted = segments < 2 || (1 ..< segments).allSatisfy { (file.uint(12 + $0 * 2, 2) ?? .max) <= (file.uint(14 + $0 * 2, 2) ?? -1) }
        self.file = file
    }

    public func glyph(_ code: Int) -> Int? {
        guard code >= 0, let format = file.uint(0, 2) else { return nil }
        var glyph = 0
        switch format {
        case 0: glyph = code < 256 ? file.uint(6 + code, 1) ?? 0 : 0
        case 4:
            guard code < 0x10000, let size = file.uint(6, 2) else { return nil }
            func isAfter(_ segment: Int) -> Bool { file.uint(14 + segment * 2, 2).map { $0 >= code } ?? true }
            let segment = isSorted ? FontBytes.first(segments, where: isAfter) : (0 ..< segments).first(where: isAfter) ?? segments, at = 16 + size + segment * 2
            guard segment < segments, file.uint(14 + segment * 2, 2) != nil, let first = file.uint(at, 2), code >= first, let delta = file.uint(at + size, 2), let offset = file.uint(at + size * 2, 2) else { return nil }
            glyph = offset == 0 || offset == 0xFFFF ? code + delta : (file.uint(at + size * 2 + offset + (code - first) * 2, 2) ?? 0)
            if offset != 0, offset != 0xFFFF, glyph != 0 { glyph += delta }
            glyph &= 0xFFFF
        case 6:
            guard let first = file.uint(6, 2), let count = file.uint(8, 2), code >= first, code < first + count else { return nil }
            glyph = file.uint(10 + (code - first) * 2, 2) ?? 0
        case 12:
            guard let groups = file.uint(12, 4) else { return nil }
            var low = 0, high = min(groups, file.count / 12)
            while low < high {
                let middle = (low + high) / 2, entry = 16 + middle * 12
                guard let first = file.uint(entry, 4), let last = file.uint(entry + 4, 4), let start = file.uint(entry + 8, 4) else { return nil }
                if code < first { high = middle } else if code > last { low = middle + 1 } else {
                    glyph = start + code - first
                    break
                }
            }
        default: return nil
        }
        return glyph > 0 ? glyph : nil
    }
}

public struct TrueTypeOutlines {
    public static let mostSteps = 1 << 16
    private let locations: FontBytes, hasLongLocations: Bool, glyphs: Int, unitsPerEm: Double, size: Int?
    private let read: (_ start: Int, _ size: Int) -> FontBytes?

    public init(locations: FontBytes, hasLongLocations: Bool, glyphs: Int, unitsPerEm: Double, size: Int? = nil, read: @escaping (_ start: Int, _ size: Int) -> FontBytes?) {
        (self.locations, self.hasLongLocations, self.glyphs, self.unitsPerEm, self.size, self.read) = (locations, hasLongLocations, glyphs, unitsPerEm, size, read)
    }

    public func outline(_ glyph: Int, _ room: inout Int) -> (contours: [[PathPoint]], isWhole: Bool) {
        var contours: [[PathPoint]] = []
        let isWhole = draw(glyph, 0, &room, &contours)
        return (contours.map { $0.map { $0 / unitsPerEm } }, isWhole)
    }

    private func draw(_ glyph: Int, _ depth: Int, _ room: inout Int, _ contours: inout [[PathPoint]]) -> Bool {
        guard depth < 8, glyph >= 0, glyph < glyphs else { return false }
        let size = hasLongLocations ? 4 : 2, scale = hasLongLocations ? 1 : 2
        guard let start = locations.uint(glyph * size, size).map({ $0 * scale }) else { return false }
        guard let end = locations.uint((glyph + 1) * size, size).map({ $0 * scale }) ?? self.size else { return false }
        guard end > start else { return true }
        guard let file = read(start, end - start), let count = file.uint(0, 2) else { return false }
        return count < 0x8000 ? simple(file, count, &room, &contours) : composite(file, depth, &room, &contours)
    }

    private func composite(_ file: FontBytes, _ depth: Int, _ room: inout Int, _ contours: inout [[PathPoint]]) -> Bool {
        var at = 10, flags = 0x20, isWhole = true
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
            var across = PathPoint(1, 0), up = PathPoint(0, 1)
            if factors.count == 4 { (across, up) = (PathPoint(factors[0], factors[1]), PathPoint(factors[2], factors[3])) } else if let last = factors.last { (across.x, up.y) = (factors[0], last) }
            let known = contours.count, x = distance(first), y = distance(second)
            isWhole = draw(part, depth + 1, &room, &contours) && isWhole
            for index in known ..< contours.count {
                contours[index] = contours[index].map { PathPoint(across.x * $0.x + up.x * $0.y + x, across.y * $0.x + up.y * $0.y + y) }
            }
        }
        return isWhole
    }

    private func simple(_ file: FontBytes, _ count: Int, _ room: inout Int, _ contours: inout [[PathPoint]]) -> Bool {
        room -= count
        guard room > 0 else { return false }
        let ends = (0 ..< count).compactMap { file.uint(10 + $0 * 2, 2) }
        guard ends.count == count, let last = ends.last, last < room, zip(ends, ends.dropFirst()).allSatisfy({ $0 < $1 }), let hints = file.uint(10 + count * 2, 2) else { return count == 0 }
        var at = 12 + count * 2 + hints, flags: [Int] = [], points = [PathPoint](repeating: PathPoint(), count: last + 1)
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

    private static func contour(_ points: [PathPoint], _ isOnCurve: [Bool]) -> [PathPoint] {
        let count = points.count, first = isOnCurve.firstIndex(of: true)
        let start = first.map { points[$0] } ?? (points[0] + points[count - 1]) / 2
        var contour = [start], bend: PathPoint?
        func add(_ end: PathPoint) {
            let from = contour[contour.count - 1]
            if let bend {
                let middle: PathPoint = bend * 2
                contour.append((from + middle) / 3)
                contour.append((end + middle) / 3)
            } else {
                let step: PathPoint = (end - from) / 3
                contour.append(from + step)
                contour.append(end - step)
            }
            contour.append(end)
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
