import Foundation

public struct PlatformGlyphMetrics {
    public let advance: CGFloat
    public let bounds: CGRect

    public init(advance: CGFloat, bounds: CGRect) {
        self.advance = advance
        self.bounds = bounds
    }
}

public protocol PlatformFormulaFont: AnyObject {
    var layout: UInt64? { get }
    func metrics(of text: String, size: CGFloat) -> PlatformGlyphMetrics
    func raster(_ drawing: PlatformFormulaDrawing, width: Int, height: Int, scale: CGFloat, color: PlatformColor) -> PlatformImage?
}

public extension PlatformFormulaFont {
    var layout: UInt64? { nil }
}

public protocol PlatformFormulaFonts: AnyObject {
    func font(contentsOf url: URL) -> PlatformFormulaFont?
}

public enum PlatformFormulaMark: Equatable {
    case glyphs([UInt16], offsets: [CGPoint], size: CGFloat, stretch: CGFloat, at: CGPoint)
    case text(String, size: CGFloat, at: CGPoint, origin: CGPoint)
    case foreign(String, size: CGFloat, at: CGPoint)
    case line(from: CGPoint, to: CGPoint, thickness: CGFloat, round: Bool)

    public static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case let (.glyphs(a, offsets, size, stretch, at), .glyphs(b, otherOffsets, otherSize, otherStretch, otherAt)):
            return a == b && size == otherSize && stretch == otherStretch && NSEqualPoints(at, otherAt) && offsets.elementsEqual(otherOffsets, by: NSEqualPoints)
        case let (.text(a, size, at, origin), .text(b, otherSize, otherAt, otherOrigin)):
            return a == b && size == otherSize && NSEqualPoints(at, otherAt) && NSEqualPoints(origin, otherOrigin)
        case let (.foreign(a, size, at), .foreign(b, otherSize, otherAt)): return a == b && size == otherSize && NSEqualPoints(at, otherAt)
        case let (.line(from, to, width, round), .line(otherFrom, otherTo, otherWidth, otherRound)):
            return width == otherWidth && round == otherRound && NSEqualPoints(from, otherFrom) && NSEqualPoints(to, otherTo)
        default: return false
        }
    }
}

public struct PlatformFormulaDrawing {
    public let font: PlatformFormulaFont
    public let size: CGSize
    public let marks: [PlatformFormulaMark]

    public init(font: PlatformFormulaFont, size: CGSize, marks: [PlatformFormulaMark]) {
        self.font = font
        self.size = size
        self.marks = marks
    }
}

extension PlatformFormulaDrawing {
    public func raster(scale: CGFloat, color: PlatformColor) -> PlatformImage? {
        let maximumDimension = 16_384, maximumPixels = 16 * 1024 * 1024, maximumMarks = 65_536
        guard scale.isFinite, scale > 0,
              color.components.count == 4, color.components.allSatisfy({ (0...1).contains($0) }),
              let width = Int(exactly: ceil(size.width * scale)), let height = Int(exactly: ceil(size.height * scale)),
              (1...maximumDimension).contains(width), (1...maximumDimension).contains(height),
              width * height <= maximumPixels, marks.count <= maximumMarks else { return nil }
        return font.raster(self, width: width, height: height, scale: scale, color: color)
    }
}
