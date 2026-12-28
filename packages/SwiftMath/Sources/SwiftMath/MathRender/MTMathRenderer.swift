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
    private static let outlineFont = readFont(0), controlPointFont = readFont(1)

    private static func readFont(_ options: UInt64) -> UInt64? {
        guard let fontURL, let file = try? Data(contentsOf: fontURL) else { return nil }
        return telegram_formula_font(options, [UInt8](file), file.count).object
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
        guard let fontURL, let typeface = fonts.font(contentsOf: fontURL),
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
            return telegram_formula_draw(font, input, input.count).bytes.map(FormulaAnswer.init)
        }
        guard var found = answer([]) else { return nil }
        if found.byte() == 1 {
            var sizes: [PlatformGlyphMetrics] = []
            while !found.isAtEnd {
                _ = found.byte()
                let size = found.number()
                sizes.append(typeface.metrics(of: found.text(), size: size))
            }
            guard let measured = answer(sizes) else { return nil }
            found = measured
            _ = found.byte()
        }
        let width = found.number(), ascent = found.number(), descent = found.number()
        let size = CGSize(width: found.number(), height: found.number())
        var marks: [PlatformFormulaMark] = []
        while !found.isAtEnd { marks.append(found.mark()) }
        let drawing = PlatformFormulaDrawing(font: typeface, size: size, marks: marks)
        return MTMathRenderedFormula(drawing: drawing, width: width, ascent: ascent, descent: descent)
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

private struct FormulaAnswer {
    let bytes: [UInt8]
    var at = 0

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    var isAtEnd: Bool { at == bytes.count }

    mutating func byte() -> UInt8 {
        at += 1
        return bytes[at - 1]
    }

    mutating func half() -> UInt16 { UInt16(byte()) | UInt16(byte()) << 8 }

    mutating func word() -> UInt32 { UInt32(half()) | UInt32(half()) << 16 }

    mutating func number() -> CGFloat { CGFloat(Double(bitPattern: UInt64(word()) | UInt64(word()) << 32)) }

    mutating func point() -> CGPoint { CGPoint(x: number(), y: number()) }

    mutating func text() -> String {
        let count = Int(word())
        at += count
        return String(decoding: bytes[at - count ..< at], as: UTF8.self)
    }

    mutating func mark() -> PlatformFormulaMark {
        let kind = byte()
        switch kind {
        case 0:
            let size = number(), origin = point(), at = point()
            return .text(text(), size: size, at: at, origin: origin)
        case 1:
            let size = number(), stretch = number(), at = point()
            var glyphs: [UInt16] = [], offsets: [CGPoint] = []
            for _ in 0 ..< word() {
                glyphs.append(half())
                offsets.append(CGPoint(x: 0, y: CGFloat(Float(bitPattern: word()))))
            }
            return .glyphs(glyphs, offsets: offsets, size: size, stretch: stretch, at: at)
        default:
            return .line(from: point(), to: point(), thickness: number(), round: kind == 3)
        }
    }
}
