import Foundation

public struct NeuralPixels {
    public let bytes: [UInt8]
    public let width: Int
    public let height: Int

    public init?(bytes: [UInt8], width: Int, height: Int) {
        guard width > 0, height > 0, bytes.count == width * height * 4 else {
            return nil
        }
        self.bytes = bytes
        self.width = width
        self.height = height
    }
}

public final class NeuralMosaic {
    private struct Tile {
        let position: SIMD2<Float>
        let color: SIMD3<Float>
        let tint: SIMD3<Float>
        let inside: Float
        let radius: Float
    }

    private struct Grid {
        let size: CGSize
        let center: SIMD2<Float>
        let radius: Float
        let cell: Float
        let rowMin: Int
        let columnMin: Int
        let rows: Int
        let columns: Int
        let tiles: [Tile]
    }

    private struct Fields {
        var bolts: [Float] = []
        var body: [Float] = []
        var glow: [Float] = []
        var flyR: [Float] = []
        var flyG: [Float] = []
        var flyB: [Float] = []
        var glowR: [Float] = []
        var glowG: [Float] = []
        var glowB: [Float] = []
        var boltsDirty = false
        var piecesDirty = false
        var boltsMinIdx = 0
        var boltsMaxIdx = 0
        var piecesMinIdx = 0
        var piecesMaxIdx = 0
        var boltsMinY = 0
        var boltsMaxY = 0
        var piecesMinY = 0
        var piecesMaxY = 0

        private static func zeroRange(_ buffer: inout [Float], from start: Int, to end: Int) {
            guard start < end else { return }
            #if compiler(>=6.4) && _endian(little)
            if #available(macOS 26.0, *) {
                var span = buffer.mutableSpan
                for index in start ..< end { span[index] = 0 }
                return
            }
            #endif
            for index in start ..< end { buffer[index] = 0 }
        }

        mutating func prepareBolts(_ count: Int) {
            if bolts.count != count {
                bolts = [Float](repeating: 0, count: count)
            } else if boltsDirty && boltsMinIdx < boltsMaxIdx {
                Self.zeroRange(&bolts, from: boltsMinIdx, to: min(count, boltsMaxIdx))
            }
            boltsDirty = false
            boltsMinIdx = count
            boltsMaxIdx = 0
            boltsMinY = Int.max
            boltsMaxY = 0
        }

        mutating func preparePieces(_ count: Int) {
            if body.count != count {
                let empty = [Float](repeating: 0, count: count)
                body = empty
                glow = empty
                flyR = empty
                flyG = empty
                flyB = empty
                glowR = empty
                glowG = empty
                glowB = empty
            } else if piecesDirty && piecesMinIdx < piecesMaxIdx {
                let lo = piecesMinIdx, hi = min(count, piecesMaxIdx)
                Self.zeroRange(&body, from: lo, to: hi)
                Self.zeroRange(&glow, from: lo, to: hi)
                Self.zeroRange(&flyR, from: lo, to: hi)
                Self.zeroRange(&flyG, from: lo, to: hi)
                Self.zeroRange(&flyB, from: lo, to: hi)
                Self.zeroRange(&glowR, from: lo, to: hi)
                Self.zeroRange(&glowG, from: lo, to: hi)
                Self.zeroRange(&glowB, from: lo, to: hi)
            }
            piecesDirty = false
            piecesMinIdx = count
            piecesMaxIdx = 0
            piecesMinY = Int.max
            piecesMaxY = 0
        }
    }

    private struct TileSpan {
        let runEnd: Int
        let active: Bool
        let posX: Float
        let dy2: Float
        let low: Float
        let high: Float
        let lowSq: Float
        let highSq: Float
        let inside: Float
        let tintR: Float
        let tintG: Float
        let tintB: Float
        let solidB: UInt8
        let solidG: UInt8
        let solidR: UInt8
        let solidA: UInt8
    }

    public static let cutoff: Float = 1e-4

    public var source: NeuralPixels? {
        didSet { grid = nil }
    }
    private var grid: Grid?
    private var fields = Fields()
    private var vacancyScratch: [Float] = []

    public init() {}

    @inline(__always)
    public static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - edge0) / (edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }

    public static func homes(size: CGSize, radius: Float, cell: Float) -> [SIMD2<Float>] {
        guard cell > 0, radius > 0 else {
            return []
        }
        let center = SIMD2(Float(size.width / 2), Float(size.height / 2))
        let span = Int((radius / cell).rounded(.up)) + 1
        var tiles: [SIMD2<Float>] = []
        for row in -span ... span {
            let shift: Float = abs(row) % 2 == 1 ? 0.5 : 0
            for column in -span - 1 ... span + 1 {
                let local = SIMD2(Float(column) + 0.5 + shift, Float(row) + 0.5) * cell
                if NeuralVector.length(local) < radius * 0.9 {
                    tiles.append(center + local)
                }
            }
        }
        return tiles
    }

    @inline(__always)
    private static func root(_ value: Float) -> Float { value.squareRoot() }

    private static func luminance(_ color: SIMD3<Float>) -> Float {
        return color.x * 0.299 + color.y * 0.587 + color.z * 0.114
    }

    private func sample(_ source: NeuralPixels, _ u: Float, _ v: Float) -> SIMD3<Float> {
        let x = u * Float(source.width) - 0.5, y = v * Float(source.height) - 0.5
        let fx = floor(x), fy = floor(y)
        let tx = x - fx, ty = y - fy
        func texel(_ column: Int, _ row: Int) -> SIMD3<Float> {
            let cx = min(max(column, 0), source.width - 1), cy = min(max(row, 0), source.height - 1)
            let index = (cy * source.width + cx) * 4
            return SIMD3(Float(source.bytes[index]), Float(source.bytes[index + 1]), Float(source.bytes[index + 2])) / 255
        }
        let x0 = Int(fx), y0 = Int(fy)
        let top = texel(x0, y0) + (texel(x0 + 1, y0) - texel(x0, y0)) * tx
        let bottom = texel(x0, y0 + 1) + (texel(x0 + 1, y0 + 1) - texel(x0, y0 + 1)) * tx
        return top + (bottom - top) * ty
    }

    private func makeGrid(size: CGSize, center: SIMD2<Float>, radius: Float, cell: Float) -> Grid? {
        if let grid, grid.size.width == size.width, grid.size.height == size.height, grid.center == center, grid.radius == radius, grid.cell == cell {
            return grid
        }
        guard cell > 0, radius > 0, let source else {
            return nil
        }
        let rowMin = Int(floor((0 - center.y) / cell)) - 1
        let rowMax = Int(floor((Float(size.height) - center.y) / cell)) + 1
        let columnMin = Int(floor((0 - center.x) / cell)) - 2
        let columnMax = Int(floor((Float(size.width) - center.x) / cell)) + 2
        let rows = rowMax - rowMin + 1, columns = columnMax - columnMin + 1
        var tiles: [Tile] = []
        tiles.reserveCapacity(rows * columns)
        for row in rowMin ... rowMax {
            let shift: Float = Float(abs(row) % 2) * 0.5
            for column in columnMin ... columnMax {
                let position = center + SIMD2(Float(column) + 0.5 + shift, Float(row) + 0.5) * cell
                let normal = (position - center) / radius
                let color = sample(source, normal.x * 0.5 + 0.5, normal.y * 0.5 + 0.5)
                let luminance = Self.luminance(color)
                let depth = Self.root(max(0, 1 - NeuralVector.dot(normal, normal)))
                let inside = 1 - Self.smoothstep(0.92, 1, NeuralVector.length(normal))
                let tint = pointwiseMin(SIMD3(repeating: 1), color * (0.6 + 0.4 * Self.smoothstep(0.5, 0.95, luminance)))
                tiles.append(Tile(position: position, color: color, tint: tint, inside: inside, radius: cell * (0.2 + 0.2 * Self.root(luminance)) * (0.7 + 0.3 * depth)))
            }
        }
        let grid = Grid(size: size, center: center, radius: radius, cell: cell, rowMin: rowMin, columnMin: columnMin, rows: rows, columns: columns, tiles: tiles)
        self.grid = grid
        return grid
    }

    @inline(__always)
    private func tileIndex(_ grid: Grid, x: Float, y: Float) -> Int? {
        let gx = (x - grid.center.x) / grid.cell, gy = (y - grid.center.y) / grid.cell
        let row = floor(gy)
        let shift = fmod(abs(row), 2) * 0.5
        let column = floor(gx - shift)
        let r = Int(row) - grid.rowMin, c = Int(column) - grid.columnMin
        guard r >= 0, r < grid.rows, c >= 0, c < grid.columns else {
            return nil
        }
        return r * grid.columns + c
    }

    public func render(_ frame: ChatNeuralFrame, homes: [SIMD2<Float>], time: Float, settling: Float, center: SIMD2<Float>, radius: Float, cell: Float, size: CGSize, scale: CGFloat) -> NeuralPixels? {
        let width = max(1, Int(max(1, size.width * scale))), height = max(1, Int(max(1, size.height * scale)))
        guard !homes.isEmpty, let grid = makeGrid(size: size, center: center, radius: radius, cell: cell) else {
            return nil
        }
        let s = Float(scale)
        let px = 1 / s
        let count = width * height
        let hasBolts = accumulateBolts(frame, width: width, height: height, count: count, s: s, px: px)
        let hasPieces = accumulatePieces(frame, homes: homes, time: time, settling: settling, grid: grid, width: width, height: height, count: count, s: s, px: px)
        let pixels = resolve(grid, width: width, height: height, s: s, px: px, hasBolts: hasBolts, hasPieces: hasPieces)
        return NeuralPixels(bytes: pixels, width: width, height: height)
    }

    @inline(__always)
    private static func range(_ lower: Float, _ upper: Float, scale: Float, limit: Int) -> Range<Int> {
        let start = max(0, Int(floor(lower * scale))), end = min(limit, Int(ceil(upper * scale)) + 1)
        return start ..< max(start, end)
    }

    @inline(__always)
    private static func coveredSquare(_ d2: Float, low: Float, high: Float, lowSq: Float, highSq: Float) -> Float {
        if d2 >= highSq { return 0 }
        if d2 <= lowSq { return 1 }
        return 1 - smoothstep(low, high, d2.squareRoot())
    }

    @inline(__always)
    private static func trimmedCircleRange(centerX: Float, dy2: Float, limit: Float, s: Float, px: Float, xBox: Range<Int>) -> Range<Int> {
        let rem = limit - dy2
        guard rem >= 0 else { return xBox.lowerBound ..< xBox.lowerBound }
        let span = rem.squareRoot()
        var lo = max(xBox.lowerBound, Int(floor((centerX - span) * s)) - 1)
        var hi = min(xBox.upperBound, Int(ceil((centerX + span) * s)) + 1)
        guard lo < hi else { return xBox.lowerBound ..< xBox.lowerBound }
        while lo < hi {
            let dx = (Float(lo) + 0.5) * px - centerX
            if dx * dx + dy2 <= limit { break }
            lo += 1
        }
        while hi > lo {
            let dx = (Float(hi - 1) + 0.5) * px - centerX
            if dx * dx + dy2 <= limit { break }
            hi -= 1
        }
        return lo ..< hi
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

    private func accumulateBolts(_ frame: ChatNeuralFrame, width: Int, height: Int, count: Int, s: Float, px: Float) -> Bool {
        var prepared = false
        var boltsArr: [Float] = []
        defer { if prepared { fields.bolts = boltsArr } }
        for (segment, value) in zip(frame.segments, frame.segmentInfo) {
            guard value.x != 0 else {
                continue
            }
            if !prepared {
                fields.prepareBolts(count)
                prepared = true
                fields.boltsDirty = true
                boltsArr = fields.bolts
                fields.bolts = []
            }
            let ratio = abs(value.x) * 0.55 / Self.cutoff
            let reach = max(value.y + px * 0.6, value.z * (ratio > 1 ? Self.root(log(ratio)) : 0))
            let ax = segment.z - segment.x, ay = segment.w - segment.y
            let segLenSq = ax * ax + ay * ay
            let segLen = segLenSq.squareRoot()
            let lengthInverse = 1 / max(segLenSq, 1e-5)
            let low = value.y - px * 0.6, high = value.y + px * 0.6
            let lowSq: Float = low > 0 ? low * low : -1
            let highSq: Float = high > 0 ? high * high : 0
            let inverse = 1 / (value.z * value.z)
            let limit = reach * reach
            let yRange = Self.range(min(segment.y, segment.w) - reach, max(segment.y, segment.w) + reach, scale: s, limit: height)
            let xBox = Self.range(min(segment.x, segment.z) - reach, max(segment.x, segment.z) + reach, scale: s, limit: width)
            guard !yRange.isEmpty && !xBox.isEmpty else { continue }
            if yRange.lowerBound < fields.boltsMinY { fields.boltsMinY = yRange.lowerBound }
            if yRange.upperBound > fields.boltsMaxY { fields.boltsMaxY = yRange.upperBound }
            let loIdx = yRange.lowerBound * width, hiIdx = yRange.upperBound * width
            if loIdx < fields.boltsMinIdx { fields.boltsMinIdx = loIdx }
            if hiIdx > fields.boltsMaxIdx { fields.boltsMaxIdx = hiIdx }
            for y in yRange {
                let py = (Float(y) + 0.5) * px - segment.y
                let xRange = Self.segmentRowRange(py: py, ax: ax, ay: ay, length: segLen, radius: reach, limit: limit, originX: segment.x, scale: s, minX: xBox.lowerBound, maxX: xBox.upperBound)
                guard !xRange.isEmpty else { continue }
                let rowBase = y * width, pyAy = py * ay
                for x in xRange {
                    let pxv = (Float(x) + 0.5) * px - segment.x
                    let t = min(1, max(0, (pxv * ax + pyAy) * lengthInverse))
                    let dx = pxv - ax * t, dy = py - ay * t
                    let d2 = dx * dx + dy * dy
                    guard d2 <= limit else { continue }
                    boltsArr[rowBase + x] += value.x * (Self.coveredSquare(d2, low: low, high: high, lowSq: lowSq, highSq: highSq) * 1.6 + exp(-d2 * inverse) * 0.55)
                }
            }
        }
        return prepared
    }

    private func accumulatePieces(_ frame: ChatNeuralFrame, homes: [SIMD2<Float>], time: Float, settling: Float, grid: Grid, width: Int, height: Int, count: Int, s: Float, px: Float) -> Bool {
        let cell = grid.cell
        let tileCount = grid.tiles.count
        if vacancyScratch.count != tileCount {
            vacancyScratch = [Float](repeating: 0, count: tileCount)
        } else {
            for i in 0 ..< tileCount { vacancyScratch[i] = 0 }
        }
        var prepared = false
        var bodyArr: [Float] = [], glowArr: [Float] = []
        var flyRArr: [Float] = [], flyGArr: [Float] = [], flyBArr: [Float] = []
        var glowRArr: [Float] = [], glowGArr: [Float] = [], glowBArr: [Float] = []
        defer {
            if prepared {
                fields.body = bodyArr; fields.glow = glowArr
                fields.flyR = flyRArr; fields.flyG = flyGArr; fields.flyB = flyBArr
                fields.glowR = glowRArr; fields.glowG = glowGArr; fields.glowB = glowBArr
            }
        }
        let first4 = SIMD4<Float>(0, 1, 2, 3)
        for (index, particle) in frame.particles.enumerated() {
            let home = homes[index % homes.count]
            let cycle = (time * 0.12 + Float(index) * 0.618).truncatingRemainder(dividingBy: 1)
            let lift = Self.smoothstep(0.06, 0.2, cycle) * (1 - Self.smoothstep(0.42, 0.56, cycle)) * settling
            let tile = tileIndex(grid, x: home.x, y: home.y)
            if let tile, NeuralVector.distance(home, grid.tiles[tile].position) < cell * 0.3 {
                vacancyScratch[tile] = max(vacancyScratch[tile], Self.smoothstep(0, 0.25, lift))
            }
            guard lift >= 0.01 else {
                continue
            }
            if !prepared {
                fields.preparePieces(count)
                prepared = true
                fields.piecesDirty = true
                bodyArr = fields.body; fields.body = []
                glowArr = fields.glow; fields.glow = []
                flyRArr = fields.flyR; fields.flyR = []
                flyGArr = fields.flyG; fields.flyG = []
                flyBArr = fields.flyB; fields.flyB = []
                glowRArr = fields.glowR; fields.glowR = []
                glowGArr = fields.glowG; fields.glowG = []
                glowBArr = fields.glowB; fields.glowB = []
            }
            let piece = home + (SIMD2(particle.x, particle.y) - home) * lift
            let color = tile.map { grid.tiles[$0].color } ?? .zero
            let r = cell * (0.22 + 0.2 * Self.root(Self.luminance(color))) * (1 + 0.4 * lift)
            let strength = 0.3 * lift * min(1, particle.w * 1.4 + 0.3)
            let ratio = abs(strength) / Self.cutoff
            let reach = max(r + px * 0.7, r * Self.root(6) * (ratio > 1 ? Self.root(log(ratio)) : 0))
            let low = r - px * 0.7, high = r + px * 0.7
            let lowSq: Float = low > 0 ? low * low : -1
            let highSq: Float = high > 0 ? high * high : 0
            let rise = Self.smoothstep(0, 0.2, lift)
            let inverse = 1 / (r * r * 6)
            let limit = reach * reach
            let yRange = Self.range(piece.y - reach, piece.y + reach, scale: s, limit: height)
            let xBox = Self.range(piece.x - reach, piece.x + reach, scale: s, limit: width)
            guard !yRange.isEmpty && !xBox.isEmpty else { continue }
            if yRange.lowerBound < fields.piecesMinY { fields.piecesMinY = yRange.lowerBound }
            if yRange.upperBound > fields.piecesMaxY { fields.piecesMaxY = yRange.upperBound }
            let loIdx = yRange.lowerBound * width, hiIdx = yRange.upperBound * width
            if loIdx < fields.piecesMinIdx { fields.piecesMinIdx = loIdx }
            if hiIdx > fields.piecesMaxIdx { fields.piecesMaxIdx = hiIdx }
            let cr = color.x, cg = color.y, cb = color.z
            let invVec = SIMD4<Float>(repeating: -inverse), strVec = SIMD4<Float>(repeating: strength)
            let crV = SIMD4<Float>(repeating: cr), cgV = SIMD4<Float>(repeating: cg), cbV = SIMD4<Float>(repeating: cb)
            #if compiler(>=6.4) && _endian(little)
            if #available(macOS 26.0, *) {
                var body = bodyArr.mutableSpan, glow = glowArr.mutableSpan
                var flyR = flyRArr.mutableSpan, flyG = flyGArr.mutableSpan, flyB = flyBArr.mutableSpan
                var glowR = glowRArr.mutableSpan, glowG = glowGArr.mutableSpan, glowB = glowBArr.mutableSpan
                for y in yRange {
                    let dy = (Float(y) + 0.5) * px - piece.y
                    let dy2 = dy * dy
                    let xRange = Self.trimmedCircleRange(centerX: piece.x, dy2: dy2, limit: limit, s: s, px: px, xBox: xBox)
                    guard !xRange.isEmpty else { continue }
                    let rowBase = y * width
                    if dy2 >= highSq {
                        let dy2Vec = SIMD4<Float>(repeating: dy2)
                        var x = xRange.lowerBound
                        while x + 4 <= xRange.upperBound {
                            let dx = (Float(x) + first4 + 0.5) * px - piece.x
                            let p4 = (dx * dx + dy2Vec) * invVec
                            let h4 = SIMD4<Float>(exp(p4[0]), exp(p4[1]), exp(p4[2]), exp(p4[3])) * strVec
                            let b = rowBase + x
                            let g0 = SIMD4<Float>(glow[b], glow[b + 1], glow[b + 2], glow[b + 3]) + h4
                            let r0 = SIMD4<Float>(glowR[b], glowR[b + 1], glowR[b + 2], glowR[b + 3]) + crV * h4
                            let gr0 = SIMD4<Float>(glowG[b], glowG[b + 1], glowG[b + 2], glowG[b + 3]) + cgV * h4
                            let bl0 = SIMD4<Float>(glowB[b], glowB[b + 1], glowB[b + 2], glowB[b + 3]) + cbV * h4
                            glow[b] = g0[0]; glow[b + 1] = g0[1]; glow[b + 2] = g0[2]; glow[b + 3] = g0[3]
                            glowR[b] = r0[0]; glowR[b + 1] = r0[1]; glowR[b + 2] = r0[2]; glowR[b + 3] = r0[3]
                            glowG[b] = gr0[0]; glowG[b + 1] = gr0[1]; glowG[b + 2] = gr0[2]; glowG[b + 3] = gr0[3]
                            glowB[b] = bl0[0]; glowB[b + 1] = bl0[1]; glowB[b + 2] = bl0[2]; glowB[b + 3] = bl0[3]
                            x += 4
                        }
                        while x < xRange.upperBound {
                            let dx = (Float(x) + 0.5) * px - piece.x
                            let idx = rowBase + x
                            let h = exp(-(dx * dx + dy2) * inverse) * strength
                            glow[idx] += h; glowR[idx] += cr * h; glowG[idx] += cg * h; glowB[idx] += cb * h
                            x += 1
                        }
                    } else {
                        for x in xRange {
                            let dx = (Float(x) + 0.5) * px - piece.x
                            let d2 = dx * dx + dy2
                            let idx = rowBase + x
                            if d2 < highSq {
                                let b = (d2 <= lowSq ? 1 : 1 - Self.smoothstep(low, high, d2.squareRoot())) * rise
                                if b > body[idx] { body[idx] = b; flyR[idx] = cr; flyG[idx] = cg; flyB[idx] = cb }
                            }
                            let h = exp(-d2 * inverse) * strength
                            glow[idx] += h; glowR[idx] += cr * h; glowG[idx] += cg * h; glowB[idx] += cb * h
                        }
                    }
                }
                continue
            }
            #endif
            for y in yRange {
                let dy = (Float(y) + 0.5) * px - piece.y
                let dy2 = dy * dy
                let xRange = Self.trimmedCircleRange(centerX: piece.x, dy2: dy2, limit: limit, s: s, px: px, xBox: xBox)
                guard !xRange.isEmpty else { continue }
                let rowBase = y * width
                if dy2 >= highSq {
                    let dy2Vec = SIMD4<Float>(repeating: dy2)
                    var x = xRange.lowerBound
                    while x + 4 <= xRange.upperBound {
                        let dx = (Float(x) + first4 + 0.5) * px - piece.x
                        let p4 = (dx * dx + dy2Vec) * invVec
                        let h4 = SIMD4<Float>(exp(p4[0]), exp(p4[1]), exp(p4[2]), exp(p4[3])) * strVec
                        let b = rowBase + x
                        let g0 = SIMD4<Float>(glowArr[b], glowArr[b + 1], glowArr[b + 2], glowArr[b + 3]) + h4
                        let r0 = SIMD4<Float>(glowRArr[b], glowRArr[b + 1], glowRArr[b + 2], glowRArr[b + 3]) + crV * h4
                        let gr0 = SIMD4<Float>(glowGArr[b], glowGArr[b + 1], glowGArr[b + 2], glowGArr[b + 3]) + cgV * h4
                        let bl0 = SIMD4<Float>(glowBArr[b], glowBArr[b + 1], glowBArr[b + 2], glowBArr[b + 3]) + cbV * h4
                        glowArr[b] = g0[0]; glowArr[b + 1] = g0[1]; glowArr[b + 2] = g0[2]; glowArr[b + 3] = g0[3]
                        glowRArr[b] = r0[0]; glowRArr[b + 1] = r0[1]; glowRArr[b + 2] = r0[2]; glowRArr[b + 3] = r0[3]
                        glowGArr[b] = gr0[0]; glowGArr[b + 1] = gr0[1]; glowGArr[b + 2] = gr0[2]; glowGArr[b + 3] = gr0[3]
                        glowBArr[b] = bl0[0]; glowBArr[b + 1] = bl0[1]; glowBArr[b + 2] = bl0[2]; glowBArr[b + 3] = bl0[3]
                        x += 4
                    }
                    while x < xRange.upperBound {
                        let dx = (Float(x) + 0.5) * px - piece.x
                        let idx = rowBase + x
                        let h = exp(-(dx * dx + dy2) * inverse) * strength
                        glowArr[idx] += h; glowRArr[idx] += cr * h; glowGArr[idx] += cg * h; glowBArr[idx] += cb * h
                        x += 1
                    }
                } else {
                    for x in xRange {
                        let dx = (Float(x) + 0.5) * px - piece.x
                        let d2 = dx * dx + dy2
                        let idx = rowBase + x
                        if d2 < highSq {
                            let b = (d2 <= lowSq ? 1 : 1 - Self.smoothstep(low, high, d2.squareRoot())) * rise
                            if b > bodyArr[idx] { bodyArr[idx] = b; flyRArr[idx] = cr; flyGArr[idx] = cg; flyBArr[idx] = cb }
                        }
                        let h = exp(-d2 * inverse) * strength
                        glowArr[idx] += h; glowRArr[idx] += cr * h; glowGArr[idx] += cg * h; glowBArr[idx] += cb * h
                    }
                }
            }
        }
        return prepared
    }

    @inline(__always)
    private static func quantizeClamped(_ value: Float) -> UInt8 {
        let u = min(255, max(0, value * 255 + 0.5))
        let z = u + 8388608.0
        let r = z - 8388608.0
        return UInt8(truncatingIfNeeded: z.bitPattern &- (r > u ? 1 : 0))
    }

    @inline(__always)
    private static func tileColumn(x: Int, px: Float, centerX: Float, cell: Float, shift: Float) -> Int {
        let pxv = (Float(x) + 0.5) * px
        return Int(floor((pxv - centerX) / cell - shift))
    }

    @inline(__always)
    private static func nextTileSpan(x: Int, width: Int, rowValid: Bool, rowTileBase: Int, py: Float, s: Float, px: Float, pxAa: Float, centerX: Float, cell: Float, shift: Float, columnMin: Int, columns: Int, tiles: [Tile], vacancy: [Float]) -> TileSpan {
        guard rowValid else {
            return TileSpan(runEnd: width, active: false, posX: 0, dy2: 0, low: 0, high: 0, lowSq: -1, highSq: 0, inside: 0, tintR: 0, tintG: 0, tintB: 0, solidB: 0, solidG: 0, solidR: 0, solidA: 0)
        }
        let col = tileColumn(x: x, px: px, centerX: centerX, cell: cell, shift: shift)
        let approxEnd = min(width, Int(ceil(((Float(col + 1) + shift) * cell + centerX) * s - 0.5)))
        var end = max(x + 1, approxEnd)
        while end < width && tileColumn(x: end, px: px, centerX: centerX, cell: cell, shift: shift) == col { end += 1 }
        while end > x + 1 && tileColumn(x: end - 1, px: px, centerX: centerX, cell: cell, shift: shift) != col { end -= 1 }
        let c = col - columnMin
        guard c >= 0 && c < columns else {
            return TileSpan(runEnd: end, active: false, posX: 0, dy2: 0, low: 0, high: 0, lowSq: -1, highSq: 0, inside: 0, tintR: 0, tintG: 0, tintB: 0, solidB: 0, solidG: 0, solidR: 0, solidA: 0)
        }
        let tileIdx = rowTileBase + c
        let item = tiles[tileIdx]
        guard item.inside > 0 else {
            return TileSpan(runEnd: end, active: false, posX: 0, dy2: 0, low: 0, high: 0, lowSq: -1, highSq: 0, inside: 0, tintR: 0, tintG: 0, tintB: 0, solidB: 0, solidG: 0, solidR: 0, solidA: 0)
        }
        let radius = item.radius * (1 - vacancy[tileIdx])
        let dy = py - item.position.y
        let dy2 = dy * dy
        let low = radius - pxAa, high = radius + pxAa
        let highSq: Float = high > 0 ? high * high : 0
        guard dy2 < highSq else {
            return TileSpan(runEnd: end, active: false, posX: 0, dy2: 0, low: 0, high: 0, lowSq: -1, highSq: 0, inside: 0, tintR: 0, tintG: 0, tintB: 0, solidB: 0, solidG: 0, solidR: 0, solidA: 0)
        }
        let ins = item.inside, tr = item.tint.x, tg = item.tint.y, tb = item.tint.z
        return TileSpan(
            runEnd: end, active: true, posX: item.position.x, dy2: dy2,
            low: low, high: high, lowSq: low > 0 ? low * low : -1, highSq: highSq,
            inside: ins, tintR: tr, tintG: tg, tintB: tb,
            solidB: quantizeClamped(min(tb * ins, ins)),
            solidG: quantizeClamped(min(tg * ins, ins)),
            solidR: quantizeClamped(min(tr * ins, ins)),
            solidA: quantizeClamped(ins)
        )
    }

    @inline(__always)
    private static func mosaicBGRA(flat: Float, tintR: Float, tintG: Float, tintB: Float, bolt: Float, fly: Float, shine: Float, fR: Float, fG: Float, fB: Float, gR: Float, gG: Float, gB: Float) -> (UInt8, UInt8, UInt8, UInt8) {
        let spark: Float = bolt != 0 ? (1 - exp(-bolt * 1.4)) * 0.55 : 0
        let speck = max(flat, fly)
        let rest = 1 - speck
        let flatKeep = flat * (1 - fly)
        let sparkRest = spark * rest
        var cr = tintR * flatKeep + sparkRest
        var cg = tintG * flatKeep + sparkRest
        var cb = tintB * flatKeep + sparkRest
        if fly > 0 {
            cr += min(1, fR * 1.25 + 0.1) * fly
            cg += min(1, fG * 1.25 + 0.1) * fly
            cb += min(1, fB * 1.25 + 0.1) * fly
        }
        if shine > 0 {
            let sc = min(shine, 1) * rest
            cr += min(1, gR / shine * 1.3) * sc
            cg += min(1, gG / shine * 1.3) * sc
            cb += min(1, gB / shine * 1.3) * sc
        }
        let alpha = min(1, max(0, max(speck, max(min(shine, 1), spark))))
        return (quantizeClamped(min(cb, alpha)), quantizeClamped(min(cg, alpha)), quantizeClamped(min(cr, alpha)), quantizeClamped(alpha))
    }

    private func resolve(_ grid: Grid, width: Int, height: Int, s: Float, px: Float, hasBolts: Bool, hasPieces: Bool) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let centerX = grid.center.x, centerY = grid.center.y, cell = grid.cell
        let pxAa = px * 0.7
        let tiles = grid.tiles
        let vacancy = vacancyScratch
        let bolts = fields.bolts, body = fields.body, glow = fields.glow
        let flyR = fields.flyR, flyG = fields.flyG, flyB = fields.flyB
        let glowR = fields.glowR, glowG = fields.glowG, glowB = fields.glowB
        let boltsMinY = hasBolts ? fields.boltsMinY : height
        let boltsMaxY = hasBolts ? fields.boltsMaxY : 0
        let piecesMinY = hasPieces ? fields.piecesMinY : height
        let piecesMaxY = hasPieces ? fields.piecesMaxY : 0

        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            var dst = pixels.mutableSpan
            let boltsS = bolts.span, bodyS = body.span, glowS = glow.span
            let flyRS = flyR.span, flyGS = flyG.span, flyBS = flyB.span
            let glowRS = glowR.span, glowGS = glowG.span, glowBS = glowB.span
            for y in 0 ..< height {
                let rowHasBolts = hasBolts && y >= boltsMinY && y < boltsMaxY
                let rowHasPieces = hasPieces && y >= piecesMinY && y < piecesMaxY
                let py = (Float(y) + 0.5) * px
                let row = floor((py - centerY) / cell)
                let r = Int(row) - grid.rowMin
                let rowValid = r >= 0 && r < grid.rows
                guard rowValid || rowHasBolts || rowHasPieces else { continue }
                let shift = rowValid ? fmod(abs(row), 2) * 0.5 : 0
                let rowTileBase = r * grid.columns
                let rowBase = y * width
                var x = 0
                while x < width {
                    let span = Self.nextTileSpan(x: x, width: width, rowValid: rowValid, rowTileBase: rowTileBase, py: py, s: s, px: px, pxAa: pxAa, centerX: centerX, cell: cell, shift: shift, columnMin: grid.columnMin, columns: grid.columns, tiles: tiles, vacancy: vacancy)
                    if !rowHasBolts && !rowHasPieces {
                        if span.active {
                            let rad = (span.highSq - span.dy2).squareRoot()
                            let xLo = max(x, Int(floor((span.posX - rad) * s)) - 1)
                            let xHi = min(span.runEnd, Int(ceil((span.posX + rad) * s)) + 1)
                            if xLo < xHi {
                                for xi in xLo ..< xHi {
                                    let dx = (Float(xi) + 0.5) * px - span.posX
                                    let d2 = dx * dx + span.dy2
                                    guard d2 < span.highSq else { continue }
                                    let p = (rowBase + xi) * 4
                                    if d2 <= span.lowSq {
                                        dst[p] = span.solidB; dst[p + 1] = span.solidG; dst[p + 2] = span.solidR; dst[p + 3] = span.solidA
                                    } else {
                                        let flat = (1 - Self.smoothstep(span.low, span.high, d2.squareRoot())) * span.inside
                                        let alpha = min(1, max(0, flat))
                                        dst[p] = Self.quantizeClamped(min(span.tintB * flat, alpha))
                                        dst[p + 1] = Self.quantizeClamped(min(span.tintG * flat, alpha))
                                        dst[p + 2] = Self.quantizeClamped(min(span.tintR * flat, alpha))
                                        dst[p + 3] = Self.quantizeClamped(alpha)
                                    }
                                }
                            }
                        }
                        x = span.runEnd
                        continue
                    }
                    if !span.active {
                        var xi = x
                        while xi + 4 <= span.runEnd {
                            let b = rowBase + xi
                            let anyB = rowHasBolts && (boltsS[b] != 0 || boltsS[b + 1] != 0 || boltsS[b + 2] != 0 || boltsS[b + 3] != 0)
                            let anyP = rowHasPieces && (bodyS[b] != 0 || bodyS[b + 1] != 0 || bodyS[b + 2] != 0 || bodyS[b + 3] != 0 || glowS[b] != 0 || glowS[b + 1] != 0 || glowS[b + 2] != 0 || glowS[b + 3] != 0)
                            if anyB || anyP {
                                for k in 0 ..< 4 {
                                    let idx = b + k
                                    let bolt: Float = rowHasBolts ? boltsS[idx] : 0
                                    let fly: Float = rowHasPieces ? bodyS[idx] : 0
                                    let shine: Float = rowHasPieces ? glowS[idx] : 0
                                    if bolt == 0 && fly == 0 && shine == 0 { continue }
                                    let c = Self.mosaicBGRA(flat: 0, tintR: 0, tintG: 0, tintB: 0, bolt: bolt, fly: fly, shine: shine, fR: fly > 0 ? flyRS[idx] : 0, fG: fly > 0 ? flyGS[idx] : 0, fB: fly > 0 ? flyBS[idx] : 0, gR: shine > 0 ? glowRS[idx] : 0, gG: shine > 0 ? glowGS[idx] : 0, gB: shine > 0 ? glowBS[idx] : 0)
                                    let p = idx * 4
                                    dst[p] = c.0; dst[p + 1] = c.1; dst[p + 2] = c.2; dst[p + 3] = c.3
                                }
                            }
                            xi += 4
                        }
                        while xi < span.runEnd {
                            let idx = rowBase + xi
                            let bolt: Float = rowHasBolts ? boltsS[idx] : 0
                            let fly: Float = rowHasPieces ? bodyS[idx] : 0
                            let shine: Float = rowHasPieces ? glowS[idx] : 0
                            if bolt != 0 || fly != 0 || shine != 0 {
                                let c = Self.mosaicBGRA(flat: 0, tintR: 0, tintG: 0, tintB: 0, bolt: bolt, fly: fly, shine: shine, fR: fly > 0 ? flyRS[idx] : 0, fG: fly > 0 ? flyGS[idx] : 0, fB: fly > 0 ? flyBS[idx] : 0, gR: shine > 0 ? glowRS[idx] : 0, gG: shine > 0 ? glowGS[idx] : 0, gB: shine > 0 ? glowBS[idx] : 0)
                                let p = idx * 4
                                dst[p] = c.0; dst[p + 1] = c.1; dst[p + 2] = c.2; dst[p + 3] = c.3
                            }
                            xi += 1
                        }
                        x = span.runEnd
                        continue
                    }
                    for xi in x ..< span.runEnd {
                        let idx = rowBase + xi
                        let bolt: Float = rowHasBolts ? boltsS[idx] : 0
                        let fly: Float = rowHasPieces ? bodyS[idx] : 0
                        let shine: Float = rowHasPieces ? glowS[idx] : 0
                        let dx = (Float(xi) + 0.5) * px - span.posX
                        let d2 = dx * dx + span.dy2
                        if bolt == 0 && fly == 0 && shine == 0 {
                            guard d2 < span.highSq else { continue }
                            let p = idx * 4
                            if d2 <= span.lowSq {
                                dst[p] = span.solidB; dst[p + 1] = span.solidG; dst[p + 2] = span.solidR; dst[p + 3] = span.solidA
                            } else {
                                let flat = (1 - Self.smoothstep(span.low, span.high, d2.squareRoot())) * span.inside
                                let alpha = min(1, max(0, flat))
                                dst[p] = Self.quantizeClamped(min(span.tintB * flat, alpha))
                                dst[p + 1] = Self.quantizeClamped(min(span.tintG * flat, alpha))
                                dst[p + 2] = Self.quantizeClamped(min(span.tintR * flat, alpha))
                                dst[p + 3] = Self.quantizeClamped(alpha)
                            }
                            continue
                        }
                        var flat: Float = 0
                        if d2 < span.highSq {
                            flat = (d2 <= span.lowSq ? 1 : 1 - Self.smoothstep(span.low, span.high, d2.squareRoot())) * span.inside
                        }
                        let c = Self.mosaicBGRA(flat: flat, tintR: span.tintR, tintG: span.tintG, tintB: span.tintB, bolt: bolt, fly: fly, shine: shine, fR: fly > 0 ? flyRS[idx] : 0, fG: fly > 0 ? flyGS[idx] : 0, fB: fly > 0 ? flyBS[idx] : 0, gR: shine > 0 ? glowRS[idx] : 0, gG: shine > 0 ? glowGS[idx] : 0, gB: shine > 0 ? glowBS[idx] : 0)
                        let p = idx * 4
                        dst[p] = c.0; dst[p + 1] = c.1; dst[p + 2] = c.2; dst[p + 3] = c.3
                    }
                    x = span.runEnd
                }
            }
            return pixels
        }
        #endif
        for y in 0 ..< height {
            let rowHasBolts = hasBolts && y >= boltsMinY && y < boltsMaxY
            let rowHasPieces = hasPieces && y >= piecesMinY && y < piecesMaxY
            let py = (Float(y) + 0.5) * px
            let row = floor((py - centerY) / cell)
            let r = Int(row) - grid.rowMin
            let rowValid = r >= 0 && r < grid.rows
            guard rowValid || rowHasBolts || rowHasPieces else { continue }
            let shift = rowValid ? fmod(abs(row), 2) * 0.5 : 0
            let rowTileBase = r * grid.columns
            let rowBase = y * width
            var x = 0
            while x < width {
                let span = Self.nextTileSpan(x: x, width: width, rowValid: rowValid, rowTileBase: rowTileBase, py: py, s: s, px: px, pxAa: pxAa, centerX: centerX, cell: cell, shift: shift, columnMin: grid.columnMin, columns: grid.columns, tiles: tiles, vacancy: vacancy)
                if !rowHasBolts && !rowHasPieces {
                    if span.active {
                        let rad = (span.highSq - span.dy2).squareRoot()
                        let xLo = max(x, Int(floor((span.posX - rad) * s)) - 1)
                        let xHi = min(span.runEnd, Int(ceil((span.posX + rad) * s)) + 1)
                        if xLo < xHi {
                            for xi in xLo ..< xHi {
                                let dx = (Float(xi) + 0.5) * px - span.posX
                                let d2 = dx * dx + span.dy2
                                guard d2 < span.highSq else { continue }
                                let p = (rowBase + xi) * 4
                                if d2 <= span.lowSq {
                                    pixels[p] = span.solidB; pixels[p + 1] = span.solidG; pixels[p + 2] = span.solidR; pixels[p + 3] = span.solidA
                                } else {
                                    let flat = (1 - Self.smoothstep(span.low, span.high, d2.squareRoot())) * span.inside
                                    let alpha = min(1, max(0, flat))
                                    pixels[p] = Self.quantizeClamped(min(span.tintB * flat, alpha))
                                    pixels[p + 1] = Self.quantizeClamped(min(span.tintG * flat, alpha))
                                    pixels[p + 2] = Self.quantizeClamped(min(span.tintR * flat, alpha))
                                    pixels[p + 3] = Self.quantizeClamped(alpha)
                                }
                            }
                        }
                    }
                    x = span.runEnd
                    continue
                }
                if !span.active {
                    var xi = x
                    while xi + 4 <= span.runEnd {
                        let b = rowBase + xi
                        let anyB = rowHasBolts && (bolts[b] != 0 || bolts[b + 1] != 0 || bolts[b + 2] != 0 || bolts[b + 3] != 0)
                        let anyP = rowHasPieces && (body[b] != 0 || body[b + 1] != 0 || body[b + 2] != 0 || body[b + 3] != 0 || glow[b] != 0 || glow[b + 1] != 0 || glow[b + 2] != 0 || glow[b + 3] != 0)
                        if anyB || anyP {
                            for k in 0 ..< 4 {
                                let idx = b + k
                                let bolt: Float = rowHasBolts ? bolts[idx] : 0
                                let fly: Float = rowHasPieces ? body[idx] : 0
                                let shine: Float = rowHasPieces ? glow[idx] : 0
                                if bolt == 0 && fly == 0 && shine == 0 { continue }
                                let c = Self.mosaicBGRA(flat: 0, tintR: 0, tintG: 0, tintB: 0, bolt: bolt, fly: fly, shine: shine, fR: fly > 0 ? flyR[idx] : 0, fG: fly > 0 ? flyG[idx] : 0, fB: fly > 0 ? flyB[idx] : 0, gR: shine > 0 ? glowR[idx] : 0, gG: shine > 0 ? glowG[idx] : 0, gB: shine > 0 ? glowB[idx] : 0)
                                let p = idx * 4
                                pixels[p] = c.0; pixels[p + 1] = c.1; pixels[p + 2] = c.2; pixels[p + 3] = c.3
                            }
                        }
                        xi += 4
                    }
                    while xi < span.runEnd {
                        let idx = rowBase + xi
                        let bolt: Float = rowHasBolts ? bolts[idx] : 0
                        let fly: Float = rowHasPieces ? body[idx] : 0
                        let shine: Float = rowHasPieces ? glow[idx] : 0
                        if bolt != 0 || fly != 0 || shine != 0 {
                            let c = Self.mosaicBGRA(flat: 0, tintR: 0, tintG: 0, tintB: 0, bolt: bolt, fly: fly, shine: shine, fR: fly > 0 ? flyR[idx] : 0, fG: fly > 0 ? flyG[idx] : 0, fB: fly > 0 ? flyB[idx] : 0, gR: shine > 0 ? glowR[idx] : 0, gG: shine > 0 ? glowG[idx] : 0, gB: shine > 0 ? glowB[idx] : 0)
                            let p = idx * 4
                            pixels[p] = c.0; pixels[p + 1] = c.1; pixels[p + 2] = c.2; pixels[p + 3] = c.3
                        }
                        xi += 1
                    }
                    x = span.runEnd
                    continue
                }
                for xi in x ..< span.runEnd {
                    let idx = rowBase + xi
                    let bolt: Float = rowHasBolts ? bolts[idx] : 0
                    let fly: Float = rowHasPieces ? body[idx] : 0
                    let shine: Float = rowHasPieces ? glow[idx] : 0
                    let dx = (Float(xi) + 0.5) * px - span.posX
                    let d2 = dx * dx + span.dy2
                    if bolt == 0 && fly == 0 && shine == 0 {
                        guard d2 < span.highSq else { continue }
                        let p = idx * 4
                        if d2 <= span.lowSq {
                            pixels[p] = span.solidB; pixels[p + 1] = span.solidG; pixels[p + 2] = span.solidR; pixels[p + 3] = span.solidA
                        } else {
                            let flat = (1 - Self.smoothstep(span.low, span.high, d2.squareRoot())) * span.inside
                            let alpha = min(1, max(0, flat))
                            pixels[p] = Self.quantizeClamped(min(span.tintB * flat, alpha))
                            pixels[p + 1] = Self.quantizeClamped(min(span.tintG * flat, alpha))
                            pixels[p + 2] = Self.quantizeClamped(min(span.tintR * flat, alpha))
                            pixels[p + 3] = Self.quantizeClamped(alpha)
                        }
                        continue
                    }
                    var flat: Float = 0
                    if d2 < span.highSq {
                        flat = (d2 <= span.lowSq ? 1 : 1 - Self.smoothstep(span.low, span.high, d2.squareRoot())) * span.inside
                    }
                    let c = Self.mosaicBGRA(flat: flat, tintR: span.tintR, tintG: span.tintG, tintB: span.tintB, bolt: bolt, fly: fly, shine: shine, fR: fly > 0 ? flyR[idx] : 0, fG: fly > 0 ? flyG[idx] : 0, fB: fly > 0 ? flyB[idx] : 0, gR: shine > 0 ? glowR[idx] : 0, gG: shine > 0 ? glowG[idx] : 0, gB: shine > 0 ? glowB[idx] : 0)
                    let p = idx * 4
                    pixels[p] = c.0; pixels[p + 1] = c.1; pixels[p + 2] = c.2; pixels[p + 3] = c.3
                }
                x = span.runEnd
            }
        }
        return pixels
    }
}
