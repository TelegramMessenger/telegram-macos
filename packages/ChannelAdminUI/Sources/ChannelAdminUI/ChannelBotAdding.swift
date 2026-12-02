import Foundation
import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import Localization

public func addBotAsMember(context: any AccountContextProtocol, peer: Peer, to: Peer, completion:@escaping(PeerId)->Void, error: @escaping(String)->Void) -> Void {
    if to.isGroup {
        _ = showModalProgress(signal: context.engine.peers.addGroupMember(peerId: to.id, memberId: peer.id), for: context.window).start(error: { _ in
            error(L.unscoped.unknownError)
        }, completed: {
            completion(to.id)
        })
    } else {
        _ = showModalProgress(signal: context.peerChannelMemberCategoriesContextsManager.addMembers(peerId: to.id, memberIds: [peer.id]), for: context.window).start(error: { value in
            error(addBotErrorText(value))
        }, completed: {
            completion(to.id)
        })
    }
}

func addBotErrorText(_ error: AddChannelMemberError) -> String {
    switch error {
    case .notMutualContact:
        return L.channelInfo.addUserLeftError
    case .limitExceeded:
        return L.channel.errorAddTooMuch
    case .botDoesntSupportGroups:
        return L.channel.botDoesntSupportGroups
    case .tooMuchBots:
        return L.channel.tooMuchBots
    case .tooMuchJoined:
        return L.invite.channelsTooMuch
    case .generic:
        return L.unscoped.unknownError
    case .bot:
        return L.channel.addBotErrorHaveRights
    case .restricted:
        return L.channel.errorAddBlocked
    case .kicked:
        return L.channel.addUserKickedError
    }
}



public struct ResolvedBotAdminRights: OptionSet {
    public var rawValue: UInt32
    
    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }
    
    public init() {
        self.rawValue = 0
    }
    
    public static let changeInfo = ResolvedBotAdminRights(rawValue: 1)
    public static let postMessages = ResolvedBotAdminRights(rawValue: 2)
    public static let editMessages = ResolvedBotAdminRights(rawValue: 4)
    public static let deleteMessages = ResolvedBotAdminRights(rawValue: 16)
    public static let restrictMembers = ResolvedBotAdminRights(rawValue: 32)
    public static let inviteUsers = ResolvedBotAdminRights(rawValue: 64)
    public static let pinMessages = ResolvedBotAdminRights(rawValue: 128)
    public static let promoteMembers = ResolvedBotAdminRights(rawValue: 256)
    public static let manageVideoChats = ResolvedBotAdminRights(rawValue: 512)
    public static let canBeAnonymous = ResolvedBotAdminRights(rawValue: 1024)
    public static let manageChat = ResolvedBotAdminRights(rawValue: 2048)
    
    public static let postStories = ResolvedBotAdminRights(rawValue: 4096)
    public static let editStories = ResolvedBotAdminRights(rawValue: 8192)
    public static let deleteStories = ResolvedBotAdminRights(rawValue: 16384)
    public static let canManageDirect = ResolvedBotAdminRights(rawValue: 32768)
    public static let manageTopics = ResolvedBotAdminRights(rawValue: 65536)
    public static let manageWelcomeMessages = ResolvedBotAdminRights(rawValue: 131072)


    public var chatAdminRights: TelegramChatAdminRightsFlags? {
        var flags = TelegramChatAdminRightsFlags()
        
        if self.contains(ResolvedBotAdminRights.changeInfo) {
            flags.insert(.canChangeInfo)
        }
        if self.contains(ResolvedBotAdminRights.postMessages) {
            flags.insert(.canPostMessages)
        }
        if self.contains(ResolvedBotAdminRights.canManageDirect) {
            flags.insert(.canManageDirect)
        }
        if self.contains(ResolvedBotAdminRights.editMessages) {
            flags.insert(.canEditMessages)
        }
        if self.contains(ResolvedBotAdminRights.deleteMessages) {
            flags.insert(.canDeleteMessages)
        }
        if self.contains(ResolvedBotAdminRights.restrictMembers) {
            flags.insert(.canBanUsers)
        }
        if self.contains(ResolvedBotAdminRights.inviteUsers) {
            flags.insert(.canInviteUsers)
        }
        if self.contains(ResolvedBotAdminRights.pinMessages) {
            flags.insert(.canPinMessages)
        }
        if self.contains(ResolvedBotAdminRights.promoteMembers) {
            flags.insert(.canAddAdmins)
        }
        if self.contains(ResolvedBotAdminRights.manageVideoChats) {
            flags.insert(.canManageCalls)
        }
        if self.contains(ResolvedBotAdminRights.canBeAnonymous) {
            flags.insert(.canBeAnonymous)
        }
        if self.contains(ResolvedBotAdminRights.postStories) {
            flags.insert(.canPostStories)
        }
        if self.contains(ResolvedBotAdminRights.editStories) {
            flags.insert(.canEditStories)
        }
        if self.contains(ResolvedBotAdminRights.deleteStories) {
            flags.insert(.canDeleteStories)
        }
        if self.contains(ResolvedBotAdminRights.manageTopics) {
            flags.insert(.canManageTopics)
        }
        if self.contains(ResolvedBotAdminRights.manageWelcomeMessages) {
            flags.insert(.canManageWelcomeMessages)
        }
        if flags.isEmpty && !self.contains(ResolvedBotAdminRights.manageChat) {
            return nil
        }
        
        return flags
    }
}
extension ResolvedBotAdminRights {
    init?(_ string: String) {
        var rawValue: UInt32 = 0
        
        let components = string.lowercased().components(separatedBy: "+")
        if components.contains("change_info") {
            rawValue |= ResolvedBotAdminRights.changeInfo.rawValue
        }
        if components.contains("post_messages") {
            rawValue |= ResolvedBotAdminRights.postMessages.rawValue
        }
        if components.contains("edit_messages") {
            rawValue |= ResolvedBotAdminRights.editMessages.rawValue
        }
        if components.contains("delete_messages") {
            rawValue |= ResolvedBotAdminRights.deleteMessages.rawValue
        }
        if components.contains("post_stories") {
            rawValue |= ResolvedBotAdminRights.postStories.rawValue
        }
        if components.contains("edit_stories") {
            rawValue |= ResolvedBotAdminRights.editStories.rawValue
        }
        if components.contains("delete_stories") {
            rawValue |= ResolvedBotAdminRights.deleteStories.rawValue
        }
        if components.contains("restrict_members") {
            rawValue |= ResolvedBotAdminRights.restrictMembers.rawValue
        }
        if components.contains("invite_users") {
            rawValue |= ResolvedBotAdminRights.inviteUsers.rawValue
        }
        if components.contains("pin_messages") {
            rawValue |= ResolvedBotAdminRights.pinMessages.rawValue
        }
        if components.contains("promote_members") {
            rawValue |= ResolvedBotAdminRights.promoteMembers.rawValue
        }
        if components.contains("manage_video_chats") {
            rawValue |= ResolvedBotAdminRights.manageVideoChats.rawValue
        }
        if components.contains("manage_chat") {
            rawValue |= ResolvedBotAdminRights.manageChat.rawValue
        }
        if components.contains("anonymous") {
            rawValue |= ResolvedBotAdminRights.canBeAnonymous.rawValue
        }
        if components.contains("manage_direct_messages") {
            rawValue |= ResolvedBotAdminRights.canManageDirect.rawValue
        }
        if components.contains("manage_topics") {
            rawValue |= ResolvedBotAdminRights.manageTopics.rawValue
        }
        if components.contains("manage_welcome_messages") {
            rawValue |= ResolvedBotAdminRights.manageWelcomeMessages.rawValue
        }
                
        if rawValue != 0 {
            self.init(rawValue: rawValue)
        } else {
            return nil
        }
    }
}
