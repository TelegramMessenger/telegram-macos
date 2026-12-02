import Foundation
import LoomCore

public final class TelegramReadMockBackend: TelegramReadBackend {
    public enum Mode: String, CaseIterable {
        case populated
        case empty
        case loading
        case error
    }

    public struct RecordedRequest {
        public let source: TelegramReadSource
        public let arguments: TelegramReadArguments
    }

    private final class LiveSlot {
        let source: TelegramReadSource
        let emit: (Value) -> Void
        var active = true

        init(source: TelegramReadSource, emit: @escaping (Value) -> Void) {
            self.source = source
            self.emit = emit
        }
    }

    public static let defaultStoreSeed: [String: Value] = [
        "telegram.demo.peerId": .string("peer:2:42"),
        "telegram.demo.messageId": .string("message:2:42:0:7"),
    ]

    public let mode: Mode
    private let lock = NSLock()
    private var _requests: [RecordedRequest] = []
    private var _liveSlots: [LiveSlot] = []

    public init(mode: Mode = .populated) {
        self.mode = mode
    }

    public var requests: [RecordedRequest] {
        lock.lock()
        defer { lock.unlock() }
        return _requests
    }

    public func pushLiveUpdate(_ source: TelegramReadSource, value: Value) {
        lock.lock()
        let targets = _liveSlots.filter { $0.active && $0.source == source }
        lock.unlock()
        for slot in targets {
            slot.emit(value)
        }
    }

    public func start(_ source: TelegramReadSource, arguments: TelegramReadArguments,
                      emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
        let slot = LiveSlot(source: source, emit: emit)
        lock.lock()
        _requests.append(RecordedRequest(source: source, arguments: arguments))
        if source.isLive {
            _liveSlots.append(slot)
        }
        lock.unlock()

        switch mode {
        case .loading:
            break
        case .error:
            emit(.null)
            complete()
        case .empty:
            emit(emptyValue(for: source))
            if !source.isLive {
                complete()
            }
        case .populated:
            emit(populatedValue(for: source, arguments: arguments))
            if !source.isLive {
                complete()
            }
        }

        return { [weak self, weak slot] in
            guard let self, let slot else { return }
            self.lock.lock()
            slot.active = false
            self._liveSlots.removeAll { !$0.active }
            self.lock.unlock()
        }
    }

    private func emptyValue(for source: TelegramReadSource) -> Value {
        switch source {
        case .chatsList, .chatsFiltered, .chatsFolderChats:
            return .record(["items": .list([]), "hasEarlier": .bool(false), "hasLater": .bool(false), "isLoading": .bool(false), "nextCursor": .null])
        case .chatsPeers:
            return .record(["peers": .list([]), "hasEarlier": .bool(false)])
        case .chatsUnreadSummary:
            return .record(["unreadMessages": .int(0), "unreadChats": .int(0), "totalUnreadMessages": .int(0), "totalUnreadChats": .int(0)])
        case .chatsPeerUnread:
            return .record(["peerId": .string("peer:2:42"), "unreadCount": .int(0), "isMarkedUnread": .bool(false), "isUnread": .bool(false), "isMuted": .bool(false), "unreadMentions": .int(0), "unreadReactions": .int(0), "unreadPollVotes": .int(0)])
        case .chatsFolderStatus:
            return .record(["folders": .list([]), "synced": .bool(true)])
        case .chatsFolderUpdates:
            return .record(["folderId": .int(2), "availableChatsToJoin": .list([])])
        case .chatsMembers:
            return .record(["items": .list([]), "hasMore": .bool(false), "nextOffset": .null])
        case .chatsRecentPeers:
            return .record(["enabled": .bool(true), "peers": .list([])])
        case .chatsThreads:
            return .record(["items": .list([]), "isLoading": .bool(false)])
        case .chatsCommunitiesState:
            return .record(["communityIds": .list([])])
        case .messagesForDay:
            return .record(["date": .string("2026-11-23"), "items": .list([]), "hasEarlier": .bool(false), "hasLater": .bool(false), "nextCursor": .null])
        case .messagesInRange:
            return .record(["items": .list([]), "from": .int(0), "to": .int(0), "hasEarlier": .bool(false), "hasLater": .bool(false), "nextCursor": .null])
        case .messagesAround:
            return .record(["anchorId": .null, "items": .list([]), "hasEarlier": .bool(false), "hasLater": .bool(false), "earlierCursor": .null, "laterCursor": .null])
        case .messagesPinned, .messagesThread, .messagesUnseenMentions, .messagesUnseenReactions, .messagesUnseenReplies, .savedMessagesMessages, .callsHistory, .messagesUnread, .messagesHistory, .contactsPage:
            return TelegramReadRecords.page(items: .list([]), hasEarlier: false)
        case .messagesMedia:
            return .record(["filter": .string("photos"), "items": .list([]), "hasEarlier": .bool(false), "hasLater": .bool(false), "nextCursor": .null])
        case .messagesMediaCounts:
            return .record(["media": .int(0), "photos": .int(0), "videos": .int(0), "files": .int(0), "music": .int(0), "links": .int(0), "voice": .int(0), "gifs": .int(0), "polls": .int(0), "pinned": .int(0)])
        case .messagesUnseenCounters:
            return TelegramReadRecords.unseenCounters(unreadMentions: 0, unreadReactions: 0, unreadPollVotes: 0)
        case .messagesPeerLiveLocations:
            return .record(["peer": .null, "messages": .list([])])
        case .messagesLoad:
            return .record(["status": .string("ready"), "messages": .list([])])
        case .searchMessages, .searchHashtag, .messagesSearch, .messagesSearchHashtag:
            return .record(["messages": .list([]), "totalCount": .int(0), "isComplete": .bool(true), "nextCursor": .null])
        case .searchGifs:
            return .record(["items": .list([]), "nextCursor": .null])
        case .profileCommonChats:
            return .record(["peers": .list([]), "count": .int(0), "isLoading": .bool(false), "canLoadMore": .bool(false)])
        case .profileSearchRemotePeers:
            return .record(["local": .list([]), "global": .list([])])
        case .profileNotificationSounds, .profileTimeZones, .botsCommands, .reactionsAvailable, .reactionsMessageEffects:
            return .record(["items": .list([])])
        case .feedInterests:
            return .record(["items": .list([]), "selectedIds": .list([])])
        case .stickersSearch, .stickersSearchEmoji:
            return .record(["items": .list([]), "isFinal": .bool(true)])
        case .stickersSearchPacks, .stickersSearchEmojiPacks, .stickersSearchRemotePacks, .stickersSearchRemoteEmojiPacks:
            return .record(["packs": .list([]), "items": .list([])])
        case .stickersEmojiCategories:
            return .record(["groups": .list([])])
        case .stickersCachedPack, .stickersLoadPack:
            return .record(["status": .string("missing")])
        case .stickersPeerPack, .stickersPeerEmojiPack:
            return .record(["pack": .null, "items": .null, "canSetup": .bool(false)])
        case .stickersInlineFiles, .stickersLocalInlineFiles, .storiesAllUploadProgress, .storiesPendingUploads:
            return .record([:])
        case .storiesSubscriptions:
            return .record(["account": .null, "items": .list([])])
        case .storiesPeerActive:
            return .record(["peerId": .string("peer:0:9"), "maxReadId": .int(0), "items": .list([])])
        case .storiesPeerPinned, .storiesPeerArchive:
            return .record(["items": .list([]), "totalCount": .int(0), "isLoading": .bool(false), "hasMore": .bool(false)])
        case .storiesPeerStats:
            return .record(["totalCount": .int(0), "unseenCount": .int(0), "hasUnseenCloseFriends": .bool(false), "hasLiveItems": .bool(false)])
        case .starsBalance:
            return TelegramReadRecords.starsBalance(amount: "0", nanos: 0, isPending: false, isLoading: false)
        case .starsTransactions:
            return .record(["items": .list([]), "nextCursor": .null, "hasMore": .bool(false)])
        case .giftsPeer:
            return .record(["items": .list([]), "count": .int(0), "isLoading": .bool(false), "hasMore": .bool(false)])
        case .giftsPeerCount, .searchCount, .messagesSearchCount, .chatsOnlineCount, .messagesSavedPeersCount:
            return .int(0)
        case .statsCanView:
            return .record(["peerId": .string("peer:2:42"), "canViewStats": .bool(false), "isChannel": .bool(false), "isGroup": .bool(false), "isAdmin": .bool(false), "isCreator": .bool(false)])
        case .statsChannel, .statsGroup, .statsMessage, .callsCurrent, .messagesTop, .messagesWatch, .messagesGet, .messagesByLink, .messagesSummary, .profileInfo, .profilePeer, .profileSelf, .profilePresence, .storiesGet, .storiesUploadProgress, .storiesUploadEvents, .storiesPendingId, .messagesFindAtTime, .messagesAuthor, .messagesReadStats, .messagesDownload, .messagesLink, .messagesResolveLink, .messagesStyleExample, .messagesLookupCorrelationId, .messagesSavedPeerHead, .chatsNextOwner, .chatsBoostStatus, .profileFindChannel, .profileSupportId, .giftsCachedCollectible, .giftsCollectible, .localizationDeepLinkInfo, .localizationPreview, .localizationSuggestion, .stickersGreeting, .stickersSuggestPackName, .storiesLink, .messagesThreadInfo:
            return .null
        case .botsCanSendMessages, .chatsCanCreatePublicChannel, .chatsFoldersSynced, .chatsIsInCollapsedCommunity, .chatsRequiresPremium, .messagesHasSavedPeers, .stickersIsGifSaved, .stickersIsSaved, .storiesPeerReady:
            return .bool(false)
        case .callsServerTime:
            return .string("1795392000")
        case .messagesTranslationAvailability:
            return TelegramReadRecords.translationAvailability(manualEnabled: false, autoEnabled: false, summaryEnabled: false)
        case .analyticsMessageStats:
            return TelegramPowerQueryRecords.messageAnalytics(
                peerId: "peer:2:42", scannedCount: 0, truncated: false, fromTimestamp: nil, toTimestamp: nil,
                countsByDay: [], countsByHour: (0..<24).map { .record(["hour": .int($0), "count": .int(0)]) },
                countsBySender: [], topWords: [],
                mediaBreakdown: .record(["textOnly": .int(0), "photo": .int(0), "video": .int(0), "file": .int(0), "voice": .int(0), "music": .int(0), "link": .int(0), "gif": .int(0), "poll": .int(0), "sticker": .int(0), "other": .int(0)]),
                totalWords: 0, avgCharsPerMessage: 0, computeMs: 0
            )
        case .searchRanked:
            return TelegramPowerQueryRecords.rankedSearchPage(query: "", items: [], totalScanned: 0, truncated: false)
        case .messagesContext:
            return TelegramPowerQueryRecords.messageContextWindow(peerId: "peer:2:42", anchorId: "message:2:42:0:7", anchor: .null, before: [], after: [], hasEarlier: false, hasLater: false)
        case .messagesThreadTree:
            return TelegramPowerQueryRecords.threadTree(peerId: "peer:2:42", rootMessageId: "message:2:42:0:7", root: .null, totalNodes: 0, maxDepthReached: 0, truncated: false, nodes: [])
        case .messagesReactors:
            return TelegramPowerQueryRecords.reactorsPage(messageId: "message:2:42:0:7", reaction: nil, totalCount: 0, items: [], hasMore: false)
        case .messagesReadReceipts:
            return TelegramPowerQueryRecords.readReceipts(messageId: "message:2:42:0:7", available: false, totalReadCount: 0, reactionCount: 0, receipts: [])
        case .messagesLinkPreviews:
            return TelegramPowerQueryRecords.linkPreviewPage(peerId: "peer:2:42", items: [], hasEarlier: false)
        case .profileSimilarity:
            return TelegramPowerQueryRecords.peerSimilarity(peerId: "peer:2:42", commonChats: [], commonChatCount: 0, similarPeers: [])
        case .profileUsernames:
            return TelegramPowerQueryRecords.peerUsernames(peerId: "peer:2:42", primaryUsername: nil, usernames: [])
        case .profileCollectibleUsername:
            return .null
        case .chatsBoostsAndPremium:
            return TelegramPowerQueryRecords.chatBoostsAndPremium(peerId: "peer:2:42", isPremium: false, boostLevel: 0, boosts: 0, currentLevelBoosts: 0, nextLevelBoosts: 1, boostedByMe: false, premiumAudiencePercent: nil, requiresPremiumToMessage: false)
        case .messagesTranslate:
            return TelegramPowerQueryRecords.messageTranslation(messageId: "message:2:42:0:7", toLang: "en", tone: "neutral", originalText: "", translatedText: nil, cached: false, available: false)
        case .messagesSummarize:
            return TelegramPowerQueryRecords.messageSummarizeResult(messageId: "message:2:42:0:7", toLang: nil, summaryText: nil, fromLang: nil, cached: false, available: false)
        case .messagesWindow:
            return TelegramPowerQueryRecords.paginationWindowPage(peerId: "peer:2:42", anchorId: nil, items: [], windowStart: 0, windowEnd: 0, totalKnown: 0, hasEarlier: false, hasLater: false, earlierCursor: nil, laterCursor: nil)
        case .eventsOnNewMessage, .eventsOnEdit, .eventsOnDelete, .eventsOnReaction, .eventsOnReadState, .eventsOnTyping, .eventsOnChatListChange, .eventsOnCall, .eventsOnStoryPosted:
            return .null
        case .profileResolveUsername:
            return .record(["status": .string("ready"), "peer": .null])
        case .profileUsernameAvailability, .profileValidateUsername, .botsUsernameAvailability, .chatsUsernameAssignment, .stickersValidatePackName:
            return .string("available")
        default:
            return .list([])
        }
    }

    private func populatedValue(for source: TelegramReadSource, arguments: TelegramReadArguments) -> Value {
        let designPeer = TelegramReadRecords.peer(id: "peer:2:42", kind: "group", title: "Design Systems", username: .string("design_loom"))
        let releasePeer = TelegramReadRecords.peer(id: "peer:2:88", kind: "channel", title: "Loom Releases", username: .string("loom_releases"))
        let averyPeer = TelegramReadRecords.peer(id: "peer:0:9", kind: "user", title: "Avery Chen", username: .string("avery"))
        let samPeer = TelegramReadRecords.peer(id: "peer:0:12", kind: "user", title: "Sam Patel", username: .string("sampatel"))
        let botPeer = TelegramReadRecords.peer(id: "peer:0:500", kind: "bot", title: "Loom Helper Bot", username: .string("loom_helper_bot"))
        let archivePeer = TelegramReadRecords.peer(id: "peer:1:57", kind: "group", title: "Archived Sprint 12")
        let communityPeer = TelegramReadRecords.peer(id: "peer:2:700", kind: "community", title: "macOS Builders")

        let fireReaction = TelegramReadRecords.reactionCount(reaction: TelegramReadRecords.reaction(kind: "emoji", value: .string("🔥")), count: 5, isSelected: true)
        let starReaction = TelegramReadRecords.reactionCount(reaction: TelegramReadRecords.reaction(kind: "emoji", value: .string("⭐")), count: 3, isSelected: false)

        let msg1 = TelegramReadRecords.message(
            id: "message:2:42:0:7", peerId: "peer:2:42", author: averyPeer,
            text: "Shipped the Loom TelegramEngine showcase with 183 live read bindings https://telegram.org/blog/loom",
            timestamp: 1795342800, isIncoming: true,
            media: .list([TelegramReadRecords.media(kind: "photo", id: "media:0:501", resourceId: "res:501", image: "photo:design_1", mimeType: "image/jpeg")]),
            isRead: true, isEdited: true, editedAt: 1795343100, isPinned: true,
            views: 420, forwards: 18, reactions: .list([fireReaction, starReaction]),
            hasTranslation: true, hasSummary: true,
            entities: .list([
                TelegramReadRecords.messageEntity(kind: "url", offset: 69, length: 30, url: "https://telegram.org/blog/loom"),
            ]),
            webPage: TelegramReadRecords.webPage(
                url: "https://telegram.org/blog/loom",
                siteName: "Telegram Blog",
                title: "Loom Declarative UI Engine",
                description: "120 Hz Core Animation UI and sandboxed plugins",
                hasImage: true
            )
        )
        let msg2 = TelegramReadRecords.message(
            id: "message:2:42:0:6", peerId: "peer:2:42", author: samPeer,
            text: "Verified 0 px diff on PieChart and LazyGrid in Day and Night themes. Docs: https://core.telegram.org/loom",
            timestamp: 1795339200, isIncoming: false,
            media: .list([TelegramReadRecords.media(kind: "file", id: "media:0:502", resourceId: "res:502", image: nil, mimeType: "application/pdf")]),
            isRead: true, replyToMessageId: "message:2:42:0:7", reactions: .list([starReaction]),
            entities: .list([
                TelegramReadRecords.messageEntity(kind: "textUrl", offset: 75, length: 30, url: "https://core.telegram.org/loom"),
            ]),
            webPage: TelegramReadRecords.webPage(
                url: "https://core.telegram.org/loom",
                siteName: "Telegram Core",
                title: "Loom Plugin SDK Reference",
                description: "Typed reads, confirmed writes, and sandboxed widgets",
                hasImage: false
            ),
            replyToAuthorId: "peer:0:9"
        )
        let msg3 = TelegramReadRecords.message(
            id: "message:2:42:0:5", peerId: "peer:2:42", author: averyPeer,
            text: "Kickoff notes and cursor pagination checklist #loom #swift @sampatel",
            timestamp: 1795252800, isIncoming: true, isRead: true,
            entities: .list([
                TelegramReadRecords.messageEntity(kind: "hashtag", offset: 46, length: 5),
                TelegramReadRecords.messageEntity(kind: "hashtag", offset: 52, length: 6),
                TelegramReadRecords.messageEntity(kind: "textMention", offset: 59, length: 9, peerId: "peer:0:12"),
            ])
        )

        let rootChats: [Value] = [
            TelegramReadRecords.chat(id: "peer:2:42", peerId: "peer:2:42", peer: designPeer, title: "Design Systems", lastMessageTimestamp: 1795342800, unreadCount: 4, isUnread: true, isMuted: false, isPinned: true, isForum: true, unreadMentionCount: 2, unreadReactionCount: 3, cursor: "c:2:42:0:0:7:1795342800"),
            TelegramReadRecords.chat(id: "peer:2:88", peerId: "peer:2:88", peer: releasePeer, title: "Loom Releases", lastMessageTimestamp: 1795335000, unreadCount: 9, isUnread: true, isMuted: false, isPinned: true, isForum: false, unreadMentionCount: 0, unreadReactionCount: 1, cursor: "c:2:88:1:0:22:1795335000"),
            TelegramReadRecords.chat(id: "peer:0:9", peerId: "peer:0:9", peer: averyPeer, title: "Avery Chen", lastMessageTimestamp: 1795321000, unreadCount: 1, isUnread: true, isMuted: false, isPinned: false, isForum: false, unreadMentionCount: 1, cursor: "c:0:9:-1:0:19:1795321000"),
            TelegramReadRecords.chat(id: "peer:0:500", peerId: "peer:0:500", peer: botPeer, title: "Loom Helper Bot", lastMessageTimestamp: 1795310000, unreadCount: 0, isUnread: false, isMuted: true, isPinned: false, isForum: false, cursor: "c:0:500:-1:0:3:1795310000"),
        ]
        let archiveChats: [Value] = [
            TelegramReadRecords.chat(id: "peer:1:57", peerId: "peer:1:57", peer: archivePeer, title: "Archived Sprint 12", lastMessageTimestamp: 1794900000, unreadCount: 0, isUnread: false, isMuted: true, cursor: "c:1:57:-1:0:11:1794900000"),
        ]
        let samplePack = TelegramReadRecords.pack(id: "pack:0:3", title: "Birds", name: "BirdsPack", count: 24)
        let emojiPack = TelegramReadRecords.pack(id: "pack:1:9", title: "Developer Statuses", name: "DevEmoji", count: 32)
        let sampleMedia = TelegramReadRecords.media(kind: "file", id: "media:0:501", resourceId: "res:501", image: "sticker:birds_1", mimeType: "image/webp")
        let giftModel = TelegramReadRecords.gift(kind: "collectible", id: "9001", title: .string("Plush Pepe"), media: sampleMedia, slug: "PlushPepe-1", number: 42, stars: 500, convertStars: 425, availabilityRemains: 0, availabilityTotal: 2000, soldOut: true)
        let giftCatalogItem = TelegramReadRecords.gift(kind: "catalog", id: "9002", title: .string("Blue Star"), media: sampleMedia, stars: 50, convertStars: 42, availabilityRemains: 340, availabilityTotal: 5000, soldOut: false)
        let onlinePresence = TelegramReadRecords.presence(status: "online", isOnline: true, lastSeenAt: 1795392000)
        let recentlyPresence = TelegramReadRecords.presence(status: "recently", isOnline: false, lastSeenAt: 1795380000)

        switch source {
        case .botsCanSendMessages:
            return .bool(true)
        case .botsCommands:
            return .record(["items": .list([
                .record(["peer": botPeer, "command": .string("status"), "description": .string("Show live engine metrics")]),
                .record(["peer": botPeer, "command": .string("search"), "description": .string("Search messages with filters")]),
            ])])
        case .botsRecentApps:
            return .list([.string("peer:0:500"), .string("peer:0:501")])
        case .botsRecentInline:
            return .list([.record(["peer": botPeer, "rating": .double(9.4)])])
        case .botsRecommendedAppIds:
            return .list([.string("peer:0:500"), .string("peer:0:502")])
        case .botsUsernameAvailability:
            return .string("available")
        case .botsAttachMenu:
            return .list([.record(["peer": botPeer, "shortName": .string("loomapp")])])
        case .botsRecommended:
            return .record(["bots": .list([botPeer]), "count": .int(1)])
        case .chatsRecommendedChannels:
            return .record(["channels": .list([.record(["peer": releasePeer, "subscribers": .int(48200)])]), "count": .int(1), "isHidden": .bool(false)])
        case .messagesQuickReplies:
            return .record(["items": .list([.record(["id": .int(1), "shortcut": .string("hello"), "topMessage": msg3, "totalCount": .int(2)])]), "isLoading": .bool(false)])

        case .callsCachedDisplayPeers:
            return .list([.record(["peer": designPeer, "subscriberCount": .int(1240)]), .record(["peer": averyPeer, "subscriberCount": .null])])
        case .callsCurrent:
            return .record(["id": .string("801"), "title": .string("Weekly Loom Architecture Sync"), "scheduledAt": .null, "subscribed": .bool(true), "isStream": .bool(false)])
        case .callsHistory:
            let scope = arguments.string(0) ?? "all"
            let hasCursor = arguments.messageCursor(2) != nil
            if hasCursor {
                return TelegramReadRecords.page(items: .list([
                    TelegramReadRecords.callItem(id: "message:0:12:0:2", peerId: "peer:0:12", peer: samPeer, timestamp: 1795180000, isIncoming: false, isVideo: false, duration: 185, discardReason: "hangup", count: 1, messageIds: .list([.string("message:0:12:0:2")])),
                ]), hasEarlier: false)
            }
            let missedCall = TelegramReadRecords.callItem(id: "message:0:9:0:4", peerId: "peer:0:9", peer: averyPeer, timestamp: 1795350000, isIncoming: true, isVideo: true, duration: nil, discardReason: "missed", count: 2, messageIds: .list([.string("message:0:9:0:4")]))
            let answeredCall = TelegramReadRecords.callItem(id: "message:0:12:0:5", peerId: "peer:0:12", peer: samPeer, timestamp: 1795330000, isIncoming: false, isVideo: false, duration: 412, discardReason: "hangup", count: 1, messageIds: .list([.string("message:0:12:0:5")]))
            return TelegramReadRecords.page(items: .list(scope == "missed" ? [missedCall] : [missedCall, answeredCall]), hasEarlier: true, nextCursor: "m:0:12:0:5:1795330000")
        case .callsServerTime:
            return .string("1795392000")

        case .chatsAdministeredPublicChannels:
            return .list([
                .record(["peer": releasePeer, "subscriberCount": .int(48200)]),
                .record(["peer": designPeer, "subscriberCount": .int(1240)]),
            ])
        case .chatsBoostStatus:
            return .record(["level": .int(5), "boosts": .int(24), "currentLevelBoosts": .int(20), "nextLevelBoosts": .int(30), "boostedByMe": .bool(true)])
        case .chatsCanCreatePublicChannel:
            return .bool(true)
        case .chatsCommunities:
            return .list([communityPeer])
        case .chatsCommunitiesState:
            return .record(["communityIds": .list([.string("peer:2:700")])])
        case .chatsDiscussionGroups:
            return .list([designPeer])
        case .chatsFiltered:
            let filter = arguments.string(0) ?? "all"
            let hasCursor = arguments.chatCursor(3) != nil
            if hasCursor {
                return .record(["items": .list(archiveChats), "hasEarlier": .bool(false), "hasLater": .bool(true), "isLoading": .bool(false), "nextCursor": .null])
            }
            let items: [Value]
            switch filter {
            case "archived": items = archiveChats
            case "unread": items = Array(rootChats.prefix(3))
            case "muted": items = [rootChats[3]]
            case "bots": items = [rootChats[3]]
            case "channels": items = [rootChats[1]]
            case "groups": items = [rootChats[0]]
            default: items = rootChats
            }
            return .record(["items": .list(items), "hasEarlier": .bool(true), "hasLater": .bool(false), "isLoading": .bool(false), "nextCursor": .string("c:0:500:-1:0:3:1795310000")])
        case .chatsFolderChats:
            let hasCursor = arguments.chatCursor(2) != nil
            let items = hasCursor ? [rootChats[2]] : [rootChats[0], rootChats[1]]
            return .record(["items": .list(items), "hasEarlier": .bool(!hasCursor), "hasLater": .bool(hasCursor), "isLoading": .bool(false), "nextCursor": hasCursor ? .null : .string("c:2:88:1:0:22:1795335000")])
        case .chatsFolderStatus:
            return .record(["folders": populatedValue(for: .chatsFolders, arguments: arguments), "synced": .bool(true)])
        case .chatsFolderUpdates:
            return .record(["folderId": .int(arguments.integer(0) ?? 2), "availableChatsToJoin": .list([.string("peer:2:99")])])
        case .chatsFolders, .chatsWatchFolders:
            return .list([
                .record(["id": .int(0), "title": .null, "emoticon": .null, "categories": .list([]), "excludeMuted": .bool(false), "excludeRead": .bool(false), "excludeArchived": .bool(false), "isShared": .bool(false), "pinnedPeerIds": .list([]), "includePeerIds": .list([]), "excludePeerIds": .list([])]),
                .record(["id": .int(2), "title": .string("Work"), "emoticon": .string("💼"), "categories": .list([.string("groups"), .string("channels")]), "excludeMuted": .bool(false), "excludeRead": .bool(false), "excludeArchived": .bool(true), "isShared": .bool(true), "pinnedPeerIds": .list([.string("peer:2:42")]), "includePeerIds": .list([.string("peer:2:42"), .string("peer:2:88")]), "excludePeerIds": .list([])]),
                .record(["id": .int(3), "title": .string("Unread"), "emoticon": .string("🔔"), "categories": .list([.string("contacts")]), "excludeMuted": .bool(true), "excludeRead": .bool(true), "excludeArchived": .bool(true), "isShared": .bool(false), "pinnedPeerIds": .list([]), "includePeerIds": .list([]), "excludePeerIds": .list([])]),
            ])
        case .chatsFoldersSynced:
            return .bool(true)
        case .chatsInactiveChannels:
            return .list([.record(["peer": archivePeer, "lastActivityAt": .int(1760000000), "participantCount": .int(14)])])
        case .chatsIsInCollapsedCommunity:
            return .bool(false)
        case .chatsLastMessages, .messagesRecent:
            return .list([msg1, msg2, msg3])
        case .chatsLeaveFolderSuggestions:
            return .list([.string("peer:1:57")])
        case .chatsList:
            let folder = arguments.string(0) ?? "root"
            let all = folder == "archive" ? archiveChats : rootChats
            let count = arguments.integer(1) ?? 30
            let start = arguments.chatCursor(2).flatMap { cursor in
                all.firstIndex { $0.recordField("cursor")?.asString == cursor.string }.map { $0 + 1 }
            } ?? 0
            let page = Array(all.dropFirst(start).prefix(count))
            let hasMore = start + page.count < all.count
            let nextCursor: Value = hasMore ? (page.last?.recordField("cursor") ?? .null) : .null
            return .record(["items": .list(page), "hasEarlier": .bool(hasMore), "hasLater": .bool(start > 0), "isLoading": .bool(false), "nextCursor": nextCursor])
        case .chatsLocalChannelIds:
            return .list([.string("peer:2:42"), .string("peer:2:88")])
        case .chatsMembers:
            let filter = arguments.string(1) ?? "recent"
            let cursorOffset = TelegramReadOffsetCursor.offset(arguments.string(5)).map(Int.init)
            let offset = cursorOffset ?? arguments.integer(3) ?? 0
            if offset > 0 {
                return .record(["items": .list([TelegramReadRecords.member(peer: botPeer, role: "member", rank: "Automation", joinedAt: 1791000000, presence: recentlyPresence)]), "hasMore": .bool(false), "nextOffset": .null])
            }
            let admin = TelegramReadRecords.member(peer: averyPeer, role: "creator", rank: "Design Lead", joinedAt: 1780000000, presence: onlinePresence)
            let mod = TelegramReadRecords.member(peer: samPeer, role: "admin", rank: "Engine", joinedAt: 1785000000, presence: recentlyPresence)
            let bot = TelegramReadRecords.member(peer: botPeer, role: "member", rank: "Bot", joinedAt: 1790000000, presence: onlinePresence)
            let list: [Value]
            switch filter {
            case "admins": list = [admin, mod]
            case "bots": list = [bot]
            case "restricted", "banned": list = []
            default: list = [admin, mod, bot]
            }
            return .record(["items": .list(list), "hasMore": .bool(filter == "recent"), "nextOffset": filter == "recent" ? .int(3) : .null])
        case .chatsNextOwner:
            return samPeer
        case .chatsOnlineCount:
            return .int(184)
        case .chatsPeerUnread:
            return .record(["peerId": .string(arguments.peerId(0)?.string ?? "peer:2:42"), "unreadCount": .int(4), "isMarkedUnread": .bool(false), "isUnread": .bool(true), "isMuted": .bool(false), "unreadMentions": .int(2), "unreadReactions": .int(3), "unreadPollVotes": .int(1)])
        case .chatsPeers:
            return .record(["peers": .list([designPeer, releasePeer, averyPeer]), "hasEarlier": .bool(false)])
        case .chatsPinnedIds:
            return .list([.string("peer:2:42"), .string("peer:2:88")])
        case .chatsPinnedTopics:
            return .list([.string("99"), .string("104")])
        case .chatsRecentPeers:
            return .record(["enabled": .bool(true), "peers": .list([averyPeer, samPeer, designPeer])])
        case .chatsRecentSearches:
            return .list([.record(["peer": designPeer, "unreadCount": .int(4)]), .record(["peer": releasePeer, "unreadCount": .int(9)])])
        case .chatsRecommendedChannelIds:
            return .list([.string("peer:2:88"), .string("peer:2:102")])
        case .chatsRequiresPremium:
            return .bool(false)
        case .chatsSearchForumTopics:
            return .list([TelegramReadRecords.chat(id: "thread:99", peerId: "peer:2:42", peer: designPeer, title: "Loom Engine", lastMessageTimestamp: 1795342800, unreadCount: 3, isUnread: true, isMuted: false, isPinned: true, isForum: true)])
        case .chatsSearchLocalPeers, .searchChats:
            return .list([designPeer, releasePeer])
        case .chatsSearchMembers:
            return .list([averyPeer, samPeer])
        case .chatsSendAsPeers:
            return .list([.record(["peer": designPeer, "subscriberCount": .int(1240), "requiresPremium": .bool(false)]), .record(["peer": releasePeer, "subscriberCount": .int(48200), "requiresPremium": .bool(true)])])
        case .chatsSuggestions:
            return .list([.string("convert_to_gigagroup")])
        case .chatsThreads:
            return .record(["items": .list([
                .record(["threadId": .string("99"), "peer": designPeer, "data": .record(["title": .string("Loom Engine"), "iconColor": .int(0x3d9df5), "iconFileId": .null, "creationDate": .int(1790000000), "authorId": .string("peer:0:9"), "unreadCount": .int(3), "isMarkedUnread": .bool(false), "isClosed": .bool(false), "isHidden": .bool(false), "maxIncomingReadId": .int(6), "maxOutgoingReadId": .int(7), "maxKnownMessageId": .int(9)])]),
                .record(["threadId": .string("104"), "peer": designPeer, "data": .record(["title": .string("Visual Parity"), "iconColor": .int(0x5ac85a), "iconFileId": .null, "creationDate": .int(1791000000), "authorId": .string("peer:0:12"), "unreadCount": .int(0), "isMarkedUnread": .bool(false), "isClosed": .bool(false), "isHidden": .bool(false), "maxIncomingReadId": .int(12), "maxOutgoingReadId": .int(12), "maxKnownMessageId": .int(12)])]),
            ]), "isLoading": .bool(false)])
        case .chatsUnreadPeerIds:
            return .list([.string("peer:2:42"), .string("peer:2:88"), .string("peer:0:9")])
        case .chatsUnreadSummary:
            return .record(["unreadMessages": .int(14), "unreadChats": .int(3), "totalUnreadMessages": .int(28), "totalUnreadChats": .int(6)])
        case .chatsUsernameAssignment:
            return .string("available")

        case .contactsCloseFriends:
            return .list([averyPeer])
        case .contactsList, .contactsSearch:
            return .list([averyPeer, samPeer])
        case .contactsPage:
            let withPresence = arguments.bool(2) ?? false
            let contacts = [averyPeer, samPeer].map { peer -> Value in
                withPresence ? .record(["peer": peer, "presence": onlinePresence]) : .record(["peer": peer, "presence": .null])
            }
            return Self.offsetPage(contacts, count: arguments.integer(0) ?? 50, cursor: arguments.string(1))
        case .contactsTopIds:
            return .list([.string("peer:0:9"), .string("peer:0:12")])
        case .contactsWithPresence:
            return .list([
                .record(["peer": averyPeer, "presence": onlinePresence]),
                .record(["peer": samPeer, "presence": recentlyPresence]),
            ])

        case .feedInterests:
            return .record(["items": .list([
                .record(["id": .string("1"), "title": .string("Swift"), "emoji": .string("⚡"), "emojiFileId": .null]),
                .record(["id": .string("2"), "title": .string("Design"), "emoji": .string("🎨"), "emojiFileId": .null]),
            ]), "selectedIds": .list([.string("1")])])
        case .feedSearch:
            return .list([.record(["peerId": .string("peer:2:88"), "messageIds": .list([.string("message:2:88:0:11"), .string("message:2:88:0:12")]), "groupingKey": .null])])

        case .giftsCachedCollectible, .giftsCollectible:
            return giftModel
        case .giftsCatalog:
            return .list([
                giftModel,
                giftCatalogItem,
                TelegramReadRecords.gift(kind: "catalog", id: "9003", title: .string("Golden Crown"), media: sampleMedia, stars: 250, convertStars: 212, availabilityRemains: 48, availabilityTotal: 1000, soldOut: false),
            ])
        case .giftsPeer:
            return .record(["items": .list([
                TelegramReadRecords.profileGift(gift: giftModel, fromPeer: averyPeer, date: 1795200000, text: "Congrats on Round 2!", isSavedToProfile: true, isPinned: true, number: 42, canUpgrade: false, convertStars: 425),
                TelegramReadRecords.profileGift(gift: giftCatalogItem, fromPeer: samPeer, date: 1795100000, text: "Nice benchmark run", isSavedToProfile: true, isPinned: false, number: 108, canUpgrade: true, convertStars: 42),
            ]), "count": .int(2), "isLoading": .bool(false), "hasMore": .bool(false)])
        case .giftsPeerCount:
            return .int(2)
        case .giftsUpgradeAttributes:
            return .list([
                .record(["kind": .string("model"), "name": .string("Emerald"), "file": sampleMedia, "rarityPermille": .int(15), "crafted": .bool(true)]),
                .record(["kind": .string("backdrop"), "name": .string("Midnight"), "id": .int(4), "innerColor": .int(0x1b263b), "outerColor": .int(0x0d1b2a), "patternColor": .int(0x415a77), "textColor": .int(0xffffff), "rarityPermille": .int(25)]),
            ])

        case .localizationCountries:
            return .list([
                .record(["id": .string("US"), "name": .string("United States"), "localizedName": .string("United States"), "isHidden": .bool(false)]),
                .record(["id": .string("AE"), "name": .string("United Arab Emirates"), "localizedName": .string("United Arab Emirates"), "isHidden": .bool(false)]),
                .record(["id": .string("DE"), "name": .string("Germany"), "localizedName": .string("Germany"), "isHidden": .bool(false)]),
            ])
        case .localizationDeepLinkInfo:
            return .record(["text": .string("Opens account privacy preferences"), "requiresUpdate": .bool(false)])
        case .localizationPreview:
            let code = arguments.string(0) ?? "en"
            return .record(["code": .string(code), "title": .string("English"), "localizedTitle": .string(code == "de" ? "Deutsch" : (code == "es" ? "Español" : (code == "fr" ? "Français" : "English"))), "totalStringCount": .int(6400), "translatedStringCount": .int(6382)])
        case .localizationSuggestion:
            return .record(["code": .string(arguments.string(0) ?? "en"), "languages": .list([
                .record(["code": .string("en"), "title": .string("English"), "localizedTitle": .string("English"), "totalStringCount": .int(6400), "translatedStringCount": .int(6400)]),
            ])])

        case .messagesActiveLiveLocations:
            return .list([msg1])
        case .messagesAround:
            let anchor = arguments.messageId(1)?.string ?? "message:2:42:0:7"
            return .record(["anchorId": .string(anchor), "items": .list([msg1, msg2, msg3]), "hasEarlier": .bool(true), "hasLater": .bool(false), "earlierCursor": .string("m:2:42:0:5:1795252800"), "laterCursor": .null])
        case .messagesAuthor:
            return averyPeer
        case .messagesByLink:
            let link = arguments.messageLink(0)
            let threadVal: Value = link?.threadId.map { .int(Int($0)) } ?? .null
            return .record(["peer": releasePeer, "message": msg1, "threadId": threadVal])
        case .messagesDownload, .messagesGet, .messagesTop, .messagesWatch:
            return msg1
        case .messagesFailedGroup:
            return .list([])
        case .messagesFindAtTime:
            return .string("message:2:42:0:7")
        case .messagesForDay:
            let day = arguments.dayDate(1)?.string ?? "2026-11-23"
            let hasCursor = arguments.messageCursor(4) != nil
            if hasCursor {
                return .record(["date": .string(day), "items": .list([msg3]), "hasEarlier": .bool(false), "hasLater": .bool(true), "nextCursor": .null])
            }
            let dayItems: [Value] = day == "2026-11-22"
                ? [TelegramReadRecords.message(id: "message:2:42:0:3", peerId: "peer:2:42", author: samPeer, text: "Nov 22 design kickoff", timestamp: 1795256400, isIncoming: true, isRead: true)]
                : [msg1, msg2]
            return .record(["date": .string(day), "items": .list(dayItems), "hasEarlier": .bool(true), "hasLater": .bool(false), "nextCursor": .string("m:2:42:0:6:1795339200")])
        case .messagesGroup:
            return .list([msg1, msg2])
        case .messagesHasSavedPeers:
            return .bool(true)
        case .messagesInRange:
            let start = arguments.int32(1) ?? 1794873600
            let end = arguments.int32(2) ?? 1795478399
            let countsPerDay = [2, 4, 3, 6, 5, 8, 4]
            var items: [Value] = []
            var mid = 100
            for (dayIndex, n) in countsPerDay.enumerated() {
                let dayStart = Int(1794873600) + dayIndex * 86_400
                for j in 0..<n {
                    let ts = dayStart + 3600 + j * 1800
                    if ts >= Int(start) && ts <= Int(end) {
                        items.append(TelegramReadRecords.message(
                            id: .string("message:2:42:0:\(mid)"), peerId: "peer:2:42", author: j % 2 == 0 ? averyPeer : samPeer,
                            text: "Activity log #\(mid)", timestamp: ts, isIncoming: j % 2 == 0, isRead: true
                        ))
                    }
                    mid += 1
                }
            }
            let hasCursor = arguments.messageCursor(4) != nil
            return .record(["items": .list(items), "from": .int(Int(start)), "to": .int(Int(end)), "hasEarlier": .bool(!hasCursor), "hasLater": .bool(false), "nextCursor": hasCursor ? .null : .string("m:2:42:0:100:1794877200")])
        case .messagesLink:
            return .string("https://t.me/design_loom/7")
        case .messagesLoad:
            return .record(["status": .string("ready"), "messages": .list([msg1])])
        case .messagesLocallyDeleted, .messagesRemotelyDeleted:
            return .list([])
        case .messagesLookupCorrelationId:
            return .string("message:2:42:0:7")
        case .messagesMedia:
            let filter = arguments.string(1) ?? "photos"
            let hasCursor = arguments.messageCursor(3) != nil
            let mediaItems: [Value] = (1...(hasCursor ? 3 : 6)).map { idx in
                let offset = hasCursor ? idx + 6 : idx
                return TelegramReadRecords.message(
                    id: .string("message:2:42:0:\(300 + offset)"), peerId: "peer:2:42", author: averyPeer,
                    text: "\(filter.capitalized) item #\(offset)", timestamp: 1795340000 - offset * 600, isIncoming: true,
                    media: .list([TelegramReadRecords.media(kind: filter == "files" ? "file" : "photo", id: .string("media:0:\(600 + offset)"), resourceId: "res:\(600 + offset)", image: "photo:mock_\(offset)", mimeType: filter == "files" ? "application/pdf" : "image/jpeg")])
                )
            }
            return .record(["filter": .string(filter), "items": .list(mediaItems), "hasEarlier": .bool(!hasCursor), "hasLater": .bool(hasCursor), "nextCursor": hasCursor ? .null : .string("m:2:42:0:306:1795336400")])
        case .messagesMediaCounts:
            return .record(["media": .int(56), "photos": .int(42), "videos": .int(14), "files": .int(18), "music": .int(6), "links": .int(27), "voice": .int(9), "roundVideos": .int(2), "voiceOrVideo": .int(11), "gifs": .int(11), "polls": .int(3), "pinned": .int(4)])
        case .messagesPeerLiveLocations:
            return .record(["peer": designPeer, "messages": .list([msg1])])
        case .messagesPinned:
            return TelegramReadRecords.page(items: .list([msg1]), hasEarlier: false)
        case .messagesUnread:
            return Self.unreadPage(
                count: arguments.integer(0) ?? 30,
                cursor: arguments.messageCursor(1),
                folder: arguments.string(2),
                folderId: arguments.integer(3),
                includeMuted: arguments.bool(4) ?? true
            )
        case .messagesHistory:
            let peer = arguments.peerId(0)?.string ?? "peer:2:42"
            let history = Self.unreadFixture.filter { $0.peerId == peer }.map { $0.withRead(true) }
            return Self.messagePage(history, count: arguments.integer(1) ?? 30, cursor: arguments.messageCursor(2))
        case .messagesReadStats:
            return .record(["reactionCount": .int(8), "peers": .list([averyPeer, samPeer]), "readTimestamps": .record(["peer:0:9": .int(1795342900), "peer:0:12": .int(1795342950)])])
        case .messagesRecentHashtags:
            return .list([.string("#loom"), .string("#swift"), .string("#release")])
        case .messagesResolveLink:
            return .record(["peer": releasePeer, "text": .string("Resolved link preview for telegram/123")])
        case .messagesSavedPeerHead:
            return .string("peer:2:42")
        case .messagesSavedPeersCount:
            return .int(5)
        case .messagesSearch, .messagesSearchHashtag, .searchMessages, .searchHashtag:
            let hasCursor = (source == .searchMessages && arguments.string(4) != nil) || (source == .searchHashtag && arguments.string(3) != nil)
            let filter = source == .searchMessages ? (arguments.string(1) ?? "all") : "all"
            let hit = TelegramReadRecords.message(
                id: hasCursor ? "message:2:42:0:202" : "message:2:42:0:201",
                peerId: "peer:2:42", author: averyPeer,
                text: hasCursor ? "Page 2 result (\(filter)): architecture-notes.md" : "Matched \(filter): Loom TelegramEngine spec draft",
                timestamp: 1795342800, isIncoming: true, isRead: true
            )
            return .record(["messages": .list([hit, msg2]), "totalCount": .int(12), "isComplete": .bool(hasCursor), "nextCursor": hasCursor ? .null : .string("s:1")])
        case .messagesSearchCount:
            return .int(12)
        case .searchCount:
            let scope = arguments.string(6) ?? "everywhere"
            let folderId = arguments.int32(7)
            if let folderId {
                return .int(max(1, Int(folderId) * 3))
            }
            switch scope {
            case "channels": return .int(5)
            case "groups": return .int(4)
            case "private": return .int(2)
            case "bots": return .int(1)
            default: return .int(12)
            }
        case .messagesStyleExample:
            return .record(["original": .string("let's ship it today"), "example": .string("Let us proceed with today's release.")])
        case .messagesSummary:
            return TelegramReadRecords.messageSummary(messageId: "message:2:42:0:7", hasSummary: true, summaryText: "All 183 TelegramEngine bindings are live and tested.", summaryFromLang: "en", hasTranslation: true, translationText: "183 bindings live and verified.", translationToLang: "en")
        case .messagesThread:
            return TelegramReadRecords.page(items: .list([msg1, msg2]), hasEarlier: true, nextCursor: "m:2:42:0:6:1795339200")
        case .messagesThreadInfo:
            return .record(["title": .string("Loom Engine"), "iconColor": .int(0x3d9df5), "iconFileId": .null, "creationDate": .int(1790000000), "authorId": .string("peer:0:9"), "unreadCount": .int(3), "isMarkedUnread": .bool(false), "isClosed": .bool(false), "isHidden": .bool(false), "maxIncomingReadId": .int(6), "maxOutgoingReadId": .int(7), "maxKnownMessageId": .int(9)])
        case .messagesTranscriptionLanguages:
            return .list([.string("en"), .string("es"), .string("de")])
        case .messagesTranslationAvailability:
            return TelegramReadRecords.translationAvailability(manualEnabled: true, autoEnabled: true, summaryEnabled: true, peerAutoTranslate: .bool(true), peerTranslationHidden: .bool(false))
        case .messagesUnseenCounters:
            return TelegramReadRecords.unseenCounters(unreadMentions: 2, unreadReactions: 3, unreadPollVotes: 1, firstMentionId: "message:2:42:0:7", firstReactionId: "message:2:42:0:6")
        case .messagesUnseenMentions:
            return TelegramReadRecords.page(items: .list([msg1]), hasEarlier: false)
        case .messagesUnseenReactions:
            return TelegramReadRecords.page(items: .list([msg2]), hasEarlier: false)
        case .messagesUnseenReplies:
            return TelegramReadRecords.page(items: .list([msg2]), hasEarlier: false)

        case .profileCommonChats:
            return .record(["peers": .list([designPeer, releasePeer]), "count": .int(2), "isLoading": .bool(false), "canLoadMore": .bool(false)])
        case .profileDismissedSuggestions:
            return .list([.string("AUTOARCHIVE_POPULAR")])
        case .profileFindChannel:
            return releasePeer
        case .profileInfo:
            return .record([
                "peer": designPeer, "bio": .string("Declarative Core Animation UI & TelegramEngine read APIs"),
                "memberCount": .int(1240), "adminCount": .int(8),
                "isVerified": .bool(true), "isPremium": .bool(true), "isScam": .bool(false), "isFake": .bool(false),
                "isSupport": .bool(false), "isBot": .bool(false), "isForum": .bool(true), "isCreator": .bool(true),
                "isAdmin": .bool(true), "isContact": .bool(true), "canViewStats": .bool(true), "canViewMembers": .bool(true),
                "isMuted": .bool(false), "autoTranslateEnabled": .bool(true), "translationHidden": .bool(false),
                "commonGroupCount": .int(2), "pinnedMessageId": .string("message:2:42:0:7"),
                "linkedDiscussionPeerId": .null, "personalChannelId": .string("peer:2:88"), "starGiftsCount": .int(2),
                "birthday": .null, "presence": onlinePresence,
                "storyStats": .record(["totalCount": .int(3), "unseenCount": .int(1), "hasUnseenCloseFriends": .bool(false), "hasLiveItems": .bool(false)]),
            ])
        case .profileNotificationSounds:
            return .record(["items": .list([.record(["file": sampleMedia])])])
        case .profilePeer:
            return designPeer
        case .profilePhotos:
            return .list([.record(["image": sampleMedia, "date": .int(1795000000)])])
        case .profilePresence:
            return onlinePresence
        case .profileResolveUsername:
            return .record(["status": .string("ready"), "peer": releasePeer])
        case .profileSavedMusicIds:
            return .list([.string("8801"), .string("8802")])
        case .profileSearchRemotePeers:
            return .record(["local": .list([designPeer]), "global": .list([releasePeer, botPeer])])
        case .profileSelf:
            return TelegramReadRecords.peer(id: "peer:0:1", kind: "user", title: "Demo Account", username: .string("demo_dev"))
        case .profileSupportId:
            return .string("peer:0:777000")
        case .profileTimeZones:
            return .record(["items": .list([
                .record(["id": .string("Asia/Dubai"), "title": .string("Dubai"), "utcOffset": .int(14400)]),
                .record(["id": .string("UTC"), "title": .string("UTC"), "utcOffset": .int(0)]),
                .record(["id": .string("America/New_York"), "title": .string("New York"), "utcOffset": .int(-18000)]),
            ])])
        case .profileUsernameAvailability:
            return .string("taken")
        case .profileValidateUsername:
            return .string("taken")

        case .reactionsAvailable:
            return .record(["items": .list([
                .record(["reaction": TelegramReadRecords.reaction(kind: "emoji", value: .string("🔥")), "title": .string("Fire"), "isEnabled": .bool(true), "isPremium": .bool(false), "icon": sampleMedia]),
                .record(["reaction": TelegramReadRecords.reaction(kind: "emoji", value: .string("❤️")), "title": .string("Heart"), "isEnabled": .bool(true), "isPremium": .bool(false), "icon": sampleMedia]),
                .record(["reaction": TelegramReadRecords.reaction(kind: "emoji", value: .string("⚡")), "title": .string("Zap"), "isEnabled": .bool(true), "isPremium": .bool(true), "icon": sampleMedia]),
            ])])
        case .reactionsMessageEffects:
            return .record(["items": .list([
                .record(["id": .string("5104841245755180586"), "emoji": .string("🔥"), "isPremium": .bool(false), "icon": sampleMedia, "sticker": sampleMedia, "animation": .null]),
                .record(["id": .string("5107584321108051014"), "emoji": .string("🎉"), "isPremium": .bool(true), "icon": sampleMedia, "sticker": sampleMedia, "animation": .null]),
            ])])
        case .reactionsSendAsChannels:
            return .list([releasePeer])

        case .savedMessagesMessages:
            let tag = arguments.string(0)
            let note1 = TelegramReadRecords.message(id: "message:0:1:0:81", peerId: "peer:0:1", text: tag == nil ? "⭐ Release checklist & benchmark targets" : "[\(tag!)] Filtered saved note", timestamp: 1795340000, isIncoming: false, isRead: true)
            let note2 = TelegramReadRecords.message(id: "message:0:1:0:82", peerId: "peer:0:1", text: "📌 Loom PieChart & LazyGrid notes", timestamp: 1795310000, isIncoming: false, isRead: true)
            return TelegramReadRecords.page(items: .list([note1, note2]), hasEarlier: true, nextCursor: "m:0:1:0:82:1795310000")
        case .savedMessagesTagCounts:
            return .list([
                .record(["reaction": TelegramReadRecords.reaction(kind: "emoji", value: .string("⭐")), "count": .int(14)]),
                .record(["reaction": TelegramReadRecords.reaction(kind: "emoji", value: .string("📌")), "count": .int(9)]),
                .record(["reaction": TelegramReadRecords.reaction(kind: "emoji", value: .string("💡")), "count": .int(6)]),
            ])
        case .savedMessagesTags:
            return .list([
                TelegramReadRecords.savedTag(reaction: TelegramReadRecords.reaction(kind: "emoji", value: .string("⭐")), title: "Important", count: 14),
                TelegramReadRecords.savedTag(reaction: TelegramReadRecords.reaction(kind: "emoji", value: .string("📌")), title: "Work", count: 9),
                TelegramReadRecords.savedTag(reaction: TelegramReadRecords.reaction(kind: "emoji", value: .string("💡")), title: "Ideas", count: 6),
            ])

        case .searchGifs:
            let hasCursor = arguments.string(1) != nil
            return .record(["items": .list([
                .record(["id": .string(hasCursor ? "gif:3" : "gif:1"), "type": .string("gif"), "title": .string(hasCursor ? "Happy Cat 3" : "Typing Cat"), "media": sampleMedia]),
                .record(["id": .string(hasCursor ? "gif:4" : "gif:2"), "type": .string("gif"), "title": .string(hasCursor ? "Rocket Cat 4" : "Ship It"), "media": sampleMedia]),
                .record(["id": .string(hasCursor ? "gif:5" : "gif:0"), "type": .string("gif"), "title": .string("Celebrating"), "media": sampleMedia]),
            ]), "nextCursor": hasCursor ? .null : .string("next-2")])

        case .starsBalance:
            return TelegramReadRecords.starsBalance(amount: "12850", nanos: 0, isPending: false, isLoading: false)
        case .starsTransactions:
            let direction = arguments.string(0) ?? "all"
            let hasCursor = arguments.string(1) != nil
            let count = arguments.integer(2) ?? 30
            let allTx: [(amount: Int, value: Value)] = [
                (500, TelegramReadRecords.starsTransaction(id: "stx:104", amount: 500, nanos: 0, timestamp: 1795340000, peer: averyPeer, peerKind: "peer", title: "Gift conversion · Plush Pepe", isPending: false, isGift: true)),
                (-250, TelegramReadRecords.starsTransaction(id: "stx:103", amount: -250, nanos: 0, timestamp: 1795300000, peer: samPeer, peerKind: "peer", title: "Sent Star Gift · Golden Crown", isPending: false, isGift: true)),
                (1000, TelegramReadRecords.starsTransaction(id: "stx:102", amount: 1000, nanos: 0, timestamp: 1795210000, peer: .null, peerKind: "fragment", title: "Fragment Top-up", isPending: false, isGift: false)),
                (-50, TelegramReadRecords.starsTransaction(id: "stx:101", amount: -50, nanos: 0, timestamp: 1795120000, peer: releasePeer, peerKind: "peer", title: "Paid Star Reaction", isPending: false, isGift: false)),
            ]
            let filtered = allTx.filter { item in
                if direction == "incoming" { return item.amount > 0 }
                if direction == "outgoing" { return item.amount < 0 }
                return true
            }.map(\.value)
            let page = hasCursor ? Array(filtered.dropFirst(2).prefix(count)) : Array(filtered.prefix(min(count, 2)))
            let hasMore = !hasCursor && filtered.count > page.count
            return .record([
                "items": .list(page),
                "nextCursor": hasMore ? .string("stx:p2") : .null,
                "hasMore": .bool(hasMore),
            ])

        case .statsCanView:
            return .record(["peerId": .string(arguments.peerId(0)?.string ?? "peer:2:42"), "canViewStats": .bool(true), "isChannel": .bool(true), "isGroup": .bool(true), "isAdmin": .bool(true), "isCreator": .bool(true)])
        case .statsChannel:
            return .record([
                "periodStart": .int(1794800000), "periodEnd": .int(1795400000),
                "followers": .record(["current": .double(48200), "previous": .double(46100)]),
                "viewsPerPost": .record(["current": .double(19400), "previous": .double(17800)]),
                "sharesPerPost": .record(["current": .double(640), "previous": .double(520)]),
                "reactionsPerPost": .record(["current": .double(1420), "previous": .double(1190)]),
                "viewsPerStory": .record(["current": .double(8200), "previous": .double(7600)]),
                "sharesPerStory": .record(["current": .double(120), "previous": .double(98)]),
                "reactionsPerStory": .record(["current": .double(340), "previous": .double(290)]),
                "enabledNotificationsValue": .double(31200), "enabledNotificationsTotal": .double(48200),
                "postInteractions": .list([
                    .record(["kind": .string("message"), "id": .string("message:2:88:0:1"), "views": .int(14200), "forwards": .int(310), "reactions": .int(920)]),
                    .record(["kind": .string("message"), "id": .string("message:2:88:0:2"), "views": .int(18900), "forwards": .int(540), "reactions": .int(1340)]),
                    .record(["kind": .string("message"), "id": .string("message:2:88:0:3"), "views": .int(16500), "forwards": .int(420), "reactions": .int(1110)]),
                    .record(["kind": .string("message"), "id": .string("message:2:88:0:4"), "views": .int(23800), "forwards": .int(790), "reactions": .int(1820)]),
                ]),
            ])
        case .statsGroup:
            return .record([
                "periodStart": .int(1794800000), "periodEnd": .int(1795400000),
                "members": .record(["current": .double(1240), "previous": .double(1185)]),
                "messages": .record(["current": .double(4820), "previous": .double(4110)]),
                "viewers": .record(["current": .double(890), "previous": .double(840)]),
                "posters": .record(["current": .double(164), "previous": .double(149)]),
                "topPosters": .list([
                    .record(["peerId": .string("peer:0:9"), "messageCount": .int(312), "averageChars": .int(84)]),
                    .record(["peerId": .string("peer:0:12"), "messageCount": .int(245), "averageChars": .int(71)]),
                    .record(["peerId": .string("peer:0:500"), "messageCount": .int(118), "averageChars": .int(55)]),
                ]),
                "topAdmins": .list([.record(["peerId": .string("peer:0:9"), "deletedCount": .int(4), "kickedCount": .int(1), "bannedCount": .int(0)])]),
                "topInviters": .list([.record(["peerId": .string("peer:0:12"), "inviteCount": .int(19)])]),
            ])
        case .statsMessage:
            return .record(["views": .int(23800), "forwards": .int(790), "reactions": .int(1820), "interactionsGraphDelta": .string("3600")])

        case .stickersArchivedPacks:
            return .list([.record(["pack": samplePack, "items": .list([.record(["id": .string("1"), "file": sampleMedia])])])])
        case .stickersCachedPack, .stickersLoadPack:
            return .record(["status": .string("ready"), "pack": samplePack, "items": .list([.record(["id": .string("1"), "file": sampleMedia])]), "installed": .bool(true)])
        case .stickersEmojiCategories:
            return .record(["groups": .list([
                .record(["id": .int(1), "title": .string("Love"), "kind": .string("generic"), "identifiers": .list([.string("❤️"), .string("🔥")])]),
                .record(["id": .int(2), "title": .string("Cats"), "kind": .string("generic"), "identifiers": .list([.string("😺"), .string("😻")])]),
                .record(["id": .int(3), "title": .string("Party"), "kind": .string("premium"), "identifiers": .list([.string("🎉"), .string("✨")])]),
            ])])
        case .stickersFeaturedPacks:
            return .list([
                .record(["pack": samplePack, "items": .list([.record(["id": .string("1"), "file": sampleMedia])]), "unread": .bool(true)]),
                .record(["pack": emojiPack, "items": .list([.record(["id": .string("2"), "file": sampleMedia])]), "unread": .bool(false)]),
            ])
        case .stickersGreeting:
            return .record(["file": sampleMedia, "emoji": .list([.string("👋")])])
        case .stickersInlineFiles, .stickersLocalInlineFiles:
            return .record(["5001": sampleMedia, "5002": sampleMedia])
        case .stickersInstalledItems:
            return .list([.record(["id": .string("1"), "file": sampleMedia]), .record(["id": .string("2"), "file": sampleMedia])])
        case .stickersIsGifSaved, .stickersIsSaved:
            return .bool(true)
        case .stickersMyPacks:
            return .list([.record(["pack": samplePack, "preview": .record(["id": .string("1"), "file": sampleMedia])])])
        case .stickersPacks:
            return .list([samplePack, emojiPack])
        case .stickersPeerEmojiPack:
            return .record(["pack": emojiPack, "items": .list([.record(["id": .string("2"), "file": sampleMedia])]), "canSetup": .bool(true)])
        case .stickersPeerPack:
            return .record(["pack": samplePack, "items": .list([.record(["id": .string("1"), "file": sampleMedia])]), "canSetup": .bool(true)])
        case .stickersRecent, .stickersSaved, .stickersSavedGifs:
            return .list([sampleMedia])
        case .stickersSearch, .stickersSearchEmoji:
            return .record(["items": .list([
                .record(["file": sampleMedia, "emoji": .list([.string("😺")])]),
                .record(["file": sampleMedia, "emoji": .list([.string("🔥")])]),
                .record(["file": sampleMedia, "emoji": .list([.string("🚀")])]),
                .record(["file": sampleMedia, "emoji": .list([.string("⭐")])]),
            ]), "isFinal": .bool(true)])
        case .stickersSearchEmojiKeywords:
            return .list([.record(["keyword": .string("cat"), "emoticons": .list([.string("😺"), .string("😻"), .string("🐱")])])])
        case .stickersSearchEmojiPacks, .stickersSearchPacks, .stickersSearchRemoteEmojiPacks, .stickersSearchRemotePacks:
            return .record(["packs": .list([.record(["pack": samplePack, "installed": .bool(true), "preview": .null])]), "items": .list([])])
        case .stickersSuggestPackName:
            return .string("ocean_birds_by_loom")
        case .stickersValidatePackName:
            return .string("available")

        case .storiesAllUploadProgress:
            return .record(["peer:0:9": .double(0.72)])
        case .storiesGet:
            return .record(["id": .int(arguments.integer(1) ?? 101), "timestamp": .int(1795380000), "expiresAt": .int(1795466400), "text": .string("Behind the scenes of Loom 120 Hz rendering"), "isPinned": .bool(true), "isPublic": .bool(true), "isExpired": .bool(false), "media": sampleMedia, "myReaction": TelegramReadRecords.reaction(kind: "emoji", value: .string("🔥"))])
        case .storiesLink:
            return .string("https://t.me/avery/s/101")
        case .storiesPeerActive:
            return .record(["peerId": .string(arguments.peerId(0)?.string ?? "peer:0:9"), "maxReadId": .int(100), "items": .list([
                .record(["id": .int(101), "timestamp": .int(1795380000), "expiresAt": .int(1795466400), "text": .string("Behind the scenes of Loom 120 Hz rendering"), "isPinned": .bool(true), "isPublic": .bool(true), "isExpired": .bool(false), "media": sampleMedia, "myReaction": TelegramReadRecords.reaction(kind: "emoji", value: .string("🔥"))]),
                .record(["id": .int(102), "timestamp": .int(1795385000), "expiresAt": .int(1795471400), "text": .string("Night theme parity check"), "isPinned": .bool(false), "isPublic": .bool(true), "isExpired": .bool(false), "media": sampleMedia, "myReaction": .null]),
            ])])
        case .storiesPeerArchive, .storiesPeerPinned:
            return .record(["items": .list([
                .record(["id": .int(95), "timestamp": .int(1794800000), "expiresAt": .int(1794886400), "text": .string("Pinned launch milestone"), "isPinned": .bool(true), "isPublic": .bool(true), "isExpired": .bool(false), "media": sampleMedia, "myReaction": .null]),
            ]), "totalCount": .int(1), "isLoading": .bool(false), "hasMore": .bool(false)])
        case .storiesPeerReady:
            return .bool(true)
        case .storiesPeerStats:
            return .record(["totalCount": .int(3), "unseenCount": .int(2), "hasUnseenCloseFriends": .bool(true), "hasLiveItems": .bool(false)])
        case .storiesPendingId:
            return .int(105)
        case .storiesPendingUploads:
            return .record(["7001": .double(0.72), "7002": .double(0.35)])
        case .storiesSendAsChannels:
            return .list([releasePeer])
        case .storiesSendAsPeers:
            return .list([.record(["peer": averyPeer, "subscriberCount": .null]), .record(["peer": releasePeer, "subscriberCount": .int(48200)])])
        case .storiesSubscriptions:
            return .record(["account": .null, "items": .list([
                .record(["peer": averyPeer, "hasUnseen": .bool(true), "hasLiveItems": .bool(false), "storyCount": .int(3), "unseenCount": .int(2), "lastTimestamp": .int(1795385000)]),
                .record(["peer": releasePeer, "hasUnseen": .bool(true), "hasLiveItems": .bool(true), "storyCount": .int(2), "unseenCount": .int(1), "lastTimestamp": .int(1795379000)]),
                .record(["peer": samPeer, "hasUnseen": .bool(false), "hasLiveItems": .bool(false), "storyCount": .int(1), "unseenCount": .int(0), "lastTimestamp": .int(1795360000)]),
            ])])
        case .storiesUploadEvents:
            return .record(["localId": .int(7001), "serverId": .int(105)])
        case .storiesUploadProgress:
            return .double(0.72)

        case .themesChatThemes, .themesList:
            return .list([
                .record(["id": .string("1"), "title": .string("Day Classic"), "slug": .string("day_classic"), "emoticon": .string("☀️"), "isDefault": .bool(true), "installCount": .int(540000), "file": .null, "settings": .null]),
                .record(["id": .string("2"), "title": .string("Night Accent"), "slug": .string("night_accent"), "emoticon": .string("🌙"), "isDefault": .bool(false), "installCount": .int(310000), "file": .null, "settings": .null]),
                .record(["id": .string("3"), "title": .string("Forest"), "slug": .string("forest"), "emoticon": .string("🌲"), "isDefault": .bool(false), "installCount": .int(120000), "file": .null, "settings": .null]),
            ])
        case .themesWallpapers:
            return .list([
                .record(["kind": .string("gradient"), "colors": .list([.int(0x7fa381), .int(0x336f55)])]),
                .record(["kind": .string("color"), "color": .int(0x1c2733)]),
            ])

        case .eventsOnNewMessage:
            return TelegramEventRecords.newMessage(seq: 1, timestamp: 1795346400, peerId: "peer:2:42", messageId: "message:2:42:0:7", message: msg1, threadId: .string("7"), isIncoming: true, isMention: true, isReply: false, hasMedia: true, coalescedCount: 1)
        case .eventsOnEdit:
            return TelegramEventRecords.edit(seq: 1, timestamp: 1795346500, peerId: "peer:2:42", messageId: "message:2:42:0:7", message: msg1, previousText: "Draft release notes", editedAt: 1795346500)
        case .eventsOnDelete:
            return TelegramEventRecords.delete(seq: 1, timestamp: 1795346600, peerId: "peer:2:42", messageIds: ["message:2:42:0:4"], isLocal: false)
        case .eventsOnReaction:
            return TelegramEventRecords.reaction(seq: 1, timestamp: 1795346700, peerId: "peer:2:42", messageId: "message:2:42:0:7", reactions: .list([fireReaction, starReaction]), added: .list([TelegramReadRecords.reaction(kind: "emoji", value: .string("🔥"))]), actorPeerId: "peer:0:9")
        case .eventsOnReadState:
            return TelegramEventRecords.readState(seq: 1, timestamp: 1795346800, peerId: "peer:2:42", maxIncomingReadId: 7, maxOutgoingReadId: 6, unreadCount: 0, isMarkedUnread: false)
        case .eventsOnTyping:
            return TelegramEventRecords.typing(seq: 1, timestamp: 1795346900, peerId: "peer:2:42", activities: [TelegramEventRecords.typingActivity(peerId: "peer:0:9", peer: averyPeer, activity: "typing")])
        case .eventsOnChatListChange:
            return TelegramEventRecords.chatListChange(seq: 1, timestamp: 1795347000, folder: arguments.string(0) ?? "root", changeKind: "updated", peerIds: ["peer:2:42", "peer:2:88"], unreadSummary: .record(["unreadMessages": .int(14), "unreadChats": .int(3), "totalUnreadMessages": .int(28), "totalUnreadChats": .int(6)]))
        case .eventsOnCall:
            return TelegramEventRecords.call(seq: 1, timestamp: 1795347100, peerId: "peer:0:9", callId: "call:901", state: "ringing", isIncoming: true, isVideo: true, isGroup: false)
        case .eventsOnStoryPosted:
            return TelegramEventRecords.storyPosted(seq: 1, timestamp: 1795347200, peerId: "peer:0:9", peer: averyPeer, storyId: 103, story: .record(["id": .int(103), "timestamp": .int(1795347200), "expiresAt": .int(1795433600), "text": .string("Live Round 3 event stream preview"), "isPinned": .bool(false), "isPublic": .bool(true), "isExpired": .bool(false), "media": sampleMedia, "myReaction": .null]), isCloseFriends: false, isPinned: false)

        case .analyticsMessageStats:
            let peerId = arguments.peerId(0)?.string ?? "peer:2:42"
            let samples = [
                TelegramAnalyticsSample(id: "message:2:42:0:7", peerId: peerId, authorId: "peer:0:9", authorTitle: "Avery Chen", text: "Shipped the Loom TelegramEngine release with analytics and events", timestamp: 1795342800, mediaKinds: ["photo"], hasLink: true),
                TelegramAnalyticsSample(id: "message:2:42:0:6", peerId: peerId, authorId: "peer:0:12", authorTitle: "Sam Patel", text: "Verified Loom PieChart and LazyGrid release performance", timestamp: 1795339200, mediaKinds: ["file"]),
                TelegramAnalyticsSample(id: "message:2:42:0:5", peerId: peerId, authorId: "peer:0:9", authorTitle: "Avery Chen", text: "Kickoff notes for Loom Swift engine checklist", timestamp: 1795252800),
            ]
            return TelegramMessageAnalyticsEngine.computeSync(peerId: peerId, samples: samples, from: arguments.int32(1).map(Int.init), to: arguments.int32(2).map(Int.init), maxMessages: arguments.integer(3) ?? 2000, topWordsLimit: arguments.integer(4) ?? 20)

        case .searchRanked:
            let query = arguments.string(0) ?? "loom"
            let docs = [
                TelegramSearchDocument(peerId: "peer:2:42", chatTitle: "Design Systems", messageId: "message:2:42:0:7", text: "Shipped the Loom TelegramEngine showcase with live read bindings.", timestamp: 1795342800, mediaKinds: ["photo"], messageValue: msg1),
                TelegramSearchDocument(peerId: "peer:2:42", chatTitle: "Design Systems", messageId: "message:2:42:0:6", text: "Verified 0 px diff on PieChart and LazyGrid in Day and Night themes.", timestamp: 1795339200, mediaKinds: ["file"], messageValue: msg2),
                TelegramSearchDocument(peerId: "peer:2:42", chatTitle: "Design Systems", messageId: "message:2:42:0:5", text: "Kickoff notes and cursor pagination checklist #loom #swift", timestamp: 1795252800, messageValue: msg3),
            ]
            return TelegramRankedSearchEngine.searchSync(query: query, documents: docs, count: arguments.integer(5) ?? 30)

        case .messagesContext:
            let peerId = arguments.peerId(0)?.string ?? "peer:2:42"
            let anchorId = arguments.messageId(1)?.string ?? "message:2:42:0:6"
            return TelegramPowerQueryRecords.messageContextWindow(
                peerId: peerId, anchorId: anchorId, anchor: msg2, before: [msg3], after: [msg1],
                hasEarlier: true, hasLater: false, earlierCursor: "m:2:42:0:5:1795252800", laterCursor: nil
            )

        case .messagesThreadTree:
            let peerId = arguments.peerId(0)?.string ?? "peer:2:42"
            let rootId = arguments.messageId(1)?.string ?? "message:2:42:0:7"
            let inputs = [
                TelegramThreadTreeBuilder.NodeInput(messageId: rootId, replyToMessageId: nil, timestamp: 1795342800, value: msg1),
                TelegramThreadTreeBuilder.NodeInput(messageId: "message:2:42:0:6", replyToMessageId: rootId, timestamp: 1795343200, value: msg2),
                TelegramThreadTreeBuilder.NodeInput(messageId: "message:2:42:0:5", replyToMessageId: "message:2:42:0:6", timestamp: 1795343600, value: msg3),
            ]
            return TelegramThreadTreeBuilder.build(peerId: peerId, rootMessageId: rootId, messages: inputs, maxDepth: arguments.integer(2) ?? 4, maxNodes: arguments.integer(3) ?? 100)

        case .messagesReactors:
            let messageId = arguments.messageId(0)?.string ?? "message:2:42:0:7"
            return TelegramPowerQueryRecords.reactorsPage(
                messageId: messageId, reaction: arguments.string(1), totalCount: 2,
                items: [
                    TelegramPowerQueryRecords.reactorItem(peer: averyPeer, reaction: TelegramReadRecords.reaction(kind: "emoji", value: .string("🔥")), timestamp: 1795342900, isMyReaction: true),
                    TelegramPowerQueryRecords.reactorItem(peer: samPeer, reaction: TelegramReadRecords.reaction(kind: "emoji", value: .string("⭐")), timestamp: 1795342960, isMyReaction: false),
                ],
                hasMore: false
            )

        case .messagesReadReceipts:
            let messageId = arguments.messageId(0)?.string ?? "message:2:42:0:7"
            return TelegramPowerQueryRecords.readReceipts(
                messageId: messageId, available: true, totalReadCount: 2, reactionCount: 8,
                receipts: [
                    .record(["peer": averyPeer, "readAt": .int(1795342900)]),
                    .record(["peer": samPeer, "readAt": .int(1795342950)]),
                ]
            )

        case .messagesLinkPreviews:
            let peerId = arguments.peerId(0)?.string ?? "peer:2:42"
            return TelegramPowerQueryRecords.linkPreviewPage(
                peerId: peerId,
                items: [
                    TelegramPowerQueryRecords.linkPreviewItem(
                        messageId: "message:2:42:0:7", timestamp: 1795342800,
                        url: "https://telegram.org/blog/loom", displayUrl: "telegram.org/blog/loom",
                        siteName: "Telegram Blog", title: "Loom Declarative UI Engine",
                        description: "120 Hz Core Animation UI and sandboxed plugins", type: "article",
                        hasImage: true, image: "photo:design_1", author: "Telegram"
                    ),
                ],
                hasEarlier: false
            )

        case .profileSimilarity:
            let peerId = arguments.peerId(0)?.string ?? "peer:2:42"
            return TelegramPowerQueryRecords.peerSimilarity(
                peerId: peerId, commonChats: [designPeer, releasePeer], commonChatCount: 2,
                similarPeers: [
                    .record(["peer": releasePeer, "reason": .string("similarChannel"), "subscriberCount": .int(48200), "score": .double(0.92)]),
                    .record(["peer": communityPeer, "reason": .string("commonMembers"), "subscriberCount": .int(3100), "score": .double(0.78)]),
                ]
            )

        case .profileUsernames:
            let peerId = arguments.peerId(0)?.string ?? "peer:2:42"
            return TelegramPowerQueryRecords.peerUsernames(
                peerId: peerId, primaryUsername: "design_loom",
                usernames: [
                    .record(["username": .string("design_loom"), "isActive": .bool(true), "isEditable": .bool(true), "isCollectible": .bool(false)]),
                    .record(["username": .string("loomui"), "isActive": .bool(true), "isEditable": .bool(false), "isCollectible": .bool(true)]),
                ]
            )

        case .profileCollectibleUsername:
            let username = arguments.string(0) ?? "loomui"
            return TelegramPowerQueryRecords.collectibleUsernameInfo(
                username: username, purchaseDate: 1750000000, currency: "USD", amount: "42000",
                cryptoCurrency: "TON", cryptoAmount: "75000000000", url: "https://fragment.com/username/\(username)"
            )

        case .chatsBoostsAndPremium:
            let peerId = arguments.peerId(0)?.string ?? "peer:2:42"
            return TelegramPowerQueryRecords.chatBoostsAndPremium(
                peerId: peerId, isPremium: true, boostLevel: 5, boosts: 24,
                currentLevelBoosts: 20, nextLevelBoosts: 30, boostedByMe: true,
                premiumAudiencePercent: 0.34, requiresPremiumToMessage: false
            )

        case .messagesTranslate:
            let messageId = arguments.messageId(0)?.string ?? "message:2:42:0:7"
            let toLang = arguments.string(1) ?? "en"
            let tone = arguments.string(2) ?? "neutral"
            return TelegramPowerQueryRecords.messageTranslation(
                messageId: messageId, toLang: toLang, tone: tone,
                originalText: "Shipped the Loom TelegramEngine showcase.",
                translatedText: "[\(toLang)/\(tone)] Shipped the Loom TelegramEngine showcase.",
                cached: false, available: true
            )

        case .messagesSummarize:
            let messageId = arguments.messageId(0)?.string ?? "message:2:42:0:7"
            return TelegramPowerQueryRecords.messageSummarizeResult(
                messageId: messageId, toLang: arguments.string(1),
                summaryText: "Loom TelegramEngine Round 3 adds events, confirmed writes, and power queries.",
                fromLang: "en", cached: true, available: true
            )

        case .messagesWindow:
            let peerId = arguments.peerId(0)?.string ?? "peer:2:42"
            return TelegramPowerQueryRecords.paginationWindowPage(
                peerId: peerId, anchorId: arguments.messageId(1)?.string ?? "message:2:42:0:7",
                items: [msg1, msg2, msg3], windowStart: 0, windowEnd: 3, totalKnown: 120,
                hasEarlier: true, hasLater: false,
                earlierCursor: "m:2:42:0:5:1795252800", laterCursor: nil
            )
        }
    }
}

struct TelegramMockMessage {
    let peerId: String
    let peerNamespace: Int32
    let peerIdValue: Int64
    let id: Int32
    let timestamp: Int32
    let isMuted: Bool
    let value: Value

    var cursor: TelegramReadMessageCursor {
        TelegramReadMessageCursor(
            messageId: TelegramReadMessageID(peer: TelegramReadPeerID(namespace: peerNamespace, id: peerIdValue), namespace: 0, id: id),
            timestamp: timestamp
        )
    }

    func isBefore(_ cursor: TelegramReadMessageCursor) -> Bool {
        if timestamp != cursor.timestamp { return timestamp < cursor.timestamp }
        if peerIdValue != cursor.messageId.peer.id { return peerIdValue < cursor.messageId.peer.id }
        return id < cursor.messageId.id
    }

    func withRead(_ isRead: Bool) -> TelegramMockMessage {
        guard case var .record(fields) = value else { return self }
        fields["isRead"] = .bool(isRead)
        return TelegramMockMessage(peerId: peerId, peerNamespace: peerNamespace, peerIdValue: peerIdValue, id: id,
                                   timestamp: timestamp, isMuted: isMuted, value: .record(fields))
    }
}

extension Value {
    func recordField(_ key: String) -> Value? {
        guard case let .record(fields) = self else { return nil }
        return fields[key]
    }
}

extension TelegramReadMockBackend {
    static let unreadFixture: [TelegramMockMessage] = {
        let senders: [(peer: String, namespace: Int32, id: Int64, title: String, kind: String, muted: Bool)] = [
            ("peer:2:42", 2, 42, "Design Systems", "group", false),
            ("peer:2:88", 2, 88, "Loom Releases", "channel", true),
            ("peer:0:9", 0, 9, "Avery Chen", "user", false),
        ]
        let author = TelegramReadRecords.peer(id: "peer:0:9", kind: "user", title: "Avery Chen", username: .string("avery"))
        var messages: [TelegramMockMessage] = []
        for index in 0..<45 {
            let sender = senders[index % senders.count]
            let id = Int32(1000 - index)
            let timestamp = Int32(1_795_392_000 - index * 600)
            let messageId = "message:\(sender.namespace):\(sender.id):0:\(id)"
            let value = TelegramReadRecords.message(
                id: .string(messageId), peerId: .string(sender.peer),
                author: sender.kind == "channel" ? .null : author,
                text: "Unread \(index + 1) in \(sender.title)",
                timestamp: Int(timestamp), isIncoming: true, isRead: false
            )
            messages.append(TelegramMockMessage(peerId: sender.peer, peerNamespace: sender.namespace, peerIdValue: sender.id,
                                                id: id, timestamp: timestamp, isMuted: sender.muted, value: value))
        }
        return messages
    }()

    static func messagePage(_ messages: [TelegramMockMessage], count: Int, cursor: TelegramReadMessageCursor?) -> Value {
        let remaining = cursor.map { cursor in messages.filter { $0.isBefore(cursor) } } ?? messages
        let page = Array(remaining.prefix(count))
        let hasMore = remaining.count > page.count
        let nextCursor = hasMore ? page.last?.cursor.string : nil
        return TelegramReadRecords.page(items: .list(page.map(\.value)), hasEarlier: hasMore, hasLater: cursor != nil, nextCursor: nextCursor)
    }

    static func unreadPage(count: Int, cursor: TelegramReadMessageCursor?, folder: String?, folderId: Int?, includeMuted: Bool) -> Value {
        if folder == "archive" || (folderId != nil && folderId != 2) {
            return TelegramReadRecords.page(items: .list([]), hasEarlier: false)
        }
        let visible = unreadFixture.filter { includeMuted || !$0.isMuted }
        return messagePage(visible, count: count, cursor: cursor)
    }

    static func offsetPage(_ items: [Value], count: Int, cursor: String?) -> Value {
        let offset = Int(TelegramReadOffsetCursor.offset(cursor) ?? 0)
        let start = min(offset, items.count)
        let page = Array(items.dropFirst(start).prefix(count))
        let end = start + page.count
        let hasMore = end < items.count
        return TelegramReadRecords.page(items: .list(page), hasEarlier: hasMore, hasLater: start > 0,
                                        nextCursor: hasMore ? TelegramReadOffsetCursor.token(end) : nil)
    }
}
