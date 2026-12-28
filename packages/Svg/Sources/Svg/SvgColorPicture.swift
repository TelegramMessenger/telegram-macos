import Foundation
import TelegramRust

struct SvgRenderStats {
    let work: Int, aside: Int, effects: Int
    let hasRoomAside: Bool, hasEffects: Bool
}

private final class SvgRustColorHandle {
    let id: UInt64

    init(_ id: UInt64) { self.id = id }

    deinit { _ = loom_bridge_free(id) }
}

private final class SvgFontBox {
    private let source: SvgFonts
    private var known: [SvgFontStyle: [SvgFont]] = [:]

    init(_ source: @escaping SvgFonts) { self.source = source }

    func fonts(_ style: SvgFontStyle) -> [SvgFont] {
        if let list = known[style] { return list }
        let list = Array(source(style).prefix(64))
        known[style] = list
        return list
    }
}

public struct SvgColorPicture {
    private static let mostBytes = 1 << 23, mostSteps = 512

    public let size: CGSize
    private let rust: SvgRustColorHandle, fonts: SvgFonts, reader: SvgPictureReader?

    public init?(_ data: Data, fonts: @escaping SvgFonts = { _ in [] }, reader: SvgPictureReader? = nil) {
        guard data.count <= Self.mostBytes else { return nil }
        let bytes = [UInt8](data)
        let opened = telegram_svg_color_open(0, bytes, bytes.count)
        guard let object = opened.object else { return nil }
        let handle = SvgRustColorHandle(object)
        if opened.length != 0 {
            var dims = [UInt8](repeating: 0, count: 8)
            guard telegram_svg_color_size(handle.id, [], 0, &dims, dims.count) == TELEGRAM_RUST_DONE else { return nil }
            let width = SvgBytes.f32(dims, 0), height = SvgBytes.f32(dims, 4)
            (self.rust, self.fonts, self.reader) = (handle, fonts, reader)
            size = CGSize(width: CGFloat(width), height: CGFloat(height))
            return
        }
        guard let measured = Self.measure(handle.id, fonts: SvgFontBox(fonts), reader: reader) else { return nil }
        (self.rust, self.fonts, self.reader, size) = (handle, fonts, reader, measured)
    }

    public func image(scale: CGFloat) -> SvgRasterImage? {
        render(scale: scale)?.image
    }

    func render(scale: CGFloat, mostWork: Int = 1 << 24, mostBytes: Int = 1 << 28) -> (image: SvgRasterImage, stats: SvgRenderStats)? {
        guard scale.isFinite, scale > 0 else { return nil }
        let box = SvgFontBox(fonts)
        var supply: [UInt8] = []
        let hasReader: UInt8 = reader == nil ? 0 : 1
        for step in 0 ... Self.mostSteps {
            var input: [UInt8] = []
            input.reserveCapacity(27 + supply.count)
            input.append(2)
            input.append(hasReader)
            input.append(step == 0 ? 1 : 0)
            SvgBytes.appendU64(&input, Double(scale).bitPattern)
            SvgBytes.appendU64(&input, UInt64(max(0, mostWork)))
            SvgBytes.appendU64(&input, UInt64(max(0, mostBytes)))
            input.append(contentsOf: supply)
            supply = []
            guard var raw = telegram_svg_color_step(rust.id, input, input.count).bytes, let tag = raw.last else { return nil }
            if tag == 1, raw.count >= 34 {
                let at = raw.count - 34
                let width = Int(SvgBytes.u32(raw, at)), height = Int(SvgBytes.u32(raw, at + 4))
                let stats = SvgRenderStats(work: Int(clamping: SvgBytes.u64(raw, at + 8)), aside: Int(clamping: SvgBytes.u64(raw, at + 16)), effects: Int(clamping: SvgBytes.u64(raw, at + 24)), hasRoomAside: raw[at + 32] & 1 != 0, hasEffects: raw[at + 32] & 2 != 0)
                raw.removeLast(34)
                guard raw.count == width * height * 4, let image = SvgRasterImage(width: width, height: height, bytesPerRow: width * 4, pixels: raw) else { return nil }
                return (image, stats)
            }
            if tag == 5 {
                guard let next = Self.answer(raw, fonts: box, reader: reader) else { return nil }
                supply = next
                continue
            }
            return nil
        }
        return nil
    }

    private static func measure(_ id: UInt64, fonts: SvgFontBox, reader: SvgPictureReader?) -> CGSize? {
        var supply: [UInt8] = []
        let hasReader: UInt8 = reader == nil ? 0 : 1
        for _ in 0 ... Self.mostSteps {
            var input: [UInt8] = []
            input.reserveCapacity(2 + supply.count)
            input.append(1)
            input.append(hasReader)
            input.append(contentsOf: supply)
            supply = []
            guard let raw = telegram_svg_color_step(id, input, input.count).bytes, let tag = raw.last else { return nil }
            if tag == 4, raw.count == 9 {
                let width = SvgBytes.f32(raw, 0), height = SvgBytes.f32(raw, 4)
                guard width > 0, height > 0, width.isFinite, height.isFinite else { return nil }
                return CGSize(width: CGFloat(width), height: CGFloat(height))
            }
            if tag == 5 {
                guard let next = Self.answer(raw, fonts: fonts, reader: reader) else { return nil }
                supply = next
                continue
            }
            return nil
        }
        return nil
    }

    private static func decodeStyle(_ raw: UInt8) -> SvgFontStyle? {
        guard raw & ~0x0F == 0 else { return nil }
        let family: SvgFontStyle.Family
        switch raw & 3 {
        case 0: family = .sans
        case 1: family = .serif
        case 2: family = .mono
        default: return nil
        }
        return SvgFontStyle(family, isBold: raw & 4 != 0, isItalic: raw & 8 != 0)
    }

    private static func appendU32(_ out: inout [UInt8], _ value: UInt32) {
        for shift in stride(from: 0, to: 32, by: 8) { out.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }

    private static func appendF32(_ out: inout [UInt8], _ value: Float) {
        appendU32(&out, value.bitPattern)
    }

    private static func answer(_ raw: [UInt8], fonts: SvgFontBox, reader: SvgPictureReader?) -> [UInt8]? {
        guard raw.count >= 6 else { return nil }
        let bodyEnd = raw.count - 1
        var out: [UInt8] = []
        switch raw[0] {
        case 1:
            let count = Int(SvgBytes.u32(raw, 1))
            guard bodyEnd == 5 + count else { return nil }
            for index in 0 ..< count {
                let code = raw[5 + index]
                guard let style = decodeStyle(code) else { return nil }
                let list = fonts.fonts(style)
                out.append(1)
                out.append(code)
                appendU32(&out, UInt32(list.count))
                for font in list {
                    out.append(font.isItalic ? 1 : 0)
                    appendF32(&out, font.ascent)
                    appendF32(&out, font.descent)
                    appendF32(&out, font.xHeight)
                }
            }
            return out
        case 2:
            let count = Int(SvgBytes.u32(raw, 1))
            guard bodyEnd == 5 + count * 5 else { return nil }
            out.append(2)
            appendU32(&out, UInt32(count))
            for index in 0 ..< count {
                let at = 5 + index * 5, code = raw[at], cp = SvgBytes.u32(raw, at + 1)
                guard let style = decodeStyle(code), let scalar = Unicode.Scalar(cp) else { return nil }
                out.append(code)
                appendU32(&out, cp)
                let list = fonts.fonts(style)
                var found: (Int, Int, Float)?
                for (fontIndex, font) in list.enumerated() {
                    if let glyph = font.glyph(for: scalar), glyph >= 0, glyph <= Int(UInt32.max) {
                        found = (fontIndex, glyph, font.advance(of: glyph))
                        break
                    }
                }
                if let (fontIndex, glyph, advance) = found {
                    out.append(1)
                    appendU32(&out, UInt32(fontIndex))
                    appendU32(&out, UInt32(glyph))
                    appendF32(&out, advance)
                } else {
                    out.append(0)
                }
            }
            return out
        case 3:
            let count = Int(SvgBytes.u32(raw, 1))
            guard bodyEnd == 5 + count * 13 else { return nil }
            out.append(3)
            appendU32(&out, UInt32(count))
            for index in 0 ..< count {
                let at = 5 + index * 13, code = raw[at], fontIndex = Int(SvgBytes.u32(raw, at + 1))
                let first = SvgBytes.u32(raw, at + 5), second = SvgBytes.u32(raw, at + 9)
                guard let style = decodeStyle(code) else { return nil }
                let list = fonts.fonts(style)
                let value: Float = list.indices.contains(fontIndex) ? list[fontIndex].kerning(Int(first), Int(second)) : 0
                out.append(code)
                appendU32(&out, UInt32(fontIndex))
                appendU32(&out, first)
                appendU32(&out, second)
                appendF32(&out, value)
            }
            return out
        case 4:
            let count = Int(SvgBytes.u32(raw, 1))
            guard bodyEnd == 5 + count * 9 else { return nil }
            out.append(4)
            appendU32(&out, UInt32(count))
            for index in 0 ..< count {
                let at = 5 + index * 9, code = raw[at], fontIndex = Int(SvgBytes.u32(raw, at + 1))
                let glyph = SvgBytes.u32(raw, at + 5)
                guard let style = decodeStyle(code) else { return nil }
                let list = fonts.fonts(style)
                let contours = (list.indices.contains(fontIndex) ? list[fontIndex].outline(of: Int(glyph)) : []).filter { $0.count > 3 && $0.count % 3 == 1 && $0.count <= 65536 }.prefix(4096)
                out.append(code)
                appendU32(&out, UInt32(fontIndex))
                appendU32(&out, glyph)
                appendU32(&out, UInt32(contours.count))
                for contour in contours {
                    appendU32(&out, UInt32(contour.count))
                    for point in contour {
                        appendF32(&out, point.x)
                        appendF32(&out, point.y)
                    }
                }
            }
            return out
        case 5:
            guard bodyEnd >= 17 else { return nil }
            let callId = SvgBytes.u32(raw, 1), maxPixels = Int(clamping: SvgBytes.u64(raw, 5)), dataLen = Int(SvgBytes.u32(raw, 13))
            guard bodyEnd == 17 + dataLen else { return nil }
            var remaining = maxPixels, asked = 0, refused = 0
            let image = reader?(Data(raw[17 ..< bodyEnd])) { count in
                guard count >= 0, count <= remaining else {
                    if count > 0, refused == 0 { refused = count }
                    return false
                }
                remaining -= count
                asked += count
                return true
            }
            out.reserveCapacity(30 + (image.map { $0.width * $0.height * 4 } ?? 0))
            out.append(5)
            appendU32(&out, callId)
            SvgBytes.appendU64(&out, UInt64(asked))
            SvgBytes.appendU64(&out, UInt64(refused))
            if let image {
                let rowBytes = image.width * 4
                out.append(1)
                appendU32(&out, UInt32(image.width))
                appendU32(&out, UInt32(image.height))
                if image.bytesPerRow == rowBytes {
                    out.append(contentsOf: image.pixels[0 ..< rowBytes * image.height])
                } else {
                    for row in 0 ..< image.height {
                        let start = row * image.bytesPerRow
                        out.append(contentsOf: image.pixels[start ..< start + rowBytes])
                    }
                }
            } else {
                out.append(0)
            }
            return out
        default:
            return nil
        }
    }
}
