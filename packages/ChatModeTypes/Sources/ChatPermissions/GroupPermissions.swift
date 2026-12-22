import Postbox
import TelegramCore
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

private let banSendMediaSubFlags: TelegramChatBannedRightsFlags = [
    .banSendPhotos,
    .banSendVideos,
    .banSendGifs,
    .banSendMusic,
    .banSendFiles,
    .banSendVoice,
    .banSendInstantVideos,
    .banEmbedLinks,
    .banSendPolls,
    .banSendReactions,
]

let sendingRightsFlags: TelegramChatBannedRightsFlags = [
    .banSendText,
    .banSendInstantVideos,
    .banSendVoice,
    .banSendPhotos,
    .banSendVideos,
    .banSendStickers,
    .banSendGifs,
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

public func bannedPermission(from peer: Peer?, for flags: TelegramChatBannedRightsFlags, cachedData: CachedPeerData? = nil) -> (until: Int32, personal: Bool)? {
    guard let peer = peer else {
        return nil
    }
    let ignoreDefault = canBypassChatRestrictions(cachedData)
    let get: (TelegramChatBannedRightsFlags) -> (Int32, Bool)? = { flags in
        if let channel = peer as? TelegramChannel {
            return channel.hasBannedPermission(flags, ignoreDefault: ignoreDefault)
        } else if let group = peer as? TelegramGroup {
            return group.hasBannedPermission(flags) ? (Int32.max, false) : nil
        } else {
            return nil
        }
    }
    if let banned = get(flags) {
        return banned
    }
    if flags.rawValue != 0, (flags.rawValue & (flags.rawValue - 1)) == 0, banSendMediaSubFlags.contains(flags) {
        return get(.banSendMedia)
    }
    return nil
}

public func permissionText(from peer: Peer?, for flags: TelegramChatBannedRightsFlags, cachedData: CachedPeerData? = nil) -> String? {
    guard let (untilDate, personal) = bannedPermission(from: peer, for: flags, cachedData: cachedData) else { return nil }
    func text(_ until: (String) -> String, _ forever: @autoclosure () -> String, _ standard: @autoclosure () -> String) -> String {
        guard personal else { return standard() }
        guard untilDate != 0, untilDate != Int32.max else { return forever() }
        return until(LocalizedDateFormatting.stringForFullDate(timestamp: untilDate))
    }
    switch flags {
    case .banSendText:
        return text(L.channel.persmissionDeniedSendMessagesUntil, L.channel.persmissionDeniedSendMessagesForever, L.channel.persmissionDeniedSendMessagesDefaultRestrictedText)
    case .banSendStickers:
        return text(L.channel.persmissionDeniedSendStickersUntil, L.channel.persmissionDeniedSendStickersForever, L.channel.persmissionDeniedSendStickersDefaultRestrictedText)
    case .banSendGifs:
        return text(L.channel.persmissionDeniedSendGifsUntil, L.channel.persmissionDeniedSendGifsForever, L.channel.persmissionDeniedSendGifsDefaultRestrictedText)
    case .banSendMedia:
        return text(L.channel.persmissionDeniedSendMediaUntil, L.channel.persmissionDeniedSendMediaForever, L.channel.persmissionDeniedSendMediaDefaultRestrictedText)
    case .banSendPolls:
        return text(L.channel.persmissionDeniedSendPollUntil, L.channel.persmissionDeniedSendPollForever, L.channel.persmissionDeniedSendPollDefaultRestrictedText)
    case .banSendInline:
        return text(L.channel.persmissionDeniedSendInlineUntil, L.channel.persmissionDeniedSendInlineForever, L.channel.persmissionDeniedSendInlineDefaultRestrictedText)
    case .banSendVoice:
        return text(L.channel.persmissionDeniedSendVoiceUntil, L.channel.persmissionDeniedSendVoiceForever, L.channel.persmissionDeniedSendVoiceDefaultRestrictedText)
    case .banSendInstantVideos:
        return text(L.channel.persmissionDeniedSendInstantVideoUntil, L.channel.persmissionDeniedSendInstantVideoForever, L.channel.persmissionDeniedSendInstantVideoDefaultRestrictedText)
    case .banSendVideos:
        return text(L.channel.persmissionDeniedSendVideoUntil, L.channel.persmissionDeniedSendVideoForever, L.channel.persmissionDeniedSendVideoDefaultRestrictedText)
    case .banSendPhotos:
        return text(L.channel.persmissionDeniedSendPhotoUntil, L.channel.persmissionDeniedSendPhotoForever, L.channel.persmissionDeniedSendPhotoDefaultRestrictedText)
    case .banSendFiles:
        return text(L.channel.persmissionDeniedSendFileUntil, L.channel.persmissionDeniedSendFileForever, L.channel.persmissionDeniedSendFileDefaultRestrictedText)
    case .banSendMusic:
        return text(L.channel.persmissionDeniedSendMusicUntil, L.channel.persmissionDeniedSendMusicForever, L.channel.persmissionDeniedSendMusicDefaultRestrictedText)
    default:
        return nil
    }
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
