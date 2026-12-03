import Cocoa

struct ChatRowGeometry {
    static var adminBadgePadding: NSEdgeInsets {
        let metrics = ChatHistoryMetrics.current
        return NSEdgeInsets(top: metrics.adminBadgeInset, left: metrics.adminBadgeInset, bottom: metrics.adminBadgeInset, right: metrics.adminBadgeTrailingInset)
    }

    static func listAdminBadgeSpacing(statusWidth: CGFloat) -> CGFloat {
        let metrics = ChatHistoryMetrics.current
        return metrics.plainAdminBadgeGap + max(0, statusWidth - metrics.plainAdminBadgeStatusOverlap)
    }

    struct Bubble {
        let rowWidth: CGFloat
        let layoutFrame: NSRect
        let leftInset: CGFloat
        let isIncoming: Bool
        let isCenteredThread: Bool
    }

    struct Content {
        let offset: NSPoint
        let size: NSSize
        let bubbleFrame: NSRect
        let isBubbled: Bool
        let isIncoming: Bool
        let bubbleInset: CGFloat
        let additionInset: CGFloat
    }

    struct Timestamp {
        var rowWidth: CGFloat = 0
        var size: NSSize = .zero
        var rightInset: CGFloat = 0
        var topOffset: CGFloat = 0
        var bubbleFrame: NSRect = .zero
        var contentFrame: NSRect = .zero
        var isBubbled = false
        var hasBubble = false
        var isIncoming = false
        var bubbleInset: CGFloat = 0
        var additionInset: CGFloat = 0
        var isOverlay = false
        var isVideoMessage = false
        var canTranscribeVideo = false
        var containsBigEmoji = false
        var actionButtonHeight: CGFloat?
        var commentsHeight: CGFloat = 0
    }

    @inline(__always) static func bubbleFrame(_ input: Bubble) -> NSRect {
        var frame = NSRect(x: input.isIncoming ? input.layoutFrame.minX : input.rowWidth - input.layoutFrame.width - input.leftInset, y: input.layoutFrame.minY, width: input.layoutFrame.width, height: input.layoutFrame.height)
        if input.isCenteredThread {
            frame.origin.x = round((input.rowWidth - (frame.width + ChatHistoryMetrics.current.centeredThreadTailInset)) / 2)
        }
        return frame
    }

    @inline(__always) static func contentFrame(_ input: Content) -> NSRect {
        var frame = NSRect(origin: input.offset, size: input.size)
        if input.isBubbled {
            frame.origin.x = input.bubbleFrame.minX + input.bubbleInset
            if input.isIncoming { frame.origin.x += input.additionInset }
        }
        return frame
    }

    @inline(__always) static func timestampFrame(_ input: Timestamp) -> NSRect {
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
