import Foundation
import ChatCore
import HostedRows; import PlatformServices
import Localization
import TelegramCore
import TelegramContext
import TelegramTheme

protocol ChatCompactMediaChromeRow: ChatFloatingAvatarRow, ChatCompactVerifiedRow {
    var parent: EngineRawMessage { get }
    var listChrome: ChatCompactChrome.List? { get }
    var mediaChrome: ChatCompactChrome.Layout? { get }
    var chromeBubble: CGRect { get }
    var chromeContent: CGRect { get }
    var chromeHeaderLeading: CGFloat { get }
    var chromeStamp: CGRect { get }
    var forwardHeader: ChatCompactForward.Header? { get }
    var mediaHeader: ChatCompactChrome.Header? { get }
    var delivery: ChatCompactChrome.Delivery? { get }
    var comments: ChatCompactChrome.Comments? { get }
    var commentsBorder: Bool { get }
    var commentsOverlay: Bool { get }
    var commentsOverlayRound: Bool { get }
    var markup: ChatCompactChrome.Markup? { get }
}

extension ChatCompactChrome {
    struct Delivery {
        var clock: ChatLoomDrawnRowChrome.Clock?
        var failed: ChatLoomTextBubble.Check?

        static func state(_ messages: [EngineRawMessage], updating: Bool) -> (sending: Bool, failed: Bool) {
            var sending = updating
            for message in messages {
                if message.flags.contains(.Failed) { return (false, true) }
                sending = sending || message.flags.contains(.Unsent)
                if ChatMessageEligibility.hasPrivateNamespace(message.id) {
                    let state = message.attributes.lazy.compactMap { ($0 as? EphemeralOutgoingMessageAttribute)?.state }.first
                    if state == .failed { return (false, true) }
                    sending = sending || state == .sending || message.flags.contains(.Sending)
                }
            }
            return (sending, false)
        }

        static func make(_ frames: ChatCompactRowGeometry.RightFrames, stamp: CGRect, look: ChatHistoryStatus.Look) -> Delivery? {
            make(sending: frames.sending?.offsetBy(dx: stamp.minX, dy: stamp.minY),
                 failed: frames.failed?.offsetBy(dx: stamp.minX, dy: stamp.minY), look: look)
        }

        static func make(sending: CGRect?, failed: CGRect?, look: ChatHistoryStatus.Look) -> Delivery? {
            guard sending != nil || failed != nil else { return nil }
            let clock = sending.flatMap { frame in look.clock.map { (frame: frame, face: $0.face, hour: $0.hour, minute: $0.minute) } }
            let mark = failed.flatMap { frame in look.icon("failedIcon").map { ChatLoomTextBubble.Check(image: $0, frame: frame) } }
            return Delivery(clock: clock, failed: mark)
        }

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

extension ChatHistoryMessageRow {
    var hiddenSpoiler: EngineMessage.Id? {
        guard let message = (self as? ChatCompactMediaItem)?.captionMessage ?? message, !chatInteraction.presentation.interfaceState.revealedSpoilers.contains(message.id) else { return nil }
        func hidden(_ entities: [MessageTextEntity]) -> Bool { entities.contains { $0.type == .Spoiler } }
        if let poll = message.media.first as? TelegramMediaPoll, hidden(poll.textEntities) || poll.options.contains(where: { hidden($0.entities) }) { return message.id }
        return hidden(message.shownText.entities) ? message.id : nil
    }

    var spoilerActions: [PlatformAccessibilityAction] {
        hiddenSpoiler.map { id in [PlatformAccessibilityAction(L.textView.transformSpoiler) { [weak chatInteraction] in
            chatInteraction?.revealSpoiler(id) != nil
        }] } ?? []
    }

    func drawnActions(_ buttons: [(String?, String)] = [], markup: ChatCompactChrome.Markup?, comments: ChatCompactChrome.Comments?, reservingMenu: Bool = true, press: @escaping (String) -> Bool) -> [PlatformAccessibilityAction] {
        guard chatInteraction.mode != .preview, chatInteraction.presentation.selectionState == nil else { return [] }
        lazy var menuTitle = L.voiceOver.messageContextOpenMessageMenu
        func actionName(_ title: String) -> String {
            guard reservingMenu, title == menuTitle else { return title }
            return "\(translate(key: "RichTextEditor.ButtonEditorTitle", [])) — \(title)"
        }
        let keys = (markup?.rows ?? []).enumerated().flatMap { row, buttons in buttons.enumerated().map { (Optional($0.element.source.button.title.fixed), "markup:\(row):\($0.offset)") } }
        let actions = (buttons + keys).compactMap { title, anchor in title.map { PlatformAccessibilityAction(actionName($0)) { press(anchor) } } }
        return actions + (comments.map { comments in [PlatformAccessibilityAction(actionName(comments.text)) { [weak chatInteraction] in
            ChatCompactChrome.openComments(comments, interaction: chatInteraction)
        }] } ?? [])
    }

    func messageActions(_ drawn: [PlatformAccessibilityAction], canReply: (EngineRawMessage) -> Bool) -> [PlatformAccessibilityAction]? {
        guard let message, chatInteraction.presentation.selectionState == nil else { return nil }
        var actions = spoilerActions + drawn
        if canOpenChatMenu(for: message, interaction: chatInteraction) {
            actions.append(PlatformAccessibilityAction(L.voiceOver.messageContextOpenMessageMenu) { [weak self] in
                guard let self else { return false }
                if let view { return view.accessibilityPerformShowMenu() }
                guard let list = (chatHistory?.surface as? ChatLoomHistoryListHost)?.list,
                      let key = list.drawnKey(for: self), list.item(for: key) === self else { return false }
                return list.interaction.native?.showMenu(key: key) ?? false
            })
        }
        if chatInteraction.presentation.canReplyInRestrictedMode, canReply(message) {
            actions.append(PlatformAccessibilityAction(L.voiceOver.messageContextReply) { [weak self] in
                self?.historyRowActions.reply() ?? false
            })
        }
        return actions
    }
}

extension ChatFloatingAvatarRow {
    func openInfo() {
        guard let peer, peer.id.id._internalGetInt64Value() != 0, let message = firstMessage else { return }
        context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [.init(message)])
        chatInteraction.openInfoFromMessage(peer.id, !(peer is TelegramUser), nil, nil, message: message)
    }
}

extension ChatCompactMediaChromeRow {
    func menuAndReplyActions(checkPrivateReply: Bool = true) -> [PlatformAccessibilityAction]? {
        let actions = drawnActions(markup: markup, comments: comments) { [weak self] in self?.activate($0) ?? false }
        return messageActions(actions) { !checkPrivateReply || ChatMessageEligibility.allowsPrivateReply(EngineMessage($0), accountPeerId: context.peerId) }
    }

    var firstMessage: EngineRawMessage? { parent }
    var historyChannelCommentButton: Bool? { nil }
    var forwardHeader: ChatCompactForward.Header? { nil }
    var mediaHeader: ChatCompactChrome.Header? { mediaChrome?.header }
    var chromeHeaderLeading: CGFloat { 0 }
    var delivery: ChatCompactChrome.Delivery? { nil }
    var commentsBorder: Bool { true }
    var commentsOverlay: Bool { false }
    var commentsOverlayRound: Bool { false }
    var markup: ChatCompactChrome.Markup? { nil }

    func activate(_ anchor: String) -> Bool {
        ChatCompactChrome.activateMarkup(anchor, markup: markup, message: EngineMessage(parent), interaction: chatInteraction) ?? false
    }

    func openCompactComments() -> Bool {
        ChatCompactChrome.openComments(comments, interaction: chatInteraction)
    }
    var compactVerification: EngineRawPeer? { mediaHeader?.verification }
    var peer: EngineRawPeer? { listChrome?.peer ?? mediaChrome?.peer }
    var leftInset: CGFloat { ChatCompactRowGeometry.leftInset + (mediaChrome?.monoforumInset ?? listChrome?.leadingInset ?? 0) }
    var nameHide: String? { nil }
    var canHasFloatingPhoto: Bool {
        guard !chatInteraction.mode.isSavedMode else { return false }
        if let listChrome { return isIncoming && listChrome.showsAvatar }
        return (mediaChrome?.avatarInset ?? 0) > 0 || mediaChrome?.showsWideAvatar(rowWidth: width) == true
    }
    var isSharable: Bool { listChrome?.share ?? (mediaChrome?.channel?.share == true || mediaChrome?.forwardShare == true || mediaChrome?.botShare == true) }

    func shareCompactMedia() -> Bool {
        guard isSharable, let message = firstMessage else { return false }
        var origin = chatInteraction.captureAnalyticsContext(sourcePeerId: message.id.peerId)
        let group = messages.count > 1 ? messages : []
        for message in group { origin = origin.restricting(peerId: message.id.peerId) }
        origin.withPresentation { ChatHistoryUIHooks.showShareMessagesObserved(context, message, groupedMessages: group, analyticsContext: origin) }
        return true
    }

    func appendMediaChrome(to chrome: inout ChatLoomDrawnRowChrome) {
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
                chrome.addVerification(peer, message: message, color: ChatAuthorVerification.color(incoming: isIncoming, bubbled: isBubbled, presentation: presentation), frame: rect)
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
        mediaChrome.marks?.append(to: &chrome, row: self, at: chromeStamp)
        ChatCompactChrome.shareButton(bubble: chromeBubble, stamp: chromeStamp, presentation: presentation, scale: presentation.scaleFactor,
                                      shares: isSharable, source: mediaChrome.source != nil, pinned: chatInteraction.showsPinnedMessageSource, incoming: isIncoming).map { chrome.addShare($0) }
        if isBubbled, let comments {
            if commentsOverlay {
                _ = ChatCompactChrome.addOverlay(comments, stamp: chromeStamp, round: commentsOverlayRound, presentation: presentation, into: &chrome)
            } else {
                _ = chrome.addComments(comments.drawn(bubbleMode: true, drawBorder: commentsBorder), bubble: chromeBubble, leading: isIncoming)
            }
        }
        appendLogAvatar(to: &chrome)
    }

    func appendLogAvatar(to chrome: inout ChatLoomDrawnRowChrome) {
        guard ChatCompactChrome.fillsPhoto(chatInteraction), isBubbled, (mediaChrome?.avatarInset ?? 0) > 0, let peer else { return }
        let rect = ChatRowGeometry.avatarFrame(leftInset: leftInset, rowHeight: height - bubbleGapDelta, isBubbled: true)
        _ = ChatCompactChrome.addFilledAvatar(.init(peer: peer, message: firstMessage, frame: rect), row: self, to: &chrome)
    }

    var drawnMediaChrome: ChatLoomDrawnRowChrome {
        var chrome = ChatLoomDrawnRowChrome(account: context.account, stamp: chromeStamp)
        appendMediaChrome(to: &chrome)
        return chrome
    }
}
