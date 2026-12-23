import Foundation
import ChatCore
import ChatDrawnRows
import HostedRows; import PlatformServices
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme

public protocol ChatCompactMediaChromeRow: ChatFloatingAvatarRow, ChatCompactVerifiedRow {
    var parent: Message { get }
    var listChrome: ChatCompactChrome.List? { get }
    var mediaChrome: ChatCompactChrome.Layout? { get }
    var chromeBubble: CGRect { get }
    var chromeContent: CGRect { get }
    var chromeHeaderLeading: CGFloat { get }
    var chromeStamp: CGRect { get }
    var forwardHeader: ChatCompactForward.Header? { get }
    var mediaHeader: ChatCompactChrome.Header? { get }
    var delivery: ChatCompactChrome.Delivery? { get }
    var chromeStampLeading: CGFloat { get }
    var comments: ChatCompactChrome.Comments? { get }
    var commentsBorder: Bool { get }
    var commentsOverlay: Bool { get }
    var commentsOverlayRound: Bool { get }
}

extension ChatCompactChrome {
    public struct Delivery {
        public var clock: ChatLoomDrawnRowChrome.Clock?
        public var failed: ChatLoomTextBubble.Check?

        public init(clock: ChatLoomDrawnRowChrome.Clock? = nil, failed: ChatLoomTextBubble.Check? = nil) {
            self.clock = clock
            self.failed = failed
        }

        public static func state(_ messages: [Message], updating: Bool) -> (sending: Bool, failed: Bool) {
            var sending = updating
            for message in messages {
                if message.flags.contains(.Failed) { return (false, true) }
                sending = sending || message.flags.contains(.Unsent)
                if ChatCompactVisibilityBadge.hasPrivateNamespace(message) {
                    let state = message.attributes.lazy.compactMap { ($0 as? EphemeralOutgoingMessageAttribute)?.state }.first
                    if state == .failed { return (false, true) }
                    sending = sending || state == .sending || message.flags.contains(.Sending)
                }
            }
            return (sending, false)
        }

        public static func make(_ frames: ChatCompactRowGeometry.RightFrames, stamp: CGRect, look: ChatHistoryStatus.Look) -> Delivery? {
            make(sending: frames.sending?.offsetBy(dx: stamp.minX, dy: stamp.minY),
                 failed: frames.failed?.offsetBy(dx: stamp.minX, dy: stamp.minY), look: look)
        }

        public static func make(sending: CGRect?, failed: CGRect?, look: ChatHistoryStatus.Look) -> Delivery? {
            guard sending != nil || failed != nil else { return nil }
            let clock = sending.flatMap { frame in look.clock.map { (frame: frame, face: $0.face, hour: $0.hour, minute: $0.minute) } }
            let mark = failed.flatMap { frame in look.icon("failedIcon").map { ChatLoomTextBubble.Check(image: $0, frame: frame) } }
            return Delivery(clock: clock, failed: mark)
        }

        public func append(to chrome: inout ChatLoomDrawnRowChrome) {
            if let clock {
                chrome.clock = clock
                chrome.regions.append((.sending, clock.frame))
                chrome.families.insert(.sending)
            }
            if let failed {
                chrome.marks.append(failed)
                chrome.regions.append((.failed, failed.frame))
                chrome.families.insert(.sending)
            }
        }
    }
}

extension ChatCompactMediaChromeRow where Self: HostedRowItem {
    public var menuAndReplyActions: [PlatformAccessibilityAction]? {
        guard chatInteraction.presentation.selectionState == nil else { return nil }
        var actions = [PlatformAccessibilityAction(L.voiceOver.messageContextOpenMessageMenu) { [weak self] in
            self?.view?.accessibilityPerformShowMenu() ?? false
        }]
        if chatInteraction.presentation.canReplyInRestrictedMode, ChatMessageEligibility.allowsPrivateReply(parent, accountPeerId: context.peerId) {
            actions.append(PlatformAccessibilityAction(L.voiceOver.messageContextReply) { [weak self] in
                self?.historyRowActions.reply() ?? false
            })
        }
        return actions
    }
}

extension ChatCompactMediaChromeRow {
    public var context: any AccountContextProtocol { chatInteraction.interactionContext }
    public var message: Message? { parent }
    public var messages: [Message] { [parent] }
    public var firstMessage: Message? { parent }
    public var lastMessage: Message? { parent }
    public var isBubbled: Bool { renderType == .bubble }
    public var historyChannelCommentButton: Bool? { nil }
    public var isSelectedMessage: Bool { chatInteraction.presentation.isSelectedMessageId(parent.id) }
    public var forwardHeader: ChatCompactForward.Header? { nil }
    public var mediaHeader: ChatCompactChrome.Header? { mediaChrome?.header }
    public var chromeHeaderLeading: CGFloat { 0 }
    public var delivery: ChatCompactChrome.Delivery? { nil }
    public var chromeStampLeading: CGFloat { 0 }
    public var commentsBorder: Bool { true }
    public var commentsOverlay: Bool { false }
    public var commentsOverlayRound: Bool { false }

    public func openCompactComments() -> Bool {
        guard let comments else { return false }
        ChatCompactChrome.openComments(comments, interaction: chatInteraction)
        return true
    }
    public var compactVerification: Peer? { mediaHeader?.verification }
    public var peer: Peer? { listChrome?.peer ?? mediaChrome?.peer }
    public var leftInset: CGFloat { ChatCompactRowGeometry.leftInset + (mediaChrome?.monoforumInset ?? listChrome?.leadingInset ?? 0) }
    public var nameHide: String? { nil }
    public var canHasFloatingPhoto: Bool {
        guard !chatInteraction.mode.isSavedMode else { return false }
        if let listChrome { return isIncoming && listChrome.showsAvatar }
        return (mediaChrome?.avatarInset ?? 0) > 0 || mediaChrome?.showsWideAvatar(rowWidth: width) == true
    }
    public var isSharable: Bool { mediaChrome?.channel?.share == true || mediaChrome?.forwardShare == true || mediaChrome?.botShare == true }

    public func openInfo() {
        guard let peer, let message = firstMessage else { return }
        context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [.init(message)])
        chatInteraction.openInfoFromMessage(peer.id, !(peer is TelegramUser), nil, nil, message: message)
    }

    public func shareCompactMedia() -> Bool {
        guard isSharable, let message = firstMessage else { return false }
        var origin = chatInteraction.captureAnalyticsContext(sourcePeerId: message.id.peerId)
        let group = messages.count > 1 ? messages : []
        for message in group { origin = origin.restricting(peerId: message.id.peerId) }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        ChatHistoryUIHooks.shared.showShareMessagesObserved(context, message, groupedMessages: group, analyticsContext: origin)
        return true
    }

    public func appendMediaChrome(to chrome: inout ChatLoomDrawnRowChrome) {
        guard let mediaChrome else { return }
        delivery?.append(to: &chrome)
        chrome.families.formUnion(ChatCompactChrome.families(mediaChrome.chat))
        if message?.id.peerId.namespace == Namespaces.Peer.SecretChat {
            chrome.families.insert(.secret)
        }
        func add(_ suffix: String, _ text: ChatHostSelectableText, at point: CGPoint, region: ChatLoomTextBubble.Region? = nil) -> CGRect {
            chrome.parts.append(.init(suffix: suffix, text: .init(text, drawingSize: text.layoutSize, origin: point), region: region))
            return CGRect(origin: point, size: text.layoutSize)
        }
        let headerWidth = chromeContent.width - chromeHeaderLeading * 2
        if let original = mediaHeader,
           let ink = ChatCompactChrome.loomHeaderInk(headerWidth > 0 ? original.measured(blockWidth: headerWidth) : original,
                                                      leading: chromeContent.minX + chromeHeaderLeading, trailing: chromeBubble.maxX) {
            let header = ink.header
            if let name = ink.name {
                if let used = ChatLoomTextBubble.textFamilies(header.author) {
                    chrome.families.formUnion(used)
                }
                _ = add("ln", header.author, at: name.origin, region: .senderName)
            }
            if let peer = header.verification, let rect = ink.verification {
                let color = ChatAuthorVerification.color(incoming: isIncoming, bubbled: isBubbled, presentation: presentation)
                chrome.addVerification(peer, message: message, color: color, frame: rect)
                chrome.families.insert(.authorStatus)
            }
            if let status = header.status, let rect = ink.status {
                _ = ChatCompactRowHelpers.addStatus(status, frame: rect, message: message, to: &chrome)
            }
            var boostMarks: [ChatLoomTextBubble.Check] = []
            _ = ink.addBoost(marks: &boostMarks, add: { add("lbb", $0, at: $1) })
            chrome.marks += boostMarks
            if let badge = header.badge, let frame = ink.badge {
                if let used = ChatLoomTextBubble.textFamilies(badge) {
                    chrome.families.formUnion(used)
                }
                _ = add("lb", badge, at: frame.origin)
                if let color = header.badgeBox, let box = ink.badgeBox(color: color, validatingFrame: false) {
                    chrome.boxes.append(box)
                }
            }
        }
        if let forwardHeader {
            forwardHeader.append(message: message, authorHeight: mediaHeader?.height, bubble: chromeBubble, rowHeight: height,
                                 incoming: isIncoming, suffix: "cf", to: &chrome)
        }
        let pinLead = mediaChrome.pin?.frame.maxX ?? 0
        if let channel = mediaChrome.channel {
            func place(_ frame: CGRect) -> CGRect { frame.offsetBy(dx: chromeStamp.minX + pinLead, dy: chromeStamp.minY) }
            _ = add("lv", channel.views, at: place(channel.viewsFrame).origin)
            chrome.marks.append(.init(image: channel.viewsIcon, frame: place(channel.viewsImageFrame)))
            if let signature = channel.signature, let frame = channel.signatureFrame {
                _ = add("lp", signature, at: place(frame).origin)
            }
            chrome.families.insert(.status)
        }
        ChatCompactChrome.shareButton(bubble: chromeBubble, stamp: chromeStamp, presentation: presentation, scale: presentation.scaleFactor,
                                      shares: isSharable, pinned: chatInteraction.showsPinnedMessageSource, incoming: isIncoming).map { chrome.addShare($0) }
        if let edit = mediaChrome.edit, let label = edit.label, let frame = edit.frame {
            _ = add("le", label, at: frame.offsetBy(dx: chromeStamp.minX + chromeStampLeading, dy: chromeStamp.minY).origin)
            chrome.families.insert(.status)
        }
        if let paid = mediaChrome.paid {
            let shift = CGPoint(x: chromeStamp.minX + chromeStampLeading, y: chromeStamp.minY)
            let origin = paid.countFrame.offsetBy(dx: shift.x, dy: shift.y).origin
            chrome.parts.append(.init(suffix: "$", text: .init(paid.count, drawingSize: paid.count.layoutSize, origin: origin)))
            chrome.marks.append(.init(image: paid.icon, frame: paid.iconFrame.offsetBy(dx: shift.x, dy: shift.y)))
            chrome.families.insert(.status)
        }
        if let pin = mediaChrome.pin {
            chrome.marks.append(.init(image: pin.icon, frame: pin.frame.offsetBy(dx: chromeStamp.minX + chromeStampLeading, dy: chromeStamp.minY)))
            chrome.families.insert(.status)
        }
        if isBubbled, let comments {
            if commentsOverlay {
                _ = ChatCompactChrome.addOverlay(comments, stamp: chromeStamp, round: commentsOverlayRound, presentation: presentation, into: &chrome)
            } else {
                _ = chrome.addComments(comments.drawn(bubbleMode: true, drawBorder: commentsBorder), bubble: chromeBubble, incoming: isIncoming)
            }
        }
        appendLogAvatar(to: &chrome)
    }

    public func appendLogAvatar(to chrome: inout ChatLoomDrawnRowChrome) {
        guard ChatCompactChrome.fillsPhoto(chatInteraction), isBubbled, (mediaChrome?.avatarInset ?? 0) > 0, let peer else { return }
        let rect = ChatRowGeometry.avatarFrame(leftInset: leftInset, rowHeight: height - bubbleGapDelta, isBubbled: true)
        _ = ChatCompactChrome.addFilledAvatar(.init(peer: peer, message: firstMessage, frame: rect), to: &chrome)
    }

    public var drawnMediaChrome: ChatLoomDrawnRowChrome {
        var chrome = ChatLoomDrawnRowChrome(account: context.account, stamp: chromeStamp)
        appendMediaChrome(to: &chrome)
        return chrome
    }
}
