import Foundation
import Postbox
import TelegramCore
import TGUIKit
import Localization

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

public func checkMediaPermission(_ media: Media, for peer: Peer?) -> String? {
    guard let peer = peer else {
        return nil
    }
    switch media {
    case _ as TelegramMediaPoll:
        return permissionText(from: peer, for: .banSendPolls)
    case _ as TelegramMediaImage:
        return permissionText(from: peer, for: .banSendPhotos)
    case let file as TelegramMediaFile:
        if file.isAnimated && file.isVideo {
            return permissionText(from: peer, for: .banSendGifs)
        } else if file.isStaticSticker {
            return permissionText(from: peer, for: .banSendStickers)
        } else if file.isMusic {
            return permissionText(from: peer, for: .banSendMusic)
        } else if file.isVoice {
            return permissionText(from: peer, for: .banSendVoice)
        } else if file.isInstantVideo {
            return permissionText(from: peer, for: .banSendInstantVideos)
        } else if file.isVideo {
            return permissionText(from: peer, for: .banSendVideos)
        } else {
            return permissionText(from: peer, for: .banSendFiles)
        }
    case _ as TelegramMediaGame:
        return permissionText(from: peer, for: .banSendGames)
    default:
        return nil
    }
}

public func permissionText(from peer: Peer?, for flags: TelegramChatBannedRightsFlags, cachedData: CachedPeerData? = nil) -> String? {
    guard let peer = peer else {
        return nil
    }
    var bannedPermission: (Int32, Bool)?
    
    if let cachedData = cachedData as? CachedChannelData, !peer.isAdmin {
        if let boostsToUnrestrict = cachedData.boostsToUnrestrict {
            let appliedBoosts = cachedData.appliedBoosts ?? 0
            if boostsToUnrestrict <= appliedBoosts {
                return nil
            }
        }
    }
    
    let get:(TelegramChatBannedRightsFlags) -> (Int32, Bool)? = { flags in
        if let channel = peer as? TelegramChannel {
            return channel.hasBannedPermission(flags)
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
                return L.channel.persmissionDeniedSendMessagesUntil(stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendMessagesForever
            } else {
                return L.channel.persmissionDeniedSendMessagesDefaultRestrictedText
            }
        case .banSendStickers:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendStickersUntil(stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendStickersForever
            } else {
                return L.channel.persmissionDeniedSendStickersDefaultRestrictedText
            }
        case .banSendGifs:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendGifsUntil(stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendGifsForever
            } else {
                return L.channel.persmissionDeniedSendGifsDefaultRestrictedText
            }
        case .banSendMedia:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendMediaUntil(stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendMediaForever
            } else {
                return L.channel.persmissionDeniedSendMediaDefaultRestrictedText
            }
        case .banSendPolls:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendPollUntil(stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendPollForever
            } else {
                return L.channel.persmissionDeniedSendPollDefaultRestrictedText
            }
        case .banSendInline:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendInlineUntil(stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendInlineForever
            } else {
                return L.channel.persmissionDeniedSendInlineDefaultRestrictedText
            }
        case .banSendVoice:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendVoiceUntil(stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendVoiceForever
            } else {
                return L.channel.persmissionDeniedSendVoiceDefaultRestrictedText
            }
        case .banSendInstantVideos:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendInstantVideoUntil(stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendInstantVideoForever
            } else {
                return L.channel.persmissionDeniedSendInstantVideoDefaultRestrictedText
            }
        case .banSendVideos:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendVideoUntil(stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendVideoForever
            } else {
                return L.channel.persmissionDeniedSendVideoDefaultRestrictedText
            }
        case .banSendPhotos:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendPhotoUntil(stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendPhotoForever
            } else {
                return L.channel.persmissionDeniedSendPhotoDefaultRestrictedText
            }
        case .banSendFiles:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendFileUntil(stringForFullDate(timestamp: untilDate))
            } else if personal {
                return L.channel.persmissionDeniedSendFileForever
            } else {
                return L.channel.persmissionDeniedSendFileDefaultRestrictedText
            }
        case .banSendMusic:
            if personal && untilDate != 0 && untilDate != Int32.max {
                return L.channel.persmissionDeniedSendMusicUntil(stringForFullDate(timestamp: untilDate))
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
        if self.id == repliesPeerId {
            return false
        }
        if let channel = self as? TelegramChannel {
            if case .broadcast(_) = channel.info {
                if let media = media, channel.hasPermission(.sendSomething) {
                    return checkMediaPermission(media, for: channel) == nil
                } else {
                    return channel.hasPermission(.sendText)
                }
            } else if case .group = channel.info {
                
                if let data = threadData {
                    if data.isClosed, channel.adminRights == nil && !channel.flags.contains(.isCreator) && !data.isOwnedByMe {
                        return false
                    }
                }
                
                if let cachedData = cachedData as? CachedChannelData, let boostsToUnrestrict = cachedData.boostsToUnrestrict {
                    let appliedBoosts = cachedData.appliedBoosts ?? 0
                    if boostsToUnrestrict <= appliedBoosts {
                        return true
                    }
                }
                
                switch channel.participationStatus {
                case .member:
                    if let media = media, channel.hasPermission(.sendSomething) {
                        return checkMediaPermission(media, for: channel) == nil
                    } else {
                        return channel.hasPermission(.sendText)
                    }
                case .left:
                    if isThreadMode {
                        if let media = media, channel.hasPermission(.sendSomething) {
                            return checkMediaPermission(media, for: channel) == nil
                        } else {
                            return channel.hasPermission(.sendText)
                        }
                    }
                    return false
                case .kicked:
                    return false
                }
            }
        } else if let group = self as? TelegramGroup {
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
}
