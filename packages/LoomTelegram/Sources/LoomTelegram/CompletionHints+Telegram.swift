import LoomCore

extension LoomCompletionHints {
    public static let telegram = LoomCompletionHints(
        libraryOrder: ["telegram", "store", "ui", "navigate", "account", "format", "text", "time", "motion", "p2d", "g3d", "audio"],
        stringChoices: [
            "telegram.chats.list": Choices(["root", "archive"], detail: "chat folder"),
            "telegram.chats.peers": Choices(["root", "archive"], detail: "chat folder"),
            "telegram.chats.unreadPeerIds": Choices(["root", "archive"], detail: "chat folder"),
            "telegram.stickers.packs": Choices(["stickers", "masks", "emoji"], detail: "sticker namespace"),
            "telegram.stickers.installedItems": Choices(["stickers", "masks", "emoji"], detail: "sticker namespace"),
            "telegram.stickers.archivedPacks": Choices(["stickers", "masks", "emoji"], detail: "sticker namespace"),
            "telegram.stickers.search": Choices(["installed", "remote", "all"], detail: "search scope")
        ],
        recordShapes: [
            RecordShape(equals: ["chatlistpage"], contains: ["enginechatlist"], shape: "{ items: [ChatRow], hasEarlier: bool, hasLater: bool, isLoading: bool, nextCursor: string? } — ChatRow: { id, peerId, peer, title, lastMessageTimestamp, unreadCount, isUnread, isMuted }"),
            RecordShape(equals: ["mediamessagepage"], shape: "{ items: [Message], hasEarlier: bool, hasLater: bool, nextCursor: string? }"),
            RecordShape(contains: ["enginemessage", "getmessagesresult", "searchmessagesresult"], shape: "{ id, peerId, author: Peer?, text, timestamp, isIncoming, media: [Media] }"),
            RecordShape(contains: ["enginecontactlist", "enginepeer", "foundpeer", "renderedpeer", "sendaspeer", "resolvepeerresult"], shape: "{ id, kind (user|bot|group|channel|community), title, username?, avatars: [Media] }"),
            RecordShape(contains: ["stickerpack", "foundstickersets", "itemcollectioninfo"], shape: "{ id, title, name, count } (items: { id, file: Media })"),
            RecordShape(contains: ["mediafile", "foundstickeritem"], shape: "{ kind, id, resourceId?, image?, mimeType?, representations: [{ resourceId, width, height }] }"),
            RecordShape(contains: ["enginestoryitem", "storysubscriptions"], shape: "{ id, timestamp, expiresAt, text, isPinned, isPublic, isExpired, media?, myReaction? }"),
            RecordShape(contains: ["stargift"], shape: "{ kind, id, title, media, slug?, number? }"),
            RecordShape(contains: ["telegramtheme"], shape: "{ id, title, slug, emoticon?, isDefault, installCount, file?, settings: { accentColor, outgoingAccentColor, messageColors, wallpaper } }"),
            RecordShape(contains: ["availablereactions", "reaction"], shape: "{ reaction: { kind (emoji|custom|stars), value }, title, isEnabled, isPremium, icon }")
        ]
    )
}
