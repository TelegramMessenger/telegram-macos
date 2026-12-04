import Cocoa
import CoreText
import LoomUI
import Postbox
import TGUIKit

struct ChatHistoryVisualLayout {
    struct Cell {
        let message: Message
        let media: Media
        let frame: CGRect
        let position: LayoutPositionFlags
        let parameters: ChatMediaLayoutParameters
    }

    let cells: [Cell]
    let geometry: ChatCompactMediaGeometry
    let backdrop: ChatLoomBubbleBackdrop?
    let date: ChatHostSelectableText
    let marks: [ChatLoomTextBubble.Check]
    let pill: ChatLoomVisualBubble.Pill?
    let caption: ChatHostSelectableText?
    let captionMessageId: MessageId?
    var chrome: ChatLoomDrawnRowChrome? = nil
    var author: ChatCompactChrome.List.Header? = nil
    var paid: Paid? = nil
    var captionRich: ChatCompactRichBody? = nil

    struct Paid {
        let previews: [ChatPaidMediaItem.Preview]
        let unlock: TextViewLayout?
        let badge: TextViewLayout?
    }
}

struct ChatCompactMediaGeometry: Equatable {
    let height: CGFloat
    let bubble: CGRect
    let media: CGRect
    let stamp: CGRect
    let date: CGRect
    let state: CGRect?
    let read: CGRect?
    let caption: CGRect?
    let reactions: CGRect?
    var sending: CGRect?
    var failed: CGRect?
    var visibilityBadgeFrame: CGRect?

    static let cornerInset: CGFloat = 1
    static let reactionsInset: CGFloat = 4

    static func headerLeading(hasBubble: Bool) -> CGFloat {
        hasBubble ? ChatCompactRowGeometry.bubbleInset : 0
    }
    static let position: LayoutPositionFlags = [.top, .bottom, .left, .right]

    init(list: ChatCompactChrome.List, width: CGFloat, size: CGSize, header: ChatCompactChrome.List.Header?, caption: LoomHostTextLayout?, commentsHeight: CGFloat = 0, invert: Bool = false, visibilityBadge: CGSize? = nil, reactions: CGSize? = nil) {
        var content = list.contentFrame(size: size, header: header, media: true)
        let inset = ChatHistoryMetrics.defaultContentInnerInset
        if let visibilityBadge {
            visibilityBadgeFrame = CGRect(origin: content.origin, size: visibilityBadge)
            content.origin.y += visibilityBadge.height
        }
        if invert, let caption {
            media = content.offsetBy(dx: 0, dy: caption.size.height + inset)
            self.caption = CGRect(origin: content.origin, size: caption.size)
        } else {
            media = content
            self.caption = caption.map {
                ChatRowGeometry.captionFrame(contentFrame: content, size: $0.size, offset: 0, invertedOffset: 0, contentInset: inset,
                                             innerInset: inset, elementsInset: 0, invertMedia: false, isBubbled: false)
            }
        }
        height = list.height(content: media, extra: (caption.map { $0.size.height + inset } ?? 0) + commentsHeight + (reactions.map { ChatCompactRowGeometry.reactionsInset + $0.height } ?? 0))
        bubble = .zero
        stamp = list.stamp(width: width)
        let shifted = list.right.offsetBy(dx: stamp.minX, dy: stamp.minY)
        date = shifted.date ?? .zero
        state = shifted.state
        read = shifted.read
        sending = shifted.sending
        failed = shifted.failed
        let reactionsTop = max(media.maxY, self.caption?.maxY ?? 0)
        let reactionsX = media.minX
        if let reactions {
            self.reactions = CGRect(x: reactionsX, y: reactionsTop + ChatCompactRowGeometry.reactionsInset, width: reactions.width, height: reactions.height)
        } else {
            self.reactions = nil
        }
    }

    init(width: CGFloat, size: CGSize, incoming: Bool, hasBubble: Bool, blockWidth: CGFloat, date: CGSize,
         state: CGSize?, read: CGSize?, sending: Bool = false, failed: CGSize? = nil, caption: LoomHostTextLayout?, reply: ChatCompactReply? = nil, chrome: ChatCompactCardGeometry.Chrome, reactions: CGSize? = nil, reactionsInside: Bool = false, invert: Bool = false, comments: CGSize? = nil, visibilityBadge: CGSize? = nil, overlayOnLeft: Bool = false) {
        let layout = ChatCompactRowGeometry.self
        let inner = ChatHistoryMetrics.defaultContentInnerInset
        let invert = invert && caption != nil
        let overlay = caption == nil || invert
        let reactionsInside = reactionsInside && reactions != nil
        let top: CGFloat = hasBubble ? layout.topOffset : 2
        if hasBubble {
            reply?.measureBubble(blockWidth: blockWidth, fillWidth: size.width - layout.bubbleInset * 2, fullBleed: true)
        }
        let badgeInset = visibilityBadge?.height ?? 0
        let headerHeight = chrome.headerHeight + badgeInset
        let fullBleedOffset: CGFloat = headerHeight > 0 || reply != nil ? 2 : -inner
        let captionAbove = invert ? (caption.map { $0.size.height + inner * 2 } ?? 0) : 0
        let contentTop = top + headerHeight + (hasBubble ? (reply?.contentInset ?? 0) + fullBleedOffset : 0) + captionAbove
        var right = layout.rightFrames(.init(date: date, state: state, read: read, sending: sending, failed: failed), isIncoming: incoming, leading: chrome.rightLead)
        if overlay, let rect = right.sending {
            right.sending = rect.offsetBy(dx: 1, dy: System.backingScale > 1 ? -0.5 : 0)
            right.width += 1
        }
        let stampSize = CGSize(width: right.width + (overlay ? 7 : 0), height: layout.rightHeight)
        let captionHeight: CGFloat
        if !invert, let caption, let last = caption.lines.last {
            let lineWidth = last.chatFirstRunIsRTL ? blockWidth : last.chatTrimmedWidth
            let dateBelow = !reactionsInside && size.width - layout.bubbleInset * 2 < lineWidth + stampSize.width + layout.dateGap
            captionHeight = caption.size.height + inner + (dateBelow ? layout.rightHeight : 0)
        } else {
            captionHeight = 0
        }
        let bottom = hasBubble && overlay ? inner - Self.cornerInset * 2 - 2 : top
        let commentsHeight = comments?.height ?? 0
        let insideReactions = reactionsInside ? reactions : nil
        let insideHeight = insideReactions.map {
            Self.reactionsInset + $0.height + ($0.width + stampSize.width + layout.dateGap > size.width - layout.bubbleInset * 2 ? layout.rightHeight : 0)
        } ?? 0
        let bodyHeight = max(layout.rightHeight + 8, size.height + contentTop + bottom + captionHeight + insideHeight) + commentsHeight
        height = bodyHeight + (reactionsInside ? 0 : reactions.map { Self.reactionsInset + $0.height } ?? 0) + chrome.bottomHeight
        let localBubble = CGRect(x: layout.leftInset + chrome.avatarInset, y: 2,
                                 width: max(size.width + layout.additionInset + (hasBubble ? Self.cornerInset * 2 : 0), comments?.width ?? 0),
                                 height: bodyHeight - 4)
        bubble = ChatRowGeometry.bubbleFrame(.init(rowWidth: width, layoutFrame: localBubble,
                                                  leftInset: layout.leftInset, isIncoming: incoming, isCenteredThread: false))
        media = ChatRowGeometry.contentFrame(.init(offset: CGPoint(x: layout.leftInset, y: contentTop), size: size,
                                                   bubbleFrame: bubble, isBubbled: true, isIncoming: incoming,
                                                   bubbleInset: layout.bubbleInset, additionInset: layout.additionInset))
            .offsetBy(dx: (hasBubble ? Self.cornerInset : 0) - layout.bubbleInset, dy: 0)
        if let visibilityBadge {
            visibilityBadgeFrame = CGRect(origin: CGPoint(x: media.minX + layout.bubbleInset, y: top + chrome.headerHeight), size: visibilityBadge)
        }
        reply?.place(content: media, incoming: incoming, bubbled: true, headerHeight: headerHeight, top: top,
                     elementsInset: hasBubble ? layout.bubbleInset : 0)
        if invert, let caption {
            self.caption = CGRect(x: media.minX + layout.bubbleInset, y: media.minY - inner - caption.size.height, width: caption.size.width, height: caption.size.height)
        } else if let caption {
            self.caption = ChatRowGeometry.captionFrame(contentFrame: media, size: caption.size, offset: 0, invertedOffset: 0,
                                                        contentInset: inner, innerInset: inner, elementsInset: layout.bubbleInset,
                                                        invertMedia: false, isBubbled: true)
        } else {
            self.caption = nil
        }

        let stampFrame = ChatRowGeometry.timestampFrame(.init(rowWidth: width, size: stampSize, rightInset: layout.rightInset,
                                                      topOffset: top, bubbleFrame: bubble, contentFrame: media,
                                                      isBubbled: true, hasBubble: hasBubble, isIncoming: incoming,
                                                      bubbleInset: layout.bubbleInset, additionInset: layout.additionInset, isOverlay: overlay,
                                                      commentsHeight: commentsHeight))
        stamp = overlay && overlayOnLeft ? stampFrame.offsetBy(dx: media.minX + media.maxX - stampFrame.minX - stampFrame.maxX, dy: 0) : stampFrame
        let leading: CGFloat = overlay ? 4 : 0
        let shifted = right.offsetBy(dx: stamp.minX + leading, dy: stamp.minY)
        self.date = shifted.date ?? .zero
        self.state = shifted.state
        self.read = shifted.read
        self.sending = shifted.sending
        self.failed = shifted.failed
        if let reactions = insideReactions {
            let anchor = invert ? media : (self.caption ?? media)
            self.reactions = CGRect(origin: CGPoint(x: anchor.minX, y: anchor.maxY + Self.reactionsInset), size: reactions)
        } else if let reactions {
            let x = incoming ? bubble.minX + layout.additionInset : media.maxX - reactions.width
            self.reactions = CGRect(origin: CGPoint(x: x, y: bubble.maxY + Self.reactionsInset), size: reactions)
        } else {
            self.reactions = nil
        }
    }

    init(_ geometry: ChatCompactCardGeometry, reactions: CGSize? = nil, caption: LoomHostTextLayout? = nil) {
        height = geometry.height
        bubble = geometry.bubbleFrame
        media = geometry.contentFrame
        stamp = geometry.stampFrame
        let shifted = geometry.rightFrames?.offsetBy(dx: stamp.minX, dy: stamp.minY)
        date = shifted?.date ?? .zero
        state = shifted?.state
        read = shifted?.read
        sending = shifted?.sending
        failed = shifted?.failed
        let inner = ChatHistoryMetrics.defaultContentInnerInset
        let captionFrame = caption.map {
            ChatRowGeometry.captionFrame(contentFrame: geometry.contentFrame, size: $0.size, offset: 0, invertedOffset: 0, contentInset: inner,
                                         innerInset: inner, elementsInset: 0, invertMedia: false, isBubbled: true)
        }
        self.caption = captionFrame
        if let reactions {
            self.reactions = CGRect(x: geometry.contentFrame.minX, y: max(geometry.contentFrame.maxY, captionFrame?.maxY ?? 0) + ChatCompactRowGeometry.reactionsInset, width: reactions.width, height: reactions.height)
        } else {
            self.reactions = nil
        }
    }

    init(audioWidth width: CGFloat, contentSize: CGSize, incoming: Bool, round: Bool, canTranscribe: Bool, dateBelow: Bool,
         date: CGSize, state: CGSize?, read: CGSize?, reply: ChatCompactReply? = nil, chrome: ChatCompactCardGeometry.Chrome,
         caption: LoomHostTextLayout? = nil, bubbleWidth: CGFloat? = nil, comments: CGSize? = nil, sending: Bool = false, failed: CGSize? = nil, reactions: CGSize? = nil) {
        let layout = ChatCompactRowGeometry.self
        let top: CGFloat = round ? 2 : layout.topOffset
        if !round {
            reply?.measureBubble(blockWidth: ChatCompactCardGeometry.blockWidth(rowWidth: width, chrome: chrome), fillWidth: contentSize.width)
        }
        let headerHeight = chrome.headerHeight > 0 ? chrome.headerHeight + ChatHistoryMetrics.defaultContentInnerInset : 0
        let header = headerHeight + (round ? 0 : (reply.map { $0.contentInset + (headerHeight > 0 ? 0 : ChatHistoryMetrics.defaultContentInnerInset) } ?? 0))
        let inner = ChatHistoryMetrics.defaultContentInnerInset
        let commentsHeight = comments?.height ?? 0
        let reactionsBlock = reactions.map { (round ? Self.reactionsInset : ChatCompactRowGeometry.reactionsInset) + $0.height } ?? 0
        var height = contentSize.height + top * 2 + header + (dateBelow ? layout.rightHeight : 0) + (caption.map { $0.size.height + inner } ?? 0) + commentsHeight + (round ? 0 : reactionsBlock)
        let widthWithReply = round ? contentSize.width : max(contentSize.width, reply?.model.size.width ?? 0)
        let localBubble = CGRect(x: layout.leftInset + chrome.avatarInset, y: 2, width: max(bubbleWidth ?? 0, max(widthWithReply, chrome.nameWidth) + (round ? layout.additionInset : layout.innerInset), comments?.width ?? 0), height: height - 4)
        var bubble = ChatRowGeometry.bubbleFrame(.init(rowWidth: width, layoutFrame: localBubble,
                                                  leftInset: layout.leftInset, isIncoming: incoming, isCenteredThread: false))
        media = ChatRowGeometry.contentFrame(.init(offset: CGPoint(x: layout.leftInset, y: top + header), size: contentSize,
                                                  bubbleFrame: bubble, isBubbled: true, isIncoming: incoming,
                                                  bubbleInset: layout.bubbleInset, additionInset: layout.additionInset))
            .offsetBy(dx: round ? -layout.bubbleInset : 0, dy: 0)
        if round, let reply {
            if reply.model.isSideAccessory {
                let measurementX = incoming ? layout.bubbleInset : -layout.bubbleInset
                reply.measureSide(width: width, content: media.offsetBy(dx: measurementX, dy: 0), incoming: incoming, sideAction: chrome.sideButtons > 0)
            } else {
                reply.measureBubble(blockWidth: ChatCompactCardGeometry.blockWidth(rowWidth: width, chrome: chrome),
                                    fillWidth: contentSize.width - 2 * layout.bubbleInset, fullBleed: true)
            }
        }
        reply?.place(content: media, incoming: incoming, bubbled: true, headerHeight: chrome.headerHeight, top: top, sideAction: round && chrome.sideButtons > 0)
        if round, let reply, reply.model.isSideAccessory {
            height = max(height, 48, reply.frame.maxY + top)
            bubble.size.height = height - 4
        }
        self.height = height + (round ? reactionsBlock : 0)
        self.bubble = bubble
        var right = layout.rightFrames(.init(date: date, state: state, read: read, sending: sending, failed: failed), isIncoming: incoming, leading: chrome.rightLead)
        if round, let rect = right.sending {
            right.sending = rect.offsetBy(dx: 1, dy: System.backingScale > 1 ? -0.5 : 0)
            right.width += 1
        }
        let stampSize = CGSize(width: right.width + (round ? 7 : 0), height: layout.rightHeight)
        stamp = ChatRowGeometry.timestampFrame(.init(rowWidth: width, size: stampSize, rightInset: layout.rightInset,
                                                      topOffset: top, bubbleFrame: bubble, contentFrame: media,
                                                      isBubbled: true, hasBubble: !round, isIncoming: incoming,
                                                      bubbleInset: layout.bubbleInset, additionInset: layout.additionInset, isOverlay: round,
                                                      isVideoMessage: round, canTranscribeVideo: canTranscribe, commentsHeight: commentsHeight))
        let leading: CGFloat = round ? 4 : 0
        let shifted = right.offsetBy(dx: stamp.minX + leading, dy: stamp.minY)
        self.date = shifted.date ?? .zero
        self.state = shifted.state
        self.read = shifted.read
        self.sending = shifted.sending
        self.failed = shifted.failed
        let content = media
        self.caption = caption.map {
            ChatRowGeometry.captionFrame(contentFrame: content, size: $0.size, offset: 0, invertedOffset: 0, contentInset: inner,
                                         innerInset: inner, elementsInset: 0, invertMedia: false, isBubbled: true)
        }
        if let reactions {
            if round {
                let x = incoming ? bubble.minX + layout.additionInset : media.maxX - reactions.width
                self.reactions = CGRect(x: x, y: bubble.maxY + Self.reactionsInset, width: reactions.width, height: reactions.height)
            } else {
                let top = max(media.maxY, self.caption?.maxY ?? 0)
                self.reactions = CGRect(x: media.minX, y: top + ChatCompactRowGeometry.reactionsInset, width: reactions.width, height: reactions.height)
            }
        } else {
            self.reactions = nil
        }
    }

}
