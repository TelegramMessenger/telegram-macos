import Foundation

public protocol SvgFont {
    var isItalic: Bool { get }
    var ascent: Float { get }
    var descent: Float { get }
    var xHeight: Float { get }
    func glyph(for scalar: Unicode.Scalar) -> Int?
    func advance(of glyph: Int) -> Float
    func kerning(_ first: Int, _ second: Int) -> Float
    func outline(of glyph: Int) -> [[SIMD2<Float>]]
}

public struct SvgFontStyle: Hashable {
    public enum Family: Hashable {
        case sans, serif, mono
    }

    public let family: Family, isBold: Bool, isItalic: Bool

    public init(_ family: Family, isBold: Bool = false, isItalic: Bool = false) { (self.family, self.isBold, self.isItalic) = (family, isBold, isItalic) }
}

public typealias SvgFonts = (SvgFontStyle) -> [SvgFont]

struct SvgLetterLook {
    enum Baseline {
        case alphabetic, middle, central, hanging, top, bottom, mathematical

        init?(_ value: SvgText) {
            switch String(decoding: value.prefix(20), as: UTF8.self).lowercased() {
            case "auto", "alphabetic", "baseline": self = .alphabetic
            case "middle": self = .middle
            case "central": self = .central
            case "hanging": self = .hanging
            case "text-before-edge", "before-edge": self = .top
            case "text-after-edge", "after-edge", "ideographic": self = .bottom
            case "mathematical": self = .mathematical
            default: return nil
            }
        }

        func drop(_ font: SvgFont) -> Float {
            switch self {
            case .alphabetic: 0
            case .middle: font.xHeight / 2
            case .central: (font.ascent - font.descent) / 2
            case .hanging: font.ascent * 0.8
            case .top: font.ascent
            case .bottom: -font.descent
            case .mathematical: font.ascent / 2
            }
        }
    }

    private static let families: [(SvgFontStyle.Family, [String])] = [
        (.mono, ["mono", "courier", "consol", "menlo", "monaco", " code"]), (.sans, ["sans", "arial", "helvetica", "verdana"]), (.serif, ["serif", "times", "georgia", "roman", "garamond", "cambria", "palatino"]),
    ]
    private static let sizes: [(String, Float)] = [("medium", 16), ("small", 13), ("large", 18), ("x-small", 10), ("x-large", 24), ("xx-small", 9), ("xx-large", 32), ("xxx-large", 48)]

    private(set) var family = SvgFontStyle.Family.serif, isBold = false, isItalic = false
    private(set) var anchor: Float = 0, spacing: Float = 0, wordSpacing: Float = 0
    private(set) var baseline = Baseline.alphabetic, alignment: Baseline?, shift: SvgText?
    private(set) var keepsSpaces = false, isRightToLeft = false, isVertical = false
    var style: SvgFontStyle { SvgFontStyle(family, isBold: isBold, isItalic: isItalic) }

    static func size(_ name: SvgText, _ value: SvgText, _ size: Float) -> Float? {
        if name.count == 4, name.equals("font") { return fontSize(in: value).flatMap { Self.parseSize($0, size) } }
        guard name.count == 9, name.equals("font-size") else { return nil }
        return parseSize(value, size)
    }

    private static func parseSize(_ value: SvgText, _ size: Float) -> Float? {
        if value.startsNumber(at: value.startIndex) {
            let result = value.suffix(3).isWord("rem") ? Float(value.number) * 16 : value.pixels(fontSize: size, from: 0, of: size)
            return result.isFinite ? max(0, result) : nil
        }
        return value.isWord("smaller") ? size / 1.2 : value.isWord("larger") ? size * 1.2 : sizes.first { value.isWord($0.0) }?.1
    }

    private static func fontSize(in value: SvgText) -> SvgText? {
        value.prefix(256).words.lazy.compactMap { $0.split(separator: UInt8(ascii: "/")).first }.first { word in word.startsNumber(at: word.startIndex) && word.last.map { !svgIsDigit($0) } == true || sizes.contains { word.isWord($0.0) } }
    }

    mutating func start() { (alignment, shift) = (nil, nil) }

    mutating func read(_ name: SvgText, _ value: SvgText, fontSize: Float) {
        func length() -> Float { value.startsNumber(at: value.startIndex) ? value.pixels(fontSize: fontSize, from: 0, of: fontSize) : 0 }
        switch name.count {
        case 4:
            if name.equals("font"), let size = Self.fontSize(in: value) {
                let words = value[..<size.startIndex].words
                isBold = words.contains { $0.isWord("bold") || $0.isWord("bolder") || $0.number >= 600 }
                isItalic = words.contains { $0.isWord("italic") || $0.isWord("oblique") }
                family = Self.family(value[size.endIndex...])
            }
        case 9:
            if name.equals("xml:space") { keepsSpaces = value.isWord("preserve") }
            else if name.equals("direction") { isRightToLeft = value.isWord("rtl") }
        case 10:
            if name.equals("font-style") { isItalic = value.starts("italic".utf8, at: value.startIndex) || value.starts("oblique".utf8, at: value.startIndex) }
        case 11:
            if name.equals("font-family") { family = Self.family(value) }
            else if name.equals("font-weight") { isBold = value.isWord("bold") || value.isWord("bolder") || value.number >= 600 }
            else if name.equals("text-anchor") { anchor = value.isWord("middle") ? 0.5 : value.isWord("end") ? 1 : 0 }
            else if name.equals("white-space") { keepsSpaces = value.starts("pre".utf8, at: value.startIndex) && !value.isWord("pre-line") || value.isWord("break-spaces") }
        case 12:
            if name.equals("word-spacing") { wordSpacing = length() }
            else if name.equals("writing-mode") { isVertical = value.starts("vertical".utf8, at: value.startIndex) || value.starts("tb".utf8, at: value.startIndex) }
        case 14:
            if name.equals("letter-spacing") { spacing = length() }
            else if name.equals("baseline-shift") { shift = value }
        case 17:
            if name.equals("dominant-baseline") { baseline = Baseline(value) ?? .alphabetic }
        case 18:
            if name.equals("alignment-baseline") { alignment = value.isWord("baseline") || value.isWord("auto") ? nil : Baseline(value) }
        default: break
        }
    }

    private static func family(_ value: SvgText) -> SvgFontStyle.Family {
        for name in value.prefix(256).split(separator: UInt8(ascii: ",")) {
            if let known = families.first(where: { $0.1.contains { name.range(of: $0) != nil } })?.0 { return known }
        }
        return .sans
    }

    func rise(_ font: SvgFont, size: Float) -> Float {
        guard let shift else { return 0 }
        if shift.isWord("super") { return (font.ascent + font.descent) / 2 * size }
        if shift.isWord("sub") { return -(font.ascent + font.descent) / 2 * size }
        return shift.startsNumber(at: shift.startIndex) ? shift.pixels(fontSize: size, from: 0, of: size) : 0
    }
}
