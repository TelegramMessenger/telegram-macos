import Foundation
import TelegramRust

extension SIMD4 where Scalar == Float {
    func limited(from low: Float = 0, to high: Float = 1) -> Self {
        let raised = Self(repeating: low).replacing(with: self, where: self .>= low)
        return Self(repeating: high).replacing(with: raised, where: raised .< high)
    }
}

protocol PictureFilter {
    mutating func apply(_ pixel: SIMD4<Float>, _ x: CGFloat, _ y: CGFloat) -> SIMD4<Float>
    mutating func apply(_ line: inout [SIMD4<Float>], _ first: CGFloat, _ y: CGFloat)
    func applyRGBA(_ pixels: [UInt8]) -> [UInt8]?
}

extension PictureFilter {
    mutating func apply(_ line: inout [SIMD4<Float>], _ first: CGFloat, _ y: CGFloat) {
        for i in line.indices { line[i] = apply(line[i], first + CGFloat(i) + 0.5, y) }
    }
}

final class PictureHandle {
    let id: UInt64

    init?(_ answer: TelegramRustAnswer) {
        guard let id = answer.object else { return nil }
        self.id = id
    }

    deinit { _ = loom_bridge_free(id) }
}

func picturePair(_ a: Double, _ b: Double) -> SIMD4<Float> {
    let x = a.bitPattern, y = b.bitPattern
    return SIMD4(
        Float(bitPattern: UInt32(truncatingIfNeeded: x)),
        Float(bitPattern: UInt32(truncatingIfNeeded: x >> 32)),
        Float(bitPattern: UInt32(truncatingIfNeeded: y)),
        Float(bitPattern: UInt32(truncatingIfNeeded: y >> 32))
    )
}

func pictureInts(_ a: Int, _ b: Int) -> SIMD4<Float> {
    let x = UInt64(bitPattern: Int64(a)), y = UInt64(bitPattern: Int64(b))
    return SIMD4(
        Float(bitPattern: UInt32(truncatingIfNeeded: x)),
        Float(bitPattern: UInt32(truncatingIfNeeded: x >> 32)),
        Float(bitPattern: UInt32(truncatingIfNeeded: y)),
        Float(bitPattern: UInt32(truncatingIfNeeded: y >> 32))
    )
}

func pictureU64(_ bytes: [UInt8], at offset: Int) -> UInt64 {
    var value: UInt64 = 0
    for i in 0 ..< 8 { value |= UInt64(bytes[offset + i]) << (i * 8) }
    return value
}

func pictureF32(_ bytes: [UInt8], at offset: Int) -> Float {
    var value: UInt32 = 0
    for i in 0 ..< 4 { value |= UInt32(bytes[offset + i]) << (i * 8) }
    return Float(bitPattern: value)
}

struct PicturePlacedFilter: PictureFilter {
    private let handle: PictureHandle

    init?(extent: CGRect, adjustments values: PlatformPictureAdjustments) {
        let input: [Double] = [
            Double(extent.origin.x), Double(extent.origin.y), Double(extent.size.width), Double(extent.size.height),
            values.shadows, values.highlights, values.contrast, values.fade, values.saturation,
            values.exposure, values.warmth, values.vignette, values.shadowsTint, values.highlightsTint,
            values.shadowsColor.x, values.shadowsColor.y, values.shadowsColor.z,
            values.highlightsColor.x, values.highlightsColor.y, values.highlightsColor.z,
        ]
        guard let handle = PictureHandle(telegram_picture_adjustments_open(0, input, input.count * 8)) else { return nil }
        self.handle = handle
    }

    init?(extent: CGRect, vignette: Double, grain: Double) {
        let input: [Double] = [
            Double(extent.origin.x), Double(extent.origin.y), Double(extent.size.width), Double(extent.size.height),
            vignette, grain,
        ]
        guard let handle = PictureHandle(telegram_picture_vignette_open(0, input, input.count * 8)) else { return nil }
        self.handle = handle
    }

    mutating func apply(_ pixel: SIMD4<Float>, _ x: CGFloat, _ y: CGFloat) -> SIMD4<Float> {
        let input = [picturePair(Double(x), Double(y)), picturePair(0, 0), pixel]
        var output = [SIMD4<Float>.zero]
        _ = telegram_picture_placed_row(handle.id, input, input.count * 16, &output, 16)
        return output[0]
    }

    mutating func apply(_ line: inout [SIMD4<Float>], _ first: CGFloat, _ y: CGFloat) {
        guard !line.isEmpty else { return }
        var input: [SIMD4<Float>] = []
        input.reserveCapacity(line.count + 2)
        input.append(picturePair(Double(first), Double(y)))
        input.append(picturePair(1, 0))
        input.append(contentsOf: line)
        _ = telegram_picture_placed_row(handle.id, input, input.count * 16, &line, line.count * 16)
    }

    func applyRGBA(_ pixels: [UInt8]) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: pixels.count)
        guard telegram_picture_placed_rgba(handle.id, pixels, pixels.count, &output, output.count) == TELEGRAM_RUST_DONE else { return nil }
        return output
    }
}

typealias PictureVignetteAndGrain = PicturePlacedFilter

struct PictureRowFilter: PictureFilter {
    static let enhancementSampleSide = 256
    let handle: PictureHandle

    init?(enhancement image: PlatformImage) {
        guard (1 ... Self.enhancementSampleSide).contains(image.width), (1 ... Self.enhancementSampleSide).contains(image.height),
              let pixels = image.pixels?.premultipliedRGBA, pixels.count == image.width * image.height * 4 else { return nil }
        let bytes = [UInt8](pixels), sides = UInt64(image.width) | UInt64(image.height) << 32
        guard let handle = PictureHandle(telegram_picture_enhancement_open(sides, bytes, bytes.count)) else { return nil }
        self.handle = handle
    }

    init?(highlights: Double, shadows: Double, linear: Bool = false, convertP3: Bool = false) {
        let flags: UInt64 = (linear ? 1 : 0) | (convertP3 ? 2 : 0), input = [highlights, shadows]
        guard let handle = PictureHandle(telegram_picture_hs_open(flags, input, 16)) else { return nil }
        self.handle = handle
    }

    init?(neutral: Double, target: Double, linear: Bool = false, convertP3: Bool = false) {
        let flags: UInt64 = (linear ? 1 : 0) | (convertP3 ? 2 : 0), input = [neutral, target]
        guard let handle = PictureHandle(telegram_picture_wb_open(flags, input, 16)) else { return nil }
        self.handle = handle
    }

    init?(curve points: [Float], linear: Bool = false, convertP3: Bool = false) {
        let flags: UInt64 = (linear ? 1 : 0) | (convertP3 ? 2 : 0)
        guard points.count == 5, let handle = PictureHandle(telegram_picture_curve_open(flags, points, points.count * 4)) else { return nil }
        self.handle = handle
    }

    init(_ handle: PictureHandle) { self.handle = handle }

    func curveValue(_ input: Float) -> Float {
        apply(SIMD4<Float>(input, 0, 0, 1), 0, 0).x
    }

    func apply(_ pixel: SIMD4<Float>, _ x: CGFloat, _ y: CGFloat) -> SIMD4<Float> {
        let input = [pixel]
        var output = [SIMD4<Float>.zero]
        _ = telegram_picture_filter_row(handle.id, input, 16, &output, 16)
        return output[0]
    }

    mutating func apply(_ line: inout [SIMD4<Float>], _ first: CGFloat, _ y: CGFloat) {
        guard !line.isEmpty else { return }
        var output = [SIMD4<Float>](repeating: .zero, count: line.count)
        _ = telegram_picture_filter_row(handle.id, line, line.count * 16, &output, output.count * 16)
        line = output
    }

    func applyRGBA(_ pixels: [UInt8]) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: pixels.count)
        guard telegram_picture_filter_rgba(handle.id, pixels, pixels.count, &output, output.count) == TELEGRAM_RUST_DONE else { return nil }
        return output
    }
}

final class PictureColorCube {
    let dimension: Int
    let filter: PictureRowFilter

    init?(_ data: Data, dimension: Int) {
        guard dimension >= 0 else { return nil }
        let bytes = [UInt8](data)
        guard let handle = PictureHandle(telegram_picture_cube_open(UInt64(dimension), bytes, bytes.count)) else { return nil }
        (self.dimension, self.filter) = (dimension, PictureRowFilter(handle))
    }

    lazy var colors: [SIMD4<Float>] = {
        guard let raw = telegram_picture_cube_colors(filter.handle.id, [], 0).bytes, raw.count.isMultiple(of: 16) else { return [] }
        return stride(from: 0, to: raw.count, by: 16).map {
            SIMD4(pictureF32(raw, at: $0), pictureF32(raw, at: $0 + 4), pictureF32(raw, at: $0 + 8), pictureF32(raw, at: $0 + 12))
        }
    }()

    func lookup(_ pixel: SIMD4<Float>) -> SIMD4<Float> {
        let input = [pixel]
        var output = [SIMD4<Float>.zero]
        _ = telegram_picture_cube_lookup(filter.handle.id, input, 16, &output, 16)
        return output[0]
    }
}

struct PictureGaussian {
    let width: Int
    let height: Int
    let step: Int
    let border: Int
    let weights: [Float]
    private let sourceWidth: Int
    private let sourceHeight: Int
    private let handle: PictureHandle

    init?(width: Int, height: Int, sigma: CGFloat, cost: Int, reserve: (Int, Int) -> Bool) {
        guard width > 0, height > 0, cost >= 0 else { return nil }
        let input: [Int64] = [Int64(width), Int64(height), Int64(bitPattern: Double(sigma).bitPattern), Int64(cost)]
        guard let plan = telegram_picture_gaussian_plan(0, input, input.count * 8).bytes,
              plan.count.isMultiple(of: 24) else { return nil }
        var chosen: UInt64?
        for offset in stride(from: 0, to: plan.count, by: 24) {
            if reserve(Int(pictureU64(plan, at: offset + 8)), Int(pictureU64(plan, at: offset + 16))) {
                chosen = pictureU64(plan, at: offset)
                break
            }
        }
        guard let chosen, let handle = PictureHandle(telegram_picture_gaussian_open(chosen, input, input.count * 8)),
              let meta = telegram_picture_gaussian_meta(handle.id, [], 0).bytes,
              meta.count >= 36, (meta.count - 32).isMultiple(of: 4) else { return nil }
        (self.width, self.height) = (Int(pictureU64(meta, at: 0)), Int(pictureU64(meta, at: 8)))
        (self.step, self.border) = (Int(pictureU64(meta, at: 16)), Int(pictureU64(meta, at: 24)))
        weights = stride(from: 32, to: meta.count, by: 4).map { pictureF32(meta, at: $0) }
        (sourceWidth, sourceHeight, self.handle) = (width, height, handle)
    }

    func apply(pixel: (Int, Int) -> SIMD4<Float>) -> [SIMD4<Float>] {
        applyRows { y, line in for x in 0 ..< sourceWidth { line[x] = pixel(x, y) } }
    }

    func applyRows(_ readRow: (Int, inout [SIMD4<Float>]) -> Void) -> [SIMD4<Float>] {
        var output = [SIMD4<Float>](repeating: .zero, count: width * height)
        if step == 1 || sourceWidth * sourceHeight <= 262_144 {
            var source = [SIMD4<Float>](repeating: .zero, count: sourceWidth * sourceHeight)
            var line = [SIMD4<Float>](repeating: .zero, count: sourceWidth)
            for y in 0 ..< sourceHeight {
                readRow(y, &line)
                let base = y * sourceWidth
                for x in 0 ..< sourceWidth { source[base + x] = line[x] }
            }
            _ = telegram_picture_gaussian_slice(handle.id, source, source.count * 16, &output, output.count * 16)
            return output
        }
        guard let stream = PictureHandle(telegram_picture_gaussian_stream(handle.id, [], 0)) else { return output }
        var line = [SIMD4<Float>](repeating: .zero, count: sourceWidth)
        var packet = [SIMD4<Float>](repeating: .zero, count: sourceWidth + 1)
        var cachedY = Int.min, none: [UInt8] = []
        for row in -1 ..< height {
            for dy in 0 ..< step {
                let y = min(sourceHeight - 1, max(0, (row - border) * step + step / 2 + dy))
                if y != cachedY {
                    readRow(y, &line)
                    for x in 0 ..< sourceWidth { packet[1 + x] = line[x] }
                    cachedY = y
                }
                packet[0] = pictureInts(row, dy)
                _ = telegram_picture_gaussian_row(stream.id, packet, packet.count * 16, &none, 0)
            }
        }
        _ = telegram_picture_gaussian_finish(stream.id, [UInt8](), 0, &output, output.count * 16)
        return output
    }

    func applyRGBA(_ pixels: [UInt8]) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: pixels.count)
        guard telegram_picture_gaussian_rgba(handle.id, pixels, pixels.count, &output, output.count) == TELEGRAM_RUST_DONE else { return nil }
        return output
    }

    func downsample(pixel: (Int, Int) -> SIMD4<Float>, into output: inout [SIMD4<Float>]) {
        var source = [SIMD4<Float>](repeating: .zero, count: sourceWidth * sourceHeight)
        for y in 0 ..< sourceHeight {
            let base = y * sourceWidth
            for x in 0 ..< sourceWidth { source[base + x] = pixel(x, y) }
        }
        _ = telegram_picture_gaussian_downsample(handle.id, source, source.count * 16, &output, output.count * 16)
    }
}
