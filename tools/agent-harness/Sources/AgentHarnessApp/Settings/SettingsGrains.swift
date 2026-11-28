import AppKit
import Metal
import QuartzCore

struct SettingsGrainField {
    struct Grain {
        var x: Float
        var y: Float
        var vx: Float
        var vy: Float
        var radius: Float
        var tone: Float
        var pace: Float
        var age: Float
        var stop: Float
        var far: Bool
        var passed: Bool
        var fading: Bool
    }

    static let source: Float = 16
    static let thinning: Float = 0.8
    static let escape: Float = 0.12
    static let trail: Float = 16
    static let reach: Float = 2.4
    static let spread: Float = 8
    static let touch: Float = 8
    static let stride = 4

    private(set) var grains: [Grain] = []
    private var sorted: [Grain] = []
    private var starts: [Int32] = []
    private var pushes: [SIMD2<Float>] = []
    private var rooms: [Float] = []
    private var state: UInt64
    private var owed: Float = 0
    private var feed: Float = 0
    private var due: Float = 0
    private var edge: Float = 0
    private var seeded = false

    init(seed: UInt64) {
        state = (seed &* 0x9E3779B97F4A7C15) | 1
    }

    static func inside(_ level: Float) -> Float {
        return min(20_000, max(0, level)) * source * (1 - thinning / 2)
    }

    static let trailing = source * (1 - thinning) * (1 - escape) * trail

    static func beyond(_ level: Float, width: Float) -> Float {
        return min(20_000, max(0, width - max(0, level))) * source * (1 - thinning) * escape + trailing
    }

    static func count(for level: Float, width: Float) -> Int {
        return Int(inside(level) + beyond(level, width: width))
    }

    static func fade(for level: Float) -> Float {
        return min(10, max(3, level * 0.3))
    }

    private mutating func random() -> Float {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Float(state >> 40) / 16_777_216
    }

    private mutating func sample() -> Float {
        let thinning = SettingsGrainField.thinning
        return (1 - sqrtf(max(0, 1 - 2 * thinning * random() * (1 - thinning / 2)))) / thinning
    }

    private mutating func fate(_ grain: inout Grain) {
        grain.far = false
        grain.passed = false
        grain.stop = 3 + min(60, -SettingsGrainField.trail * logf(max(0.0001, 1 - random())))
    }

    private mutating func make(height: Float) -> Grain {
        let depth = random()
        let radius = 0.34 + 0.2 * random()
        let inset = radius + 0.6
        var grain = Grain(x: 0, y: inset + random() * max(0, height - inset * 2), vx: 0, vy: 0, radius: radius, tone: 0.55 + 0.33 * depth + 0.12 * random(), pace: 0.97 + 0.06 * depth, age: 1, stop: 3, far: false, passed: false, fading: false)
        fate(&grain)
        return grain
    }

    private mutating func arrange(columns: Int, rows: Int) {
        let cells = columns * rows
        let cell = SettingsGrainField.reach
        var starts = self.starts
        self.starts = []
        starts.removeAll(keepingCapacity: true)
        starts.append(contentsOf: repeatElement(0, count: cells + 1))
        var sorted = self.sorted
        self.sorted = []
        sorted.removeAll(keepingCapacity: true)
        sorted.append(contentsOf: grains)
        grains.withUnsafeBufferPointer { items in
            starts.withUnsafeMutableBufferPointer { starts in
                sorted.withUnsafeMutableBufferPointer { sorted in
                    for item in items {
                        let column = min(columns - 1, max(0, Int((item.x + 4) / cell)))
                        let row = min(rows - 1, max(0, Int(item.y / cell)))
                        starts[column * rows + row + 1] += 1
                    }
                    var total: Int32 = 0
                    for index in 1 ... cells {
                        let size = starts[index]
                        starts[index] = total
                        total += size
                    }
                    for item in items {
                        let column = min(columns - 1, max(0, Int((item.x + 4) / cell)))
                        let row = min(rows - 1, max(0, Int(item.y / cell)))
                        let slot = column * rows + row + 1
                        sorted[Int(starts[slot])] = item
                        starts[slot] += 1
                    }
                }
            }
        }
        self.sorted = grains
        grains = sorted
        self.starts = starts
    }

    private mutating func press(columns: Int, rows: Int, level: Float) {
        let reach = SettingsGrainField.reach
        let limit = reach * reach
        let spread = SettingsGrainField.spread
        let wide = spread * spread
        var pushes = self.pushes
        self.pushes = []
        pushes.removeAll(keepingCapacity: true)
        pushes.append(contentsOf: repeatElement(.zero, count: grains.count))
        rooms.removeAll(keepingCapacity: true)
        for grain in grains {
            let place = min(1, max(0, grain.x / level))
            rooms.append(min(reach, 1.28 / (1 - SettingsGrainField.thinning * place).squareRoot()) * (0.2 + 0.625 * grain.radius))
        }
        grains.withUnsafeBufferPointer { items in
            starts.withUnsafeBufferPointer { starts in
                pushes.withUnsafeMutableBufferPointer { pushes in
                    for column in 0 ..< columns {
                        for row in 0 ..< rows {
                            let cell = column * rows + row
                            let from = Int(starts[cell])
                            let to = Int(starts[cell + 1])
                            guard from < to else { continue }
                            let upper = row + 1 < rows ? Int(starts[cell + 2]) : to
                            var side = 0
                            var edge = 0
                            if column + 1 < columns {
                                side = Int(starts[(column + 1) * rows + max(row - 1, 0)])
                                edge = Int(starts[(column + 1) * rows + min(row + 1, rows - 1) + 1])
                            }
                            for index in from ..< to {
                                let x = items[index].x
                                let y = items[index].y
                                let room = rooms[index]
                                var own = SIMD2<Float>(0, 0)
                                var other = index + 1
                                var last = upper
                                for pass in 0 ..< 2 {
                                    if pass == 1 {
                                        other = side
                                        last = edge
                                    }
                                    while other < last {
                                        let dx = items[other].x - x
                                        let dy = items[other].y - y
                                        let square = dx * dx + dy * dy
                                        if square < limit, square > 0.000001 {
                                            let range = room + rooms[other]
                                            let distance = square.squareRoot()
                                            if distance < range {
                                                let force = 58 * (range - distance) / distance
                                                let push = SIMD2<Float>(dx * force, dy * force)
                                                own -= push
                                                pushes[other] += push
                                            }
                                        }
                                        other += 1
                                    }
                                }
                                pushes[index] += own
                            }
                        }
                    }
                    let first = min(columns - 1, max(0, Int((level + 4) / reach)))
                    let begin = Int(starts[first * rows])
                    let count = items.count
                    var index = begin
                    while index < count {
                        if items[index].far {
                            let x = items[index].x
                            let y = items[index].y
                            var other = index + 1
                            while other < count, items[other].x - x < spread + reach {
                                if items[other].far {
                                    let dx = items[other].x - x
                                    let dy = items[other].y - y
                                    let square = dx * dx + dy * dy
                                    if square < wide, square > 0.000001 {
                                        let distance = square.squareRoot()
                                        let push = SIMD2<Float>(dx * 30 * (1 - distance / spread) / distance, 0)
                                        pushes[index] -= push
                                        pushes[other] += push
                                    }
                                }
                                other += 1
                            }
                        }
                        index += 1
                    }
                }
            }
        }
        self.pushes = pushes
    }

    mutating func step(delta: Float, level: Float, flow: Float, energy: Float, height: Float, width: Float, cursor: SIMD2<Float>? = nil) {
        guard height.isFinite, height > 4, delta > 0, level.isFinite, level > 0, width.isFinite else { return }
        let level = min(level, 20_000)
        let delta = min(delta, 0.025)
        let mid = height / 2
        let thinning = SettingsGrainField.thinning
        let pull = (13 + 20 * powf(max(0, flow), 1.2)) * energy
        let fresh: Float = energy > 0 ? 0 : 1
        let fade = SettingsGrainField.fade(for: level)
        let end = max(level, min(20_000, width)) + 3
        let columns = Int((max(end, level + 64) + 8) / SettingsGrainField.reach) + 1
        let rows = Int(height / SettingsGrainField.reach) + 1
        arrange(columns: columns, rows: rows)
        press(columns: columns, rows: rows, level: level)
        let blend = 1 - expf(-delta / 0.1)
        let touch = SettingsGrainField.touch
        let shifted = seeded && edge > 0 && edge != level
        var index = 0
        while index < grains.count {
            var grain = grains[index]
            var push = pushes[index]
            if let cursor {
                let away = SIMD2<Float>(grain.x - cursor.x, grain.y - cursor.y)
                let square = away.x * away.x + away.y * away.y
                if square < touch * touch {
                    let distance = max(0.5, square.squareRoot())
                    let near = 1 - distance / touch
                    push += away * (3000 * near * near / distance)
                }
            }
            if push.x < 0 {
                push.x *= min(1, max(0, grain.x / 8))
            }
            let across = (grain.y - mid) / mid
            let place = min(1, max(0, grain.x / level))
            let lane = grain.passed ? 1 : 1 - 0.06 * across * across
            if shifted, !grain.passed {
                let ratio = (1 - thinning * min(1, max(0, grain.x / edge))) / (1 - thinning * place)
                grain.vx *= ratio
                if ratio > 1, !grain.fading, random() * ratio > 1 {
                    grain.fading = true
                    grain.age = min(grain.age, 0.25)
                }
            }
            let target = pull * (grain.passed ? 1 : grain.pace) * lane / (1 - thinning * place)
            grain.vx += (target - grain.vx) * blend + push.x * delta
            grain.vy += -grain.vy * blend + push.y * delta
            grain.x += grain.vx * delta
            grain.y += grain.vy * delta
            grain.age += grain.fading ? -delta : delta
            let inset = grain.radius + 0.6
            if grain.y < inset {
                grain.y = inset
                grain.vy = max(0, grain.vy)
            } else if grain.y > height - inset {
                grain.y = height - inset
                grain.vy = min(0, grain.vy)
            }
            if grain.x < -4 {
                grain.x = -4
                grain.vx = max(0, grain.vx)
            }
            if grain.passed, !grain.fading, grain.x < level {
                grain.fading = true
                grain.age = min(grain.age, 0.25)
            }
            if !grain.passed, grain.x >= level {
                grain.passed = true
                if !grain.fading {
                    owed += SettingsGrainField.escape
                    if owed >= 1 {
                        owed -= 1
                        grain.far = true
                        let shown = (min(end - 1, level + grain.stop - 1) - grain.x + grain.vx * delta) / fade
                        grain.age = min(grain.age, min(1, max(0, shown)) / 4)
                    }
                }
            }
            if (grain.fading && grain.age <= 0) || grain.x > (grain.far ? end : min(end, level + grain.stop)) {
                let last = grains.count - 1
                grains[index] = grains[last]
                pushes[index] = pushes[last]
                grains.removeLast()
                pushes.removeLast()
                continue
            }
            grains[index] = grain
            index += 1
        }
        if !seeded {
            let inside = SettingsGrainField.inside(level)
            let beyond = SettingsGrainField.beyond(level, width: width)
            let trailing = SettingsGrainField.trailing
            for _ in 0 ..< Int(inside + beyond) {
                var grain = make(height: height)
                let pick = random() * (inside + beyond)
                if pick < inside {
                    grain.x = sample() * level
                } else if pick < inside + trailing {
                    grain.x = level + random() * grain.stop
                    grain.passed = true
                } else {
                    grain.x = level + random() * max(0, width - level)
                    grain.far = true
                    grain.passed = true
                }
                grain.vx = pull * grain.pace / (1 - thinning * min(1, grain.x / level))
                grain.age = fresh
                grains.append(grain)
            }
        } else if grains.count < 40_000 {
            let old = min(edge, level)
            let start = min(level, old + pull / (1 - thinning * old / level) * delta)
            let under = thinning / 2 * old * (level - old) / level
            let over = (level - start) * (1 - thinning / 2 * (level + start) / level)
            due += SettingsGrainField.source * (under + over)
            while due >= 1 {
                due -= 1
                var grain = make(height: height)
                if random() * (under + over) < under {
                    grain.x = old * sqrtf(random())
                } else {
                    let mass = start - thinning / 2 * start * start / level + random() * over
                    grain.x = min(level, level * (1 - sqrtf(max(0, 1 - 2 * thinning * mass / level))) / thinning)
                }
                grain.vx = pull * grain.pace / (1 - thinning * grain.x / level)
                grain.age = fresh
                grains.append(grain)
            }
            feed += SettingsGrainField.source * pull * 0.98 * delta
            while feed >= 1 {
                feed -= 1
                var grain = make(height: height)
                grain.x = -grain.radius - random() * max(0.6, pull * delta)
                grain.vx = pull * grain.pace
                grains.append(grain)
            }
        }
        edge = level
        seeded = true
    }

    func write(into values: inout [Float], level: Float, width: Float) {
        values.removeAll(keepingCapacity: true)
        values.reserveCapacity(grains.count * SettingsGrainField.stride)
        let fade = SettingsGrainField.fade(for: level)
        let end = max(level, width) + 2
        for grain in grains {
            let left = grain.far ? (end - grain.x) / 12 : (min(end, level + grain.stop - 1) - grain.x) / fade
            values.append(grain.x)
            values.append(grain.y)
            values.append(grain.radius)
            values.append(grain.tone * min(1, grain.age * 4) * min(1, max(0, left)))
        }
    }
}

struct SettingsGrainUniforms {
    var ink = SIMD4<Float>(0, 0, 0, 1)
    var size = SIMD4<Float>(1, 1, 2, 0)
}

final class SettingsGrainRenderer {
    private static let lock = NSLock()
    private static var built: SettingsGrainRenderer?
    private static var warming = false

    static var shared: SettingsGrainRenderer? {
        lock.lock()
        defer { lock.unlock() }
        return built
    }

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    static func warm() {
        lock.lock()
        let begins = !warming
        warming = true
        lock.unlock()
        guard begins else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let renderer = SettingsGrainRenderer()
            lock.lock()
            built = renderer
            lock.unlock()
        }
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct GrainUniforms {
        float4 ink;
        float4 size;
    };

    struct GrainVertex {
        float4 position [[position]];
        float2 local;
        float radius [[flat]];
        float alpha [[flat]];
    };

    vertex GrainVertex grainVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant GrainUniforms &u [[buffer(0)]], constant float4 *grains [[buffer(1)]]) {
        float4 grain = grains[iid];
        float2 corner = float2(vid & 1, (vid >> 1) & 1) * 2.0 - 1.0;
        float2 local = corner * (grain.z + 0.15 + 0.3 / u.size.z);
        float2 point = grain.xy + local;
        GrainVertex out;
        out.position = float4(point.x / u.size.x * 2.0 - 1.0, 1.0 - point.y / u.size.y * 2.0, 0.0, 1.0);
        out.local = local;
        out.radius = grain.z;
        out.alpha = grain.w;
        return out;
    }

    fragment float4 grainFragment(GrainVertex in [[stage_in]], constant GrainUniforms &u [[buffer(0)]]) {
        float soft = 0.1 + 0.3 / u.size.z;
        float cover = (1.0 - smoothstep(in.radius - soft, in.radius + soft, length(in.local))) * in.alpha;
        return float4(u.ink.rgb * cover, cover);
    }
    """

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = try? device.makeLibrary(source: SettingsGrainRenderer.source, options: nil) else {
            return nil
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "grainVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "grainFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        descriptor.colorAttachments[0].isBlendingEnabled = true
        descriptor.colorAttachments[0].sourceRGBBlendFactor = .one
        descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else {
            return nil
        }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
    }

    func makeLayer() -> CAMetalLayer {
        let layer = CAMetalLayer()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.isOpaque = false
        layer.framebufferOnly = true
        layer.presentsWithTransaction = false
        layer.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "opacity": NSNull()]
        return layer
    }

    func draw(_ uniforms: SettingsGrainUniforms, grains: UnsafeRawBufferPointer, count: Int, into layer: CAMetalLayer) {
        guard layer.drawableSize.width >= 1, layer.drawableSize.height >= 1, let drawable = layer.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var values = uniforms
        let length = MemoryLayout<SettingsGrainUniforms>.stride
        let size = count * SettingsGrainField.stride * MemoryLayout<Float>.stride
        if count > 0, size <= grains.count, let base = grains.baseAddress, let store = device.makeBuffer(bytes: base, length: size, options: .storageModeShared) {
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBytes(&values, length: length, index: 0)
            encoder.setVertexBuffer(store, offset: 0, index: 1)
            encoder.setFragmentBytes(&values, length: length, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
        }
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    static func components(_ color: NSColor) -> SIMD4<Float> {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        return SIMD4(Float(rgb.redComponent), Float(rgb.greenComponent), Float(rgb.blueComponent), 1)
    }
}
