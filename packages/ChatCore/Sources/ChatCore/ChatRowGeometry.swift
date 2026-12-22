import Foundation; import PlatformServices

public struct ChatRowGeometry {
    public static var adminBadgePadding: PlatformEdgeInsets {
        let metrics = ChatHistoryMetrics.current
        return PlatformEdgeInsets(top: metrics.adminBadgeInset, left: metrics.adminBadgeInset, bottom: metrics.adminBadgeInset, right: metrics.adminBadgeTrailingInset)
    }

    public static func listAdminBadgeSpacing(statusWidth: CGFloat) -> CGFloat {
        let metrics = ChatHistoryMetrics.current
        return metrics.plainAdminBadgeGap + max(0, statusWidth - metrics.plainAdminBadgeStatusOverlap)
    }

    public struct Bubble {
        public let rowWidth: CGFloat
        public let layoutFrame: NSRect
        public let leftInset: CGFloat
        public let isIncoming: Bool
        public let isCenteredThread: Bool

        public init(rowWidth: CGFloat, layoutFrame: NSRect, leftInset: CGFloat, isIncoming: Bool, isCenteredThread: Bool) {
            self.rowWidth = rowWidth
            self.layoutFrame = layoutFrame
            self.leftInset = leftInset
            self.isIncoming = isIncoming
            self.isCenteredThread = isCenteredThread
        }
    }

    public struct Content {
        public let offset: NSPoint
        public let size: NSSize
        public let bubbleFrame: NSRect
        public let isBubbled: Bool
        public let isIncoming: Bool
        public let bubbleInset: CGFloat
        public let additionInset: CGFloat

        public init(offset: NSPoint, size: NSSize, bubbleFrame: NSRect, isBubbled: Bool, isIncoming: Bool, bubbleInset: CGFloat, additionInset: CGFloat) {
            self.offset = offset
            self.size = size
            self.bubbleFrame = bubbleFrame
            self.isBubbled = isBubbled
            self.isIncoming = isIncoming
            self.bubbleInset = bubbleInset
            self.additionInset = additionInset
        }
    }

    public struct Timestamp {
        public var rowWidth: CGFloat = 0
        public var size: NSSize = .zero
        public var rightInset: CGFloat = 0
        public var topOffset: CGFloat = 0
        public var bubbleFrame: NSRect = .zero
        public var contentFrame: NSRect = .zero
        public var isBubbled = false
        public var hasBubble = false
        public var isIncoming = false
        public var bubbleInset: CGFloat = 0
        public var additionInset: CGFloat = 0
        public var isOverlay = false
        public var isVideoMessage = false
        public var canTranscribeVideo = false
        public var containsBigEmoji = false
        public var actionButtonHeight: CGFloat?
        public var commentsHeight: CGFloat = 0

        public init(rowWidth: CGFloat = 0, size: NSSize = .zero, rightInset: CGFloat = 0, topOffset: CGFloat = 0, bubbleFrame: NSRect = .zero, contentFrame: NSRect = .zero, isBubbled: Bool = false, hasBubble: Bool = false, isIncoming: Bool = false, bubbleInset: CGFloat = 0, additionInset: CGFloat = 0, isOverlay: Bool = false, isVideoMessage: Bool = false, canTranscribeVideo: Bool = false, containsBigEmoji: Bool = false, actionButtonHeight: CGFloat? = nil, commentsHeight: CGFloat = 0) {
            self.rowWidth = rowWidth
            self.size = size
            self.rightInset = rightInset
            self.topOffset = topOffset
            self.bubbleFrame = bubbleFrame
            self.contentFrame = contentFrame
            self.isBubbled = isBubbled
            self.hasBubble = hasBubble
            self.isIncoming = isIncoming
            self.bubbleInset = bubbleInset
            self.additionInset = additionInset
            self.isOverlay = isOverlay
            self.isVideoMessage = isVideoMessage
            self.canTranscribeVideo = canTranscribeVideo
            self.containsBigEmoji = containsBigEmoji
            self.actionButtonHeight = actionButtonHeight
            self.commentsHeight = commentsHeight
        }
    }

    @inline(__always) public static func bubbleFrame(_ input: Bubble) -> NSRect {
        var frame = NSRect(x: input.isIncoming ? input.layoutFrame.minX : input.rowWidth - input.layoutFrame.width - input.leftInset, y: input.layoutFrame.minY, width: input.layoutFrame.width, height: input.layoutFrame.height)
        if input.isCenteredThread {
            frame.origin.x = round((input.rowWidth - (frame.width + ChatHistoryMetrics.current.centeredThreadTailInset)) / 2)
        }
        return frame
    }

    @inline(__always) public static func contentFrame(_ input: Content) -> NSRect {
        var frame = NSRect(origin: input.offset, size: input.size)
        if input.isBubbled {
            frame.origin.x = input.bubbleFrame.minX + input.bubbleInset
            if input.isIncoming { frame.origin.x += input.additionInset }
        }
        return frame
    }

    @inline(__always) public static func timestampFrame(_ input: Timestamp) -> NSRect {
        var frame = NSRect(x: input.rowWidth - input.size.width - input.rightInset, y: input.topOffset, width: input.size.width, height: input.size.height)
        if input.isBubbled {
            let metrics = ChatHistoryMetrics.current
            frame.origin = NSPoint(x: (input.hasBubble ? input.bubbleFrame.maxX : input.contentFrame.maxX) - input.size.width - input.bubbleInset - (input.isIncoming ? 0 : input.additionInset), y: input.bubbleFrame.maxY - input.size.height - metrics.timestampBottomInset - (input.isOverlay && !input.hasBubble ? metrics.timestampBareOverlayInset : 0))
            if input.isOverlay {
                if input.isVideoMessage {
                    frame.origin.y = input.contentFrame.maxY - frame.height - metrics.timestampVideoBottomInset
                } else {
                    frame.origin.x += metrics.timestampOverlayTrailingOffset
                    frame.origin.y -= metrics.timestampOverlayBottomOffset
                    frame.origin.x = max(metrics.timestampOverlayMinimumX, frame.origin.x)
                }
            }
            if input.isVideoMessage {
                if input.canTranscribeVideo && input.isIncoming {
                    frame.origin.x = input.contentFrame.maxX + metrics.timestampTranscriptionGap
                } else {
                    frame.origin.x = input.isIncoming ? input.contentFrame.maxX - metrics.timestampIncomingVideoTrailingInset : input.contentFrame.maxX - input.size.width
                }
                frame.origin.y += metrics.timestampVideoBottomInset
            }
            if input.containsBigEmoji {
                frame.origin.y = input.bubbleFrame.maxY - input.size.height
            } else if let height = input.actionButtonHeight {
                frame.origin.y = input.bubbleFrame.maxY - input.size.height - height - metrics.timestampBottomInset
            }
            frame.origin.y -= input.commentsHeight
        }
        return frame
    }
}
