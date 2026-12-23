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
        var flyColor: [SIMD3<Float>] = []
        var glowColor: [SIMD3<Float>] = []

        mutating func clear(_ count: Int) {
            guard bolts.count == count else {
                bolts = [Float](repeating: 0, count: count)
                body = bolts
                glow = bolts
                flyColor = [SIMD3<Float>](repeating: .zero, count: count)
                glowColor = flyColor
                return
            }
            for index in 0 ..< count {
                bolts[index] = 0
                body[index] = 0
                glow[index] = 0
                flyColor[index] = .zero
                glowColor[index] = .zero
            }
        }
    }

    public static let cutoff: Float = 1e-4

    public var source: NeuralPixels? {
        didSet { grid = nil }
    }
    private var grid: Grid?
    private var fields = Fields()

    public init() {}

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
        fields.clear(width * height)
        accumulateBolts(frame, width: width, height: height, s: s, px: px)
        let vacancy = accumulatePieces(frame, homes: homes, time: time, settling: settling, grid: grid, width: width, height: height, s: s, px: px)
        return NeuralPixels(bytes: resolve(grid, vacancy: vacancy, width: width, height: height, px: px), width: width, height: height)
    }

    private static func range(_ lower: Float, _ upper: Float, scale: Float, limit: Int) -> Range<Int> {
        let start = max(0, Int(floor(lower * scale))), end = min(limit, Int(ceil(upper * scale)) + 1)
        return start ..< max(start, end)
    }

    private func accumulateBolts(_ frame: ChatNeuralFrame, width: Int, height: Int, s: Float, px: Float) {
        for (segment, value) in zip(frame.segments, frame.segmentInfo) {
            guard value.x != 0 else {
                continue
            }
            let ratio = abs(value.x) * 0.55 / Self.cutoff
            let reach = max(value.y + px * 0.6, value.z * (ratio > 1 ? Self.root(log(ratio)) : 0))
            let ax = segment.z - segment.x, ay = segment.w - segment.y
            let lengthInverse = 1 / max(ax * ax + ay * ay, 1e-5)
            let low = value.y - px * 0.6, high = value.y + px * 0.6
            let inverse = 1 / (value.z * value.z)
            for y in Self.range(min(segment.y, segment.w) - reach, max(segment.y, segment.w) + reach, scale: s, limit: height) {
                let py = (Float(y) + 0.5) * px - segment.y
                for x in Self.range(min(segment.x, segment.z) - reach, max(segment.x, segment.z) + reach, scale: s, limit: width) {
                    let pxv = (Float(x) + 0.5) * px - segment.x
                    let t = min(1, max(0, (pxv * ax + py * ay) * lengthInverse))
                    let dx = pxv - ax * t, dy = py - ay * t
                    let d2 = dx * dx + dy * dy
                    guard d2 <= reach * reach else {
                        continue
                    }
                    let hot = 1 - Self.smoothstep(low, high, Self.root(d2))
                    fields.bolts[y * width + x] += value.x * (hot * 1.6 + exp(-d2 * inverse) * 0.55)
                }
            }
        }
    }

    private func accumulatePieces(_ frame: ChatNeuralFrame, homes: [SIMD2<Float>], time: Float, settling: Float, grid: Grid, width: Int, height: Int, s: Float, px: Float) -> [Float] {
        let cell = grid.cell
        var vacancy = [Float](repeating: 0, count: grid.tiles.count)
        for (index, particle) in frame.particles.enumerated() {
            let home = homes[index % homes.count]
            let cycle = (time * 0.12 + Float(index) * 0.618).truncatingRemainder(dividingBy: 1)
            let lift = Self.smoothstep(0.06, 0.2, cycle) * (1 - Self.smoothstep(0.42, 0.56, cycle)) * settling
            let tile = tileIndex(grid, x: home.x, y: home.y)
            if let tile, NeuralVector.distance(home, grid.tiles[tile].position) < cell * 0.3 {
                vacancy[tile] = max(vacancy[tile], Self.smoothstep(0, 0.25, lift))
            }
            guard lift >= 0.01 else {
                continue
            }
            let piece = home + (SIMD2(particle.x, particle.y) - home) * lift
            let color = tile.map { grid.tiles[$0].color } ?? .zero
            let r = cell * (0.22 + 0.2 * Self.root(Self.luminance(color))) * (1 + 0.4 * lift)
            let strength = 0.3 * lift * min(1, particle.w * 1.4 + 0.3)
            let ratio = abs(strength) / Self.cutoff
            let reach = max(r + px * 0.7, r * Self.root(6) * (ratio > 1 ? Self.root(log(ratio)) : 0))
            let low = r - px * 0.7, high = r + px * 0.7
            let rise = Self.smoothstep(0, 0.2, lift)
            let inverse = 1 / (r * r * 6)
            for y in Self.range(piece.y - reach, piece.y + reach, scale: s, limit: height) {
                let dy = (Float(y) + 0.5) * px - piece.y
                for x in Self.range(piece.x - reach, piece.x + reach, scale: s, limit: width) {
                    let dx = (Float(x) + 0.5) * px - piece.x
                    let d2 = dx * dx + dy * dy
                    guard d2 <= reach * reach else {
                        continue
                    }
                    let index = y * width + x
                    let b = (1 - Self.smoothstep(low, high, Self.root(d2))) * rise
                    if b > fields.body[index] {
                        fields.body[index] = b
                        fields.flyColor[index] = color
                    }
                    let h = exp(-d2 * inverse) * strength
                    fields.glow[index] += h
                    fields.glowColor[index] += color * h
                }
            }
        }
        return vacancy
    }

    private func resolve(_ grid: Grid, vacancy: [Float], width: Int, height: Int, px: Float) -> [UInt8] {
        let one = SIMD3<Float>(repeating: 1)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0 ..< height {
            let py = (Float(y) + 0.5) * px
            for x in 0 ..< width {
                let index = y * width + x
                let pxv = (Float(x) + 0.5) * px
                let bolt = fields.bolts[index]
                let spark = bolt != 0 ? (1 - exp(-bolt * 1.4)) * 0.55 : 0
                var flat: Float = 0
                var tint = SIMD3<Float>.zero
                if let tile = tileIndex(grid, x: pxv, y: py) {
                    let item = grid.tiles[tile]
                    let radius = item.radius * (1 - vacancy[tile])
                    let distance = NeuralVector.distance(SIMD2(pxv, py), item.position)
                    flat = (1 - Self.smoothstep(radius - px * 0.7, radius + px * 0.7, distance)) * item.inside
                    tint = item.tint
                }
                let fly = fields.body[index]
                let shine = fields.glow[index]
                let speck = max(flat, fly)
                let rest = 1 - speck
                var color = tint * (flat * (1 - fly)) + spark * rest
                if fly > 0 {
                    color += pointwiseMin(one, fields.flyColor[index] * 1.25 + 0.1) * fly
                }
                if shine > 0 {
                    color += pointwiseMin(one, fields.glowColor[index] / shine * 1.3) * (min(shine, 1) * rest)
                }
                let alpha = min(1, max(0, max(speck, max(min(shine, 1), spark))))
                pixels[index * 4] = Self.quantize(min(color.z, alpha))
                pixels[index * 4 + 1] = Self.quantize(min(color.y, alpha))
                pixels[index * 4 + 2] = Self.quantize(min(color.x, alpha))
                pixels[index * 4 + 3] = Self.quantize(alpha)
            }
        }
        return pixels
    }

    private static func quantize(_ value: Float) -> UInt8 {
        return UInt8(min(255, max(0, value * 255 + 0.5)))
    }
}
