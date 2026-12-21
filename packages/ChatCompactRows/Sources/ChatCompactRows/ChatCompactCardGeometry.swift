import Foundation
import LoomCore
import ChatCore

public struct ChatCompactCardGeometry: Equatable {
    public let rowWidth: CGFloat
    public let blockWidth: CGFloat
    public let contentSize: CGSize
    public let rightFrames: ChatCompactRowGeometry.RightFrames?
    public let rightSize: CGSize
    public let height: CGFloat
    public let bubbleFrame: CGRect
    public let contentFrame: CGRect
    public let stampFrame: CGRect
    public let drawable: Bool
    public var leading = false

    public typealias Row = ChatCompactRowGeometry

    public static let emptyCaptionHeight: CGFloat = ChatHistoryMetrics.defaultContentInnerInset

    public typealias Chrome = ChatCompactRowGeometry.Chrome
}

extension ChatCompactCardGeometry {
    public static func blockWidth(rowWidth: CGFloat, chrome: Chrome = .none) -> CGFloat {
        Row.blockWidth(rowWidth: rowWidth - chrome.avatarInset - chrome.forwardInset, sideButtons: chrome.sideButtons) - chrome.forwardTrailingInset
    }

    public static func fallback(rowWidth: CGFloat, height: CGFloat) -> Self {
        Self(rowWidth: rowWidth, blockWidth: blockWidth(rowWidth: rowWidth), contentSize: .zero, rightFrames: nil, rightSize: .zero, height: height,
             bubbleFrame: .zero, contentFrame: .zero, stampFrame: .zero, drawable: false)
    }

    public func placed(rowWidth: CGFloat, blockWidth: CGFloat, bubbleFrame: CGRect? = nil,
                       contentFrame: CGRect? = nil, stampFrame: CGRect) -> Self {
        Self(rowWidth: rowWidth, blockWidth: blockWidth, contentSize: contentSize, rightFrames: rightFrames, rightSize: rightSize,
             height: height, bubbleFrame: bubbleFrame ?? self.bubbleFrame, contentFrame: contentFrame ?? self.contentFrame,
             stampFrame: stampFrame, drawable: drawable, leading: leading)
    }

    public static func right(_ right: Row.Right, isIncoming: Bool, chrome: Chrome) -> (frames: Row.RightFrames, size: CGSize) {
        let frames = Row.rightFrames(right, isIncoming: isIncoming, leading: chrome.rightLead)
        return (frames, CGSize(width: frames.width, height: Row.rightHeight))
    }

    static let document = ChatPresentationDocument("chat.card.layout", bundle: .module)

    static func plan(row: CGFloat, incoming: Bool, chrome: Chrome, size: CGSize, stamp: CGSize, reply: ChatCompactReply? = nil,
                     reactions: ChatReactionsLayout? = nil, block: CGFloat = 0, line: (width: CGFloat, single: Bool)? = nil,
                     available: CGFloat = 0, details: LoomRecord) -> LoomRecord? {
        var facts = details
        facts["m"] = ChatHistoryMetrics.current.mediaLayout
        facts["row"] = .double(row)
        facts["incoming"] = .bool(incoming)
        facts["size"] = ChatHistoryStatus.size(size)
        facts["stamp"] = ChatHistoryStatus.size(stamp)
        facts["avatar"] = .double(chrome.avatarInset)
        facts["wide"] = .double(chrome.wideAvatarInset)
        facts["centered"] = .bool(chrome.centeredThread)
        facts["header"] = .double(chrome.headerHeight)
        facts["name"] = .double(chrome.nameWidth)
        facts["forward"] = .double(chrome.forwardWidth)
        facts["bottom"] = .double(chrome.bottomHeight)
        facts["comments"] = [.double(chrome.commentsWidth), .double(chrome.commentsHeight)]
        facts["reply"] = reply.map { .double($0.contentInset) } ?? .null
        facts["replyWidth"] = .double(Double(reply?.model.size.width ?? 0))
        if let line {
            facts["line"] = ["width": .double(line.width), "single": .bool(line.single), "inset": 0, "block": .double(available)]
        }
        if let reactions {
            facts["chips"] = ["reaction": true, "width": .double(reactions.lastLineSize.width), "single": .bool(reactions.oneLine),
                              "size": ChatHistoryStatus.size(reactions.size), "inset": .double(chrome.forwardInset), "block": .double(block)]
        }
        guard case let .record(plan)? = document.value(details["music"] == nil ? "layout" : "music", [.record(facts)], slot: "plan") else { return nil }
        return plan
    }

    static func bubbleStampFrame(rowWidth: CGFloat, size: CGSize, bubble: CGRect, content: CGRect, isIncoming: Bool, commentsHeight: CGFloat = 0) -> CGRect {
        ChatRowGeometry.timestampFrame(.init(rowWidth: rowWidth, size: size, rightInset: Row.rightInset, topOffset: Row.topOffset,
                                            bubbleFrame: bubble, contentFrame: content, isBubbled: true, hasBubble: true,
                                            isIncoming: isIncoming, bubbleInset: Row.bubbleInset, additionInset: Row.additionInset, commentsHeight: commentsHeight))
    }

    public init(rowWidth: CGFloat, isIncoming: Bool, chrome: Chrome, content: CGSize, right: Row.Right, captionHeight: CGFloat,
         reply: ChatCompactReply? = nil, reactions: ChatReactionsLayout? = nil, reactionsWidth: CGFloat? = nil, forceRightLine: (CGSize, CGSize) -> Bool) {
        let (frames, rightSize) = Self.right(right, isIncoming: isIncoming, chrome: chrome)
        let size = CGSize(width: max(content.width, rightSize.width), height: content.height)
        let block = Self.blockWidth(rowWidth: rowWidth, chrome: chrome)
        reply?.measureBubble(blockWidth: block, fillWidth: max(8, size.width, chrome.nameWidth, chrome.forwardWidth))
        reactions?.measure(for: reactionsWidth ?? block)
        self.init(row: rowWidth, incoming: isIncoming, chrome: chrome, size: size, frames: frames, stamp: rightSize, reply: reply, reactions: reactions,
                  details: ["captionHeight": .double(captionHeight), "below": .bool(reactions == nil && forceRightLine(size, rightSize))])
    }

    private init(row: CGFloat, incoming: Bool, chrome: Chrome, size: CGSize, frames: Row.RightFrames, stamp: CGSize,
                 reply: ChatCompactReply?, reactions: ChatReactionsLayout? = nil, elementsInset: CGFloat = 0, details: LoomRecord) {
        let block = Self.blockWidth(rowWidth: row, chrome: chrome)
        guard let plan = Self.plan(row: row, incoming: incoming, chrome: chrome, size: size, stamp: stamp, reply: reply,
                                   reactions: reactions, block: block, details: details),
              let bubble = ChatHistoryStatus.rect(plan["bubble"]), let content = ChatHistoryStatus.rect(plan["content"]),
              let time = ChatHistoryStatus.rect(plan["stamp"]), let height = plan["height"]?.asFiniteDouble else {
            self = .fallback(rowWidth: row, height: size.height)
            return
        }
        let side = plan["leading"]?.isTruthy == true
        reply?.place(content: content, incoming: side, bubbled: true, headerHeight: chrome.headerHeight, top: Row.topOffset, elementsInset: elementsInset)
        self.init(rowWidth: row, blockWidth: block, contentSize: size, rightFrames: frames, rightSize: stamp, height: height,
                  bubbleFrame: bubble, contentFrame: content, stampFrame: time, drawable: true, leading: side)
    }

    public static func invoice(_ card: ChatCompactInvoiceCard, rowWidth: CGFloat, isIncoming: Bool, chrome: Chrome, right: Row.Right, reply: ChatCompactReply? = nil) -> Self? {
        let (frames, stamp) = Self.right(right, isIncoming: isIncoming, chrome: chrome)
        let photo = card.arguments != nil
        let fill = photo ? card.contentSize.width + 2 * (ChatCompactInvoiceCard.mediaBubbleCornerInset - Row.bubbleInset) : max(card.contentSize.width, chrome.nameWidth)
        reply?.measureBubble(blockWidth: blockWidth(rowWidth: rowWidth, chrome: chrome), fillWidth: fill)
        return Self(row: rowWidth, incoming: isIncoming, chrome: chrome, size: card.contentSize, frames: frames, stamp: stamp, reply: reply, elementsInset: photo ? Row.bubbleInset : 0,
                    details: ["photo": .bool(photo), "last": .double(card.lastLineWidth), "top": .double(card.topOffset)])
    }

    public static func list(rowWidth: CGFloat, chrome: ChatCompactChrome.List, header: ChatCompactChrome.List.Header?,
                     contentSize: CGSize, captionHeight: CGFloat, markupHeight: CGFloat) -> Self {
        let content = chrome.contentFrame(size: contentSize, header: header)
        return Self(rowWidth: rowWidth, blockWidth: chrome.blockWidth(rowWidth), contentSize: contentSize,
                    rightFrames: chrome.right, rightSize: chrome.rightSize,
                    height: chrome.height(content: content, extra: captionHeight + markupHeight),
                    bubbleFrame: .zero, contentFrame: content, stampFrame: chrome.stamp(width: rowWidth), drawable: true)
    }

    public static func contact(_ card: ChatCompactContactCard, rowWidth: CGFloat, isIncoming: Bool, chrome: Chrome, right: Row.Right, reply: ChatCompactReply? = nil, reactions: ChatReactionsLayout? = nil) -> Self? {
        let content = card.contentSize
        return Self(rowWidth: rowWidth, isIncoming: isIncoming, chrome: chrome, content: content, right: right, captionHeight: emptyCaptionHeight, reply: reply, reactions: reactions) { content, right in
            card.phone != nil && card.phoneWidth + 50 > content.width - (right.width + Row.dateGap)
        }
    }

    public static func call(_ card: ChatCompactCallCard, rowWidth: CGFloat, isIncoming: Bool, chrome: Chrome, right: Row.Right, reply: ChatCompactReply? = nil, reactions: ChatReactionsLayout? = nil) -> Self? {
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

    public static func todo(_ card: ChatCompactTodoCard, rowWidth: CGFloat, isIncoming: Bool, chrome: Chrome, right: Row.Right, reply: ChatCompactReply? = nil, reactions: ChatReactionsLayout? = nil) -> Self? {
        Self(rowWidth: rowWidth, isIncoming: isIncoming, chrome: chrome, content: card.contentSize, right: right, captionHeight: 0, reply: reply, reactions: reactions) { content, right in
            card.forceRightLine(content, right: right)
        }
    }

    public static func giveaway(_ card: ChatCompactGiveawayCard, rowWidth: CGFloat, isIncoming: Bool, chrome: Chrome, right: Row.Right,
                        reply: ChatCompactReply? = nil, reactions: ChatReactionsLayout? = nil) -> Self? {
        Self(rowWidth: rowWidth, isIncoming: isIncoming, chrome: chrome, content: card.contentSize, right: right, captionHeight: 0, reply: reply, reactions: reactions,
             reactionsWidth: card.contentSize.width) { _, _ in true }
    }
}
