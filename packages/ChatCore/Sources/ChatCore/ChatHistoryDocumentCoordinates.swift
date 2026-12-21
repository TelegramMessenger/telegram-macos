import AppKit

public struct ChatHistoryDocumentCoordinates {
    public let view: NSView
    private let documentFrame: NSRect?

    public init(container: NSView, documentFrame: NSRect? = nil) {
        view = container
        self.documentFrame = documentFrame
    }

    public func point(fromWindow point: NSPoint) -> NSPoint {
        let local = view.convert(point, from: nil)
        guard let documentFrame else { return local }
        return NSPoint(x: local.x - documentFrame.minX, y: view.isFlipped ? documentFrame.maxY - local.y : local.y - documentFrame.minY)
    }

    public func point(inWindow point: NSPoint) -> NSPoint {
        view.convert(self.point(inView: point), to: nil)
    }

    public func point(inView point: NSPoint) -> NSPoint {
        guard let documentFrame else { return point }
        return NSPoint(x: point.x + documentFrame.minX, y: view.isFlipped ? documentFrame.maxY - point.y : point.y + documentFrame.minY)
    }

    public func rect(fromView rect: NSRect) -> NSRect {
        guard let documentFrame else { return rect }
        let y = view.isFlipped ? documentFrame.maxY - rect.maxY : rect.minY - documentFrame.minY
        return NSRect(x: rect.minX - documentFrame.minX, y: y, width: rect.width, height: rect.height)
    }
}
