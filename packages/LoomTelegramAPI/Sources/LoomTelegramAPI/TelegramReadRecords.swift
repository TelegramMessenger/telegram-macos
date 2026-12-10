import LoomCore

public enum TelegramReadRecords {
    public static func peer(id: Value, kind: String, title: String, username: Value = .null, avatars: Value = .list([])) -> Value {
        .record(["id": id, "kind": .string(kind), "title": .string(title), "username": username, "avatars": avatars])
    }

    public static func messageEntity(
        kind: String, offset: Int, length: Int, url: String? = nil, peerId: Value = .null, language: String? = nil
    ) -> Value {
        .record([
            "kind": .string(kind),
            "offset": .int(offset),
            "length": .int(length),
            "url": url.map(Value.string) ?? .null,
            "peerId": peerId,
            "language": language.map(Value.string) ?? .null,
        ])
    }

    public static func webPage(
        url: String, siteName: String? = nil, title: String? = nil,
        description: String? = nil, hasImage: Bool = false, image: String? = nil
    ) -> Value {
        .record([
            "url": .string(url),
            "siteName": siteName.map(Value.string) ?? .null,
            "title": title.map(Value.string) ?? .null,
            "description": description.map(Value.string) ?? .null,
            "hasImage": .bool(hasImage || image != nil),
            "image": image.map(Value.string) ?? .null,
        ])
    }

    public static func message(
        id: Value, peerId: Value, author: Value = .null, text: String, timestamp: Int,
        isIncoming: Bool, media: Value = .list([]),
        isRead: Bool = false, isEdited: Bool = false, editedAt: Int? = nil, isPinned: Bool = false,
        replyToMessageId: Value = .null, threadId: Value = .null, replyCount: Int = 0,
        groupingKey: Value = .null, views: Int? = nil, forwards: Int? = nil,
        reactions: Value = .list([]), hasTranslation: Bool = false, hasSummary: Bool = false,
        entities: Value = .list([]), webPage: Value = .null, replyToAuthorId: Value = .null
    ) -> Value {
        .record([
            "id": id,
            "peerId": peerId,
            "author": author,
            "text": .string(text),
            "timestamp": .int(timestamp),
            "isIncoming": .bool(isIncoming),
            "isRead": .bool(isRead),
            "isEdited": .bool(isEdited),
            "editedAt": editedAt.map(Value.int) ?? .null,
            "isPinned": .bool(isPinned),
            "replyToMessageId": replyToMessageId,
            "replyToAuthorId": replyToAuthorId,
            "threadId": threadId,
            "replyCount": .int(replyCount),
            "groupingKey": groupingKey,
            "views": views.map(Value.int) ?? .null,
            "forwards": forwards.map(Value.int) ?? .null,
            "reactions": reactions,
            "hasTranslation": .bool(hasTranslation),
            "hasSummary": .bool(hasSummary),
            "entities": entities,
            "webPage": webPage,
            "media": media,
        ])
    }

    public static func chat(
        id: Value, peerId: Value, peer: Value, title: String?, lastMessageTimestamp: Int?,
        unreadCount: Int, isUnread: Bool, isMuted: Bool,
        isPinned: Bool = false, isForum: Bool = false,
        unreadMentionCount: Int = 0, unreadReactionCount: Int = 0, unreadPollVoteCount: Int = 0,
        cursor: String? = nil
    ) -> Value {
        .record([
            "id": id,
            "peerId": peerId,
            "peer": peer,
            "title": title.map(Value.string) ?? .null,
            "lastMessageTimestamp": lastMessageTimestamp.map(Value.int) ?? .null,
            "unreadCount": .int(unreadCount),
            "isUnread": .bool(isUnread),
            "isMuted": .bool(isMuted),
            "isPinned": .bool(isPinned),
            "isForum": .bool(isForum),
            "unreadMentionCount": .int(unreadMentionCount),
            "unreadReactionCount": .int(unreadReactionCount),
            "unreadPollVoteCount": .int(unreadPollVoteCount),
            "cursor": cursor.map(Value.string) ?? .null,
        ])
    }

    public static func media(kind: String, id: Value, resourceId: String?, image: String?, mimeType: String? = nil,
                             representations: Value = .list([]), fileKind: String? = nil, fileName: String? = nil,
                             duration: Int? = nil) -> Value {
        var fields: LoomRecord = ["kind": .string(kind), "id": id, "resourceId": resourceId.map(Value.string) ?? .null,
                                  "image": image.map(Value.string) ?? .null, "mimeType": mimeType.map(Value.string) ?? .null,
                                  "representations": representations]
        if kind == "file" {
            fields["fileKind"] = .string(fileKind ?? "document")
            fields["fileName"] = fileName.map { Value.string(String($0.prefix(256))) } ?? .null
            fields["duration"] = duration.map(Value.int) ?? .null
        }
        return .record(fields)
    }

    public static func pack(id: String, title: String, name: String, count: Int) -> Value {
        .record(["id": .string(id), "title": .string(title), "name": .string(name), "count": .int(count)])
    }

    public static func reaction(kind: String, value: Value = .null) -> Value {
        .record(["kind": .string(kind), "value": value])
    }

    public static func reactionCount(reaction: Value, count: Int, isSelected: Bool) -> Value {
        .record(["reaction": reaction, "count": .int(count), "isSelected": .bool(isSelected)])
    }

    public static func gift(
        kind: String, id: String, title: Value, media: Value,
        slug: String? = nil, number: Int? = nil,
        stars: Int? = nil, convertStars: Int? = nil,
        availabilityRemains: Int? = nil, availabilityTotal: Int? = nil,
        soldOut: Bool = false
    ) -> Value {
        .record([
            "kind": .string(kind),
            "id": .string(id),
            "title": title,
            "media": media,
            "slug": slug.map(Value.string) ?? .null,
            "number": number.map(Value.int) ?? .null,
            "stars": stars.map(Value.int) ?? .null,
            "convertStars": convertStars.map(Value.int) ?? .null,
            "availabilityRemains": availabilityRemains.map(Value.int) ?? .null,
            "availabilityTotal": availabilityTotal.map(Value.int) ?? .null,
            "soldOut": .bool(soldOut),
        ])
    }

    public static func presence(status: String, isOnline: Bool, lastSeenAt: Int? = nil, isHidden: Bool = false) -> Value {
        .record([
            "status": .string(status),
            "isOnline": .bool(isOnline),
            "lastSeenAt": lastSeenAt.map(Value.int) ?? .null,
            "isHidden": .bool(isHidden),
        ])
    }

    public static func member(peer: Value, role: String, rank: String? = nil, joinedAt: Int? = nil, presence: Value = .null) -> Value {
        .record([
            "peer": peer,
            "role": .string(role),
            "rank": rank.map(Value.string) ?? .null,
            "joinedAt": joinedAt.map(Value.int) ?? .null,
            "presence": presence,
        ])
    }

    public static func page(items: Value, hasEarlier: Bool, hasLater: Bool = false, nextCursor: String? = nil) -> Value {
        .record([
            "items": items,
            "hasEarlier": .bool(hasEarlier),
            "hasLater": .bool(hasLater),
            "nextCursor": nextCursor.map(Value.string) ?? .null,
        ])
    }

    public static func callItem(
        id: Value, peerId: Value, peer: Value, timestamp: Int, isIncoming: Bool, isVideo: Bool,
        duration: Int?, discardReason: String?, count: Int, messageIds: Value
    ) -> Value {
        .record([
            "id": id,
            "peerId": peerId,
            "peer": peer,
            "timestamp": .int(timestamp),
            "isIncoming": .bool(isIncoming),
            "isVideo": .bool(isVideo),
            "duration": duration.map(Value.int) ?? .null,
            "discardReason": discardReason.map(Value.string) ?? .null,
            "count": .int(count),
            "messageIds": messageIds,
        ])
    }

    public static func savedTag(reaction: Value, title: String?, count: Int, file: Value = .null) -> Value {
        .record([
            "reaction": reaction,
            "title": title.map(Value.string) ?? .null,
            "count": .int(count),
            "file": file,
        ])
    }

    public static func starsBalance(amount: String, nanos: Int, isPending: Bool, isLoading: Bool) -> Value {
        .record([
            "amount": .string(amount),
            "nanos": .int(nanos),
            "isPending": .bool(isPending),
            "isLoading": .bool(isLoading),
        ])
    }

    public static func starsTransaction(
        id: String, amount: Int, nanos: Int = 0, timestamp: Int,
        peer: Value = .null, peerKind: String = "peer", title: String? = nil,
        isPending: Bool = false, isGift: Bool = false
    ) -> Value {
        .record([
            "id": .string(id),
            "amount": .int(amount),
            "nanos": .int(nanos),
            "timestamp": .int(timestamp),
            "peer": peer,
            "peerKind": .string(peerKind),
            "title": title.map(Value.string) ?? .null,
            "isIncoming": .bool(amount >= 0),
            "isPending": .bool(isPending),
            "isGift": .bool(isGift),
        ])
    }

    public static func profileGift(
        gift: Value, fromPeer: Value, date: Int, text: String?,
        isSavedToProfile: Bool, isPinned: Bool, number: Int?, canUpgrade: Bool,
        convertStars: Int? = nil
    ) -> Value {
        .record([
            "gift": gift,
            "fromPeer": fromPeer,
            "date": .int(date),
            "text": text.map(Value.string) ?? .null,
            "isSavedToProfile": .bool(isSavedToProfile),
            "isPinned": .bool(isPinned),
            "number": number.map(Value.int) ?? .null,
            "canUpgrade": .bool(canUpgrade),
            "convertStars": convertStars.map(Value.int) ?? .null,
        ])
    }

    public static func unseenCounters(
        unreadMentions: Int, unreadReactions: Int, unreadPollVotes: Int,
        firstMentionId: Value = .null, firstReactionId: Value = .null, firstPollVoteId: Value = .null
    ) -> Value {
        .record([
            "unreadMentions": .int(unreadMentions),
            "unreadReactions": .int(unreadReactions),
            "unreadPollVotes": .int(unreadPollVotes),
            "firstMentionId": firstMentionId,
            "firstReactionId": firstReactionId,
            "firstPollVoteId": firstPollVoteId,
        ])
    }

    public static func translationAvailability(
        manualEnabled: Bool, autoEnabled: Bool, summaryEnabled: Bool,
        peerAutoTranslate: Value = .null, peerTranslationHidden: Value = .null
    ) -> Value {
        .record([
            "manualEnabled": .bool(manualEnabled),
            "autoEnabled": .bool(autoEnabled),
            "summaryEnabled": .bool(summaryEnabled),
            "peerAutoTranslate": peerAutoTranslate,
            "peerTranslationHidden": peerTranslationHidden,
        ])
    }

    public static func messageSummary(
        messageId: Value, hasSummary: Bool, summaryText: String?, summaryFromLang: String?,
        hasTranslation: Bool, translationText: String?, translationToLang: String?
    ) -> Value {
        .record([
            "messageId": messageId,
            "hasSummary": .bool(hasSummary),
            "summaryText": summaryText.map(Value.string) ?? .null,
            "summaryFromLang": summaryFromLang.map(Value.string) ?? .null,
            "hasTranslation": .bool(hasTranslation),
            "translationText": translationText.map(Value.string) ?? .null,
            "translationToLang": translationToLang.map(Value.string) ?? .null,
        ])
    }
}
