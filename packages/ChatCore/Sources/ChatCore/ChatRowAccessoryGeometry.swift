import Foundation

extension ChatRowGeometry {
    public struct ForwardName {
        public let inset: NSPoint
        public let bubbleFrame: NSRect
        public let contentFrame: NSRect
        public let isBubbled: Bool
        public let hasBubble: Bool
        public let isIncoming: Bool
        public let bubbleInset: CGFloat
        public let additionInset: CGFloat
        public let accessoryWidth: CGFloat?
        public let hasAuthor: Bool

        public init(inset: NSPoint, bubbleFrame: NSRect, contentFrame: NSRect, isBubbled: Bool, hasBubble: Bool, isIncoming: Bool, bubbleInset: CGFloat, additionInset: CGFloat, accessoryWidth: CGFloat?, hasAuthor: Bool) {
            self.inset = inset
            self.bubbleFrame = bubbleFrame
            self.contentFrame = contentFrame
            self.isBubbled = isBubbled
            self.hasBubble = hasBubble
            self.isIncoming = isIncoming
            self.bubbleInset = bubbleInset
            self.additionInset = additionInset
            self.accessoryWidth = accessoryWidth
            self.hasAuthor = hasAuthor
        }
    }

    public enum ForwardLineKind: Equatable { case short, full, inside, bottom }

    @inline(__always) public static func forwardNamePoint(_ input: ForwardName) -> NSPoint {
        var point = input.inset
        if input.isBubbled && input.hasBubble {
            point.x = input.bubbleFrame.minX + (input.isIncoming ? input.bubbleInset + input.additionInset : input.bubbleInset)
        } else if input.isBubbled, let width = input.accessoryWidth {
            point.x = input.isIncoming ? input.contentFrame.maxX : input.contentFrame.minX - width
            point.y += 2
        }
        if !input.hasAuthor { point.y -= 3 }
        return point
    }

    @inline(__always) public static func avatarFrame(leftInset: CGFloat, rowHeight: CGFloat, isBubbled: Bool) -> NSRect {
        let metrics = ChatHistoryMetrics.current
        let size = metrics.avatarSize
        return NSRect(x: leftInset + metrics.avatarShift, y: isBubbled ? rowHeight - size : 6, width: size, height: size)
    }

    @inline(__always) public static func captionFrame(contentFrame: NSRect, size: NSSize, offset: CGFloat, invertedOffset: CGFloat, contentInset: CGFloat, innerInset: CGFloat, elementsInset: CGFloat, invertMedia: Bool, isBubbled: Bool) -> NSRect {
        var frame = contentFrame
        if invertMedia {
            frame.origin.y -= frame.height
            frame.origin.y -= invertedOffset
            if !isBubbled { frame.origin.y -= contentInset / 2 }
        } else {
            frame.origin.y += offset + innerInset
        }
        return NSRect(x: frame.minX + elementsInset, y: frame.maxY, width: size.width, height: size.height)
    }

    @inline(__always) public static func forwardHeaderFrame(leftInset: CGFloat, top: CGFloat, size: NSSize?) -> NSRect {
        guard let size else { return .zero }
        return NSRect(x: leftInset, y: top, width: size.width, height: size.height)
    }

    @inline(__always) public static func forwardLineFrame(kind: ForwardLineKind?, rowHeight: CGFloat, leftInset: CGFloat, nameTop: CGFloat, topOffset: CGFloat, isBubbled: Bool) -> NSRect {
        guard let kind, !isBubbled else { return .zero }
        switch kind {
        case .short: return NSRect(x: leftInset, y: nameTop, width: 2, height: rowHeight - nameTop - topOffset)
        case .full: return NSRect(x: leftInset, y: nameTop, width: 2, height: rowHeight - nameTop)
        case .inside: return NSRect(x: leftInset, y: 0, width: 2, height: rowHeight)
        case .bottom: return NSRect(x: leftInset, y: 0, width: 2, height: rowHeight - topOffset)
        }
    }
}
