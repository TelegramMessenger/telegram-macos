import Foundation
import Postbox
import TelegramCore
import Localization
import LocalizedDateFormatting
import RepliesPeerIds

public let internal_allPossibleGroupPermissionList: [(TelegramChatBannedRightsFlags, TelegramChannelPermission)] = [
    (.banSendText, .banMembers),
    (.banSendMedia, .banMembers),
    (.banSendPhotos, .banMembers),
    (.banSendVideos, .banMembers),
    (.banSendGifs, .banMembers),
    (.banSendMusic, .banMembers),
    (.banSendFiles, .banMembers),
    (.banSendVoice, .banMembers),
    (.banSendInstantVideos, .banMembers),
    (.banEmbedLinks, .banMembers),
    (.banSendPolls, .banMembers),
    (.banSendReactions, .banMembers),
    (.banAddMembers, .banMembers),
    (.banPinMessages, .pinMessages),
    (.banEditRank, .banMembers),
    (.banManageTopics, .manageTopics),
    (.banChangeInfo, .changeInfo)
]

public func allGroupPermissionList(peer: Peer) -> [(TelegramChatBannedRightsFlags, TelegramChannelPermission)] {
    if let channel = peer as? TelegramChannel, channel.flags.contains(.isForum) {
        return [
            (.banSendText, .banMembers),
            (.banSendMedia, .banMembers),
            (.banAddMembers, .banMembers),
            (.banPinMessages, .pinMessages),
            (.banEditRank, .banMembers),
            (.banManageTopics, .manageTopics),
            (.banChangeInfo, .changeInfo)
        ]
    } else {
        return [
            (.banSendText, .banMembers),
            (.banSendMedia, .banMembers),
            (.banAddMembers, .banMembers),
            (.banPinMessages, .pinMessages),
            (.banEditRank, .banMembers),
            (.banChangeInfo, .changeInfo)
        ]
    }
}

public func banSendMediaSubList() -> [(TelegramChatBannedRightsFlags, TelegramChannelPermission)] {
    return [
        (.banSendPhotos, .banMembers),
        (.banSendVideos, .banMembers),
        (.banSendGifs, .banMembers),
        (.banSendMusic, .banMembers),
        (.banSendFiles, .banMembers),
        (.banSendVoice, .banMembers),
        (.banSendInstantVideos, .banMembers),
        (.banEmbedLinks, .banMembers),
        (.banSendPolls, .banMembers),
        (.banSendReactions, .banMembers),
    ]
}

public let publicGroupRestrictedPermissions: TelegramChatBannedRightsFlags = [
    .banPinMessages,
    .banChangeInfo
]

public let sendingRightsFlags: TelegramChatBannedRightsFlags = [
    .banSendText,
    .banSendInstantVideos,
    .banSendVoice,
    .banSendPhotos,
    .banSendVideos,
    .banSendStickers,
    .banSendPolls,
    .banSendFiles,
    .banSendInline,
    .banSendMusic
]

public func canBypassChatRestrictions(_ cachedData: CachedPeerData?) -> Bool {
    guard let cachedData = cachedData as? CachedChannelData,
          let required = cachedData.boostsToUnrestrict, required > 0,
          let applied = cachedData.appliedBoosts else {
        return false
    }
    return applied >= required
}

public extension TelegramChannel {
    func canSendSomething(ignoreDefault: Bool = false) -> Bool {
        if case .broadcast = self.info {
            return hasPermission(.sendSomething)
        }
        if self.flags.contains(.isCreator) || self.adminRights != nil {
            return true
        }
        let defaultFlags: TelegramChatBannedRightsFlags = ignoreDefault ? [] : self.defaultBannedRights?.flags ?? []
        let flags = defaultFlags.union(self.bannedRights?.flags ?? [])
        return flags.intersection(sendingRightsFlags) != sendingRightsFlags
    }
}

public func checkMediaPermission(_ media: Media, for peer: Peer?, cachedData: CachedPeerData? = nil) -> String? {
    guard let peer = peer else {
        return nil
    }
    switch media {
    case _ as TelegramMediaPoll:
        return permissionText(from: peer, for: .banSendPolls, cachedData: cachedData)
    case _ as TelegramMediaImage:
        return permissionText(from: peer, for: .banSendPhotos, cachedData: cachedData)
    case let file as TelegramMediaFile:
        if file.isSticker || file.isAnimatedSticker || file.isVideoSticker {
            return permissionText(from: peer, for: .banSendStickers, cachedData: cachedData)
        } else if file.isAnimated && file.isVideo {
            return permissionText(from: peer, for: .banSendGifs, cachedData: cachedData)
        } else if file.isMusic {
            return permissionText(from: peer, for: .banSendMusic, cachedData: cachedData)
        } else if file.isVoice {
            return permissionText(from: peer, for: .banSendVoice, cachedData: cachedData)
        } else if file.isInstantVideo {
            return permissionText(from: peer, for: .banSendInstantVideos, cachedData: cachedData)
        } else if file.isVideo {
            return permissionText(from: peer, for: .banSendVideos, cachedData: cachedData)
        } else {
            return permissionText(from: peer, for: .banSendFiles, cachedData: cachedData)
        }
    case _ as TelegramMediaGame:
        return permissionText(from: peer, for: .banSendGames, cachedData: cachedData)
    default:
        return nil
    }
}

public func permissionText(from peer: Peer?, for flags: TelegramChatBannedRightsFlags, cachedData: CachedPeerData? = nil) -> String? {
    guard let peer = peer else {
        return nil
    }
    var bannedPermission: (Int32, Bool)?
    let ignoreDefault = canBypassChatRestrictions(cachedData)
    
    let get:(TelegramChatBannedRightsFlags) -> (Int32, Bool)? = { flags in
        if let channel = peer as? TelegramChannel {
            return channel.hasBannedPermission(flags, ignoreDefault: ignoreDefault)
        } else if let group = peer as? TelegramGroup {
            if group.hasBannedPermission(flags) {
                return (Int32.max, false)
            } else {
                return nil
            }
        } else {
            return nil
        }
    }
    bannedPermission = get(flags)
    if bannedPermission == nil, banSendMediaSubList().contains(where: { $0.0 == flags }) {
        bannedPermission = get(.banSendMedia)
    }
    
    if let (untilDate, personal) = bannedPermission {
        
        switch flags {
        case .banSendText:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendMessagesUntil(LocalizedDateFormatting.stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendMessagesForever
            } else {
                return L.channel.persmissionDeniedSendMessagesDefaultRestrictedText
            }
        case .banSendStickers:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendStickersUntil(LocalizedDateFormatting.stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendStickersForever
            } else {
                return L.channel.persmissionDeniedSendStickersDefaultRestrictedText
            }
        case .banSendGifs:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendGifsUntil(LocalizedDateFormatting.stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendGifsForever
            } else {
                return L.channel.persmissionDeniedSendGifsDefaultRestrictedText
            }
        case .banSendMedia:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendMediaUntil(LocalizedDateFormatting.stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendMediaForever
            } else {
                return L.channel.persmissionDeniedSendMediaDefaultRestrictedText
            }
        case .banSendPolls:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendPollUntil(LocalizedDateFormatting.stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendPollForever
            } else {
                return L.channel.persmissionDeniedSendPollDefaultRestrictedText
            }
        case .banSendInline:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendInlineUntil(LocalizedDateFormatting.stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendInlineForever
            } else {
                return L.channel.persmissionDeniedSendInlineDefaultRestrictedText
            }
        case .banSendVoice:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendVoiceUntil(LocalizedDateFormatting.stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendVoiceForever
            } else {
                return L.channel.persmissionDeniedSendVoiceDefaultRestrictedText
            }
        case .banSendInstantVideos:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendInstantVideoUntil(LocalizedDateFormatting.stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendInstantVideoForever
            } else {
                return L.channel.persmissionDeniedSendInstantVideoDefaultRestrictedText
            }
        case .banSendVideos:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendVideoUntil(LocalizedDateFormatting.stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendVideoForever
            } else {
                return L.channel.persmissionDeniedSendVideoDefaultRestrictedText
            }
        case .banSendPhotos:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendPhotoUntil(LocalizedDateFormatting.stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendPhotoForever
            } else {
                return L.channel.persmissionDeniedSendPhotoDefaultRestrictedText
            }
        case .banSendFiles:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendFileUntil(LocalizedDateFormatting.stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendFileForever
            } else {
                return L.channel.persmissionDeniedSendFileDefaultRestrictedText
            }
        case .banSendMusic:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendMusicUntil(LocalizedDateFormatting.stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendMusicForever
            } else {
                return L.channel.persmissionDeniedSendMusicDefaultRestrictedText
            }
        default:
            return nil
        }
        
        
    }
    
    return nil
}

public extension Peer {
    func canSendMessage(_ isThreadMode: Bool = false, media: Media? = nil, threadData: MessageHistoryThreadData? = nil, cachedData: CachedPeerData? = nil) -> Bool {
        if self.id == RepliesPeerIds.current {
            return false
        }
        if let channel = self as? TelegramChannel {
            if case .broadcast(_) = channel.info {
                if let media = media, channel.hasPermission(.sendSomething) {
                    return checkMediaPermission(media, for: channel, cachedData: cachedData) == nil
                } else {
                    return channel.hasPermission(.sendText)
                }
            } else if case .group = channel.info {
                
                if let data = threadData {
                    if data.isClosed, channel.adminRights == nil && !channel.flags.contains(.isCreator) && !data.isOwnedByMe {
                        return false
                    }
                }
                
                let ignoreDefault = canBypassChatRestrictions(cachedData)
                let canSend: () -> Bool = {
                    if let media = media {
                        return channel.canSendSomething(ignoreDefault: ignoreDefault) && checkMediaPermission(media, for: channel, cachedData: cachedData) == nil
                    }
                    return channel.hasPermission(.sendText, ignoreDefault: ignoreDefault)
                }
                
                switch channel.participationStatus {
                case .member:
                    return canSend()
                case .left:
                    if isThreadMode {
                        return canSend()
                    }
                    return false
                case .kicked:
                    return false
                }
            }
        } else if let group = self as? TelegramGroup {
            if let media = media {
                return group.membership == .Member && group.hasPermission(.sendSomething) && checkMediaPermission(media, for: group) == nil
            }
            return group.membership == .Member && !group.hasBannedPermission(.banSendText)
        } else if let secret = self as? TelegramSecretChat {
            switch secret.embeddedState {
            case .terminated:
                return false
            case .handshake:
                return false
            default:
                return true
            }
        }
        
        return true
    }

    func textSendingRights(cachedData: CachedPeerData?, isPremiumRequired: Bool) -> TextSendingRights {
        let ignoreDefault = canBypassChatRestrictions(cachedData)
        if let channel = self as? TelegramChannel, case .group = channel.info, channel.participationStatus == .member {
            if channel.flags.contains(.isGigagroup), channel.adminRights == nil, !channel.flags.contains(.isCreator) {
                return TextSendingRights(canSend: false, reason: L.chat.gigagroupHelp)
            }
            if !channel.hasPermission(.sendText, ignoreDefault: ignoreDefault) {
                return TextSendingRights(canSend: false, reason: permissionText(from: channel, for: .banSendText, cachedData: cachedData)
                    ?? L.channel.persmissionDeniedSendMessagesDefaultRestrictedText)
            }
        } else if let group = self as? TelegramGroup, group.membership == .Member, group.hasBannedPermission(.banSendText) {
            return TextSendingRights(canSend: false, reason: permissionText(from: group, for: .banSendText)
                ?? L.channel.persmissionDeniedSendMessagesDefaultRestrictedText)
        }
        let isBlocked = (cachedData as? CachedUserData)?.isBlocked ?? false
        guard !isBlocked, !isPremiumRequired, canSendMessagesToPeer(EnginePeer(self), ignoreDefault: ignoreDefault),
              canSendMessage(false, cachedData: cachedData) else {
            return TextSendingRights(canSend: false, reason: nil)
        }
        return TextSendingRights(canSend: true, reason: nil)
    }
}

public struct TextSendingRights: Equatable {
    public let canSend: Bool
    public let reason: String?

    public init(canSend: Bool, reason: String?) {
        self.canSend = canSend
        self.reason = reason
    }
}
