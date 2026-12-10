import Cocoa
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
import PremiumStatusViews

protocol ChatCompactMediaChromeRow: ChatFloatingAvatarRow, ChatCompactVerifiedRow {
    var mediaChrome: ChatCompactChrome.Layout? { get }
    var chromeBubble: CGRect { get }
    var chromeContent: CGRect { get }
    var chromeHeaderLeading: CGFloat { get }
    var chromeStamp: CGRect { get }
    var forwardHeader: ChatCompactForward.Header? { get }
    var mediaHeader: ChatCompactChrome.Header? { get }
    var delivery: ChatCompactChrome.Delivery? { get }
    var chromeStampLeading: CGFloat { get }
    var compactComments: ChatCompactChrome.Comments? { get }
    var commentsBorder: Bool { get }
    var commentsOverlay: Bool { get }
    var commentsOverlayRound: Bool { get }
}

extension ChatCompactChrome {
    struct Delivery {
        var clock: ChatLoomDrawnRowChrome.Clock?
        var failed: ChatLoomTextBubble.Check?

        static func state(_ messages: [Message], updating: Bool) -> (sending: Bool, failed: Bool) {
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

        static func make(sending: CGRect?, failed: CGRect?, clock: (face: CGImage, hour: CGImage, minute: CGImage),
                         presentation: TelegramPresentationTheme) -> Delivery? {
            guard sending != nil || failed != nil else { return nil }
            return Delivery(clock: sending.map { Clock(frame: $0, face: clock.face, hour: clock.hour, minute: clock.minute) },
                            failed: failed.map { ChatLoomTextBubble.Check(image: presentation.icons.sentFailed, frame: $0) })
        }

        typealias Clock = ChatLoomDrawnRowChrome.Clock

        func append(to chrome: inout ChatLoomDrawnRowChrome) {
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

extension ChatCompactMediaChromeRow {
    var forwardHeader: ChatCompactForward.Header? { nil }
    var mediaHeader: ChatCompactChrome.Header? { mediaChrome?.header }
    var chromeHeaderLeading: CGFloat { 0 }
    var delivery: ChatCompactChrome.Delivery? { nil }
    var chromeStampLeading: CGFloat { 0 }
    var compactComments: ChatCompactChrome.Comments? { nil }
    var commentsBorder: Bool { true }
    var commentsOverlay: Bool { false }
    var commentsOverlayRound: Bool { false }

    func openCompactComments() -> Bool {
        guard let comments = compactComments else { return false }
        ChatCompactChrome.openComments(comments, interaction: chatInteraction)
        return true
    }
    var compactVerification: Peer? { mediaHeader?.verification }
    var peer: Peer? { mediaChrome?.peer }
    var leftInset: CGFloat { ChatCompactRowGeometry.leftInset + (mediaChrome?.monoforumInset ?? 0) }
    var nameHide: String? { nil }
    var canHasFloatingPhoto: Bool { !chatInteraction.mode.isSavedMode && (mediaChrome?.avatarInset ?? 0) > 0 }
    var isSharable: Bool { mediaChrome?.channel?.share == true || mediaChrome?.forwardShare == true || mediaChrome?.botShare == true }

    func openInfo() {
        guard let peer, let message = firstMessage else { return }
        context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [.init(message)])
        chatInteraction.openInfoFromMessage(peer.id, !(peer is TelegramUser), nil, nil, message: message)
    }

    func shareCompactMedia() -> Bool {
        guard isSharable, let message = firstMessage else { return false }
        var origin = chatInteraction.captureAnalyticsContext(sourcePeerId: message.id.peerId)
        let group = messages.count > 1 ? messages : []
        for message in group { origin = origin.restricting(peerId: message.id.peerId) }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if let modal = ChatHistoryUIHooks.shared.makeShareMessagesModalObserved(context, message, groupedMessages: group, analyticsContext: origin) {
            showModal(with: modal, for: context.window)
        }
        return true
    }

    func appendMediaChrome(to chrome: inout ChatLoomDrawnRowChrome) {
        guard let mediaChrome else { return }
        delivery?.append(to: &chrome)
        chrome.families.formUnion(ChatCompactChrome.families(mediaChrome.chat))
        if message?.id.peerId.namespace == Namespaces.Peer.SecretChat {
            chrome.families.insert(.secret)
        }
        func add(_ suffix: String, _ text: ChatHostSelectableText, at point: CGPoint) -> CGRect {
            chrome.parts.append(.init(suffix: suffix, text: .init(text, drawingSize: text.layoutSize, origin: point)))
            return CGRect(origin: point, size: text.layoutSize)
        }
        if let original = mediaHeader {
            let headerWidth = chromeContent.width - chromeHeaderLeading * 2
            let header = headerWidth > 0 ? original.measured(blockWidth: headerWidth) : original
            let y = ChatCompactRowGeometry.topOffset - 1
            let origin = CGPoint(x: chromeContent.minX + chromeHeaderLeading + header.verificationInset, y: y)
            if header.author.layoutSize.width > 0 {
                if let used = ChatLoomTextBubble.textFamilies(header.author) {
                    chrome.families.formUnion(used)
                }
                let name = add("ln", header.author, at: origin)
                chrome.regions.append((.senderName, name))
            }
            if let peer = header.verification, let size = PremiumStatusControl.controlSize(peer, false, left: true) {
                let rect = ChatAuthorVerification.frame(nameOrigin: origin, nameHeight: header.height, size: size)
                let color = ChatAuthorVerification.color(incoming: isIncoming, bubbled: isBubbled, presentation: presentation)
                chrome.addVerification(peer, message: message, color: color, frame: rect)
                chrome.regions.append((.verification, rect))
                chrome.families.insert(.authorStatus)
            }
            if let status = header.status, let rect = header.statusFrame(nameOrigin: origin, author: header.author) {
                _ = ChatCompactTextItem.addStatus(status, frame: rect, message: message, to: &chrome)
            }
            if let boost = header.boost {
                var boostMarks: [ChatLoomTextBubble.Check] = []
                _ = ChatCompactChrome.placeBoost(boost, at: CGPoint(x: chromeBubble.maxX - ChatCompactRowGeometry.bubbleInset - boost.width, y: y), marks: &boostMarks, add: { add("lbb", $0, at: $1) })
                chrome.marks += boostMarks
            }
            if let badge = header.badge {
                if let used = ChatLoomTextBubble.textFamilies(badge) {
                    chrome.families.formUnion(used)
                }
                let rect = add("lb", badge, at: CGPoint(x: chromeBubble.maxX - ChatCompactRowGeometry.bubbleInset - badge.layoutSize.width - header.boostWidth, y: y))
                if let color = header.badgeBox {
                    let padding = ChatRowGeometry.adminBadgePadding
                    let box = CGRect(x: rect.minX - padding.left, y: rect.minY - padding.top,
                                     width: rect.width + padding.left + padding.right, height: rect.height + padding.top + padding.bottom)
                    chrome.boxes.append(.init(frame: box, color: color.withAlphaComponent(0.2), radius: box.height / 2, bar: nil))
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
        if isSharable, let share = ChatCompactChrome.shareButton(bubble: chromeBubble, stamp: chromeStamp, presentation: presentation,
                                                                 scale: presentation.scaleFactor) {
            chrome.share = share
            chrome.regions.append((.share, share.frame))
            chrome.families.insert(.share)
        }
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
        if isBubbled, let comments = compactComments {
            if commentsOverlay {
                _ = ChatCompactChrome.addOverlay(comments, stamp: chromeStamp, round: commentsOverlayRound, presentation: presentation, into: &chrome)
            } else {
                _ = chrome.addComments(comments.drawn(bubbleMode: true, drawBorder: commentsBorder), bubble: chromeBubble, incoming: isIncoming)
            }
        }
        appendLogAvatar(to: &chrome)
    }

    func appendLogAvatar(to chrome: inout ChatLoomDrawnRowChrome) {
        guard ChatCompactChrome.fillsPhoto(chatInteraction), isBubbled, (mediaChrome?.avatarInset ?? 0) > 0, let peer else { return }
        let rect = ChatRowGeometry.avatarFrame(leftInset: leftInset, rowHeight: height, isBubbled: true)
        _ = ChatCompactChrome.addFilledAvatar(.init(peer: peer, message: firstMessage, frame: rect), to: &chrome)
    }

    var drawnMediaChrome: ChatLoomDrawnRowChrome {
        var chrome = ChatLoomDrawnRowChrome()
        chrome.account = context.account
        chrome.stamp = chromeStamp
        appendMediaChrome(to: &chrome)
        return chrome
    }
}
