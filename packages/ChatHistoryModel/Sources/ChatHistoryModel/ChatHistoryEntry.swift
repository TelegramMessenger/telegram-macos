import Foundation
import ChatPermissions
import Strings
import Postbox
import TelegramCore
import InAppSettings
import TelegramMediaImages
import ChatModeTypes
import FoundationUtils
import TelegramTheme
import TelegramContext
import TelegramUtils

public struct ChatPollStateData: Equatable {
    public let identifiers: [Data]
    public let isLoading: Bool
    public init(identifiers: [Data] = [], isLoading: Bool = false) {
        self.identifiers = identifiers
        self.isLoading = isLoading
    }
}

public struct WalletFiatRateProjection: Equatable {
    public let unitsPerGram: Double
    public let currencySymbol: String
    public init(unitsPerGram: Double, currencySymbol: String) {
        self.unitsPerGram = unitsPerGram
        self.currencySymbol = currencySymbol
    }
}

public struct MessageEntryAdditionalData: ValueEquatable {
    public struct ReactionsProjection: ValueEquatable {
        public let hash: Int32
        public let enabledValues: [MessageReaction.Reaction]

        public init?(from reactions: AvailableReactions?) {
            guard let reactions else { return nil }
            self.hash = reactions.hash
            self.enabledValues = reactions.enabled.map(\.value)
        }

        public func isValueEqual(to other: ReactionsProjection) -> Bool {
            hash == other.hash
        }
    }

    private final class StoredValue<Value: Equatable>: Equatable {
        let value: Value
        init(_ value: Value) { self.value = value }
        static func == (lhs: StoredValue, rhs: StoredValue) -> Bool { lhs === rhs || lhs.value == rhs.value }
    }

    public struct CachedDataProjection: Equatable {
        private let storedWallpaper: StoredValue<TelegramWallpaper>?
        public var wallpaper: TelegramWallpaper? { storedWallpaper?.value }

        public init?(from cachedData: CachedPeerData?) {
            guard let cachedData else { return nil }
            let wp = (cachedData as? CachedUserData)?.wallpaper ?? (cachedData as? CachedChannelData)?.wallpaper
            self.storedWallpaper = wp.map(StoredValue.init)
        }
    }

    public struct AutoDownloadProjection: ValueEquatable {
        private let customSettings: StoredValue<AutomaticMediaDownloadSettings>?
        public var settings: AutomaticMediaDownloadSettings { customSettings?.value ?? .defaultSettings }
        public let hash: UInt64

        public init(_ settings: AutomaticMediaDownloadSettings) {
            self.customSettings = settings == .defaultSettings ? nil : StoredValue(settings)
            var hasher = Hasher()
            hasher.combine(settings.automaticDownload)
            hasher.combine(settings.downloadFolder)
            hasher.combine(settings.automaticSaveDownloadedFiles)
            hasher.combine(ChatHistoryModelHooks.shared.lockdownGeneration())
            for cat in [settings.categories.photo, settings.categories.video, settings.categories.files] {
                hasher.combine(cat.privateChats)
                hasher.combine(cat.groupChats)
                hasher.combine(cat.channels)
                hasher.combine(cat.fileSize)
            }
            self.hash = UInt64(bitPattern: Int64(hasher.finalize()))
        }

        public func isValueEqual(to other: AutoDownloadProjection) -> Bool {
            hash == other.hash
        }

        public func isDownloable(_ message: Message) -> Bool {
            ChatHistoryModelHooks.shared.isDownloable(settings, message)
        }
    }

    public internal(set) var isThreadLoading: Bool
    public internal(set) var factCheckRevealed: Bool
    public internal(set) var solutionRevealed: Bool
    public let canHighlightLinks: Bool
    public internal(set) var isRevealed: Bool?
    public let storyReadMaxId: Int32?
    public let usesLocalVoiceTranscription: Bool

    public internal(set) var pollStateData: ChatPollStateData
    public let updatingMedia: ChatUpdatingMessageMedia?
    public let highlightFoundText: HighlightFoundText?
    public let summarize: ChatLiveTranslateContext.State.SummarizeResult?
    public let walletFiatRate: WalletFiatRateProjection?
    public let translate: ChatLiveTranslateContext.State.Result?
    public var replyTranslate: ChatLiveTranslateContext.State.Result?
    public let transcriptionTranslate: ChatLiveTranslateContext.State.TranscriptionResult?
    public internal(set) var transribeState: TranscribeAudioState?
    public let localVoiceTranscription: LocalVoiceTranscriptionState?
    public let messageEffect: AvailableMessageEffects.MessageEffect?
    private let storedEvent: StoredValue<AdminLogEvent>?
    public var eventLog: AdminLogEvent? { storedEvent?.value }

    public let cachedData: CachedDataProjection?
    public let reactions: ReactionsProjection?
    public let savedMessageTags: SavedMessageTags?
    public let monoforumState: MonoforumUIState?
    public let recommendedChannels: RecommendedChannels?
    public let authorStoryStats: PeerStoryStats?
    public let quoteRevealed: Set<Int>
    public let detailsExpanded: Set<Int>
    public let automaticDownload: AutoDownloadProjection
    public let chatTheme: TelegramPresentationTheme?
    public let codeSyntaxData: [CodeSyntaxKey: CodeSyntaxResult]

    public var transcribeTranslate: String? { transcriptionTranslate?.text }
    public var transcribeTranslateLoading: Bool {
        if case .loading = transcriptionTranslate { return true }
        return false
    }

    public init(pollStateData: ChatPollStateData = ChatPollStateData(), highlightFoundText: HighlightFoundText? = nil, isThreadLoading: Bool = false, updatingMedia: ChatUpdatingMessageMedia? = nil, chatTheme: TelegramPresentationTheme? = nil, reactions: ReactionsProjection? = nil, transribeState: TranscribeAudioState? = nil, usesLocalVoiceTranscription: Bool = false, localVoiceTranscription: LocalVoiceTranscriptionState? = nil, transcriptionTranslate: ChatLiveTranslateContext.State.TranscriptionResult? = nil, eventLog: AdminLogEvent? = nil, isRevealed: Bool? = nil, translate: ChatLiveTranslateContext.State.Result? = nil, replyTranslate: ChatLiveTranslateContext.State.Result? = nil, storyReadMaxId: Int32? = nil, authorStoryStats: PeerStoryStats? = nil, cachedData: CachedDataProjection? = nil, recommendedChannels: RecommendedChannels? = nil, automaticDownload: AutoDownloadProjection = AutoDownloadProjection(.defaultSettings), savedMessageTags: SavedMessageTags? = nil, codeSyntaxData: [CodeSyntaxKey: CodeSyntaxResult] = [:], messageEffect: AvailableMessageEffects.MessageEffect? = nil, factCheckRevealed: Bool = false, solutionRevealed: Bool = false, quoteRevealed: Set<Int> = Set(), detailsExpanded: Set<Int> = Set(), monoforumState: MonoforumUIState? = nil, canHighlightLinks: Bool = true, summarize: ChatLiveTranslateContext.State.SummarizeResult? = nil, walletFiatRate: WalletFiatRateProjection? = nil) {
        self.pollStateData = pollStateData
        self.highlightFoundText = highlightFoundText
        self.isThreadLoading = isThreadLoading
        self.updatingMedia = updatingMedia
        self.chatTheme = chatTheme
        self.reactions = reactions
        self.transribeState = transribeState
        self.usesLocalVoiceTranscription = usesLocalVoiceTranscription
        self.localVoiceTranscription = localVoiceTranscription
        self.transcriptionTranslate = transcriptionTranslate
        self.storedEvent = eventLog.map(StoredValue.init)
        self.isRevealed = isRevealed
        self.translate = translate
        self.replyTranslate = replyTranslate
        self.storyReadMaxId = storyReadMaxId
        self.authorStoryStats = authorStoryStats
        self.cachedData = cachedData
        self.recommendedChannels = recommendedChannels
        self.automaticDownload = automaticDownload
        self.savedMessageTags = savedMessageTags
        self.codeSyntaxData = codeSyntaxData
        self.messageEffect = messageEffect
        self.factCheckRevealed = factCheckRevealed
        self.solutionRevealed = solutionRevealed
        self.quoteRevealed = quoteRevealed
        self.detailsExpanded = detailsExpanded
        self.monoforumState = monoforumState
        self.canHighlightLinks = canHighlightLinks
        self.summarize = summarize
        self.walletFiatRate = walletFiatRate
    }

    public func isValueEqual(to other: MessageEntryAdditionalData) -> Bool {
        let lhs = self
        let rhs = other
        if lhs.isThreadLoading != rhs.isThreadLoading { return false }
        if lhs.factCheckRevealed != rhs.factCheckRevealed { return false }
        if lhs.solutionRevealed != rhs.solutionRevealed { return false }
        if lhs.canHighlightLinks != rhs.canHighlightLinks { return false }
        if lhs.isRevealed != rhs.isRevealed { return false }
        if lhs.storyReadMaxId != rhs.storyReadMaxId { return false }

        if lhs.pollStateData != rhs.pollStateData { return false }
        if lhs.updatingMedia != rhs.updatingMedia { return false }
        if lhs.highlightFoundText != rhs.highlightFoundText { return false }
        if lhs.summarize != rhs.summarize { return false }
        if lhs.walletFiatRate != rhs.walletFiatRate { return false }
        if lhs.translate != rhs.translate { return false }
        if lhs.replyTranslate != rhs.replyTranslate { return false }
        if lhs.transcriptionTranslate != rhs.transcriptionTranslate { return false }
        if lhs.transribeState != rhs.transribeState { return false }
        if lhs.usesLocalVoiceTranscription != rhs.usesLocalVoiceTranscription { return false }
        if lhs.localVoiceTranscription != rhs.localVoiceTranscription { return false }
        if lhs.messageEffect != rhs.messageEffect { return false }
        if lhs.storedEvent != rhs.storedEvent { return false }

        if lhs.cachedData != rhs.cachedData { return false }
        if lhs.reactions != rhs.reactions { return false }
        if lhs.savedMessageTags != rhs.savedMessageTags { return false }
        if lhs.monoforumState != rhs.monoforumState { return false }
        if lhs.recommendedChannels != rhs.recommendedChannels { return false }
        if lhs.authorStoryStats != rhs.authorStoryStats { return false }
        if lhs.quoteRevealed != rhs.quoteRevealed { return false }
        if lhs.detailsExpanded != rhs.detailsExpanded { return false }
        if lhs.automaticDownload != rhs.automaticDownload { return false }
        if lhs.chatTheme != rhs.chatTheme { return false }

        if lhs.codeSyntaxData != rhs.codeSyntaxData { return false }

        return true
    }
}

public struct HighlightFoundText: Equatable {
    public let query: String
    public let isMessage: Bool
    public init(query: String, isMessage: Bool) {
        self.query = query
        self.isMessage = isMessage
    }
}

private struct HistoryNoticeId: Hashable {
    enum Kind: Hashable {
        case processing, payment, diceOutcome, suggestedPost
    }
    let kind: Kind
    let stableId: UInt32
}

public struct ChatHistoryEntryData: ValueEquatable {
    public let isFakeMessage: Bool
    public let isBelow: Bool
    fileprivate var notice: HistoryNoticeId.Kind?
    public let location: MessageHistoryEntryLocation?
    public let autoPlay: AutoplayMediaPreferences?
    public internal(set) var additionData: MessageEntryAdditionalData

    fileprivate init(notice: HistoryNoticeId.Kind, data: MessageEntryAdditionalData = .init()) {
        self.init(nil, data, isFakeMessage: true, isBelow: notice == .diceOutcome)
        self.notice = notice
    }

    public init(_ location: MessageHistoryEntryLocation? = nil, _ additionData: MessageEntryAdditionalData = .init(), _ autoPlay: AutoplayMediaPreferences? = nil, isFakeMessage: Bool = false, isBelow: Bool = false) {
        self.location = location
        self.additionData = additionData
        self.autoPlay = autoPlay
        self.isFakeMessage = isFakeMessage
        self.isBelow = isBelow
    }

    public func isValueEqual(to other: ChatHistoryEntryData) -> Bool {
        let lhs = self
        let rhs = other
        if lhs.isFakeMessage != rhs.isFakeMessage { return false }
        if lhs.isBelow != rhs.isBelow { return false }
        if lhs.notice != rhs.notice { return false }
        if lhs.location != rhs.location { return false }
        if lhs.autoPlay != rhs.autoPlay { return false }
        return lhs.additionData == rhs.additionData
    }
}

private struct EventLogMessageID: Hashable {
    let eventId: AdminLogEventId
}

public enum ChatHistoryEntry: ValueEquatable, ValueComparable {
    public enum TopicType: Equatable {
        case peer(EnginePeer)
        case topic(Int64, Message.AssociatedThreadInfo)
    }

    case MessageEntry(Message, MessageIndex, Bool, ChatItemRenderType, ChatItemType, ForwardItemType?, ChatHistoryEntryData)
    case groupedPhotos([ChatHistoryEntry], groupInfo: MessageGroupInfo)
    case UnreadEntry(MessageIndex, ChatItemRenderType, TelegramPresentationTheme, ChatHistoryEntryData)
    case DateEntry(MessageIndex, ChatItemRenderType, TelegramPresentationTheme, ChatHistoryEntryData)
    case bottom(TelegramPresentationTheme)
    case empty(MessageIndex, TelegramPresentationTheme)
    case commentsHeader(Bool, MessageIndex, ChatItemRenderType)
    case repliesHeader(Bool, MessageIndex, ChatItemRenderType)
    case topThreadInset(CGFloat, MessageIndex, ChatItemRenderType)
    case userInfo(PeerStatusSettings, EnginePeer, GroupsInCommonState?, MessageIndex, ChatItemRenderType, TelegramPresentationTheme)
    case topicSeparator(MessageIndex, TopicType, ChatItemRenderType, ChatHistoryEntryData)
    case newThread(MessageIndex, ChatItemRenderType, ChatHistoryEntryData)

    private var messageData: ChatHistoryEntryData? {
        switch self {
        case let .MessageEntry(_, _, _, _, _, _, data): return data
        case let .groupedPhotos(entries, _): return entries.first?.messageData
        default: return nil
        }
    }

    public var message: Message? {
        if case let .MessageEntry(message, _, _, _, _, _, _) = self { return message }
        return nil
    }

    public var firstMessage: Message? {
        switch self {
        case let .MessageEntry(message, _, _, _, _, _, _): return message
        case let .groupedPhotos(entries, _): return entries.first?.message
        default: return nil
        }
    }

    public var messages: [Message] {
        switch self {
        case let .MessageEntry(message, _, _, _, _, _, _): return [message]
        case let .groupedPhotos(entries, _): return entries.compactMap(\.message)
        default: return []
        }
    }

    public var autoplayMedia: AutoplayMediaPreferences {
        messageData?.autoPlay ?? .defaultSettings
    }

    public var renderType: ChatItemRenderType {
        switch self {
        case let .MessageEntry(_, _, _, renderType, _, _, _),
             let .DateEntry(_, renderType, _, _),
             let .UnreadEntry(_, renderType, _, _),
             let .commentsHeader(_, _, renderType),
             let .repliesHeader(_, _, renderType),
             let .topThreadInset(_, _, renderType),
             let .userInfo(_, _, _, _, renderType, _),
             let .topicSeparator(_, _, renderType, _),
             let .newThread(_, renderType, _):
            return renderType
        case let .groupedPhotos(entries, _):
            return entries.first!.renderType
        case .bottom, .empty:
            return .list
        }
    }

    public var itemType: ChatItemType? {
        if case let .MessageEntry(_, _, _, _, itemType, _, _) = self { return itemType }
        return nil
    }

    public var location: MessageHistoryEntryLocation? {
        if case let .MessageEntry(_, _, _, _, _, _, data) = self { return data.location }
        return nil
    }

    public var isFakeMessage: Bool {
        if case .topicSeparator = self { return true }
        return messageData?.isFakeMessage ?? false
    }

    public var isBelow: Bool {
        messageData?.isBelow ?? false
    }

    public var additionalData: MessageEntryAdditionalData {
        switch self {
        case let .MessageEntry(_, _, _, _, _, _, data),
             let .DateEntry(_, _, _, data),
             let .topicSeparator(_, _, _, data),
             let .UnreadEntry(_, _, _, data),
             let .newThread(_, _, data):
            return data.additionData
        case let .groupedPhotos(entries, _):
            return entries.first?.additionalData ?? MessageEntryAdditionalData()
        default:
            return MessageEntryAdditionalData()
        }
    }

    public var isRevealed: Bool {
        switch self {
        case let .MessageEntry(_, _, _, _, _, _, data): return data.additionData.isRevealed ?? false
        case let .groupedPhotos(entries, _): return entries.contains(where: \.isRevealed)
        default: return true
        }
    }

    public var stableId: ChatHistoryEntryId {
        switch self {
        case let .MessageEntry(message, _, _, _, _, _, data):
            if let notice = data.notice { return .maybeId(HistoryNoticeId(kind: notice, stableId: message.stableId)) }
            if let event = data.additionData.eventLog { return .maybeId(EventLogMessageID(eventId: event.id)) }
            return .message(message)
        case let .groupedPhotos(_, info): return .groupedPhotos(groupInfo: info)
        case let .DateEntry(index, _, _, _): return .date(index)
        case .UnreadEntry: return .unread
        case .bottom: return .bottom
        case let .empty(index, _): return .empty(index)
        case .commentsHeader: return .commentsHeader
        case .repliesHeader: return .repliesHeader
        case .topThreadInset: return .topThreadInset
        case let .topicSeparator(index, _, _, _): return .topicSeparator(index)
        case let .newThread(index, _, _): return .newThread(index)
        case .userInfo: return .userInfo
        }
    }

    public var index: MessageIndex {
        switch self {
        case let .MessageEntry(_, index, _, _, _, _, _),
             let .UnreadEntry(index, _, _, _),
             let .DateEntry(index, _, _, _),
             let .commentsHeader(_, index, _),
             let .repliesHeader(_, index, _),
             let .topThreadInset(_, index, _),
             let .empty(index, _),
             let .userInfo(_, _, _, index, _, _),
             let .topicSeparator(index, _, _, _),
             let .newThread(index, _, _):
            return index
        case let .groupedPhotos(entries, _): return entries.last!.index
        case .bottom: return MessageIndex.absoluteUpperBound()
        }
    }

    public func withUpdatedRenderType(_ renderType: ChatItemRenderType) -> ChatHistoryEntry {
        switch self {
        case let .MessageEntry(message, index, read, _, itemType, forwardType, data):
            return .MessageEntry(message, index, read, renderType, itemType, forwardType, data)
        case let .groupedPhotos(entries, groupInfo):
            return .groupedPhotos(entries.map { $0.withUpdatedRenderType(renderType) }, groupInfo: groupInfo)
        default:
            return self
        }
    }

    public func withUpdatedMessageMedia(_ media: Media) -> ChatHistoryEntry {
        if case let .MessageEntry(message, index, read, renderType, itemType, forwardType, data) = self {
            return .MessageEntry(message.withUpdatedMedia([media]), index, read, renderType, itemType, forwardType, data)
        }
        return self
    }

    public func isValueEqual(to other: ChatHistoryEntry) -> Bool {
        switch (self, other) {
        case let (.MessageEntry(lMsg, lIdx, lRead, lRender, lType, lFwd, lData), .MessageEntry(rMsg, rIdx, rRead, rRender, rType, rFwd, rData)):
            return lRead == rRead && lRender == rRender && lIdx == rIdx && lFwd == rFwd && lType == rType && lData == rData && lMsg == rMsg
        case let (.groupedPhotos(lEntries, lKey), .groupedPhotos(rEntries, rKey)):
            return lKey == rKey && lEntries == rEntries
        case let (.UnreadEntry(lIdx, lRender, lTheme, lData), .UnreadEntry(rIdx, rRender, rTheme, rData)),
             let (.DateEntry(lIdx, lRender, lTheme, lData), .DateEntry(rIdx, rRender, rTheme, rData)):
            return lRender == rRender && lIdx == rIdx && lData == rData && lTheme == rTheme
        case let (.bottom(lTheme), .bottom(rTheme)):
            return lTheme == rTheme
        case let (.empty(lIdx, lTheme), .empty(rIdx, rTheme)):
            return lIdx == rIdx && lTheme == rTheme
        case let (.commentsHeader(lEmpty, lIdx, lType), .commentsHeader(rEmpty, rIdx, rType)),
             let (.repliesHeader(lEmpty, lIdx, lType), .repliesHeader(rEmpty, rIdx, rType)):
            return lEmpty == rEmpty && lType == rType && lIdx == rIdx
        case let (.topThreadInset(lValue, lIdx, lType), .topThreadInset(rValue, rIdx, rType)):
            return lValue == rValue && lType == rType && lIdx == rIdx
        case let (.userInfo(lValue, lPeer, lGroups, lIdx, lRender, lTheme), .userInfo(rValue, rPeer, rGroups, rIdx, rRender, rTheme)):
            return lRender == rRender && lIdx == rIdx && lValue == rValue && lGroups == rGroups && lPeer == rPeer && lTheme == rTheme
        case let (.topicSeparator(lIdx, lPeer, lType, lData), .topicSeparator(rIdx, rPeer, rType, rData)):
            return lType == rType && lIdx == rIdx && lData == rData && lPeer == rPeer
        case let (.newThread(lIdx, lType, lData), .newThread(rIdx, rType, rData)):
            return lType == rType && lIdx == rIdx && lData == rData
        default:
            return false
        }
    }

    public func isValueLess(than other: ChatHistoryEntry) -> Bool {
        let lhsIndex = index
        let rhsIndex = other.index
        guard lhsIndex == rhsIndex else { return lhsIndex < rhsIndex }
        let lhsFake = isFakeMessage
        let rhsFake = other.isFakeMessage
        if lhsFake != rhsFake { return lhsFake ? !isBelow : other.isBelow }
        return stableId.stableIndex < other.stableId.stableIndex
    }
}

public func isEqualMessageList(lhs: [Message], rhs: [Message]) -> Bool {
    lhs.count == rhs.count && zip(lhs, rhs).allSatisfy(isEqualMessages)
}

private func syntheticServiceMessage(stableId: UInt32, peerId: PeerId, localId: Int32, timestamp: Int32, author: Peer, action: TelegramMediaActionType) -> Message {
    Message(
        stableId: stableId, stableVersion: 0,
        id: MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: localId),
        globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
        timestamp: timestamp, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [],
        forwardInfo: nil, author: author, text: "", attributes: [], media: [TelegramMediaAction(action: action)],
        peers: SimpleDictionary<PeerId, Peer>([author.id: author]),
        associatedMessages: SimpleDictionary<MessageId, Message>(), associatedMessageIds: [],
        associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:]
    )
}

private func hidesHistoryAction(_ action: TelegramMediaAction) -> Bool {
    switch action.action {
    case .historyCleared, .groupMigratedToChannel, .channelMigratedFromGroup: return true
    default: return false
    }
}

private func applyingAnimatedEmoji(to message: Message, animatedEmojiStickers: [String: StickerPackItem]) -> Message {
    let textRange = NSMakeRange(0, message.text.utf16.count)
    var customFileId: Int64?
    for entity in message.textEntities?.entities ?? [] {
        if case let .CustomEmoji(_, fileId) = entity.type,
           NSMakeRange(entity.range.lowerBound, entity.range.upperBound - entity.range.lowerBound).intersection(textRange) != nil {
            customFileId = fileId
            break
        }
    }
    let original = message.text.withoutColorizer
    guard original.isSingleEmoji else { return message }
    if let fileId = customFileId {
        guard let file = message.associatedMedia[MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile else { return message }
        let attributes = file.attributes + [.FileName(fileName: "telegram-animoji.tgs"), .Sticker(displayText: original, packReference: nil, maskData: nil)]
        return message.withUpdatedMedia([file.withUpdatedAttributes(attributes)]).withUpdatedText(original)
    }
    guard !animatedEmojiStickers.isEmpty, original.containsEmoji, let item = animatedEmojiStickers[original.emojiUnmodified] else { return message }
    if let peer = coreMessageMainPeer(message) as? TelegramChannel, permissionText(from: peer, for: [.banSendGifs, .banSendStickers]) != nil {
        return message
    }
    let file = item.file._parse()
    var attributes = file.attributes.compactMap { attribute -> TelegramMediaFileAttribute? in
        switch attribute {
        case .FileName: return nil
        case let .Sticker(_, packReference, maskData): return .Sticker(displayText: original, packReference: packReference, maskData: maskData)
        default: return attribute
        }
    }
    attributes.append(.FileName(fileName: "telegram-animoji.tgs"))
    return message.withUpdatedMedia([file.withUpdatedAttributes(attributes)])
}

private func applyingUpdatingMedia(_ updating: ChatUpdatingMessageMedia, to message: Message) -> Message {
    var message = message.withUpdatedText(updating.text)
    var attributes = message.attributes
    if let entities = updating.entities {
        if let index = attributes.firstIndex(where: { $0 is TextEntitiesMessageAttribute }) {
            attributes[index] = entities
        } else if !entities.entities.isEmpty {
            attributes.append(entities)
        }
    }
    let wasInverted = attributes.contains { $0 is InvertMediaMessageAttribute }
    if let inversion = updating.invertMediaAttribute, !wasInverted {
        attributes.append(inversion)
    } else if updating.invertMediaAttribute == nil, wasInverted {
        attributes.removeAll { $0 is InvertMediaMessageAttribute }
    }
    if updating.entities != nil || wasInverted != (updating.invertMediaAttribute != nil) {
        message = message.withUpdatedAttributes(attributes)
    }
    if case let .update(media) = updating.media {
        message = message.withUpdatedMedia([media.media])
    }
    return message
}

private func resolveMessageRank(for message: Message, ranks: CachedChannelAdminRanks?, topicCreatorId: PeerId?) -> (String?, AdminBadgeType) {
    var rank: String?
    var rankType: AdminBadgeType = .none
    if let rawRank = message.author.flatMap({ ranks?.ranks[$0.id] }) {
        switch rawRank {
        case let .admin(customTitle): rank = customTitle ?? L.chat.adminBadge; rankType = .admin
        case let .owner(customTitle): rank = customTitle ?? L.chat.ownerBadge; rankType = .owner
        case let .member(customTitle): rank = customTitle
        }
    } else if let topicCreatorId, message.author?.id == topicCreatorId {
        rank = L.chat.topicBadge
        rankType = .admin
    }
    if rank == nil, let rankAttr = message.attributes.first(where: { $0 is ParticipantRankMessageAttribute }) as? ParticipantRankMessageAttribute, !rankAttr.rank.isEmpty {
        rank = rankAttr.rank
    }
    return (rank, rankType)
}

private func resolveForwardType(for message: Message, itemType: inout ChatItemType, rank: String?, rankType: AdminBadgeType, renderType: ChatItemRenderType, prev: MessageHistoryEntry?, next: MessageHistoryEntry?) -> ForwardItemType? {
    var fwdType: ForwardItemType?
    if case .Short = itemType {
        if let prev {
            if prev.message.forwardInfo != nil, Int64(message.timestamp) - Int64(prev.message.timestamp) < Int64(simpleDif) {
                let isBottom = next.map {
                    message.author?.id != $0.message.author?.id || Int64($0.message.timestamp) - Int64(message.timestamp) > Int64(simpleDif) || $0.message.forwardInfo == nil
                } ?? true
                fwdType = isBottom ? .Bottom : .Inside
            } else {
                fwdType = .ShortHeader
            }
        }
    } else {
        fwdType = .ShortHeader
    }
    if let forwardType = fwdType, forwardType == .ShortHeader || forwardType == .FullHeader, renderType != .bubble {
        itemType = .Full(rank: rank, rankType: rankType, header: .normal)
        if forwardType == .ShortHeader, let next, next.message.forwardInfo != nil,
           message.author?.id == next.message.author?.id || Int64(next.message.timestamp) - Int64(message.timestamp) < Int64(simpleDif) {
            fwdType = .FullHeader
        }
    }
    return fwdType
}

private func applyingChannelDiscussionReadState(_ readState: MessageId, to message: Message) -> Message {
    for (i, attr) in message.attributes.enumerated() {
        if let attribute = attr as? ReplyThreadMessageAttribute {
            if let maxReadMessageId = attribute.maxReadMessageId, maxReadMessageId < readState.id {
                var attributes = message.attributes
                attributes[i] = ReplyThreadMessageAttribute(count: attribute.count, latestUsers: attribute.latestUsers, commentsPeerId: attribute.commentsPeerId, maxMessageId: attribute.maxMessageId, maxReadMessageId: readState.id)
                return message.withUpdatedAttributes(attributes)
            }
            break
        }
    }
    return message
}

func sortedHistoryEntries(_ entries: [ChatHistoryEntry]) -> [ChatHistoryEntry] {
    guard entries.count > 1 else { return entries }
    var isSorted = true
    var prevIndex = entries[0].index
    for i in 1 ..< entries.count {
        let curIndex = entries[i].index
        if curIndex < prevIndex || (curIndex == prevIndex && entries[i] < entries[i - 1]) {
            isSorted = false
            break
        }
        prevIndex = curIndex
    }
    if isSorted { return entries }
    let order: [Int]
    if entries.count <= 2_048 {
        let indices = entries.map(\.index)
        order = entries.indices.sorted { indices[$0] == indices[$1] ? entries[$0] < entries[$1] : indices[$0] < indices[$1] }
    } else {
        order = entries.indices.sorted { entries[$0] < entries[$1] }
    }
    return order.map { entries[$0] }
}

public func animatedEmojiStickerCandidateKey(_ message: Message) -> String? {
    let message = message.withAppliedEphemeralReplacementMessage()
    guard message.media.isEmpty, mayBeSingleEmojiText(message.text) else { return nil }
    let original = message.text.withoutColorizer
    return original.containsEmoji ? original.emojiUnmodified : nil
}

private func mayBeSingleEmojiText(_ text: String) -> Bool {
    let utf16Count = text.utf16.count
    return utf16Count > 0 && utf16Count <= 7 && text.utf8.contains { $0 >= 0x80 }
}

public func messageEntries(_ messagesEntries: [MessageHistoryEntry], location: ChatLocation? = nil, maxReadIndex: MessageIndex? = nil, dayGrouping: Bool = false, renderType: ChatItemRenderType = .list, includeBottom: Bool = false, timeDifference: TimeInterval = 0, ranks: CachedChannelAdminRanks? = nil, pollAnswersLoading: [MessageId: ChatPollStateData] = [:], threadLoading: MessageId? = nil, groupingPhotos: Bool = false, autoplayMedia: AutoplayMediaPreferences? = nil, searchState: SearchMessagesResultState? = nil, animatedEmojiStickers: [String: StickerPackItem] = [:], topFixedMessages: [Message]? = nil, customChannelDiscussionReadState: MessageId? = nil, customThreadOutgoingReadState: MessageId? = nil, addRepliesHeader: Bool = false, addWelcomeMessagesHeader: Bool = false, addTopThreadInset: CGFloat? = nil, updatingMedia: [MessageId: ChatUpdatingMessageMedia] = [:], adMessage: Message? = nil, dynamicAdMessages: [Message] = [], chatTheme: TelegramPresentationTheme = theme, reactions: AvailableReactions? = nil, transribeState: [MessageId: TranscribeAudioState] = [:], useLocalVoiceTranscription: Bool = false, prefersLocalVoiceTranscription: Bool = false, localVoiceTranscriptions: [MessageId: LocalVoiceTranscriptionState] = [:], topicCreatorId: PeerId? = nil, mediaRevealed: Set<MessageId> = Set(), translate: ChatLiveTranslateContext.State? = nil, storyState: PeerExpiringStoryListContext.State? = nil, peerStoryStats: [PeerId: PeerStoryStats] = [:], cachedData: CachedPeerData? = nil, peer: Peer? = nil, recommendedChannels: RecommendedChannels? = nil, includeJoin: Bool = false, laterId: MessageIndex? = nil, automaticDownload: AutomaticMediaDownloadSettings = .defaultSettings, savedMessageTags: SavedMessageTags? = nil, contentSettings: ContentSettings? = nil, codeSyntaxData: [CodeSyntaxKey: CodeSyntaxResult] = [:], messageEffects: AvailableMessageEffects? = nil, factCheckRevealed: Set<MessageId> = Set(), solutionRevealed: Set<MessageId> = Set(), quoteRevealed: Set<QuoteMessageIndex> = Set(), detailsExpanded: Set<DetailsMessageIndex> = Set(), peerStatus: PeerStatusSettings? = nil, commonGroups: GroupsInCommonState? = nil, monoforumState: MonoforumUIState? = nil, accountPeerId: PeerId? = nil, contentConfig: ContentSettingsConfiguration = .default, walletFiatRate: WalletFiatRateProjection? = nil, bubbleRuns: BubbleRunRule = .standard) -> [ChatHistoryEntry] {
    if peer?.restrictionText(contentSettings) != nil { return [] }

    var entries: [ChatHistoryEntry] = []
    let entryAutoplayMedia = ChatHistoryModelHooks.shared.effectiveAutoplayMedia(autoplayMedia)
    var groupedPhotos: [ChatHistoryEntry] = []
    var groupInfo: MessageGroupInfo?
    var messagesEntries = (cachedData as? CachedChannelData)?.isNotAccessible == true ? [] : messagesEntries

    var topMessageIndex: Int?
    if let topMessages = topFixedMessages, !topMessages.isEmpty {
        messagesEntries.insert(contentsOf: topMessages.map { MessageHistoryEntry(message: $0, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false)) }, at: 0)
        topMessageIndex = topMessages.count - 1
    }

    let joinMessage: Message? = {
        guard includeJoin, let channelPeer = peer else { return nil }
        if case let .peer(peerId) = location, let invitedOn = (cachedData as? CachedChannelData)?.invitedOn {
            return syntheticServiceMessage(stableId: UInt32.max - 1000, peerId: peerId, localId: 0, timestamp: invitedOn, author: channelPeer, action: .joinedByRequest)
        }
        if let channel = channelPeer as? TelegramChannel, case .broadcast = channel.info, case .member = channel.participationStatus {
            return syntheticServiceMessage(stableId: UInt32.max - 1000, peerId: channel.id, localId: 0, timestamp: channel.creationDate, author: channelPeer, action: .joinedChannel)
        }
        return nil
    }()

    let isNewThread = messagesEntries.last?.message.threadId == EngineMessage.newTopicThreadId
    func includesEntry(_ entry: MessageHistoryEntry) -> Bool {
        if isNewThread, entry.message.threadId != EngineMessage.newTopicThreadId { return false }
        if chatHistoryMessageIsUndisplayedForumRoot(entry.message, location: location, peer: peer) { return false }
        if let action = entry.message.media.first as? TelegramMediaAction {
            if hidesHistoryAction(action), updatingMedia[entry.message.id] == nil,
               entry.message.withAppliedEphemeralReplacementMessage() === entry.message {
                return false
            }
            switch action.action {
            case .topicCreated: return topicCreatorId == nil
            case .todoAppendTasks, .todoCompletions:
                if topicCreatorId == nil, let reply = entry.message.replyAttribute {
                    return entry.message.associatedMessages[reply.messageId] != nil
                }
            default: break
            }
        }
        return true
    }

    if let skipped = messagesEntries.firstIndex(where: { !includesEntry($0) }) {
        var visible = Array(messagesEntries[..<skipped])
        for index in skipped ..< messagesEntries.count {
            if index != skipped, includesEntry(messagesEntries[index]) { visible.append(messagesEntries[index]) }
            if index == topMessageIndex { topMessageIndex = visible.indices.last }
        }
        messagesEntries = visible
    }

    func displayedTimestamp(_ timestamp: Int32) -> Int32 {
        Int32(max(TimeInterval(Int32.min), min(TimeInterval(timestamp) - timeDifference, TimeInterval(Int32.max))))
    }
    func displayedIndex(_ message: Message) -> MessageIndex {
        MessageIndex(id: message.id, timestamp: displayedTimestamp(message.timestamp))
    }

    let plainFull: ChatItemType = .Full(rank: nil, rankType: .none, header: .normal)

    func appendNotice(for message: Message, text: String, notice: HistoryNoticeId.Kind, stableIdOffset: UInt32 = UInt32(Int32.max), index: MessageIndex? = nil, clearContent: Bool = false, timestamp: Int32? = nil, data: MessageEntryAdditionalData = .init()) {
        let action = TelegramMediaAction(action: .customText(text: text, entities: [], additionalAttributes: nil))
        var service = (clearContent ? message.withUpdatedText("").withUpdatedAttributes([]) : message)
            .withUpdatedMedia([action]).withUpdatedStableId(message.stableId &+ stableIdOffset)
        if let timestamp { service = service.withUpdatedTimestamp(timestamp) }
        entries.append(.MessageEntry(service, index ?? displayedIndex(service), false, renderType, plainFull, nil, ChatHistoryEntryData(notice: notice, data: data)))
    }

    func appendNotices(for entry: ChatHistoryEntry) {
        guard let message = entry.firstMessage else { return }
        if !message.attributes.isEmpty {
            if message.pendingProcessingAttribute != nil {
                appendNotice(for: message, text: L.chat.videoProccessingService, notice: .processing)
            }
            if let attr = message.paidStarsAttribute, let author = message.author, message.peers[message.id.peerId]?.isUser == true {
                let count: Int
                switch entry {
                case let .groupedPhotos(values, _): count = values.count
                case .MessageEntry: count = 1
                default: count = 0
                }
                let stars = L.star.listItemCount(Int(attr.stars.value) * count)
                let isPeer = author.id == message.id.peerId
                let text = count == 1
                    ? (isPeer ? L.notification.paidMessage(author.compactDisplayTitle, stars) : L.notification.paidMessageYou(stars))
                    : (isPeer ? L.notification.paidMessageMany(author.compactDisplayTitle, stars, L.notification.paidMessages(count)) : L.notification.paidMessageYouMany(stars, L.notification.paidMessages(count)))
                if !text.isEmpty {
                    appendNotice(for: message, text: text, notice: .payment, index: entry.index, clearContent: true, data: .init(chatTheme: chatTheme))
                }
            }
        }
        for case let dice as TelegramMediaDice in message.media {
            if let gameOutcome = dice.gameOutcome {
                if gameOutcome.tonAmount > 0 {
                    let ton = String(format: "%.2f", Double(gameOutcome.tonAmount) / 1_000_000_000)
                    let text = (message.author.map { $0.id != accountPeerId } ?? false)
                        ? L.chatHistory.diceWonOther(message.author!.compactDisplayTitle, ton)
                        : L.chatHistory.diceWonYou(ton)
                    appendNotice(for: message, text: text, notice: .diceOutcome, stableIdOffset: UInt32(Int32.max - 1))
                }
                break
            }
        }
        if !message.attributes.isEmpty, let attr = message.suggestPostAttribute {
            let text = "post_suggest:\(attr.amount?.amount.value ?? 0):\(attr.timestamp ?? 0):\(attr.amount?.currency.stringValue ?? XTR)"
            appendNotice(for: message, text: text, notice: .suggestedPost, timestamp: Int32(clamping: Int64(message.timestamp) - 1), data: entry.additionalData)
        }
    }

    func dateIndex(for day: Int64, peerId: PeerId) -> MessageIndex {
        MessageIndex.lowerBound(peerId: peerId, namespace: Namespaces.Message.Cloud).withUpdatedTimestamp(Int32(clamping: day))
    }

    func topicSeparatorType(after message: Message, before next: Message) -> ChatHistoryEntry.TopicType? {
        guard let nextId = next.threadId, nextId != message.threadId, location?.threadId == nil else { return nil }
        if let accountPeerId, (location?.peerId ?? message.id.peerId).isRepliesOrSavedMessages(accountPeerId: accountPeerId) { return nil }
        if let peer = next.peers[PeerId(nextId)] { return .peer(.init(peer)) }
        return next.associatedThreadInfo.map { .topic(nextId, $0) }
    }

    func insertTopicSeparator(_ entry: ChatHistoryEntry, _ next: MessageHistoryEntry?) {
        guard let message = entry.firstMessage, let next = next?.message,
              let type = topicSeparatorType(after: message, before: next) else { return }
        entries.append(.topicSeparator(displayedIndex(next), type, renderType, ChatHistoryEntryData(nil, entry.additionalData)))
    }

    let sharedReactionsProjection = MessageEntryAdditionalData.ReactionsProjection(from: reactions)
    let sharedCachedDataProjection = MessageEntryAdditionalData.CachedDataProjection(from: cachedData)
    let sharedAutoDownloadProjection = MessageEntryAdditionalData.AutoDownloadProjection(automaticDownload)

    var codeSyntaxByMessage: [MessageId: [CodeSyntaxKey: CodeSyntaxResult]] = [:]
    for (key, value) in codeSyntaxData { codeSyntaxByMessage[key.messageId, default: [:]][key] = value }

    var quoteRevealedByMessage: [MessageId: Set<Int>] = [:]
    for q in quoteRevealed { quoteRevealedByMessage[q.messageId, default: []].insert(q.index) }

    var detailsExpandedByMessage: [MessageId: Set<Int>] = [:]
    for d in detailsExpanded { detailsExpandedByMessage[d.messageId, default: []].insert(d.index) }

    let canHighlightLinksDefault = peer?.isUser == false || (peerStatus?.flags.isDisjoint(with: .suspiciousPeer) ?? true)
    let lastIncoming = messagesEntries.lastIndex { $0.message.flags.contains(.Incoming) } ?? -1
    entries.reserveCapacity(messagesEntries.count + (dayGrouping ? 16 : 4))

    let emptyPollData = ChatPollStateData()
    let emptyCodeSyntax: [CodeSyntaxKey: CodeSyntaxResult] = [:]
    let emptyIndices: Set<Int> = []
    let baseAdditionalData = MessageEntryAdditionalData(
        chatTheme: chatTheme, reactions: sharedReactionsProjection, isRevealed: false,
        cachedData: sharedCachedDataProjection, automaticDownload: sharedAutoDownloadProjection,
        savedMessageTags: savedMessageTags, monoforumState: monoforumState, canHighlightLinks: canHighlightLinksDefault
    )

    let hasVoiceTranscriptionOption = useLocalVoiceTranscription || prefersLocalVoiceTranscription
    let hasAnyPerMessageOverride = !pollAnswersLoading.isEmpty || searchState != nil || threadLoading != nil || !updatingMedia.isEmpty || !transribeState.isEmpty || hasVoiceTranscriptionOption || !localVoiceTranscriptions.isEmpty || translate != nil || !mediaRevealed.isEmpty || storyState != nil || !peerStoryStats.isEmpty || !codeSyntaxByMessage.isEmpty || messageEffects != nil || !factCheckRevealed.isEmpty || !solutionRevealed.isEmpty || !quoteRevealedByMessage.isEmpty || !detailsExpandedByMessage.isEmpty || walletFiatRate != nil

    func flushGroupedPhotos() {
        guard !groupedPhotos.isEmpty else { return }
        if let currentGroupInfo = groupInfo {
            let groupEntry: ChatHistoryEntry = groupedPhotos.count > 1 ? .groupedPhotos(groupedPhotos, groupInfo: currentGroupInfo) : groupedPhotos[0]
            entries.append(groupEntry)
            appendNotices(for: groupEntry)
        }
        groupedPhotos.removeAll(keepingCapacity: true)
        groupInfo = nil
    }

    var days = ChatHistoryDayLookup()
    var lastVisibleDay: Int64?
    var pendingDateIndex: Int?
    var previousBubblePair: (upper: Message, lower: Message, merged: Bool)?
    var cachedGroupRun: (groupInfo: MessageGroupInfo, endIndex: Int, prev: MessageHistoryEntry?, next: MessageHistoryEntry?)?

    func isSameBubbleGroup(_ upper: Message, _ lower: Message) -> Bool {
        guard let accountPeerId else { return false }
        let isWelcome = Namespaces.Message.allWelcomeMessages.contains(upper.id.namespace) && Namespaces.Message.allWelcomeMessages.contains(lower.id.namespace)
        if !isWelcome {
            let upperTime = dayGrouping ? displayedTimestamp(upper.timestamp) : upper.timestamp
            let lowerTime = dayGrouping ? displayedTimestamp(lower.timestamp) : lower.timestamp
            if days.id(for: upperTime) != days.id(for: lowerTime) { return false }
        }
        if let maxReadIndex, maxReadIndex >= upper.index && maxReadIndex < lower.index { return false }
        if upper.threadId != lower.threadId, let peer = upper.peers[upper.id.peerId], peerIsChannelForum(peer) { return false }
        if monoforumState != nil, topicSeparatorType(after: upper, before: lower) != nil { return false }
        return shouldMergeBubbles(upper: upper, lower: lower, accountPeerId: accountPeerId, rule: bubbleRuns)
    }

    func resolveAdditionalData(for message: Message) -> MessageEntryAdditionalData {
        guard hasAnyPerMessageOverride else { return baseAdditionalData }
        let highlightFoundText = (searchState != nil && (!message.text.isEmpty || message.audioTranscription != nil) && searchState!.containsMessage(message)) ? HighlightFoundText(query: searchState!.query, isMessage: true) : nil
        let entryPollData = pollAnswersLoading.isEmpty ? nil : pollAnswersLoading[message.id]
        let messageTranslate = translate?.translationResult(for: message, accountPeerId: accountPeerId)
        let replyTranslate = translate.flatMap { t in message.replyAttribute.flatMap { message.associatedMessages[$0.messageId] }.flatMap { t.replyTranslationResult(for: $0) } }
        let messageEffect = (messageEffects != nil ? message.effectAttribute : nil).flatMap { attr in messageEffects?.messageEffects.first { $0.id == attr.id } }
        let entryQuoteRevealed = quoteRevealedByMessage.isEmpty ? emptyIndices : (quoteRevealedByMessage[message.id] ?? emptyIndices)
        let entryDetailsExpanded = detailsExpandedByMessage.isEmpty ? emptyIndices : (detailsExpandedByMessage[message.id] ?? emptyIndices)
        let transcriptionTranslate = translate?.transcriptionTranslationResult(for: message, accountPeerId: accountPeerId)
        let summarize = translate?.summarizeResult[.Key(id: message.id)]
        let entryCodeSyntax = codeSyntaxByMessage.isEmpty ? emptyCodeSyntax : (codeSyntaxByMessage[message.id] ?? emptyCodeSyntax)
        let entryWalletFiatRate: WalletFiatRateProjection? = {
            if let walletFiatRate, let action = message.extendedMedia as? TelegramMediaAction, case .gramTransfer = action.action { return walletFiatRate }
            return nil
        }()
        let localVoiceResource = (hasVoiceTranscriptionOption ? LocalVoiceTranscript.voiceFile(in: message)?.resource.id.stringRepresentation : nil).flatMap {
            LocalVoiceTranscript.canOpenOnDevice(in: message, resourceId: $0, preferred: prefersLocalVoiceTranscription, enabled: useLocalVoiceTranscription) ? $0 : nil
        }
        let localVoiceState = localVoiceTranscriptions.isEmpty ? nil : localVoiceTranscriptions[message.id].flatMap { $0.resourceId == localVoiceResource ? $0 : nil }
        let entryUpdatingMedia = updatingMedia.isEmpty ? nil : updatingMedia[message.id]
        let entryTranscribeState = transribeState.isEmpty ? nil : transribeState[message.id]
        let entryIsRevealed = !mediaRevealed.isEmpty && mediaRevealed.contains(message.id)
        let entryStoryReadMaxId: Int32? = (storyState != nil && message.media.first is TelegramMediaStory) ? storyState?.maxReadId : nil
        let entryAuthorStoryStats = peerStoryStats.isEmpty ? nil : message.author.flatMap { peerStoryStats[$0.id] }
        let entryFactCheckRevealed = !factCheckRevealed.isEmpty && factCheckRevealed.contains(message.id)
        let entrySolutionRevealed = !solutionRevealed.isEmpty && solutionRevealed.contains(message.id)
        let entryIsThreadLoading = threadLoading == message.id
        if entryPollData == nil && highlightFoundText == nil && !entryIsThreadLoading && entryUpdatingMedia == nil && entryTranscribeState == nil && localVoiceResource == nil && localVoiceState == nil && transcriptionTranslate == nil && !entryIsRevealed && messageTranslate == nil && replyTranslate == nil && entryStoryReadMaxId == nil && entryAuthorStoryStats == nil && entryCodeSyntax.isEmpty && messageEffect == nil && !entryFactCheckRevealed && !entrySolutionRevealed && entryQuoteRevealed.isEmpty && entryDetailsExpanded.isEmpty && summarize == nil && entryWalletFiatRate == nil {
            return baseAdditionalData
        }
        return MessageEntryAdditionalData(pollStateData: entryPollData ?? emptyPollData, highlightFoundText: highlightFoundText, isThreadLoading: entryIsThreadLoading, updatingMedia: entryUpdatingMedia, chatTheme: chatTheme, reactions: sharedReactionsProjection, transribeState: entryTranscribeState, usesLocalVoiceTranscription: localVoiceResource != nil, localVoiceTranscription: localVoiceState, transcriptionTranslate: transcriptionTranslate, isRevealed: entryIsRevealed, translate: messageTranslate, replyTranslate: replyTranslate, storyReadMaxId: entryStoryReadMaxId, authorStoryStats: entryAuthorStoryStats, cachedData: sharedCachedDataProjection, automaticDownload: sharedAutoDownloadProjection, savedMessageTags: savedMessageTags, codeSyntaxData: entryCodeSyntax, messageEffect: messageEffect, factCheckRevealed: entryFactCheckRevealed, solutionRevealed: entrySolutionRevealed, quoteRevealed: entryQuoteRevealed, detailsExpanded: entryDetailsExpanded, monoforumState: monoforumState, canHighlightLinks: canHighlightLinksDefault, summarize: summarize, walletFiatRate: entryWalletFiatRate)
    }

    for (i, entry) in messagesEntries.enumerated() {
        var message = entry.message.withAppliedEphemeralReplacementMessage()
        if message.media.isEmpty, !animatedEmojiStickers.isEmpty || !message.associatedMedia.isEmpty, mayBeSingleEmojiText(message.text) {
            message = applyingAnimatedEmoji(to: message, animatedEmojiStickers: animatedEmojiStickers)
        }
        if let updating = updatingMedia[message.id] {
            message = applyingUpdatingMedia(updating, to: message)
        }
        if let action = message.extendedMedia as? TelegramMediaAction, hidesHistoryAction(action) {
            if let index = pendingDateIndex {
                entries.remove(at: index)
                pendingDateIndex = nil
            }
            continue
        }

        let prev: MessageHistoryEntry?
        let next: MessageHistoryEntry?
        if let messageGroupInfo = message.groupInfo {
            if let run = cachedGroupRun, run.groupInfo == messageGroupInfo, i <= run.endIndex, entry.message.groupInfo == messageGroupInfo {
                (prev, next) = (run.prev, run.next)
            } else {
                var prevIndex = i - 1
                while prevIndex >= 0, messagesEntries[prevIndex].message.groupInfo == messageGroupInfo { prevIndex -= 1 }
                var nextIndex = i + 1
                while nextIndex < messagesEntries.count, messagesEntries[nextIndex].message.groupInfo == messageGroupInfo { nextIndex += 1 }
                prev = prevIndex >= 0 ? messagesEntries[prevIndex] : nil
                next = nextIndex < messagesEntries.count ? messagesEntries[nextIndex] : nil
                if entry.message.groupInfo == messageGroupInfo { cachedGroupRun = (messageGroupInfo, nextIndex - 1, prev, next) }
            }
        } else {
            prev = i > 0 ? messagesEntries[i - 1] : nil
            next = i + 1 < messagesEntries.count ? messagesEntries[i + 1] : nil
        }

        let (rank, rankType) = resolveMessageRank(for: message, ranks: ranks, topicCreatorId: topicCreatorId)
        var itemType: ChatItemType = .Full(rank: rank, rankType: rankType, header: .normal)
        if message.hasRestrictedContent(contentSettings), message.restrictedText(contentSettings, contentConfig: contentConfig) != nil {
            message = message.withUpdatedMedia([]).withUpdatedText(" ")
        }

        if renderType == .list {
            if let prev,
               isSameListAuthor(upper: prev.message, lower: message, accountPeerId: accountPeerId),
               Int64(message.timestamp) - Int64(prev.message.timestamp) < Int64(simpleDif),
               (prev.message.extendedMedia as? TelegramMediaAction).map({ if case .phoneCall = $0.action { return true }; return false }) ?? true,
               let peer = message.peers[message.id.peerId],
               !((peer as? TelegramChannel).map({ if case .broadcast = $0.info { return true }; return false }) ?? false),
               !(maxReadIndex.map { $0 >= prev.message.index && $0 < message.index } ?? false),
               message.guestChatAttribute == nil,
               monoforumState == nil || topicSeparatorType(after: prev.message, before: message) == nil,
               !dayGrouping || lastVisibleDay == days.id(for: displayedTimestamp(message.timestamp)) {
                itemType = .Short(rank: rank, rankType: rankType, header: .normal)
            }
        } else {
            let joinsPrevious = prev.map { previous in
                if let pair = previousBubblePair, pair.upper === previous.message, pair.lower === message { return pair.merged }
                return isSameBubbleGroup(previous.message, message)
            } ?? false
            let joinsNext = next.map { next in
                let merged = isSameBubbleGroup(message, next.message)
                previousBubblePair = (message, next.message, merged)
                return merged
            } ?? false
            let header: ChatItemType.Header = joinsPrevious ? .short : .normal
            itemType = joinsNext ? .Short(rank: rank, rankType: rankType, header: header) : .Full(rank: rank, rankType: rankType, header: header)
        }

        let fwdType = (message.forwardInfo != nil && !message.isImported)
            ? resolveForwardType(for: message, itemType: &itemType, rank: rank, rankType: rankType, renderType: renderType, prev: prev, next: next)
            : nil

        let additionalData = resolveAdditionalData(for: message)
        let data = ChatHistoryEntryData(entry.location, additionalData, entryAutoplayMedia)
        let timestamp = displayedTimestamp(message.timestamp)
        let isRead = customThreadOutgoingReadState.map { $0 >= message.id }
            ?? (entry.isRead || (i < lastIncoming && !message.flags.contains(.Incoming)))

        if let customChannelDiscussionReadState {
            message = applyingChannelDiscussionReadState(customChannelDiscussionReadState, to: message)
        }

        let historyEntry: ChatHistoryEntry = .MessageEntry(message, MessageIndex(id: message.id, timestamp: timestamp), isRead, renderType, itemType, fwdType, data)
        let dateId = dayGrouping ? days.id(for: timestamp) : 0
        if dayGrouping, lastVisibleDay != dateId && pendingDateIndex == nil {
            entries.append(.DateEntry(dateIndex(for: dateId, peerId: message.id.peerId), renderType, chatTheme, .init(nil, additionalData)))
        }

        if let key = message.groupInfo, groupingPhotos, message.id.peerId.namespace == Namespaces.Peer.SecretChat || !message.containsSecretMedia, !message.media.isEmpty {
            if monoforumState != nil, groupInfo != key { insertTopicSeparator(historyEntry, next) }
            if groupInfo != key {
                flushGroupedPhotos()
                groupInfo = key
            }
            groupedPhotos.append(historyEntry)
            if i + 1 >= messagesEntries.count || messagesEntries[i + 1].message.groupInfo != key { flushGroupedPhotos() }
        } else {
            flushGroupedPhotos()
            entries.append(historyEntry)
            appendNotices(for: historyEntry)
            if monoforumState != nil { insertTopicSeparator(historyEntry, next) }
        }

        if dayGrouping {
            lastVisibleDay = dateId
            pendingDateIndex = nil
            if i + 1 < messagesEntries.count {
                let nextMessage = messagesEntries[i + 1].message
                let nextDateId = days.id(for: displayedTimestamp(nextMessage.timestamp))
                if dateId != nextDateId {
                    pendingDateIndex = entries.count
                    entries.append(.DateEntry(dateIndex(for: nextDateId, peerId: nextMessage.id.peerId), renderType, chatTheme, .init(nil, additionalData)))
                }
            }
        }
        if topMessageIndex == i {
            entries.append(.commentsHeader(i == messagesEntries.count - 1, MessageIndex(id: message.id, timestamp: timestamp).peerLocalSuccessor(), renderType))
        }
    }

    func insertEntryInOrder(_ newEntry: ChatHistoryEntry) {
        if entries.isEmpty || !(newEntry < entries[entries.count - 1]) {
            entries.append(newEntry)
            return
        }
        var low = 0, high = entries.count
        while low < high {
            let mid = low + (high - low) / 2
            if newEntry < entries[mid] { high = mid } else { low = mid + 1 }
        }
        entries.insert(newEntry, at: low)
    }

    if let joinMessage, let first = messagesEntries.first?.message.timestamp, let last = messagesEntries.last?.message.timestamp,
       joinMessage.timestamp >= last ? laterId == nil : joinMessage.timestamp > first {
        insertEntryInOrder(.MessageEntry(joinMessage, displayedIndex(joinMessage), true, renderType, plainFull, nil, .init(nil, .init(recommendedChannels: recommendedChannels), autoplayMedia)))
    }

    var hasUnread = false
    if let maxReadIndex {
        insertEntryInOrder(.UnreadEntry(maxReadIndex.withUpdatedTimestamp(displayedTimestamp(maxReadIndex.timestamp)), renderType, chatTheme, .init(nil, .init(chatTheme: chatTheme, monoforumState: monoforumState))))
        hasUnread = true
    }

    flushGroupedPhotos()
    if includeBottom, laterId == nil { entries.append(.bottom(chatTheme)) }
    if addRepliesHeader { entries.insert(.repliesHeader(true, MessageIndex.absoluteLowerBound().globalSuccessor(), renderType), at: 0) }

    if addWelcomeMessagesHeader, let peer {
        for (i, text) in [L.welcomeMessage.serviceInfo, L.welcomeMessage.serviceDelete].enumerated().reversed() {
            let message = syntheticServiceMessage(stableId: UInt32.max - 2000 - UInt32(i), peerId: peer.id, localId: 2000 + Int32(i), timestamp: 1, author: peer, action: .customText(text: text, entities: [], additionalAttributes: nil))
            entries.insert(.MessageEntry(message, MessageIndex(message), true, renderType, plainFull, nil, .init(nil, .init(), autoplayMedia)), at: 0)
        }
    }
    if let addTopThreadInset { entries.insert(.topThreadInset(addTopThreadInset, MessageIndex.absoluteLowerBound(), renderType), at: 0) }
    for message in dynamicAdMessages {
        entries.append(.MessageEntry(message, displayedIndex(message), true, renderType, plainFull, nil, .init(nil, .init(), autoplayMedia)))
    }
    if let peerStatus, peerStatus.phoneCountry != nil, let message = messagesEntries.first, let peer = message.message.peers[message.message.id.peerId] {
        insertEntryInOrder(.userInfo(peerStatus, .init(peer), commonGroups, MessageIndex.absoluteLowerBound(), renderType, chatTheme))
    }

    if let adMessage, let lastMessage = entries.last(where: { $0.message != nil })?.message {
        entries.append(.empty(MessageIndex(id: .init(peerId: lastMessage.id.peerId, namespace: lastMessage.id.namespace, id: Int32.max - 150), timestamp: Int32.max - 150), chatTheme))
        let updatedMessage = Message(
            stableId: UInt32.max - 5000, stableVersion: adMessage.stableVersion,
            id: MessageId(peerId: adMessage.id.peerId, namespace: adMessage.id.namespace, id: 2),
            globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
            timestamp: Int32.max - 98, flags: adMessage.flags, tags: adMessage.tags,
            globalTags: adMessage.globalTags, localTags: adMessage.localTags, customTags: adMessage.customTags,
            forwardInfo: adMessage.forwardInfo, author: adMessage.author, text: adMessage.text,
            attributes: adMessage.attributes, media: adMessage.media, peers: adMessage.peers,
            associatedMessages: adMessage.associatedMessages, associatedMessageIds: adMessage.associatedMessageIds,
            associatedMedia: [:], associatedThreadInfo: adMessage.associatedThreadInfo, associatedStories: adMessage.associatedStories
        )
        entries.append(.MessageEntry(updatedMessage, MessageIndex(updatedMessage), true, renderType, plainFull, nil, .init(nil, .init(), autoplayMedia)))
    }

    if let botInfo = peer?.botInfo, botInfo.flags.contains(.hasForum), botInfo.flags.contains(.forumManagedByUser), let location, location.threadId == nil, !isNewThread {
        entries.append(.newThread(MessageIndex.absoluteUpperBound(), renderType, .init(nil, .init(monoforumState: monoforumState))))
    }

    var sorted = sortedHistoryEntries(entries)
    if hasUnread, sorted.count >= 2, case .bottom = sorted[sorted.count - 1], case .UnreadEntry = sorted[sorted.count - 2] {
        sorted.remove(at: sorted.count - 2)
    }
    return sorted
}

extension MessageEntryAdditionalData {
    public func withOverlay(isRevealed: Bool, factCheckRevealed: Bool, solutionRevealed: Bool, pollStateData: ChatPollStateData, isThreadLoading: Bool, transribeState: TranscribeAudioState?) -> MessageEntryAdditionalData {
        var data = self
        data.isRevealed = isRevealed
        data.factCheckRevealed = factCheckRevealed
        data.solutionRevealed = solutionRevealed
        data.pollStateData = pollStateData
        data.isThreadLoading = isThreadLoading
        data.transribeState = transribeState
        return data
    }
}

extension ChatHistoryEntry {
    public func withUpdatedMessageData(for ids: Set<MessageId>, _ update: (MessageId, MessageEntryAdditionalData) -> MessageEntryAdditionalData) -> ChatHistoryEntry? {
        switch self {
        case let .MessageEntry(message, index, read, renderType, itemType, forwardType, data):
            guard ids.contains(message.id) else { return nil }
            var data = data
            data.additionData = update(message.id, data.additionData)
            return .MessageEntry(message, index, read, renderType, itemType, forwardType, data)
        case let .groupedPhotos(entries, groupInfo):
            var changed = false
            let updated = entries.map { entry -> ChatHistoryEntry in
                guard let updated = entry.withUpdatedMessageData(for: ids, update) else { return entry }
                changed = true
                return updated
            }
            return changed ? .groupedPhotos(updated, groupInfo: groupInfo) : nil
        default:
            return nil
        }
    }
}
