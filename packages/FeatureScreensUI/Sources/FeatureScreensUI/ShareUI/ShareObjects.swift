import ChatCore
import InputDataUI; import ChatHistoryModel
import AppAnalytics
import ChatModeTypes
import Foundation
import InAppSettings
import InputView
import LoomCore
import Postbox
import SwiftSignalKit
import LoomUI; import PlatformServices
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

func shareAnalyticsContext(_ context: any AccountContextProtocol, inherited: AnalyticsContext? = nil, restricting peerIds: [PeerId] = []) -> AnalyticsContext {
    var origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: inherited ?? Analytics.shared.unresolvedContext())
    for id in peerIds { origin = origin.restricting(peerId: id) }
    return origin
}

func shareObject(_ request: ShareRequest, context: any AccountContextProtocol, origin: AnalyticsContext?) -> ShareObject {
    switch request {
    case let .messages(message, group, copied):
        let share = ShareMessageObject(context, message, group)
        share.onCopyLink = copied
        return share
    case let .forward(messages, lookup): return ForwardMessagesObject(context, messages: messages, getMessages: lookup, analyticsContext: origin)
    case let .reply(message, subject, reset):
        let share = ReplyForwardMessageObject(context, message: message, subject: subject)
        share.resetCurrent = reset
        return share
    case let .story(media, id, hasLink, repost):
        let own = ShareAdditionItems(items: [.init(peer: TelegramStoryRepostPeerObject(), status: L.story.repostToMy)], topSeparator: "", bottomSeparator: "", selectable: false)
        return ShareStoryObject(context, media: media, hasLink: hasLink, storyId: id, additionTopItems: own, repostAction: repost)
    case let .recipients(chosen): return ShareCallbackObject(context) { chosen($0); return .complete() }
    case let .chat(types, chosen): return ShareCallbackPeerTypesObject(context, peerTypes: types) { $0.first.map(chosen); return .complete() }
    case let .topic(kinds, chosen): return SharefilterCallbackObject(context, limits: kinds) { chosen($0, $1); return .complete() }
    }
}

private func restrictingAnalytics(_ base: AnalyticsContext, for messages: [Message]) -> AnalyticsContext {
    var origin = base
    for message in messages {
        if message.containsSecretMedia { origin = Analytics.shared.unresolvedContext() }
        origin = origin.restricting(peerId: message.id.peerId)
    }
    return origin
}

private func makeEnqueueMessage(text: String, attributes: [MessageAttribute], media: Media? = nil, threadId: Int64?, replyTo: EngineMessageReplySubject?) -> EnqueueMessage {
    .message(text: text, attributes: attributes, inlineStickers: [:], mediaReference: media.map(AnyMediaReference.standalone), threadId: threadId, replyToMessageId: replyTo, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
}

private func shareEnqueuePart(_ signal: Signal<[MessageId?], NoError>, expectedCount: Int = 1) -> Signal<ShareDeliveryPart, NoError> {
    shareFirstResult(signal |> map(Optional.some), or: nil) |> map { ShareDeliveryPart(expectedCount: expectedCount, result: $0) }
}

private func optionalCommentPart(_ signal: Signal<[MessageId?], NoError>?, fallback: ShareDeliveryPart? = nil) -> Signal<ShareDeliveryPart?, NoError> {
    signal.map { shareEnqueuePart($0) |> map(Optional.some) } ?? .single(fallback)
}

private func shareDeliverBatch(context: any AccountContextProtocol, origin baseOrigin: AnalyticsContext, peerIds: [PeerId], canDeliver: Bool = true, deliver: (AnalyticsContext, PeerId) -> Signal<ShareRecipientDelivery, NoError>) -> Signal<[ShareRecipientDelivery], String> {
    var seen = Set<PeerId>()
    let uniquePeerIds = peerIds.filter { seen.insert($0).inserted }
    var origin = baseOrigin
    for id in uniquePeerIds { origin = origin.restricting(peerId: id) }
    return origin.withPresentation {
        guard canDeliver, !uniquePeerIds.isEmpty else { return .single([]) }
        let signals = uniquePeerIds.map { deliver(origin, $0) }
        return origin.preservingPresentation(combineLatest(signals) |> take(1) |> afterNext { [context] in shareObserveDelivery($0, context: context) } |> castError(String.self))
    }
}

func shareLinkText(_ link: String, comment: ChatTextInputState?) -> ChatTextInputState {
    let comment = comment ?? ChatTextInputState(), offset = link.utf16.count + 1
    return ChatTextInputState(inputText: comment.inputText.isEmpty ? link : "\(link)\n\(comment.inputText)", selectionRange: 0 ..< 0, attributes: comment.attributes.map { $0.updateRange($0.range.lowerBound + offset ..< $0.range.upperBound + offset) })
}

private func enqueueShareComment(context: any AccountContextProtocol, peerId: PeerId, threadId: Int64?, comment: ChatTextInputState?, baseAttributes: [MessageAttribute] = [], replyTo: EngineMessageReplySubject? = nil) -> Signal<[MessageId?], NoError>? {
    guard let comment, !comment.inputText.isEmpty else { return nil }
    let parsingUrlType: [MessageTextEntityType] = peerId.namespace != Namespaces.Peer.SecretChat ? [.Hashtag] : [.Url, .Hashtag]
    let attributes: [MessageAttribute] = [TextEntitiesMessageAttribute(entities: comment.messageTextEntities(parsingUrlType))] + baseAttributes
    return Sender.enqueue(messages: [makeEnqueueMessage(text: comment.inputText, attributes: attributes, threadId: threadId, replyTo: replyTo)], context: context, peerId: peerId) |> deliverOnMainQueue
}

private extension ShareObject {
    func forward(_ messageIds: [MessageId], with comment: ChatTextInputState?, to peerId: PeerId, threadId: Int64?, paidStars: StarsAmount?, options: ChatForwardOptions = .init(), origin: AnalyticsContext) -> Signal<ShareRecipientDelivery, NoError> {
        let context = self.context, date = scheduleDate, repeatPeriod = scheduleRepeatPeriod, withoutSound = self.withoutSound, attributes = self.attributes(peerId, sendPaidMessageStars: paidStars)
        let hasComment = comment?.inputText.isEmpty == false
        return context.account.postbox.loadedPeerWithId(peerId) |> mapToSignal { peer in
            let origin = origin.restricting(peerId: peer.id)
            return origin.withPresentation {
                let forward = Sender.forwardMessages(messageIds: messageIds, context: context, peerId: peerId, threadId: threadId, hideNames: options.hideNames, hideCaptions: options.hideCaptions, silent: FastSettings.isChannelMessagesMuted(peerId) || withoutSound, atDate: date, repeatPeriod: repeatPeriod, sendPaidMessageStars: paidStars)
                let caption = peer.canSendMessage() ? enqueueShareComment(context: context, peerId: peerId, threadId: threadId, comment: comment, baseAttributes: attributes, replyTo: makeThreadReplySubject(peerId: peerId, threadId: threadId, isMonoforum: peer.isMonoForum)) : nil
                let commentResult = optionalCommentPart(caption, fallback: hasComment ? ShareDeliveryPart(expectedCount: 1, result: [nil]) : nil)
                return origin.preservingPresentation(commentResult |> mapToSignal { commentPart in
                    shareEnqueuePart(forward, expectedCount: messageIds.count)
                    |> map { ShareRecipientDelivery(peerId: peerId, comment: commentPart, content: $0) }
                })
            }
        }
    }
}

public class SelectCallbackObject: ShareObject {
    private let callback: ([PeerId]) -> Signal<Never, NoError>, limitReachedText: String
    public init(_ context: any AccountContextProtocol, defaultSelectedIds: Set<PeerId>, additionTopItems: ShareAdditionItems?, limit: Int?, limitReachedText: String, callback: @escaping ([PeerId]) -> Signal<Never, NoError>, excludePeerIds: Set<PeerId> = Set()) {
        (self.callback, self.limitReachedText) = (callback, limitReachedText)
        super.init(context, excludePeerIds: excludePeerIds, defaultSelectedIds: defaultSelectedIds, additionTopItems: additionTopItems, limit: limit)
    }

    public override var selectTopics: Bool { false }
    public override var canSelectCommunity: Bool { true }
    public override var hasFolders: Bool { false }
    public override var hasCaptionView: Bool { false }
    public override var blockCaptionView: Bool { true }
    public override var searchPlaceholderKey: String { "ChatList.Add.Placeholder" }
    public override var interactionOk: String { L.chatList.filterAddDone }
    public override var alwaysEnableDone: Bool { true }
    public override func possibilityPerformTo(_ peer: Peer) -> Bool { !(peer is TelegramSecretChat) }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        callback(peerIds) |> castError(String.self)
    }

    public override func limitReached() {
        if !context.isPremium { AppActions.perform(.featureShowPremiumLimit, context, (.chatInFolders, nil)) }
        else { LoomAppUI.info(limitReachedText, for: context.window) }
    }
}

public class SharefilterCallbackObject: ShareObject {
    private let callback: (PeerId, Int64?) -> Signal<Never, NoError>, limits: [String]
    public init(_ context: any AccountContextProtocol, limits: [String], callback: @escaping (PeerId, Int64?) -> Signal<Never, NoError>) {
        (self.callback, self.limits) = (callback, limits)
        super.init(context)
    }

    public override var hasFolders: Bool { false }
    public override var multipleSelection: Bool { false }
    public override var hasCaptionView: Bool { false }
    public override var blockCaptionView: Bool { true }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        peerIds.first.map { callback($0, threadId) |> castError(String.self) } ?? .complete()
    }

    public override func statusString(_ peer: Peer, presence: PeerStatusStringResult?, autoDeletion: Int32?) -> String? {
        peer.id == context.peerId ? nil : super.statusString(peer, presence: presence, autoDeletion: autoDeletion)
    }

    public override func possibilityPerformTo(_ peer: Peer) -> Bool {
        guard canSendMessagesToPeer(.init(peer)) else { return false }
        return [(peer.isBot, "bots"), (peer.isUser && !peer.isBot, "users"), (peer.isChannel, "channels"), (peer.isGroup || peer.isSupergroup || peer.isGigagroup, "groups")].allSatisfy { !$0.0 || limits.contains($0.1) }
    }
}

public class ShareDeliveryObject: ShareObject {
    var analyticsRestrictedPeerIds: [PeerId] { [] }
    func outgoingMessageCount(comment: ChatTextInputState?) -> Int { messagesCount + (comment?.inputText.isEmpty == false ? 1 : 0) }
    func sharingAnalyticsContext(_ inherited: AnalyticsContext?) -> AnalyticsContext { shareAnalyticsContext(context, inherited: inherited, restricting: analyticsRestrictedPeerIds) }

    func performWithResults(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [PeerId: StarsAmount], analyticsContext: AnalyticsContext?) -> Signal<[ShareRecipientDelivery], String> {
        .single([])
    }

    func deliverStoredPeers(to peerIds: [PeerId], threadId: Int64?, sendPaidMessageStars: [PeerId: StarsAmount], origin: AnalyticsContext, deliver: @escaping (PeerId, Int64?, EngineMessageReplySubject?, [MessageAttribute], StarsAmount?) -> Signal<ShareRecipientDelivery, NoError>) -> Signal<[ShareRecipientDelivery], String> {
        let context = self.context, threadIds = self.threadIds
        return shareDeliverBatch(context: context, origin: origin, peerIds: peerIds) { _, peerId in
            let resolvedThreadId = threadIds[peerId] ?? threadId, stars = sendPaidMessageStars[peerId]
            let attributes = self.attributes(peerId, sendPaidMessageStars: stars)
            return context.engine.storedPeer(peerId) |> mapToSignal { peer in
                let replyId = makeThreadReplySubject(peerId: peerId, threadId: resolvedThreadId, isMonoforum: peer?.isMonoForum ?? false)
                return deliver(peerId, resolvedThreadId, replyId, attributes, stars)
            }
        }
    }
}

public class ShareChatContextResult: ShareDeliveryObject {
    private let preparedMessage: PreparedInlineMessage
    public init(_ context: any AccountContextProtocol, preparedMessage: PreparedInlineMessage) {
        self.preparedMessage = preparedMessage
        super.init(context)
    }
    private func supportsPreparedResult(to peerId: PeerId) -> Bool {
        if peerId.namespace == Namespaces.Peer.SecretChat, case .widget = preparedMessage.result.message { return false }
        return true
    }

    public override var messagesCount: Int { 1 }
    public override var hasCaptionView: Bool { false }
    public override var multipleSelection: Bool { false }
    override func outgoingMessageCount(comment: ChatTextInputState?) -> Int { 1 }
    public override func possibilityPerformTo(_ peer: Peer) -> Bool { supportsPreparedResult(to: peer.id) && super.possibilityPerformTo(peer) }
    override var analyticsRestrictedPeerIds: [PeerId] { [preparedMessage.botId] }

    override func performWithResults(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [PeerId: StarsAmount], analyticsContext: AnalyticsContext?) -> Signal<[ShareRecipientDelivery], String> {
        let threadIds = self.threadIds, silent = withoutSound, scheduleTime = scheduleDate.map { Int32($0.timeIntervalSince1970) }, repeatPeriod = scheduleRepeatPeriod
        return shareDeliverBatch(context: context, origin: sharingAnalyticsContext(analyticsContext), peerIds: peerIds) { _, peerId in
            let resolvedThreadId = threadIds[peerId] ?? threadId
            guard supportsPreparedResult(to: peerId),
                  let message = context.engine.messages.outgoingMessageWithChatContextResult(to: peerId, threadId: resolvedThreadId, botId: preparedMessage.botId, result: preparedMessage.result, replyToMessageId: nil, replyToStoryId: nil, hideVia: false, silentPosting: silent, scheduleTime: scheduleTime, sendPaidMessageStars: sendPaidMessageStars[peerId], postpone: false, correlationId: nil) else {
                return .single(ShareRecipientDelivery(peerId: peerId, comment: nil, content: ShareDeliveryPart(expectedCount: 1, result: [nil])))
            }
            let scheduled = message.withUpdatedAttributes { attributes in
                attributes.map { ($0 as? OutgoingScheduleInfoMessageAttribute)?.withUpdatedRepeatPeriod(repeatPeriod) ?? $0 }
            }
            return shareEnqueuePart(Sender.enqueue(messages: [scheduled], context: context, peerId: peerId))
            |> map { ShareRecipientDelivery(peerId: peerId, comment: nil, content: $0) }
        }
    }
}

public class ShareLinkObject: ShareDeliveryObject {
    public let link: String, text: String?
    public init(_ context: any AccountContextProtocol, link: String, text: String? = nil, defaultSelectedIds: Set<PeerId> = []) {
        self.link = link
        self.text = text
        super.init(context, defaultSelectedIds: defaultSelectedIds)
    }

    public override var messagesCount: Int { 1 }
    public override var hasLink: Bool { true }
    public override func shareLink() { Platform.current.pasteboard.copy(link) }
    override func outgoingMessageCount(comment: ChatTextInputState?) -> Int { 1 }

    override func performWithResults(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [PeerId: StarsAmount], analyticsContext: AnalyticsContext?) -> Signal<[ShareRecipientDelivery], String> {
        let context = self.context, text = shareLinkText(link, comment: comment)
        return deliverStoredPeers(to: peerIds, threadId: threadId, sendPaidMessageStars: sendPaidMessageStars, origin: sharingAnalyticsContext(analyticsContext)) { peerId, resolvedThreadId, replyId, attributes, _ in
            shareEnqueuePart(enqueueShareComment(context: context, peerId: peerId, threadId: resolvedThreadId, comment: text, baseAttributes: attributes, replyTo: replyId) ?? .single([nil]))
            |> map { ShareRecipientDelivery(peerId: peerId, comment: nil, content: $0) }
        }
    }
}

public class ShareContactObject: ShareDeliveryObject {
    public let user: TelegramUser, media: Media
    public init(_ context: any AccountContextProtocol, user: TelegramUser) {
        self.user = user
        self.media = TelegramMediaContact(firstName: user.firstName ?? "", lastName: user.lastName ?? "", phoneNumber: user.phone ?? "", peerId: user.id, vCardData: nil)
        super.init(context)
    }

    public override var messagesCount: Int { 1 }
    public override func possibilityPerformTo(_ peer: Peer) -> Bool { !excludePeerIds.contains(peer.id) && peer.canSendMessage(media: media) }
    override var analyticsRestrictedPeerIds: [PeerId] { [user.id] }

    override func performWithResults(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [PeerId: StarsAmount], analyticsContext: AnalyticsContext?) -> Signal<[ShareRecipientDelivery], String> {
        let context = self.context, media = self.media
        return deliverStoredPeers(to: peerIds, threadId: threadId, sendPaidMessageStars: sendPaidMessageStars, origin: sharingAnalyticsContext(analyticsContext)) { peerId, resolvedThreadId, replyId, attributes, _ in
            let commentResult = optionalCommentPart(enqueueShareComment(context: context, peerId: peerId, threadId: resolvedThreadId, comment: comment, baseAttributes: attributes, replyTo: replyId))
            let contactResult = shareEnqueuePart(Sender.enqueue(messages: [makeEnqueueMessage(text: "", attributes: attributes, media: media, threadId: resolvedThreadId, replyTo: replyId)], context: context, peerId: peerId))
            return combineLatest(commentResult, contactResult) |> take(1) |> map { ShareRecipientDelivery(peerId: peerId, comment: $0, content: $1) }
        }
    }
}

public class ShareCallbackObject: ShareObject {
    private let callback: ([PeerId]) -> Signal<Never, NoError>
    public init(_ context: any AccountContextProtocol, callback: @escaping ([PeerId]) -> Signal<Never, NoError>) {
        self.callback = callback
        super.init(context)
    }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        callback(peerIds) |> castError(String.self)
    }
}

public class ShareCallbackPeerTypesObject: ShareObject {
    private let callback: ([PeerId]) -> Signal<Never, NoError>, peerTypes: ReplyMarkupButtonAction.PeerTypes
    public init(_ context: any AccountContextProtocol, peerTypes: ReplyMarkupButtonAction.PeerTypes, callback: @escaping ([PeerId]) -> Signal<Never, NoError>) {
        (self.callback, self.peerTypes) = (callback, peerTypes)
        super.init(context, limit: 1)
    }

    public override var hasFolders: Bool { false }
    public override var multipleSelection: Bool { false }
    public override var hasCaptionView: Bool { false }
    public override var blockCaptionView: Bool { true }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        callback(peerIds) |> castError(String.self)
    }

    public override func possibilityPerformTo(_ peer: Peer) -> Bool {
        guard !peerTypes.isEmpty else { return super.possibilityPerformTo(peer) }
        return [(peer.isUser, ReplyMarkupButtonAction.PeerTypes.users), (peer.isGroup || peer.isSupergroup || peer.isGigagroup, .groups), (peer.isChannel, .channels), (peer.isBot, .bots)].contains { $0.0 && peerTypes.contains($0.1) } && canSendMessagesToPeer(.init(peer))
    }
}

public class ShareMessageObject: ShareDeliveryObject {
    let messageIds: [MessageId]
    private let message: Message
    public let link: String?
    public var onCopyLink: (() -> Void)?
    private let exportLinkDisposable = MetaDisposable()
    public override var messagesCount: Int { messageIds.count }
    public override var hasLink: Bool { link != nil }
    public init(_ context: any AccountContextProtocol, _ message: Message, _ groupMessages: [Message] = []) {
        self.messageIds = groupMessages.isEmpty ? [message.id] : groupMessages.map(\.id)
        self.message = message
        let forwardChannel = message.forwardInfo?.author as? TelegramChannel
        let peer = forwardChannel ?? (coreMessageMainPeer(message) as? TelegramChannel)
        let messageId = forwardChannel != nil ? (message.forwardInfo?.sourceMessageId ?? message.id) : message.id
        if let peer, let address = peer.username, case .broadcast = peer.info { self.link = context.meUrlPrefix + address + "/\(messageId.id)" } else { self.link = nil }
        super.init(context)
    }

    public override func shareLink() {
        guard let link else { return }
        exportLinkDisposable.set(context.engine.messages.exportMessageLink(peerId: messageIds[0].peerId, messageId: messageIds[0]).start(next: { [weak self] valueLink in
            Platform.current.pasteboard.copy(valueLink ?? link)
            self?.onCopyLink?()
        }))
    }
    deinit { exportLinkDisposable.dispose() }

    override var analyticsRestrictedPeerIds: [PeerId] { [message.id.peerId] + messageIds.map(\.peerId) }
    override func performWithResults(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [PeerId: StarsAmount], analyticsContext: AnalyticsContext?) -> Signal<[ShareRecipientDelivery], String> {
        let messageIds = self.messageIds, threadIds = self.threadIds
        let hasComment = comment?.inputText.isEmpty == false
        return shareDeliverBatch(context: context, origin: sharingAnalyticsContext(analyticsContext), peerIds: peerIds, canDeliver: !messageIds.isEmpty) { origin, peerId in
            let unknown = ShareRecipientDelivery(peerId: peerId, comment: hasComment ? ShareDeliveryPart(expectedCount: 1, result: nil) : nil, content: ShareDeliveryPart(expectedCount: messageIds.count, result: nil))
            return shareFirstResult(self.forward(messageIds, with: comment, to: peerId, threadId: threadIds[peerId] ?? threadId, paidStars: sendPaidMessageStars[peerId], origin: origin), or: unknown)
        }
    }

    public override func possibilityPerformTo(_ peer: Peer) -> Bool {
        (!peer.isSecretChat || !message.attributes.contains(where: { $0 is RichTextMessageAttribute })) && peer.accepts(message)
    }
}

public final class ShareImageObject: ShareDeliveryObject {
    private let image: Data?
    private let link: String?
    public let initialComment: String
    public let previewImage: LoomPixelImage?
    private let attachment: Media?

    init(_ context: any AccountContextProtocol, image: Data, link: String) {
        self.image = image
        attachment = Sender.PreparedImage.attachment(for: nil)
        self.link = link
        initialComment = ""
        previewImage = nil
        super.init(context)
    }

    public init(_ context: any AccountContextProtocol, png: Data?, caption: String, preview: LoomPixelImage?, selected: PeerId?) {
        image = png
        attachment = png == nil ? nil : Sender.PreparedImage.attachment(for: preview)
        link = nil
        initialComment = caption
        previewImage = preview
        super.init(context, defaultSelectedIds: selected.map { [$0] } ?? [])
    }

    public override var messagesCount: Int { 1 }
    public override var hasLink: Bool { link?.isEmpty == false }
    public override func shareLink() { if let link, !link.isEmpty { Platform.current.pasteboard.copy(link) } }

    public override func possibilityPerformTo(_ peer: Peer) -> Bool {
        guard !excludePeerIds.contains(peer.id), peer.id.namespace != Namespaces.Peer.SecretChat else { return false }
        return peer.canSendMessage(false, media: attachment)
    }

    private func separateTextCount(_ comment: ChatTextInputState?) -> Int {
        guard let comment, image == nil || link != nil else { return 0 }
        return Sender.textMessageCount(comment)
    }

    override func outgoingMessageCount(comment: ChatTextInputState?) -> Int { (image == nil ? 0 : 1) + separateTextCount(comment) }

    override func performWithResults(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [PeerId: StarsAmount], analyticsContext: AnalyticsContext?) -> Signal<[ShareRecipientDelivery], String> {
        guard !peerIds.isEmpty else { return .single([]) }
        let caption = comment ?? ChatTextInputState(), textCount = separateTextCount(comment), needsImage = image != nil
        guard needsImage || textCount > 0 else { return .fail(L.unscoped.unknownError) }
        let context = self.context, silent = withoutSound, atDate = scheduleDate, repeatPeriod = scheduleRepeatPeriod
        let photo = image.map(Sender.prepareImage) ?? .single(nil), mediaCaption = link == nil ? caption : ChatTextInputState()
        let origin = sharingAnalyticsContext(analyticsContext)
        return photo |> deliverOnMainQueue |> castError(String.self) |> mapToSignal { picture -> Signal<[ShareRecipientDelivery], String> in
            guard !needsImage || picture != nil else { return .fail(L.unscoped.unknownError) }
            return self.deliverStoredPeers(to: peerIds, threadId: threadId, sendPaidMessageStars: sendPaidMessageStars, origin: origin) { peerId, resolvedThreadId, replyId, _, stars in
                func sendText() -> Signal<ShareDeliveryPart, NoError> {
                    shareEnqueuePart(Sender.enqueue(input: caption, context: context, peerId: peerId, replyId: replyId, threadId: resolvedThreadId, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, sendPaidMessageStars: stars), expectedCount: textCount)
                }
                guard let picture else { return sendText() |> map { ShareRecipientDelivery(peerId: peerId, comment: nil, content: $0) } }
                let text: Signal<ShareDeliveryPart?, NoError> = textCount > 0 ? sendText() |> map(Optional.some) : .single(nil)
                return text |> mapToSignal { part in
                    shareEnqueuePart(Sender.enqueue(media: [picture.store(in: context.engine)], caption: mediaCaption, context: context, peerId: peerId, replyId: replyId, threadId: resolvedThreadId, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, sendPaidMessageStars: stars))
                        |> map { ShareRecipientDelivery(peerId: peerId, comment: part, content: $0) }
                }
            }
        }
    }
}

public class ShareStoryObject: ShareObject {
    private let media: Media, _hasLink: Bool, storyId: StoryId, repostAction: () -> Void
    public init(_ context: any AccountContextProtocol, media: Media, hasLink: Bool, storyId: StoryId, additionTopItems: ShareAdditionItems?, repostAction: @escaping () -> Void) {
        self.media = media
        self._hasLink = hasLink
        self.storyId = storyId
        self.repostAction = repostAction
        super.init(context, additionTopItems: additionTopItems)
    }

    public override var messagesCount: Int { 1 }
    public override var hasLink: Bool { _hasLink }

    public override func shareLink() {
        guard _hasLink else { return }
        _ = (context.engine.messages.exportStoryLink(peerId: storyId.peerId, id: storyId.id) |> deliverOnMainQueue).start(next: { if let link = $0 { Platform.current.pasteboard.copy(link) } })
    }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        let context = self.context, date = self.scheduleDate, repeatPeriod = self.scheduleRepeatPeriod, withoutSound = self.withoutSound, threadIds = self.threadIds, media = self.media
        if peerIds.contains(where: { $0.id._internalGetInt64Value() == 1000 && $0.namespace._internalGetInt32Value() == 7 }) { repostAction() }
        let targetPeerIds = peerIds.filter { $0.id._internalGetInt64Value() != 1000 && $0.namespace._internalGetInt32Value() != 7 }
        let signals = targetPeerIds.map { peerId -> Signal<[MessageId?], NoError> in
            let resolvedThreadId = threadIds[peerId] ?? threadId
            var extraAttributes = self.attributes(peerId, sendPaidMessageStars: sendPaidMessageStars[peerId])
            if withoutSound { extraAttributes.append(NotificationInfoMessageAttribute(flags: [.muted])) }
            if let date { extraAttributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: Int32(date.timeIntervalSince1970), repeatPeriod: repeatPeriod)) }
            return context.account.postbox.loadedPeerWithId(peerId) |> mapToSignal { peer in
                let replyId = makeThreadReplySubject(peerId: peerId, threadId: resolvedThreadId, isMonoforum: peer.isMonoForum)
                let forward = Sender.enqueue(media: media, context: context, peerId: peerId, replyId: replyId, threadId: resolvedThreadId, silent: withoutSound, atDate: date, repeatPeriod: repeatPeriod, sendPaidMessageStars: sendPaidMessageStars[peerId])
                let caption = peer.canSendMessage() ? enqueueShareComment(context: context, peerId: peerId, threadId: resolvedThreadId, comment: comment, baseAttributes: extraAttributes, replyTo: replyId) : nil
                return caption.map { $0 |> then(forward) } ?? forward
            }
        }
        return combineLatest(signals) |> castError(String.self) |> ignoreValues
    }

    public override func possibilityPerformTo(_ peer: Peer) -> Bool {
        !peer.isSecretChat && peer.canSendMessage(media: media)
    }
}

public final class ReplyForwardMessageObject: ShareObject {
    private let subject: EngineMessageReplySubject, message: Message
    public var resetCurrent: (() -> Void)?
    public init(_ context: any AccountContextProtocol, message: Message, subject: EngineMessageReplySubject) {
        (self.subject, self.message) = (subject, message)
        super.init(context)
    }

    public override var messagesCount: Int { 1 }
    public override var multipleSelection: Bool { false }
    public override func statusString(_ peer: Peer, presence: PeerStatusStringResult?, autoDeletion: Int32?) -> String? { peer.id == context.peerId ? nil : presence?.status }
    public override func possibilityPerformTo(_ peer: Peer) -> Bool { peer.id.namespace != Namespaces.Peer.SecretChat && !excludePeerIds.contains(peer.id) && peer.canSendAnyMessage() }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        guard let peerId = peerIds.first else { return .complete() }
        return openReply(to: peerId, threadId: threadId, origin: nil) |> ignoreValues |> castError(String.self)
    }
    func openReply(to peerId: PeerId, threadId: Int64?, origin: AnalyticsContext?) -> Signal<Bool, NoError> {
        let context = self.context, subject = self.subject
        return context.engine.storedPeer(peerId) |> deliverOnMainQueue |> mapToSignal { peer in
            guard let peer else { return .single(false) }
            if threadId == nil, let chat = chatSession(context.bindings.rootNavigation().controller)?.chatInteraction, chat.chatLocation == .peer(peerId) {
                chat.update { $0.withoutSelectionState().updatedInterfaceState { $0.withUpdatedReplyMessageId(subject) } }
                return .single(true)
            }
            return shareOpenDestination(context: context, peer: peer, threadId: threadId, initialAction: .reply(subject, behavior: .automatic), origin: origin, chosen: { [resetCurrent = self.resetCurrent] in if $0 { resetCurrent?() } })
        }
    }
}

public final class ForwardMessagesObject: ShareObject, ChatHistoryForwardMessagesObject {
    let messages: [Message]
    public let forwardingAnalyticsContext: AnalyticsContext
    public var messageIds: [MessageId] { messages.map(\.id) }
    private let album: Bool, options: ChatForwardOptions, chosen: ((Bool) -> Void)?, getMessages: (([MessageId], Bool) -> Signal<[Message], NoError>)?
    public init(_ context: any AccountContextProtocol, messages: [Message], options: ChatForwardOptions = .init(), chosen: ((Bool) -> Void)? = nil, album: Bool = false, getMessages: (([MessageId], Bool) -> Signal<[Message], NoError>)? = nil, analyticsContext: AnalyticsContext? = nil) {
        self.forwardingAnalyticsContext = restrictingAnalytics(shareAnalyticsContext(context, inherited: analyticsContext), for: messages)
        (self.messages, self.options, self.chosen, self.album, self.getMessages) = (messages, options, chosen, album, getMessages)
        super.init(context)
    }

    public override var messagesCount: Int { messages.count }
    public override var multipleSelection: Bool { false }
    public override var searchPlaceholderKey: String { "ShareModal.Search.ForwardPlaceholder" }
    var sendsDirectly: Bool { scheduleDate != nil || withoutSound }
    private var containsRichText: Bool { messages.contains { $0.attributes.contains { $0 is RichTextMessageAttribute } } }

    public override func possibilityPerformTo(_ peer: Peer) -> Bool {
        (!peer.isSecretChat || !containsRichText) && !excludePeerIds.contains(peer.id) && messages.allSatisfy { peer.accepts($0) }
    }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        performObserved(to: peerIds, threadId: threadId, comment: comment, sendPaidMessageStars: sendPaidMessageStars) |> ignoreValues
    }

    public func chatHistoryPerformObserved(to peerId: PeerId, threadId: Int64?) -> Signal<ChatHistoryForwardResult, String> {
        performObserved(to: [peerId], threadId: threadId)
    }

    public func performObserved(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<ChatHistoryForwardResult, String> {
        let origin = shareAnalyticsContext(context, inherited: forwardingAnalyticsContext, restricting: peerIds)
        return origin.withPresentation {
            origin.preservingPresentation(performForward(to: peerIds, threadId: threadId, comment: comment, sendPaidMessageStars: sendPaidMessageStars, analyticsContext: origin))
        }
    }

    private func performForward(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [PeerId: StarsAmount], analyticsContext: AnalyticsContext) -> Signal<ChatHistoryForwardResult, String> {
        if containsRichText, peerIds.contains(where: { $0.namespace == Namespaces.Peer.SecretChat }) { return .single(.restricted) }
        let context = self.context, messageIds = self.messageIds, options = self.options, chosen = self.chosen
        if let peerId = peerIds.first, peerIds.count == 1 && !sendsDirectly {
            let album = self.album, nonEmptyComment = comment.flatMap { $0.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            let peerSignal = context.engine.storedPeer(peerId)
            let messagesSignal = getMessages?(messageIds, album) ?? context.engine.chatMessages(messageIds, album: album)
            let draftSignal = nonEmptyComment == nil ? .single(nil) : context.engine.peers.getOpaqueChatInterfaceState(peerId: peerId, threadId: threadId)
            return combineLatest(messagesSignal, peerSignal, draftSignal) |> take(1) |> deliverOnMainQueue |> castError(String.self) |> mapToSignal { messages, peer, stored -> Signal<ChatHistoryForwardResult, String> in
                var origin = restrictingAnalytics(analyticsContext, for: messages)
                if let peer { origin = origin.restricting(peerId: peer.id) }
                return origin.withPresentation {
                    let resolvedIds = messages.map(\.id)
                    guard !resolvedIds.isEmpty else { return .single(.sourceUnavailable) }
                    guard let peer else { return .single(.targetUnavailable) }
                    if peer.isSecretChat, messages.contains(where: { $0.attributes.contains { $0 is RichTextMessageAttribute } }) {
                        return .single(.restricted)
                    }
                    if peer.isChannel, messages.contains(where: { ($0.media.first as? TelegramMediaPoll)?.publicity == .public }) {
                        return .single(.restricted) |> then(.fail(L.poll.forwardError))
                    }
                    guard !peer.isCommunity else { return .single(.completionUnknown) }
                    let navigation = context.bindings.rootNavigation(), allowedComment = peer.canSendMessage() ? nonEmptyComment : nil
                    let chat = chatSession(navigation.controller).flatMap { $0.chatLocation.peerId == peerId && $0.chatLocation.threadId == threadId ? $0 : nil }
                    let drafts = [stored?.synchronizeableInputState?.text, chat?.chatInteraction.presentation.interfaceState.inputState.inputText]
                    if peerId == context.peerId || allowedComment != nil && drafts.contains(where: { $0?.isEmpty == false }) {
                        chosen?(true)
                        clearChatSelection(navigation)
                        return origin.preservingPresentation(self.forward(resolvedIds, with: allowedComment, to: peerId, threadId: threadId, paidStars: sendPaidMessageStars[peerId], options: options, origin: origin) |> take(1) |> deliverOnMainQueue)
                        |> map { delivery -> ChatHistoryForwardResult in
                            shareObserveDelivery([delivery], context: context)
                            switch delivery.status {
                            case .accepted:
                                if peerId == context.peerId { delay(0.2) { origin.withPresentation { LoomAppUI.success(for: context.window, seconds: 1.0) } } }
                                return .accepted
                            case .partial: return .partiallyAccepted
                            case .rejected: return .rejected
                            case .unknown, .notAttempted: return .acceptanceUnknown
                            }
                        } |> castError(String.self)
                    }
                    if threadId == nil, let chat, chat.chatInteraction.mode == .history {
                        chat.inheritAnalyticsContext(origin)
                        chosen?(true)
                        chat.chatInteraction.update {
                            $0.withoutSelectionState().updatedInterfaceState { $0.withUpdatedForwardMessageIds(resolvedIds, options: options).withUpdatedDraft(allowedComment) }
                        }
                        return .single(.draftPrepared)
                    }
                    return shareOpenDestination(context: context, peer: peer, threadId: threadId, initialAction: .forward(messageIds: resolvedIds, options: options, text: allowedComment, behavior: .automatic), origin: origin, chosen: chosen)
                    |> map { $0 ? .destinationReady : .restricted } |> castError(String.self)
                }
            }
        }
        if !peerIds.isEmpty { chosen?(true) }
        clearChatSelection(context.bindings.rootNavigation())
        let signals = peerIds.map { self.forward(messageIds, with: comment, to: $0, threadId: threadIds[$0] ?? threadId, paidStars: sendPaidMessageStars[$0], options: options, origin: analyticsContext) }
        return combineLatest(signals) |> castError(String.self) |> map { _ in .completionUnknown }
    }
}

func shareAIContent(_ share: ShareObject) -> ShareAIContent? {
    if let share = share as? ForwardMessagesObject, !share.messageIds.isEmpty { return .messages(share.messageIds) }
    if let share = share as? ShareMessageObject, !share.messageIds.isEmpty { return .messages(share.messageIds) }
    if let share = share as? ShareLinkObject {
        let text = [share.text, share.link].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
        return text.isEmpty ? nil : .text(text)
    }
    return nil
}

func canDisplaySharePeer(_ peer: Peer, share: ShareObject) -> Bool {
    peer.isCommunity ? (share.selectTopics || share.canSelectCommunity) : share.possibilityPerformTo(peer)
}
