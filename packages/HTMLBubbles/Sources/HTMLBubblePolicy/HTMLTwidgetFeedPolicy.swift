import Foundation

package final class HTMLFeedHistoryIndex {
    private struct Anchor {
        weak var host: AnyObject?
        weak var history: AnyObject?
    }

    private var anchors: [ObjectIdentifier: Anchor] = [:]

    package init() {}

    package func anchor(_ history: AnyObject, at host: AnyObject) {
        anchors = anchors.filter { $0.value.host != nil && $0.value.history != nil }
        anchors[ObjectIdentifier(host)] = Anchor(host: host, history: history)
    }

    package func history<Host, History>(of host: Host, parent: (Host) -> Host?, owner: (Host) -> History?,
                                        isScrollBoundary: (Host) -> Bool, fallback: (Host) -> History?) -> History? {
        func anchored(at host: Host) -> History? {
            let object = host as AnyObject
            guard let anchor = anchors[ObjectIdentifier(object)], anchor.host === object else { return nil }
            return anchor.history as? History
        }
        if let history = anchored(at: host) { return history }
        var ancestor = parent(host)
        while let current = ancestor {
            if let history = owner(current) ?? anchored(at: current) { return history }
            if isScrollBoundary(current) { break }
            ancestor = parent(current)
        }
        return fallback(host)
    }
}

package enum HTMLTwidgetFeedWindow {
    package struct Rect {
        private let x, y, width, height: Double

        package init(x: Double, y: Double, width: Double, height: Double) {
            (self.x, self.y, self.width, self.height) = (x, y, width, height)
        }

        package var isEmpty: Bool { x == .infinity || y == .infinity || width == 0 || height == 0 }
        fileprivate var minY: Double { y + min(height, 0) }
        fileprivate var maxY: Double { y + max(height, 0) }
    }

    package static func rows(in rect: Rect, viewport: Rect, count: Int, visibleRows: (Double) -> NSRange) -> Range<Int> {
        guard count > 0 else { return 0..<0 }
        let inset = max(0, viewport.minY - rect.minY, rect.maxY - viewport.maxY)
        let range = visibleRows(inset)
        guard range.location != NSNotFound, range.location < count, range.length > 0 else { return 0..<0 }
        let start = max(0, range.location)
        let sum = range.location.addingReportingOverflow(range.length)
        let end = sum.overflow ? count : min(count, sum.partialValue)
        return start..<max(start, end)
    }
}
