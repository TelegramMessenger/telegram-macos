import ChatCore
import InputDataUI; import ChatHistoryModel
import AppAnalytics
import ChatModeTypes
import Foundation
import InAppSettings
import LoomCore
import SwiftSignalKit
import LoomUI; import PlatformServices
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

func shareAnalyticsContext(_ context: any AccountContextProtocol, inherited: AnalyticsContext? = nil, restricting peerIds: [EnginePeer.Id] = []) -> AnalyticsContext {
    peerIds.reduce(Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: inherited ?? Analytics.shared.unresolvedContext())) { $0.restricting(peerId: $1) }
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

private func restrictingAnalytics(_ base: AnalyticsContext, for messages: [EngineRawMessage]) -> AnalyticsContext {
    messages.reduce(base) { ($1.containsSecretMedia ? Analytics.shared.unresolvedContext() : $0).restricting(peerId: $1.id.peerId) }
}

private func makeEnqueueMessage(text: String, attributes: [EngineMessage.Attribute], media: EngineRawMedia? = nil, threadId: Int64?, replyTo: EngineMessageReplySubject?) -> EnqueueMessage {
    .message(text: text, attributes: attributes, inlineStickers: [:], mediaReference: media.map(AnyMediaReference.standalone), threadId: threadId, replyToMessageId: replyTo, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
}

private func shareEnqueuePart(_ signal: Signal<[EngineMessage.Id?], NoError>, expectedCount: Int = 1) -> Signal<ShareDeliveryPart, NoError> {
    shareFirstResult(signal |> map(Optional.some), or: nil) |> map { ShareDeliveryPart(expectedCount: expectedCount, result: $0) }
}

private func optionalCommentPart(_ signal: Signal<[EngineMessage.Id?], NoError>?, fallback: ShareDeliveryPart? = nil) -> Signal<ShareDeliveryPart?, NoError> {
    signal.map { shareEnqueuePart($0) |> map(Optional.some) } ?? .single(fallback)
}

private func shareDeliverBatch(context: any AccountContextProtocol, origin baseOrigin: AnalyticsContext, peerIds: [EnginePeer.Id], canDeliver: Bool = true, deliver: (AnalyticsContext, EnginePeer.Id) -> Signal<ShareRecipientDelivery, NoError>) -> Signal<[ShareRecipientDelivery], String> {
    let uniquePeerIds = shareUnique(peerIds)
    let origin = uniquePeerIds.reduce(baseOrigin) { $0.restricting(peerId: $1) }
    return origin.withPresentation {
        guard canDeliver, !uniquePeerIds.isEmpty else { return .single([]) }
        let signals = uniquePeerIds.map { deliver(origin, $0) }
        return origin.preservingPresentation(combineLatest(signals) |> take(1) |> afterNext { [context] in shareObserveDelivery($0, context: context) } |> castError(String.self))
    }
}

private func copyToPasteboard(_ link: String?) -> Bool {
    guard let link, !link.isEmpty else { return false }
    Platform.current.pasteboard.copy(link)
    return true
}

func shareLinkText(_ link: String, comment: ChatTextInputState?) -> ChatTextInputState {
    let comment = comment ?? ChatTextInputState(), offset = link.utf16.count + 1
    return ChatTextInputState(inputText: comment.inputText.isEmpty ? link : "\(link)\n\(comment.inputText)", selectionRange: 0 ..< 0, attributes: comment.attributes.map { $0.updateRange($0.range.lowerBound + offset ..< $0.range.upperBound + offset) })
}

private func enqueueShareComment(context: any AccountContextProtocol, peerId: EnginePeer.Id, threadId: Int64?, comment: ChatTextInputState?, baseAttributes: [EngineMessage.Attribute] = [], replyTo: EngineMessageReplySubject? = nil) -> Signal<[EngineMessage.Id?], NoError>? {
    guard let comment, !comment.inputText.isEmpty else { return nil }
    let parsingUrlType: [MessageTextEntityType] = peerId.namespace != Namespaces.Peer.SecretChat ? [.Hashtag] : [.Url, .Hashtag]
    let attributes: [EngineMessage.Attribute] = [TextEntitiesMessageAttribute(entities: comment.messageTextEntities(parsingUrlType))] + baseAttributes
    return Sender.enqueue(messages: [makeEnqueueMessage(text: comment.inputText, attributes: attributes, threadId: threadId, replyTo: replyTo)], context: context, peerId: peerId) |> deliverOnMainQueue
}

private extension ShareObject {
    func forward(_ messageIds: [EngineMessage.Id], with comment: ChatTextInputState?, to peerId: EnginePeer.Id, threadId: Int64?, paidStars: StarsAmount?, options: ChatForwardOptions = .init(), origin: AnalyticsContext) -> Signal<ShareRecipientDelivery, NoError> {
        let context = self.context, date = scheduleDate, repeatPeriod = scheduleRepeatPeriod, withoutSound = self.withoutSound, attributes = self.attributes(peerId, sendPaidMessageStars: paidStars)
        let hasComment = comment?.inputText.isEmpty == false
        return context.engine.loadedPeer(peerId) |> map { $0._asPeer() } |> mapToSignal { peer in
            let origin = origin.restricting(peerId: peer.id)
            return origin.withPresentation {
                let forward = Sender.forwardMessages(messageIds: messageIds, context: context, peerId: peerId, threadId: threadId, hideNames: options.hideNames, hideCaptions: options.hideCaptions, silent: FastSettings.isChannelMessagesMuted(peerId, account: context.peerId) || withoutSound, atDate: date, repeatPeriod: repeatPeriod, sendPaidMessageStars: paidStars)
                let caption = peer.canSendMessage() ? enqueueShareComment(context: context, peerId: peerId, threadId: threadId, comment: comment, baseAttributes: attributes, replyTo: makeThreadReplySubject(peerId: peerId, threadId: threadId, isMonoforum: peer.isMonoForum)) : nil
                let commentResult = optionalCommentPart(caption, fallback: hasComment ? ShareDeliveryPart(expectedCount: 1, result: [nil]) : nil)
                return origin.preservingPresentation(commentResult |> mapToSignal { commentPart in
                    shareEnqueuePart(forward, expectedCount: messageIds.count)
                    |> map { ShareRecipientDelivery(peerId: peerId, comment: commentPart, content: $0) }
                })
            }
        }
    }
    func forwardBatch(_ messageIds: [EngineMessage.Id], with comment: ChatTextInputState?, to peerIds: [EnginePeer.Id], threadId: Int64?, sendPaidMessageStars: [EnginePeer.Id: StarsAmount], options: ChatForwardOptions = .init(), origin: AnalyticsContext) -> Signal<[ShareRecipientDelivery], String> {
        let threadIds = self.threadIds, hasComment = comment?.inputText.isEmpty == false
        return shareDeliverBatch(context: context, origin: origin, peerIds: peerIds, canDeliver: !messageIds.isEmpty) { origin, peerId in
            let unknown = ShareRecipientDelivery(peerId: peerId, comment: hasComment ? ShareDeliveryPart(expectedCount: 1, result: nil) : nil, content: ShareDeliveryPart(expectedCount: messageIds.count, result: nil))
            return shareFirstResult(self.forward(messageIds, with: comment, to: peerId, threadId: threadIds[peerId] ?? threadId, paidStars: sendPaidMessageStars[peerId], options: options, origin: origin), or: unknown)
        }
    }
}

public class SelectCallbackObject: ShareCallbackObject {
    private let limitReachedText: String
    public init(_ context: any AccountContextProtocol, defaultSelectedIds: Set<EnginePeer.Id>, additionTopItems: ShareAdditionItems?, limit: Int?, limitReachedText: String, callback: @escaping ([EnginePeer.Id]) -> Signal<Never, NoError>, excludePeerIds: Set<EnginePeer.Id> = Set()) {
        self.limitReachedText = limitReachedText
        super.init(context, excludePeerIds: excludePeerIds, defaultSelectedIds: defaultSelectedIds, additionTopItems: additionTopItems, limit: limit, callback: callback)
    }
    public override var hasFolders: Bool { false }
    public override var hasCaptionView: Bool { false }
    public override var blockCaptionView: Bool { true }
    public override var selectTopics: Bool { false }
    public override var canSelectCommunity: Bool { true }
    public override var searchPlaceholderKey: String { "ChatList.Add.Placeholder" }
    public override var interactionOk: String { L.chatList.filterAddDone }
    public override var alwaysEnableDone: Bool { true }
    public override func possibilityPerformTo(_ peer: EngineRawPeer) -> Bool { !(peer is TelegramSecretChat) }

    public override func limitReached() {
        if !context.isPremium { AppActions.perform(.featureShowPremiumLimit, context, (.chatInFolders, nil)) }
        else { LoomAppUI.info(limitReachedText, for: context.window) }
    }
}

public class SharefilterCallbackObject: ShareChatPicker {
    private let callback: (EnginePeer.Id, Int64?) -> Signal<Never, NoError>, limits: [String]
    public init(_ context: any AccountContextProtocol, limits: [String], callback: @escaping (EnginePeer.Id, Int64?) -> Signal<Never, NoError>) {
        (self.callback, self.limits) = (callback, limits)
        super.init(context)
    }
    public override var multipleSelection: Bool { false }

    public override func perform(to peerIds: [EnginePeer.Id], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [EnginePeer.Id: StarsAmount] = [:]) -> Signal<Never, String> {
        peerIds.first.map { callback($0, threadId) |> castError(String.self) } ?? .complete()
    }
    public override func statusString(_ peer: EngineRawPeer, presence: PeerStatusStringResult?, autoDeletion: Int32?) -> String? { peer.id == context.peerId ? nil : super.statusString(peer, presence: presence, autoDeletion: autoDeletion) }
    public override func possibilityPerformTo(_ peer: EngineRawPeer) -> Bool {
        guard canSendMessagesToPeer(.init(peer)) else { return false }
        return [(peer.isBot, "bots"), (peer.isUser && !peer.isBot, "users"), (peer.isChannel, "channels"), (peer.isGroup || peer.isSupergroup || peer.isGigagroup, "groups")].allSatisfy { !$0.0 || limits.contains($0.1) }
    }
}

public class ShareDeliveryObject: ShareObject {
    var analyticsRestrictedPeerIds: [EnginePeer.Id] { [] }
    func outgoingMessageCount(comment: ChatTextInputState?) -> Int { messagesCount + (comment?.inputText.isEmpty == false ? 1 : 0) }
    func sharingAnalyticsContext(_ inherited: AnalyticsContext?) -> AnalyticsContext { shareAnalyticsContext(context, inherited: inherited, restricting: analyticsRestrictedPeerIds) }

    func performWithResults(to peerIds: [EnginePeer.Id], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [EnginePeer.Id: StarsAmount], analyticsContext: AnalyticsContext?) -> Signal<[ShareRecipientDelivery], String> {
        .single([])
    }

    func deliverStoredPeers(to peerIds: [EnginePeer.Id], threadId: Int64?, sendPaidMessageStars: [EnginePeer.Id: StarsAmount], origin: AnalyticsContext, deliver: @escaping (EnginePeer.Id, Int64?, EngineMessageReplySubject?, [EngineMessage.Attribute], StarsAmount?) -> Signal<ShareRecipientDelivery, NoError>) -> Signal<[ShareRecipientDelivery], String> {
        let context = self.context, threadIds = self.threadIds
        return shareDeliverBatch(context: context, origin: origin, peerIds: peerIds) { _, peerId in
            let resolvedThreadId = threadIds[peerId] ?? threadId, stars = sendPaidMessageStars[peerId]
            let attributes = self.attributes(peerId, sendPaidMessageStars: stars)
            return context.engine.data.storedPeer(peerId) |> mapToSignal { peer in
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
    private func supportsPreparedResult(to peerId: EnginePeer.Id) -> Bool {
        if peerId.namespace == Namespaces.Peer.SecretChat, case .widget = preparedMessage.result.message { return false }
        return true
    }
    public override var messagesCount: Int { 1 }
    public override var hasCaptionView: Bool { false }
    public override var multipleSelection: Bool { false }
    override func outgoingMessageCount(comment: ChatTextInputState?) -> Int { 1 }
    public override func possibilityPerformTo(_ peer: EngineRawPeer) -> Bool { supportsPreparedResult(to: peer.id) && super.possibilityPerformTo(peer) }
    override var analyticsRestrictedPeerIds: [EnginePeer.Id] { [preparedMessage.botId] }

    override func performWithResults(to peerIds: [EnginePeer.Id], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [EnginePeer.Id: StarsAmount], analyticsContext: AnalyticsContext?) -> Signal<[ShareRecipientDelivery], String> {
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
    public init(_ context: any AccountContextProtocol, link: String, text: String? = nil, defaultSelectedIds: Set<EnginePeer.Id> = []) {
        (self.link, self.text) = (link, text)
        super.init(context, defaultSelectedIds: defaultSelectedIds)
    }
    public override var messagesCount: Int { 1 }
    public override var hasLink: Bool { true }
    public override func shareLink() -> Signal<Bool, NoError> { .single(copyToPasteboard(link)) }
    override func outgoingMessageCount(comment: ChatTextInputState?) -> Int { 1 }

    override func performWithResults(to peerIds: [EnginePeer.Id], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [EnginePeer.Id: StarsAmount], analyticsContext: AnalyticsContext?) -> Signal<[ShareRecipientDelivery], String> {
        let context = self.context, text = shareLinkText(link, comment: comment)
        return deliverStoredPeers(to: peerIds, threadId: threadId, sendPaidMessageStars: sendPaidMessageStars, origin: sharingAnalyticsContext(analyticsContext)) { peerId, resolvedThreadId, replyId, attributes, _ in
            shareEnqueuePart(enqueueShareComment(context: context, peerId: peerId, threadId: resolvedThreadId, comment: text, baseAttributes: attributes, replyTo: replyId) ?? .single([nil]))
            |> map { ShareRecipientDelivery(peerId: peerId, comment: nil, content: $0) }
        }
    }
}

public class ShareContactObject: ShareDeliveryObject {
    public let user: TelegramUser, media: EngineRawMedia
    public init(_ context: any AccountContextProtocol, user: TelegramUser) {
        self.user = user
        self.media = TelegramMediaContact(firstName: user.firstName ?? "", lastName: user.lastName ?? "", phoneNumber: user.phone ?? "", peerId: user.id, vCardData: nil)
        super.init(context)
    }
    public override var messagesCount: Int { 1 }
    public override func possibilityPerformTo(_ peer: EngineRawPeer) -> Bool { !excludePeerIds.contains(peer.id) && peer.canSendMessage(media: media) }
    override var analyticsRestrictedPeerIds: [EnginePeer.Id] { [user.id] }

    override func performWithResults(to peerIds: [EnginePeer.Id], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [EnginePeer.Id: StarsAmount], analyticsContext: AnalyticsContext?) -> Signal<[ShareRecipientDelivery], String> {
        let context = self.context, media = self.media
        return deliverStoredPeers(to: peerIds, threadId: threadId, sendPaidMessageStars: sendPaidMessageStars, origin: sharingAnalyticsContext(analyticsContext)) { peerId, resolvedThreadId, replyId, attributes, _ in
            let commentResult = optionalCommentPart(enqueueShareComment(context: context, peerId: peerId, threadId: resolvedThreadId, comment: comment, baseAttributes: attributes, replyTo: replyId))
            let contactResult = shareEnqueuePart(Sender.enqueue(messages: [makeEnqueueMessage(text: "", attributes: attributes, media: media, threadId: resolvedThreadId, replyTo: replyId)], context: context, peerId: peerId))
            return combineLatest(commentResult, contactResult) |> take(1) |> map { ShareRecipientDelivery(peerId: peerId, comment: $0, content: $1) }
        }
    }
}

public class ShareCallbackObject: ShareObject {
    private let callback: ([EnginePeer.Id]) -> Signal<Never, NoError>
    public init(_ context: any AccountContextProtocol, excludePeerIds: Set<EnginePeer.Id> = Set(), defaultSelectedIds: Set<EnginePeer.Id> = Set(), additionTopItems: ShareAdditionItems? = nil, limit: Int? = nil, callback: @escaping ([EnginePeer.Id]) -> Signal<Never, NoError>) {
        self.callback = callback
        super.init(context, excludePeerIds: excludePeerIds, defaultSelectedIds: defaultSelectedIds, additionTopItems: additionTopItems, limit: limit)
    }

    public override func perform(to peerIds: [EnginePeer.Id], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [EnginePeer.Id: StarsAmount] = [:]) -> Signal<Never, String> {
        callback(peerIds) |> castError(String.self)
    }
}

public class ShareCallbackPeerTypesObject: ShareCallbackObject {
    private let peerTypes: ReplyMarkupButtonAction.PeerTypes
    public init(_ context: any AccountContextProtocol, peerTypes: ReplyMarkupButtonAction.PeerTypes, callback: @escaping ([EnginePeer.Id]) -> Signal<Never, NoError>) {
        self.peerTypes = peerTypes
        super.init(context, limit: 1, callback: callback)
    }
    public override var hasFolders: Bool { false }
    public override var hasCaptionView: Bool { false }
    public override var blockCaptionView: Bool { true }
    public override var multipleSelection: Bool { false }
    public override func possibilityPerformTo(_ peer: EngineRawPeer) -> Bool {
        guard !peerTypes.isEmpty else { return super.possibilityPerformTo(peer) }
        return [(peer.isUser, ReplyMarkupButtonAction.PeerTypes.users), (peer.isGroup || peer.isSupergroup || peer.isGigagroup, .groups), (peer.isChannel, .channels), (peer.isBot, .bots)].contains { $0.0 && peerTypes.contains($0.1) } && canSendMessagesToPeer(.init(peer))
    }
}

public class ShareMessageObject: ShareDeliveryObject {
    let messageIds: [EngineMessage.Id]
    private let message: EngineRawMessage
    public let link: String?
    public var onCopyLink: (() -> Void)?
    public override var messagesCount: Int { messageIds.count }
    public override var hasLink: Bool { link != nil }
    public init(_ context: any AccountContextProtocol, _ message: EngineRawMessage, _ groupMessages: [EngineRawMessage] = []) {
        self.messageIds = groupMessages.isEmpty ? [message.id] : groupMessages.map(\.id)
        self.message = message
        let forwardChannel = message.forwardInfo?.author as? TelegramChannel, peer = forwardChannel ?? (coreMessageMainPeer(message) as? TelegramChannel)
        let messageId = forwardChannel != nil ? (message.forwardInfo?.sourceMessageId ?? message.id) : message.id
        if let peer, let address = peer.username, case .broadcast = peer.info { self.link = context.meUrlPrefix + address + "/\(messageId.id)" } else { self.link = nil }
        super.init(context)
    }
    public override func shareLink() -> Signal<Bool, NoError> {
        guard let link else { return .single(false) }
        return context.engine.messages.exportMessageLink(peerId: messageIds[0].peerId, messageId: messageIds[0]) |> take(1) |> deliverOnMainQueue |> map { [weak self] valueLink in
            guard copyToPasteboard(valueLink ?? link) else { return false }
            self?.onCopyLink?()
            return true
        }
    }
    override var analyticsRestrictedPeerIds: [EnginePeer.Id] { [message.id.peerId] + messageIds.map(\.peerId) }
    override func performWithResults(to peerIds: [EnginePeer.Id], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [EnginePeer.Id: StarsAmount], analyticsContext: AnalyticsContext?) -> Signal<[ShareRecipientDelivery], String> {
        forwardBatch(messageIds, with: comment, to: peerIds, threadId: threadId, sendPaidMessageStars: sendPaidMessageStars, origin: sharingAnalyticsContext(analyticsContext))
    }
    public override func possibilityPerformTo(_ peer: EngineRawPeer) -> Bool { (!peer.isSecretChat || !message.attributes.contains(where: { $0 is RichTextMessageAttribute })) && peer.accepts(message) }
}

public final class ShareImageObject: ShareDeliveryObject {
    private let image: Data?, link: String?, attachment: EngineRawMedia?
    public let initialComment: String, previewImage: LoomPixelImage?

    init(_ context: any AccountContextProtocol, image: Data, link: String) {
        (self.image, self.link, initialComment, previewImage) = (image, link, "", nil)
        attachment = Sender.PreparedImage.attachment(for: nil)
        super.init(context)
    }

    public init(_ context: any AccountContextProtocol, png: Data?, caption: String, preview: LoomPixelImage?, selected: EnginePeer.Id?) {
        (image, link, initialComment, previewImage) = (png, nil, caption, preview)
        attachment = png == nil ? nil : Sender.PreparedImage.attachment(for: preview)
        super.init(context, defaultSelectedIds: selected.map { [$0] } ?? [])
    }
    public override var messagesCount: Int { 1 }
    public override var hasLink: Bool { link?.isEmpty == false }
    public override func shareLink() -> Signal<Bool, NoError> { .single(copyToPasteboard(link)) }
    public override func possibilityPerformTo(_ peer: EngineRawPeer) -> Bool { !excludePeerIds.contains(peer.id) && peer.id.namespace != Namespaces.Peer.SecretChat && peer.canSendMessage(false, media: attachment) }

    private func separateTextCount(_ comment: ChatTextInputState?) -> Int {
        guard let comment, image == nil || link != nil else { return 0 }
        return Sender.textMessageCount(comment)
    }

    override func outgoingMessageCount(comment: ChatTextInputState?) -> Int { (image == nil ? 0 : 1) + separateTextCount(comment) }

    override func performWithResults(to peerIds: [EnginePeer.Id], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [EnginePeer.Id: StarsAmount], analyticsContext: AnalyticsContext?) -> Signal<[ShareRecipientDelivery], String> {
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
    private let media: EngineRawMedia, _hasLink: Bool, storyId: EngineStoryId, repostAction: () -> Void
    public init(_ context: any AccountContextProtocol, media: EngineRawMedia, hasLink: Bool, storyId: EngineStoryId, additionTopItems: ShareAdditionItems?, repostAction: @escaping () -> Void) {
        (self.media, _hasLink, self.storyId, self.repostAction) = (media, hasLink, storyId, repostAction)
        super.init(context, additionTopItems: additionTopItems)
    }
    public override var messagesCount: Int { 1 }
    public override var hasLink: Bool { _hasLink }
    public override func shareLink() -> Signal<Bool, NoError> {
        guard _hasLink else { return .single(false) }
        return context.engine.messages.exportStoryLink(peerId: storyId.peerId, id: storyId.id) |> take(1) |> deliverOnMainQueue |> map(copyToPasteboard)
    }

    public override func perform(to peerIds: [EnginePeer.Id], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [EnginePeer.Id: StarsAmount] = [:]) -> Signal<Never, String> {
        let context = self.context, date = self.scheduleDate, repeatPeriod = self.scheduleRepeatPeriod, withoutSound = self.withoutSound, threadIds = self.threadIds, media = self.media
        if peerIds.contains(where: { $0.id._internalGetInt64Value() == 1000 && $0.namespace._internalGetInt32Value() == 7 }) { repostAction() }
        let targetPeerIds = peerIds.filter { $0.id._internalGetInt64Value() != 1000 && $0.namespace._internalGetInt32Value() != 7 }
        return shareDeliverBatch(context: context, origin: shareAnalyticsContext(context, inherited: nil, restricting: targetPeerIds), peerIds: targetPeerIds) { _, peerId in
            let resolvedThreadId = threadIds[peerId] ?? threadId
            let extraAttributes = self.attributes(peerId, sendPaidMessageStars: sendPaidMessageStars[peerId])
            return context.engine.loadedPeer(peerId) |> map { $0._asPeer() } |> mapToSignal { peer in
                let replyId = makeThreadReplySubject(peerId: peerId, threadId: resolvedThreadId, isMonoforum: peer.isMonoForum)
                let forward = Sender.enqueue(media: media, context: context, peerId: peerId, replyId: replyId, threadId: resolvedThreadId, silent: withoutSound, atDate: date, repeatPeriod: repeatPeriod, sendPaidMessageStars: sendPaidMessageStars[peerId])
                let caption = peer.canSendMessage() ? enqueueShareComment(context: context, peerId: peerId, threadId: resolvedThreadId, comment: comment, baseAttributes: extraAttributes, replyTo: replyId) : nil
                return combineLatest(optionalCommentPart(caption), shareEnqueuePart(forward)) |> take(1) |> map { ShareRecipientDelivery(peerId: peerId, comment: $0, content: $1) }
            }
        } |> ignoreValues
    }
    public override func possibilityPerformTo(_ peer: EngineRawPeer) -> Bool { !peer.isSecretChat && peer.canSendMessage(media: media) }
}

public final class ReplyForwardMessageObject: ShareObject {
    private let subject: EngineMessageReplySubject, message: EngineRawMessage
    public var resetCurrent: (() -> Void)?
    public init(_ context: any AccountContextProtocol, message: EngineRawMessage, subject: EngineMessageReplySubject) {
        (self.subject, self.message) = (subject, message)
        super.init(context)
    }
    public override var messagesCount: Int { 1 }
    public override var multipleSelection: Bool { false }
    public override var mutableSelection: Bool { false }
    public override func statusString(_ peer: EngineRawPeer, presence: PeerStatusStringResult?, autoDeletion: Int32?) -> String? { peer.id == context.peerId ? nil : presence?.status }
    public override func possibilityPerformTo(_ peer: EngineRawPeer) -> Bool { peer.id.namespace != Namespaces.Peer.SecretChat && !excludePeerIds.contains(peer.id) && peer.canSendAnyMessage() }

    public override func perform(to peerIds: [EnginePeer.Id], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [EnginePeer.Id: StarsAmount] = [:]) -> Signal<Never, String> {
        guard let peerId = peerIds.first else { return .complete() }
        return openReply(to: peerId, threadId: threadId, origin: nil) |> ignoreValues |> castError(String.self)
    }
    func openReply(to peerId: EnginePeer.Id, threadId: Int64?, origin: AnalyticsContext?) -> Signal<Bool, NoError> {
        return context.engine.data.storedPeer(peerId) |> deliverOnMainQueue |> mapToSignal { [context, subject] peer in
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
    let messages: [EngineRawMessage]
    public let forwardingAnalyticsContext: AnalyticsContext
    public var messageIds: [EngineMessage.Id] { messages.map(\.id) }
    private let album: Bool, options: ChatForwardOptions, chosen: ((Bool) -> Void)?, getMessages: (([EngineMessage.Id], Bool) -> Signal<[EngineRawMessage], NoError>)?
    public init(_ context: any AccountContextProtocol, messages: [EngineRawMessage], options: ChatForwardOptions = .init(), chosen: ((Bool) -> Void)? = nil, album: Bool = false, getMessages: (([EngineMessage.Id], Bool) -> Signal<[EngineRawMessage], NoError>)? = nil, analyticsContext: AnalyticsContext? = nil) {
        self.forwardingAnalyticsContext = restrictingAnalytics(shareAnalyticsContext(context, inherited: analyticsContext), for: messages)
        (self.messages, self.options, self.chosen, self.album, self.getMessages) = (messages, options, chosen, album, getMessages)
        super.init(context)
    }
    public override var messagesCount: Int { messages.count }
    public override var multipleSelection: Bool { false }
    public override var searchPlaceholderKey: String { "ShareModal.Search.ForwardPlaceholder" }
    var sendsDirectly: Bool { scheduleDate != nil || withoutSound }
    private var containsRichText: Bool { messages.contains { $0.attributes.contains { $0 is RichTextMessageAttribute } } }
    static func pollForwardError(for messages: [EngineRawMessage], to peers: [EngineRawPeer]) -> String? { peers.contains(where: \.isChannel) && messages.contains(where: { ($0.media.first as? TelegramMediaPoll)?.publicity == .public }) ? L.poll.forwardError : nil }
    public override func possibilityPerformTo(_ peer: EngineRawPeer) -> Bool { (!peer.isSecretChat || !containsRichText) && !excludePeerIds.contains(peer.id) && messages.allSatisfy { peer.accepts($0) } }

    public override func perform(to peerIds: [EnginePeer.Id], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [EnginePeer.Id: StarsAmount] = [:]) -> Signal<Never, String> {
        performObserved(to: peerIds, threadId: threadId, comment: comment, sendPaidMessageStars: sendPaidMessageStars) |> ignoreValues
    }

    public func chatHistoryPerformObserved(to peerId: EnginePeer.Id, threadId: Int64?) -> Signal<ChatHistoryForwardResult, String> { performObserved(to: [peerId], threadId: threadId) }

    public func performObserved(to peerIds: [EnginePeer.Id], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [EnginePeer.Id: StarsAmount] = [:]) -> Signal<ChatHistoryForwardResult, String> {
        let origin = shareAnalyticsContext(context, inherited: forwardingAnalyticsContext, restricting: peerIds)
        return origin.withPresentation {
            origin.preservingPresentation(performForward(to: peerIds, threadId: threadId, comment: comment, sendPaidMessageStars: sendPaidMessageStars, analyticsContext: origin))
        }
    }

    private static let deliveryResultMap: [SharePickerResult: ChatHistoryForwardResult] = [.accepted: .accepted, .partiallyAccepted: .partiallyAccepted, .rejected: .rejected]
    private static func forwardResult(_ deliveries: [ShareRecipientDelivery]) -> ChatHistoryForwardResult { deliveryResultMap[SharePickerResult(deliveries: deliveries)] ?? .acceptanceUnknown }

    private func performForward(to peerIds: [EnginePeer.Id], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [EnginePeer.Id: StarsAmount], analyticsContext: AnalyticsContext) -> Signal<ChatHistoryForwardResult, String> {
        if containsRichText, peerIds.contains(where: { $0.namespace == Namespaces.Peer.SecretChat }) { return .single(.restricted) }
        let context = self.context, messageIds = self.messageIds, options = self.options, chosen = self.chosen
        if let peerId = peerIds.first, peerIds.count == 1 && !sendsDirectly {
            let album = self.album, nonEmptyComment = comment.flatMap { $0.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            let peerSignal = context.engine.data.storedPeer(peerId)
            let messagesSignal = getMessages?(messageIds, album) ?? context.engine.chatMessages(messageIds, album: album)
            let draftSignal = nonEmptyComment == nil ? .single(nil) : context.engine.peers.getOpaqueChatInterfaceState(peerId: peerId, threadId: threadId)
            return combineLatest(messagesSignal, peerSignal, draftSignal) |> take(1) |> deliverOnMainQueue |> castError(String.self) |> mapToSignal { messages, peer, stored -> Signal<ChatHistoryForwardResult, String> in
                var origin = restrictingAnalytics(analyticsContext, for: messages)
                if let peer { origin = origin.restricting(peerId: peer.id) }
                return origin.withPresentation {
                    let resolvedIds = messages.map(\.id)
                    guard !resolvedIds.isEmpty else { return .single(.sourceUnavailable) }
                    guard let destination = peer else { return .single(.targetUnavailable) }
                    let peer = destination._asPeer()
                    if peer.isSecretChat, messages.contains(where: { $0.attributes.contains { $0 is RichTextMessageAttribute } }) {
                        return .single(.restricted)
                    }
                    if let error = Self.pollForwardError(for: messages, to: [peer]) {
                        return .single(.restricted) |> then(.fail(error))
                    }
                    guard !peer.isCommunity else { return .single(.completionUnknown) }
                    let navigation = context.bindings.rootNavigation(), allowedComment = peer.canSendMessage() ? nonEmptyComment : nil
                    let chat = chatSession(navigation.controller).flatMap { $0.chatLocation.peerId == peerId && $0.chatLocation.threadId == threadId ? $0 : nil }
                    let drafts = [stored?.synchronizeableInputState?.text, chat?.chatInteraction.presentation.interfaceState.inputState.inputText]
                    if peerId == context.peerId || allowedComment != nil && drafts.contains(where: { $0?.isEmpty == false }) {
                        chosen?(true)
                        clearChatSelection(navigation)
                        return self.forwardBatch(resolvedIds, with: allowedComment, to: [peerId], threadId: threadId, sendPaidMessageStars: sendPaidMessageStars, options: options, origin: origin)
                        |> deliverOnMainQueue |> map(Self.forwardResult)
                        |> afterNext { if $0 == .accepted && peerId == context.peerId { delay(0.2) { origin.withPresentation { LoomAppUI.success(for: context.window, seconds: 1.0) } } } }
                    }
                    if threadId == nil, let chat, chat.chatInteraction.mode == .history {
                        chat.inheritAnalyticsContext(origin)
                        chosen?(true)
                        chat.chatInteraction.update {
                            $0.withoutSelectionState().updatedInterfaceState { $0.withUpdatedForwardMessageIds(resolvedIds, options: options).withUpdatedDraft(allowedComment) }
                        }
                        return .single(.draftPrepared)
                    }
                    return shareOpenDestination(context: context, peer: destination, threadId: threadId, initialAction: .forward(messageIds: resolvedIds, options: options, text: allowedComment, behavior: .automatic), origin: origin, chosen: chosen)
                    |> map { $0 ? .destinationReady : .restricted } |> castError(String.self)
                }
            }
        }
        if !peerIds.isEmpty { chosen?(true) }
        clearChatSelection(context.bindings.rootNavigation())
        return forwardBatch(messageIds, with: comment, to: peerIds, threadId: threadId, sendPaidMessageStars: sendPaidMessageStars, options: options, origin: analyticsContext) |> map(Self.forwardResult)
    }
}

func shareAIContent(_ share: ShareObject) -> ShareAIContent? {
    if let ids = (share as? ForwardMessagesObject)?.messageIds ?? (share as? ShareMessageObject)?.messageIds, !ids.isEmpty { return .messages(ids) }
    if let share = share as? ShareLinkObject {
        let text = [share.text, share.link].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
        return text.isEmpty ? nil : .text(text)
    }
    return nil
}

func canDisplaySharePeer(_ peer: EngineRawPeer, share: ShareObject) -> Bool {
    if peer.id == share.context.peerId && share.excludePeerIds.contains(peer.id) { return false }
    return peer.isCommunity ? (share.selectTopics || share.canSelectCommunity) : share.possibilityPerformTo(peer)
}
