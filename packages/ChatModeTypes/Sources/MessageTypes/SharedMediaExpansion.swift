import TelegramCore

public func sharedMediaPredicate(for tags: EngineMessage.Tags) -> (EngineRawMedia) -> Bool {
    if tags.contains(.photoOrVideo) {
        return { media in
            if media is TelegramMediaImage { return true }
            if let file = media as? TelegramMediaFile { return file.isVideo && !file.isInstantVideo && !file.isAnimated }
            return false
        }
    } else if tags.contains(.gif) {
        return { media in (media as? TelegramMediaFile).map { $0.isAnimated && $0.isVideo } ?? false }
    } else if tags.contains(.music) {
        return { ($0 as? TelegramMediaFile)?.isMusic ?? false }
    } else if tags.contains(.voiceOrInstantVideo) {
        return { media in (media as? TelegramMediaFile).map { $0.isVoice || $0.isInstantVideo } ?? false }
    } else if tags.contains(.file) {
        return { media in
            guard let file = media as? TelegramMediaFile else { return false }
            return !file.isVideo && !file.isMusic && !file.isVoice && !file.isInstantVideo && !file.isAnimated && !file.isSticker
        }
    } else if tags.contains(.webPage) {
        return { $0 is TelegramMediaWebpage }
    }
    return { _ in true }
}

private let richSharedMediaNamespaceBase: Int32 = 0x0010_0000

public func isExpandedSharedMediaMessageId(_ id: EngineMessage.Id) -> Bool {
    return id.namespace >= richSharedMediaNamespaceBase
}

public func isRichSharedMediaItem(_ message: EngineRawMessage) -> Bool {
    return message.richText != nil || isExpandedSharedMediaMessageId(message.id)
}

public func expandSharedMediaMessages(_ messages: [EngineRawMessage], where predicate: (EngineRawMedia) -> Bool, reverseMedia: Bool = false) -> [EngineRawMessage] {
    var result: [EngineRawMessage] = []
    for message in messages {
        guard message.media.isEmpty, message.richText != nil else {
            result.append(message)
            continue
        }
        var medias = message.sharedMediaMatching(predicate)
        if reverseMedia {
            medias.reverse()
        }
        for (index, media) in medias.enumerated() {
            if index == 0 {
                result.append(message.withUpdatedMedia([media]))
            } else {
                let id = EngineMessage.Id(peerId: message.id.peerId, namespace: richSharedMediaNamespaceBase &+ Int32(index), id: message.id.id)
                let stableId: UInt32 = 0x8000_0000 | (UInt32(truncatingIfNeeded: index) << 24) | (message.stableId & 0x00FF_FFFF)
                result.append(message.withUpdatedStableId(stableId, id: id, media: [media]))
            }
        }
    }
    return result
}

public extension EngineRawMessage {
    func sharedMediaMatching(_ predicate: (EngineRawMedia) -> Bool) -> [EngineRawMedia] {
        return self.effectiveMedia.filter(predicate)
    }

    func withUpdatedStableId(_ stableId: UInt32, id: EngineMessage.Id? = nil, media: [EngineRawMedia]? = nil, groupingKey: Int64? = nil) -> EngineRawMessage {
        return EngineRawMessage(stableId: stableId, stableVersion: stableVersion, id: id ?? self.id, globallyUniqueId: globallyUniqueId,
                                groupingKey: groupingKey ?? self.groupingKey, groupInfo: groupInfo, threadId: threadId, timestamp: timestamp,
                                flags: flags, tags: tags, globalTags: globalTags, localTags: localTags, customTags: [], forwardInfo: forwardInfo,
                                author: author, text: text, attributes: attributes, media: media ?? self.media, peers: peers, associatedMessages: associatedMessages,
                                associatedMessageIds: associatedMessageIds, associatedMedia: associatedMedia, associatedThreadInfo: associatedThreadInfo, associatedStories: associatedStories)
    }
    func withUpdatedId(_ messageId:EngineMessage.Id) -> EngineRawMessage {
        return EngineRawMessage(stableId: stableId, stableVersion: stableVersion, id: messageId, globallyUniqueId: globallyUniqueId, groupingKey: groupingKey, groupInfo: groupInfo, threadId: threadId, timestamp: timestamp, flags: flags, tags: tags, globalTags: globalTags, localTags: localTags, customTags: [], forwardInfo: forwardInfo, author: author, text: text, attributes: attributes, media: media, peers: peers, associatedMessages: associatedMessages, associatedMessageIds: associatedMessageIds, associatedMedia: self.associatedMedia, associatedThreadInfo: self.associatedThreadInfo, associatedStories: self.associatedStories)
    }
}
