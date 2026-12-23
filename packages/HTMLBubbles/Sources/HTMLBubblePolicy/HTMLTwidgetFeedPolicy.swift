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
    package static func slotRect(_ rect: CGRect) -> CGRect? {
        guard rect.size.width != 0, rect.size.height != 0,
              rect.origin.x != .infinity, rect.origin.y != .infinity else { return nil }
        return rect
    }

    package static func rows(in rect: CGRect, viewport: CGRect, count: Int, visibleRows: (CGFloat) -> NSRange) -> Range<Int> {
        guard count > 0 else { return 0..<0 }
        func minY(_ rect: CGRect) -> CGFloat { rect.origin.y + min(rect.size.height, 0) }
        func maxY(_ rect: CGRect) -> CGFloat { rect.origin.y + max(rect.size.height, 0) }
        let inset = max(0, minY(viewport) - minY(rect), maxY(rect) - maxY(viewport))
        let range = visibleRows(inset)
        guard range.location != NSNotFound, range.location < count, range.length > 0 else { return 0..<0 }
        let start = max(0, range.location)
        let sum = range.location.addingReportingOverflow(range.length)
        let end = sum.overflow ? count : min(count, sum.partialValue)
        return start..<max(start, end)
    }
}
