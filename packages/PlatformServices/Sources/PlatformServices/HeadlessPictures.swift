import Foundation
import TelegramRust

private extension PlatformColorSpace {
    var code: UInt32 {
        switch self {
        case .sRGB: return 0
        case .displayP3: return 1
        default: return UInt32(truncatingIfNeeded: hashValue) | 2
        }
    }
}

private extension PlatformColor {
    var values: [Double] { [Double(space.code)] + (components.count == 4 ? components.map(Double.init) : [.nan, .nan, .nan, .nan]) }
}

private final class Picture: PlatformPicture {
    let plan: UInt64
    let frame: PlatformPixelBuffer?
    private let lock = NSLock()
    private var filled: UInt64?

    var id: UInt64 {
        guard let bytes = frame?.framePixels else { return plan }
        return lock.withLock {
            if let filled { return filled }
            let value = telegram_picture_frame(plan, bytes, bytes.count).object ?? 0
            filled = value
            return value
        }
    }

    let extent: CGRect
    var link: Double { Double(bitPattern: id) }

    init(_ answer: TelegramRustAnswer, frame: PlatformPixelBuffer? = nil) {
        self.frame = frame
        plan = answer.object ?? 0
        var sides = [Double](repeating: 0, count: 4)
        _ = telegram_picture_extent(plan, [UInt8](), 0, &sides, 32)
        extent = NSMakeRect(sides[0], sides[1], sides[2], sides[3])
    }

    convenience init(_ kind: Double, _ values: [Double], of id: UInt64 = 0, frame: PlatformPixelBuffer? = nil) {
        self.init(telegram_picture_step(id, [kind] + values, (values.count + 1) * 8), frame: frame)
    }

    deinit {
        if let filled { _ = loom_bridge_free(filled) }
        _ = loom_bridge_free(plan)
    }

    private func step(_ kind: Double, _ values: Double...) -> Picture {
        switch kind {
        case 0, 2, 3: return Picture(kind, values, of: plan, frame: frame)
        default: return Picture(kind, values, of: id)
        }
    }

    private func link(_ picture: PlatformPicture) -> Double { (picture as? Picture)?.link ?? 0 }

    func transformed(by transform: AffineTransform) -> PlatformPicture {
        step(0, transform.m11, transform.m12, transform.m21, transform.m22, transform.tX, transform.tY)
    }

    func resized(to size: CGSize) -> PlatformPicture { step(1, size.width, size.height) }

    func cropped(to rect: CGRect) -> PlatformPicture { step(2, rect.origin.x, rect.origin.y, rect.size.width, rect.size.height) }

    func composited(over base: PlatformPicture) -> PlatformPicture { step(3, link(base)) }

    func applying(_ effect: PlatformPictureEffect) -> PlatformPicture {
        switch effect {
        case let .colorControls(brightness, contrast, saturation): return step(4, brightness, contrast, saturation)
        case let .temperature(neutral, target): return step(5, neutral, target)
        case let .highlightShadow(highlights, shadows): return step(6, highlights, shadows)
        case let .polynomial(a, b, c, d): return step(7, a, b, c, d)
        case .encodeSRGB: return step(8)
        case .decodeSRGB: return step(9)
        case let .toneCurve(values): return Picture(10, values, of: id)
        case let .vignetteAndGrain(vignette, grain): return step(11, vignette, grain)
        case let .adjustments(values):
            let tints = [values.shadowsColor, values.highlightsColor].flatMap { [$0.x, $0.y, $0.z] }
            return Picture(12, values.amounts + tints, of: id)
        case let .blur(sigma): return step(13, sigma)
        case let .dissolve(target, amount): return step(14, link(target), amount)
        case let .maximum(other): return step(15, link(other))
        case let .masked(mask, background, byAlpha): return step(16, link(mask), link(background), byAlpha ? 1 : 0)
        case let .colorCube(data, dimension):
            let isWhole = (2 ... 255).contains(dimension) && data.count == dimension * dimension * dimension * 16
            return Picture(telegram_picture_cube(id, isWhole ? Array(data) : [], isWhole ? data.count : 0))
        }
    }

    func enhancer() -> PlatformPictureEnhancer? { telegram_picture_enhancer(id, [UInt8](), 0).object.map(Enhancer.init) }
}

private final class Enhancer: PlatformPictureEnhancer {
    private let id: UInt64

    init(id: UInt64) { self.id = id }

    deinit { _ = loom_bridge_free(id) }

    func enhance(_ picture: PlatformPicture) -> PlatformPicture {
        guard let picture = picture as? Picture else { return picture }
        return Picture(22, [Double(bitPattern: id)], of: picture.id)
    }
}

private final class PictureRenderer: PlatformPictureRenderer {
    private let output: PlatformColorSpace
    private let linear: Bool

    init(output: PlatformColorSpace, linear: Bool) { (self.output, self.linear) = (output, linear) }

    func image(_ picture: PlatformPicture, in rect: CGRect) -> PlatformImage? {
        guard let picture = picture as? Picture else { return nil }
        let target: [Double] = [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height, Double(output.code), linear ? 1 : 0]
        var size = [0.0, 0.0, 0.0]
        guard telegram_picture_size(picture.plan, target, 48, &size, picture.frame == nil ? 16 : 24) == TELEGRAM_RUST_DONE else { return nil }
        let width = Int(size[0]), height = Int(size[1])
        if size[2] >= 0, let frame = picture.frame, let bytes = frame.framePixels {
            if frame.layout.height == height { return frame.image }
            let start = Int(size[2]) * frame.layout.bytesPerRow
            return PlatformPixelBuffer(width: width, height: height, framePixels: Array(bytes[start ..< start + width * height * 4]))?.image
        }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard telegram_picture_draw(picture.id, target, 48, &pixels, pixels.count) == TELEGRAM_RUST_DONE else { return nil }
        return PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(pixels), colorSpace: output))
    }

    func draw(_ picture: PlatformPicture, into nativeBuffer: AnyObject) -> Bool { false }
}

extension PlatformPixels {
    private func forEachBatch(in target: PlatformColorSpace, _ consume: (UInt64, [UInt8]) -> Bool) -> Bool {
        guard max(colorSpace.code, target.code) < 2, premultipliedRGBA.count <= Self.byteLimit, premultipliedRGBA.count.isMultiple(of: 4) else { return false }
        let direction: UInt64 = colorSpace == target ? 0 : colorSpace == .sRGB ? 1 : 2
        if premultipliedRGBA.count <= 65_536 { return premultipliedRGBA.isEmpty || consume(direction, Array(premultipliedRGBA)) }
        var valid = true
        forEachRGBABatch(size: direction == 0 ? 65_536 : 1 << 20) { valid = valid && consume(direction, $0) }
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
    func convertedToSRGB() -> PlatformColor? {
        var result = [CGFloat](repeating: 0, count: 4)
        guard components.count == 4, telegram_picture_standard_color(0, values, 40, &result, 32) == TELEGRAM_RUST_DONE else { return nil }
        return space == .sRGB ? self : PlatformColor(space: .sRGB, components: result)
    }
}

final class HeadlessPictures: PlatformPictures {
    func picture(_ image: PlatformImage) -> PlatformPicture {
        if let buffer = image.storage as? PlatformPixelBuffer, buffer.layout.width == image.width, buffer.layout.height == image.height, buffer.framePixels != nil {
            return Picture(17, [Double(image.width), Double(image.height)], frame: buffer)
        }
        guard let pixels = image.pixels, image.width > 0, Double(pixels.premultipliedRGBA.count) == Double(image.width) * Double(image.height) * 4 else {
            return Picture(17, [Double(image.width), Double(image.height)])
        }
        let bytes = Array(pixels.premultipliedRGBA)
        return Picture(telegram_picture_image(UInt64(image.width) | UInt64(pixels.colorSpace.code) << 32, bytes, bytes.count))
    }

    func picture(ofNative source: AnyObject) -> PlatformPicture? { PlatformImage(memory: source).map(picture) }

    func color(_ color: PlatformColor) -> PlatformPicture { Picture(18, color.values) }

    func linearGradient(_ colors: (PlatformColor, PlatformColor), from start: CGPoint, to end: CGPoint) -> PlatformPicture {
        Picture(19, colors.0.values + colors.1.values + [start.x, start.y, end.x, end.y])
    }

    func radialGradient(_ colors: (PlatformColor, PlatformColor), center: CGPoint, radii: (CGFloat, CGFloat)) -> PlatformPicture {
        Picture(20, colors.0.values + colors.1.values + [center.x, center.y, radii.0, radii.1])
    }

    func roundedRect(_ rect: CGRect, radius: CGFloat, color: PlatformColor) -> PlatformPicture {
        Picture(21, [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height, radius] + color.values)
    }

    func renderer(managesColor: Bool, keepsIntermediates: Bool) -> PlatformPictureRenderer {
        PictureRenderer(output: .sRGB, linear: managesColor)
    }

    func renderer(matching image: PlatformImage, blendsInLinearLight: Bool) -> PlatformPictureRenderer {
        PictureRenderer(output: image.pixels?.colorSpace ?? .sRGB, linear: blendsInLinearLight)
    }
}
