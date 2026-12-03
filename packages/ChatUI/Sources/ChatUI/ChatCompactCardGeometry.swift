import Cocoa

struct ChatCompactCardGeometry: Equatable {
    let rowWidth: CGFloat
    let blockWidth: CGFloat
    let contentSize: CGSize
    let rightFrames: ChatCompactRowGeometry.RightFrames?
    let rightSize: CGSize
    let height: CGFloat
    let bubbleFrame: CGRect
    let contentFrame: CGRect
    let stampFrame: CGRect
    let drawable: Bool

    typealias Row = ChatCompactRowGeometry

    static let emptyCaptionHeight: CGFloat = ChatHistoryMetrics.defaultContentInnerInset

    struct Chrome: Equatable {
        var avatarInset: CGFloat = 0
        var headerHeight: CGFloat = 0
        var nameWidth: CGFloat = 0
        var sideButtons: Int = 0
        var rightLead: CGFloat = 0
        var forwardInset: CGFloat = 0
        var forwardTrailingInset: CGFloat = 0
        var forwardWidth: CGFloat = 0
        var bottomHeight: CGFloat = 0
        var commentsWidth: CGFloat = 0
        var commentsHeight: CGFloat = 0

        static let none = Chrome()
    }

    static func blockWidth(rowWidth: CGFloat, chrome: Chrome = .none) -> CGFloat {
        Row.blockWidth(rowWidth: rowWidth - chrome.avatarInset - chrome.forwardInset, sideButtons: chrome.sideButtons) - chrome.forwardTrailingInset
    }

    static func fallback(rowWidth: CGFloat, height: CGFloat) -> Self {
        Self(rowWidth: rowWidth, blockWidth: blockWidth(rowWidth: rowWidth), contentSize: .zero, rightFrames: nil, rightSize: .zero, height: height,
             bubbleFrame: .zero, contentFrame: .zero, stampFrame: .zero, drawable: false)
    }

    init(rowWidth: CGFloat, blockWidth: CGFloat, contentSize: CGSize, rightFrames: Row.RightFrames?, rightSize: CGSize, height: CGFloat,
         bubbleFrame: CGRect, contentFrame: CGRect, stampFrame: CGRect, drawable: Bool) {
        self.rowWidth = rowWidth
        self.blockWidth = blockWidth
        self.contentSize = contentSize
        self.rightFrames = rightFrames
        self.rightSize = rightSize
        self.height = height
        self.bubbleFrame = bubbleFrame
        self.contentFrame = contentFrame
        self.stampFrame = stampFrame
        self.drawable = drawable
    }

    static func right(_ right: Row.Right, isIncoming: Bool, chrome: Chrome) -> (frames: Row.RightFrames, size: CGSize) {
        let frames = Row.rightFrames(right, isIncoming: isIncoming, leading: chrome.rightLead)
        return (frames, CGSize(width: frames.width, height: Row.rightHeight))
    }

    init(rowWidth: CGFloat, isIncoming: Bool, chrome: Chrome, content: CGSize, right: Row.Right, captionHeight: CGFloat,
         reply: ChatCompactReply? = nil, reactions: ChatReactionsLayout? = nil, reactionsWidth: CGFloat? = nil, forceRightLine: (CGSize, CGSize) -> Bool) {
        let (frames, rightSize) = Self.right(right, isIncoming: isIncoming, chrome: chrome)
        var contentSize = content
        if contentSize.width < rightSize.width {
            contentSize.width = rightSize.width
        }
        let baseWidth = max(8 + Row.innerInset, contentSize.width + Row.innerInset, max(chrome.nameWidth, chrome.forwardWidth) + Row.innerInset)
        reply?.measureBubble(blockWidth: Self.blockWidth(rowWidth: rowWidth, chrome: chrome), fillWidth: baseWidth - Row.innerInset)
        let contentTop = Row.topOffset + chrome.headerHeight + (reply?.contentInset ?? 0)
        var height = contentSize.height + Row.topOffset + contentTop + captionHeight
        var width = contentSize.width + Row.innerInset
        if let reactions {
            let blockWidth = Self.blockWidth(rowWidth: rowWidth, chrome: chrome)
            reactions.measure(for: reactionsWidth ?? blockWidth)
            let last = reactions.lastLineSize.width
            let below: Bool
            if reactions.oneLine {
                below = Row.leftInset + chrome.avatarInset + chrome.forwardInset + last + rightSize.width + Row.dateGap > blockWidth
            } else {
                below = max(contentSize.width, max(chrome.forwardWidth, chrome.nameWidth - 8)) < last + rightSize.width + Row.dateGap
            }
            if below {
                height += rightSize.height
            } else if rightSize.width > 0, reactions.oneLine {
                width = max(contentSize.width, last)
                if width + rightSize.width < blockWidth {
                    width += last + rightSize.width > contentSize.width ? rightSize.width + Row.dateGap + Row.bubbleInset * 2 : Row.innerInset
                } else {
                    width += max(0, last + rightSize.width + Row.dateGap - width) + Row.innerInset
                }
            }
            width = max(width, reactions.size.width + Row.innerInset)
            height += Row.reactionsInset + reactions.size.height
        } else if forceRightLine(contentSize, rightSize) {
            height += rightSize.height
        }
        width = max(8 + Row.innerInset, width, max(chrome.nameWidth, chrome.forwardWidth) + Row.innerInset, (reply?.model.size.width ?? 0) + Row.innerInset, chrome.commentsWidth)
        self.init(rowWidth: rowWidth, isIncoming: isIncoming, chrome: chrome, contentSize: contentSize, frames: frames, rightSize: rightSize,
                  height: height, width: width, contentY: contentTop, reply: reply)
    }

    init(rowWidth: CGFloat, isIncoming: Bool, chrome: Chrome, contentSize: CGSize, frames: Row.RightFrames, rightSize: CGSize, height base: CGFloat,
         width: CGFloat, contentY: CGFloat, reply: ChatCompactReply? = nil, replyElementsInset: CGFloat = 0) {
        let blockWidth = Self.blockWidth(rowWidth: rowWidth, chrome: chrome)
        let height = max(rightSize.height + 8, base) + chrome.commentsHeight + chrome.bottomHeight
        let leftInset = Row.leftInset + chrome.avatarInset

        let layout = CGRect(x: leftInset, y: 2, width: width, height: height - 4 - chrome.bottomHeight)
        let bubble = ChatRowGeometry.bubbleFrame(.init(rowWidth: rowWidth, layoutFrame: layout, leftInset: isIncoming ? 0 : Row.leftInset,
                                                      isIncoming: isIncoming, isCenteredThread: false))
        let contentFrame = ChatRowGeometry.contentFrame(.init(offset: CGPoint(x: leftInset, y: contentY), size: contentSize, bubbleFrame: bubble,
                                                              isBubbled: true, isIncoming: isIncoming, bubbleInset: Row.bubbleInset, additionInset: Row.additionInset))
        var stamp = ChatRowGeometry.Timestamp()
        stamp.rowWidth = rowWidth
        stamp.size = rightSize
        stamp.rightInset = Row.rightInset
        stamp.topOffset = Row.topOffset
        stamp.bubbleFrame = bubble
        stamp.contentFrame = contentFrame
        stamp.isBubbled = true
        stamp.hasBubble = true
        stamp.isIncoming = isIncoming
        stamp.bubbleInset = Row.bubbleInset
        stamp.additionInset = Row.additionInset
        stamp.commentsHeight = chrome.commentsHeight

        reply?.place(content: contentFrame, incoming: isIncoming, bubbled: true, headerHeight: chrome.headerHeight, top: Row.topOffset, elementsInset: replyElementsInset)

        self.init(rowWidth: rowWidth, blockWidth: blockWidth, contentSize: contentSize, rightFrames: frames, rightSize: rightSize, height: height,
                  bubbleFrame: bubble, contentFrame: contentFrame, stampFrame: ChatRowGeometry.timestampFrame(stamp), drawable: true)
    }

    static func invoice(_ card: ChatCompactInvoiceCard, rowWidth: CGFloat, isIncoming: Bool, chrome: Chrome, right: Row.Right, reply: ChatCompactReply? = nil) -> Self? {
        let (frames, rightSize) = Self.right(right, isIncoming: isIncoming, chrome: chrome)
        let fullFilled = card.arguments != nil
        let topOffset = card.topOffset
        let inner = ChatHistoryMetrics.defaultContentInnerInset
        let content = card.contentSize
        var width: CGFloat
        if fullFilled {
            width = content.width + Row.additionInset + ChatCompactInvoiceCard.mediaBubbleCornerInset * 2
        } else {
            width = max(content.width + Row.innerInset, chrome.nameWidth + Row.innerInset)
        }
        if let reply {
            reply.measureBubble(blockWidth: Self.blockWidth(rowWidth: rowWidth, chrome: chrome), fillWidth: width - Row.innerInset)
            width = max(width, reply.model.size.width + Row.innerInset)
        }
        var contentY = topOffset + chrome.headerHeight + (reply?.contentInset ?? 0)
        if !fullFilled {
            contentY += inner + 2
        }
        if chrome.headerHeight == 0, reply == nil {
            contentY -= inner + ChatCompactInvoiceCard.mediaBubbleCornerInset * 2 - (fullFilled ? 1 : 0)
        }
        let realWidth = fullFilled ? content.width - Row.bubbleInset * 2 : content.width
        var height = content.height + contentY + topOffset
        if card.lastLineWidth > realWidth - (rightSize.width + Row.dateGap) {
            height += rightSize.height
        }
        return Self(rowWidth: rowWidth, isIncoming: isIncoming, chrome: chrome, contentSize: content, frames: frames, rightSize: rightSize,
                    height: height, width: width, contentY: contentY, reply: reply, replyElementsInset: fullFilled ? Row.bubbleInset : 0)
    }

    static func list(rowWidth: CGFloat, chrome: ChatCompactChrome.List, header: ChatCompactChrome.List.Header?,
                     contentSize: CGSize, captionHeight: CGFloat, markupHeight: CGFloat) -> Self {
        let content = chrome.contentFrame(size: contentSize, header: header)
        return Self(rowWidth: rowWidth, blockWidth: chrome.blockWidth(rowWidth), contentSize: contentSize,
                    rightFrames: chrome.right, rightSize: chrome.rightSize,
                    height: chrome.height(content: content, extra: captionHeight + markupHeight),
                    bubbleFrame: .zero, contentFrame: content, stampFrame: chrome.stamp(width: rowWidth), drawable: true)
    }

    static func contact(_ card: ChatCompactContactCard, rowWidth: CGFloat, isIncoming: Bool, chrome: Chrome, right: Row.Right, reply: ChatCompactReply? = nil, reactions: ChatReactionsLayout? = nil) -> Self? {
        let content = card.contentSize
        return Self(rowWidth: rowWidth, isIncoming: isIncoming, chrome: chrome, content: content, right: right, captionHeight: emptyCaptionHeight, reply: reply, reactions: reactions) { content, right in
            card.phone != nil && card.phoneWidth + 50 > content.width - (right.width + Row.dateGap)
        }
    }

    static func call(_ card: ChatCompactCallCard, rowWidth: CGFloat, isIncoming: Bool, chrome: Chrome, right: Row.Right, reply: ChatCompactReply? = nil, reactions: ChatReactionsLayout? = nil) -> Self? {
        let blockWidth = blockWidth(rowWidth: rowWidth, chrome: chrome)
        guard var content = card.contentSize(blockWidth: blockWidth) else { return nil }
        let stamp = Row.rightFrames(right, isIncoming: isIncoming, leading: chrome.rightLead).width
        let inline = ChatCompactCallCard.textX + card.subtitleWidth + Row.dateGap + stamp
        if inline <= blockWidth {
            content.width = max(content.width, inline)
        }
        return Self(rowWidth: rowWidth, isIncoming: isIncoming, chrome: chrome, content: content, right: right, captionHeight: 0, reply: reply, reactions: reactions) { content, right in
            card.subtitleWidth + ChatCompactCallCard.textX > content.width - (right.width + Row.dateGap)
        }
    }

    static func todo(_ card: ChatCompactTodoCard, rowWidth: CGFloat, isIncoming: Bool, chrome: Chrome, right: Row.Right, reply: ChatCompactReply? = nil, reactions: ChatReactionsLayout? = nil) -> Self? {
        Self(rowWidth: rowWidth, isIncoming: isIncoming, chrome: chrome, content: card.contentSize, right: right, captionHeight: 0, reply: reply, reactions: reactions) { content, right in
            card.forceRightLine(content, right: right)
        }
    }

    static func giveaway(_ card: ChatCompactGiveawayCard, rowWidth: CGFloat, isIncoming: Bool, chrome: Chrome, right: Row.Right,
                        reply: ChatCompactReply? = nil, reactions: ChatReactionsLayout? = nil) -> Self? {
        Self(rowWidth: rowWidth, isIncoming: isIncoming, chrome: chrome, content: card.contentSize, right: right, captionHeight: 0, reply: reply, reactions: reactions,
             reactionsWidth: card.contentSize.width) { _, _ in true }
    }

    static func poll(_ card: ChatCompactPollCard, rowWidth: CGFloat, isIncoming: Bool, chrome: Chrome, right: Row.Right, reply: ChatCompactReply? = nil, reactions: ChatReactionsLayout? = nil) -> Self? {
        Self(rowWidth: rowWidth, isIncoming: isIncoming, chrome: chrome, content: card.contentSize, right: right, captionHeight: 0, reply: reply, reactions: reactions) { content, right in
            card.forceRightLine(content, right: right)
        }
    }
}
