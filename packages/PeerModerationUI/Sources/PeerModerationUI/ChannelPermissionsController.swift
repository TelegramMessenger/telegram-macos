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
    if right.contains(.banSendText) {
        return L.channel.banUserPermissionSendMessages
    } else if right.contains(.banSendMedia) {
        return L.channel.banUserPermissionSendMedia
    } else if right.contains(.banSendGifs) {
        return L.channel.banUserPermissionSendStickersAndGifs
    } else if right.contains(.banEmbedLinks) {
        return L.channel.banUserPermissionEmbedLinks
    } else if right.contains(.banSendPolls) {
        return L.channel.banUserPermissionSendPolls
    } else if right.contains(.banChangeInfo) {
        return L.channel.banUserPermissionChangeGroupInfo
    } else if right.contains(.banAddMembers) {
        return L.channel.banUserPermissionAddMembers
    } else if right.contains(.banPinMessages) {
        return L.channel.editAdminPermissionPinMessages
    } else if right.contains(.banEditRank) {
        return L.channelPermissions.editOwnTags
    } else if right.contains(.banManageTopics) {
        return L.channel.editAdminPermissionCreateTopics
    } else if right.contains(.banSendPhotos) {
        return L.channel.editAdminPermissionSendPhotos
    } else if right.contains(.banSendVideos) {
        return L.channel.editAdminPermissionSendVideos
    } else if right.contains(.banSendStickers) {
        return L.channel.banUserPermissionSendStickersAndGifs
    } else if right.contains(.banSendMusic) {
        return L.channel.editAdminPermissionSendMusic
    } else if right.contains(.banSendFiles) {
        return L.channel.editAdminPermissionSendFiles
    } else if right.contains(.banSendVoice) {
        return L.channel.editAdminPermissionSendVoice
    } else if right.contains(.banSendInstantVideos) {
        return L.channel.editAdminPermissionSendInstantVideo
    } else if right.contains(.banSendReactions) {
        return L.channelPermissions.sendReactions
    } else {
        return ""
    }

}

func compactStringForGroupPermission(right: TelegramChatBannedRightsFlags, channel: TelegramChannel?) -> String {
    if right.contains(.banSendText) {
        return L.groupPermission.noSendMessages
    } else if right.contains(.banSendMedia) {
        return L.groupPermission.noSendMedia
    } else if right.contains(.banSendPhotos) {
        return L.groupPermission.noPhotos
    } else if right.contains(.banSendVideos) {
        return L.groupPermission.noVideos
    } else if right.contains(.banSendMusic) {
        return L.groupPermission.noMusic
    } else if right.contains(.banSendFiles) {
        return L.groupPermission.noFiles
    } else if right.contains(.banSendVoice) {
        return L.groupPermission.noVoiceMessages
    } else if right.contains(.banSendInstantVideos) {
        return L.groupPermission.noVideoMessages
    } else if right.contains(.banSendGifs) {
        return L.groupPermission.noSendGifs
    } else if right.contains(.banEmbedLinks) {
        return L.groupPermission.noSendLinks
    } else if right.contains(.banSendPolls) {
        return L.groupPermission.noSendPolls
    } else if right.contains(.banSendReactions) {
        return L.channelPermissions.noReactions
    } else if right.contains(.banChangeInfo) {
        return L.groupPermission.noChangeInfo
    } else if right.contains(.banAddMembers) {
        return L.groupPermission.noAddMembers
    } else if right.contains(.banPinMessages) {
        return L.groupPermission.noPinMessages
    } else if right.contains(.banEditRank) {
        return L.channelPermissions.noEditTags
    } else if right.contains(.banManageTopics) {
        return L.groupPermission.noTopics
    } else {
        return ""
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
