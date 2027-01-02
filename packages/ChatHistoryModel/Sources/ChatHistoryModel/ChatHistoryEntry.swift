import Foundation
import ChatPermissions
import Strings
import TelegramCore
import InAppSettings
import TelegramMedia
import TelegramMediaImages
import ChatModeTypes
import FoundationUtils
import PlatformServices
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

public struct MessageEntryAdditionalData: Equatable {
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

        public init?(from cachedData: EngineCachedPeerData?) {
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
            hasher.combine(LockdownContentPolicy.generation)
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
    }

    public internal(set) var isThreadLoading = false
    public internal(set) var factCheckRevealed = false
    public internal(set) var solutionRevealed: Bool
    public internal(set) var spoilerRevealed = false
    public internal(set) var canHighlightLinks = true
    public internal(set) var isRevealed: Bool?
    public internal(set) var storyReadMaxId: Int32?
    public internal(set) var usesLocalVoiceTranscription: Bool

    public internal(set) var pollStateData = ChatPollStateData()
    public internal(set) var updatingMedia: ChatUpdatingMessageMedia?
    public internal(set) var highlightFoundText: String?
    public internal(set) var summarize: ChatLiveTranslateContext.State.SummarizeResult?
    public internal(set) var walletFiatRate: WalletFiatRateProjection?
    public internal(set) var translate: ChatLiveTranslateContext.State.Result?
    public internal(set) var replyTranslate: ChatLiveTranslateContext.State.Result?
    public internal(set) var transcriptionTranslate: ChatLiveTranslateContext.State.TranscriptionResult?
    public internal(set) var transribeState: TranscribeAudioState?
    public internal(set) var localVoiceTranscription: LocalVoiceTranscriptionState?
    public internal(set) var messageEffect: AvailableMessageEffects.MessageEffect?
    private let storedEvent: StoredValue<AdminLogEvent>?
    public var eventLog: AdminLogEvent? { storedEvent?.value }

    public let cachedData: CachedDataProjection?
    public internal(set) var reactions: ReactionsProjection?
    public internal(set) var savedMessageTags: SavedMessageTags?
    public let monoforumState: MonoforumUIState?
    public let recommendedChannels: RecommendedChannels?
    public internal(set) var authorStoryStats: EnginePeerStoryStats?
    public internal(set) var quoteRevealed: Set<Int>
    public internal(set) var detailsExpanded: Set<Int> = []
    public let automaticDownload: AutoDownloadProjection
    public let chatTheme: TelegramPresentationTheme?
    public internal(set) var codeSyntaxData: [CodeSyntaxKey: CodeSyntaxResult]

    public var transcribeTranslate: String? { transcriptionTranslate?.text }
    public var transcribeTranslateLoading: Bool {
        if case .loading = transcriptionTranslate { return true }
        return false
    }

    public init(highlightFoundText: String? = nil, updatingMedia: ChatUpdatingMessageMedia? = nil, chatTheme: TelegramPresentationTheme? = nil, transribeState: TranscribeAudioState? = nil, usesLocalVoiceTranscription: Bool = false, localVoiceTranscription: LocalVoiceTranscriptionState? = nil, eventLog: AdminLogEvent? = nil, isRevealed: Bool? = nil, translate: ChatLiveTranslateContext.State.Result? = nil, storyReadMaxId: Int32? = nil, authorStoryStats: EnginePeerStoryStats? = nil, cachedData: CachedDataProjection? = nil, recommendedChannels: RecommendedChannels? = nil, automaticDownload: AutoDownloadProjection = AutoDownloadProjection(.defaultSettings), codeSyntaxData: [CodeSyntaxKey: CodeSyntaxResult] = [:], messageEffect: AvailableMessageEffects.MessageEffect? = nil, solutionRevealed: Bool = false, quoteRevealed: Set<Int> = Set(), monoforumState: MonoforumUIState? = nil, summarize: ChatLiveTranslateContext.State.SummarizeResult? = nil, walletFiatRate: WalletFiatRateProjection? = nil) {
        self.highlightFoundText = highlightFoundText
        self.updatingMedia = updatingMedia
        self.chatTheme = chatTheme
        self.transribeState = transribeState
        self.usesLocalVoiceTranscription = usesLocalVoiceTranscription
        self.localVoiceTranscription = localVoiceTranscription
        self.storedEvent = eventLog.map(StoredValue.init)
        self.isRevealed = isRevealed
        self.translate = translate
        self.storyReadMaxId = storyReadMaxId
        self.authorStoryStats = authorStoryStats
        self.cachedData = cachedData
        self.recommendedChannels = recommendedChannels
        self.automaticDownload = automaticDownload
        self.codeSyntaxData = codeSyntaxData
        self.messageEffect = messageEffect
        self.solutionRevealed = solutionRevealed
        self.quoteRevealed = quoteRevealed
        self.monoforumState = monoforumState
        self.summarize = summarize
        self.walletFiatRate = walletFiatRate
    }
}

private struct HistoryNoticeId: Hashable {
    enum Kind: Hashable {
        case processing, payment, diceOutcome, suggestedPost
    }
    let kind: Kind
    let stableId: UInt32
}

public struct ChatHistoryEntryData: Equatable {
    public let isFakeMessage: Bool
    public let isBelow: Bool
    fileprivate var notice: HistoryNoticeId.Kind?
    fileprivate var pendingPreview: WebpagePreviewMessageAttribute?
    public let location: EngineMessageHistoryEntryLocation?
    public let autoPlay: AutoplayMediaPreferences?
    public internal(set) var additionData: MessageEntryAdditionalData

    fileprivate init(notice: HistoryNoticeId.Kind, data: MessageEntryAdditionalData = .init()) {
        self.init(nil, data, isFakeMessage: true, isBelow: notice == .diceOutcome)
        self.notice = notice
    }

    public init(_ location: EngineMessageHistoryEntryLocation? = nil, _ additionData: MessageEntryAdditionalData = .init(), _ autoPlay: AutoplayMediaPreferences? = nil, isFakeMessage: Bool = false, isBelow: Bool = false) {
        self.location = location
        self.additionData = additionData
        self.autoPlay = autoPlay
        self.isFakeMessage = isFakeMessage
        self.isBelow = isBelow
    }
}

private struct EventLogMessageID: Hashable {
    let eventId: AdminLogEventId
}

public enum ChatHistoryEntry: Equatable, ValueComparable {
    public enum TopicType: Equatable {
        case peer(EnginePeer)
        case topic(Int64, EngineRawMessage.AssociatedThreadInfo)
    }

    case MessageEntry(EngineRawMessage, EngineMessage.Index, Bool, ChatItemRenderType, ChatItemType, ForwardItemType?, ChatHistoryEntryData)
    case groupedPhotos([ChatHistoryEntry], groupInfo: EngineMessage.GroupInfo)
    case UnreadEntry(EngineMessage.Index, ChatItemRenderType, TelegramPresentationTheme, ChatHistoryEntryData)
    case DateEntry(EngineMessage.Index, ChatItemRenderType, TelegramPresentationTheme, ChatHistoryEntryData)
    case bottom(TelegramPresentationTheme)
    case empty(EngineMessage.Index, TelegramPresentationTheme)
    case commentsHeader(Bool, EngineMessage.Index, ChatItemRenderType)
    case repliesHeader(EngineMessage.Index, ChatItemRenderType)
    case topThreadInset(CGFloat, EngineMessage.Index, ChatItemRenderType)
    case userInfo(PeerStatusSettings, EnginePeer, GroupsInCommonState?, EngineMessage.Index, ChatItemRenderType, TelegramPresentationTheme)
    case topicSeparator(EngineMessage.Index, TopicType, ChatItemRenderType, ChatHistoryEntryData)
    case newThread(EngineMessage.Index, ChatItemRenderType, ChatHistoryEntryData)

    private var messageData: ChatHistoryEntryData? {
        switch self {
        case let .MessageEntry(_, _, _, _, _, _, data): return data
        case let .groupedPhotos(entries, _): return entries.first?.messageData
        default: return nil
        }
    }

    public var message: EngineRawMessage? {
        if case let .MessageEntry(message, _, _, _, _, _, _) = self { return message }
        return nil
    }

    public var firstMessage: EngineRawMessage? {
        if case let .groupedPhotos(entries, _) = self {
            return entries.first?.message
        }
        return message
    }

    public var messages: [EngineRawMessage] {
        if case let .groupedPhotos(entries, _) = self {
            return entries.compactMap(\.message)
        }
        return message.map { [$0] } ?? []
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
             let .repliesHeader(_, renderType),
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

    public var location: EngineMessageHistoryEntryLocation? {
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

    public var index: EngineMessage.Index {
        switch self {
        case let .MessageEntry(_, index, _, _, _, _, _),
             let .UnreadEntry(index, _, _, _),
             let .DateEntry(index, _, _, _),
             let .commentsHeader(_, index, _),
             let .repliesHeader(index, _),
             let .topThreadInset(_, index, _),
             let .empty(index, _),
             let .userInfo(_, _, _, index, _, _),
             let .topicSeparator(index, _, _, _),
             let .newThread(index, _, _):
            return index
        case let .groupedPhotos(entries, _): return entries.last!.index
        case .bottom: return EngineMessage.Index.absoluteUpperBound()
        }
    }

    public func withUpdatedRenderType(_ renderType: ChatItemRenderType) -> ChatHistoryEntry {
        updatingMessages(renderAs: renderType) { message, _ in message } ?? self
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

public func isEqualMessageList(lhs: [EngineRawMessage], rhs: [EngineRawMessage]) -> Bool {
    lhs.count == rhs.count && zip(lhs, rhs).allSatisfy(isEqualMessages)
}

private func syntheticServiceMessage(stableId: UInt32, peerId: EnginePeer.Id, localId: Int32, timestamp: Int32, author: EngineRawPeer, action: TelegramMediaActionType) -> EngineRawMessage {
    EngineRawMessage(
        stableId: stableId, stableVersion: 0,
        id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Local, id: localId),
        globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
        timestamp: timestamp, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [],
        forwardInfo: nil, author: author, text: "", attributes: [], media: [TelegramMediaAction(action: action)],
        peers: EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>([author.id: author]),
        associatedMessages: EngineSimpleDictionary<EngineMessage.Id, EngineRawMessage>(), associatedMessageIds: [],
        associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:]
    )
}

private func hidesHistoryAction(_ action: TelegramMediaAction) -> Bool {
    switch action.action {
    case .historyCleared, .groupMigratedToChannel, .channelMigratedFromGroup: return true
    default: return false
    }
}

private func applyingAnimatedEmoji(to message: EngineRawMessage, animatedEmojiStickers: [String: StickerPackItem]) -> EngineRawMessage {
    let textRange = NSMakeRange(0, message.text.utf16.count)
    let customFileId = message.textEntities?.entities.lazy.compactMap { entity -> Int64? in
        guard case let .CustomEmoji(_, fileId) = entity.type, NSRange(entity.range).intersection(textRange) != nil else { return nil }
        return fileId
    }.first
    let original = message.text.withoutColorizer
    guard original.isSingleEmoji else { return message }
    if let fileId = customFileId {
        guard let file = message.associatedMedia[EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile else { return message }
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

private func applyingUpdatingMedia(_ updating: ChatUpdatingMessageMedia, to message: EngineRawMessage) -> EngineRawMessage {
    let replacesText = updating.entities != nil || updating.richText != nil || message.richText != nil
    var attributes = message.attributes.filter {
        if $0 is TextEntitiesMessageAttribute { return !replacesText }
        return !($0 is WebpagePreviewMessageAttribute || $0 is RichTextMessageAttribute || $0 is InvertMediaMessageAttribute)
    }
    if let entities = updating.entities, !entities.entities.isEmpty || message.textEntities != nil { attributes.append(entities) }
    if let article = updating.richText { attributes.append(article) }
    if let inversion = updating.invertMediaAttribute { attributes.append(inversion) }
    let media: [EngineRawMedia]
    switch updating.media {
    case .keep:
        media = message.media.filter { !($0 is TelegramMediaWebpage) }
    case let .update(reference):
        media = [reference.media]
    }
    return message.withUpdatedText(updating.text).withUpdatedAttributes(attributes).withUpdatedMedia(media)
}

private func resolveMessageRank(for message: EngineRawMessage, ranks: CachedChannelAdminRanks?, topicCreatorId: EnginePeer.Id?) -> (String?, AdminBadgeType) {
    var rank: String?
    var rankType: AdminBadgeType = .none
    let author = message.isImported ? message.forwardSender : message.author
    if let rawRank = author.flatMap({ ranks?.ranks[$0.id] }) {
        switch rawRank {
        case let .admin(customTitle): rank = customTitle ?? L.chat.adminBadge; rankType = .admin
        case let .owner(customTitle): rank = customTitle ?? L.chat.ownerBadge; rankType = .owner
        case let .member(customTitle): rank = customTitle
        }
    } else if let topicCreatorId, author?.id == topicCreatorId {
        rank = L.chat.topicBadge
        rankType = .admin
    }
    if rank == nil, !message.isImported, let rankAttr = message.attributes.first(where: { $0 is ParticipantRankMessageAttribute }) as? ParticipantRankMessageAttribute, !rankAttr.rank.isEmpty {
        rank = rankAttr.rank
    }
    return (rank, rankType)
}

private func resolveForwardType(for message: EngineRawMessage, itemType: inout ChatItemType, rank: String?, rankType: AdminBadgeType, renderType: ChatItemRenderType, prev: EngineRawMessageHistoryEntry?, next: EngineRawMessageHistoryEntry?) -> ForwardItemType? {
    if case .Short = itemType {
        guard let prev else { return nil }
        if prev.message.forwardInfo != nil, Int64(message.timestamp) - Int64(prev.message.timestamp) < Int64(simpleDif) {
            guard let next, message.author?.id == next.message.author?.id,
                  Int64(next.message.timestamp) - Int64(message.timestamp) <= Int64(simpleDif),
                  next.message.forwardInfo != nil else { return .Bottom }
            return .Inside
        }
    }
    guard renderType != .bubble else { return .ShortHeader }
    itemType = .Full(rank: rank, rankType: rankType, header: .normal)
    if let next, next.message.forwardInfo != nil,
       message.author?.id == next.message.author?.id || Int64(next.message.timestamp) - Int64(message.timestamp) < Int64(simpleDif) {
        return .FullHeader
    }
    return .ShortHeader
}

private func applyingChannelDiscussionReadState(_ readState: EngineMessage.Id, to message: EngineRawMessage) -> EngineRawMessage {
    guard let index = message.attributes.firstIndex(where: { $0 is ReplyThreadMessageAttribute }), let attribute = message.attributes[index] as? ReplyThreadMessageAttribute,
          let maxReadMessageId = attribute.maxReadMessageId, maxReadMessageId < readState.id else { return message }
    var attributes = message.attributes
    attributes[index] = ReplyThreadMessageAttribute(count: attribute.count, latestUsers: attribute.latestUsers, commentsPeerId: attribute.commentsPeerId, maxMessageId: attribute.maxMessageId, maxReadMessageId: readState.id)
    return message.withUpdatedAttributes(attributes)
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

public func animatedEmojiStickerCandidateKey(_ message: EngineRawMessage) -> String? {
    let message = message.withAppliedEphemeralReplacementMessage()
    guard message.media.isEmpty, mayBeSingleEmojiText(message.text) else { return nil }
    let original = message.text.withoutColorizer
    return original.containsEmoji ? original.emojiUnmodified : nil
}

private func mayBeSingleEmojiText(_ text: String) -> Bool {
    let utf16Count = text.utf16.count
    return utf16Count > 0 && utf16Count <= 7 && text.utf8.contains { $0 >= 0x80 }
}

public func messageEntries(_ messagesEntries: [EngineRawMessageHistoryEntry], location: ChatLocation? = nil, maxReadIndex: EngineMessage.Index? = nil, dayGrouping: Bool = false, renderType: ChatItemRenderType = .list, includeBottom: Bool = false, timeDifference: TimeInterval = 0, ranks: CachedChannelAdminRanks? = nil, pollAnswersLoading: [EngineMessage.Id: ChatPollStateData] = [:], threadLoading: EngineMessage.Id? = nil, groupingPhotos: Bool = false, autoplayMedia: AutoplayMediaPreferences? = nil, searchState: SearchMessagesResultState? = nil, animatedEmojiStickers: [String: StickerPackItem] = [:], topFixedMessages: [EngineRawMessage]? = nil, customChannelDiscussionReadState: EngineMessage.Id? = nil, customThreadOutgoingReadState: EngineMessage.Id? = nil, addRepliesHeader: Bool = false, addWelcomeMessagesHeader: Bool = false, addTopThreadInset: CGFloat? = nil, updatingMedia: [EngineMessage.Id: ChatUpdatingMessageMedia] = [:], adMessage: EngineRawMessage? = nil, dynamicAdMessages: [EngineRawMessage] = [], chatTheme: TelegramPresentationTheme = theme, reactions: AvailableReactions? = nil, transribeState: [EngineMessage.Id: TranscribeAudioState] = [:], useLocalVoiceTranscription: Bool = false, prefersLocalVoiceTranscription: Bool = false, localVoiceTranscriptions: [EngineMessage.Id: LocalVoiceTranscriptionState] = [:], topicCreatorId: EnginePeer.Id? = nil, mediaRevealed: Set<EngineMessage.Id> = Set(), translate: ChatLiveTranslateContext.State? = nil, storyReadId: Int32? = nil, peerStoryStats: [EnginePeer.Id: EnginePeerStoryStats] = [:], cachedData: MessageEntryAdditionalData.CachedDataProjection? = nil, isNotAccessible: Bool = false, invitedOn: Int32? = nil, peer: EngineRawPeer? = nil, recommendedChannels: RecommendedChannels? = nil, includeJoin: Bool = false, laterId: EngineMessage.Index? = nil, automaticDownload: AutomaticMediaDownloadSettings = .defaultSettings, savedMessageTags: SavedMessageTags? = nil, contentSettings: ContentSettings? = nil, codeSyntaxData: [CodeSyntaxKey: CodeSyntaxResult] = [:], messageEffects: AvailableMessageEffects? = nil, factCheckRevealed: Set<EngineMessage.Id> = Set(), solutionRevealed: Set<EngineMessage.Id> = Set(), quoteRevealed: Set<QuoteMessageIndex> = Set(), detailsExpanded: Set<DetailsMessageIndex> = Set(), peerStatus: PeerStatusSettings? = nil, commonGroups: GroupsInCommonState? = nil, monoforumState: MonoforumUIState? = nil, accountPeerId: EnginePeer.Id? = nil, contentConfig: ContentSettingsConfiguration = .default, walletFiatRate: WalletFiatRateProjection? = nil, bubbleRuns: BubbleRunRule = .standard, spoilersRevealed: Set<EngineMessage.Id> = Set()) -> [ChatHistoryEntry] {
    if peer?.restrictionText(contentSettings) != nil { return [] }

    var entries: [ChatHistoryEntry] = []
    let entryAutoplayMedia = LockdownContentPolicy.restrictsAutomaticMedia ? LockdownContentPolicy.stillAutoplay : autoplayMedia
    var groupedPhotos: [ChatHistoryEntry] = []
    var groupInfo: EngineMessage.GroupInfo?
    var messagesEntries = isNotAccessible ? [] : messagesEntries

    var topMessageIndex: Int?
    if let topMessages = topFixedMessages, !topMessages.isEmpty {
        messagesEntries.insert(contentsOf: topMessages.map { EngineRawMessageHistoryEntry(message: $0, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false)) }, at: 0)
        topMessageIndex = topMessages.count - 1
    }

    let joinMessage: EngineRawMessage? = {
        guard includeJoin, let channelPeer = peer else { return nil }
        if case let .peer(peerId) = location, let invitedOn {
            return syntheticServiceMessage(stableId: UInt32.max - 1000, peerId: peerId, localId: 0, timestamp: invitedOn, author: channelPeer, action: .joinedByRequest)
        }
        if let channel = channelPeer as? TelegramChannel, case .broadcast = channel.info, case .member = channel.participationStatus {
            return syntheticServiceMessage(stableId: UInt32.max - 1000, peerId: channel.id, localId: 0, timestamp: channel.creationDate, author: channelPeer, action: .joinedChannel)
        }
        return nil
    }()

    let isNewThread = messagesEntries.last?.message.threadId == EngineMessage.newTopicThreadId
    func includesEntry(_ entry: EngineRawMessageHistoryEntry) -> Bool {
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
    func displayedIndex(_ message: EngineRawMessage) -> EngineMessage.Index {
        EngineMessage.Index(id: message.id, timestamp: displayedTimestamp(message.timestamp))
    }

    let plainFull: ChatItemType = .Full(rank: nil, rankType: .none, header: .normal)

    func appendNotice(for message: EngineRawMessage, text: String, notice: HistoryNoticeId.Kind, stableIdOffset: UInt32 = UInt32(Int32.max), index: EngineMessage.Index? = nil, clearContent: Bool = false, timestamp: Int32? = nil, data: MessageEntryAdditionalData = .init()) {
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
                let count = entry.messages.count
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
            guard let outcome = dice.gameOutcome else { continue }
            guard outcome.tonAmount > 0 else { break }
            let ton = String(format: "%.2f", locale: SystemLanguage.formats, Double(outcome.tonAmount) / 1_000_000_000)
            let text = message.author.flatMap { author in
                author.id != accountPeerId ? L.chatHistory.diceWonOther(author.compactDisplayTitle, ton) : nil
            } ?? L.chatHistory.diceWonYou(ton)
            appendNotice(for: message, text: text, notice: .diceOutcome, stableIdOffset: UInt32(Int32.max - 1))
            break
        }
        if !message.attributes.isEmpty, let attr = message.suggestPostAttribute {
            let text = "post_suggest:\(attr.amount?.amount.value ?? 0):\(attr.timestamp ?? 0):\(attr.amount?.currency.stringValue ?? XTR)"
            appendNotice(for: message, text: text, notice: .suggestedPost, timestamp: Int32(clamping: Int64(message.timestamp) - 1), data: entry.additionalData)
        }
    }

    func dateIndex(for day: Int64, peerId: EnginePeer.Id) -> EngineMessage.Index {
        EngineMessage.Index.lowerBound(peerId: peerId, namespace: Namespaces.Message.Cloud).withUpdatedTimestamp(Int32(clamping: day))
    }

    func topicSeparatorType(after message: EngineRawMessage, before next: EngineRawMessage) -> ChatHistoryEntry.TopicType? {
        guard let nextId = next.threadId, nextId != message.threadId, location?.threadId == nil else { return nil }
        if let accountPeerId, (location?.peerId ?? message.id.peerId).isRepliesOrSavedMessages(accountPeerId: accountPeerId) { return nil }
        if let peer = next.peers[EnginePeer.Id(nextId)] { return .peer(.init(peer)) }
        return next.associatedThreadInfo.map { .topic(nextId, $0) }
    }

    func insertTopicSeparator(_ entry: ChatHistoryEntry, _ next: EngineRawMessageHistoryEntry?) {
        guard let message = entry.firstMessage, let next = next?.message,
              let type = topicSeparatorType(after: message, before: next) else { return }
        entries.append(.topicSeparator(displayedIndex(next), type, renderType, ChatHistoryEntryData(nil, entry.additionalData)))
    }

    var codeSyntaxByMessage: [EngineMessage.Id: [CodeSyntaxKey: CodeSyntaxResult]] = [:]
    for (key, value) in codeSyntaxData { codeSyntaxByMessage[key.messageId, default: [:]][key] = value }

    var quoteRevealedByMessage: [EngineMessage.Id: Set<Int>] = [:]
    for q in quoteRevealed { quoteRevealedByMessage[q.messageId, default: []].insert(q.index) }

    var detailsExpandedByMessage: [EngineMessage.Id: Set<Int>] = [:]
    for d in detailsExpanded { detailsExpandedByMessage[d.messageId, default: []].insert(d.index) }

    let lastIncoming = messagesEntries.lastIndex { $0.message.flags.contains(.Incoming) } ?? -1
    entries.reserveCapacity(messagesEntries.count + (dayGrouping ? 16 : 4))

    var baseAdditionalData = MessageEntryAdditionalData(chatTheme: chatTheme, isRevealed: false, cachedData: cachedData, automaticDownload: .init(automaticDownload), monoforumState: monoforumState)
    baseAdditionalData.reactions = .init(from: reactions)
    baseAdditionalData.savedMessageTags = savedMessageTags
    baseAdditionalData.canHighlightLinks = peer?.isUser == false || (peerStatus?.flags.isDisjoint(with: .suspiciousPeer) ?? true)

    let hasVoiceTranscriptionOption = useLocalVoiceTranscription || prefersLocalVoiceTranscription
    let hasAnyPerMessageOverride = !pollAnswersLoading.isEmpty || searchState != nil || threadLoading != nil || !updatingMedia.isEmpty || !transribeState.isEmpty || hasVoiceTranscriptionOption || !localVoiceTranscriptions.isEmpty || translate != nil || !mediaRevealed.isEmpty || storyReadId != nil || !peerStoryStats.isEmpty || !codeSyntaxByMessage.isEmpty || messageEffects != nil || !factCheckRevealed.isEmpty || !solutionRevealed.isEmpty || !spoilersRevealed.isEmpty || !quoteRevealedByMessage.isEmpty || !detailsExpandedByMessage.isEmpty || walletFiatRate != nil

    func flushGroupedPhotos() {
        guard let currentGroupInfo = groupInfo else { return }
        let isAlbum = groupedPhotos.count > 1 && groupedPhotos.compactMap { $0.message?.media.first }.albums.count == 1
        for entry in isAlbum ? [.groupedPhotos(groupedPhotos, groupInfo: currentGroupInfo)] : groupedPhotos {
            entries.append(entry)
            appendNotices(for: entry)
        }
        groupedPhotos.removeAll(keepingCapacity: true)
        groupInfo = nil
    }

    var days = ChatHistoryDayLookup()
    var lastVisibleDay: Int64?
    var pendingDateIndex: Int?
    var previousBubblePair: (upper: EngineRawMessage, lower: EngineRawMessage, merged: Bool)?
    var cachedGroupRun: (groupInfo: EngineMessage.GroupInfo, endIndex: Int, prev: EngineRawMessageHistoryEntry?, next: EngineRawMessageHistoryEntry?)?

    func isSameBubbleGroup(_ upper: EngineRawMessage, _ lower: EngineRawMessage) -> Bool {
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

    func resolveAdditionalData(for message: EngineRawMessage) -> MessageEntryAdditionalData {
        guard hasAnyPerMessageOverride else { return baseAdditionalData }
        var data = baseAdditionalData
        if let searchState, !message.text.isEmpty || message.audioTranscription != nil, searchState.containsMessage(message) {
            data.highlightFoundText = searchState.query
        }
        if let translate {
            data.translate = translate.translationResult(for: message, accountPeerId: accountPeerId)
            data.replyTranslate = message.replyAttribute.flatMap { message.associatedMessages[$0.messageId] }.flatMap { translate.replyTranslationResult(for: $0) }
            data.transcriptionTranslate = translate.transcriptionTranslationResult(for: message, accountPeerId: accountPeerId)
            data.summarize = translate.summarizeResult[message.id]
        }
        if let messageEffects, let attribute = message.effectAttribute { data.messageEffect = messageEffects.messageEffects.first { $0.id == attribute.id } }
        if let walletFiatRate, let action = message.extendedMedia as? TelegramMediaAction, case .gramTransfer = action.action { data.walletFiatRate = walletFiatRate }
        let localVoiceResource = (hasVoiceTranscriptionOption ? LocalVoiceTranscript.voiceFile(in: message)?.resource.id.stringRepresentation : nil).flatMap {
            LocalVoiceTranscript.canOpenOnDevice(in: message, resourceId: $0, preferred: prefersLocalVoiceTranscription, enabled: useLocalVoiceTranscription) ? $0 : nil
        }
        data.usesLocalVoiceTranscription = localVoiceResource != nil
        data.localVoiceTranscription = localVoiceTranscriptions[message.id].flatMap { $0.resourceId == localVoiceResource ? $0 : nil }
        data.pollStateData = pollAnswersLoading[message.id] ?? data.pollStateData
        data.quoteRevealed = quoteRevealedByMessage[message.id] ?? []
        data.detailsExpanded = detailsExpandedByMessage[message.id] ?? []
        data.codeSyntaxData = codeSyntaxByMessage[message.id] ?? [:]
        data.updatingMedia = updatingMedia[message.id]
        data.transribeState = transribeState[message.id]
        data.isRevealed = mediaRevealed.contains(message.id)
        data.storyReadMaxId = message.media.first is TelegramMediaStory ? storyReadId : nil
        data.authorStoryStats = message.isImported ? nil : message.author.flatMap { peerStoryStats[$0.id] }
        data.factCheckRevealed = factCheckRevealed.contains(message.id)
        data.solutionRevealed = solutionRevealed.contains(message.id)
        data.spoilerRevealed = spoilersRevealed.contains(message.id)
        data.isThreadLoading = threadLoading == message.id
        return data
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

        let prev: EngineRawMessageHistoryEntry?
        let next: EngineRawMessageHistoryEntry?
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

        let index = displayedIndex(message)
        let dateId = dayGrouping ? days.id(for: index.timestamp) : 0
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
               !dayGrouping || lastVisibleDay == dateId {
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
        let isRead = customThreadOutgoingReadState.map { $0 >= message.id }
            ?? (entry.isRead || (i < lastIncoming && !message.flags.contains(.Incoming)))

        if let customChannelDiscussionReadState {
            message = applyingChannelDiscussionReadState(customChannelDiscussionReadState, to: message)
        }

        let historyEntry: ChatHistoryEntry = .MessageEntry(message, index, isRead, renderType, itemType, fwdType, data)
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
            entries.append(.commentsHeader(i == messagesEntries.count - 1, index.peerLocalSuccessor(), renderType))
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

    if let maxReadIndex {
        insertEntryInOrder(.UnreadEntry(maxReadIndex.withUpdatedTimestamp(displayedTimestamp(maxReadIndex.timestamp)), renderType, chatTheme, .init(nil, .init(chatTheme: chatTheme, monoforumState: monoforumState))))
    }

    flushGroupedPhotos()
    if includeBottom, laterId == nil { entries.append(.bottom(chatTheme)) }
    if addRepliesHeader { entries.insert(.repliesHeader(EngineMessage.Index.absoluteLowerBound().globalSuccessor(), renderType), at: 0) }

    if addWelcomeMessagesHeader, let peer {
        for (i, text) in [L.welcomeMessage.serviceInfo, L.welcomeMessage.serviceDelete].enumerated().reversed() {
            let message = syntheticServiceMessage(stableId: UInt32.max - 2000 - UInt32(i), peerId: peer.id, localId: 2000 + Int32(i), timestamp: 1, author: peer, action: .customText(text: text, entities: [], additionalAttributes: nil))
            entries.insert(.MessageEntry(message, EngineMessage.Index(message), true, renderType, plainFull, nil, .init(nil, .init(), autoplayMedia)), at: 0)
        }
    }
    if let addTopThreadInset { entries.insert(.topThreadInset(addTopThreadInset, EngineMessage.Index.absoluteLowerBound(), renderType), at: 0) }
    for message in dynamicAdMessages {
        entries.append(.MessageEntry(message, displayedIndex(message), true, renderType, plainFull, nil, .init(nil, .init(), autoplayMedia)))
    }
    if let peerStatus, peerStatus.phoneCountry != nil, let message = messagesEntries.first, let peer = message.message.peers[message.message.id.peerId] {
        insertEntryInOrder(.userInfo(peerStatus, .init(peer), commonGroups, EngineMessage.Index.absoluteLowerBound(), renderType, chatTheme))
    }

    if let adMessage, let lastMessage = entries.last(where: { $0.message != nil })?.message {
        entries.append(.empty(EngineMessage.Index(id: .init(peerId: lastMessage.id.peerId, namespace: lastMessage.id.namespace, id: Int32.max - 150), timestamp: Int32.max - 150), chatTheme))
        let updatedMessage = adMessage.withUpdatedStableId(stableId: UInt32.max - 5000).withUpdatedId(id: .init(peerId: adMessage.id.peerId, namespace: adMessage.id.namespace, id: 2)).withUpdatedTimestamp(Int32.max - 98)
        entries.append(.MessageEntry(updatedMessage, EngineMessage.Index(updatedMessage), true, renderType, plainFull, nil, .init(nil, .init(), autoplayMedia)))
    }

    if let botInfo = peer?.botInfo, botInfo.flags.contains(.hasForum), botInfo.flags.contains(.forumManagedByUser), let location, location.threadId == nil, !isNewThread {
        entries.append(.newThread(EngineMessage.Index.absoluteUpperBound(), renderType, .init(nil, .init(monoforumState: monoforumState))))
    }

    var sorted = sortedHistoryEntries(entries)
    if maxReadIndex != nil, sorted.count >= 2, case .bottom = sorted[sorted.count - 1], case .UnreadEntry = sorted[sorted.count - 2] {
        sorted.remove(at: sorted.count - 2)
    }
    return sorted
}

extension MessageEntryAdditionalData {
    public func withOverlay(isRevealed: Bool, factCheckRevealed: Bool, solutionRevealed: Bool, pollStateData: ChatPollStateData, isThreadLoading: Bool, transribeState: TranscribeAudioState?, spoilerRevealed: Bool = false) -> MessageEntryAdditionalData {
        var data = self
        data.isRevealed = isRevealed
        data.factCheckRevealed = factCheckRevealed
        data.solutionRevealed = solutionRevealed
        data.spoilerRevealed = spoilerRevealed
        data.pollStateData = pollStateData
        data.isThreadLoading = isThreadLoading
        data.transribeState = transribeState
        return data
    }
}

extension ChatHistoryEntry {
    public func applyingPreviews(_ previews: [EngineMessage.Id: RefusedEdits.PendingMedia]) -> ChatHistoryEntry {
        guard !previews.isEmpty else { return self }
        return updatingMessages { message, data in
            guard let pending = previews[message.id], data.additionData.updatingMedia?.media == .update(pending.reference) else { return nil }
            data.pendingPreview = pending.preview
            return message.withUpdatedAttributes(message.attributes + [pending.preview])
        } ?? self
    }

    public func withUpdatedMessageData(for ids: Set<EngineMessage.Id>, _ update: (EngineMessage.Id, MessageEntryAdditionalData) -> MessageEntryAdditionalData) -> ChatHistoryEntry? {
        updatingMessages { message, data in
            guard ids.contains(message.id) else { return nil }
            data.additionData = update(message.id, data.additionData)
            return message
        }
    }

    private func updatingMessages(renderAs: ChatItemRenderType? = nil, _ update: (EngineRawMessage, inout ChatHistoryEntryData) -> EngineRawMessage?) -> ChatHistoryEntry? {
        switch self {
        case let .MessageEntry(message, index, read, renderType, itemType, forwardType, data):
            var data = data
            guard let updated = update(message, &data) else { return nil }
            return .MessageEntry(updated, index, read, renderAs ?? renderType, itemType, forwardType, data)
        case let .groupedPhotos(entries, groupInfo):
            var changed = false
            let updated = entries.map { entry -> ChatHistoryEntry in
                guard let updated = entry.updatingMessages(renderAs: renderAs, update) else { return entry }
                changed = true
                return updated
            }
            return changed ? .groupedPhotos(updated, groupInfo: groupInfo) : nil
        default:
            return nil
        }
    }
}
