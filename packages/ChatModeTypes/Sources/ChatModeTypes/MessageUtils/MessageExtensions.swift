import TelegramCore
import TelegramTheme
import TelegramMediaImages
import TelegramUtils

public extension TelegramUser {
    static func named(_ name: String) -> TelegramUser {
        TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(0)), accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}

public extension EngineRawMessage {
    private func firstAttribute<Attribute: EngineMessage.Attribute>() -> Attribute? {
        for case let attribute as Attribute in attributes { return attribute }
        return nil
    }

    var isOnlyEmoji: Bool {
        media.isEmpty && replyMarkup == nil && adAttribute == nil
            && entities.allSatisfy { if case .CustomEmoji = $0.type { return true } else { return false } }
            && text.unicodeScalars.lazy.filter { $0 != " " && $0 != "\n" }.isOnlyEmoji
    }

    var replyMarkup: ReplyMarkupMessageAttribute? { firstAttribute() }
    var effectAttribute: EffectMessageAttribute? { firstAttribute() }
    var isExpiredStory: Bool {
        if let media = media.first as? TelegramMediaStory, let data = associatedStories[media.storyId] {
            return data.get(Stories.StoredItem.self) == nil
        }
        return false
    }
    var isExpiredReplyStory: Bool {
        if let reply = self.storyAttribute, let data = associatedStories[reply.storyId] {
            return data.get(Stories.StoredItem.self) == nil
        }
        return false
    }
    
    var isMediaSpoilered: Bool {
        attributes.contains { $0 is MediaSpoilerMessageAttribute }
    }
    
    var hasExtendedMedia: Bool {
        if let media = self.media.first as? TelegramMediaInvoice {
            return media.extendedMedia != nil
        }
        return false
    }
    
    var consumableContent: ConsumableContentMessageAttribute? { firstAttribute() }

    var entities:[MessageTextEntity] {
        return self.textEntities?.entities ?? []
    }
    
    var isImported: Bool {
        forwardInfo?.flags.contains(.isImported) == true
    }
    var shownForward: EngineMessage.ForwardInfo? { isImported ? nil : forwardInfo }
    var forwardSender: EngineRawPeer? {
        forwardInfo.flatMap { $0.author ?? $0.authorSignature.map(TelegramUser.named) }
    }

    func hasRestrictedContent(_ contentSettings: ContentSettings?) -> Bool {
        #if APP_STORE || DEBUG
        for attr in attributes {
            if let attr = attr as? RestrictedContentMessageAttribute {
                for rule in attr.rules {
                    if rule.appliesTo(platform: "ios", contentSettings: contentSettings ?? .default) || rule.appliesTo(platform: "macos", contentSettings: contentSettings ?? .default) {
                        return true
                    }
                }
            }
        }
        #endif
       
        return false
    }
    func restrictedText(_ contentSettings: ContentSettings?, contentConfig: ContentSettingsConfiguration = .default) -> String? {
        for attr in attributes {
            if let attr = attr as? RestrictedContentMessageAttribute, let contentSettings {
                for rule in attr.rules {
                    if rule.appliesTo(platform: "ios", contentSettings: contentSettings) {
                        if !contentSettings.ignoreContentRestrictionReasons.contains(rule.reason) {
                            if rule.reason != "sensitive" && !contentConfig.canAdjustSensitiveContent {
                                return rule.text
                            }
                        }
                    }
                }
            }
        }
        return nil
    }
    
    var file: TelegramMediaFile? {
        if let file = self.anyMedia as? TelegramMediaFile {
            return file
        } else if let webpage = self.anyMedia as? TelegramMediaWebpage {
            switch webpage.content {
            case let .Loaded(content):
                return content.file
            default:
                break
            }
        }
        return nil
    }
    
    var textEntities: TextEntitiesMessageAttribute? { textEntitiesAttribute }
    var autoclearTimeout: AutoclearTimeoutMessageAttribute? { firstAttribute() }
    var hasVanishingMedia: Bool {
        guard id.peerId.namespace == Namespaces.Peer.CloudUser, autoclearTimeout != nil, let media = media.first else { return false }
        return media is TelegramMediaImage || (media.isVideoFile && !media.isInstantVideo)
    }

    internal var vanishingMediaText: String? {
        switch (media.first as? TelegramMediaExpiredContent)?.data {
        case .image: return L.serviceMessage.expiredPhoto
        case .file: return L.serviceMessage.expiredVideo
        case .voiceMessage: return L.serviceMessage.expiredVoiceMessage
        case .videoMessage: return L.serviceMessage.expiredVideoMessage
        case nil: return hasVanishingMedia ? (media.first is TelegramMediaImage ? L.chatList.serviceDestructingPhoto : L.chatList.serviceDestructingVideo) : nil
        }
    }

    var isAnonymousMessage: Bool {
        author is TelegramChannel && author?.id == id.peerId && sourceReference == nil
    }

    var threadAttr: ReplyThreadMessageAttribute? { firstAttribute() }
    var extendedMedia: EngineRawMedia? {
        if case let .full(media)? = (media.first as? TelegramMediaInvoice)?.extendedMedia { return media }
        return media.first
    }

    func effectiveReactions(_: EnginePeer.Id, isTags: Bool) -> ReactionsMessageAttribute? {
        return mergedMessageReactions(attributes: self.attributes, isTags: isTags)
    }
    
    func isCrosspostFromChannel(account: Account) -> Bool {
        id.peerId != account.peerId && sourceReference != nil
    }

    var isScheduledMessage: Bool {
        return self.id.namespace == Namespaces.Message.ScheduledCloud || self.id.namespace == Namespaces.Message.ScheduledLocal
    }
    
    var wasScheduled: Bool {
        attributes.contains { $0 is OutgoingScheduleInfoMessageAttribute } || flags.contains(.WasScheduled)
    }
    
    var isHasInlineKeyboard: Bool {
        return replyMarkup?.flags.contains(.inline) ?? false
    }

    func chatPeer(_ accountPeerId: EnginePeer.Id) -> EngineRawPeer? {
        if adAttribute != nil { return author }
        if id.peerId == verifyCodePeerId { return forwardInfo?.author ?? author }
        if isImported, let sender = forwardSender { return sender }

        let main = coreMessageMainPeer(self)
        if let channel = main as? TelegramChannel, case .broadcast = channel.info { return author ?? channel }
        if let info = forwardInfo, let source = sourceReference {
            if id.peerId != accountPeerId, id.peerId != repliesPeerId, let channel = peers[source.messageId.peerId] as? TelegramChannel {
                return channel
            }
            if let sender = info.author { return sender }
        }
        let effective = effectiveAuthor
        return effective is TelegramSecretChat ? main : effective
    }

    var replyAttribute: ReplyMessageAttribute? { firstAttribute() }
    var suggestPostAttribute: SuggestedPostMessageAttribute? { firstAttribute() }
    var boostAttribute: BoostCountMessageAttribute? { firstAttribute() }
    var storyAttribute: ReplyStoryAttribute? { firstAttribute() }
    var editedAttribute: EditedMessageAttribute? {
        for attr in attributes {
            if let attr = attr as? EditedMessageAttribute, !attr.isHidden {
                return attr
            }
        }
        return nil
    }

    var hasInlineAttribute: Bool {
        attributes.contains { $0 is InlineBotMessageAttribute }
    }
    
    var inlinePeer:EngineRawPeer? {
        for attribute in attributes {
            if let attribute = attribute as? InlineBotMessageAttribute, let peerId = attribute.peerId {
                return peers[peerId]
            }
        }
        if let peer = coreMessageMainPeer(self), peer.isBot {
            return peer
        }
        return nil
    }
    
    func withUpdatedGroupingKey(_ groupingKey:Int64?) -> EngineRawMessage {
        return EngineRawMessage(stableId: stableId, stableVersion: stableVersion, id: id, globallyUniqueId: globallyUniqueId, groupingKey: groupingKey, groupInfo: groupInfo, threadId: threadId, timestamp: timestamp, flags: flags, tags: tags, globalTags: globalTags, localTags: localTags, customTags: [], forwardInfo: forwardInfo, author: author, text: text, attributes: attributes, media: media, peers: peers, associatedMessages: associatedMessages, associatedMessageIds: associatedMessageIds, associatedMedia: self.associatedMedia, associatedThreadInfo: self.associatedThreadInfo, associatedStories: self.associatedStories)
    }

    convenience init(_ media: EngineRawMedia, stableId: UInt32, messageId: EngineMessage.Id, timestamp: Int32 = 0) {
        self.init(stableId: stableId, stableVersion: 0, id: messageId, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [media], peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }
}
