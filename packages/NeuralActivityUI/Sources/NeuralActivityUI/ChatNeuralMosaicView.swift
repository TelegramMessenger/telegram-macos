import Cocoa
import QuartzCore
import simd

final class ChatNeuralMosaicRaster {
    private struct Tile {
        let position: SIMD2<Float>
        let color: SIMD3<Float>
        let tint: SIMD3<Float>
        let inside: Float
        let radius: Float
    }

    private struct Grid {
        let size: NSSize
        let scale: CGFloat
        let center: SIMD2<Float>
        let radius: Float
        let cell: Float
        let space: CGColorSpace
        let rowMin: Int
        let columnMin: Int
        let rows: Int
        let columns: Int
        let tiles: [Tile]
    }

    private let image: CGImage
    private var grid: Grid?
    private var buffer: UnsafeMutablePointer<Float>?
    private var capacity = 0

    init(image: CGImage) {
        self.image = image
    }

    deinit {
        buffer?.deallocate()
    }

    private static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - edge0) / (edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }

    private static func luminance(_ color: SIMD3<Float>) -> Float {
        return color.x * 0.299 + color.y * 0.587 + color.z * 0.114
    }

    private func pixels(space: CGColorSpace) -> (data: [UInt8], width: Int, height: Int)? {
        let width = image.width, height = image.height
        guard width > 0, height > 0 else {
            return nil
        }
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = data.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return false
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? (data, width, height) : nil
    }

    private func sample(_ source: (data: [UInt8], width: Int, height: Int), _ u: Float, _ v: Float) -> SIMD3<Float> {
        let x = u * Float(source.width) - 0.5, y = v * Float(source.height) - 0.5
        let fx = floor(x), fy = floor(y)
        let tx = x - fx, ty = y - fy
        func texel(_ column: Int, _ row: Int) -> SIMD3<Float> {
            let cx = min(max(column, 0), source.width - 1), cy = min(max(row, 0), source.height - 1)
            let index = (cy * source.width + cx) * 4
            return SIMD3(Float(source.data[index]), Float(source.data[index + 1]), Float(source.data[index + 2])) / 255
        }
        let x0 = Int(fx), y0 = Int(fy)
        let top = texel(x0, y0) + (texel(x0 + 1, y0) - texel(x0, y0)) * tx
        let bottom = texel(x0, y0 + 1) + (texel(x0 + 1, y0 + 1) - texel(x0, y0 + 1)) * tx
        return top + (bottom - top) * ty
    }

    private func makeGrid(size: NSSize, scale: CGFloat, center: SIMD2<Float>, radius: Float, cell: Float, space: CGColorSpace) -> Grid? {
        if let grid, grid.size == size, grid.scale == scale, grid.center == center, grid.radius == radius, grid.cell == cell, grid.space == space {
            return grid
        }
        guard cell > 0, radius > 0, let source = pixels(space: space) else {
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
                let luminance = ChatNeuralMosaicRaster.luminance(color)
                let depth = sqrt(max(0, 1 - simd_dot(normal, normal)))
                let inside = 1 - ChatNeuralMosaicRaster.smoothstep(0.92, 1, simd_length(normal))
                let tint = simd_min(SIMD3(repeating: 1), color * (0.6 + 0.4 * ChatNeuralMosaicRaster.smoothstep(0.5, 0.95, luminance)))
                tiles.append(Tile(position: position, color: color, tint: tint, inside: inside, radius: cell * (0.2 + 0.2 * sqrt(luminance)) * (0.7 + 0.3 * depth)))
            }
        }
        let grid = Grid(size: size, scale: scale, center: center, radius: radius, cell: cell, space: space, rowMin: rowMin, columnMin: columnMin, rows: rows, columns: columns, tiles: tiles)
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

    private func scratch(_ count: Int) -> UnsafeMutablePointer<Float> {
        if let buffer, capacity >= count {
            return buffer
        }
        buffer?.deallocate()
        let created = UnsafeMutablePointer<Float>.allocate(capacity: count)
        buffer = created
        capacity = count
        return created
    }

    func render(_ frame: ChatNeuralFrame, pieces: [SIMD4<Float>], info: [SIMD4<Float>], center: SIMD2<Float>, radius: Float, cell: Float, size: NSSize, scale: CGFloat, space: CGColorSpace) -> CGImage? {
        let width = max(1, Int(max(1, size.width * scale))), height = max(1, Int(max(1, size.height * scale)))
        guard let grid = makeGrid(size: size, scale: scale, center: center, radius: radius, cell: cell, space: space) else {
            return nil
        }
        let s = Float(scale)
        let px = 1 / s
        let count = width * height
        let fields = scratch(count * 9)
        fields.initialize(repeating: 0, count: count * 9)
        let bolts = fields, body = fields + count, glow = fields + count * 2, flyColor = fields + count * 3, glowColor = fields + count * 6
        var vacancy = [Float](repeating: 0, count: grid.tiles.count)

        func range(_ lower: Float, _ upper: Float, _ limit: Int) -> Range<Int> {
            let start = max(0, Int(floor(lower * s))), end = min(limit, Int(ceil(upper * s)) + 1)
            return start ..< max(start, end)
        }

        for (segment, value) in zip(frame.segments, frame.segmentInfo) {
            guard value.x != 0 else {
                continue
            }
            let ratio = abs(value.x) * 0.55 / ChatNeuralRaster.cutoff
            let reach = max(value.y + px * 0.6, value.z * (ratio > 1 ? sqrt(log(ratio)) : 0))
            let ax = segment.z - segment.x, ay = segment.w - segment.y
            let lengthInverse = 1 / max(ax * ax + ay * ay, 1e-5)
            let low = value.y - px * 0.6, high = value.y + px * 0.6
            let inverse = 1 / (value.z * value.z)
            for y in range(min(segment.y, segment.w) - reach, max(segment.y, segment.w) + reach, height) {
                let py = (Float(y) + 0.5) * px - segment.y
                for x in range(min(segment.x, segment.z) - reach, max(segment.x, segment.z) + reach, width) {
                    let pxv = (Float(x) + 0.5) * px - segment.x
                    let t = min(1, max(0, (pxv * ax + py * ay) * lengthInverse))
                    let dx = pxv - ax * t, dy = py - ay * t
                    let d2 = dx * dx + dy * dy
                    guard d2 <= reach * reach else {
                        continue
                    }
                    let hot = 1 - ChatNeuralMosaicRaster.smoothstep(low, high, sqrt(d2))
                    bolts[y * width + x] += value.x * (hot * 1.6 + exp(-d2 * inverse) * 0.55)
                }
            }
        }

        for (piece, value) in zip(pieces, info) {
            let lift = value.x
            if let home = tileIndex(grid, x: piece.z, y: piece.w), simd_distance(SIMD2(piece.z, piece.w), grid.tiles[home].position) < cell * 0.3 {
                vacancy[home] = max(vacancy[home], ChatNeuralMosaicRaster.smoothstep(0, 0.25, lift))
            }
            guard lift >= 0.01 else {
                continue
            }
            let color = tileIndex(grid, x: piece.z, y: piece.w).map { grid.tiles[$0].color } ?? .zero
            let r = cell * (0.22 + 0.2 * sqrt(ChatNeuralMosaicRaster.luminance(color))) * (1 + 0.4 * lift)
            let strength = 0.3 * lift * value.z
            let ratio = abs(strength) / ChatNeuralRaster.cutoff
            let reach = max(r + px * 0.7, r * sqrt(6) * (ratio > 1 ? sqrt(log(ratio)) : 0))
            let low = r - px * 0.7, high = r + px * 0.7
            let rise = ChatNeuralMosaicRaster.smoothstep(0, 0.2, lift)
            let inverse = 1 / (r * r * 6)
            for y in range(piece.y - reach, piece.y + reach, height) {
                let dy = (Float(y) + 0.5) * px - piece.y
                for x in range(piece.x - reach, piece.x + reach, width) {
                    let dx = (Float(x) + 0.5) * px - piece.x
                    let d2 = dx * dx + dy * dy
                    guard d2 <= reach * reach else {
                        continue
                    }
                    let index = y * width + x
                    let b = (1 - ChatNeuralMosaicRaster.smoothstep(low, high, sqrt(d2))) * rise
                    if b > body[index] {
                        body[index] = b
                        flyColor[index * 3] = color.x
                        flyColor[index * 3 + 1] = color.y
                        flyColor[index * 3 + 2] = color.z
                    }
                    let h = exp(-d2 * inverse) * strength
                    glow[index] += h
                    glowColor[index * 3] += color.x * h
                    glowColor[index * 3 + 1] += color.y * h
                    glowColor[index * 3 + 2] += color.z * h
                }
            }
        }

        let bytesPerRow = width * 4
        let pixels = UnsafeMutablePointer<UInt8>.allocate(capacity: bytesPerRow * height)
        for y in 0 ..< height {
            let py = (Float(y) + 0.5) * px
            for x in 0 ..< width {
                let index = y * width + x
                let pxv = (Float(x) + 0.5) * px
                let bolt = bolts[index]
                let spark = bolt != 0 ? (1 - exp(-bolt * 1.4)) * 0.55 : 0
                var flat: Float = 0
                var flatR: Float = 0, flatG: Float = 0, flatB: Float = 0
                if let tile = tileIndex(grid, x: pxv, y: py) {
                    let item = grid.tiles[tile]
                    let tileRadius = item.radius * (1 - vacancy[tile])
                    let dx = pxv - item.position.x, dy = py - item.position.y
                    flat = (1 - ChatNeuralMosaicRaster.smoothstep(tileRadius - px * 0.7, tileRadius + px * 0.7, sqrt(dx * dx + dy * dy))) * item.inside
                    flatR = item.tint.x
                    flatG = item.tint.y
                    flatB = item.tint.z
                }
                let fly = body[index]
                let shine = glow[index]
                let speck = max(flat, fly)
                let rest = 1 - speck
                let flatAmount = flat * (1 - fly)
                var red = flatR * flatAmount + spark * rest
                var green = flatG * flatAmount + spark * rest
                var blue = flatB * flatAmount + spark * rest
                if fly > 0 {
                    let color = flyColor + index * 3
                    red += min(1, color[0] * 1.25 + 0.1) * fly
                    green += min(1, color[1] * 1.25 + 0.1) * fly
                    blue += min(1, color[2] * 1.25 + 0.1) * fly
                }
                if shine > 0 {
                    let color = glowColor + index * 3
                    let amount = min(shine, 1) * rest
                    red += min(1, color[0] / shine * 1.3) * amount
                    green += min(1, color[1] / shine * 1.3) * amount
                    blue += min(1, color[2] / shine * 1.3) * amount
                }
                let alpha = min(1, max(0, max(speck, max(min(shine, 1), spark))))
                let out = pixels + index * 4
                out[0] = ChatNeuralMosaicRaster.quantize(min(blue, alpha))
                out[1] = ChatNeuralMosaicRaster.quantize(min(green, alpha))
                out[2] = ChatNeuralMosaicRaster.quantize(min(red, alpha))
                out[3] = ChatNeuralMosaicRaster.quantize(alpha)
            }
        }
        guard let provider = CGDataProvider(dataInfo: nil, data: pixels, size: bytesPerRow * height, releaseData: { _, data, _ in
            data.deallocate()
        }) else {
            pixels.deallocate()
            return nil
        }
        let bitmap = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: space, bitmapInfo: bitmap, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private static func quantize(_ value: Float) -> UInt8 {
        return UInt8(min(255, max(0, value * 255 + 0.5)))
    }
}

private final class ChatNeuralMosaicDriver {
    static let queue = DispatchQueue(label: "chat.neural.mosaic", qos: .userInteractive)

    private let lock = NSLock()
    private var cloud = ChatNeuralCloud(seed: UInt64.random(in: 1 ... UInt64.max))
    private let started = CACurrentMediaTime()
    private var timer: DispatchSourceTimer?
    private var size: NSSize = .zero
    private var scale: CGFloat = 2
    private var space = ChatNeuralTint.srgbSpace
    private var homes: [SIMD2<Float>] = []
    private var homesSize: NSSize = .zero
    private var settleStart: Double?
    private var generation = 0
    private var pending: (image: CGImage?, built: Int)?
    private var delivering = false
    private let raster: ChatNeuralMosaicRaster
    let radiusFactor: Float
    let tilesPerRadius: Float
    var show: ((CGImage?) -> Void)?

    init(image: CGImage, radiusFactor: Float, tilesPerRadius: Float) {
        self.raster = ChatNeuralMosaicRaster(image: image)
        self.radiusFactor = radiusFactor
        self.tilesPerRadius = tilesPerRadius
    }

    func configure(size: NSSize? = nil, scale: CGFloat? = nil, space: CGColorSpace? = nil) {
        lock.lock()
        if let size, size != self.size {
            self.size = size
            generation += 1
        }
        if let scale, scale != self.scale {
            self.scale = scale
            generation += 1
        }
        if let space, space.model == .rgb {
            self.space = space
        }
        lock.unlock()
    }

    func start() {
        guard timer == nil else {
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: ChatNeuralMosaicDriver.queue)
        timer.schedule(deadline: .now(), repeating: 1.0 / 60, leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in
            self?.draw()
        }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    func settle() {
        lock.lock()
        if settleStart == nil {
            settleStart = CACurrentMediaTime() - started
        }
        lock.unlock()
    }

    private func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    private func makeHomes(size: NSSize, radius: Float, cell: Float) {
        guard homesSize != size else {
            return
        }
        homesSize = size
        let center = SIMD2(Float(size.width / 2), Float(size.height / 2))
        let span = Int(ceil(radius / cell)) + 1
        var tiles: [SIMD2<Float>] = []
        for row in -span ... span {
            let shift: Float = abs(row) % 2 == 1 ? 0.5 : 0
            for column in -span - 1 ... span + 1 {
                let local = SIMD2(Float(column) + 0.5 + shift, Float(row) + 0.5) * cell
                if simd_length(local) < radius * 0.9 {
                    tiles.append(center + local)
                }
            }
        }
        var generator = SystemRandomNumberGenerator()
        homes = tiles.shuffled(using: &generator)
    }

    private func draw() {
        lock.lock()
        let time = CACurrentMediaTime() - started
        cloud.step(to: time)
        let size = self.size, scale = self.scale, space = self.space
        let built = generation
        let frame = cloud.frame(time: time, size: size)
        let radius = Float(min(size.width, size.height)) * radiusFactor
        let cell = radius / tilesPerRadius
        makeHomes(size: size, radius: radius, cell: cell)
        let homes = self.homes
        let settling = settleStart.map { 1 - smooth(Float($0), Float($0) + 0.6, Float(time)) } ?? 1
        lock.unlock()
        guard size.width > 0, size.height > 0, !homes.isEmpty else {
            return
        }
        var pieces: [SIMD4<Float>] = []
        var info: [SIMD4<Float>] = []
        pieces.reserveCapacity(frame.particles.count)
        info.reserveCapacity(frame.particles.count)
        for (index, particle) in frame.particles.enumerated() {
            let home = homes[index % homes.count]
            let cycle = (Float(time) * 0.12 + Float(index) * 0.618).truncatingRemainder(dividingBy: 1)
            let lift = smooth(0.06, 0.2, cycle) * (1 - smooth(0.42, 0.56, cycle)) * settling
            let current = home + (SIMD2(particle.x, particle.y) - home) * lift
            pieces.append(SIMD4(current.x, current.y, home.x, home.y))
            info.append(SIMD4(lift, particle.z, min(1, particle.w * 1.4 + 0.3), 0))
        }
        let image = raster.render(frame, pieces: pieces, info: info, center: SIMD2(Float(size.width / 2), Float(size.height / 2)), radius: radius, cell: cell, size: size, scale: scale, space: space)
        lock.lock()
        pending = (image, built)
        let schedule = !delivering
        delivering = true
        lock.unlock()
        if schedule {
            DispatchQueue.main.async { [weak self] in
                self?.apply()
            }
        }
    }

    private func apply() {
        lock.lock()
        let item = pending
        pending = nil
        delivering = false
        let current = generation
        let show = self.show
        lock.unlock()
        guard let item, item.built == current else {
            return
        }
        show?(item.image)
    }

    deinit {
        timer?.cancel()
    }
}

public final class ChatNeuralMosaicView: NSView {
    private let canvas = CALayer()
    private let driver: ChatNeuralMosaicDriver?

    public init(frame frameRect: NSRect, image: CGImage, radiusFactor: CGFloat = 0.46, tilesPerRadius: CGFloat = 8) {
        let driver = ChatNeuralMosaicDriver(image: image, radiusFactor: Float(radiusFactor), tilesPerRadius: Float(tilesPerRadius))
        driver.configure(size: frameRect.size)
        self.driver = driver
        super.init(frame: frameRect)
        driver.show = { [weak self] image in
            self?.show(image)
        }
        wantsLayer = true
        canvas.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "contentsScale": NSNull(), "hidden": NSNull()]
        canvas.contentsGravity = .resize
        canvas.frame = bounds
        layer?.addSublayer(canvas)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public static var isAvailable: Bool {
        return true
    }

    public override var wantsUpdateLayer: Bool {
        return true
    }

    public override func updateLayer() {
    }

    public override var isFlipped: Bool {
        return true
    }

    private func show(_ image: CGImage?) {
        canvas.contents = image
        canvas.frame = layer?.bounds ?? bounds
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateScale()
        updateTimer()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateScale()
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateScale()
        canvas.frame = layer?.bounds ?? bounds
    }

    public override func viewDidHide() {
        super.viewDidHide()
        updateTimer()
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        updateTimer()
    }

    private func updateScale() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        driver?.configure(size: bounds.size, scale: scale, space: window?.colorSpace?.cgColorSpace)
        canvas.contentsScale = scale
    }

    private lazy var windowWatch = ChatNeuralWindowWatch { [weak self] in
        self?.updateTimer()
    }

    private func updateTimer() {
        windowWatch.watch(window)
        if ChatNeuralWindowWatch.isVisible(window) && !isHiddenOrHasHiddenAncestor {
            driver?.start()
        } else {
            driver?.stop()
        }
    }

    public func settle(completion: @escaping () -> Void) {
        driver?.settle()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: completion)
    }

    deinit {
        driver?.stop()
    }
}
