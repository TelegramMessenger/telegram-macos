import Foundation
import TelegramRust

private typealias Ink = SIMD4<Float>
private typealias Sample = (CGFloat, CGFloat) -> Ink
private typealias Row = (CGFloat, CGFloat, inout [Ink]) -> Void

private struct Source {
    let sample: Sample
    let row: Row

    init(row: Row? = nil, sample: @escaping Sample) {
        self.sample = sample
        self.row = row ?? { first, y, line in
            for i in line.indices { line[i] = sample(first + CGFloat(i) + 0.5, y) }
        }
    }

    func mapped(_ transform: @escaping (Ink) -> Ink) -> Source {
        Source(row: { [row] first, y, line in
            row(first, y, &line)
            for i in line.indices { line[i] = transform(line[i]) }
        }, sample: { [sample] x, y in transform(sample(x, y)) })
    }

    func filtered(_ filter: some PictureFilter) -> Source {
        var filter = filter
        return Source(row: { [row] first, y, line in
            row(first, y, &line)
            filter.apply(&line, first, y)
        }, sample: { [sample] x, y in filter.apply(sample(x, y), x, y) })
    }
}

private func mix(_ a: Ink, _ b: Ink, _ amount: Float) -> Ink {
    a + (b - a) * amount
}

private final class PictureSpace {
    enum Conversion: UInt64 {
        case unchanged = 0, toP3 = 1, toSRGB = 2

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

    var isLinearP3: Bool { linear && output == .displayP3 }

    func reserveFilter(bytes: Int, samples: Int) -> Bool {
        guard bytes <= filterBytesLeft, samples <= filterSamplesLeft else { return false }
        filterBytesLeft -= bytes
        filterSamplesLeft -= samples
        return true
    }

    func buffer(_ image: PlatformImage) -> Buffer? {
        let id = ObjectIdentifier(image.storage)
        if let buffer = buffers[id] { return buffer }
        guard let pixels = image.pixels, let conversion = Self.conversion(from: pixels.colorSpace, to: output, linear: linear),
              pixels.premultipliedRGBA.count <= inputBytesLeft else { return nil }
        let buffer: Buffer = (Array(pixels.premultipliedRGBA), conversion)
        inputBytesLeft -= buffer.bytes.count
        buffers[id] = buffer
        return buffer
    }

    static func conversion(from source: PlatformColorSpace, to output: PlatformColorSpace, linear: Bool) -> Conversion? {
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
        return curve(c)
    }

    private static func curve(_ c: Float) -> Float { c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055 }

    static func standardRGB(_ color: PlatformColor) -> PlatformColor? {
        let c = color.components
        guard c.count == 4, c.allSatisfy(\.isFinite) else { return nil }
        if color.space == .sRGB { return color }
        guard color.space == .displayP3 else { return nil }
        let rgb = Conversion.toSRGB.apply(decode(Float(c[0])), decode(Float(c[1])), decode(Float(c[2])))
        return PlatformColor(red: CGFloat(encode(rgb.x)), green: CGFloat(encode(rgb.y)), blue: CGFloat(encode(rgb.z)), alpha: color.alpha)
    }

    static let decoded = (0...255).map { decode(Float($0) / 255) }
    private static let steps = (0...4096).map { step -> SIMD2<Float> in
        let low = curve((Float(step) - 0.5) / 4096), high = curve((Float(step) + 0.5) / 4096)
        return SIMD2((low + high) / 2, high - low)
    }

    func color(_ color: PlatformColor) -> Ink? {
        let c = color.components
        guard let conversion = Self.conversion(from: color.space, to: output, linear: linear), c.count == 4, c.allSatisfy({ (0...1).contains($0) }) else { return nil }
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

    private static func rounded(_ value: Ink, limit: Float) -> SIMD4<UInt8>? {
        let shifted = value + 0x1p23, rest = value - (shifted - 0x1p23)
        guard all((rest .> -0.49) .& (rest .< 0.49) .& (value .>= 0) .& (value .<= limit)) else { return nil }
        return SIMD4(UInt8(truncatingIfNeeded: shifted.x.bitPattern), UInt8(truncatingIfNeeded: shifted.y.bitPattern),
                     UInt8(truncatingIfNeeded: shifted.z.bitPattern), UInt8(truncatingIfNeeded: shifted.w.bitPattern))
    }

    private static func clamped(_ value: Ink) -> SIMD4<UInt8> {
        func byte(_ c: Float) -> UInt8 { UInt8(min(255, max(0, c)).rounded()) }
        return SIMD4(byte(value.x), byte(value.y), byte(value.z), byte(value.w))
    }

    func bytes(_ pixel: Ink) -> SIMD4<UInt8> {
        guard linear, pixel.w > 0 else { return Self.rounded(pixel * 255, limit: 255) ?? Self.clamped(pixel * 255) }
        let c = pixel / pixel.w, alpha = pixel.w * 255, steps = Self.steps
        let position = c.limited() * 4096, shifted = position + 0x1p23, rest = position - (shifted - 0x1p23)
        let r = steps[Int(shifted.x.bitPattern & 0x1FFF)], g = steps[Int(shifted.y.bitPattern & 0x1FFF)], b = steps[Int(shifted.z.bitPattern & 0x1FFF)]
        let near = Ink(r.x, g.x, b.x, 1) + Ink(r.y, g.y, b.y, 0) * rest
        return Self.rounded(near * alpha, limit: 255) ?? Self.clamped(Ink(Self.encode(c.x), Self.encode(c.y), Self.encode(c.z), 1) * alpha)
    }

    func bytes(encoded pixel: Ink) -> SIMD4<UInt8> {
        let value = pixel * 255
        return Self.rounded(value, limit: value.w) ?? bytes(Self.colored(pixel) { Ink(Self.decode($0.x), Self.decode($0.y), Self.decode($0.z), 1) })
    }

    static func colored(_ pixel: Ink, _ transform: (Ink) -> Ink) -> Ink {
        pixel.w > 0 ? transform(pixel / pixel.w) * pixel.w : .zero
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

    func readRow(_ first: Int, _ y: Int, _ line: inout [Ink], scale: Float) {
        let data = data, conversion = conversion, start = ((height - 1 - y) * width + first) * 4
        guard conversion == .unchanged, !space.linear, line.count >= 4 else {
            let table = PictureSpace.decoded, linear = space.linear
            for i in line.indices {
                let at = start + i * 4
                if linear, data[at + 3] == 255 {
                    line[i] = conversion.apply(table[Int(data[at])], table[Int(data[at + 1])], table[Int(data[at + 2])]) * scale
                } else {
                    line[i] = pixel(first + i, y) * scale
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
        if scale != PictureReduction.scale { for i in line.indices { line[i] = line[i] / 255 * scale } }
    }

    func sample(_ x: CGFloat, _ y: CGFloat) -> Ink {
        sampleGrid(x, y, width: width, height: height, pixel: pixel)
    }

    var source: Source {
        let points = Source(sample: sample)
        return Source(row: { first, y, line in
            guard holds(first, y, line.count) else { return points.row(first, y, &line) }
            readRow(Int(first), Int(y), &line, scale: 1)
        }, sample: sample)
    }

    private func holds(_ first: CGFloat, _ y: CGFloat, _ count: Int) -> Bool {
        first >= 0 && first + CGFloat(count) <= CGFloat(width) && y >= 0 && y < CGFloat(height)
    }

    func source(_ curve: (Float) -> Float, otherwise source: Source) -> Source {
        guard conversion == .unchanged else { return source }
        let levels = (0...255).map { curve(space.linear ? PictureSpace.decoded[$0] : Float($0) / 255) }
        return Source(row: { first, y, line in
            guard holds(first, y, line.count) else { return source.row(first, y, &line) }
            let start = ((height - 1 - Int(y)) * width + Int(first)) * 4
            for i in line.indices {
                let at = start + i * 4
                if data[at + 3] == 255 {
                    line[i] = Ink(levels[Int(data[at])], levels[Int(data[at + 1])], levels[Int(data[at + 2])], 1)
                } else {
                    line[i] = source.sample(first + CGFloat(i) + 0.5, y)
                }
            }
        }, sample: source.sample)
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
    typealias Curves = (image: PlatformImage, inSRGB: Bool, apply: (Float) -> Float)
    typealias Untouched = (image: PlatformImage, shown: CGRect, origin: CGPoint)
    let extent: CGRect
    private static let maximumNodes = 128
    private static let maximumSide = 16_384
    private static let maximumPixels = 16 * 1024 * 1024
    private static let maximumSamples = 256 * 1024 * 1024
    let cost: Int
    let prepare: (PictureSpace) -> Source?
    private let image: PlatformImage?
    private let curves: Curves?
    private let encoded: Picture?
    private let untouched: Untouched?
    let rawDirect: ((PictureSpace) -> [UInt8]?)?
    let direct: ((PictureSpace) -> [UInt8]?)?

    init(_ extent: CGRect, cost: Int = 1, image: PlatformImage? = nil, curves: Curves? = nil, encoded: Picture? = nil, untouched: Untouched? = nil, rawDirect: ((PictureSpace) -> [UInt8]?)? = nil, direct: ((PictureSpace) -> [UInt8]?)? = nil, prepare: @escaping (PictureSpace) -> Source?) {
        self.extent = extent
        (self.image, self.curves, self.encoded) = (image, curves, encoded)
        self.cost = min(cost, Self.maximumNodes + 1)
        self.untouched = cost <= Self.maximumNodes ? untouched : nil
        self.rawDirect = cost <= Self.maximumNodes ? rawDirect : nil
        self.direct = cost <= Self.maximumNodes ? (direct ?? rawDirect) : nil
        self.prepare = cost <= Self.maximumNodes ? prepare : { _ in nil }
    }

    convenience init(_ image: PlatformImage) {
        let extent = NSMakeRect(0, 0, CGFloat(image.width), CGFloat(image.height))
        self.init(extent, image: image, curves: (image, false, { $0 }), untouched: (image, extent, CGPoint(x: 0, y: 0)), rawDirect: { space in
            guard !space.linear, let bitmap = PictureBitmap(image, space: space), bitmap.conversion == .unchanged else { return nil }
            return bitmap.data
        }) { space in
            PictureBitmap(image, space: space)?.source
        }
    }

    static func unavailable(_ extent: CGRect) -> Picture { Picture(extent) { _ in nil } }

    private static func reduced(_ source: Source, _ extent: CGRect, by transform: AffineTransform, cost: Int, image: PlatformImage?, space: PictureSpace) -> Source {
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
        var readRow: ((Int, Int, inout [Ink]) -> Void)?
        if let bitmap = image.flatMap({ PictureBitmap($0, space: space) }) {
            readRow = { bitmap.readRow($0, $1, &$2, scale: PictureReduction.scale) }
        } else if [x.lower, x.upper, y.lower, y.upper].allSatisfy({ $0 == $0.rounded() }) {
            readRow = { first, row, line in
                source.row(x.lower + CGFloat(first), y.lower + CGFloat(row) + 0.5, &line)
                if space.linear { for i in line.indices { line[i] = line[i].limited(from: -65_504, to: 65_504) } }
                for i in line.indices { line[i] *= PictureReduction.scale }
            }
        }
        return Source(sample: PictureReduction(x: x, y: y, linear: space.linear, cost: cost, tiles: space.tiles, reserve: { space.reserveFilter(bytes: 0, samples: $0) }, source: source.sample, readRow: readRow).sample)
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
        let isShift = transform.m11 == 1 && transform.m12 == 0 && transform.m21 == 0 && transform.m22 == 1
        let isAligned = isShift && inverse.tX == inverse.tX.rounded() && inverse.tY == inverse.tY.rounded()
        let moved = isAligned && max(abs(transform.tX), abs(transform.tY)) < 1e9 ? untouched.map { Untouched($0.image, NSOffsetRect($0.shown, transform.tX, transform.tY), CGPoint(x: $0.origin.x + transform.tX, y: $0.origin.y + transform.tY)) } : nil
        return Picture(bounds, cost: cost + 1, encoded: isShift ? encoded?.transformed(by: transform) as? Picture : nil, untouched: moved, rawDirect: isAligned ? rawDirect : nil, direct: isAligned ? direct : nil) { [extent, cost, image, prepare] space in
            guard let source = prepare(space).map({ Self.reduced($0, extent, by: transform, cost: cost, image: image, space: space) }) else { return nil }
            let sample = source.sample, row = source.row
            let (m11, m12, m21, m22, tX, tY) = (inverse.m11, inverse.m12, inverse.m21, inverse.m22, inverse.tX, inverse.tY)
            return Source(row: isAligned ? { first, y, line in row(first + tX, y + tY, &line) } : nil) { x, y in
                sample(m11 * x + m21 * y + tX, m12 * x + m22 * y + tY)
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
        var fastDirect: ((PictureSpace) -> [UInt8]?)?
        if let direct = rawDirect, let sw = Int(exactly: sourceRect.size.width), let sh = Int(exactly: sourceRect.size.height),
           let tw = Int(exactly: size.width), let th = Int(exactly: size.height),
           Double(tw) / Double(sw) < 0.9, Double(th) / Double(sh) < 0.9 {
            fastDirect = { space in direct(space).flatMap { PictureReduction.reduceRGBA($0, from: (sw, sh), to: (tw, th)) } }
        }
        return Picture(bounds, cost: cost + 1, direct: fastDirect) { [cost, image, prepare] space in
            guard let source = prepare(space).map({ Self.reduced($0, sourceRect, by: transform, cost: cost, image: image, space: space) })?.sample else { return nil }
            return Source { x, y in
                guard x >= 0, y >= 0, x < size.width, y < size.height else { return .zero }
                return source(sourceRect.origin.x + x * sx, sourceRect.origin.y + y * sy)
            }
        }
    }

    func cropped(to rect: CGRect) -> PlatformPicture {
        let bounds = extent.clipped(to: rect)
        return Picture(bounds, cost: cost + 1, encoded: encoded?.cropped(to: rect) as? Picture, untouched: untouched.map { ($0.image, $0.shown.clipped(to: rect), $0.origin) }, direct: NSEqualRects(bounds, extent) ? direct : nil) { [prepare] space in
            guard let source = prepare(space) else { return nil }
            return Source(row: { first, y, line in
                let covered = { (i: Int) in bounds.covers(CGPoint(x: first + CGFloat(i) + 0.5, y: y)) }
                guard let start = line.indices.first(where: covered), let end = line.indices.last(where: covered) else {
                    for i in line.indices { line[i] = .zero }
                    return
                }
                if start == 0, end == line.count - 1 { return source.row(first, y, &line) }
                var part = [Ink](repeating: .zero, count: end - start + 1)
                source.row(first + CGFloat(start), y, &part)
                for i in line.indices { line[i] = start...end ~= i ? part[i - start] : .zero }
            }) { x, y in bounds.covers(CGPoint(x: x, y: y)) ? source.sample(x, y) : .zero }
        }
    }

    private func combine(_ other: PlatformPicture, untouched: Untouched? = nil, _ blend: @escaping (Ink, Ink) -> Ink) -> Picture {
        let bounds = extent.combined(with: other.extent)
        guard let base = other as? Picture else { return Self.unavailable(bounds) }
        return Picture(bounds, cost: cost + base.cost + 1, untouched: untouched) { [prepare] space in
            guard let a = prepare(space), let b = base.prepare(space) else { return nil }
            return Source(row: { first, y, line in
                var other = [Ink](repeating: .zero, count: line.count)
                a.row(first, y, &line)
                b.row(first, y, &other)
                for i in line.indices { line[i] = blend(line[i], other[i]) }
            }) { x, y in blend(a.sample(x, y), b.sample(x, y)) }
        }
    }

    func composited(over base: PlatformPicture) -> PlatformPicture {
        combine(base, untouched: untouched) { a, b in a + b * (1 - a.w) }
    }

    private func mapped(inSRGB: Bool = false, _ transform: @escaping (Ink, Bool) -> Ink) -> Picture {
        Picture(extent, cost: cost + 1) { [prepare] space in
            guard let source = prepare(space) else { return nil }
            let convert = inSRGB && space.isLinearP3
            return source.mapped { [linear = space.linear] pixel in
                PictureSpace.colored(pixel) { color in
                    guard convert else { return transform(color, linear) }
                    let rgb = PictureSpace.Conversion.toSRGB.apply(color.x, color.y, color.z)
                    let result = transform(rgb, linear)
                    return PictureSpace.Conversion.toP3.apply(result.x, result.y, result.z)
                }
            }
        }
    }

    private func channels(inSRGB: Bool = false, encoded: Picture? = nil, _ curve: @escaping (Float) -> Float) -> Picture {
        let mapped = mapped(inSRGB: inSRGB) { color, _ in Ink(curve(color.x), curve(color.y), curve(color.z), 1) }
        let curves = curves.map { old in Curves(old.image, old.inSRGB || inSRGB, { curve(old.apply($0)) }) }
        return Picture(extent, cost: mapped.cost, curves: curves, encoded: encoded) { space in
            guard let source = mapped.prepare(space) else { return nil }
            guard let curves, !(curves.inSRGB && space.isLinearP3), let bitmap = PictureBitmap(curves.image, space: space) else { return source }
            return bitmap.source(curves.apply, otherwise: source)
        }
    }

    private func blurred(_ sigma: CGFloat) -> Picture {
        guard sigma != 0 else { return self }
        let bounds = extent.normalized, minX = bounds.origin.x, minY = bounds.origin.y, maxX = NSMaxX(bounds), maxY = NSMaxY(bounds)
        guard !NSIsEmptyRect(bounds), !bounds.isUnbounded, [minX, maxX, minY, maxY].allSatisfy(\.isFinite) else { return Self.unavailable(extent) }
        guard let width = Int(exactly: ceil(bounds.size.width)), let height = Int(exactly: ceil(bounds.size.height)),
              (1...Self.maximumSide).contains(width), (1...Self.maximumSide).contains(height),
              width * height <= Self.maximumPixels else { return Self.unavailable(extent) }
        var fastDirect: ((PictureSpace) -> [UInt8]?)?
        if let direct = rawDirect, bounds.size.width == CGFloat(width), bounds.size.height == CGFloat(height) {
            fastDirect = { [cost] space in
                guard let input = direct(space),
                      let kernel = PictureGaussian(width: width, height: height, sigma: sigma, cost: cost, reserve: space.reserveFilter) else { return nil }
                return kernel.applyRGBA(input)
            }
        }
        return Picture(extent, cost: cost + 1, direct: fastDirect) { [prepare, cost] space in
            guard let kernel = PictureGaussian(width: width, height: height, sigma: sigma, cost: cost, reserve: space.reserveFilter),
                  let source = prepare(space) else { return nil }
            let exactRow = minX + CGFloat(width - 1) + 0.5 < maxX
            let pixels = kernel.applyRows { y, line in
                let py = min(maxY.nextDown, minY + CGFloat(y) + 0.5)
                if exactRow {
                    source.row(minX, py, &line)
                } else {
                    for x in 0 ..< width { line[x] = source.sample(min(maxX.nextDown, minX + CGFloat(x) + 0.5), py) }
                }
            }
            let step = CGFloat(kernel.step), border = CGFloat(kernel.border)
            let columns = kernel.width, rows = kernel.height
            return Source { x, y in
                guard bounds.covers(CGPoint(x: x, y: y)) else { return .zero }
                return sampleGrid((x - minX) / step + border, (y - minY) / step + border,
                                  width: columns, height: rows) { pixels[$1 * columns + $0] }
            }
        }
    }

    func filtered<Filter: PictureFilter>(_ make: @escaping (PictureSpace) -> Filter?) -> Picture {
        Picture(extent, cost: cost + 1, direct: rawDirect.map { direct in { space in direct(space).flatMap { make(space)?.applyRGBA($0) } } }) { [prepare] space in
            make(space).flatMap { prepare(space)?.filtered($0) }
        }
    }

    func applying(_ effect: PlatformPictureEffect) -> PlatformPicture {
        switch effect {
        case .blur(let sigma): return blurred(sigma)
        case .encodeSRGB: return channels(PictureSpace.encode)
        case .decodeSRGB: return channels(encoded: self, PictureSpace.decode)
        case let .vignetteAndGrain(vignette, grain):
            guard vignette.isFinite, grain.isFinite else { return Self.unavailable(extent) }
            if vignette == 0, grain <= 0 { return self }
            return filtered { [extent] _ in PicturePlacedFilter(extent: extent, vignette: vignette, grain: grain) }
        case let .temperature(neutral, target):
            guard PictureRowFilter(neutral: neutral, target: target) != nil else { return Self.unavailable(extent) }
            if neutral == target { return self }
            return filtered { PictureRowFilter(neutral: neutral, target: target, linear: $0.linear, convertP3: $0.isLinearP3) }
        case let .highlightShadow(highlights, shadows):
            guard highlights.isFinite, shadows.isFinite else { return Self.unavailable(extent) }
            let light = min(1, max(0, highlights)), shade = min(1, max(-1, shadows))
            if light == 1, shade == 0 { return self }
            return filtered { PictureRowFilter(highlights: light, shadows: shade, linear: $0.linear, convertP3: $0.isLinearP3) }
        case let .toneCurve(values):
            var points: [Float] = [0, 0.25, 0.5, 0.75, 1]
            for (index, value) in values.prefix(5).enumerated() {
                guard (0...1).contains(value) else { return Self.unavailable(extent) }
                points[index] = Float(value)
            }
            if points == [0, 0.25, 0.5, 0.75, 1] { return self }
            guard let curve = PictureRowFilter(curve: points) else { return Self.unavailable(extent) }
            let curves = curves.map { old in Curves(old.image, true, { curve.curveValue(old.apply($0)) }) }
            return Picture(extent, cost: cost + 1, curves: curves) { [prepare] space in
                guard let filter = PictureRowFilter(curve: points, linear: space.linear, convertP3: space.isLinearP3),
                      let source = prepare(space)?.filtered(filter) else { return nil }
                guard let curves, !(curves.inSRGB && space.isLinearP3), let bitmap = PictureBitmap(curves.image, space: space) else { return source }
                return bitmap.source(curves.apply, otherwise: source)
            }
        case .adjustments(let values):
            if values.isNeutral { return self }
            return filtered { [extent] _ in PicturePlacedFilter(extent: extent, adjustments: values) }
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
            return filtered { space -> PictureRowFilter? in
                guard space.reserveFilter(bytes: data.count, samples: data.count / 16) else { return nil }
                return PictureColorCube(data, dimension: dimension)?.filter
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
                guard let front = prepare(space)?.sample, let back = base.prepare(space)?.sample, let coverage = mask.prepare(space)?.sample else { return nil }
                return Source { x, y in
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
        private let correction: PictureRowFilter

        init(_ correction: PictureRowFilter) { self.correction = correction }

        func enhance(_ picture: PlatformPicture) -> PlatformPicture {
            (picture as? Picture)?.filtered { [correction] _ in correction } ?? picture
        }
    }

    func enhancer() -> PlatformPictureEnhancer? {
        let size = extent.size
        guard !extent.isUnbounded, size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return nil }
        let scale = min(1, CGFloat(PictureRowFilter.enhancementSampleSide) / max(size.width, size.height))
        let sample = resized(to: CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded())))
        let renderer = PictureRenderer(output: .sRGB, linear: false)
        guard let image = renderer.image(sample, in: sample.extent),
              let correction = PictureRowFilter(enhancement: image) else { return nil }
        return Enhancement(correction)
    }

    private func copied(_ rect: CGRect, _ output: PlatformColorSpace) -> PlatformPixels? {
        guard let (image, shown, origin) = untouched, NSEqualRects(shown.clipped(to: rect), rect), let pixels = image.pixels, pixels.colorSpace == output,
              pixels.premultipliedRGBA.count == image.width * image.height * 4, pixels.isOpaque else { return nil }
        let bytes = pixels.premultipliedRGBA, stride = image.width * 4, length = Int(NSWidth(rect)) * 4, height = Int(NSHeight(rect))
        let start = bytes.startIndex + (image.height - Int(NSMaxY(rect) - origin.y)) * stride + Int(NSMinX(rect) - origin.x) * 4
        let rows = Swift.stride(from: start, to: start + height * stride, by: stride)
        return height * length == bytes.count ? pixels : PlatformPixels(premultipliedRGBA: rows.reduce(into: Data(capacity: height * length)) { $0.append(bytes[$1 ..< $1 + length]) }, colorSpace: output)
    }

    func render(in rect: CGRect, space: PictureSpace) -> PlatformImage? {
        guard rect.size.width > 0, rect.size.height > 0, !rect.isUnbounded,
              rect.origin.x.isFinite, rect.origin.y.isFinite, NSMaxX(rect).isFinite, NSMaxY(rect).isFinite else { return nil }
        let bounds = NSIntegralRect(rect)
        guard let width = Int(exactly: bounds.size.width), let height = Int(exactly: bounds.size.height),
              (1...Self.maximumSide).contains(width), (1...Self.maximumSide).contains(height),
              width * height <= Self.maximumPixels, width * height <= Self.maximumSamples / cost else { return nil }
        if let pixels = copied(bounds, space.output) { return PlatformImage(width: width, height: height, pixels: pixels) }
        if !space.linear, cost <= Self.maximumNodes, NSEqualRects(bounds, extent), let bytes = direct?(space), bytes.count == width * height * 4 {
            return PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(bytes), colorSpace: space.output))
        }
        let encoded = space.linear && cost <= Self.maximumNodes ? self.encoded : nil
        guard let source = (encoded ?? self).prepare(space) else { return nil }
        var data = Data(capacity: width * height * 4)
        var scanline = [UInt8](repeating: 0, count: width * 4), line = [Ink](repeating: .zero, count: width)
        for row in 0..<height {
            source.row(bounds.origin.x, NSMaxY(bounds) - CGFloat(row) - 0.5, &line)
            for column in 0..<width {
                let c = encoded == nil ? space.bytes(line[column]) : space.bytes(encoded: line[column])
                let at = column * 4
                (scanline[at], scanline[at + 1], scanline[at + 2], scanline[at + 3]) = (c.x, c.y, c.z, c.w)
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
    private func forEachBatch(in target: PlatformColorSpace, _ consume: (UInt64, [UInt8]) -> Bool) -> Bool {
        guard let direction = PictureSpace.conversion(from: colorSpace, to: target, linear: true), premultipliedRGBA.count <= Self.byteLimit,
              premultipliedRGBA.count.isMultiple(of: 4) else { return false }
        if premultipliedRGBA.count <= 65_536 { return premultipliedRGBA.isEmpty || consume(direction.rawValue, Array(premultipliedRGBA)) }
        var valid = true
        forEachRGBABatch(size: direction == .unchanged ? 65_536 : 1 << 20) { valid = valid && consume(direction.rawValue, $0) }
        return valid
    }

    public func converted(to target: PlatformColorSpace) -> PlatformPixels? {
        if colorSpace == target { return self }
        var result = Data()
        let converted = forEachBatch(in: target) { direction, bytes in
            var output = [UInt8](repeating: 0, count: bytes.count)
            guard telegram_picture_convert(direction, bytes, bytes.count, &output, output.count) == TELEGRAM_RUST_DONE else { return false }
            if output.count == premultipliedRGBA.count { result = Data(output); return true }
            if result.isEmpty { result.reserveCapacity(premultipliedRGBA.count) }
            result.append(contentsOf: output)
            return true
        }
        return converted ? PlatformPixels(premultipliedRGBA: result, colorSpace: target) : nil
    }

    func averageColor(in target: PlatformColorSpace) -> PlatformColor? {
        let count = premultipliedRGBA.count / 4
        guard count > 0 else { return nil }
        var sums = SIMD3<UInt64>(repeating: UInt64(count / 2)), part = SIMD3<UInt64>.zero
        let matched = forEachBatch(in: target) { direction, bytes in
            guard telegram_picture_color_sums(direction, bytes, bytes.count, &part, 24) == TELEGRAM_RUST_DONE else { return false }
            sums &+= part
            return true
        }
        guard matched else { return nil }
        func level(_ sum: UInt64) -> CGFloat { CGFloat(sum / UInt64(count)) / 255 }
        return PlatformColor(space: target, components: [level(sums.x), level(sums.y), level(sums.z), 1])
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
            return Source { _, _ in ink }
        }
    }

    private func gradient(_ colors: (PlatformColor, PlatformColor), fraction: @escaping (CGFloat, CGFloat) -> CGFloat) -> Picture {
        Picture(.unbounded) { space in
            guard let a = space.color(colors.0), let b = space.color(colors.1) else { return nil }
            return Source { x, y in mix(a, b, Float(min(1, max(0, fraction(x, y))))) }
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
            return Source { x, y in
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
