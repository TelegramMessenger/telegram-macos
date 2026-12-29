import Strings
import Foundation
import TelegramCore


public struct GroupAccess {
    public fileprivate(set) var highlightAdmins = false
    public fileprivate(set) var canEditGroupInfo = false
    public fileprivate(set) var canEditMembers = false
    public fileprivate(set) var canAddMembers = false
    public fileprivate(set) var isPublic = false
    public fileprivate(set) var isCreator = false
    public fileprivate(set) var canCreateInviteLink = false
    public fileprivate(set) var canReport = true
    public fileprivate(set) var canMakeVoiceChat = false
    public fileprivate(set) var canManageGifts = false
    public fileprivate(set) var canPostMessages = false
    public fileprivate(set) var canManageDirect = false
    public fileprivate(set) var canManageStories = false
}

extension EngineRawPeer {
    public var opensShareTopics: Bool {
        return isForumOrMonoForum && (!isMonoForum || groupAccess.canManageDirect)
    }

    public var groupAccess: GroupAccess {
        var access = GroupAccess()
        if let group = self as? TelegramGroup {
            access.highlightAdmins = true
            if case .creator = group.role {
                access.isCreator = true
                access.canCreateInviteLink = true
            }
            if case let .admin(rights, _) = group.role, rights.rights.contains(.canInviteUsers) {
                access.canCreateInviteLink = true
            }
            switch group.role {
            case .admin, .creator:
                access.canEditGroupInfo = true
                access.canEditMembers = true
                access.canAddMembers = true
                access.canReport = false
                access.canMakeVoiceChat = true
                access.canPostMessages = true
            case .member:
                break
            }
            if !group.hasBannedPermission(.banChangeInfo) {
                access.canEditGroupInfo = true
            }
            if !group.hasBannedPermission(.banAddMembers) {
                access.canAddMembers = true
            }
        } else if let channel = self as? TelegramChannel {
            let creator = channel.flags.contains(.isCreator)
            let rights = channel.adminRights?.rights
            access.highlightAdmins = true
            access.isPublic = channel.username != nil
            access.isCreator = creator
            access.canReport = !creator && rights == nil
            access.canEditGroupInfo = channel.hasPermission(.changeInfo)
            access.canEditMembers = channel.hasPermission(.banMembers)
            access.canAddMembers = channel.hasPermission(.inviteMembers) || creator || rights?.contains(.canInviteUsers) == true
            access.canManageGifts = creator || rights?.contains(.canPostMessages) == true
            access.canCreateInviteLink = rights?.contains(.canInviteUsers) ?? creator
            access.canMakeVoiceChat = channel.hasPermission(.manageCalls)
            access.canManageStories = channel.hasPermission(.editStories) || creator
            access.canPostMessages = rights?.contains(.canPostMessages) ?? creator
            access.canManageDirect = rights?.contains(.canManageDirect) ?? creator
        }
        return access
    }

    public var canInviteUsers: Bool {
        switch self {
        case let channel as TelegramChannel: return channel.hasPermission(.inviteMembers)
        case let group as TelegramGroup: return !group.hasBannedPermission(.banAddMembers)
        default: return false
        }
    }
}

extension TelegramGroup {
    public func canRemoveParticipant(_ participant: GroupParticipant) -> Bool {
        switch (role, participant) {
        case (.creator, .admin), (.creator, .member), (.admin, .member):
            return true
        default:
            return false
        }
    }
}

extension TelegramChannel {
    public func canRemoveParticipant(_ participant: ChannelParticipant, accountId: EnginePeer.Id) -> Bool {
        guard accountId != participant.peerId,
              case let .member(_, _, adminInfo, _, _, _) = participant else {
            return false
        }
        guard let adminInfo else { return hasPermission(.banMembers) }
        return accountId == adminInfo.promotedBy || flags.contains(.isCreator)
    }
}

extension GroupParticipant : @retroactive ValueComparable {
    public func isValueLess(than rhs: GroupParticipant) -> Bool {
        switch self {
        case .creator:
            return false
        case let .admin(lhsId, _, lhsTimestamp, _), let .member(lhsId, _, lhsTimestamp, _):
            switch rhs {
            case .creator:
                return true
            case let .admin(rhsId, _, rhsTimestamp, _), let .member(rhsId, _, rhsTimestamp, _):
                return lhsTimestamp == rhsTimestamp ? lhsId.id < rhsId.id : lhsTimestamp > rhsTimestamp
            }
        }
    }
}

extension ChannelParticipant : @retroactive ValueComparable {
    public func isValueLess(than rhs: ChannelParticipant) -> Bool {
        switch (self, rhs) {
        case (.creator, _):
            return false
        case (.member, .creator):
            return true
        case let (.member(_, lhsInvitedAt, _, _, _, _), .member(_, rhsInvitedAt, _, _, _, _)):
            return lhsInvitedAt < rhsInvitedAt
        }
    }
}
