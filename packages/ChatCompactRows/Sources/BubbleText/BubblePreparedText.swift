import Foundation
import LoomCore
import LoomUI

public enum BubbleTextGeometry {
    @inlinable
    public static func validRect(_ rect: CGRect) -> Bool {
        rect.minX.isFinite && rect.minY.isFinite && rect.maxX.isFinite && rect.maxY.isFinite && rect.width > 0 && rect.height > 0
    }

    @inlinable
    public static func validNonNegativeRect(_ rect: CGRect) -> Bool {
        rect.minX.isFinite && rect.minY.isFinite && rect.maxX.isFinite && rect.maxY.isFinite && rect.width >= 0 && rect.height >= 0
    }
}

public struct BubbleTextEmoji {
    public enum Kind {
        case custom, avatar, other
    }

    public let range: NSRange
    public let rect: CGRect
    public let kind: Kind
    public let loops: Bool
    public let identity: AnyObject?

    public init(range: NSRange, rect: CGRect, kind: Kind, loops: Bool = true, identity: AnyObject? = nil) {
        self.range = range
        self.rect = rect
        self.kind = kind
        self.loops = loops
        self.identity = identity
    }

    var playsInline: Bool {
        kind == .custom && loops && rect.origin.x.isFinite && rect.origin.y.isFinite && rect.width.isFinite && rect.height.isFinite
            && rect.width >= 0 && rect.height > 0
    }

    public static func placed(_ emojis: [BubbleTextEmoji], fold: ChatLoomDrawnTextFold? = nil, minWidth: CGFloat,
                              id: (Int) -> String?) -> [(range: NSRange, id: String, rect: CGRect)] {
        guard !emojis.isEmpty, fold?.hidesGlyphs != true else { return [] }
        let visible = fold.flatMap { $0.collapsed ? $0.fadeFrame : nil }
        var result: [(range: NSRange, id: String, rect: CGRect)] = []
        for (index, emoji) in emojis.enumerated() where emoji.rect.width > minWidth {
            let rect: CGRect
            switch emoji.kind {
            case .custom:
                rect = emoji.rect
            case .avatar:
                rect = CGRect(x: emoji.rect.minX, y: emoji.rect.minY + 3, width: emoji.rect.width - 3, height: emoji.rect.width - 3)
            case .other:
                continue
            }
            if let visible, !visible.contains(CGPoint(x: rect.midX, y: rect.midY)) { continue }
            guard BubbleTextGeometry.validNonNegativeRect(rect), let id = id(index) else { continue }
            result.append((range: emoji.range, id: id, rect: rect))
        }
        return result
    }
}

public struct BubblePreparedText {
    public typealias Shape = TextSystem.AttributedParagraphShape
    public typealias Fill = (rect: CGRect, color: LoomColor)

    let shape: Shape
    let string: String
    let quotes: [(frame: CGRect, isCode: Bool)]
    let emojis: [BubbleTextEmoji]
    let spoilers: [NSRange]
    let hasCutout: Bool
    let features: ChatLoomHostTextFeatures
    let size: CGSize?

    public init(shape: Shape, string: String, quotes: [(frame: CGRect, isCode: Bool)] = [], emojis: [BubbleTextEmoji] = [],
                spoilers: [NSRange] = [], hasCutout: Bool = false, features: ChatLoomHostTextFeatures, size: CGSize? = nil) {
        self.shape = shape
        self.string = string
        self.quotes = quotes
        self.emojis = emojis
        self.spoilers = spoilers
        self.hasCutout = hasCutout
        self.features = features
        self.size = size
    }

    public func hostLayout(fold: ChatLoomDrawnTextFold? = nil, drawingSize: CGSize? = nil, drawsEmoji: Bool = true, emojiMinWidth: CGFloat = 10,
                           borderSize: CGFloat, vouchedKeys: Set<String> = [], ink: @autoclosure () -> LoomColor, spoilerColor: @autoclosure () -> LoomColor?,
                           origins glyphOrigins: () -> [CGPoint], emojiId: (Int) -> String?, linkStrokes: () -> [Fill],
                           decoration: () -> LoomHostTextDecoration?) -> LoomHostTextLayout? {
        let size = self.size ?? shape.size
        guard !shape.lines.isEmpty, shape.lineHeight.isFinite, shape.lineHeight > 0,
              BubbleTextGeometry.validRect(CGRect(origin: .zero, size: size)),
              BubbleTextGeometry.validRect(CGRect(origin: .zero, size: drawingSize ?? size)),
              quotes.allSatisfy({ features.contains($0.isCode ? .code : .quotes) && BubbleTextGeometry.validNonNegativeRect($0.frame) }),
              emojis.isEmpty || features.contains(.emoji),
              !hasCutout || features.contains(.layout),
              fold?.canReveal != true || features.contains(.folding) else { return nil }

        let origins = glyphOrigins()
        guard origins.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        let spoilers = Self.spoilerRects(self.spoilers, in: shape, fold: fold, origins: origins)
        guard spoilers.isEmpty || features.contains(.spoilers) else { return nil }
        let placed = drawsEmoji ? BubbleTextEmoji.placed(emojis, fold: fold, minWidth: emojiMinWidth, id: emojiId) : []
        return LoomHostTextLayout(lines: shape.lines.map(\.line), origins: origins, size: fold?.size ?? size,
                                  lineHeight: shape.lineHeight, string: string, paletteIdentity: 0, supported: true,
                                  fills: Self.decorationFills(shape, origins: origins, thickness: borderSize, ink: ink()), backgroundFills: linkStrokes(), vouchedKeys: vouchedKeys,
                                  spoilers: spoilers, spoilerColor: spoilers.isEmpty ? nil : spoilerColor(), emojis: placed,
                                  decoration: decoration())
    }

    public static func decorationFills(_ shape: Shape, origins: [CGPoint], thickness: CGFloat, ink: @autoclosure () -> LoomColor) -> [Fill] {
        shape.decorations.map { decoration in
            let baseline = shape.lines[decoration.line].frame.minY
            let y = decoration.kind == .strikethrough ? baseline - decoration.frame.height / 2 : baseline + 1
            let rect = CGRect(x: origins[decoration.line].x + decoration.frame.minX, y: y, width: decoration.frame.width, height: thickness)
            return (rect, decoration.color ?? ink())
        }
    }

    public static func spoilerRects(_ ranges: [NSRange], in shape: Shape, fold: ChatLoomDrawnTextFold? = nil, origins: [CGPoint]? = nil) -> [(range: NSRange, rect: CGRect)] {
        var result: [(range: NSRange, rect: CGRect)] = []
        let clip = fold.flatMap { $0.isClipped ? CGRect(origin: .zero, size: $0.size) : nil }
        let raw = origins.map { _ in shape.glyphOrigins() }
        for range in ranges {
            for (line, rect) in shape.coverRects(for: range) {
                let frame = rect.offsetBy(dx: (origins?[line].x ?? 0) - (raw?[line].x ?? 0), dy: 0)
                let visible = clip.map { frame.intersection($0) } ?? frame
                if BubbleTextGeometry.validNonNegativeRect(frame), !visible.isNull, !visible.isEmpty { result.append((range, visible)) }
            }
        }
        return result.sorted { $0.rect.minY < $1.rect.minY || ($0.rect.minY == $1.rect.minY && $0.range.location < $1.range.location) }
    }

    public static func linkStrokeFills(_ links: [(range: NSRange, color: LoomColor)], in shape: Shape, origins: [CGPoint]? = nil, offset: (LoomShapedLine, Int) -> CGFloat) -> [Fill] {
        var result: [Fill] = []
        for (range, color) in links {
            for (index, line) in shape.lines.enumerated() {
                guard let intersection = range.intersection(line.range), intersection.length > 0 else { continue }
                let start = intersection.location == line.range.location ? 0 : floor(offset(line.line, intersection.location))
                let end = ceil(offset(line.line, NSMaxRange(intersection)))
                let lineX = origins?[index].x ?? (line.frame.minX + (line.isRightToLeft ? shape.size.width - line.frame.width : 0))
                let frame = CGRect(x: lineX + start, y: line.frame.minY + 1, width: end - start, height: 1)
                result.append((frame, color))
            }
        }
        return result
    }
}
