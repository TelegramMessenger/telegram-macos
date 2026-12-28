import Foundation

public struct PlatformTextMask {
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int
    public let isRGBA: Bool
    public let bytes: [UInt8]

    public init(x: Int, y: Int, width: Int, height: Int, bytes: [UInt8], isRGBA: Bool = false) {
        self.isRGBA = isRGBA
        (self.x, self.y, self.width, self.height, self.bytes) = (x, y, width, height, bytes)
    }
}

public protocol PlatformFormulaText: AnyObject {
    func width(of text: String, size: CGFloat) -> CGFloat
    func mask(of text: String, size: CGFloat, scale: CGFloat, x: CGFloat, color: PlatformColor) -> PlatformTextMask?
    func readsRightToLeft(_ text: String) -> Bool
}

public extension Platform {
    private static let formulaTextLock = NSLock()
    private static var installedFormulaText: PlatformFormulaText?

    static var formulaText: PlatformFormulaText? {
        get { formulaTextLock.withLock { installedFormulaText } }
        set { formulaTextLock.withLock { installedFormulaText = newValue } }
    }
}

struct FormulaTextPiece: Equatable {
    var text: String
    let isForeign: Bool
}

extension OpenTypeFormulaFont {
    private static let longestPiece = 512, finestPixels: CGFloat = 160

    func pieces(of text: String, with letters: PlatformFormulaText) -> [FormulaTextPiece] {
        let foreign = text.map { character in !character.isASCII && character.unicodeScalars.contains { glyphIndex(for: $0) == 0 } }
        guard foreign.contains(true) else { return text.isEmpty ? [] : [FormulaTextPiece(text: text, isForeign: false)] }
        let isPlain = !text.unicodeScalars.contains { $0.value == 0x210E || 0x1D400...0x1D7FF ~= $0.value }
        if isPlain, text.utf8.count <= 2 * Self.longestPiece, letters.readsRightToLeft(text) { return [FormulaTextPiece(text: text, isForeign: true)] }
        var pieces: [FormulaTextPiece] = []
        for (character, isForeign) in zip(text, foreign) {
            if let last = pieces.last, last.isForeign == isForeign, !isForeign || last.text.utf8.count < Self.longestPiece {
                pieces[pieces.count - 1].text.append(character)
            } else {
                pieces.append(FormulaTextPiece(text: String(character), isForeign: isForeign))
            }
        }
        return pieces
    }

    func metrics(of pieces: [FormulaTextPiece], size: CGFloat, with letters: PlatformFormulaText) -> PlatformGlyphMetrics {
        var advance: CGFloat = 0, low = SIMD2(Double.infinity, .infinity), high = SIMD2(-Double.infinity, -.infinity)
        for piece in pieces {
            let part = piece.isForeign ? metrics(ofForeign: piece.text, size: size, with: letters) : ownMetrics(of: piece.text, size: size)
            let start = SIMD2(Double(advance + part.bounds.origin.x), Double(part.bounds.origin.y)), size = SIMD2(Double(part.bounds.size.width), Double(part.bounds.size.height))
            if size.min() > 0 { (low, high) = (pointwiseMin(low, start), pointwiseMax(high, start + size)) }
            advance += part.advance
        }
        let size = high - low
        return PlatformGlyphMetrics(advance: advance, bounds: size.min() > 0 ? NSMakeRect(CGFloat(low.x), CGFloat(low.y), CGFloat(size.x), CGFloat(size.y)) : CGRect())
    }

    private func metrics(ofForeign text: String, size: CGFloat, with letters: PlatformFormulaText) -> PlatformGlyphMetrics {
        let scale = min(8, max(0.5, Self.finestPixels / size)), width = letters.width(of: text, size: size)
        guard let mask = letters.mask(of: text, size: size, scale: scale, x: 0, color: PlatformColor(red: 0, green: 0, blue: 0)) else { return PlatformGlyphMetrics(advance: width, bounds: CGRect()) }
        return PlatformGlyphMetrics(advance: width, bounds: NSMakeRect(CGFloat(mask.x) / scale, -CGFloat(mask.y + mask.height) / scale, CGFloat(mask.width) / scale, CGFloat(mask.height) / scale))
    }
}
