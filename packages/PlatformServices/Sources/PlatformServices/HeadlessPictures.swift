import Foundation

private typealias Ink = SIMD4<Float>
private typealias Sample = (CGFloat, CGFloat) -> Ink

private func mix(_ a: Ink, _ b: Ink, _ amount: Float) -> Ink {
    a + (b - a) * amount
}

private final class PictureSpace {
    enum Conversion {
        case unchanged, toSRGB, toP3

        func apply(_ r: Float, _ g: Float, _ b: Float) -> Ink {
            switch self {
            case .unchanged: return Ink(r, g, b, 1)
            case .toSRGB:
                return Ink(1.22494018 * r - 0.22494018 * g, -0.04205695 * r + 1.04205695 * g,
                           -0.01963755 * r - 0.07863605 * g + 1.09827360 * b, 1)
            case .toP3:
                return Ink(0.82246197 * r + 0.17753803 * g, 0.03319420 * r + 0.96680580 * g,
                           0.01708263 * r + 0.07239744 * g + 0.91051993 * b, 1)
            }
        }
    }

    typealias Buffer = (bytes: [UInt8], conversion: Conversion)
    let output: PlatformColorSpace
    let linear: Bool
    let tiles = PictureTiles()
    private var inputBytesLeft = 3 * PlatformPixels.byteLimit
    private var filterBytesLeft = 64 * 1024 * 1024
    private var filterSamplesLeft = 512 * 1024 * 1024
    private var buffers: [ObjectIdentifier: Buffer] = [:]

    init(output: PlatformColorSpace, linear: Bool) {
        self.output = output
        self.linear = linear
    }

    func reserveFilter(bytes: Int, samples: Int) -> Bool {
        guard bytes <= filterBytesLeft, samples <= filterSamplesLeft else { return false }
        filterBytesLeft -= bytes
        filterSamplesLeft -= samples
        return true
    }

    func buffer(_ image: PlatformImage) -> Buffer? {
        let id = ObjectIdentifier(image.storage)
        if let buffer = buffers[id] { return buffer }
        guard let pixels = image.pixels, let conversion = conversion(from: pixels.colorSpace),
              pixels.premultipliedRGBA.count <= inputBytesLeft else { return nil }
        let buffer: Buffer = (Array(pixels.premultipliedRGBA), conversion)
        inputBytesLeft -= buffer.bytes.count
        buffers[id] = buffer
        return buffer
    }

    func conversion(from source: PlatformColorSpace) -> Conversion? {
        if source == output, !linear || source == .sRGB || source == .displayP3 { return .unchanged }
        if source == .sRGB, output == .displayP3 { return .toP3 }
        if source == .displayP3, output == .sRGB { return .toSRGB }
        return nil
    }

    static func decode(_ c: Float) -> Float {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    static func encode(_ c: Float) -> Float {
        if c <= 0 { return 0 }
        if c >= 1 { return 1 }
        return c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
    }

    static func standardRGB(_ color: PlatformColor) -> PlatformColor? {
        let c = color.components
        guard c.count == 4, c.allSatisfy(\.isFinite) else { return nil }
        if color.space == .sRGB { return color }
        guard color.space == .displayP3 else { return nil }
        let rgb = Conversion.toSRGB.apply(decode(Float(c[0])), decode(Float(c[1])), decode(Float(c[2])))
        return PlatformColor(red: CGFloat(encode(rgb.x)), green: CGFloat(encode(rgb.y)), blue: CGFloat(encode(rgb.z)), alpha: color.alpha)
    }

    static let decoded = (0...255).map { decode(Float($0) / 255) }

    func color(_ color: PlatformColor) -> Ink? {
        let c = color.components
        guard let conversion = conversion(from: color.space), c.count == 4, c.allSatisfy({ (0...1).contains($0) }) else { return nil }
        return input(Ink(Float(c[0]), Float(c[1]), Float(c[2]), 1) * Float(c[3]), conversion)
    }

    func pixel(_ data: [UInt8], at i: Int, _ conversion: Conversion) -> Ink {
        let alpha = data[i + 3]
        if alpha == 0 { return .zero }
        if alpha == 255, linear {
            let table = PictureSpace.decoded
            return conversion.apply(table[Int(data[i])], table[Int(data[i + 1])], table[Int(data[i + 2])])
        }
        let r = min(data[i], alpha), g = min(data[i + 1], alpha), b = min(data[i + 2], alpha)
        return input(Ink(Float(r), Float(g), Float(b), Float(alpha)) / 255, conversion)
    }

    func input(_ pixel: Ink, _ conversion: Conversion) -> Ink {
        guard linear || conversion != .unchanged, pixel.w > 0 else { return pixel }
        let c = pixel / pixel.w
        let result = conversion.apply(Self.decode(c.x), Self.decode(c.y), Self.decode(c.z))
        if linear { return result * pixel.w }
        return Ink(Self.encode(result.x), Self.encode(result.y), Self.encode(result.z), 1) * pixel.w
    }

    func bytes(_ pixel: Ink) -> Ink {
        guard linear, pixel.w > 0 else { return pixel * 255 }
        let c = pixel / pixel.w
        return Ink(Self.encode(c.x), Self.encode(c.y), Self.encode(c.z), 1) * (pixel.w * 255)
    }
}

private struct PictureBitmap {
    let width: Int
    let height: Int
    let data: [UInt8]
    let space: PictureSpace
    let conversion: PictureSpace.Conversion

    init?(_ image: PlatformImage, space: PictureSpace) {
        width = image.width
        height = image.height
        guard width > 0, height > 0, let buffer = space.buffer(image) else { return nil }
        (data, conversion) = buffer
        guard width <= data.count / 4 / height, width * height * 4 == data.count else { return nil }
        self.space = space
    }

    private func pixel(_ x: Int, _ y: Int) -> Ink {
        let i = ((height - 1 - y) * width + x) * 4
        return space.pixel(data, at: i, conversion)
    }

    func readRow(_ first: Int, _ y: Int, _ line: inout [Ink]) {
        let data = data, conversion = conversion, start = ((height - 1 - y) * width + first) * 4
        guard conversion == .unchanged, !space.linear, line.count >= 4 else {
            let table = PictureSpace.decoded, linear = space.linear
            for i in line.indices {
                let at = start + i * 4
                if linear, data[at + 3] == 255 {
                    line[i] = conversion.apply(table[Int(data[at])], table[Int(data[at + 1])], table[Int(data[at + 2])]) * PictureReduction.scale
                } else {
                    line[i] = pixel(first + i, y) * PictureReduction.scale
                }
            }
            return
        }
        for block in stride(from: 0, to: line.count, by: 4) {
            let i = min(block, line.count - 4), at = start + i * 4
            guard at >= 0, at < data.count, data.count - at >= 16 else { return }
            let b = SIMD16<UInt8>(data[at], data[at + 1], data[at + 2], data[at + 3], data[at + 4], data[at + 5], data[at + 6], data[at + 7],
                                      data[at + 8], data[at + 9], data[at + 10], data[at + 11], data[at + 12], data[at + 13], data[at + 14], data[at + 15])
            let pixels = (Ink(SIMD4<Int32>(Int32(b[0]), Int32(b[1]), Int32(b[2]), Int32(b[3]))), Ink(SIMD4<Int32>(Int32(b[4]), Int32(b[5]), Int32(b[6]), Int32(b[7]))),
                          Ink(SIMD4<Int32>(Int32(b[8]), Int32(b[9]), Int32(b[10]), Int32(b[11]))), Ink(SIMD4<Int32>(Int32(b[12]), Int32(b[13]), Int32(b[14]), Int32(b[15]))))
            (line[i], line[i + 1], line[i + 2], line[i + 3]) = pixels
            if (pixels.0 + pixels.1 + pixels.2 + pixels.3).w < 1020 {
                for k in i ..< i + 4 {
                    let pixel = line[k], alpha = Ink(repeating: pixel.w)
                    line[k] = pixel.replacing(with: alpha, where: pixel .> alpha)
                }
            }
        }
    }

    func sample(_ x: CGFloat, _ y: CGFloat) -> Ink {
        sampleGrid(x, y, width: width, height: height, pixel: pixel)
    }
}

private func sampleGrid(_ x: CGFloat, _ y: CGFloat, width: Int, height: Int, pixel: (Int, Int) -> Ink) -> Ink {
    guard x >= 0, x < CGFloat(width), y >= 0, y < CGFloat(height) else { return .zero }
    let u = max(0, x - 0.5), v = max(0, y - 0.5)
    let left = Int(u), bottom = Int(v)
    let right = min(left + 1, width - 1), top = min(bottom + 1, height - 1)
    let dx = Float(u - CGFloat(left)), dy = Float(v - CGFloat(bottom))
    let a = pixel(left, bottom)
    if dx == 0, dy == 0 { return a }
    return mix(mix(a, pixel(right, bottom), dx), mix(pixel(left, top), pixel(right, top), dx), dy)
}

private final class Picture: PlatformPicture {
    let extent: CGRect
    private static let maximumNodes = 128
    private static let maximumSide = 16_384
    private static let maximumPixels = 16 * 1024 * 1024
    private static let maximumSamples = 256 * 1024 * 1024
    private let cost: Int
    private let prepare: (PictureSpace) -> Sample?
    private var image: PlatformImage?

    init(_ extent: CGRect, cost: Int = 1, prepare: @escaping (PictureSpace) -> Sample?) {
        self.extent = extent
        self.cost = min(cost, Self.maximumNodes + 1)
        self.prepare = cost <= Self.maximumNodes ? prepare : { _ in nil }
    }

    convenience init(_ image: PlatformImage) {
        self.init(NSMakeRect(0, 0, CGFloat(image.width), CGFloat(image.height))) { space in PictureBitmap(image, space: space)?.sample }
        self.image = image
    }

    static func unavailable(_ extent: CGRect) -> Picture { Picture(extent) { _ in nil } }

    private static func reduced(_ source: @escaping Sample, _ extent: CGRect, by transform: AffineTransform, cost: Int, image: PlatformImage?, space: PictureSpace) -> Sample {
        guard !extent.isUnbounded, !extent.isMissing, let inverse = transform.inverted() else { return source }
        let bounds = extent.normalized, across = 1 / hypot(inverse.m11, inverse.m21), down = 1 / hypot(inverse.m12, inverse.m22)
        guard min(across, down) < 0.9 else { return source }
        let upright = max(abs(transform.m12), abs(transform.m21)) < 1e-6 * min(across, down), turned = max(abs(transform.m11), abs(transform.m22)) < 1e-6 * min(across, down)
        func axis(_ lower: CGFloat, _ upper: CGFloat, _ scale: CGFloat, _ part: CGFloat, _ shift: CGFloat) -> PictureReductionAxis? {
            let filters = scale < 0.9, isStraight = upright || turned, step = filters || isStraight ? scale : 1
            return PictureReductionAxis(lower: lower, upper: upper, scale: step, offset: isStraight ? (part < 0 ? -shift : shift) : -lower * step, filters: filters)
        }
        guard let x = axis(NSMinX(bounds), NSMaxX(bounds), across, turned ? transform.m12 : transform.m11, turned ? transform.tY : transform.tX),
              let y = axis(NSMinY(bounds), NSMaxY(bounds), down, turned ? transform.m21 : transform.m22, turned ? transform.tX : transform.tY) else { return source }
        return PictureReduction(x: x, y: y, linear: space.linear, cost: cost, tiles: space.tiles, reserve: { space.reserveFilter(bytes: 0, samples: $0) }, source: source, readRow: image.flatMap { PictureBitmap($0, space: space)?.readRow }).sample
    }

    func transformed(by transform: AffineTransform) -> PlatformPicture {
        guard let inverse = transform.inverted(),
              [inverse.m11, inverse.m12, inverse.m21, inverse.m22, inverse.tX, inverse.tY].allSatisfy(\.isFinite) else {
            return Self.unavailable(.missing)
        }
        let bounds: CGRect
        if extent.isUnbounded || extent.isMissing {
            bounds = extent
        } else {
            let rect = extent.normalized
            let corners = [(NSMinX(rect), NSMinY(rect)), (NSMaxX(rect), NSMinY(rect)), (NSMinX(rect), NSMaxY(rect)), (NSMaxX(rect), NSMaxY(rect))]
                .map { transform.transform(CGPoint(x: $0, y: $1)) }
            let x = corners.map(\.x).sorted(), y = corners.map(\.y).sorted()
            bounds = NSMakeRect(x[0], y[0], x[3] - x[0], y[3] - y[0])
        }
        return Picture(bounds, cost: cost + 1) { [extent, cost, image, prepare] space in
            guard let source = prepare(space).map({ Self.reduced($0, extent, by: transform, cost: cost, image: image, space: space) }) else { return nil }
            return { x, y in
                let p = inverse.transform(CGPoint(x: x, y: y))
                return source(p.x, p.y)
            }
        }
    }

    func resized(to size: CGSize) -> PlatformPicture {
        guard !NSEqualSizes(size, extent.size) else { return self }
        let bounds = CGRect(origin: CGPoint(), size: size)
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              extent.size.width != 0, extent.size.height != 0, !extent.isUnbounded else { return Self.unavailable(bounds) }
        let sourceRect = extent.normalized
        let sx = sourceRect.size.width / size.width, sy = sourceRect.size.height / size.height
        let transform = AffineTransform(m11: 1 / sx, m12: 0, m21: 0, m22: 1 / sy, tX: -sourceRect.origin.x / sx, tY: -sourceRect.origin.y / sy)
        return Picture(bounds, cost: cost + 1) { [cost, image, prepare] space in
            guard let source = prepare(space).map({ Self.reduced($0, sourceRect, by: transform, cost: cost, image: image, space: space) }) else { return nil }
            return { x, y in
                guard x >= 0, y >= 0, x < size.width, y < size.height else { return .zero }
                return source(sourceRect.origin.x + x * sx, sourceRect.origin.y + y * sy)
            }
        }
    }

    func cropped(to rect: CGRect) -> PlatformPicture {
        let bounds = extent.clipped(to: rect)
        return Picture(bounds, cost: cost + 1) { [prepare] space in
            guard let source = prepare(space) else { return nil }
            return { x, y in bounds.covers(CGPoint(x: x, y: y)) ? source(x, y) : .zero }
        }
    }

    private func combine(_ other: PlatformPicture, _ blend: @escaping (Ink, Ink) -> Ink) -> Picture {
        let bounds = extent.combined(with: other.extent)
        guard let base = other as? Picture else { return Self.unavailable(bounds) }
        return Picture(bounds, cost: cost + base.cost + 1) { [prepare] space in
            guard let a = prepare(space), let b = base.prepare(space) else { return nil }
            return { x, y in blend(a(x, y), b(x, y)) }
        }
    }

    func composited(over base: PlatformPicture) -> PlatformPicture {
        combine(base) { a, b in a + b * (1 - a.w) }
    }

    private func mapped(inSRGB: Bool = false, _ transform: @escaping (Ink, Bool) -> Ink) -> Picture {
        Picture(extent, cost: cost + 1) { [prepare] space in
            guard let source = prepare(space) else { return nil }
            let convert = inSRGB && space.linear && space.output == .displayP3
            return { [linear = space.linear] x, y in
                let pixel = source(x, y)
                guard pixel.w > 0 else { return .zero }
                let color = pixel / pixel.w
                guard convert else { return transform(color, linear) * pixel.w }
                let rgb = PictureSpace.Conversion.toSRGB.apply(color.x, color.y, color.z)
                let result = transform(rgb, linear)
                return PictureSpace.Conversion.toP3.apply(result.x, result.y, result.z) * pixel.w
            }
        }
    }

    private func channels(_ curve: @escaping (Float) -> Float) -> Picture {
        mapped { color, _ in Ink(curve(color.x), curve(color.y), curve(color.z), 1) }
    }

    private func blurred(_ sigma: CGFloat) -> Picture {
        guard sigma != 0 else { return self }
        let bounds = extent.normalized, minX = bounds.origin.x, minY = bounds.origin.y, maxX = NSMaxX(bounds), maxY = NSMaxY(bounds)
        guard !NSIsEmptyRect(bounds), !bounds.isUnbounded, [minX, maxX, minY, maxY].allSatisfy(\.isFinite) else { return Self.unavailable(extent) }
        guard let width = Int(exactly: ceil(bounds.size.width)), let height = Int(exactly: ceil(bounds.size.height)),
              (1...Self.maximumSide).contains(width), (1...Self.maximumSide).contains(height),
              width * height <= Self.maximumPixels else { return Self.unavailable(extent) }
        return Picture(extent, cost: cost + 1) { [prepare, cost] space in
            guard let kernel = PictureGaussian(width: width, height: height, sigma: sigma, cost: cost, reserve: space.reserveFilter),
                  let source = prepare(space) else { return nil }
            let pixels = kernel.apply { x, y in
                let column = max(0, min(width - 1, x)), row = max(0, min(height - 1, y))
                return source(min(maxX.nextDown, minX + CGFloat(column) + 0.5),
                              min(maxY.nextDown, minY + CGFloat(row) + 0.5))
            }
            let step = CGFloat(kernel.step), border = CGFloat(kernel.border)
            let columns = kernel.width, rows = kernel.height
            return { x, y in
                guard bounds.covers(CGPoint(x: x, y: y)) else { return .zero }
                return sampleGrid((x - minX) / step + border, (y - minY) / step + border,
                                  width: columns, height: rows) { pixels[$1 * columns + $0] }
            }
        }
    }

    func applying(_ effect: PlatformPictureEffect) -> PlatformPicture {
        switch effect {
        case .blur(let sigma): return blurred(sigma)
        case .encodeSRGB: return channels(PictureSpace.encode)
        case .decodeSRGB: return channels(PictureSpace.decode)
        case let .vignetteAndGrain(vignette, grain):
            guard vignette.isFinite, grain.isFinite else { return Self.unavailable(extent) }
            if vignette == 0, grain <= 0 { return self }
            return Picture(extent, cost: cost + 1) { [prepare, extent] space in
                guard var filter = PictureVignetteAndGrain(extent: extent, vignette: vignette, grain: grain),
                      let source = prepare(space) else { return nil }
                return { x, y in filter.apply(source(x, y), x, y) }
            }
        case let .temperature(neutral, target):
            guard let balance = PictureWhiteBalance(neutral: neutral, target: target) else { return Self.unavailable(extent) }
            if neutral == target { return self }
            return mapped(inSRGB: true, balance.apply)
        case let .highlightShadow(highlights, shadows):
            guard highlights.isFinite, shadows.isFinite else { return Self.unavailable(extent) }
            let light = Float(min(1, max(0, highlights))), shade = Float(min(1, max(-1, shadows)))
            if light == 1, shade == 0 { return self }
            return mapped(inSRGB: true, PictureHighlightsAndShadows(highlights: light, shadows: shade).apply)
        case let .toneCurve(values):
            var points: [Float] = [0, 0.25, 0.5, 0.75, 1]
            for (index, value) in values.prefix(5).enumerated() {
                guard (0...1).contains(value) else { return Self.unavailable(extent) }
                points[index] = Float(value)
            }
            if points == [0, 0.25, 0.5, 0.75, 1] { return self }
            let curve = PictureCurve(points[0], points[1], points[2], points[3], points[4])
            func adjust(_ c: Float) -> Float {
                PictureSpace.decode(min(1, max(0, curve.value(PictureSpace.encode(c)))))
            }
            return mapped(inSRGB: true) { c, _ in Ink(adjust(c.x), adjust(c.y), adjust(c.z), 1) }
        case .adjustments(let values):
            if values.isNeutral { return self }
            return Picture(extent, cost: cost + 1) { [prepare, extent] space in
                guard let filter = PictureAdjustmentFilter(extent: extent, values), let source = prepare(space) else { return nil }
                return { x, y in filter.apply(source(x, y), x, y) }
            }
        case let .polynomial(a, b, c, d):
            let (a, b, c, d) = (Float(a), Float(b), Float(c), Float(d))
            guard a.isFinite, b.isFinite, c.isFinite, d.isFinite else { return Self.unavailable(extent) }
            return channels { x in min(1, max(0, ((d * x + c) * x + b) * x + a)) }
        case let .colorControls(brightness, contrast, saturation):
            let lift = Float(brightness), gain = Float(contrast), amount = Float(saturation)
            guard lift.isFinite, gain.isFinite, amount.isFinite else { return Self.unavailable(extent) }
            if lift == 0, gain == 1, amount == 1 { return self }
            return mapped { color, linear in
                let gray = 0.2126 * color.x + 0.7152 * color.y + 0.0722 * color.z
                func adjust(_ value: Float) -> Float {
                    let saturated = gray + (value - gray) * amount
                    let adjusted = (saturated - 0.5) * gain + 0.5 + lift
                    if linear, adjusted.isFinite { return adjusted }
                    return min(1, max(0, adjusted))
                }
                return Ink(adjust(color.x), adjust(color.y), adjust(color.z), 1)
            }
        case let .colorCube(data, dimension):
            return Picture(extent, cost: cost + 1) { [prepare] space in
                guard space.reserveFilter(bytes: data.count, samples: data.count / 16),
                      let cube = PictureColorCube(data, dimension: dimension), let source = prepare(space) else { return nil }
                return { x, y in
                    let pixel = source(x, y)
                    guard pixel.w > 0 else { return .zero }
                    return cube.lookup(pixel / pixel.w) * pixel.w
                }
            }
        case let .dissolve(target, amount) where amount.isFinite:
            let t = Float(min(1, max(0, amount)))
            return combine(target) { mix($0, $1, t) }
        case let .maximum(other):
            return combine(other) { a, b in Ink(max(a.x, b.x), max(a.y, b.y), max(a.z, b.z), max(a.w, b.w)) }
        case let .masked(mask, background, byAlpha):
            let bounds = extent.combined(with: background.extent)
            guard let mask = mask as? Picture, let base = background as? Picture else { return Self.unavailable(bounds) }
            return Picture(bounds, cost: cost + base.cost + mask.cost + 1) { [prepare] space in
                guard let front = prepare(space), let back = base.prepare(space), let coverage = mask.prepare(space) else { return nil }
                return { x, y in
                    let m = coverage(x, y)
                    let t = byAlpha ? m.w : 0.2126 * m.x + 0.7152 * m.y + 0.0722 * m.z
                    if t <= 0 { return back(x, y) }
                    if t >= 1 { return front(x, y) }
                    return mix(back(x, y), front(x, y), t)
                }
            }
        default: return Self.unavailable(extent)
        }
    }

    private final class Enhancement: PlatformPictureEnhancer {
        private let correction: PictureEnhancement

        init(_ correction: PictureEnhancement) { self.correction = correction }

        func enhance(_ picture: PlatformPicture) -> PlatformPicture {
            guard let source = picture as? Picture else { return picture }
            return source.mapped { [correction] color, _ in correction.apply(color) }
        }
    }

    func enhancer() -> PlatformPictureEnhancer? {
        let size = extent.size
        guard !extent.isUnbounded, size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return nil }
        let scale = min(1, CGFloat(PictureEnhancement.sampleSide) / max(size.width, size.height))
        let sample = resized(to: CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded())))
        let renderer = PictureRenderer(output: .sRGB, linear: false)
        guard let image = renderer.image(sample, in: sample.extent),
              let correction = PictureEnhancement(image, encode: PictureSpace.encode, decode: PictureSpace.decode) else { return nil }
        return Enhancement(correction)
    }

    func render(in rect: CGRect, space: PictureSpace) -> PlatformImage? {
        guard rect.size.width > 0, rect.size.height > 0, !rect.isUnbounded,
              rect.origin.x.isFinite, rect.origin.y.isFinite, NSMaxX(rect).isFinite, NSMaxY(rect).isFinite else { return nil }
        let bounds = NSIntegralRect(rect)
        guard let width = Int(exactly: bounds.size.width), let height = Int(exactly: bounds.size.height),
              (1...Self.maximumSide).contains(width), (1...Self.maximumSide).contains(height),
              width * height <= Self.maximumPixels, width * height <= Self.maximumSamples / cost,
              let source = prepare(space) else { return nil }
        var data = Data(capacity: width * height * 4)
        var scanline = [UInt8](repeating: 0, count: width * 4)
        for row in 0..<height {
            let y = NSMaxY(bounds) - CGFloat(row) - 0.5
            for column in 0..<width {
                let c = space.bytes(source(bounds.origin.x + CGFloat(column) + 0.5, y))
                let at = column * 4
                scanline[at] = UInt8(clamping: Int(c.x.rounded()))
                scanline[at + 1] = UInt8(clamping: Int(c.y.rounded()))
                scanline[at + 2] = UInt8(clamping: Int(c.z.rounded()))
                scanline[at + 3] = UInt8(clamping: Int(c.w.rounded()))
            }
            guard !space.tiles.failed else { return nil }
            data.append(contentsOf: scanline)
        }
        return PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: data, colorSpace: space.output))
    }
}

private final class PictureRenderer: PlatformPictureRenderer {
    let output: PlatformColorSpace
    let linear: Bool

    init(output: PlatformColorSpace, linear: Bool) {
        self.output = output
        self.linear = linear
    }

    func image(_ picture: PlatformPicture, in rect: CGRect) -> PlatformImage? {
        (picture as? Picture)?.render(in: rect, space: PictureSpace(output: output, linear: linear))
    }

    func draw(_ picture: PlatformPicture, into nativeBuffer: AnyObject) -> Bool { false }
}

extension PlatformPixels {
    private func forEachBatch(in target: PlatformColorSpace, _ consume: ([UInt8]) -> Void) -> Bool {
        let space = PictureSpace(output: target, linear: true)
        let source = premultipliedRGBA
        guard let conversion = space.conversion(from: colorSpace), source.count <= Self.byteLimit,
              source.count.isMultiple(of: 4) else { return false }
        let batchSize = 16_384 * 4
        for start in stride(from: source.startIndex, to: source.endIndex, by: batchSize) {
            let length = min(batchSize, source.endIndex - start)
            var bytes = Array(source[start ..< start + length])
            if conversion != .unchanged {
                for i in stride(from: 0, to: length, by: 4) {
                    let pixel = space.bytes(space.pixel(bytes, at: i, conversion))
                    for c in 0 ..< 3 { bytes[i + c] = UInt8(clamping: Int(pixel[c].rounded())) }
                }
            }
            consume(bytes)
        }
        return true
    }

    func converted(to target: PlatformColorSpace) -> PlatformPixels? {
        if colorSpace == target { return self }
        var result = Data()
        guard forEachBatch(in: target, { result.append(contentsOf: $0) }) else { return nil }
        return PlatformPixels(premultipliedRGBA: result, colorSpace: target)
    }

    func averageColor(in target: PlatformColorSpace) -> PlatformColor? {
        let count = premultipliedRGBA.count / 4
        guard count > 0 else { return nil }
        var sums = [Int](repeating: count / 2, count: 3)
        let matched = forEachBatch(in: target) { bytes in
            for i in stride(from: 0, to: bytes.count, by: 4) {
                for c in 0 ..< 3 { sums[c] += Int(min(bytes[i + c], bytes[i + 3])) }
            }
        }
        guard matched else { return nil }
        return PlatformColor(space: target, components: sums.map { CGFloat($0 / count) / 255 } + [1])
    }
}

public extension PlatformColor {
    func convertedToSRGB() -> PlatformColor? { PictureSpace.standardRGB(self) }
}

final class HeadlessPictures: PlatformPictures {
    func picture(_ image: PlatformImage) -> PlatformPicture {
        Picture(image)
    }

    func picture(ofNative source: AnyObject) -> PlatformPicture? { PlatformImage(memory: source).map(picture) }

    func color(_ color: PlatformColor) -> PlatformPicture {
        Picture(.unbounded) { space in
            guard let ink = space.color(color) else { return nil }
            return { _, _ in ink }
        }
    }

    private func gradient(_ colors: (PlatformColor, PlatformColor), fraction: @escaping (CGFloat, CGFloat) -> CGFloat) -> Picture {
        Picture(.unbounded) { space in
            guard let a = space.color(colors.0), let b = space.color(colors.1) else { return nil }
            return { x, y in mix(a, b, Float(min(1, max(0, fraction(x, y))))) }
        }
    }

    func linearGradient(_ colors: (PlatformColor, PlatformColor), from start: CGPoint, to end: CGPoint) -> PlatformPicture {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length.isFinite, length > 0 else { return Picture.unavailable(.unbounded) }
        let nx = dx / length, ny = dy / length
        return gradient(colors) { x, y in ((x - start.x) * nx + (y - start.y) * ny) / length }
    }

    func radialGradient(_ colors: (PlatformColor, PlatformColor), center: CGPoint, radii: (CGFloat, CGFloat)) -> PlatformPicture {
        guard center.x.isFinite, center.y.isFinite, radii.0 >= 0, radii.1.isFinite, radii.1 > radii.0 else {
            return Picture.unavailable(.unbounded)
        }
        return gradient(colors) { x, y in (hypot(x - center.x, y - center.y) - radii.0) / (radii.1 - radii.0) }
    }

    func roundedRect(_ rect: CGRect, radius: CGFloat, color: PlatformColor) -> PlatformPicture {
        Picture(rect) { space in
            let rect = rect.normalized
            guard let ink = space.color(color), !NSIsEmptyRect(rect), !rect.isUnbounded, radius.isFinite, radius >= 0 else { return nil }
            let r = min(radius, min(rect.size.width, rect.size.height) / 2)
            let w = rect.size.width / 2 - r, h = rect.size.height / 2 - r
            return { x, y in
                guard rect.covers(CGPoint(x: x, y: y)) else { return .zero }
                let dx = abs(x - NSMidX(rect)) - w, dy = abs(y - NSMidY(rect)) - h
                if (dx <= 0 || dy <= 0) && max(dx, dy) <= r - 0.5 { return ink }
                let distance = hypot(max(dx, 0), max(dy, 0)) + min(max(dx, dy), 0) - r
                return ink * Float(min(1, max(0, 0.5 - distance)))
            }
        }
    }

    func renderer(managesColor: Bool, keepsIntermediates: Bool) -> PlatformPictureRenderer {
        PictureRenderer(output: .sRGB, linear: managesColor)
    }

    func renderer(matching image: PlatformImage, blendsInLinearLight: Bool) -> PlatformPictureRenderer {
        PictureRenderer(output: image.pixels?.colorSpace ?? .sRGB, linear: blendsInLinearLight)
    }
}
