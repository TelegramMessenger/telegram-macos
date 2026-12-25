import Foundation

public struct ChatNeuralMask {
    public let width: Int
    public let height: Int
    private let bytes: [UInt8]

    public init?(width: Int, height: Int, bytes: [UInt8]) {
        let count = width.multipliedReportingOverflow(by: height)
        guard width > 0, height > 0, !count.overflow, bytes.count == count.partialValue else { return nil }
        (self.width, self.height, self.bytes) = (width, height, bytes)
    }

    public init?(coverage: [UInt8], width: Int, height: Int, in target: CGRect, canvas: (width: Int, height: Int)) {
        guard width > 0, height > 0, coverage.count == width * height, target.size.width > 0, target.size.height > 0, canvas.width > 0, canvas.height > 0 else { return nil }
        let columns = Self.spans(source: width, from: Double(target.origin.x), length: Double(target.size.width), canvas: canvas.width)
        let rows = Self.spans(source: height, from: Double(target.origin.y), length: Double(target.size.height), canvas: canvas.height)
        var bytes = [UInt8](repeating: 0, count: canvas.width * canvas.height)
        for (y, row) in rows {
            for (x, column) in columns {
                var sum = 0.0
                for line in row {
                    for cell in column { sum += line.weight * cell.weight * Double(coverage[line.index * width + cell.index]) }
                }
                bytes[y * canvas.width + x] = UInt8(min(255, sum.rounded()))
            }
        }
        self.init(width: canvas.width, height: canvas.height, bytes: bytes)
    }

    private static func spans(source: Int, from origin: Double, length: Double, canvas: Int) -> [(Int, [(index: Int, weight: Double)])] {
        let step = Double(source) / length, limit = Double(canvas)
        let first = Int(min(limit, max(0, origin.rounded(.down)))), last = Int(min(limit, max(0, (origin + length).rounded(.up))))
        return (first ..< max(first, last)).map { pixel in
            let start = max(0, (Double(pixel) - origin) * step), end = min(Double(source), (Double(pixel + 1) - origin) * step)
            guard start < end else { return (pixel, []) }
            return (pixel, (Int(start) ..< min(source, Int(end.rounded(.up)))).map { ($0, (min(end, Double($0 + 1)) - max(start, Double($0))) / step) })
        }
    }

    public func sample(_ x: Float, _ y: Float) -> Float {
        let row = sampleRow(y)
        guard row.valid else { return 0 }
        return sampleAt(x, y0: row.y0, ty: row.ty)
    }

    @inline(__always)
    func sampleRow(_ y: Float) -> (y0: Int, ty: Float, valid: Bool) {
        let v = y - 0.5
        guard v >= -1, v < Float(height) else { return (0, 0, false) }
        let fy = floor(v)
        return (Int(fy), v - fy, true)
    }

    @inline(__always)
    func sampleAt(_ x: Float, y0: Int, ty: Float) -> Float {
        let u = x - 0.5
        guard u >= -1, u < Float(width) else { return 0 }
        let fx = floor(u)
        let tx = u - fx
        let x0 = Int(fx)
        if x0 >= 0 && y0 >= 0 && x0 + 1 < width && y0 + 1 < height {
            let r0 = y0 * width + x0
            let r1 = r0 + width
            let ba = bytes[r0], bb = bytes[r0 + 1], bc = bytes[r1], bd = bytes[r1 + 1]
            if (ba | bb | bc | bd) == 0 { return 0 }
            let a = Float(ba) / 255, b = Float(bb) / 255
            let c = Float(bc) / 255, d = Float(bd) / 255
            let top = a + (b - a) * tx
            let bottom = c + (d - c) * tx
            return top + (bottom - top) * ty
        }
        let t0: Float = (x0 >= 0 && y0 >= 0 && x0 < width && y0 < height) ? Float(bytes[y0 * width + x0]) / 255 : 0
        let t1: Float = (x0 + 1 >= 0 && y0 >= 0 && x0 + 1 < width && y0 < height) ? Float(bytes[y0 * width + x0 + 1]) / 255 : 0
        let b0: Float = (x0 >= 0 && y0 + 1 >= 0 && x0 < width && y0 + 1 < height) ? Float(bytes[(y0 + 1) * width + x0]) / 255 : 0
        let b1: Float = (x0 + 1 >= 0 && y0 + 1 >= 0 && x0 + 1 < width && y0 + 1 < height) ? Float(bytes[(y0 + 1) * width + x0 + 1]) / 255 : 0
        let top = t0 + (t1 - t0) * tx
        let bottom = b0 + (b1 - b0) * tx
        return top + (bottom - top) * ty
    }
}

public struct NeuralRasterOutput {
    public let pixels: NeuralPixels?
    public let rect: CGRect
    public let usesSRGB: Bool
}

public final class NeuralRaster {
    public init() {}
    private struct Box {
        var minX: Int
        var minY: Int
        var maxX: Int
        var maxY: Int

        var isEmpty: Bool {
            return minX >= maxX || minY >= maxY
        }

        func intersection(_ other: Box) -> Box {
            return Box(minX: max(minX, other.minX), minY: max(minY, other.minY), maxX: min(maxX, other.maxX), maxY: min(maxY, other.maxY))
        }

        func union(_ other: Box) -> Box {
            if isEmpty {
                return other
            }
            if other.isEmpty {
                return self
            }
            return Box(minX: min(minX, other.minX), minY: min(minY, other.minY), maxX: max(maxX, other.maxX), maxY: max(maxY, other.maxY))
        }
    }

    static let cutoff = NeuralMosaic.cutoff
    static let fullLimit = 160 * 160

    private var lightScratch: [Float] = []
    private var prismRScratch: [Float] = []
    private var prismGScratch: [Float] = []
    private var prismBScratch: [Float] = []
    private var expScratchF: [Float] = []

    private static func reset(_ buffer: inout [Float], count: Int, limit: Int?) {
        if buffer.count < count || limit.map({ buffer.count > $0 }) == true {
            buffer = [Float](repeating: 0, count: count)
        } else {
            #if compiler(>=6.4) && _endian(little)
            if #available(macOS 26.0, *) {
                var span = buffer.mutableSpan
                for index in 0 ..< count { span[index] = 0 }
                return
            }
            #endif
            for index in 0 ..< count { buffer[index] = 0 }
        }
    }

    private static func ensureF(_ buffer: inout [Float], count: Int) {
        if buffer.count < count {
            buffer = [Float](repeating: 0, count: count)
        }
    }

    @inline(__always)
    private static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - edge0) / (edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }

    private static func reach(_ amount: Float) -> Float {
        let ratio = amount / cutoff
        return ratio > 1 ? sqrt(log(ratio)) : 0
    }

    private static func hash(_ x: Float, _ y: Float) -> Float {
        var px = x * 123.34, py = y * 456.21
        px -= floor(px)
        py -= floor(py)
        let shift = px * (px + 45.32) + py * (py + 45.32)
        px += shift
        py += shift
        let value = px * py
        return value - floor(value)
    }

    private static func noise(_ x: Float, _ y: Float) -> Float {
        let ix = floor(x), iy = floor(y)
        let fx = x - ix, fy = y - iy
        let wx = fx * fx * (3 - 2 * fx), wy = fy * fy * (3 - 2 * fy)
        let a = hash(ix, iy), b = hash(ix + 1, iy), c = hash(ix, iy + 1), d = hash(ix + 1, iy + 1)
        let top = a + (b - a) * wx
        let bottom = c + (d - c) * wx
        return top + (bottom - top) * wy
    }

    private static func fbm(_ x: Float, _ y: Float) -> Float {
        var value: Float = 0
        var amplitude: Float = 0.5
        var px = x, py = y
        for _ in 0 ..< 5 {
            value += amplitude * noise(px, py)
            px = px * 2.03 + 17.1
            py = py * 2.03 + 9.7
            amplitude *= 0.5
        }
        return value
    }

    private typealias Lanes4 = SIMD4<Float>
    private typealias Lanes = SIMD8<Float>

    @inline(__always)
    private static func floor4(_ x: Lanes4) -> Lanes4 {
        let magic = Lanes4(repeating: 12582912.0)
        let r = (x + magic) - magic
        return r - Lanes4.zero.replacing(with: Lanes4(repeating: 1), where: r .> x)
    }

    @inline(__always)
    private static func smoothstep4(_ edge0: Float, _ edge1: Float, _ x: Lanes4) -> Lanes4 {
        let t = pointwiseMin(Lanes4(repeating: 1), pointwiseMax(.zero, (x - edge0) / (edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }

    @inline(__always)
    private static func hash4(_ x: Lanes4, _ y: Lanes4) -> Lanes4 {
        var px = x * 123.34, py = y * 456.21
        px -= floor4(px)
        py -= floor4(py)
        let shift = px * (px + 45.32) + py * (py + 45.32)
        px += shift
        py += shift
        let value = px * py
        return value - floor4(value)
    }

    @inline(__always)
    private static func noise4(_ x: Lanes4, _ y: Lanes4) -> Lanes4 {
        let ix = floor4(x), iy = floor4(y)
        let fx = x - ix, fy = y - iy
        let wx = fx * fx * (3 - 2 * fx), wy = fy * fy * (3 - 2 * fy)
        let a = hash4(ix, iy), b = hash4(ix + 1, iy), c = hash4(ix, iy + 1), d = hash4(ix + 1, iy + 1)
        let top = a + (b - a) * wx
        let bottom = c + (d - c) * wx
        return top + (bottom - top) * wy
    }

    @inline(__always)
    private static func fbm4(_ x: Lanes4, _ y: Lanes4) -> Lanes4 {
        var value = Lanes4.zero
        var amplitude: Float = 0.5
        var px = x, py = y
        for _ in 0 ..< 5 {
            value += amplitude * noise4(px, py)
            px = px * 2.03 + 17.1
            py = py * 2.03 + 9.7
            amplitude *= 0.5
        }
        return value
    }

    @inline(__always)
    private static func quantizeClamped(_ value: Float) -> UInt8 {
        let u = min(255, max(0, value * 255 + 0.5))
        let z = u + 8388608.0
        let r = z - 8388608.0
        return UInt8(truncatingIfNeeded: z.bitPattern &- (r > u ? 1 : 0))
    }

    @inline(__always)
    private static func quantizeUnit(_ value: Float) -> UInt8 {
        let u = value * 255 + 0.5
        let z = u + 8388608.0
        let r = z - 8388608.0
        return UInt8(truncatingIfNeeded: z.bitPattern &- (r > u ? 1 : 0))
    }

    private struct Grid {
        let area: Box
        let columns: Int
        let scale: Float
        let px: Float

        func start(of row: Int) -> Int { (row - area.minY) * columns - area.minX }
        func place(_ index: Int) -> Float { (Float(index) + 0.5) * px }

        func box(_ center: SIMD2<Float>, _ radius: SIMD2<Float>) -> Box {
            NeuralRaster.box(centerX: center.x, centerY: center.y, radiusX: radius.x, radiusY: radius.y, scale: scale).intersection(area)
        }
    }

    @inline(__always)
    private static func covered(_ distance: Float, from low: Float, to high: Float) -> Float {
        distance >= high ? 0 : distance <= low ? 1 : 1 - smoothstep(low, high, distance)
    }

    @inline(__always)
    private static func coveredSquare(_ square: Float, low: Float, high: Float, lowSq: Float, highSq: Float) -> Float {
        if square >= highSq { return 0 }
        if square <= lowSq { return 1 }
        return 1 - smoothstep(low, high, square.squareRoot())
    }

    @inline(__always)
    private static func circleRowRange(centerX: Float, dy2: Float, limit: Float, scale: Float, minX: Int, maxX: Int) -> Range<Int> {
        let rem = limit - dy2
        guard rem >= 0 else { return minX ..< minX }
        let span = rem.squareRoot()
        let lo = max(minX, Int(floor((centerX - span) * scale)) - 1)
        let hi = min(maxX, Int(ceil((centerX + span) * scale)) + 1)
        return lo ..< max(lo, hi)
    }

    @inline(__always)
    private static func trimmedCircleRange(centerX: Float, dy2: Float, limit: Float, grid: Grid, minX: Int, maxX: Int) -> Range<Int> {
        let range = circleRowRange(centerX: centerX, dy2: dy2, limit: limit, scale: grid.scale, minX: minX, maxX: maxX)
        var lo = range.lowerBound, hi = range.upperBound
        while lo < hi {
            let dx = grid.place(lo) - centerX
            if dx * dx + dy2 <= limit { break }
            lo += 1
        }
        while hi > lo {
            let dx = grid.place(hi - 1) - centerX
            if dx * dx + dy2 <= limit { break }
            hi -= 1
        }
        return lo ..< hi
    }

    @inline(__always)
    private static func annulusSegments(centerX: Float, vy2: Float, innerSq: Float, outerSq: Float, grid: Grid, minX: Int, maxX: Int) -> (Range<Int>, Range<Int>) {
        let outerRange = circleRowRange(centerX: centerX, dy2: vy2, limit: outerSq, scale: grid.scale, minX: minX, maxX: maxX)
        guard !outerRange.isEmpty else { return (outerRange, outerRange) }
        let hole = innerSq > vy2 ? (innerSq - vy2).squareRoot() : 0
        guard hole > grid.px else { return (outerRange, outerRange.upperBound ..< outerRange.upperBound) }
        let holeLo = max(outerRange.lowerBound, Int(ceil((centerX - hole) * grid.scale)))
        let holeHi = min(outerRange.upperBound, Int(floor((centerX + hole) * grid.scale)))
        let seg1 = outerRange.lowerBound ..< min(outerRange.upperBound, holeLo)
        let seg2 = max(seg1.upperBound, holeHi) ..< outerRange.upperBound
        return (seg1, seg2)
    }

    @inline(__always)
    private static func segmentRowRange(py: Float, ax: Float, ay: Float, length: Float, radius: Float, limit: Float, originX: Float, scale: Float, minX: Int, maxX: Int) -> Range<Int> {
        guard length >= 1e-2 else { return minX ..< maxX }
        var lo = Float.infinity
        var hi = -Float.infinity
        let py2 = py * py
        if py2 <= limit {
            let s = (limit - py2).squareRoot()
            lo = -s
            hi = s
        }
        let dy1 = py - ay
        let dy12 = dy1 * dy1
        if dy12 <= limit {
            let s = (limit - dy12).squareRoot()
            lo = min(lo, ax - s)
            hi = max(hi, ax + s)
        }
        let boxMinX = min(0, ax) - radius
        let boxMaxX = max(0, ax) + radius
        let spanY = abs(ax) * (radius / length)
        if py >= min(0, ay) - spanY && py <= max(0, ay) + spanY {
            if abs(ay) > 1e-4 * length {
                let mid = py * ax / ay
                let half = radius * length / abs(ay)
                let sLo = max(boxMinX, mid - half)
                let sHi = min(boxMaxX, mid + half)
                if sLo <= sHi {
                    lo = min(lo, sLo)
                    hi = max(hi, sHi)
                }
            } else if py >= min(0, ay) - radius && py <= max(0, ay) + radius {
                lo = min(lo, boxMinX)
                hi = max(hi, boxMaxX)
            }
        }
        guard lo <= hi else { return minX ..< minX }
        let ix0 = max(minX, Int(floor((originX + lo) * scale)) - 1)
        let ix1 = min(maxX, Int(ceil((originX + hi) * scale)) + 1)
        return ix0 ..< max(ix0, ix1)
    }

    private static func addCore(_ core: SIMD4<Float>, _ target: Box, _ grid: Grid, columns: inout [Float], to light: inout [Float]) {
        let width = target.maxX - target.minX
        ensureF(&columns, count: width)
        let inverse = 1 / (core.z * core.z)
        for i in 0 ..< width {
            let dx = grid.place(target.minX + i) - core.x
            columns[i] = exp(-dx * dx * inverse)
        }
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            var dst = light.mutableSpan
            let src = columns.span
            for y in target.minY ..< target.maxY {
                let dy = grid.place(y) - core.y
                let weight = core.w * exp(-dy * dy * inverse)
                guard weight != 0 else { continue }
                let rowStart = grid.start(of: y) + target.minX
                let w = Lanes4(repeating: weight)
                var i = 0
                while i + 4 <= width {
                    let c = Lanes4(src[i], src[i + 1], src[i + 2], src[i + 3])
                    let d = Lanes4(dst[rowStart + i], dst[rowStart + i + 1], dst[rowStart + i + 2], dst[rowStart + i + 3])
                    let r = d + w * c
                    dst[rowStart + i] = r[0]; dst[rowStart + i + 1] = r[1]; dst[rowStart + i + 2] = r[2]; dst[rowStart + i + 3] = r[3]
                    i += 4
                }
                while i < width { dst[rowStart + i] += weight * src[i]; i += 1 }
            }
            return
        }
        #endif
        for y in target.minY ..< target.maxY {
            let dy = grid.place(y) - core.y
            let weight = core.w * exp(-dy * dy * inverse)
            guard weight != 0 else { continue }
            let start = grid.start(of: y) + target.minX
            for index in 0 ..< width { light[start + index] += weight * columns[index] }
        }
    }

    private static func addParticle(_ item: SIMD4<Float>, radius: Float, _ grid: Grid, to light: inout [Float]) {
        let target = grid.box(SIMD2(item.x, item.y), SIMD2(repeating: radius))
        guard !target.isEmpty else { return }
        let low = item.z - grid.px * 0.6, high = item.z + grid.px * 0.6
        let lowSq: Float = low > 0 ? low * low : -1
        let highSq: Float = high > 0 ? high * high : 0
        let inverse = 1 / (item.z * item.z * 2.5)
        let limit = radius * radius
        for y in target.minY ..< target.maxY {
            let dy = grid.place(y) - item.y
            let dy2 = dy * dy
            let range = trimmedCircleRange(centerX: item.x, dy2: dy2, limit: limit, grid: grid, minX: target.minX, maxX: target.maxX)
            guard !range.isEmpty else { continue }
            let start = grid.start(of: y)
            if dy2 >= highSq {
                for x in range {
                    let dx = grid.place(x) - item.x
                    light[start + x] += item.w * (exp(-(dx * dx + dy2) * inverse) * 0.3)
                }
            } else {
                for x in range {
                    let dx = grid.place(x) - item.x
                    let square = dx * dx + dy2
                    light[start + x] += item.w * (coveredSquare(square, low: low, high: high, lowSq: lowSq, highSq: highSq) + exp(-square * inverse) * 0.3)
                }
            }
        }
    }

    private static func addSegment(_ segment: SIMD4<Float>, _ info: SIMD4<Float>, radius: Float, _ grid: Grid, to light: inout [Float], prismR: inout [Float], prismG: inout [Float], prismB: inout [Float], spectral: Bool) {
        let ax = segment.z - segment.x, ay = segment.w - segment.y
        let target = grid.box(SIMD2((segment.x + segment.z) / 2, (segment.y + segment.w) / 2), SIMD2(abs(ax) / 2 + radius, abs(ay) / 2 + radius))
        guard !target.isEmpty else { return }
        let segLenSq = ax * ax + ay * ay
        let segLen = segLenSq.squareRoot()
        let lengthInverse = 1 / max(segLenSq, 1e-5)
        let low = info.y - grid.px * 0.6, high = info.y + grid.px * 0.6
        let lowSq: Float = low > 0 ? low * low : -1
        let highSq: Float = high > 0 ? high * high : 0
        let inverse = 1 / (info.z * info.z)
        let limit = radius * radius
        let hue = spectral && info.w > 0 ? hue(info.w * 6.283) : nil
        for y in target.minY ..< target.maxY {
            let py = grid.place(y) - segment.y
            let range = segmentRowRange(py: py, ax: ax, ay: ay, length: segLen, radius: radius, limit: limit, originX: segment.x, scale: grid.scale, minX: target.minX, maxX: target.maxX)
            guard !range.isEmpty else { continue }
            let start = grid.start(of: y), pyAy = py * ay
            for x in range {
                let px = grid.place(x) - segment.x
                let t = min(1, max(0, (px * ax + pyAy) * lengthInverse))
                let dx = px - ax * t, dy = py - ay * t
                let square = dx * dx + dy * dy
                guard square <= limit else { continue }
                let energy = info.x * (coveredSquare(square, low: low, high: high, lowSq: lowSq, highSq: highSq) * 1.6 + exp(-square * inverse) * 0.55)
                let idx = start + x
                light[idx] += energy
                if let hue {
                    prismR[idx] += energy * hue.x
                    prismG[idx] += energy * hue.y
                    prismB[idx] += energy * hue.z
                }
            }
        }
    }

    private static func addRing(_ ring: SIMD4<Float>, _ info: SIMD4<Float>, width: Float, limits: (inner: Float, outer: Float), _ grid: Grid, to light: inout [Float]) {
        let target = grid.box(SIMD2(ring.x, ring.y), SIMD2(repeating: limits.outer))
        guard !target.isEmpty else { return }
        let wave = Wave(ring, info, width: width, limits: limits)
        let outerSq = wave.outer, innerSq = wave.inner
        let first = Lanes(0, 1, 2, 3, 4, 5, 6, 7)
        if wave.calm == 0 && !wave.hasArcs {
            let radiusVec = Lanes(repeating: wave.radius), farVec = Lanes(repeating: wave.far), strVec = Lanes(repeating: wave.strength)
            for y in target.minY ..< target.maxY {
                let vy = grid.place(y) - ring.y
                let vy2 = vy * vy
                let (seg1, seg2) = annulusSegments(centerX: ring.x, vy2: vy2, innerSq: innerSq, outerSq: outerSq, grid: grid, minX: target.minX, maxX: target.maxX)
                let start = grid.start(of: y), vy2Vec = Lanes(repeating: vy2)
                for seg in [seg1, seg2] where !seg.isEmpty {
                    var x = seg.lowerBound
                    while x + 8 <= seg.upperBound {
                        let vx = (Float(x) + first + 0.5) * grid.px - ring.x
                        let sq = vx * vx + vy2Vec
                        let mask = (sq .>= innerSq) .& (sq .<= outerSq)
                        if any(mask) {
                            let contrib = wave.evalRadial8(sq, mask, radiusVec, farVec, strVec)
                            let base = start + x
                            for lane in 0 ..< 8 where mask[lane] { light[base + lane] += contrib[lane] }
                        }
                        x += 8
                    }
                    while x < seg.upperBound {
                        let vx = grid.place(x) - ring.x
                        let sq = vx * vx + vy2
                        if sq >= innerSq && sq <= outerSq { light[start + x] += wave.evalRadial1(sq) }
                        x += 1
                    }
                }
            }
            return
        }
        var restX = Lanes(), restY = Lanes(), restPlaces = SIMD8<Int>(), rest = 0
        for y in target.minY ..< target.maxY {
            let vy = grid.place(y) - ring.y
            let vy2 = vy * vy
            let (seg1, seg2) = annulusSegments(centerX: ring.x, vy2: vy2, innerSq: innerSq, outerSq: outerSq, grid: grid, minX: target.minX, maxX: target.maxX)
            let start = grid.start(of: y), vyVec = Lanes(repeating: vy)
            for seg in [seg1, seg2] where !seg.isEmpty {
                var x = seg.lowerBound
                while x + 8 <= seg.upperBound {
                    wave.addContiguous8((Float(x) + first + 0.5) * grid.px - ring.x, vyVec, base: start + x, to: &light)
                    x += 8
                }
                while x < seg.upperBound {
                    let vx = grid.place(x) - ring.x
                    let sq = vx * vx + vy2
                    if sq >= innerSq && sq <= outerSq {
                        (restX[rest], restY[rest], restPlaces[rest]) = (vx, vy, start + x)
                        rest += 1
                        if rest == 8 { wave.addScattered8(restX, restY, restPlaces, 8, to: &light); rest = 0 }
                    }
                    x += 1
                }
            }
        }
        if rest > 0 { wave.addScattered8(restX, restY, restPlaces, rest, to: &light) }
    }

    private struct Wave {
        let radius: Float
        let strength: Float
        let calm: Float
        let far: Float
        let minPower: Float
        let inner: Float
        let outer: Float
        let hasArcs: Bool
        let cos: SIMD4<Float>
        let sin: SIMD4<Float>

        init(_ ring: SIMD4<Float>, _ info: SIMD4<Float>, width: Float, limits: (inner: Float, outer: Float)) {
            (radius, strength) = (ring.z, ring.w)
            calm = 1 - info.y
            far = 1 / (width * width * 14)
            minPower = -(24 + log(max(1, abs(ring.w))))
            (inner, outer) = (limits.inner * limits.inner, limits.outer * limits.outer)
            hasArcs = info.z <= 0
            let phases = SIMD4<Float>(info.x * 13, info.x * 6.3, -info.x * 5, -info.x * 11 + ring.z * 0.4)
            cos = SIMD4(Foundation.cos(phases.x), Foundation.cos(phases.y), Foundation.cos(phases.z), Foundation.cos(phases.w))
            sin = SIMD4(Foundation.sin(phases.x), Foundation.sin(phases.y), Foundation.sin(phases.z), Foundation.sin(phases.w))
        }

        @inline(__always)
        func evalRadial1(_ sq: Float) -> Float {
            let distance = sq.squareRoot() - radius
            let p = -distance * distance * far
            guard p > minPower else { return 0 }
            let wide = exp(p)
            let wide2 = wide * wide, wide4 = wide2 * wide2, wide8 = wide4 * wide4
            return strength * (wide8 * wide4 * wide2 * 0.7 + 0.35 * wide)
        }

        @inline(__always)
        func evalRadial8(_ sq: Lanes, _ mask: SIMDMask<SIMD8<Int32>>, _ radiusVec: Lanes, _ farVec: Lanes, _ strVec: Lanes) -> Lanes {
            let distance = sq.squareRoot() - radiusVec
            let power = -distance * distance * farVec
            let active = mask .& (power .> minPower)
            guard any(active) else { return .zero }
            let wide = Lanes(
                active[0] ? exp(power[0]) : 0, active[1] ? exp(power[1]) : 0,
                active[2] ? exp(power[2]) : 0, active[3] ? exp(power[3]) : 0,
                active[4] ? exp(power[4]) : 0, active[5] ? exp(power[5]) : 0,
                active[6] ? exp(power[6]) : 0, active[7] ? exp(power[7]) : 0
            )
            let wide2 = wide * wide, wide4 = wide2 * wide2, wide8 = wide4 * wide4
            return strVec * (wide8 * wide4 * wide2 * 0.7 + 0.35 * wide)
        }

        @inline(__always)
        private func evalContrib8(_ x: Lanes, _ y: Lanes, _ square: Lanes, _ mask: SIMDMask<SIMD8<Int32>>, _ count: Int) -> Lanes {
            let length = square.squareRoot()
            var c1 = x / length, s1 = y / length
            if y[0] == 0 || count < 8 {
                for lane in 0 ..< count where square[lane] == 0 { (c1[lane], s1[lane]) = (1, 0) }
            }
            let c2 = c1 * c1 - s1 * s1, s2 = 2 * c1 * s1
            let c3 = c2 * c1 - s2 * s1, s3 = c2 * s1 + s2 * c1
            let c5 = c3 * c2 - s3 * s2, s5 = c3 * s2 + s3 * c2
            let c7 = c5 * c2 - s5 * s2, s7 = c5 * s2 + s5 * c2
            let c9 = c7 * c2 - s7 * s2, s9 = c7 * s2 + s7 * c2
            let slow: Lanes = 0.08 * (s5 * cos.y + c5 * sin.y), quick: Lanes = 0.05 * (s9 * cos.w + c9 * sin.w)
            let wobble = (slow + quick) * calm
            let distance = length - radius * (1 + wobble)
            let power = -distance * distance * far
            let active = mask .& (power .> minPower)
            let wide: Lanes
            if all(active) {
                wide = Lanes(exp(power[0]), exp(power[1]), exp(power[2]), exp(power[3]), exp(power[4]), exp(power[5]), exp(power[6]), exp(power[7]))
            } else {
                guard any(active) else { return .zero }
                wide = Lanes(
                    active[0] ? exp(power[0]) : 0, active[1] ? exp(power[1]) : 0,
                    active[2] ? exp(power[2]) : 0, active[3] ? exp(power[3]) : 0,
                    active[4] ? exp(power[4]) : 0, active[5] ? exp(power[5]) : 0,
                    active[6] ? exp(power[6]) : 0, active[7] ? exp(power[7]) : 0
                )
            }
            let wide2 = wide * wide, wide4 = wide2 * wide2, wide8 = wide4 * wide4
            let shape: Lanes
            if hasArcs {
                let arcs = (s3 * cos.x + c3 * sin.x) * 0.6 + (s7 * cos.z + c7 * sin.z) * 0.4
                let t = pointwiseMin(Lanes(repeating: 1), pointwiseMax(.zero, (arcs + 0.3) / 1.2))
                shape = 0.25 + 0.75 * (t * t * (3 - 2 * t))
            } else {
                shape = Lanes(repeating: 1)
            }
            return strength * shape * (wide8 * wide4 * wide2 * 0.7 + 0.35 * wide)
        }

        @inline(__always)
        func addContiguous8(_ x: Lanes, _ y: Lanes, base: Int, to light: inout [Float]) {
            let square = x * x + y * y
            let mask = (square .>= inner) .& (square .<= outer)
            guard any(mask) else { return }
            let contrib = evalContrib8(x, y, square, mask, 8)
            light[base] += contrib[0]
            light[base + 1] += contrib[1]
            light[base + 2] += contrib[2]
            light[base + 3] += contrib[3]
            light[base + 4] += contrib[4]
            light[base + 5] += contrib[5]
            light[base + 6] += contrib[6]
            light[base + 7] += contrib[7]
        }

        func addScattered8(_ x: Lanes, _ y: Lanes, _ places: SIMD8<Int>, _ count: Int, to light: inout [Float]) {
            let square = x * x + y * y
            let mask: SIMDMask<SIMD8<Int32>> = [0 < count, 1 < count, 2 < count, 3 < count, 4 < count, 5 < count, 6 < count, 7 < count]
            let contrib = evalContrib8(x, y, square, mask, count)
            for lane in 0 ..< count { light[places[lane]] += contrib[lane] }
        }
    }

    @inline(__always)
    private static func glintEnergy(dx: Float, dy: Float, square: Float, r: Float, px: Float, turn: Float, weight: Float, hot: Float, glow: Float, raysEndSq: Float, hotEnd: Float) -> Float {
        var shine: Float = 0
        if square < raysEndSq {
            let distance = square.squareRoot()
            let base = 0.5 + 0.5 * cos((atan2(dy, dx) + turn) * 6)
            let rays = base * base * base * base * base
            let outline = r * (0.4 + rays * 0.9)
            shine = covered(distance, from: outline - px * 0.5, to: outline + px * 0.5) * 1.5
        }
        if square < hotEnd { shine += exp(-square * hot) * 1.8 }
        return weight * (shine + exp(-square * glow) * 0.45)
    }

    private static func addGlint(_ item: SIMD4<Float>, _ info: SIMD4<Float>, radius: Float, _ grid: Grid, to light: inout [Float], prismR: inout [Float], prismG: inout [Float], prismB: inout [Float], spectral: Bool) {
        let target = grid.box(SIMD2(item.x, item.y), SIMD2(repeating: radius))
        guard !target.isEmpty else { return }
        let px = grid.px
        let r = max(item.z, px * 0.4)
        let hot = 1 / (r * r * 0.32), glow = 1 / (r * r * 7)
        let hue = spectral ? hue(info.y) : nil
        let limit = radius * radius
        let raysEnd = r * 1.31 + px * 0.51
        let raysEndSq = raysEnd * raysEnd
        let hotEnd = 20 / (hot - glow)
        let innerSq = max(raysEndSq, hotEnd)
        for y in target.minY ..< target.maxY {
            let dy = grid.place(y) - item.y
            let dy2 = dy * dy
            let range = trimmedCircleRange(centerX: item.x, dy2: dy2, limit: limit, grid: grid, minX: target.minX, maxX: target.maxX)
            guard !range.isEmpty else { continue }
            let start = grid.start(of: y)
            if dy2 >= innerSq {
                for x in range {
                    let dx = grid.place(x) - item.x
                    let energy = item.w * (exp(-(dx * dx + dy2) * glow) * 0.45)
                    let idx = start + x
                    light[idx] += energy
                    if let hue { prismR[idx] += energy * hue.x; prismG[idx] += energy * hue.y; prismB[idx] += energy * hue.z }
                }
            } else {
                for x in range {
                    let dx = grid.place(x) - item.x
                    let energy = glintEnergy(dx: dx, dy: dy, square: dx * dx + dy2, r: r, px: px, turn: info.x, weight: item.w, hot: hot, glow: glow, raysEndSq: raysEndSq, hotEnd: hotEnd)
                    let idx = start + x
                    light[idx] += energy
                    if let hue { prismR[idx] += energy * hue.x; prismG[idx] += energy * hue.y; prismB[idx] += energy * hue.z }
                }
            }
        }
    }

    private static func hue(_ angle: Float) -> SIMD3<Float> {
        SIMD3(0.5 + 0.5 * cos(angle), 0.5 + 0.5 * cos(angle + 2.094), 0.5 + 0.5 * cos(angle + 4.189))
    }

    @inline(__always)
    private static func rowActiveBounds(coreX: Float, toCoreY2: Float, ey2: Float, bound: Float, farthest: Float, reachX: Float, grid: Grid) -> (lo: Int, hi: Int, innerLo: Int, innerHi: Int) {
        var lo = grid.area.minX, hi = grid.area.maxX
        if bound > 0 {
            let r = circleRowRange(centerX: coreX, dy2: toCoreY2, limit: farthest, scale: grid.scale, minX: lo, maxX: hi)
            lo = r.lowerBound; hi = r.upperBound
        }
        if lo < hi {
            let span = (1 - ey2).squareRoot() * reachX
            lo = max(lo, Int(floor((coreX - span) * grid.scale)) - 1)
            hi = min(hi, Int(ceil((coreX + span) * grid.scale)) + 1)
        }
        guard lo < hi else { return (lo, lo, lo, lo) }
        guard ey2 < 0.6084 else { return (lo, hi, hi, hi) }
        let inSpan = (0.6084 - ey2).squareRoot() * reachX
        var innerLo = max(lo, Int(ceil((coreX - inSpan) * grid.scale)))
        var innerHi = min(hi, Int(floor((coreX + inSpan) * grid.scale)))
        while innerLo < innerHi {
            let ex = (grid.place(innerLo) - coreX) / reachX
            if ex * ex + ey2 <= 0.6084 { break }
            innerLo += 1
        }
        while innerHi > innerLo {
            let ex = (grid.place(innerHi - 1) - coreX) / reachX
            if ex * ex + ey2 <= 0.6084 { break }
            innerHi -= 1
        }
        return (lo, hi, innerLo, innerHi)
    }

    #if compiler(>=6.4) && _endian(little)
    @available(macOS 26.0, *)
    @inline(__always)
    private static func drawSpanSegment(src: Span<Float>, dst: inout MutableSpan<UInt8>, start: Int, from r0: Int, to r1: Int, interior: Bool, bound: Float, farthest: Float, faint: Float, faintVec: Lanes4, coreX: Float, toCoreY2: Float, reachX: Float, ey2: Float, px: Float, cx: Float, cy: Float, cz: Float, cw: Float, unitColor: Bool) {
        if interior && bound <= 0 && unitColor {
            var x = r0
            while x + 4 <= r1 {
                let base = start + x
                let lit4 = Lanes4(src[base], src[base + 1], src[base + 2], src[base + 3])
                if any(lit4 .> faintVec) {
                    for lane in 0 ..< 4 {
                        let lit = lit4[lane]
                        guard lit > faint else { continue }
                        let a = (1 - exp(-lit * 1.05)) * cw
                        let p = (base + lane) * 4
                        dst[p] = quantizeUnit(cz * a); dst[p + 1] = quantizeUnit(cy * a); dst[p + 2] = quantizeUnit(cx * a); dst[p + 3] = quantizeUnit(a)
                    }
                }
                x += 4
            }
            while x < r1 {
                let lit = src[start + x]
                if lit > faint {
                    let a = (1 - exp(-lit * 1.05)) * cw
                    let p = (start + x) * 4
                    dst[p] = quantizeUnit(cz * a); dst[p + 1] = quantizeUnit(cy * a); dst[p + 2] = quantizeUnit(cx * a); dst[p + 3] = quantizeUnit(a)
                }
                x += 1
            }
            return
        }
        @inline(__always)
        func emit(_ xi: Int, _ lit: Float) {
            let toCoreX = (Float(xi) + 0.5) * px - coreX
            if bound > 0 && toCoreX * toCoreX + toCoreY2 > farthest { return }
            var a = 1 - exp(-lit * 1.05)
            if !interior {
                let ex = toCoreX / reachX
                let spread = ex * ex + ey2
                if spread > 0.6084 {
                    if spread >= 1 { return }
                    a *= 1 - smoothstep(0.78, 1, spread.squareRoot())
                }
            }
            a *= cw
            let p = (start + xi) * 4
            if unitColor {
                dst[p] = quantizeUnit(cz * a); dst[p + 1] = quantizeUnit(cy * a); dst[p + 2] = quantizeUnit(cx * a); dst[p + 3] = quantizeUnit(a)
            } else {
                dst[p] = quantizeClamped(cz * a); dst[p + 1] = quantizeClamped(cy * a); dst[p + 2] = quantizeClamped(cx * a); dst[p + 3] = quantizeClamped(a)
            }
        }
        var x = r0
        while x + 4 <= r1 {
            let base = start + x
            let lit4 = Lanes4(src[base], src[base + 1], src[base + 2], src[base + 3])
            if any(lit4 .> faintVec) {
                for lane in 0 ..< 4 {
                    let lit = lit4[lane]
                    if lit > faint { emit(x + lane, lit) }
                }
            }
            x += 4
        }
        while x < r1 {
            let lit = src[start + x]
            if lit > faint { emit(x, lit) }
            x += 1
        }
    }
    #endif

    private static func draw(_ light: [Float], core: SIMD4<Float>, bound: Float, color: SIMD4<Float>, reach: SIMD2<Float>, _ grid: Grid, to pixels: inout [UInt8]) {
        let area = grid.area
        let farthest = bound > 0 ? bound * bound : Float.greatestFiniteMagnitude
        let faint = 0.49 / (1.05 * 255 * max(1, abs(color.w)) * max(1, max(abs(color.x), max(abs(color.y), abs(color.z)))))
        let unitColor = color.x >= 0 && color.x <= 1 && color.y >= 0 && color.y <= 1 && color.z >= 0 && color.z <= 1 && color.w >= 0 && color.w <= 1
        let cx = color.x, cy = color.y, cz = color.z, cw = color.w
        let reachX = reach.x, reachY = reach.y
        let faintVec = Lanes4(repeating: faint)
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            let src = light.span
            var dst = pixels.mutableSpan
            for y in area.minY ..< area.maxY {
                let toCoreY = grid.place(y) - core.y
                let toCoreY2 = toCoreY * toCoreY
                guard toCoreY2 <= farthest else { continue }
                let ey = toCoreY / reachY
                let ey2 = ey * ey
                guard ey2 < 1 else { continue }
                let b = rowActiveBounds(coreX: core.x, toCoreY2: toCoreY2, ey2: ey2, bound: bound, farthest: farthest, reachX: reachX, grid: grid)
                guard b.lo < b.hi else { continue }
                let start = grid.start(of: y)
                if b.innerLo < b.innerHi {
                    if b.lo < b.innerLo {
                        Self.drawSpanSegment(src: src, dst: &dst, start: start, from: b.lo, to: b.innerLo, interior: false, bound: bound, farthest: farthest, faint: faint, faintVec: faintVec, coreX: core.x, toCoreY2: toCoreY2, reachX: reachX, ey2: ey2, px: grid.px, cx: cx, cy: cy, cz: cz, cw: cw, unitColor: unitColor)
                    }
                    Self.drawSpanSegment(src: src, dst: &dst, start: start, from: b.innerLo, to: b.innerHi, interior: true, bound: bound, farthest: farthest, faint: faint, faintVec: faintVec, coreX: core.x, toCoreY2: toCoreY2, reachX: reachX, ey2: ey2, px: grid.px, cx: cx, cy: cy, cz: cz, cw: cw, unitColor: unitColor)
                    if b.innerHi < b.hi {
                        Self.drawSpanSegment(src: src, dst: &dst, start: start, from: b.innerHi, to: b.hi, interior: false, bound: bound, farthest: farthest, faint: faint, faintVec: faintVec, coreX: core.x, toCoreY2: toCoreY2, reachX: reachX, ey2: ey2, px: grid.px, cx: cx, cy: cy, cz: cz, cw: cw, unitColor: unitColor)
                    }
                } else {
                    Self.drawSpanSegment(src: src, dst: &dst, start: start, from: b.lo, to: b.hi, interior: false, bound: bound, farthest: farthest, faint: faint, faintVec: faintVec, coreX: core.x, toCoreY2: toCoreY2, reachX: reachX, ey2: ey2, px: grid.px, cx: cx, cy: cy, cz: cz, cw: cw, unitColor: unitColor)
                }
            }
            return
        }
        #endif
        for y in area.minY ..< area.maxY {
            let toCoreY = grid.place(y) - core.y
            let toCoreY2 = toCoreY * toCoreY
            guard toCoreY2 <= farthest else { continue }
            let ey = toCoreY / reachY
            let ey2 = ey * ey
            guard ey2 < 1 else { continue }
            let b = rowActiveBounds(coreX: core.x, toCoreY2: toCoreY2, ey2: ey2, bound: bound, farthest: farthest, reachX: reachX, grid: grid)
            guard b.lo < b.hi else { continue }
            let start = grid.start(of: y)
            for x in b.lo ..< b.hi {
                let lit = light[start + x]
                guard lit > faint else { continue }
                let interior = x >= b.innerLo && x < b.innerHi
                var a = 1 - exp(-lit * 1.05)
                if !interior || bound > 0 {
                    let toCoreX = grid.place(x) - core.x
                    guard bound <= 0 || toCoreX * toCoreX + toCoreY2 <= farthest else { continue }
                    if !interior {
                        let ex = toCoreX / reachX
                        let spread = ex * ex + ey2
                        if spread > 0.6084 {
                            guard spread < 1 else { continue }
                            a *= 1 - smoothstep(0.78, 1, spread.squareRoot())
                        }
                    }
                }
                a *= cw
                let p = (start + x) * 4
                if unitColor {
                    pixels[p] = quantizeUnit(cz * a); pixels[p + 1] = quantizeUnit(cy * a); pixels[p + 2] = quantizeUnit(cx * a); pixels[p + 3] = quantizeUnit(a)
                } else {
                    pixels[p] = quantizeClamped(cz * a); pixels[p + 1] = quantizeClamped(cy * a); pixels[p + 2] = quantizeClamped(cx * a); pixels[p + 3] = quantizeClamped(a)
                }
            }
        }
    }

    @inline(__always)
    private static func edge(_ x: Float, _ y: Float) -> Float {
        let spread = x * x + y * y
        return spread <= 0.6084 ? 1 : 1 - smoothstep(0.78, 1, sqrt(spread))
    }

    @inline(__always)
    private static func put(_ red: Float, _ green: Float, _ blue: Float, _ alpha: Float, at place: Int, to pixels: inout [UInt8]) {
        pixels[place + 3] = quantizeClamped(alpha)
        pixels[place + 2] = quantizeClamped(red * alpha)
        pixels[place + 1] = quantizeClamped(green * alpha)
        pixels[place] = quantizeClamped(blue * alpha)
    }

    private static func star(_ angle: Float) -> Float {
        let first = 0.5 + 0.5 * cos(angle * 7 + 0.4)
        let second = 0.5 + 0.5 * cos(angle * 11 - 1.1)
        let first2 = first * first, second2 = second * second
        let second5 = second2 * second2 * second
        return first2 * first2 * first2 * first * 0.42 + second5 * second5 * 0.22
    }

    private struct MorphRow {
        let py: Float
        let toCoreY2: Float
        let ey: Float
        let ey2: Float
        let vy: Float
        let vy2: Float
        let lo: Int
        let hi: Int
        let edgeInnerLo: Int
        let edgeInnerHi: Int
        let actLo: Int
        let actHi: Int
        let solidLo: Int
        let solidHi: Int
        let rowNeedsFbm: Bool
        let rowReveal: Float
        let maskRow: (y0: Int, ty: Float, valid: Bool)
    }

    @inline(__always)
    private static func planMorphRow(y: Int, core: SIMD4<Float>, bound: Float, farthest: Float, reach: SIMD2<Float>, disk: SIMD4<Float>, mark: SIMD4<Float>, radius: Float, hasFlare: Bool, revealGate: Float, activeOuterSq: Float, solidDiskSq: Float, centerPixelY: Float, markScale: Float, mask: ChatNeuralMask?, grid: Grid) -> MorphRow? {
        let py = grid.place(y)
        let toCoreY = py - core.y
        let toCoreY2 = toCoreY * toCoreY
        guard toCoreY2 <= farthest else { return nil }
        let ey = toCoreY / reach.y
        let ey2 = ey * ey
        guard ey2 < 1 else { return nil }
        let b = rowActiveBounds(coreX: core.x, toCoreY2: toCoreY2, ey2: ey2, bound: bound, farthest: farthest, reachX: reach.x, grid: grid)
        guard b.lo < b.hi else { return nil }
        let vy = py - disk.y
        let vy2 = vy * vy
        let my = centerPixelY + ((Float(y) + 0.5) - centerPixelY) * markScale
        let maskRow: (y0: Int, ty: Float, valid: Bool) = mask?.sampleRow(my) ?? (0, 0, false)
        let rowNeedsFbm: Bool
        let rowReveal: Float
        if mask == nil || !maskRow.valid {
            rowNeedsFbm = false; rowReveal = 0
        } else if !hasFlare {
            rowNeedsFbm = false; rowReveal = mark.x
        } else if mark.x >= 1 {
            rowNeedsFbm = false; rowReveal = 1
        } else if revealGate == 0 {
            rowNeedsFbm = false; rowReveal = 0
        } else {
            let baseFront = mark.x * 1.6 - 0.8 + vy / radius
            if baseFront >= 0.4001 {
                rowNeedsFbm = false; rowReveal = revealGate
            } else if baseFront <= -0.4001 {
                rowNeedsFbm = false; rowReveal = 0
            } else {
                rowNeedsFbm = true; rowReveal = 0
            }
        }
        let actLo: Int, actHi: Int
        if vy2 <= activeOuterSq {
            let r = circleRowRange(centerX: disk.x, dy2: vy2, limit: activeOuterSq, scale: grid.scale, minX: b.lo, maxX: b.hi)
            actLo = r.lowerBound; actHi = r.upperBound
        } else {
            actLo = b.hi; actHi = b.hi
        }
        var solidLo = actHi, solidHi = actHi
        if solidDiskSq >= 0 && vy2 < solidDiskSq && b.innerLo < b.innerHi {
            let sSpan = (solidDiskSq - vy2).squareRoot()
            var sLo = max(max(actLo, b.innerLo), Int(ceil((disk.x - sSpan) * grid.scale)))
            var sHi = min(min(actHi, b.innerHi), Int(floor((disk.x + sSpan) * grid.scale)))
            if bound > 0 && sLo < sHi {
                let fSpan = (farthest - toCoreY2).squareRoot()
                sLo = max(sLo, Int(ceil((core.x - fSpan) * grid.scale)))
                sHi = min(sHi, Int(floor((core.x + fSpan) * grid.scale)))
            }
            while sLo < sHi {
                let pxv = grid.place(sLo)
                let dx = pxv - disk.x, cx = pxv - core.x
                if dx * dx + vy2 <= solidDiskSq && (bound <= 0 || cx * cx + toCoreY2 <= farthest) { break }
                sLo += 1
            }
            while sHi > sLo {
                let pxv = grid.place(sHi - 1)
                let dx = pxv - disk.x, cx = pxv - core.x
                if dx * dx + vy2 <= solidDiskSq && (bound <= 0 || cx * cx + toCoreY2 <= farthest) { break }
                sHi -= 1
            }
            if sLo < sHi { solidLo = sLo; solidHi = sHi }
        }
        return MorphRow(py: py, toCoreY2: toCoreY2, ey: ey, ey2: ey2, vy: vy, vy2: vy2, lo: b.lo, hi: b.hi, edgeInnerLo: b.innerLo, edgeInnerHi: b.innerHi, actLo: actLo, actHi: actHi, solidLo: solidLo, solidHi: solidHi, rowNeedsFbm: rowNeedsFbm, rowReveal: rowReveal, maskRow: maskRow)
    }

    @inline(__always)
    private static func applyPrism(_ red: inout Float, _ green: inout Float, _ blue: inout Float, pR: Float, pG: Float, pB: Float, weight: Float) {
        guard pR != 0 || pG != 0 || pB != 0 else { return }
        let top = max(1, max(pR, max(pG, pB)))
        let amount = min(0.72, (pR * pR + pG * pG + pB * pB).squareRoot() * 0.48) * weight
        red += (0.4 + pR / top * 0.6 - red) * amount
        green += (0.4 + pG / top * 0.6 - green) * amount
        blue += (0.4 + pB / top * 0.6 - blue) * amount
    }

    private static func drawMorph(_ frame: ChatNeuralFrame, light: [Float], prismR: [Float]?, prismG: [Float]?, prismB: [Float]?, color: SIMD4<Float>, mask: ChatNeuralMask?, reach: SIMD2<Float>, _ grid: Grid, to pixels: inout [UInt8]) {
        let area = grid.area, px = grid.px, core = frame.core
        let farthest = frame.bound > 0 ? frame.bound * frame.bound : Float.greatestFiniteMagnitude
        let faint = 0.49 / (1.05 * 255 * max(1, abs(color.w)) * max(1, max(abs(color.x), max(abs(color.y), abs(color.z)))))
        let disk = frame.disk, mark = frame.mark, flare = frame.flare
        let radius = max(disk.z, 0.001)
        let markScale = 1 / max(mark.z, 0.01)
        let centerPixelX = disk.x * grid.scale, centerPixelY = disk.y * grid.scale
        let hasFlare = flare.w > 0
        let elapsed = flare.w - 1
        let hasStar = flare.y != 0
        let hasPrism = prismR != nil
        let haloDenom = radius * radius * 0.035
        let phi1 = elapsed * 1.7, phi2 = -elapsed * 1.1
        let haloAmp = abs(flare.x) * 1.8 + abs(flare.z) * 0.42
        let haloLimitPow: Float = (hasFlare && haloAmp > 0) ? max(20, log(haloAmp / max(faint * 1e-6, 1e-30))) : 0
        let hasHalo = haloLimitPow > 0
        let maxHaloFactor = max(Float(0), flare.x * 1.8) + max(Float(0), flare.z * 0.42)
        let minHaloFactor = min(Float(0), flare.x * 1.8) + min(Float(0), flare.z * 0.42)
        let positiveHalo = minHaloFactor >= 0 && maxHaloFactor > 0
        let haloHalfFaintPow: Float = positiveHalo ? log((faint * 0.5) / maxHaloFactor) : -Float.greatestFiniteMagnitude
        let maxOutline = hasStar ? radius * (1 + max(0, flare.y) * 0.6401) : radius
        let minOutline = hasStar ? radius * (1 + min(0, flare.y) * 0.6401) : radius
        let diskOuter = maxOutline + px * 0.5
        let diskOuterSq = diskOuter * diskOuter
        let solidDisk = minOutline - px * 0.5
        let solidDiskSq: Float = (disk.w == 1 && solidDisk > 0) ? solidDisk * solidDisk : -1
        let haloCut: Float = hasHalo ? (haloLimitPow * haloDenom).squareRoot() : 0
        let activeOuter = hasHalo ? max(diskOuter, maxOutline + haloCut) : diskOuter
        let activeOuterSq = activeOuter * activeOuter
        let haloInner = max(0, minOutline - haloCut)
        let haloInnerSq = haloInner * haloInner
        let revealGate = hasFlare ? (mark.x >= 1 ? Float(1) : smoothstep(0, 0.14, mark.x)) : mark.x
        let first4 = Lanes4(0, 1, 2, 3)
        let faintVec = Lanes4(repeating: faint)
        let pxHalf = px * 0.5
        let nonNegColor = color.x >= 0 && color.y >= 0 && color.z >= 0 && color.w >= 0
        let solidB = quantizeClamped(color.z * color.w)
        let solidG = quantizeClamped(color.y * color.w)
        let solidR = quantizeClamped(color.x * color.w)
        let solidA = quantizeClamped(color.w)

        @inline(__always)
        func evalMorphPixel(x: Int, row: MorphRow, lit: Float, pR: Float, pG: Float, pB: Float) -> (r: Float, g: Float, b: Float, a: Float, valid: Bool) {
            let pxv = grid.place(x)
            let vx = pxv - disk.x
            let distSq = vx * vx + row.vy2
            let inDisk = distSq <= diskOuterSq
            let inHalo = hasHalo && distSq >= haloInnerSq && distSq <= activeOuterSq
            if !inDisk && !inHalo && lit <= faint && nonNegColor { return (0, 0, 0, 0, false) }
            let toCoreX = pxv - core.x
            if frame.bound > 0 && toCoreX * toCoreX + row.toCoreY2 > farthest { return (0, 0, 0, 0, false) }
            let e: Float
            if x >= row.edgeInnerLo && x < row.edgeInnerHi {
                e = 1
            } else {
                let ex = toCoreX / reach.x
                let spread = ex * ex + row.ey2
                if spread >= 1 { return (0, 0, 0, 0, false) }
                e = spread <= 0.6084 ? 1 : 1 - smoothstep(0.78, 1, spread.squareRoot())
            }
            var red = color.x, green = color.y, blue = color.z
            var total = lit
            var pr = pR, pg = pG, pb = pB
            var fill: Float = 0
            if inDisk || inHalo {
                let around = distSq.squareRoot()
                let angle: Float
                let outline: Float
                if hasStar {
                    angle = atan2(row.vy, vx)
                    outline = radius * (1 + star(angle) * flare.y)
                } else {
                    angle = 0
                    outline = radius
                }
                if inDisk && disk.w != 0 {
                    fill = covered(around, from: outline - pxHalf, to: outline + pxHalf) * disk.w
                }
                if inHalo {
                    let rim = around - outline
                    let rimPow = -rim * rim / haloDenom
                    if fill == 0 && nonNegColor && positiveHalo && lit <= faint * 0.5 && rimPow <= haloHalfFaintPow {
                        return (0, 0, 0, 0, false)
                    }
                    if rimPow > -haloLimitPow {
                        let halo = exp(rimPow)
                        if fill == 0 && nonNegColor && positiveHalo && lit + halo * maxHaloFactor <= faint {
                            return (0, 0, 0, 0, false)
                        }
                        if flare.z == 0 {
                            total += halo * (flare.x * 1.8)
                        } else {
                            let ang = hasStar ? angle : atan2(row.vy, vx)
                            let wave = 0.5 + 0.5 * sin(ang * 5 + phi1) * sin(ang * 9 + phi2)
                            let patches = wave * wave * wave
                            total += halo * (flare.x * 1.8 + flare.z * (0.08 + patches * 0.34))
                            if hasPrism {
                                let tint = halo * patches * flare.z * 0.3
                                if tint != 0 {
                                    let a2 = ang * 2
                                    pr += tint * (0.5 + 0.5 * cos(a2))
                                    pg += tint * (0.5 + 0.5 * cos(a2 + 2.094))
                                    pb += tint * (0.5 + 0.5 * cos(a2 + 4.189))
                                }
                            }
                        }
                    } else if fill == 0 && nonNegColor && lit <= faint {
                        return (0, 0, 0, 0, false)
                    }
                }
            }
            var alpha = (total != 0 ? 1 - exp(-total * 1.05) : 0) * e
            fill *= e
            if fill > 0 {
                let ink: Float
                if let mask, row.maskRow.valid && (row.rowNeedsFbm || row.rowReveal != 0) {
                    ink = mask.sampleAt(centerPixelX + ((Float(x) + 0.5) - centerPixelX) * markScale, y0: row.maskRow.y0, ty: row.maskRow.ty)
                } else {
                    ink = 0
                }
                if ink != 0 {
                    var reveal = row.rowReveal
                    if row.rowNeedsFbm {
                        let grain = fbm(vx / radius * 6, row.vy / radius * 6 + elapsed * 0.12)
                        let front = mark.x * 1.6 - 0.8 + row.vy / radius + (grain - 0.5) * 0.36
                        reveal = smoothstep(-0.22, 0.22, front) * revealGate
                    }
                    alpha = alpha * (1 - fill) + fill * (1 - ink * reveal)
                } else {
                    alpha = alpha * (1 - fill) + fill
                }
            }
            let outAlpha = alpha * color.w
            if outAlpha <= 0 && nonNegColor { return (0, 0, 0, 0, false) }
            if hasPrism { applyPrism(&red, &green, &blue, pR: pr, pG: pg, pB: pb, weight: 1 - fill) }
            return (red, green, blue, outAlpha, true)
        }

        for y in area.minY ..< area.maxY {
            guard let row = planMorphRow(y: y, core: core, bound: frame.bound, farthest: farthest, reach: reach, disk: disk, mark: mark, radius: radius, hasFlare: hasFlare, revealGate: revealGate, activeOuterSq: activeOuterSq, solidDiskSq: solidDiskSq, centerPixelY: centerPixelY, markScale: markScale, mask: mask, grid: grid) else { continue }
            let start = grid.start(of: y)
            let extRanges = row.actLo < row.actHi ? [row.lo ..< row.actLo, row.actHi ..< row.hi] : [row.lo ..< row.hi]
            for seg in extRanges where !seg.isEmpty {
                var x = seg.lowerBound
                while x + 4 <= seg.upperBound {
                    let base = start + x
                    let lit4 = Lanes4(light[base], light[base + 1], light[base + 2], light[base + 3])
                    if !nonNegColor || any(lit4 .> faintVec) {
                        for lane in 0 ..< 4 {
                            let lit = lit4[lane]
                            if nonNegColor && lit <= faint { continue }
                            let xi = x + lane
                            let toCoreX = grid.place(xi) - core.x
                            if frame.bound > 0 && toCoreX * toCoreX + row.toCoreY2 > farthest { continue }
                            let e = (xi >= row.edgeInnerLo && xi < row.edgeInnerHi) ? Float(1) : edge(toCoreX / reach.x, row.ey)
                            let a = (1 - exp(-lit * 1.05)) * e * color.w
                            if nonNegColor && a <= 0 { continue }
                            let idx = base + lane
                            var red = color.x, green = color.y, blue = color.z
                            if let prismR, let prismG, let prismB {
                                applyPrism(&red, &green, &blue, pR: prismR[idx], pG: prismG[idx], pB: prismB[idx], weight: 1)
                            }
                            put(red, green, blue, a, at: idx * 4, to: &pixels)
                        }
                    }
                    x += 4
                }
                while x < seg.upperBound {
                    let idx = start + x
                    let lit = light[idx]
                    if !nonNegColor || lit > faint {
                        let toCoreX = grid.place(x) - core.x
                        if frame.bound <= 0 || toCoreX * toCoreX + row.toCoreY2 <= farthest {
                            let e = (x >= row.edgeInnerLo && x < row.edgeInnerHi) ? Float(1) : edge(toCoreX / reach.x, row.ey)
                            let a = (1 - exp(-lit * 1.05)) * e * color.w
                            if !nonNegColor || a > 0 {
                                var red = color.x, green = color.y, blue = color.z
                                if let prismR, let prismG, let prismB {
                                    applyPrism(&red, &green, &blue, pR: prismR[idx], pG: prismG[idx], pB: prismB[idx], weight: 1)
                                }
                                put(red, green, blue, a, at: idx * 4, to: &pixels)
                            }
                        }
                    }
                    x += 1
                }
            }
            if row.actLo < row.actHi {
                let ringRanges = row.solidLo < row.solidHi ? [row.actLo ..< row.solidLo, row.solidHi ..< row.actHi] : [row.actLo ..< row.actHi]
                for seg in ringRanges where !seg.isEmpty {
                    for x in seg {
                        let idx = start + x
                        let pR: Float = prismR?[idx] ?? 0, pG: Float = prismG?[idx] ?? 0, pB: Float = prismB?[idx] ?? 0
                        let res = evalMorphPixel(x: x, row: row, lit: light[idx], pR: pR, pG: pG, pB: pB)
                        if res.valid { put(res.r, res.g, res.b, res.a, at: idx * 4, to: &pixels) }
                    }
                }
            }
            if row.solidLo < row.solidHi {
                if !row.rowNeedsFbm {
                    if let mask, row.maskRow.valid && row.rowReveal != 0 {
                        for x in row.solidLo ..< row.solidHi {
                            let ink = mask.sampleAt(centerPixelX + ((Float(x) + 0.5) - centerPixelX) * markScale, y0: row.maskRow.y0, ty: row.maskRow.ty)
                            let p = (start + x) * 4
                            if ink == 0 {
                                pixels[p] = solidB; pixels[p + 1] = solidG; pixels[p + 2] = solidR; pixels[p + 3] = solidA
                            } else {
                                let a = (1 - ink * row.rowReveal) * color.w
                                if !nonNegColor || a > 0 { put(color.x, color.y, color.z, a, at: p, to: &pixels) }
                            }
                        }
                    } else {
                        for x in row.solidLo ..< row.solidHi {
                            let p = (start + x) * 4
                            pixels[p] = solidB; pixels[p + 1] = solidG; pixels[p + 2] = solidR; pixels[p + 3] = solidA
                        }
                    }
                } else if let mask {
                    let vyTerm = row.vy / radius
                    let vyFbm = Lanes4(repeating: vyTerm * 6 + elapsed * 0.12)
                    var x = row.solidLo
                    while x + 4 <= row.solidHi {
                        let i0 = mask.sampleAt(centerPixelX + ((Float(x) + 0.5) - centerPixelX) * markScale, y0: row.maskRow.y0, ty: row.maskRow.ty)
                        let i1 = mask.sampleAt(centerPixelX + ((Float(x + 1) + 0.5) - centerPixelX) * markScale, y0: row.maskRow.y0, ty: row.maskRow.ty)
                        let i2 = mask.sampleAt(centerPixelX + ((Float(x + 2) + 0.5) - centerPixelX) * markScale, y0: row.maskRow.y0, ty: row.maskRow.ty)
                        let i3 = mask.sampleAt(centerPixelX + ((Float(x + 3) + 0.5) - centerPixelX) * markScale, y0: row.maskRow.y0, ty: row.maskRow.ty)
                        if i0 == 0 && i1 == 0 && i2 == 0 && i3 == 0 {
                            for lane in 0 ..< 4 {
                                let p = (start + x + lane) * 4
                                pixels[p] = solidB; pixels[p + 1] = solidG; pixels[p + 2] = solidR; pixels[p + 3] = solidA
                            }
                        } else {
                            let inks = Lanes4(i0, i1, i2, i3)
                            let vx = (Float(x) + first4 + 0.5) * grid.px - disk.x
                            let grain = fbm4(vx / radius * 6, vyFbm)
                            let rev = smoothstep4(-0.22, 0.22, mark.x * 1.6 - 0.8 + vyTerm + (grain - 0.5) * 0.36) * revealGate
                            for lane in 0 ..< 4 {
                                let ink = inks[lane], r = rev[lane]
                                let p = (start + x + lane) * 4
                                if ink == 0 || r == 0 {
                                    pixels[p] = solidB; pixels[p + 1] = solidG; pixels[p + 2] = solidR; pixels[p + 3] = solidA
                                } else {
                                    let a = (1 - ink * r) * color.w
                                    if !nonNegColor || a > 0 { put(color.x, color.y, color.z, a, at: p, to: &pixels) }
                                }
                            }
                        }
                        x += 4
                    }
                    while x < row.solidHi {
                        let ink = mask.sampleAt(centerPixelX + ((Float(x) + 0.5) - centerPixelX) * markScale, y0: row.maskRow.y0, ty: row.maskRow.ty)
                        let p = (start + x) * 4
                        if ink == 0 {
                            pixels[p] = solidB; pixels[p + 1] = solidG; pixels[p + 2] = solidR; pixels[p + 3] = solidA
                        } else {
                            let vx = grid.place(x) - disk.x
                            let grain = fbm(vx / radius * 6, vyTerm * 6 + elapsed * 0.12)
                            let r = smoothstep(-0.22, 0.22, mark.x * 1.6 - 0.8 + vyTerm + (grain - 0.5) * 0.36) * revealGate
                            let a = (1 - ink * r) * color.w
                            if !nonNegColor || a > 0 { put(color.x, color.y, color.z, a, at: p, to: &pixels) }
                        }
                        x += 1
                    }
                }
            }
        }
    }

    private static func box(centerX: Float, centerY: Float, radiusX: Float, radiusY: Float, scale: Float) -> Box {
        return Box(minX: Int(floor((centerX - radiusX) * scale)), minY: Int(floor((centerY - radiusY) * scale)), maxX: Int(ceil((centerX + radiusX) * scale)) + 1, maxY: Int(ceil((centerY + radiusY) * scale)) + 1)
    }

    private func coreBox(_ frame: ChatNeuralFrame, scale: Float) -> Box? {
        let core = frame.core
        guard core.w > 0, core.z > 0 else {
            return nil
        }
        let radius = core.z * NeuralRaster.reach(core.w)
        return Self.box(centerX: core.x, centerY: core.y, radiusX: radius, radiusY: radius, scale: scale)
    }

    private func particleRadius(_ item: SIMD4<Float>, px: Float) -> Float {
        return max(item.z + px * 0.6, item.z * sqrt(2.5) * NeuralRaster.reach(abs(item.w) * 0.3))
    }

    private func segmentRadius(_ info: SIMD4<Float>, px: Float) -> Float {
        return max(info.y + px * 0.6, info.z * NeuralRaster.reach(abs(info.x) * 0.55))
    }

    private func ringWidth(_ ring: SIMD4<Float>, info: SIMD4<Float>, px: Float) -> Float {
        return info.z > 0 ? info.z : max(px * 0.7, ring.z * 0.06)
    }

    private func ringOuter(_ ring: SIMD4<Float>, info: SIMD4<Float>, px: Float) -> (inner: Float, outer: Float) {
        let width = ringWidth(ring, info: info, px: px)
        let spread = width * sqrt(14) * NeuralRaster.reach(abs(ring.w) * 1.05)
        let wobble = 0.13 * abs(1 - info.y) * abs(ring.z)
        return (max(0, abs(ring.z) - wobble - spread), abs(ring.z) + wobble + spread)
    }

    private func glintRadius(_ item: SIMD4<Float>, px: Float) -> Float {
        let r = max(item.z, px * 0.4)
        return max(r * 1.3 + px * 0.5, r * sqrt(7) * NeuralRaster.reach(abs(item.w) * 3.75))
    }

    private func spriteBox(_ item: SIMD4<Float>, _ pose: SIMD4<Float>, px: Float, scale: Float) -> Box {
        let extentX = item.z * pose.z + px, extentY = item.z + px
        let radiusX = abs(pose.x) * extentX + abs(pose.y) * extentY
        let radiusY = abs(pose.y) * extentX + abs(pose.x) * extentY
        return Self.box(centerX: item.x, centerY: item.y, radiusX: radiusX, radiusY: radiusY, scale: scale)
    }

    private func region(_ frame: ChatNeuralFrame, full: Box, scale: Float, px: Float, morphing: Bool) -> Box {
        if morphing || full.maxX * full.maxY <= NeuralRaster.fullLimit {
            return full
        }
        var main = Box(minX: 0, minY: 0, maxX: 0, maxY: 0)
        if let core = coreBox(frame, scale: scale) {
            main = main.union(core)
        }
        for item in frame.particles {
            let radius = particleRadius(item, px: px)
            main = main.union(Self.box(centerX: item.x, centerY: item.y, radiusX: radius, radiusY: radius, scale: scale))
        }
        for (segment, info) in zip(frame.segments, frame.segmentInfo) {
            let radius = segmentRadius(info, px: px)
            main = main.union(Self.box(centerX: (segment.x + segment.z) / 2, centerY: (segment.y + segment.w) / 2, radiusX: abs(segment.z - segment.x) / 2 + radius, radiusY: abs(segment.w - segment.y) / 2 + radius, scale: scale))
        }
        for (ring, info) in zip(frame.rings, frame.ringInfo) {
            let outer = ringOuter(ring, info: info, px: px).outer
            main = main.union(Self.box(centerX: ring.x, centerY: ring.y, radiusX: outer, radiusY: outer, scale: scale))
        }
        for item in frame.glints {
            let radius = glintRadius(item, px: px)
            main = main.union(Self.box(centerX: item.x, centerY: item.y, radiusX: radius, radiusY: radius, scale: scale))
        }
        if frame.bound > 0 {
            main = main.intersection(Self.box(centerX: frame.core.x, centerY: frame.core.y, radiusX: frame.bound, radiusY: frame.bound, scale: scale))
        }
        var result = main
        if frame.sprites.count >= 2 {
            for index in 0 ..< frame.sprites.count / 2 {
                result = result.union(spriteBox(frame.sprites[index * 2], frame.sprites[index * 2 + 1], px: px, scale: scale))
            }
        }
        return result.intersection(full)
    }

    public func render(_ frame: ChatNeuralFrame, components: SIMD4<Float>, srgb: SIMD4<Float>, size: CGSize, scale: CGFloat, mask: ChatNeuralMask?) -> NeuralRasterOutput {
        let width = max(1, Int(max(1, size.width * scale))), height = max(1, Int(max(1, size.height * scale)))
        let full = Box(minX: 0, minY: 0, maxX: width, maxY: height)
        let s = Float(scale)
        let px = 1 / s
        let morphing = frame.disk.w != 0 || frame.flare.w > 0
        let area = region(frame, full: full, scale: s, px: px, morphing: morphing)
        guard !area.isEmpty else {
            return NeuralRasterOutput(pixels: nil, rect: CGRect(origin: CGPoint(x: 0, y: 0), size: CGSize(width: 0, height: 0)), usesSRGB: false)
        }
        let rw = area.maxX - area.minX, rh = area.maxY - area.minY
        let count = rw * rh
        var light = lightScratch, prismR = prismRScratch, prismG = prismGScratch, prismB = prismBScratch, expF = expScratchF
        (lightScratch, prismRScratch, prismGScratch, prismBScratch, expScratchF) = ([], [], [], [], [])
        defer { (lightScratch, prismRScratch, prismGScratch, prismBScratch, expScratchF) = (light, prismR, prismG, prismB, expF) }
        Self.reset(&light, count: count, limit: max(count * 4, Self.fullLimit))
        let luminance = srgb.x * 0.2126 + srgb.y * 0.7152 + srgb.z * 0.0722
        let spectral = frame.flare.w > 0 && luminance > 0.5
        let color = spectral ? srgb : components
        if spectral {
            Self.reset(&prismR, count: count, limit: nil)
            Self.reset(&prismG, count: count, limit: nil)
            Self.reset(&prismB, count: count, limit: nil)
        }

        let grid = Grid(area: area, columns: rw, scale: s, px: px)
        let core = frame.core
        if let target = coreBox(frame, scale: s)?.intersection(area), !target.isEmpty {
            Self.addCore(core, target, grid, columns: &expF, to: &light)
        }
        for item in frame.particles where item.w != 0 && item.z > 0 {
            Self.addParticle(item, radius: particleRadius(item, px: px), grid, to: &light)
        }
        for (segment, info) in zip(frame.segments, frame.segmentInfo) where info.x != 0 {
            Self.addSegment(segment, info, radius: segmentRadius(info, px: px), grid, to: &light, prismR: &prismR, prismG: &prismG, prismB: &prismB, spectral: spectral)
        }
        for (ring, info) in zip(frame.rings, frame.ringInfo) where ring.w != 0 {
            Self.addRing(ring, info, width: ringWidth(ring, info: info, px: px), limits: ringOuter(ring, info: info, px: px), grid, to: &light)
        }
        for (item, info) in zip(frame.glints, frame.glintInfo) where item.w != 0 {
            Self.addGlint(item, info, radius: glintRadius(item, px: px), grid, to: &light, prismR: &prismR, prismG: &prismG, prismB: &prismB, spectral: spectral)
        }

        let bytesPerRow = rw * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * rh)
        let viewWidth = Float(width) / s, viewHeight = Float(height) / s
        let reach = SIMD2(max(1, max(core.x, viewWidth - core.x)), max(1, max(core.y, viewHeight - core.y)))
        if morphing {
            Self.drawMorph(frame, light: light, prismR: spectral ? prismR : nil, prismG: spectral ? prismG : nil, prismB: spectral ? prismB : nil, color: color, mask: mask, reach: reach, grid, to: &pixels)
        } else {
            Self.draw(light, core: core, bound: frame.bound, color: color, reach: reach, grid, to: &pixels)
        }

        drawSprites(frame.sprites, color: color, area: area, pixels: &pixels, bytesPerRow: bytesPerRow, scale: s, viewWidth: viewWidth, viewHeight: viewHeight)

        let rectX: CGFloat = CGFloat(area.minX) / scale
        let rectY: CGFloat = CGFloat(area.minY) / scale
        let rectWidth: CGFloat = CGFloat(rw) / scale
        let rectHeight: CGFloat = CGFloat(rh) / scale
        let origin = CGPoint(x: rectX, y: rectY)
        let extent = CGSize(width: rectWidth, height: rectHeight)
        let rect = CGRect(origin: origin, size: extent)
        return NeuralRasterOutput(pixels: NeuralPixels(bytes: pixels, width: rw, height: rh), rect: rect, usesSRGB: spectral)
    }

    @inline(__always)
    private static func rotatedRowRange(qy: Float, ux: Float, uy: Float, limitX: Float, limitY: Float, originX: Float, scale: Float, minX: Int, maxX: Int) -> Range<Int> {
        var lo = -Float.infinity
        var hi = Float.infinity
        if abs(ux) > 1e-7 {
            let a = (-limitX - uy * qy) / ux
            let b = (limitX - uy * qy) / ux
            lo = max(lo, min(a, b))
            hi = min(hi, max(a, b))
        } else if abs(uy * qy) > limitX {
            return minX ..< minX
        }
        if abs(uy) > 1e-7 {
            let a = (ux * qy - limitY) / uy
            let b = (ux * qy + limitY) / uy
            lo = max(lo, min(a, b))
            hi = min(hi, max(a, b))
        } else if abs(ux * qy) > limitY {
            return minX ..< minX
        }
        guard lo <= hi else { return minX ..< minX }
        let ix0 = max(minX, Int(floor((originX + lo) * scale)) - 1)
        let ix1 = min(maxX, Int(ceil((originX + hi) * scale)) + 1)
        return ix0 ..< max(ix0, ix1)
    }

    @inline(__always)
    private static func spriteCover(localX: Float, localY: Float, extentX: Float, extentY: Float, minExtent: Float, mode: Float, pxAa: Float, lineLowSq: Float, lineHighSq: Float, ellipseLowSq: Float, ellipseHighSq: Float) -> Float {
        if mode > 1.5 {
            let ax = max(abs(localX) - (extentX - extentY), 0)
            let d2 = ax * ax + localY * localY
            guard d2 < lineHighSq else { return 0 }
            return d2 <= lineLowSq ? 1 : 1 - smoothstep(-pxAa, pxAa, d2.squareRoot() - extentY)
        } else if mode > 0 {
            let nx = localX / extentX, ny = localY / extentY
            let r2 = nx * nx + ny * ny
            guard r2 < 1 else { return 0 }
            let fade: Float = r2 <= 0.5625 ? 1 : 1 - smoothstep(0.75, 1, r2.squareRoot())
            return exp(-r2 * 3.2) * fade
        } else {
            let nx = localX / extentX, ny = localY / extentY
            let r2 = nx * nx + ny * ny
            guard r2 < ellipseHighSq else { return 0 }
            return r2 <= ellipseLowSq ? 1 : 1 - smoothstep(-pxAa, pxAa, (r2.squareRoot() - 1) * minExtent)
        }
    }

    private func drawSprites(_ sprites: [SIMD4<Float>], color: SIMD4<Float>, area: Box, pixels: inout [UInt8], bytesPerRow: Int, scale: Float, viewWidth: Float, viewHeight: Float) {
        let count = sprites.count / 2
        guard count > 0 else { return }
        let px = 1 / scale
        let pxAa = px * 0.6
        for index in 0 ..< count {
            let item = sprites[index * 2], pose = sprites[index * 2 + 1]
            let target = spriteBox(item, pose, px: px, scale: scale).intersection(area)
            guard !target.isEmpty else { continue }
            let extentX = item.z * pose.z, extentY = item.z
            let limitX = extentX + px, limitY = extentY + px
            let determinant = pose.x * pose.x + pose.y * pose.y
            guard determinant > 0 else { continue }
            let ux = pose.x / determinant, uy = pose.y / determinant
            let mode = pose.w
            let minExtent = min(extentX, extentY)
            let lineLow = extentY - pxAa - 1e-4, lineHigh = extentY + pxAa + 1e-4
            let lineLowSq: Float = lineLow > 0 ? lineLow * lineLow : -1
            let lineHighSq: Float = lineHigh > 0 ? lineHigh * lineHigh : 0
            let ellLow = minExtent > 0 ? 1 - pxAa / minExtent - 1e-4 : -1
            let ellHigh = minExtent > 0 ? 1 + pxAa / minExtent + 1e-4 : Float.greatestFiniteMagnitude
            let ellLowSq: Float = ellLow > 0 ? ellLow * ellLow : -1
            let ellHighSq = ellHigh * ellHigh
            for y in target.minY ..< target.maxY {
                let py = (Float(y) + 0.5) * px
                let qy = py - item.y
                let range = Self.rotatedRowRange(qy: qy, ux: ux, uy: uy, limitX: limitX, limitY: limitY, originX: item.x, scale: scale, minX: target.minX, maxX: target.maxX)
                guard !range.isEmpty else { continue }
                let gapY = min(py, viewHeight - py)
                let row = (y - area.minY) * bytesPerRow - area.minX * 4
                let uyQy = uy * qy, uxQy = ux * qy
                for x in range {
                    let pxv = (Float(x) + 0.5) * px
                    let qx = pxv - item.x
                    let localX = ux * qx + uyQy
                    let localY = -uy * qx + uxQy
                    guard abs(localX) <= limitX, abs(localY) <= limitY else { continue }
                    let cover = Self.spriteCover(localX: localX, localY: localY, extentX: extentX, extentY: extentY, minExtent: minExtent, mode: mode, pxAa: pxAa, lineLowSq: lineLowSq, lineHighSq: lineHighSq, ellipseLowSq: ellLowSq, ellipseHighSq: ellHighSq)
                    guard cover > 0 else { continue }
                    let gap = min(min(pxv, viewWidth - pxv), gapY)
                    let edge: Float = gap >= 26 ? 1 : NeuralRaster.smoothstep(0, 26, gap)
                    let alpha = min(1, max(0, cover * item.w * edge)) * color.w
                    guard alpha > 0 else { continue }
                    let out = row + x * 4
                    let keep = 1 - alpha
                    pixels[out] = Self.quantizeClamped(color.z * alpha + Float(pixels[out]) / 255 * keep)
                    pixels[out + 1] = Self.quantizeClamped(color.y * alpha + Float(pixels[out + 1]) / 255 * keep)
                    pixels[out + 2] = Self.quantizeClamped(color.x * alpha + Float(pixels[out + 2]) / 255 * keep)
                    pixels[out + 3] = Self.quantizeClamped(alpha + Float(pixels[out + 3]) / 255 * keep)
                }
            }
        }
    }
}
