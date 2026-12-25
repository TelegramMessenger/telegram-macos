import Foundation

struct SvgBox {
    private static let most = 1e8

    let columns: Range<Int>, rows: Range<Int>
    var count: Int { columns.count * rows.count }

    init(_ columns: Range<Int>, _ rows: Range<Int>) { (self.columns, self.rows) = (columns, rows) }

    init(from low: SvgPoint, to high: SvgPoint) {
        func side(_ value: Double) -> Int { Int(max(-Self.most, min(Self.most, value.isFinite ? value : 0))) }
        let left = side(low.x), top = side(low.y)
        self.init(left ..< max(left, side(high.x)), top ..< max(top, side(high.y)))
    }

    func clamped(to other: SvgBox) -> SvgBox { SvgBox(columns.clamped(to: other.columns), rows.clamped(to: other.rows)) }
    func moved(_ x: Int, _ y: Int) -> SvgBox { SvgBox(columns.lowerBound + x ..< columns.upperBound + x, rows.lowerBound + y ..< rows.upperBound + y) }
    func grown(_ reach: SvgPoint) -> SvgBox {
        let x = Int(min(Self.most, reach.x)), y = Int(min(Self.most, reach.y))
        return SvgBox(columns.lowerBound - x ..< columns.upperBound + x, rows.lowerBound - y ..< rows.upperBound + y)
    }

    func union(_ other: SvgBox) -> SvgBox {
        if count == 0 { return other }
        if other.count == 0 { return self }
        return SvgBox(min(columns.lowerBound, other.columns.lowerBound) ..< max(columns.upperBound, other.columns.upperBound), min(rows.lowerBound, other.rows.lowerBound) ..< max(rows.upperBound, other.rows.upperBound))
    }
}

final class SvgFilm {
    typealias Light = SIMD4<Float>
    typealias Line = [SIMD4<Int32>]

    let box: SvgBox, isLinear: Bool
    private let pixels: [SIMD4<UInt16>], store: SvgStore, hold: SvgHold

    init?(_ box: SvgBox, isLinear: Bool, _ store: SvgStore, cost: Int = 2, _ draw: (inout [SIMD4<UInt16>]) -> Void) {
        guard store.allows(pixels: box.count * cost), let hold = store.hold(box.count * 8) else { return nil }
        var pixels = [SIMD4<UInt16>](repeating: .zero, count: box.count)
        draw(&pixels)
        (self.box, self.isLinear, self.pixels, self.store, self.hold) = (box, isLinear, pixels, store, hold)
    }

    private init(_ box: SvgBox, _ same: SvgFilm) { (self.box, isLinear, pixels, store, hold) = (box, same.isLinear, same.pixels, same.store, same.hold) }

    private func light(_ row: Int, _ column: Int) -> Light {
        guard box.rows.contains(row), box.columns.contains(column) else { return .zero }
        return Self.light(pixels[(row - box.rows.lowerBound) * box.columns.count + column - box.columns.lowerBound])
    }

    private static func light(_ level: SIMD4<UInt16>) -> Light { SIMD4(Float(level.x), Float(level.y), Float(level.z), Float(level.w)) / 65535 }

    static func level(_ light: Light) -> SIMD4<UInt16> {
        let color = light.replacing(with: 0, where: .!(light .>= 0)), top = Light(repeating: min(1, color.w))
        return Self.whole(color.replacing(with: top, where: color .> top) * 65535)
    }

    private static func whole(_ value: Light) -> SIMD4<UInt16> {
        let sum = value + 8_388_608
        return SIMD4(UInt16(truncatingIfNeeded: sum.x.bitPattern), UInt16(truncatingIfNeeded: sum.y.bitPattern), UInt16(truncatingIfNeeded: sum.z.bitPattern), UInt16(truncatingIfNeeded: sum.w.bitPattern))
    }

    func mapped(in box: SvgBox? = nil, isLinear: Bool? = nil, cost: Int = 2, _ change: (Light) -> Light) -> SvgFilm? {
        let box = self.box.clamped(to: box ?? self.box)
        return SvgFilm(box, isLinear: isLinear ?? self.isLinear, store, cost: cost) { pixels in
            var place = 0
            for row in box.rows {
                var from = (row - self.box.rows.lowerBound) * self.box.columns.count + box.columns.lowerBound - self.box.columns.lowerBound
                for _ in box.columns {
                    pixels[place] = Self.level(change(Self.light(self.pixels[from])))
                    (place, from) = (place + 1, from + 1)
                }
            }
        }
    }

    func joined(_ other: SvgFilm, in box: SvgBox, _ change: (Light, Light) -> Light) -> SvgFilm? {
        SvgFilm(box, isLinear: isLinear, store, cost: 3) { pixels in
            var place = 0
            for row in box.rows {
                for column in box.columns {
                    pixels[place] = Self.level(change(light(row, column), other.light(row, column)))
                    place += 1
                }
            }
        }
    }

    func moved(_ offset: SvgPoint, in box: SvgBox) -> SvgFilm? {
        let whole = SvgPoint(offset.x.rounded(.down), offset.y.rounded(.down)), part = SIMD2(Float(offset.x - whole.x), Float(offset.y - whole.y))
        guard abs(whole.x) < 1e8, abs(whole.y) < 1e8 else { return empty() }
        let x = Int(whole.x), y = Int(whole.y), room = self.box.moved(x, y), isWhole = part == .zero, target = (isWhole ? room : room.union(room.moved(1, 1))).clamped(to: box)
        if isWhole, target.count == room.count { return SvgFilm(room, self) }
        return SvgFilm(target, isLinear: isLinear, store, cost: isWhole ? 2 : 4) { pixels in
            var place = 0
            for row in target.rows {
                for column in target.columns {
                    var color = light(row - y, column - x)
                    if !isWhole {
                        let upper = color * (1 - part.x) + light(row - y, column - x - 1) * part.x, lower = light(row - y - 1, column - x) * (1 - part.x) + light(row - y - 1, column - x - 1) * part.x
                        color = upper * (1 - part.y) + lower * part.y
                    }
                    pixels[place] = Self.level(color)
                    place += 1
                }
            }
        }
    }

    private func empty() -> SvgFilm? { SvgFilm(SvgBox(0 ..< 0, 0 ..< 0), isLinear: isLinear, store) { _ in } }

    func tiled(_ tile: SvgBox, in box: SvgBox) -> SvgFilm? {
        SvgFilm(tile.count == 0 ? SvgBox(0 ..< 0, 0 ..< 0) : box, isLinear: isLinear, store) { pixels in
            func place(_ index: Int, _ range: Range<Int>) -> Int {
                let rest = (index - range.lowerBound) % range.count
                return range.lowerBound + (rest < 0 ? rest + range.count : rest)
            }
            var target = 0
            for row in box.rows where tile.count > 0 {
                let from = place(row, tile.rows)
                for column in box.columns {
                    pixels[target] = Self.level(light(from, place(column, tile.columns)))
                    target += 1
                }
            }
        }
    }

    func texture() -> SvgTexture? {
        SvgTexture(width: box.columns.count, height: box.rows.count, store: store) { place in
            let light = Self.light(self.pixels[place]) * 255 + 0.5
            return SIMD4(UInt8(light.x), UInt8(light.y), UInt8(light.z), UInt8(light.w))
        }
    }
}

extension SvgFilm {
    func blurredAndTurned(_ size: Double, into range: Range<Int>) -> SvgFilm? {
        let size = min(4096, size)
        guard size >= 2 else {
            let reach = Int((size * 3).rounded(.up)), weights = (0 ... reach).map { size > 0 ? Float(exp(-Double($0 * $0) / (2 * size * size))) : 1 }, sum = weights.dropFirst().reduce(weights[0]) { $0 + $1 * 2 }
            return swept(reach: reach, into: range) { Self.weigh(&$0, weights.map { $0 / sum }) }
        }
        let width = Int((size * 3 * (2 * Double.pi).squareRoot() / 4 + 0.5).rounded(.down)), half = width / 2, isOdd = width % 2 == 1
        return swept(reach: half * 3, into: range) { line in
            Self.average(&line, before: half, after: isOdd ? half : half - 1)
            Self.average(&line, before: isOdd ? half : half - 1, after: half)
            Self.average(&line, before: half, after: half)
        }
    }

    func spread(_ size: SvgPoint, isWider: Bool, in box: SvgBox) -> SvgFilm? {
        func turn(_ size: Double) -> (reach: Int, change: (inout Line) -> Void) {
            let reach = Int(max(0, min(4096, size.rounded())))
            return (reach, { Self.extreme(&$0, reach: reach, isWider: isWider) })
        }
        let wide = turn(size.x), high = turn(size.y)
        return swept(reach: wide.reach, into: box.columns, cost: 8, wide.change)?.swept(reach: high.reach, into: box.rows, cost: 8, high.change)
    }

    private func swept(reach: Int, into range: Range<Int>, cost: Int = 3, _ change: (inout Line) -> Void) -> SvgFilm? {
        let columns = range.clamped(to: box.columns.lowerBound - reach ..< box.columns.upperBound + reach), start = max(box.columns.lowerBound, columns.lowerBound) - reach
        let end = max(start, min(box.columns.upperBound, columns.upperBound) + reach), known = box.columns.clamped(to: start ..< end), height = box.rows.count
        guard box.count > 0, !columns.isEmpty else { return empty() }
        guard store.allows(pixels: height * (end - start) * cost) else { return nil }
        return SvgFilm(SvgBox(box.rows, columns), isLinear: isLinear, store) { result in
            var line = Line()
            for row in 0 ..< height {
                line.removeAll(keepingCapacity: true)
                line.append(contentsOf: repeatElement(.zero, count: known.lowerBound - start))
                let from = row * box.columns.count - box.columns.lowerBound
                for column in known {
                    let level = pixels[from + column]
                    line.append(SIMD4(Int32(level.x), Int32(level.y), Int32(level.z), Int32(level.w)))
                }
                line.append(contentsOf: repeatElement(.zero, count: end - known.upperBound))
                change(&line)
                var place = row
                for column in columns {
                    if column >= start, column < end {
                        let value = line[column - start]
                        result[place] = SIMD4(UInt16(truncatingIfNeeded: value.x), UInt16(truncatingIfNeeded: value.y), UInt16(truncatingIfNeeded: value.z), UInt16(truncatingIfNeeded: value.w))
                    }
                    place += height
                }
            }
        }
    }

    private static func rounded(_ value: Light) -> SIMD4<Int32> {
        let level = whole(value)
        return SIMD4(Int32(level.x), Int32(level.y), Int32(level.z), Int32(level.w))
    }

    private static func average(_ line: inout Line, before: Int, after: Int) {
        let old = line, share = 1 / Float(before + after + 1)
        var sum = SIMD4<Int32>.zero
        for index in 0 ..< min(after, old.count) { sum &+= old[index] }
        for index in old.indices {
            if index + after < old.count { sum &+= old[index + after] }
            if index > before { sum &-= old[index - before - 1] }
            line[index] = rounded(SIMD4(Float(sum.x), Float(sum.y), Float(sum.z), Float(sum.w)) * share)
        }
    }

    private static func weigh(_ line: inout Line, _ weights: [Float]) {
        guard weights.count > 1 else { return }
        let old = line.map { SIMD4(Float($0.x), Float($0.y), Float($0.z), Float($0.w)) }
        for index in old.indices {
            var sum = old[index] * weights[0]
            for step in 1 ..< weights.count {
                if index >= step { sum += old[index - step] * weights[step] }
                if index + step < old.count { sum += old[index + step] * weights[step] }
            }
            line[index] = rounded(sum)
        }
    }

    private static func extreme(_ line: inout Line, reach: Int, isWider: Bool) {
        guard reach > 0 else { return }
        func pick(_ a: SIMD4<Int32>, _ b: SIMD4<Int32>) -> SIMD4<Int32> { isWider ? a.replacing(with: b, where: b .> a) : a.replacing(with: b, where: b .< a) }
        let size = reach * 2 + 1, count = line.count
        var ahead = line, behind = line
        for index in ahead.indices.dropFirst() where index % size != 0 { ahead[index] = pick(ahead[index], ahead[index - 1]) }
        for index in behind.indices.dropLast().reversed() where (index + 1) % size != 0 { behind[index] = pick(behind[index], behind[index + 1]) }
        for index in line.indices {
            let low = max(0, index - reach), high = min(count - 1, index + reach)
            if !isWider, high - low < reach * 2 {
                line[index] = .zero
            } else {
                line[index] = low % size == 0 ? ahead[high] : low / size == high / size ? behind[low] : pick(behind[low], ahead[high])
            }
        }
    }
}
