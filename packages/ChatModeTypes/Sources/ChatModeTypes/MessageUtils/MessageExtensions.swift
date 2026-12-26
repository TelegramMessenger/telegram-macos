import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramMediaImages
import TelegramUtils

public extension Message {
    private func firstAttribute<Attribute: MessageAttribute>() -> Attribute? {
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
        if let forwardInfo = self.forwardInfo, forwardInfo.flags.contains(.isImported) {
            return true
        }
        return false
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
    
    var textEntities: TextEntitiesMessageAttribute? { firstAttribute() }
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
        if let author = self.author as? TelegramChannel, sourceReference == nil, self.id.peerId == author.id {
            return true
        } else {
            return false
        }
    }
    
    var threadAttr: ReplyThreadMessageAttribute? { firstAttribute() }
    var extendedMedia: Media? {
        if let media = self.media.first as? TelegramMediaInvoice {
            if let extended = media.extendedMedia {
                switch extended {
                case let .full(media):
                    return media
                default:
                    break
                }
            }
        }
        return media.first
    }

    func effectiveReactions(_: PeerId, isTags: Bool) -> ReactionsMessageAttribute? {
        return mergedMessageReactions(attributes: self.attributes, isTags: isTags)
    }
    
    func isCrosspostFromChannel(account: Account) -> Bool {
        id.peerId != account.peerId && attributes.contains { $0 is SourceReferenceMessageAttribute }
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

    func chatPeer(_ accountPeerId: PeerId) -> Peer? {
        var _peer: Peer?
        if let _ = adAttribute {
            return author
        }
       
        if self.id.peerId == verifyCodePeerId {
            return forwardInfo?.author ?? author
        }
        
        for attr in attributes {
            if let source = attr as? SourceReferenceMessageAttribute {
                if let info = forwardInfo {
                    if let peer = peers[source.messageId.peerId], peer is TelegramChannel, accountPeerId != id.peerId, repliesPeerId != id.peerId {
                        _peer = peer
                    } else {
                        _peer = info.author
                    }
                }
                break
            }
        }

        if let peer = coreMessageMainPeer(self) as? TelegramChannel, case .broadcast(_) = peer.info {
            _peer = author ?? peer
        } else if let author = effectiveAuthor, _peer == nil {
            if author is TelegramSecretChat {
                return coreMessageMainPeer(self)
            } else {
                _peer = author
            }
        }
        return _peer
    }
    
    var replyAttribute: ReplyMessageAttribute? { firstAttribute() }
    var suggestPostAttribute: SuggestedPostMessageAttribute? { firstAttribute() }
    var quoteAttribute: QuotedReplyMessageAttribute? { firstAttribute() }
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
    
    var inlinePeer:Peer? {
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
    
    func withUpdatedGroupingKey(_ groupingKey:Int64?) -> Message {
        return Message(stableId: stableId, stableVersion: stableVersion, id: id, globallyUniqueId: globallyUniqueId, groupingKey: groupingKey, groupInfo: groupInfo, threadId: threadId, timestamp: timestamp, flags: flags, tags: tags, globalTags: globalTags, localTags: localTags, customTags: [], forwardInfo: forwardInfo, author: author, text: text, attributes: attributes, media: media, peers: peers, associatedMessages: associatedMessages, associatedMessageIds: associatedMessageIds, associatedMedia: self.associatedMedia, associatedThreadInfo: self.associatedThreadInfo, associatedStories: self.associatedStories)
    }

    convenience init(_ media: Media, stableId: UInt32, messageId: MessageId, timestamp: Int32 = 0) {
        self.init(stableId: stableId, stableVersion: 0, id: messageId, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [media], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }
}
