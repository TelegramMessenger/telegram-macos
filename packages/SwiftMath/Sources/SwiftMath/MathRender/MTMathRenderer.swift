import Foundation
import PlatformServices
import TelegramRust

public struct MTMathRenderedFormula {
    public let drawing: PlatformFormulaDrawing
    public let width: CGFloat
    public let ascent: CGFloat
    public let descent: CGFloat

    public var size: CGSize { drawing.size }
}

public enum MTMathRenderer {
    private static let fontURL = fontBundle.url(forResource: "latinmodern-math", withExtension: "otf")
    private static let outlineFont = Font(0), controlPointFont = Font(1)

    private final class Font {
        let id: UInt64

        init?(_ options: UInt64) {
            guard let fontURL, let size = try? fontURL.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1 << 20,
                  let file = try? Data(contentsOf: fontURL), file.count <= 1 << 20,
                  let handle = telegram_formula_font(options, [UInt8](file), file.count).object else { return nil }
            id = handle
        }

        deinit { _ = loom_bridge_free(id) }
    }

    private static var fontBundle: Bundle {
        if let resources = Bundle.main.resourceURL,
           let bundle = Bundle(url: resources.appendingPathComponent("SwiftMath_SwiftMath.bundle")) {
            return bundle
        }
        return Bundle.module
    }

    public static func render(latex: String, fontSize: CGFloat, mode: MTMathUILabelMode = .display, fonts: PlatformFormulaFonts = Platform.current.formulaFonts) -> MTMathRenderedFormula? {
        render(latex, fontSize: fontSize, mode: mode, fonts: fonts, isAuthoring: false)
    }

    public static func renderForAuthoring(latex: String, fontSize: CGFloat, mode: MTMathUILabelMode = .display, fonts: PlatformFormulaFonts = Platform.current.formulaFonts) -> MTMathRenderedFormula? {
        render(latex, fontSize: fontSize, mode: mode, fonts: fonts, isAuthoring: true)
    }

    private static func render(_ latex: String, fontSize: CGFloat, mode: MTMathUILabelMode, fonts: PlatformFormulaFonts, isAuthoring: Bool) -> MTMathRenderedFormula? {
        guard fontSize > 0, fontSize <= 8192, latex.utf8.count <= 1 << 24,
              let fontURL, let typeface = fonts.font(contentsOf: fontURL),
              let font = typeface.measuresControlPoints ? controlPointFont : outlineFont else { return nil }
        func answer(_ sizes: [PlatformGlyphMetrics]) -> FormulaAnswer? {
            var input = [(mode == .text ? 1 : 0) | (isAuthoring ? 2 : 0) as UInt8]
            input.reserveCapacity(13 + sizes.count * 40 + latex.utf8.count)
            input.append(UInt32(sizes.count))
            input.append(fontSize)
            for size in sizes {
                for value in [size.advance, size.bounds.origin.x, size.bounds.origin.y, size.bounds.size.width, size.bounds.size.height] { input.append(value) }
            }
            input.append(contentsOf: latex.utf8)
            return telegram_formula_draw(font.id, input, input.count).bytes.map(FormulaAnswer.init)
        }
        guard var found = answer([]) else { return nil }
        if found.needsMeasurements {
            guard let sizes = found.measure(with: typeface), let measured = answer(sizes) else { return nil }
            found = measured
        }
        return found.drawing(with: typeface)
    }
}

private extension [UInt8] {
    mutating func append(_ value: UInt32) {
        for shift in stride(from: UInt32(0), to: 32, by: 8) { append(UInt8(truncatingIfNeeded: value >> shift)) }
    }

    mutating func append(_ value: CGFloat) {
        let bits = Double(value).bitPattern
        append(UInt32(truncatingIfNeeded: bits))
        append(UInt32(truncatingIfNeeded: bits >> 32))
    }
}

struct FormulaAnswer {
    private var bytes: ArraySlice<UInt8>
    private static let maximumMarks = 1 << 16

    init(_ bytes: [UInt8]) { self.bytes = bytes[...] }

    var needsMeasurements: Bool { bytes.first == 1 }

    mutating func measure(with font: PlatformFormulaFont) -> [PlatformGlyphMetrics]? {
        guard bytes.popFirst() == 1, !bytes.isEmpty else { return nil }
        var sizes: [PlatformGlyphMetrics] = []
        while !bytes.isEmpty {
            guard sizes.count < Self.maximumMarks, bytes.popFirst() == 0,
                  let size = fontSize(), let text = text() else { return nil }
            sizes.append(font.metrics(of: text, size: size))
        }
        return sizes
    }

    mutating func drawing(with font: PlatformFormulaFont) -> MTMathRenderedFormula? {
        guard bytes.popFirst() == 0, let width = number(), let ascent = number(), let descent = number(),
              let w = number(), let h = number(), w == max(1, ceil(width)), h == max(1, ceil(ascent + descent)),
              w <= 8192, h <= 8192, w * h <= 4096 * 1024 else { return nil }
        var marks: [PlatformFormulaMark] = []
        while !bytes.isEmpty {
            guard marks.count < Self.maximumMarks, let mark = mark() else { return nil }
            marks.append(mark)
        }
        let drawing = PlatformFormulaDrawing(font: font, size: CGSize(width: w, height: h), marks: marks)
        return MTMathRenderedFormula(drawing: drawing, width: width, ascent: ascent, descent: descent)
    }

    private mutating func half() -> UInt16? {
        guard let low = bytes.popFirst(), let high = bytes.popFirst() else { return nil }
        return UInt16(low) | UInt16(high) << 8
    }

    private mutating func word() -> UInt32? {
        guard let low = half(), let high = half() else { return nil }
        return UInt32(low) | UInt32(high) << 16
    }

    private mutating func number() -> CGFloat? {
        guard let low = word(), let high = word() else { return nil }
        let value = CGFloat(Double(bitPattern: UInt64(low) | UInt64(high) << 32))
        return value.isFinite ? value : nil
    }

    private mutating func fontSize() -> CGFloat? {
        guard let size = number(), size > 0, size <= 8192 else { return nil }
        return size
    }

    private mutating func point() -> CGPoint? {
        guard let x = number(), let y = number() else { return nil }
        return CGPoint(x: x, y: y)
    }

    private mutating func text() -> String? {
        guard let count = word().map(Int.init), count <= bytes.count else { return nil }
        defer { bytes.removeFirst(count) }
        return String(bytes: bytes.prefix(count), encoding: .utf8)
    }

    private mutating func mark() -> PlatformFormulaMark? {
        guard let kind = bytes.popFirst() else { return nil }
        switch kind {
        case 0:
            guard let size = fontSize(), let origin = point(), let at = point(), let text = text() else { return nil }
            return .text(text, size: size, at: at, origin: origin)
        case 1:
            guard let size = fontSize(), let stretch = number(), stretch > 0, let at = point(),
                  let count = word().map(Int.init), count > 0, count <= bytes.count / 6 else { return nil }
            var glyphs: [UInt16] = [], offsets: [CGPoint] = []
            glyphs.reserveCapacity(count)
            offsets.reserveCapacity(count)
            for _ in 0 ..< count {
                guard let glyph = half(), let bits = word() else { return nil }
                let offset = Float(bitPattern: bits)
                guard offset.isFinite else { return nil }
                glyphs.append(glyph)
                offsets.append(CGPoint(x: 0, y: CGFloat(offset)))
            }
            return .glyphs(glyphs, offsets: offsets, size: size, stretch: stretch, at: at)
        case 2, 3:
            guard let from = point(), let to = point(), let thickness = number(), thickness >= 0 else { return nil }
            return .line(from: from, to: to, thickness: thickness, round: kind == 3)
        default:
            return nil
        }
    }
}
