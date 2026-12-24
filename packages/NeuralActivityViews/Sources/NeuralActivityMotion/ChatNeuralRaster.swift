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
        let u = x - 0.5, v = y - 0.5
        guard u >= -1, v >= -1, u < Float(width), v < Float(height) else { return 0 }
        let fx = floor(u), fy = floor(v)
        let tx = u - fx, ty = v - fy
        let x0 = Int(fx), y0 = Int(fy)
        func texel(_ x: Int, _ y: Int) -> Float {
            guard x >= 0, y >= 0, x < width, y < height else { return 0 }
            return Float(bytes[y * width + x]) / 255
        }
        let top = texel(x0, y0) + (texel(x0 + 1, y0) - texel(x0, y0)) * tx
        let bottom = texel(x0, y0 + 1) + (texel(x0 + 1, y0 + 1) - texel(x0, y0 + 1)) * tx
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
    private var prismScratch: [Float] = []

    private static func reset(_ buffer: inout [Float], count: Int, limit: Int?) {
        if buffer.count < count || limit.map({ buffer.count > $0 }) == true {
            buffer = [Float](repeating: 0, count: count)
        } else {
            for index in 0 ..< count { buffer[index] = 0 }
        }
    }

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

    private typealias Lanes = SIMD8<Float>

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

    private static func covered(_ distance: Float, from low: Float, to high: Float) -> Float {
        distance >= high ? 0 : distance <= low ? 1 : 1 - smoothstep(low, high, distance)
    }

    private static func roots(_ x: Lanes) -> Lanes {
        Lanes(x[0].squareRoot(), x[1].squareRoot(), x[2].squareRoot(), x[3].squareRoot(), x[4].squareRoot(), x[5].squareRoot(), x[6].squareRoot(), x[7].squareRoot())
    }

    private static func addCore(_ core: SIMD4<Float>, _ target: Box, _ grid: Grid, to light: inout [Float]) {
        let inverse = 1 / (core.z * core.z)
        let columns = (target.minX ..< target.maxX).map { x -> Float in
            let dx = grid.place(x) - core.x
            return exp(-dx * dx * inverse)
        }
        for y in target.minY ..< target.maxY {
            let dy = grid.place(y) - core.y
            let weight = core.w * exp(-dy * dy * inverse)
            let start = grid.start(of: y) + target.minX
            for index in columns.indices { light[start + index] += weight * columns[index] }
        }
    }

    private static func addParticle(_ item: SIMD4<Float>, radius: Float, _ grid: Grid, to light: inout [Float]) {
        let target = grid.box(SIMD2(item.x, item.y), SIMD2(repeating: radius))
        guard !target.isEmpty else { return }
        let low = item.z - grid.px * 0.6, high = item.z + grid.px * 0.6
        let inverse = 1 / (item.z * item.z * 2.5)
        let limit = radius * radius
        for y in target.minY ..< target.maxY {
            let dy = grid.place(y) - item.y
            let start = grid.start(of: y)
            for x in target.minX ..< target.maxX {
                let dx = grid.place(x) - item.x
                let square = dx * dx + dy * dy
                guard square <= limit else { continue }
                let halo = exp(-square * inverse) * 0.3
                light[start + x] += item.w * (covered(sqrt(square), from: low, to: high) + halo)
            }
        }
    }

    private static func addSegment(_ segment: SIMD4<Float>, _ info: SIMD4<Float>, radius: Float, _ grid: Grid, to light: inout [Float], prism: inout [Float], spectral: Bool) {
        let ax = segment.z - segment.x, ay = segment.w - segment.y
        let target = grid.box(SIMD2((segment.x + segment.z) / 2, (segment.y + segment.w) / 2), SIMD2(abs(ax) / 2 + radius, abs(ay) / 2 + radius))
        guard !target.isEmpty else { return }
        let lengthInverse = 1 / max(ax * ax + ay * ay, 1e-5)
        let low = info.y - grid.px * 0.6, high = info.y + grid.px * 0.6
        let inverse = 1 / (info.z * info.z)
        let limit = radius * radius
        let hue = spectral && info.w > 0 ? hue(info.w * 6.283) : nil
        for y in target.minY ..< target.maxY {
            let py = grid.place(y) - segment.y
            let start = grid.start(of: y)
            for x in target.minX ..< target.maxX {
                let px = grid.place(x) - segment.x
                let t = min(1, max(0, (px * ax + py * ay) * lengthInverse))
                let dx = px - ax * t, dy = py - ay * t
                let square = dx * dx + dy * dy
                guard square <= limit else { continue }
                let glow = exp(-square * inverse)
                let energy = info.x * (covered(sqrt(square), from: low, to: high) * 1.6 + glow * 0.55)
                light[start + x] += energy
                if let hue { add(hue, energy, at: start + x, to: &prism) }
            }
        }
    }

    private static func addRing(_ ring: SIMD4<Float>, _ info: SIMD4<Float>, width: Float, limits: (inner: Float, outer: Float), _ grid: Grid, to light: inout [Float]) {
        let target = grid.box(SIMD2(ring.x, ring.y), SIMD2(repeating: limits.outer))
        guard !target.isEmpty else { return }
        let wave = Wave(ring, info, width: width, limits: limits)
        let first = Lanes(0, 1, 2, 3, 4, 5, 6, 7), next = SIMD8<Int>(0, 1, 2, 3, 4, 5, 6, 7)
        var restX = Lanes(), restY = Lanes(), restPlaces = SIMD8<Int>(), rest = 0
        for y in target.minY ..< target.maxY {
            let vy = grid.place(y) - ring.y
            let start = grid.start(of: y)
            var x = target.minX
            while x + 8 <= target.maxX {
                let vx = (Float(x) + first + 0.5) * grid.px - ring.x
                wave.add(vx, Lanes(repeating: vy), start + x &+ next, 8, to: &light)
                x += 8
            }
            while x < target.maxX {
                (restX[rest], restY[rest], restPlaces[rest]) = (grid.place(x) - ring.x, vy, start + x)
                rest += 1
                if rest == 8 {
                    wave.add(restX, restY, restPlaces, 8, to: &light)
                    rest = 0
                }
                x += 1
            }
        }
        wave.add(restX, restY, restPlaces, rest, to: &light)
    }

    private struct Wave {
        let radius: Float
        let strength: Float
        let calm: Float
        let far: Float
        let inner: Float
        let outer: Float
        let hasArcs: Bool
        let cos: SIMD4<Float>
        let sin: SIMD4<Float>

        init(_ ring: SIMD4<Float>, _ info: SIMD4<Float>, width: Float, limits: (inner: Float, outer: Float)) {
            (radius, strength) = (ring.z, ring.w)
            calm = 1 - info.y
            far = 1 / (width * width * 14)
            (inner, outer) = (limits.inner * limits.inner, limits.outer * limits.outer)
            hasArcs = info.z <= 0
            let phases = SIMD4<Float>(info.x * 13, info.x * 6.3, -info.x * 5, -info.x * 11 + ring.z * 0.4)
            cos = SIMD4(Foundation.cos(phases.x), Foundation.cos(phases.y), Foundation.cos(phases.z), Foundation.cos(phases.w))
            sin = SIMD4(Foundation.sin(phases.x), Foundation.sin(phases.y), Foundation.sin(phases.z), Foundation.sin(phases.w))
        }

        func add(_ x: Lanes, _ y: Lanes, _ places: SIMD8<Int>, _ count: Int, to light: inout [Float]) {
            let square = x * x + y * y
            guard (0 ..< count).contains(where: { square[$0] >= inner && square[$0] <= outer }) else { return }
            let length = roots(square)
            var c1 = x / length, s1 = y / length
            for lane in 0 ..< count where square[lane] == 0 { (c1[lane], s1[lane]) = (1, 0) }
            let c2 = c1 * c1 - s1 * s1, s2 = 2 * c1 * s1
            let c3 = c2 * c1 - s2 * s1, s3 = c2 * s1 + s2 * c1
            let c5 = c3 * c2 - s3 * s2, s5 = c3 * s2 + s3 * c2
            let c7 = c5 * c2 - s5 * s2, s7 = c5 * s2 + s5 * c2
            let c9 = c7 * c2 - s7 * s2, s9 = c7 * s2 + s7 * c2
            let slow: Lanes = 0.08 * (s5 * cos.y + c5 * sin.y), quick: Lanes = 0.05 * (s9 * cos.w + c9 * sin.w)
            let wobble = (slow + quick) * calm
            let distance = length - radius * (1 + wobble)
            let power = -distance * distance * far
            let long: Lanes = (s3 * cos.x + c3 * sin.x) * 0.6, short: Lanes = (s7 * cos.z + c7 * sin.z) * 0.4
            let arcs = long + short
            for lane in 0 ..< count where square[lane] >= inner && square[lane] <= outer {
                let shape = hasArcs ? 0.25 + 0.75 * smoothstep(-0.3, 0.9, arcs[lane]) : 1
                let wide = exp(power[lane])
                let wide2 = wide * wide, wide4 = wide2 * wide2, wide8 = wide4 * wide4
                light[places[lane]] += strength * shape * (wide8 * wide4 * wide2 * 0.7 + 0.35 * wide)
            }
        }
    }

    private static func addGlint(_ item: SIMD4<Float>, _ info: SIMD4<Float>, radius: Float, _ grid: Grid, to light: inout [Float], prism: inout [Float], spectral: Bool) {
        let target = grid.box(SIMD2(item.x, item.y), SIMD2(repeating: radius))
        guard !target.isEmpty else { return }
        let px = grid.px
        let r = max(item.z, px * 0.4)
        let hot = 1 / (r * r * 0.32), glow = 1 / (r * r * 7)
        let hue = spectral ? hue(info.y) : nil
        let limit = radius * radius
        let raysEnd = r * 1.31 + px * 0.51, hotEnd = 20 / (hot - glow)
        for y in target.minY ..< target.maxY {
            let dy = grid.place(y) - item.y
            let start = grid.start(of: y)
            for x in target.minX ..< target.maxX {
                let dx = grid.place(x) - item.x
                let square = dx * dx + dy * dy
                guard square <= limit else { continue }
                var shine: Float = 0
                let distance = sqrt(square)
                if distance < raysEnd {
                    let base = 0.5 + 0.5 * cos((atan2(dy, dx) + info.x) * 6)
                    let rays = base * base * base * base * base
                    let outline = r * (0.4 + rays * 0.9)
                    shine = covered(distance, from: outline - px * 0.5, to: outline + px * 0.5) * 1.5
                }
                if square < hotEnd { shine += exp(-square * hot) * 1.8 }
                let energy = item.w * (shine + exp(-square * glow) * 0.45)
                light[start + x] += energy
                if let hue { add(hue, energy, at: start + x, to: &prism) }
            }
        }
    }

    private static func hue(_ angle: Float) -> SIMD3<Float> {
        SIMD3(0.5 + 0.5 * cos(angle), 0.5 + 0.5 * cos(angle + 2.094), 0.5 + 0.5 * cos(angle + 4.189))
    }

    private static func add(_ hue: SIMD3<Float>, _ energy: Float, at index: Int, to prism: inout [Float]) {
        prism[index * 3] += energy * hue.x
        prism[index * 3 + 1] += energy * hue.y
        prism[index * 3 + 2] += energy * hue.z
    }

    private static func draw(_ light: [Float], core: SIMD4<Float>, bound: Float, color: SIMD4<Float>, reach: SIMD2<Float>, _ grid: Grid, to pixels: inout [UInt8]) {
        let area = grid.area
        let farthest = bound > 0 ? bound * bound : Float.greatestFiniteMagnitude
        let faint = 0.49 / (1.05 * 255 * max(1, abs(color.w)) * max(1, max(abs(color.x), max(abs(color.y), abs(color.z)))))
        for y in area.minY ..< area.maxY {
            let toCoreY = grid.place(y) - core.y
            let start = grid.start(of: y)
            for x in area.minX ..< area.maxX {
                let lit = light[start + x]
                guard lit > faint else { continue }
                let toCoreX = grid.place(x) - core.x
                guard toCoreX * toCoreX + toCoreY * toCoreY <= farthest else { continue }
                let alpha = (1 - exp(-lit * 1.05)) * edge(toCoreX / reach.x, toCoreY / reach.y)
                put(color.x, color.y, color.z, alpha * color.w, at: (start + x) * 4, to: &pixels)
            }
        }
    }

    private static func edge(_ x: Float, _ y: Float) -> Float {
        let spread = x * x + y * y
        return spread <= 0.6084 ? 1 : 1 - smoothstep(0.78, 1, sqrt(spread))
    }

    @inline(__always)
    private static func put(_ red: Float, _ green: Float, _ blue: Float, _ alpha: Float, at place: Int, to pixels: inout [UInt8]) {
        pixels[place + 3] = quantize(alpha)
        pixels[place + 2] = quantize(red * alpha)
        pixels[place + 1] = quantize(green * alpha)
        pixels[place] = quantize(blue * alpha)
    }

    private static func star(_ angle: Float) -> Float {
        let first = 0.5 + 0.5 * cos(angle * 7 + 0.4)
        let second = 0.5 + 0.5 * cos(angle * 11 - 1.1)
        let first2 = first * first, second2 = second * second
        let second5 = second2 * second2 * second
        return first2 * first2 * first2 * first * 0.42 + second5 * second5 * 0.22
    }

    private static func drawMorph(_ frame: ChatNeuralFrame, light: [Float], prism: [Float]?, color: SIMD4<Float>, mask: ChatNeuralMask?, reach: SIMD2<Float>, _ grid: Grid, to pixels: inout [UInt8]) {
        let area = grid.area, px = grid.px, core = frame.core
        let farthest = frame.bound > 0 ? frame.bound * frame.bound : Float.greatestFiniteMagnitude
        let disk = frame.disk, mark = frame.mark, flare = frame.flare
        let radius = max(disk.z, 0.001)
        let markScale = 1 / max(mark.z, 0.01)
        let centerPixelX = disk.x * grid.scale, centerPixelY = disk.y * grid.scale
        for y in area.minY ..< area.maxY {
            let py = grid.place(y)
            let toCoreY = py - core.y
            let start = grid.start(of: y)
            for x in area.minX ..< area.maxX {
                let pxv = grid.place(x)
                let toCoreX = pxv - core.x
                let lit = light[start + x]
                guard toCoreX * toCoreX + toCoreY * toCoreY <= farthest else { continue }
                let edge = edge(toCoreX / reach.x, toCoreY / reach.y)
                var red = color.x, green = color.y, blue = color.z
                var total = lit
                var prismR: Float = 0, prismG: Float = 0, prismB: Float = 0
                if let prism {
                    let index = (start + x) * 3
                    prismR = prism[index]
                    prismG = prism[index + 1]
                    prismB = prism[index + 2]
                }
                let vx = pxv - disk.x, vy = py - disk.y
                let around = sqrt(vx * vx + vy * vy)
                let angle = atan2(vy, vx)
                let outline = flare.y == 0 ? radius : radius * (1 + star(angle) * flare.y)
                let inside = covered(around, from: outline - px * 0.5, to: outline + px * 0.5)
                var fill = inside * disk.w
                var reveal = mark.x
                if flare.w > 0 {
                    let elapsed = flare.w - 1
                    if mark.x >= 1 {
                        reveal = 1
                    } else if fill > 0 {
                        let grain = fbm(vx / radius * 6, vy / radius * 6 + elapsed * 0.12)
                        let front = reveal * 1.6 - 0.8 + vy / radius + (grain - 0.5) * 0.36
                        reveal = smoothstep(-0.22, 0.22, front) * smoothstep(0, 0.14, reveal)
                    }
                    let rim = around - outline
                    let halo = exp(-rim * rim / (radius * radius * 0.035))
                    if halo > 0 {
                        let wave = 0.5 + 0.5 * sin(angle * 5 + elapsed * 1.7) * sin(angle * 9 - elapsed * 1.1)
                        let patches = wave * wave * wave
                        total += halo * (flare.x * 1.8 + flare.z * (0.08 + patches * 0.34))
                        if prism != nil {
                            let tint = halo * patches * flare.z * 0.3
                            prismR += tint * (0.5 + 0.5 * cos(angle * 2))
                            prismG += tint * (0.5 + 0.5 * cos(angle * 2 + 2.094))
                            prismB += tint * (0.5 + 0.5 * cos(angle * 2 + 4.189))
                        }
                    }
                }
                var alpha = (1 - exp(-total * 1.05)) * edge
                fill *= edge
                if fill > 0 {
                    let ink = mask.map { $0.sample(centerPixelX + ((Float(x) + 0.5) - centerPixelX) * markScale, centerPixelY + ((Float(y) + 0.5) - centerPixelY) * markScale) } ?? 0
                    alpha = alpha * (1 - fill) + fill * (1 - ink * reveal)
                }
                if prism != nil {
                    let top = max(1, max(prismR, max(prismG, prismB)))
                    let amount = min(0.72, sqrt(prismR * prismR + prismG * prismG + prismB * prismB) * 0.48) * (1 - fill)
                    red += (0.4 + prismR / top * 0.6 - red) * amount
                    green += (0.4 + prismG / top * 0.6 - green) * amount
                    blue += (0.4 + prismB / top * 0.6 - blue) * amount
                }
                put(red, green, blue, alpha * color.w, at: (start + x) * 4, to: &pixels)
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
        var light = lightScratch, prism = prismScratch
        (lightScratch, prismScratch) = ([], [])
        defer { (lightScratch, prismScratch) = (light, prism) }
        Self.reset(&light, count: count, limit: max(count * 4, Self.fullLimit))
        let luminance = srgb.x * 0.2126 + srgb.y * 0.7152 + srgb.z * 0.0722
        let spectral = frame.flare.w > 0 && luminance > 0.5
        let color = spectral ? srgb : components
        if spectral { Self.reset(&prism, count: count * 3, limit: nil) }

        let grid = Grid(area: area, columns: rw, scale: s, px: px)
        let core = frame.core
        if let target = coreBox(frame, scale: s)?.intersection(area), !target.isEmpty {
            Self.addCore(core, target, grid, to: &light)
        }
        for item in frame.particles where item.w != 0 && item.z > 0 {
            Self.addParticle(item, radius: particleRadius(item, px: px), grid, to: &light)
        }
        for (segment, info) in zip(frame.segments, frame.segmentInfo) where info.x != 0 {
            Self.addSegment(segment, info, radius: segmentRadius(info, px: px), grid, to: &light, prism: &prism, spectral: spectral)
        }
        for (ring, info) in zip(frame.rings, frame.ringInfo) where ring.w != 0 {
            Self.addRing(ring, info, width: ringWidth(ring, info: info, px: px), limits: ringOuter(ring, info: info, px: px), grid, to: &light)
        }
        for (item, info) in zip(frame.glints, frame.glintInfo) where item.w != 0 {
            Self.addGlint(item, info, radius: glintRadius(item, px: px), grid, to: &light, prism: &prism, spectral: spectral)
        }

        let bytesPerRow = rw * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * rh)
        let viewWidth = Float(width) / s, viewHeight = Float(height) / s
        let reach = SIMD2(max(1, max(core.x, viewWidth - core.x)), max(1, max(core.y, viewHeight - core.y)))
        if morphing {
            Self.drawMorph(frame, light: light, prism: spectral ? prism : nil, color: color, mask: mask, reach: reach, grid, to: &pixels)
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

    private static func quantize(_ value: Float) -> UInt8 {
        return UInt8(min(255, max(0, value * 255 + 0.5)))
    }

    private func drawSprites(_ sprites: [SIMD4<Float>], color: SIMD4<Float>, area: Box, pixels: inout [UInt8], bytesPerRow: Int, scale: Float, viewWidth: Float, viewHeight: Float) {
        let px = 1 / scale
        for index in 0 ..< sprites.count / 2 {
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
            for y in target.minY ..< target.maxY {
                let py = (Float(y) + 0.5) * px
                let qy = py - item.y
                let row = (y - area.minY) * bytesPerRow - area.minX * 4
                for x in target.minX ..< target.maxX {
                    let pxv = (Float(x) + 0.5) * px
                    let qx = pxv - item.x
                    let localX = ux * qx + uy * qy
                    let localY = -uy * qx + ux * qy
                    guard abs(localX) <= limitX, abs(localY) <= limitY else { continue }
                    let cover: Float
                    if mode > 1.5 {
                        let ax = max(abs(localX) - (extentX - extentY), 0)
                        let d = sqrt(ax * ax + localY * localY) - extentY
                        cover = 1 - NeuralRaster.smoothstep(-px * 0.6, px * 0.6, d)
                    } else if mode > 0 {
                        let nx = localX / extentX, ny = localY / extentY
                        let r2 = nx * nx + ny * ny
                        cover = exp(-r2 * 3.2) * (1 - NeuralRaster.smoothstep(0.75, 1, sqrt(r2)))
                    } else {
                        let nx = localX / extentX, ny = localY / extentY
                        let d = (sqrt(nx * nx + ny * ny) - 1) * minExtent
                        cover = 1 - NeuralRaster.smoothstep(-px * 0.6, px * 0.6, d)
                    }
                    let gap = min(min(pxv, viewWidth - pxv), min(py, viewHeight - py))
                    let edge = NeuralRaster.smoothstep(0, 26, gap)
                    let alpha = min(1, max(0, cover * item.w * edge)) * color.w
                    guard alpha > 0 else { continue }
                    let out = row + x * 4
                    let keep = 1 - alpha
                    pixels[out] = NeuralRaster.quantize(color.z * alpha + Float(pixels[out]) / 255 * keep)
                    pixels[out + 1] = NeuralRaster.quantize(color.y * alpha + Float(pixels[out + 1]) / 255 * keep)
                    pixels[out + 2] = NeuralRaster.quantize(color.x * alpha + Float(pixels[out + 2]) / 255 * keep)
                    pixels[out + 3] = NeuralRaster.quantize(alpha + Float(pixels[out + 3]) / 255 * keep)
                }
            }
        }
    }
}
