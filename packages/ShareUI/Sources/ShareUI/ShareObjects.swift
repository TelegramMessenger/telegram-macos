import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Localization
import Postbox
import InAppSettings
import InputView
import ChatHistoryModel
import ChatUI
import ChatListUI
import MessageUtils
import TelegramContext
import TelegramTheme
import TelegramUtils
import Strings
import TelegramMediaUtils
import ChatModeTypes
import AppAnalytics

public class SharefilterCallbackObject: ShareObject {
    private let callback: (PeerId, Int64?) -> Signal<Never, NoError>
    private let limits: [String]
    public init(_ context: any AccountContextProtocol, limits: [String], callback: @escaping (PeerId, Int64?) -> Signal<Never, NoError>) {
        self.callback = callback
        self.limits = limits
        super.init(context)
    }

    public override var hasFolders: Bool {
        return false
    }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        if let peerId = peerIds.first {
            return callback(peerId, threadId) |> castError(String.self)
        } else {
            return .complete()
        }
    }

    public override func statusString(_ peer: Peer, presence: PeerStatusStringResult?, autoDeletion: Int32?) -> String? {
        if peer.id == context.peerId {
            return nil
        } else {
            return super.statusString(peer, presence: presence, autoDeletion: autoDeletion)
        }
    }

    public override func possibilityPerformTo(_ peer: Peer) -> Bool {
        if !canSendMessagesToPeer(.init(peer)) {
            return false
        }
        if peer.isBot {
            if !limits.contains("bots") {
                return false
            }
        }
        if peer.isUser {
            if !limits.contains("users") {
                return false
            }
        }
        if peer.isChannel {
            if !limits.contains("channels") {
                return false
            }
        }
        if peer.isGroup || peer.isSupergroup || peer.isGigagroup {
            if !limits.contains("groups") {
                return false
            }
        }
        return true
    }

    public override var multipleSelection: Bool {
        return false
    }
    public override var hasCaptionView: Bool {
        return false
    }
    public override var blockCaptionView: Bool {
        return true
    }
}

public class ShareChatContextResult: ShareObject, ShareDeliveryProviding {
    private let preparedMessage: PreparedInlineMessage
    public init(_ context: any AccountContextProtocol, preparedMessage: PreparedInlineMessage) {
        self.preparedMessage = preparedMessage
        super.init(context)
    }

    private func supportsPreparedResult(to peerId: PeerId) -> Bool {
        if peerId.namespace == Namespaces.Peer.SecretChat, case .widget = preparedMessage.result.message {
            return false
        }
        return true
    }

    public override func possibilityPerformTo(_ peer: Peer) -> Bool {
        return supportsPreparedResult(to: peer.id) && super.possibilityPerformTo(peer)
    }

    public override var messagesCount: Int { 1 }

    func outgoingMessageCount(comment: ChatTextInputState?) -> Int { 1 }

    func sharingAnalyticsContext(_ inherited: AnalyticsContext?) -> AnalyticsContext {
        return Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: inherited ?? Analytics.shared.unresolvedContext()).restricting(peerId: preparedMessage.botId)
    }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        return performWithResults(to: peerIds, threadId: threadId, comment: comment, sendPaidMessageStars: sendPaidMessageStars, analyticsContext: nil) |> ignoreValues
    }

    func performWithResults(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [PeerId: StarsAmount], analyticsContext: AnalyticsContext?) -> Signal<[ShareRecipientDelivery], String> {
        var origin = sharingAnalyticsContext(analyticsContext)
        var seen = Set<PeerId>()
        let peerIds = peerIds.filter { seen.insert($0).inserted }
        for id in peerIds { origin = origin.restricting(peerId: id) }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        guard !peerIds.isEmpty else { return .single([]) }
        let threadIds = self.threadIds
        let silent = withoutSound
        let scheduleTime = scheduleDate.map { Int32($0.timeIntervalSince1970) }
        let signals = peerIds.map { peerId -> Signal<ShareRecipientDelivery, NoError> in
            let threadId = threadIds[peerId] ?? threadId
            guard supportsPreparedResult(to: peerId),
                  let message = context.engine.messages.outgoingMessageWithChatContextResult(to: peerId, threadId: threadId, botId: preparedMessage.botId, result: preparedMessage.result, replyToMessageId: nil, replyToStoryId: nil, hideVia: false, silentPosting: silent, scheduleTime: scheduleTime, sendPaidMessageStars: sendPaidMessageStars[peerId], postpone: false, correlationId: nil) else {
                return .single(ShareRecipientDelivery(peerId: peerId, comment: nil, content: ShareDeliveryPart(expectedCount: 1, result: [nil])))
            }
            return shareFirstResult(enqueueMessages(account: context.account, peerId: peerId, messages: [message]) |> map { Optional($0) }, or: nil)
            |> map { ShareRecipientDelivery(peerId: peerId, comment: nil, content: ShareDeliveryPart(expectedCount: 1, result: $0)) }
        }
        return origin.preservingPresentation(combineLatest(signals) |> take(1) |> afterNext { [context] results in shareObserveDelivery(results, context: context) } |> castError(String.self))
    }

    public override var hasCaptionView: Bool {
        return false
    }

    public override var multipleSelection: Bool {
        return false
    }
}

public class ShareLinkObject: ShareObject, ShareDeliveryProviding {
    public let link: String
    public let text: String?
    public init(_ context: any AccountContextProtocol, link: String, text: String? = nil, defaultSelectedIds: Set<PeerId> = []) {
        self.link = link.removingPercentEncoding ?? link
        self.text = text
        super.init(context, defaultSelectedIds: defaultSelectedIds)
    }

    public override var messagesCount: Int {
        return 1
    }

    public override var hasLink: Bool {
        return true
    }

    public override func shareLink() {
        copyToClipboard(link)
    }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        return performWithResults(to: peerIds, threadId: threadId, comment: comment, sendPaidMessageStars: sendPaidMessageStars, analyticsContext: nil) |> ignoreValues
    }

    func outgoingMessageCount(comment: ChatTextInputState?) -> Int {
        return 1
    }

    func sharingAnalyticsContext(_ inherited: AnalyticsContext?) -> AnalyticsContext {
        return Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: inherited ?? Analytics.shared.unresolvedContext())
    }

    func performWithResults(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [PeerId: StarsAmount], analyticsContext: AnalyticsContext?) -> Signal<[ShareRecipientDelivery], String> {
        var origin = sharingAnalyticsContext(analyticsContext)
        var seen = Set<PeerId>()
        let peerIds = peerIds.filter { seen.insert($0).inserted }
        for id in peerIds { origin = origin.restricting(peerId: id) }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        guard !peerIds.isEmpty else { return .single([]) }
        let context = self.context
        let threadIds = self.threadIds
        var text = self.link
        if let comment, !comment.inputText.isEmpty { text += "\n\(comment.inputText)" }
        let signals = peerIds.map { peerId -> Signal<ShareRecipientDelivery, NoError> in
            let threadId = threadIds[peerId] ?? threadId
            let attributes = self.attributes(peerId, sendPaidMessageStars: sendPaidMessageStars[peerId])
            let enqueued = context.account.postbox.transaction { $0.getPeer(peerId) } |> mapToSignal { peer in
                let message = EnqueueMessage.message(text: text, attributes: attributes, inlineStickers: [:], mediaReference: nil, threadId: threadId, replyToMessageId: makeThreadReplySubject(peerId: peerId, threadId: threadId, isMonoforum: peer?.isMonoForum ?? false), replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                return enqueueMessages(account: context.account, peerId: peerId, messages: [message])
            }
            return shareFirstResult(enqueued |> map { Optional($0) }, or: nil)
            |> map { ShareRecipientDelivery(peerId: peerId, comment: nil, content: ShareDeliveryPart(expectedCount: 1, result: $0)) }
        }
        return origin.preservingPresentation(combineLatest(signals) |> take(1) |> afterNext { [context] results in shareObserveDelivery(results, context: context) } |> castError(String.self))
    }
}

public class ShareContactObject: ShareObject, ShareDeliveryProviding {
    public let user: TelegramUser
    public let media: Media
    public init(_ context: any AccountContextProtocol, user: TelegramUser) {
        self.user = user
        self.media = TelegramMediaContact(firstName: user.firstName ?? "", lastName: user.lastName ?? "", phoneNumber: user.phone ?? "", peerId: user.id, vCardData: nil)
        super.init(context)
    }

    public override var messagesCount: Int {
        return 1
    }

    public override func possibilityPerformTo(_ peer: Peer) -> Bool {
        return !excludePeerIds.contains(peer.id) && peer.canSendMessage(media: media)
    }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        return performWithResults(to: peerIds, threadId: threadId, comment: comment, sendPaidMessageStars: sendPaidMessageStars, analyticsContext: nil) |> ignoreValues
    }

    func sharingAnalyticsContext(_ inherited: AnalyticsContext?) -> AnalyticsContext {
        return Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: inherited ?? Analytics.shared.unresolvedContext()).restricting(peerId: user.id)
    }

    func performWithResults(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [PeerId: StarsAmount], analyticsContext: AnalyticsContext?) -> Signal<[ShareRecipientDelivery], String> {
        var origin = sharingAnalyticsContext(analyticsContext)
        var seen = Set<PeerId>()
        let peerIds = peerIds.filter { seen.insert($0).inserted }
        for id in peerIds { origin = origin.restricting(peerId: id) }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        guard !peerIds.isEmpty else { return .single([]) }
        let context = self.context
        let media = self.media
        let threadIds = self.threadIds
        let signals = peerIds.map { peerId -> Signal<ShareRecipientDelivery, NoError> in
            let threadId = threadIds[peerId] ?? threadId
            let attributes = self.attributes(peerId, sendPaidMessageStars: sendPaidMessageStars[peerId])
            return context.account.postbox.transaction { $0.getPeer(peerId) } |> mapToSignal { peer -> Signal<ShareRecipientDelivery, NoError> in
                let replyId = makeThreadReplySubject(peerId: peerId, threadId: threadId, isMonoforum: peer?.isMonoForum ?? false)
                let commentResult: Signal<ShareDeliveryPart?, NoError>
                if let comment, !comment.inputText.isEmpty {
                    let message = EnqueueMessage.message(text: comment.inputText, attributes: attributes, inlineStickers: [:], mediaReference: nil, threadId: threadId, replyToMessageId: replyId, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                    commentResult = shareFirstResult(enqueueMessages(account: context.account, peerId: peerId, messages: [message]) |> map { Optional($0) }, or: nil)
                    |> map { ShareDeliveryPart(expectedCount: 1, result: $0) }
                } else {
                    commentResult = .single(nil)
                }
                let message = EnqueueMessage.message(text: "", attributes: attributes, inlineStickers: [:], mediaReference: AnyMediaReference.standalone(media: media), threadId: threadId, replyToMessageId: replyId, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                let contactResult = shareFirstResult(enqueueMessages(account: context.account, peerId: peerId, messages: [message]) |> map { Optional($0) }, or: nil)
                return combineLatest(commentResult, contactResult)
                |> take(1)
                |> map { ShareRecipientDelivery(peerId: peerId, comment: $0, content: ShareDeliveryPart(expectedCount: 1, result: $1)) }
            }
        }
        return origin.preservingPresentation(combineLatest(signals) |> take(1) |> afterNext { [context] results in shareObserveDelivery(results, context: context) } |> castError(String.self))
    }
}

public class ShareCallbackObject: ShareObject {
    private let callback: ([PeerId]) -> Signal<Never, NoError>
    public init(_ context: any AccountContextProtocol, callback: @escaping ([PeerId]) -> Signal<Never, NoError>) {
        self.callback = callback
        super.init(context)
    }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        return callback(peerIds) |> castError(String.self)
    }
}

public class ShareCallbackPeerTypesObject: ShareObject {
    private let callback: ([PeerId]) -> Signal<Never, NoError>
    private let peerTypes: ReplyMarkupButtonAction.PeerTypes
    public init(_ context: any AccountContextProtocol, peerTypes: ReplyMarkupButtonAction.PeerTypes, callback: @escaping ([PeerId]) -> Signal<Never, NoError>) {
        self.callback = callback
        self.peerTypes = peerTypes
        super.init(context, limit: 1)
    }

    public override var hasFolders: Bool {
        return false
    }

    public override var multipleSelection: Bool {
        return false
    }
    public override var hasCaptionView: Bool {
        return false
    }
    public override var blockCaptionView: Bool {
        return true
    }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        return callback(peerIds) |> castError(String.self)
    }

    public override func possibilityPerformTo(_ peer: Peer) -> Bool {
        if self.peerTypes.isEmpty {
            return super.possibilityPerformTo(peer)
        }
        if peer.isUser {
            if peerTypes.contains(.users) {
                return canSendMessagesToPeer(.init(peer))
            }
        }
        if peer.isGroup || peer.isSupergroup || peer.isGigagroup {
            if peerTypes.contains(.groups) {
                return canSendMessagesToPeer(.init(peer))
            }
        }
        if peer.isChannel {
            if peerTypes.contains(.channels) {
                return canSendMessagesToPeer(.init(peer))
            }
        }
        if peer.isBot {
            if peerTypes.contains(.bots) {
                return canSendMessagesToPeer(.init(peer))
            }
        }
        return false
    }
}

public class ShareMessageObject: ShareObject, ShareDeliveryProviding {
    let messageIds: [MessageId]
    private let message: Message
    public let link: String?
    public var onCopyLink: (() -> Void)?
    private let exportLinkDisposable = MetaDisposable()

    public override var messagesCount: Int {
        return messageIds.count
    }

    public init(_ context: any AccountContextProtocol, _ message: Message, _ groupMessages: [Message] = []) {
        self.messageIds = groupMessages.isEmpty ? [message.id] : groupMessages.map { $0.id }
        self.message = message
        var peer = coreMessageMainPeer(message) as? TelegramChannel
        var messageId = message.id
        if let author = message.forwardInfo?.author as? TelegramChannel {
            peer = author
            messageId = message.forwardInfo?.sourceMessageId ?? message.id
        }
        if let peer = peer, let address = peer.username {
            switch peer.info {
            case .broadcast:
                self.link = context.meUrlPrefix + address + "/" + "\(messageId.id)"
            default:
                self.link = nil
            }
        } else {
            self.link = nil
        }
        super.init(context)
    }

    public override var hasLink: Bool {
        return link != nil
    }

    public override func shareLink() {
        if let link = link {
            exportLinkDisposable.set(context.engine.messages.exportMessageLink(peerId: messageIds[0].peerId, messageId: messageIds[0]).start(next: { [weak self] valueLink in
                copyToClipboard(valueLink ?? link)
                self?.onCopyLink?()
            }))
        }
    }

    deinit {
        exportLinkDisposable.dispose()
    }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        return performWithResults(to: peerIds, threadId: threadId, comment: comment, sendPaidMessageStars: sendPaidMessageStars, analyticsContext: nil) |> ignoreValues
    }

    func sharingAnalyticsContext(_ inherited: AnalyticsContext?) -> AnalyticsContext {
        var origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: inherited ?? Analytics.shared.unresolvedContext()).restricting(peerId: message.id.peerId)
        for id in messageIds { origin = origin.restricting(peerId: id.peerId) }
        return origin
    }

    func performWithResults(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [PeerId: StarsAmount], analyticsContext: AnalyticsContext?) -> Signal<[ShareRecipientDelivery], String> {
        var origin = sharingAnalyticsContext(analyticsContext)
        var seen = Set<PeerId>()
        let peerIds = peerIds.filter { seen.insert($0).inserted }
        for id in peerIds { origin = origin.restricting(peerId: id) }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        guard !self.messageIds.isEmpty, !peerIds.isEmpty else { return .single([]) }

        let context = self.context
        let messageIds = self.messageIds
        var signals: [Signal<ShareRecipientDelivery, NoError>] = []
        let date = self.scheduleDate
        let withoutSound = self.withoutSound
        let threadIds = self.threadIds
        for peerId in peerIds {
            let captionAttributes = self.attributes(peerId, sendPaidMessageStars: sendPaidMessageStars[peerId])
            let viewSignal: Signal<(Peer, PeerId?), NoError> = combineLatest(context.account.postbox.loadedPeerWithId(peerId), getCachedDataView(peerId: peerId, postbox: context.account.postbox))
            |> take(1)
            |> map { peer, cachedData in
                if let cachedData = cachedData as? CachedChannelData {
                    return (peer, cachedData.sendAsPeerId)
                } else {
                    return (peer, nil)
                }
            }

            let threadId = threadIds[peerId] ?? threadId

            let expectedCommentCount = comment?.inputText.isEmpty == false ? 1 : 0
            let unknown = ShareRecipientDelivery(peerId: peerId, comment: expectedCommentCount == 0 ? nil : ShareDeliveryPart(expectedCount: 1, result: nil), content: ShareDeliveryPart(expectedCount: messageIds.count, result: nil))
            let delivery = viewSignal |> mapToSignal { (peer, sendAs) -> Signal<ShareRecipientDelivery, NoError> in
                let origin = origin.restricting(peerId: peer.id)
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                let forward: Signal<[MessageId?], NoError> = Sender.forwardMessages(messageIds: messageIds, context: context, peerId: peerId, replyId: nil, threadId: threadId, silent: FastSettings.isChannelMessagesMuted(peerId) || withoutSound, atDate: date, sendAsPeerId: sendAs, sendPaidMessageStars: sendPaidMessageStars[peerId])
                var caption: Signal<[MessageId?], NoError>?
                if let comment = comment, !comment.inputText.isEmpty, peer.canSendMessage() {
                    let parsingUrlType: ParsingType
                    if peerId.namespace != Namespaces.Peer.SecretChat {
                        parsingUrlType = [.Hashtags]
                    } else {
                        parsingUrlType = [.Links, .Hashtags]
                    }

                    var attributes: [MessageAttribute] = [TextEntitiesMessageAttribute(entities: comment.messageTextEntities(parsingUrlType))]
                    attributes += captionAttributes
                    if let sendAs = sendAs {
                        attributes.append(SendAsMessageAttribute(peerId: sendAs))
                    }

                    caption = Sender.enqueue(message: EnqueueMessage.message(text: comment.inputText, attributes: attributes, inlineStickers: [:], mediaReference: nil, threadId: threadId, replyToMessageId: makeThreadReplySubject(peerId: peerId, threadId: threadId, isMonoforum: peer.isMonoForum), replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []), context: context, peerId: peerId)
                }
                let commentResult: Signal<ShareDeliveryPart?, NoError>
                if let caption {
                    commentResult = shareFirstResult(caption |> map { Optional($0) }, or: nil)
                    |> map { ShareDeliveryPart(expectedCount: 1, result: $0) }
                } else if expectedCommentCount > 0 {
                    commentResult = .single(ShareDeliveryPart(expectedCount: 1, result: [nil]))
                } else {
                    commentResult = .single(nil)
                }
                return origin.preservingPresentation(commentResult |> mapToSignal { commentResult in
                    shareFirstResult(forward |> map { Optional($0) }, or: nil)
                    |> map { ShareRecipientDelivery(peerId: peerId, comment: commentResult, content: ShareDeliveryPart(expectedCount: messageIds.count, result: $0)) }
                })
            }
            signals.append(shareFirstResult(delivery, or: unknown))
        }
        return origin.preservingPresentation(combineLatest(signals) |> take(1) |> afterNext { [context] results in shareObserveDelivery(results, context: context) } |> castError(String.self))
    }

    public override func possibilityPerformTo(_ peer: Peer) -> Bool {
        guard !peer.isSecretChat || !message.attributes.contains(where: { $0 is RichTextMessageAttribute }) else { return false }
        return message.possibilityForwardTo(peer)
    }
}

public class ShareStoryObject: ShareObject {
    private let media: Media
    private let _hasLink: Bool
    private let storyId: StoryId
    private let repostAction: () -> Void
    public init(_ context: any AccountContextProtocol, media: Media, hasLink: Bool, storyId: StoryId, additionTopItems: ShareAdditionItems?, repostAction: @escaping () -> Void) {
        self.media = media
        self._hasLink = hasLink
        self.storyId = storyId
        self.repostAction = repostAction
        super.init(context, additionTopItems: additionTopItems)
    }

    public override var messagesCount: Int {
        return 1
    }

    public override var hasLink: Bool {
        return _hasLink
    }

    public override func shareLink() {
        if _hasLink {
            let signal = context.engine.messages.exportStoryLink(peerId: storyId.peerId, id: storyId.id) |> deliverOnMainQueue
            _ = signal.start(next: { link in
                if let link = link {
                    copyToClipboard(link)
                }
            })
        }
    }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        let context = self.context
        var signals: [Signal<[MessageId?], NoError>] = []
        let attrs: (PeerId) -> [MessageAttribute] = { [weak self] peerId in
            return self?.attributes(peerId, sendPaidMessageStars: sendPaidMessageStars[peerId]) ?? []
        }
        let date = self.scheduleDate
        let withoutSound = self.withoutSound
        let threadIds = self.threadIds
        let media = self.media

        let needRepost = peerIds.contains(where: { $0.id._internalGetInt64Value() == 1000 && $0.namespace._internalGetInt32Value() == 7 })

        let peerIds = peerIds.filter { $0.id._internalGetInt64Value() != 1000 && $0.namespace._internalGetInt32Value() != 7 }

        if needRepost {
            self.repostAction()
        }

        for peerId in peerIds {
            let viewSignal: Signal<(Peer, PeerId?), NoError> = combineLatest(context.account.postbox.loadedPeerWithId(peerId), getCachedDataView(peerId: peerId, postbox: context.account.postbox))
            |> take(1)
            |> map { peer, cachedData in
                if let cachedData = cachedData as? CachedChannelData {
                    return (peer, cachedData.sendAsPeerId)
                } else {
                    return (peer, nil)
                }
            }

            let threadId = threadIds[peerId] ?? threadId

            signals.append(viewSignal |> mapToSignal { (peer, sendAs) in
                let forward: Signal<[MessageId?], NoError> = Sender.enqueue(media: media, context: context, peerId: peerId, replyId: makeThreadReplySubject(peerId: peerId, threadId: threadId, isMonoforum: peer.isMonoForum), threadId: threadId, silent: withoutSound, atDate: date)
                var caption: Signal<[MessageId?], NoError>?
                if let comment = comment, !comment.inputText.isEmpty, peer.canSendMessage() {
                    let parsingUrlType: ParsingType
                    if peerId.namespace != Namespaces.Peer.SecretChat {
                        parsingUrlType = [.Hashtags]
                    } else {
                        parsingUrlType = [.Links, .Hashtags]
                    }

                    var attributes: [MessageAttribute] = [TextEntitiesMessageAttribute(entities: comment.messageTextEntities(parsingUrlType))]
                    attributes += attrs(peerId)
                    if let sendAs = sendAs {
                        attributes.append(SendAsMessageAttribute(peerId: sendAs))
                    }
                    if withoutSound {
                        attributes.append(NotificationInfoMessageAttribute(flags: [.muted]))
                    }
                    if let date = date {
                        attributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: Int32(date.timeIntervalSince1970), repeatPeriod: nil))
                    }
                    caption = Sender.enqueue(message: EnqueueMessage.message(text: comment.inputText, attributes: attributes, inlineStickers: [:], mediaReference: nil, threadId: threadId, replyToMessageId: makeThreadReplySubject(peerId: peerId, threadId: threadId, isMonoforum: peer.isMonoForum), replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []), context: context, peerId: peerId)
                }
                if let caption = caption {
                    return caption |> then(forward)
                } else {
                    return forward
                }
            })
        }
        return combineLatest(signals)
        |> castError(String.self)
        |> ignoreValues
    }

    public override func possibilityPerformTo(_ peer: Peer) -> Bool {
        if peer.isSecretChat {
            return false
        } else if !peer.canSendMessage(false) {
            return false
        } else if let peer = peer as? TelegramChannel {
            if peer.hasBannedRights(.banSendMedia) {
                return false
            }
        }
        return true
    }
}

public final class ReplyForwardMessageObject: ShareObject {
    private let subject: EngineMessageReplySubject
    private let message: Message
    public init(_ context: any AccountContextProtocol, message: Message, subject: EngineMessageReplySubject) {
        self.subject = subject
        self.message = message
        super.init(context)
    }

    public override var messagesCount: Int {
        return 1
    }

    public override var multipleSelection: Bool {
        return false
    }

    public override func statusString(_ peer: Peer, presence: PeerStatusStringResult?, autoDeletion: Int32?) -> String? {
        return peer.id == context.peerId ? nil : presence?.status.string
    }

    public override func possibilityPerformTo(_ peer: Peer) -> Bool {
        let canSend = peer.canSendMessage(media: message.media.first)
        if peer.id.namespace == Namespaces.Peer.SecretChat {
            return false
        }
        return !excludePeerIds.contains(peer.id) && canSend
    }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        if let peerId = peerIds.first {
            let context = self.context
            let subject = self.subject
            let messageId = subject.messageId
            let peers = context.account.postbox.transaction { transaction -> Peer? in
                return transaction.getPeer(peerId)
            }

            let messages: Signal<[Message], NoError> = context.account.postbox.transaction { transaction in
                var list: [Message] = []
                if let message = transaction.getMessage(messageId) {
                    list.append(message)
                }
                return list
            }

            return combineLatest(messages, peers)
                |> deliverOnMainQueue
                |> castError(String.self)
                |> mapToSignal { messages, peer in
                    _ = messages.map { $0.id }

                    let navigation = self.context.bindings.rootNavigation()
                    if let peer = peer {
                        if threadId == nil, let controller = navigation.controller as? ChatInterfaceController, controller.chatInteraction.chatLocation == .peer(peerId) {
                            controller.chatInteraction.update({ current in
                                current.withoutSelectionState().updatedInterfaceState {
                                    $0.withUpdatedReplyMessageId(subject)
                                }
                            })
                        } else {
                            let initialAction: ChatInitialAction = .reply(subject, behavior: .automatic)

                            if let threadId = threadId {
                                return ForumUI.openTopic(threadId, peerId: peerId, context: context, animated: true, addition: true, initialAction: initialAction, isMonoforum: peer.isMonoForum) |> filter { $0 }
                                |> take(1)
                                |> ignoreValues
                                |> castError(String.self)
                            }

                            (navigation.controller as? ChatInterfaceController)?.chatInteraction.update({ $0.withoutSelectionState() })

                            var existed = false
                            navigation.enumerateControllers { controller, _ in
                                if let controller = controller as? ChatInterfaceController, controller.chatInteraction.peerId == peerId {
                                    existed = true
                                }
                                return existed
                            }
                            let authorization: Signal<Bool, NoError> = existed ? .single(true) : confirmLockdownChatSignal(context: context, peerId: peerId, scope: .extended)
                            return authorization
                            |> castError(String.self)
                            |> mapToSignal { confirmed -> Signal<Never, String> in
                                guard confirmed else { return .complete() }
                                guard let newone = existed
                                    ? AppActions.perform(.shareMakeChatController, context, (.peer(peerId), initialAction))
                                    : AppActions.perform(.shareMakeChatAdditionController, context, (.peer(peerId), initialAction)) else {
                                    return .complete()
                                }
                                navigation.push(newone)
                                return newone.ready.get() |> filter { $0 } |> take(1) |> ignoreValues |> castError(String.self)
                            }
                        }
                    }
                    return .complete()
                }
        }
        return .complete()
    }
}

public enum ForwardMessagesResult {
    case draftPrepared
    case destinationReady
    case accepted
    case partiallyAccepted
    case rejected
    case acceptanceUnknown
    case sourceUnavailable
    case targetUnavailable
    case restricted
    case completionUnknown
}

public final class ForwardMessagesObject: ShareObject {
    let messages: [Message]
    public let forwardingAnalyticsContext: AnalyticsContext

    public var messageIds: [MessageId] {
        return messages.map { $0.id }
    }
    private let album: Bool
    private let getMessages: (([MessageId], Bool) -> Signal<[Message], NoError>)?
    public convenience init(_ context: any AccountContextProtocol, messages: [Message], emptyPerformOnClose: Bool = false, album: Bool = false, getMessages: (([MessageId], Bool) -> Signal<[Message], NoError>)? = nil) {
        self.init(context, messages: messages, emptyPerformOnClose: emptyPerformOnClose, album: album, getMessages: getMessages, analyticsContext: nil)
    }

    public init(_ context: any AccountContextProtocol, messages: [Message], emptyPerformOnClose: Bool = false, album: Bool = false, getMessages: (([MessageId], Bool) -> Signal<[Message], NoError>)? = nil, analyticsContext: AnalyticsContext?) {
        var origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        for message in messages {
            if message.containsSecretMedia { origin = Analytics.shared.unresolvedContext() }
            origin = origin.restricting(peerId: message.id.peerId)
        }
        self.forwardingAnalyticsContext = origin
        self.messages = messages
        self.album = album
        self.getMessages = getMessages
        super.init(context, emptyPerformOnClose: emptyPerformOnClose)
    }

    public override var messagesCount: Int {
        return messages.count
    }

    public override var multipleSelection: Bool {
        return false
    }

    private var containsRichText: Bool {
        messages.contains { $0.attributes.contains { $0 is RichTextMessageAttribute } }
    }

    public override func possibilityPerformTo(_ peer: Peer) -> Bool {
        guard !peer.isSecretChat || !containsRichText else { return false }
        let canSend = messages.map {
            return peer.canSendMessage(media: $0.media.first)
        }.allSatisfy { $0 }
        return !excludePeerIds.contains(peer.id) && canSend
    }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        var origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: forwardingAnalyticsContext)
        for peerId in peerIds { origin = origin.restricting(peerId: peerId) }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        return origin.preservingPresentation(performForward(to: peerIds, threadId: threadId, comment: comment, sendPaidMessageStars: sendPaidMessageStars, analyticsContext: origin))
    }

    public func performObserved(to peerId: PeerId, threadId: Int64?) -> Signal<ForwardMessagesResult, String> {
        return performObserved(to: peerId, threadId: threadId, comment: nil, sendPaidMessageStars: [:])
    }

    public func performObserved(to peerId: PeerId, threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [PeerId: StarsAmount]) -> Signal<ForwardMessagesResult, String> {
        var origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: forwardingAnalyticsContext)
        origin = origin.restricting(peerId: peerId)
        return Signal { subscriber in
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            var observed = false
            let signal = self.performForward(to: [peerId], threadId: threadId, comment: comment, sendPaidMessageStars: sendPaidMessageStars, analyticsContext: origin, observedResult: { result in
                observed = true
                subscriber.putNext(result)
            })
            return origin.preservingPresentation(signal).start(error: { subscriber.putError($0) }, completed: {
                if !observed { subscriber.putNext(.completionUnknown) }
                subscriber.putCompletion()
            })
        }
    }

    private func performForward(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [PeerId: StarsAmount], analyticsContext: AnalyticsContext, observedResult: ((ForwardMessagesResult) -> Void)? = nil) -> Signal<Never, String> {
        if containsRichText, peerIds.contains(where: { $0.namespace == Namespaces.Peer.SecretChat }) {
            observedResult?(.restricted)
            return .complete()
        }
        if peerIds.count == 1 {
            let context = self.context
            let album = self.album
            let messageIds = self.messageIds
            let comment = comment != nil ? comment!.inputText.isEmpty ? nil : comment : nil
            let peers = context.account.postbox.transaction { transaction -> Peer? in
                for peerId in peerIds {
                    if let peer = transaction.getPeer(peerId) {
                        return peer
                    }
                }
                return nil
            }

            let messages: Signal<[Message], NoError>
            if let getMessages = self.getMessages {
                messages = getMessages(messageIds, album)
            } else {
                messages = context.account.postbox.transaction { transaction in
                    var list: [Message] = []
                    for messageId in messageIds {
                        if let messages = transaction.getMessageGroup(messageId), album {
                            list.append(contentsOf: messages)
                        } else if let message = transaction.getMessage(messageId) {
                            list.append(message)
                        }
                    }
                    return list
                }
            }

            return combineLatest(messages, peers)
                |> take(1)
                |> deliverOnMainQueue
                |> castError(String.self)
                |> mapToSignal { messages, peer in
                    var origin = analyticsContext
                    for message in messages {
                        if message.containsSecretMedia { origin = Analytics.shared.unresolvedContext() }
                        origin = origin.restricting(peerId: message.id.peerId)
                    }
                    if let peer { origin = origin.restricting(peerId: peer.id) }
                    let presentation = origin.beginPresentation()
                    defer { presentation.end() }
                    let messageIds = messages.map { $0.id }
                    guard !messageIds.isEmpty else { observedResult?(.sourceUnavailable); return .complete() }
                    if peer == nil { observedResult?(.targetUnavailable); return .complete() }
                    if peer?.isSecretChat == true, messages.contains(where: { $0.attributes.contains { $0 is RichTextMessageAttribute } }) {
                        observedResult?(.restricted)
                        return .complete()
                    }

                    if let peer = peer, peer.isChannel {
                        for message in messages {
                            if message.isPublicPoll {
                                observedResult?(.restricted)
                                return .fail(L.poll.forwardError)
                            }
                        }
                    }

                    let navigation = self.context.bindings.rootNavigation()
                    if let peerId = peerIds.first {
                        if peerId == context.peerId {
                            let commentResult: Signal<[MessageId?], NoError>
                            let expectedCommentCount: Int
                            if let comment = comment, !comment.inputText.isEmpty {
                                let parsingUrlType: ParsingType
                                if peerId.namespace != Namespaces.Peer.SecretChat {
                                    parsingUrlType = [.Hashtags]
                                } else {
                                    parsingUrlType = [.Links, .Hashtags]
                                }
                                let attributes: [MessageAttribute] = [TextEntitiesMessageAttribute(entities: comment.messageTextEntities(parsingUrlType))]
                                expectedCommentCount = 1
                                commentResult = Sender.enqueue(message: EnqueueMessage.message(text: comment.inputText, attributes: attributes, inlineStickers: [:], mediaReference: nil, threadId: threadId, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []), context: context, peerId: peerId)
                            } else {
                                expectedCommentCount = 0
                                commentResult = .single([])
                            }
                            let forwardResult = Sender.forwardMessages(messageIds: messageIds, context: context, peerId: context.account.peerId, replyId: nil, threadId: threadId)
                            let accepted = combineLatest(shareFirstResult(commentResult |> map(Optional.some), or: nil), shareFirstResult(forwardResult |> map(Optional.some), or: nil))
                            |> take(1)
                            |> deliverOnMainQueue
                            if let controller = context.bindings.rootNavigation().controller as? ChatInterfaceController {
                                controller.chatInteraction.update({ $0.withoutSelectionState() })
                            }
                            return origin.preservingPresentation(accepted)
                            |> map { commentIds, forwardedIds in
                                let delivery = ShareRecipientDelivery(peerId: peerId, comment: expectedCommentCount == 0 ? nil : ShareDeliveryPart(expectedCount: expectedCommentCount, result: commentIds), content: ShareDeliveryPart(expectedCount: messageIds.count, result: forwardedIds))
                                shareObserveDelivery([delivery], context: context)
                                switch delivery.status {
                                case .accepted:
                                    observedResult?(.accepted)
                                    delay(0.2, closure: {
                                        let presentation = origin.beginPresentation()
                                        defer { presentation.end() }
                                        _ = origin.preservingPresentation(showModalSuccess(for: context.window, icon: theme.icons.successModalProgress, delay: 1.0)).start()
                                    })
                                case .partial: observedResult?(.partiallyAccepted)
                                case .rejected: observedResult?(.rejected)
                                case .unknown, .notAttempted: observedResult?(.acceptanceUnknown)
                                }
                            }
                            |> ignoreValues
                            |> castError(String.self)
                        } else if let peer = peer, !peer.isCommunity {
                            let comment = peer.canSendMessage() ? comment : nil

                            if threadId == nil, let controller = navigation.controller as? ChatInterfaceController, controller.chatInteraction.chatLocation == .peer(peerId), controller.chatInteraction.mode == .history {
                                controller.inheritAnalyticsContext(origin)
                                controller.chatInteraction.update({ current in
                                    current.withoutSelectionState().updatedInterfaceState {
                                        $0.withUpdatedForwardMessageIds(messageIds).withUpdatedInputState(comment ?? current.effectiveInput)
                                    }
                                })
                                observedResult?(.draftPrepared)
                            } else {
                                let initialAction: ChatInitialAction = .forward(messageIds: messageIds, text: comment, behavior: .automatic)

                                if let threadId = threadId {
                                    return ForumUI.openTopic(threadId, peerId: peerId, context: context, animated: true, addition: true, initialAction: initialAction, isMonoforum: peer.isMonoForum, analyticsContext: origin) |> filter { $0 }
                                    |> take(1)
                                    |> beforeNext { _ in observedResult?(.destinationReady) }
                                    |> ignoreValues
                                    |> castError(String.self)
                                }

                                (navigation.controller as? ChatInterfaceController)?.chatInteraction.update({ $0.withoutSelectionState() })

                                var existed = false
                                navigation.enumerateControllers { controller, _ in
                                    if let controller = controller as? ChatInterfaceController, controller.chatInteraction.peerId == peerId {
                                        existed = true
                                    }
                                    return existed
                                }
                                let authorization: Signal<Bool, NoError> = existed ? .single(true) : confirmLockdownChatSignal(context: context, peerId: peerId, scope: .extended)
                                return authorization
                                |> castError(String.self)
                                |> mapToSignal { confirmed -> Signal<Never, String> in
                                    guard confirmed else {
                                        observedResult?(.restricted)
                                        return .complete()
                                    }
                                    let presentation = origin.beginPresentation()
                                    defer { presentation.end() }
                                    guard let newone = existed
                                        ? AppActions.perform(.shareMakeChatController, context, (.peer(peerId), initialAction))
                                        : AppActions.perform(.shareMakeChatAdditionController, context, (.peer(peerId), initialAction)) else {
                                        return .complete()
                                    }
                                    newone.inheritAnalyticsContext(origin)
                                    navigation.push(newone)

                                    return origin.preservingPresentation(newone.ready.get() |> filter { $0 } |> take(1) |> beforeNext { _ in observedResult?(.destinationReady) } |> ignoreValues |> castError(String.self))
                                }
                            }
                        }
                    } else {
                        if let controller = navigation.controller as? ChatInterfaceController {
                            controller.inheritAnalyticsContext(origin)
                            controller.chatInteraction.update({ $0.withoutSelectionState().updatedInterfaceState({ $0.withUpdatedForwardMessageIds(messageIds) }) })
                        }
                    }
                    return .complete()
                }
        } else {
            let navigation = self.context.bindings.rootNavigation()

            if let controller = navigation.controller as? ChatInterfaceController {
                controller.chatInteraction.update({ $0.withoutSelectionState() })
            }

            let context = self.context
            let messageIds = self.messageIds
            var signals: [Signal<[MessageId?], NoError>] = []
            let attrs: (PeerId) -> [MessageAttribute] = { [weak self] peerId in
                return self?.attributes(peerId, sendPaidMessageStars: sendPaidMessageStars[peerId]) ?? []
            }
            let date = self.scheduleDate
            let withoutSound = self.withoutSound
            for peerId in peerIds {
                let viewSignal: Signal<(Peer, PeerId?), NoError> = combineLatest(context.account.postbox.loadedPeerWithId(peerId), getCachedDataView(peerId: peerId, postbox: context.account.postbox))
                |> take(1)
                |> map { peer, cachedData in
                    if let cachedData = cachedData as? CachedChannelData {
                        return (peer, cachedData.sendAsPeerId)
                    } else {
                        return (peer, nil)
                    }
                }
                let threadId = threadIds[peerId] ?? threadId

                signals.append(viewSignal |> mapToSignal { (peer, sendAs) in
                    let origin = analyticsContext.restricting(peerId: peer.id)
                    let presentation = origin.beginPresentation()
                    defer { presentation.end() }
                    let forward: Signal<[MessageId?], NoError> = Sender.forwardMessages(messageIds: messageIds, context: context, peerId: peerId, replyId: nil, threadId: threadId, silent: FastSettings.isChannelMessagesMuted(peerId) || withoutSound, atDate: date, sendAsPeerId: sendAs, sendPaidMessageStars: sendPaidMessageStars[peerId])
                    var caption: Signal<[MessageId?], NoError>?
                    if let comment = comment, !comment.inputText.isEmpty, peer.canSendMessage() {
                        let parsingUrlType: ParsingType
                        if peerId.namespace != Namespaces.Peer.SecretChat {
                            parsingUrlType = [.Hashtags]
                        } else {
                            parsingUrlType = [.Links, .Hashtags]
                        }

                        var attributes: [MessageAttribute] = [TextEntitiesMessageAttribute(entities: comment.messageTextEntities(parsingUrlType))]
                        attributes += attrs(peerId)
                        if let sendAs = sendAs {
                            attributes.append(SendAsMessageAttribute(peerId: sendAs))
                        }

                        caption = Sender.enqueue(message: EnqueueMessage.message(text: comment.inputText, attributes: attributes, inlineStickers: [:], mediaReference: nil, threadId: threadId, replyToMessageId: makeThreadReplySubject(peerId: peerId, threadId: threadId, isMonoforum: peer.isMonoForum), replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []), context: context, peerId: peerId)
                    }
                    if let caption = caption {
                        return origin.preservingPresentation(caption |> then(forward))
                    } else {
                        return origin.preservingPresentation(forward)
                    }
                })
            }
            return combineLatest(signals)
            |> castError(String.self)
            |> ignoreValues
        }
    }

    public override var searchPlaceholderKey: String {
        return "ShareModal.Search.ForwardPlaceholder"
    }
}

func shareAIContent(_ share: ShareObject) -> ShareAIContent? {
    if let share = share as? ForwardMessagesObject, !share.messageIds.isEmpty {
        return .messages(share.messageIds)
    }
    if let share = share as? ShareMessageObject, !share.messageIds.isEmpty {
        return .messages(share.messageIds)
    }
    if let share = share as? ShareLinkObject {
        let text = [share.text, share.link].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
        return text.isEmpty ? nil : .text(text)
    }
    return nil
}

func canDisplaySharePeer(_ peer: Peer, share: ShareObject) -> Bool {
    if peer.isCommunity {
        return share.selectTopics || share.canSelectCommunity
    }
    return share.possibilityPerformTo(peer)
}

private var shareAIBadges: [UInt32: CGImage] = [:]

func shareAIBadge(background: NSColor) -> CGImage? {
    let key = background.argb
    if let cached = shareAIBadges[key] {
        return cached
    }
    let image = generateImage(NSMakeSize(18, 18), rotatedContext: { size, ctx in
        let rect = CGRect(origin: .zero, size: size)
        ctx.clear(rect)
        ctx.setFillColor(background.cgColor)
        ctx.fillEllipse(in: rect)
        let inner = rect.insetBy(dx: 2, dy: 2)
        ctx.saveGState()
        ctx.addEllipse(in: inner)
        ctx.clip()
        let colors = [NSColor(rgb: 0x8f6bff).cgColor, NSColor(rgb: 0xe85d9a).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: inner.minX, y: inner.maxY), end: CGPoint(x: inner.maxX, y: inner.minY), options: [])
        }
        ctx.restoreGState()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.beginPath()
        for index in 0 ..< 8 {
            let angle = CGFloat(index) * .pi / 4 - .pi / 2
            let radius: CGFloat = index % 2 == 0 ? 4.6 : 1.3
            let point = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            if index == 0 {
                ctx.move(to: point)
            } else {
                ctx.addLine(to: point)
            }
        }
        ctx.closePath()
        ctx.fillPath()
    })
    shareAIBadges[key] = image
    return image
}
