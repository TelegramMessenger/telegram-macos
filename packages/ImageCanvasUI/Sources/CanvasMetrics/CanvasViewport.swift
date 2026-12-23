import Foundation

public struct CanvasViewport {
    public var size: CGSize
    public let imageSize: CGSize
    public private(set) var zoom: CGFloat = 1
    private var offset = CGPoint()

    public init(size: CGSize, imageSize: CGSize) {
        self.size = size
        self.imageSize = imageSize
    }

    private var fitted: CGSize {
        let limit = CGSize(width: max(1, size.width), height: max(1, size.height))
        var result = imageSize
        if result.width > limit.width {
            result = CGSize(width: limit.width, height: (result.height * limit.width / max(result.width, 1)).rounded(.up))
        }
        if result.height > limit.height {
            result = CGSize(width: (result.width * limit.height / max(result.height, 1)).rounded(.up), height: limit.height)
        }
        return result
    }

    private var scaled: CGSize {
        let base = fitted
        return CGSize(width: base.width * zoom, height: base.height * zoom)
    }

    public var contentFrame: CGRect {
        func origin(_ side: CGFloat, _ content: CGFloat, _ offset: CGFloat) -> CGFloat {
            let centered = (side - content) / 2
            return content > side ? min(0, max(side - content, centered + offset)) : centered
        }
        let content = scaled
        return CGRect(origin: CGPoint(x: origin(size.width, content.width, offset.x), y: origin(size.height, content.height, offset.y)), size: content)
    }

    public var scale: CGFloat { scaled.width / max(1, imageSize.width) }

    public var center: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }

    public func reference(_ point: CGPoint) -> CGPoint {
        let origin = contentFrame.origin, scale = scale
        return CGPoint(x: (point.x - origin.x) / scale, y: (point.y - origin.y) / scale)
    }

    public func canvas(_ point: CGPoint) -> CGPoint {
        let origin = contentFrame.origin, scale = scale
        return CGPoint(x: origin.x + point.x * scale, y: origin.y + point.y * scale)
    }

    public mutating func setZoom(_ value: CGFloat, anchor: CGPoint?) {
        let anchor = anchor ?? center, held = reference(anchor)
        zoom = max(1, min(3, value))
        let content = scaled, scale = scale
        offset = CGPoint(x: anchor.x - held.x * scale - (size.width - content.width) / 2, y: anchor.y - held.y * scale - (size.height - content.height) / 2)
        clamp()
    }

    public mutating func scroll(_ dx: CGFloat, _ dy: CGFloat) {
        offset = CGPoint(x: offset.x + dx, y: offset.y + dy)
        clamp()
    }

    private mutating func clamp() {
        let content = scaled
        let shown = contentFrame.origin
        offset = CGPoint(x: shown.x - (size.width - content.width) / 2, y: shown.y - (size.height - content.height) / 2)
    }
}
