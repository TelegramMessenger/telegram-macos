import Foundation
import LoomCore
import LoomUI

public struct RichCorners: Equatable {
    public var topLeading: CGFloat
    public var topTrailing: CGFloat
    public var bottomLeading: CGFloat
    public var bottomTrailing: CGFloat

    public init(_ topLeading: CGFloat, _ topTrailing: CGFloat, _ bottomLeading: CGFloat, _ bottomTrailing: CGFloat) {
        self.topLeading = topLeading
        self.topTrailing = topTrailing
        self.bottomLeading = bottomLeading
        self.bottomTrailing = bottomTrailing
    }

    public var isUniform: Bool {
        topLeading == topTrailing && topLeading == bottomLeading && topLeading == bottomTrailing
    }
}

public struct RichBleedClip {
    public let rect: CGRect
    public let corners: LoomImageOptions

    public init(rect: CGRect, corners: LoomImageOptions) {
        self.rect = rect
        self.corners = corners
    }

    public func corners(touching frame: CGRect) -> LoomImageOptions? {
        guard frame.minX < rect.minX + 0.5 || frame.maxX > rect.maxX - 0.5 else { return nil }
        func touches(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1 }
        let top = touches(frame.minY, rect.minY)
        let bottom = touches(frame.maxY, rect.maxY)
        let left = touches(frame.minX, rect.minX)
        let right = touches(frame.maxX, rect.maxX)
        return LoomImageOptions(topLeft: top && left ? corners.topLeft : 0, topRight: top && right ? corners.topRight : 0,
                                bottomLeft: bottom && left ? corners.bottomLeft : 0, bottomRight: bottom && right ? corners.bottomRight : 0)
    }
}

public protocol RichMessageGeometry {}

extension RichMessageGeometry {
    public static func scrollerThumbId(_ scrollId: String) -> String {
        scrollId + ".thumb"
    }

    public static func videoArgument(_ index: Int, square: Bool, round: Bool) -> String {
        "video.\(index).\(round ? 2 : square ? 1 : 0)"
    }

    public static func viewportCorners(_ cell: CGRect, outer: CGRect, radius: CGFloat) -> RichCorners {
        func touches(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.51 }
        let left = touches(cell.minX, outer.minX)
        let right = touches(cell.maxX, outer.maxX) || cell.maxX > outer.maxX
        let top = touches(cell.minY, outer.minY)
        let bottom = touches(cell.maxY, outer.maxY)
        return .init(top && left ? radius : 0, top && right ? radius : 0, bottom && left ? radius : 0, bottom && right ? radius : 0)
    }

    public static func corners(of rect: CGRect, in outer: CGRect, radius: CGFloat) -> RichCorners? {
        guard min(rect.minX - outer.minX, rect.minY - outer.minY, outer.maxX - rect.maxX, outer.maxY - rect.maxY) >= -0.01 else { return nil }
        var result = RichCorners(0, 0, 0, 0)
        let squares: [(CGRect, CGPoint, CGPoint, WritableKeyPath<RichCorners, CGFloat>)] = [
            (CGRect(x: outer.minX, y: outer.minY, width: radius, height: radius), CGPoint(x: outer.minX, y: outer.minY), CGPoint(x: rect.minX, y: rect.minY), \.topLeading),
            (CGRect(x: outer.maxX - radius, y: outer.minY, width: radius, height: radius), CGPoint(x: outer.maxX, y: outer.minY), CGPoint(x: rect.maxX, y: rect.minY), \.topTrailing),
            (CGRect(x: outer.minX, y: outer.maxY - radius, width: radius, height: radius), CGPoint(x: outer.minX, y: outer.maxY), CGPoint(x: rect.minX, y: rect.maxY), \.bottomLeading),
            (CGRect(x: outer.maxX - radius, y: outer.maxY - radius, width: radius, height: radius), CGPoint(x: outer.maxX, y: outer.maxY), CGPoint(x: rect.maxX, y: rect.maxY), \.bottomTrailing)
        ]
        for (square, corner, own, path) in squares {
            let overlap = square.intersection(rect)
            guard !overlap.isNull, overlap.width > 0.01, overlap.height > 0.01 else { continue }
            guard abs(corner.x - own.x) < 0.01, abs(corner.y - own.y) < 0.01, rect.width >= radius, rect.height >= radius else { return nil }
            result[keyPath: path] = radius
        }
        return result
    }

    public static func isTrailingBar(_ bar: CGRect, in container: CGRect, radius: CGFloat) -> Bool? {
        let trailing = abs(bar.maxX - container.maxX) < 0.01 && abs(bar.minX - container.minX) >= 0.01
        guard abs(bar.minY - container.minY) < 0.01, abs(bar.maxY - container.maxY) < 0.01, bar.height >= radius * 2,
              trailing || abs(bar.minX - container.minX) < 0.01 else { return nil }
        return trailing
    }

    public static func highlightFrame(_ text: CGRect) -> CGRect {
        let height = floor(text.height * 1.2)
        return CGRect(x: text.minX - 2, y: floor(text.minY + (text.height - height) / 2), width: text.width + 4, height: height)
    }

    public static func strikeFrame(_ text: CGRect, lineHeight: CGFloat) -> CGRect {
        CGRect(x: text.minX, y: text.minY + floor(lineHeight / 2 + 1), width: text.width, height: 1)
    }

    public static func buttonStrikeFrame(_ edges: (CGFloat, CGFloat), labelX: CGFloat, in button: CGRect) -> CGRect? {
        let width = abs(edges.1 - edges.0)
        guard width > 0 else { return nil }
        return CGRect(x: labelX + min(edges.0, edges.1) - button.minX, y: floor(button.midY) - button.minY, width: width, height: 1)
    }

    public static func codeHeaderBaseline(height: CGFloat, glyphs: CGRect) -> CGPoint {
        CGPoint(x: 8, y: height / 2 + glyphs.height / 2 - 1)
    }

    public static func copyIconFrame(_ size: CGSize, in header: CGRect) -> CGRect {
        CGRect(x: header.maxX - size.width - 6, y: header.minY + (header.height - size.height) / 2, width: size.width, height: size.height)
    }

    public static func quoteIconFrame(_ size: CGSize, in quote: CGRect, rtl: Bool) -> CGRect {
        CGRect(x: rtl ? quote.minX + 4 : quote.maxX - 4 - size.width, y: quote.minY + 4, width: size.width, height: size.height)
    }

    public static func quoteChevronArea(in quote: CGRect, rtl: Bool) -> CGRect {
        let size: CGFloat = 22
        return CGRect(x: rtl ? quote.minX + 2 : quote.maxX - size - 2, y: quote.minY + 1, width: size, height: size)
    }

    public static func quoteChevronFrame(in area: CGRect) -> CGRect {
        chevronFrame(center: CGPoint(x: area.minX + area.width / 2, y: area.minY + area.height / 2))
    }

    public static func detailsChevronFrame(title: CGRect, header: CGRect, sideInset: CGFloat, rtl: Bool, scale: CGFloat) -> CGRect {
        let inset = sideInset + 18 * 0.5
        let center = CGPoint(x: rtl ? title.width - inset : inset, y: floorToScreenPixels(scale, title.midY))
        return chevronFrame(center: CGPoint(x: header.minX + center.x, y: header.minY + center.y))
    }

    static func chevronFrame(center: CGPoint) -> CGRect {
        CGRect(x: center.x - 5, y: center.y - 2.5, width: 10, height: 5)
    }

    public static func tableScroller(of table: CGRect, at base: CGPoint, contentWidth: CGFloat, height: CGFloat) -> (track: CGRect, thumb: CGRect) {
        let inset: CGFloat = 4
        let track = CGRect(x: base.x + inset, y: base.y + table.height - height + inset, width: table.width - inset * 2, height: height - inset * 2)
        let visibleRatio = max(0.12, min(1.0, table.width / contentWidth))
        let thumb = CGRect(x: track.minX, y: track.minY, width: min(track.width, max(28, track.width * visibleRatio)), height: track.height)
        return (track, thumb)
    }

    public static func durationBadgeFrame(_ text: CGSize, in video: CGRect) -> CGRect? {
        let size = CGSize(width: text.width + 10, height: text.height + 6)
        guard size.width + 12 <= video.width, size.height + 12 <= video.height else { return nil }
        return CGRect(x: video.minX + 6, y: video.minY + 6, width: size.width, height: size.height)
    }
}
