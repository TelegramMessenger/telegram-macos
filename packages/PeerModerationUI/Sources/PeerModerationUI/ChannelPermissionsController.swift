import Cocoa
import Foundation
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramUtils
import TelegramTheme
import Localization
import InputDataUI
import ShortPeerRow
import AlertsUI
import SelectPeersUI
import ChatUI
import LoomCore

public func stringForGroupPermission(right: TelegramChatBannedRightsFlags, channel: TelegramChannel?) -> String {
    let key = groupPermissionTitleKey(right)
    return key.isEmpty ? "" : translate(key: key, [])
}

public func groupPermissionTitleKey(_ right: TelegramChatBannedRightsFlags) -> String {
    if right.contains(.banSendText) {
        return "Channel.BanUser.PermissionSendMessages"
    } else if right.contains(.banSendMedia) {
        return "Channel.BanUser.PermissionSendMedia"
    } else if right.contains(.banSendGifs) {
        return "Channel.BanUser.PermissionSendStickersAndGifs"
    } else if right.contains(.banEmbedLinks) {
        return "Channel.BanUser.PermissionEmbedLinks"
    } else if right.contains(.banSendPolls) {
        return "Channel.BanUser.PermissionSendPolls"
    } else if right.contains(.banChangeInfo) {
        return "Channel.BanUser.PermissionChangeGroupInfo"
    } else if right.contains(.banAddMembers) {
        return "Channel.BanUser.PermissionAddMembers"
    } else if right.contains(.banPinMessages) {
        return "Channel.EditAdmin.Permission.PinMessages"
    } else if right.contains(.banEditRank) {
        return "ChannelPermissions.EditOwnTags"
    } else if right.contains(.banManageTopics) {
        return "Channel.EditAdmin.Permission.CreateTopics"
    } else if right.contains(.banSendPhotos) {
        return "Channel.EditAdmin.Permission.SendPhotos"
    } else if right.contains(.banSendVideos) {
        return "Channel.EditAdmin.Permission.SendVideos"
    } else if right.contains(.banSendStickers) {
        return "Channel.BanUser.PermissionSendStickersAndGifs"
    } else if right.contains(.banSendMusic) {
        return "Channel.EditAdmin.Permission.SendMusic"
    } else if right.contains(.banSendFiles) {
        return "Channel.EditAdmin.Permission.SendFiles"
    } else if right.contains(.banSendVoice) {
        return "Channel.EditAdmin.Permission.SendVoice"
    } else if right.contains(.banSendInstantVideos) {
        return "Channel.EditAdmin.Permission.SendInstantVideo"
    } else if right.contains(.banSendReactions) {
        return "ChannelPermissions.SendReactions"
    } else {
        return ""
    }

}

func groupPermissionName(_ right: TelegramChatBannedRightsFlags) -> String {
    switch right {
    case .banSendText: return "text"
    case .banSendMedia: return "media"
    case .banSendGifs: return "gifs"
    case .banEmbedLinks: return "links"
    case .banSendPolls: return "polls"
    case .banChangeInfo: return "changeInfo"
    case .banAddMembers: return "addMembers"
    case .banPinMessages: return "pinMessages"
    case .banEditRank: return "editRank"
    case .banManageTopics: return "topics"
    case .banSendPhotos: return "photos"
    case .banSendVideos: return "videos"
    case .banSendStickers: return "stickers"
    case .banSendMusic: return "music"
    case .banSendFiles: return "files"
    case .banSendVoice: return "voice"
    case .banSendInstantVideos: return "videoMessages"
    case .banSendReactions: return "reactions"
    default: return ""
    }
}

public func groupPermissionDependencies(_ right: TelegramChatBannedRightsFlags) -> TelegramChatBannedRightsFlags {
    if right.contains(.banEmbedLinks) {
        return [.banSendText]
    } else if right.contains(.banSendMedia) {
        return TelegramChatBannedRightsFlags(banSendMediaSubList().map { $0.0 }) 
    } else if right.contains(.banSendGifs) {
        return []
    } else if right.contains(.banSendText) {
        return []
    } else if right.contains(.banEmbedLinks) {
        return []
    } else if right.contains(.banSendPolls) {
        return []
    } else if right.contains(.banChangeInfo) {
        return []
    } else if right.contains(.banAddMembers) {
        return []
    } else if right.contains(.banPinMessages) {
        return []
    } else if right.contains(.banEditRank) {
        return []
    } else if right.contains(.banManageTopics) {
        return []
    } else {
        return []
    }
}


func completeRights(_ flags: TelegramChatBannedRightsFlags) -> TelegramChatBannedRightsFlags {
    var result = flags
    result.remove(.banReadMessages)
    if result.contains(.banSendGifs) {
        result.insert(.banSendStickers)
        result.insert(.banSendGifs)
        result.insert(.banSendGames)
        result.insert(.banSendInline)
    } else {
        result.remove(.banSendStickers)
        result.remove(.banSendGifs)
        result.remove(.banSendGames)
        result.remove(.banSendInline)
    }
    return result
}
