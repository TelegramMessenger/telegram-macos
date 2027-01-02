import Foundation
import TelegramRust

final class OpenTypeFormulaFonts: PlatformFormulaFonts {
    private static let maximumBytes = 1 << 20
    private let lock = NSLock()
    private var fonts: [URL: OpenTypeFormulaFont] = [:]

    func font(contentsOf url: URL) -> PlatformFormulaFont? {
        lock.withLock {
            if let font = fonts[url] { return font }
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.maximumBytes,
                  let file = try? Data(contentsOf: url),
                  let handle = telegram_formula_font(0, [UInt8](file), file.count).object else { return nil }
            let font = OpenTypeFormulaFont(handle)
            fonts[url] = font
            return font
        }
    }
}

private final class OpenTypeFormulaFont: PlatformFormulaFont {
    private static let finestPixels: CGFloat = 160
    private let handle: UInt64
    var layout: UInt64? { handle }

    init(_ handle: UInt64) { self.handle = handle }

    deinit { _ = loom_bridge_free(handle) }

    func metrics(of text: String, size: CGFloat) -> PlatformGlyphMetrics {
        guard size > 0, let letters = Platform.formulaText else { return PlatformGlyphMetrics(advance: 0, bounds: CGRect()) }
        let scale = min(8, max(0.5, Self.finestPixels / size)), width = letters.width(of: text, size: size)
        guard let mask = letters.mask(of: text, size: size, scale: scale, x: 0, color: PlatformColor(red: 0, green: 0, blue: 0)) else { return PlatformGlyphMetrics(advance: width, bounds: CGRect()) }
        return PlatformGlyphMetrics(advance: width, bounds: NSMakeRect(CGFloat(mask.x) / scale, -CGFloat(mask.y + mask.height) / scale, CGFloat(mask.width) / scale, CGFloat(mask.height) / scale))
    }

    func raster(_ drawing: PlatformFormulaDrawing, width: Int, height: Int, scale: CGFloat, color: PlatformColor) -> PlatformImage? {
        var input: [UInt8] = []
        func put(_ kind: UInt8? = nil, _ numbers: CGFloat...) {
            if let kind { input.append(kind) }
            for number in numbers { input.append(littleEndian: Double(number).bitPattern) }
        }
        for side in [width, height] { input.append(littleEndian: UInt32(side)) }
        put(nil, scale)
        for component in color.components { input.append(littleEndian: Float(component).bitPattern) }
        for mark in drawing.marks {
            switch mark {
            case let .text(text, size, at, origin):
                put(0, size, origin.x + at.x, origin.y + at.y)
                input.append(counted: text.utf8)
            case let .glyphs(glyphs, offsets, size, stretch, at):
                guard glyphs.count == offsets.count else { return nil }
                put(1, size, stretch, at.x, at.y)
                input.append(littleEndian: UInt32(glyphs.count))
                for (glyph, offset) in zip(glyphs, offsets) {
                    input.append(littleEndian: glyph)
                    put(nil, offset.x, offset.y)
                }
            case let .line(from, to, thickness, round): put(round ? 3 : 2, from.x, from.y, to.x, to.y, thickness)
            case let .foreign(text, size, at):
                guard let letters = Platform.formulaText else {
                    put(0, size, at.x, at.y)
                    input.append(counted: text.utf8)
                    continue
                }
                guard let mask = letters.mask(of: text, size: size, scale: scale, x: at.x, color: color) else { continue }
                put(4, at.x, at.y)
                for edge in [mask.x, mask.y] { input.append(littleEndian: Int64(edge)) }
                for number in [mask.width, mask.height, mask.isRGBA ? 4 : 1] { input.append(littleEndian: UInt32(clamping: number)) }
                input.append(counted: mask.bytes)
            }
        }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard telegram_formula_raster(handle, input, input.count, &bytes, bytes.count) == TELEGRAM_RUST_DONE else { return nil }
        return PlatformImage(width: width, height: height, scale: scale, pixels: PlatformPixels(premultipliedRGBA: Data(bytes), colorSpace: color.space))
    }
}
