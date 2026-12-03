import Foundation
import LoomCore

public struct TelegramFieldSchema: Equatable, Encodable {
    public let name: String
    public let type: String
    public let optional: Bool
    public let summary: String

    public init(_ name: String, _ type: String, optional: Bool = false, _ summary: String) {
        self.name = name
        self.type = type
        self.optional = optional
        self.summary = summary
    }
}

public struct TelegramRecordSchema: Equatable, Encodable {
    public let name: String
    public let summary: String
    public let fields: [TelegramFieldSchema]

    public init(name: String, summary: String, fields: [TelegramFieldSchema]) {
        self.name = name
        self.summary = summary
        self.fields = fields
    }
}

public struct TelegramParameterMetadata: Equatable, Encodable {
    public let name: String
    public let type: String
    public let optional: Bool
    public let nullable: Bool
    public let summary: String

    public init(name: String, type: String, optional: Bool, nullable: Bool, summary: String) {
        self.name = name
        self.type = type
        self.optional = optional
        self.nullable = nullable
        self.summary = summary
    }
}

public struct TelegramFunctionMetadata: Equatable, Encodable {
    public let name: String
    public let kind: String
    public let permission: String
    public let delivery: String
    public let requiresConfirmation: Bool
    public let summary: String
    public let params: [TelegramParameterMetadata]
    public let returnType: String
    public let examples: [String]
    public let errorCodes: [String]
}

public struct TelegramErrorCodeMetadata: Equatable, Encodable {
    public let code: String
    public let retryable: Bool
    public let summary: String
}

public enum TelegramAPICatalog {
    public static let errorCodes: [TelegramErrorCodeMetadata] = TelegramAPIErrorCode.allCases.map {
        TelegramErrorCodeMetadata(code: $0.rawValue, retryable: $0.retryable, summary: $0.summary)
    }

    public static let records: [TelegramRecordSchema] = [
        TelegramRecordSchema(name: "Peer", summary: "Public identity of a user, bot, group, channel, or community.", fields: [
            .init("id", "PeerID", "Opaque peer identifier peer:<ns>:<id>."),
            .init("kind", "String", "user, bot, group, channel, or community."),
            .init("title", "String", "Display title or full name."),
            .init("username", "String", optional: true, "Primary public @username without @."),
            .init("initials", "String", optional: true, "Avatar initials when returned as a message author."),
            .init("avatars", "[ImageRepresentation]", "Profile photo representations."),
        ]),
        TelegramRecordSchema(name: "Message", summary: "Single chat message with reactions, reply metadata, and media.", fields: [
            .init("id", "MessageID", "Opaque message identifier message:<pns>:<pid>:<mns>:<mid>."),
            .init("peerId", "PeerID", "Owning chat peer ID."),
            .init("author", "Peer", optional: true, "Sender peer when available."),
            .init("text", "String", "Plain message text."),
            .init("timestamp", "Int", "Unix timestamp in seconds."),
            .init("isIncoming", "Bool", "True for incoming messages."),
            .init("isRead", "Bool", "True when read according to chat read state."),
            .init("isEdited", "Bool", "True if edited."),
            .init("editedAt", "Int", optional: true, "Unix timestamp of last edit."),
            .init("isPinned", "Bool", "True when message carries pinned tag."),
            .init("replyToMessageId", "MessageID", optional: true, "Replied-to message identifier."),
            .init("replyToAuthorId", "PeerID", optional: true, "Author peer ID of the replied-to message when visible."),
            .init("threadId", "Int64String", optional: true, "Forum topic or reply thread ID."),
            .init("replyCount", "Int", "Number of replies in thread."),
            .init("groupingKey", "Int64String", optional: true, "Album media group key."),
            .init("views", "Int", optional: true, "Channel post view count."),
            .init("forwards", "Int", optional: true, "Channel post forward count."),
            .init("reactions", "[ReactionCount]", "Reaction summary list."),
            .init("hasTranslation", "Bool", "True if cached translation exists."),
            .init("hasSummary", "Bool", "True if cached AI summary exists."),
            .init("entities", "[MessageEntity]", "Parsed text entities (url, textUrl, mention, textMention, hashtag, code, etc.; max 32)."),
            .init("webPage", "WebPage", optional: true, "Attached webpage preview metadata when loaded."),
            .init("media", "[Media]", "Attached media descriptors."),
        ]),
        TelegramRecordSchema(name: "MessageEntity", summary: "Typed text entity span within a message.", fields: [
            .init("kind", "String", "url, textUrl, mention, textMention, hashtag, botCommand, email, phone, code, pre, bold, italic, spoiler, or customEmoji."),
            .init("offset", "Int", "UTF-16 start offset in message text."),
            .init("length", "Int", "UTF-16 span length."),
            .init("url", "String", optional: true, "Target URL for textUrl entities."),
            .init("peerId", "PeerID", optional: true, "Mentioned peer ID for textMention entities."),
            .init("language", "String", optional: true, "Code fence language for pre entities."),
        ]),
        TelegramRecordSchema(name: "WebPage", summary: "Loaded webpage preview attached to a message.", fields: [
            .init("url", "String", "Canonical webpage URL."),
            .init("siteName", "String", optional: true, "Publisher site name."),
            .init("title", "String", optional: true, "Preview title."),
            .init("description", "String", optional: true, "Preview description."),
            .init("hasImage", "Bool", "True when preview carries a photo."),
        ]),
        TelegramRecordSchema(name: "StarsTransactionsPage", summary: "Paginated Telegram Stars transaction ledger page.", fields: [
            .init("items", "[StarsTransaction]", "Ledger entries ordered newest first."),
            .init("nextCursor", "Cursor", optional: true, "Cursor token for the next page."),
            .init("hasMore", "Bool", "True when older transactions are available."),
        ]),
        TelegramRecordSchema(name: "StarsTransaction", summary: "Single Telegram Stars ledger entry.", fields: [
            .init("id", "String", "Opaque transaction identifier."),
            .init("amount", "Int", "Signed whole Stars amount (positive incoming, negative outgoing)."),
            .init("nanos", "Int", "Fractional nanos component."),
            .init("timestamp", "Int", "Unix timestamp in seconds."),
            .init("peer", "Peer", optional: true, "Counterparty peer when visible."),
            .init("peerKind", "String", "peer, appStore, fragment, playMarket, premiumBot, ads, or unsupported."),
            .init("title", "String", optional: true, "Transaction description or product title."),
            .init("isPending", "Bool", "True when settlement is pending."),
            .init("isGift", "Bool", "True when transaction represents a Star Gift."),
        ]),
        TelegramRecordSchema(name: "Chat", summary: "Chat list row with unread counters and pagination cursor.", fields: [
            .init("id", "String", "Peer ID or thread ID."),
            .init("peerId", "PeerID", "Chat peer ID."),
            .init("peer", "Peer", "Peer metadata."),
            .init("title", "String", optional: true, "Forum topic or chat title."),
            .init("lastMessageTimestamp", "Int", optional: true, "Timestamp of top message."),
            .init("unreadCount", "Int", "Unread message count."),
            .init("isUnread", "Bool", "True if unread or marked unread."),
            .init("isMuted", "Bool", "True if notifications are muted."),
            .init("isPinned", "Bool", "True if pinned in list."),
            .init("isForum", "Bool", "True if forum supergroup."),
            .init("unreadMentionCount", "Int", "Unseen personal mentions."),
            .init("unreadReactionCount", "Int", "Unseen reactions to user."),
            .init("unreadPollVoteCount", "Int", "Unseen poll votes."),
            .init("cursor", "ChatCursor", optional: true, "Cursor token for pagination."),
        ]),
        TelegramRecordSchema(name: "NewMessageEvent", summary: "Event emitted when a matching message arrives.", fields: [
            .init("kind", "String", "Constant \"newMessage\"."),
            .init("seq", "Int", "Per-subscriber monotonic sequence number."),
            .init("timestamp", "Int", "Event Unix timestamp."),
            .init("peerId", "PeerID", "Chat peer ID."),
            .init("messageId", "MessageID", "New message ID."),
            .init("message", "Message", "Message payload."),
            .init("threadId", "Int64String", optional: true, "Thread or topic ID."),
            .init("isIncoming", "Bool", "True for incoming messages."),
            .init("isMention", "Bool", "True if message mentions current user."),
            .init("isReply", "Bool", "True if message replies to another message."),
            .init("hasMedia", "Bool", "True if message contains media."),
            .init("coalescedCount", "Int", "Count of burst events merged into this emission."),
        ]),
        TelegramRecordSchema(name: "EditEvent", summary: "Event emitted when a visible message is edited.", fields: [
            .init("kind", "String", "Constant \"edit\"."),
            .init("seq", "Int", "Per-subscriber monotonic sequence number."),
            .init("timestamp", "Int", "Event Unix timestamp."),
            .init("peerId", "PeerID", "Chat peer ID."),
            .init("messageId", "MessageID", "Edited message ID."),
            .init("message", "Message", "Updated message record."),
            .init("previousText", "String", optional: true, "Previous text when cached."),
            .init("editedAt", "Int", "Server edit timestamp."),
            .init("coalescedCount", "Int", "Merged event count."),
        ]),
        TelegramRecordSchema(name: "DeleteEvent", summary: "Event emitted when visible messages are deleted.", fields: [
            .init("kind", "String", "Constant \"delete\"."),
            .init("seq", "Int", "Per-subscriber monotonic sequence number."),
            .init("timestamp", "Int", "Event Unix timestamp."),
            .init("peerId", "PeerID", "Chat peer ID."),
            .init("messageIds", "[MessageID]", "Deleted message IDs (coalesced up to 200)."),
            .init("isLocal", "Bool", "True when deleted locally."),
            .init("coalescedCount", "Int", "Merged event count."),
        ]),
        TelegramRecordSchema(name: "ReactionEvent", summary: "Event emitted when reactions on a message change.", fields: [
            .init("kind", "String", "Constant \"reaction\"."),
            .init("seq", "Int", "Per-subscriber monotonic sequence number."),
            .init("timestamp", "Int", "Event Unix timestamp."),
            .init("peerId", "PeerID", "Chat peer ID."),
            .init("messageId", "MessageID", "Target message ID."),
            .init("reactions", "[ReactionCount]", "Updated reaction counts."),
            .init("added", "[Reaction]", "Newly added reactions."),
            .init("removed", "[Reaction]", "Removed reactions."),
            .init("actorPeerId", "PeerID", optional: true, "Reactor peer when visible."),
            .init("coalescedCount", "Int", "Merged event count."),
        ]),
        TelegramRecordSchema(name: "ReadStateEvent", summary: "Event emitted when chat read watermarks or unread counters change.", fields: [
            .init("kind", "String", "Constant \"readState\"."),
            .init("seq", "Int", "Per-subscriber monotonic sequence number."),
            .init("timestamp", "Int", "Event Unix timestamp."),
            .init("peerId", "PeerID", "Chat peer ID."),
            .init("maxIncomingReadId", "Int", "Highest read incoming message ID."),
            .init("maxOutgoingReadId", "Int", "Highest read outgoing message ID."),
            .init("unreadCount", "Int", "Current unread message count."),
            .init("isMarkedUnread", "Bool", "Manual unread mark state."),
            .init("coalescedCount", "Int", "Merged event count."),
        ]),
        TelegramRecordSchema(name: "TypingEvent", summary: "Event emitted when participants start or stop typing/recording.", fields: [
            .init("kind", "String", "Constant \"typing\"."),
            .init("seq", "Int", "Per-subscriber monotonic sequence number."),
            .init("timestamp", "Int", "Event Unix timestamp."),
            .init("peerId", "PeerID", "Chat peer ID."),
            .init("activities", "[TypingActivity]", "Active typing/uploading states."),
            .init("activeCount", "Int", "Number of active participants."),
            .init("coalescedCount", "Int", "Merged event count."),
        ]),
        TelegramRecordSchema(name: "ChatListChangeEvent", summary: "Event emitted when chat list order, membership, or badges change.", fields: [
            .init("kind", "String", "Constant \"chatListChange\"."),
            .init("seq", "Int", "Per-subscriber monotonic sequence number."),
            .init("timestamp", "Int", "Event Unix timestamp."),
            .init("folder", "String", "root or archive."),
            .init("changeKind", "String", "inserted, updated, removed, or reordered."),
            .init("peerIds", "[PeerID]", "Affected visible chat peer IDs."),
            .init("unreadSummary", "UnreadSummary", optional: true, "Global unread summary when no chats are hidden."),
            .init("coalescedCount", "Int", "Merged event count."),
        ]),
        TelegramRecordSchema(name: "CallEvent", summary: "Event emitted on call state transitions.", fields: [
            .init("kind", "String", "Constant \"call\"."),
            .init("seq", "Int", "Per-subscriber monotonic sequence number."),
            .init("timestamp", "Int", "Event Unix timestamp."),
            .init("peerId", "PeerID", "Peer or group call chat ID."),
            .init("callId", "String", "Opaque call identifier."),
            .init("state", "String", "ringing, active, ended, missed, busy, or declined."),
            .init("isIncoming", "Bool", "True if incoming."),
            .init("isVideo", "Bool", "True for video calls."),
            .init("isGroup", "Bool", "True for group calls/streams."),
            .init("duration", "Int", optional: true, "Call duration in seconds."),
            .init("participantCount", "Int", optional: true, "Active group call participants."),
            .init("coalescedCount", "Int", "Merged event count."),
        ]),
        TelegramRecordSchema(name: "StoryPostedEvent", summary: "Event emitted when a visible peer posts a story.", fields: [
            .init("kind", "String", "Constant \"storyPosted\"."),
            .init("seq", "Int", "Per-subscriber monotonic sequence number."),
            .init("timestamp", "Int", "Event Unix timestamp."),
            .init("peerId", "PeerID", "Author peer ID."),
            .init("peer", "Peer", optional: true, "Author peer metadata."),
            .init("storyId", "Int", "Story numeric ID."),
            .init("story", "Story", "Story payload."),
            .init("isCloseFriends", "Bool", "True for close-friends story."),
            .init("isPinned", "Bool", "True if pinned."),
            .init("coalescedCount", "Int", "Merged event count."),
        ]),
        TelegramRecordSchema(name: "WriteResult", summary: "Outcome of an app-confirmed write or undo operation.", fields: [
            .init("ok", "Bool", "True if confirmed and executed."),
            .init("operation", "String", "Fully-qualified write function name."),
            .init("status", "String", "executed, cancelled, or undone."),
            .init("confirmed", "Bool", "True only after explicit user confirmation on app sheet."),
            .init("errorCode", "ErrorCode", optional: true, "Error code when cancelled."),
            .init("journalId", "String", "Write journal entry ID."),
            .init("undoable", "Bool", "True if operation supports undo."),
            .init("undoToken", "String", optional: true, "Single-use token for telegram.write.undo."),
            .init("result", "Value", optional: true, "Operation-specific payload (e.g. sent messageId)."),
        ]),
        TelegramRecordSchema(name: "MessageAnalytics", summary: "Off-main computed message statistics with bounded scan caps.", fields: [
            .init("peerId", "PeerID", "Analyzed chat peer ID."),
            .init("scannedCount", "Int", "Messages included in computation."),
            .init("truncated", "Bool", "True when cap was reached."),
            .init("fromTimestamp", "Int", optional: true, "Oldest scanned message timestamp."),
            .init("toTimestamp", "Int", optional: true, "Newest scanned message timestamp."),
            .init("countsByDay", "[{date, count}]", "UTC day histogram."),
            .init("countsByHour", "[{hour, count}]", "24-bucket hourly activity histogram."),
            .init("countsBySender", "[{peerId, title, count, share}]", "Per-sender counts and shares."),
            .init("topWords", "[{word, count}]", "Top non-stopword frequencies."),
            .init("mediaBreakdown", "MediaBreakdown", "Counts by media kind."),
            .init("totalWords", "Int", "Total token count."),
            .init("avgCharsPerMessage", "Double", "Mean character length."),
            .init("computeMs", "Double", "Off-main compute duration in milliseconds."),
        ]),
        TelegramRecordSchema(name: "RankedSearchPage", summary: "Cross-chat full-text ranked search results.", fields: [
            .init("query", "String", "Submitted query string."),
            .init("items", "[RankedSearchHit]", "Hits ordered by BM25 + recency relevance score."),
            .init("totalScanned", "Int", optional: true, "Scanned candidate count (omitted when hidden chats exist)."),
            .init("truncated", "Bool", "True if scan cap reached."),
            .init("nextCursor", "String", optional: true, "Cursor for next ranked page."),
        ]),
        TelegramRecordSchema(name: "MessageContextWindow", summary: "Exact n-before and n-after messages around an anchor message.", fields: [
            .init("peerId", "PeerID", "Chat peer ID."),
            .init("anchorId", "MessageID", "Anchor message ID."),
            .init("anchor", "Message", optional: true, "Anchor message record."),
            .init("before", "[Message]", "Up to before messages older than anchor."),
            .init("after", "[Message]", "Up to after messages newer than anchor."),
            .init("hasEarlier", "Bool", "True if older history exists."),
            .init("hasLater", "Bool", "True if newer history exists."),
            .init("earlierCursor", "MessageCursor", optional: true, "Cursor to page earlier."),
            .init("laterCursor", "MessageCursor", optional: true, "Cursor to page later."),
        ]),
        TelegramRecordSchema(name: "ThreadTree", summary: "Depth- and node-capped reply tree rooted at a message.", fields: [
            .init("peerId", "PeerID", "Chat peer ID."),
            .init("rootMessageId", "MessageID", "Root message ID."),
            .init("root", "Message", optional: true, "Root message record."),
            .init("totalNodes", "Int", "Total nodes returned."),
            .init("maxDepthReached", "Int", "Deepest reply depth reached."),
            .init("truncated", "Bool", "True if depth or node cap truncated the tree."),
            .init("nodes", "[ThreadTreeNode]", "BFS-ordered tree nodes with parentId, depth, and childIds."),
        ]),
        TelegramRecordSchema(name: "MessageReactorsPage", summary: "Users who reacted to a message.", fields: [
            .init("messageId", "MessageID", "Target message ID."),
            .init("reaction", "String", optional: true, "Filtered reaction key or nil for all."),
            .init("totalCount", "Int", "Total reactor count."),
            .init("items", "[ReactorItem]", "List of {peer, reaction, timestamp, isMyReaction, isPaidStars}."),
            .init("hasMore", "Bool", "True if additional pages exist."),
            .init("nextCursor", "String", optional: true, "Cursor for next reactor page."),
        ]),
        TelegramRecordSchema(name: "ReadReceipts", summary: "Per-peer read timestamps for a message where available.", fields: [
            .init("messageId", "MessageID", "Target message ID."),
            .init("available", "Bool", "False when server does not expose read receipts for this chat/message."),
            .init("totalReadCount", "Int", "Count of read peers returned."),
            .init("reactionCount", "Int", "Reaction count reported alongside read stats."),
            .init("receipts", "[{peer, readAt}]", "Peers and Unix read timestamps."),
        ]),
        TelegramRecordSchema(name: "LinkPreviewPage", summary: "Extracted webpage link previews from chat messages.", fields: [
            .init("peerId", "PeerID", "Chat peer ID."),
            .init("items", "[LinkPreviewItem]", "Link preview metadata records."),
            .init("hasEarlier", "Bool", "True if earlier previews exist."),
            .init("nextCursor", "MessageCursor", optional: true, "Pagination cursor."),
        ]),
        TelegramRecordSchema(name: "PeerSimilarity", summary: "Common chats and public similar channel/peer recommendations.", fields: [
            .init("peerId", "PeerID", "Target peer ID."),
            .init("commonChats", "[Peer]", "Shared visible groups."),
            .init("commonChatCount", "Int", optional: true, "Common group count."),
            .init("similarPeers", "[{peer, reason, subscriberCount, score}]", "Similar public channels or peers."),
        ]),
        TelegramRecordSchema(name: "PeerUsernames", summary: "Public active and collectible usernames of a peer (no phone numbers).", fields: [
            .init("peerId", "PeerID", "Peer ID."),
            .init("primaryUsername", "String", optional: true, "Primary username."),
            .init("usernames", "[{username, isActive, isEditable, isCollectible}]", "All public usernames."),
        ]),
        TelegramRecordSchema(name: "CollectibleUsernameInfo", summary: "Public Fragment collectible username acquisition metadata.", fields: [
            .init("username", "String", "Collectible username."),
            .init("purchaseDate", "Int", "Unix purchase timestamp."),
            .init("currency", "String", "Fiat currency code."),
            .init("amount", "String", "Fiat amount in minor units."),
            .init("cryptoCurrency", "String", "Crypto symbol (e.g. TON)."),
            .init("cryptoAmount", "String", "Crypto amount in minor units."),
            .init("url", "String", "Fragment listing URL."),
        ]),
        TelegramRecordSchema(name: "ChatBoostAndPremiumStatus", summary: "Public boost level, boost progress, and premium status of a chat or peer.", fields: [
            .init("peerId", "PeerID", "Chat or user peer ID."),
            .init("isPremium", "Bool", "True if user/chat has Telegram Premium or boosts."),
            .init("boostLevel", "Int", "Current public boost level."),
            .init("boosts", "Int", "Active boost count."),
            .init("currentLevelBoosts", "Int", "Threshold for current level."),
            .init("nextLevelBoosts", "Int", optional: true, "Threshold for next level."),
            .init("boostedByMe", "Bool", "True if current account boosted this chat."),
            .init("premiumAudiencePercent", "Double", optional: true, "Public premium audience fraction when available."),
            .init("requiresPremiumToMessage", "Bool", "True if messaging requires Premium."),
        ]),
        TelegramRecordSchema(name: "MessageTranslation", summary: "Result from the TelegramEngine message translation hook.", fields: [
            .init("messageId", "MessageID", "Target message ID."),
            .init("toLang", "String", "Target BCP-47 language code."),
            .init("tone", "String", "neutral, formal, or casual."),
            .init("originalText", "String", "Original message text."),
            .init("translatedText", "String", optional: true, "Translated text when available."),
            .init("cached", "Bool", "True if satisfied from cached attribute."),
            .init("available", "Bool", "True if translation succeeded."),
        ]),
        TelegramRecordSchema(name: "MessageSummaryResult", summary: "Result from the TelegramEngine message summarization hook.", fields: [
            .init("messageId", "MessageID", "Target message ID."),
            .init("toLang", "String", optional: true, "Requested target language."),
            .init("summaryText", "String", optional: true, "Generated summary text."),
            .init("fromLang", "String", optional: true, "Detected source language."),
            .init("cached", "Bool", "True if satisfied from cached attribute."),
            .init("available", "Bool", "True if summarization succeeded."),
        ]),
        TelegramRecordSchema(name: "PaginationWindowPage", summary: "Bounded sliding pagination window over a chat history.", fields: [
            .init("peerId", "PeerID", "Chat peer ID."),
            .init("anchorId", "MessageID", optional: true, "Current anchor message ID."),
            .init("items", "[Message]", "Messages inside current sliding window."),
            .init("windowStart", "Int", "Zero-based start offset of window."),
            .init("windowEnd", "Int", "Exclusive end offset of window."),
            .init("totalKnown", "Int", "Known total messages in backing history."),
            .init("hasEarlier", "Bool", "True if older messages exist."),
            .init("hasLater", "Bool", "True if newer messages exist."),
            .init("earlierCursor", "MessageCursor", optional: true, "Cursor for older page."),
            .init("laterCursor", "MessageCursor", optional: true, "Cursor for newer page."),
        ]),
        TelegramRecordSchema(name: "ErrorRecord", summary: "Structured error value passed to catch blocks on async failure.", fields: [
            .init("ok", "Bool", "Always false."),
            .init("code", "ErrorCode", "Stable machine-readable TelegramAPIErrorCode."),
            .init("message", "String", "Human-readable diagnostic message."),
            .init("retryable", "Bool", "True if retrying later may succeed."),
            .init("operation", "String", optional: true, "Function name that failed."),
            .init("details", "Record", optional: true, "Optional structured context."),
        ]),
    ]

    public static let functions: [TelegramFunctionMetadata] = {
        var list: [TelegramFunctionMetadata] = []
        list.reserveCapacity(TelegramReadSource.allCases.count + TelegramWriteOperation.allCases.count)
        for source in TelegramReadSource.allCases {
            let isEvent = TelegramEventKind(source: source) != nil
            let ret = returnType(for: source)
            let params = source.parameters.map { p in
                TelegramParameterMetadata(
                    name: p.name,
                    type: parameterTypeName(p.kind),
                    optional: p.omittable,
                    nullable: p.nullable,
                    summary: parameterSummary(p)
                )
            }
            let errors: [String] = isEvent
                ? [TelegramAPIErrorCode.permissionDenied, .invalidArguments, .hiddenPeer, .secretChatForbidden, .privateSpaceSuspended, .rateLimited, .budgetExceeded, .memoryCapExceeded].map(\.rawValue)
                : [TelegramAPIErrorCode.permissionDenied, .invalidArguments, .hiddenPeer, .secretChatForbidden, .privateSpaceSuspended, .rateLimited, .budgetExceeded, .memoryCapExceeded, .featureUnavailable, .notFound].map(\.rawValue)
            list.append(TelegramFunctionMetadata(
                name: source.rawValue,
                kind: "source",
                permission: source.permission.rawValue,
                delivery: isEvent ? "event" : source.delivery.rawValue,
                requiresConfirmation: false,
                summary: source.summary,
                params: params,
                returnType: ret,
                examples: [exampleSnippet(source)],
                errorCodes: errors
            ))
        }
        for op in TelegramWriteOperation.allCases {
            let params = op.parameters.map { p in
                TelegramParameterMetadata(
                    name: p.name,
                    type: parameterTypeName(p.kind),
                    optional: p.omittable,
                    nullable: p.nullable,
                    summary: parameterSummary(p)
                )
            }
            var errors: [TelegramAPIErrorCode] = [
                .permissionDenied, .invalidArguments, .hiddenPeer, .secretChatForbidden,
                .privateSpaceSuspended, .rateLimited, .confirmationRequired,
                .confirmationCancelled, .confirmationUnavailable, .confirmationExpired, .backendFailed
            ]
            if op.requiresAdmin { errors.append(.adminRequired) }
            if op == .undo { errors.append(.undoUnavailable) }
            list.append(TelegramFunctionMetadata(
                name: op.rawValue,
                kind: "async",
                permission: op.permission.rawValue,
                delivery: "write",
                requiresConfirmation: true,
                summary: op.summary,
                params: params,
                returnType: "WriteResult",
                examples: [op.example],
                errorCodes: errors.map(\.rawValue)
            ))
        }
        return list.sorted { $0.name < $1.name }
    }()

    public static func function(named name: String) -> TelegramFunctionMetadata? {
        functions.first { $0.name == name }
    }

    public static func record(named name: String) -> TelegramRecordSchema? {
        records.first { $0.name == name }
    }

    public static func search(_ query: String) -> [TelegramFunctionMetadata] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return functions }
        return functions.filter {
            $0.name.lowercased().contains(needle) || $0.summary.lowercased().contains(needle) || $0.returnType.lowercased().contains(needle)
        }
    }

    public static func exportJSON() throws -> Data {
        struct ExportPayload: Encodable {
            let version: Int
            let functionCount: Int
            let records: [TelegramRecordSchema]
            let errorCodes: [TelegramErrorCodeMetadata]
            let functions: [TelegramFunctionMetadata]
        }
        let payload = ExportPayload(
            version: 3,
            functionCount: functions.count,
            records: records,
            errorCodes: errorCodes,
            functions: functions
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(payload)
    }

    private static func returnType(for source: TelegramReadSource) -> String {
        let parts = source.summary.split(separator: ".", omittingEmptySubsequences: true)
        if parts.count >= 2 {
            return parts[1].trimmingCharacters(in: .whitespaces)
        }
        return "Value"
    }

    private static func parameterTypeName(_ kind: TelegramReadParameter.Kind) -> String {
        switch kind {
        case .string: return "String"
        case .bool: return "Bool"
        case .integer: return "Int"
        case .count: return "Int(1...200)"
        case .offset: return "Int(0...100000)"
        case .int32: return "Int32"
        case .int64: return "Int64String"
        case .peerId: return "PeerID"
        case .messageId: return "MessageID"
        case .mediaId: return "MediaID"
        case .chatFolder: return "ChatFolder(\"root\"|\"archive\")"
        case .stickerNamespace, .packNamespace: return "PackNamespace(\"stickers\"|\"masks\"|\"emoji\")"
        case .packName: return "PackShortName"
        case .stickerScope: return "StickerScope"
        case .dayDate: return "DayDate(YYYY-MM-DD)"
        case .tzOffset: return "Int(-43200...50400)"
        case .cursor: return "Cursor"
        case .messageCursor: return "MessageCursor"
        case .chatCursor: return "ChatCursor"
        case .mediaFilter: return "MediaFilter"
        case .searchFilter: return "SearchFilter"
        case .searchScope: return "SearchScope"
        case .chatFilter: return "ChatFilter"
        case .memberFilter: return "MemberFilter"
        case .callScope: return "CallScope(\"all\"|\"missed\")"
        case .emojiCategoryKind: return "EmojiCategoryKind"
        case .giftFilter: return "GiftFilter"
        case .giftSort: return "GiftSort(\"date\"|\"value\")"
        case .reactionKey: return "ReactionKey"
        case .messageLink: return "MessageLink"
        case .eventFilter: return "EventFilter"
        case .callEventScope: return "CallEventScope"
        case .translationTone: return "TranslationTone(\"neutral\"|\"formal\"|\"casual\")"
        case .windowDirection: return "WindowDirection(\"around\"|\"earlier\"|\"later\")"
        case .starsDirection: return "StarsDirection(\"all\"|\"incoming\"|\"outgoing\")"
        case .starsCount: return "Int(1...50)"
        case .writeText: return "String(1...4096)"
        case .draftText: return "String(0...4096)"
        case .pollQuestion: return "String(1...255)"
        case .pollOptions: return "[String](2...10)"
        case .scheduleTimestamp: return "UnixTimestamp"
        case .muteDuration: return "Int(0|60...31536000)"
        case .analyticsMaxMessages: return "Int(1...5000)"
        case .topWordsLimit: return "Int(1...50)"
        case .contextWindow: return "Int(0...50)"
        case .threadDepth: return "Int(1...8)"
        case .strings: return "[String]"
        case .int64s: return "[Int64String]"
        case .peerIds: return "[PeerID]"
        case .messageIds: return "[MessageID]"
        case .nonemptyMessageIds: return "[MessageID](1...200)"
        }
    }

    private static func parameterSummary(_ param: TelegramReadParameter) -> String {
        let qualifier = param.omittable ? "Optional" : "Required"
        let nullNote = param.nullable ? ", nullable" : ""
        return "\(qualifier)\(nullNote) \(parameterTypeName(param.kind)) parameter '\(param.name)'."
    }

    private static func exampleSnippet(_ source: TelegramReadSource) -> String {
        let args = source.parameters.filter { !$0.omittable }.map { param -> String in
            let sample: String
            switch param.kind {
            case .peerId: sample = "\"peer:2:42\""
            case .messageId: sample = "\"message:2:42:0:7\""
            case .mediaId: sample = "\"media:0:501\""
            case .dayDate: sample = "\"2026-11-23\""
            case .messageLink: sample = "\"https://t.me/design_loom/7\""
            case .reactionKey: sample = "\"🔥\""
            case .packName: sample = "\"BirdsPack\""
            case .packNamespace, .stickerNamespace: sample = "\"stickers\""
            case .chatFolder: sample = "\"root\""
            case .bool: sample = "false"
            case .int64: sample = "\"99\""
            case .int32, .integer, .count, .starsCount, .offset, .tzOffset, .analyticsMaxMessages, .topWordsLimit, .contextWindow, .threadDepth, .scheduleTimestamp, .muteDuration:
                sample = "20"
            case .strings: sample = "[\"example\"]"
            case .int64s: sample = "[\"501\"]"
            case .peerIds: sample = "[\"peer:2:42\"]"
            case .messageIds, .nonemptyMessageIds: sample = "[\"message:2:42:0:7\"]"
            case .pollOptions: sample = "[\"Yes\", \"No\"]"
            default: sample = "\"example\""
            }
            return "\(param.name): \(sample)"
        }.joined(separator: ", ")
        return "state data = nil from \(source.rawValue)(\(args))"
    }
}
