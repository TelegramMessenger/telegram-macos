import Cocoa
import Postbox
import TelegramTheme
import TGUIKit

struct ChatCompactStickerStamp {
    let size: CGSize
    let date: CGRect?
    let effect: CGRect?
    let marks: [ChatLoomTextBubble.Check]
    let stake: CGRect?
    let edit: CGRect?
    let paid: CGRect?
    let sending: CGRect?
    let failed: CGRect?

    init(date: CGSize?, state: CGImage?, read: CGImage?, stateIsEnd: Bool, overlay: Bool, hasEffect: Bool, rightLead: CGFloat,
         stake stakeParts: (icon: CGImage, text: CGSize)? = nil, edit: CGSize? = nil, paid paidParts: (icon: CGImage, text: CGSize)? = nil, sending: Bool = false, failed: CGSize? = nil) {
        let bounds = CGRect(x: 0, y: 0, width: .greatestFiniteMagnitude, height: ChatCompactRowGeometry.rightHeight)
        var x: CGFloat = (overlay ? 4 : 0) + rightLead
        func place(_ size: CGSize, spacing: CGFloat) -> CGRect {
            var frame = bounds.focus(size)
            frame.origin.x = x + spacing
            x = frame.maxX
            return frame
        }
        effect = hasEffect ? place(CGSize(width: 14, height: 14), spacing: 2).offsetBy(dx: 0, dy: 1) : nil
        self.edit = edit.map { place($0, spacing: 2) }
        let paidIcon = paidParts.map { ChatLoomTextBubble.Check(image: $0.icon, frame: place($0.icon.backingSize, spacing: 2).offsetBy(dx: 0, dy: -1)) }
        self.paid = paidParts.map { place($0.text, spacing: 2) }
        self.failed = failed.map { place($0, spacing: 2) }
        let leadingDate = stateIsEnd ? date.map { place($0, spacing: 2) } : nil
        self.sending = sending ? place(CGSize(width: 12, height: 12), spacing: 2) : nil
        let state = state.map { ChatLoomTextBubble.Check(image: $0, frame: place($0.backingSize, spacing: 2)) }
        let read = read.map { ChatLoomTextBubble.Check(image: $0, frame: place($0.backingSize, spacing: -8)) }
        if !stateIsEnd && state != nil && read == nil { x += 4 }
        self.date = leadingDate ?? date.map { place($0, spacing: 2) }
        let stakeIcon = stakeParts.map { ChatLoomTextBubble.Check(image: $0.icon, frame: place($0.icon.backingSize, spacing: 2).offsetBy(dx: 0, dy: -1)) }
        self.stake = stakeParts.map { place($0.text, spacing: 0) }
        self.marks = [paidIcon, state, read, stakeIcon].compactMap { $0 }
        if let date = self.date {
            let trailing = max(date.maxX, read?.frame.maxX ?? 0, self.stake?.maxX ?? 0, self.paid?.maxX ?? 0, self.sending?.maxX ?? 0, self.failed?.maxX ?? 0)
            let stateEnd = state?.frame.maxX ?? 0
            size = CGSize(width: max(trailing, stateEnd >= trailing ? stateEnd + 4 : stateEnd) + (overlay ? 4 : 1),
                          height: bounds.height)
        } else {
            size = x > 0 ? CGSize(width: x + 1, height: bounds.height) : .zero
        }
    }

    static func icons(_ presentation: TelegramPresentationTheme, incoming: Bool, read: Bool, hasBubble: Bool,
                      overlay: Bool, interactiveMedia: Bool) -> (state: CGImage?, read: CGImage?) {
        guard !incoming else { return (nil, nil) }
        let icons = presentation.icons
        let pair: (CGImage, CGImage)
        if overlay {
            pair = interactiveMedia ? (theme.icons.chatReadMarkOverlayBubble1, icons.chatReadMarkOverlayBubble2) :
                (presentation.chatReadMarkServiceOverlayBubble1, presentation.chatReadMarkServiceOverlayBubble2)
        } else if hasBubble {
            pair = (icons.chatReadMarkInBubble1_outgoing, icons.chatReadMarkInBubble2_outgoing)
        } else {
            pair = (icons.chatReadMarkOutBubble1, icons.chatReadMarkOutBubble2)
        }
        return (pair.0, read ? pair.1 : nil)
    }
}

struct ChatCompactStickerGeometry {
    struct Chrome {
        let contentLeft: CGFloat
        let contentTop: CGFloat
        let headerHeight: CGFloat
        let stampSize: CGSize
        let isBubbled: Bool
        let isIncoming: Bool
        let hasBubble: Bool
        let overlay: Bool
        var sideAction = false
        var bubbleShift: CGFloat = 0
        var commentsHeight: CGFloat = 0
        var centeredThread = false
    }

    var height: CGFloat = 0
    var bubble: CGRect = .zero
    var content: CGRect = .zero
    var stamp: CGRect = .zero

    init() {}

    init(chrome: Chrome, width: CGFloat, size: CGSize, bubbleInset: CGFloat,
         bubbleWidth: CGFloat, cornerInset: CGFloat = 0, extraHeight: CGFloat = 0,
         bigEmoji: Bool = false, fullBleed: Bool = false, adjustsMediaInset: Bool = false,
         reply: ChatCompactReply? = nil, replyBlockWidth: CGFloat = 0, authorHeight: CGFloat = 0,
         reactionsHeight: CGFloat = 0, reactionsOutOfBounds: Bool = false) {
        let layout = ChatCompactRowGeometry.self
        if !chrome.isBubbled {
            reply?.measureList(blockWidth: replyBlockWidth, contentWidth: size.width)
        }
        let listMediaInset = !bigEmoji && authorHeight > 0 ? ChatHistoryMetrics.defaultContentInnerInset - 2 : 0
        let inlineHeight = chrome.isBubbled ? 0 : (reply.map { $0.contentInset + listMediaInset } ?? 0)
        let top = chrome.contentTop + chrome.headerHeight + inlineHeight - (fullBleed ? ChatHistoryMetrics.defaultContentInnerInset : 0)
        let bottom = fullBleed ? ChatHistoryMetrics.defaultContentInnerInset - 2 * cornerInset - 2 : chrome.contentTop
        let outsideReactionsHeight = reactionsOutOfBounds ? reactionsHeight : 0
        height = max(chrome.stampSize.height + 8, size.height + top + bottom + extraHeight + reactionsHeight) + chrome.commentsHeight
        let localBubble = CGRect(x: chrome.contentLeft - chrome.bubbleShift, y: 2, width: bubbleWidth, height: height - 4 - outsideReactionsHeight)
        bubble = ChatRowGeometry.bubbleFrame(.init(rowWidth: width, layoutFrame: localBubble, leftInset: layout.leftInset,
                                                  isIncoming: chrome.isIncoming, isCenteredThread: chrome.centeredThread))
        let base = ChatRowGeometry.contentFrame(.init(offset: CGPoint(x: chrome.contentLeft, y: top), size: size, bubbleFrame: bubble,
                                                     isBubbled: chrome.isBubbled, isIncoming: chrome.isIncoming,
                                                     bubbleInset: bubbleInset, additionInset: layout.additionInset))
        content = base.offsetBy(dx: fullBleed ? cornerInset - bubbleInset : (adjustsMediaInset ? -bubbleInset : 0), dy: 0)
        if let reply {
            if chrome.isBubbled {
                if reply.model.isSideAccessory {
                    let measurementX = adjustsMediaInset && !chrome.isIncoming ? -2 * bubbleInset : 0
                    reply.measureSide(width: width, content: base.offsetBy(dx: measurementX, dy: 0), incoming: chrome.isIncoming, sideAction: chrome.sideAction)
                } else {
                    let fill = adjustsMediaInset ? size.width - 2 * bubbleInset : bubbleWidth - 2 * bubbleInset - layout.additionInset
                    reply.measureBubble(blockWidth: replyBlockWidth, fillWidth: fill, fullBleed: adjustsMediaInset)
                }
            }
            reply.place(content: content, incoming: chrome.isIncoming, bubbled: chrome.isBubbled,
                        headerHeight: authorHeight, top: chrome.contentTop, sideAction: chrome.isBubbled && chrome.sideAction)
            if chrome.isBubbled && reply.model.isSideAccessory {
                height = max(height - outsideReactionsHeight, 48, reply.frame.maxY + chrome.contentTop) + outsideReactionsHeight
                bubble.size.height = height - 4 - outsideReactionsHeight
            }
        }
        stamp = ChatRowGeometry.timestampFrame(.init(rowWidth: width, size: chrome.stampSize, rightInset: layout.rightInset,
                                                    topOffset: chrome.contentTop, bubbleFrame: bubble, contentFrame: content,
                                                    isBubbled: chrome.isBubbled, hasBubble: chrome.hasBubble, isIncoming: chrome.isIncoming,
                                                    bubbleInset: bubbleInset, additionInset: layout.additionInset,
                                                    isOverlay: chrome.overlay, containsBigEmoji: bigEmoji, commentsHeight: chrome.commentsHeight))
    }
}
