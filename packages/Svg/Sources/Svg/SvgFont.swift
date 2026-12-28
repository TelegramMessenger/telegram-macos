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
