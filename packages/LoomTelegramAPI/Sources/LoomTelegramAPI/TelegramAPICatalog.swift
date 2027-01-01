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
}

public enum TelegramAPICatalog {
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
    ]

    public static func record(named name: String) -> TelegramRecordSchema? {
        records.first { $0.name == name }
    }
}
