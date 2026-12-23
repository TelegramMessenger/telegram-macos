import Cocoa
import NeuralActivityMotion

final class ChatNeuralMask {
    let width: Int
    let height: Int
    let bytes: [UInt8]

    init?(_ glyph: CGImage, rect: NSRect, pixelSize: CGSize, scale: CGFloat) {
        let width = max(1, Int(pixelSize.width)), height = max(1, Int(pixelSize.height))
        let viewHeight = CGFloat(height) / scale
        let target = CGRect(x: rect.minX, y: viewHeight - rect.maxY, width: rect.width, height: rect.height)
        guard let bytes = ChatNeuralBitmap.rows(of: glyph, in: target, width: width, height: height, channels: 1, scale: scale, space: CGColorSpace(name: CGColorSpace.linearGray)!, alpha: .alphaOnly) else {
            return nil
        }
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    func sample(_ x: Float, _ y: Float) -> Float {
        let u = x - 0.5, v = y - 0.5
        let fx = floor(u), fy = floor(v)
        let tx = u - fx, ty = v - fy
        let x0 = Int(fx), y0 = Int(fy)
        return bytes.withUnsafeBufferPointer { data -> Float in
            func texel(_ x: Int, _ y: Int) -> Float {
                guard x >= 0, y >= 0, x < width, y < height else {
                    return 0
                }
                return Float(data[y * width + x]) / 255
            }
            let top = texel(x0, y0) + (texel(x0 + 1, y0) - texel(x0, y0)) * tx
            let bottom = texel(x0, y0 + 1) + (texel(x0 + 1, y0 + 1) - texel(x0, y0 + 1)) * tx
            return top + (bottom - top) * ty
        }
    }
}

struct ChatNeuralTint {
    static let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    let components: SIMD4<Float>
    let space: CGColorSpace
    let srgb: SIMD4<Float>

    private static func components(_ color: NSColor) -> SIMD4<Float> {
        return SIMD4(Float(color.redComponent), Float(color.greenComponent), Float(color.blueComponent), Float(color.alphaComponent))
    }

    init(_ color: NSColor, space: CGColorSpace?) {
        let srgb = ChatNeuralTint.components(color.usingColorSpace(.sRGB) ?? NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        self.srgb = srgb
        if let space, space.model == .rgb, let target = NSColorSpace(cgColorSpace: space), let converted = color.usingColorSpace(target) {
            self.components = ChatNeuralTint.components(converted)
            self.space = space
        } else {
            self.components = srgb
            self.space = ChatNeuralTint.srgbSpace
        }
    }
}

struct ChatNeuralRasterOutput {
    let image: CGImage?
    let rect: NSRect
}

enum ChatNeuralBitmap {
    static func rows(of image: CGImage, in rect: CGRect, width: Int, height: Int, channels: Int, scale: CGFloat = 1, space: CGColorSpace, alpha: CGImageAlphaInfo) -> [UInt8]? {
        let rowLength = width * channels
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: rowLength, space: space, bitmapInfo: alpha.rawValue), context.height == height else {
            return nil
        }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.draw(image, in: rect)
        let rowBytes = context.bytesPerRow
        guard let data = context.data, rowLength > 0, height > 0, rowBytes >= rowLength else {
            return nil
        }
        let source = [UInt8](Data(bytes: data, count: rowBytes * height))
        guard source.count == rowBytes * height else {
            return nil
        }
        if rowBytes == rowLength {
            return source
        }
        var packed = [UInt8](repeating: 0, count: rowLength * height)
        for row in 0 ..< height {
            packed[row * rowLength ..< (row + 1) * rowLength] = source[row * rowBytes ..< row * rowBytes + rowLength]
        }
        return packed
    }

    static func pixels(of image: CGImage, space: CGColorSpace) -> NeuralPixels? {
        let width = image.width, height = image.height
        guard let bytes = rows(of: image, in: CGRect(x: 0, y: 0, width: width, height: height), width: width, height: height, channels: 4, space: space, alpha: .premultipliedLast) else {
            return nil
        }
        return NeuralPixels(bytes: bytes, width: width, height: height)
    }

    static func image(_ pixels: NeuralPixels, space: CGColorSpace) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels.bytes) as CFData) else {
            return nil
        }
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        return CGImage(width: pixels.width, height: pixels.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: pixels.width * 4, space: space, bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

final class ChatNeuralRaster {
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

    private var light: UnsafeMutablePointer<Float>?
    private var lightCapacity = 0
    private var prism: UnsafeMutablePointer<Float>?
    private var prismCapacity = 0

    deinit {
        light?.deallocate()
        prism?.deallocate()
    }

    private func lightBuffer(_ count: Int) -> UnsafeMutablePointer<Float> {
        if let light, lightCapacity >= count, lightCapacity <= max(count * 4, ChatNeuralRaster.fullLimit) {
            return light
        }
        light?.deallocate()
        let capacity = count + count / 4
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
        light = buffer
        lightCapacity = capacity
        return buffer
    }

    private func prismBuffer(_ count: Int) -> UnsafeMutablePointer<Float> {
        if let prism, prismCapacity >= count {
            return prism
        }
        prism?.deallocate()
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: count)
        prism = buffer
        prismCapacity = count
        return buffer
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

    private func box(centerX: Float, centerY: Float, radiusX: Float, radiusY: Float, scale: Float) -> Box {
        return Box(minX: Int(floor((centerX - radiusX) * scale)), minY: Int(floor((centerY - radiusY) * scale)), maxX: Int(ceil((centerX + radiusX) * scale)) + 1, maxY: Int(ceil((centerY + radiusY) * scale)) + 1)
    }

    private func coreBox(_ frame: ChatNeuralFrame, scale: Float) -> Box? {
        let core = frame.core
        guard core.w > 0, core.z > 0 else {
            return nil
        }
        let radius = core.z * ChatNeuralRaster.reach(core.w)
        return box(centerX: core.x, centerY: core.y, radiusX: radius, radiusY: radius, scale: scale)
    }

    private func particleRadius(_ item: SIMD4<Float>, px: Float) -> Float {
        return max(item.z + px * 0.6, item.z * sqrt(2.5) * ChatNeuralRaster.reach(abs(item.w) * 0.3))
    }

    private func segmentRadius(_ info: SIMD4<Float>, px: Float) -> Float {
        return max(info.y + px * 0.6, info.z * ChatNeuralRaster.reach(abs(info.x) * 0.55))
    }

    private func ringWidth(_ ring: SIMD4<Float>, info: SIMD4<Float>, px: Float) -> Float {
        return info.z > 0 ? info.z : max(px * 0.7, ring.z * 0.06)
    }

    private func ringOuter(_ ring: SIMD4<Float>, info: SIMD4<Float>, px: Float) -> (inner: Float, outer: Float) {
        let width = ringWidth(ring, info: info, px: px)
        let spread = width * sqrt(14) * ChatNeuralRaster.reach(abs(ring.w) * 1.05)
        let wobble = 0.13 * abs(1 - info.y) * abs(ring.z)
        return (max(0, abs(ring.z) - wobble - spread), abs(ring.z) + wobble + spread)
    }

    private func glintRadius(_ item: SIMD4<Float>, px: Float) -> Float {
        let r = max(item.z, px * 0.4)
        return max(r * 1.3 + px * 0.5, r * sqrt(7) * ChatNeuralRaster.reach(abs(item.w) * 3.75))
    }

    private func spriteBox(_ item: SIMD4<Float>, _ pose: SIMD4<Float>, px: Float, scale: Float) -> Box {
        let extentX = item.z * pose.z + px, extentY = item.z + px
        let radiusX = abs(pose.x) * extentX + abs(pose.y) * extentY
        let radiusY = abs(pose.y) * extentX + abs(pose.x) * extentY
        return box(centerX: item.x, centerY: item.y, radiusX: radiusX, radiusY: radiusY, scale: scale)
    }

    private func region(_ frame: ChatNeuralFrame, full: Box, scale: Float, px: Float, morphing: Bool) -> Box {
        if morphing || full.maxX * full.maxY <= ChatNeuralRaster.fullLimit {
            return full
        }
        var main = Box(minX: 0, minY: 0, maxX: 0, maxY: 0)
        if let core = coreBox(frame, scale: scale) {
            main = main.union(core)
        }
        for item in frame.particles {
            let radius = particleRadius(item, px: px)
            main = main.union(box(centerX: item.x, centerY: item.y, radiusX: radius, radiusY: radius, scale: scale))
        }
        for (segment, info) in zip(frame.segments, frame.segmentInfo) {
            let radius = segmentRadius(info, px: px)
            main = main.union(box(centerX: (segment.x + segment.z) / 2, centerY: (segment.y + segment.w) / 2, radiusX: abs(segment.z - segment.x) / 2 + radius, radiusY: abs(segment.w - segment.y) / 2 + radius, scale: scale))
        }
        for (ring, info) in zip(frame.rings, frame.ringInfo) {
            let outer = ringOuter(ring, info: info, px: px).outer
            main = main.union(box(centerX: ring.x, centerY: ring.y, radiusX: outer, radiusY: outer, scale: scale))
        }
        for item in frame.glints {
            let radius = glintRadius(item, px: px)
            main = main.union(box(centerX: item.x, centerY: item.y, radiusX: radius, radiusY: radius, scale: scale))
        }
        if frame.bound > 0 {
            main = main.intersection(box(centerX: frame.core.x, centerY: frame.core.y, radiusX: frame.bound, radiusY: frame.bound, scale: scale))
        }
        var result = main
        if frame.sprites.count >= 2 {
            for index in 0 ..< frame.sprites.count / 2 {
                result = result.union(spriteBox(frame.sprites[index * 2], frame.sprites[index * 2 + 1], px: px, scale: scale))
            }
        }
        return result.intersection(full)
    }

    func render(_ frame: ChatNeuralFrame, tint: ChatNeuralTint, size: NSSize, scale: CGFloat, mask: ChatNeuralMask?) -> ChatNeuralRasterOutput {
        let width = max(1, Int(max(1, size.width * scale))), height = max(1, Int(max(1, size.height * scale)))
        let full = Box(minX: 0, minY: 0, maxX: width, maxY: height)
        let s = Float(scale)
        let px = 1 / s
        let morphing = frame.disk.w != 0 || frame.flare.w > 0
        let area = region(frame, full: full, scale: s, px: px, morphing: morphing)
        guard !area.isEmpty else {
            return ChatNeuralRasterOutput(image: nil, rect: .zero)
        }
        let rw = area.maxX - area.minX, rh = area.maxY - area.minY
        let count = rw * rh
        let light = lightBuffer(count)
        light.initialize(repeating: 0, count: count)
        let luminance = tint.srgb.x * 0.2126 + tint.srgb.y * 0.7152 + tint.srgb.z * 0.0722
        let spectral = frame.flare.w > 0 && luminance > 0.5
        let color = spectral ? tint.srgb : tint.components
        let space = spectral ? ChatNeuralTint.srgbSpace : tint.space
        let prism: UnsafeMutablePointer<Float>? = spectral ? prismBuffer(count * 3) : nil
        prism?.initialize(repeating: 0, count: count * 3)

        func clip(_ value: Box) -> Box {
            return value.intersection(area)
        }

        let core = frame.core
        if let target = coreBox(frame, scale: s).map(clip), !target.isEmpty {
            let inverse = 1 / (core.z * core.z)
            let columns = (target.minX ..< target.maxX).map { x -> Float in
                let dx = (Float(x) + 0.5) * px - core.x
                return exp(-dx * dx * inverse)
            }
            columns.withUnsafeBufferPointer { columns in
                for y in target.minY ..< target.maxY {
                    let dy = (Float(y) + 0.5) * px - core.y
                    let weight = core.w * exp(-dy * dy * inverse)
                    let row = light + (y - area.minY) * rw - area.minX
                    for x in target.minX ..< target.maxX {
                        row[x] += weight * columns[x - target.minX]
                    }
                }
            }
        }

        for item in frame.particles {
            guard item.w != 0, item.z > 0 else {
                continue
            }
            let radius = particleRadius(item, px: px)
            let target = clip(box(centerX: item.x, centerY: item.y, radiusX: radius, radiusY: radius, scale: s))
            guard !target.isEmpty else {
                continue
            }
            let r = item.z, w = item.w
            let low = r - px * 0.6, high = r + px * 0.6
            let inverse = 1 / (r * r * 2.5)
            let limit = radius * radius
            for y in target.minY ..< target.maxY {
                let dy = (Float(y) + 0.5) * px - item.y
                let row = light + (y - area.minY) * rw - area.minX
                for x in target.minX ..< target.maxX {
                    let dx = (Float(x) + 0.5) * px - item.x
                    let d2 = dx * dx + dy * dy
                    guard d2 <= limit else {
                        continue
                    }
                    let d = sqrt(d2)
                    let body = 1 - ChatNeuralRaster.smoothstep(low, high, d)
                    let halo = exp(-d2 * inverse) * 0.3
                    row[x] += w * (body + halo)
                }
            }
        }

        for (segment, info) in zip(frame.segments, frame.segmentInfo) {
            guard info.x != 0 else {
                continue
            }
            let radius = segmentRadius(info, px: px)
            let target = clip(box(centerX: (segment.x + segment.z) / 2, centerY: (segment.y + segment.w) / 2, radiusX: abs(segment.z - segment.x) / 2 + radius, radiusY: abs(segment.w - segment.y) / 2 + radius, scale: s))
            guard !target.isEmpty else {
                continue
            }
            let ax = segment.z - segment.x, ay = segment.w - segment.y
            let lengthInverse = 1 / max(ax * ax + ay * ay, 1e-5)
            let low = info.y - px * 0.6, high = info.y + px * 0.6
            let inverse = 1 / (info.z * info.z)
            let limit = radius * radius
            let hue = info.w > 0 ? SIMD3<Float>(0.5 + 0.5 * cos(info.w * 6.283), 0.5 + 0.5 * cos(info.w * 6.283 + 2.094), 0.5 + 0.5 * cos(info.w * 6.283 + 4.189)) : nil
            for y in target.minY ..< target.maxY {
                let py = (Float(y) + 0.5) * px - segment.y
                let offset = (y - area.minY) * rw - area.minX
                for x in target.minX ..< target.maxX {
                    let pxv = (Float(x) + 0.5) * px - segment.x
                    let t = min(1, max(0, (pxv * ax + py * ay) * lengthInverse))
                    let dx = pxv - ax * t, dy = py - ay * t
                    let d2 = dx * dx + dy * dy
                    guard d2 <= limit else {
                        continue
                    }
                    let d = sqrt(d2)
                    let hot = 1 - ChatNeuralRaster.smoothstep(low, high, d)
                    let glow = exp(-d2 * inverse)
                    let energy = info.x * (hot * 1.6 + glow * 0.55)
                    light[offset + x] += energy
                    if let hue, let prism {
                        let index = (offset + x) * 3
                        prism[index] += energy * hue.x
                        prism[index + 1] += energy * hue.y
                        prism[index + 2] += energy * hue.z
                    }
                }
            }
        }

        for (ring, info) in zip(frame.rings, frame.ringInfo) {
            guard ring.w != 0 else {
                continue
            }
            let (inner, outer) = ringOuter(ring, info: info, px: px)
            let target = clip(box(centerX: ring.x, centerY: ring.y, radiusX: outer, radiusY: outer, scale: s))
            guard !target.isEmpty else {
                continue
            }
            let seed = info.x
            let calm = 1 - info.y
            let drawn = info.z
            let width = ringWidth(ring, info: info, px: px)
            let far = 1 / (width * width * 14)
            let innerLimit = inner * inner, outerLimit = outer * outer
            let phase5 = seed * 6.3, phase9 = -seed * 11 + ring.z * 0.4, phase3 = seed * 13, phase7 = -seed * 5
            let cos5 = cos(phase5), sin5 = sin(phase5), cos9 = cos(phase9), sin9 = sin(phase9)
            let cos3 = cos(phase3), sin3 = sin(phase3), cos7 = cos(phase7), sin7 = sin(phase7)
            for y in target.minY ..< target.maxY {
                let vy = (Float(y) + 0.5) * px - ring.y
                let row = light + (y - area.minY) * rw - area.minX
                for x in target.minX ..< target.maxX {
                    let vx = (Float(x) + 0.5) * px - ring.x
                    let l2 = vx * vx + vy * vy
                    guard l2 >= innerLimit, l2 <= outerLimit else {
                        continue
                    }
                    let length = sqrt(l2)
                    let c1: Float = length > 0 ? vx / length : 1, s1: Float = length > 0 ? vy / length : 0
                    let c2 = c1 * c1 - s1 * s1, s2 = 2 * c1 * s1
                    let c3 = c2 * c1 - s2 * s1, s3 = c2 * s1 + s2 * c1
                    let c5 = c3 * c2 - s3 * s2, s5 = c3 * s2 + s3 * c2
                    let c7 = c5 * c2 - s5 * s2, s7 = c5 * s2 + s5 * c2
                    let c9 = c7 * c2 - s7 * s2, s9 = c7 * s2 + s7 * c2
                    let wobble = (0.08 * (s5 * cos5 + c5 * sin5) + 0.05 * (s9 * cos9 + c9 * sin9)) * calm
                    let d = length - ring.z * (1 + wobble)
                    let shape: Float
                    if drawn > 0 {
                        shape = 1
                    } else {
                        let arcs = ChatNeuralRaster.smoothstep(-0.3, 0.9, (s3 * cos3 + c3 * sin3) * 0.6 + (s7 * cos7 + c7 * sin7) * 0.4)
                        shape = 0.25 + 0.75 * arcs
                    }
                    let wide = exp(-d * d * far)
                    let wide2 = wide * wide, wide4 = wide2 * wide2, wide8 = wide4 * wide4
                    row[x] += ring.w * shape * (wide8 * wide4 * wide2 * 0.7 + 0.35 * wide)
                }
            }
        }

        for (item, info) in zip(frame.glints, frame.glintInfo) {
            guard item.w != 0 else {
                continue
            }
            let radius = glintRadius(item, px: px)
            let target = clip(box(centerX: item.x, centerY: item.y, radiusX: radius, radiusY: radius, scale: s))
            guard !target.isEmpty else {
                continue
            }
            let r = max(item.z, px * 0.4)
            let hot = 1 / (r * r * 0.32), glow = 1 / (r * r * 7)
            let hue = SIMD3<Float>(0.5 + 0.5 * cos(info.y), 0.5 + 0.5 * cos(info.y + 2.094), 0.5 + 0.5 * cos(info.y + 4.189))
            let limit = radius * radius
            for y in target.minY ..< target.maxY {
                let dy = (Float(y) + 0.5) * px - item.y
                let offset = (y - area.minY) * rw - area.minX
                for x in target.minX ..< target.maxX {
                    let dx = (Float(x) + 0.5) * px - item.x
                    let d2 = dx * dx + dy * dy
                    guard d2 <= limit else {
                        continue
                    }
                    let distance = sqrt(d2)
                    let angle = atan2(dy, dx) + info.x
                    let base = 0.5 + 0.5 * cos(angle * 6)
                    let rays = base * base * base * base * base
                    let outline = r * (0.4 + rays * 0.9)
                    let star = 1 - ChatNeuralRaster.smoothstep(outline - px * 0.5, outline + px * 0.5, distance)
                    let energy = item.w * (star * 1.5 + exp(-d2 * hot) * 1.8 + exp(-d2 * glow) * 0.45)
                    light[offset + x] += energy
                    if let prism {
                        let index = (offset + x) * 3
                        prism[index] += hue.x * energy
                        prism[index + 1] += hue.y * energy
                        prism[index + 2] += hue.z * energy
                    }
                }
            }
        }

        let bytesPerRow = rw * 4
        let pixels = UnsafeMutablePointer<UInt8>.allocate(capacity: bytesPerRow * rh)
        let viewWidth = Float(width) / s, viewHeight = Float(height) / s
        let reachX = max(1, max(core.x, viewWidth - core.x)), reachY = max(1, max(core.y, viewHeight - core.y))
        let bound2 = frame.bound > 0 ? frame.bound * frame.bound : Float.greatestFiniteMagnitude
        let colorA = color.w
        let disk = frame.disk, mark = frame.mark, flare = frame.flare
        let radius = max(disk.z, 0.001)
        let markScale = 1 / max(mark.z, 0.01)
        let centerPixelX = disk.x * s, centerPixelY = disk.y * s
        for y in area.minY ..< area.maxY {
            let py = (Float(y) + 0.5) * px
            let toCoreY = py - core.y
            let rowLight = light + (y - area.minY) * rw - area.minX
            let rowPixels = pixels + (y - area.minY) * bytesPerRow - area.minX * 4
            for x in area.minX ..< area.maxX {
                let out = rowPixels + x * 4
                let pxv = (Float(x) + 0.5) * px
                let toCoreX = pxv - core.x
                let lit = rowLight[x]
                guard toCoreX * toCoreX + toCoreY * toCoreY <= bound2, morphing || lit != 0 else {
                    out[0] = 0
                    out[1] = 0
                    out[2] = 0
                    out[3] = 0
                    continue
                }
                let cx = toCoreX / reachX, cy = toCoreY / reachY
                let spread = cx * cx + cy * cy
                let edge = spread <= 0.6084 ? 1 : 1 - ChatNeuralRaster.smoothstep(0.78, 1, sqrt(spread))
                var alpha = (1 - exp(-lit * 1.05)) * edge
                var red = color.x, green = color.y, blue = color.z
                if morphing {
                    var total = lit
                    var prismR: Float = 0, prismG: Float = 0, prismB: Float = 0
                    if let prism {
                        let index = ((y - area.minY) * rw + (x - area.minX)) * 3
                        prismR = prism[index]
                        prismG = prism[index + 1]
                        prismB = prism[index + 2]
                    }
                    let ink = mask.map { $0.sample(centerPixelX + ((Float(x) + 0.5) - centerPixelX) * markScale, centerPixelY + ((Float(y) + 0.5) - centerPixelY) * markScale) } ?? 0
                    let vx = pxv - disk.x, vy = py - disk.y
                    let around = sqrt(vx * vx + vy * vy)
                    let angle = atan2(vy, vx)
                    let first = 0.5 + 0.5 * cos(angle * 7 + 0.4)
                    let second = 0.5 + 0.5 * cos(angle * 11 - 1.1)
                    let first2 = first * first, second2 = second * second
                    let second5 = second2 * second2 * second
                    let star = first2 * first2 * first2 * first * 0.42 + second5 * second5 * 0.22
                    let outline = radius * (1 + star * flare.y)
                    let inside = 1 - ChatNeuralRaster.smoothstep(outline - px * 0.5, outline + px * 0.5, around)
                    var fill = inside * disk.w
                    var reveal = mark.x
                    if flare.w > 0 {
                        let elapsed = flare.w - 1
                        let grain = ChatNeuralRaster.fbm(vx / radius * 6, vy / radius * 6 + elapsed * 0.12)
                        let front = reveal * 1.6 - 0.8 + vy / radius + (grain - 0.5) * 0.36
                        reveal = mark.x >= 1 ? 1 : ChatNeuralRaster.smoothstep(-0.22, 0.22, front) * ChatNeuralRaster.smoothstep(0, 0.14, reveal)
                        let rim = around - outline
                        let halo = exp(-rim * rim / (radius * radius * 0.035))
                        let wave = 0.5 + 0.5 * sin(angle * 5 + elapsed * 1.7) * sin(angle * 9 - elapsed * 1.1)
                        let patches = wave * wave * wave
                        total += halo * (flare.x * 1.8 + flare.z * (0.08 + patches * 0.34))
                        let tint = halo * patches * flare.z * 0.3
                        prismR += tint * (0.5 + 0.5 * cos(angle * 2))
                        prismG += tint * (0.5 + 0.5 * cos(angle * 2 + 2.094))
                        prismB += tint * (0.5 + 0.5 * cos(angle * 2 + 4.189))
                        alpha = (1 - exp(-total * 1.05)) * edge
                    }
                    fill *= edge
                    let cutout = ink * reveal
                    alpha = alpha * (1 - fill) + fill * (1 - cutout)
                    if spectral {
                        let top = max(1, max(prismR, max(prismG, prismB)))
                        let amount = min(0.72, sqrt(prismR * prismR + prismG * prismG + prismB * prismB) * 0.48) * (1 - fill)
                        red += (0.4 + prismR / top * 0.6 - red) * amount
                        green += (0.4 + prismG / top * 0.6 - green) * amount
                        blue += (0.4 + prismB / top * 0.6 - blue) * amount
                    }
                }
                let a = alpha * colorA
                out[0] = ChatNeuralRaster.quantize(blue * a)
                out[1] = ChatNeuralRaster.quantize(green * a)
                out[2] = ChatNeuralRaster.quantize(red * a)
                out[3] = ChatNeuralRaster.quantize(a)
            }
        }

        if frame.sprites.count >= 2 {
            drawSprites(frame.sprites, color: color, area: area, pixels: pixels, bytesPerRow: bytesPerRow, scale: s, viewWidth: viewWidth, viewHeight: viewHeight)
        }

        let rect = NSRect(x: CGFloat(area.minX) / scale, y: CGFloat(area.minY) / scale, width: CGFloat(rw) / scale, height: CGFloat(rh) / scale)
        guard let provider = CGDataProvider(dataInfo: nil, data: pixels, size: bytesPerRow * rh, releaseData: { _, data, _ in
            data.deallocate()
        }) else {
            pixels.deallocate()
            return ChatNeuralRasterOutput(image: nil, rect: rect)
        }
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        let image = CGImage(width: rw, height: rh, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: space, bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        return ChatNeuralRasterOutput(image: image, rect: rect)
    }

    private static func quantize(_ value: Float) -> UInt8 {
        return UInt8(min(255, max(0, value * 255 + 0.5)))
    }

    private func drawSprites(_ sprites: [SIMD4<Float>], color: SIMD4<Float>, area: Box, pixels: UnsafeMutablePointer<UInt8>, bytesPerRow: Int, scale: Float, viewWidth: Float, viewHeight: Float) {
        let px = 1 / scale
        for index in 0 ..< sprites.count / 2 {
            let item = sprites[index * 2], pose = sprites[index * 2 + 1]
            let target = spriteBox(item, pose, px: px, scale: scale).intersection(area)
            guard !target.isEmpty else {
                continue
            }
            let extentX = item.z * pose.z, extentY = item.z
            let limitX = extentX + px, limitY = extentY + px
            let determinant = pose.x * pose.x + pose.y * pose.y
            guard determinant > 0 else {
                continue
            }
            let ux = pose.x / determinant, uy = pose.y / determinant
            let mode = pose.w
            let minExtent = min(extentX, extentY)
            for y in target.minY ..< target.maxY {
                let py = (Float(y) + 0.5) * px
                let qy = py - item.y
                let row = pixels + (y - area.minY) * bytesPerRow - area.minX * 4
                for x in target.minX ..< target.maxX {
                    let pxv = (Float(x) + 0.5) * px
                    let qx = pxv - item.x
                    let localX = ux * qx + uy * qy
                    let localY = -uy * qx + ux * qy
                    guard abs(localX) <= limitX, abs(localY) <= limitY else {
                        continue
                    }
                    let cover: Float
                    if mode > 1.5 {
                        let ax = max(abs(localX) - (extentX - extentY), 0)
                        let d = sqrt(ax * ax + localY * localY) - extentY
                        cover = 1 - ChatNeuralRaster.smoothstep(-px * 0.6, px * 0.6, d)
                    } else if mode > 0 {
                        let nx = localX / extentX, ny = localY / extentY
                        let r2 = nx * nx + ny * ny
                        cover = exp(-r2 * 3.2) * (1 - ChatNeuralRaster.smoothstep(0.75, 1, sqrt(r2)))
                    } else {
                        let nx = localX / extentX, ny = localY / extentY
                        let d = (sqrt(nx * nx + ny * ny) - 1) * minExtent
                        cover = 1 - ChatNeuralRaster.smoothstep(-px * 0.6, px * 0.6, d)
                    }
                    let gap = min(min(pxv, viewWidth - pxv), min(py, viewHeight - py))
                    let edge = ChatNeuralRaster.smoothstep(0, 26, gap)
                    let alpha = min(1, max(0, cover * item.w * edge)) * color.w
                    guard alpha > 0 else {
                        continue
                    }
                    let out = row + x * 4
                    let keep = 1 - alpha
                    out[0] = ChatNeuralRaster.quantize(color.z * alpha + Float(out[0]) / 255 * keep)
                    out[1] = ChatNeuralRaster.quantize(color.y * alpha + Float(out[1]) / 255 * keep)
                    out[2] = ChatNeuralRaster.quantize(color.x * alpha + Float(out[2]) / 255 * keep)
                    out[3] = ChatNeuralRaster.quantize(alpha + Float(out[3]) / 255 * keep)
                }
            }
        }
    }
}
